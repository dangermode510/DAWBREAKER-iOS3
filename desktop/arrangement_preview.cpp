// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
#include "arrangement.h"
#ifdef DAW_DESKTOP_HAS_DEVICE
#include "playback_engine.h"
#include "miniaudio.h"
#include <algorithm>
#include <iostream>
#include <string>
namespace {
void callback(ma_device* device,void* out,const void*,ma_uint32 frames){
    static_cast<dawdesktop::PlaybackEngine*>(device->pUserData)->render(static_cast<float*>(out),frames);
}
struct Device {
    ma_context context{};ma_device device{};bool hasContext=false,hasDevice=false;
    ~Device(){if(hasDevice)ma_device_uninit(&device);if(hasContext)ma_context_uninit(&context);}
};
}
namespace dawdesktop {
bool previewArrangement(const Arrangement& a,std::string& e){
    e.clear();
    try{
        ArrangementRenderer renderer(a);const auto frames=renderer.duration();
        // Cap combined preview/linked data to the existing decoded memory budget.
        std::uint64_t bytes=0;for(const auto& s:a.sources)bytes+=s.pcm->frames()*8;
        if(!frames||frames>(Arrangement::maxPcmBytes-bytes)/8){e="Preview exceeds memory budget; export instead.";return false;}
        WaveClip mix;mix.sampleRate=a.rate;mix.sourceChannels=2;mix.left.resize(frames);mix.right.resize(frames);
        std::array<float,512> data{};
        for(std::uint64_t p=0;p<frames;){
            auto n=std::min<std::uint64_t>(256,frames-p);renderer.render(p,data.data(),n);
            for(std::size_t i=0;i<n;++i){mix.left[p+i]=data[2*i];mix.right[p+i]=data[2*i+1];}p+=n;
        }
        PlaybackEngine engine(std::move(mix));Device d;
#if defined(_WIN32)
        ma_backend backends[]={ma_backend_wasapi};
#elif defined(__APPLE__)
        ma_backend backends[]={ma_backend_coreaudio};
#elif defined(__linux__)
        ma_backend backends[]={ma_backend_pulseaudio,ma_backend_alsa,ma_backend_jack};
#endif
        auto check=[&](ma_result r){if(r==MA_SUCCESS)return true;e=ma_result_description(r);return false;};
        if(!check(ma_context_init(backends,sizeof(backends)/sizeof(backends[0]),nullptr,&d.context)))return false;
        d.hasContext=true;
        auto cfg=ma_device_config_init(ma_device_type_playback);
        cfg.playback.format=ma_format_f32;cfg.playback.channels=2;cfg.sampleRate=a.rate;cfg.periodSizeInFrames=256;cfg.dataCallback=callback;cfg.pUserData=&engine;
        if(!check(ma_device_init(&d.context,&cfg,&d.device)))return false;
        d.hasDevice=true;
        if(!check(ma_device_start(&d.device)))return false;
        // Preview at -12 dB for safe headphone listening; export uses project gain only.
        if(!engine.faderDB(-12)||!engine.play()){e="Playback command queue refused.";return false;}
        std::cout<<"Previewing immutable mix at -12 dB. Press Return to stop.\n";std::string stop;std::getline(std::cin,stop);
        return true; // Device joins callback before engine destructor.
    }catch(const std::exception&){e="Could not render/open preview.";return false;}
}
}
#else
namespace dawdesktop {
bool previewArrangement(const Arrangement&,std::string& e){e="Build with DAW_DESKTOP_PLAYER=ON for real-device preview.";return false;}
}
#endif
