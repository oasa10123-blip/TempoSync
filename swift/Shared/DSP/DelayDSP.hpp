#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace WsDelay {

enum class NoteDivision : int {
    Whole        = 0, // 1/1 = 4.0 beats
    Half         = 1, // 1/2 = 2.0 beats
    Quarter      = 2, // 1/4 = 1.0 beat
    Eighth       = 3, // 1/8 = 0.5 beats
    Sixteenth    = 4, // 1/16 = 0.25 beats
    ThirtySecond = 5  // 1/32 = 0.125 beats
};

enum class DotMode : int {
    Normal  = 0, // 1.0x
    Dotted  = 1, // 1.5x
    Triplet = 2  // 2/3x
};

enum class StereoMode : int {
    Stereo   = 0,
    PingPong = 1
};

enum class OutputMode : int {
    SplitLR = 0, // CH1+CH2 (Vocal Delay+Harmony) -> Left, CH3 (Guitar Looper) -> Right
    PanMix  = 1  // Independent CH1, CH2, CH3 Pan (-1.0 Left .. +1.0 Right)
};

enum class HarmonyScale : int {
    Major = 0,
    Minor = 1
};

enum class HarmonyInterval : int {
    OctDown   = 0, // -7 scale steps (-8ve)
    FifthDown = 1, // -4 scale steps (-5th)
    ThirdDown = 2, // -2 scale steps (-3rd)
    ThirdUp   = 3, // +2 scale steps (+3rd)
    FifthUp   = 4, // +4 scale steps (+5th)
    OctUp     = 5  // +7 scale steps (+8ve)
};

enum class LooperState : int {
    Empty       = 0,
    Recording   = 1,
    Playing     = 2,
    Overdubbing = 3,
    Stopped     = 4
};

enum class LooperCommand : int {
    None  = 0,
    Rec   = 1,
    Play  = 2,
    Stop  = 3,
    Dub   = 4,
    Reset = 5
};

struct DelayParams {
    float bpm = 120.0f;
    NoteDivision noteDivision = NoteDivision::Eighth;
    DotMode dotMode = DotMode::Dotted;
    float feedback = 0.48f; // 0.0 - 0.95
    float lpfHz = 7200.0f;
    float hpfHz = 110.0f;
    StereoMode stereoMode = StereoMode::PingPong;
    float glideMs = 45.0f;
    bool inputMute = false;
    // 3-Channel Studio Mixer:
    // Input 1 (inL) -> CH1 Vocal Delay + CH2 Vocal Harmony
    // Input 2 (inR) -> CH3 Guitar Looper
    float ch1Dry = 1.0f;   // 0.0 - 1.0
    float ch1Level = 1.0f; // 0.0 - 1.0
    float ch2Level = 1.0f; // 0.0 - 1.0
    float ch1Pan = -1.0f;  // -1.0 - +1.0
    float ch2Pan = -1.0f;  // -1.0 - +1.0
    bool ch1Mute = false;
    bool ch2Mute = false;
    OutputMode outputMode = OutputMode::SplitLR;
    // CH2 Vocal Harmony + Formant (sourced from Input 1 vocal)
    bool ch2HarmonyEnabled = true;
    int ch2HarmonyKey = 0; // 0=C .. 11=B
    HarmonyScale ch2HarmonyScale = HarmonyScale::Major;
    HarmonyInterval ch2HarmonyInterval = HarmonyInterval::ThirdUp;
    float ch2FormantSemitones = 0.0f; // -12.0 to +12.0
    float ch2HarmonyMix = 0.50f;      // 0.0 - 1.0
    // CH3 Guitar Looper (sourced from Input 2 guitar)
    float ch3LoopLevel = 1.0f; // 0.0 - 1.0 (Loop playback volume)
    float ch3ThruLevel = 1.0f; // 0.0 - 1.0 (Live guitar monitor thru)
    float ch3Pan = 1.0f;       // -1.0 - +1.0
    bool ch3Mute = false;
};

// Real-time zero-allocation YIN pitch-tracked + key/scale diatonic TD-PSOLA Vocal Harmonizer
class VocalHarmonyDSP {
public:
    static constexpr std::size_t kRingSize = 16384;
    static constexpr std::size_t kRingMask = kRingSize - 1;
    static constexpr int kMaxGrains = 6;
    static constexpr float kPi = 3.14159265358979323846f;

    struct Grain {
        bool active = false;
        double anchorPos = 0.0;
        float halfWidth = 240.0f;
        float offset = 0.0f;
        float formantRate = 1.0f;
    };

    void prepare(double sampleRate) {
        sampleRate_ = std::max(8000.0, sampleRate);
        ring_.assign(kRingSize, 0.0f);
        cmndf_.assign(2048, 1.0f);
        totalWritten_ = 0;
        hopCounter_ = 0;
        hopSamples_ = std::max(128, static_cast<int>(sampleRate_ * 0.0053));

        const float defaultT0 = static_cast<float>(sampleRate_ / 220.0);
        detectedPeriod_ = defaultT0;
        smoothedPeriod_ = defaultT0;
        targetPitchRatio_ = 1.25992f;
        smoothedPitchRatio_ = 1.25992f;
        lastMidi_ = 57.0f;
        voiced_ = false;
        synthPhase_ = 0.0f;
        for (auto& g : grains_) g.active = false;
    }

