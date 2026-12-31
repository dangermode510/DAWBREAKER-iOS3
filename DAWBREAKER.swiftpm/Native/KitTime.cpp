// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
//
// The stock kit's time effects in C++ (Engine/Kit/TimeFXDSP.swift): OFFSET, TAPGRID and HALO.
// The Swift effects own the memory and work out each block's settings; these functions run the
// sample loops with the same arithmetic in the same order (contraction off), bit-identical to the
// Swift they replaced (tools/native/check.sh against the frozen Swift in tools/native/kittime.swift).

#include "DAWNative.h"

#include <math.h>

#pragma clang fp contract(off)

#include "DSPMath.h"
#include "DSPBlocks.h"

using namespace daw;

extern "C" void daw_offset_run(DAWOffset *o, float *__restrict left, float *__restrict right, long n) {
    DAWDelay l = o->left, r = o->right;
    DAWGainRamp level = o->level;
    const long dl = o->delayLeft, dr = o->delayRight;
    const float signL = o->signLeft, signR = o->signRight;
    const bool swap = o->swap;
    for (long i = 0; i < n; ++i) {
        const float g = next(level), gl = signL * g, gr = signR * g;
        const float inL = swap ? right[i] : left[i];
        const float inR = swap ? left[i] : right[i];
        push(l, inL); push(r, inR);
        left[i] = (dl == 0 ? inL : kitReadInt(l, dl + 1)) * gl;
        right[i] = (dr == 0 ? inR : kitReadInt(r, dr + 1)) * gr;
    }
    o->left.write = l.write; o->right.write = r.write;
    o->level = level;
}

extern "C" void daw_tapgrid_run(DAWTapGrid *g, const daw_tap *__restrict taps, float *__restrict left, float *__restrict right, long n) {
    DAWDelay line = g->line;
    daw_onepole *__restrict tone = g->tone;
    float *__restrict phase = g->phase, *__restrict level = g->level;
    daw_stereo_biquad low = g->low, high = g->high;
    daw_dcblock dc = g->dc;
    float fbSample = g->feedbackSample;
    const float fb = g->feedback, mix = g->mix, window = g->window;
    const long count = g->count, fbIndex = g->feedbackTap;
    for (long i = 0; i < n; ++i) {
        const float dryL = left[i], dryR = right[i];
        float input = (dryL + dryR) * 0.5f;
        input = dcBlock(dc, input + fbSample * fb);
        push(line, tanhFast(input));
        float wetL = 0, wetR = 0;
        float fbNext = 0;
        for (long t = 0; t < count; ++t) {
            const daw_tap &tap = taps[t];
            const float d = tap.delay, gain = tap.gain, ratio = tap.ratio;
            float s;
            if (fabsf(ratio - 1) < 0.0005f) {
                s = kitRead(line, d);
            } else {
                // Two heads half a window apart; each fades in and out (triangle).
                float ph = phase[t] + (1 - ratio) / window;
                if (ph >= 1) ph -= 1;
                if (ph < 0) ph += 1;
                phase[t] = ph;
                float ph2 = ph + 0.5f;
                if (ph2 >= 1) ph2 -= 1;
                const float a = kitRead(line, d + ph * window), bb = kitRead(line, d + ph2 * window);
                const float wa = 1 - fabsf(2 * ph - 1), wb = 1 - fabsf(2 * ph2 - 1);
                s = a * wa + bb * wb;
            }
            s = onePole(tone[t], s);
            if (t == fbIndex) fbNext = s;
            wetL += s * gain * tap.panL;
            wetR += s * gain * tap.panR;
            level[t] = smax(level[t] * 0.9995f, fabsf(s * gain));
        }
        fbSample = fbNext;
        wetL = biquad(high.l, biquad(low.l, wetL));
        wetR = biquad(high.r, biquad(low.r, wetR));
        left[i] = dryL * (1 - mix) + wetL * mix * 1.41f;
        right[i] = dryR * (1 - mix) + wetR * mix * 1.41f;
    }
    g->line.write = line.write;
    g->low = low; g->high = high; g->dc = dc;
    g->feedbackSample = fbSample;
}

