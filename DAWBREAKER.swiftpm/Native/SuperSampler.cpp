// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// SUPER SAMPLER's sample loop in C++ (Engine/Kit/SuperSamplerDSP.swift owns the memory and sets
// each block's controls): input gain, PRE FILTER, the core (RATE, BITS and DRIVE in the ORDER
// picked, at the host rate or twice it), POST FILTER, NOISE, GAIN MATCH, the aligned MIX, the
// quality-change dip and OUTPUT, with the 32-frame control rate (rate, bit and drive glides,
// the resampler's filters, the level trackers' gains). Same arithmetic in the same order as the
// Swift engine it replaced (contraction off), so the output is bit-identical
// (tools/native/check.sh against the frozen Swift in tools/native/supersampler.swift).

#include "DAWNative.h"

#include <math.h>

#pragma clang fp contract(off)

#include "DSPMath.h"
#include "Oversampler2x.h"

namespace {

using daw::smin;
using daw::smax;
using daw::dmin;
using daw::dmax;
using daw::bipolar;
using daw::unit;

constexpr long kMaxSections = 16;
constexpr float kLatency = 23;        // SuperSampler.latency (the oversampler's)
/// Swift's Double.pi.
constexpr double kPi = 3.141592653589793;

// MARK: Parts

/// Glide1.next.
inline float next(DAWGlide1 &g) noexcept { g.value += (g.target - g.value) * g.coef; return g.value; }

using F2 = daw_f2;

/// SVFCascade.process (SVFSection.low / band / high) on both channels' cascades at once, one per
/// lane. The two sides are always set alike (same settings, same rate), so the left side's
/// coefficients serve both.
[[gnu::always_inline]] inline F2 svfStep2(const DAWSVFSection &c, DAWSVFSection &l, DAWSVFSection &r, F2 x, F2 &v1) noexcept {
    const F2 ic1{l.ic1, r.ic1}, ic2{l.ic2, r.ic2};
    const F2 a1{c.a1, c.a1}, a2{c.a2, c.a2}, a3{c.a3, c.a3};
    const F2 v3 = x - ic2;
    v1 = a1 * ic1 + a2 * v3;
    const F2 v2 = ic2 + a2 * ic1 + a3 * v3;
    const F2 n1 = 2 * v1 - ic1, n2 = 2 * v2 - ic2;
    l.ic1 = n1.x; r.ic1 = n1.y; l.ic2 = n2.x; r.ic2 = n2.y;
    return v2;
}
[[gnu::always_inline]] inline void cascade2(DAWSVFCascade &cl, DAWSVFCascade &cr, float &l, float &r) noexcept {
    F2 y{l, r}, v1;
    if (cl.band) {
        svfStep2(cl.s[0], cl.s[0], cr.s[0], y, v1);
        const F2 k{cl.s[0].k, cl.s[0].k};
        y = k * v1;
    } else {
        const long n = cl.count, h = cl.highCount;
        long k = 0;
        while (k < h) {
            const F2 v2 = svfStep2(cl.s[k], cl.s[k], cr.s[k], y, v1);
            const F2 kk{cl.s[k].k, cl.s[k].k};
            y = y - kk * v1 - v2;
            k += 1;
        }
        while (k < n) { y = svfStep2(cl.s[k], cl.s[k], cr.s[k], y, v1); k += 1; }
    }
    l = y.x; r = y.y;
}

inline void reset(DAWSVFCascade &c) noexcept {
    for (long k = 0; k < kMaxSections; ++k) { c.s[k].ic1 = 0; c.s[k].ic2 = 0; }
}

/// SuperSampler.sectionQ: the Q of section `k` of an `n`-section Butterworth cascade.
inline double sectionQ(long k, long n, double resonance) noexcept {
    const double q = 1 / (2 * cos(static_cast<double>(2 * (n - 1 - k) + 1) * kPi / static_cast<double>(4 * n)));
    return k == n - 1 ? q * (1 + 11 * resonance * resonance) : q;
}
/// SVFSection.set.
inline void svfSet(DAWSVFSection &s, double cutoff, double q, double sampleRate) noexcept {
    const double g = tan(kPi * dmin(cutoff, 0.49 * sampleRate) / sampleRate);
    const double kk = 1 / dmax(q, 0.05);
    const double aa1 = 1 / (1 + g * (g + kk));
    s.a1 = static_cast<float>(aa1); s.a2 = static_cast<float>(g * aa1); s.a3 = static_cast<float>(g * g * aa1);
    s.k = static_cast<float>(kk);
}
/// SVFCascade.lowPass with no resonance (the resampler's filters).
inline void lowPass(DAWSVFCascade &c, long n, double cutoff, double sampleRate) noexcept {
    c.count = n < kMaxSections ? n : kMaxSections; c.highCount = 0; c.band = false;
    for (long k = 0; k < c.count; ++k) svfSet(c.s[k], cutoff, sectionQ(k, c.count, 0), sampleRate);
}

/// DCBlocker.process, DAWOnePole.process / highpass.
inline float dcBlock(daw_dcblock &d, float x) noexcept {
    const float y = x - d.x1 + d.r * d.y1;
    d.x1 = x; d.y1 = y;
    return y;
}
inline float onePole(daw_onepole &p, float x) noexcept { p.z = x + p.a * (p.z - x); return p.z; }
inline float onePoleHigh(daw_onepole &p, float x) noexcept { return x - onePole(p, x); }

// MARK: Drive curves (SuperSampler.fastTanh / shape)

inline float fastTanh(float x) noexcept {
    if (x >= 3) return 1;
    if (x <= -3) return -1;
    const float x2 = x * x;
    return x * (27 + x2) / (27 + 9 * x2);
}

inline float shape(float x, long mode) noexcept {
    switch (mode) {
    case 1: return smin(1, smax(-1, x));
    case 2: {                                        // TUBE: asymmetric, even harmonics
        const float t = fastTanh(x);
        return t + 0.18f * t * t;
    }
    case 3: return 0.6366198f * atanf(1.5707964f * x);   // TAPE: gentle, rounded
    case 4: return sinf(1.5707964f * x);             // FOLD: folds back past full scale
    case 5: {                                        // DIGITAL: two's-complement wrap
        const float w = x + 1;
        return w - 2 * floorf(w * 0.5f) - 1;
    }
    case 6: {                                        // FUZZ: hard, asymmetric, gated
        const float a = fabsf(x);
        if (a < 0.02f) return 0;
        const float y = 1 - expf(-3 * a);
        return x > 0 ? smin(0.92f, y) : -smin(0.8f, y);
    }
    default: return fastTanh(x);
    }
}

/// SuperSampler.stage: the stage (0 RATE, 1 BITS, 2 DRIVE) ORDER `order` runs in `slot`.
inline long stage(long order, long slot) noexcept {
    switch (order) {
    case 1: return slot == 0 ? 0 : slot == 1 ? 2 : 1;
    case 2: return slot == 0 ? 1 : slot == 1 ? 0 : 2;
    case 3: return slot == 0 ? 1 : slot == 1 ? 2 : 0;
    case 4: return slot == 0 ? 2 : slot == 1 ? 0 : 1;
    case 5: return slot == 0 ? 2 : slot == 1 ? 1 : 0;
    default: return slot;
    }
}

// MARK: RATE

/// The clock: advances `step` periods for one core sample and takes the next sample at the exact
/// fractional crossing. Returns the position in the newest period (0 … 1).
inline double clock(DAWSSResampler &s, float x, double step, double jitter) noexcept {
    double inc = step;
    if (jitter > 0) inc *= 1 + jitter * s.jitterStep;
    s.phase += inc;
    while (s.phase >= 1) {
        s.phase -= 1;
        const double past = dmin(1, dmax(0, s.phase / dmax(inc, 1e-9)));    // how far the crossing is behind now
        const float taken = x + (s.previousInput - x) * static_cast<float>(past);
        s.h0 = s.h1; s.h1 = s.h2; s.h2 = s.h3; s.h3 = s.h4; s.h4 = s.h5; s.h5 = taken;
        // Another random period length after each tick (jitter is per period, not per sample).
        if (jitter > 0) s.jitterStep = static_cast<double>(bipolar(s.rng)) * 0.5;
    }
    s.previousInput = x;
    return s.phase;
}

/// Lanczos interpolation between the table's rows.
inline float sinc(const DAWSSResampler &s, float u, const float *table) noexcept {
    const float p = smin(63.999f, smax(0, u * 64));
    const long r = static_cast<long>(p);
    const float f = p - static_cast<float>(r);
    const float *a = table + r * 6, *b = a + 6;
    const float y0 = (a[0] + (b[0] - a[0]) * f) * s.h0 + (a[1] + (b[1] - a[1]) * f) * s.h1 + (a[2] + (b[2] - a[2]) * f) * s.h2;
    const float y1 = (a[3] + (b[3] - a[3]) * f) * s.h3 + (a[4] + (b[4] - a[4]) * f) * s.h4 + (a[5] + (b[5] - a[5]) * f) * s.h5;
    return y0 + y1;
}

inline float interpolate(const DAWSuperSampler &e, const DAWSSResampler &s, float u) noexcept {
    switch (e.b.interp) {
    case 0: return s.h5;
    case 1: return s.h4 + (s.h5 - s.h4) * u;
    default: return sinc(s, u, e.lanczos);
    }
}

inline void resamplerReset(DAWSSResampler &s) noexcept {
    reset(s.aa); reset(s.rec);
    s.h0 = 0; s.h1 = 0; s.h2 = 0; s.h3 = 0; s.h4 = 0; s.h5 = 0;
    s.previousInput = 0;
}

/// The anti-alias and reconstruction filters for the current (gliding) rate.
void setUpResampler(DAWSuperSampler &e, double rate) noexcept {
    if (fabs(rate - e.lastRate) < 0.5 && e.b.aaStrength == e.lastStrength && e.quality == e.lastQuality
        && e.b.aaOn == e.lastAA && e.b.reconOn == e.lastRecon) return;
    e.lastRate = rate; e.lastStrength = e.b.aaStrength; e.lastQuality = e.quality; e.lastAA = e.b.aaOn; e.lastRecon = e.b.reconOn;
    // SuperSampler.sections: anti-alias, reconstruction.
    const long aaSections = e.quality == 0 ? 2 : e.quality == 1 ? 4 : 6;
    const long reconSections = e.quality == 0 ? 1 : e.quality == 1 ? 2 : 3;
    const double limit = 0.45 * e.b.coreRate;
    // SuperSampler.antiAliasHz.
    const double aaHz = dmin(rate * 0.5 * (1.6 - 0.7 * dmin(1, dmax(0, e.b.aaStrength))), limit);
    lowPass(e.rsL.aa, e.b.aaOn ? aaSections : 0, aaHz, e.b.coreRate);
    lowPass(e.rsR.aa, e.b.aaOn ? aaSections : 0, aaHz, e.b.coreRate);
    const double recHz = dmin(0.45 * rate, limit);
    lowPass(e.rsL.rec, e.b.reconOn ? reconSections : 0, recHz, e.b.coreRate);
    lowPass(e.rsR.rec, e.b.reconOn ? reconSections : 0, recHz, e.b.coreRate);
}

inline void rateStage(DAWSuperSampler &e, float l, float r, float &yl, float &yr) noexcept {
    const double step = e.rateNow / e.b.coreRate;
    float al = l, ar = r;
    cascade2(e.rsL.aa, e.rsR.aa, al, ar);
    if (!e.b.independentClock) {
        // Linked: the right side samples on exactly the left side's clock.
        e.rsR.phase = e.rsL.phase; e.rsR.jitterStep = e.rsL.jitterStep;
    }
    const double uL = clock(e.rsL, al, step, e.b.jitter);
    const double uR = clock(e.rsR, ar, step, e.b.jitter);
    const float il = interpolate(e, e.rsL, static_cast<float>(uL)), ir = interpolate(e, e.rsR, static_cast<float>(uR));
    yl = il; yr = ir;
    cascade2(e.rsL.rec, e.rsR.rec, yl, yr);
}

// MARK: BITS

inline float quantize(DAWSSBits &q, float x, float step, bool truncate, long dither, float shaping,
                      bool shared, float s1, float s2) noexcept {
    const float v = x - shaping * q.error;
    float d = 0;
    if (dither > 0) {
        float r1 = s1, r2 = s2;
        if (!shared) { r1 = unit(q.rng); r2 = unit(q.rng); }
        d = dither == 1 ? (r1 - 0.5f) * step : (r1 + r2 - 1) * step;
    }
    const float w = (v + d) / step;
    const float y = (truncate ? floorf(w) : roundf(w)) * step;
    q.error = y - v;
    return y;
}

inline void crush(DAWSuperSampler &e, float l, float r, float &yl, float &yr) noexcept {
    const bool shared = !(e.b.bitsIndependent || e.b.dither == 0);
    float s1 = 0, s2 = 0;
    if (shared) { s1 = unit(e.linkRng); s2 = unit(e.linkRng); }
    yl = quantize(e.bcL, l, e.bitsStep, e.b.truncate, e.b.dither, e.b.shaping, shared, s1, s2);
    yr = quantize(e.bcR, r, e.bitsStep, e.b.truncate, e.b.dither, e.b.shaping, shared, s1, s2);
}

// MARK: DRIVE

inline void drive(DAWSuperSampler &e, float l, float r, float &outL, float &outR) noexcept {
    const float bias = next(e.biasGlide), tone = next(e.toneGlide);
    float yl = shape(l * e.driveGain + bias, e.b.drvMode);
    float yr = shape(r * e.driveGain + bias, e.b.drvMode);
    yl = dcBlock(e.dcL, yl); yr = dcBlock(e.dcR, yr);
    if (e.b.drvMode == 3) { yl = onePole(e.tapeL, yl); yr = onePole(e.tapeR, yr); }
    if (fabsf(tone) > 1e-4f) {
        // TONE: ±6 dB tilt around 1.5 kHz.
        const float lowL = onePole(e.toneL, yl), lowR = onePole(e.toneR, yr);
        const float up = powf(2, tone), down = 1 / up;
        yl = lowL * down + (yl - lowL) * up;
        yr = lowR * down + (yr - lowR) * up;
    }
    if (e.b.comp) {
        // Levels per sample; the correction itself is worked out at the control rate.
        e.drvInMS += ((l * l + r * r) * 0.5f - e.drvInMS) * e.drvMSCoef;
        e.drvOutMS += ((yl * yl + yr * yr) * 0.5f - e.drvOutMS) * e.drvMSCoef;
        e.drvComp += (e.drvWant - e.drvComp) * e.drvMSCoef;
        yl *= e.drvComp; yr *= e.drvComp;
    }
    outL = yl; outR = yr;
}

/// One stereo sample through the three stages at the core rate, each crossfaded in and out.
inline void coreSample(DAWSuperSampler &e, float &l, float &r) noexcept {
    for (long slot = 0; slot < 3; ++slot) {
        float yl, yr;
        switch (stage(e.b.order, slot)) {
        case 0: {
            const float w = next(e.rsWet);
            if (w > 1e-5f) { rateStage(e, l, r, yl, yr); l += (yl - l) * w; r += (yr - r) * w; }
            break;
        }
        case 1: {
            const float w = next(e.bcWet);
            if (w > 1e-5f) { crush(e, l, r, yl, yr); l += (yl - l) * w; r += (yr - r) * w; }
            break;
        }
        default: {
            const float w = next(e.drvWet);
            if (w > 1e-5f) { drive(e, l, r, yl, yr); l += (yl - l) * w; r += (yr - r) * w; }
            break;
        }
        }
    }
}

// MARK: NOISE

inline float noise(float w, long color, float *pink, daw_onepole &hiss) noexcept {
    switch (color) {
    case 0: return w * 1.7320508f;                  // RMS = NOISE LEVEL
    case 2: return onePoleHigh(hiss, w) * 2.59f;
    default:
        // Economy pink: three leaky integrators.
        pink[0] = 0.99765f * pink[0] + w * 0.0990460f;
        pink[1] = 0.96300f * pink[1] + w * 0.2965164f;
        pink[2] = 0.57000f * pink[2] + w * 1.0526913f;
        return (pink[0] + pink[1] + pink[2] + w * 0.1848f) * 0.5825f;
    }
}

/// Oversampler2x.reset.
inline void osReset(DAWOversampler &o) noexcept {
    for (long i = 0; i < 2 * daw::os2x::kHalf; ++i) o.up[i] = 0;
    for (long i = 0; i < 2 * daw::os2x::kTaps; ++i) o.down[i] = 0;
    o.upIndex = 0; o.downIndex = 0;
}

/// The control rate: the glides that move every 32 host frames and what follows from them.
inline void controlTick(DAWSuperSampler &e, long len) noexcept {
    const float frames = static_cast<float>(len);
    e.logRate.value += (e.logRate.target - e.logRate.value) * smin(1, e.logRate.coef * frames);
    e.rateNow = static_cast<double>(powf(2, e.logRate.value));
    setUpResampler(e, e.rateNow);
    e.bitsGlide.value += (e.bitsGlide.target - e.bitsGlide.value) * smin(1, e.bitsGlide.coef * frames);
    e.bitsStep = powf(2, 1 - e.bitsGlide.value);
    e.driveDB.value += (e.driveDB.target - e.driveDB.value) * smin(1, e.driveDB.coef * frames);
    e.driveGain = powf(10, e.driveDB.value / 20);
    e.drvWant = smin(4, smax(0.0625f, sqrtf(smax(e.drvInMS, 1e-10f) / smax(e.drvOutMS, 1e-10f))));
    e.matchWant = smin(4, smax(0.0625f, sqrtf(smax(e.matchInMS, 1e-10f) / smax(e.matchOutMS, 1e-10f))));
}

}  // namespace

