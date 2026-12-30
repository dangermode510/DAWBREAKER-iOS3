// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
#include "LiveInputRate.h"
#include <algorithm>
#include <cmath>
#include <new>
#include <cstdint>

// Causal, bandlimited polyphase SRC. Each frame is emitted at its corresponding project-clock
// time with a fixed FIR delay; no callbacks allocate, lock, call the OS or reset fractional phase.
// 48 taps at ordinary rates, longer when decimating to maintain the same stop-band transition.
struct DAWLiveInputRate {
    static constexpr int phases = 256, maxTaps = 1024, mask = maxTaps - 1;
    double step, rateRatio;
    int taps, index = 0;
    int64_t inputFrames = 0, outputFrames = 0;
    float l[maxTaps]{}, r[maxTaps]{};
    float *kernel = nullptr;
    DAWLiveInputRate(double in, double out) : step(in / out), rateRatio(out / in),
        taps(std::min(maxTaps, std::max(48, 2 * int(std::ceil(24 * std::max(1., step)))))) {
        if (step == 1) return;
        kernel = new (std::nothrow) float[(phases + 1) * taps];
        if (!kernel) return;
        const double pi = 3.14159265358979323846;
        const double cutoff = std::min(1., rateRatio) * .92;
        const double center = (taps - 1) * .5;
        for (int p = 0; p <= phases; ++p) {
            const double frac = double(p) / phases;
            double sum = 0;
            for (int i = 0; i < taps; ++i) {
                // i = past sample offset; newest input index = floor(output source position).
                const double d = double(i) - center + frac;
                const double x = pi * cutoff * d;
                const double window = .42 - .5 * std::cos(2 * pi * i / (taps - 1)) + .08 * std::cos(4 * pi * i / (taps - 1));
                const double w = cutoff * (std::abs(x) < 1e-12 ? 1. : std::sin(x) / x) * window;
                kernel[p * taps + i] = float(w);
                sum += w;
            }
            for (int i = 0; i < taps; ++i) kernel[p * taps + i] /= float(sum);
        }
    }
    ~DAWLiveInputRate() { delete[] kernel; }
};
DAWLiveInputRate *daw_live_input_create(double in, double out) {
    if (!std::isfinite(in) || !std::isfinite(out) || in < 8000 || in > 768000 || out < 44100 || out > 96000) return nullptr;
    auto *s = new (std::nothrow) DAWLiveInputRate(in,out);
    if (s && s->step != 1 && !s->kernel) { delete s; return nullptr; }
    return s;
}
void daw_live_input_destroy(DAWLiveInputRate *s) { delete s; }
int32_t daw_live_input_process(DAWLiveInputRate *s, const float *l, const float *r, int32_t ls, int32_t rs,
                               int32_t frames, float *outL, float *outR) {
    if (!s || !l || !r || !outL || !outR || ls < 1 || rs < 1 || frames < 0 || frames > 256) return 0;
    if (s->step == 1) {
        for (int i=0;i<frames;++i) { outL[i]=l[i*ls]; outR[i]=r[i*rs]; }
        return frames;
    }
    int n = 0;
    for (int i=0;i<frames;++i) {
        const auto newest = s->inputFrames++;
        s->index = (s->index + 1) & s->mask;
        const float a = l[i*ls], b = r[i*rs];
        s->l[s->index] = std::isfinite(a) ? a : 0.f;
        s->r[s->index] = std::isfinite(b) ? b : 0.f;
        for (;;) {
            const double position = double(s->outputFrames) * s->step;
            if (position >= double(newest + 1)) break;
            const double phase = std::max(0., position - double(newest)) * s->phases;
            const int p = std::min(s->phases - 1, int(phase));
            const float f = float(phase-p);
            const float *k = s->kernel + p * s->taps;
            float aout=0,bout=0;
            for(int t=0;t<s->taps;++t) {
                const float w = k[t] + (k[s->taps+t]-k[t])*f;
                const int j=(s->index-t)&s->mask;
                aout+=s->l[j]*w; bout+=s->r[j]*w;
            }
            outL[n]=aout;outR[n]=bout;++n;++s->outputFrames;
        }
    }
    return n;
}
