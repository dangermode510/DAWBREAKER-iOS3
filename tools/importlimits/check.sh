#!/bin/sh
# Import limits on Linux (no Xcode): Model/ImportLimits.swift says which kinds of file may come in
# from outside the app and how big each may be, and every import path asks it before it reads or
# copies a file (Files pickers, drops, Open In, Library imports, samplers, BreaKing's sound imports).
# Usage: tools/importlimits/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0

{
  awk '/^#if canImport\(Darwin\)/{exit} {print}' "$app/Model/ImportLimits.swift"
  cat <<'SWIFT'
var bad = 0
func expect(_ got: String?, _ want: String?, _ m: String) { if got != want { bad += 1; print("  FAIL \(m): got \(got ?? "nil") want \(want ?? "nil")") } }
func refused(_ got: String?, _ m: String) { if got == nil { bad += 1; print("  FAIL \(m): let in") } }
let mb = ImportLimits.mebibyte
expect(ImportLimits.refusal(name: "Kick.wav", bytes: 120_000, kind: .audio), nil, "a short WAV comes in")
expect(ImportLimits.refusal(name: "VOX TAKE.AIFF", bytes: 900 * mb, kind: .audio), nil, "extension case is ignored, 900 MB take comes in")
expect(ImportLimits.refusal(name: "Long.wav", bytes: 2_048 * mb, kind: .audio), nil, "exactly the audio limit comes in")
expect(ImportLimits.refusal(name: "Long.wav", bytes: 2_048 * mb + 1, kind: .audio), "LONG.WAV IS TOO BIG (2.0 GB, AUDIO LIMIT 2.0 GB)", "one byte over the audio limit")
expect(ImportLimits.refusal(name: "setup.exe", bytes: 10, kind: .audio), "SETUP.EXE ISN'T AN AUDIO FILE", "a program is not a sound")
expect(ImportLimits.refusal(name: "song.wav.zip", bytes: 10, kind: .audio), "SONG.WAV.ZIP ISN'T AN AUDIO FILE", "only the last extension counts")
expect(ImportLimits.refusal(name: "noext", bytes: 10, kind: .audio), "NOEXT ISN'T AN AUDIO FILE", "no extension is not a sound by name")
expect(ImportLimits.refusal(name: "noext", bytes: 10, kind: .midi, checkExtension: false), nil, "size-only check lets an unnamed file reach its reader")
expect(ImportLimits.refusal(name: "empty.mid", bytes: 0, kind: .midi), "EMPTY.MID IS EMPTY", "an empty file is refused")
expect(ImportLimits.refusal(name: "beat.mid", bytes: 16 * mb, kind: .midi), nil, "16 MB MIDI comes in")
refused(ImportLimits.refusal(name: "beat.mid", bytes: 16 * mb + 1, kind: .midi), "over 16 MB MIDI")
expect(ImportLimits.refusal(name: "My Song.dawbreaker", bytes: 3 * mb, kind: .project), nil, "a song comes in")
expect(ImportLimits.refusal(name: "song.json", bytes: 3 * mb, kind: .project), nil, "a song saved as JSON comes in")
refused(ImportLimits.refusal(name: "song.dawbreaker", bytes: 128 * mb + 1, kind: .project), "a song over 128 MB")
refused(ImportLimits.refusal(name: "song.txt", bytes: 10, kind: .project), "a text file is not a song")
for ext in ["dbpreset", "dbpatch", "dbstack", "dbchain"] {
    expect(ImportLimits.refusal(name: "x.\(ext)", bytes: 2_000, kind: .preset), nil, ".\(ext) comes in")
}
refused(ImportLimits.refusal(name: "x.dbchain", bytes: 32 * mb + 1, kind: .preset), "a chain over 32 MB")
refused(ImportLimits.refusal(name: "x.plist", bytes: 10, kind: .preset), "a plist is not a preset")
expect(ImportLimits.refusal(name: "cloud.wav", bytes: nil, kind: .audio), nil, "size not known yet: judged by name")
expect(ImportLimits.sizeText(512 * 1024), "0.5 MB", "small sizes")
expect(ImportLimits.sizeText(40 * mb), "40 MB", "medium sizes")
for k in ImportLimits.Kind.allCases where ImportLimits.maxBytes(k) <= 0 || ImportLimits.extensions(k).isEmpty { bad += 1; print("  FAIL \(k) has no limit") }
if bad > 0 { exit(1) }
print("  import rule: ok")
SWIFT
} > "$work/main.swift"
if ! "$swiftc" -O "$work/main.swift" -o "$work/t" > "$work/build.log" 2>&1; then echo "  FAIL build"; head -30 "$work/build.log"; exit 1; fi
"$work/t" || fail=1