    void reset() {
        std::fill(ring_.begin(), ring_.end(), 0.0f);
        totalWritten_ = 0;
        hopCounter_ = 0;
        voiced_ = false;
        synthPhase_ = 0.0f;
        for (auto& g : grains_) g.active = false;
    }

    static int intervalScaleSteps(HarmonyInterval iv) {
        switch (iv) {
            case HarmonyInterval::OctDown:   return -7;
            case HarmonyInterval::FifthDown: return -4;
            case HarmonyInterval::ThirdDown: return -2;
            case HarmonyInterval::ThirdUp:   return 2;
            case HarmonyInterval::FifthUp:   return 4;
            case HarmonyInterval::OctUp:     return 7;
            default:                         return 2;
        }
    }

    static float computeDiatonicPitchRatio(
        float detectedMidi,
        int rootKey,
        HarmonyScale scale,
        HarmonyInterval interval) {
        static constexpr int kMajorSteps[7] = { 0, 2, 4, 5, 7, 9, 11 };
        static constexpr int kMinorSteps[7] = { 0, 2, 3, 5, 7, 8, 10 };
        const int* scaleNotes = (scale == HarmonyScale::Minor) ? kMinorSteps : kMajorSteps;
        const int key = ((rootKey % 12) + 12) % 12;

        int bestOct = 4;
        int bestDeg = 0;
        float bestMidi = 60.0f;
        float bestDist = 1e9f;

        const int approxOct = static_cast<int>(std::floor(detectedMidi / 12.0f)) - 1;
        for (int oct = approxOct - 1; oct <= approxOct + 2; ++oct) {
            for (int deg = 0; deg < 7; ++deg) {
                const float candidate = static_cast<float>(oct * 12 + key + scaleNotes[deg]);
                const float d = std::fabs(detectedMidi - candidate);
                if (d < bestDist) {
                    bestDist = d;
                    bestOct = oct;
                    bestDeg = deg;
                    bestMidi = candidate;
                }
            }
        }

        const int steps = intervalScaleSteps(interval);
        const int rawDeg = bestDeg + steps;
        int octShift = rawDeg / 7;
        int targetDeg = rawDeg % 7;
        if (targetDeg < 0) {
            targetDeg += 7;
            octShift -= 1;
        }

        const float targetMidi = static_cast<float>((bestOct + octShift) * 12 + key + scaleNotes[targetDeg]);
        const float semitoneDiff = std::clamp(targetMidi - bestMidi, -14.0f, 14.0f);
        return std::pow(2.0f, semitoneDiff / 12.0f);
    }

    float processSample(
        float input,
        bool enabled,
        int rootKey,
        HarmonyScale scale,
        HarmonyInterval interval,
        float formantSemitones) {
        if (ring_.size() < kRingSize) return 0.0f;

        ring_[static_cast<std::size_t>(totalWritten_) & kRingMask] = input;
        totalWritten_ += 1;

        if (!enabled) {
            hopCounter_ = (hopCounter_ + 1) % hopSamples_;
            return 0.0f;
        }

        if (++hopCounter_ >= hopSamples_) {
            hopCounter_ = 0;
            analyzePitch(rootKey, scale, interval);
        }

        smoothedPeriod_ += 0.015f * (detectedPeriod_ - smoothedPeriod_);
        smoothedPitchRatio_ += 0.004f * (targetPitchRatio_ - smoothedPitchRatio_);

        const float t0 = std::clamp(smoothedPeriod_, static_cast<float>(sampleRate_ / 950.0), static_cast<float>(sampleRate_ / 65.0));
        const float tOut = std::clamp(t0 / std::clamp(smoothedPitchRatio_, 0.45f, 2.2f), 28.0f, 1100.0f);
        const float formantRatio = std::pow(2.0f, std::clamp(formantSemitones, -12.0f, 12.0f) / 12.0f);

        synthPhase_ += 1.0f / tOut;
        if (synthPhase_ >= 1.0f) {
            synthPhase_ -= std::floor(synthPhase_);
            spawnGrain(t0, tOut, formantRatio);
        }

        float outSum = 0.0f;
        float winSum = 0.0f;
        for (auto& g : grains_) {
            if (!g.active) continue;
            const float u = std::clamp(g.offset / g.halfWidth, -1.0f, 1.0f);
            const float w = 0.5f * (1.0f + std::cos(kPi * u));
            const double srcPos = g.anchorPos + static_cast<double>(g.offset * g.formantRate);
            outSum += readRingHermite(srcPos) * w;
            winSum += w;
            g.offset += 1.0f;
            if (g.offset >= g.halfWidth) {
                g.active = false;
            }
        }

        const float wet = (winSum > 0.25f) ? (outSum / winSum) : (outSum * 4.0f);
        return std::isfinite(wet) ? wet : 0.0f;
    }

