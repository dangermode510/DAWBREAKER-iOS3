#include "QSAARead.h"
#include <vector>
#include <cmath>
#include <cstdio>
#include <chrono>
#include <cstdlib>
#include <algorithm>
static constexpr int N=4096;
static double amp(const std::vector<float>& x,int bin){
 double a=0,b=0;
 for(int i=0;i<N;++i){const double q=2*daw::qsaa::pi*bin*i/N;a+=x[i]*std::sin(q);b+=x[i]*std::cos(q);}
 return 2*std::hypot(a,b)/N;
}
static int fold(int k){k%=N;return std::min(k,N-k);}
static double db(double x){return 20*std::log10(x+1e-12);}
int main(){
 int checks=0,fails=0;
 auto check=[&](bool v){++checks;fails+=!v;};
 for(double fs:{44100.,48000.,96000.})for(double step:{1.25,1.5,2.,3.,4.}){
   // Coherent test tones at source 0.4375*Fs and a retained low tone (output ~0.125 Fs).
   const int k=int(0.4375*N), low=int(N/16);
   const int n=int(N*step)+128;
   std::vector<float> x(n), r(n), y(N), base(N);
   daw::qsaa::ReadPlan plan(step);
   for(int i=0;i<n;++i){x[i]=float(std::sin(2*daw::qsaa::pi*k*i/N));r[i]=-x[i];}
   for(int i=0;i<N;++i){
     double pos=32+i*step;
     auto a=plan.read(x.data(),r.data(),pos,0,n-1);
     y[i]=a.l;check(std::abs(a.l+a.r)<1e-7);
     // Existing cubic read exact at integer pitch, equivalent analytic source for high tone for fractional positions.
     base[i]=float(std::sin(2*daw::qsaa::pi*k*pos/N));
   }
   const int bin=fold(int(k*step));double suppress=db(amp(base,bin))-db(amp(y,bin));
   std::printf("%.0f Hz, %.2fx rate alias %.0f Hz: %.2f dB suppression\n",fs,step,fs*bin/N,suppress);
   check(suppress>24);
   for(int i=0;i<n;++i)x[i]=float(std::sin(2*daw::qsaa::pi*low*i/N)); 
   for(int i=0;i<N;++i)y[i]=plan.read(x.data(),x.data(),32+i*step,0,n-1).l;
   const double pass=db(amp(y,fold(int(low*step))));
   check(std::abs(pass)<0.30);
 }
 // Bounds: read confined to cue's own constant-valued samples even at seam, no neighbor leakage.
 std::vector<float> x(1000,1000),r(1000,-1000);
 for(int i=300;i<=330;++i){x[i]=.3f;r[i]=-.6f;}
 for(double step:{1.,1.0001,1.25,2.,4.,8.,32.}){
  daw::qsaa::ReadPlan plan(step);
  if(step==1){check(!plan.enabled());continue;}
  for(double pos:{280.,299.25,300.,300.2,316.8,329.99,330.,340.}){
   auto a=plan.read(x.data(),r.data(),pos,300,330);
   check(std::abs(a.l-.3f)<3e-7 && std::abs(a.r+.6f)<5e-7);
  }
 }
 check(!daw::qsaa::ReadPlan(0.75).enabled());check(!daw::qsaa::ReadPlan(-1).enabled());
 // Cost upper bound estimate of exactly the production polyphase lookup on stereo.
 daw::qsaa::ReadPlan plan(2); constexpr int M=1000000; std::vector<float> src(8192,.25f);
 const auto begin=std::chrono::steady_clock::now();float acc=0;
 for(int i=0;i<M;++i){auto a=plan.read(src.data(),src.data(),32+(i%4000)*2.015,0,8191);acc+=a.l+a.r;}
 const double secs=std::chrono::duration<double>(std::chrono::steady_clock::now()-begin).count();
 std::printf("Stereo reader %.3f%% one Linux core at 48k (%.1f checksum)\n",100*secs/(M/48000.0),acc);
 std::printf("%d checks, %d failures\n",checks,fails);
 return fails?1:0;
}
