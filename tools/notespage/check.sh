#!/bin/sh
# The NOTES page (PITCHLINE's and TUNE's note editor, Editors/TuneNoteEditorView.swift) measured
# through the real note model and renderer: every note value (PITCH, DRIFT, VIBRATO, FORMANT,
# LEVEL, LENGTH) swept across its whole travel and rendered, every toolbar action (SNAP
# OFF / SEMITONE / SCALE and the PITCH · TIME double tap, CORRECT with CENTRE and STRAIGHTEN,
# QUANTIZE with GRID and STRENGTH, JOIN, SPLIT, RESET, A / B, DETECT AGAIN, the TIME / DRIFT /
# VIBRATO / FORMANT / LEVEL double taps) done the way the page does it, and the note HUD (every
# ring reads back what it sets, Pitch and Time move all picked notes alike, the Pitch ring heard to
# the cent, ↑ ↓ free / semitone / scale / octave steps, the HUD placed under or beside the notes) and
# the audio editor's Flex Pitch (Model/FlexPitch.swift: Fine heard to the cent, Drift In / Out shape
# only the note's edges and survive split / join and old songs, every Reset item, the hot spots,
# Create MIDI Track from Flex Pitch Data's notes and velocities, the mode menu). Each knob must move the
# sound from its first step, every step further than the last, and land where its readout says.
# tools/notespage/audit.swift prints the table and the limits. Usage: tools/notespage/check.sh [swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${1:-${SWIFTC:-swiftc}}
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
# ClipBuffer, lifted out of AudioClips.swift (the rest of that file needs AVFoundation).
{ echo "import Foundation"; awk '/^final class ClipBuffer/,/^}/' "$APP/Engine/AudioClips.swift"; } > "$OUT/clipbuffer.swift"
cp "$here/audit.swift" "$OUT/main.swift"
"$SWIFTC" -O "$APP/Engine/WavePeaks.swift" "$APP/Engine/ClipMemory.swift" "$APP/Engine/TransientDetector.swift" "$APP/Engine/StretchEngine.swift" \
  "$APP/Model/NoteTune.swift" "$APP/Model/FlexPitch.swift" "$APP/Engine/NoteTuneDSP.swift" "$OUT/clipbuffer.swift" "$APP/Tests/NoteTuneSelfTest.swift" "$OUT/main.swift" -o "$OUT/notespage"
"$OUT/notespage"
