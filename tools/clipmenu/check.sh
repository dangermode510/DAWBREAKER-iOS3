#!/bin/sh
# The audio clip menu's rules (Model/AudioClipEdits.swift) on Linux, no Xcode: Trim to Cycle,
# Reverse, Transpose (with the real stretch engine), Gain, Fades and the clip as it plays for
# Export Clip / Add to Library. Runs R CLIP MENU (Tests/ClipMenuSelfTest.swift).
# Reverse MIDI's rule (Model/ClipReverse.swift) runs here too.
# Usage: tools/clipmenu/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Region and MidiNote lifted from Model/Regions.swift (the rest of it needs the app), with
# stand-ins for what a Region holds that these rules never read.
{
    echo "import Foundation"
    grep '^enum RegionKind' "$app/Model/Regions.swift"
    awk '/^struct Region: /,/^}/' "$app/Model/Regions.swift"
    awk '/^struct MidiNote: /,/^}/' "$app/Model/Regions.swift"
    cat <<'EOF'
struct AudioTake: Codable, Equatable {}
struct ChordMark: Codable, Equatable {}
struct MidiRegionTake: Codable, Equatable { var notes: [MidiNote] = []; var controls: [MidiControl] = [] }
enum GrooveSwing { static func warp(_ b: Double, amount: Double, step: Double = 0.25) -> Double { b } }
EOF
    awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"
    awk '/^enum TrackColor/,/^}/' "$app/Model/Project.swift"
  # A MIDI region's Quantize and playback rows (Region.params, Region.playbackNotes).
  cat "$app/Model/RegionQuantize.swift"
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'EOF'
import Foundation
var passed = 0, failed: [String] = []
ClipMenuSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("clip menu: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
EOF
"$swiftc" -O -swift-version 5 -module-name ClipMenuCheck -o "$work/check" "$work/lifted.swift" "$work/main.swift" \
    "$app/Engine/WavePeaks.swift" "$app/Model/MIDI2Voice.swift" "$app/Model/AudioClipEdits.swift" "$app/Model/ClipReverse.swift" "$app/Model/FlexTime.swift" "$app/Model/MidiControls.swift" "$app/Model/Scales.swift" \
    "$app/Engine/StretchEngine.swift" "$app/Engine/TransientDetector.swift" "$app/Tests/ClipMenuSelfTest.swift"
"$work/check"

# Source rules: one menu for every audio clip, however it got into the song.
bad=0
fail() { echo "  FAIL $1"; bad=1; }
grep -q "dawClipContextMenu { RegionMenu(track: track, region: region" "$app/UI/TracksRegionView.swift" || fail "Tracks area clips lost the region menu (or its clip priority over the lane)"
grep -q "dawClipContextMenu { RegionMenu(track: track, region: r" "$app/Editors/AudioEditorView.swift" || fail "the audio editor's clips lost the region menu"
grep -q "AudioClipMenuItems(track: track, region: region, onRename: onRename)" "$app/UI/TracksMenus.swift" || fail "RegionMenu lost the audio clip items"
grep -q "session.reverseMIDIClip(regionID: region.id, trackID: track.id)" "$app/UI/TracksMenus.swift" || fail "MIDI clips lost Reverse MIDI"
for item in 'RegionDuplicateItem(' '"Reverse Audio"' '"Transpose"' '"Gain"' '"Fade In"' '"Fade Out"' \
            '"Export Clip…"' '"Add to Library"' '"Sample to Keyboard"' '"Normalize Audio"' 'RegionTrimMenu(' 'RegionCycleItem(' \
            'RegionMoveMenu(' 'RegionColorMenu(' 'RegionCopyItem(' 'RegionPasteItem(' '"Rename…"' 'AudioFlexMenuItems(' '"Audio Analysis"'; do
    grep -qF "$item" "$app/UI/AudioClipMenu.swift" || fail "UI/AudioClipMenu.swift: $item is missing"
done
grep -qF 'Button("Trim to Cycle") { session.trimToCycle(regionID: region.id, trackID: track.id) }' "$app/UI/TracksMenus.swift" || fail "an audio clip's Trim menu lost Trim to Cycle"
grep -qF 'DAWMenuSections(menu: "audioClip"' "$app/UI/AudioClipMenu.swift" || fail "the audio clip menu lost its folding, movable sections"
for t in '"Tempo Sync from Project"' '"Tempo Sync from Audio"'; do
    grep -qF "$t" "$app/UI/AudioAnalysisMenu.swift" || fail "UI/AudioAnalysisMenu.swift: $t is missing"
done
# Files imports and Library drops both land through importAudio / importAudioFiles as plain audio
# regions: nothing marks where a clip came from, so no menu can treat them differently.
grep -q "Region(kind: .audio, name: clip.name" "$app/Model/Session+Files.swift" || fail "imports no longer make plain audio regions"
grep -Eq "isImported|fromLibrary|readOnly" "$app/Model/Regions.swift" && fail "Model/Regions.swift: clips are marked by where they came from"
[ $bad -eq 0 ] && echo "clip menu sources: ok"
exit $bad
