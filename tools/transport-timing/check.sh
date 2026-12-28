#!/bin/sh
# Exercises the actual render grid, click synthesizer, clip mixer and compensation
# lines on Linux, plus the actual typed-MIDI player and preview synth.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# The same minimal platform stand-ins as tools/midikeys: the player, synth,
# clip mixer, metronome and delay rules below are all the real production sources.
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
final class RealtimeLock {
    private let m = NSLock()
    func lock() { m.lock() }
    func unlock() { m.unlock() }
    func tryLock() -> Bool { m.try() }
    func withLock<T>(_ body: () throws -> T) rethrows -> T { m.lock(); defer { m.unlock() }; return try body() }
}
enum TrackColor: String, Codable { case red }
struct AudioTake: Codable, Equatable {}
struct MidiRegionTake: Codable, Equatable { var notes: [MidiNote] = []; var controls: [MidiControl] = [] }
struct ChordMark: Codable, Equatable {}
SWIFT
{
  echo 'import Foundation'
  awk '/^struct TransportTelemetry/,/^}/' "$app/Engine/Telemetry.swift"
  awk '/^enum RecordLatency/,/^}/' "$app/Model/InputMonitoring.swift"
  awk '/^struct MetronomeEvent/,/^}/' "$app/Model/Settings.swift"
  awk '/^struct MetronomeSettings/,/^}/' "$app/Model/Settings.swift"
  awk '/^enum InstrumentScale/,/^}/' "$app/Model/Settings.swift"
  awk '/^struct TuningSettings/,/^}/' "$app/Model/Settings.swift"
  awk '/^enum RegionKind/' "$app/Model/Regions.swift"
  awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"
  awk '/^struct Region: Codable/,/^}/' "$app/Model/Regions.swift"
  awk '/^extension Region \{/,/^}/' "$app/Model/Regions.swift"
  awk '/^struct MidiNote: Codable/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum GrooveSwing/,/^}/' "$app/Model/BeatGrid.swift"
  echo 'enum AUv3Unit {'
  awk '/    struct MIDIEventBytes \{/,/^    \}/' "$app/Engine/AUv3Host.swift"
  echo '}'
  cat "$app/Model/RegionQuantize.swift"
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
"$swiftc" -O "$work/stubs.swift" "$work/lifted.swift" "$app/Engine/Metronome.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Model/MIDI2Note.swift" "$app/Model/DelayCompensation.swift" \
  "$app/Engine/VectorOps.swift" "$app/Engine/WavePeaks.swift" "$app/Engine/ClipMemory.swift" \
  "$app/Model/AudioClipEdits.swift" "$app/Model/FlexTime.swift" "$app/Engine/StretchEngine.swift" "$app/Engine/TransientDetector.swift" \
  "$app/Engine/ClipPrefetch.swift" "$app/Model/MIDIInputRouting.swift" "$app/Model/MidiControls.swift" \
  "$app/Model/Scales.swift" "$app/Model/PunchRecording.swift" "$app/Engine/Flashback.swift" \
  "$app/Engine/MidiTrackPlayer.swift" "$app/Model/TrackPlayback.swift" "$app/Model/ChordFollow.swift" \
  "$app/Engine/Tuning.swift" "$app/Engine/PreviewSynth.swift" "$here/main.swift" -o "$work/timing"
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
grep -Fq 'let audioLive = allChannels.indices.map' "$app/Engine/AudioEngine.swift"
grep -Fq 'live: audioLive' "$app/Engine/AudioEngine.swift"
grep -Fq 'tracks[c].midiLiveTiming = midiLive[c]' "$app/Engine/AudioEngine.swift"
grep -Fq 'MIDILiveTiming.hasWrittenPlayback(at: c, ownWritten: ownWritten, sources: midiSources)' "$app/Engine/AudioEngine.swift"
grep -Fq 'MIDILiveTiming.bypassCompensation(livePath: t.midiLiveTiming' "$app/Engine/AudioGraph.swift"
grep -Fq 'bypassCompensation: directMIDI' "$app/Engine/AudioGraph.swift"
grep -Fq 'if !bypassCompensation, let d = e.compOutput' "$app/Engine/AudioGraph.swift"
grep -Fq 'if !bypassCompensation, k < t.compSends.count' "$app/Engine/AudioGraph.swift"
grep -Fq 'e.compOutput?.discard()' "$app/Engine/AudioGraph.swift"
grep -Fq 'let presentation = RecordLatency.midiFrames(outputLatency: r.output, ioBuffer: r.buffer, sampleRate: sampleRate)' "$app/Engine/AudioEngine.swift"
grep -Fq 'stagingTransport.audibleDelayFrames = compensationDelayFrames + outputPresentationFrames' "$app/Engine/AudioEngine.swift"
grep -Fq 'let shown = newTransport.alignedForDisplay()' "$app/UI/DisplayClock.swift"
grep -Fq 'engine.displayTick?(newTransport)' "$app/UI/DisplayClock.swift"
grep -Fq 'var transport: TransportTelemetry { engine.publishedTransport }' "$app/UI/DisplayClock.swift"
echo 'transport timing wiring: 25 passed'