extern "C" void daw_halo_run_keyed(DAWHalo *h, float *__restrict left, float *__restrict right, long n,
                                    const float *keyLeft, const float *keyRight, long keyFrames) {
    const bool external = keyLeft != nullptr || keyRight != nullptr;
    constexpr long lines = 8;
    DAWDelay *__restrict delays = h->lines, *__restrict diffusers = h->diffusers;
    DAWDelay pre = h->pre;
    float *__restrict lineLen = h->lineLen, *__restrict diffLen = h->diffLen, *__restrict state = h->state;
    const float *__restrict lineAim = h->lineAim, *__restrict diffAim = h->diffAim;
    const float *__restrict gLow = h->gLow, *__restrict gMid = h->gMid, *__restrict gHigh = h->gHigh;
    daw_onepole *__restrict lp = h->lp, *__restrict hp = h->hp;
    daw_stereo_biquad outLow = h->outLow, outHigh = h->outHigh;
    DAWGainRamp earlyRamp = h->early, widthRamp = h->width, mixRamp = h->mix;
    float preNow = h->preNow, preNext = h->preNext, preFade = h->preFade, attackEnv = h->attackEnv, lfoPhase = h->lfoPhase;
    const float preAim = h->preAim, fadeStep = h->fadeStep, diffG = h->diffGain, attack = h->attack, attackCoef = h->attackCoef;
    const float depth = h->depth, lfoInc = h->lfoStep, sr = h->sampleRate;
    const bool freeze = h->freeze, dark = h->dark;
    float duckEnvelope = h->duckEnvelope;
    for (long i = 0; i < n; ++i) {
        const float dryL = left[i], dryR = right[i];
        const float early = next(earlyRamp), width = next(widthRamp), mix = next(mixRamp);
        // A changed PRE-DELAY fades in from the old read point once the last fade is done.
        if (preFade >= 1 && fabsf(preAim - preNow) > 0.5f) { preNext = preAim; preFade = 0; }
        for (long k = 0; k < lines; ++k) lineLen[k] += smax(-0.25f, smin(0.25f, lineAim[k] - lineLen[k]));
        for (long d = 0; d < 4; ++d) diffLen[d] += smax(-0.25f, smin(0.25f, diffAim[d] - diffLen[d]));
        push(pre, freeze ? 0 : (dryL + dryR) * 0.5f);
        // The pre-delayed input and four early reflections off it, spread.
        auto tap = [&](float at) noexcept {
            return preFade >= 1 ? kitRead(pre, preNow + at)
                                : kitRead(pre, preNow + at) * (1 - preFade) + kitRead(pre, preNext + at) * preFade;
        };
        float x = tap(0);
        const float e1 = tap(0.007f * sr), e2 = tap(0.013f * sr), e3 = tap(0.019f * sr), e4 = tap(0.029f * sr);
        if (preFade < 1) { preFade += fadeStep; if (preFade >= 1) { preFade = 1; preNow = preNext; } }
        const float earlyL = (e1 * 0.6f + e3 * 0.4f) * early, earlyR = (e2 * 0.6f + e4 * 0.4f) * early;
        // Diffusion: Schroeder allpasses.
        for (long d = 0; d < 4; ++d) {
            const float delayed = kitRead(diffusers[d], diffLen[d]);
            const float v0 = x + diffG * delayed;
            push(diffusers[d], v0);
            x = delayed - diffG * v0;
        }
        // Slow build (ATTACK): the input into the tank swells.
        attackEnv = fabsf(x) + attackCoef * (attackEnv - fabsf(x));
        const float fed = attack > 0.01f ? x * smin(1, attackEnv * 4 + (1 - attack)) : x;
        // FDN: read, Householder mix, damp per band, write.
        lfoPhase += lfoInc;
        if (lfoPhase >= 1) lfoPhase -= 1;
        const float mod = sinf(lfoPhase * 2 * daw::pi) * depth;
        float sum = 0;
        for (long k = 0; k < lines; ++k) {
            const float m = k == 0 ? mod : (k == 3 ? -mod : (k == 5 ? mod * 0.7f : 0));
            state[k] = kitRead(delays[k], lineLen[k] + m);
            sum += state[k];
        }
        const float hh = sum * (2 / static_cast<float>(lines));
        float outL = 0, outR = 0;
        for (long k = 0; k < lines; ++k) {
            const float y = state[k] - hh;
            const float lo = onePole(lp[k], y);
            const float notHigh = onePole(hp[k], y);
            const float high = y - notHigh;
            const float mid = notHigh - lo;
            float fbv = lo * gLow[k] + mid * gMid[k] + high * gHigh[k];
            if (dark) fbv = onePole(lp[k], fbv) * 0.15f + fbv * 0.85f;    // DARK: extra dulling
            push(delays[k], fbv + (freeze ? 0 : fed * (k % 2 == 0 ? 0.5f : -0.5f)));
            if (k % 2 == 0) outL += state[k]; else outR += state[k];
        }
        outL *= 0.5f; outR *= 0.5f;
        const float midW = (outL + outR) * 0.5f, side = (outL - outR) * 0.5f * width;
        float wl = midW + side + earlyL, wr = midW - side + earlyR;
        wl = biquad(outHigh.l, biquad(outLow.l, wl));
        wr = biquad(outHigh.r, biquad(outLow.r, wr));
        // The sidechain is a detector only, never an input to the tank or dry path.
        float a;
        if (!external) {
            a = smax(fabsf(dryL), fabsf(dryR)); // unchanged unkeyed arithmetic
        } else if (i < keyFrames) {
            const float kl = keyLeft ? keyLeft[i] : keyRight[i];
            const float kr = keyRight ? keyRight[i] : kl;
            a = smax(isfinite(kl) ? fabsf(kl) : 0, isfinite(kr) ? fabsf(kr) : 0);
        } else {
            a = 0; // silence past a short key; do not fall back to the program
        }
        duckEnvelope = a + (a > duckEnvelope ? h->duckAttack : h->duckRelease) * (duckEnvelope - a);
        if (h->duckDepth > 0) {
            const float gain = 1 - h->duckDepth * smin(1, smax(0, (duckEnvelope - h->duckThreshold) / h->duckThreshold));
            wl *= gain; wr *= gain;
        }
        left[i] = dryL * (1 - mix) + wl * mix;
        right[i] = dryR * (1 - mix) + wr * mix;
    }
    h->pre.write = pre.write;
    h->duckEnvelope = duckEnvelope;
    h->outLow = outLow; h->outHigh = outHigh;
    h->early = earlyRamp; h->width = widthRamp; h->mix = mixRamp;
    h->preNow = preNow; h->preNext = preNext; h->preFade = preFade; h->attackEnv = attackEnv; h->lfoPhase = lfoPhase;
}

extern "C" void daw_halo_run(DAWHalo *h, float *left, float *right, long n) {
    daw_halo_run_keyed(h, left, right, n, nullptr, nullptr, 0);
}
