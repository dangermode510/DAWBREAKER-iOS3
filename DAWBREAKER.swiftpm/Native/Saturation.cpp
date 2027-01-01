// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// The saturation stages of the 2x-oversampled drive effects (Catalog/Modules/FXDrive.swift), run
// a block at a time over the oversampler's 2x buffers. The Swift modules keep the filters'
// memory and the per-frame glides; these kernels do the per-sample work, with the arithmetic of
// the Swift code in the same order (contraction off), so the output is bit-identical to the
// Swift loops these replaced.

#include "DAWNative.h"
#include <math.h>

#pragma clang fp contract(off)

#include "DSPMath.h"

namespace {

using daw::smin; using daw::smax; using daw::clampF; using daw::tanhFast;

/// Shaper.tape.
inline float tapeCurve(float x) noexcept {
    const float c = smax(-1.5f, smin(1.5f, x));
    return c - c * c * c / 6.75f;
}

/// Tube.triode.
inline float triode(float x) noexcept {
    if (x >= 0) return tanhFast(x);
    return 1.4f * (expf(smax(x, -12.0f) / 1.4f) - 1.0f);
}

/// DAWBiquad.process.
inline float biquad(daw_biquad &f, float x) noexcept {
    const float y = f.b0 * x + f.b1 * f.x1 + f.b2 * f.x2 - f.a1 * f.y1 - f.a2 * f.y2;
    f.x2 = f.x1; f.x1 = x; f.y2 = f.y1; f.y1 = y;
    return y;
}

/// DAWOnePole.process / highpass.
inline float lowpass(daw_onepole &p, float x) noexcept { p.z = x + p.a * (p.z - x); return p.z; }
inline float highpass(daw_onepole &p, float x) noexcept { return x - lowpass(p, x); }

/// DCBlocker.process.
inline float dcBlock(daw_dcblock &d, float x) noexcept {
    const float y = x - d.x1 + d.r * d.y1;
    d.x1 = x; d.y1 = y;
    return y;
}

/// SAT-X's MODE curves (SatXModule.shape).
inline float satShape(float x, float d, int mode, float tubeBias, float tubeLevel) noexcept {
    const float v = x * d;
    const float tame = smax(1.0f, d * 0.5f);
    switch (mode) {
    case 0: return (triode(v + tubeBias) - tubeLevel) * (1.0f / 0.887f) / tame;
    case 1: return tapeCurve(v * 0.8f) / 0.8f / tame;
    default: return v / powf(1.0f + powf(fabsf(v), 3.5f), 1.0f / 3.5f) / tame;
    }
}

}  // namespace

extern "C" void daw_tape_2x(daw_biquad *pre, daw_biquad *de, const float *drive, const float *headroom,
                            float *x2, long frames) {
    daw_biquad p = *pre, e = *de;
    for (long i = 0; i < frames; ++i) {
        const float d = drive[i], h = headroom[i];
        for (long k = 2 * i; k < 2 * i + 2; ++k) {
            const float v = biquad(p, x2[k]) * d / h;
            // Soft, nearly symmetric (mostly third harmonic, a little second from the bias).
            const float y = tanhFast(v + 0.02f * v * v);
            x2[k] = biquad(e, y * h / d);
        }
    }
    *pre = p; *de = e;
}

// Extra 2x only around the Cassette's nonlinear flux transfer, preserving the 2x
// pre/de-emphasis filters. The inner FIR is 23 samples late at the 2x rate. A single
// additional 2x sample aligns the total 35-sample base-rate latency exactly.
extern "C" void daw_tape_4x(daw_biquad *pre, daw_biquad *de, DAWOversampler *oversample,
                            float *oneSample, const float *drive, const float *headroom,
                            float *x2, long frames) {
    daw_biquad p = *pre, e = *de;
    DAWOversampler os = *oversample;
    float previous = *oneSample;
    // Keep the 4x buffer on the stack in bounded 256-base-frame chunks. The block
    // FIR and contiguous shape loops let the compiler overlap independent taps.
    float work[1024];
    for (long done = 0; done < frames;) {
        const long n = smin(256L, frames-done);
        float *x = x2 + 2*done;
        for (long j = 0; j < 2*n; ++j) x[j] = biquad(p, x[j]);
        daw_os2x_upsample(os.coef, os.up, &os.upIndex, x, work, 2*n);
        for (long i = 0; i < n; ++i) {
            const float push = drive[done+i] / headroom[done+i];
            const float scale = headroom[done+i] / drive[done+i];
            for (long k = 4*i; k < 4*i+4; ++k) {
                const float a = work[k] * push;
                work[k] = tanhFast(a + 0.02f*a*a) * scale;
            }
        }
        daw_os2x_downsample(os.coef, os.down, &os.downIndex, work, x, 2*n);
        for (long j = 0; j < 2*n; ++j) {
            const float y = x[j];
            x[j] = biquad(e, previous);
            previous = y;
        }
        done += n;
    }
    *pre = p; *de = e; *oversample = os; *oneSample = previous;
}

