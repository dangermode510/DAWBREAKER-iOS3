// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// Q-Sampler's voice sample loop in C++ (Engine/QuickSamplerDSP.swift, `renderVoices`, owns the
// voices and works out everything at control rate; this renders one voice over one control
// stretch). The same arithmetic in the same order as the Swift loop it replaced, so the output is
// bit-identical (tools/qsvoices/check.sh compares output hashes recorded from that loop).

#include "DAWNative.h"

#include <cmath>

#pragma clang fp contract(off)

#include "ExactTanh.h"
#include "QSAARead.h"

namespace {

// Swift's min / max (`y < x ? y : x`, `y >= x ? y : x`), so ties and order match exactly.
template <typename T> inline T smin(T x, T y) noexcept { return y < x ? y : x; }
template <typename T> inline T smax(T x, T y) noexcept { return y >= x ? y : x; }

using daw::d2;
using daw::f2v;
using daw::qsaa::ReadPlan;

/// QSHermite.at: 4-point, 3rd-order Hermite (one sample, or left and right side by side).
template <typename F> inline F hermite(F xm, F x0, F x1, F x2, float t) noexcept {
    const F c = (x1 - xm) * 0.5f;
    const F v = x0 - x1;
    const F w = c + v;
    const F a = w + v + (x2 - x0) * 0.5f;
    const F b = w + a;
    return ((a * t - b) * t + c) * t + x0;
}

inline long clampIndex(long x, long last) noexcept { return smin(smax(x, 0L), last); }

/// A Hermite read confined to [lo, hi] (a grain never leaks into the next cue or slice).
inline float grainRead(const float *src, double position, long lo, long hi) noexcept {
    position = smin(smax(position, double(lo)), double(hi));
    const long i = long(position);
    const float fraction = float(position - double(i));
    return hermite(src[smin(smax(i - 1, lo), hi)], src[i], src[smin(i + 1, hi)], src[smin(i + 2, hi)], fraction);
}

// Optional ratio-dependent band-limited read, confined to the region. Existing Hermite
// remains bit-identical at unity and slower speeds, including its original edge behavior.
inline f2v antialiasRead(const ReadPlan &plan, const float *l, const float *r,
                         double pos, long lo, long hi, f2v dry, int boundary=0) noexcept {
    if (!plan.enabled()) return dry;
    const auto aa = plan.read(l, r, pos, lo, hi, boundary);
    const f2v wet{aa.l, aa.r};
    if (plan.inputMix >= 1) return wet;
    return dry + (wet - dry) * plan.inputMix;
}

/// QSEnvState.next: linear attack, exponential decay and release.
inline double envNext(DAWQSEnv &e, const DAWQSEnvShape &s, double dt) noexcept {
    switch (e.stage) {
    case 1:
        if (s.attack <= 0.0001) { e.level = 1; e.stage = 2; }
        else {
            e.level += dt / s.attack;
            if (e.level >= 1) { e.level = 1; e.stage = 2; }
        }
        break;
    case 2:
        e.level += (s.sustain - e.level) * s.decayStep;
        if (std::fabs(e.level - s.sustain) < 0.0005) { e.level = s.sustain; e.stage = 3; }
        break;
    case 3:
        e.level = s.sustain;
        break;
    case 4:
        e.level -= e.level * s.releaseStep;
        if (e.level < 0.0001) { e.level = 0; e.stage = 0; }
        break;
    default:
        e.level = 0;
    }
    return e.level;
}

/// One TPT state-variable step for left and right side by side (`st`: L s1, s2, R s1, s2): each
/// side the same arithmetic as one channel alone; a side gone non-finite is cleared to silence.
inline d2 svfPair(d2 x, double *st, double a1, double a2, double a3, double k, long type) noexcept {
    const d2 s1 = {st[0], st[2]}, s2 = {st[1], st[3]};
    const d2 v3 = x - s2;
    const d2 v1 = a1 * s1 + a2 * v3;
    const d2 v2 = s2 + a2 * s1 + a3 * v3;
    d2 n1 = 2 * v1 - s1;
    d2 n2 = 2 * v2 - s2;
    d2 y;
    switch (type) {
    case 0: case 1: y = v2; break;
    case 2: case 3: y = x - k * v1 - v2; break;
    case 4: y = v1; break;
    default: y = v2 + (x - k * v1 - v2);
    }
    // n − n is 0 only for a finite n.
    const auto finite = (n1 - n1 == 0.0) & (n2 - n2 == 0.0);
    n1 = finite ? n1 : 0.0;
    n2 = finite ? n2 : 0.0;
    y = finite ? y : 0.0;
    st[0] = n1.x; st[1] = n2.x; st[2] = n1.y; st[3] = n2.y;
    return y;
}

/// Wraps the voice at its loop points; false when it ran off its region.
inline bool advanceBounds(const DAWQSStretch &s, DAWQSVoiceState &v) noexcept {
    if (s.looping) {
        // Markers can be edited after a note starts. Keep the loop inside the region that
        // voice owns. A loop shorter than two frames is not a playable repeating range.
        const double ls = double(smax(s.loopStart, s.regionStart));
        const double le = double(smin(s.loopEnd, s.regionEnd));
        const double len = le - ls;
        if (len >= 2) {
            bool reflected = false;
            if (v.dir > 0 && v.pos >= le) {
                if (s.forwardLoop && !s.reverse) {
                    v.pos -= len;
                    // At high pitch a single output sample may traverse several short loops.
                    // Keep the ordinary one-wrap arithmetic exact; fold only the overshoot.
                    if (v.pos >= le) v.pos = ls + std::fmod(v.pos - ls, len);
                } else { v.dir = -1; v.pos = 2 * le - v.pos; reflected = true; }
            } else if (v.dir < 0 && v.pos < ls) {
                if (s.forwardLoop && s.reverse) {
                    v.pos += len;
                    if (v.pos < ls) {
                        const double phase = std::fmod(v.pos - ls, len);
                        v.pos = ls + (phase < 0 ? phase + len : phase);
                    }
                } else { v.dir = 1; v.pos = 2 * ls - v.pos; reflected = true; }
            }
            // Ping-pong may cross both boundaries in one sample. Fold the remaining
            // travel onto a triangle in constant time, not a pitch-dependent while loop.
            if (reflected && (v.pos < ls || v.pos > le)) {
                const double period = 2 * len;
                double phase = std::fmod(v.pos - ls, period);
                if (phase < 0) phase += period;
                if (phase == 0 || phase == len) v.dir = -1;
                else if (phase > len) v.dir = -v.dir;
                v.pos = phase <= len ? ls + phase : le - (phase - len);
            }
            // Preserve the ordinary alternate-loop turn at its upper marker, except when
            // that marker is the region's exclusive end: there is no sample there.
            if (reflected && v.pos == le && le == double(s.regionEnd)) v.pos = le - 1;
            // Full-region loops must play the final source frame before wrapping. The
            // one-shot end sentinel below would otherwise stop them one frame too soon.
            if (v.pos >= ls && v.pos <= le && (!s.forwardLoop || v.pos < le)) return true;
        }
    }
    if (v.dir > 0) return v.pos < double(s.regionEnd - 1);
    return v.pos >= double(s.regionStart);
}

}  // namespace

