#!/bin/sh
# MIDI files dragged into the arrangement (Model/MIDIFile.swift) on Linux, no Xcode: the reader
# (formats 0 / 1, running status, SMPTE, RIFF, cut / scrambled files) and Import Tempo / Match
# Project Tempo placement. Runs R MIDI FILE (Tests/MIDIFileSelfTest.swift), then source rules for
# the drop path (lanes, empty space, headers, Library) and the pop-up.
# Usage: tools/midifile/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Region and MidiNote lifted from Model/Regions.swift (the rest of it needs the app), with
# stand-ins for what a Region holds that the reader never reads.
{
    echo "import Foundation"
    grep '^enum RegionKind' "$app/Model/Regions.swift"
    awk '/^struct Region: /,/^}/' "$app/Model/Regions.swift"
    awk '/^struct MidiNote: /,/^}/' "$app/Model/Regions.swift"
    cat <<'SWIFT'
struct AudioTake: Codable, Equatable {}
struct ChordMark: Codable, Equatable {}
struct MidiRegionTake: Codable, Equatable { var notes: [MidiNote] = []; var controls: [MidiControl] = [] }
enum GrooveSwing { static func warp(_ b: Double, amount: Double, step: Double = 0.25) -> Double { b } }
SWIFT
    awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"
    awk '/^enum TrackColor/,/^}/' "$app/Model/Project.swift"
  # A MIDI region's Quantize and playback rows (Region.params, Region.playbackNotes).
  cat "$app/Model/RegionQuantize.swift"
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
MIDIFileSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("midi file: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -O -swift-version 5 -module-name MIDIFileCheck -o "$work/check" "$work/lifted.swift" "$work/main.swift" \
    "$app/Model/MIDIFile.swift" "$app/Model/MIDI2Voice.swift" "$app/Model/ImportLimits.swift" "$app/Model/MidiControls.swift" "$app/Model/FlexTime.swift" "$app/Model/Scales.swift" "$app/Engine/StretchEngine.swift" "$app/Engine/TransientDetector.swift" \
    "$app/Tests/MIDIFileSelfTest.swift"
"$work/check"

# Source rules: every part of the Tracks area takes outside files through the one shared drop,
# MIDI files always ask first, and the placement is one undo step.
bad=0
fail() { echo "  FAIL $1"; bad=1; }
grep -q "onDrop(of: FileDrop.types" "$app/UI/TracksLane.swift" || fail "the lanes don't take files from outside (FileDrop.types)"
grep -q ".midiFileDropChoice(.lane, track: track.id)" "$app/UI/TracksLane.swift" || fail "the lanes don't show the MIDI file tempo choice"
[ "$(grep -c "onDrop(of: FileDrop.types" "$app/UI/TracksAreaView.swift")" -ge 2 ] || fail "the empty space / headers don't take files from outside"
grep -q ".midiFileDropChoice(.space)" "$app/UI/TracksAreaView.swift" || fail "the empty space doesn't show the tempo choice"
grep -q "midiFileDropChoice(.headers)" "$app/UI/TracksAreaView.swift" || fail "the headers don't show the tempo choice"
grep -q "itemProviders(for: FileDrop.types)" "$app/UI/TracksAreaView.swift" || fail "header drops ask only for Library text"
grep -q "typealias BeatFileDrop = FileDrop" "$app/Editors/BeatSequencerView.swift" || fail "the Step Sequencer no longer shares the outside-file drop"
grep -q "onDrop(of: \[.midi, .dawMIDI2Clip, .fileURL\]" "$app/UI/EffectBrowserView.swift" || fail "the Library doesn't keep dropped MIDI files"
grep -q 'allowedContentTypes: \[.midi, .dawMIDI2Clip\]' "$app/UI/LibraryPages.swift" || fail "the Library picker does not accept SMF2 clip files"
grep -q "dawMIDI2Clip" "$app/UI/DragPayload.swift" || fail "arrangement file drops omit native clips"
grep -q "session.exportMIDIClip(region.id, trackID: track.id)" "$app/UI/TracksMenus.swift" || fail "MIDI clip export is unreachable"
grep -q "MIDIFilesPage()" "$app/UI/EffectBrowserView.swift" || fail "Library › MIDI Files page is missing"
grep -q 'case .midiFile(let url):' "$app/Model/LibrarySearch.swift" || fail "Library › MIDI Files items don't drag"
for c in importTempo matchProject; do grep -q "row(.$c" "$app/UI/MIDIFileDropChoiceView.swift" || fail "the pop-up lost $c"; done
[ "$(grep -cF 'edit("Import \(choice.name)")' "$app/Model/Session+MIDIFileDrop.swift")" -eq 1 ] && [ "$(grep -c 'edit(' "$app/Model/Session+MIDIFileDrop.swift")" -eq 1 ] || fail "placing a MIDI file is not exactly one edit (one undo step)"
grep -q "equipNewInstrumentTrack(&t)" "$app/Model/Session+MIDIFileDrop.swift" || fail "new tracks from a MIDI file don't get the default instrument (MS26)"
grep -q "static let defaultInstrument = PluginSource.internalModule(typeID: MS26Stock.descriptor.typeID)" "$app/Model/Session+Tracks.swift" || fail "MS26 is no longer the default instrument for new tracks"
for f in Session+Tracks Session+Regions AudioExtraction AudioTakesChords; do grep -q "equipNewInstrumentTrack(&" "$app/Model/$f.swift" || fail "Model/$f.swift makes instrument tracks without the default instrument"; done
grep -q "case .midiFile:" "$app/Model/HeaderDrop.swift" || fail "header drops of Library MIDI files are not handled"
grep -q "midiFileDropRegressions(check)" "$app/Tests/SelfTest.swift" || fail "R MIDI FILE DROP is not in the self-test"
[ $bad -eq 0 ] && echo "midi file sources: ok"
exit $bad
