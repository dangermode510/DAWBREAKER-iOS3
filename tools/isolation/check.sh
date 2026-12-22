#!/bin/sh
# R TRACK ISOLATION on Linux (no Xcode): a gain on one track, same-type plug-ins on two tracks,
# selecting tracks and live notes never reach another track; note-off leaves no stuck note.
# Built by the tools/dspsession recipe (the real mixer graph and stock effects, native C++ core).
# Usage: SWIFTC=path/to/swiftc tools/isolation/check.sh
set -e
here=$(cd "$(dirname "$0")" && pwd)
MAIN="$here/main.swift" sh "$here/../dspsession/check.sh"
