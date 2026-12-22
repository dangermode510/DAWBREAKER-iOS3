// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// The Vintage EQs' per-sample work (Engine/VintageEQDSP.swift): the passive networks solved at
// twice the rate and the amplifier and transformer stages, a channel and a chunk at a time. Same
// arithmetic in the same order as the Swift types that own the state (contraction off), so the
// output is bit-identical.

#include "DAWNative.h"
#include <math.h>

#pragma clang fp contract(off)

#include "DSPMath.h"

namespace {

using daw::smax;

/// VintageStage.tick.
inline float stage(daw_stage &s, float x) noexcept {
    float y = x + s.even * x * x - s.odd * x * x * x;
    // Soft ceiling (rail): smooth knee above about two thirds of the ceiling.
    const float c = s.ceiling;
    const float a = fabsf(y);
    if (a > c * 0.66f) {
        const float over = (a - c * 0.66f) / (c * 0.34f);
        const float squash = c * 0.66f + c * 0.34f * over / (1.0f + over);
        y = y < 0 ? -squash : squash;
    }
    // The even term's offset, removed the way a coupling capacitor does.
    s.dc += (y - s.dc) * s.dcK;
    return y - s.dc;
}

/// VintageTransformer.tick.
inline float transformer(daw_transformer &t, float x) noexcept {
    t.flux += (x - t.flux) * t.fluxK;
    const float f = t.flux * t.drive;
    const float sat = f / (1.0f + fabsf(f) * (0.5f + 0.5f * fabsf(f)));
    float y = x + t.amount * (sat - f) / smax(t.drive, 1e-6f) * 0.9f;
    t.hfState += (y - t.hfState) * t.hfK;
    y = t.hfState;
    // Coupling: a one-pole DC block (the winding's low corner).
    const float o = y - t.dc;
    t.dc = y - o * t.dcR;
    return o;
}

}  // namespace

extern "C" void daw_circuit_run(const daw_circuit *c, long channel, long out, double scale, float *x, long count) {
    const long m = c->unknowns, np = c->parts, base = channel * np;
    double *rhs = c->rhs, *solved = c->solved, *lastV = c->lastV + base, *lastI = c->lastI + base;
    for (long n = 0; n < count; ++n) {
        const double vin = static_cast<double>(x[n]);
        for (long i = 0; i < m; ++i) rhs[i] = c->fromInput[i] * vin;
        // History currents of the capacitors and inductors.
        for (long i = 0; i < np; ++i) {
            const int kind = c->kind[i];
            if (kind == 0) continue;
            const double g = c->conductance[i];
            const double h = g * lastV[i] + lastI[i];
            // Capacitor: i = g·v − h; inductor: i = g·v + h (current from a to b).
            const double src = kind == 1 ? h : -h;
            if (c->a[i] >= 2) rhs[c->a[i] - 2] += src;
            if (c->b[i] >= 2) rhs[c->b[i] - 2] -= src;
        }
        solved[0] = 0; solved[1] = vin;
        for (long r = 0; r < m; ++r) {
            double acc = 0.0;
            const double *row = c->inverse + r * m;
            for (long k = 0; k < m; ++k) acc += row[k] * rhs[k];
            solved[r + 2] = acc;
        }
        for (long i = 0; i < np; ++i) {
            const int kind = c->kind[i];
            if (kind == 0) continue;
            const double g = c->conductance[i];
            const double v = solved[c->a[i]] - solved[c->b[i]];
            const double h = g * lastV[i] + lastI[i];
            lastI[i] = kind == 1 ? g * v - h : g * v + h;
            lastV[i] = v;
        }
        x[n] = static_cast<float>(solved[out] * scale);
    }
}

extern "C" void daw_graphic_run(const double *wiper, const double *b0, const double *a1, const double *a2,
                                double *s1, double *s2, double inSide, long channel, float *x, long count) {
    constexpr long bands = 10;
    double *p = s1 + channel * bands, *q = s2 + channel * bands;
    for (long n = 0; n < count; ++n) {
        double hist = 0.0;
        for (long i = 0; i < bands; ++i) hist += (1 - wiper[i]) * p[i];
        const double v = (static_cast<double>(x[n]) - hist) / inSide;
        double y = v;
        for (long i = 0; i < bands; ++i) {
            const double c = b0[i];
            const double current = c * v + p[i];
            y += wiper[i] * current;
            p[i] = -a1[i] * current + q[i];
            q[i] = -c * v - a2[i] * current;
        }
        x[n] = static_cast<float>(y);
    }
}

extern "C" void daw_stage_run(daw_stage *st, float *x, long count) {
    daw_stage s = *st;
    for (long i = 0; i < count; ++i) x[i] = stage(s, x[i]);
    *st = s;
}

extern "C" void daw_stage_transformer_run(daw_stage *st, daw_transformer *xf, float *x, long count) {
    daw_stage s = *st;
    daw_transformer t = *xf;
    for (long i = 0; i < count; ++i) x[i] = transformer(t, stage(s, x[i]));
    *st = s; *xf = t;
}
