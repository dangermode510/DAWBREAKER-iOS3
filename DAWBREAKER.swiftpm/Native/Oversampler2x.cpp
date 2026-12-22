// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// Oversampler2x's block paths in C++ (the Swift class in Engine/DSPKit.swift owns the memory and
// stays the reference). Same arithmetic in the same order, so the output is bit-identical.

#include "DAWNative.h"

#pragma clang fp contract(off)

namespace {

constexpr long kTaps = 47;       // FIR length (2x-rate ring)
constexpr long kHalf = 24;       // base-rate window
constexpr long kOuter = 12;      // distinct outer taps
constexpr long kLatency = 23;    // centre tap, base-rate samples

/// Σ c[i]·(w[i·step] + w[last − i·step]) over the 12 outer taps, four running sums.
template <long Step, long Last>
inline float folded(const float *__restrict c, const float *__restrict w) noexcept {
    float s0 = 0, s1 = 0, s2 = 0, s3 = 0;
    for (long i = 0; i < kOuter; i += 4) {
        s0 += c[i] * (w[i * Step] + w[Last - i * Step]);
        s1 += c[i + 1] * (w[(i + 1) * Step] + w[Last - (i + 1) * Step]);
        s2 += c[i + 2] * (w[(i + 2) * Step] + w[Last - (i + 2) * Step]);
        s3 += c[i + 3] * (w[(i + 3) * Step] + w[Last - (i + 3) * Step]);
    }
    return (s0 + s1) + (s2 + s3);
}

inline void push(float *ring, long &idx, long size, float v) noexcept {
    ring[idx] = v;
    ring[idx + size] = v;
    idx += 1;
    if (idx >= size) idx = 0;
}

}  // namespace

extern "C" void daw_os2x_upsample(const float *coef, float *ring, long *index,
                                  const float *x, float *out2x, long count) {
    long idx = *index;
    for (long i = 0; i < count; ++i) {
        const float v = x[i] * 2;
        push(ring, idx, kHalf, v);
        const float *w = ring + idx;   // oldest … newest
        out2x[2 * i] = folded<1, kHalf - 1>(coef, w);
        out2x[2 * i + 1] = w[kOuter] * 0.5f;
    }
    *index = idx;
}

extern "C" void daw_os2x_downsample(const float *coef, float *ring, long *index,
                                    const float *in2x, float *y, long count) {
    long idx = *index;
    for (long i = 0; i < count; ++i) {
        // Filter at the first of the pair (exact 23-sample latency); the second only fills the ring.
        push(ring, idx, kTaps, in2x[2 * i]);
        const float *w = ring + idx;
        y[i] = folded<2, kTaps - 1>(coef, w) + w[kLatency] * 0.5f;
        push(ring, idx, kTaps, in2x[2 * i + 1]);
    }
    *index = idx;
}
