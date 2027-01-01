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

#include "BassTuner.h"
#include "LiveInputRate.h"

#ifndef __cplusplus
#include <stdbool.h>
#endif

/// Four floats / words side by side (Swift sees SIMD4<Float> / SIMD4<UInt32>).
typedef float daw_f4 __attribute__((ext_vector_type(4)));
typedef unsigned int daw_u4 __attribute__((ext_vector_type(4)));
/// Two floats / doubles side by side: both channels of a stereo pair (Swift sees SIMD2<Float> /
/// SIMD2<Double>).
typedef float daw_f2 __attribute__((ext_vector_type(2)));
typedef double daw_d2 __attribute__((ext_vector_type(2)));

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
    // Most recent contribution of this voice, for a bounded declick if its immutable
    // source is no longer published. No old buffer pointer or ownership is needed.
    float lastOutLeft, lastOutRight;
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
/// (Native/MS26Control.cpp builds it for each render call; the control tick fills it).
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

// MARK: MS26 voice control (Native/MS26Control.cpp)

/// MS26 patch-bay jack numbers the control code reads (Swift `MS26Jack` raw values; the MS26
/// self-test checks they match). Each input jack takes up to 4 cords.
enum {
    DAW_MS26_JACKS = 50, DAW_MS26_CORDS_PER_INPUT = 4,
    DAW_MS26_HPF = 3, DAW_MS26_LPF = 4, DAW_MS26_INITIAL_GAIN = 5, DAW_MS26_MG_TRIANGLE = 6,
    DAW_MS26_EG1_OUT = 11, DAW_MS26_EG1_TRIGGER = 13, DAW_MS26_KEYBOARD_CV = 16, DAW_MS26_TRIGGER = 17,
    DAW_MS26_KEYBOARD_TRIGGER = 18, DAW_MS26_WHITE_NOISE = 24, DAW_MS26_WHEEL = 25, DAW_MS26_ESP_AMP = 30,
    DAW_MS26_ESP_ENVELOPE = 33, DAW_MS26_PWM_A = 35, DAW_MS26_PWM_B = 36, DAW_MS26_OSC_A_OUT = 37,
    DAW_MS26_OSC_B_OUT = 38, DAW_MS26_EG2_OUT = 39, DAW_MS26_SEQ_CV = 40, DAW_MS26_VELOCITY_OUT = 41,
    DAW_MS26_AFTERTOUCH_OUT = 42, DAW_MS26_RANDOM_OUT = 43, DAW_MS26_PITCH_A = 44, DAW_MS26_PITCH_B = 45,
    DAW_MS26_HP_RES = 46, DAW_MS26_LP_RES = 47, DAW_MS26_DRIVE_IN = 48, DAW_MS26_PAN_IN = 49
};

/// MS26 modulation depths (Swift: `MS26Voice.maxPitchModSemitones` and the rest): a full-depth
/// cord into a PITCH jack moves it this many semitones, into a CUTOFF jack this many octaves;
/// ENV AMT at 10 opens the low-pass this many octaves at ENV 2's peak.
enum {
    DAW_MS26_MAX_PITCH_MOD_SEMITONES = 24, DAW_MS26_MAX_FILTER_MOD_OCTAVES = 4,
    DAW_MS26_ENVELOPE_FILTER_OCTAVES = 6
};

/// One MS26 envelope (ENV 1 / ENV 2). `stage`: 0 idle, 1 delay, 2 attack, 3 decay, 4 sustain,
/// 5 release. Times in seconds, levels 0...1; the rest is worked out from them.
typedef struct {
    long stage;
    double level, sampleRate;
    double delay, hold, delayRemaining, holdRemaining;
    double attack, decay, sustain, release;
    double sustainTime;                 // 30 or more holds the sustain level forever
    bool loopEnabled, triggerMode, snappy, gateHeld;
    double cachedAttack, cachedDecay, cachedRelease, cachedRate;
    bool cachedSnappy;
    double attackRate, decayRate, releaseRate;
    double cachedSustainTime, sustainFadeRate;
    double sustainGlide;                // per sample, while SUSTAIN glides to a moved level
    long stretchFrames;                 // the stretch the two below were worked out for
    double sustainFadeStretch, sustainGlideStretch;
} DAWMS26Env;