    float getLastDetectedMidi() const { return lastMidi_; }
    float getCurrentPitchRatio() const { return smoothedPitchRatio_; }

private:
    void analyzePitch(int rootKey, HarmonyScale scale, HarmonyInterval interval) {
        const int winN = std::clamp(static_cast<int>(sampleRate_ * 0.014), 384, 1024);
        const int minTau = std::max(24, static_cast<int>(sampleRate_ / 950.0));
        const int maxTau = std::min(1400, static_cast<int>(sampleRate_ / 70.0));
        if (totalWritten_ < static_cast<int64_t>(winN + maxTau + 8)) return;

        const int64_t endPos = totalWritten_ - 1;
        const int64_t startPos = endPos - winN;

        double energy = 0.0;
        for (int j = 0; j < winN; j += 2) {
            const float s = ring_[static_cast<std::size_t>(startPos + j) & kRingMask];
            energy += static_cast<double>(s * s);
        }
        const float rms = std::sqrt(static_cast<float>(energy / (winN * 0.5)));
        if (rms < 0.0025f) {
            voiced_ = false;
            targetPitchRatio_ = computeDiatonicPitchRatio(lastMidi_, rootKey, scale, interval);
            return;
        }

        double runningSum = 0.0;
        cmndf_[0] = 1.0f;
        int bestTau = -1;
        float bestVal = 10.0f;
        int globalMinTau = minTau;
        float globalMinVal = 10.0f;

        for (int tau = minTau; tau <= maxTau; ++tau) {
            double diff = 0.0;
            for (int j = 0; j < winN; j += 2) {
                const float a = ring_[static_cast<std::size_t>(startPos + j) & kRingMask];
                const float b = ring_[static_cast<std::size_t>(startPos + j - tau) & kRingMask];
                const double d = static_cast<double>(a - b);
                diff += d * d;
            }
            runningSum += diff;
            const float cm = (runningSum > 1e-12)
                ? static_cast<float>(diff * static_cast<double>(tau - minTau + 1) / runningSum)
                : 1.0f;
            cmndf_[tau] = cm;

            if (cm < globalMinVal) {
                globalMinVal = cm;
                globalMinTau = tau;
            }
            if (bestTau < 0 && cm < 0.16f && tau > minTau + 2 && cmndf_[tau - 1] < cm) {
                bestTau = tau - 1;
                bestVal = cmndf_[bestTau];
            }
        }

        if (bestTau < 0 && globalMinVal < 0.30f) {
            bestTau = globalMinTau;
            bestVal = globalMinVal;
        }

        if (bestTau <= minTau || bestTau >= maxTau - 1 || bestVal > 0.35f) {
            voiced_ = false;
            targetPitchRatio_ = computeDiatonicPitchRatio(lastMidi_, rootKey, scale, interval);
            return;
        }

        const float y0 = cmndf_[bestTau - 1];
        const float y1 = cmndf_[bestTau];
        const float y2 = cmndf_[bestTau + 1];
        const float denom = 2.0f * (y0 - 2.0f * y1 + y2);
        const float shift = (std::fabs(denom) > 1e-6f) ? std::clamp((y0 - y2) / denom, -0.5f, 0.5f) : 0.0f;
        float exactTau = static_cast<float>(bestTau) + shift;

        if (voiced_) {
            const float ratio = exactTau / detectedPeriod_;
            if (ratio > 1.85f && ratio < 2.15f && cmndf_[std::max(minTau, bestTau / 2)] < 0.32f) {
                exactTau *= 0.5f;
            }
        }

        voiced_ = true;
        detectedPeriod_ = std::clamp(exactTau, static_cast<float>(minTau), static_cast<float>(maxTau));
        const float f0 = static_cast<float>(sampleRate_) / detectedPeriod_;
        lastMidi_ = std::clamp(69.0f + 12.0f * std::log2(f0 / 440.0f), 24.0f, 96.0f);
        targetPitchRatio_ = computeDiatonicPitchRatio(lastMidi_, rootKey, scale, interval);
    }

