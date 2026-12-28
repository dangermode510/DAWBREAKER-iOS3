#!/bin/sh
# Sounds played from where they live (reference in place), the pure rules on Linux (no Xcode):
# which files are referenced and which copied, the setting, finding offline sounds again, the
# messages, and a song keeping its references through a save. Runs R SAMPLE REFERENCE
# (Tests/SampleReferenceSelfTest.swift), then source rules for the iOS half (Model/ClipLocator.swift,
# Model/Session+SampleReference.swift, UI/ClipRelinkPicker.swift), which the app's self-test checks
# on the iPad (SampleReferenceSessionSelfTest).
# Usage: tools/samplereference/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# AudioClip and ClipSource lifted from Model/Regions.swift (the rest of it needs the app), with
# stand-ins for what a clip holds that these rules never read.
{
    echo "import Foundation"
    awk '/^struct ClipSource: /,/^}/' "$app/Model/Regions.swift"
    awk '/^struct AudioClip: /,/^}/' "$app/Model/Regions.swift"
    awk '/^struct DetectedPitch: /,/^}/' "$app/Model/Regions.swift"
    awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"
    cat <<'EOF'
struct NoteTuneDoc: Codable, Equatable {}
enum AudioAnalysis { static func noteName(_ midi: Int) -> String { "\(midi)" } }
EOF
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'EOF'
import Foundation
var passed = 0, failed: [String] = []
SampleReferenceSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("sample reference: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
EOF
"$swiftc" -O -swift-version 5 -module-name SampleReferenceCheck -o "$work/check" "$work/lifted.swift" "$work/main.swift" \
    "$app/Model/SampleReference.swift" "$app/Model/Scales.swift" "$app/Tests/SampleReferenceSelfTest.swift"
"$work/check"
# Actual sampler registry with only the native bookmark/scope provider stubbed on Linux.
cp "$here/registry-main.swift" "$work/main.swift"
"$swiftc" -O -swift-version 5 -module-name SampleRegistryRaceCheck -o "$work/registry" "$work/lifted.swift" "$work/main.swift" \
    "$app/Model/SampleReference.swift" "$app/Model/SampleReferences.swift" "$app/Model/Scales.swift" "$here/registry-fixture.swift"
"$work/registry"

# Source rules.
bad=0
fail() { echo "  FAIL $1"; bad=1; }
# Every reader finds a clip's file through the Session (playableClipURL / clipFileURL), so a
# referenced clip is read where it lives and an offline one is never read on the main thread.
hits=$(grep -rn "audioFolder.appendingPathComponent(\(clip\|source\|original\)\.fileName)" "$app/Model" "$app/Engine" "$app/UI" "$app/Editors" | grep -v "Session+SampleReference.swift" || true)
[ -z "$hits" ] || fail "a clip's file is read straight from the Audio folder (use clipFileURL): $hits"
grep -q "clips.load(project.audioClips, file: clipFile" "$app/Engine/AudioEngine.swift" || fail "the engine no longer loads clips through clipFile"
grep -q "engine.clipFile = { \[weak self\] clip in self?.playableClipURL(clip) }" "$app/Model/Session.swift" || fail "the Session no longer tells the engine where clips are"
grep -q "locateClips()" "$app/Model/Session.swift" || fail "commit no longer looks up referenced clips"
grep -q "clipLocator.reset()" "$app/Model/Session+Files.swift" || fail "opening another song no longer closes the last song's files"
grep -q "recheckOfflineClips(announce: true)" "$app/Model/Session+Settings.swift" || fail "coming back to the front no longer looks for offline clips"
# Every way a sound comes in goes through takeAudio (reference or copy, by the setting).
grep -q "takeAudio(url, scope: scope)" "$app/Model/Session+Files.swift" || fail "importAudio no longer goes through takeAudio"
grep -q "takeAudio(\$0, scope: scope)" "$app/Model/Session+Files.swift" || fail "importAudioFiles no longer goes through takeAudio"
grep -q "scope: payload.scopeBookmark" "$app/UI/DragPayload.swift" || fail "Library Sample Folder drops lost their folder bookmark"
grep -q "loadInPlaceFileRepresentation" "$app/UI/DragPayload.swift" || fail "drops from the Files app are no longer taken in place"
grep -A1 "LSSupportsOpeningDocumentsInPlace" "$app/Info.plist" | grep -q "<true/>" || fail "Info.plist: documents are no longer opened in place"
grep -q "sampleImportMode == .referenceInPlace, sampleOrigin(url) == .original" "$app/Model/Session+SharedAudio.swift" || fail "Open in DAWBREAKER no longer references originals"
# The setting, the badge, the menu, the picker.
grep -q "sampleImportMode = SampleImportMode(rawValue: string(\"sampleImportMode\", \"\")) ?? .standard" "$app/Model/Settings.swift" || fail "the setting no longer defaults to Reference in Place"
grep -q "sampleFiles" "$app/UI/SettingsAppPanes.swift" || fail "Settings › General lost Sample Files"
grep -q "OfflineClipBadge(clipID: region.audioClipID)" "$app/UI/TracksRegionView.swift" || fail "regions no longer show OFFLINE"
grep -q "SampleFileMenuItems(regionID: regionID, trackID: trackID)" "$app/UI/AudioClipMenu.swift" || fail "the clip menu lost Relink / Copy into Project"
grep -q "ClipRelinkPicker()" "$app/UI/RootView.swift" || fail "the relink picker is not in the root view"
for item in '"Relink…"' '"Find Offline Sounds in Folder…"' '"Copy into Project"'; do
    grep -qF "$item" "$app/UI/ClipRelinkPicker.swift" || fail "UI/ClipRelinkPicker.swift: $item is missing"
done
# Samplers: every sampler reads its sound through QuickSamplerHost.fileURL (a referenced one
# where it lives), never straight from the Audio folder, and takes sounds in through importFile.
hits=$(grep -rn "audioFolder.appendingPathComponent(file)" "$app/Stock" "$app/Engine" | grep -v "QuickSamplerStock.swift:.*referenceID" || true)
[ -z "$hits" ] || fail "a sampler reads its sound straight from the Audio folder (use QuickSamplerHost.fileURL): $hits"
grep -q "static func fileURL(_ name: String) -> URL" "$app/Stock/QuickSamplerStock.swift" || fail "QuickSamplerHost.fileURL is gone"
grep -q "refs.register(url, origin: origin, scope: scope)" "$app/Stock/QuickSamplerStock.swift" || fail "samplers no longer reference sounds in place"
grep -q "QuickSamplerHost.fileURL(file)" "$app/Stock/Kit/KitInstruments.swift" || fail "kit instruments no longer read referenced sounds"
grep -q "SampleReferences.cameBack" "$app/Stock/QuickSamplerStock.swift" || fail "Q-Sampler no longer reloads a sound that came back"
grep -q "SampleReferences.cameBack" "$app/Stock/Kit/KitPlugin.swift" || fail "kit instruments no longer reload a sound that came back"
grep -q "importFile(url, scope: payload.scopeBookmark)" "$app/Model/Session+BeatSequencer.swift" || fail "Step Sequencer lanes lost their Sample Folder bookmark"
grep -qF "SampleReferences.shared.relink(sounds, expected:" "$app/Model/Session+SampleReference.swift" || fail "Find Offline Sounds no longer relinks samplers' sounds"
grep -q "OfflineSoundsRow()" "$app/UI/SettingsAppPanes.swift" || fail "Settings › General lost Offline Sounds"
# Library › Loops / Samples IMPORT links in Reference in Place mode.
grep -q "kind.linkFiles(urls)" "$app/UI/LibraryPages.swift" || fail "Library imports no longer link in place"
grep -q "kind.links" "$app/UI/LibraryPages.swift" || fail "Library pages no longer list linked sounds"
grep -q "LibraryLinks.open(link)" "$app/Model/LibrarySearch.swift" || fail "Library search no longer finds linked sounds"
# Success is reported only after a persisted write.
collect=$(sed -n '/func collectAndSave() {/,/^    }/p' "$app/Model/Session+SampleReference.swift")
printf '%s\n' "$collect" | grep -qF 'if save() { flash("SAVED — EVERY SOUND IS ALREADY IN THE PROJECT") }' || fail "empty collect-and-save reports success without a successful save"
printf '%s\n' "$collect" | grep -qF 'guard self.save() else { return }' || fail "collect-and-save completion does not stop on failed save"
# The three asynchronous commands check the originating deck/source before changing the project.
[ "$(grep -c 'ticket.matches(projectID: self.project.id, epoch: self.clipLocator.projectEpoch, clips: self.project.audioClips)' "$app/Model/Session+SampleReference.swift")" = 3 ] || fail "async reference action lost stale-project/source guard"
grep -qF 'guard entries[id] == source else' "$app/Model/SampleReferences.swift" || fail "old bookmark resolution may overwrite a newer relink"
grep -qF 'offlineIDs.contains(f.id) && expected[f.id] != nil && entries[f.id] == expected[f.id]' "$app/Model/SampleReferences.swift" || fail "sampler scan lost atomic source comparison"
grep -qF 'batch.keep(adopted)' "$app/Model/Session+SampleReference.swift" || fail "copy batch must retain exactly the published project references"
# Nothing of the user's is ever deleted: no removeItem reaches a referenced file.
grep -n "removeItem" "$app/Model/Session+SampleReference.swift" "$app/Model/ClipLocator.swift" "$app/Model/SampleReferences.swift" "$app/Model/LibraryLinks.swift" && fail "reference-in-place code deletes files"
grep -q "sampleReferenceRegressions(check)" "$app/Tests/SelfTest.swift" || fail "the app's self-test no longer runs R SAMPLE REFERENCE"
[ $bad -eq 0 ] && echo "sample reference sources: ok"
exit $bad