/// A filter's coefficients for the four-lane state-variable filter, worked out again only when
/// its cutoff or resonance moves.
typedef struct {
    double cutoff, resonance;
    float g, k, a1, a2, drive, outputGain;
} DAWMS26Filter;

/// One MS26 voice: the knob values it plays, its cords, and everything that moves (envelopes,
/// LFO, glide, smoothing, the audio-rate state lent to a lane while it renders). Owned by the
/// Swift `MS26Voice` (Stock/MS26/MSMS26DSP.swift), which sets the knobs and cords; the native
/// core moves it on.
typedef struct {
    double sampleRate;
    DAWMS26Env eg1, eg2;                // ENV 1 (AMP), ENV 2 (MOD)
    double lfoPhase;
    unsigned long long noiseState;
    double targetFreqHz, currentFreqHz;
    // Knobs.
    long wave1, wave2;                  // OscWave raw values
    bool noiseWave1, ring2, everyWave;
    double vco2DetuneSemis, ringModDepth, noiseLevel;
    double hpfCutoff, hpfPeak, lpfCutoff, lpfPeak, lfoRateHz;
    double vco1Level, vco2Level, masterTuneSemis, portamentoTime, vco1Octave, vco2Octave;
    double masterVolume, initialGain;
    double vco1PulseWidth, vco2PulseWidth, vco1PWMAmount, vco2PWMAmount;
    long vco1PWMSource, vco2PWMSource;
    double mgShape, fmMG, fmEG, hpfMG, hpfEG, lpfMG, lpfEG;
    double espGain, espThreshold, espAttackCoeff, espReleaseCoeff;
    double extLevel, keyTrack, filterDrive;
    long lfoWave;                       // 0 sine, 1 triangle, 2 square, 3 saw
    double lfoFade, lfoFadeStep;
    bool lfoRetrig;
    double followSensitivity, followOutput, followListenGlide;
    bool followGateOn;
    double patch[16];                   // the legacy modulation matrix, [source * 4 + destination]
    bool legacyNoiseModActive, legacyPatchActive;
    // Cords: [jack * 4 + slot] = source jack (-1 = none) and depth; the audio-rate cords
    // (destination PWM A, PWM B, DRIVE, AMP, PAN x source OSC A, OSC B, NOISE, ESP OUT).
    long cordSource[DAW_MS26_JACKS * DAW_MS26_CORDS_PER_INPUT];
    double cordAmount[DAW_MS26_JACKS * DAW_MS26_CORDS_PER_INPUT];
    float audioCord[20];
    bool audioCordsOn, audioCordsNoise;
    unsigned long long patchedInputs;   // bit n: input jack n has a cord
    bool anyOutputUsed, usesKeyboardCV, usesWheel, controlNoiseNeeded;
    bool patchedTrigger, patchedEg1Trigger, patchedPanIn;
    bool fineControl, routingActive, espProcessingEnabled, noiseAlwaysNeeded;
    double outputs[DAW_MS26_JACKS];     // every output jack's value as of the last control tick
    // Performance.
    bool keyboardGate, previousEG1Gate, previousEG2Gate, active, sounded;
    bool eg1Loop, eg1TriggerMode, eg2Snappy;
    double controlWheel, sequencePitchSemis, sequenceFilterMod, sequenceMotion;
    double midiVelocity, midiPitchBendSemis, midiModWheel, midiAftertouch;
    // Moving.
    double espEnvelope, lfoFadeGain, randomHeld, followInputPeak;
    float followListen, followFeedback;
    long restrikeStage;                 // FOLLOW GATE: 0 waiting, 1 above THRESHOLD, 2 dipped below
    double cachedKeyTrackOctaves, cachedTuneSemis, cachedTuneRatio;
    double cachedGlideTime, cachedGlideStretch;
    long cachedGlideFrames;
    // The last argument and result of each 2^x the tick takes (OSC A, OSC B, HP, LP cutoff) and of
    // KB TRACK's log2: held controls don't work them out again.
    double exp2Arg[4], exp2Value[4];
    double keyTrackFrequency, keyTrackLog;
    double smHPF, smLPF, smHPk, smLPk, smV1, smV2, smMaster, smNoise, smRing, smInit, smDrive;
    long smoothFrames;
    double smoothStretch;
    float phase1, phase2, highState1, highState2, lowState1, lowState2, lastA, lastB;
    unsigned int laneNoise;
    DAWMS26Filter hp, lp;
    float nowPWA, nowPWB, nowDrive, nowAmp, nowPan;
    float nowHPG, nowHPA1, nowHPA2, nowLPG, nowLPA1, nowLPA2;
    bool primed;
    long fadeFrames, fadeLength;        // steal fade: frames left (-1 = not fading) and length
} DAWMS26Voice;

