// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// The mixer channel strip's per-sample paths in C++: input trim, fader × mute/solo with the pan
// laws (Balance at rest, Balance moving, Stereo Pan) and the meters they feed, and gliding aux
// sends. ChannelNode (Engine/AudioGraph.swift) owns the buffers and the glide state and calls in
// once per block; the vector paths it uses while nothing moves stay on Accelerate.
//
// Same arithmetic in the same order as the Swift these replaced (SmoothedValue.step,
// ChannelNode.balanceGains, ChannelTelemetry.accumulate), so the output is bit-identical.

#include "DAWNative.h"
#include <math.h>

#pragma clang fp contract(off)

namespace {

/// Float.pi in Swift is π rounded toward zero (0x40490FDA), one ulp under the nearest float.
constexpr float kSwiftPi = 0x1.921fb4p+1f;
constexpr float kSqrt2 = 1.41421356f;

/// Swift's min / max on Float (the operand order matters for NaN and signed zero).
inline float smin(float x, float y) noexcept { return y < x ? y : x; }
inline float smax(float x, float y) noexcept { return y >= x ? y : x; }

/// SmoothedValue.step().
inline float step(DAWGlide &g) noexcept {
    if (g.settled) return g.current;
    g.current = g.target + g.coefficient * (g.current - g.target);
    if (fabsf(g.current - g.target) < 1e-6f) {
        g.current = g.target;
        g.settled = true;
    }
    return g.current;
}

/// ChannelNode.balanceGains: the far side fades along the sine curve, the near side stays at 0 dB.
inline void balance(float p, float &gl, float &gr) noexcept {
    if (p == 0) { gl = 1; gr = 1; return; }
    const float distance = smin(fabsf(p), 1);
    const float far = sinf((1 - distance) * 0.25f * kSwiftPi) * kSqrt2;
    if (p < 0) { gl = 1; gr = far; } else { gl = far; gr = 1; }
}

/// ChannelTelemetry.accumulatePre / accumulate.
inline void meterPre(DAWStripMeter &m, float l, float r) noexcept {
    const float al = fabsf(l), ar = fabsf(r);
    if (al > m.prePeakLeft) m.prePeakLeft = al;
    if (ar > m.prePeakRight) m.prePeakRight = ar;
}

inline void meterPost(DAWStripMeter &m, float l, float r) noexcept {
    const float al = fabsf(l), ar = fabsf(r);
    if (al > m.peakLeft) m.peakLeft = al;
    if (ar > m.peakRight) m.peakRight = ar;
    const float l2 = l * l, r2 = r * r;
    m.sumSquares += l2 + r2;
    m.sumSquaresLeft += l2;
    m.sumSquaresRight += r2;
    m.sampleCount += 2;
}

}  // namespace

extern "C" void daw_strip_trim(float *__restrict l, float *__restrict r, long frames, DAWGlide *trim) {
    // The glide's gains for a chunk, then the multiplies (which vectorise).
    constexpr long kChunk = 64;
    float k[kChunk];
    DAWGlide g = *trim;
    for (long at = 0; at < frames; at += kChunk) {
        const long n = frames - at < kChunk ? frames - at : kChunk;
        for (long i = 0; i < n; ++i) k[i] = step(g);
        for (long i = 0; i < n; ++i) {
            l[at + i] *= k[i];
            r[at + i] *= k[i];
        }
    }
    *trim = g;
}

