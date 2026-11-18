// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Pattern / Song and Back to Arrangement on the control bars (Model/PlaybackModes.swift)
//
// Both control bars carry the same two keys after Cycle: PAT / SONG (tap switches, Shift-P; lit
// amber in Pattern Mode) and Back to Arrangement (lit amber while a sequencer lane plays its
// pattern over the arrangement or Pattern Mode is on; Shift-B). The Alternate bar puts them in its
// ••• menu when the window is narrow (AltBarFit.dropOrder). Hold or right-click PAT / SONG for the
// menu below.

enum PlaybackModeLook {
    /// Pattern Mode, and a lane playing its pattern over the arrangement (the sequencer's lamp too).
    static let amber = Color(red: 1.0, green: 0.70, blue: 0.22)
}

/// Song Mode, Pattern Mode (the one in force ticked) and Back to Arrangement. Takes the session
/// itself, like `LabelPunchItems`: the app's menus are built away from the key.
struct PlaybackModeMenuItems: View {
    let session: Session

    var body: some View {
        let mode = session.project.playbackMode
        ForEach(PlaybackMode.allCases, id: \.self) { m in
            Button { session.setPlaybackMode(m) } label: {
                if m == mode { MenuCheckedLabel("\(m.title) Mode") } else { Text("\(m.title) Mode") }
            }
        }
        Button { session.backToArrangement() } label: { Text("Back to Arrangement") }
            .disabled(!session.project.arrangementBypassed)
    }
}