/// A voice as MS26Voice() starts it.
void daw_ms26_voice_init(DAWMS26Voice *v);
/// Every moving part back where a fresh voice starts; knobs, cords and sample rate stay.
void daw_ms26_voice_restart(DAWMS26Voice *v);
void daw_ms26_set_sample_rate(DAWMS26Voice *v, double rate);
/// After `cordSource` / `cordAmount` change: works out which jacks are patched, the audio-rate
/// cords and the control rate from them.
void daw_ms26_cords_changed(DAWMS26Voice *v);
/// Every smoothed control straight to its knob (used while the voice is silent).
void daw_ms26_snap_smoothing(DAWMS26Voice *v);
/// Once per render block, after the knobs and cords are set.
void daw_ms26_prepare_block(DAWMS26Voice *v);
void daw_ms26_note_on(DAWMS26Voice *v, double freqHz, double velocity);
/// Another key in legato: the pitch moves, the envelopes don't start again.
void daw_ms26_retune(DAWMS26Voice *v, double freqHz, double velocity);
void daw_ms26_note_off(DAWMS26Voice *v);

/// Renders frames [start, end) of `count` voices (1...4, all the same waves and control rate) and
/// adds them into `left` / `right`: a control tick every `stretch` frames (envelopes, LFO, glide,
/// cords, pitch, filters), then that stretch's audio four voices at a time (`daw_ms26_run`).
void daw_ms26_render(DAWMS26Voice *const *voices, long count, long start, long end, long stretch,
                     bool panOn, const float *arc, const float *edge, double *left, double *right);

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

// MARK: Shared filter state

/// DAWBiquad: coefficients and the direct-form-I state (mono).
typedef struct { float b0, b1, b2, a1, a2, x1, x2, y1, y2; } daw_biquad;

// MARK: Tube amps (Native/Amps.cpp)

/// A biquad on both channels of a stereo pair: DAWBiquad's coefficients (set by
/// `DAWBiquad.set`, Engine/DSPKit.swift), then the left/right direct-form-I history.
typedef struct DAWBiquadLanes {
    float b0, b1, b2, a1, a2;
    daw_f2 x1, x2, y1, y2;
} DAWBiquadLanes;

/// One preamp triode on both channels (TriodeStage, Catalog/Modules/FXKit.swift): coupling
/// high-pass, gain, the tube's curve with its bias shift, Miller low-pass, DC blocker.
typedef struct DAWTriode {
    float hpPole, lpPole, gain, dcPole;
    daw_f2 hp, lp, dcIn, dcOut, bias, operatingPoint, biasCurve;
    long exactIn;
} DAWTriode;

/// The passive three-knob tone stack (ToneStack, FXKit.swift): a third-order section in Double.
typedef struct DAWToneStack {
    double b0, b1, b2, b3, a1, a2, a3;
    daw_d2 z1, z2, z3;
} DAWToneStack;

