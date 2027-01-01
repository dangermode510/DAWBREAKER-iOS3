// Exercising the real Q-Sampler voice entry point with held notes and arbitrary
// callback partitions. Input values are generated, not sampled from media.
#include "DAWNative.h"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdint>
#include <utility>
#include <vector>

namespace {
unsigned checks = 0, failures = 0;
void require(bool passed, const char *what, double rate, double increment, long start, long end,
             bool forward, bool reverse) {
    ++checks;
    if (passed) return;
    if (failures++ < 14) {
        std::fprintf(stderr, "FAIL %s rate=%.0f pitch=%.5f loop=[%ld,%ld) forward=%d reverse=%d\n",
                     what, rate, increment, start, end, forward, reverse);
    }
}

struct Output {
    std::vector<float> l, r;
    std::vector<double> positions, directions;
    bool held = true;
};

Output render(double sampleRate, double increment, long start, long end, bool forward,
              bool reverse, const std::vector<int>& chunks, bool repeat=true,
              long regionStart=0, long regionEnd=128) {
    constexpr int total = 1024;
    float sourceL[128], sourceR[128];
    // Every frame is a distinct stereo value. For an integer play position, the
    // native Hermite reader returns exactly that frame with all gains at unity.
    for (int i=0; i<128; ++i) {
        sourceL[i] = float(i+1) / 256.0f;
        sourceR[i] = -float(i+1) / 512.0f;
    }
    DAWQSStretch s{};
    s.left=sourceL; s.right=sourceR; s.last=127;
    s.dt=1/sampleRate; s.ampEnv.sustain=1; s.filterEnv.sustain=1;
    s.gate=1; s.tape=1; s.increment=increment; s.timeSpeed=1;
    s.regionStart=regionStart; s.regionEnd=regionEnd;
    s.looping=repeat; s.forwardLoop=forward; s.reverse=reverse;
    s.loopStart=start; s.loopEnd=end;
    s.volumeMod=1; s.level=1; s.gainLeft=1; s.gainRight=1;
    DAWQSVoiceState v{};
    v.amp.stage=v.fenv.stage=3; v.amp.level=v.fenv.level=1;
    v.dir=reverse ? -1 : 1;
    v.pos=repeat ? (reverse ? double(std::min(end,regionEnd)-1) : double(std::max(start,regionStart)))
                 : (reverse ? double(regionEnd-1) : double(regionStart));
    Output o;
    o.l.resize(total); o.r.resize(total);
    int at=0, ci=0;
    while (at<total && o.held) {
        const int n=std::min(chunks[ci++ % chunks.size()],total-at);
        o.held=daw_qs_voice_run(&s,&v,o.l.data(),o.r.data(),at,at+n)!=0;
        at+=n;
        o.positions.push_back(v.pos);
        o.directions.push_back(v.dir);
    }
    return o;
}

void checkLoop(double rate,double increment,long start,long end,bool forward,bool reverse) {
    // Single-frame calls expose every state transition; other partitionings must render
    // exactly the same stereo output and final state with held controls.
    const auto reference=render(rate,increment,start,end,forward,reverse,{1});
    const auto req=[&](bool ok,const char *what) { require(ok,what,rate,increment,start,end,forward,reverse); };
    req(reference.held,"note remains held across loop");
    const bool bounded = reference.held && std::all_of(reference.positions.begin(),reference.positions.end(),[&](double p) {
        // Interior ping-pong keeps its established turn at the upper marker; a full
        // region's exclusive end has no frame and must not be read on the next call.
        return p>=start && ((forward || end==128) ? p<end : p<=end);
    });
    req(bounded,"every next position stays inside loop");
    // A band-limited periodic ramp can ring briefly below zero at a discontinuous seam.
    // Require nonzero finite output and keep the held-state checks, not a polarity restriction.
    req(std::all_of(reference.l.begin(),reference.l.end(),[](float x){return std::isfinite(x) && x!=0;}),"no stolen/silent held samples");
    req(std::equal(reference.l.begin(),reference.l.end(),reference.r.begin(),[](float l,float r){return l*-0.5f==r;}),"stereo relation preserved");
    if (forward && increment==std::floor(increment)) {
        // A separate integer modulo oracle proves source sample order even when pitch
        // skips dozens of loops at once.
        const long len=end-start;
        long p=reverse?end-1:start;
        bool ordered=true;
        for (size_t i=0;i<reference.l.size();++i) {
            // At unity, Hermite still returns the exact source value; faster rates
            // deliberately filter before reading, so validate the independent source
            // position oracle directly rather than require the old aliased sample.
            if (increment<=1 && reference.l[i] != float(p+1)/256.0f) ordered=false;
            const long travel=(p-start)+(reverse?-1:1)*long(increment);
            p=start+((travel%len)+len)%len;
            if (reference.positions[i]!=p) ordered=false;
        }
        req(ordered,"exact modular source sample order");
    }
    if (!forward && end<128 && increment==std::floor(increment)) {
        // Independent iterative triangle oracle for interior integer ping-pong loops.
        long p=reverse?end-1:start, d=reverse?-1:1;
        bool ordered=true;
        for (size_t i=0;i<reference.l.size();++i) {
            if (increment<=1 && reference.l[i]!=float(p+1)/256.0f) ordered=false;
            p+=d*long(increment);
            while (p<start || p>end) {
                if (p>end) {p=2*end-p;d=-1;}
                else if (p<start) {p=2*start-p;d=1;}
            }
            // Endpoint travel on the next sample must head inward. At the lower
            // marker an outward direction would produce the same reflected position.
            if (p==end) d=-1;
            if (p==start) d=1;
            if (reference.positions[i]!=p) ordered=false;
        }
        req(ordered,"exact reflected source sample order");
    }
    for (const auto& chunks:std::vector<std::vector<int>>{{7},{16},{31},{256},{511},{13,1,4,129,32,7}}) {
        const auto part=render(rate,increment,start,end,forward,reverse,chunks);
        req(part.held && part.l==reference.l && part.r==reference.r &&
            part.positions.back()==reference.positions.back() &&
            part.directions.back()==reference.directions.back(),"exact buffer partition invariance");
    }
}
} // namespace