extern "C" void daw_ss_run(DAWSuperSampler *s, float *__restrict left, float *__restrict right, long n) {
    if (n <= 0) return;
    DAWSuperSampler &e = *s;
    const bool anyStage = e.b.rsOn || e.b.bcOn || e.b.drvOn || e.rsWet.value > 1e-5f || e.bcWet.value > 1e-5f || e.drvWet.value > 1e-5f;
    float pin = 0, pout = 0;
    long i = 0;
    while (i < n) {
        // A real sample-clock cadence survives callback boundaries. Otherwise a
        // short callback advances the smoothed settings and gain detector at an
        // entirely different rate from a long one.
        if (e.controlFramesRemaining == 0) {
            controlTick(e, 32);
            e.controlFramesRemaining = 32;
        }
        const long len = n - i < e.controlFramesRemaining ? n - i : e.controlFramesRemaining;
        for (long j = i; j < i + len; ++j) {
            const float g = next(e.inGain);
            float xl = left[j] * g, xr = right[j] * g;
            pin = smax(pin, smax(fabsf(left[j]), fabsf(right[j])));
            daw::push(e.dryL, xl); daw::push(e.dryR, xr);
            // PRE FILTER, at the host rate ahead of the core (crossfaded in and out).
            const float pw = next(e.preWet);
            if (pw > 1e-5f) {
                float fl = xl, fr = xr;
                cascade2(e.preL, e.preR, fl, fr);
                xl += (fl - xl) * pw; xr += (fr - xr) * pw;
            }
            float wl, wr;
            if (!anyStage) {
                // Idle core: a plain 23-sample delay, nothing else runs.
                wl = daw::read(e.wetL, kLatency); wr = daw::read(e.wetR, kLatency);
                daw::push(e.wetL, xl); daw::push(e.wetR, xr);
                e.idle = true;
            } else if (e.quality == 0) {
                float cl = xl, cr = xr;
                coreSample(e, cl, cr);
                wl = daw::read(e.wetL, kLatency); wr = daw::read(e.wetR, kLatency);
                daw::push(e.wetL, cl); daw::push(e.wetR, cr);
                e.idle = false;
            } else {
                float al, bl, ar, br;
                daw::os2x::up(e.osL.coef, e.osL.up, e.osL.upIndex, xl, al, bl);
                daw::os2x::up(e.osR.coef, e.osR.up, e.osR.upIndex, xr, ar, br);
                coreSample(e, al, ar);
                coreSample(e, bl, br);
                wl = daw::os2x::down(e.osL.coef, e.osL.down, e.osL.downIndex, al, bl);
                wr = daw::os2x::down(e.osR.coef, e.osR.down, e.osR.downIndex, ar, br);
                // Keep the delay path warm so an idle switch lines up.
                daw::push(e.wetL, xl); daw::push(e.wetR, xr);
                e.idle = false;
            }
            // POST FILTER at the host rate after the core.
            const float qw = next(e.postWet);
            if (qw > 1e-5f) {
                float fl = wl, fr = wr;
                cascade2(e.postL, e.postR, fl, fr);
                wl += (fl - wl) * qw; wr += (fr - wr) * qw;
            }
            // NOISE (crossfaded), at the host rate.
            const float nw = next(e.noiseWet);
            if (nw > 1e-5f) {
                const float a = bipolar(e.noiseRng), c = bipolar(e.noiseRng);
                wl += noise(a, e.b.noiseColor, e.pinkL, e.hissL) * e.noiseGain * nw;
                wr += noise(c, e.b.noiseColor, e.pinkR, e.hissR) * e.noiseGain * nw;
            }
            // GAIN MATCH: wet level follows the input level (slow, linked).
            if (e.b.matchOn) {
                e.matchInMS += ((xl * xl + xr * xr) * 0.5f - e.matchInMS) * e.matchMSCoef;
                e.matchOutMS += ((wl * wl + wr * wr) * 0.5f - e.matchOutMS) * e.matchMSCoef;
                e.matchGain += (e.matchWant - e.matchGain) * e.matchMSCoef * 4;
            } else {
                e.matchGain += (1 - e.matchGain) * e.matchMSCoef * 4;
            }
            wl *= e.matchGain; wr *= e.matchGain;
            // MIX against the dry, delayed by exactly what the wet took.
            const float lag = next(e.dryLag);
            const float dl = daw::read(e.dryL, lag + 1), dr = daw::read(e.dryR, lag + 1);
            const float m = next(e.mixAmt);
            float yl = dl + (wl - dl) * m, yr = dr + (wr - dr) * m;
            // Quality change: a 5 ms dip so the core can change rate without a click.
            if (e.fade != e.fadeTarget || e.pendingQuality >= 0) {
                e.fade = e.fadeTarget > e.fade ? smin(e.fadeTarget, e.fade + e.fadeStep) : smax(e.fadeTarget, e.fade - e.fadeStep);
                if (e.fade == 0 && e.pendingQuality >= 0) {
                    e.quality = e.pendingQuality; e.pendingQuality = -1;
                    osReset(e.osL); osReset(e.osR); resamplerReset(e.rsL); resamplerReset(e.rsR);
                    reset(e.preL); reset(e.preR); reset(e.postL); reset(e.postR);
                    e.lastStrength = -1;
                    e.b.coreRate = e.quality == 0 ? e.hostRate : 2 * e.hostRate;
                    e.fadeTarget = 1;
                }
                yl *= e.fade; yr *= e.fade;
            }
            const float og = next(e.outGain);
            yl *= og; yr *= og;
            left[j] = isfinite(yl) ? yl : 0;
            right[j] = isfinite(yr) ? yr : 0;
            pout = smax(pout, smax(fabsf(left[j]), fabsf(right[j])));
        }
        i += len;
        e.controlFramesRemaining -= len;
    }
    e.peakIn = pin; e.peakOut = pout;
}
