#!/bin/sh
# Exercises the actual render grid, click synthesizer, clip mixer and compensation
# lines on Linux. The typing-input capture path is covered by tools/midikeys/check.sh.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
  echo 'import Foundation'
  awk '/^struct MetronomeEvent/,/^}/' "$app/Model/Settings.swift"
  awk '/^struct MetronomeSettings/,/^}/' "$app/Model/Settings.swift"
  awk '/^final class ClipBuffer/,/^}/' "$app/Engine/AudioClips.swift"
  awk '/^struct RegionPlay/,/^}/' "$app/Engine/AudioClips.swift"
  awk '/^final class SampleBuffer/,/^}/' "$app/Engine/RealtimeLock.swift"
  awk '/^final class SampleDelay/,/^}/' "$app/Engine/RealtimeLock.swift"
  awk '/^final class CompensationDelay/,/^}/' "$app/Engine/AudioGraph.swift"
  echo 'enum ChannelNode {'
  awk '/static func mixRegion/{p=1} p{print} p&&/^    }$/{exit}' "$app/Engine/AudioGraph.swift"
  echo '}'
  echo 'enum AudioEngine {'
  grep 'static let countInPreRollSeconds =' "$app/Engine/AudioEngine.swift"
  for method in 'frame(atBeat' 'takeStartFrame' 'forEachCountInClick' 'forEachMetronomeStep' 'framesToCycleEnd(_ frames: Int, position:'; do
    awk -v method="$method" 'index($0,"static func " method) {p=1} p{print} p&&/^    }$/{exit}' "$app/Engine/AudioEngine.swift"
  done
  echo '}'
} > "$work/lifted.swift"
"$swiftc" -O "$work/lifted.swift" "$app/Engine/Metronome.swift" "$app/Model/DelayCompensation.swift" \
  "$app/Engine/VectorOps.swift" "$app/Engine/WavePeaks.swift" "$app/Engine/ClipMemory.swift" \
  "$app/Engine/ClipPrefetch.swift" "$here/main.swift" -o "$work/timing"
"$work/timing"
# Confirm the exercised pure rules are actually wired into the production entry points.
grep -Fq 'let host = a.host.captureTiming(livePath: t.liveShift, externalInput: forThis)' "$app/Engine/AudioGraph.swift"
grep -Fq 'positionFrames = AudioEngine.frame(atBeat: beats, framesPerBeat: sampleRate * 60 / tempo)' "$app/Engine/AudioEngine.swift"
grep -Fq 'startFrames: AudioEngine.frame(atBeat: region.startBeats, framesPerBeat: framesPerBeat)' "$app/Engine/AudioEngine.swift"
grep -Fq 'loopStartFrames = AudioEngine.frame(atBeat: tr.loopStartBeats, framesPerBeat:' "$app/Engine/AudioEngine.swift"
grep -Fq 'if !playing { transportRun &+= 1; resetMetronomeRun() }' "$app/Engine/AudioEngine.swift"
grep -Fq 'metronome.reset()' "$app/Engine/AudioEngine.swift"
grep -Fq 'clickDelay.reset()' "$app/Engine/AudioEngine.swift"
grep -Fq 'if !continuous {' "$app/Engine/MidiTrackPlayer.swift"
grep -Fq 'atOrAfterFrame: host.frame' "$app/Engine/MidiTrackPlayer.swift"
grep -Fq 'engine.refreshRecordLatency(offsetMilliseconds:' "$app/Model/Session+Record.swift"
grep -Fq 'play(fromBeat: keyFocus == .tracks ? marqueeInsertionBeat : nil)' "$app/Model/Session+Transport.swift"
echo 'transport timing wiring: 11 passed'
