#!/bin/sh
# Library › MIDI Files › Play on Linux (no Xcode): a MIDI file looping on a track's instrument
# (Engine/MidiTrackPlayer.swift `MIDIPreviewClip` / `MIDIPreviewSlot` / `playPreview`, built by
# `MIDIPreviewBuild` in Model/LibraryMIDIPreview.swift). Checks every note lands on its exact
# sample stopped and playing, the loop, the bar lock while the song plays, stop / swap / panic
# releasing every held note, the track's shape, the file → clip build, then times a dense clip
# (CPU, percent of one core) and checks the sources keep the rules.
# Usage: tools/midipreview/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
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
  echo "import Foundation"
  awk '/^enum RegionKind/' "$app/Model/Regions.swift"
  awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"
  awk '/^struct Region: Codable/,/^}/' "$app/Model/Regions.swift"
  awk '/^struct MidiNote: Codable/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum GrooveSwing/,/^}/' "$app/Model/BeatGrid.swift"
  echo "enum AUv3Unit {"
  awk '/    struct MIDIEventBytes \{/,/^    \}/' "$app/Engine/AUv3Host.swift"
  echo "}"
  cat "$app/Model/RegionQuantize.swift"
  # The pure file → clip build (the rest of the file needs the app's session).
  awk '/^enum MIDIPreviewBuild/,/^}/' "$app/Model/LibraryMIDIPreview.swift"
} > "$work/lifted.swift"
# Top-level code runs from main.swift.
cp "$here/test.swift" "$work/main.swift"
"$swiftc" -O -swift-version 5 -module-name MIDIPreviewCheck "$work/stubs.swift" "$work/lifted.swift" \
  "$app/Model/MIDIInputRouting.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Model/MIDI2Note.swift" "$app/Model/MidiControls.swift" "$app/Model/Scales.swift" "$app/Model/PunchRecording.swift" \
  "$app/Engine/Flashback.swift" "$app/Engine/MidiTrackPlayer.swift" "$app/Model/TrackPlayback.swift" "$app/Model/ChordFollow.swift" \
  "$app/Model/MIDIFile.swift" "$app/Model/ImportLimits.swift" "$app/Model/FlexTime.swift" "$app/Engine/StretchEngine.swift" \
  "$app/Engine/TransientDetector.swift" "$work/main.swift" -o "$work/midipreview"
"$work/midipreview" "$app"

fail=0
rule() { if ! grep -qF "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule Engine/MidiTrackPlayer.swift 'playPreview(frames: frames, host: host, framesPerBeat: framesPerBeat, out: out, &n, capacity: capacity)' "the player must play the preview every block, playing or stopped"
rule Engine/MidiTrackPlayer.swift 'releasePreview(out, &n, capacity: capacity, frame: 0)' "panic / swap must release the preview's notes"
rule Engine/MidiTrackPlayer.swift 'private var previewPlayback: Unmanaged<MIDIPreviewPlayback>?' "the audio thread must hold the clip unretained (never the last owner)"
rule Engine/MidiTrackPlayer.swift 'nativeHeld = clip.hasNative ? MIDIActiveTable' "native preview tables must be allocated before publication, not in the render block"
rule Engine/MidiTrackPlayer.swift 'playNativePreview(voice, playback: playback' "native voices must not be flattened to note bytes"
rule Model/LibraryMIDIPreview.swift 'MIDIPreviewClip(fileNotes: notes, nativeControls: file.parts.flatMap' "the file builder must preserve native notes and controller words"
rule Model/LibraryMIDIPreview.swift 'cacheEventBudget' "bound cached high-resolution performance event memory"
rule Engine/AudioEngine.swift 'players[trackID]?.preview.set(clip)' "the engine must hand clips to the track's player"
rule UI/MIDIPatternFolders.swift 'LibraryMIDIPlayKey(url: url)' "MIDI file rows must have the Play key"
rule UI/LibraryPages.swift 'MIDIFileRowLayout(icon: "music.note.list"' "your own MIDI files must use the shared row (Play key, no cut text)"
rule UI/LibrarySearchView.swift 'midiPreview.toggle(url, session: session)' "a MIDI file search result's tap must play it"
rule UI/EffectBrowserView.swift 'LibraryMIDIPreview.shared.selectionChanged(session)' "picking another track must move or stop the preview"
rule UI/EffectBrowserView.swift '.onDisappear { LibraryMIDIPreview.shared.stop(session) }' "closing the Library must stop the preview"
# The row's details must never be forced to full width beside the name (that cut the rows off).
if awk '/^struct MIDIFileRowLayout/,/^}/' "$app/UI/MIDIPatternFolders.swift" | grep -q 'fixedSize()'; then echo "  FAIL a MIDI row line is fixed to its full width (it runs past the row's edge)"; fail=1; fi
if awk '/^struct LibraryMIDIPlayKey/,/^}/' "$app/UI/MIDIPatternFolders.swift" | grep -q 'EnvironmentObject'; then echo "  FAIL the Play key watches the whole session"; fail=1; fi
[ $fail -eq 0 ] && echo "midipreview sources: ok"
exit $fail
