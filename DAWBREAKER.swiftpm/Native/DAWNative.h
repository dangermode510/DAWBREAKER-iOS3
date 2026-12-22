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

#ifndef __cplusplus
#include <stdbool.h>
#endif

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

/// DAWBiquadPair (Engine/DSPKit.swift): the pairs stored side by side at `pairs` (72 bytes each: a
/// DAWBiquad, then the SIMD2 history x1 x2 y1 y2) whose bit is set in `mask` (bit 0 = first pair),
/// one after another in index order, over both channels of `n` samples in place.
void daw_biquad_pair_cascade(void *pairs, unsigned long mask, float *left, float *right, long n);

/// PrismSection (Engine/PrismEQDSP.swift): `count` sections stored side by side (36 bytes each:
/// Bool firstOrder, g k a1 a2 a3 m0 m1 m2), one after another over `x` in place. `lanes`: one
/// PrismSection.Lane (ic1, ic2) per section.
void daw_svf_cascade(const void *sections, long count, float *x, long n, void *lanes);

/// The same over both channels: `lanesLeft` / `lanesRight` hold each channel's lanes.
void daw_svf_cascade2(const void *sections, long count, float *left, float *right, long n,
                      void *lanesLeft, void *lanesRight);

// MARK: Mixer channel strip (Native/MixerStrip.cpp)

/// SmoothedValue's state (Engine/AudioProcessor.swift), copied in and out once per block.
typedef struct DAWGlide {
    float current;
    float target;
    float coefficient;
    bool settled;
} DAWGlide;

/// The parts of ChannelTelemetry the fader stage feeds (Engine/Telemetry.swift).
typedef struct DAWStripMeter {
    float prePeakLeft, prePeakRight;
    float peakLeft, peakRight;
    float sumSquares, sumSquaresLeft, sumSquaresRight;
    long sampleCount;
} DAWStripMeter;

/// Pan law for `daw_strip_fader_pan`.
enum {
    DAW_PAN_NONE = 0,            // pan bypassed (immersive placement): fader and mute only
    DAW_PAN_BALANCE_REST = 1,    // Balance, pan settled: the law once per block
    DAW_PAN_BALANCE_MOVING = 2,  // Balance, pan gliding: the law every sample
    DAW_PAN_STEREO = 3           // Stereo Pan: each side at pan ∓ width, constant power
};

/// Input trim: `l`, `r` × the trim glide, every sample.
void daw_strip_trim(float *l, float *r, long frames, DAWGlide *trim);

/// Fader × mute/solo (`fader` × `audible`, each stepped every sample) and pan, in place, with
/// the pre- and post-fader meters. `ramp`, when not null, gets the fader × mute gain of every
/// sample (the Post Fader sends read it). `width` is only stepped by DAW_PAN_STEREO and `pan`
/// only by DAW_PAN_STEREO and DAW_PAN_BALANCE_MOVING.
void daw_strip_fader_pan(float *l, float *r, long frames, int mode,
                         DAWGlide *fader, DAWGlide *audible, DAWGlide *pan, DAWGlide *width,
                         float *ramp, DAWStripMeter *meter);

/// An aux send while its level glides: `tl`, `tr` += (`l`, `r`) × level × `open` × (`ramp[i]`
/// when not null, else `scale`).
void daw_send_add(const float *l, const float *r, float *tl, float *tr, long frames,
                  DAWGlide *level, float open, const float *ramp, float scale);

// MARK: Saturation stages at the 2x rate (Native/Saturation.cpp)
//
// The filters below are DSPKit's structs (Engine/DSPKit.swift), copied in and out once per
// chunk by their Swift owners (`native`). Each kernel runs one channel's 2x buffer `x2` in
// place: 2 × `frames` samples; the per-frame arrays hold one value per base-rate frame (the
// glides and ramps the Swift code worked out ahead, so both 2x samples of a frame share it).

/// DAWBiquad: coefficients and the direct-form-I state.
typedef struct { float b0, b1, b2, a1, a2, x1, x2, y1, y2; } daw_biquad;
/// DAWOnePole: pole and state.
typedef struct { float a, z; } daw_onepole;
/// DCBlocker: last input, last output, pole.
typedef struct { float x1, y1, r; } daw_dcblock;

/// TAPE CASSETTE's tape: pre-emphasis, drive / headroom into the soft transfer, de-emphasis.
void daw_tape_2x(daw_biquad *pre, daw_biquad *de, const float *drive, const float *headroom,
                 float *x2, long frames);