    void spawnGrain(float t0, float tOut, float formantRatio) {
        int slot = 0;
        float maxProgress = -1.0f;
        for (int i = 0; i < kMaxGrains; ++i) {
            if (!grains_[i].active) {
                slot = i;
                maxProgress = 1e9f;
                break;
            }
            const float prog = grains_[i].offset / grains_[i].halfWidth;
            if (prog > maxProgress) {
                maxProgress = prog;
                slot = i;
            }
        }

        const float halfW = std::clamp(std::max(t0, tOut), 96.0f, 700.0f);
        const int64_t safeMargin = static_cast<int64_t>(std::ceil(halfW * std::max(1.0f, formantRatio))) + 24;
        if (totalWritten_ <= safeMargin + static_cast<int64_t>(t0) + 16) return;

        int64_t anchor = totalWritten_ - safeMargin;
        if (voiced_) {
            const int searchLen = std::clamp(static_cast<int>(t0), 32, 700);
            float peakVal = -1e9f;
            int64_t bestIdx = anchor;
            for (int k = 0; k < searchLen; ++k) {
                const int64_t idx = anchor - k;
                const float v = ring_[static_cast<std::size_t>(idx) & kRingMask];
                if (v > peakVal) {
                    peakVal = v;
                    bestIdx = idx;
                }
            }
            anchor = bestIdx;
        }

        grains_[slot].active = true;
        grains_[slot].anchorPos = static_cast<double>(anchor);
        grains_[slot].halfWidth = halfW;
        grains_[slot].offset = -halfW;
        grains_[slot].formantRate = formantRatio;
    }

    float readRingHermite(double pos) const {
        const int64_t base = static_cast<int64_t>(std::floor(pos));
        const float frac = static_cast<float>(pos - static_cast<double>(base));
        const float y0 = ring_[static_cast<std::size_t>(base - 1) & kRingMask];
        const float y1 = ring_[static_cast<std::size_t>(base) & kRingMask];
        const float y2 = ring_[static_cast<std::size_t>(base + 1) & kRingMask];
        const float y3 = ring_[static_cast<std::size_t>(base + 2) & kRingMask];

        const float c0 = y1;
        const float c1 = 0.5f * (y2 - y0);
        const float c2 = y0 - 2.5f * y1 + 2.0f * y2 - 0.5f * y3;
        const float c3 = 0.5f * (y3 - y0) + 1.5f * (y1 - y2);
        return ((c3 * frac + c2) * frac + c1) * frac + c0;
    }

    double sampleRate_ = 44100.0;
    std::vector<float> ring_;
    std::vector<float> cmndf_;
    int64_t totalWritten_ = 0;
    int hopSamples_ = 256;
    int hopCounter_ = 0;

    float detectedPeriod_ = 200.0f;
    float smoothedPeriod_ = 200.0f;
    float targetPitchRatio_ = 1.25992f;
    float smoothedPitchRatio_ = 1.25992f;
    float lastMidi_ = 57.0f;
    bool voiced_ = false;
    float synthPhase_ = 0.0f;
    Grain grains_[kMaxGrains]{};
};

// Real-time zero-allocation Guitar Looper (Input 2 -> CH3: rec / play / stop / dub / reset)
class GuitarLooperDSP {
public:
    static constexpr float kMaxLoopSeconds = 90.0f;

    void prepare(double sampleRate) {
        sampleRate_ = std::max(8000.0, sampleRate);
        maxSamples_ = static_cast<std::size_t>(std::ceil(kMaxLoopSeconds * sampleRate_));
        buffer_.assign(maxSamples_, 0.0f);
        fadeSamples_ = std::max<std::size_t>(64, static_cast<std::size_t>(sampleRate_ * 0.005));
        envCoeff_ = 1.0f - std::exp(-1.0f / (0.002f * static_cast<float>(sampleRate_)));
        resetLoop();
    }

    void resetLoop() {
        if (loopLength_ > 0 && loopLength_ <= buffer_.size()) {
            std::fill(buffer_.begin(), buffer_.begin() + static_cast<std::ptrdiff_t>(loopLength_), 0.0f);
        } else if (writePos_ > 0 && writePos_ <= buffer_.size()) {
            std::fill(buffer_.begin(), buffer_.begin() + static_cast<std::ptrdiff_t>(writePos_), 0.0f);
        }
        state_ = LooperState::Empty;
        writePos_ = 0;
        playPos_ = 0;
        loopLength_ = 0;
        playGain_ = 0.0f;
    }

    void triggerCommand(LooperCommand cmd) {
        switch (cmd) {
            case LooperCommand::Rec: {
                if (state_ == LooperState::Recording) {
                    finishRecording(LooperState::Playing);
                } else {
                    if (loopLength_ > 0 && loopLength_ <= buffer_.size()) {
                        std::fill(buffer_.begin(), buffer_.begin() + static_cast<std::ptrdiff_t>(loopLength_), 0.0f);
                    }
                    loopLength_ = 0;
                    writePos_ = 0;
                    playPos_ = 0;
                    state_ = LooperState::Recording;
                }
                break;
            }
            case LooperCommand::Play: {
                if (state_ == LooperState::Recording) {
                    finishRecording(LooperState::Playing);
                } else if (loopLength_ > 0) {
                    if (state_ == LooperState::Stopped) {
                        playPos_ = 0;
                    }
                    state_ = LooperState::Playing;
                }
                break;
            }
            case LooperCommand::Stop: {
                if (state_ == LooperState::Recording) {
                    finishRecording(LooperState::Stopped);
                } else if (state_ == LooperState::Playing || state_ == LooperState::Overdubbing) {
                    state_ = LooperState::Stopped;
                }
                break;
            }
            case LooperCommand::Dub: {
                if (state_ == LooperState::Recording) {
                    finishRecording(LooperState::Overdubbing);
                } else if (loopLength_ > 0) {
                    if (state_ == LooperState::Stopped) {
                        playPos_ = 0;
                    }
                    state_ = LooperState::Overdubbing;
                } else {
                    // Empty -> start initial recording automatically
                    writePos_ = 0;
                    playPos_ = 0;
                    state_ = LooperState::Recording;
                }
                break;
            }
            case LooperCommand::Reset: {
                resetLoop();
                break;
            }
            case LooperCommand::None:
            default:
                break;
        }
    }

