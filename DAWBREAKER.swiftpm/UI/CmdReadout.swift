// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import GameController
import SwiftUI
import UIKit

// MARK: - ⌘ Key Readout (Settings › View › Intelligent Cursor, off by default)
//
// Where ⌘ goes on this iPad, for a screenshot: every path that can see ⌘ (the key host's own
// presses, the app's whole event stream, the game keyboard, each click's flags) logs a line, and
// the live state shows above them: ⌘ held, the window under the pointer, the window in focus,
// that window's main tool, ⌘ tool and the tool a click uses now, the keyboard and who holds it.
// Nothing is logged while it is off; never on the audio thread.

final class CmdReadout: ObservableObject {
    static let shared = CmdReadout()
    /// Main thread only.
    var on = AppSettings.shared.cmdReadout
    @Published private(set) var lines: [String] = []

    /// The line is only built while the readout is on: it is called on every key and press.
    func log(_ s: @autoclosure () -> String) {
        guard on else { return }
        let s = s()
        let t = String(format: "%.2f", ProcessInfo.processInfo.systemUptime.truncatingRemainder(dividingBy: 1000))
        lines.append(t + "  " + s)
        if lines.count > 14 { lines.removeFirst(lines.count - 14) }
    }
}

/// The readout, top left over everything, never taking a touch. Only built while switched on.
struct CmdReadoutLayer: View {
    @ObservedObject private var app = AppSettings.shared
    var body: some View {
        if app.cmdReadout { CmdReadoutPanel().allowsHitTesting(false) }
    }
}

private struct CmdReadoutPanel: View {
    @EnvironmentObject var session: Session
    @ObservedObject private var log = CmdReadout.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            VStack(alignment: .leading, spacing: 2) {
                Text(state).fontWeight(.bold)
                ForEach(Array(log.lines.enumerated()), id: \.offset) { _, l in Text(l) }
            }
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(Hardware.textPrimary)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.popover))
            .padding(.top, 60).padding(.leading, 8)
        }
    }

    private var state: String {
        func name(_ w: ToolWindow?) -> String {
            switch w {
            case .tracks?: return "tracks"
            case .pianoRoll?: return "pianoRoll"
            case .audioEditor?: return "audioEditor"
            case nil: return "none"
            }
        }
        let w = session.pointerWindow
        var s = "⌘ held \(session.cmdHeld) · pointer over \(name(w)) · focus \(name(session.focusedToolWindow))"
        if let w { s += "\nmain \(session.tool(w).rawValue) · ⌘ tool \(session.cmdTool(w).rawValue) · click uses \(session.activeTool(w).rawValue)" }
        s += "\n" + ToolCursor.shared.readoutLine
        let kb = GCKeyboard.coalesced != nil ? "connected" : "not seen"
        s += "\ngame keyboard \(kb) · keyboard held by \(KeyboardHolder.name(in: WindowSpace.host?.window))"
        return s
    }
}
