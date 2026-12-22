// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// The delay modules' sample loops in C++ (Catalog/Modules/FXDelay.swift, TimeModules.swift):
// DIGITAL DELAY, TAPE ECHO, REVERSE and ECHO. Their filters, waveshapers and read heads sit inside the feedback loop, so the whole loop
// moves. The Swift modules own the memory and set the controls; these functions run the loop
// with the same arithmetic in the same order (contraction off), bit-identical to the Swift they
// replaced (tools/native/check.sh against the frozen Swift in tools/native/delays.swift).

#include "DAWNative.h"

#include <math.h>

#pragma clang fp contract(off)

#include "DSPMath.h"
#include "DSPBlocks.h"

namespace {

using namespace daw;
using Biquad = BiquadLanes;

using F4 = daw_f4;
using I4 = int __attribute__((ext_vector_type(4)));

/// Lane by lane: `a` where `m` is set, else `b`.
inline F4 pick(I4 m, F4 a, F4 b) noexcept {
    return __builtin_bit_cast(F4, (__builtin_bit_cast(I4, a) & m) | (__builtin_bit_cast(I4, b) & ~m));
}

/// ReverseReader's crossfade window (0 at the seams, 1 in the middle) for four heads at once:
/// each lane does the scalar `t = p / len; t < f ? t / f : (t > 1 − f ? (1 − t) / f : 1)`.
inline F4 windows(F4 p, F4 len, F4 f) noexcept {
    const F4 t = p / len;
    const F4 one = 1;
    const F4 w = pick(t > one - f, (one - t) / f, one);
    return pick(t < f, t / f, w);
}

/// ReverseReader.process up to its reads: the input in (unless frozen), both heads forward.
inline void advance(DAWReverseHead &h, float x, bool frozen) noexcept {
    if (!frozen) push(h.line, x);
    h.posA += 1;
    if (h.posA >= h.lenA) { h.posA = 0; h.lenA = smax(64, h.lengthTarget); }
    h.posB += 1;
    if (h.posB >= h.lenB) { h.posB = 0; h.lenB = smax(64, h.lengthTarget); }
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
        const float played = biquad(tone, play);
        const float wet = biquad(bump, played);
        last = biquad(loopHP, played);
        const float wetOut = wet * e;
        left[i] = (xl + wetOut) * g;
        right[i] = (xr + wetOut) * g;
    }
    t->line.write = line.write;
    t->tone = tone; t->headBump = bump; t->loopHP = loopHP;
    t->time = time; t->feedback = fb; t->record = rec; t->wow = wow; t->flutter = flut; t->echo = echo; t->output = out;
    t->wowPhase = wowPh; t->flutterPhase = flPh; t->drift = drift; t->last = last; t->noise = noise;
}

extern "C" void daw_reverse_run(DAWReverse *v, float *__restrict left, float *__restrict right, long n) {
    DAWReverse s = *v;
    const bool frozen = s.freeze;
    const float fadeL = smax(0.02f, s.l.fade), fadeR = smax(0.02f, s.r.fade);
    const F4 fade = {fadeL, fadeL, fadeR, fadeR};
    for (long i = 0; i < n; ++i) {
        const float f = next(s.feedback, 0.03f), lo = next(s.low, 0.03f), hi = next(s.high, 0.03f), g = next(s.output, 0.03f);
        const float xl = left[i], xr = right[i];
        advance(s.l, xl + s.lastL * f, frozen);
        advance(s.r, xr + s.lastR * f, frozen);
        // Each head reads from 2·pos back: backwards through the input at normal speed.
        const float al = read(s.l.line, 1 + 2 * s.l.posA), bl = read(s.l.line, 1 + 2 * s.l.posB);
        const float ar = read(s.r.line, 1 + 2 * s.r.posA), br = read(s.r.line, 1 + 2 * s.r.posB);
        const F4 w = windows(F4{s.l.posA, s.l.posB, s.r.posA, s.r.posB}, F4{s.l.lenA, s.l.lenB, s.r.lenA, s.r.lenB}, fade);
        const F2 mixed = {al * w.x + bl * w.y, ar * w.z + br * w.w};
        const F2 weight = {smax(0.5f, w.x + w.y), smax(0.5f, w.z + w.w)};
        const F2 heads = mixed / weight;
        float wl = heads.x, wr = heads.y;
        s.lastL = wl; s.lastR = wr;
        const float sl = onePole(s.splitL, wl), sr = onePole(s.splitR, wr);
        wl = sl * lo + (wl - sl) * hi; wr = sr * lo + (wr - sr) * hi;
        left[i] = (xl + wl) * g;
        right[i] = (xr + wr) * g;
    }
    *v = s;
}

extern "C" void daw_echo_run(DAWEcho *e, float *__restrict left, float *__restrict right, long n) {
    DAWDelay dl = e->left, dr = e->right;
    DAWCrossfadeTap tL = e->tapLeft, tR = e->tapRight;
    daw_stereo_biquad tone = e->tone;
    DAWGainRamp fbRamp = e->feedback, mixRamp = e->mix;
    const float step = e->fadeStep;
    const bool pingPong = e->pingPong;
    for (long i = 0; i < n; ++i) {
        const float fb = next(fbRamp), mix = next(mixRamp);
        const float tl = biquad(tone.l, tapRead(tL, dl, step)), tr = biquad(tone.r, tapRead(tR, dr, step));
        const float l = left[i], r = right[i];
        if (pingPong) {
            push(dl, (l + r) * 0.5f + tr * fb); push(dr, tl * fb);
        } else {
            push(dl, l + tl * fb); push(dr, r + tr * fb);
        }
        left[i] = l + (tl - l) * mix; right[i] = r + (tr - r) * mix;
    }
    e->left.write = dl.write; e->right.write = dr.write;
    e->tapLeft = tL; e->tapRight = tR;
    e->tone = tone; e->feedback = fbRamp; e->mix = mixRamp;
}
