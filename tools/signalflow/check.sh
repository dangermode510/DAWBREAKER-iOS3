#!/bin/sh
# Signal flow on Linux (no Xcode), with the real engine (built as tools/dspsession builds it):
# a track's sends into an aux that sends on to another aux (Logic's aux-to-aux), every aux's
# output summed on the master, Logic's solo (a channel silenced by another's solo sends nothing,
# Pre Fader included) and the Balance pan law (0 dB at the centre and on the near side, never a
# boost). Usage: SWIFTC=path/to/swiftc tools/signalflow/check.sh
set -e
here=$(cd "$(dirname "$0")" && pwd)
MAIN="$here/main.swift" exec sh "$here/../dspsession/check.sh"
