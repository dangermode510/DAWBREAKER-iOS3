// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// DAWBREAKER's native audio core: the C interface Swift sees (the Xcode build's bridging header).
//
// Rules for everything behind this header (docs/ARCHITECTURE_MIGRATION.md):
// - Called from the audio thread a block at a time, never per sample.
// - No allocation, no locks, no exceptions, no I/O. State lives in memory the Swift owner
//   allocated once; these functions only read and write it.
// - Sample for sample the same as the Swift kernel it replaces (floating-point contraction off,
//   the same operation order). tools/native/check.sh proves it on every change.
//
// Swift Playgrounds on iPad compiles Swift only, so Package.swift leaves this folder out and the
// Swift kernels stay the reference; the Xcode build compiles it and defines DAW_NATIVE.

#ifndef DAW_NATIVE_H
#define DAW_NATIVE_H

#ifdef __cplusplus
extern "C" {
#endif

/// Oversampler2x (Engine/DSPKit.swift), 47-tap half-band FIR, 12 distinct outer taps.
/// `coef`: the 12 outer taps. `ring`: the base-rate ring (2 × 24 floats, stored twice).
/// `index`: its write position. `x`: `count` base-rate samples in. `out2x`: 2 × `count` out.
void daw_os2x_upsample(const float *coef, float *ring, long *index,
                       const float *x, float *out2x, long count);

/// `ring`: the 2x-rate ring (2 × 47 floats, stored twice). `in2x`: 2 × `count` samples in.
/// `y`: `count` base-rate samples out (23 base samples of latency).
void daw_os2x_downsample(const float *coef, float *ring, long *index,
                         const float *in2x, float *y, long count);

/// DAWBiquadPair (Engine/DSPKit.swift): the pairs stored side by side at `pairs` (72 bytes each: a
/// DAWBiquad, then the SIMD2 history x1 x2 y1 y2) whose bit is set in `mask` (bit 0 = first pair),
/// one after another in index order, over both channels of `n` samples in place.
void daw_biquad_pair_cascade(void *pairs, unsigned long mask, float *left, float *right, long n);

/// PrismSection (Engine/PrismEQDSP.swift): `count` sections stored side by side (36 bytes each:
/// Bool firstOrder, g k a1 a2 a3 m0 m1 m2), one after another over `x` in place. `lanes`: one
/// PrismSection.Lane (ic1, ic2) per section.
void daw_svf_cascade(const void *sections, long count, float *x, long n, void *lanes);

/// The same over both channels: `lanesLeft` / `lanesRight` hold each channel's lanes.
void daw_svf_cascade2(const void *sections, long count, float *left, float *right, long n,
                      void *lanesLeft, void *lanesRight);

#ifdef __cplusplus
}
#endif

#endif
