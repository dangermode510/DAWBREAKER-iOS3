// Actual native nonlinearity + DAWBREAKER half-band FIR, synthetic coherent tones.
#include "DAWNative.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <vector>
#include <cstring>
static constexpr double pi = 3.141592653589793;
static constexpr int N = 8192;
enum Mode { edgeHard, edgeSoft, overTube, overDiode, exciteWarm, exciteAir };
static const char* names[]={"EDGE hard","EDGE soft","OVER tube","OVER diode","EXCITER WARM","EXCITER AIR"};
static constexpr float coef[]={-.000197701f,.000576433f,-.001351457f,.002728362f,-.004987051f,.008498243f,-.013787095f,.021711843f,-.033978732f,.054943908f,-.100656701f,.316457153f};
struct Run {
    float up[48]{},down[94]{},m=0;
    long upI=0,downI=0;
    std::array<float,512> work{};
    std::array<float,256> soft{};
    void curve(Mode mode, long len, double rate){
        if(mode<=edgeSoft){soft.fill(mode==edgeHard?0.0f:1.0f);daw_edge_2x(soft.data(),work.data(),len);}
        else if(mode<=overDiode)daw_over_2x(mode==overDiode,work.data(),len);
        else daw_exciter_2x(&m,1-std::exp(-1/(.01*rate)),mode==exciteWarm,work.data(),len);
    }
    void run(Mode mode,const float* x,float* y,int len,int block,double rate,bool os){
        for(int i=0;i<len;){
            const int n=std::min({block,256,len-i});
            if(os){
                daw_os2x_upsample(coef,up,&upI,x+i,work.data(),n);
                curve(mode,n,rate*2);
                daw_os2x_downsample(coef,down,&downI,work.data(),y+i,n);
            }else{
                // Process contiguous base-rate samples with the identical curve, no FIR.
                // One duplicated last sample only when odd block, state tests use even block.
                for(int j=0;j<n;++j)work[j]=x[i+j];
                if(n%2)work[n]=work[n-1];
                curve(mode,(n+1)/2,rate);
                for(int j=0;j<n;++j)y[i+j]=work[j];
            }
            i+=n;
        }
    }
};
double amp(const std::vector<float>& x,int k){
    double s=0,c=0;
    for(int i=0;i<N;++i){double phi=2*pi*k*i/N; s+=x[N+i]*std::sin(phi);c+=x[N+i]*std::cos(phi);}
    return 2*std::hypot(s,c)/N;
}
int fold(int k){ k %= N; return std::min(k,N-k); }
int main(){
    int checks=0,fail=0;
    double minImprovement=1e6, worstResidual=-1e6;
    for (double fs: {44100.,48000.,96000.}) for(int m=0;m<6;++m) {
        auto mode=Mode(m);
        for(int k: {2461,2659}) {
            // Drive levels representative of the nonlinear signal after the input gain.
            // For WARM, use moderate amplitude; for hard clip exercise strong clipping.
            const float gain=m==exciteWarm?1.0f:2.0f;
            std::vector<float> x(N*2),base(N*2),high(N*2),part(N*2);
            for(int i=0;i<2*N;++i)x[i]=gain*std::sin(2*pi*k*i/N);
            Run a,b; a.run(mode,x.data(),base.data(),2*N,256,fs,false);b.run(mode,x.data(),high.data(),2*N,256,fs,true);
            const int harmonic=(m==exciteWarm||m==overTube)?2:3;
            const int bin=fold(harmonic*k);
            const double old=amp(base,bin), improved=amp(high,bin);
            double db=20*std::log10((old+1e-12)/(improved+1e-12));
            minImprovement=std::min(minImprovement,db);
            std::printf("%.1f kHz %-13s tone %.0f Hz harmonic %d fold %.0f Hz: %.2f dB suppression\n",fs/1000,names[m],fs*k/N,harmonic,fs*bin/N,db);
            ++checks;if(db<12.0||!std::isfinite(db))++fail;
            // Higher orders can still fold at 2x, report the worst spur through the 15th harmonic.
            // These are not all gone and are not gates for the deliberate clipping modes.
            for (int h = 2; h <= 15; ++h) {
                if (h*k <= N/2) continue;
                const double alias = amp(high, fold(h*k));
                const double dbfs = 20*std::log10(alias+1e-12);
                worstResidual = std::max(worstResidual, dbfs);
            }
            for (int block: {1,7,64,127,513,1024}) {
                Run c;c.run(mode,x.data(),part.data(),2*N,block,fs,true);
                ++checks;if(std::memcmp(high.data(),part.data(),2*N*sizeof(float))!=0)++fail;
            }
            ++checks;if(!std::all_of(high.begin(),high.end(),[](float y){return std::isfinite(y);}))++fail;
        }
        // Preserve intended low-frequency fundamental/harmonics (well in the FIR passband).
        std::vector<float> x(N*2),base(N*2),high(N*2);
        for(int i=0;i<2*N;++i)x[i]=1.3f*std::sin(2*pi*79*i/N);
        Run a,b;a.run(mode,x.data(),base.data(),2*N,256,fs,false);b.run(mode,x.data(),high.data(),2*N,256,fs,true);
        for(int h:{1,2,3}){
            const double old=amp(base,79*h),now=amp(high,79*h);
            if(old>1e-3){++checks;if(std::abs(20*std::log10(now/old))>.4)++fail;}
        }
    }
    // Bounded native processing cost on this CPU only (not an iPad performance claim).
    for(int m=0; m<6; ++m){
        std::vector<float> x(N*2), y(N*2);
        for(int i=0;i<2*N;++i)x[i]=1.3f*std::sin(2*pi*79*i/N);
        Run a;const auto start=std::chrono::steady_clock::now();
        for(int iter=0;iter<64;++iter)a.run(Mode(m),x.data(),y.data(),2*N,256,48000,true);
        const double secs=std::chrono::duration<double>(std::chrono::steady_clock::now()-start).count();
        std::printf("Native nonlinear + 2x FIR %-13s %.3f%% of one CPU core for stereo 48k (estimate)\n",names[m],100*secs/(64*2*N/48000.0)*2);
    }
    std::printf("RESULT: %d checks, %d failures, minimum targeted folded component reduction %.2f dB; worst residual higher-order spur %.2f dBFS\n",checks,fail,minImprovement,worstResidual);
    return fail?1:0;
}
