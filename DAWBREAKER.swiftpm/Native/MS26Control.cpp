// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// MS26's control-rate voice code in C++: both envelopes, the LFO, glide, the de-zipper, the patch
// cords between control signals, pitch, both filters' coefficients, PWM / DRIVE / AMP / PAN and
// FOLLOW's GATE, once per control stretch (16 samples; 8 when a cord samples the sound into pitch
// or a filter), then the stretch's audio four voices at a time (`daw_ms26_run`,
// Native/MS26Voices.cpp). One call renders a whole block of a lane group.
//
// The same arithmetic in the same order as the Swift `MS26Voice.controlTick` it replaced, so the
// output is bit-identical (tools/soundlock ms26 part: INIT and every factory patch). The Swift
// voice (Stock/MS26/MSMS26DSP.swift) owns the memory (`DAWMS26Voice`) and sets knobs and cords.

#include "DAWNative.h"
#include <cmath>
#include <cstring>

#pragma clang fp contract(off)

#include "DSPMath.h"

namespace {

typedef DAWMS26Voice Voice;
typedef DAWMS26Env Env;

enum { IDLE = 0, DELAY = 1, ATTACK = 2, DECAY = 3, SUSTAIN = 4, RELEASE = 5 };

/// How fast a turned knob reaches the sound: the de-zipper's time constant (levels, cutoffs,
/// resonance, drive, SUSTAIN), the same 1.5 ms as every other DAWBREAKER knob
/// (`ControlGlide.seconds`). The filters still glide their coefficients sample by sample inside
/// each control stretch, so a fast turn never clicks.
constexpr double kGlideSeconds = 0.0015;
constexpr double kMaxPitchModSemitones = DAW_MS26_MAX_PITCH_MOD_SEMITONES;
constexpr double kMaxFilterModOctaves = DAW_MS26_MAX_FILTER_MOD_OCTAVES;
constexpr double kEnvelopeFilterOctaves = DAW_MS26_ENVELOPE_FILTER_OCTAVES;
constexpr double kModWheelVibratoSemitones = 1.0;   // MOD wheel all the way up: LFO vibrato this deep
/// How far PWM AMOUNT at full moves the pulse width, either side of the PW knob: half the knob
/// sweeps PW 50 % all the way to the 5 % / 95 % limits.
constexpr double kPWMAmountDepth = 0.9;
constexpr double kPi = 3.141592653589793115997963468544185161590576171875;   // Swift Double.pi

using daw::clampD;
using daw::dmax;
using daw::dmin;
using daw::lmin;

/// sin(2π · phase) for a phase in 0..<1, within 4e-6.
inline double sineOfCycle(double phase) noexcept {
    double u = 0.5 - phase;
    if (u > 0.25) u = 0.5 - u; else if (u < -0.25) u = -0.5 - u;
    const double x = 2.0 * kPi * u;
    const double x2 = x * x;
    return x * (1.0 + x2 * (-1.0 / 6.0 + x2 * (1.0 / 120.0 + x2 * (-1.0 / 5040.0 + x2 * (1.0 / 362880.0)))));
}

/// 2^x within about 1e-7 for x in -60...60.
inline double fastExp2(double x) noexcept {
    const double clamped = clampD(x, -60, 60);
    long whole = (long)clamped;
    if ((double)whole > clamped) whole -= 1;
    const double f = (clamped - (double)whole) * 0.6931471805599453;
    const double p = 1 + f * (1 + f * (0.5 + f * (1.0 / 6 + f * (1.0 / 24 + f * (1.0 / 120 + f * (1.0 / 720 + f * (1.0 / 5040 + f / 40320)))))));
    return p * __builtin_bit_cast(double, (unsigned long long)(whole + 1023) << 52);
}

/// fastExp2(x), worked out again only when x moved since the last tick (slot: which 2^x).
inline double heldExp2(Voice &v, int slot, double x) noexcept {
    if (x != v.exp2Arg[slot]) {
        v.exp2Arg[slot] = x;
        v.exp2Value[slot] = fastExp2(x);
    }
    return v.exp2Value[slot];
}

/// log2 of a glided key frequency over middle C (KB TRACK), again only when the frequency moved.
inline double keyTrackLog(Voice &v, double glidedFrequency) noexcept {
    if (glidedFrequency != v.keyTrackFrequency) {
        v.keyTrackFrequency = glidedFrequency;
        v.keyTrackLog = std::log2(dmax(20.0, glidedFrequency) / 261.625565);
    }
    return v.keyTrackLog;
}

/// tan(x) for x in 0 ... 0.45π, within about 1e-8 relative.
inline double fastTan(double x) noexcept {
    const double x2 = x * x;
    const double sine = x * (1 + x2 * (-1.0 / 6 + x2 * (1.0 / 120 + x2 * (-1.0 / 5040 + x2 * (1.0 / 362880 + x2 * (-1.0 / 39916800 + x2 / 6227020800))))));
    const double cosine = 1 + x2 * (-0.5 + x2 * (1.0 / 24 + x2 * (-1.0 / 720 + x2 * (1.0 / 40320 + x2 * (-1.0 / 3628800 + x2 * (1.0 / 479001600 - x2 / 87178291200))))));
    return sine / cosine;
}

void filterRestart(DAWMS26Filter &f) noexcept {
    f.cutoff = -1; f.resonance = -1;
    f.g = 0; f.k = 2; f.a1 = 1; f.a2 = 0; f.drive = 1; f.outputGain = 1;
}

inline void filterUpdate(DAWMS26Filter &f, double cutoffHz, double res, double sampleRate) noexcept {
    const double hz = clampD(cutoffHz, 20.0, sampleRate * 0.45);
    const double r = clampD(res, 0.0, 0.995);
    if (std::fabs(hz - f.cutoff) < 0.0001 && std::fabs(r - f.resonance) < 0.000001) return;
    f.cutoff = hz;
    f.resonance = r;
    const double gd = fastTan(kPi * hz / sampleRate);
    const double kd = 2.0 - 2.0 * r;
    const double a1d = 1.0 / (1.0 + gd * (gd + kd));
    f.g = (float)gd;
    f.k = (float)kd;
    f.a1 = (float)a1d;
    f.a2 = (float)(gd * a1d);
    f.drive = (float)(1.0 + r * 1.5);
    f.outputGain = (float)(1.0 / (1.0 + r * 0.5));
}

// MARK: Envelope

void envInit(Env &e) noexcept {
    std::memset(&e, 0, sizeof e);
    e.stage = IDLE;
    e.sampleRate = 44100.0;
    e.holdRemaining = -1;
    e.attack = 0.01; e.decay = 0.1; e.sustain = 0.7; e.release = 0.2;
    e.sustainTime = 30.0;
    e.cachedAttack = -1; e.cachedDecay = -1; e.cachedRelease = -1; e.cachedRate = -1;
    e.attackRate = 1; e.decayRate = 1; e.releaseRate = 1;
    e.cachedSustainTime = -1;
    e.sustainGlide = 1;
    e.sustainFadeStretch = 1;
}

/// Back to how a fresh envelope starts; its times and levels stay.
void envRestart(Env &e) noexcept {
    e.stage = IDLE;
    e.level = 0;
    e.delayRemaining = 0;
    e.holdRemaining = -1;
    e.gateHeld = false;
    e.cachedAttack = -1; e.cachedDecay = -1; e.cachedRelease = -1; e.cachedRate = -1;
    e.cachedSnappy = false;
    e.attackRate = 1; e.decayRate = 1; e.releaseRate = 1;
    e.cachedSustainTime = -1;
    e.sustainFadeRate = 0;
    e.sustainGlide = 1;
    e.stretchFrames = 0;
}

void envSetSampleRate(Env &e, double value) noexcept {
    e.sampleRate = value;
    e.cachedRate = -1;
    e.cachedSustainTime = -1;
}

void envPrepareRates(Env &e) noexcept {
    if (!(e.cachedAttack == e.attack && e.cachedDecay == e.decay && e.cachedRelease == e.release
          && e.cachedRate == e.sampleRate && e.cachedSnappy == e.snappy)) {
        e.cachedAttack = e.attack;
        e.cachedDecay = e.decay;
        e.cachedRelease = e.release;
        e.cachedRate = e.sampleRate;
        e.cachedSnappy = e.snappy;
        const double snapAttack = e.snappy ? 4.5 : 1.0;
        const double snapDecay = e.snappy ? 2.8 : 1.0;
        const double snapRelease = e.snappy ? 2.1 : 1.0;
        e.attackRate = snapAttack / dmax(0.001, e.attack * e.sampleRate);
        e.decayRate = snapDecay / dmax(0.001, e.decay * e.sampleRate);
        e.releaseRate = snapRelease / dmax(0.001, e.release * e.sampleRate);
    }
    if (!(e.cachedSustainTime == e.sustainTime && e.cachedRate == e.sampleRate)) {
        e.cachedSustainTime = e.sustainTime;
        e.sustainFadeRate = e.sustainTime >= 29.5 ? 0 : 1.0 - std::exp(-4.6 / dmax(1.0, e.sustainTime * e.sampleRate));
        e.sustainGlide = 1.0 - std::exp(-1.0 / dmax(1.0, kGlideSeconds * e.sampleRate));
        e.stretchFrames = 0;
    }
}

void envNoteOn(Env &e) noexcept {
    e.gateHeld = true;
    e.holdRemaining = -1;
    e.delayRemaining = e.delay * e.sampleRate;
    e.stage = e.delayRemaining > 0 ? DELAY : ATTACK;
}

void envNoteOff(Env &e) noexcept {
    e.gateHeld = false;
    if (e.triggerMode) return;
    if (e.hold > 0) e.holdRemaining = e.hold * e.sampleRate;
    else e.stage = RELEASE;
}

/// Samples until something `distance` away is reached at `rate` per sample: at least 1, and
/// `limit + 1` when it is not reached within `limit`.
inline long samplesUntil(double distance, double rate, long limit) noexcept {
    const double need = distance / rate;
    if (need <= 1) return 1;
    if (need >= (double)limit) return need > (double)limit ? limit + 1 : limit;
    return (long)std::ceil(need);
}

/// Up to `frames` samples of the current stage; returns how many it took.
__attribute__((always_inline)) inline long envRun(Env &e, long frames) noexcept {
    switch (e.stage) {
    case DELAY: {
        e.level = 0;
        const long k = e.delayRemaining <= 1 ? 1 : (e.delayRemaining >= (double)(frames + 1) ? frames + 1 : (long)std::ceil(e.delayRemaining));
        if (k <= frames) {
            e.delayRemaining -= (double)k;
            e.stage = ATTACK;
            return k;
        }
        e.delayRemaining -= (double)frames;
        return frames;
    }
    case ATTACK: {
        const long k = samplesUntil(1.0 - e.level, e.attackRate, frames);
        if (k <= frames) {
            e.level = 1.0;
            e.stage = DECAY;
            return k;
        }
        e.level += e.attackRate * (double)frames;
        return frames;
    }
    case DECAY: {
        const long k = samplesUntil(e.level - e.sustain, e.decayRate, frames);
        if (k <= frames) {
            e.level = e.sustain;
            e.stage = e.loopEnabled || e.triggerMode ? RELEASE : SUSTAIN;
            return k;
        }
        e.level -= e.decayRate * (double)frames;
        return frames;
    }
    case SUSTAIN: {
        // SUS TIME: below HOLD the held level fades out, reaching 1% after that many seconds.
        const long count = e.loopEnabled ? 1 : frames;
        if (count != e.stretchFrames) {
            e.stretchFrames = count;
            e.sustainFadeStretch = std::pow(1.0 - e.sustainFadeRate, (double)count);
            e.sustainGlideStretch = std::pow(1.0 - e.sustainGlide, (double)count);
        }
        if (e.sustainFadeRate > 0) e.level *= e.sustainFadeStretch;
        else e.level = e.sustain + (e.level - e.sustain) * e.sustainGlideStretch;
        if (e.loopEnabled) e.stage = RELEASE;
        return count;
    }
    case RELEASE: {
        const long k = e.level <= 0 ? 1 : samplesUntil(e.level, e.releaseRate, frames);
        if (k <= frames) {
            e.level = 0.0;
            e.stage = e.loopEnabled && e.gateHeld ? ATTACK : IDLE;
            return k;
        }
        e.level -= e.releaseRate * (double)frames;
        return frames;
    }
    default:
        e.level = 0.0;
        return frames;
    }
}

/// Moves the envelope on by `frames` samples, a stage at a time (the same steps that many single
/// samples take), and returns the level at the end.
__attribute__((always_inline)) inline double envAdvance(Env &e, long frames) noexcept {
    long left = frames;
    while (left > 0) {
        if (e.holdRemaining >= 0) {
            // The sample the hold runs out on already plays the release.
            const long until = e.holdRemaining <= 1 ? 1 : (e.holdRemaining >= (double)(left + 1) ? left + 1 : (long)std::ceil(e.holdRemaining));
            if (until == 1) {
                e.holdRemaining = -1;
                e.stage = RELEASE;
            } else {
                const long used = envRun(e, lmin(left, until - 1));
                e.holdRemaining -= (double)used;
                left -= used;
                continue;
            }
        }
        left -= envRun(e, left);
    }
    return e.level;
}

// MARK: Voice

inline double nextNoise(Voice &v) noexcept {
    unsigned long long x = v.noiseState;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    v.noiseState = x;
    const double normalized = (double)(x & 0x000FFFFFull) / (double)0x000FFFFFull;
    return normalized * 2.0 - 1.0;
}

/// Note-on side effects shared by keys, the sequencer and the FOLLOW GATE re-strike.
inline void startLFOCycleForNote(Voice &v) noexcept {
    if (v.lfoRetrig) v.lfoPhase = 0;
    v.lfoFadeGain = v.lfoFade > 0.001 ? 0 : 1;
    v.randomHeld = nextNoise(v);
}

/// Starts ENV 1 and ENV 2 from where they are, unless a cord in their TRIG jack owns them.
inline void strikeEnvelopes(Voice &v) noexcept {
    if (!v.patchedTrigger) { envNoteOn(v.eg2); v.previousEG2Gate = true; }
    if (!v.patchedEg1Trigger) { envNoteOn(v.eg1); v.previousEG1Gate = true; }
}

inline bool isAudioSource(long jack) noexcept {
    return jack == DAW_MS26_OSC_A_OUT || jack == DAW_MS26_OSC_B_OUT || jack == DAW_MS26_WHITE_NOISE || jack == DAW_MS26_ESP_AMP;
}

inline bool isAudioDestination(long jack) noexcept {
    return jack == DAW_MS26_PWM_A || jack == DAW_MS26_PWM_B || jack == DAW_MS26_DRIVE_IN
        || jack == DAW_MS26_INITIAL_GAIN || jack == DAW_MS26_PAN_IN;
}

/// What the cords in an input jack add up to at control rate: each source's latest value times
/// the cord's depth. Into an audio-rate destination the cords from audio-rate sources are left
/// out: `daw_ms26_run` adds those on every sample.
inline double cords(const Voice &v, long jack) noexcept {
    if ((v.patchedInputs & (1ull << jack)) == 0) return 0;
    const long row = jack * DAW_MS26_CORDS_PER_INPUT;
    const bool audioDestination = isAudioDestination(jack);
    double sum = 0.0;
    for (long slot = 0; slot < DAW_MS26_CORDS_PER_INPUT; ++slot) {
        const long source = v.cordSource[row + slot];
        if (source < 0) break;
        if (!audioDestination || !isAudioSource(source)) sum += v.outputs[source] * v.cordAmount[row + slot];
    }
    return sum;
}

inline void advanceSmoothing(Voice &v, double k) noexcept {
    v.smHPF += (v.hpfCutoff - v.smHPF) * k;
    v.smLPF += (v.lpfCutoff - v.smLPF) * k;
    v.smHPk += (v.hpfPeak - v.smHPk) * k;
    v.smLPk += (v.lpfPeak - v.smLPk) * k;
    v.smV1 += (v.vco1Level - v.smV1) * k;
    v.smV2 += (v.vco2Level - v.smV2) * k;
    v.smMaster += (v.masterVolume - v.smMaster) * k;
    v.smNoise += (v.noiseLevel - v.smNoise) * k;
    v.smRing += (v.ringModDepth - v.smRing) * k;
    v.smInit += (v.initialGain - v.smInit) * k;
    v.smDrive += (v.filterDrive - v.smDrive) * k;
}

/// GLIDE over `frames` samples: each sample moves 24 / (time x rate) of the way to the key.
inline double glidedBaseFrequency(Voice &v, long frames) noexcept {
    if (v.portamentoTime <= 0.001) {
        v.currentFreqHz = v.targetFreqHz;
        return v.currentFreqHz;
    }
    const double amount = dmin(1.0, 24.0 / dmax(1.0, v.portamentoTime * v.sampleRate));
    if (v.cachedGlideTime != v.portamentoTime || v.cachedGlideFrames != frames) {
        v.cachedGlideTime = v.portamentoTime;
        v.cachedGlideFrames = frames;
        v.cachedGlideStretch = 1 - std::pow(1 - amount, (double)frames);
    }
    v.currentFreqHz += (v.targetFreqHz - v.currentFreqHz) * v.cachedGlideStretch;
    return v.currentFreqHz;
}

/// The glided key frequency with MASTER TUNE, bend and sequencer pitch on it, and KB TRACK's
/// filter offset for that key.
inline double tunedFrequency(Voice &v, double glidedFrequency) noexcept {
    const double semis = v.masterTuneSemis + v.midiPitchBendSemis + v.sequencePitchSemis;
    if (semis != v.cachedTuneSemis) {
        v.cachedTuneSemis = semis;
        v.cachedTuneRatio = std::pow(2.0, semis / 12);
    }
    v.cachedKeyTrackOctaves = v.keyTrack == 0 ? 0 : v.keyTrack * keyTrackLog(v, glidedFrequency);
    return glidedFrequency * v.cachedTuneRatio;
}

/// The LFO `frames` samples on: sine, triangle (with the shape skew), square, saw, faded in by FADE.
inline double advanceLFO(Voice &v, long frames) noexcept {
    v.lfoPhase += v.lfoRateHz / v.sampleRate * (double)frames;
    if (v.lfoPhase >= 1) {
        v.lfoPhase -= std::floor(v.lfoPhase);
        v.randomHeld = nextNoise(v);
    }
    if (v.lfoFadeGain < 1) v.lfoFadeGain = dmin(1.0, v.lfoFadeGain + v.lfoFadeStep * (double)frames);
    const double skew = clampD(v.mgShape, 0.005, 0.995);
    const double ph = v.lfoPhase;
    double value;
    switch (v.lfoWave) {
    case 0: value = sineOfCycle(ph); break;
    case 2: value = ph < 0.5 ? 1.0 : -1.0; break;
    case 3: value = 1.0 - 2.0 * ph; break;
    default: value = ph < skew ? -1 + 2 * ph / skew : 1 - 2 * (ph - skew) / (1 - skew); break;
    }
    return value * v.lfoFadeGain;
}

inline double pwmModulation(long source, double lfo, double envelope) noexcept {
    switch (source) {
    case 1: return lfo;
    case 2: return envelope * 2.0 - 1.0;
    default: return 0.0;
    }
}

/// A moving control: lane `lane` starts at `now` and steps to `target` over the stretch.
inline void ramp(daw_f4 &value, daw_f4 &step, long lane, float &now, float target, float perSample) noexcept {
    value[lane] = now;
    step[lane] = (target - now) * perSample;
    now = target;
}

/// One control stretch of `frames` samples: envelopes, LFO, glide, cords, pitch and filters move
/// on, and lane `lane` of `g` gets this stretch's controls.
void controlTick(Voice &v, long frames, DAWMS26Group &g, long lane) noexcept {
    const double n = (double)frames;
    if (frames != v.smoothFrames) {
        v.smoothFrames = frames;
        v.smoothStretch = 1.0 - std::exp(-n / dmax(1.0, kGlideSeconds * v.sampleRate));
    }
    advanceSmoothing(v, v.smoothStretch);
    const bool keyGate = v.keyboardGate;

    // FOLLOW's GATE switch: while the key is held, each time the sound swells back past
    // THRESHOLD, ENV 1 and ENV 2 start again. The note's own first swell doesn't count.
    if (v.espProcessingEnabled) {
        float listen = g.listen[lane];
        float follow = g.follow[lane];
        if (!keyGate && listen < 0.000001f) listen = 0;
        if (listen == 0 && follow < 0.00001f) follow = 0;      // settle, so the voice can go quiet
        g.listen[lane] = listen;
        g.follow[lane] = follow;
        const double envelope = (double)follow;
        const bool gateOpen = envelope > v.espThreshold;
        if (v.followGateOn && keyGate) {
            if (v.restrikeStage == 0) {
                if (gateOpen) v.restrikeStage = 1;
            } else if (v.restrikeStage == 1) {
                if (envelope < v.espThreshold * 0.7) v.restrikeStage = 2;
            } else if (gateOpen) {
                v.restrikeStage = 1;
                startLFOCycleForNote(v);
                strikeEnvelopes(v);
            }
        } else {
            v.restrikeStage = 0;
        }
    } else {
        g.listen[lane] = 0;
        g.feedback[lane] = 0;
        v.restrikeStage = 0;
    }

    // ENV 2 TRIG and ENV 1 TRIG override the keyboard gate for their own envelope only.
    const bool gate2 = v.patchedTrigger ? cords(v, DAW_MS26_TRIGGER) > 0.1 : keyGate;
    const bool gate1 = v.patchedEg1Trigger ? cords(v, DAW_MS26_EG1_TRIGGER) > 0.1 : keyGate;
    if (gate2 != v.previousEG2Gate) {
        if (gate2) envNoteOn(v.eg2); else envNoteOff(v.eg2);
        v.previousEG2Gate = gate2;
    }
    if (gate1 != v.previousEG1Gate) {
        if (gate1) envNoteOn(v.eg1); else envNoteOff(v.eg1);
        v.previousEG1Gate = gate1;
    }
    const double eg1Value = envAdvance(v.eg1, frames);
    const double eg2Value = envAdvance(v.eg2, frames);
    const double lfo = advanceLFO(v, frames);
    const double controlNoise = v.controlNoiseNeeded || v.legacyNoiseModActive ? nextNoise(v) : 0;
    const double glidedFrequency = glidedBaseFrequency(v, frames);

    // Patch-bay sources, as of the end of this stretch.
    if (v.anyOutputUsed) {
        double *o = v.outputs;
        // KB: keyboard position, +/-1 = +/-2 octaves around middle C.
        const double keyboardCV = v.usesKeyboardCV ? clampD(std::log2(dmax(1.0, v.currentFreqHz) / 261.625565) * 0.5, -2, 2) : 0;
        o[DAW_MS26_MG_TRIANGLE] = lfo;
        o[DAW_MS26_EG1_OUT] = eg1Value;
        o[DAW_MS26_EG2_OUT] = eg2Value;
        o[DAW_MS26_KEYBOARD_TRIGGER] = keyGate ? 1 : 0;
        o[DAW_MS26_WHEEL] = v.controlWheel;
        o[DAW_MS26_KEYBOARD_CV] = keyboardCV;
        o[DAW_MS26_SEQ_CV] = clampD(v.sequencePitchSemis / 12.0, -1, 1);
        o[DAW_MS26_VELOCITY_OUT] = v.midiVelocity;
        o[DAW_MS26_AFTERTOUCH_OUT] = v.midiAftertouch;
        o[DAW_MS26_RANDOM_OUT] = v.randomHeld;
        o[DAW_MS26_WHITE_NOISE] = controlNoise;
        o[DAW_MS26_OSC_A_OUT] = (double)g.lastA[lane];
        o[DAW_MS26_OSC_B_OUT] = (double)g.lastB[lane];
        o[DAW_MS26_ESP_AMP] = (double)g.feedback[lane];
        o[DAW_MS26_ESP_ENVELOPE] = v.espProcessingEnabled ? clampD((double)g.follow[lane], 0, 1.5) * v.followOutput : 0;
    }

    const double *patch = v.patch;
    const bool legacy = v.legacyPatchActive;
    auto legacyModulation = [&](int dest) noexcept -> double {
        if (!legacy) return 0.0;
        return patch[dest] * eg1Value + patch[4 + dest] * lfo + patch[8 + dest] * controlNoise + patch[12 + dest] * eg2Value;
    };
    const double total = clampD(lfo + v.sequenceMotion, -1, 1);
    // MOD wheel vibrato, unless a cord takes the wheel somewhere else.
    const double wheelVibrato = v.usesWheel ? 0 : lfo * v.midiModWheel * (kModWheelVibratoSemitones / kMaxPitchModSemitones);
    const double fm = total * v.fmMG + eg2Value * v.fmEG + wheelVibrato;

    // Pitch.
    const double tunedBase = tunedFrequency(v, glidedFrequency);
    const double pitch1 = clampD((legacyModulation(0) + fm + cords(v, DAW_MS26_PITCH_A)) * kMaxPitchModSemitones, -96, 96);
    const double pitch2 = clampD((legacyModulation(1) + fm + cords(v, DAW_MS26_PITCH_B)) * kMaxPitchModSemitones + v.vco2DetuneSemis, -96, 96);
    const float dt1 = (float)clampD(tunedBase * heldExp2(v, 0, v.vco1Octave + pitch1 / 12) / v.sampleRate, 0.000001, 0.5);
    const float dt2 = (float)clampD(tunedBase * heldExp2(v, 1, v.vco2Octave + pitch2 / 12) / v.sampleRate, 0.000001, 0.5);
    g.dt1[lane] = dt1;
    g.dt2[lane] = dt2;
    g.inverseDt1[lane] = 1 / dt1;
    g.inverseDt2[lane] = 1 / dt2;

    // Filters. ENV AMT always works: ENV 2 opens the filter upward from the CUTOFF knob; a cord
    // in HP / LP CUTOFF adds its own movement on top.
    const double envelopeOctaves = eg2Value * kEnvelopeFilterOctaves;
    const double hpMod = clampD((legacyModulation(2) + total * v.hpfMG + cords(v, DAW_MS26_HPF)) * kMaxFilterModOctaves + envelopeOctaves * v.hpfEG + v.cachedKeyTrackOctaves, -12, 12);
    const double lpMod = clampD((legacyModulation(3) + total * v.lpfMG + cords(v, DAW_MS26_LPF)) * kMaxFilterModOctaves + envelopeOctaves * v.lpfEG + v.cachedKeyTrackOctaves + v.midiAftertouch * 1.25 + v.sequenceFilterMod * 4.0, -12, 12);
    filterUpdate(v.hp, v.smHPF * heldExp2(v, 2, hpMod), v.smHPk + cords(v, DAW_MS26_HP_RES), v.sampleRate);
    filterUpdate(v.lp, v.smLPF * heldExp2(v, 3, lpMod), v.smLPk + cords(v, DAW_MS26_LP_RES), v.sampleRate);

    // PWM, DRIVE, AMP (ENV 1 drives the amplifier; AMP on the patch router adds to it), PAN.
    const double pwA = v.vco1PulseWidth + pwmModulation(v.vco1PWMSource, lfo, eg2Value) * v.vco1PWMAmount * kPWMAmountDepth + cords(v, DAW_MS26_PWM_A) * 0.45;
    const double pwB = v.vco2PulseWidth + pwmModulation(v.vco2PWMSource, lfo, eg2Value) * v.vco2PWMAmount * kPWMAmountDepth + cords(v, DAW_MS26_PWM_B) * 0.45;
    const double drive = v.smDrive + cords(v, DAW_MS26_DRIVE_IN);
    const double amp = dmax(v.smInit, eg1Value) + cords(v, DAW_MS26_INITIAL_GAIN);
    const double pan = v.patchedPanIn ? cords(v, DAW_MS26_PAN_IN) : 0;

    if (!v.primed) {
        // A clean start: begin every control where it is, except AMP, which rises from 0.
        v.primed = true;
        v.nowPWA = (float)pwA; v.nowPWB = (float)pwB; v.nowDrive = (float)drive; v.nowPan = (float)pan;
        v.nowHPG = v.hp.g; v.nowHPA1 = v.hp.a1; v.nowHPA2 = v.hp.a2;
        v.nowLPG = v.lp.g; v.nowLPA1 = v.lp.a1; v.nowLPA2 = v.lp.a2;
    }
    if (v.fineControl || v.legacyNoiseModActive) {
        // Sampled sound in the cutoff: step there, as the per-sample engine did.
        v.nowHPG = v.hp.g; v.nowHPA1 = v.hp.a1; v.nowHPA2 = v.hp.a2;
        v.nowLPG = v.lp.g; v.nowLPA1 = v.lp.a1; v.nowLPA2 = v.lp.a2;
    }
    const float perSample = 1 / (float)frames;
    const float driveWas = v.nowDrive;
    ramp(g.pwA, g.pwAStep, lane, v.nowPWA, (float)pwA, perSample);
    ramp(g.pwB, g.pwBStep, lane, v.nowPWB, (float)pwB, perSample);
    ramp(g.drive, g.driveStep, lane, v.nowDrive, (float)drive, perSample);
    ramp(g.amp, g.ampStep, lane, v.nowAmp, (float)amp, perSample);
    ramp(g.pan, g.panStep, lane, v.nowPan, (float)pan, perSample);
    ramp(g.hpG, g.hpGStep, lane, v.nowHPG, v.hp.g, perSample);
    ramp(g.hpA1, g.hpA1Step, lane, v.nowHPA1, v.hp.a1, perSample);
    ramp(g.hpA2, g.hpA2Step, lane, v.nowHPA2, v.hp.a2, perSample);
    ramp(g.lpG, g.lpGStep, lane, v.nowLPG, v.lp.g, perSample);
    ramp(g.lpA1, g.lpA1Step, lane, v.nowLPA1, v.lp.a1, perSample);
    ramp(g.lpA2, g.lpA2Step, lane, v.nowLPA2, v.lp.a2, perSample);
    g.hpK[lane] = v.hp.k;
    g.hpDrive[lane] = v.hp.drive;
    g.hpOut[lane] = v.hp.outputGain;
    g.lpK[lane] = v.lp.k;
    g.lpDrive[lane] = v.lp.drive;
    g.lpOut[lane] = v.lp.outputGain;
    g.level1[lane] = (float)v.smV1;
    g.level2[lane] = (float)v.smV2;
    g.ringLevel[lane] = (float)v.smRing;
    g.noiseLevel[lane] = (float)v.smNoise;
    g.gain[lane] = (float)(v.smMaster * v.midiVelocity * 0.45);
    const float *a = v.audioCord;
    if (driveWas > 0.001f || v.nowDrive > 0.001f || a[8] != 0 || a[9] != 0 || a[10] != 0 || a[11] != 0) g.driveOn = true;
    if (v.noiseAlwaysNeeded || v.smNoise > 0.0001) g.noiseOn = true;

    // FOLLOW / EXT IN: this note's own sound, after the filter and amplifier.
    if (v.espProcessingEnabled) {
        g.espOn = true;
        g.extLevel[lane] = (float)v.extLevel;
        g.velocity[lane] = (float)v.midiVelocity;
        g.listenTarget[lane] = keyGate ? 1 : 0;
        g.listenGlide[lane] = (float)v.followListenGlide;
        g.espGain[lane] = (float)v.espGain;
        // SENSITIVITY scales how strongly the follower reacts to the input.
        g.followScale[lane] = (float)(0.25 + v.followSensitivity * 3.75);
        g.followAttack[lane] = (float)v.espAttackCoeff;
        g.followRelease[lane] = (float)v.espReleaseCoeff;
    } else {
        g.extLevel[lane] = 0;
        g.listenTarget[lane] = 0;
    }

    // Steal fade: a straight line down to silence over `fadeLength` samples.
    if (v.fadeFrames >= 0) {
        g.fadeOn = true;
        const float length = (float)v.fadeLength;
        const float was = (float)v.fadeFrames / length;
        v.fadeFrames = v.fadeFrames > frames ? v.fadeFrames - frames : 0;
        g.fade[lane] = was;
        g.fadeStep[lane] = ((float)v.fadeFrames / length - was) * perSample;
    } else {
        g.fade[lane] = 1;
        g.fadeStep[lane] = 0;
    }
    v.active = keyGate || gate1 || gate2 || clampD(amp, 0, 1) > 0.0001;
}

/// Lends the voice's audio-rate state and audio-rate cords to lane `lane` of `g`.
void gather(Voice &v, DAWMS26Group &g, long lane) noexcept {
    v.sounded = true;
    g.phase1[lane] = v.phase1;
    g.phase2[lane] = v.phase2;
    g.hp1[lane] = v.highState1;
    g.hp2[lane] = v.highState2;
    g.lp1[lane] = v.lowState1;
    g.lp2[lane] = v.lowState2;
    g.lastA[lane] = v.lastA;
    g.lastB[lane] = v.lastB;
    g.noise[lane] = v.laneNoise;
    g.feedback[lane] = v.followFeedback;
    g.listen[lane] = v.followListen;
    g.follow[lane] = (float)v.espEnvelope;
    g.peak[lane] = (float)v.followInputPeak;
    if (v.routingActive && v.audioCordsOn) {
        g.cordsOn = true;
        const float *a = v.audioCord;
        daw_f4 *rows[5] = {g.cords.pwmA, g.cords.pwmB, g.cords.drive, g.cords.amp, g.cords.pan};
        for (int d = 0; d < 5; ++d)
            for (int s = 0; s < 4; ++s) rows[d][s][lane] = a[d * 4 + s];
    }
}

/// Takes the voice's audio-rate state back from lane `lane` of `g`.
void scatter(Voice &v, const DAWMS26Group &g, long lane) noexcept {
    v.phase1 = g.phase1[lane];
    v.phase2 = g.phase2[lane];
    v.highState1 = g.hp1[lane];
    v.highState2 = g.hp2[lane];
    v.lowState1 = g.lp1[lane];
    v.lowState2 = g.lp2[lane];
    if (!std::isfinite(v.highState1 + v.highState2 + v.lowState1 + v.lowState2)) {
        v.highState1 = 0; v.highState2 = 0; v.lowState1 = 0; v.lowState2 = 0;
    }
    v.lastA = g.lastA[lane];
    v.lastB = g.lastB[lane];
    v.laneNoise = g.noise[lane];
    v.followFeedback = g.feedback[lane];
    v.followListen = g.listen[lane];
    v.espEnvelope = (double)g.follow[lane];
    v.followInputPeak = (double)g.peak[lane];
}

/// A group at rest: oscillators at a 1 % step, 50 % pulse widths, open filters, no fade.
void freshGroup(DAWMS26Group &g) noexcept {
    std::memset(&g, 0, sizeof g);
    const daw_f4 one = {1, 1, 1, 1}, two = {2, 2, 2, 2}, half = {0.5f, 0.5f, 0.5f, 0.5f};
    g.noise = daw_u4{1, 1, 1, 1};
    g.dt1 = g.dt2 = daw_f4{0.01f, 0.01f, 0.01f, 0.01f};
    g.inverseDt1 = g.inverseDt2 = daw_f4{100, 100, 100, 100};
    g.pwA = g.pwB = half;
    g.fade = one;
    g.hpA1 = one; g.hpK = two; g.hpDrive = one; g.hpOut = one;
    g.lpA1 = one; g.lpK = two; g.lpDrive = one; g.lpOut = one;
    g.espGain = one;
}

} // namespace