namespace {

/// The fader stage for one pan law, a chunk at a time: first the chunk's gains (the glides
/// stepped, the pan law's sines and cosines), with only the glides live across the libm calls;
/// then the samples scaled, panned and metered. Same operations on the same values as one loop.
/// `Keep` writes the per-sample gain for the Post Fader sends. `Open`: mute/solo is settled at
/// exactly 1; `Unity`: the pan gains are exactly 1 (centre, or pan bypassed). Their multiplies are
/// left out: x × 1 is x in IEEE arithmetic, so no bit changes. Templates, so each case is its own
/// loop with no per-sample test of the mode.
template <int Mode, bool Keep, bool Open, bool Unity>
inline void faderPan(float *__restrict l, float *__restrict r, long frames, DAWGlide &f, DAWGlide &a,
                     DAWGlide &p, DAWGlide &w, float gl, float gr, float *__restrict ramp, DAWStripMeter &m) noexcept {
    constexpr long kChunk = 64;
    float g[kChunk], c0[kChunk], c1[kChunk], s0[kChunk], s1[kChunk];
    for (long at = 0; at < frames; at += kChunk) {
        const long n = frames - at < kChunk ? frames - at : kChunk;
        for (long i = 0; i < n; ++i) {
            const float fg = step(f);
            g[i] = Open ? fg : fg * step(a);
            if (Mode == DAW_PAN_STEREO) {
                // Each input side panned on its own (constant power), the two summed.
                const float pp = step(p), ww = step(w);
                const float pl = smin(smax(pp - ww, -1), 1), pr = smin(smax(pp + ww, -1), 1);
                const float al = (pl + 1) * 0.25f * kSwiftPi, ar = (pr + 1) * 0.25f * kSwiftPi;
                c0[i] = cosf(al); c1[i] = cosf(ar);
                s0[i] = sinf(al); s1[i] = sinf(ar);
            } else if (Mode == DAW_PAN_BALANCE_MOVING) {
                balance(step(p), c0[i], c1[i]);
            }
        }
        float *__restrict cl = l + at, *__restrict cr = r + at;
        for (long i = 0; i < n; ++i) {
            meterPre(m, cl[i], cr[i]);
            if (Keep) ramp[at + i] = g[i];
            float oa, ob;
            if (Mode == DAW_PAN_STEREO) {
                const float x = cl[i] * g[i], y = cr[i] * g[i];
                oa = x * c0[i] + y * c1[i];
                ob = x * s0[i] + y * s1[i];
            } else if (Mode == DAW_PAN_BALANCE_MOVING) {
                oa = cl[i] * g[i] * c0[i];
                ob = cr[i] * g[i] * c1[i];
            } else if (Unity) {
                oa = cl[i] * g[i];
                ob = cr[i] * g[i];
            } else {
                oa = cl[i] * g[i] * gl;
                ob = cr[i] * g[i] * gr;
            }
            cl[i] = oa;
            cr[i] = ob;
            meterPost(m, oa, ob);
        }
    }
}

template <int Mode, bool Unity>
inline void faderPan(float *l, float *r, long frames, DAWGlide &f, DAWGlide &a, DAWGlide &p, DAWGlide &w,
                     float gl, float gr, float *ramp, DAWStripMeter &m) noexcept {
    // A settled glide's step() returns its value unchanged, so "settled at 1" holds all block.
    const bool open = a.settled && a.current == 1;
    if (ramp) {
        if (open) faderPan<Mode, true, true, Unity>(l, r, frames, f, a, p, w, gl, gr, ramp, m);
        else faderPan<Mode, true, false, Unity>(l, r, frames, f, a, p, w, gl, gr, ramp, m);
    } else {
        if (open) faderPan<Mode, false, true, Unity>(l, r, frames, f, a, p, w, gl, gr, ramp, m);
        else faderPan<Mode, false, false, Unity>(l, r, frames, f, a, p, w, gl, gr, ramp, m);
    }
}

}  // namespace

extern "C" void daw_strip_fader_pan(float *l, float *r, long frames, int mode,
                                    DAWGlide *fader, DAWGlide *audible, DAWGlide *pan, DAWGlide *width,
                                    float *ramp, DAWStripMeter *meter) {
    DAWGlide f = *fader, a = *audible, p = *pan, w = *width;
    DAWStripMeter m = *meter;
    float gl = 1, gr = 1;
    if (mode == DAW_PAN_BALANCE_REST) balance(p.current, gl, gr);   // pan at rest: the law once per block
    switch (mode) {
    case DAW_PAN_STEREO: faderPan<DAW_PAN_STEREO, false>(l, r, frames, f, a, p, w, gl, gr, ramp, m); break;
    case DAW_PAN_BALANCE_MOVING: faderPan<DAW_PAN_BALANCE_MOVING, false>(l, r, frames, f, a, p, w, gl, gr, ramp, m); break;
    default:   // at rest or bypassed
        if (gl == 1 && gr == 1) faderPan<DAW_PAN_NONE, true>(l, r, frames, f, a, p, w, gl, gr, ramp, m);
        else faderPan<DAW_PAN_BALANCE_REST, false>(l, r, frames, f, a, p, w, gl, gr, ramp, m);
        break;
    }
    *fader = f; *audible = a; *pan = p; *width = w;
    *meter = m;
}

extern "C" void daw_send_add(const float *__restrict l, const float *__restrict r,
                             float *__restrict tl, float *__restrict tr, long frames,
                             DAWGlide *level, float open, const float *__restrict ramp, float scale) {
    // The glide's gains for a chunk first (a serial recurrence), then a multiply-add the compiler
    // can run four or eight samples at a time. Same operations on the same values.
    constexpr long kChunk = 64;
    float k[kChunk];
    DAWGlide g = *level;
    for (long at = 0; at < frames; at += kChunk) {
        const long n = frames - at < kChunk ? frames - at : kChunk;
        if (ramp) { for (long i = 0; i < n; ++i) k[i] = step(g) * open * ramp[at + i]; }
        else { for (long i = 0; i < n; ++i) k[i] = step(g) * open * scale; }
        for (long i = 0; i < n; ++i) {
            tl[at + i] += l[at + i] * k[i];
            tr[at + i] += r[at + i] * k[i];
        }
    }
    *level = g;
}
