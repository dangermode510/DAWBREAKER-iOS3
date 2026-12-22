// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// The amp modules' 2x-rate engines in C++ (Catalog/Modules/FXAmps.swift): the tube heads
// (BRITISH TUBE LEAD, FLEXI AMP), SVT CLASSIC and PRE AMP. Both channels of the stereo pair run
// side by side in two-float vectors, exactly as the Swift SIMD2 code they replace did: the same
// arithmetic in the same order (contraction off), so the output is bit-identical
// (tools/native/check.sh against the frozen Swift in tools/native/amps.swift).
//
// The tube stages run a stage at a time over 256-sample stretches (the stretch's pairs on the
// stack), as the Swift did; the stages' states are locals for each pass.

#include "DAWNative.h"

#pragma clang fp contract(off)

namespace {

using F2 = daw_f2;
using D2 = daw_d2;
typedef int I2 __attribute__((ext_vector_type(2)));

inline F2 splat(float x) noexcept { return F2{x, x}; }
inline I2 bitsOf(F2 x) noexcept { return __builtin_bit_cast(I2, x); }
inline F2 floatsOf(I2 x) noexcept { return __builtin_bit_cast(F2, x); }
/// Swift's pointwiseMax / pointwiseMin (`a < b ? b : a`, `b < a ? b : a`): one max / min
/// instruction each, the same lane for equal inputs.
inline F2 vmax(F2 a, F2 b) noexcept { return a < b ? b : a; }
inline F2 vmin(F2 a, F2 b) noexcept { return b < a ? b : a; }

/// Shaper.tanhFast on a pair (Engine/DSPKit.swift), step for step.
inline F2 tanhFast(F2 x) noexcept {
    const F2 x2 = x * x;
    F2 a = x2 + 378.0f;
    a = a * x2 + 17325.0f;
    a = a * x2 + 135135.0f;
    a = a * x;
    F2 b = x2 * 28.0f + 3150.0f;
    b = b * x2 + 62370.0f;
    b = b * x2 + 135135.0f;
    const F2 q = a / b;
    return vmax(vmin(q, splat(1)), splat(-1));
}

/// Shaper.expNegative: e^x for x ≤ 0, the exponent bits written directly.
inline F2 expNegative(F2 x) noexcept {
    const F2 t = vmax(x, splat(-87)) * 1.44269504f;
    const F2 r = t + 12582912.0f;
    const I2 whole = bitsOf(r) - 0x4B400000;
    const F2 f = t - (r - 12582912.0f);
    F2 p = 1.5403530e-4f * f + 1.3333558e-3f;
    p = p * f + 9.6181291e-3f;
    p = p * f + 5.5504109e-2f;
    p = p * f + 0.24022651f;
    p = p * f + 0.69314718f;
    p = p * f + 1.0f;
    return p * floatsOf((whole + 127) << 23);
}

/// Tube.triode on a pair: grid conduction (tanh) above zero, the cutoff side's exponential below.
inline F2 triodeCurve(F2 x) noexcept {
    const F2 cut = vmin(x, F2{});
    return tanhFast(vmax(x, F2{})) + 1.4f * (expNegative(vmax(cut, splat(-12)) * (1.0f / 1.4f)) - 1.0f);
}

/// The slope of the cutoff side from its value: c / 1.4 + 1 (TriodeStage's constant, taken in
/// Double and rounded once, as Swift's `Float(1 / 1.4)` does).
constexpr float kCutoffSlope = static_cast<float>(1.0 / 1.4);

/// TriodeStage.process (Catalog/Modules/FXKit.swift) on a local copy of the stage. The
/// coefficients are held as pairs (the same value in both lanes; x × pair is x × scalar lane by
/// lane), so the compiler keeps each in a register instead of rebuilding it every sample.
struct Triode {
    const F2 hpPole, lpPole, gain, dcPole;
    F2 hp, lp, dcIn, dcOut, bias;
    const F2 op;
    F2 curve;
    long exactIn;

