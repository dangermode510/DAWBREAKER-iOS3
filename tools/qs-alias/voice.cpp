// Full native Q-Sampler voice entry; no Swift host required. Original synthesis signals only.
#include "DAWNative.h"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <vector>

constexpr int N=4096, sourceN=32768;
constexpr double pi=3.141592653589793;
struct Result {std::vector<float> l,r;double pos,dir,grain;};
static Result render(double fs,double rate,double speed,bool tape,bool reverse,bool loop,bool grain,int chunk,int bin,bool crossfade=false){
 std::vector<float> x(sourceN),r(sourceN),win(1024);
 for(int i=0;i<sourceN;++i){x[i]=float(std::sin(2*pi*bin*i/N));r[i]=-x[i]*0.5f;}
 for(int i=0;i<1024;++i)win[i]=float(0.5+0.5*std::cos(2*pi*i/1024));
 DAWQSStretch s{};
 s.left=x.data();s.right=r.data();s.last=sourceN-1;s.dt=1/fs;s.ampEnv.sustain=1;s.filterEnv.sustain=1;
 s.gate=1;s.tape=tape;s.increment=rate;s.timeSpeed=speed;s.regionStart=0;s.regionEnd=sourceN;
 s.looping=loop;s.forwardLoop=loop;s.loopStart=512;s.loopEnd=sourceN-512;s.crossfade=crossfade?128:0;
 s.grainFrames=grain?256:0;s.grainWindow=win.data();s.grainWindowSize=win.size();
 s.volumeMod=1;s.level=1;s.gainLeft=1;s.gainRight=1;
 DAWQSVoiceState v{};v.amp.stage=v.fenv.stage=3;v.amp.level=v.fenv.level=1;
 v.dir=reverse?-1:1;v.pos=reverse?sourceN-1024:1024;
 Result z;z.l.resize(N);z.r.resize(N);
 for(int at=0;at<N;at+=chunk) {
   if(!daw_qs_voice_run(&s,&v,z.l.data(),z.r.data(),at,std::min(N,at+chunk)))break;
 }
 z.pos=v.pos;z.dir=v.dir;z.grain=v.grainPhase;return z;
}
double amp(const std::vector<float>& a,int bin){
 double s=0,c=0;
 for(int i=0;i<N;++i){double q=2*pi*i*bin/N;s+=a[i]*sin(q);c+=a[i]*cos(q);}
 return 2*std::hypot(s,c)/N;
}
int main(){
 unsigned checks=0,fails=0;
 auto check=[&](bool x){++checks;fails+=!x;};
 for(double fs:{44100.,48000.,96000.})for(bool rev:{false,true}){
   // Original Hermite at integer rate 2 selects every 2nd sample. Stopband input
   // at .4375 Fs then produces a full-scale alias at .125 Fs; corrected reader should suppress.
   const auto alias=render(fs,2,1,true,rev,false,false,256,1792);
   const double folded=20*std::log10(amp(alias.l,512)+1e-12);
   check(folded < -65);
   const auto unity=render(fs,1,1,true,rev,false,false,256,1792);
   for(int i=0;i<N;++i){
     const int pos=(rev?sourceN-1024:1024)+(rev?-i:i);
     check(unity.l[i]==float(std::sin(2*pi*1792*pos/N)));
   }
   for(bool grains:{false,true})for(bool loop:{false,true})for(bool xfade:{false,true}){
     const auto a=render(fs,1.5,1.3,!grains,rev,loop,grains,1,1792,xfade);
     for(int block:{7,16,31,256,513}){
       const auto b=render(fs,1.5,1.3,!grains,rev,loop,grains,block,1792,xfade);
       check(a.l==b.l && a.r==b.r && a.pos==b.pos && a.dir==b.dir && a.grain==b.grain);
     }
     check(std::all_of(a.l.begin(),a.l.end(),[](float x){return std::isfinite(x);}));
     check(std::equal(a.l.begin(),a.l.end(),a.r.begin(),[](float l,float r){return l*(-.5f)==r;}));
   }
   std::printf("%.0f Hz %s full voice octave-up alias %.2f dBFS\n",fs,rev?"reverse":"forward",folded);
 }
 std::printf("QS native voice: %u/%u passed\n",checks-fails,checks);
 return fails?1:0;
}
