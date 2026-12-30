// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
#ifndef DAW_BASS_TUNER_H
#define DAW_BASS_TUNER_H
#ifdef __cplusplus
extern "C" {
#endif
// Offline only: never call from the render callback. A zero Hz result means no reliable pitch.
typedef struct { double hz, confidence; } DAWBassPitch;
// The callback receives a provisional window and fraction; return zero to cancel.
typedef int (*DAWBassProgress)(DAWBassPitch, double, void *);
DAWBassPitch daw_bass_measure_progress(const float *left, const float *right, long frames,
                                      double rate, DAWBassProgress progress, void *context);
DAWBassPitch daw_bass_measure(const float *left, const float *right, long frames, double rate);
// Non-destructive pitch-synchronous overlap/add. Exactly frames samples per output channel.
// Returns zero for invalid arguments; input and output must not overlap.
int daw_bass_tune(const float *left, const float *right, long frames, double rate,
                  double sourceHz, double cents, float *outLeft, float *outRight);
#ifdef __cplusplus
}
#endif
#endif
