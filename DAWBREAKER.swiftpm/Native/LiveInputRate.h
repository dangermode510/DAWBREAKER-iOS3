// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
#ifndef DAW_LIVE_INPUT_RATE_H
#define DAW_LIVE_INPUT_RATE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// A streaming stereo SRC. Creation/destruction ONLY while the device is stopped.
// Process at most 256 input frames at a time. Output capacity is 3073 frames (8 -> 96 kHz).
typedef struct DAWLiveInputRate DAWLiveInputRate;
DAWLiveInputRate *daw_live_input_create(double inputRate, double outputRate);
void daw_live_input_destroy(DAWLiveInputRate *state);
int32_t daw_live_input_process(DAWLiveInputRate *state, const float *left, const float *right,
                              int32_t leftStride, int32_t rightStride, int32_t frames,
                              float *outL, float *outR);
#ifdef __cplusplus
}
#endif
#endif
