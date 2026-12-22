// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// Oversampler2x's block paths in C++ (the Swift class in Engine/DSPKit.swift owns the memory and
// stays the reference). Same arithmetic in the same order, so the output is bit-identical.

#include "DAWNative.h"

#pragma clang fp contract(off)

#include "Oversampler2x.h"

extern "C" void daw_os2x_upsample(const float *coef, float *ring, long *index,
                                  const float *x, float *out2x, long count) {
    long idx = *index;
    for (long i = 0; i < count; ++i) daw::os2x::up(coef, ring, idx, x[i], out2x[2 * i], out2x[2 * i + 1]);
    *index = idx;
}

extern "C" void daw_os2x_downsample(const float *coef, float *ring, long *index,
                                    const float *in2x, float *y, long count) {
    long idx = *index;
    for (long i = 0; i < count; ++i) y[i] = daw::os2x::down(coef, ring, idx, in2x[2 * i], in2x[2 * i + 1]);
    *index = idx;
}
