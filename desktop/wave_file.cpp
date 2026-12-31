// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
#include "wave_file.h"
#include <algorithm>
#include <array>
#include <bit>
#include <cmath>
#include <cstring>
#include <fstream>
#include <limits>
#include <utility>

namespace dawdesktop {
namespace {
constexpr std::uint64_t maxStereoBytes = 256ULL * 1024 * 1024;
constexpr std::uint64_t maxContainerBytes = 512ULL * 1024 * 1024;
std::uint16_t le16(const unsigned char* p) noexcept {
    return std::uint16_t(p[0]) | (std::uint16_t(p[1]) << 8);
}
std::uint32_t le32(const unsigned char* p) noexcept {
    return std::uint32_t(p[0]) | (std::uint32_t(p[1]) << 8) |
           (std::uint32_t(p[2]) << 16) | (std::uint32_t(p[3]) << 24);
}
bool same(const unsigned char* p, const char* id) noexcept { return std::memcmp(p,id,4)==0; }
bool read(std::ifstream& f, unsigned char* p, std::size_t n) {
    return bool(f.read(reinterpret_cast<char*>(p), static_cast<std::streamsize>(n)));
}
bool seek(std::ifstream& f, std::uint64_t pos) { return bool(f.seekg(static_cast<std::streamoff>(pos))); }
float decode(const unsigned char* p, unsigned bits, bool floating) noexcept {
    if (floating) return std::bit_cast<float>(le32(p));
    switch (bits) {
    case 8: return (int(p[0])-128)/128.0f;
    case 16: {
        const auto u=std::int32_t(le16(p));
        return float(u >= 32768 ? u-65536 : u)/32768.0f;
    }
    case 24: {
        const auto u=std::int32_t(p[0]) | (std::int32_t(p[1])<<8) | (std::int32_t(p[2])<<16);
        return float(u >= 8388608 ? u-16777216 : u)/8388608.0f;
    }
    case 32: return static_cast<float>(double(std::bit_cast<std::int32_t>(le32(p)))/2147483648.0);
    default: return 0.0f;
    }
}
}

bool readWaveFile(const std::filesystem::path& path, WaveClip& result, std::string& error) {
    error.clear();
    auto fail=[&](const char* text){ error=text; return false; };
    try {
        std::error_code ec;
        if (!std::filesystem::is_regular_file(path,ec) || ec) return fail("Choose a regular local WAV file.");
        const auto fileBytes=std::filesystem::file_size(path,ec);
        if (ec || fileBytes<12 || fileBytes>maxContainerBytes) return fail("WAV is empty, oversized or inaccessible.");
        std::ifstream f(path,std::ios::binary);
        std::array<unsigned char,40> h{};
        if (!read(f,h.data(),12) || !same(h.data(),"RIFF") || !same(h.data()+8,"WAVE"))
            return fail("Only little-endian RIFF/WAVE files are supported.");
        const auto riffEnd=8ULL+le32(h.data()+4);
        if (riffEnd<12 || riffEnd>fileBytes) return fail("Incomplete WAV container.");

        bool haveFormat=false,haveData=false,floating=false;
        unsigned channels=0,bits=0,align=0;
        std::uint32_t rate=0;
        std::uint64_t dataOffset=0,dataSize=0;
        unsigned chunks=0;
        for (std::uint64_t pos=12;pos<riffEnd;) {
            if (++chunks>4096 || riffEnd-pos<8 || !seek(f,pos) || !read(f,h.data(),8))
                return fail("Invalid or overly complex WAV chunk table.");
            const auto size=std::uint64_t(le32(h.data()+4));
            const auto offset=pos+8;
            if (size>riffEnd-offset || (size+(size&1))>riffEnd-offset)
                return fail("Incomplete WAV chunk.");
            if (same(h.data(),"fmt ")) {
                if (haveFormat || size<16 || !read(f,h.data(),static_cast<std::size_t>(std::min<std::uint64_t>(size,h.size()))))
                    return fail("Invalid WAV format chunk.");
                haveFormat=true;
                auto format=le16(h.data());
                channels=le16(h.data()+2); rate=le32(h.data()+4);
                const auto byteRate=le32(h.data()+8);
                align=le16(h.data()+12); bits=le16(h.data()+14);
                if (format==0xfffe) {
                    // KSDATAFORMAT_SUBTYPE_PCM / IEEE_FLOAT. Reject packed-valid-bit and
                    // unknown formats instead of guessing an audio layout.
                    static constexpr unsigned char tail[14]={0,0,0,0,0x10,0,0x80,0,0,0xaa,0,0x38,0x9b,0x71};
                    if (size<40 || le16(h.data()+16)<22 || le16(h.data()+18)!=bits ||
                        le16(h.data()+16)>size-18 || std::memcmp(h.data()+26,tail,sizeof(tail))!=0)
                        return fail("Unsupported WAVEFORMATEXTENSIBLE format.");
                    format=le16(h.data()+24);
                }
                floating=format==3;
                if ((!floating && format!=1) || (channels!=1 && channels!=2) ||
                    rate<8000 || rate>192000 ||
                    (floating ? bits!=32 : (bits!=8 && bits!=16 && bits!=24 && bits!=32)) ||
                    align!=channels*(bits/8) || byteRate!=std::uint64_t(rate)*align)
                    return fail("Use mono/stereo PCM8/16/24/32 or float32 WAV at 8–192 kHz.");
            } else if (same(h.data(),"data")) {
                if (haveData) return fail("Multiple WAV data chunks are unsupported.");
                haveData=true; dataOffset=offset; dataSize=size;
            }
            pos=offset+size+(size&1);
        }
        if (!haveFormat || !haveData || !align || !dataSize || dataSize%align)
            return fail("Missing or incomplete WAV audio frames.");
        const auto frames=dataSize/align;
        if (frames>maxStereoBytes/(2*sizeof(float))) return fail("WAV exceeds the 256 MiB decoded playback budget.");
        WaveClip candidate;
        candidate.sampleRate=rate; candidate.sourceChannels=static_cast<std::uint16_t>(channels);
        candidate.left.resize(static_cast<std::size_t>(frames)); candidate.right.resize(static_cast<std::size_t>(frames));
        std::array<unsigned char,16384> block{};
        if (!seek(f,dataOffset)) return fail("Could not seek to WAV audio.");
        for (std::uint64_t i=0;i<frames;) {
            const auto count=std::min(frames-i,std::uint64_t(block.size()/align));
            if (!read(f,block.data(),static_cast<std::size_t>(count*align))) return fail("WAV changed or ended during import.");
            for (std::uint64_t k=0;k<count;++k) {
                const auto* ptr=block.data()+k*align;
                const auto l=decode(ptr,bits,floating);
                const auto r=channels==2?decode(ptr+bits/8,bits,floating):l;
                // A valid float WAV may exceed unity but must be finite and reasonably bounded.
                if (!std::isfinite(l) || !std::isfinite(r) || std::fabs(l)>64 || std::fabs(r)>64)
                    return fail("WAV contains invalid or extreme floating point audio.");
                candidate.left[static_cast<std::size_t>(i+k)]=l;
                candidate.right[static_cast<std::size_t>(i+k)]=r;
            }
            i+=count;
        }
        result=std::move(candidate); // Existing clip is untouched on failure.
        return true;
    } catch (const std::exception&) {
        return fail("Insufficient memory or file access while importing WAV.");
    }
}
}
