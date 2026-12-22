// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// The reverb rooms in C++ (Catalog/Modules/FXKit2.swift, used by every ReverbBase module in
// Catalog/Modules/FXReverb.swift): the early reflections' multi-tap line and the eight-line
// feedback-delay-network tail with its pre-delay, diffusers, two-band decay, damping and
// modulation. The Swift classes own the memory and set the controls; these functions run the
// sample loop over it with the same arithmetic in the same order (contraction off), so the
// output is bit-identical (tools/native/check.sh against the frozen Swift in
// tools/native/reverb.swift).

#include "DAWNative.h"

#include <math.h>

#pragma clang fp contract(off)

#include "DSPMath.h"

namespace {

using daw::smin;
using daw::smax;

/// DelayLine.push.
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

/// EarlyReflections' taps: (ms at size 1, gain), left and right.
constexpr float kTapsL[6][2] = {{4.3f, 0.84f}, {9.7f, 0.66f}, {15.1f, 0.58f}, {21.9f, 0.47f}, {29.3f, 0.36f}, {37.9f, 0.27f}};
constexpr float kTapsR[6][2] = {{5.9f, 0.8f}, {11.3f, 0.63f}, {17.6f, 0.55f}, {24.2f, 0.44f}, {32.8f, 0.33f}, {41.5f, 0.24f}};

/// EarlyReflections.process over a block of the mono sum.
void early(DAWEarly *e, const float *__restrict left, const float *__restrict right,
           float *__restrict outL, float *__restrict outR, long n) noexcept {
    DAWDelay line = e->line;
    float size = e->size;
    const float target = e->sizeTarget, fs = e->fs;
    for (long i = 0; i < n; ++i) {
        const float x = (left[i] + right[i]) * 0.5f;
        size += (target - size) * 0.0004f;
        const float k = size * fs / 1000;
        push(line, x);
        float l = 0, r = 0;
        for (int t = 0; t < 6; ++t) l += read(line, kTapsL[t][0] * k) * kTapsL[t][1];
        for (int t = 0; t < 6; ++t) r += read(line, kTapsR[t][0] * k) * kTapsR[t][1];
        outL[i] = l * 0.45f; outR[i] = r * 0.45f;
    }
    e->line.write = line.write;
    e->size = size;
}

/// FDNReverb.process over a block.
void tail(DAWFDN *f, const float *__restrict left, const float *__restrict right,
          float *__restrict outL, float *__restrict outR, long n) noexcept {
    float *__restrict m = f->mem;
    if (m == nullptr) {
        for (long i = 0; i < n; ++i) { outL[i] = 0; outR[i] = 0; }
        return;
    }
    long *__restrict pos = f->pos;
    const long *start = pos, *cap = pos + 8;
    long *wr = pos + 16;
    const long *dStart = pos + 24, *dLen = pos + 28;
    long *dIdx = pos + 32;
    float *__restrict st = f->st;
    DAWDelay pre = f->pre;
    float size = f->size, preDelay = f->preDelay, modPhase = f->modPhase;
    const float sizeTarget = f->sizeTarget, preTarget = f->preDelayTarget;
    const float modStep = f->modRate / f->fs, modDepth = f->modDepth, damp = f->dampCoef, lc = f->lowCoef;
    const float fb[4] = {f->diffusion[0], f->diffusion[1], f->diffusion[2], f->diffusion[3]};
    const bool frz = f->freeze;
    for (long s = 0; s < n; ++s) {
        size += (sizeTarget - size) * 0.0004f;
        preDelay += (preTarget - preDelay) * 0.0008f;
        const float sz = size, pd = preDelay;
        const float mono = (left[s] + right[s]) * 0.5f;
        push(pre, mono);
        float x = pd >= 1 ? read(pre, pd) : mono;
        if (frz) x = 0;
        // Four diffusers (allpass-like: the line holds x + b·fb, out comes b − x).
        for (int k = 0; k < 4; ++k) {
            const long at = dStart[k] + dIdx[k];
            const float b = m[at];
            m[at] = x + b * fb[k];
            dIdx[k] += 1;
            if (dIdx[k] >= dLen[k]) dIdx[k] = 0;
            x = -x + b;
        }
        modPhase += modStep;
        if (modPhase >= 1) modPhase -= 1;
        const float md = modDepth > 0 ? sinf(modPhase * 2 * daw::pi) * modDepth : 0;
        float sum = 0;
        for (int i = 0; i < 8; ++i) {
            // Read the line (linear interpolation) at its current length.
            float d = st[40 + i] * sz + (i == 1 ? md : (i == 5 ? -md : 0.0f));
            d = smin(smax(d, 1), static_cast<float>(cap[i] - 2));
            const long di = static_cast<long>(d);
            const float fr = d - static_cast<float>(di);
            long i0 = wr[i] - di;
            if (i0 < 0) i0 += cap[i];
            long i1 = i0 - 1;
            if (i1 < 0) i1 += cap[i];
            const float v = m[start[i] + i0] + (m[start[i] + i1] - m[start[i] + i0]) * fr;
            // Two-band decay: lows and highs lose energy at their own rates; damping darkens.
            st[8 + i] += lc * (v - st[8 + i]);
            const float lo = st[8 + i];
            const float shaped = frz ? v : (lo * st[24 + i] + (v - lo) * st[16 + i]);
            const float y = frz ? shaped : shaped + damp * (st[i] - shaped);
            st[i] = y; st[32 + i] = y;
            sum += y;
        }
        const float h = sum * 0.25f;   // Householder: o − (2/N)·Σo
        const float inject = x * 0.35f;
        for (int i = 0; i < 8; ++i) {
            m[start[i] + wr[i]] = st[32 + i] - h + ((i & 1) == 0 ? inject : -inject);
            wr[i] += 1;
            if (wr[i] >= cap[i]) wr[i] = 0;
        }
        const float *o = st + 32;
        const float l = o[0] - o[2] + o[4] - o[6] + 0.5f * (o[1] - o[7]);
        const float r = o[1] - o[3] + o[5] - o[7] + 0.5f * (o[2] - o[4]);
        outL[s] = l * 0.5f; outR[s] = r * 0.5f;
    }
    f->pre.write = pre.write;
    f->size = size; f->preDelay = preDelay; f->modPhase = modPhase;
}

}  // namespace

extern "C" void daw_room_run(DAWEarly *e, DAWFDN *f, const float *left, const float *right,
                             float *earlyL, float *earlyR, float *tailL, float *tailR, long n) {
    early(e, left, right, earlyL, earlyR, n);
    tail(f, left, right, tailL, tailR, n);
}
