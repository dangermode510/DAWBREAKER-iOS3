// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
#include "playback_engine.h"
#include <algorithm>
#include <bit>
#include <cmath>
#include <stdexcept>
#include <utility>

namespace dawdesktop {
namespace {
DAWGlide glide(float value,float coefficient) noexcept { return {value,value,coefficient,true}; }
void target(DAWGlide& g,float value) noexcept {
    if (g.target!=value) { g.target=value; g.settled=false; }
}
}
PlaybackEngine::PlaybackEngine(WaveClip clip):clip_(std::move(clip)) {
    if (clip_.sampleRate<8000 || clip_.sampleRate>192000 ||
        clip_.left.empty() || clip_.left.size()!=clip_.right.size())
        throw std::invalid_argument("invalid decoded desktop clip");
    const float coef=std::exp(-1.0f/(0.008f*float(clip_.sampleRate)));
    trim_=glide(1,coef); fader_=glide(1,coef); audible_=glide(1,coef);
    pan_=glide(0,coef); width_=glide(1,coef);
    fadeFrames_=static_cast<std::uint32_t>(std::max<std::uint64_t>(1, std::min<std::uint64_t>(clip_.sampleRate/200,clip_.frames()/4))); // up to 5 ms declick
}

bool PlaybackEngine::enqueue(Command c) noexcept {
    // Producer publishes one complete command, consumer releases its slot after copying.
    const auto head=head_.load(std::memory_order_relaxed);
    const auto next=(head+1)%queueSize;
    if (next==tail_.load(std::memory_order_acquire)) return false;
    queue_[head]=c;
    head_.store(next,std::memory_order_release);
    return true;
}
bool PlaybackEngine::play() noexcept { return enqueue({Kind::play}); }
bool PlaybackEngine::pause() noexcept { return enqueue({Kind::pause}); }
bool PlaybackEngine::stop() noexcept { return enqueue({Kind::stop}); }
bool PlaybackEngine::seek(std::uint64_t frame) noexcept {
    return frame<=frames() && enqueue({Kind::seek,frame,0});
}
bool PlaybackEngine::setGain(Kind kind,float db) noexcept {
    if (!std::isfinite(db) || db < -90 || db > 12) return false;
    return enqueue({kind,0,std::pow(10.0f,db/20.0f)});
}
bool PlaybackEngine::trimDB(float db) noexcept { return setGain(Kind::trim,db); }
bool PlaybackEngine::faderDB(float db) noexcept { return setGain(Kind::fader,db); }
bool PlaybackEngine::mute(bool on) noexcept { return enqueue({Kind::mute,0,on?0.0f:1.0f}); }
bool PlaybackEngine::balance(float pan) noexcept {
    return std::isfinite(pan) && pan>=-1 && pan<=1 && enqueue({Kind::balance,0,pan});
}
PlaybackEngine::Status PlaybackEngine::status() const noexcept {
    return {reportedFrame_.load(std::memory_order_relaxed),
            reportedPlaying_.load(std::memory_order_relaxed)!=0,
            std::bit_cast<float>(reportedPeakBits_.load(std::memory_order_relaxed))};
}
void PlaybackEngine::restartFade() noexcept {
    fromL_=lastL_; fromR_=lastR_; fadeRemaining_=fadeFrames_;
}
void PlaybackEngine::drainCommands() noexcept {
    // Bound work even if the producer continuously writes as we drain.
    auto tail=tail_.load(std::memory_order_relaxed);
    const auto end=head_.load(std::memory_order_acquire);
    bool positionChanged=false;
    while(tail!=end) {
        const auto c=queue_[tail];
        tail=(tail+1)%queueSize;
        tail_.store(tail,std::memory_order_release);
        switch(c.kind) {
        case Kind::play:
            if (!playing_) {
                if (cursor_==frames()) cursor_=0;
                playing_=true; positionChanged=true;
            }
            break;
        case Kind::pause:
            if (playing_) { playing_=false; positionChanged=true; }
            break;
        case Kind::stop:
            if (playing_ || cursor_!=0) { cursor_=0; playing_=false; positionChanged=true; }
            break;
        case Kind::seek:
            if (cursor_!=c.frame) { cursor_=c.frame; positionChanged=true; }
            if (cursor_==frames()) playing_=false;
            break;
        case Kind::trim: target(trim_,c.value); break;
        case Kind::fader: target(fader_,c.value); break;
        case Kind::mute: target(audible_,c.value); break;
        case Kind::balance: target(pan_,c.value); break;
        }
    }
    if (positionChanged) restartFade();
}
void PlaybackEngine::render(float* output,std::size_t framesRequested) noexcept {
    if (!output || !framesRequested) return;
    drainCommands();
    float peak=0;
    for(std::size_t done=0;done<framesRequested;) {
        const auto count=std::min(renderBlock,framesRequested-done);
        for(std::size_t i=0;i<count;++i) {
            float l=0,r=0;
            if (playing_ && cursor_<frames()) {
                // Fade the final 5 ms while retaining exact sample position.
                const auto left=frames()-cursor_;
                const auto envelope=std::min(1.0f,float(left-1)/float(fadeFrames_));
                l=clip_.left[static_cast<std::size_t>(cursor_)]*envelope;
                r=clip_.right[static_cast<std::size_t>(cursor_)]*envelope;
                if (++cursor_==frames()) playing_=false;
            }
            if (fadeRemaining_) {
                const float t=1.0f-float(fadeRemaining_)/float(fadeFrames_);
                l=fromL_+(l-fromL_)*t;
                r=fromR_+(r-fromR_)*t;
                --fadeRemaining_;
            }
            l_[i]=lastL_=l; r_[i]=lastR_=r;
        }
        const auto n=static_cast<long>(count); // count <= 256 on LP64 and LLP64
        daw_strip_trim(l_.data(),r_.data(),n,&trim_);
        DAWStripMeter meter{};
        const auto mode=pan_.settled ? DAW_PAN_BALANCE_REST:DAW_PAN_BALANCE_MOVING;
        daw_strip_fader_pan(l_.data(),r_.data(),n,mode,&fader_,&audible_,&pan_,&width_,nullptr,&meter);
        peak=std::max(peak,std::max(meter.peakLeft,meter.peakRight));
        for(std::size_t i=0;i<count;++i) {
            output[2*(done+i)]=l_[i]; output[2*(done+i)+1]=r_[i];
        }
        done+=count;
    }
    reportedFrame_.store(cursor_,std::memory_order_relaxed);
    reportedPlaying_.store(playing_?1:0,std::memory_order_relaxed);
    reportedPeakBits_.store(std::bit_cast<std::uint32_t>(peak),std::memory_order_relaxed);
}
}
