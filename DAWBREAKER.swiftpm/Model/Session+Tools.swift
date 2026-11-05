// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: edit tools (the pie's pick is the pointer; ⌘ flips to the alternate; the tool pie)

extension Session {
    // MARK: Tools

    /// A pick in the roll's chord menu: that chord, and the Stamp tool on as the pointer so the
    /// next tap or click on the grid places it.
    func pickStampChord(_ c: StampChord) {
        stampChord = c
        setTool(.stamp, window: .pianoRoll)
        flash("STAMP: \(c.name.uppercased()) — TAP THE ROLL")
    }

    struct ToolBubble: Equatable { var window: ToolWindow; var point: CGPoint; var touch: Bool
        /// The slices of the pie, clockwise from the top: Pointer, then the window's tools.
        var tools: [EditTool] { window.pieTools }
    }

    /// A window's view reports that the pointer left it (another window may already own it).
    /// The tool pie covering the screen also ends the window's hover: that one is kept, so the
    /// next ⌘ still opens the pie there without the pointer having to move first.
    func pointerLeft(_ w: ToolWindow) { if pointerWindow == w, toolBubble == nil { pointerWindow = nil } }

    func cmdTool(_ w: ToolWindow) -> EditTool {
        switch w {
        case .tracks: return tracksCmdTool
        case .pianoRoll: return rollCmdTool
        case .audioEditor: return .pointer
        }
    }

    /// The window's pointer tool (what the pie picked).
    func tool(_ w: ToolWindow) -> EditTool {
        switch w {
        case .tracks: return tracksTool
        case .pianoRoll: return rollTool
        case .audioEditor: return audioEditor.pieTool
        }
    }

    /// The tool a click / touch uses right now in window `w`: the pointer tool, or with ⌘ held
    /// its alternate (the last picked tool while the Pointer is on, else the Pointer).
    func activeTool(_ w: ToolWindow) -> EditTool {
        let t = tool(w)
        guard cmdHeld, w != .audioEditor else { return t }
        return t == .pointer ? cmdTool(w) : .pointer
    }

    /// Make `t` window `w`'s pointer tool (the pie, the piano roll's tool keys). A tool other
    /// than the Pointer also becomes the ⌘-click alternate for when the Pointer is back. In
    /// the Tracks area it takes over from the toolbar's Loop / Split / Text modes, so the
    /// picked tool is what a click does.
    func setTool(_ t: EditTool, window w: ToolWindow) {
        guard w.pieTools.contains(t) else { return }
        switch w {
        case .tracks:
            tracksTool = t
            if t != .pointer { tracksCmdTool = t }
            trackTool = .pointer
        case .pianoRoll:
            rollTool = t
            if t != .pointer { rollCmdTool = t }
        case .audioEditor:
            audioEditor.setPieTool(t)
        }
        ToolCursor.refresh()
    }

    /// KeyHost: ⌘ went down or up. Held on its own for a moment over the Tracks area, the
    /// piano roll or the audio editor, the tool pie opens centred on the pointer; any other key
    /// (⌘Z…) cancels it. Letting go of ⌘ picks the slice the pointer moved toward, if any, and
    /// it becomes the pointer.
    func setCmdHeld(_ down: Bool) {
        guard down != cmdHeld else { return }
        cmdHeld = down
        if down {
            cmdUsedForShortcut = false
            let downAt = pointerPoint
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                // ⌘ held still opens the pie; ⌘ held while the pointer moves is the ⌘ tool in use
                // (Tyrone, 2026-11-04: "hold cmd, select tool, use tool").
                guard let self, self.cmdHeld, !self.cmdUsedForShortcut, let w = self.pointerWindow,
                      Session.pieWaits(from: downAt, to: self.pointerPoint) else { return }
                self.toolBubble = ToolBubble(window: w, point: self.pointerPoint, touch: false)
            }
        } else if let b = toolBubble, !b.touch {
            // Letting go of ⌘ confirms the slice the pointer moved toward as the ⌘ tool.
            if let t = toolPieHover, b.tools.contains(t) { setCmdTool(t, window: b.window); flashCmdTool(t) }
            toolBubble = nil
        }
    }

    /// KeyHost: another key went down while ⌘ was held (a shortcut, not a tool change).
    func keyPressedWithCmd() { cmdUsedForShortcut = true; if toolBubble?.touch == false { toolBubble = nil } }

    /// A trackpad scroll with ⌘ held is a Command-swipe (UI/Trackpad.swift), not a look for the
    /// ⌘ tool pie: the pie stays shut, or closes, for the rest of this ⌘ hold.
    func commandScrolled() {
        guard cmdHeld else { return }
        cmdUsedForShortcut = true
        if toolBubble?.touch == false { toolBubble = nil }
    }

    func showTouchToolBubble(_ w: ToolWindow, at point: CGPoint) { toolBubble = ToolBubble(window: w, point: point, touch: true) }

    /// A pick in the pie (a tap or click on a slice, ⌘ pie or touch pie): the tool becomes that
    /// window's pointer until Pointer is picked again, and the pie closes.
    func pickTool(_ t: EditTool) {
        guard let b = toolBubble, b.tools.contains(t) else { return }
        if b.touch {
            // The two-finger pie has no ⌘ to hold: the pick is the pointer until Pointer is picked.
            setTool(t, window: b.window)
            flashTool(t)
        } else {
            // The ⌘ pie (Tyrone, 2026-11-04): the pick is the ⌘ tool. While ⌘ stays down the
            // pointer IS that tool; let go of ⌘ and the Pointer (select, trim, drag-select) is back.
            setCmdTool(t, window: b.window)
            cmdUsedForShortcut = true            // the pie doesn't reopen during this hold
            flashCmdTool(t)
        }
        toolBubble = nil
    }

    /// The ⌘ pie's pick: the tool used while ⌘ is held; the window's main tool goes back to the Pointer.
    func setCmdTool(_ t: EditTool, window w: ToolWindow) {
        guard w.pieTools.contains(t) else { return }
        switch w {
        case .tracks:
            tracksTool = .pointer
            if t != .pointer { tracksCmdTool = t }
            trackTool = .pointer
        case .pianoRoll:
            rollTool = .pointer
            if t != .pointer { rollCmdTool = t }
        case .audioEditor:
            audioEditor.setPieTool(t)
        }
        ToolCursor.refresh()
    }

    /// The ⌘ pie waits for the pointer to stay put: moving more than this while ⌘ is held means
    /// the ⌘ tool is being used, not looked for.
    static let pieStillDistance: CGFloat = 6

    static func pieWaits(from a: CGPoint, to b: CGPoint) -> Bool {
        hypot(b.x - a.x, b.y - a.y) <= pieStillDistance
    }

    private func flashCmdTool(_ t: EditTool) {
        flash(t == .pointer ? "POINTER" : "⌘ \(t.rawValue) — HOLD ⌘ TO USE IT")
    }

    private func flashTool(_ t: EditTool) {
        flash(t == .pointer ? "POINTER" : "\(t.rawValue) — PICK POINTER IN THE TOOL PIE TO GO BACK")
    }

    /// Click in a Marquee selection: play just that section, then stop.
    func playRange(_ m: MarqueeRange) {
        guard m.end > m.start else { return }
        rangePlayToken += 1
        let token = rangePlayToken
        engine.post(.locate(beats: m.start))
        engine.post(.play)
        let seconds = (m.end - m.start) * 60 / max(project.tempo, 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.rangePlayToken == token, self.engine.publishedTransport.playing else { return }
            self.engine.post(.stop)
        }
    }
}
