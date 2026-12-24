// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// `float(tanh(x) * scale)` for two samples at once (left and right), bit for bit what the libm
// call gives, in well under half its time. Include after `#pragma clang fp contract(off)`.
//
// How it stays exact: the pair is worked out in double with a table and a short polynomial (relative
// error under 1e-15, far below the 2^-24 a float keeps). Rounding to float is monotonic, so when both
// y·(1 − δ) and y·(1 + δ) round to the same float, every value within δ of y does too, the
// libm result among them (it is within one double ulp of the true value). Only when a result
// sits within δ = 2^-40 of the middle between two floats (about 3 samples in 100,000) does that
// sample take the libm call. |x| over 20 and anything not finite also take it.

#ifndef DAW_EXACT_TANH_H
#define DAW_EXACT_TANH_H

#include <cmath>
#include <cstdint>

namespace daw {

typedef double d2 __attribute__((ext_vector_type(2)));
typedef long long l2 __attribute__((ext_vector_type(2)));
typedef float f2v __attribute__((ext_vector_type(2)));

/// 2^(j / 32), j = 0 … 31, each the double nearest the true value.
alignas(64) inline constexpr double exp2Table32[32] = {0x1.0000000000000p+0, 0x1.059b0d3158574p+0, 0x1.0b5586cf9890fp+0, 0x1.11301d0125b51p+0, 0x1.172b83c7d517bp+0, 0x1.1d4873168b9aap+0, 0x1.2387a6e756238p+0, 0x1.29e9df51fdee1p+0, 0x1.306fe0a31b715p+0, 0x1.371a7373aa9cbp+0, 0x1.3dea64c123422p+0, 0x1.44e086061892dp+0, 0x1.4bfdad5362a27p+0, 0x1.5342b569d4f82p+0, 0x1.5ab07dd485429p+0, 0x1.6247eb03a5585p+0, 0x1.6a09e667f3bcdp+0, 0x1.71f75e8ec5f74p+0, 0x1.7a11473eb0187p+0, 0x1.82589994cce13p+0, 0x1.8ace5422aa0dbp+0, 0x1.93737b0cdc5e5p+0, 0x1.9c49182a3f090p+0, 0x1.a5503b23e255dp+0, 0x1.ae89f995ad3adp+0, 0x1.b7f76f2fb5e47p+0, 0x1.c199bdd85529cp+0, 0x1.cb720dcef9069p+0, 0x1.d5818dcfba487p+0, 0x1.dfc97337b9b5fp+0, 0x1.ea4afa2a490dap+0, 0x1.f50765b6e4540p+0};
/// tanh(x) for |x| ≤ 20 as expm1(2x) / (expm1(2x) + 2), expm1 from 2^k · T[j] · e^r − 1 with
/// 2x = (32k + j) · ln 2 / 32 + r, |r| ≤ ln 2 / 64 (degree 6: remainder under 4e-16 of r).
inline d2 tanhPoly(d2 x) noexcept {
    const d2 y = x + x;
    const d2 magic = 0x1.8p52;
    const d2 shifted = y * 0x1.71547652b82fep+5 + magic;     // y · 32 / ln 2, rounded
    const d2 nd = shifted - magic;
    const d2 r = (y - nd * 0x1.62e42fee00000p-6) - nd * 0x1.a39ef35793c76p-38;
    const l2 n = __builtin_bit_cast(l2, shifted) - __builtin_bit_cast(l2, magic);
    const l2 j = n & 31, k = n >> 5;
    const d2 t = {exp2Table32[j.x], exp2Table32[j.y]};
    const d2 r2 = r * r;
    // expm1(r) = r · q(r), degree 6, in Estrin pairs (r · q keeps the sign of a zero r).
    const d2 a = 1.0 + r * 0.5;
    const d2 b = 1.0 / 6.0 + r * (1.0 / 24.0);
    const d2 c = 1.0 / 120.0 + r * (1.0 / 720.0);
    const d2 p = r * (a + r2 * (b + r2 * c));
    const d2 s = __builtin_bit_cast(d2, __builtin_bit_cast(l2, t) + (k << 52));   // 2^k · T[j]
    const d2 big = s * p + (s - 1.0);
    const d2 em = n == 0 ? p : big;
    return em / (em + 2.0);
}

/// `float(std::tanh(a) * scale)` and the same for `b`, exactly.
inline void tanhPair(double a, double b, double scale, float &outA, float &outB) noexcept {
    constexpr double delta = 0x1p-40;
    const d2 x = {a, b};
    const d2 y = tanhPoly(x) * scale;
    const f2v f = __builtin_convertvector(y, f2v);
    const f2v lo = __builtin_convertvector(y * (1.0 - delta), f2v);
    const f2v hi = __builtin_convertvector(y * (1.0 + delta), f2v);
    outA = f.x; outB = f.y;
    // Not finite, past ±20, or too close to call: libm decides that side.
    if (!(std::fabs(a) <= 20.0) || lo.x != f.x || hi.x != f.x) outA = float(std::tanh(a) * scale);
    if (!(std::fabs(b) <= 20.0) || lo.y != f.y || hi.y != f.y) outB = float(std::tanh(b) * scale);
}

/// `float(std::tanh(a))` and `float(std::tanh(b))`, exactly (× 1 changes no double).
inline void tanhPair(double a, double b, float &outA, float &outB) noexcept { tanhPair(a, b, 1.0, outA, outB); }

}  // namespace daw

#endif
