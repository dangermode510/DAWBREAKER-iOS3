#!/bin/sh
# Crossfades between audio clips on Linux (no Xcode): partners (touching / overlapping audio clips
# only; MIDI, looped and muted clips none), the overlap equals both fades and stays centred on the
# junction, each side limited by its hidden audio and the other clip's far end, 0 takes it off, the
# right clip's audio never slides, equal-power sum, CPU of a drag step. Then the source rules that
# tie the Tracks area's drag, the pointer and the engine-free design together.
# Usage: tools/crossfade/check.sh [path/to/swiftc]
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
struct MidiRegionTake: Codable, Equatable { var name: String; var notes: [MidiNote] = []; var controls: [MidiControl] = [] }
struct ChordMark: Codable, Equatable {}
enum StretchMode: String, Codable { case auto }
struct WarpMarker: Codable, Equatable {}
SWIFT
{
  echo "import Foundation"
  awk '/^enum RegionKind/' "$app/Model/Regions.swift"
  awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"
  awk '/^struct Region: Codable/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum RegionEdge/,/^}/' "$app/Model/Regions.swift"
  awk '/^struct MidiNote: Codable/,/^}/' "$app/Model/Regions.swift"
  awk '/^extension Region \{/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum GrooveSwing/,/^}/' "$app/Model/BeatGrid.swift"
  echo "enum AUv3Unit {"
  awk '/    struct MIDIEventBytes \{/,/^    \}/' "$app/Engine/AUv3Host.swift"
  echo "}"
} > "$work/lifted.swift"
cp "$here/main.swift" "$work/main.swift"
"$swiftc" -O "$work/stubs.swift" "$work/lifted.swift" "$app/Model/MIDIInputRouting.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Model/MIDI2Note.swift" "$app/Model/MidiControls.swift" \
  "$app/Model/Scales.swift" "$app/Model/PunchRecording.swift" "$app/Engine/Flashback.swift" "$app/Engine/MidiTrackPlayer.swift" \
  "$app/Model/TrackPlayback.swift" "$app/Model/ChordFollow.swift" "$app/Model/RegionQuantize.swift" "$app/Model/Crossfades.swift" "$work/main.swift" -o "$work/crossfade"
"$work/crossfade"

fail=0
rule() { if ! grep -qF "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule Model/Session+Regions.swift 'Crossfade.applied(left: left, right: right, length: length' "Session.setCrossfade must go through Crossfade.applied"
rule UI/TracksRegionView.swift 'Crossfade.leftPartner(of: region' "the clip drag must find the crossfade partner with the shared rule"
rule UI/TracksRegionView.swift 'Crossfade.rightPartner(of: region' "the clip drag must find the crossfade partner with the shared rule"
rule UI/TracksRegionView.swift 'Crossfade.dragged(to:' "the crossfade drag must ask for its length through Crossfade.dragged"
rule Model/CursorRules.swift 'return f == .fadeIn ? .crossfadeIn : .crossfadeOut' "the pointer rule must show the crossfade on the top corners at a join"
rule Model/CursorRules.swift 'let left = !top || c.crossfadeLeft, right = !top || c.crossfadeRight' "only a joined side has a crossfade corner"
rule Model/Session+Regions.swift 'let p = Crossfade.active(r, atStart: fadeIn != nil' "a fade asked for on a crossfaded side must resize the crossfade"
rule Model/Session+AudioClipMenu.swift 'Crossfade.active(t.regions[i], atStart: fadeIn != nil' "the clip menu's fades must resize a crossfade on that side"
rule UI/TracksRegionView.swift 'Crossfade.active(region, atStart: action == .fadeIn' "a fade drag on a crossfaded side must drag the crossfade"
rule Model/AudioClipEdits.swift 'sinf(Float(k) / Float(fadeIn) * .pi / 2)' "Export Clip must fade like playback (equal-power)"
rule Engine/AudioClips.swift 'sinf(max(0, t) * .pi / 2)' "playback fades must stay equal-power"
rule Model/Session.swift 'if AppSettings.shared.autoCrossfadeMs > 0, AutoCrossfade.applies(to: label) { autoCrossfade(&copy, since: base) }' "automatic crossfades go in the same undo step as the edit that made the join"
rule Model/Session+Regions.swift 'AutoCrossfade.apply(p.tracks[i].regions, touched: touched' "automatic crossfades use the shared rule on every audio track the edit touched"
rule UI/SettingsAppPanes.swift 'SettingsChoice(options: AutoCrossfade.choices, selected: app.autoCrossfadeMs' "Settings › View offers the automatic crossfade length"
rule Model/Settings.swift 'autoCrossfadeMs = min(max(double("autoCrossfadeMs", 0), 0), 50)' "automatic crossfades are off unless chosen"
if grep -qE '(^|[^A-Za-z])Crossfade\.' "$app"/Engine/*.swift; then echo "  FAIL the audio engine must not know about crossfades (they are overlaps and fades)"; fail=1; fi
[ $fail -eq 0 ] && echo "crossfade sources: ok"
exit $fail