/// The 2x-rate half of the tube-amp engine (TubeAmpCore, Catalog/Modules/FXAmps.swift): the
/// triodes, the tone stack, the push-pull power stage with supply sag, the transformer's top end.
/// `gainNow` / `topNow`: GAIN and MASTER × drive as they play (negative: take the target at once).
typedef struct DAWTubeAmp {
    DAWTriode s1, s2, s3, s4;
    DAWToneStack stack;
    DAWBiquadLanes xLP;
    daw_f2 sagEnv;
    long stages;
    float gainPot, topTarget, sagDepth, sagAttack, sagRelease, glide;
    float gainNow, topNow;
} DAWTubeAmp;

/// `n` 2x-rate samples of both channels (`wl`, `wr`) through the amp, in place.
void daw_tube_amp_run(DAWTubeAmp *a, float *wl, float *wr, long n);

/// SVT CLASSIC's 2x-rate engine (SVTClassicModule.Core): input high-pass, two triodes, the
/// head's six EQ sections, the push-pull stage with sag, the transformer's low-pass.
typedef struct DAWBassAmp {
    DAWBiquadLanes inHP;
    DAWTriode s1, s2;
    DAWBiquadLanes eq[6];   // bass, mid, treble, ULTRA LO, ULTRA LO scoop, ULTRA HI
    DAWBiquadLanes xLP;
    daw_f2 sag;
    float gainPot, drive, glide;
    float gainNow, driveNow;
} DAWBassAmp;

void daw_bass_amp_run(DAWBassAmp *a, float *wl, float *wr, long n);

/// PRE AMP's 2x-rate engine (PreAmpModule.Core): high pass (two sections, when on), impedance
/// low-pass and low shelf, the source voicing, the input transformer's low saturation, the tube.
typedef struct DAWPreAmp {
    DAWBiquadLanes hp1, hp2, imp, impLow, src, xfmrLow;
    DAWTriode stage;
    float xfmrAmount, idleSlope, drive, glide;
    float driveNow;
    bool hpOn;
} DAWPreAmp;

void daw_pre_amp_run(DAWPreAmp *a, float *wl, float *wr, long n);

// MARK: Reverb rooms (Native/Reverb.cpp)

/// A delay line's memory (DelayLine, Engine/DSPKit.swift): the ring, the next write position, its
/// length.
typedef struct DAWDelay {
    float *buffer;
    long write, capacity;
} DAWDelay;

/// The early reflections (EarlyReflections, Catalog/Modules/FXKit2.swift): a multi-tap line
/// scaled by the room size (`size` glides to `sizeTarget`).
typedef struct DAWEarly {
    DAWDelay line;
    float fs, size, sizeTarget;
} DAWEarly;

/// The eight-line feedback-delay-network tail (FDNReverb, FXKit2.swift). `mem`: the lines, then
/// the four diffusers. `pos`: per line start, length, write position (3 × 8), then per diffuser
/// start, length, position (3 × 4). `st`: per line the damping state, the low band, the high and
/// low decay gains, the output and the base length (6 × 8). `size` and `preDelay` glide to their
/// targets.
typedef struct DAWFDN {
    float *mem;
    long *pos;
    float *st;
    DAWDelay pre;
    float diffusion[4];
    float fs, modPhase, modRate, modDepth, dampCoef, lowCoef;
    float size, sizeTarget, preDelay, preDelayTarget;
    bool freeze;
} DAWFDN;

/// `n` samples of a stereo input (`left`, `right`) into the room: the early reflections of its
/// mono sum into `earlyL` / `earlyR` and the tail into `tailL` / `tailR`.
void daw_room_run(DAWEarly *early, DAWFDN *fdn, const float *left, const float *right,
                  float *earlyL, float *earlyR, float *tailL, float *tailR, long n);

// MARK: Delays (Native/Delays.cpp)