    float processSample(float guitarIn) {
        if (buffer_.empty()) return 0.0f;

        float loopOut = 0.0f;

        if (state_ == LooperState::Recording) {
            if (writePos_ < maxSamples_) {
                buffer_[writePos_] = guitarIn;
                writePos_ += 1;
            }
            if (writePos_ >= maxSamples_) {
                finishRecording(LooperState::Playing);
            }
        } else if ((state_ == LooperState::Playing || state_ == LooperState::Overdubbing) && loopLength_ > 0) {
            loopOut = buffer_[playPos_];
            if (state_ == LooperState::Overdubbing) {
                const float summed = loopOut + guitarIn;
                buffer_[playPos_] = std::tanh(summed * 0.9f) / 0.9f;
            }
            playPos_ = (playPos_ + 1) % loopLength_;
        }

        const float targetGain = (state_ == LooperState::Playing || state_ == LooperState::Overdubbing) ? 1.0f : 0.0f;
        playGain_ += envCoeff_ * (targetGain - playGain_);
        return loopOut * playGain_;
    }

    LooperState getState() const { return state_; }

    float getLoopLengthSeconds() const {
        if (state_ == LooperState::Recording) {
            return static_cast<float>(writePos_ / sampleRate_);
        }
        return static_cast<float>(loopLength_ / sampleRate_);
    }

    float getLoopProgress() const {
        if (state_ == LooperState::Recording) {
            return std::min(1.0f, static_cast<float>(writePos_) / static_cast<float>(std::max<std::size_t>(1, maxSamples_)));
        }
        if (loopLength_ == 0) return 0.0f;
        return static_cast<float>(playPos_) / static_cast<float>(loopLength_);
    }

private:
    void finishRecording(LooperState nextState) {
        if (writePos_ < 64) {
            resetLoop();
            return;
        }
        loopLength_ = std::min(writePos_, maxSamples_);
        const std::size_t f = std::min(fadeSamples_, loopLength_ / 4);
        for (std::size_t i = 0; i < f; ++i) {
            const float g = static_cast<float>(i) / static_cast<float>(std::max<std::size_t>(1, f));
            buffer_[i] *= g;
            buffer_[loopLength_ - 1 - i] *= g;
        }
        playPos_ = 0;
        state_ = nextState;
    }

    double sampleRate_ = 48000.0;
    std::size_t maxSamples_ = 4320000;
    std::size_t fadeSamples_ = 240;
    float envCoeff_ = 0.01f;
    std::vector<float> buffer_;

    LooperState state_ = LooperState::Empty;
    std::size_t writePos_ = 0;
    std::size_t playPos_ = 0;
    std::size_t loopLength_ = 0;
    float playGain_ = 0.0f;
};

class StereoDelayDSP {
public:
    static constexpr float kMaxDelayMs = 4000.0f;
    static constexpr float kPi = 3.14159265358979323846f;

    void prepare(double sampleRate) {
        sampleRate_ = std::max(8000.0, sampleRate);
        const std::size_t maxSamples = static_cast<std::size_t>(
            std::ceil((kMaxDelayMs * 0.001) * sampleRate_) + 16.0
        );
        bufferSize_ = maxSamples;
        bufferL_.assign(bufferSize_, 0.0f);
        bufferR_.assign(bufferSize_, 0.0f);
        writeIndex_ = 0;

        lpfStateL_ = 0.0f;
        lpfStateR_ = 0.0f;
        hpfPrevInL_ = 0.0f;
        hpfPrevInR_ = 0.0f;
        hpfStateL_ = 0.0f;
        hpfStateR_ = 0.0f;

        updateDelayTarget();
        smoothedDelaySamples_ = targetDelaySamples_;
        inputGateGain_ = params_.inputMute ? 0.0f : 1.0f;
        ch1GateGain_ = params_.ch1Mute ? 0.0f : 1.0f;
        ch2GateGain_ = params_.ch2Mute ? 0.0f : 1.0f;
        ch3GateGain_ = params_.ch3Mute ? 0.0f : 1.0f;
        ch2HarmonyGate_ = params_.ch2HarmonyEnabled ? 1.0f : 0.0f;
        harmonyDsp_.prepare(sampleRate_);
        looperDsp_.prepare(sampleRate_);
    }

