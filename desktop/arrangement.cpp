// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
#include "arrangement.h"
#include <algorithm>
#include <bit>
#include <cmath>
#include <fstream>
#include <iomanip>
#include <limits>
#include <locale>
#include <sstream>
#include <stdexcept>
#include <system_error>
#include <utility>

namespace dawdesktop {
namespace {
template<class V> auto findID(V& v, ID id){return std::find_if(v.begin(),v.end(),[&](const auto& x){return x.id==id;});}
bool rateOK(std::uint32_t n){return n>=8000&&n<=192000;}
bool dbOK(float x){return std::isfinite(x)&&x>=-90&&x<=12;}
bool panOK(float x){return std::isfinite(x)&&x>=-1&&x<=1;}
bool nameOK(const std::string& s){return !s.empty()&&s.size()<=128&&std::none_of(s.begin(),s.end(),[](unsigned char c){return c<32||c==127;});}
bool timeOK(std::uint64_t at,std::uint64_t n,std::uint32_t rate){return n>0&&at<=std::uint64_t(rate)*60*30&&n<=std::uint64_t(rate)*60*30-at;}
float amp(float v){return std::pow(10.0f,v/20.0f);}
DAWGlide fixed(float x){return {x,x,0,true};}
bool idOK(ID id){return id>0&&id<(ID{1}<<63);}
bool identityFree(const Arrangement& a,ID n){return findID(a.sources,n)==a.sources.end()&&findID(a.tracks,n)==a.tracks.end()&&findID(a.clips,n)==a.clips.end();}
std::uint64_t fingerprint(const WaveClip& pcm){
    // Non-cryptographic content-change detection, not a security signature.
    std::uint64_t h=14695981039346656037ULL;
    auto add=[&](std::uint32_t x){for(int i=0;i<4;++i){h^=(x>>(8*i))&255;h*=1099511628211ULL;}};
    add(pcm.sampleRate);add(pcm.sourceChannels);
    for(std::size_t i=0;i<pcm.left.size();++i){add(std::bit_cast<std::uint32_t>(pcm.left[i]));add(std::bit_cast<std::uint32_t>(pcm.right[i]));}
    return h;
}
std::uint64_t pcmBytes(const Arrangement& a){std::uint64_t n=0;for(const auto& s:a.sources)n+=s.pcm->frames()*8;return n;}
std::string pathString(const std::filesystem::path& p){auto s=p.u8string();return {s.begin(),s.end()};}
std::filesystem::path decodePath(const std::string& s){return std::filesystem::path(std::u8string(s.begin(),s.end()));}
bool pathOK(const std::string& s){return !s.empty()&&s.size()<=4096&&std::none_of(s.begin(),s.end(),[](unsigned char c){return c<32||c==127;});}
bool eofLine(std::istringstream& s){s>>std::ws;return s.eof();}
bool safeOutput(const std::filesystem::path& p,const Arrangement& a,std::string& error){
    std::error_code ec;
    if(p.empty()||std::filesystem::exists(p,ec)||ec){error="Choose a new output file (existing files are never overwritten).";return false;}
    // Dangling symlinks must not be followed/overwritten.
    auto st=std::filesystem::symlink_status(p,ec);
    if(st.type()==std::filesystem::file_type::symlink){error="Output symlinks are refused.";return false;}
    for(const auto& src:a.sources){
        ec.clear();if(std::filesystem::equivalent(p,src.path,ec)){error="Output must not be an audio source.";return false;}
    }
    return true;
}
// Same-directory exclusive temporary directory, then publish via a hard link.
// If the filesystem does not support links, refuse rather than overwrite a file.
class NewFile {
    std::filesystem::path final_,dir_,temp_;
    bool ready_=false;
public:
    explicit NewFile(const std::filesystem::path& p):final_(p){
        auto parent=p.parent_path();if(parent.empty())parent=".";
        for(unsigned n=0;n<64;++n){
            dir_=parent/(".dawbreaker-output-"+std::to_string(n));
            std::error_code ec;
            if(std::filesystem::create_directory(dir_,ec)){ready_=true;temp_=dir_/"data";break;}
            if(ec)break;
        }
    }
    ~NewFile(){if(ready_){std::error_code ec;std::filesystem::remove(temp_,ec);ec.clear();std::filesystem::remove(dir_,ec);}}
    bool ready()const{return ready_;}
    const auto& temp()const{return temp_;}
    bool publish(std::string& e){std::error_code ec;std::filesystem::create_hard_link(temp_,final_,ec);if(ec){e="Could not publish new file without overwrite: "+ec.message();return false;}return true;}
};
void write32(std::ostream& s,std::uint32_t v){char b[4];for(int i=0;i<4;++i)b[i]=char((v>>(i*8))&255);s.write(b,4);}
void write16(std::ostream& s,std::uint16_t v){char b[2]={char(v&255),char(v>>8)};s.write(b,2);}
}
std::uint64_t Arrangement::duration() const noexcept{
    std::uint64_t n=0;for(const auto& c:clips)n=std::max(n,c.start+c.length);return n;
}
ArrangementSession::ArrangementSession(std::uint32_t rate){
    if(!rateOK(rate))throw std::invalid_argument("Arrangement rate outside 8–192 kHz");
    state_.rate=rate;
}
bool ArrangementSession::commit(Arrangement&& a){
    // Sources with no clips are released by the current state; undo keeps immutable PCM.
    std::erase_if(a.sources,[&](const auto& src){return std::none_of(a.clips.begin(),a.clips.end(),[&](const auto& c){return c.source==src.id;});});
    // All allocations and ownership changes occur on the editing thread, not in render.
    // Bound history, including PCM retained by removed clips/sources.
    auto unique=std::vector<const WaveClip*>{};
    std::uint64_t bytes=0;
    auto add=[&](const Arrangement& x){for(const auto& s:x.sources){auto* p=s.pcm.get();if(std::find(unique.begin(),unique.end(),p)==unique.end()){unique.push_back(p);bytes+=p->frames()*8;}}};
    // Determine the minimum eviction without modifying history on failure.
    std::size_t drop=0;
    for(;;){
        unique.clear();bytes=0;add(a);add(state_);
        for(std::size_t i=drop;i<undo_.size();++i)add(undo_[i]);
        if(bytes<=Arrangement::maxPcmBytes&&undo_.size()-drop<64)break;
        if(drop==undo_.size())return false;
        ++drop;
    }
    undo_.reserve(undo_.size()+1); // any allocation failure precedes history mutation
    auto old=state_;
    undo_.erase(undo_.begin(),undo_.begin()+drop);
    undo_.push_back(std::move(old));state_=std::move(a);redo_.clear();return true;
}
bool ArrangementSession::addTrack(const std::string& name){
    if(!nameOK(name)||state_.tracks.size()>=Arrangement::maxTracks||!idOK(next_))return false;
    auto a=state_;a.tracks.push_back({next_,name});
    if(!commit(std::move(a)))return false;
    ++next_;return true;
}
bool ArrangementSession::renameTrack(ID id,const std::string& name){
    if(!nameOK(name))return false;
    auto a=state_;auto t=findID(a.tracks,id);if(t==a.tracks.end())return false;t->name=name;return commit(std::move(a));
}
bool ArrangementSession::removeTrack(ID id){
    auto a=state_;auto t=findID(a.tracks,id);if(t==a.tracks.end())return false;
    a.tracks.erase(t);std::erase_if(a.clips,[&](const auto& c){return c.track==id;});return commit(std::move(a));
}
bool ArrangementSession::importWave(ID track,std::uint64_t start,const std::filesystem::path& path,std::string& e){
    e.clear();auto fail=[&](const char* s){e=s;return false;};
    if(findID(state_.tracks,track)==state_.tracks.end()||state_.clips.size()>=Arrangement::maxClips||!idOK(next_)||!idOK(next_+1))
        return fail("Unknown track or clip capacity reached.");
    try{
        auto a=state_;std::error_code ec;
        auto resolved=std::filesystem::canonical(path,ec);
        if(ec||!pathOK(pathString(resolved)))return fail("Invalid or inaccessible local audio path.");
        auto s=std::find_if(a.sources.begin(),a.sources.end(),[&](const auto& x){return x.path==resolved;});
        ID id=next_;bool newSource=s==a.sources.end();
        if(newSource){
            if(a.sources.size()>=Arrangement::maxSources)return fail("Source limit reached.");
            WaveClip pcm;if(!readWaveFile(resolved,pcm,e))return false;
            if(pcm.sampleRate!=a.rate)return fail("WAV rate must match session; resampling is not implemented.");
            if(pcmBytes(a)+pcm.frames()*8>Arrangement::maxPcmBytes)return fail("Session PCM memory budget exceeded.");
            auto h=fingerprint(pcm);a.sources.push_back({id,resolved,std::make_shared<const WaveClip>(std::move(pcm)),h});
            s=std::prev(a.sources.end());++id;
        }
        if(!timeOK(start,s->pcm->frames(),a.rate))return fail("Clip exceeds the 30 minute arrangement limit.");
        a.clips.push_back({id,track,s->id,start,0,s->pcm->frames()});
        if(!commit(std::move(a)))return fail("History PCM budget exceeded.");
        next_=id+1;return true;
    }catch(const std::exception&){return fail("Import failed: memory or file access.");}
}
bool ArrangementSession::moveClip(ID id,ID track,std::uint64_t start){
    auto a=state_;auto c=findID(a.clips,id);if(c==a.clips.end()||findID(a.tracks,track)==a.tracks.end()||!timeOK(start,c->length,a.rate))return false;
    c->track=track;c->start=start;return commit(std::move(a));
}
bool ArrangementSession::trimClip(ID id,std::uint64_t off,std::uint64_t len){
    auto a=state_;auto c=findID(a.clips,id);if(c==a.clips.end())return false;
    auto s=findID(a.sources,c->source);if(s==a.sources.end()||off>s->pcm->frames()||len>s->pcm->frames()-off||!timeOK(c->start,len,a.rate))return false;
    c->offset=off;c->length=len;return commit(std::move(a));
}
bool ArrangementSession::duplicateClip(ID id,ID track,std::uint64_t start){
    if(state_.clips.size()>=Arrangement::maxClips||!idOK(next_))return false;
    auto a=state_;auto c=findID(a.clips,id);if(c==a.clips.end()||findID(a.tracks,track)==a.tracks.end()||!timeOK(start,c->length,a.rate))return false;
    auto copy=*c;copy.id=next_;copy.track=track;copy.start=start;a.clips.push_back(copy);
    if(!commit(std::move(a)))return false;
    ++next_;return true;
}
bool ArrangementSession::removeClip(ID id){auto a=state_;auto c=findID(a.clips,id);if(c==a.clips.end())return false;a.clips.erase(c);return commit(std::move(a));}
bool ArrangementSession::clipGain(ID id,float db){
    if(!dbOK(db))return false;
    auto a=state_;auto c=findID(a.clips,id);if(c==a.clips.end())return false;c->gainDb=db;return commit(std::move(a));
}
bool ArrangementSession::trackMix(ID id,float t,float f,float p,bool m,bool s){
    if(!dbOK(t)||!dbOK(f)||!panOK(p))return false;
    auto a=state_;auto x=findID(a.tracks,id);if(x==a.tracks.end())return false;
    x->trimDb=t;x->faderDb=f;x->balance=p;x->muted=m;x->solo=s;return commit(std::move(a));
}
bool ArrangementSession::master(float db){if(!dbOK(db))return false;auto a=state_;a.masterDb=db;return commit(std::move(a));}
bool ArrangementSession::undo(){if(undo_.empty())return false;redo_.push_back(state_);state_=std::move(undo_.back());undo_.pop_back();return true;}
bool ArrangementSession::redo(){if(redo_.empty())return false;undo_.push_back(state_);state_=std::move(redo_.back());redo_.pop_back();return true;}
bool ArrangementSession::save(const std::filesystem::path& path,std::string& e) const {
    e.clear();
    try{
        if(path.extension()!=".dawdesktop"||!safeOutput(path,state_,e)){if(e.empty())e="Use a new .dawdesktop file.";return false;}
        NewFile out(path);if(!out.ready()){e="Could not create a temporary output.";return false;}
        std::ofstream f(out.temp(),std::ios::binary);f.imbue(std::locale::classic());
        f<<std::setprecision(std::numeric_limits<float>::max_digits10);
        f<<"DAWB_DESKTOP 1\n"<<state_.rate<<' '<<state_.masterDb<<' '<<next_<<'\n';
        for(const auto& s:state_.sources)f<<"S "<<s.id<<' '<<s.pcm->frames()<<' '<<s.fingerprint<<' '<<std::quoted(pathString(s.path))<<'\n';
        for(const auto& t:state_.tracks)f<<"T "<<t.id<<' '<<t.trimDb<<' '<<t.faderDb<<' '<<t.balance<<' '<<int(t.muted)<<' '<<int(t.solo)<<' '<<std::quoted(t.name)<<'\n';
        for(const auto& c:state_.clips)f<<"C "<<c.id<<' '<<c.track<<' '<<c.source<<' '<<c.start<<' '<<c.offset<<' '<<c.length<<' '<<c.gainDb<<'\n';
        f<<"END\n";f.close();if(!f){e="Could not write project.";return false;}
        return out.publish(e);
    }catch(const std::exception&){e="Save failed: memory or file access.";return false;}
}
bool ArrangementSession::open(const std::filesystem::path& path,std::string& e){
    e.clear();auto fail=[&](const char* x){e=x;return false;};
    try{
        std::error_code ec;if(path.extension()!=".dawdesktop"||!std::filesystem::is_regular_file(path,ec)||ec)return fail("Choose a regular .dawdesktop file.");
        const auto size=std::filesystem::file_size(path,ec);if(ec||size>1024*1024)return fail("Invalid or oversized project.");
        std::ifstream f(path,std::ios::binary);std::string line;
        if(!std::getline(f,line)||line!="DAWB_DESKTOP 1"||!std::getline(f,line))return fail("Unsupported project version.");
        Arrangement a;ID next=0;std::istringstream header(line);header.imbue(std::locale::classic());
        if(!(header>>a.rate>>a.masterDb>>next)||!eofLine(header)||!rateOK(a.rate)||!dbOK(a.masterDb)||!idOK(next))return fail("Invalid project clock, master or ID.");
        // Phase 1 validate entire bounded metadata, then open only explicitly linked sources.
        struct Link{ID id;std::uint64_t frames,fingerprint;std::filesystem::path path;};
        std::vector<Link> links;
        std::uint64_t budget=0;bool ended=false;
        while(std::getline(f,line)){
            if(line=="END"){ended=true;break;}
            if(line.empty()||line.size()>8192)return fail("Invalid project record.");
            std::istringstream row(line);row.imbue(std::locale::classic());char kind=0;ID id=0;
            if(!(row>>kind>>id)||!idOK(id)||id>=next||!identityFree(a,id)||std::any_of(links.begin(),links.end(),[&](const auto& l){return l.id==id;}))return fail("Invalid or duplicate project ID.");
            if(kind=='S'){
                std::uint64_t frames=0,hash=0;std::string name;
                if(!(row>>frames>>hash>>std::quoted(name))||!eofLine(row)||!pathOK(name)||!frames||frames>Arrangement::maxPcmBytes/8||frames*8>Arrangement::maxPcmBytes-budget||links.size()>=Arrangement::maxSources)return fail("Invalid source metadata or memory budget.");
                auto p=decodePath(name);if(!p.is_absolute())return fail("Expected an absolute linked source path.");
                links.push_back({id,frames,hash,p});budget+=frames*8;
            }else if(kind=='T'){
                ArrangementTrack t;t.id=id;int m=0,s=0;
                if(!(row>>t.trimDb>>t.faderDb>>t.balance>>m>>s>>std::quoted(t.name))||!eofLine(row)||!dbOK(t.trimDb)||!dbOK(t.faderDb)||!panOK(t.balance)||!nameOK(t.name)||(m!=0&&m!=1)||(s!=0&&s!=1)||a.tracks.size()>=Arrangement::maxTracks)return fail("Invalid track metadata.");
                t.muted=m!=0;t.solo=s!=0;a.tracks.push_back(std::move(t));
            }else if(kind=='C'){
                ArrangementClip c;c.id=id;
                if(!(row>>c.track>>c.source>>c.start>>c.offset>>c.length>>c.gainDb)||!eofLine(row)||!dbOK(c.gainDb)||!timeOK(c.start,c.length,a.rate)||a.clips.size()>=Arrangement::maxClips)return fail("Invalid clip metadata.");
                a.clips.push_back(c);
            }else return fail("Unknown project record.");
        }
        if(!ended||std::getline(f,line))return fail("Incomplete or trailing project records.");
        for(const auto& c:a.clips){
            auto s=std::find_if(links.begin(),links.end(),[&](const auto& l){return l.id==c.source;});
            if(findID(a.tracks,c.track)==a.tracks.end()||s==links.end()||c.offset>s->frames||c.length>s->frames-c.offset)return fail("Invalid clip references or trim.");
        }
        for(const auto& l:links){
            WaveClip pcm;if(!readWaveFile(l.path,pcm,e))return false;
            if(pcm.sampleRate!=a.rate||pcm.frames()!=l.frames||fingerprint(pcm)!=l.fingerprint)return fail("Linked WAV changed since the project was saved.");
            a.sources.push_back({l.id,l.path,std::make_shared<const WaveClip>(std::move(pcm)),l.fingerprint});
        }
        // Only after complete validation, transactional replace; open starts a new history.
        state_=std::move(a);undo_.clear();redo_.clear();next_=next;return true;
    }catch(const std::exception&){return fail("Open failed: memory or file access.");}
}
ArrangementRenderer::ArrangementRenderer(Arrangement a):snapshot_(std::move(a)),master_(fixed(amp(snapshot_.masterDb))){
    if(!rateOK(snapshot_.rate)||snapshot_.tracks.size()>Arrangement::maxTracks||snapshot_.clips.size()>Arrangement::maxClips||!dbOK(snapshot_.masterDb))throw std::invalid_argument("Invalid arrangement snapshot");
    bool hasSolo=std::any_of(snapshot_.tracks.begin(),snapshot_.tracks.end(),[](const auto& t){return t.solo;});
    for(const auto& t:snapshot_.tracks){
        if(!dbOK(t.trimDb)||!dbOK(t.faderDb)||!panOK(t.balance))throw std::invalid_argument("Invalid track mix");
        strips_.push_back({fixed(amp(t.trimDb)),fixed(amp(t.faderDb)),fixed(!t.muted&&(!hasSolo||t.solo)?1:0),fixed(t.balance),fixed(1)});
    }
    for(const auto& c:snapshot_.clips){
        auto s=findID(snapshot_.sources,c.source);auto t=findID(snapshot_.tracks,c.track);
        if(s==snapshot_.sources.end()||!s->pcm||s->pcm->sampleRate!=snapshot_.rate||s->pcm->right.size()!=s->pcm->left.size()||t==snapshot_.tracks.end()||!timeOK(c.start,c.length,snapshot_.rate)||c.offset>s->pcm->frames()||c.length>s->pcm->frames()-c.offset||!dbOK(c.gainDb))throw std::invalid_argument("Invalid clip snapshot");
        voices_.push_back({std::size_t(t-snapshot_.tracks.begin()),s->pcm.get(),c.start,c.offset,c.length,amp(c.gainDb)});
    }
}
void ArrangementRenderer::render(std::uint64_t from,float* out,std::size_t frames) noexcept{
    if(!out||!frames)return;
    const auto end=duration();
    for(std::size_t done=0;done<frames;){
        const auto n=std::min<std::size_t>(256,frames-done);
        auto block=from>end||done>end-from?end:from+done;
        std::fill_n(mixL_.data(),n,0.0f);std::fill_n(mixR_.data(),n,0.0f);
        for(std::size_t j=0;j<strips_.size();++j){
            std::fill_n(l_.data(),n,0.0f);std::fill_n(r_.data(),n,0.0f);
            for(const auto& v:voices_){
                if(v.track!=j||v.start>=block+n||v.start+v.length<=block)continue;
                auto b=std::max(v.start,block),e=std::min(v.start+v.length,block+n);
                auto fade=std::max<std::uint64_t>(1,std::min<std::uint64_t>(snapshot_.rate/200,v.length/4));
                for(auto p=b;p<e;++p){
                    auto i=p-block,k=p-v.start,src=v.offset+k;
                    // Fixed-time clip-edge declick (up to 5ms), exact position/length, no state.
                    auto env=std::min(1.0f,float(std::min(k,v.length-1-k))/float(fade));
                    l_[i]+=v.pcm->left[src]*(v.gain*env);r_[i]+=v.pcm->right[src]*(v.gain*env);
                }
            }
            auto& s=strips_[j];DAWStripMeter meter{};
            daw_strip_trim(l_.data(),r_.data(),long(n),&s.trim);
            daw_strip_fader_pan(l_.data(),r_.data(),long(n),DAW_PAN_BALANCE_REST,&s.fader,&s.audible,&s.pan,&s.width,nullptr,&meter);
            for(std::size_t i=0;i<n;++i){mixL_[i]+=l_[i];mixR_[i]+=r_[i];}
        }
        daw_strip_trim(mixL_.data(),mixR_.data(),long(n),&master_);
        for(std::size_t i=0;i<n;++i){out[2*(done+i)]=mixL_[i];out[2*(done+i)+1]=mixR_[i];}
        done+=n;
    }
}
bool exportArrangement(const Arrangement& a,const std::filesystem::path& path,std::string& e){
    e.clear();
    try{
        ArrangementRenderer renderer(a);auto frames=renderer.duration();
        if(!frames||frames>(std::numeric_limits<std::uint32_t>::max()-48)/8){e="Empty or too large for RIFF/WAVE.";return false;}
        if(path.extension()!=".wav"||!safeOutput(path,a,e)){if(e.empty())e="Use a new .wav file.";return false;}
        NewFile out(path);if(!out.ready()){e="Could not create temporary WAV.";return false;}
        std::ofstream f(out.temp(),std::ios::binary);auto bytes=static_cast<std::uint32_t>(frames*8);
        f.write("RIFF",4);write32(f,48+bytes);f.write("WAVEfmt ",8);write32(f,16);
        write16(f,3);write16(f,2);write32(f,a.rate);write32(f,a.rate*8);write16(f,8);write16(f,32);
        f.write("fact",4);write32(f,4);write32(f,static_cast<std::uint32_t>(frames));f.write("data",4);write32(f,bytes);
        std::array<float,512> data{};
        for(std::uint64_t p=0;p<frames;){
            auto n=std::min<std::uint64_t>(256,frames-p);renderer.render(p,data.data(),n);
            for(std::size_t i=0;i<2*n;++i)write32(f,std::bit_cast<std::uint32_t>(data[i]));
            if(!f){e="WAV write failed.";return false;}p+=n;
        }
        f.close();if(!f){e="Could not finalize WAV.";return false;}return out.publish(e);
    }catch(const std::exception&){e="Render/export failed: invalid snapshot, memory or file access.";return false;}
}
}
