// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// MS26's audio-rate voice loop in C++: oscillators, mixer, DRIVE, both filters, the amplifier,
// FOLLOW and PAN, four voices side by side in one vector (Native/MS26Control.cpp ticks the
// voices' controls and calls this for each control stretch of a group). The same
// arithmetic in the same order as the Swift loop it replaced, lane for lane, so the output is
// bit-identical (tools/soundlock ms26 part: INIT and every factory patch).
//
// Without FOLLOW nothing after the filters reaches the oscillators, so a stretch runs as two
// loops (`runPlain`): oscillators, mixer and DRIVE first, then filters and amplifier. Each loop's
// state fits in registers; the one loop with everything in it (`runGroup`, kept for FOLLOW) spilled
// to the stack every sample.

#include "DAWNative.h"

#pragma clang fp contract(off)

namespace {

typedef int daw_i4 __attribute__((ext_vector_type(4)));
typedef daw_f4 F4;
typedef daw_i4 I4;

inline F4 splat(float x) noexcept { return F4{x, x, x, x}; }
inline I4 bitsOf(F4 x) noexcept { return __builtin_bit_cast(I4, x); }
inline F4 floatsOf(I4 x) noexcept { return __builtin_bit_cast(F4, x); }

/// All ones where a < b.
inline I4 less(F4 a, F4 b) noexcept { return a < b; }
/// b where the mask is set, a elsewhere.
inline F4 select(I4 m, F4 a, F4 b) noexcept { return floatsOf((bitsOf(a) & ~m) | (bitsOf(b) & m)); }
inline F4 vmax(F4 a, F4 b) noexcept { return select(less(a, b), a, b); }
inline F4 vmin(F4 a, F4 b) noexcept { return select(less(b, a), a, b); }
inline F4 clamp(F4 x, float lo, float hi) noexcept { return vmin(vmax(x, splat(lo)), splat(hi)); }
/// 1 where x > 0, else 0.
inline F4 step(F4 x) noexcept { return floatsOf(less(F4{}, x) & bitsOf(splat(1.0f))); }
inline F4 wrap(F4 x) noexcept { return x - step(x - 1.0f); }
inline F4 vabs(F4 x) noexcept { return floatsOf(bitsOf(x) & I4{0x7FFFFFFF, 0x7FFFFFFF, 0x7FFFFFFF, 0x7FFFFFFF}); }

/// The voice's saturation curve: x (27 + x²) / (27 + 9x²), exactly ±1 from ±3 on.
inline F4 vtanh(F4 x) noexcept {
    const F4 c = clamp(x, -3.0f, 3.0f);
    const F4 c2 = c * c;
    return c * (27.0f + c2) / (27.0f + 9.0f * c2);
}

inline F4 blep(F4 t, F4 inv) noexcept {
    const F4 a = vmax(F4{}, 1.0f - t * inv);
    const F4 b = vmax(F4{}, 1.0f - (1.0f - t) * inv);
    return b * b - a * a;
}

inline F4 blamp(F4 t, F4 inv) noexcept {
    const F4 a = vmax(F4{}, 1.0f - t * inv);
    const F4 b = vmax(F4{}, 1.0f - (1.0f - t) * inv);
    return (a * a * a + b * b * b) * (1.0f / 3.0f);
}

/// A pulse width and the divisions the waves take of it.
struct Pulse {
    F4 width, halfOverWidth, halfOverRest, overWidth, overRest;
    explicit Pulse(F4 w) noexcept
        : width(w), halfOverWidth(0.5f / w), halfOverRest(0.5f / (1.0f - w)), overWidth(1.0f / w), overRest(1.0f / (1.0f - w)) {}
    Pulse() noexcept = default;
};

/// PW on a saw or wavetable: the first PW of the cycle plays the first half of the wave.
inline F4 warped(F4 t, const Pulse &pw, bool everyWave) noexcept {
    if (!everyWave) return t;
    const F4 first = t * pw.halfOverWidth;
    const F4 second = 0.5f + (t - pw.width) * pw.halfOverRest;
    return first + step(t - pw.width) * (second - first);
}

/// The 256-sample wavetable at t (0...1), linearly interpolated; the whole part of the position
/// comes from rounding through a float's mantissa.
inline F4 table(const float *samples, F4 t) noexcept {
    const F4 position = t * 256.0f;
    const F4 shifted = position + (8388608.0f - 0.5f);
    const daw_u4 index = __builtin_bit_cast(daw_u4, shifted) & 255u;
    const F4 fraction = position - (shifted - 8388608.0f);
    F4 s0, s1;
    for (int k = 0; k < 4; ++k) {
        const unsigned i0 = index[k];
        s0[k] = samples[i0];
        s1[k] = samples[(i0 + 1) & 255u];
    }
    return s0 + (s1 - s0) * fraction;
}

struct Tables { const float *arc, *edge; };

/// Wave: 0 saw, 1 square, 2 triangle, 3 arc table, 4 edge table (OscWave raw values 0, 1, 2, 6, 7).
template <int Wave>
inline F4 wave(F4 t, F4 dt, F4 inv, const Pulse &pw, bool everyWave, const Tables &tb) noexcept {
    if constexpr (Wave == 0) {          // saw
        return 2.0f * warped(t, pw, everyWave) - 1.0f - blep(t, inv);
    } else if constexpr (Wave == 1) {   // square
        const F4 shifted = wrap(t - pw.width + 1.0f);
        const F4 level = 1.0f - 2.0f * step(t - pw.width);
        return level + blep(t, inv) - blep(shifted, inv);
    } else if constexpr (Wave == 2) {   // triangle: rounded corners at PW and 0
        const F4 up = pw.overWidth;
        const F4 down = pw.overRest;
        const F4 rising = 2.0f * t * up - 1.0f;
        const F4 falling = 1.0f - 2.0f * (t - pw.width) * down;
        const F4 shifted = wrap(t - pw.width + 1.0f);
        const F4 corners = blamp(t, inv) - blamp(shifted, inv);
        return vmin(rising, falling) + up * down * dt * corners;
    } else if constexpr (Wave == 3) {
        return table(tb.arc, warped(t, pw, everyWave));
    } else {
        return table(tb.edge, warped(t, pw, everyWave));
    }
}

inline bool any(const F4 c[4]) noexcept {
    for (int k = 0; k < 4; ++k) {
        const F4 x = c[k];
        if (x[0] != 0 || x[1] != 0 || x[2] != 0 || x[3] != 0) return true;
    }
    return false;
}

/// What four cords into one destination add up to.
inline F4 sum(const F4 c[4], F4 a, F4 b, F4 n, F4 f) noexcept {
    F4 total = c[0] * a;
    total += c[1] * b;
    total += c[2] * n;
    total += c[3] * f;
    return total;
}

inline bool isZero(F4 x) noexcept { return x[0] == 0 && x[1] == 0 && x[2] == 0 && x[3] == 0; }

/// Each sample's four lanes summed, lane 0 + 1 + 2 + 3 in floats as the Swift loop did, four
/// samples at a time (the lanes turned into rows, then the rows added in that order).
inline F4 laneSums(const F4 *x) noexcept {
    const F4 lo01 = __builtin_shufflevector(x[0], x[1], 0, 4, 1, 5), hi01 = __builtin_shufflevector(x[0], x[1], 2, 6, 3, 7);
    const F4 lo23 = __builtin_shufflevector(x[2], x[3], 0, 4, 1, 5), hi23 = __builtin_shufflevector(x[2], x[3], 2, 6, 3, 7);
    const F4 lane0 = __builtin_shufflevector(lo01, lo23, 0, 1, 4, 5);
    const F4 lane1 = __builtin_shufflevector(lo01, lo23, 2, 3, 6, 7);
    const F4 lane2 = __builtin_shufflevector(hi01, hi23, 0, 1, 4, 5);
    const F4 lane3 = __builtin_shufflevector(hi01, hi23, 2, 3, 6, 7);
    return ((lane0 + lane1) + lane2) + lane3;
}

inline float laneSum(F4 x) noexcept { return x[0] + x[1] + x[2] + x[3]; }

/// Adds the stretch's lane sums into the output: `l` into `left` and `r` into `right`, or `l`
/// into both when PAN isn't patched (`r` null).
inline void addLanes(const F4 *l, const F4 *r, long n, double *left, double *right) noexcept {
    long i = 0;
    for (; i + 4 <= n; i += 4) {
        const F4 sl = laneSums(l + i);
        const F4 sr = r ? laneSums(r + i) : sl;
        for (int k = 0; k < 4; ++k) {
            left[i + k] += double(sl[k]);
            right[i + k] += double(sr[k]);
        }
    }
    for (; i < n; ++i) {
        const double sl = double(laneSum(l[i]));
        left[i] += sl;
        right[i] += r ? double(laneSum(r[i])) : sl;
    }
}

/// The longest control stretch (`MS26VoiceLanes.subBlock`).
constexpr long kMaxStretch = 16;

/// A voice without FOLLOW (nothing after the filters feeds back into the oscillators): the
/// oscillators, mixer and DRIVE for the whole stretch first, then the filters and amplifier, then
/// the lanes into the output. Each loop keeps its own state in registers; the arithmetic per sample
/// is the fused loop's, in the same order. ESP OUT is silent without FOLLOW, so the audio-rate
/// cords read the held `feedback` as the fused loop does.
template <int A, int B>
void runPlain(DAWMS26Group &g, long n, const Tables &tb, double *left, double *right) {
    F4 mixedAt[kMaxStretch], vco1At[kMaxStretch], vco2At[kMaxStretch], noiseAt[kMaxStretch];
    const F4 feedback = g.feedback;
    const bool cordsOn = g.cordsOn;
    const bool cordsAmpOn = cordsOn && any(g.cords.amp);
    const bool cordsPanOn = cordsOn && any(g.cords.pan);
    const bool keepSources = cordsAmpOn || cordsPanOn;
    {
        F4 lastA = g.lastA, lastB = g.lastB;
        F4 phase1 = g.phase1, phase2 = g.phase2;
        daw_u4 noiseState = g.noise;
        F4 pwA = g.pwA, pwB = g.pwB, drive = g.drive;
        const F4 dt1 = g.dt1, dt2 = g.dt2, inverseDt1 = g.inverseDt1, inverseDt2 = g.inverseDt2;
        const F4 pwAStep = g.pwAStep, pwBStep = g.pwBStep, driveStep = g.driveStep;
        const F4 level1 = g.level1, level2 = g.level2, ringLevel = g.ringLevel, noiseLevel = g.noiseLevel;
        const bool everyWave = g.everyWave, noiseWave1 = g.noiseWave1, ring2 = g.ring2;
        const bool noiseOn = g.noiseOn, driveOn = g.driveOn;
        const bool cordsDriveOn = cordsOn && any(g.cords.drive);
        const bool steadyA = isZero(pwAStep) && !(cordsOn && any(g.cords.pwmA));
        const bool steadyB = isZero(pwBStep) && !(cordsOn && any(g.cords.pwmB));
        const Pulse heldA = steadyA ? Pulse(clamp(pwA, 0.05f, 0.95f)) : Pulse();
        const Pulse heldB = steadyB ? Pulse(clamp(pwB, 0.05f, 0.95f)) : Pulse();
        for (long i = 0; i < n; ++i) {
            F4 noise{};
            if (noiseOn) {
                daw_u4 x = noiseState;
                x ^= x << 13;
                x ^= x >> 17;
                x ^= x << 5;
                noiseState = x;
                const F4 unit = __builtin_bit_cast(F4, (x >> 9) | 0x3F800000u);
                noise = unit * 2.0f - 3.0f;
            }
            pwA += pwAStep;
            pwB += pwBStep;
            phase1 = wrap(phase1 + dt1);
            phase2 = wrap(phase2 + dt2);
            Pulse pulseA = heldA, pulseB = heldB;
            if (!steadyA) {
                F4 width = pwA;
                if (cordsOn) width += sum(g.cords.pwmA, lastA, lastB, noise, feedback);
                pulseA = Pulse(clamp(width, 0.05f, 0.95f));
            }
            if (!steadyB) {
                F4 width = pwB;
                if (cordsOn) width += sum(g.cords.pwmB, lastA, lastB, noise, feedback);
                pulseB = Pulse(clamp(width, 0.05f, 0.95f));
            }
            const F4 a = wave<A>(phase1, dt1, inverseDt1, pulseA, everyWave, tb);
            const F4 b = wave<B>(phase2, dt2, inverseDt2, pulseB, everyWave, tb);
            const F4 vco1 = noiseWave1 ? noise : a;
            const F4 vco2 = ring2 ? 1.0f - 2.0f * step(-(a * b)) : b;
            lastA = vco1;
            lastB = vco2;
            F4 mixed = level1 * vco1;
            mixed += level2 * vco2;
            mixed += ringLevel * (a * b);
            mixed += noiseLevel * noise;
            if (driveOn) {
                drive += driveStep;
                F4 amount = drive;
                if (cordsDriveOn) amount += sum(g.cords.drive, vco1, vco2, noise, feedback);
                amount = clamp(amount, 0.0f, 1.5f);
                const F4 push = 1.0f + amount * 6.0f;
                const F4 makeup = 0.92f + 0.08f / (1.0f + amount);
                const F4 driven = vtanh(mixed * push) * makeup;
                mixed += step(amount - 0.001f) * (driven - mixed);
            }
            mixedAt[i] = mixed;
            if (keepSources) { vco1At[i] = vco1; vco2At[i] = vco2; noiseAt[i] = noise; }
        }
        g.phase1 = phase1; g.phase2 = phase2; g.noise = noiseState;
        g.lastA = lastA; g.lastB = lastB;
    }

    F4 outAt[kMaxStretch], rightAt[kMaxStretch];
    const bool panOn = g.panOn;
    {
        F4 hp1 = g.hp1, hp2 = g.hp2, lp1 = g.lp1, lp2 = g.lp2;
        F4 hpG = g.hpG, hpA1 = g.hpA1, hpA2 = g.hpA2, lpG = g.lpG, lpA1 = g.lpA1, lpA2 = g.lpA2;
        const F4 hpGStep = g.hpGStep, hpA1Step = g.hpA1Step, hpA2Step = g.hpA2Step, hpK = g.hpK, hpDrive = g.hpDrive, hpOut = g.hpOut;
        const F4 lpGStep = g.lpGStep, lpA1Step = g.lpA1Step, lpA2Step = g.lpA2Step, lpDrive = g.lpDrive, lpOut = g.lpOut;
        F4 amp = g.amp, pan = g.pan, fade = g.fade;
        const F4 ampStep = g.ampStep, panStep = g.panStep, fadeStep = g.fadeStep, gain = g.gain;
        const bool fadeOn = g.fadeOn;
        for (long i = 0; i < n; ++i) {
            const F4 mixed = mixedAt[i];
            hpG += hpGStep; hpA1 += hpA1Step; hpA2 += hpA2Step;
            const F4 hv1 = hpA1 * hp1 + hpA2 * (mixed - hp2);
            const F4 hv2 = hp2 + hpG * hv1;
            const F4 high = mixed - hpK * hv1 - hv2;
            hp1 = hv1;
            hp2 = hv2;
            const F4 afterHigh = vtanh(high * hpDrive) * hpOut;
            lpG += lpGStep; lpA1 += lpA1Step; lpA2 += lpA2Step;
            const F4 lv1 = lpA1 * lp1 + lpA2 * (afterHigh - lp2);
            const F4 lv2 = lp2 + lpG * lv1;
            lp1 = lv1;
            lp2 = lv2;
            const F4 filtered = vtanh(lv2 * lpDrive) * lpOut;
            amp += ampStep;
            F4 level = amp;
            if (cordsAmpOn) level += sum(g.cords.amp, vco1At[i], vco2At[i], noiseAt[i], feedback);
            level = clamp(level, 0.0f, 1.0f);
            F4 voiceGain = gain;
            if (fadeOn) {
                fade += fadeStep;
                voiceGain *= vmax(fade, F4{});
            }
            const F4 output = clamp(filtered * level * voiceGain, -1.0f, 1.0f);
            if (panOn) {
                pan += panStep;
                F4 position = pan;
                if (cordsPanOn) position += sum(g.cords.pan, vco1At[i], vco2At[i], noiseAt[i], feedback);
                position = clamp(position, -1.0f, 1.0f);
                outAt[i] = output * vmin(splat(1.0f), 1.0f - position);
                rightAt[i] = output * vmin(splat(1.0f), 1.0f + position);
            } else {
                outAt[i] = output;
            }
        }
        g.hp1 = hp1; g.hp2 = hp2; g.lp1 = lp1; g.lp2 = lp2;
    }
    addLanes(outAt, panOn ? rightAt : nullptr, n, left, right);
}

template <int A, int B>
void runGroup(DAWMS26Group &g, long n, const Tables &tb, double *left, double *right) {
    if (!g.espOn && n <= kMaxStretch) {
        runPlain<A, B>(g, n, tb, left, right);
        return;
    }
    // Sources.
    F4 phase1 = g.phase1, phase2 = g.phase2, lastA = g.lastA, lastB = g.lastB;
    daw_u4 noiseState = g.noise;
    F4 pwA = g.pwA, pwB = g.pwB, drive = g.drive;
    const F4 dt1 = g.dt1, dt2 = g.dt2, inverseDt1 = g.inverseDt1, inverseDt2 = g.inverseDt2;
    const F4 pwAStep = g.pwAStep, pwBStep = g.pwBStep, driveStep = g.driveStep;
    const F4 level1 = g.level1, level2 = g.level2, ringLevel = g.ringLevel, noiseLevel = g.noiseLevel, extLevel = g.extLevel;
    const bool everyWave = g.everyWave, noiseWave1 = g.noiseWave1, ring2 = g.ring2;
    const bool noiseOn = g.noiseOn, cordsOn = g.cordsOn, driveOn = g.driveOn, extOn = g.espOn;
    const bool cordsDriveOn = cordsOn && any(g.cords.drive);
    // Each pulse width with its divisions, kept for the stretch while nothing moves it.
    const bool steadyA = isZero(pwAStep) && !(cordsOn && any(g.cords.pwmA));
    const bool steadyB = isZero(pwBStep) && !(cordsOn && any(g.cords.pwmB));
    const Pulse heldA = steadyA ? Pulse(clamp(pwA, 0.05f, 0.95f)) : Pulse();
    const Pulse heldB = steadyB ? Pulse(clamp(pwB, 0.05f, 0.95f)) : Pulse();
    // Filters.
    F4 hp1 = g.hp1, hp2 = g.hp2, lp1 = g.lp1, lp2 = g.lp2;
    F4 hpG = g.hpG, hpA1 = g.hpA1, hpA2 = g.hpA2, lpG = g.lpG, lpA1 = g.lpA1, lpA2 = g.lpA2;
    const F4 hpGStep = g.hpGStep, hpA1Step = g.hpA1Step, hpA2Step = g.hpA2Step, hpK = g.hpK, hpDrive = g.hpDrive, hpOut = g.hpOut;
    const F4 lpGStep = g.lpGStep, lpA1Step = g.lpA1Step, lpA2Step = g.lpA2Step, lpDrive = g.lpDrive, lpOut = g.lpOut;
    // Output.
    F4 amp = g.amp, pan = g.pan, fade = g.fade, listen = g.listen, follow = g.follow, peak = g.peak;
    const F4 ampStep = g.ampStep, panStep = g.panStep, fadeStep = g.fadeStep, gain = g.gain, velocity = g.velocity;
    const F4 listenTarget = g.listenTarget, listenGlide = g.listenGlide, espGain = g.espGain;
    const F4 followScale = g.followScale, followAttack = g.followAttack, followRelease = g.followRelease;
    const bool cordsAmpOn = cordsOn && any(g.cords.amp);
    const bool cordsPanOn = cordsOn && any(g.cords.pan);
    const bool fadeOn = g.fadeOn, espOn = g.espOn, panOn = g.panOn;
    F4 feedback = g.feedback;

    for (long i = 0; i < n; ++i) {
        // Noise, both oscillators (with PWM), the mixer and DRIVE.
        F4 noise{};
        if (noiseOn) {
            daw_u4 x = noiseState;
            x ^= x << 13;
            x ^= x >> 17;
            x ^= x << 5;
            noiseState = x;
            // The top 23 bits as a float's mantissa: 1 ..< 2, then -1 ..< 1.
            const F4 unit = __builtin_bit_cast(F4, (x >> 9) | 0x3F800000u);
            noise = unit * 2.0f - 3.0f;
        }
        pwA += pwAStep;
        pwB += pwBStep;
        phase1 = wrap(phase1 + dt1);
        phase2 = wrap(phase2 + dt2);
        Pulse pulseA = heldA, pulseB = heldB;
        if (!steadyA) {
            F4 width = pwA;
            if (cordsOn) width += sum(g.cords.pwmA, lastA, lastB, noise, feedback);
            pulseA = Pulse(clamp(width, 0.05f, 0.95f));
        }
        if (!steadyB) {
            F4 width = pwB;
            if (cordsOn) width += sum(g.cords.pwmB, lastA, lastB, noise, feedback);
            pulseB = Pulse(clamp(width, 0.05f, 0.95f));
        }
        const F4 a = wave<A>(phase1, dt1, inverseDt1, pulseA, everyWave, tb);
        const F4 b = wave<B>(phase2, dt2, inverseDt2, pulseB, everyWave, tb);
        const F4 vco1 = noiseWave1 ? noise : a;
        const F4 vco2 = ring2 ? 1.0f - 2.0f * step(-(a * b)) : b;
        lastA = vco1;
        lastB = vco2;

        F4 mixed = level1 * vco1;
        mixed += level2 * vco2;
        mixed += ringLevel * (a * b);
        mixed += noiseLevel * noise;
        if (extOn) mixed += extLevel * feedback;
        if (driveOn) {
            drive += driveStep;
            F4 amount = drive;
            if (cordsDriveOn) amount += sum(g.cords.drive, vco1, vco2, noise, feedback);
            amount = clamp(amount, 0.0f, 1.5f);
            const F4 push = 1.0f + amount * 6.0f;
            const F4 makeup = 0.92f + 0.08f / (1.0f + amount);
            const F4 driven = vtanh(mixed * push) * makeup;
            mixed += step(amount - 0.001f) * (driven - mixed);
        }

        // The high-pass, then the low-pass, each a state-variable filter with its saturation.
        hpG += hpGStep; hpA1 += hpA1Step; hpA2 += hpA2Step;
        const F4 hv1 = hpA1 * hp1 + hpA2 * (mixed - hp2);
        const F4 hv2 = hp2 + hpG * hv1;
        const F4 high = mixed - hpK * hv1 - hv2;
        hp1 = hv1;
        hp2 = hv2;
        const F4 afterHigh = vtanh(high * hpDrive) * hpOut;
        lpG += lpGStep; lpA1 += lpA1Step; lpA2 += lpA2Step;
        const F4 lv1 = lpA1 * lp1 + lpA2 * (afterHigh - lp2);
        const F4 lv2 = lp2 + lpG * lv1;
        lp1 = lv1;
        lp2 = lv2;
        const F4 filtered = vtanh(lv2 * lpDrive) * lpOut;

        // The amplifier (ENV 1 and AMP cords), the steal fade, FOLLOW listening, and PAN.
        amp += ampStep;
        F4 level = amp;
        if (cordsAmpOn) level += sum(g.cords.amp, vco1, vco2, noise, feedback);
        level = clamp(level, 0.0f, 1.0f);
        F4 voiceGain = gain;
        if (fadeOn) {
            fade += fadeStep;
            voiceGain *= vmax(fade, F4{});
        }
        const F4 output = clamp(filtered * level * voiceGain, -1.0f, 1.0f);
        if (espOn) {
            // FOLLOW hears this note after the filter and amplifier, only while it is held.
            listen += (listenTarget - listen) * listenGlide;
            const F4 heard = filtered * level * (velocity * listen);
            feedback = vtanh(heard * espGain);
            const F4 magnitude = vabs(feedback);
            peak = vmax(peak, magnitude);
            const F4 target = magnitude * followScale;
            const F4 rate = followRelease + step(target - follow) * (followAttack - followRelease);
            follow += (target - follow) * rate;
        }
        // The lanes summed into the output, as the Swift loop did: lane 0 + 1 + 2 + 3 in floats.
        if (panOn) {
            pan += panStep;
            F4 position = pan;
            if (cordsPanOn) position += sum(g.cords.pan, vco1, vco2, noise, feedback);
            position = clamp(position, -1.0f, 1.0f);
            const F4 l = output * vmin(splat(1.0f), 1.0f - position);
            const F4 r = output * vmin(splat(1.0f), 1.0f + position);
            left[i] += double(l[0] + l[1] + l[2] + l[3]);
            right[i] += double(r[0] + r[1] + r[2] + r[3]);
        } else {
            const double s = double(output[0] + output[1] + output[2] + output[3]);
            left[i] += s;
            right[i] += s;
        }
    }
    g.phase1 = phase1; g.phase2 = phase2; g.lastA = lastA; g.lastB = lastB; g.noise = noiseState;
    g.hp1 = hp1; g.hp2 = hp2; g.lp1 = lp1; g.lp2 = lp2;
    g.listen = listen; g.follow = follow; g.peak = peak;
    g.feedback = feedback;
}

template <int A>
void runA(DAWMS26Group &g, long n, const Tables &tb, double *l, double *r) {
    switch (g.wave2Index) {
    case 0: runGroup<A, 0>(g, n, tb, l, r); break;
    case 1: runGroup<A, 1>(g, n, tb, l, r); break;
    case 2: runGroup<A, 2>(g, n, tb, l, r); break;
    case 6: runGroup<A, 3>(g, n, tb, l, r); break;
    default: runGroup<A, 4>(g, n, tb, l, r); break;
    }
}

}  // namespace

extern "C" void daw_ms26_run(DAWMS26Group *g, long n, const float *arc, const float *edge,
                             double *left, double *right) {
    const Tables tb{arc, edge};
    switch (g->wave1Index) {
    case 0: runA<0>(*g, n, tb, left, right); break;
    case 1: runA<1>(*g, n, tb, left, right); break;
    case 2: runA<2>(*g, n, tb, left, right); break;
    case 6: runA<3>(*g, n, tb, left, right); break;
    default: runA<4>(*g, n, tb, left, right); break;
    }
}
