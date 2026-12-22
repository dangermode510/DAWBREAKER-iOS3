// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// The delay modules' sample loops in C++ (Catalog/Modules/FXDelay.swift): DIGITAL DELAY and TAPE
// ECHO. Their filters, waveshapers and read heads sit inside the feedback loop, so the whole loop
// moves. The Swift modules own the memory and set the controls; these functions run the loop
// with the same arithmetic in the same order (contraction off), bit-identical to the Swift they
// replaced (tools/native/check.sh against the frozen Swift in tools/native/delays.swift).

#include "DAWNative.h"

#include <math.h>

#pragma clang fp contract(off)

#include "DSPMath.h"

namespace {

using daw::smin;
using daw::smax;
using daw::tanhFast;

using F2 = daw_f2;

inline F2 splat(float x) noexcept { return F2{x, x}; }
/// Glide.next.
inline float next(DAWRamp &g, float k) noexcept { g.value += (g.target - g.value) * k; return g.value; }

/// DelayLine.push / read.
inline void push(DAWDelay &d, float x) noexcept {
    d.buffer[d.write] = x;
    d.write += 1;
    if (d.write >= d.capacity) d.write = 0;
}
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

/// DAWBiquadPair.process on both lanes, on a local copy: each coefficient held in both lanes
/// (x × pair is x × scalar lane by lane), so it stays in a register.
struct Biquad {
    const F2 b0, b1, b2, a1, a2;
    F2 x1, x2, y1, y2;
    explicit Biquad(const DAWBiquadLanes &s) noexcept
        : b0(splat(s.b0)), b1(splat(s.b1)), b2(splat(s.b2)), a1(splat(s.a1)), a2(splat(s.a2)), x1(s.x1), x2(s.x2), y1(s.y1), y2(s.y2) {}
    void store(DAWBiquadLanes &s) const noexcept { s.x1 = x1; s.x2 = x2; s.y1 = y1; s.y2 = y2; }
    inline F2 operator()(F2 x) noexcept {
        const F2 y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
        x2 = x1; x1 = x; y2 = y1; y1 = y;
        return y;
    }
};

/// DAWBiquad.process (a mono filter).
inline float biquadMono(daw_biquad &q, float x) noexcept {
    const float y = q.b0 * x + q.b1 * q.x1 + q.b2 * q.x2 - q.a1 * q.y1 - q.a2 * q.y2;
    q.x2 = q.x1; q.x1 = x; q.y2 = q.y1; q.y1 = y;
    return y;
}

/// AudioRandom.bipolar: xorshift64*, the top 24 bits as −1 … 1.
inline float bipolar(unsigned long long &state) noexcept {
    state ^= state >> 12; state ^= state << 25; state ^= state >> 27;
    const unsigned long long r = state * 0x2545F4914F6CDD1DULL;
    return static_cast<float>(static_cast<int>(static_cast<long long>(r) >> 40)) * (1.0f / 8388608.0f);
}

}  // namespace

extern "C" void daw_digital_delay_run(DAWDigitalDelay *d, float *__restrict left, float *__restrict right, long n) {
    DAWDelay dl = d->left, dr = d->right;
    DAWCrossfadeTap tL = d->tapLeft, tR = d->tapRight;
    Biquad lc(d->lowCut), hc(d->highCut);
    DAWRamp fb = d->feedback, width = d->width, out = d->output;
    const float step = d->fadeStep;
    for (long i = 0; i < n; ++i) {
        const float a = tapRead(tL, dl, step), c = tapRead(tR, dr, step);
        const float f = next(fb, 0.03f), w = next(width, 0.03f) * 0.5f, g = next(out, 0.03f);
        const float xl = left[i], xr = right[i];
        // The loop: filtered repeats, cross-fed by WIDTH, softly limited so 10 never runs away.
        const F2 rep = hc(lc(F2{a, c}));
        const float rl = rep[0], rr = rep[1];
        const float ml = rl * (1 - w) + rr * w, mr = rr * (1 - w) + rl * w;
        push(dl, xl + tanhFast(ml * f));
        push(dr, xr + tanhFast(mr * f));
        left[i] = (xl + a * 0.7f) * g;
        right[i] = (xr + c * 0.7f) * g;
    }
    d->left.write = dl.write; d->right.write = dr.write;
    d->tapLeft = tL; d->tapRight = tR;
    lc.store(d->lowCut); hc.store(d->highCut);
    d->feedback = fb; d->width = width; d->output = out;
}

extern "C" void daw_tape_echo_run(DAWTapeEcho *t, float *__restrict left, float *__restrict right, long n) {
    DAWDelay line = t->line;
    daw_biquad tone = t->tone, bump = t->headBump, loopHP = t->loopHP;
    DAWRamp time = t->time, fb = t->feedback, rec = t->record, wow = t->wow, flut = t->flutter, echo = t->echo, out = t->output;
    float wowPh = t->wowPhase, flPh = t->flutterPhase, drift = t->drift, last = t->last;
    const float wowInc = t->wowStep, flInc = t->flutterStep;
    unsigned long long noise = t->noise;
    for (long i = 0; i < n; ++i) {
        // The motor: speed changes take a moment (the tape has inertia).
        const float tt = next(time, 0.00012f);
        wowPh += wowInc; if (wowPh >= 1) wowPh -= 1;
        flPh += flInc; if (flPh >= 1) flPh -= 1;
        drift += (bipolar(noise) - drift) * 0.0005f;
        const float w = next(wow, 0.03f), fl = next(flut, 0.03f);
        const float mod = 1 + w * 0.006f * (sinf(wowPh * 2 * daw::pi) + drift * 2) + fl * 0.0015f * sinf(flPh * 2 * daw::pi);
        const float play = read(line, tt * mod);
        const float r = next(rec, 0.03f), f = next(fb, 0.03f), e = next(echo, 0.004f), g = next(out, 0.03f);
        const float xl = left[i], xr = right[i];
        // Record head: input plus feedback, saturated by the tape.
        const float into = (xl + xr) * 0.5f * e + last * f;
        const float taped = tanhFast(into * r) / r * 1.2f;   // loud: tape squash; quiet: unity
        push(line, taped);
        const float played = biquadMono(tone, play);
        const float wet = biquadMono(bump, played);
        last = biquadMono(loopHP, played);
        const float wetOut = wet * e;
        left[i] = (xl + wetOut) * g;
        right[i] = (xr + wetOut) * g;
    }
    t->line.write = line.write;
    t->tone = tone; t->headBump = bump; t->loopHP = loopHP;
    t->time = time; t->feedback = fb; t->record = rec; t->wow = wow; t->flutter = flut; t->echo = echo; t->output = out;
    t->wowPhase = wowPh; t->flutterPhase = flPh; t->drift = drift; t->last = last; t->noise = noise;
}
