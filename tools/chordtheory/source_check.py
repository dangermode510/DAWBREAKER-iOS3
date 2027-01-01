"""Assert retirement at the app entry points while preserving shared explicit chord tools."""
from pathlib import Path
import re
import sys

app = Path(sys.argv[1])
def source(name):
    return (app / name).read_text()

retired_names = re.compile(
    r"\b(?:ChordAssist\w*|chordAssist\w*|chordHold\w*|armChordHold|NextChord|ChordBubbleLayout|"
    r"ChordScoreWeights|ChordSuggestion\w*|ChordVoicer|HarmonyStyle|TonalCenter|TonalReading|ChordInKey)\b")
runtime = [p for p in app.rglob("*.swift") if "Tests" not in p.relative_to(app).parts]
leftovers = [(str(p.relative_to(app)), match.group()) for p in runtime
             if (match := retired_names.search(p.read_text()))]
grid = source("Editors/RollNoteGrid.swift")
settings = source("UI/SettingsWindow.swift")
theory = source("Model/ChordTheory.swift")
tests = source("Tests/SelfTest.swift")
checks = {
    "no runtime suggestion or preference symbols": not leftovers,
    "settings navigation no longer offers Chord Assist": '"Chord Assist"' not in settings,
    "no retired source files": not any((app / p).exists() for p in [
        "Editors/ChordAssistBubble.swift", "Model/ChordAssistSuggest.swift",
        "Model/Session+ChordAssist.swift", "Model/ChordAssistTheory.swift",
        "UI/SettingsChordAssistPane.swift"
    ]),
    "pointer lasso remains active": "drag = .lasso(" in grid and "selectAudition.begin()" in grid,
    "stamp remains active and committed": "drag = .stamp" in grid and "placeStamp(spot)" in grid,
    "press and scroll cancel ownership preserved": "guard press.matches(sequence: PressDown.rollSequence" in grid
        and "if multiTouch { takeBack(); return }" in grid,
    "selected chord labels retained": "RollSelectionHarmony.labels" in grid,
    "shared theory has stable shape IDs": len(re.findall(r'ChordShape\(id: "[^"]+"', theory)) == 30,
    "Play Surface resolves shared chord shapes": "ChordShape.all.first" in source("UI/PlaySurfaceView.swift"),
    "Nitrous implementation remains present": (app / "Model/NitrousHarmony.swift").exists(),
    "Step Sequencer still reads existing MIDI chords": "ChordGrouping.read(r.notes).chords" in source("Model/Session+StepSequencer.swift"),
    "Chord Track still generates editable MIDI": "static func midiRegion(" in source("Model/ChordTrack.swift"),
    "manual chord patterns remain available": "func insertChordProgression(" in source("Model/Session+ChordTrack.swift"),
    "diagnostics test retained theory and recall, not retired feature": 'Stage("ChordTheory")' in tests
        and 'Stage("ChordTools")' in tests and "ChordAssistSelfTest" not in tests and "chordAssistSession" not in tests,
}
for name, ok in checks.items():
    print(("PASS " if ok else "FAIL ") + name)
if leftovers:
    print("Retired references:", leftovers)
print(f"chord tools source rules: {sum(checks.values())}/{len(checks)}")
sys.exit(0 if all(checks.values()) else 1)
