// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
#pragma once
#include "DAWNative.h"
#include "wave_file.h"
#include <array>
#include <cstdint>
#include <filesystem>
#include <memory>
#include <string>
#include <vector>

namespace dawdesktop {
using ID=std::uint64_t;
struct ArrangementSource {
    ID id{};
    std::filesystem::path path;
    std::shared_ptr<const WaveClip> pcm;
    std::uint64_t fingerprint{};
};
struct ArrangementTrack {
    ID id{};
    std::string name;
    float trimDb=0, faderDb=-12, balance=0;
    bool muted=false, solo=false;
};
struct ArrangementClip {
    ID id{},track{},source{};
    std::uint64_t start{},offset{},length{};
    float gainDb=0;
};
struct Arrangement {
    static constexpr std::size_t maxTracks=16, maxClips=512, maxSources=128;
    static constexpr std::uint64_t maxPcmBytes=256ULL*1024*1024;
    static constexpr std::uint64_t maxFrames=192000ULL*60*30;
    std::uint32_t rate=48000;
    float masterDb=0;
    std::vector<ArrangementSource> sources;
    std::vector<ArrangementTrack> tracks;
    std::vector<ArrangementClip> clips;
    std::uint64_t duration() const noexcept;
};
class ArrangementSession {
    Arrangement state_;
    std::vector<Arrangement> undo_,redo_;
    ID next_=1;
    bool commit(Arrangement&& next);
public:
    explicit ArrangementSession(std::uint32_t rate=48000);
    const Arrangement& state() const noexcept { return state_; }
    bool addTrack(const std::string& name);
    bool renameTrack(ID track,const std::string& name);
    bool removeTrack(ID track);
    bool importWave(ID track,std::uint64_t start,const std::filesystem::path&,std::string&);
    bool moveClip(ID clip,ID track,std::uint64_t start);
    bool trimClip(ID clip,std::uint64_t offset,std::uint64_t length);
    bool duplicateClip(ID clip,ID track,std::uint64_t start);
    bool removeClip(ID clip);
    bool clipGain(ID clip,float db);
    bool trackMix(ID track,float trim,float fader,float balance,bool muted,bool solo);
    bool master(float db);
    bool undo();
    bool redo();
    bool save(const std::filesystem::path&,std::string&) const;
    bool open(const std::filesystem::path&,std::string&);
};
// Fixed immutable snapshot. No audio-thread allocation or IO. The caller must
// keep the renderer alive and must not mutate the snapshot during device render.
class ArrangementRenderer {
    struct Voice { std::size_t track;const WaveClip* pcm;std::uint64_t start,offset,length;float gain; };
    struct Strip { DAWGlide trim,fader,audible,pan,width; };
    Arrangement snapshot_;
    std::vector<Voice> voices_;
    std::vector<Strip> strips_;
    DAWGlide master_;
    std::array<float,256> l_{},r_{},mixL_{},mixR_{};
public:
    explicit ArrangementRenderer(Arrangement snapshot);
    std::uint32_t sampleRate() const noexcept { return snapshot_.rate; }
    std::uint64_t duration() const noexcept { return snapshot_.duration(); }
    void render(std::uint64_t from,float* stereo,std::size_t frames) noexcept;
};
bool exportArrangement(const Arrangement&,const std::filesystem::path&,std::string&);
bool previewArrangement(const Arrangement&,std::string&);
}
