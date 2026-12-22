// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// The small building blocks the effect kernels share: delay-line reads and writes, crossfading
// taps, glides, mono and two-lane biquads, one-poles and the audio-thread noise. Each is written
// to give exactly what the Swift it mirrors gives (Engine/DSPKit.swift, Engine/KitDSP.swift,
// Catalog/Modules/FXKit.swift). Include after `#pragma clang fp contract(off)` and DSPMath.h.

#ifndef DAW_DSP_BLOCKS_H
#define DAW_DSP_BLOCKS_H

#include "DAWNative.h"
#include "DSPMath.h"

namespace daw {

using F2 = daw_f2;

inline F2 splat(float x) noexcept { return F2{x, x}; }

/// Glide.next(k).
inline float next(DAWRamp &g, float k) noexcept { g.value += (g.target - g.value) * k; return g.value; }

/// GainRamp.next.
inline float next(DAWGainRamp &g) noexcept {
    if (g.left <= 0) return g.value;
    g.left -= 1;
    g.value = g.left == 0 ? g.target : g.value + g.increment;
    return g.value;
}

/// DelayLine.push (and KitDelay.push: the same ring).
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

/// KitDelay.read: `delay` samples back (at least 1), Hermite.
inline float kitRead(const DAWDelay &d, float delay) noexcept {
    const float dd = smax(1, smin(delay, static_cast<float>(d.capacity - 4)));
    const long i = static_cast<long>(dd);
    const float f = dd - static_cast<float>(i);
    auto at = [&d](long k) noexcept {
        long j = d.write - k;
        while (j < 0) j += d.capacity;
        return d.buffer[j];
    };
    const float xm1 = at(i - 1 < 1 ? 1 : i - 1), x0 = at(i), x1 = at(i + 1), x2 = at(i + 2);
    const float c0 = x0, c1 = 0.5f * (x1 - xm1);
    const float c2 = xm1 - 2.5f * x0 + 2 * x1 - 0.5f * x2;
    const float c3 = 0.5f * (x2 - xm1) + 1.5f * (x0 - x1);
    return ((c3 * f + c2) * f + c1) * f + c0;
}

/// KitDelay.readInt.
inline float kitReadInt(const DAWDelay &d, long delay) noexcept {
    long j = d.write - lmax(1, lmin(delay, d.capacity - 1));
    if (j < 0) j += d.capacity;
    return d.buffer[j];
}

/// CrossfadeTap.read (with the `set` it calls once a fade lands while a newer time waits).
inline float tapRead(DAWCrossfadeTap &t, const DAWDelay &line, float fadeStep) noexcept {
    if (!(t.mix < 1)) return read(line, t.delay);
    const float a = read(line, t.from), b = read(line, t.delay);
    const float m = t.mix;
    t.mix = smin(1, t.mix + t.increment);
    if (t.mix >= 1 && fabsf(t.target - t.delay) >= 0.5f) {
        // CrossfadeTap.set(target): the target stays (it is already at least 1) and the tap is
        // primed, so only a fresh fade starts.
        t.from = t.delay; t.delay = t.target; t.mix = 0; t.increment = fadeStep;
    }
    return a + (b - a) * m;
}

/// DAWBiquad.process (a mono filter).
inline float biquad(daw_biquad &q, float x) noexcept {
    const float y = q.b0 * x + q.b1 * q.x1 + q.b2 * q.x2 - q.a1 * q.y1 - q.a2 * q.y2;
    q.x2 = q.x1; q.x1 = x; q.y2 = q.y1; q.y1 = y;
    return y;
}

/// DAWOnePole.process.
inline float onePole(daw_onepole &p, float x) noexcept { p.z = x + p.a * (p.z - x); return p.z; }

/// Allpass1.process.
inline float allpass1(daw_allpass1 &p, float x) noexcept {
    const float y = p.a * x + p.x1 - p.a * p.y1;
    p.x1 = x; p.y1 = y;
    return y;
}

/// DCBlocker.process.
inline float dcBlock(daw_dcblock &d, float x) noexcept {
    const float y = x - d.x1 + d.r * d.y1;
    d.x1 = x; d.y1 = y;
    return y;
}

/// DAWBiquadPair.process on both lanes, on a local copy: each coefficient held in both lanes
/// (x × pair is x × scalar lane by lane), so it stays in a register.
struct BiquadLanes {
    const F2 b0, b1, b2, a1, a2;
    F2 x1, x2, y1, y2;
    explicit BiquadLanes(const DAWBiquadLanes &s) noexcept
        : b0(splat(s.b0)), b1(splat(s.b1)), b2(splat(s.b2)), a1(splat(s.a1)), a2(splat(s.a2)), x1(s.x1), x2(s.x2), y1(s.y1), y2(s.y2) {}
    void store(DAWBiquadLanes &s) const noexcept { s.x1 = x1; s.x2 = x2; s.y1 = y1; s.y2 = y2; }
    inline F2 operator()(F2 x) noexcept {
        const F2 y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
        x2 = x1; x1 = x; y2 = y1; y1 = y;
        return y;
    }
};

/// AudioRandom.bipolar: xorshift64*, the top 24 bits as −1 … 1.
inline float bipolar(unsigned long long &state) noexcept {
    state ^= state >> 12; state ^= state << 25; state ^= state >> 27;
    const unsigned long long r = state * 0x2545F4914F6CDD1DULL;
    return static_cast<float>(static_cast<int>(static_cast<long long>(r) >> 40)) * (1.0f / 8388608.0f);
}

}  // namespace daw

#endif
