#!/bin/sh
# Sends blend on Linux (no Xcode), with the real engine (built as tools/dspsession builds it):
# one track sends to eight auxes at once, each aux with its own reverb, delay or modulation, in
# all three send modes, and every send adds its own share without touching any other:
# • each aux plays exactly what it plays with only its own send up (to the sample);
# • the master is the track plus every aux, summed;
# • turning one send up, down or round while another plays leaves the other untouched;
# • a send switched on mid-play (the engine rebuilds its graph) leaves the sends already playing
#   untouched;
# • aux into aux: an aux fed by a track and by another aux plays the sum of both;
# • delay compensation: with a delaying plug-in on one aux, the master is still every path summed,
#   each moved by its compensation delay.
# Usage: SWIFTC=path/to/swiftc tools/sendblend/check.sh
set -e
here=$(cd "$(dirname "$0")" && pwd)
EXTRA="$here/../../DAWBREAKER.swiftpm/Model/DelayCompensation.swift" MAIN="$here/main.swift" exec sh "$here/../dspsession/check.sh"