    void reset() {
        std::fill(bufferL_.begin(), bufferL_.end(), 0.0f);
        std::fill(bufferR_.begin(), bufferR_.end(), 0.0f);
        writeIndex_ = 0;
        lpfStateL_ = 0.0f;
        lpfStateR_ = 0.0f;
        hpfPrevInL_ = 0.0f;
        hpfPrevInR_ = 0.0f;
        hpfStateL_ = 0.0f;
        hpfStateR_ = 0.0f;
        harmonyDsp_.reset();
        looperDsp_.resetLoop();
    }

    void triggerLooperCommand(LooperCommand cmd) {
        looperDsp_.triggerCommand(cmd);
    }

    void setParameters(const DelayParams& params) {
        params_ = params;
        params_.bpm = std::clamp(params_.bpm, 20.0f, 350.0f);
        params_.feedback = std::clamp(params_.feedback, 0.0f, 0.95f);
        params_.lpfHz = std::clamp(params_.lpfHz, 200.0f, static_cast<float>(sampleRate_ * 0.45));
        params_.hpfHz = std::clamp(params_.hpfHz, 20.0f, 2000.0f);
        params_.glideMs = std::clamp(params_.glideMs, 1.0f, 500.0f);
        params_.ch1Dry = std::clamp(params_.ch1Dry, 0.0f, 1.0f);
        params_.ch1Level = std::clamp(params_.ch1Level, 0.0f, 1.0f);
        params_.ch2Level = std::clamp(params_.ch2Level, 0.0f, 1.0f);
        params_.ch1Pan = std::clamp(params_.ch1Pan, -1.0f, 1.0f);
        params_.ch2Pan = std::clamp(params_.ch2Pan, -1.0f, 1.0f);
        params_.ch2HarmonyKey = ((params_.ch2HarmonyKey % 12) + 12) % 12;
        params_.ch2FormantSemitones = std::clamp(params_.ch2FormantSemitones, -12.0f, 12.0f);
        params_.ch2HarmonyMix = std::clamp(params_.ch2HarmonyMix, 0.0f, 1.0f);
        params_.ch3LoopLevel = std::clamp(params_.ch3LoopLevel, 0.0f, 1.0f);
        params_.ch3ThruLevel = std::clamp(params_.ch3ThruLevel, 0.0f, 1.0f);
        params_.ch3Pan = std::clamp(params_.ch3Pan, -1.0f, 1.0f);
        updateDelayTarget();
    }

    static float noteBeats(NoteDivision div) {
        switch (div) {
            case NoteDivision::Whole:        return 4.0f;
            case NoteDivision::Half:         return 2.0f;
            case NoteDivision::Quarter:      return 1.0f;
            case NoteDivision::Eighth:       return 0.5f;
            case NoteDivision::Sixteenth:    return 0.25f;
            case NoteDivision::ThirtySecond: return 0.125f;
            default:                         return 0.5f;
        }
    }

    static float dotMultiplier(DotMode mode) {
        switch (mode) {
            case DotMode::Normal:  return 1.0f;
            case DotMode::Dotted:  return 1.5f;
            case DotMode::Triplet: return 2.0f / 3.0f;
            default:               return 1.0f;
        }
    }

    static float computeDelayMs(float bpm, NoteDivision div, DotMode mode) {
        const float safeBpm = std::clamp(bpm, 20.0f, 350.0f);
        const float rawMs = (60000.0f / safeBpm) * noteBeats(div) * dotMultiplier(mode);
        return std::clamp(rawMs, 1.0f, kMaxDelayMs);
    }

    float getCurrentDelayMs() const {
        return static_cast<float>((smoothedDelaySamples_ / sampleRate_) * 1000.0);
    }

    float getLastDetectedMidi() const {
        return harmonyDsp_.getLastDetectedMidi();
    }

    int getLooperState() const {
        return static_cast<int>(looperDsp_.getState());
    }

    float getLoopLengthSeconds() const {
        return looperDsp_.getLoopLengthSeconds();
    }

    float getLoopProgress() const {
        return looperDsp_.getLoopProgress();
    }

