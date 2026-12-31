// Real HALO kernel, synthetic input only. No replacement detector or reverb model.
#include "DAWNative.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <iomanip>
#include <iostream>
#include <limits>
#include <vector>
#ifdef CHECK_LEGACY
extern "C" void legacy_daw_halo_run(DAWHalo *, float *, float *, long);
#endif

namespace {
int checks = 0;
void require(bool yes, const char *name) {
    ++checks;
    if (!yes) { std::cerr << "FAIL " << name << '\n'; std::exit(1); }
}
constexpr int frames = 48'000;
struct Fixture {
    std::array<std::vector<float>, 8> delayData;
    std::array<std::vector<float>, 4> diffData;
    std::vector<float> preData;
    std::array<DAWDelay, 8> delays{};
    std::array<DAWDelay, 4> diffusers{};
    std::array<float, 8> length{}, aim{}, gLow{}, gMid{}, gHigh{}, state{};
    std::array<float, 4> diffLength{}, diffAim{};
    std::array<daw_onepole, 8> lp{}, hp{};
    DAWHalo h{};
    Fixture(float rate, float duckDB, float mix) : preData(static_cast<size_t>(rate * 0.25f), 0) {
        for (size_t i = 0; i < delays.size(); ++i) {
            delayData[i].resize(static_cast<size_t>(rate * 0.2f));
            delays[i] = { delayData[i].data(), 0, static_cast<long>(delayData[i].size()) };
            length[i] = aim[i] = rate * (0.018f + static_cast<float>(i) * 0.0043f);
            gLow[i] = 0.72f; gMid[i] = 0.65f; gHigh[i] = 0.58f;
            lp[i].a = 0.95f; hp[i].a = 0.6f;
        }
        for (size_t i = 0; i < diffusers.size(); ++i) {
            diffData[i].resize(static_cast<size_t>(rate * 0.05f));
            diffusers[i] = { diffData[i].data(), 0, static_cast<long>(diffData[i].size()) };
            diffLength[i] = diffAim[i] = rate * (0.002f + static_cast<float>(i) * 0.002f);
        }
        h.lines = delays.data(); h.diffusers = diffusers.data();
        h.pre = { preData.data(), 0, static_cast<long>(preData.size()) };
        h.lineLen = length.data(); h.lineAim = aim.data(); h.diffLen = diffLength.data(); h.diffAim = diffAim.data();
        h.gLow = gLow.data(); h.gMid = gMid.data(); h.gHigh = gHigh.data(); h.state = state.data();
        h.lp = lp.data(); h.hp = hp.data();
        h.outLow.l.b0 = h.outLow.r.b0 = h.outHigh.l.b0 = h.outHigh.r.b0 = 1;
        h.early.value = h.early.target = 0.7f;
        h.width.value = h.width.target = 1;
        h.mix.value = h.mix.target = mix;
        h.preNow = h.preNext = h.preAim = rate * 0.01f; h.preFade = 1;
        h.fadeStep = 1.0f / (rate * 0.005f); h.diffGain = 0.35f;
        h.attackCoef = 0.95f; h.depth = rate * 0.0001f; h.lfoStep = 0.6f / rate;
        h.sampleRate = rate;
        h.duckDepth = 1.0f - std::pow(10.0f, -duckDB / 20.0f);
        h.duckThreshold = std::pow(10.0f, -36.0f / 20.0f);
        h.duckAttack = std::exp(-1.0f / (rate * 0.005f));
        h.duckRelease = std::exp(-1.0f / (rate * 0.1f));
    }
};
struct Result { std::vector<float> l, r; float envelope; };
enum class Key { internal, silence, loud, leftOnly, rightOnly, program, shortKey, explicitZeroTail, invalid, disconnect };
std::vector<float> program(float rate) {
    std::vector<float> src(frames);
    for (int i = 0; i < frames; ++i)
        src[i] = i < frames/2 ? 0.35f * std::sin(2.0f * 3.14159265f * 310.0f * i / rate) : 0;
    return src;
}
Result render(float rate, float duckDB, float mix, Key kind, int blockSize, bool old = false) {
    Fixture fixture(rate, duckDB, mix);
    Result out{ program(rate), program(rate), 0 };
    std::vector<float> kl(frames), kr(frames);
    for (int i = 0; i < frames; ++i) {
        if (kind == Key::program) kl[i] = kr[i] = out.l[i];
        else if (kind != Key::silence && kind != Key::invalid) { kl[i] = 0.8f; kr[i] = -0.8f; }
        if (kind == Key::explicitZeroTail && i >= frames/2) kl[i] = kr[i] = 0;
        if (kind == Key::invalid) { kl[i] = std::numeric_limits<float>::quiet_NaN(); kr[i] = std::numeric_limits<float>::infinity(); }
    }
    for (int off = 0; off < frames; off += blockSize) {
        const int n = std::min(blockSize, frames - off);
        const bool internal = kind == Key::internal || (kind == Key::disconnect && off >= frames/2);
        if (internal) {
#ifdef CHECK_LEGACY
            if (old) { legacy_daw_halo_run(&fixture.h, out.l.data()+off, out.r.data()+off, n); continue; }
#endif
            daw_halo_run(&fixture.h, out.l.data()+off, out.r.data()+off, n);
        } else {
            const int valid = kind == Key::shortKey ? std::clamp(frames/2 - off, 0, n) : n;
            daw_halo_run_keyed(&fixture.h, out.l.data()+off, out.r.data()+off, n,
                               kind == Key::rightOnly ? nullptr : kl.data()+off,
                               kind == Key::leftOnly ? nullptr : kr.data()+off, valid);
        }
    }
    out.envelope = fixture.h.duckEnvelope;
    return out;
}
bool bits(const std::vector<float> &a, const std::vector<float> &b) {
    return a.size() == b.size() && std::memcmp(a.data(), b.data(), a.size() * sizeof(float)) == 0;
}
bool same(const Result &a, const Result &b) {
    return bits(a.l,b.l) && bits(a.r,b.r) && a.envelope == b.envelope;
}
double rms(const std::vector<float> &a, int from, int to) {
    double energy = 0; for (int i = from; i < to; ++i) energy += double(a[i]) * a[i];
    return std::sqrt(energy / (to-from));
}
} // namespace
int main() {
    for (float rate : { 44100.0f, 48000.0f, 96000.0f }) {
        auto internal = render(rate, 24, 1, Key::internal, 256);
        auto programKey = render(rate, 24, 1, Key::program, 256);
        require(same(internal,programKey), "external program key equivalent to legacy self detector");
#ifdef CHECK_LEGACY
        auto legacy = render(rate, 24, 1, Key::internal, 256, true);
        require(same(internal,legacy), "unconnected kernel bit-identical to pre-change");
#endif
        auto loud = render(rate, 24, 1, Key::loud, 256);
        auto quiet = render(rate, 24, 1, Key::silence, 256);
        auto neutral = render(rate, 0, 1, Key::internal, 256);
        require(bits(quiet.l,neutral.l) && bits(quiet.r,neutral.r), "connected silence disables self duck");
        auto invalid = render(rate, 24, 1, Key::invalid, 256);
        require(same(invalid,quiet), "nonfinite external key becomes silence");
        double ratio = rms(loud.l, 12'000, 24'000) / rms(quiet.l, 12'000, 24'000);
        require(ratio > 0 && ratio < 0.08, "external anti-phase key ducks actual wet signal by approximately 24 dB");
        require(same(loud,render(rate,24,1,Key::leftOnly,256)) &&
                same(loud,render(rate,24,1,Key::rightOnly,256)), "one-channel key remains valid");
        auto dry = render(rate,24,0,Key::loud,256);
        require(bits(dry.l,program(rate)) && bits(dry.r,program(rate)), "0% mix stays exact dry under loud key");
        auto tail = render(rate,24,1,Key::shortKey,256);
        require(same(tail,render(rate,24,1,Key::explicitZeroTail,256)), "short external key pads silence, never falls back to dry");
        for(int b : {1,31,64,511,1024}) require(same(loud,render(rate,24,1,Key::loud,b)), "keyed HALO partition bit parity");
        std::cout << int(rate) << " Hz wet keyed/unkeyed RMS: " << std::setprecision(5) << ratio << '\n';
    }
    std::cout << checks << " native HALO checks passed\n";
}
