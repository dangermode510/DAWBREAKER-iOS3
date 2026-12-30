#include "LiveInputRate.h"
#include <array>
#include <vector>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <algorithm>
#include <cassert>
static constexpr double pi=3.14159265358979323846;
int main() {
    int cases=0;
    for (double in : {8000.,16000.,24000.,32000.,44100.,48000.,96000.,192000.}) for(double out : {44100.,48000.,88200.,96000.}) {
        auto *s=daw_live_input_create(in,out); assert(s);
        std::vector<float> l(std::size_t(in),0),r(l.size(),0),a,b;
        for(size_t i=0;i<l.size();++i) { l[i]=float(.4*std::sin(2*pi*440*i/in)); r[i]=-.5f*l[i]; }
        std::array<float,3073> x{},y{};
        size_t i=0; while(i<l.size()) {
            const int n=int(std::min(size_t(31+(i*17)%226),l.size()-i));
            int m=daw_live_input_process(s,l.data()+i,r.data()+i,1,1,n,x.data(),y.data()); assert(m>=0&&m<=3073);
            a.insert(a.end(),x.begin(),x.begin()+m); b.insert(b.end(),y.begin(),y.begin()+m); i+=n;
        }
        assert(std::abs(double(a.size())-out)<=1);
        int crossings=0; double rms=0; int count=0; size_t skip=size_t(out*.1);
        for(i=skip;i<a.size();++i) { assert(std::isfinite(a[i])&&std::abs(b[i]+.5f*a[i])<1e-6); if(a[i-1]<=0&&a[i]>0)++crossings; rms+=a[i]*a[i]; ++count; }
        const double hz=crossings*out/count;
        assert(std::abs(hz-440)<2); assert(std::abs(std::sqrt(rms/count)-.4/std::sqrt(2.))<.005);
        if(in==out) assert(a==l&&b==r);
        daw_live_input_destroy(s); ++cases;
    }
    // One continuous source, different callback partitions and interleaved USB stereo data.
    {
        std::vector<float> stereo(44100 * 2), separateL, separateR;
        for (int i=0;i<44100;++i) { stereo[2*i]=float(std::sin(2*pi*1731*i/44100)); stereo[2*i+1]=float(.25*std::cos(2*pi*731*i/44100)); }
        auto run = [&](int chunk) {
            auto *s=daw_live_input_create(44100,48000);
            std::vector<float> v; std::array<float,3073> l{},r{};
            for(int i=0;i<44100;) { int n=std::min(chunk,44100-i),m=daw_live_input_process(s,stereo.data()+2*i,stereo.data()+2*i+1,2,2,n,l.data(),r.data());
                for(int j=0;j<m;++j) {v.push_back(l[j]);v.push_back(r[j]);} i+=n; }
            daw_live_input_destroy(s); return v;
        };
        const auto a=run(256), b=run(37), c=run(1);
        assert(a==b&&a==c&&a.size()==96000);
        ++cases;
    }
    // 96 -> 48 kHz: a 34 kHz tone would alias to 14 kHz without a proper anti-alias filter.
    {
        auto *s=daw_live_input_create(96000,48000); std::array<float,256> in{}; std::array<float,3073> l{},r{};
        double sum=0; int k=0;
        for(int i=0;i<96000;i+=256) { int n=std::min(256,96000-i); for(int j=0;j<n;++j)in[j]=float(std::sin(2*pi*34000*(i+j)/96000));
            int m=daw_live_input_process(s,in.data(),in.data(),1,1,n,l.data(),r.data());
            if(i>1024)for(int j=0;j<m;++j){sum+=l[j]*l[j];++k;} }
        assert(std::sqrt(sum/k)<.002); daw_live_input_destroy(s); ++cases;
    }
    // Disconnect while recording: each new sink keeps the same 48 kHz file timebase.
    {
        int count=0;
        for (int rate : {48000, 16000, 44100, 8000, 48000}) {
            auto *s=daw_live_input_create(rate,48000); std::array<float,256> in{}; std::array<float,3073> l{},r{};
            for(int i=0;i<rate;) {int n=std::min(173,rate-i);for(int j=0;j<n;++j)in[j]=float(.2*std::sin(2*pi*1000*(i+j)/rate)); count+=daw_live_input_process(s,in.data(),in.data(),1,1,n,l.data(),r.data()); i+=n;}
            daw_live_input_destroy(s);
        }
        assert(count==240000); ++cases;
    }
    assert(!daw_live_input_create(0,48000)); assert(!daw_live_input_create(48000,0));
    printf("live input SRC: %d cases: rates, pitch, stereo, anti-alias, partition invariance and route transitions passed\n",cases);
}