/// Where a delay line is read for a time a knob sets (CrossfadeTap, Engine/DSPKit.swift): a changed
/// time crossfades from the old read point (`from`) to the next one (`delay`) over 5 ms.
typedef struct DAWCrossfadeTap {
    float delay, from, target, mix, increment;
    bool primed;
} DAWCrossfadeTap;

/// A glide's value and target (Glide, Catalog/Modules/FXKit.swift), copied in and out per block.
typedef struct DAWRamp {
    float value, target;
} DAWRamp;

/// DIGITAL DELAY (DigitalDelayModule, Catalog/Modules/FXDelay.swift): two lines read through
/// crossfading taps, LOW CUT and HIGH CUT in the loop, cross-fed by WIDTH, softly limited.
typedef struct DAWDigitalDelay {
    DAWDelay left, right;
    DAWCrossfadeTap tapLeft, tapRight;
    DAWBiquadLanes lowCut, highCut;
    DAWRamp feedback, width, output;
    float fadeStep;   // a tap's crossfade step (CrossfadeTap.set's increment)
} DAWDigitalDelay;

void daw_digital_delay_run(DAWDigitalDelay *d, float *left, float *right, long n);

/// TAPE ECHO (TapeEchoUnitModule, FXDelay.swift): one tape loop, the motor's inertia, wow,
/// flutter and drift on the playback head, record-head saturation, tone, head bump, loop high-pass.
typedef struct DAWTapeEcho {
    DAWDelay line;
    daw_biquad tone, headBump, loopHP;
    DAWRamp time, feedback, record, wow, flutter, echo, output;
    float wowPhase, flutterPhase, drift, last, wowStep, flutterStep;
    unsigned long long noise;   // AudioRandom's state
} DAWTapeEcho;

void daw_tape_echo_run(DAWTapeEcho *t, float *left, float *right, long n);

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

/// DAWOnePole: pole and state.
typedef struct { float a, z; } daw_onepole;
/// DCBlocker: last input, last output, pole.
typedef struct { float x1, y1, r; } daw_dcblock;

/// Stock EDGE / OVER / EXCITER nonlinear stages. Input is the existing 2x FIR buffer.
void daw_edge_2x(const float *soft, float *x2, long frames);
void daw_over_2x(int diode, float *x2, long frames);
void daw_exciter_2x(float *meanSquare, float k, int warm, float *x2, long frames);

/// TAPE CASSETTE's tape: pre-emphasis, drive / headroom into the soft transfer, de-emphasis.
void daw_tape_2x(daw_biquad *pre, daw_biquad *de, const float *drive, const float *headroom,
                 float *x2, long frames);

/// DISTORTION's op-amp stage: input coupling, gain into the gain-bandwidth pole, rails, the
/// diodes (`hard`: silicon, else LEDs) shifted by `bias`, then TONE.
/// DISTORTION's clipper for one value (the face's transfer curve).
float daw_distortion_shape(float v, float bias, int hard);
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

// MARK: Effect building blocks (Native/DSPBlocks.h)

/// Allpass1 (Catalog/Modules/FXKit.swift): coefficient, last input, last output.
typedef struct { float a, x1, y1; } daw_allpass1;
/// DAWStereoBiquad (Engine/DSPKit.swift): the same filter on each side.
typedef struct { daw_biquad l, r; } daw_stereo_biquad;
/// GainRamp (Engine/DSPKit.swift): a block's straight-line ramp to `target`.
typedef struct DAWGainRamp {
    float value, target, increment;
    long left;
    bool primed;
} DAWGainRamp;

// MARK: Amp room: CABINET's microphones, JAZZ AMP, SPRING REVERB (Native/AmpRoom.cpp)