int main() {
    for (double rate:{44100.,48000.,96000.,192000.})
        for (double increment:{0.25,0.5,1.,2.,3.,4.,7.,8.,17.,128.,257.5})
            for (const auto& bounds:std::vector<std::pair<long,long>>{{0,128},{0,2},{19,21},{9,29},{126,128}})
                for (bool forward:{false,true}) for (bool reverse:{false,true})
                    checkLoop(rate,increment,bounds.first,bounds.second,forward,reverse);

    // Non-loop note stopping behavior is intentionally untouched.
    for (const auto& chunks:std::vector<std::vector<int>>{{1},{16},{256},{13,1,7}}) {
        for (bool reverse:{false,true}) {
            const auto stopped=render(48000,1,0,128,true,reverse,chunks,false);
            require(!stopped.held && stopped.l[0]>0 && stopped.l.back()==0,
                    "non-loop completes",48000,1,0,128,true,reverse);
        }
    }
    // A live marker move cannot take an already-owned region outside its bounds.
    for (bool reverse:{false,true}) {
        const auto trimmed=render(48000,13,0,128,true,reverse,{1},true,20,30);
        require(trimmed.held && std::all_of(trimmed.positions.begin(),trimmed.positions.end(),
                    [](double p){return 20<=p&&p<30;}),"loop clamped to owned region",
                    48000,13,0,128,true,reverse);
    }
    std::printf("Q-SAMPLER loop bounds: %u/%u checks passed (%u failures)\n",checks-failures,checks,failures);
    return failures?1:0;
}
