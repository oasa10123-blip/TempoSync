#ifndef DELAY_DSP_BRIDGE_H
#define DELAY_DSP_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct WsDelayDSPHandle WsDelayDSPHandle;

typedef struct {
    float bpm;
    int32_t noteDivision;       // 0=1/1 .. 5=1/32
    int32_t dotMode;            // 0=Normal, 1=Dotted, 2=Triplet
    float feedback;             // 0.0 .. 0.95
    float lpfHz;                // 500 .. 18000
    float hpfHz;                // 20 .. 1000
    int32_t stereoMode;         // 0=Stereo, 1=PingPong
    float glideMs;              // 5 .. 250
    bool inputMute;
    float ch1Dry;               // 0.0 .. 1.0
    float ch1Level;             // 0.0 .. 1.0
    float ch2Level;             // 0.0 .. 1.0
    float ch1Pan;               // -1.0 .. +1.0
    float ch2Pan;               // -1.0 .. +1.0
    bool ch1Mute;
    bool ch2Mute;
    int32_t outputMode;         // 0=SplitLR (Vocal L / Guitar R), 1=PanMix
    bool ch2HarmonyEnabled;
    int32_t ch2HarmonyKey;      // 0=C .. 11=B
    int32_t ch2HarmonyScale;    // 0=Major, 1=Minor
    int32_t ch2HarmonyInterval; // 0=-8ve, 1=-5th, 2=-3rd, 3=+3rd, 4=+5th, 5=+8ve
    float ch2FormantSemitones;  // -12.0 .. +12.0
    float ch2HarmonyMix;        // 0.0 .. 1.0
    // CH3 Guitar Looper (Input 2)
    float ch3LoopLevel;         // 0.0 .. 1.0
    float ch3ThruLevel;         // 0.0 .. 1.0
    float ch3Pan;               // -1.0 .. +1.0
    bool ch3Mute;
    int32_t looperCommand;      // 0=None, 1=Rec, 2=Play, 3=Stop, 4=Dub, 5=Reset
    uint32_t looperCommandSeq;  // Increments on each new command trigger
} WsDelayCParams;

WsDelayDSPHandle* wsdelay_create(void);
void wsdelay_destroy(WsDelayDSPHandle* handle);
void wsdelay_prepare(WsDelayDSPHandle* handle, double sampleRate);
void wsdelay_reset(WsDelayDSPHandle* handle);
void wsdelay_set_params(WsDelayDSPHandle* handle, WsDelayCParams params);
void wsdelay_process_stereo(
    WsDelayDSPHandle* handle,
    const float* inL,
    const float* inR,
    float* outL,
    float* outR,
    int32_t frameCount,
    bool bypass
);
float wsdelay_get_current_delay_ms(const WsDelayDSPHandle* handle);
float wsdelay_get_detected_midi(const WsDelayDSPHandle* handle);
int32_t wsdelay_get_looper_state(const WsDelayDSPHandle* handle); // 0=Empty, 1=Rec, 2=Play, 3=Dub, 4=Stopped
float wsdelay_get_loop_length_seconds(const WsDelayDSPHandle* handle);
float wsdelay_get_loop_progress(const WsDelayDSPHandle* handle);

#ifdef __cplusplus
}
#endif

#endif // DELAY_DSP_BRIDGE_H
