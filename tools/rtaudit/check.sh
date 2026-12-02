#!/bin/sh
# R RT AUDIT on Linux (no Xcode): the audio thread neither allocates nor waits on a lock. Builds
# the real mixer graph the way tools/dspsession does, with every built-in effect loaded, and
# counts heap allocations and waiting mutex locks made while each render block (and the
# block-boundary work the engine does on the audio thread) runs, through an interposed malloc
# (tools/rtaudit/rtcount.c). FRAMES=64 for small buffers, BLOCKS=n for a longer run. To find an
# allocation: TRACE=1 counts the block-boundary work and the render apart and tries each effect
# alone; RT_TRACE=n prints the first n allocation stacks (add EXTRA="-Xlinker --export-dynamic -g"
# and symbolize the dspsession offsets with llvm-symbolizer); EFFECTS=0, NOMIDI=1, NOSEQ=1 shrink
# the session. Then R BYPASS CLICKS: each effect fades out of and back into circuit on a
# 220 Hz sine without a step larger than its own steady signal's (a hard switch for comparison).
# Usage: SWIFTC=path/to/swiftc tools/rtaudit/check.sh
set -e
here=$(cd "$(dirname "$0")" && pwd)
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
cc -O2 -shared -fPIC -o "$W/librtcount.so" "$here/rtcount.c" -ldl
# Built by the dspsession recipe around this check's main; the counter is preloaded but only
# counts while the test arms it.
LD_PRELOAD="$W/librtcount.so" MAIN="$here/main.swift" sh "$here/../dspsession/check.sh"
