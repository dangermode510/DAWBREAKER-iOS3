// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// MIC CHECK's DRIVE (Engine/Kit/MicCheckDSP.swift) at twice the rate, a chunk at a time: the
// curve's colour (its integral differenced, so what would fold back over the top is held
// down), scaled back by the gain into it, without DC. Same arithmetic in the same order as the
// Swift it replaced (contraction off), so the output is bit-identical.

#include "DAWNative.h"
#include <math.h>

#pragma clang fp contract(off)

namespace {

/// f(u) = u − u³/3 inside ±1, ±⅔ outside (slope 1 at 0, smooth at the knee).
inline float curve(float u) noexcept {
    return u >= 1 ? 2.0f / 3.0f : (u <= -1 ? -2.0f / 3.0f : u - u * u * u / 3.0f);
}
/// Its integral, F(0) = 0.
inline float integral(float u) noexcept {
    const float a = fabsf(u);
    if (a >= 1) return 2.0f / 3.0f * a - 0.25f;
    const float u2 = u * u;
    return u2 / 2.0f - u2 * u2 / 12.0f;
}
/// The biased curve's integral: (F(u + b) − F(b) − f(b)·u) / f′(b).
inline float biasedIntegral(const daw_mic_drive &d, float u) noexcept {
    return (integral(u + d.bias) - d.biasF - d.biasF0 * u) / d.biasSlope;
}
inline float biasedCurve(const daw_mic_drive &d, float u) noexcept {
    return (curve(u + d.bias) - d.biasF0) / d.biasSlope;
}
inline void shaped(daw_mic_drive &d) noexcept {
    d.biasF0 = curve(d.bias); d.biasF = integral(d.bias); d.biasSlope = 1 - d.bias * d.bias;
    d.lastF[0] = biasedIntegral(d, d.lastU[0]); d.lastF[1] = biasedIntegral(d, d.lastU[1]);
}
/// The next body's bias and iron, glided to (a jump would step the colour).
inline void glideBody(daw_mic_drive &d) noexcept {
    const float db = d.bodyBias - d.bias, di = d.bodyIron - d.iron;
    if (fabsf(db) < 1e-5f && fabsf(di) < 1e-5f) { d.bias = d.bodyBias; d.iron = d.bodyIron; } else {
        d.bias += d.bodyGlide * db; d.iron += d.bodyGlide * di;
    }
    shaped(d);
}
/// One side's colour: what the curve adds to `u`, half a sample back. Returns it; `fu` the integral.
inline float bend(const daw_mic_drive &d, float u, float prevU, float prevF, float &fu) noexcept {
    fu = biasedIntegral(d, u);
    const float dd = u - prevU, mid = 0.5f * (u + prevU);
    const float y = fabsf(dd) > 1e-5f ? (fu - prevF) / dd : biasedCurve(d, mid);
    return y - mid;
}

}  // namespace

extern "C" void daw_mic_shaped(daw_mic_drive *d) { shaped(*d); }

extern "C" void daw_mic_colour(daw_mic_drive *dp, const float *gain, float *l2, float *r2, long frames, float *sumC, float *sumS) {
    daw_mic_drive d = *dp;
    float sc = *sumC, ss = *sumS;
    for (long k = 0; k < 2 * frames; ++k) {
        const float gd = gain[k / 2];
        const float x0 = l2[k], x1 = r2[k];
        if (!(gd > 0)) {
            if (d.lastU[0] != 0 || d.lastU[1] != 0 || d.dcOut[0] != 0 || d.dcOut[1] != 0) {
                for (int s = 0; s < 2; ++s) { d.lastU[s] = 0; d.lastF[s] = 0; d.dcIn[s] = 0; d.dcOut[s] = 0; d.ironZ[s] = 0; }
            }
            continue;
        }
        if (d.bias != d.bodyBias || d.iron != d.bodyIron) glideBody(d);
        d.ironZ[0] = x0 + d.ironA * (d.ironZ[0] - x0);
        d.ironZ[1] = x1 + d.ironA * (d.ironZ[1] - x1);
        const float u0 = gd * (x0 + d.iron * d.ironZ[0]), u1 = gd * (x1 + d.iron * d.ironZ[1]);
        float f0, f1;
        const float cl = bend(d, u0, d.lastU[0], d.lastF[0], f0), cr = bend(d, u1, d.lastU[1], d.lastF[1], f1);
        d.lastU[0] = u0; d.lastU[1] = u1; d.lastF[0] = f0; d.lastF[1] = f1;
        const float c0 = cl / gd, c1 = cr / gd;
        const float y0 = c0 - d.dcIn[0] + d.dcR * d.dcOut[0], y1 = c1 - d.dcIn[1] + d.dcR * d.dcOut[1];
        d.dcIn[0] = c0; d.dcIn[1] = c1; d.dcOut[0] = y0; d.dcOut[1] = y1;
        sc += y0 * y0 + y1 * y1; ss += x0 * x0 + x1 * x1;
        l2[k] = x0 + y0; r2[k] = x1 + y1;
    }
    *dp = d; *sumC = sc; *sumS = ss;
}
