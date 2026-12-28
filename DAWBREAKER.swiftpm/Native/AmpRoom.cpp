// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// The amp room's sample loops in C++: CABINET's microphone chain, JAZZ AMP 120's preamp, spring
// and bucket-brigade chorus, and SPRING REVERB's tanks (Catalog/Modules/FXAmps.swift,
// FXReverb.swift). The speakers and EQs around them already run as biquad chains
// (Native/Filters.cpp). The Swift modules own the memory and set the controls; these functions
// run the loops with the same arithmetic in the same order (contraction off), bit-identical to
// the Swift they replaced (tools/native/check.sh against the frozen Swift in
// tools/native/amproom.swift).

#include "DAWNative.h"

#include <math.h>

#pragma clang fp contract(off)

#include "DSPMath.h"
#include "DSPBlocks.h"

namespace {

using namespace daw;

/// CABINET's early reflections off the floor, walls and ceiling: (ms, gain), scaled by distance.
constexpr float kTapsL[6][2] = {{3.1f, 0.62f}, {7.3f, 0.45f}, {11.9f, 0.36f}, {17.2f, 0.28f}, {23.5f, 0.21f}, {31.0f, 0.15f}};
constexpr float kTapsR[6][2] = {{3.7f, 0.58f}, {8.4f, 0.47f}, {13.3f, 0.33f}, {19.0f, 0.26f}, {25.1f, 0.2f}, {33.4f, 0.14f}};

/// SpringTank.process: (left wet, right wet) × `mix`.
struct SpringOut { float a, b; };
inline SpringOut spring(DAWSpring &t, float x, float mix) noexcept {
    float v = biquad(t.inHP, x * 0.5f);
    for (int k = 0; k < 6; ++k) v = allpass1(t.disp[k], v);
    const float oa = read(t.a, t.lenA), ob = read(t.b, t.lenB);
    push(t.a, tanhFast(v + onePole(t.lpA, oa) * t.fbA));
    push(t.b, tanhFast(v + onePole(t.lpB, ob) * t.fbB));
    const float wetA = biquad(t.outHP, oa - ob * 0.3f);
    return {wetA * mix, (ob - oa * 0.3f) * mix};
}

/// BBDLine.process: `delay` samples (fractional).
inline float bbd(DAWBBD &b, float x, float delay) noexcept {
    const float v = tanhFast(biquad(b.inLP, x) * 0.9f) / 0.9f;
    push(b.line, v);
    return biquad(b.outLP, read(b.line, delay));
}

}  // namespace

extern "C" void daw_cabinet_mic_run(DAWCabinetMic *c, const float *__restrict aL, const float *__restrict aR,
                                    const float *__restrict bL, const float *__restrict bR,
                                    float *__restrict outL, float *__restrict outR, long n) {
    // Both sides of each stereo filter side by side (the same coefficients, lane for lane the
    // same arithmetic as the two mono filters).
    BiquadLanes prox(c->prox), dyn(c->micDyn), cond(c->micCond), rib(c->micRib), pos(c->pos), air(c->air);
    BiquadLanes roomLP(c->roomLP), lowCut(c->lowCut), highCut(c->highCut);
    daw_biquad mic2 = c->mic2;
    DAWDelay roomL = c->roomL, roomR = c->roomR, offAxis = c->offAxis;
    DAWRamp cabFade = c->cabFade, wDyn = c->wDyn, wCond = c->wCond, wRib = c->wRib, stereoMix = c->stereoMix;
    DAWRamp tapScale = c->tapScale, roomMix = c->roomMix, level = c->level, polarity = c->polarity;
    const float offD = c->offAxisDelay;
    for (long j = 0; j < n; ++j) {
        const float f = next(cabFade, 0.002f);
        F2 x = F2{aL[j], aR[j]} * (1 - f) + F2{bL[j], bR[j]} * f;
        x = prox(x);
        const float a = next(wDyn, 0.002f), cc = next(wCond, 0.002f), d = next(wRib, 0.002f);
        x = dyn(x) * a + cond(x) * cc + rib(x) * d;
        x = pos(x);
        // STEREO: the right side from a second mic, off-axis and ~0.3 ms further back.
        float r = x[1];
        push(offAxis, r);
        const float second = biquad(mic2, read(offAxis, offD));
        const float sm = next(stereoMix, 0.004f);
        r += (second - r) * sm;
        x = air(F2{x[0], r});
        push(roomL, x[0]); push(roomR, x[1]);
        const float ts = next(tapScale, 0.0005f);
        float el = 0, er = 0;
        for (int t = 0; t < 6; ++t) el += read(roomL, kTapsL[t][0] * ts) * kTapsL[t][1];
        for (int t = 0; t < 6; ++t) er += read(roomR, kTapsR[t][0] * ts) * kTapsR[t][1];
        const F2 e = roomLP(F2{el, er});
        const float m = next(roomMix, 0.03f);
        x = x + (e - x * 0.3f) * m;
        const float g = next(level, 0.03f) * next(polarity, 0.002f) * 1.4f;
        const F2 y = highCut(lowCut(x)) * g;
        outL[j] = y[0]; outR[j] = y[1];
    }
    prox.store(c->prox); dyn.store(c->micDyn); cond.store(c->micCond); rib.store(c->micRib); pos.store(c->pos); air.store(c->air);
    roomLP.store(c->roomLP); lowCut.store(c->lowCut); highCut.store(c->highCut);
    c->mic2 = mic2;
    c->roomL.write = roomL.write; c->roomR.write = roomR.write; c->offAxis.write = offAxis.write;
    c->cabFade = cabFade; c->wDyn = wDyn; c->wCond = wCond; c->wRib = wRib; c->stereoMix = stereoMix;
    c->tapScale = tapScale; c->roomMix = roomMix; c->level = level; c->polarity = polarity;
}

