// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
// Synthetic fixtures only. Actual Wave importer and DAWNative mixer kernel.
#include "playback_engine.h"
#include <algorithm>
#include <array>
#include <atomic>
#include <bit>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <limits>
#include <string>
#include <thread>
#include <vector>
using namespace dawdesktop;
using Bytes=std::vector<unsigned char>;
namespace {
unsigned checks=0;
void check(bool ok,const char* why) {
    if(!ok) { std::cerr<<"FAIL: "<<why<<"\n"; std::exit(1); }
    ++checks;
}
void u16(Bytes& b,unsigned n) { b.push_back(n&255); b.push_back((n>>8)&255); }
void u32(Bytes& b,std::uint32_t n) { u16(b,n&0xffff);u16(b,n>>16); }
void tag(Bytes& b,const char* n) { for(int i=0;i<4;++i)b.push_back(static_cast<unsigned char>(n[i])); }
void chunk(Bytes& b,const char* name,const Bytes& data) {
    tag(b,name);u32(b,static_cast<std::uint32_t>(data.size()));b.insert(b.end(),data.begin(),data.end());
    if(data.size()&1)b.push_back(0);
}
Bytes wav(unsigned channels,unsigned bits,std::uint32_t rate,Bytes data,bool floating=false,bool ext=false) {
    Bytes fmt;
    u16(fmt,ext?0xfffe:floating?3:1); u16(fmt,channels);u32(fmt,rate);
    const auto align=channels*(bits/8);u32(fmt,rate*align);u16(fmt,align);u16(fmt,bits);
    if(ext) {
        u16(fmt,22);u16(fmt,bits);u32(fmt,channels==1?4:3);
        u16(fmt,floating?3:1);
        constexpr unsigned char tail[]={0,0,0,0,0x10,0,0x80,0,0,0xaa,0,0x38,0x9b,0x71};
        fmt.insert(fmt.end(),std::begin(tail),std::end(tail));
    }
    Bytes body;tag(body,"WAVE");chunk(body,"JUNK",{123});chunk(body,"fmt ",fmt);chunk(body,"data",data);
    Bytes all;tag(all,"RIFF");u32(all,static_cast<std::uint32_t>(body.size()));all.insert(all.end(),body.begin(),body.end());
    return all;
}
struct Temp {
    std::filesystem::path path=std::filesystem::temp_directory_path() /
        ("daw-desktop-regression-"+std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()));
    Temp(){ std::filesystem::create_directory(path); }
    ~Temp(){ std::error_code ec;std::filesystem::remove_all(path,ec); }
};
bool fixture(Temp& tmp,const Bytes& b,WaveClip& decoded) {
    const auto p=tmp.path/"generated.wav";
    { std::ofstream out(p,std::ios::binary|std::ios::trunc);
        out.write(reinterpret_cast<const char*>(b.data()),static_cast<std::streamsize>(b.size())); }
    std::string error;
    const auto ok=readWaveFile(p,decoded,error);
    if (!ok) check(!error.empty(),"explicit refusal");
    return ok;
}
bool near(float a,float b,float tol=1e-5f) { return std::fabs(a-b)<=tol; }
WaveClip constant(std::uint32_t rate=48000,size_t frames=24000) {
    return {rate,2,std::vector<float>(frames,0.25f),std::vector<float>(frames,-0.125f)};
}
WaveClip sequence() {
    auto c=constant(48000,20000);
    for(std::size_t i=0;i<c.left.size();++i) {
        c.left[i]=float(int(i%127)-63)/128.0f;
        c.right[i]=float(int(i%87)-43)/128.0f;
    }
    return c;
}
std::vector<float> render(PlaybackEngine& engine,std::size_t frames) {
    std::vector<float> out(frames*2,-999.0f);
    engine.render(out.data(),frames);
    check(std::all_of(out.begin(),out.end(),[](float v){return std::isfinite(v)&&v!=-999.0f;}),"callback writes finite complete output");
    return out;
}
void waveTests() {
    Temp temp;
    WaveClip clip;
    for(auto rate:{44100u,48000u,96000u}) {
        Bytes pcm;u16(pcm,0x8000);u16(pcm,0x4000);u16(pcm,0);u16(pcm,0xc000);
        check(fixture(temp,wav(2,16,rate,pcm),clip),"stereo PCM16");
        check(clip.frames()==2 && clip.sampleRate==rate && clip.sourceChannels==2,"native geometry");
        check(clip.left[0]==-1 && clip.right[0]==0.5f && clip.left[1]==0 && clip.right[1]==-0.5f,"signed PCM16 decode");
        check(fixture(temp,wav(1,8,rate,{0,128,255}),clip),"mono PCM8");
        check(clip.left==clip.right && clip.left[0]==-1 && clip.left[1]==0 && clip.left[2]==127.f/128,"mono conversion");
        check(fixture(temp,wav(1,24,rate,{0,0,128,0,0,64,0xff,0xff,0x7f}),clip),"mono PCM24");
        check(clip.left==clip.right && clip.left[0]==-1 && clip.left[1]==0.5f && near(clip.left[2],1),"PCM24 sign extension");
        pcm.clear();u32(pcm,0x80000000u);u32(pcm,0x40000000u);
        check(fixture(temp,wav(2,32,rate,pcm,false,true),clip),"extensible PCM32");
        check(clip.left[0]==-1 && clip.right[0]==0.5f,"PCM32 decode");
        pcm.clear();u32(pcm,std::bit_cast<std::uint32_t>(0.1234567f));u32(pcm,std::bit_cast<std::uint32_t>(-0.4321f));
        for(bool ext:{false,true}) {
            check(fixture(temp,wav(2,32,rate,pcm,true,ext),clip),"float32 PCM");
            check(clip.left[0]==0.1234567f && clip.right[0]==-0.4321f,"native float exactness");
        }
    }
    const auto before=clip.left;
    auto good=wav(2,16,48000,{0,0,0,0});
    auto bad=good;bad.resize(bad.size()-1);check(!fixture(temp,bad,clip),"truncate refusal");
    bad=good;bad[0]='X';check(!fixture(temp,bad,clip),"magic refusal");
    bad=good;bad[4]=255;bad[5]=255;bad[6]=255;bad[7]=255;check(!fixture(temp,bad,clip),"container bound");
    check(!fixture(temp,wav(3,16,48000,{0,0,0,0,0,0}),clip),"unsupported channels");
    check(!fixture(temp,wav(2,16,48000,{0,0}),clip),"partial frames");
    check(!fixture(temp,wav(1,8,3000,{0}),clip),"bad rate");
    check(!fixture(temp,wav(1,16,48000,{}),clip),"zero frames");
    Bytes nonfinite;u32(nonfinite,std::bit_cast<std::uint32_t>(std::numeric_limits<float>::infinity()));
    check(!fixture(temp,wav(1,32,48000,nonfinite,true),clip),"nonfinite refused");
    check(clip.left==before,"failed load leaves previous sample intact");
}
void playbackTests() {
    PlaybackEngine eng(constant());
    auto silent=render(eng,513);
    check(std::all_of(silent.begin(),silent.end(),[](float v){return v==0;}),"initial silence");
    check(eng.play(),"enqueue play");
    auto a=render(eng,512);
    check(a.front()==0 && a[1000]==0.25f && a[1001]==-0.125f,"declicked start then native unity");
    check(eng.status().playing && eng.status().frame==512 && near(eng.status().peak,.25f),"actual position and peak");
    check(eng.pause(),"enqueue pause");
    a=render(eng,512);
    check(a.front()==.25f && a.back()==0 && eng.status().frame==512&&!eng.status().playing,"paused declick and position");
    check(eng.seek(8000)&&eng.play(),"seek and resume");
    a=render(eng,512);
    check(eng.status().frame==8512 && a[1000]==.25f,"resume exact cursor");
    check(eng.stop(),"stop");
    a=render(eng,512);
    check(eng.status().frame==0&&!eng.status().playing&&a.back()==0,"stop rewind");
    check(!eng.seek(eng.frames()+1)&&!eng.faderDB(13)&&!eng.faderDB(std::numeric_limits<float>::quiet_NaN())&&!eng.balance(-1.01f),"invalid commands refused");
    check(eng.play()&&eng.trimDB(6.0205999f)&&eng.faderDB(-6.0205999f),"native trim and fader");
    a=render(eng,9000);
    check(near(a[a.size()-2],.25f) && near(a.back(),-.125f),"native trim/fader steady gain");
    check(eng.balance(-1),"pan");
    a=render(eng,9000);
    check(near(a[a.size()-2],.25f)&&near(a.back(),0),"desktop balance via native laws");
    check(eng.mute(true),"mute");
    a=render(eng,5500);
    check(std::abs(a[a.size()-2])<0.00001f,"native mute");
    check(eng.mute(false)&&eng.seek(1000),"unmute and seek");
    a=render(eng,9000);
    check(near(a[a.size()-2],.25f)&&near(a.back(),0),"unmute settled and cursor advance");
    check(eng.status().frame==10000,"seek precisely then play span");
}
void parityAndQueue() {
    for(auto size:{1u,17u,127u,256u,513u,2048u}) {
        PlaybackEngine e1(sequence()),e2(sequence());
        auto init=[](PlaybackEngine& e){return e.play()&&e.trimDB(-3)&&e.faderDB(-6)&&e.balance(.33f);};
        check(init(e1)&&init(e2),"setup deterministic engine");
        auto reference=render(e1,10000);
        std::vector<float> tiled;
        for(unsigned i=0;i<10000;) {
            const auto n=std::min(size,10000-i);
            auto a=render(e2,n);tiled.insert(tiled.end(),a.begin(),a.end());i+=n;
        }
        check(reference==tiled,"callback partition exact parity");
        check(e1.status().frame==e2.status().frame,"partition position parity");
    }
    PlaybackEngine e(sequence());
    check(e.seek(19500)&&e.play(),"seek near end");
    auto a=render(e,1000);
    check(e.status().frame==20000&&!e.status().playing,"EOF exact stop");
    check(a[998]==0&&a[999]==0&&a[1000]==0&&a.back()==0,"EOF fade and silence");
    check(e.play(),"restart at EOF");render(e,16);check(e.status().frame==16&&e.status().playing,"EOF restart");
    check(e.stop(),"stop for queue");render(e,256);
    for(unsigned i=0;i<63;++i)check(e.seek(i),"bounded SPSC accepts available slots");
    check(!e.seek(63),"bounded SPSC rejects full queue");
    render(e,1);check(e.status().frame==62,"queue FIFO final cursor");
    check(e.seek(63),"callback releases queue slots");render(e,1);check(e.status().frame==63,"reused queue slot");
    std::atomic<bool> done=false;
    std::thread producer([&]{
        for(unsigned i=0;i<10000;++i) while(!e.seek(i)) std::this_thread::yield();
        done.store(true,std::memory_order_release);
    });
    std::array<float,128> out;
    while(!done.load(std::memory_order_acquire)) e.render(out.data(),64);
    producer.join();e.render(out.data(),64);
    check(e.status().frame==9999&&!e.status().playing,"concurrent queue FIFO and final seek");
}
}
int main() {
    waveTests();playbackTests();parityAndQueue();
    std::cout<<"DAWBREAKER desktop WAV/transport/mixer: "<<checks<<" checks passed\n";
}
