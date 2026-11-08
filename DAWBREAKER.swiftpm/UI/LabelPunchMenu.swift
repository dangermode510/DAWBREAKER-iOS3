// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Cycle key's menu (right-click, two-finger tap or touch and hold)
//
// Label Punch: ticked while on. Turning it on opens the punch ruler under the bar ruler
// (UI/PunchRuler.swift) with its own punch in / punch out locators; the yellow cycle is left as
// it was. Used by the Cycle key in both control bars (Classic: UI/ShellBars.swift and
// UI/RootView.swift; Alternate and Glass: UI/AltShell.swift), and the same items are in the
// punch ruler's own menu (its header and a right-click on the ruler).

extension View {
    func labelPunchMenu(_ session: Session) -> some View {
        dawContextMenu { LabelPunchItems(session: session) }
    }
}

/// Label Punch's menu items: on / off, the locators at the playhead or the cycle, and Run-Up.
struct LabelPunchItems: View {
    let session: Session
    var showToggle = true

    var body: some View {
        if showToggle {
            Button { session.togglePunch() } label: {
                if session.project.transport.punchEnabled { MenuCheckedLabel("Label Punch") } else { Text("Label Punch") }
            }
        }
        Button("Punch In at Playhead") { session.setPunchInAtPlayhead() }
        Button("Punch Out at Playhead") { session.setPunchOutAtPlayhead() }
        Button("Punch Locators to Cycle") {
            let t = session.project.transport
            session.setPunchRange(punchIn: t.loopStartBeats, punchOut: t.loopEndBeats, commit: true)
        }
        Menu("Run-Up (Cycle Off)") {
            ForEach(PunchRunUp.choices, id: \.self) { bars in
                Button { session.setPunchRunUp(bars: bars) } label: {
                    if session.project.transport.punchRunUpBars == bars { MenuCheckedLabel(PunchRunUp.label(bars)) } else { Text(PunchRunUp.label(bars)) }
                }
            }
        }
    }
}
