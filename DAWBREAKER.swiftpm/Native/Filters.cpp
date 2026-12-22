// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// The shared EQ filters' block paths in C++: DAWBiquad / DAWBiquadPair (Engine/DSPKit.swift) and
// PRISM EQ's PrismSection (Engine/PrismEQDSP.swift). The Swift structs own the memory and stay the
// reference; these functions read and write it in place, with the same arithmetic in the same
// order, so the output is bit-identical (tools/native/check.sh).
//
// Cascades run sample by sample through every section, the state held in registers: each
// section's arithmetic is unchanged, and a section can start on a sample while the one before it
// is still finishing the next, which a section-at-a-time loop can't overlap.

#include "DAWNative.h"

#pragma clang fp contract(off)

namespace {

/// DAWBiquad's memory: coefficients, then the direct-form-I history.
struct Biquad {
    float b0, b1, b2, a1, a2;
    float x1, x2, y1, y2;
};
static_assert(sizeof(Biquad) == 36, "DAWBiquad is nine Floats");

/// DAWBiquadPair's memory: a DAWBiquad (only its coefficients are used), then the left/right
/// history as SIMD2<Float> pairs (8-byte aligned).
struct alignas(8) BiquadPair {
    Biquad c;
    float pad;
    float x1[2], x2[2], y1[2], y2[2];
};
static_assert(sizeof(BiquadPair) == 72, "DAWBiquadPair: 36-byte DAWBiquad, 4 bytes of padding, four SIMD2<Float>");

/// PrismSection's memory: Bool firstOrder, then eight Floats.
struct Section {
    bool firstOrder;
    float g, k, a1, a2, a3, m0, m1, m2;
};
static_assert(sizeof(Section) == 36, "PrismSection: Bool + eight Floats");

/// PrismSection.Lane.
struct Lane {
    float ic1, ic2;
};
static_assert(sizeof(Lane) == 8, "PrismSection.Lane is two Floats");

/// Sections run together in one pass (PrismEQMath.maxSections). Longer cascades run in passes
/// of this many, which gives the same samples.
constexpr long kMaxSections = 8;

/// One DAWBiquad.process step.
inline float biquadStep(float b0, float b1, float b2, float a1, float a2,
                        float x, float &x1, float &x2, float &y1, float &y2) noexcept {
    const float y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
    x2 = x1; x1 = x; y2 = y1; y1 = y;
    return y;
}

/// `Count` DAWBiquadPair sections over a block, sample by sample, state in registers.
template <long Count>
inline void pairCascade(BiquadPair *const *__restrict p, float *__restrict l, float *__restrict r, long n) noexcept {
    float b0[Count], b1[Count], b2[Count], a1[Count], a2[Count];
    float x1l[Count], x2l[Count], y1l[Count], y2l[Count];
    float x1r[Count], x2r[Count], y1r[Count], y2r[Count];
    for (long s = 0; s < Count; ++s) {
        b0[s] = p[s]->c.b0; b1[s] = p[s]->c.b1; b2[s] = p[s]->c.b2; a1[s] = p[s]->c.a1; a2[s] = p[s]->c.a2;
        x1l[s] = p[s]->x1[0]; x2l[s] = p[s]->x2[0]; y1l[s] = p[s]->y1[0]; y2l[s] = p[s]->y2[0];
        x1r[s] = p[s]->x1[1]; x2r[s] = p[s]->x2[1]; y1r[s] = p[s]->y1[1]; y2r[s] = p[s]->y2[1];
    }
    for (long i = 0; i < n; ++i) {
        float xl = l[i], xr = r[i];
        for (long s = 0; s < Count; ++s) {
            xl = biquadStep(b0[s], b1[s], b2[s], a1[s], a2[s], xl, x1l[s], x2l[s], y1l[s], y2l[s]);
            xr = biquadStep(b0[s], b1[s], b2[s], a1[s], a2[s], xr, x1r[s], x2r[s], y1r[s], y2r[s]);
        }
        l[i] = xl; r[i] = xr;
    }
    for (long s = 0; s < Count; ++s) {
        p[s]->x1[0] = x1l[s]; p[s]->x2[0] = x2l[s]; p[s]->y1[0] = y1l[s]; p[s]->y2[0] = y2l[s];
        p[s]->x1[1] = x1r[s]; p[s]->x2[1] = x2r[s]; p[s]->y1[1] = y1r[s]; p[s]->y2[1] = y2r[s];
    }
}

/// One PrismSection.tick step (first- or second-order).
inline float sectionStep(const Section &c, float x, float &ic1, float &ic2) noexcept {
    if (c.firstOrder) {
        const float v = (x - ic1) * c.a1;
        const float lp = v + ic1;
        ic1 = lp + v;
        return c.m0 * x + c.m2 * lp;
    }
    const float v3 = x - ic2;
    const float v1 = c.a1 * ic1 + c.a2 * v3;
    const float v2 = ic2 + c.g * v1;
    ic1 = 2 * v1 - ic1;
    ic2 = 2 * v2 - ic2;
    return c.m0 * x + c.m1 * v1 + c.m2 * v2;
}

/// `Count` PrismSections over one channel, sample by sample.
template <long Count>
inline void svfCascade(const Section *__restrict c, float *__restrict x, long n, Lane *__restrict lane) noexcept {
    float i1[Count], i2[Count];
    for (long s = 0; s < Count; ++s) { i1[s] = lane[s].ic1; i2[s] = lane[s].ic2; }
    for (long i = 0; i < n; ++i) {
        float v = x[i];
        for (long s = 0; s < Count; ++s) v = sectionStep(c[s], v, i1[s], i2[s]);
        x[i] = v;
    }
    for (long s = 0; s < Count; ++s) { lane[s].ic1 = i1[s]; lane[s].ic2 = i2[s]; }
}

/// `Count` PrismSections over both channels, sample by sample.
template <long Count>
inline void svfCascade2(const Section *__restrict c, float *__restrict l, float *__restrict r, long n,
                        Lane *__restrict a, Lane *__restrict b) noexcept {
    float l1[Count], l2[Count], r1[Count], r2[Count];
    for (long s = 0; s < Count; ++s) { l1[s] = a[s].ic1; l2[s] = a[s].ic2; r1[s] = b[s].ic1; r2[s] = b[s].ic2; }
    for (long i = 0; i < n; ++i) {
        float vl = l[i], vr = r[i];
        for (long s = 0; s < Count; ++s) {
            vl = sectionStep(c[s], vl, l1[s], l2[s]);
            vr = sectionStep(c[s], vr, r1[s], r2[s]);
        }
        l[i] = vl; r[i] = vr;
    }
    for (long s = 0; s < Count; ++s) { a[s].ic1 = l1[s]; a[s].ic2 = l2[s]; b[s].ic1 = r1[s]; b[s].ic2 = r2[s]; }
}

/// Calls `Fn<count>` for a cascade length known only at run time, 0…kMaxSections (0 does nothing).
template <template <long> class Fn, typename... A>
inline void dispatch(long count, A... args) noexcept {
    switch (count) {
    case 0: return;
    case 1: Fn<1>::run(args...); return;
    case 2: Fn<2>::run(args...); return;
    case 3: Fn<3>::run(args...); return;
    case 4: Fn<4>::run(args...); return;
    case 5: Fn<5>::run(args...); return;
    case 6: Fn<6>::run(args...); return;
    case 7: Fn<7>::run(args...); return;
    default: Fn<8>::run(args...); return;
    }
}

template <long C> struct PairRun {
    static void run(BiquadPair *const *p, float *l, float *r, long n) noexcept { pairCascade<C>(p, l, r, n); }
};
template <long C> struct SvfRun {
    static void run(const Section *c, float *x, long n, Lane *lane) noexcept { svfCascade<C>(c, x, n, lane); }
};
template <long C> struct SvfRun2 {
    static void run(const Section *c, float *l, float *r, long n, Lane *a, Lane *b) noexcept { svfCascade2<C>(c, l, r, n, a, b); }
};

}  // namespace

