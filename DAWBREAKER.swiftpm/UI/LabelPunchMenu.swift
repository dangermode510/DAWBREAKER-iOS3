// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Cycle key's menu (right-click, two-finger tap or touch and hold)
//
// Label Punch (Tyrone's name for it, 2026-11-06): ticked while on. Turning it on shows the red
// punch locators in the ruler (UI/TracksRuler.swift); the yellow cycle is left as it was.
// Used by the Cycle key in both control bars (Classic: UI/ShellBars.swift and UI/RootView.swift;
// Alternate: UI/AltShell.swift).

extension View {
    func labelPunchMenu(_ session: Session) -> some View {
        dawContextMenu {
            Button { session.togglePunch() } label: {
                if session.project.transport.punchEnabled { MenuCheckedLabel("Label Punch") } else { Text("Label Punch") }
            }
        }
    }
}
