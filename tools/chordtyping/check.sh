#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
 echo 'import Foundation'
 echo 'enum MusicalKey { static let noteNames = ["C","Db","D","Eb","E","F","Gb","G","Ab","A","Bb","B"] }'
 echo 'struct MusicScale { var degrees: [Int] }'
 awk '/^enum ChordFamily/,/^}/' "$app/Model/ChordAssistTheory.swift"
 awk '/^struct ChordShape/,/^}/' "$app/Model/ChordAssistTheory.swift"
 awk '/^struct SurfaceChord:/,/^}/' "$app/UI/PlaySurfaceView.swift"
 awk '/^enum SurfaceChordLayout:/,/^}/' "$app/UI/PlaySurfaceView.swift"
 awk '/^enum SurfaceChordTyping/,/^}/' "$app/UI/PlaySurfaceView.swift"
 cat "$app/Model/NitrousHarmony.swift"
 cat "$here/main.swift"
} > "$work/main.swift"
"${SWIFTC:-swiftc}" "$work/main.swift" -o "$work/check"
"$work/check"
