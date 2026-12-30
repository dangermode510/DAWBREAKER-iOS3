#include "../../DAWBREAKER.swiftpm/Native/BassTuner.h"
#include <cmath>
#include <vector>
#include <cstdio>
#include <cstdlib>
#include <random>
#include <algorithm>
static void check(bool b,const char* what) { if(!b){std::fprintf(stderr,"FAIL %s\n",what);std::exit(1);} }
static double cents(double a,double b) { return 1200*std::log2(a/b); }
struct Scan { int calls=0; double last=0; bool cancel=false; };
static int progress(DAWBassPitch p,double fraction,void* context) {
 auto& scan=*static_cast<Scan*>(context);
 check(fraction>scan.last&&fraction<=1,"scan progress");
 check(p.hz==0||std::isfinite(p.hz),"provisional pitch");
 ++scan.calls;scan.last=fraction;return !scan.cancel;
}
int main(){
 int cases=0;
 for(double sr:{44100.,48000.,96000.})
 for(double f:{27.5,32.7,41.2,55.,82.4,110.,220.,440.})
 for(double detune:{-32.,23.}){
   long n=long(sr*1.2); std::vector<float> l(n),r(n),a(n),b(n);
   double src=f*std::pow(2.,detune/1200);
   for(long i=0;i<n;++i){double t=i/sr,p=2*3.141592653589793*src*t;
     l[i]=float(.55*std::exp(-2*t)*(std::sin(p)+.24*std::sin(2*p)+.12*std::sin(3*p)));
     r[i]=-l[i]*.7f;}
   auto before=daw_bass_measure(l.data(),r.data(),n,sr);
   if(!(before.hz>0 && std::abs(cents(before.hz,src))<2.5))std::printf("sr %.0f f %.3f det %.1f measured %.8f err %.4f\n",sr,f,detune,before.hz,cents(before.hz,src));
   check(before.hz>0 && std::abs(cents(before.hz,src))<2.5,"source note/cents");
   for(double shift:{-510.,-23.,32.,440.}) {
     check(daw_bass_tune(l.data(),r.data(),n,sr,before.hz,shift,a.data(),b.data()),"render");
     auto after=daw_bass_measure(a.data(),b.data(),n,sr);
     check(after.hz>0&&std::abs(cents(after.hz,before.hz)-shift)<4,"render verified target");
     for(long i=0;i<n;++i) check(std::isfinite(a[i])&&std::abs(b[i]+a[i]*.7f)<1e-6,"same stereo phase relation");
     ++cases;
   }
 }
 std::vector<float> x(48000),y(48000),a(48000),b(48000);
 check(!daw_bass_measure(x.data(),y.data(),x.size(),48000).hz,"silence");
 std::mt19937 gen(22);std::uniform_real_distribution<float> rand(-1,1);
 for(auto &v:x)v=rand(gen);y=x;
 check(!daw_bass_measure(x.data(),y.data(),x.size(),48000).hz,"noise");
 check(daw_bass_tune(x.data(),y.data(),x.size(),48000,55,0,a.data(),b.data()),"identity");
 check(a==x&&b==y,"identity bits");
 check(!daw_bass_tune(x.data(),y.data(),x.size(),48000,0,5,a.data(),b.data()),"invalid pitch");
 // 808-like attack pitch drop into a sustained, distorted low fundamental.
 for(double sr:{44100.,48000.,96000.}) {
   long n=long(sr*1.6);std::vector<float> l(n),r(n),a(n),b(n);
   double f=39.3,phase=0;
   for(long i=0;i<n;++i){double t=i/sr;phase+=2*3.141592653589793*(f+95*std::exp(-t/.025))/sr;
     l[i]=float(.6*std::exp(-1.6*t)*std::tanh(2*std::sin(phase)));r[i]=-l[i];}
   Scan scan;
   auto p=daw_bass_measure_progress(l.data(),r.data(),n,sr,progress,&scan);
   check(scan.calls>2&&scan.last==1&&p.hz>0&&std::abs(cents(p.hz,f))<3,"attack bend and scan final");
   Scan cancel;cancel.cancel=true;
   check(!daw_bass_measure_progress(l.data(),r.data(),n,sr,progress,&cancel).hz&&cancel.calls==1,"scan cancel");
   check(daw_bass_tune(l.data(),r.data(),n,sr,p.hz,370,a.data(),b.data()),"808 render");
   auto q=daw_bass_measure(a.data(),b.data(),n,sr);
   check(q.hz>0&&std::abs(cents(q.hz,p.hz)-370)<5,"808 target");
 }
 // Two sustained segments a tritone apart must not yield a confident single note.
 for(long i=0;i<long(x.size());++i) x[i]=float(.4*std::sin(2*3.141592653589793*i*(i<24000?55.:77.782)/48000));
 y=x;
 check(!daw_bass_measure(x.data(),y.data(),x.size(),48000).hz,"ambiguous pitches");
 std::printf("%d rate, fundamental, detune and shift combinations passed; noise, silence, identity and stereo checked\n",cases);
}
