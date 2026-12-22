// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// Small helpers the native kernels share, written to give exactly what the Swift they mirror
// gives (Engine/DSPKit.swift). Include after `#pragma clang fp contract(off)`.

#ifndef DAW_DSP_MATH_H
#define DAW_DSP_MATH_H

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

}  // namespace daw

#endif