    void processSample(float inL, float inR, float& outL, float& outR) {
        if (bufferSize_ < 8) {
            outL = inL;
            outR = inR;
            return;
        }

        // Input 1 (inL) = Vocal Mic -> CH1 Delay + CH2 Harmony
        // Input 2 (inR) = Guitar In -> CH3 Guitar Looper
        const float vocalIn = inL;
        const float guitarIn = inR;

        smoothedDelaySamples_ += glideCoeff_ * (targetDelaySamples_ - smoothedDelaySamples_);

        const float delayedL = readHermite(bufferL_, smoothedDelaySamples_);
        const float delayedR = readHermite(bufferR_, smoothedDelaySamples_);

        const float fbL = processFeedbackFilter(delayedL, hpfPrevInL_, hpfStateL_, lpfStateL_);
        const float fbR = processFeedbackFilter(delayedR, hpfPrevInR_, hpfStateR_, lpfStateR_);

        const float targetGate = params_.inputMute ? 0.0f : 1.0f;
        inputGateGain_ += inputGateCoeff_ * (targetGate - inputGateGain_);
        const float fed1 = vocalIn * inputGateGain_;

        float writeL = 0.0f;
        float writeR = 0.0f;

        if (params_.outputMode == OutputMode::PanMix && params_.stereoMode == StereoMode::PingPong) {
            writeL = fed1 + fbR * params_.feedback;
            writeR = fbL * params_.feedback;
        } else {
            writeL = fed1 + fbL * params_.feedback;
            writeR = 0.0f;
        }

        if (std::fabs(writeL) < 1e-20f) writeL = 0.0f;
        if (std::fabs(writeR) < 1e-20f) writeR = 0.0f;

        bufferL_[writeIndex_] = writeL;
        bufferR_[writeIndex_] = writeR;
        writeIndex_ = (writeIndex_ + 1) % bufferSize_;

        ch1GateGain_ += inputGateCoeff_ * ((params_.ch1Mute ? 0.0f : 1.0f) - ch1GateGain_);
        ch2GateGain_ += inputGateCoeff_ * ((params_.ch2Mute ? 0.0f : 1.0f) - ch2GateGain_);
        ch3GateGain_ += inputGateCoeff_ * ((params_.ch3Mute ? 0.0f : 1.0f) - ch3GateGain_);
        ch2HarmonyGate_ += inputGateCoeff_ * ((params_.ch2HarmonyEnabled ? 1.0f : 0.0f) - ch2HarmonyGate_);

        // CH2 Vocal Harmony sourced from Input 1 (vocalIn)
        const float ch2HarmWet = harmonyDsp_.processSample(
            vocalIn,
            params_.ch2HarmonyEnabled || ch2HarmonyGate_ > 0.001f,
            params_.ch2HarmonyKey,
            params_.ch2HarmonyScale,
            params_.ch2HarmonyInterval,
            params_.ch2FormantSemitones);

        const float mixAmt = params_.ch2HarmonyMix * ch2HarmonyGate_;
        const float ch2DryAmt = (mixAmt <= 0.5f) ? 1.0f : (1.0f - mixAmt) * 2.0f;
        const float ch2WetAmt = (mixAmt <= 0.5f) ? (mixAmt * 2.0f) : 1.0f;
        const float ch2Sig = vocalIn * ch2DryAmt + ch2HarmWet * ch2WetAmt;

        // CH3 Guitar Looper sourced from Input 2 (guitarIn)
        const float loopOut = looperDsp_.processSample(guitarIn);
        const float ch3Sig = loopOut * params_.ch3LoopLevel + guitarIn * params_.ch3ThruLevel;

        const float ch1Gain = params_.ch1Level * ch1GateGain_;
        const float ch2Gain = params_.ch2Level * ch2GateGain_;
        const float ch3Gain = ch3GateGain_;

        if (params_.outputMode == OutputMode::SplitLR) {
            // Split L/R: Left = Vocal (CH1 Delay + CH2 Harmony), Right = Guitar Looper (CH3)
            outL = (vocalIn * params_.ch1Dry + delayedL) * ch1Gain + ch2Sig * ch2Gain;
            outR = ch3Sig * ch3Gain;
        } else {
            float dryGL = 0.0f, dryGR = 0.0f;
            computeConstantPowerPan(params_.ch1Pan, dryGL, dryGR);
            const float dry1 = vocalIn * params_.ch1Dry;

            float mixL = dry1 * dryGL * ch1Gain;
            float mixR = dry1 * dryGR * ch1Gain;

            if (params_.stereoMode == StereoMode::PingPong) {
                const float p = std::clamp(params_.ch1Pan, -1.0f, 1.0f);
                const float spread = 1.0f - std::fabs(p);
                const float panTapL = std::clamp(p - spread, -1.0f, 1.0f);
                const float panTapR = std::clamp(p + spread, -1.0f, 1.0f);

                float lTapGL = 0.0f, lTapGR = 0.0f;
                float rTapGL = 0.0f, rTapGR = 0.0f;
                computeConstantPowerPan(panTapL, lTapGL, lTapGR);
                computeConstantPowerPan(panTapR, rTapGL, rTapGR);

                mixL += (delayedL * lTapGL + delayedR * rTapGL) * ch1Gain;
                mixR += (delayedL * lTapGR + delayedR * rTapGR) * ch1Gain;
            } else {
                mixL += delayedL * dryGL * ch1Gain;
                mixR += delayedL * dryGR * ch1Gain;
            }

            float ch2GL = 0.0f, ch2GR = 0.0f;
            computeConstantPowerPan(params_.ch2Pan, ch2GL, ch2GR);
            mixL += ch2Sig * ch2GL * ch2Gain;
            mixR += ch2Sig * ch2GR * ch2Gain;

            float ch3GL = 0.0f, ch3GR = 0.0f;
            computeConstantPowerPan(params_.ch3Pan, ch3GL, ch3GR);
            mixL += ch3Sig * ch3GL * ch3Gain;
            mixR += ch3Sig * ch3GR * ch3Gain;

            outL = mixL;
            outR = mixR;
        }
    }

private:
    void updateDelayTarget() {
        const float ms = computeDelayMs(params_.bpm, params_.noteDivision, params_.dotMode);
        const double samples = (static_cast<double>(ms) * 0.001) * sampleRate_;
        const double maxSafe = static_cast<double>(bufferSize_ > 8 ? bufferSize_ - 4 : 1);
        targetDelaySamples_ = std::clamp(samples, 1.0, maxSafe);

        const double glideSec = static_cast<double>(params_.glideMs) * 0.001;
        glideCoeff_ = 1.0 - std::exp(-1.0 / (std::max(0.001, glideSec) * sampleRate_));

        const float lpfOmega = 2.0f * kPi * params_.lpfHz / static_cast<float>(sampleRate_);
        lpfAlpha_ = std::clamp(lpfOmega / (lpfOmega + 1.0f), 0.001f, 0.999f);

        const float rc = 1.0f / (2.0f * kPi * params_.hpfHz);
        const float dt = 1.0f / static_cast<float>(sampleRate_);
        hpfAlpha_ = std::clamp(rc / (rc + dt), 0.001f, 0.9999f);

        inputGateCoeff_ = 1.0f - std::exp(-1.0f / (0.0015f * static_cast<float>(sampleRate_)));
    }