extern "C" long daw_qs_voice_run(const DAWQSStretch *sp, DAWQSVoiceState *vp, float *outL, float *outR,
                                 long from, long to) {
    const DAWQSStretch s = *sp;     // a local copy: the output stores cannot alias it
    DAWQSVoiceState v = *vp;
    const float *L = s.left, *R = s.right;
    const long last = s.last;
    const bool filter24 = s.filterType == 1 || s.filterType == 3;
    float gl = s.gainLeft, gr = s.gainRight, level = s.level;
    long active = 1;
    const bool grains = s.grainFrames > 0 && std::fabs(s.increment - s.timeSpeed) > 0.0001;
    // A grain's local read-head speed is increment (drift/period + timeSpeed);
    // direct tape reads advance by the product. Rate follows the real read head, not note label.
    const double rate = grains ? s.increment : (s.tape ? s.increment * s.timeSpeed : s.timeSpeed);
    const ReadPlan aa(rate);
    const long readLo = smax(0L, smin(s.regionStart,last));
    const long readHi = smax(readLo, smin(s.regionEnd - 1,last));
    const long loopLo = smax(readLo, smin(s.loopStart,readHi));
    const long loopHi = smax(loopLo, smin(s.loopEnd-(s.forwardLoop?1:0),readHi));
    const int loopBoundary = s.forwardLoop ? (s.crossfade > 0 ? 0 : 1) : 2;

    for (long i = from; i < to; ++i) {
        // Envelopes.
        const double a = envNext(v.amp, s.ampEnv, s.dt);
        (void)envNext(v.fenv, s.filterEnv, s.dt);
        gl += s.dLeft; gr += s.dRight; level += s.dLevel;
        if (v.amp.stage == 0 && !s.gate && !s.oneShot) { active = 0; break; }

        // Read the sample: the frozen stream, two grains, or 4-point Hermite.
        const double pos = v.pos;
        float sl = 0, sr = 0;
        float melt = 0, stillL = 0, stillR = 0;
        if (s.melt) { melt = s.melt[i - from]; stillL = s.stillLeft[i - from]; stillR = s.stillRight[i - from]; }
        if (melt >= 1) {
            sl = stillL; sr = stillR;
        } else if (grains) {
            const double phaseA = v.grainPhase;
            const double phaseB = phaseA < 0.5 ? phaseA + 0.5 : phaseA - 0.5;
            const double drift = (s.increment - s.timeSpeed) * double(s.grainFrames) * v.dir;
            const double pa = pos + drift * (phaseA - 0.5);
            const double pb = pos + drift * (phaseB - 0.5);
            const long lo = s.regionStart, hi = smin(s.regionEnd - 1, last);
            const float weight = s.grainWindow[smin(long(phaseA * double(s.grainWindowSize)), s.grainWindowSize - 1)];
            if (aa.inputMix >= 1) {
                const auto a = aa.read(L, R, pa, readLo, readHi), b = aa.read(L, R, pb, readLo, readHi);
                sl = a.l * weight + b.l * (1 - weight);
                sr = a.r * weight + b.r * (1 - weight);
            } else if (!aa.enabled()) {
                sl = grainRead(L, pa, lo, hi) * weight + grainRead(L, pb, lo, hi) * (1 - weight);
                sr = grainRead(R, pa, lo, hi) * weight + grainRead(R, pb, lo, hi) * (1 - weight);
            } else {
                const f2v a = antialiasRead(aa, L, R, pa, readLo, readHi,
                                            f2v{grainRead(L, pa, lo, hi), grainRead(R, pa, lo, hi)});
                const f2v b = antialiasRead(aa, L, R, pb, readLo, readHi,
                                            f2v{grainRead(L, pb, lo, hi), grainRead(R, pb, lo, hi)});
                sl = a.x * weight + b.x * (1 - weight);
                sr = a.y * weight + b.y * (1 - weight);
            }
            v.grainPhase += 1 / double(s.grainFrames);
            if (v.grainPhase >= 1) v.grainPhase -= 1;
        } else {
            const long i0 = long(pos);
            const float frac = float(pos - double(i0));
            const long xm = clampIndex(i0 - 1, last), x0 = clampIndex(i0, last), x1 = clampIndex(i0 + 1, last), x2 = clampIndex(i0 + 2, last);
            const bool inLoop = s.looping && pos >= loopLo && (s.forwardLoop ? pos < double(loopHi)+1 : pos <= loopHi);
            const long lo = inLoop ? loopLo : readLo, hi = inLoop ? loopHi : readHi;
            const int boundary = inLoop ? loopBoundary : 0;
            if (aa.inputMix >= 1) {
                const auto h = aa.read(L, R, pos, lo, hi, boundary); sl = h.l; sr = h.r;
            } else {
                const f2v h = antialiasRead(aa, L, R, pos, lo, hi,
                    hermite(f2v{L[xm], R[xm]}, f2v{L[x0], R[x0]}, f2v{L[x1], R[x1]}, f2v{L[x2], R[x2]}, frac), boundary);
                sl = h.x; sr = h.y;
            }
        }
        if (melt > 0 && melt < 1) {
            const float ma = s.equalPower ? sqrtf(1 - melt) : 1 - melt;
            const float mb = s.equalPower ? sqrtf(melt) : melt;
            sl = sl * ma + stillL * mb;
            sr = sr * ma + stillR * mb;
        }

        // Forward-loop crossfade: blend in the audio one loop earlier near the loop end.
        if (s.forwardLoop && s.crossfade > 0 && v.dir > 0) {
            const double xfStart = double(s.loopEnd - s.crossfade);
            if (pos >= xfStart && pos < double(s.loopEnd)) {
                const float t = float((pos - xfStart) / double(s.crossfade));
                const double back = pos - double(s.loopEnd - s.loopStart);
                const long j = long(back);
                const float jf = float(back - double(j));
                const long j0 = clampIndex(j - 1, last), j1 = clampIndex(j, last), j2 = clampIndex(j + 1, last), j3 = clampIndex(j + 2, last);
                const f2v bh = antialiasRead(aa, L, R, back, readLo, readHi,
                    hermite(f2v{L[j0], R[j0]}, f2v{L[j1], R[j1]}, f2v{L[j2], R[j2]}, f2v{L[j3], R[j3]}, jf));
                const float bl = bh.x, br = bh.y;
                const float xa = s.equalPower ? sqrtf(smax(0.0f, 1 - t)) : 1 - t;
                const float xb = s.equalPower ? sqrtf(smax(0.0f, t)) : t;
                sl = sl * xa + bl * xb;
                sr = sr * xa + br * xb;
            }
        }

        // Region fades (start / end markers), measured along the playing direction.
        float fade = 1;
        if (s.fadeIn > 0) {
            const double fromStart = v.dir > 0 ? pos - double(s.regionStart) : double(s.regionEnd) - pos;
            if (fromStart < double(s.fadeIn)) fade *= float(smax(0.0, fromStart) / double(s.fadeIn));
        }
        if (s.fadesOut) {
            const double toEnd = v.dir > 0 ? double(s.regionEnd) - pos : pos - double(s.regionStart);
            if (toEnd < double(s.fadeOut)) fade *= float(smax(0.0, toEnd) / double(s.fadeOut));
        }

        // Filter (TPT state-variable, 12 or 24 dB), after drive or the LUSH soft clip.
        if (s.filterOn) {
            if (s.drive > 0) daw::tanhPair(double(sl) * s.driveGain, double(sr) * s.driveGain, s.driveNorm, sl, sr);
            else if (s.filterType == 0) daw::tanhPair(double(sl), double(sr), sl, sr);
            d2 y = svfPair(d2{double(sl), double(sr)}, v.svf, s.a1, s.a2, s.a3, s.k, s.filterType);
            if (filter24) {
                const f2v once = __builtin_convertvector(y, f2v);
                y = svfPair(__builtin_convertvector(once, d2), v.svf + 4, s.b1, s.b2, s.b3, s.k2, s.filterType);
            }
            const f2v out = __builtin_convertvector(y, f2v);
            sl = out.x; sr = out.y;
        }

        // A Hot Cue pad's own filter (12 dB, after the sampler's).
        if (s.padFilter != 0) {
            const double x = double(sl), y = double(sr);
            double *p = v.pad;
            const double l3 = x - p[1], l1 = s.pa1 * p[0] + s.pa2 * l3, l2 = p[1] + s.pa2 * p[0] + s.pa3 * l3;
            p[0] = 2 * l1 - p[0]; p[1] = 2 * l2 - p[1];
            const double r3 = y - p[3], r1 = s.pa1 * p[2] + s.pa2 * r3, r2 = p[3] + s.pa2 * p[2] + s.pa3 * r3;
            p[2] = 2 * r1 - p[2]; p[3] = 2 * r2 - p[3];
            if (s.padFilter == 1) { sl = float(l2); sr = float(r2); }
            else { sl = float(x - 1.4142 * l1 - l2); sr = float(y - 1.4142 * r1 - r2); }
        }

        float gain = float(a * s.volumeMod) * level * fade;
        bool stolen = false;
        if (v.kill > 0) {
            gain *= float(v.kill) / float(smax(v.killLength, 1L));
            v.kill -= 1;
            stolen = v.kill == 0;
        }
        v.lastOutLeft = sl * gain * gl;
        v.lastOutRight = sr * gain * gr;
        outL[i] += v.lastOutLeft;
        outR[i] += v.lastOutRight;
        // A steal fade that ends mid-stretch ends the voice here: the rest of the stretch stays silent.
        if (stolen) { active = 0; break; }

        // Advance and handle the region / loop ends (a frozen voice is held past its melt start).
        v.pos += (s.tape ? s.increment * s.timeSpeed : s.timeSpeed) * v.dir;
        const bool held = s.melt && (s.freezeReverse ? -v.pos : v.pos) >= s.meltStart;
        if (!held && !advanceBounds(s, v)) { active = 0; break; }
        v.time += s.dt;
    }
    *vp = v;
    return active;
}
