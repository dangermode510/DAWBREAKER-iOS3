// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
#pragma once
#include "wave_file.h"
#include "DAWNative.h"
#include <array>
#include <atomic>
#include <cstdint>

namespace dawdesktop {
// Single command producer (UI/console), single callback consumer. Imported clip owned
// by this engine; never replaced before device shutdown. Callback is allocation and I/O free.
class PlaybackEngine {
public:
    struct Status { std::uint64_t frame; bool playing; float peak; };
    explicit PlaybackEngine(WaveClip clip);
    ~PlaybackEngine() = default;
    PlaybackEngine(const PlaybackEngine&)=delete;
    PlaybackEngine& operator=(const PlaybackEngine&)=delete;
    // False means invalid input or full bounded queue; callers must report it.
    bool play() noexcept;
    bool pause() noexcept;
    bool stop() noexcept;
    bool seek(std::uint64_t frame) noexcept;
    bool trimDB(float db) noexcept;
    bool faderDB(float db) noexcept;
    bool mute(bool on) noexcept;
    bool balance(float pan) noexcept;
    std::uint32_t sampleRate() const noexcept { return clip_.sampleRate; }
    std::uint64_t frames() const noexcept { return clip_.frames(); }
    Status status() const noexcept;
    void render(float* interleaved, std::size_t frames) noexcept;
private:
    enum class Kind:std::uint8_t { play,pause,stop,seek,trim,fader,mute,balance };
    struct Command { Kind kind{}; std::uint64_t frame{}; float value{}; };
    static constexpr std::uint32_t queueSize=64;
    static constexpr std::size_t renderBlock=256;
    static_assert(std::atomic<std::uint32_t>::is_always_lock_free);
    static_assert(std::atomic<std::uint64_t>::is_always_lock_free);
    bool enqueue(Command c) noexcept;
    bool setGain(Kind kind,float db) noexcept;
    void drainCommands() noexcept;
    void restartFade() noexcept;
    WaveClip clip_;
    std::array<Command,queueSize> queue_{};
    std::atomic<std::uint32_t> head_{0},tail_{0};
    std::atomic<std::uint64_t> reportedFrame_{0};
    std::atomic<std::uint32_t> reportedPlaying_{0},reportedPeakBits_{0};
    // Callback-only state. DAWNative glides use the same kernel as iPad.
    std::uint64_t cursor_=0;
    bool playing_=false;
    DAWGlide trim_{},fader_{},audible_{},pan_{},width_{};
    std::uint32_t fadeFrames_=1,fadeRemaining_=0;
    float lastL_=0,lastR_=0,fromL_=0,fromR_=0;
    std::array<float,renderBlock> l_{},r_{};
};
}
