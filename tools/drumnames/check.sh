#!/bin/sh
# Drum kit classification by name, on Linux (no Xcode): lifts BreaKing's SoundType
# (Stock/BreakBoss/BBSoundLibrary.swift) and checks how sounds you import are sorted onto the
# kit's kinds: the folder first, then the file's whole words, with the short names sample packs
# use ("KD", "SNR", "CP", "RS", "OHH", "CYM", "SHK"…), "Bass Drum" as a kick, and no guess from
# words inside other words.
# Usage: tools/drumnames/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{ echo "import Foundation"; awk '/^enum SoundType: /,/^}/' "$app/Stock/BreakBoss/BBSoundLibrary.swift"; } > "$work/types.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var fails: [String] = []
func expect(_ name: String, _ t: SoundType?) { if SoundType.named(name) != t { fails.append("\(name) → \(SoundType.named(name)?.rawValue ?? "nil"), wanted \(t?.rawValue ?? "nil")") } }
// Full words.
expect("Hard Kick 01", .kick); expect("Snare Tight", .snare); expect("Clap Wide", .clap); expect("Rimshot 2", .rim)
expect("Closed Hat", .hat); expect("Open Hat 3", .open); expect("808 Long C", .bass); expect("Tom Low", .tom)
expect("Crash Big", .cymbal); expect("Shaker Loop", .perc); expect("Riser FX", .fx)
// Short names.
expect("KD_01", .kick); expect("kck-hard", .kick); expect("BD 909", .kick)
expect("SNR Room", .snare); expect("SD_03", .snare); expect("CP 2", .clap); expect("clp_dry", .clap)
expect("RS 1", .rim); expect("HH closed", .hat); expect("CHH 12", .hat); expect("OHH 4", .open)
expect("TM low", .tom); expect("CYM ride", .cymbal); expect("CRS 1", .cymbal); expect("PRC tick", .perc); expect("SHK 2", .perc); expect("CB 808", .bass)
// Bass Drum is a kick; words inside words are not names.
expect("Bass Drum 1", .kick); expect("BassDrum", .kick); expect("Sub Bass", .bass)
expect("Kicksnare", nil); expect("Pad Texture", .fx); expect("Vocal Chop", nil)
// The folder decides first.
if SoundType.guess("Pack/Kicks/Weird Name.wav") != .kick { fails.append("a Kicks folder makes a kick") }
if SoundType.guess("Pack/Drums/SNR 2.wav") != .snare { fails.append("a file's short name decides in a folder that names no kind") }
for f in fails { print("  FAIL drum names: " + f) }
print(fails.isEmpty ? "drum names: pass" : "drum names: \(fails.count) FAILED")
exit(fails.isEmpty ? 0 : 1)
SWIFT
"$swiftc" "$work/types.swift" "$work/main.swift" -o "$work/names" > "$work/build.log" 2>&1 || { cat "$work/build.log"; exit 1; }
"$work/names"
