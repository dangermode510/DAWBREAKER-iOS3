// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
#include "DAWNative.h"
#include <array>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstdint>

static void require(bool condition, const char *message) {
    if (!condition) { std::fprintf(stderr, "FAIL: %s\n", message); std::exit(1); }
}
static DAWGlide fixed(float value) { return {value, value, 0.0f, true}; }
static bool close(float x, float y) { return std::fabs(x-y) < 1e-6f; }

int main() {
    // Uneven render block sizes exercise the same C++ code as the iPad; no mock DSP.
    for (long n : {1L, 17L, 64L, 127L, 256L, 257L}) {
        std::array<float, 257> left{}, right{}, ramp{}, sendL{}, sendR{}, dryL{}, dryR{};
        for (long i=0; i<n; ++i) {
            left[i] = dryL[i] = float(i%9-4)/16.0f;
            right[i] = dryR[i] = float(i%7-3)/16.0f;
        }
        DAWGlide trim=fixed(2.0f), fader=fixed(0.25f), audible=fixed(1), pan=fixed(0), width=fixed(1);
        DAWStripMeter meter{};
        daw_strip_trim(left.data(), right.data(), n, &trim);
        daw_strip_fader_pan(left.data(), right.data(), n, DAW_PAN_NONE, &fader, &audible, &pan, &width, ramp.data(), &meter);
        DAWGlide send=fixed(0.5f);
        daw_send_add(left.data(), right.data(), sendL.data(), sendR.data(), n, &send, 1.0f, nullptr, 1.0f);
        for(long i=0; i<n; ++i) {
            require(close(left[i], dryL[i]*0.5f), "left trim/fader");
            require(close(right[i], dryR[i]*0.5f), "right trim/fader");
            require(close(ramp[i], .25f), "fader gain");
            require(close(sendL[i], dryL[i]*.25f), "left send");
            require(close(sendR[i], dryR[i]*.25f), "right send");
        }
        require(meter.sampleCount==2*n, "measured sample count");
        require(std::isfinite(meter.sumSquares), "finite telemetry");
        auto muted=fixed(0);
        DAWStripMeter silent{};
        daw_strip_fader_pan(left.data(), right.data(), n, DAW_PAN_NONE, &fader, &muted, &pan, &width, nullptr, &silent);
        for(long i=0;i<n;++i) require(left[i]==0 && right[i]==0, "mute silence");
    }
    std::printf("DAWBREAKER desktop core smoke passed (6 block sizes; long=%zu bytes; pointer=%zu bytes)\n",sizeof(long),sizeof(void*));
}
