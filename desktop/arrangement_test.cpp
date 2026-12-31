// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
#include "arrangement.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <limits>
#include <stdexcept>
#include <vector>
namespace {
using namespace dawdesktop;
int checks=0;
void check(bool b,const char* label){++checks;if(!b)throw std::runtime_error(label);}
void w32(std::ostream& f,unsigned v){for(int i=0;i<4;++i)f.put(char(v>>(8*i)));}
void w16(std::ostream& f,unsigned v){f.put(char(v));f.put(char(v>>8));}
void wave(const std::filesystem::path& path,int rate,int value){
    std::ofstream f(path,std::ios::binary);constexpr unsigned count=1024;f.write("RIFF",4);w32(f,36+count*4);f.write("WAVEfmt ",8);w32(f,16);w16(f,1);w16(f,2);w32(f,rate);w32(f,rate*4);w16(f,4);w16(f,16);f.write("data",4);w32(f,count*4);
    for(unsigned i=0;i<count;++i){w16(f,value);w16(f,value/2);}f.close();check(bool(f),"write source");
}
struct Temp{
    std::filesystem::path dir;
    Temp(){for(int i=0;i<128;++i){dir=std::filesystem::temp_directory_path()/("daw-arrangement-regression-"+std::to_string(i));if(std::filesystem::create_directory(dir))return;}throw std::runtime_error("temp directory");}
    ~Temp(){std::error_code ec;std::filesystem::remove_all(dir,ec);}
};
bool same(float a,float b){return std::fabs(a-b)<1e-6f;}
void run(){
    Temp temp;auto a=temp.dir/"source.wav",b=temp.dir/"bad-rate.wav";
    wave(a,48000,8192);wave(b,44100,8192);std::string e;
    ArrangementSession s(48000);check(s.addTrack("one"),"track1");check(s.addTrack("two"),"track2");check(!s.addTrack(""),"empty name refused");
    check(s.importWave(1,128,a,e),"import");check(!s.importWave(1,0,b,e),"wrong rate refused");
    check(s.state().sources.size()==1&&s.state().clips.size()==1,"failed import transactional");
    auto c=s.state().clips[0].id;check(s.duplicateClip(c,2,256),"duplicate");auto d=s.state().clips[1].id;
    check(s.state().sources.size()==1&&c!=d,"linked ID ownership");
    check(s.trimClip(c,64,512),"trim");check(s.moveClip(d,2,512),"move");check(s.state().duration()==1536,"arrangement end");
    check(!s.trimClip(c,1023,2)&&!s.moveClip(c,900,0)&&!s.clipGain(c,std::numeric_limits<float>::quiet_NaN()),"invalid edits refused");
    check(s.undo()&&s.state().clips[1].start==256&&s.redo()&&s.state().clips[1].start==512,"undo redo");
    check(s.trackMix(1,0,0,0,false,false)&&s.trackMix(2,0,0,0,false,false),"unity strips");
    ArrangementRenderer r(s.state());std::vector<float> full(2*1600),partitioned(full.size());r.render(0,full.data(),1600);
    for(std::size_t p=0;p<1600;){auto n=std::min<std::size_t>(37,1600-p);r.render(p,partitioned.data()+2*p,n);p+=n;}
    for(std::size_t p=0;p<1600;++p){
        check(full[2*p]==partitioned[2*p]&&full[2*p+1]==partitioned[2*p+1],"exact partition");
        check(same(full[2*p+1],full[2*p]*0.5f),"stereo relation");
    }
    check(full[0]==0&&full[2*127]==0&&full[2*128]==0&&full[2*430]==0.25f&&full[2*1599]==0,"timeline boundaries");
    check(s.trackMix(1,0,0,0,false,true),"solo");ArrangementRenderer solo(s.state());std::array<float,2> x{};solo.render(1050,x.data(),1);check(x[0]==0&&x[1]==0,"solo isolation");
    check(s.trackMix(1,0,0,1,false,false)&&s.trackMix(2,0,0,0,true,false),"pan+mute");ArrangementRenderer pan(s.state());pan.render(430,x.data(),1);check(x[0]==0&&same(x[1],0.125f),"native balance");
    check(s.undo()&&s.undo(),"undo mixer");
    auto project=temp.dir/"song.dawdesktop",out=temp.dir/"mix.wav";
    check(s.save(project,e),"save");check(!s.save(project,e),"no overwrite");
    ArrangementSession reopened;check(reopened.open(project,e),"reopen");
    check(reopened.state().tracks.size()==2&&reopened.state().clips.size()==2&&reopened.state().clips[0].id==c,"identities");
    check(exportArrangement(reopened.state(),out,e),"export");check(!exportArrangement(reopened.state(),out,e),"output no overwrite");
    WaveClip rendered;check(readWaveFile(out,rendered,e),"parse float export");check(rendered.frames()==1536&&rendered.sampleRate==48000,"export duration");
    ArrangementRenderer saved(reopened.state());std::array<float,512> block{};
    for(std::size_t p=0;p<rendered.frames();){auto n=std::min<std::size_t>(256,rendered.frames()-p);saved.render(p,block.data(),n);for(std::size_t i=0;i<n;++i)check(block[2*i]==rendered.left[p+i]&&block[2*i+1]==rendered.right[p+i],"exact float export");p+=n;}
    check(reopened.addTrack("three"),"new id after reopen");check(reopened.state().tracks.back().id>d,"no reused ID after reopen");
    auto invalid=temp.dir/"bad.dawdesktop";{std::ofstream f(invalid);f<<"DAWB_DESKTOP 1\n48000 0 99\nC 8 9 10 0 0 1 0\nEND\n";}
    check(!reopened.open(invalid,e)&&reopened.state().tracks.size()==3,"bad metadata transactional");
    wave(a,48000,8193);check(!reopened.open(project,e)&&reopened.state().tracks.size()==3,"changed audio detection");
    check(reopened.removeTrack(1)&&reopened.state().clips.size()==1&&reopened.undo()&&reopened.state().clips.size()==2,"track deletion undo");
}
}
int main(){try{run();std::cout<<"Native arrangement: "<<checks<<" checks passed\n";return 0;}catch(const std::exception& e){std::cerr<<"check "<<checks<<" failed: "<<e.what()<<'\n';return 1;}}