/// CABINET's microphone chain (CabinetModule, Catalog/Modules/FXAmps.swift) after the two speaker
/// slots: the slot crossfade, proximity, the three mics, cone position, the second mic on the
/// right, air, the room's early reflections, polarity, level, LOW CUT and HIGH CUT.
typedef struct DAWCabinetMic {
    DAWBiquadLanes prox, micDyn, micCond, micRib, pos, air, roomLP, lowCut, highCut;   // both sides
    daw_biquad mic2;   // the off-axis second mic (right side only)
    DAWDelay roomL, roomR, offAxis;
    DAWRamp cabFade, wDyn, wCond, wRib, stereoMix, tapScale, roomMix, level, polarity;
    float offAxisDelay;   // samples
} DAWCabinetMic;

/// `n` samples: speaker slot A (`aL`, `aR`) crossfaded into slot B (`bL`, `bR`), through the
/// microphones into `outL` / `outR`.
void daw_cabinet_mic_run(DAWCabinetMic *c, const float *aL, const float *aR, const float *bL, const float *bR,
                         float *outL, float *outR, long n);

/// SpringTank (FXAmps.swift): six dispersion allpasses into two damped feedback delays.
typedef struct DAWSpring {
    daw_allpass1 disp[6];
    DAWDelay a, b;
    daw_onepole lpA, lpB;
    daw_biquad inHP, outHP;
    float lenA, lenB, fbA, fbB;
} DAWSpring;

/// A bucket-brigade line (BBDLine, Catalog/Modules/FXKit.swift): input filter, soft compander,
/// the line, output filter.
typedef struct DAWBBD {
    DAWDelay line;
    daw_biquad inLP, outLP;
} DAWBBD;

/// JAZZ AMP 120 (JazzAmpModule, FXAmps.swift) around its active EQ: the transistor preamp, then
/// the spring, the triangle LFO and the bucket-brigade chorus / vibrato.
typedef struct DAWJazzAmp {
    DAWSpring spring;
    DAWBBD bbdL, bbdR;
    DAWRamp volume, depthMs, verb, vibMix;
    float drive, lfoPhase, lfoStep, sampleRate;
} DAWJazzAmp;

/// The preamp: `n` samples of both sides in place.
void daw_jazz_preamp_run(DAWJazzAmp *j, float *left, float *right, long n);
/// The spring and the chorus / vibrato: `n` samples of both sides in place.
void daw_jazz_chorus_run(DAWJazzAmp *j, float *left, float *right, long n);

/// SPRING REVERB (SpringReverbModule, Catalog/Modules/FXReverb.swift): one to three tanks.
typedef struct DAWSpringReverb {
    DAWSpring t1, t2, t3;
    daw_stereo_biquad tone;
    daw_biquad dripHP;
    DAWRamp dwell, g1, g2, g3, drip, len;
    float lenK, sampleRate;
} DAWSpringReverb;

/// `n` samples of both sides in place; returns the block's peak wet level.
float daw_spring_reverb_run(DAWSpringReverb *s, float *left, float *right, long n);
/// Same tank, but return wet only for the shared wet processing stage.
float daw_spring_reverb_wet_run(DAWSpringReverb *s, float *left, float *right, long n);

// MARK: Delays, part two: REVERSE, ECHO (Native/Delays.cpp)

/// ReverseReader (Catalog/Modules/FXKit2.swift): two heads half a window apart reading the line
/// backwards, each window `len` samples, faded in and out by `fade` of the window.
typedef struct DAWReverseHead {
    DAWDelay line;
    float posA, lenA, posB, lenB, lengthTarget, fade;
} DAWReverseHead;

/// REVERSE (ReverseModule, Catalog/Modules/FXDelay.swift): both heads, the feedback, the tilt.
typedef struct DAWReverse {
    DAWReverseHead l, r;
    daw_onepole splitL, splitR;
    DAWRamp feedback, low, high, output;
    float lastL, lastR;
    bool freeze;
} DAWReverse;

void daw_reverse_run(DAWReverse *v, float *left, float *right, long n);

