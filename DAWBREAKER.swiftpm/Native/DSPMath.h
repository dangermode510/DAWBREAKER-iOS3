// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// Small helpers the native kernels share, written to give exactly what the Swift they mirror
// gives (Engine/DSPKit.swift). Include after `#pragma clang fp contract(off)`.

#ifndef DAW_DSP_MATH_H
#define DAW_DSP_MATH_H

#include "DAWNative.h"

namespace daw {

// Swift's min / max: the operand order decides the result for signed zeros and NaN.
inline float smin(float x, float y) noexcept { return y < x ? y : x; }
inline float smax(float x, float y) noexcept { return y >= x ? y : x; }
// The same for Double and Int (own names, so a float call never picks a double overload).
inline double dmin(double x, double y) noexcept { return y < x ? y : x; }
inline double dmax(double x, double y) noexcept { return y >= x ? y : x; }
inline long lmin(long x, long y) noexcept { return y < x ? y : x; }
inline long lmax(long x, long y) noexcept { return y >= x ? y : x; }
/// clampF (Catalog/Modules/FXKit.swift).
inline float clampF(float x, float lo, float hi) noexcept { return smin(smax(x, lo), hi); }
/// The same for Double (MS26's `clamp`).
inline double clampD(double x, double lo, double hi) noexcept { return dmin(dmax(x, lo), hi); }
/// Swift's Float.pi: rounded toward zero (0x1.921fb4p+1), not to the nearest float.
constexpr float pi = 0x1.921fb4p+1f;

/// Shaper.tanhFast.
inline float tanhFast(float x) noexcept {
    const float x2 = x * x;
    const float a = x * (135135.0f + x2 * (17325.0f + x2 * (378.0f + x2)));
    const float b = 135135.0f + x2 * (62370.0f + x2 * (3150.0f + x2 * 28.0f));
    return smax(-1.0f, smin(1.0f, a / b));
}

/// DelayLine.push (Engine/DSPKit.swift; DAWDelay is its memory).
inline void push(DAWDelay &d, float x) noexcept {
    d.buffer[d.write] = x;
    d.write += 1;
    if (d.write >= d.capacity) d.write = 0;
}
/// DelayLine.read: `delay` samples back, linear interpolation.
inline float read(const DAWDelay &d, float delay) noexcept {
    const float at = smax(1, smin(delay, static_cast<float>(d.capacity - 2)));
    const long i = static_cast<long>(at);
    const float frac = at - static_cast<float>(i);
    long i0 = d.write - i;
    if (i0 < 0) i0 += d.capacity;
    long i1 = i0 - 1;
    if (i1 < 0) i1 += d.capacity;
    return d.buffer[i0] + (d.buffer[i1] - d.buffer[i0]) * frac;
}

/// AudioRandom.bipolar (Engine/DSPKit.swift): xorshift64*, the top 24 bits as −1 … 1.
inline float bipolar(unsigned long long &state) noexcept {
    state ^= state >> 12; state ^= state << 25; state ^= state >> 27;
    const unsigned long long r = state * 0x2545F4914F6CDD1DULL;
    return static_cast<float>(static_cast<int>(static_cast<long long>(r) >> 40)) * (1.0f / 8388608.0f);
}
/// AudioRandom.unit: 0 … 1.
inline float unit(unsigned long long &state) noexcept { return bipolar(state) * 0.5f + 0.5f; }

}  // namespace daw

#endif
