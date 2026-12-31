// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
#pragma once
#include <cstdint>
#include <filesystem>
#include <string>
#include <vector>

namespace dawdesktop {
// Immutable after import. Planar stereo also represents mono as identical channels.
struct WaveClip {
    std::uint32_t sampleRate{};
    std::uint16_t sourceChannels{};
    std::vector<float> left, right;
    std::uint64_t frames() const noexcept { return left.size(); }
};
// Bounded decoding. Holds no OS file access or decoder state after return.
bool readWaveFile(const std::filesystem::path& path, WaveClip& result, std::string& error);
}