    float processFeedbackFilter(float input, float& hpfPrevIn, float& hpfState, float& lpfState) const {
        const float hpfOut = hpfAlpha_ * (hpfState + input - hpfPrevIn);
        hpfPrevIn = input;
        hpfState = hpfOut;

        lpfState += lpfAlpha_ * (hpfOut - lpfState);
        return std::tanh(lpfState * 0.95f) / 0.95f;
    }

    float readHermite(const std::vector<float>& buf, double delaySamples) const {
        const double readPos = static_cast<double>(writeIndex_) - delaySamples;
        double wrapped = std::fmod(readPos, static_cast<double>(bufferSize_));
        if (wrapped < 0.0) {
            wrapped += static_cast<double>(bufferSize_);
        }

        const std::size_t idx1 = static_cast<std::size_t>(wrapped) % bufferSize_;
        const float frac = static_cast<float>(wrapped - std::floor(wrapped));

        const std::size_t idx0 = (idx1 + bufferSize_ - 1) % bufferSize_;
        const std::size_t idx2 = (idx1 + 1) % bufferSize_;
        const std::size_t idx3 = (idx1 + 2) % bufferSize_;

        const float y0 = buf[idx0];
        const float y1 = buf[idx1];
        const float y2 = buf[idx2];
        const float y3 = buf[idx3];

        const float c0 = y1;
        const float c1 = 0.5f * (y2 - y0);
        const float c2 = y0 - 2.5f * y1 + 2.0f * y2 - 0.5f * y3;
        const float c3 = 0.5f * (y3 - y0) + 1.5f * (y1 - y2);

        return ((c3 * frac + c2) * frac + c1) * frac + c0;
    }

    static void computeConstantPowerPan(float pan, float& gainL, float& gainR) {
        const float p = std::clamp(pan, -1.0f, 1.0f);
        if (p <= -0.9999f) {
            gainL = 1.0f;
            gainR = 0.0f;
            return;
        }
        if (p >= 0.9999f) {
            gainL = 0.0f;
            gainR = 1.0f;
            return;
        }
        constexpr float kQuarterPi = 0.7853981633974483096f;
        const float angle = (p + 1.0f) * kQuarterPi;
        gainL = std::cos(angle);
        gainR = std::sin(angle);
    }

    double sampleRate_ = 44100.0;
    std::size_t bufferSize_ = 0;
    std::size_t writeIndex_ = 0;
    std::vector<float> bufferL_;
    std::vector<float> bufferR_;

    DelayParams params_{};
    double targetDelaySamples_ = 11025.0;
    double smoothedDelaySamples_ = 11025.0;
    double glideCoeff_ = 0.001;

    float lpfAlpha_ = 0.5f;
    float hpfAlpha_ = 0.99f;
    float lpfStateL_ = 0.0f;
    float lpfStateR_ = 0.0f;
    float hpfPrevInL_ = 0.0f;
    float hpfPrevInR_ = 0.0f;
    float hpfStateL_ = 0.0f;
    float hpfStateR_ = 0.0f;
    float inputGateGain_ = 1.0f;
    float ch1GateGain_ = 1.0f;
    float ch2GateGain_ = 1.0f;
    float ch3GateGain_ = 1.0f;
    float ch2HarmonyGate_ = 0.0f;
    float inputGateCoeff_ = 0.005f;
    VocalHarmonyDSP harmonyDsp_;
    GuitarLooperDSP looperDsp_;
};

} // namespace WsDelay