/// DISTORTION's op-amp stage: input coupling, gain into the gain-bandwidth pole, rails, the
/// diodes (`hard`: silicon, else LEDs) shifted by `bias`, then TONE.
void daw_distortion_2x(daw_onepole *inHP, daw_onepole *gbw, daw_onepole *tone,
                       const float *gain, const float *bias, int hard, float *x2, long frames);

/// OVERSCREAM's clipper: coupling, the 720 Hz leg's gain into the feedback diodes, the 51 pF
/// roll-off, the clean path summed back.
void daw_overscream_2x(daw_onepole *inHP, daw_onepole *hp720, daw_onepole *fbLP,
                       const float *gain, float *x2, long frames);

/// SAT-X's three bands: two LR4 splits (`x1`, `x2`: lp1, lp2, hp1, hp2 each), the low band's
/// allpass (`ap`: four more), each band's drive into MODE (0 TUBE, 1 TAPE, 2 TRANS), the DC
/// blockers (`dc`: low, mid, high). TUBE sits at `tubeBias`, `tubeLevel` = the triode there.
void daw_satx_2x(daw_biquad *x1, daw_biquad *x2f, daw_biquad *ap, daw_dcblock *dc,
                 const float *lo, const float *mid, const float *hi, int mode, float tubeBias,
                 float tubeLevel, float *x2, long frames);

// MARK: Vintage EQ circuits and amplifiers (Native/VintageAnalog.cpp)
//
// One channel, `count` samples in place. The Swift owners (Engine/VintageEQDSP.swift) keep the
// state and hand it over a chunk at a time.

/// VintageCircuit: a passive network solved every sample by nodal analysis. `kind` per part:
/// 0 resistor, 1 capacitor, 2 inductor; `a` / `b` its nodes (0 ground, 1 input). `inverse`
/// (unknowns²), `fromInput` (unknowns), `conductance` (parts) as rebuilt by Swift; `rhs`
/// (unknowns) and `solved` (nodes) are scratch; `lastV` / `lastI` (2 × parts) the per-channel
/// history. Output: Float(voltage on node `out` × `scale`).
typedef struct {
    long unknowns, parts;
    const int *kind, *a, *b;
    const double *conductance, *inverse, *fromInput;
    double *rhs, *solved, *lastV, *lastI;
} daw_circuit;
void daw_circuit_run(const daw_circuit *c, long channel, long out, double scale, float *x, long count);

/// VintageGraphicNetwork: ten bridged-T bands in one network. Arrays of 10 (`s1`, `s2`: 2 × 10,
/// per channel); `inSide` the input side's admittance sum.
void daw_graphic_run(const double *wiper, const double *b0, const double *a1, const double *a2,
                     double *s1, double *s2, double inSide, long channel, float *x, long count);

/// VintageStage: an amplifier's curve and its coupling.
typedef struct { float even, odd, ceiling, dc, dcK; } daw_stage;
/// VintageTransformer: flux saturation, top roll-off, low corner.
typedef struct { float flux, fluxK, hfState, hfK, dc, dcR, drive, amount; } daw_transformer;

/// x = stage(x).
void daw_stage_run(daw_stage *st, float *x, long count);
/// x = transformer(stage(x)).
void daw_stage_transformer_run(daw_stage *st, daw_transformer *xf, float *x, long count);

// MARK: MIC CHECK's DRIVE (Native/MicDrive.cpp)

/// The drive stage's state, both sides ([0] left, [1] right): last input to the curve and its
/// integral, the iron's low-pass, the colour's DC blocker; the body's bias and iron (glided to
/// `bodyBias` / `bodyIron`) and the curve's numbers at that bias.
typedef struct {
    float lastU[2], lastF[2], ironZ[2], dcIn[2], dcOut[2];
    float ironA, dcR, bias, biasF, biasF0, biasSlope, iron, bodyBias, bodyIron, bodyGlide;
} daw_mic_drive;
/// The curve's numbers for the bias now; the integral at the last input follows it.
void daw_mic_shaped(daw_mic_drive *d);
/// `frames` base-rate frames of both sides at twice the rate (`l2`, `r2`: 2 × `frames`, in
/// place) through DRIVE with the per-frame `gain`; adds the colour's and the signal's power to
/// `sumC` / `sumS`.
void daw_mic_colour(daw_mic_drive *d, const float *gain, float *l2, float *r2, long frames, float *sumC, float *sumS);

#ifdef __cplusplus
}
#endif

#endif
