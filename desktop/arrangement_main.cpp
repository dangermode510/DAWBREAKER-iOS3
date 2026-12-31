// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
#include "arrangement.h"
#include <charconv>
#include <iomanip>
#include <iostream>
#include <locale>
#include <sstream>
#include <string>
#include <vector>
#include <type_traits>

namespace {
using namespace dawdesktop;
template<class T> bool number(const std::string& token,T& result){
    if constexpr(std::is_floating_point_v<T>){
        std::istringstream input(token);input.imbue(std::locale::classic());input>>std::noskipws;
        return bool(input>>result)&&input.eof();
    }else{
        auto [p,err]=std::from_chars(token.data(),token.data()+token.size(),result);
        return err==std::errc{}&&p==token.data()+token.size();
    }
}
void help(){
    std::cout<<"DAWBREAKER native desktop arrangement developer preview (sample-frame positions).\n"
        "tracks: track \"Name\" | rename ID \"Name\" | remove-track ID\n"
        "clips: import TRACK START \"local.wav\" | move CLIP TRACK START | trim CLIP SOURCE_OFFSET LENGTH\n"
        "       duplicate CLIP TRACK START | remove CLIP | clip-gain CLIP dB\n"
        "mix: mix TRACK TRIM_DB FADER_DB BALANCE MUTE SOLO | master dB (mute/solo 0 or 1)\n"
        "session: list | undo | redo | save \"new.dawdesktop\" | open \"existing.dawdesktop\"\n"
        "output: export \"new.wav\" | preview | help | quit | discard-quit\n"
        "All WAV sources must already match this session's sample rate. Save and export choose new files.\n";
}
std::filesystem::path path(const std::string& text){return std::filesystem::path(std::u8string(text.begin(),text.end()));}
int run(std::uint32_t rate,bool batch,const std::filesystem::path& initial){
    ArrangementSession session(rate);std::string error;
    if(!initial.empty()&&!session.open(initial,error)){std::cerr<<error<<'\n';return 2;}
    bool dirty=false;
    for(std::string line;;){
        if(!batch)std::cout<<"> "<<std::flush;
        if(!std::getline(std::cin,line))break;
        if(line.size()>8192){std::cerr<<"Command too long.\n";if(batch)return 2;continue;}
        std::istringstream input(line);input.imbue(std::locale::classic());std::vector<std::string> a;bool malformed=false;
        while(input>>std::ws&&!input.eof()){
            std::string word;if(!(input>>std::quoted(word))){malformed=true;break;}a.push_back(std::move(word));
        }
        if(malformed){std::cerr<<"Malformed command.\n";if(batch)return 2;continue;}
        if(a.empty())continue;
        const auto& cmd=a[0];bool ok=false,edited=false;error.clear();
        ID id=0,track=0;std::uint64_t start=0,count=0;
        float x=0,y=0,z=0;int m=0,s=0;
        if(cmd=="help"&&a.size()==1){help();ok=true;}
        else if(cmd=="quit"&&a.size()==1){
            if(dirty){std::cerr<<"Unsaved project edits. Save a new project file or use discard-quit.\n";if(batch)return 2;continue;}
            return 0;
        }
        else if(cmd=="discard-quit"&&a.size()==1)return 0;
        else if(cmd=="list"&&a.size()==1){
            const auto& p=session.state();
            std::cout<<"Session "<<p.rate<<" Hz, "<<p.duration()<<" frames, master "<<p.masterDb<<" dB\n";
            for(const auto& t:p.tracks)std::cout<<"Track "<<t.id<<" "<<std::quoted(t.name)<<" trim "<<t.trimDb<<" fader "<<t.faderDb<<" pan "<<t.balance<<" mute "<<t.muted<<" solo "<<t.solo<<'\n';
            for(const auto& c:p.clips)std::cout<<"Clip "<<c.id<<" track "<<c.track<<" source "<<c.source<<" start "<<c.start<<" offset "<<c.offset<<" length "<<c.length<<" gain "<<c.gainDb<<'\n';
            ok=true;
        }
        else if(cmd=="track"&&a.size()==2)edited=ok=session.addTrack(a[1]);
        else if(cmd=="rename"&&a.size()==3&&number(a[1],id))edited=ok=session.renameTrack(id,a[2]);
        else if(cmd=="remove-track"&&a.size()==2&&number(a[1],id))edited=ok=session.removeTrack(id);
        else if(cmd=="import"&&a.size()==4&&number(a[1],track)&&number(a[2],start))edited=ok=session.importWave(track,start,path(a[3]),error);
        else if(cmd=="move"&&a.size()==4&&number(a[1],id)&&number(a[2],track)&&number(a[3],start))edited=ok=session.moveClip(id,track,start);
        else if(cmd=="duplicate"&&a.size()==4&&number(a[1],id)&&number(a[2],track)&&number(a[3],start))edited=ok=session.duplicateClip(id,track,start);
        else if(cmd=="trim"&&a.size()==4&&number(a[1],id)&&number(a[2],start)&&number(a[3],count))edited=ok=session.trimClip(id,start,count);
        else if(cmd=="remove"&&a.size()==2&&number(a[1],id))edited=ok=session.removeClip(id);
        else if(cmd=="clip-gain"&&a.size()==3&&number(a[1],id)&&number(a[2],x))edited=ok=session.clipGain(id,x);
        else if(cmd=="mix"&&a.size()==7&&number(a[1],id)&&number(a[2],x)&&number(a[3],y)&&number(a[4],z)&&number(a[5],m)&&number(a[6],s)&&(m==0||m==1)&&(s==0||s==1))
            edited=ok=session.trackMix(id,x,y,z,m!=0,s!=0);
        else if(cmd=="master"&&a.size()==2&&number(a[1],x))edited=ok=session.master(x);
        else if(cmd=="undo"&&a.size()==1)edited=ok=session.undo();
        else if(cmd=="redo"&&a.size()==1)edited=ok=session.redo();
        else if(cmd=="save"&&a.size()==2){ok=session.save(path(a[1]),error);if(ok)dirty=false;}
        else if(cmd=="open"&&a.size()==2){
            if(dirty)error="Save your unsaved edits before opening a different project.";
            else ok=session.open(path(a[1]),error);
        }
        else if(cmd=="export"&&a.size()==2)ok=exportArrangement(session.state(),path(a[1]),error);
        else if(cmd=="preview"&&a.size()==1&&!batch)ok=previewArrangement(session.state(),error);
        if(edited)dirty=true;
        if(!ok){std::cerr<<(error.empty()?"Command refused (syntax, invalid value, ID, history or capacity).":error)<<'\n';if(batch)return 2;}
        else if(edited)std::cout<<"Edited.\n";
    }
    if(dirty){std::cerr<<"Input ended with unsaved project edits.\n";return 2;}
    return 0;
}
int entry(const std::vector<std::filesystem::path>& args){
    if(args.size()==1&&args[0]=="--help"){help();return 0;}
    bool batch=false;std::uint32_t rate=48000;std::filesystem::path initial;
    for(std::size_t i=0;i<args.size();++i){
        if(args[i]=="--batch")batch=true;
        else if(args[i]=="--rate"&&i+1<args.size()){if(!number(args[++i].string(),rate)||rate<8000||rate>192000){std::cerr<<"Invalid sample rate.\n";return 1;}}
        else if(initial.empty()&&args[i].extension()==".dawdesktop")initial=args[i];
        else{std::cerr<<"Usage: daw_desktop_arrangement [--batch] [--rate HZ] [project.dawdesktop]\n";return 1;}
    }
    try{return run(rate,batch,initial);}catch(const std::exception& e){std::cerr<<"Editor stopped: "<<e.what()<<'\n';return 2;}
}
}
#if defined(_WIN32)
int wmain(int argc,wchar_t** argv){std::vector<std::filesystem::path> args;for(int i=1;i<argc;++i)args.emplace_back(argv[i]);return entry(args);}
#else
int main(int argc,char** argv){std::vector<std::filesystem::path> args;for(int i=1;i<argc;++i)args.emplace_back(argv[i]);return entry(args);}
#endif