extern "C" void daw_jazz_preamp_run(DAWJazzAmp *j, float *__restrict left, float *__restrict right, long n) {
    DAWRamp volume = j->volume;
    const float drive = j->drive;
    for (long i = 0; i < n; ++i) {
        const float g = next(volume, 0.03f);
        // Transistor preamp: clean until it hits the rails.
        left[i] = tanhFast(left[i] * g * drive * 0.7f) / 0.7f;
        right[i] = tanhFast(right[i] * g * drive * 0.7f) / 0.7f;
    }
    j->volume = volume;
}

extern "C" void daw_jazz_chorus_run(DAWJazzAmp *j, float *__restrict left, float *__restrict right, long n) {
    DAWJazzAmp s = *j;
    const float fs = s.sampleRate, inc = s.lfoStep;
    for (long i = 0; i < n; ++i) {
        float l = left[i], r = right[i];
        // Reverb sits before the chorus in the circuit.
        const float in = l + r;
        const SpringOut v = spring(s.spring, in, next(s.verb, 0.03f));
        l += v.a; r += v.b;
        // LFO.next, triangle.
        const float p = s.lfoPhase;
        s.lfoPhase += inc;
        if (s.lfoPhase >= 1) s.lfoPhase -= 1;
        const float mod = p < 0.5f ? (p * 4 - 1) : (3 - p * 4);
        const float d = next(s.depthMs, 0.03f);
        const float base = 5.5f;
        // CHORUS: left speaker dry, right through the BBD (they mix in the room).
        // VIBRATO: both through it. The switch crossfades.
        const float wl = bbd(s.bbdL, l, (base + mod * d) * fs / 1000);
        const float wr = bbd(s.bbdR, r, (base + mod * d) * fs / 1000);
        const float vm = next(s.vibMix, 0.002f);
        l += (wl - l) * vm;
        left[i] = l; right[i] = wr;
    }
    *j = s;
}

template<bool WetOnly> static float springReverbRun(DAWSpringReverb *sr, float *__restrict left, float *__restrict right, long n) {
    DAWSpringReverb s = *sr;
    const float fs = s.sampleRate, lenK = s.lenK;
    float pk = 0;
    for (long i = 0; i < n; ++i) {
        const float L = next(s.len, lenK);
        s.t1.lenA = 0.0337f * fs * L; s.t1.lenB = 0.0413f * fs * L;
        s.t2.lenA = 0.0291f * fs * L; s.t2.lenB = 0.0467f * fs * L;
        s.t3.lenA = 0.0383f * fs * L; s.t3.lenB = 0.0521f * fs * L;
        const float xl = left[i], xr = right[i];
        const float d = next(s.dwell, 0.03f), dr = next(s.drip, 0.004f);
        float x = tanhFast((xl + xr) * 0.5f * d);
        x += biquad(s.dripHP, x) * dr * 1.5f;                 // the drip: the tank kicked hard in the treble
        const SpringOut o1 = spring(s.t1, x, 1), o2 = spring(s.t2, x, 1), o3 = spring(s.t3, x, 1);
        const float k1 = next(s.g1, 0.004f), k2 = next(s.g2, 0.004f), k3 = next(s.g3, 0.004f);
        const float norm = 1 / sqrtf(smax(1, k1 + k2 + k3));
        const float wl = (o1.a * k1 + o2.a * k2 + o3.b * k3) * norm, wr = (o1.b * k1 + o2.b * k2 + o3.a * k3) * norm;
        const float tl = biquad(s.tone.l, wl), tr = biquad(s.tone.r, wr);
        pk = smax(pk, fabsf(tl));
        left[i] = WetOnly ? tl : xl + tl * 0.8f;
        right[i] = WetOnly ? tr : xr + tr * 0.8f;
    }
    *sr = s;
    return pk;
}

extern "C" float daw_spring_reverb_run(DAWSpringReverb *sr, float *left, float *right, long n) {
    return springReverbRun<false>(sr, left, right, n);
}
extern "C" float daw_spring_reverb_wet_run(DAWSpringReverb *sr, float *left, float *right, long n) {
    return springReverbRun<true>(sr, left, right, n);
}
