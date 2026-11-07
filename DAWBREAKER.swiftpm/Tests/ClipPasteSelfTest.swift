// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: clips onto other tracks, the pure rules (Model/ClipPaste.swift), R CLIP PASTE
//
// Pure: no Session, no views. Also run on Linux by tools/clippaste/check.sh. The session-level
// checks (Copy on one track, Paste on another, Shift-drag across lanes) are in
// ClipPasteSessionSelfTest.

enum ClipPasteSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // Lanes: 60 pt, 120 pt, 40 pt, 60 pt (each + 2 pt gap).
        let pitches: [Double] = [62, 122, 42, 62]
        check(ClipPaste.rowOffset(from: 0, y: 30, pitches: pitches) == 0, "R CLIP PASTE: a finger still on its own lane must stay on that track")
        check(ClipPaste.rowOffset(from: 0, y: 70, pitches: pitches) == 1, "R CLIP PASTE: a finger just inside the next lane must land on the next track")
        check(ClipPaste.rowOffset(from: 0, y: 180, pitches: pitches) == 1,
              "R CLIP PASTE: a tall lane must count as one track all the way down (not rows of the source lane's height)")
        check(ClipPaste.rowOffset(from: 0, y: 190, pitches: pitches) == 2, "R CLIP PASTE: past a tall lane the short one under it must be next")
        check(ClipPaste.rowOffset(from: 3, y: -1, pitches: pitches) == -1, "R CLIP PASTE: just above a lane must be the track above")
        check(ClipPaste.rowOffset(from: 3, y: -43, pitches: pitches) == -2, "R CLIP PASTE: above a short lane must reach the tall one")
        check(ClipPaste.rowOffset(from: 3, y: -164, pitches: pitches) == -2 && ClipPaste.rowOffset(from: 3, y: -165, pitches: pitches) == -3,
              "R CLIP PASTE: going up must count each lane's own height")
        check(ClipPaste.rowOffset(from: 3, y: 500, pitches: pitches) > 0, "R CLIP PASTE: below the last lane must point past the tracks (refused)")
        check(ClipPaste.rowOffset(from: 0, y: -10, pitches: pitches) < 0, "R CLIP PASTE: above the first lane must point past the tracks (refused)")

        // Paste rows: audio A0, MIDI M1, audio A2, MIDI M3.
        enum K { case audio, midi }
        let kinds: [K] = [.audio, .midi, .audio, .midi]
        check(ClipPaste.placements(target: 2, clips: [(.audio, 0)], trackKinds: kinds) == [2],
              "R CLIP PASTE: one audio clip must land on the audio track picked")
        check(ClipPaste.placements(target: 1, clips: [(.audio, 0)], trackKinds: kinds) == [nil],
              "R CLIP PASTE: an audio clip must never land on a MIDI track")
        check(ClipPaste.placements(target: 1, clips: [(.midi, 0), (.audio, 1), (.midi, 2)], trackKinds: kinds) == [1, 2, 3],
              "R CLIP PASTE: several clips must keep their track spacing from the target")
        check(ClipPaste.placements(target: 2, clips: [(.audio, 0), (.midi, 1), (.audio, 2)], trackKinds: kinds) == [2, 3, nil],
              "R CLIP PASTE: a clip past the last track must be left out, the rest still land")
        check(ClipPaste.placements(target: 0, clips: [(.audio, 0), (.audio, 1)], trackKinds: kinds) == [0, nil],
              "R CLIP PASTE: a clip that would land on a track of the other kind must be left out")

        // Which track: the menu's track, else the selected one, else the first of the clip's kind.
        check(ClipPaste.targetRow(asked: 3, selected: 1, firstKind: K.audio, trackKinds: kinds) == 3, "R CLIP PASTE: a menu's own track must win")
        check(ClipPaste.targetRow(asked: nil, selected: 1, firstKind: K.audio, trackKinds: kinds) == 1,
              "R CLIP PASTE: ⌘V must go to the selected track (refused there if it is the wrong kind, never moved elsewhere)")
        check(ClipPaste.targetRow(asked: nil, selected: nil, firstKind: K.midi, trackKinds: kinds) == 1,
              "R CLIP PASTE: with no track picked, the first track of the clip's kind")
        check(ClipPaste.targetRow(asked: nil, selected: nil, firstKind: K.midi, trackKinds: [K.audio]) == nil,
              "R CLIP PASTE: no track of the clip's kind at all must refuse")
    }
}
