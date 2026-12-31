// Exercise the actual C++ renderer, not a modeled parameter curve.
// Render the same sample-clock automation through aligned and irregular callbacks.
#include "DAWNative.h"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>

struct Fixture {
    DAWSuperSampler s{};
    float wetL[128]{}, wetR[128]{}, dryL[128]{}, dryR[128]{};
    Fixture(double fs, int mode) {
        s.hostRate = s.b.coreRate = fs;
        s.b.interp = 1; s.b.aaOn = s.b.reconOn = true; s.b.aaStrength = .8;
        s.b.rsOn = (mode & 1) != 0; s.b.bcOn = (mode & 2) != 0; s.b.drvOn = (mode & 4) != 0;
        s.b.comp = s.b.matchOn = (mode & 8) != 0;
        s.b.jitter = .2; s.b.dither = 2; s.b.shaping = .4;
        s.rsL.rng=123; s.rsR.rng=1234; s.bcL.rng=456; s.bcR.rng=4567; s.linkRng=678;
        s.quality=0; s.pendingQuality=-1; s.fade=s.fadeTarget=1;
        s.wetL={wetL,0,128}; s.wetR={wetR,0,128}; s.dryL={dryL,0,128}; s.dryR={dryR,0,128};
        float c = 1-std::exp(-1/(.008*fs));
        auto g=[&](float v){return DAWGlide1{v,v,c};};
        s.inGain=s.outGain=s.mixAmt=g(1); s.rsWet=g(s.b.rsOn); s.bcWet=g(s.b.bcOn); s.drvWet=g(s.b.drvOn);
        s.logRate=g(std::log2(16000.f)); s.bitsGlide=g(12); s.driveDB=g(4);
        s.dryLag=g(23); s.dcL.r=s.dcR.r=std::exp(-2*3.141592653589793*8/fs);
        s.lastStrength=-1; s.lastQuality=-1;
        s.drvInMS=s.drvOutMS=s.matchInMS=s.matchOutMS=1e-6;
        s.drvComp=s.matchGain=s.drvWant=s.matchWant=1;
        s.drvMSCoef=1-std::exp(-1/(.05*fs)); s.matchMSCoef=1-std::exp(-1/(.3*fs));
    }
};

static std::vector<float> render(double fs,int mode,const std::vector<int>& blocks) {
    Fixture f(fs,mode);
    constexpr int n=8192;
    std::vector<float> l(n),r(n);
    for(int i=0;i<n;++i) {
        l[i]=.22*std::sin(i*2*3.141592653589793*317/fs)+.13*std::sin(i*2*3.141592653589793*3159/fs);
        r[i]=.12*std::sin(i*2*3.141592653589793*521/fs);
    }
    int k=0;
    // Force identical automation event timestamps in both callback schedules, including an
    // event off the control clock. Keep all stages enabled/disabled consistently.
    for(int pos=0;pos<n;) {
        if(pos==2048) {
            f.s.logRate.target=std::log2(3000.f); f.s.bitsGlide.target=4; f.s.driveDB.target=23;
        } else if(pos==4037) {
            f.s.logRate.target=std::log2(12000.f); f.s.bitsGlide.target=9; f.s.driveDB.target=2;
        }
        int end=pos<2048?2048:pos<4037?4037:n;
        int count=std::min(blocks[k++%blocks.size()],end-pos);
        daw_ss_run(&f.s,l.data()+pos,r.data()+pos,count);
        pos+=count;
    }
    l.insert(l.end(),r.begin(),r.end());
    return l;
}
int main(){
    int failures=0, checks=0;
    for(double fs:{44100.,48000.,96000.,192000.}) for(int mode:{1,2,4,7,8,15}) {
        auto want=render(fs,mode,{256});
        for(const auto& schedule:std::vector<std::vector<int>>{{1},{17},{31},{64},{511},{13,137,3,32,9,127}}){
            auto got=render(fs,mode,schedule);
            float diff=0;
            for(size_t i=0;i<got.size();++i) diff=std::max(diff,std::abs(got[i]-want[i]));
            ++checks;
            // Bit equality in both channels; no numerical tolerance or relaxed threshold.
            if(std::memcmp(want.data(),got.data(),got.size()*sizeof(float))) {
                ++failures; std::printf("FAIL rate %.0f mode %d block %d peak difference %.7g\n",fs,mode,schedule[0],diff);
            }
        }
    }
    std::printf("SuperSampler sample-clock partition: %d/%d passed\n",checks-failures,checks);
    return failures?1:0;
}
