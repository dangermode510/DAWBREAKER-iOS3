#include "DAWNative.h"
#include <cmath>
#include <cstdio>
#include <algorithm>
#include <array>
#include <ctime>
#include <vector>
#include <cstring>
#include <fstream>
#include <string>
#include <cstdlib>
constexpr double pi=3.141592653589793;
constexpr float coef[]={-.000197701f,.000576433f,-.001351457f,.002728362f,-.004987051f,.008498243f,-.013787095f,.021711843f,-.033978732f,.054943908f,-.100656701f,.316457153f};
// Actual DAWBiquad coefficient equations from DSPKit.swift.
enum Type { Shelf,Peak,LP,HP };
daw_biquad filter(Type type,double f,double q,double gain,double fs){
 f=std::max(10.,std::min(f,fs*.45));
 const double w=2*pi*f/fs,cw=std::cos(w),A=std::pow(10,gain/40),a=std::sin(w)/(2*q), s=2*std::sqrt(A)*a;
 double b0,b1,b2,a0,a1,a2;
 if(type==Shelf){b0=A*((A+1)+(A-1)*cw+s);b1=-2*A*((A-1)+(A+1)*cw);b2=A*((A+1)+(A-1)*cw-s);a0=(A+1)-(A-1)*cw+s;a1=2*((A-1)-(A+1)*cw);a2=(A+1)-(A-1)*cw-s;}
 else if(type==Peak){b0=1+a*A;b1=-2*cw;b2=1-a*A;a0=1+a/A;a1=-2*cw;a2=1-a/A;}
 else if(type==LP){b0=(1-cw)/2;b1=1-cw;b2=(1-cw)/2;a0=1+a;a1=-2*cw;a2=1-a;}
 else {b0=(1+cw)/2;b1=-(1+cw);b2=(1+cw)/2;a0=1+a;a1=-2*cw;a2=1-a;}
 return {float(b0/a0),float(b1/a0),float(b2/a0),float(a1/a0),float(a2/a0),0,0,0,0};
}
float filt(daw_biquad& b,float x){
 const float y=b.b0*x+b.b1*b.x1+b.b2*b.x2-b.a1*b.y1-b.a2*b.y2;
 b.x2=b.x1;b.x1=x;b.y2=b.y1;b.y1=y;return y;
}
struct Run {
 float u[48]{},v[94]{},u2[48]{},v2[94]{},delay=0;
 long ui=0,vi=0;
 DAWOversampler inner{coef,u2,v2,0,0};
 daw_biquad pre,de;
 explicit Run(double fs):pre(filter(Shelf,3000,.7,8,fs*2)),de(filter(Shelf,3000,.7,-8,fs*2)){}
 void render(const float* x,float* y,int n,int block,float drive,float h,bool fix){
  std::array<float,512> work;std::array<float,256> d,room;d.fill(drive);room.fill(h);
  for(int at=0;at<n;){
   const int m=std::min({block,256,n-at});
   daw_os2x_upsample(coef,u,&ui,x+at,work.data(),m);
   if(fix)daw_tape_4x(&pre,&de,&inner,&delay,d.data(),room.data(),work.data(),m);
   else daw_tape_2x(&pre,&de,d.data(),room.data(),work.data(),m);
   daw_os2x_downsample(coef,v,&vi,work.data(),y+at,m);at+=m;
  }
 }
};
double amp(const std::vector<float>& x,int rate,int hz){
 double a=0,b=0;
 for(int i=0;i<rate;++i){double q=2*pi*i*hz/rate;a+=x[i+rate]*sin(q);b+=x[i+rate]*cos(q);}
 return 2*std::hypot(a,b)/rate;
}
double db(double x){return 20*log10(x+1e-12);}
int fixture(int fs,const char* in,const char* out,bool fix){
 std::ifstream f(in,std::ios::binary|std::ios::ate);if(!f)return 2;
 const auto bytes=f.tellg();if(bytes<=0 || bytes%8) return 2;f.seekg(0);
 std::vector<float> stereo(static_cast<size_t>(bytes)/4);f.read(reinterpret_cast<char*>(stereo.data()),bytes);
 const size_t n=stereo.size()/2;
 for(int c=0;c<2;c++){
  std::vector<float>x(n),y(n);for(size_t i=0;i<n;i++)x[i]=stereo[2*i+c];
  Run run(fs);run.render(x.data(),y.data(),n,256,3.48f,1,fix);
  // Exact steady Tape type-II post EQ, WOW/FLUT/NOISE off. Its delay read after push
  // at 3 is two samples of established transport latency. This isolates the native
  // shape with matching steady post processing, not the Swift control host.
  daw_biquad bump=filter(Peak,70,1.2,2.5,fs), lp=filter(LP,13000,.8,0,fs),lp2=filter(LP,18200,.6,0,fs),hp=filter(HP,30,.7,0,fs);
  for(size_t i=0;i<n;i++){float v=i>=2?y[i-2]:0;stereo[2*i+c]=filt(hp,filt(lp2,filt(lp,filt(bump,v))));}
 }
 std::ofstream o(out,std::ios::binary);o.write(reinterpret_cast<const char*>(stereo.data()),stereo.size()*4);return o?0:2;
}
int main(int argc,char** argv){
 if(argc==5) return fixture(std::atoi(argv[1]),argv[2],argv[3],std::string(argv[4])=="4x");
 unsigned checks=0,fails=0;auto ck=[&](bool x){++checks;fails+=!x;};
 for(int fs:{44100,48000,96000}) {
  std::vector<float>x(fs*2),a(fs*2),b(fs*2),part(fs*2);
  for(int i=0;i<fs*2;++i)x[i]=.25f*float(sin(2*pi*13000*i/fs)+sin(2*pi*17000*i/fs));
  Run o(fs),p(fs);o.render(x.data(),a.data(),x.size(),256,3.48f,1,false);p.render(x.data(),b.data(),x.size(),256,3.48f,1,true);
  if(fs==48000){
   for(int target:{7000,15000}){const double old=db(amp(a,fs,target)),now=db(amp(b,fs,target));printf("48k %dk fold %.2f -> %.2f dBFS, reduction %.2f dB\n",target/1000,old,now,old-now);ck(old-now>10);}
  }
  for(int blk:{1,7,31,127,513,1024}){Run c(fs);c.render(x.data(),part.data(),x.size(),blk,3.48f,1,true);ck(b==part);}
  for(auto y:b)ck(std::isfinite(y));
  for(int i=0;i<fs*2;++i)x[i]=.25f*float(sin(2*pi*1000*i/fs));
  Run l(fs),m(fs);l.render(x.data(),a.data(),x.size(),256,3.48f,1,false);m.render(x.data(),b.data(),x.size(),256,3.48f,1,true);
  const double change=db(amp(b,fs,1000)/amp(a,fs,1000));printf("%dHz low tone fundamental change %.3f dB\n",fs,change);ck(std::abs(change)<.2);
  std::fill(x.begin(),x.end(),0);x[0]=.001;
  Run j(fs),k(fs);j.render(x.data(),a.data(),x.size(),256,1.2f,1,false);k.render(x.data(),b.data(),x.size(),256,1.2f,1,true);
  ck(std::max_element(a.begin(),a.end())-a.begin()==23);ck(std::max_element(b.begin(),b.end())-b.begin()==35);
 }
 for(bool fix:{false,true}){
   std::vector<float>x(16384),y(16384);for(int i=0;i<int(x.size());++i)x[i]=.2f*float(sin(2*pi*1000*i/48000));
   Run a(48000);timespec start{},end{};clock_gettime(CLOCK_THREAD_CPUTIME_ID,&start);
   for(int i=0;i<64;++i)a.render(x.data(),y.data(),x.size(),256,3.48f,1,fix);
   clock_gettime(CLOCK_THREAD_CPUTIME_ID,&end);
   double secs=double(end.tv_sec-start.tv_sec)+1e-9*double(end.tv_nsec-start.tv_nsec);
   printf("%s FIR + nonlinear + record/play EQ, estimated stereo 48k %.3f%% one CPU core\n",fix?"4x":"2x",100*secs/(64*x.size()/48000.0)*2);
 }
 printf("%u/%u checks passed (%u failures)\n",checks-fails,checks,fails);
 return fails?1:0;
}
