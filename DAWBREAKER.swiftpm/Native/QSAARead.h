// Q-Sampler ratio-sensitive pre-interpolation anti-aliasing. Immutable polyphase tables;
// no allocation, locks, dynamic table construction, I/O or per-sample trig on audio thread.
#pragma once
#include "QSAATable.h"
#include <cmath>
#include <cstring>

namespace daw::qsaa {

struct Stereo { float l, r; };
struct ReadPlan {
    int bank = 0;
    float blend = 0, inputMix = 0;
    explicit ReadPlan(double step) noexcept {
        step = std::fabs(step);
        if (!(step > 1)) return; // preserve every existing unity/down-pitch sample exactly.
        // Crossfade to the AA path in the first quarter tone to avoid stepping on pitch bends.
        inputMix = float((step-1.0)*48.0);
        if (inputMix > 1) inputMix = 1;
        constexpr int n=sizeof(ratios)/sizeof(ratios[0]);
        if (step >= ratios[n-1]) { bank=n-2; blend=1; return; }
        while (bank < n-2 && step > ratios[bank+1]) ++bank;
        blend=float((step-ratios[bank])/(ratios[bank+1]-ratios[bank]));
    }
    bool enabled() const noexcept { return inputMix > 0; }
    // Both channels share coefficients. Bounding at the read, not via post-filter state,
    // prevents any bleed from neighboring hot cues and keeps reverse and loops stateless.
    // boundary: 0 clamp (cue / ordinary playback), 1 wrap (forward loop),
    // 2 reflect (ping-pong). Boundary remapping only for taps near the marker.
    Stereo read(const float* l,const float* r,double pos,long lo,long hi,int boundary=0) const noexcept {
        if (pos < double(lo)) pos=double(lo);
        if (boundary!=1 && pos > double(hi)) pos=double(hi);
        if (boundary==1 && pos>=double(hi)+1) pos=double(lo);
        const long i=long(pos);
        const float p=float((pos-double(i))*phases);
        const int phase=int(p)<phases?int(p):phases-1;
        const float t=p-phase;
        const float *a=(*coeff[bank])[phase].data(), *b=(*coeff[bank])[phase+1].data();
        const float *c=(*coeff[bank+1])[phase].data(), *d=(*coeff[bank+1])[phase+1].data();
        float yl=0,yr=0;
        const long start=i-15;
        if (start>=lo && start+taps-1<=hi) {
#if defined(__clang__) || defined(__GNUC__)
            // Explicit four-lane dot products avoid 32 serial accumulations on every
            // pitched-up voice. memcpy handles arbitrary sample alignment safely.
            using Quad = float __attribute__((vector_size(16)));
            Quad sl{},sr{};
            for(int k=0;k<taps;k+=4) {
                Quad av,bv,cv,dv,lv,rv;
                std::memcpy(&av,a+k,sizeof(Quad)); std::memcpy(&bv,b+k,sizeof(Quad));
                std::memcpy(&cv,c+k,sizeof(Quad)); std::memcpy(&dv,d+k,sizeof(Quad));
                std::memcpy(&lv,l+start+k,sizeof(Quad)); std::memcpy(&rv,r+start+k,sizeof(Quad));
                const Quad v=av+(bv-av)*t,w=cv+(dv-cv)*t,h=v+(w-v)*blend;
                sl+=h*lv;sr+=h*rv;
            }
            yl=(sl[0]+sl[1])+(sl[2]+sl[3]);
            yr=(sr[0]+sr[1])+(sr[2]+sr[3]);
#else
            for(int k=0;k<taps;++k) {
                const float v=a[k]+(b[k]-a[k])*t, w=c[k]+(d[k]-c[k])*t;
                const float h=v+(w-v)*blend;
                yl+=h*l[start+k];yr+=h*r[start+k];
            }
#endif
        } else {
            for(int k=0;k<taps;++k){
                long at=start+k;
                if(at<lo || at>hi) {
                    if(boundary==1 && hi>lo) {
                        const long len=hi-lo+1;
                        long relative=(at-lo)%len;if(relative<0)relative+=len;at=lo+relative;
                    } else if(boundary==2 && hi>lo) {
                        const long span=hi-lo, period=2*span;
                        long relative=(at-lo)%period;if(relative<0)relative+=period;
                        at=lo+(relative>span?period-relative:relative);
                    } else {
                        if(at<lo)at=lo;
                        if(at>hi)at=hi;
                    }
                }
                const float v=a[k]+(b[k]-a[k])*t,w=c[k]+(d[k]-c[k])*t;
                const float h=v+(w-v)*blend;
                yl+=h*l[at];yr+=h*r[at];
            }
        }
        return {yl,yr};
    }
};
}