/// ECHO (EchoModule, Catalog/Modules/TimeModules.swift): two lines through crossfading taps,
/// TONE in the loop, PING PONG.
typedef struct DAWEcho {
    DAWDelay left, right;
    DAWCrossfadeTap tapLeft, tapRight;
    daw_stereo_biquad tone;
    DAWGainRamp feedback, mix;
    float fadeStep;
    bool pingPong;
} DAWEcho;

void daw_echo_run(DAWEcho *e, float *left, float *right, long n);

// MARK: Stock kit delays: OFFSET, TAPGRID, HALO (Native/KitTime.cpp)

/// OFFSET (OffsetDSP, Engine/Kit/TimeFXDSP.swift): each side delayed by whole samples.
typedef struct DAWOffset {
    DAWDelay left, right;   // KitDelay rings
    DAWGainRamp level;
    long delayLeft, delayRight;
    float signLeft, signRight;
    bool swap;
} DAWOffset;

void daw_offset_run(DAWOffset *o, float *left, float *right, long n);

/// One TAPGRID tap for a block: delay (samples), gain, the pan's two gains (KitMath.pan), pitch
/// ratio.
typedef struct { float delay, gain, panL, panR, ratio; } daw_tap;

/// TAPGRID (TapGridDSP, TimeFXDSP.swift): `count` taps off one line, per-tap pitch heads and
/// tone, a feedback tap, LOW / HIGH CUT on the sum.
typedef struct DAWTapGrid {
    DAWDelay line;          // a KitDelay ring
    daw_onepole *tone;      // per tap (26)
    float *phase, *level;   // per tap (26)
    daw_stereo_biquad low, high;
    daw_dcblock dc;
    float feedbackSample, feedback, mix, window;
    long count, feedbackTap;
} DAWTapGrid;

void daw_tapgrid_run(DAWTapGrid *g, const daw_tap *taps, float *left, float *right, long n);

/// HALO (HaloDSP, TimeFXDSP.swift): pre-delay with its crossfade and early taps, four Schroeder
/// diffusers, ATTACK swell, an eight-line feedback network with three-band decay, width, cuts.
/// The per-line arrays hold eight values, the diffusers' four.
typedef struct DAWHalo {
    DAWDelay *lines, *diffusers;   // KitDelay rings: 8 and 4
    DAWDelay pre;
    float *lineLen, *lineAim, *diffLen, *diffAim, *gLow, *gMid, *gHigh, *state;
    daw_onepole *lp, *hp;
    daw_stereo_biquad outLow, outHigh;
    DAWGainRamp early, width, mix;
    float preNow, preNext, preFade, preAim, fadeStep;
    float diffGain, attack, attackCoef, attackEnv, depth, lfoPhase, lfoStep, sampleRate;
    bool freeze, dark;
    float duckEnvelope, duckDepth, duckThreshold, duckAttack, duckRelease;
} DAWHalo;

void daw_halo_run(DAWHalo *h, float *left, float *right, long n);
/// External key is borrowed for this call only. Connected short buffers read silence beyond
/// keyFrames; two nil pointers retain legacy internal dry-input ducking.
void daw_halo_run_keyed(DAWHalo *h, float *left, float *right, long n,
                        const float *keyLeft, const float *keyRight, long keyFrames);

// MARK: SUPER SAMPLER (Native/SuperSampler.cpp)
//
// The whole effect's sample loop: input gain, PRE FILTER, the core (RATE, BITS, DRIVE in the
// ORDER picked, at the host rate in ECO or twice it through the half-band oversampler), POST
// FILTER, NOISE, GAIN MATCH, the aligned MIX, the quality-change dip and OUTPUT. The Swift engine
// (Engine/Kit/SuperSamplerDSP.swift) owns the memory and works out each block's settings; the
// control rate (every 32 frames: the rate, bit and drive glides, the resampler filters) runs here
// because it reads the audio's own levels.

