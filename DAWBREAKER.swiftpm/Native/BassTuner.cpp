// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
#include "BassTuner.h"
#include <algorithm>
#include <cmath>

namespace {
constexpr long maxFrames = 8'388'608;
constexpr double pi = 3.14159265358979323846;
bool valid(long n, double rate) {
    return n > 1 && n <= maxFrames && std::isfinite(rate) && rate >= 8000 && rate <= 384000;
}
double midi(double hz) { return 69 + 12 * std::log2(hz / 440); }
double hz(double note) { return 440 * std::pow(2., (note - 69) / 12); }
struct Vote { double note, quality; };

// Cumulative mean-normalized difference, with DC removed and a refined minimum.
// Downsampling keeps the 20–1200 Hz search cheap even at 192 kHz.
Vote windowPitch(const double* x, long length, double rate, double floor) {
    const long w = length / 2, lo = std::max(2L, long(rate / 1200)),
        hi = std::min(w - 2, long(rate / 20));
    if (hi <= lo + 2) return {};
    double mean = 0, energy = 0;
    for (long i = 0; i < length; ++i) mean += x[i];
    mean /= length;
    for (long i = 0; i < length; ++i) { double d = x[i]-mean; energy += d*d; }
    if (energy / length < floor) return {};
    double cm[1200]{};
    cm[0]=1;
    double sum = 0;
    for (long k = 1; k <= hi+1; ++k) {
        double d = 0;
        for (long j = 0; j < w; ++j) {
            double a = x[j] - x[j+k]; d += a*a;
        }
        sum += d;
        cm[k] = sum > 1e-20 ? k*d/sum : 1;
    }
    long k = lo;
    for (; k <= hi; ++k) {
        if (cm[k] < 0.18) {
            while (k < hi && cm[k+1] < cm[k]) ++k;
            break;
        }
    }
    if (k > hi || cm[k] >= 0.18) return {};
    double period = k;
    double den = cm[k-1]-2*cm[k]+cm[k+1];
    if (std::abs(den)>1e-12) period += std::clamp(0.5*(cm[k-1]-cm[k+1])/den,-0.5,0.5);
    double f = rate/period;
    if (f < 19.9 || f > 1200 || !std::isfinite(f)) return {};
    // Less than three periods is insufficient evidence even for a clean short one-shot.
    if (length/period < 3) return {};
    return {midi(f),1-cm[k]};
}

float at(const float* x, long n, double p) {
    if (p < 0 || p > n-1) return 0;
    long i = long(p);
    double f = p-i;
    return float(x[i]*(1-f) + x[std::min(n-1,i+1)]*f);
}
}

DAWBassPitch daw_bass_measure_progress(const float* left,const float* right,long n,double rate, DAWBassProgress progress, void* context) {
    if (!left || !right || !valid(n,rate)) return {};
    // Do not sum phase-inverted stereo to silence. Select the stronger channel.
    double l=0,r=0,peakL=0,peakR=0;
    for(long i=0;i<n;++i) {
        if (!std::isfinite(left[i]) || !std::isfinite(right[i])) return {};
        l+=double(left[i])*left[i]; r+=double(right[i])*right[i];
        peakL=std::max(peakL,std::abs(double(left[i])));
        peakR=std::max(peakR,std::abs(double(right[i])));
    }
    const float* source = l>=r ? left:right;
    const double peak = l>=r ? peakL:peakR;
    if(peak<1e-5) return {};
    const long dec=std::max(1L,long(rate/11025));
    const double sr=rate/dec;
    // sr is below 22050, so a 240 ms window fits this fixed work array.
    const long frames=n/dec;
    const long len=std::min(frames,long(sr*0.24));
    if(len < long(sr*0.045) || len>5300) return {};
    double x[5300];
    long hop=std::max(long(sr*0.06),1L);
    const long windows=1+(frames-len+hop-1)/hop;
    const long count=std::min(240L,windows);
    Vote votes[240]; long nv=0;
    for(long k=0;k<count;++k) {
        long pos=count==1?0:long(std::llround(double(k)*(frames-len)/(count-1)));
        for(long i=0;i<len;++i) {
            double v=0; for(long j=0;j<dec;++j) v+=source[(pos+i)*dec+j];
            x[i]=v/dec;
        }
        auto v=windowPitch(x,len,sr,std::max(1e-10,peak*peak*1e-5));
        if(v.quality>0) votes[nv++]=v;
        if(progress && !progress({v.quality>0?hz(v.note):0,v.quality},
                                 double(k+1)/count,context)) return {};
    }
    if(nv==0 || (count>=4 && nv<2)) return {};
    // Stable sustain wins rather than the attack bend. Cluster absolute pitches, not
    // rounded note labels (a note near the 50-cent boundary straddles two labels).
    double bestWeight=0, total=0; long best=0;
    for(long i=0;i<nv;++i) total+=votes[i].quality;
    for(long i=0;i<nv;++i) {
        double weight=0;
        for(long j=0;j<nv;++j) if(std::abs(votes[j].note-votes[i].note)<=0.32) weight+=votes[j].quality;
        if(weight>bestWeight) { bestWeight=weight; best=i; }
    }
    double share=bestWeight/total;
    if(share<0.60 || double(nv)/count<0.12) return {};
    Vote cluster[240]; long nc=0;
    for(long j=0;j<nv;++j) if(std::abs(votes[j].note-votes[best].note)<=0.32) cluster[nc++]=votes[j];
    if(!nc) return {};
    std::sort(cluster,cluster+nc,[](Vote a,Vote b){return a.note<b.note;});
    double running=0, note=cluster[nc-1].note;
    for(long j=0;j<nc;++j) { running+=cluster[j].quality; if(running>=bestWeight/2) {note=cluster[j].note;break;} }
    return {hz(note),std::clamp(share*bestWeight/nc,0.,1.)};
}

DAWBassPitch daw_bass_measure(const float* left,const float* right,long n,double rate) {
    return daw_bass_measure_progress(left,right,n,rate,nullptr,nullptr);
}

int daw_bass_tune(const float* l,const float* r,long n,double rate,double f,double cents,float* ol,float* or_) {
    if(!l||!r||!ol||!or_||!valid(n,rate)||!std::isfinite(f)||f<19.9||f>1200||
       !std::isfinite(cents)||std::abs(cents)>650) return 0;
    if(std::abs(cents)<0.01) {
        std::copy_n(l,n,ol); std::copy_n(r,n,or_); return 1;
    }
    const double ratio=std::pow(2.,cents/1200), period=rate/f, step=period/ratio;
    // Two adjacent pitch-synchronous Hann grains cover every sample. Source centers
    // follow the original envelope at the same time, snapping to the measured period;
    // interpolation within each grain shifts the waveform rather than its duration.
    // Stereo shares identical indices and weights. The initial/final source range is
    // zero padded, never wrapped into an unrelated part of the sound.
    for(long i=0;i<n;++i) {
        const double phase=i/step, index=std::floor(phase), t=phase-index;
        const double a=index*step, b=(index+1)*step;
        const double srcA=std::round(a/period)*period+(i-a)*ratio;
        const double srcB=std::round(b/period)*period+(i-b)*ratio;
        const double wb=0.5-0.5*std::cos(pi*t), wa=1-wb;
        ol[i]=float(wa*at(l,n,srcA)+wb*at(l,n,srcB));
        or_[i]=float(wa*at(r,n,srcA)+wb*at(r,n,srcB));
    }
    return 1;
}
