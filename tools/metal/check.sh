#!/bin/sh
# The shared Metal renderer (Graphics/) on Linux, no Xcode and no GPU: the instance and uniform
# layouts against Graphics/DrawShaders.metal, DrawBatch's packing and culling, and the shader's
# coverage arithmetic (a line-for-line Swift copy of the .metal functions) against a 16 x 16
# supersampled reference rasteriser of the same shapes the old SwiftUI Canvas filled (bands,
# outlines, notes, clip marks, dots, clipped round strokes), at 2x with aligned and fractional
# positions and translucent layers. Plus source rules: the moved views draw through MetalDrawing,
# shaders are compiled at build time and presented with the Core Animation transaction.
# Usage: tools/metal/check.sh   (SWIFTC=/path/to/swiftc to pick a toolchain)
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${SWIFTC:-swiftc}
OUT=$(mktemp -d)
"$SWIFTC" -O "$APP/Graphics/DrawList.swift" "$here/main.swift" -o "$OUT/metal"
"$OUT/metal" "$APP" "$here/.."
