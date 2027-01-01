// Immutable 32-tap Blackman-windowed normalized polyphase sinc; evaluated at compile time.
// Kept in the program's read-only data, not constructed by the audio callback.
#pragma once
#include <array>
namespace daw::qsaa {
constexpr int phases=32, taps=32;
constexpr double pi=3.14159265358979323846264;
constexpr double sinConst(double x) {
    while (x>pi) x-=2*pi;
    while (x< -pi) x+=2*pi;
    double term=x,sum=x;
    for(int n=1;n<13;++n){term*= -x*x/((2*n)*(2*n+1));sum+=term;}
    return sum;
}
constexpr double cosConst(double x){return sinConst(x+pi*0.5);}
using Phase=std::array<float,taps>;
using Bank=std::array<Phase,phases+1>;
constexpr Bank makeBank(double ratio){
    Bank b{};
    for(int p=0;p<=phases;++p){
        double tmp[taps]{},sum=0;
        for(int k=0;k<taps;++k){
            const double x=k-15-double(p)/phases;
            const double window=x<=-16||x>=16?0:0.42+0.5*cosConst(pi*x/16)+0.08*cosConst(2*pi*x/16);
            const double c=0.46/ratio;
            tmp[k]=window*(x==0?2*c:sinConst(2*pi*c*x)/(pi*x));sum+=tmp[k];
        }
        for(int k=0;k<taps;++k)b[p][k]=float(tmp[k]/sum);
    }
    return b;
}
// Separate constant expressions keep compile-time evaluation below Clang's per-expression
// step limit. These banks are interpolated across ratio and fractional sample position.
inline constexpr float ratios[]={1,1.125f,1.25f,1.5f,1.75f,2,2.5f,3,4,6,8,12,16,24,32};
inline constexpr auto b0=makeBank(ratios[0]),b1=makeBank(ratios[1]),b2=makeBank(ratios[2]),b3=makeBank(ratios[3]),b4=makeBank(ratios[4]);
inline constexpr auto b5=makeBank(ratios[5]),b6=makeBank(ratios[6]),b7=makeBank(ratios[7]),b8=makeBank(ratios[8]),b9=makeBank(ratios[9]);
inline constexpr auto b10=makeBank(ratios[10]),b11=makeBank(ratios[11]),b12=makeBank(ratios[12]),b13=makeBank(ratios[13]),b14=makeBank(ratios[14]);
inline constexpr const Bank* coeff[]={&b0,&b1,&b2,&b3,&b4,&b5,&b6,&b7,&b8,&b9,&b10,&b11,&b12,&b13,&b14};
}