/// One TPT state-variable section (SVFSection): its two states and coefficients.
typedef struct DAWSVFSection {
    float ic1, ic2, a1, a2, a3, k;
} DAWSVFSection;
/// Up to 16 sections for one channel (SVFCascade): the first `highCount` high passes, the rest low
/// passes, or (`band`) one band pass.
typedef struct DAWSVFCascade {
    DAWSVFSection s[16];
    long count, highCount;
    bool band;
} DAWSVFCascade;
/// A one-pole glide toward `target`, stepped every sample (Glide1).
typedef struct DAWGlide1 {
    float value, target, coef;
} DAWGlide1;
/// Oversampler2x's memory (Engine/DSPKit.swift), lent for a block: the 12 outer taps, the two
/// rings (each stored twice) and their positions.
typedef struct DAWOversampler {
    const float *coef;
    float *up, *down;
    long upIndex, downIndex;
} DAWOversampler;
/// Cassette nonlinear tape stage alone at 4x; pre/de-emphasis stay at their original 2x.
void daw_tape_4x(daw_biquad *pre, daw_biquad *de, DAWOversampler *os, float *oneSample,
                 const float *drive, const float *headroom, float *x2, long frames);
/// RATE for one channel: anti-alias, the clock (the last six samples it took, h5 newest; its
/// phase; the input before; jitter's generator and the period it drew), reconstruction.
typedef struct DAWSSResampler {
    DAWSVFCascade aa, rec;
    float h0, h1, h2, h3, h4, h5;
    double phase;
    float previousInput;
    unsigned long long rng;
    double jitterStep;
} DAWSSResampler;
/// BITS for one channel: the error fed back and the dither's generator.
typedef struct DAWSSBits {
    float error;
    unsigned long long rng;
} DAWSSBits;
/// One block's switches and settings (from the knobs).
typedef struct DAWSSSettings {
    long order, interp, dither, drvMode, noiseColor;
    bool rsOn, bcOn, drvOn, preOn, postOn, noiseOn;
    bool independentClock, aaOn, reconOn, truncate, bitsIndependent, comp, matchOn;
    double aaStrength, jitter, coreRate;
    float shaping;
} DAWSSSettings;
/// Everything the sample loop moves.
typedef struct DAWSuperSampler {
    DAWSSSettings b;
    double hostRate;
    DAWOversampler osL, osR;
    DAWDelay wetL, wetR, dryL, dryR;     // ECO / idle core delay; MIX's dry
    DAWSVFCascade preL, preR, postL, postR;
    DAWSSResampler rsL, rsR;
    DAWSSBits bcL, bcR;
    daw_dcblock dcL, dcR;
    daw_onepole toneL, toneR, tapeL, tapeR, hissL, hissR;
    unsigned long long noiseRng, linkRng;
    float pinkL[3], pinkR[3];
    DAWGlide1 inGain, outGain, mixAmt, rsWet, bcWet, drvWet, preWet, postWet, noiseWet;
    DAWGlide1 logRate, bitsGlide, driveDB, biasGlide, toneGlide, dryLag;
    float noiseGain;
    // Drive compensation and GAIN MATCH: mean squares, the gains and where they head.
    float drvInMS, drvOutMS, drvComp, matchInMS, matchOutMS, matchGain, drvMSCoef, matchMSCoef;
    float drvWant, matchWant;
    // QUALITY: the one playing, the one waiting for the dip, the dip.
    long quality, pendingQuality;
    float fade, fadeTarget, fadeStep;
    // The rate the resampler's filters were last worked out for, and with what.
    double lastRate, lastStrength;
    long lastQuality;
    bool lastAA, lastRecon;
    // The control rate's values and remaining host frames until its next tick.
    long controlFramesRemaining;
    double rateNow;
    float bitsStep, driveGain;
    float peakIn, peakOut;
    bool idle;
    const float *lanczos;                // 65 rows of 6 windowed-sinc weights
} DAWSuperSampler;

/// `n` frames of `left` / `right` through the effect, in place, after the block's settings are set.
void daw_ss_run(DAWSuperSampler *s, float *left, float *right, long n);

#ifdef __cplusplus
}
#endif

#endif
