#!/bin/sh
# BreaKing built in (Stock/BreakBoss/ + Stock/BreaKingStock.swift) on Linux (no Xcode): its engine's
# CPU with a factory kit driven the way DAWBREAKER drives it, FX off and every FX on (2 % of one
# core budget); the pads' notes (C3 up) and keys (Z X C V / A S D F / Q W E R), R BREAKING PADS.
# Builds the engine files as they are; Linux stand-ins only for os_unfair_lock, CoreGraphics and
# the audio-file helpers. Usage: tools/breaking/check.sh [path/to/swiftc]
# MAIN=other/main.swift OUT_DIR=dir builds the same engine around another check (tools/soundlock)
# into dir/breaking and stops there.
set -e
here=$(cd "$(dirname "$0")" && pwd)
BB="$here/../../DAWBREAKER.swiftpm/Stock/BreakBoss"
SWIFTC=${1:-swiftc}
OUT=$(mktemp -d)
for f in DSPBasics DrumSynth KitBuffers KitLibrary KnockEngine KnockParams ModeProcessor PadSettings Realtime Sampler SamplerProcessor \
         SamplerVoice Voice FactoryKits GrooveGenerator LiveDrummer PatternBank PatternEdit Scales Persistence FaceplateLayout \
         StockSampleLibrary SoundLibrary SampleNames SampleEditor; do
  sed 's/^import os$/import Foundation/; s/^import CoreGraphics$//' "$BB/BB$f.swift" > "$OUT/BB$f.swift"
done
cp "$here/linux_stubs.swift" "$here/bench_main.swift" "$OUT/"
cp "$here/../../DAWBREAKER.swiftpm/Stock/BreaKingPadKeys.swift" "$here/../../DAWBREAKER.swiftpm/Model/ImportLimits.swift" "$OUT/"
if [ -n "$MAIN" ]; then
  rm "$OUT/bench_main.swift"; cp "$MAIN" "$OUT/main.swift"
  (cd "$OUT" && "$SWIFTC" -O -swift-version 5 *.swift -o "${OUT_DIR:?OUT_DIR is where the program goes}/breaking" 2>&1 | grep -v warning: | grep -B1 -A3 error: || true)
  rm -rf "$OUT"; exit 0
fi
# R BREAKING FACE: a face pad tap goes into the track's MIDI input (it records) when BreaKing's
# track is where the MIDI goes; its note off goes the same way; the Face 2 slider is gone.
APP="$here/../../DAWBREAKER.swiftpm"
face_fail=0
grep -q 'KnockController.dawPadNote?(controller, Pad.firstNote + pad' "$BB/BBScopeAndPads.swift" || { echo "FAIL R BREAKING FACE: a pad tap must offer its note to the track"; face_fail=1; }
grep -q 'if viaTrack {' "$BB/BBScopeAndPads.swift" || { echo "FAIL R BREAKING FACE: a taken press must end through the track"; face_fail=1; }
grep -q 'installBreaKingPadNotes()' "$APP/Model/Session.swift" || { echo "FAIL R BREAKING FACE: the session must take face pad notes"; face_fail=1; }
grep -q 'self.liveNoteOn(note, velocity: velocity)' "$APP/Model/Session+BreaKingPads.swift" || { echo "FAIL R BREAKING FACE: face pad notes go into the MIDI input"; face_fail=1; }
ls "$APP"/Resources/BreakBoss/BreakBossAssets.xcassets | grep -q '^slider_' && { echo "FAIL R BREAKING FACE: the Face 2 slider art must be gone"; face_fail=1; }
grep -q 'project.key.scaleLock && !project.isPadTrack(track.id)' "$APP/Engine/AudioEngine.swift" || { echo "FAIL R BREAKING FACE: Scale Lock must never move a BreaKing pad played live"; face_fail=1; }
grep -qF '(project.playsBreaKing(trackID) || project.playsQuickSamplerSlices(trackID)) ? 0' "$APP/Model/Session+Notes.swift" || { echo "FAIL R BREAKING FACE: the piano roll must never snap a BreaKing track's notes"; face_fail=1; }
# R BREAKING PAD OUTPUTS (wiring the Linux engine test can't reach): the engine reads the live
# routes and tells BreaKing which reach an aux; the session re-applies when a route moves; the
# pad editor offers the Output row in DAWBREAKER.
grep -q 'live?.outputRoutes ?? stock.auxOutputs' "$APP/Engine/AudioEngine.swift" || { echo "FAIL R BREAKING PAD OUTPUTS: the engine must read BreaKing's routes live"; face_fail=1; }
grep -q 'live?.outputsRouted(' "$APP/Engine/AudioEngine.swift" || { echo "FAIL R BREAKING PAD OUTPUTS: the engine must say which outputs reach an aux"; face_fail=1; }
grep -q 'engine.stockOutputsRerouted = ' "$APP/Model/Session.swift" || { echo "FAIL R BREAKING PAD OUTPUTS: a moved route must re-apply the song"; face_fail=1; }
grep -q 'extension BreaKingInstance: StockLiveOutputs' "$APP/Stock/BreaKingStock.swift" && grep -q 'StockMultiOutput {' "$APP/Stock/BreaKingStock.swift" || { echo "FAIL R BREAKING PAD OUTPUTS: BreaKing must offer its pad outputs"; face_fail=1; }
grep -q 'if controller.isPlugin { outputRow(settings, palette) }' "$BB/BBEditorViews.swift" || { echo "FAIL R BREAKING PAD OUTPUTS: the pad editor must have the Output row"; face_fail=1; }
[ $face_fail = 0 ] && echo "ok   R BREAKING FACE: pad taps record through the track; no Face 2 slider" || exit 1
mode=${2:-}
mv "$OUT/bench_main.swift" "$OUT/main.swift"
export BREAKING_STOCK="$here/../../DAWBREAKER.swiftpm/Resources/BreakBoss/StockSamples"
(cd "$OUT" && "$SWIFTC" -O -swift-version 5 *.swift -o breaking 2>&1 | grep -v warning: | grep -B1 -A3 error: || true; ./breaking $mode)