extern "C" void daw_biquad_pair_cascade(void *pairs, unsigned long mask, float *left, float *right, long n) {
    auto base = static_cast<BiquadPair *>(pairs);
    BiquadPair *on[kMaxSections];
    long count = 0;
    for (long i = 0; mask != 0; ++i, mask >>= 1) {
        if ((mask & 1) == 0) continue;
        on[count++] = base + i;
        if (count == kMaxSections) { dispatch<PairRun>(count, on, left, right, n); count = 0; }
    }
    dispatch<PairRun>(count, on, left, right, n);
}

extern "C" void daw_svf_cascade(const void *sections, long count, float *x, long n, void *lanes) {
    auto c = static_cast<const Section *>(sections);
    auto lane = static_cast<Lane *>(lanes);
    for (long at = 0; at < count; at += kMaxSections) {
        const long k = count - at < kMaxSections ? count - at : kMaxSections;
        dispatch<SvfRun>(k, c + at, x, n, lane + at);
    }
}

extern "C" void daw_svf_cascade2(const void *sections, long count, float *left, float *right, long n,
                                 void *lanesLeft, void *lanesRight) {
    auto c = static_cast<const Section *>(sections);
    auto a = static_cast<Lane *>(lanesLeft);
    auto b = static_cast<Lane *>(lanesRight);
    for (long at = 0; at < count; at += kMaxSections) {
        const long k = count - at < kMaxSections ? count - at : kMaxSections;
        dispatch<SvfRun2>(k, c + at, left, right, n, a + at, b + at);
    }
}
