#!/bin/sh
# macOS, Swift and ffmpeg. Real AVFoundation converter, synthetic media only.
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ffmpeg -loglevel error -f lavfi -i "color=c=black:s=32x32:r=10:d=1" \
    -f lavfi -i "aevalsrc=0.4*sin(2*PI*220*t)|0.2*sin(2*PI*440*t):s=44100:d=1" \
    -c:v mpeg4 -c:a pcm_s16le -shortest "$work/source.mov"
ffmpeg -loglevel error -i "$work/source.mov" -vn -c:a pcm_f32le "$work/stereo.wav"
ffmpeg -loglevel error -i "$work/source.mov" -vn -c:a aac -b:a 192k "$work/stereo.m4a"
ffmpeg -loglevel error -f lavfi -i "color=c=black:s=32x32:r=10:d=1" \
    -f lavfi -i "sine=frequency=330:sample_rate=32000:duration=1" \
    -c:v mpeg4 -c:a pcm_s16le -shortest "$work/mono.mov"
ffmpeg -loglevel error -i "$work/mono.mov" -vn -c:a pcm_f32le "$work/mono.wav"
ffmpeg -loglevel error -i "$work/source.mov" -an -c:v copy "$work/silent.mov"
printf 'not a media file' > "$work/corrupt.wav"
MACOSX_DEPLOYMENT_TARGET=14.0 swiftc -O -swift-version 5 -parse-as-library "$root/DAWBREAKER.swiftpm/Engine/SampleLinkImport.swift" \
    "$root/DAWBREAKER.swiftpm/Engine/SampleLink.swift" "$root/DAWBREAKER.swiftpm/Engine/SampleVideoSource.swift" \
    "$root/DAWBREAKER.swiftpm/Model/ImportLimits.swift" "$root/tools/samplelinkwav/main.swift" -o "$work/check"
"$work/check" "$work"