// DISTORTION's clipper: the op-amp's rails, then the diodes shifted by BIAS (silicon or LED).
static inline float distortionShape(float v, float b, int hard) {
    const float knee = hard ? 0.6f : 1.7f;   // silicon vs LED forward voltage
    v = clampF(v, -9.0f, 9.0f);                                  // the op-amp's rails
    const float u = (v + b) / knee;
    const float y = hard ? u / powf(1.0f + powf(fabsf(u), 5.0f), 0.2f) : tanhFast(u);
    return y * knee;
}

/// The clipper alone, for the plug-in face's transfer curve.
extern "C" float daw_distortion_shape(float v, float bias, int hard) { return distortionShape(v, bias, hard); }

extern "C" void daw_distortion_2x(daw_onepole *inHP, daw_onepole *gbw, daw_onepole *tone,
                                  const float *gain, const float *bias, int hard, float *x2, long frames) {
    daw_onepole in = *inHP, bw = *gbw, tn = *tone;
    for (long i = 0; i < frames; ++i) {
        const float g = gain[i], b = bias[i];
        for (long k = 2 * i; k < 2 * i + 2; ++k) {
            const float v = lowpass(bw, highpass(in, x2[k]) * g);
            x2[k] = lowpass(tn, distortionShape(v, b, hard));
        }
    }
    *inHP = in; *gbw = bw; *tone = tn;
}

extern "C" void daw_overscream_2x(daw_onepole *inHP, daw_onepole *hp720, daw_onepole *fbLP,
                                  const float *gain, float *x2, long frames) {
    daw_onepole in = *inHP, leg = *hp720, fb = *fbLP;
    for (long i = 0; i < frames; ++i) {
        const float g = gain[i];
        for (long k = 2 * i; k < 2 * i + 2; ++k) {
            const float v = highpass(in, x2[k]);
            // Gain only above 720 Hz; diodes in the feedback: the clipped part is the op-amp's excess.
            const float hot = highpass(leg, v) * (g - 1.0f);
            const float clipped = 0.55f * tanhFast(hot / 0.55f);
            x2[k] = v + lowpass(fb, clipped);
        }
    }
    *inHP = in; *hp720 = leg; *fbLP = fb;
}

extern "C" void daw_satx_2x(daw_biquad *x1, daw_biquad *x2f, daw_biquad *ap, daw_dcblock *dc,
                            const float *lo, const float *mid, const float *hi, int mode, float tubeBias,
                            float tubeLevel, float *x2, long frames) {
    daw_biquad a[4] = {x1[0], x1[1], x1[2], x1[3]};
    daw_biquad b[4] = {x2f[0], x2f[1], x2f[2], x2f[3]};
    daw_biquad c[4] = {ap[0], ap[1], ap[2], ap[3]};
    daw_dcblock d[3] = {dc[0], dc[1], dc[2]};
    for (long i = 0; i < frames; ++i) {
        const float dl = lo[i], dm = mid[i], dh = hi[i];
        for (long k = 2 * i; k < 2 * i + 2; ++k) {
            const float x = x2[k];
            // LR4 splits: lp2(lp1(x)), hp2(hp1(x)).
            const float low = biquad(a[1], biquad(a[0], x)), rest = biquad(a[3], biquad(a[2], x));
            const float m = biquad(b[1], biquad(b[0], rest)), h = biquad(b[3], biquad(b[2], rest));
            // The low band through the high crossover's allpass (its two halves summed).
            const float apl = biquad(c[1], biquad(c[0], low)), aph = biquad(c[3], biquad(c[2], low));
            const float low2 = apl + aph;
            x2[k] = dcBlock(d[0], satShape(low2, dl, mode, tubeBias, tubeLevel)) + dcBlock(d[1], satShape(m, dm, mode, tubeBias, tubeLevel))
                  + dcBlock(d[2], satShape(h, dh, mode, tubeBias, tubeLevel));
        }
    }
    for (int j = 0; j < 4; ++j) { x1[j] = a[j]; x2f[j] = b[j]; ap[j] = c[j]; }
    for (int j = 0; j < 3; ++j) dc[j] = d[j];
}

// Keep the approved transfer curves; only their sampling rate changes.
extern "C" void daw_edge_2x(const float *soft, float *x2, long frames) {
    for (long i = 0; i < frames; ++i) {
        for (long j = 2*i; j < 2*i+2; ++j) {
            const float x = x2[j], hard = clampF(x, -1.0f, 1.0f);
            x2[j] = hard + (tanhFast(x) - hard) * soft[i];
        }
    }
}
extern "C" void daw_over_2x(int diode, float *x2, long frames) {
    for (long j = 0; j < 2*frames; ++j) {
        const float x = x2[j];
        if (diode) {
            const float c = clampF(x, -1.0f, 1.0f);
            x2[j] = c * (1.5f - 0.5f*c*c);
        } else {
            x2[j] = tanhFast(x + 0.15f) - tanhFast(0.15f);
        }
    }
}
extern "C" void daw_exciter_2x(float *meanSquare, float k, int warm, float *x2, long frames) {
    float m = *meanSquare;
    for (long j = 0; j < 2*frames; ++j) {
        const float x = x2[j];
        if (warm) {
            const float sq = x*x;
            m += (sq - m)*k;
            x2[j] = 0.35f*(sq - m);
        } else {
            x2[j] = x - tanhFast(x);
        }
    }
    *meanSquare = m;
}
