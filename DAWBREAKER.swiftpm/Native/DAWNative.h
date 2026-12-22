// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// DAWBREAKER's native audio core: the C interface Swift sees (the Xcode build's bridging header).
//
// Rules for everything behind this header (docs/ARCHITECTURE_MIGRATION.md):
// - Called from the audio thread a block at a time, never per sample.
// - No allocation, no locks, no exceptions, no I/O. State lives in memory the Swift owner
//   allocated once; these functions only read and write it.
// - Sample for sample the same as the Swift kernel it replaces (floating-point contraction off,
//   the same operation order). tools/native/check.sh proves it on every change.
//
// Swift Playgrounds on iPad compiles Swift only, so Package.swift leaves this folder out and the
// Swift kernels stay the reference; the Xcode build compiles it and defines DAW_NATIVE.

#ifndef DAW_NATIVE_H
#define DAW_NATIVE_H

#include <stdbool.h>

/// Four floats / words side by side (Swift sees SIMD4<Float> / SIMD4<UInt32>).
typedef float daw_f4 __attribute__((ext_vector_type(4)));
typedef unsigned int daw_u4 __attribute__((ext_vector_type(4)));

#ifdef __cplusplus
extern "C" {
#endif

/// Oversampler2x (Engine/DSPKit.swift), 47-tap half-band FIR, 12 distinct outer taps.
/// `coef`: the 12 outer taps. `ring`: the base-rate ring (2 × 24 floats, stored twice).
/// `index`: its write position. `x`: `count` base-rate samples in. `out2x`: 2 × `count` out.
void daw_os2x_upsample(const float *coef, float *ring, long *index,
                       const float *x, float *out2x, long count);

/// `ring`: the 2x-rate ring (2 × 47 floats, stored twice). `in2x`: 2 × `count` samples in.
/// `y`: `count` base-rate samples out (23 base samples of latency).
void daw_os2x_downsample(const float *coef, float *ring, long *index,
                         const float *in2x, float *y, long count);

/// Q-Sampler (Engine/QuickSamplerDSP.swift): one ADSR's running state.
/// `stage`: 0 idle, 1 attack, 2 decay, 3 sustain, 4 release.
typedef struct {
    long stage;
    double level;
} DAWQSEnv;

/// One ADSR's shape for a stretch: attack seconds, sustain level, and the per-sample decay and
/// release steps (`QSEnvSteps`).
typedef struct {
    double attack, sustain, decayStep, releaseStep;
} DAWQSEnvShape;

/// One Q-Sampler voice's sample-rate state, kept on the voice between calls.
typedef struct {
    double pos, dir, time, grainPhase;
    DAWQSEnv amp, fenv;
    double svf[8];      // stage 1 L (s1, s2), R; stage 2 L, R
    double pad[4];      // a Hot Cue pad's own filter: L (s1, s2), R
    long kill, killLength;
} DAWQSVoiceState;

/// What one voice plays over one control stretch (16 frames at most): everything the Swift
/// control-rate code worked out for it. Pointers are borrowed for the call.
typedef struct {
    const float *left, *right;       // the sample
    long last;                       // its last frame
    double dt;
    DAWQSEnvShape ampEnv, filterEnv;
    long gate, oneShot;
    // Reading: tape or grains, the region, the loop.
    double increment, timeSpeed;
    long tape, grainFrames;
    const float *grainWindow;
    long grainWindowSize;
    long regionStart, regionEnd;
    long looping, forwardLoop, reverse;
    long loopStart, loopEnd, crossfade, equalPower;
    long fadeIn, fadeOut, fadesOut;
    // Freeze: per frame, the frozen stream's share and its samples (NULL: no Freeze), and from
    // where on the voice is held (travel ≥ meltStart).
    const float *melt, *stillLeft, *stillRight;
    long freezeReverse;
    double meltStart;
    // Filter (TPT state-variable; type as QSFilterType: 0 LP12 lush, 1 LP24, 2 HP12, 3 HP24, 4 BP12, 5 notch).
    long filterOn, filterType;
    double drive, driveGain, driveNorm;
    double a1, a2, a3, k, b1, b2, b3, k2;
    long padFilter;                  // 0 off, 1 low-pass, 2 high-pass
    double pa1, pa2, pa3;
    // Level and pan, ramped sample by sample.
    double volumeMod;
    float level, dLevel, gainLeft, gainRight, dLeft, dRight;
} DAWQSStretch;

/// Renders frames [from, to) of one voice, adding into `outL` / `outR`. Returns 1 while the voice
/// still sounds, 0 when it ended inside the stretch.
long daw_qs_voice_run(const DAWQSStretch *s, DAWQSVoiceState *v, float *outL, float *outR,
                      long from, long to);

/// MS26: the 5 audio-rate destinations (PWM A, PWM B, DRIVE, AMP, PAN) x 4 audio-rate sources
/// (OSC A, OSC B, NOISE, ESP OUT), one lane per voice.
typedef struct {
    daw_f4 pwmA[4], pwmB[4], drive[4], amp[4], pan[4];
} DAWMS26Cords;

/// MS26: up to four voices' audio-rate state and this stretch's controls, one lane each
/// (Swift: `MS26LaneGroup`, Stock/MS26/MSMS26VoiceLanes.swift; the control tick fills it).
typedef struct {
    // Running state.
    daw_f4 phase1, phase2, hp1, hp2, lp1, lp2, lastA, lastB;
    daw_u4 noise;
    daw_f4 feedback, listen, follow, peak;
    // This stretch: start values and per-sample steps, or held values.
    daw_f4 dt1, dt2, inverseDt1, inverseDt2;
    daw_f4 pwA, pwAStep, pwB, pwBStep, drive, driveStep, amp, ampStep, pan, panStep, fade, fadeStep;
    daw_f4 hpG, hpGStep, hpA1, hpA1Step, hpA2, hpA2Step, hpK, hpDrive, hpOut;
    daw_f4 lpG, lpGStep, lpA1, lpA1Step, lpA2, lpA2Step, lpK, lpDrive, lpOut;
    daw_f4 level1, level2, ringLevel, noiseLevel, extLevel, gain, velocity;
    daw_f4 listenTarget, listenGlide, espGain, followScale, followAttack, followRelease;
    DAWMS26Cords cords;
    // The same for every lane: the waves (0 saw, 1 square, 2 triangle,
    // 6 arc table, 7 edge table: OscWave raw values) and their switches; and what any lane needs this stretch.
    long wave1Index, wave2Index;
    bool noiseWave1, ring2, everyWave;
    bool noiseOn, cordsOn, driveOn, espOn, panOn, fadeOn;
} DAWMS26Group;

/// Renders `n` samples (one control stretch) of the group and adds the lanes' sum into
/// `left` / `right` (mono into both when PAN isn't patched). `arc` / `edge`: the two 256-sample
/// wavetables.
void daw_ms26_run(DAWMS26Group *g, long n, const float *arc, const float *edge,
                  double *left, double *right);

#ifdef __cplusplus
}
#endif

#endif
