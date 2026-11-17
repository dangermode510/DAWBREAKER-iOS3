#!/bin/sh
# Track, aux and region names on Linux (no Xcode): Model/NameText.swift turns a typed or pasted
# name into one line (line breaks and tabs become one space, ends trimmed, at most 100
# characters, the project name's limit), and every rename path uses it.
# Usage: tools/nametext/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0

{
  echo "import Foundation"
  echo "enum ProjectRename { static let maxLength = $(awk '/static let maxLength = /{print $NF; exit}' "$app/Model/ProjectRename.swift") }"
  awk '/^enum NameText \{/,/^}/' "$app/Model/NameText.swift"
  cat <<'SWIFT'
var bad = 0
func expect(_ got: String, _ want: String, _ m: String) { if got != want { bad += 1; print("  FAIL \(m): got \"\(got)\" want \"\(want)\"") } }
expect(NameText.oneLine("LEAD VOX"), "LEAD VOX", "an ordinary name is unchanged")
expect(NameText.oneLine("  Bass  2 "), "Bass  2", "ends trimmed, inner spaces kept as typed")
expect(NameText.oneLine("Lead\nVox"), "Lead Vox", "a line break becomes one space")
expect(NameText.oneLine("Lead \r\n  Vox"), "Lead Vox", "spaces around a break fold into one")
expect(NameText.oneLine("Kick\tIn"), "Kick In", "a tab becomes one space")
expect(NameText.oneLine("\n\nPads\n"), "Pads", "breaks at the ends go")
expect(NameText.oneLine("\n \t"), "", "nothing but white space is empty (the rename is refused)")
expect(NameText.oneLine("Aleksandra Wiśniewska-Kowalczyk"), "Aleksandra Wiśniewska-Kowalczyk", "accents kept")
expect(NameText.oneLine("🦊 Fox 👩🏽‍💻"), "🦊 Fox 👩🏽‍💻", "emoji kept whole")
let long = String(repeating: "Background Vocal Double ", count: 10)
let cut = NameText.oneLine(long)
if cut.count > 100 { bad += 1; print("  FAIL a long name keeps at most 100 characters (got \(cut.count))") }
if cut.hasSuffix(" ") { bad += 1; print("  FAIL a cut name never ends in a space") }
expect(NameText.oneLine(String(repeating: "é", count: 140)), String(repeating: "é", count: 100), "the limit counts characters, not bytes")
if bad > 0 { exit(1) }
print("  name rule: ok")
SWIFT
} > "$work/main.swift"
if ! "$swiftc" -O "$work/main.swift" -o "$work/t" > "$work/build.log" 2>&1; then echo "  FAIL build"; head -30 "$work/build.log"; exit 1; fi
"$work/t" || fail=1

# Every rename path goes through the rule.
for spec in "Model/Session+Tracks.swift:edit(\"Rename\")" "Model/TrackSelection.swift:func renameTracks" \
            "Model/Session+Sends.swift:func renameBus" "Model/Session+Regions.swift:func renameRegion"; do
  f=${spec%%:*}; key=${spec#*:}
  if ! grep -B3 -A3 -F "$key" "$app/$f" | grep -q 'NameText.oneLine'; then echo "  FAIL $f ($key) does not use NameText.oneLine"; fail=1; fi
done
for f in Model/NameText.swift Model/Session+Tracks.swift Model/TrackSelection.swift Model/Session+Sends.swift Model/Session+Regions.swift; do
  if ! "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then echo "  FAIL $f does not parse"; head -20 "$work/parse.log"; fail=1; fi
done
[ $fail -eq 0 ] && echo "nametext: PASS" || { echo "nametext: FAIL"; exit 1; }
