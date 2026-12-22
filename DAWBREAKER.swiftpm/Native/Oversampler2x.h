// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// Oversampler2x (Engine/DSPKit.swift) one sample at a time: the 47-tap half-band FIR's two
// halves, shared by the block calls (Oversampler2x.cpp) and the kernels that oversample inside
// their own sample loop (SuperSampler.cpp). Include after `#pragma clang fp contract(off)`.

#ifndef DAW_OVERSAMPLER2X_H
#define DAW_OVERSAMPLER2X_H

namespace daw::os2x {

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

/// Writes `v` into a ring stored twice, so a window from the write position never wraps.
inline void push(float *ring, long &idx, long size, float v) noexcept {
    ring[idx] = v;
    ring[idx + size] = v;
    idx += 1;
    if (idx >= size) idx = 0;
}

/// One base-rate sample in, two 2x-rate samples out (Oversampler2x.upsample).
inline void up(const float *coef, float *ring, long &idx, float x, float &a, float &b) noexcept {
    push(ring, idx, kHalf, x * 2);
    const float *w = ring + idx;   // oldest … newest
    a = folded<1, kHalf - 1>(coef, w);
    b = w[kOuter] * 0.5f;
}

/// Two 2x-rate samples in, one base-rate sample out (Oversampler2x.downsample): filtered at the
/// first of the pair for an exact 23-sample latency; the second only fills the ring.
inline float down(const float *coef, float *ring, long &idx, float a, float b) noexcept {
    push(ring, idx, kTaps, a);
    const float *w = ring + idx;
    const float y = folded<2, kTaps - 1>(coef, w) + w[kLatency] * 0.5f;
    push(ring, idx, kTaps, b);
    return y;
}

}  // namespace daw::os2x

#endif
