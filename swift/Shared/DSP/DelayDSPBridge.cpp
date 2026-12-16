#include "DelayDSPBridge.h"
#include "DelayDSP.hpp"

#include <algorithm>
#include <new>

struct WsDelayDSPHandle {
    WsDelay::StereoDelayDSP dsp;
    uint32_t lastLooperCmdSeq = 0;
};

WsDelayDSPHandle* wsdelay_create(void) {
    return new (std::nothrow) WsDelayDSPHandle();
}

void wsdelay_destroy(WsDelayDSPHandle* handle) {
    delete handle;
}

void wsdelay_prepare(WsDelayDSPHandle* handle, double sampleRate) {
    if (!handle) return;
    handle->dsp.prepare(sampleRate);
}

void wsdelay_reset(WsDelayDSPHandle* handle) {
    if (!handle) return;
    handle->dsp.reset();
}

void wsdelay_set_params(WsDelayDSPHandle* handle, WsDelayCParams cParams) {
    if (!handle) return;
    WsDelay::DelayParams p;
    p.bpm = cParams.bpm;
    p.noteDivision = static_cast<WsDelay::NoteDivision>(std::clamp<int>(cParams.noteDivision, 0, 5));
    p.dotMode = static_cast<WsDelay::DotMode>(std::clamp<int>(cParams.dotMode, 0, 2));
    p.feedback = cParams.feedback;
    p.lpfHz = cParams.lpfHz;
    p.hpfHz = cParams.hpfHz;
    p.stereoMode = (cParams.stereoMode == 1) ? WsDelay::StereoMode::PingPong : WsDelay::StereoMode::Stereo;
    p.glideMs = cParams.glideMs;
    p.inputMute = cParams.inputMute;
    p.ch1Dry = cParams.ch1Dry;
    p.ch1Level = cParams.ch1Level;
    p.ch2Level = cParams.ch2Level;
    p.ch1Pan = cParams.ch1Pan;
    p.ch2Pan = cParams.ch2Pan;
    p.ch1Mute = cParams.ch1Mute;
    p.ch2Mute = cParams.ch2Mute;
    p.outputMode = (cParams.outputMode == 1) ? WsDelay::OutputMode::PanMix : WsDelay::OutputMode::SplitLR;
    p.ch2HarmonyEnabled = cParams.ch2HarmonyEnabled;
    p.ch2HarmonyKey = ((cParams.ch2HarmonyKey % 12) + 12) % 12;
    p.ch2HarmonyScale = (cParams.ch2HarmonyScale == 1) ? WsDelay::HarmonyScale::Minor : WsDelay::HarmonyScale::Major;
    p.ch2HarmonyInterval = static_cast<WsDelay::HarmonyInterval>(std::clamp<int>(cParams.ch2HarmonyInterval, 0, 5));
    p.ch2FormantSemitones = cParams.ch2FormantSemitones;
    p.ch2HarmonyMix = cParams.ch2HarmonyMix;
    p.ch3LoopLevel = cParams.ch3LoopLevel;
    p.ch3ThruLevel = cParams.ch3ThruLevel;
    p.ch3Pan = cParams.ch3Pan;
    p.ch3Mute = cParams.ch3Mute;
    handle->dsp.setParameters(p);

    if (cParams.looperCommandSeq != handle->lastLooperCmdSeq) {
        handle->lastLooperCmdSeq = cParams.looperCommandSeq;
        if (cParams.looperCommand >= 1 && cParams.looperCommand <= 5) {
            handle->dsp.triggerLooperCommand(static_cast<WsDelay::LooperCommand>(cParams.looperCommand));
        }
    }
}

void wsdelay_process_stereo(
    WsDelayDSPHandle* handle,
    const float* inL,
    const float* inR,
    float* outL,
    float* outR,
    int32_t frameCount,
    bool bypass
) {
    if (!handle || !outL || !outR || frameCount <= 0) return;

    if (bypass) {
        for (int32_t i = 0; i < frameCount; ++i) {
            outL[i] = inL ? inL[i] : 0.0f;
            outR[i] = inR ? inR[i] : 0.0f;
        }
        return;
    }

    for (int32_t i = 0; i < frameCount; ++i) {
        const float l = inL ? inL[i] : 0.0f;
        const float r = inR ? inR[i] : 0.0f;
        float ol = 0.0f;
        float or_ = 0.0f;
        handle->dsp.processSample(l, r, ol, or_);
        outL[i] = ol;
        outR[i] = or_;
    }
}

float wsdelay_get_current_delay_ms(const WsDelayDSPHandle* handle) {
    if (!handle) return 0.0f;
    return handle->dsp.getCurrentDelayMs();
}

float wsdelay_get_detected_midi(const WsDelayDSPHandle* handle) {
    if (!handle) return 57.0f;
    return handle->dsp.getLastDetectedMidi();
}

int32_t wsdelay_get_looper_state(const WsDelayDSPHandle* handle) {
    if (!handle) return 0;
    return handle->dsp.getLooperState();
}

float wsdelay_get_loop_length_seconds(const WsDelayDSPHandle* handle) {
    if (!handle) return 0.0f;
    return handle->dsp.getLoopLengthSeconds();
}

float wsdelay_get_loop_progress(const WsDelayDSPHandle* handle) {
    if (!handle) return 0.0f;
    return handle->dsp.getLoopProgress();
}
