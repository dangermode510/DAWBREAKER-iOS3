#!/bin/sh
# R KNOB TAPER, on Linux (no Xcode): every continuous control of every 500-series module (listed
# and retired) and every stock plug-in (through the plug-in host and its glide; PITCHLINE has its
# own audit, tools/pitchline) rendered on the real DSP at every 1 % of its travel (taper.swift has
# the rules):
#   READOUT   the value shown has its unit, reads back to the same travel, moves one way only;
#   TRAVEL    no flat 10 % span and the first 1 % already does something;
#   EVEN      amount knobs (MIX, DEPTH, AMOUNT …): x % of the knob gives about x % of the effect;
#   RESPONSE  a jump from 20 % to 80 % (and back) is 90 % heard within 8 ms of an instant jump,
#             and adds no click (no burst above 8 kHz over either steady setting).
# A finding the circuit explains (a passive tone stack, a threshold above the program, a step) is
# printed as a note with its reason (KnobClass in taper.swift), not failed. A stock plug-in knob
# that does nothing at the defaults (its band or mode is off) is judged with that switched on.
# MS26 (ms26_main.swift): every panel knob on the real voice bank, read with the panel's own text.
# RED CLIP and CONSOLE E (rcce_main.swift): their DSP, read with their faces' own text.
# QUICK SAMPLER (qs_main.swift): its engine playing a looped sample, a turn published as the face does.
# MIXER (mixer_main.swift): the channel strip's fader, pan, spread, trim and send code with the mixer's laws and readouts.
# Usage: SWIFTC=path/to/swiftc tools/knobtaper/check.sh
#        KT_ONLY=NAME (display name or type ID) for one module or plug-in, KT_SKIP=travel|response to
#        leave a part out, KT_PART=modules|kits|ms26|rcce|qs|mixer for one family.
set -e
here=$(cd "$(dirname "$0")" && pwd)
export SWIFTC=${SWIFTC:-${1:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
part=${KT_PART:-modules kits ms26 rcce qs mixer}
status=0
case "$part" in *modules*) sh "$here/build_modules.sh" "$work"; "$work/modules" || status=1 ;; esac
case "$part" in *kits*) sh "$here/build_kits.sh" "$work"; "$work/kits" || status=1 ;; esac
case "$part" in *rcce*) mkdir -p "$work/rcw"; sh "$here/build_rcce.sh" "$work/rcw"; "$work/rcw/rcce" || status=1 ;; esac
case "$part" in *qs*) mkdir -p "$work/qsw"; sh "$here/build_qs.sh" "$work/qsw"; "$work/qsw/qs" || status=1 ;; esac
case "$part" in *mixer*) mkdir -p "$work/mxw"; sh "$here/build_mixer.sh" "$work/mxw"; "$work/mxw/mixer" || status=1 ;; esac
case "$part" in *ms26*) mkdir -p "$work/ms26w"; sh "$here/build_ms26.sh" "$work/ms26w"; (cd "$work/ms26w" && ./ms26) || status=1 ;; esac
exit $status