extern "C" {

void daw_ms26_voice_init(DAWMS26Voice *v) {
    std::memset(v, 0, sizeof *v);
    v->sampleRate = 44100.0;
    envInit(v->eg1);
    envInit(v->eg2);
    v->noiseState = 0x9E3779B97F4A7C15ull;
    v->targetFreqHz = 440; v->currentFreqHz = 440;
    v->wave1 = 0; v->wave2 = 1;                          // saw, square
    v->vco2DetuneSemis = 7;
    v->hpfCutoff = 40; v->lpfCutoff = 4000; v->lpfPeak = 0.4;
    v->lfoRateHz = 4;
    v->vco1Level = 0.7; v->vco2Level = 0.7;
    v->masterVolume = 1;
    v->vco1PulseWidth = 0.5; v->vco2PulseWidth = 0.5;
    v->vco1PWMSource = 1; v->vco2PWMSource = 1;
    for (int i = 0; i < DAW_MS26_JACKS * DAW_MS26_CORDS_PER_INPUT; ++i) { v->cordSource[i] = -1; v->cordAmount[i] = 1.0; }
    v->mgShape = 0.5;
    v->espGain = 1; v->espThreshold = 0.15;
    v->espAttackCoeff = 0.003; v->espReleaseCoeff = 0.00012;
    v->lfoWave = 1;
    v->lfoFadeStep = 1;
    v->followSensitivity = 0.5; v->followOutput = 0.7;
    v->followListenGlide = 1.0 - std::exp(-1.0 / (0.005 * 44100.0));
    v->lfoFadeGain = 1;
    v->cachedTuneRatio = 1;
    v->cachedGlideTime = -1;
    v->cachedGlideStretch = 1;
    for (int i = 0; i < 4; ++i) v->exp2Value[i] = 1;          // 2^0 (exp2Arg starts at 0)
    v->keyTrackLog = std::log2(20.0 / 261.625565);             // for keyTrackFrequency 0
    v->smHPF = 40; v->smLPF = 4000;
    v->smV1 = 0.8; v->smV2 = 0.7; v->smMaster = 0.8;
    v->smoothStretch = 0.06;
    v->laneNoise = 0x9E3779B9u;
    filterRestart(v->hp);
    filterRestart(v->lp);
    v->nowPWA = 0.5f; v->nowPWB = 0.5f;
    v->nowHPA1 = 1; v->nowLPA1 = 1;
    v->fadeFrames = -1; v->fadeLength = 1;
    v->midiVelocity = 1;
}

void daw_ms26_voice_restart(DAWMS26Voice *v) {
    envRestart(v->eg1);
    envRestart(v->eg2);
    v->lfoPhase = 0;
    v->noiseState = 0x9E3779B97F4A7C15ull;
    v->targetFreqHz = 440;
    v->currentFreqHz = 440;
    for (int i = 0; i < DAW_MS26_JACKS; ++i) v->outputs[i] = 0;
    v->keyboardGate = false;
    v->previousEG1Gate = false;
    v->previousEG2Gate = false;
    v->espEnvelope = 0;
    v->lfoFadeGain = 1;
    v->randomHeld = 0;
    v->followListen = 0;
    v->followFeedback = 0;
    v->restrikeStage = 0;
    v->followInputPeak = 0;
    v->cachedKeyTrackOctaves = 0;
    v->cachedTuneSemis = 0;
    v->cachedTuneRatio = 1;
    v->cachedGlideTime = -1;
    v->cachedGlideFrames = 0;
    v->cachedGlideStretch = 1;
    v->smHPF = 40; v->smLPF = 4000; v->smHPk = 0; v->smLPk = 0;
    v->smV1 = 0.8; v->smV2 = 0.7; v->smMaster = 0.8; v->smNoise = 0; v->smRing = 0;
    v->smInit = 0; v->smDrive = 0;
    v->phase1 = 0; v->phase2 = 0;
    v->highState1 = 0; v->highState2 = 0; v->lowState1 = 0; v->lowState2 = 0;
    v->lastA = 0; v->lastB = 0;
    v->laneNoise = 0x9E3779B9u;
    filterRestart(v->hp);
    filterRestart(v->lp);
    v->nowPWA = 0.5f; v->nowPWB = 0.5f; v->nowDrive = 0; v->nowAmp = 0; v->nowPan = 0;
    v->nowHPG = 0; v->nowHPA1 = 1; v->nowHPA2 = 0;
    v->nowLPG = 0; v->nowLPA1 = 1; v->nowLPA2 = 0;
    v->primed = false;
    v->fadeFrames = -1;
    v->fadeLength = 1;
    v->midiVelocity = 1;
    v->active = false;
    v->sounded = false;
}

void daw_ms26_set_sample_rate(DAWMS26Voice *v, double rate) {
    v->sampleRate = rate;
    envSetSampleRate(v->eg1, rate);
    envSetSampleRate(v->eg2, rate);
    v->lfoFadeStep = v->lfoFade > 0.001 ? 1.0 / (v->lfoFade * rate) : 1.0;
    v->smoothFrames = 0;
    v->followListenGlide = 1.0 - std::exp(-1.0 / dmax(1.0, 0.005 * rate));
    v->cachedGlideTime = -1;
    filterRestart(v->hp);
    filterRestart(v->lp);
}

void daw_ms26_cords_changed(DAWMS26Voice *v) {
    unsigned long long inputs = 0, used = 0;
    for (long index = 0; index < DAW_MS26_JACKS * DAW_MS26_CORDS_PER_INPUT; ++index) {
        const long source = v->cordSource[index];
        if (source >= 0) {
            inputs |= 1ull << (index / DAW_MS26_CORDS_PER_INPUT);
            used |= 1ull << source;
        }
    }
    v->patchedInputs = inputs;
    v->anyOutputUsed = used != 0;
    v->usesKeyboardCV = (used & (1ull << DAW_MS26_KEYBOARD_CV)) != 0;
    v->usesWheel = (used & (1ull << DAW_MS26_WHEEL)) != 0;
    v->controlNoiseNeeded = (used & (1ull << DAW_MS26_WHITE_NOISE)) != 0;
    v->patchedTrigger = (inputs & (1ull << DAW_MS26_TRIGGER)) != 0;
    v->patchedEg1Trigger = (inputs & (1ull << DAW_MS26_EG1_TRIGGER)) != 0;
    v->patchedPanIn = (inputs & (1ull << DAW_MS26_PAN_IN)) != 0;

    // The audio-rate cords: OSC A, OSC B, NOISE, ESP OUT into PWM A / B (at 0.45, as the PWM
    // cords' control-rate share), DRIVE, AMP, PAN.
    static const long destinations[5] = {DAW_MS26_PWM_A, DAW_MS26_PWM_B, DAW_MS26_DRIVE_IN, DAW_MS26_INITIAL_GAIN, DAW_MS26_PAN_IN};
    static const long sources[4] = {DAW_MS26_OSC_A_OUT, DAW_MS26_OSC_B_OUT, DAW_MS26_WHITE_NOISE, DAW_MS26_ESP_AMP};
    for (int i = 0; i < 20; ++i) v->audioCord[i] = 0;
    v->audioCordsOn = false;
    v->audioCordsNoise = false;
    for (int d = 0; d < 5; ++d) {
        const long row = destinations[d] * DAW_MS26_CORDS_PER_INPUT;
        const float scale = d < 2 ? 0.45f : 1;
        for (long slot = 0; slot < DAW_MS26_CORDS_PER_INPUT; ++slot) {
            const long source = v->cordSource[row + slot];
            if (source < 0) break;
            for (int s = 0; s < 4; ++s) {
                if (sources[s] == source) {
                    v->audioCord[d * 4 + s] += (float)v->cordAmount[row + slot] * scale;
                    v->audioCordsOn = true;
                    if (s == 2) v->audioCordsNoise = true;
                }
            }
        }
    }

    // A cord takes an audio-rate source into pitch, cutoff or resonance: those sample the sound
    // on every control tick, so the voice ticks every 8 samples and steps its filters there.
    static const long sampled[6] = {DAW_MS26_PITCH_A, DAW_MS26_PITCH_B, DAW_MS26_HPF, DAW_MS26_LPF, DAW_MS26_HP_RES, DAW_MS26_LP_RES};
    v->fineControl = false;
    for (int j = 0; j < 6; ++j) {
        for (long slot = 0; slot < DAW_MS26_CORDS_PER_INPUT; ++slot) {
            const long source = v->cordSource[sampled[j] * DAW_MS26_CORDS_PER_INPUT + slot];
            if (source < 0) break;
            if (isAudioSource(source)) v->fineControl = true;
        }
    }
}

void daw_ms26_snap_smoothing(DAWMS26Voice *v) {
    v->smHPF = v->hpfCutoff; v->smLPF = v->lpfCutoff; v->smHPk = v->hpfPeak; v->smLPk = v->lpfPeak;
    v->smV1 = v->vco1Level; v->smV2 = v->vco2Level; v->smMaster = v->masterVolume; v->smNoise = v->noiseLevel;
    v->smRing = v->ringModDepth; v->smInit = v->initialGain; v->smDrive = v->filterDrive;
}

void daw_ms26_prepare_block(DAWMS26Voice *v) {
    v->noiseAlwaysNeeded = v->noiseWave1 || v->noiseLevel > 0.0001 || (v->routingActive && v->audioCordsNoise);
    v->eg1.loopEnabled = v->eg1Loop;
    v->eg1.triggerMode = v->eg1TriggerMode;
    v->eg2.snappy = v->eg2Snappy;
    envPrepareRates(v->eg1);
    envPrepareRates(v->eg2);
}

void daw_ms26_note_on(DAWMS26Voice *v, double freqHz, double velocity) {
    v->targetFreqHz = freqHz;
    v->midiVelocity = clampD(velocity, 0.0, 1.0);
    if (!v->active) {
        v->currentFreqHz = freqHz;
        daw_ms26_snap_smoothing(v);
        // A note out of silence: FOLLOW starts from nothing, as if it had fully let go.
        v->espEnvelope = 0;
        v->followListen = 0;
        v->followFeedback = 0;
    }
    v->keyboardGate = true;
    v->restrikeStage = 0;
    startLFOCycleForNote(*v);
    strikeEnvelopes(*v);
    v->active = true;
}

void daw_ms26_retune(DAWMS26Voice *v, double freqHz, double velocity) {
    v->targetFreqHz = freqHz;
    v->midiVelocity = clampD(velocity, 0.0, 1.0);
    v->keyboardGate = true;
    v->active = true;
}

void daw_ms26_note_off(DAWMS26Voice *v) {
    v->keyboardGate = false;
    if (!v->patchedTrigger) { envNoteOff(v->eg2); v->previousEG2Gate = false; }
    if (!v->patchedEg1Trigger) { envNoteOff(v->eg1); v->previousEG1Gate = false; }
}

void daw_ms26_render(DAWMS26Voice *const *voices, long count, long start, long end, long stretch,
                     bool panOn, const float *arc, const float *edge, double *left, double *right) {
    if (end <= start || count <= 0) return;
    DAWMS26Group g;
    freshGroup(g);
    const DAWMS26Voice &first = *voices[0];
    g.wave1Index = first.wave1;
    g.wave2Index = first.wave2;
    g.noiseWave1 = first.noiseWave1;
    g.ring2 = first.ring2;
    g.everyWave = first.everyWave;
    g.panOn = panOn;
    for (long lane = 0; lane < count; ++lane) gather(*voices[lane], g, lane);
    for (long position = start; position < end;) {
        const long n = end - position < stretch ? end - position : stretch;
        g.noiseOn = false;
        g.driveOn = false;
        g.fadeOn = false;
        g.espOn = false;
        for (long lane = 0; lane < count; ++lane) controlTick(*voices[lane], n, g, lane);
        daw_ms26_run(&g, n, arc, edge, left + position, right + position);
        position += n;
    }
    for (long lane = 0; lane < count; ++lane) scatter(*voices[lane], g, lane);
}

} // extern "C"