# Every import path asks the rule before it reads or copies.
for spec in "Model/Session+SampleReference.swift:ImportLimits.refusal(url, kind: .audio" \
            "UI/DragPayload.swift:ImportLimits.refusal(url, kind: kind" \
            "Model/Session+MIDIFileDrop.swift:ImportLimits.refusal(url, kind: .midi, checkExtension: false) { flash" \
            "Model/Session+MIDIFileDrop.swift:ImportLimits.refusal(url, kind: .midi, checkExtension: false) == nil" \
            "Model/LibraryFavorites.swift:ImportLimits.refusal(url, kind: .audio) == nil" \
            "Model/LibraryLinks.swift:ImportLimits.refusal(url, kind: .audio) == nil" \
            "Model/Session+SharedAudio.swift:ImportLimits.refusal(url, kind: .audio)" \
            "Model/PluginPresets.swift:ImportLimits.refusal(url, kind: .preset) == nil" \
            "Model/ProjectStore.swift:ImportLimits.refusal(source, kind: .project)" \
            "Stock/BreakBoss/BBSoundLibrary.swift:AudioFormats.isAudio(url), ImportLimits.refusal(url, kind: .audio" \
            "Stock/QuickSamplerStock.swift:guard ImportLimits.refusal(url, kind: .audio, checkExtension: false) == nil"; do
  f=${spec%%:*}; key=${spec#*:}
  if ! grep -qF "$key" "$app/$f"; then echo "  FAIL $f does not ask ImportLimits ($key)"; fail=1; fi
done
# One list of extensions: the old copies point at the rule.
grep -qF 'static let audioExtensions = ImportLimits.audioExtensions' "$app/UI/SampleFoldersView.swift" || { echo "  FAIL SampleFolders keeps its own audio list"; fail=1; }
grep -qF 'static let extensions = ImportLimits.midiExtensions' "$app/Model/MIDIFile.swift" || { echo "  FAIL MIDIFile keeps its own extension list"; fail=1; }
# Song import: a refused song says why, never "couldn't read".
grep -Eq 'catch let ([[:alnum:]_]+) as ImportLimits\.Refused \{ importError = \1\.reason \}' "$app/UI/ProjectsView.swift" || { echo "  FAIL Projects page drops the refusal reason"; fail=1; }
for f in Model/ImportLimits.swift Model/Session+SampleReference.swift UI/DragPayload.swift Model/Session+MIDIFileDrop.swift \
         Model/LibraryFavorites.swift Model/LibraryLinks.swift Model/Session+SharedAudio.swift Model/PluginPresets.swift \
         Model/ProjectStore.swift UI/ProjectsView.swift Stock/BreakBoss/BBSoundLibrary.swift Stock/QuickSamplerStock.swift UI/SampleFoldersView.swift Model/MIDIFile.swift; do
  if ! "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then echo "  FAIL $f does not parse"; head -20 "$work/parse.log"; fail=1; fi
done
[ $fail -eq 0 ] && echo "importlimits: PASS" || { echo "importlimits: FAIL"; exit 1; }