    explicit Triode(const DAWTriode &s) noexcept
        : hpPole(splat(s.hpPole)), lpPole(splat(s.lpPole)), gain(splat(s.gain)), dcPole(splat(s.dcPole)), hp(s.hp), lp(s.lp),
          dcIn(s.dcIn), dcOut(s.dcOut), bias(s.bias), op(s.operatingPoint), curve(s.biasCurve), exactIn(s.exactIn) {}
    void store(DAWTriode &s) const noexcept {
        s.hp = hp; s.lp = lp; s.dcIn = dcIn; s.dcOut = dcOut; s.bias = bias; s.biasCurve = curve; s.exactIn = exactIn;
    }
    inline F2 operator()(F2 x) noexcept {
        hp = x + hpPole * (hp - x);
        const F2 v = (x - hp) * gain;
        // Grid current charges the coupling cap on loud peaks: the bias walks negative.
        const F2 was = bias;
        const F2 over = v + bias + op - 0.6f;
        const F2 charged = bias - over * 0.00004f;
        bias = over > 0.0f ? charged : bias * 0.99995f;
        const F2 at = bias + op;
        if (exactIn > 0) {
            exactIn -= 1;
            const F2 cutoffSlope = curve * kCutoffSlope + 1.0f;
            const F2 slope = at > 0.0f ? 1.0f - curve * curve : cutoffSlope;
            curve += slope * (bias - was);
        } else {
            exactIn = 63;
            curve = triodeCurve(at);
        }
        const F2 y = triodeCurve(v + at) - curve;
        lp = y + lpPole * (lp - y);
        const F2 out = lp - dcIn + dcPole * dcOut;
        dcIn = lp; dcOut = out;
        return out;
    }
};

/// DAWBiquadPair.process on a local copy.
struct Biquad {
    const F2 b0, b1, b2, a1, a2;   // each coefficient in both lanes
    F2 x1, x2, y1, y2;
    explicit Biquad(const DAWBiquadLanes &s) noexcept
        : b0(splat(s.b0)), b1(splat(s.b1)), b2(splat(s.b2)), a1(splat(s.a1)), a2(splat(s.a2)), x1(s.x1), x2(s.x2), y1(s.y1), y2(s.y2) {}
    void store(DAWBiquadLanes &s) const noexcept { s.x1 = x1; s.x2 = x2; s.y1 = y1; s.y2 = y2; }
    inline F2 operator()(F2 x) noexcept {
        const F2 y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
        x2 = x1; x1 = x; y2 = y1; y1 = y;
        return y;
    }
};

/// ToneStack.process on a local copy.
struct Stack {
    double b0, b1, b2, b3, a1, a2, a3;
    D2 z1, z2, z3;
    explicit Stack(const DAWToneStack &s) noexcept
        : b0(s.b0), b1(s.b1), b2(s.b2), b3(s.b3), a1(s.a1), a2(s.a2), a3(s.a3), z1(s.z1), z2(s.z2), z3(s.z3) {}
    void store(DAWToneStack &s) const noexcept { s.z1 = z1; s.z2 = z2; s.z3 = z3; }
    inline F2 operator()(F2 xf) noexcept {
        const D2 x = __builtin_convertvector(xf, D2);
        const D2 y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y + z3;
        z3 = b3 * x - a3 * y;
        return __builtin_convertvector(y, F2);
    }
};

/// Samples per pass: each stage runs over a stretch this long before the next one starts.
constexpr long kStretch = 256;

/// One triode over a stretch of pairs in place, its state a local for the loop. A stage at a
/// time carries only its own few states from sample to sample, so the processor overlaps the
/// curves of neighbouring samples instead of waiting on every stage of one sample in a row
/// (one pass through all stages per sample measured 20–40 % slower).
inline void triodePass(DAWTriode &state, F2 *__restrict p, long n) noexcept {
    Triode s(state);
    for (long i = 0; i < n; ++i) p[i] = s(p[i]);
    s.store(state);
}

/// The tube amp over one stretch.
inline void tubeAmpStretch(DAWTubeAmp *a, float *__restrict wl, float *__restrict wr, long n) noexcept {
    F2 p[kStretch];
    const float k = a->glide, gTarget = a->gainPot, topTarget = a->topTarget, sagDepth = a->sagDepth;
    {
        Triode s1(a->s1);
        float g = a->gainNow < 0 ? gTarget : a->gainNow;
        for (long i = 0; i < n; ++i) { g += (gTarget - g) * k; p[i] = s1(F2{wl[i], wr[i]}) * g; }
        s1.store(a->s1); a->gainNow = g;
    }
    if (a->stages > 1) triodePass(a->s2, p, n);
    if (a->stages > 2) triodePass(a->s3, p, n);
    if (a->stages > 3) triodePass(a->s4, p, n);
    Stack tone(a->stack);
    Biquad lp(a->xLP);
    F2 env = a->sagEnv;
    const F2 attack = splat(a->sagAttack), release = splat(a->sagRelease);
    float top = a->topNow < 0 ? topTarget : a->topNow;
    for (long i = 0; i < n; ++i) {
        top += (topTarget - top) * k;
        // The tone stack is passive: it loses about 10 dB, which the next stage makes back up.
        const F2 v = tone(p[i]) * 3.0f;
        // Power stage: the master sets how hard it is driven; the supply sags with the load.
        const F2 sagged = 1.0f - sagDepth * vmin(env, splat(1));
        const F2 y = tanhFast(v * (top * sagged));
        const F2 load = vmax(y, -y);
        const F2 rate = load > env ? attack : release;
        env += (load - env) * rate;
        const F2 out = lp(y);
        wl[i] = out[0]; wr[i] = out[1];
    }
    tone.store(a->stack); lp.store(a->xLP);
    a->sagEnv = env; a->topNow = top;
}

/// SVT CLASSIC over one stretch.
inline void bassAmpStretch(DAWBassAmp *a, float *__restrict wl, float *__restrict wr, long n) noexcept {
    F2 p[kStretch];
    const float k = a->glide, gTarget = a->gainPot, dTarget = a->drive;
    {
        Biquad inHP(a->inHP);
        Triode s1(a->s1);
        float g = a->gainNow < 0 ? gTarget : a->gainNow;
        for (long i = 0; i < n; ++i) { g += (gTarget - g) * k; p[i] = s1(inHP(F2{wl[i], wr[i]})) * g; }
        inHP.store(a->inHP); s1.store(a->s1); a->gainNow = g;
    }
    triodePass(a->s2, p, n);
    Biquad bass(a->eq[0]), mid(a->eq[1]), treb(a->eq[2]), ulLo(a->eq[3]), ulScoop(a->eq[4]), ulHi(a->eq[5]), lp(a->xLP);
    F2 sag = a->sag;
    float d = a->driveNow < 0 ? dTarget : a->driveNow;
    for (long i = 0; i < n; ++i) {
        d += (dTarget - d) * k;
        const F2 v = ulHi(ulScoop(ulLo(treb(mid(bass(p[i]))))));
        const F2 sagged = 1.0f - 0.25f * vmin(sag, splat(1));
        const F2 y = tanhFast(v * d * sagged);
        sag += (vmax(y, -y) - sag) * 0.0005f;
        const F2 out = lp(y);
        wl[i] = out[0]; wr[i] = out[1];
    }
    bass.store(a->eq[0]); mid.store(a->eq[1]); treb.store(a->eq[2]);
    ulLo.store(a->eq[3]); ulScoop.store(a->eq[4]); ulHi.store(a->eq[5]); lp.store(a->xLP);
    a->sag = sag; a->driveNow = d;
}

}  // namespace

