// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
#include "playback_engine.h"
#include "miniaudio.h"
#include <algorithm>
#include <cmath>
#include <iomanip>
#include <iostream>
#include <limits>
#include <sstream>
#include <string>
#include <utility>

namespace {
void playback(ma_device* device,void* output,const void*,ma_uint32 frameCount) {
    static_cast<dawdesktop::PlaybackEngine*>(device->pUserData)->render(static_cast<float*>(output),frameCount);
}
class Device {
    ma_context context_{};
    ma_device device_{};
    bool contextReady_=false,deviceReady_=false;
public:
    Device()=default;
    Device(const Device&)=delete;
    Device& operator=(const Device&)=delete;
    ~Device() {
        // uninit stops playback and joins its callback before engine ownership can end.
        if (deviceReady_) ma_device_uninit(&device_);
        if (contextReady_) ma_context_uninit(&context_);
    }
    bool start(dawdesktop::PlaybackEngine& engine) {
#if defined(_WIN32)
        ma_backend backends[]={ma_backend_wasapi};
#elif defined(__APPLE__)
        ma_backend backends[]={ma_backend_coreaudio};
#elif defined(__linux__)
        ma_backend backends[]={ma_backend_pulseaudio,ma_backend_alsa,ma_backend_jack};
#else
#error Unsupported platform for DAWBREAKER audio device host
#endif
        auto result=ma_context_init(backends,ma_uint32(sizeof(backends)/sizeof(backends[0])),nullptr,&context_);
        if (result!=MA_SUCCESS) return failure("Could not locate a real audio output backend",result);
        contextReady_=true;
        auto cfg=ma_device_config_init(ma_device_type_playback);
        cfg.playback.format=ma_format_f32;
        cfg.playback.channels=2;
        cfg.sampleRate=engine.sampleRate();
        cfg.periodSizeInFrames=256;
        cfg.dataCallback=playback;
        cfg.pUserData=&engine;
        result=ma_device_init(&context_,&cfg,&device_);
        if (result!=MA_SUCCESS) return failure("Could not open the default audio output",result);
        deviceReady_=true;
        result=ma_device_start(&device_);
        if (result!=MA_SUCCESS) return failure("Could not start audio output",result);
        return true;
    }
    static bool failure(const char* action,ma_result result) {
        std::cerr<<action<<": "<<ma_result_description(result)<<" ("<<result<<")\n";
        return false;
    }
};
void commands() {
    std::cout<<"Commands: play | pause | stop | seek <seconds> | trim <dB> | fader <dB>\n"
             <<"          balance <-1..1> | mute | unmute | status | help | quit\n"
             <<"Trim and fader range -90 to +12 dB. Stop returns to the beginning.\n";
}
int run(const std::filesystem::path& path) {
    dawdesktop::WaveClip clip;
    std::string error;
    if (!dawdesktop::readWaveFile(path,clip,error)) { std::cerr<<error<<"\n"; return 2; }
    std::cout<<"Opened local WAV: "<<clip.sourceChannels<<" channel(s), "<<clip.sampleRate<<" Hz, "
             <<clip.frames()<<" frames.\n";
    dawdesktop::PlaybackEngine engine(std::move(clip));
    if (!engine.faderDB(-12)) { std::cerr<<"Could not initialize audition fader.\n"; return 2; }
    Device device;  // Destroyed before engine; no callback may outlive it.
    if (!device.start(engine)) return 3;
    std::cout<<"Native desktop playback host (single clip). Ready, fader at -12 dB. "
             <<"Set a comfortable system volume before playing.\n";
    commands();
    for(std::string line;std::cout<<"> "<<std::flush,std::getline(std::cin,line);) {
        std::istringstream input(line);
        std::string command,extra;
        if (!(input>>command)) continue;
        bool good=true;
        if (command=="seek" || command=="trim" || command=="fader" || command=="balance") {
            double v=0;
            if (!(input>>v) || !std::isfinite(v) || (input>>extra)) {
                std::cout<<"Enter one finite number.\n"; continue;
            }
            if (command=="seek") {
                if (v<0 || v>double(engine.frames())/engine.sampleRate()) good=false;
                else good=engine.seek(std::min(engine.frames(),static_cast<std::uint64_t>(std::llround(v*engine.sampleRate()))));
            } else if (command=="trim") good=engine.trimDB(static_cast<float>(v));
            else if (command=="fader") good=engine.faderDB(static_cast<float>(v));
            else good=engine.balance(static_cast<float>(v));
        } else {
            if (input>>extra) { std::cout<<"Unexpected arguments.\n"; continue; }
            if (command=="quit" || command=="exit") break;
            if (command=="play") good=engine.play();
            else if (command=="pause") good=engine.pause();
            else if (command=="stop") good=engine.stop();
            else if (command=="mute") good=engine.mute(true);
            else if (command=="unmute") good=engine.mute(false);
            else if (command=="help") commands();
            else if (command=="status") {
                const auto state=engine.status();
                std::cout<<(state.playing?"PLAY":"STOPPED")<<"  "<<std::fixed<<std::setprecision(3)
                         <<double(state.frame)/engine.sampleRate()<<" / "
                         <<double(engine.frames())/engine.sampleRate()<<" s  peak ";
                if(state.peak>0) std::cout<<20.0*std::log10(state.peak)<<" dBFS";
                else std::cout<<"-inf dBFS";
                std::cout<<'\n';
            } else { std::cout<<"Unknown command. Type help.\n"; continue; }
        }
        if (!good) std::cout<<"Command refused (invalid range or callback command queue full).\n";
    }
    return 0;
}
int entry(int argc,const std::filesystem::path& arg) {
    if (argc==2 && arg=="--help") {
        std::cout<<"DAWBREAKER desktop audio host\nUsage: daw_desktop_player <local.wav>\n";
        commands(); return 0;
    }
    if (argc!=2 || arg.empty()) { std::cerr<<"Usage: daw_desktop_player <local.wav>\n"; return 1; }
    try { return run(arg); }
    catch (const std::exception& e) { std::cerr<<"Player stopped: "<<e.what()<<"\n"; return 2; }
}
}
#if defined(_WIN32)
int wmain(int argc,wchar_t** argv) { return entry(argc,argc==2?std::filesystem::path(argv[1]):std::filesystem::path{}); }
#else
int main(int argc,char** argv) { return entry(argc,argc==2?std::filesystem::path(argv[1]):std::filesystem::path{}); }
#endif
