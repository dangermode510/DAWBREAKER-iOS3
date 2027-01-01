from pathlib import Path
import sys
app = Path(sys.argv[1])
def src(name): return (app/name).read_text()
grid = src("Editors/RollNoteGrid.swift")
roll = src("Editors/PianoRollView.swift")
session = src("Model/Session+Notes.swift")
controls = src("Model/Session+Controls.swift")
selection = src("Model/RegionSelection.swift")
cursor = src("UI/ToolCursor.swift")
engine = src("Engine/MidiTrackPlayer.swift")
checks = {
    "roll id uses actual joined members": "RollEditScope(track: trackID" in roll and "rollJoinMembers(trackID)" in roll,
    "reselection changes grid lifetime": ".id(RollGridIdentity(scope: scope, focusRevision: session.rollFocusRevision))" in roll,
    "track focus clears note selection": "session.selectedNoteIDs = []" in roll and "retireRollFocus()" in src("Model/SelectionLinks.swift"),
    "clip tap and group pick retire old focus": selection.count("retireRollFocus()") >= 3,
    "focus clears selection and cancels old track audition": "rollFocusRevision &+= 1" in session and "cancelRollAuditions(trackID: trackID)" in session,
    "note gesture owns session edit": "guard session.beginRollEdit(editOwner)" in grid and "guard let current = rollEditOwner" in controls,
    "idle/cancelled scroll cannot restore old selection": "if owned && restoreSelection" in grid and "press.isRefused(sequence:" in grid,
    "scope loss cannot restore old selection": "takeBack(restoreSelection: false)" in grid,
    "old box cannot follow scroll": "guard mayEdit, let l = lassoRect" in grid and "guard mayEdit, case let .marquee" in grid,
    "old move cannot follow scroll": "if mayEdit, case let .move(_, originals) = drag" in grid,
    "old gesture end cannot tap": "guard press.matches(sequence: PressDown.rollSequence" in grid and "if multiTouch { takeBack(); return }" in grid,
    "multi touch sequence persists after last lift": "rollMultiSequence = rollSequence" in cursor and "rollSequence &+= 1" in cursor,
    "finger and trackpad keyboard scroll does not play": "!PressDown.rollWasMultiTouch, PressDown.isDown" in src("Editors/RollKeyboard.swift"),
    "cancelled cuts not committed on first finger": "drag = .cut(ids, cut)" in grid and grid.index("session.splitNotes(ids, regionID: region.id, trackID: track.id, atContentBeat: beat)") > grid.index(".onEnded { g in"),
    "expired ring attacks coalesced before event sorting": "pendingIndex[pitch]" in engine and "wanted[p] { pushLocked(pitch: p, velocity: 0)" in engine,
    "delayed preview release cannot stop new note": "self.auditionTickets[trackID]?[pitch] == ticket" in session,
}
for name, ok in checks.items():
    print(("PASS " if ok else "FAIL ") + name)
print(f"source rules: {sum(checks.values())}/{len(checks)}")
sys.exit(0 if all(checks.values()) else 1)