extern "C" void daw_tube_amp_run(DAWTubeAmp *a, float *wl, float *wr, long n) {
    for (long at = 0; at < n; at += kStretch) tubeAmpStretch(a, wl + at, wr + at, n - at < kStretch ? n - at : kStretch);
}

extern "C" void daw_bass_amp_run(DAWBassAmp *a, float *wl, float *wr, long n) {
    for (long at = 0; at < n; at += kStretch) bassAmpStretch(a, wl + at, wr + at, n - at < kStretch ? n - at : kStretch);
}

extern "C" void daw_pre_amp_run(DAWPreAmp *a, float *__restrict wl, float *__restrict wr, long n) {
    Biquad hp1(a->hp1), hp2(a->hp2), imp(a->imp), impLow(a->impLow), src(a->src), xfmrLow(a->xfmrLow);
    Triode stage(a->stage);
    const float k = a->glide, dTarget = a->drive, xfmr = a->xfmrAmount, idle = a->idleSlope;
    const bool hpOn = a->hpOn;
    float d = a->driveNow < 0 ? dTarget : a->driveNow;
    for (long i = 0; i < n; ++i) {
        d += (dTarget - d) * k;
        F2 v = F2{wl[i], wr[i]};
        if (hpOn) v = hp2(hp1(v));
        v = src(impLow(imp(v)));
        // Input transformer: the core saturates first in the lows.
        const F2 lo = xfmrLow(v);
        v += (tanhFast(lo * 1.5f) / 1.5f - lo) * xfmr;
        const F2 out = stage(v * d) / (d * 0.85f * idle);
        wl[i] = out[0]; wr[i] = out[1];
    }
    hp1.store(a->hp1); hp2.store(a->hp2); imp.store(a->imp); impLow.store(a->impLow);
    src.store(a->src); xfmrLow.store(a->xfmrLow); stage.store(a->stage);
    a->driveNow = d;
}
