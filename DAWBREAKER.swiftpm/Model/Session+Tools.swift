// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: edit tools (⌥ opens the tool pie; ⌘ held uses its pick)

extension Session {
    // MARK: Tools

    /// Choosing a chord arms Stamp in the piano roll so the next tap places it. The same
    /// choice remains the Command alternate after the user returns to Pointer.
    func pickStampChord(_ c: StampChord) {
        stampChord = c
        setTool(.stamp, window: .pianoRoll)
        flash("STAMP: \(c.name.uppercased())")
    }

    // MARK: Stamp length and note length (⌘ + mouse wheel / ⌘↑ ⌘↓, Model/RollWheel.swift)

    /// The Stamp's length at snap `snap`: the length set with the wheel or ⌘↑ / ⌘↓, else one bar
    /// (or the snap when that is longer).
    func stampLength(snap: Double) -> Double {
        stampLengthBeats ?? StampChord.length(snap: snap, beatsPerBar: beatsPerBar)
    }

    /// The Stamp is picked in the roll, as the ⌘ tool or the main tool: ⌘ + wheel and ⌘↑ / ⌘↓
    /// set its length.
    var stampLengthKeysOn: Bool { rollCmdTool == .stamp || rollTool == .stamp }

    /// The Stamp `steps` snap steps longer (+) or shorter (−); the flash says the new length.
    func stepStampLength(_ steps: Int) {
        let step = rollCommandStep
        let l = RollWheel.stampLength(stampLength(snap: step), steps: steps, step: step, beatsPerBar: beatsPerBar)
        stampLengthBeats = l
        flash("STAMP LENGTH " + RollWheel.label(l, beatsPerBar: beatsPerBar))
    }

    /// Every selected note in the region `steps` snap steps longer (+) or shorter (−), never
    /// shorter than a step. `commit` false: live, the wheel turn's end makes it one undo step;
    /// true: one undo step now (⌘↑ / ⌘↓). The next Pencil note takes the last one's length.
    func stepSelectedNoteLengths(regionID: UUID, trackID: UUID, steps: Int, commit: Bool) {
        let ids = selectedNoteIDs
        guard !ids.isEmpty else { flash("SELECT NOTES TO CHANGE THEIR LENGTH"); return }
        let step = rollCommandStep
        var last: Double? = nil
        updateNotes(regionID: regionID, trackID: trackID, commit: commit, label: "Note Length") { notes in
            for i in notes.indices where ids.contains(notes[i].id) {
                notes[i].lengthBeats = RollWheel.noteLength(notes[i].lengthBeats, steps: steps, step: step)
                last = notes[i].lengthBeats
            }
        }
        if let last { lastNoteLength = last }
    }

    struct ToolBubble: Equatable { var window: ToolWindow; var point: CGPoint; var touch: Bool
        /// The slices of the pie, clockwise from the top: Pointer, then the window's tools.
        var tools: [EditTool] { touch ? window.pieTools : window.secondaryPieTools }
    }

    /// A window's view reports that the pointer left it (another window may already own it).
    /// The tool pie covering the screen also ends the window's hover: that one is kept, so the
    /// next ⌥ still opens the pie there without the pointer having to move first.
    func pointerLeft(_ w: ToolWindow) { if pointerWindow == w, toolBubble == nil { pointerWindow = nil } }

    func cmdTool(_ w: ToolWindow) -> EditTool {
        switch w {
        case .tracks: return w.secondaryChoice(tracksCmdTool)
        case .pianoRoll: return rollCmdTool
        case .audioEditor: return audioEditorCmdTool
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

    /// The tool a click / touch uses right now in window `w`: the main tool, or with ⌘ held the
    /// window's secondary (⌘) tool, whatever the main tool is (MomentaryToolRule, Model/CursorRules.swift). In the
    /// Tracks area the toolbar's Scissors mode counts as the main tool too. The right mouse button
    /// held as a tool (Settings › View › Mouse, RightClickRule) wins over both while it is down.
    func activeTool(_ w: ToolWindow) -> EditTool {
        RightClickRule.tool(in: w, rightHeld: PressDown.rightHeld, normal: keyedTool(w))
    }

    /// The main tool, or the ⌘ tool while ⌘ (or a finger hold) asks for it.
    private func keyedTool(_ w: ToolWindow) -> EditTool {
        guard cmdHeld || PressDown.secondaryWindow == w else { return tool(w) }
        let main: EditTool = w == .tracks && trackTool == .split ? .scissors : tool(w)
        return MomentaryToolRule.tool(main: main, secondary: cmdTool(w), cmdHeld: true)
    }

    /// The Tracks toolbar mode (Loop / Scissors / Stretch) a click uses right now: ⌘ held, or the
    /// right button held as a tool, hands the click to that tool, so the toolbar mode stands aside.
    var activeTrackTool: TrackTool {
        MomentaryToolRule.trackTool(trackTool, cmdHeld: cmdHeld || PressDown.secondaryWindow == .tracks || PressDown.rightHeld?.window == .tracks)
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
            if t != .pointer { audioEditorCmdTool = t }
        }
        ToolCursor.refresh()
    }

    /// Gain can also be used directly on glass. The alternate assignment stays
    /// available after returning to the pointer or releasing the Command key.
    func toggleClipGainTool(in window: ToolWindow) {
        setKeyFocus(window == .audioEditor ? .editor : .tracks)
        setTool(tool(window) == .gain ? .pointer : .gain, window: window)
    }

    /// The editing window that has the key focus (UI/KeyFocusViews.swift): the Tracks area, or
    /// the open editor (the audio editor on an audio track, else the piano roll); nil for the Mixer.
    var focusedToolWindow: ToolWindow? {
        let f: ToolWindowFocus.Focus
        switch keyFocus {
        case .tracks: f = .tracks
        case .editor: f = .editor
        case .mixer: f = .mixer
        }
        return ToolWindowFocus.window(focus: f, editorShowsAudio: selectedChannelID.flatMap { project.track($0) }?.kind == .audio)
    }

    /// The ⌥ pie assigns the secondary tool to the editor actually UNDER the pointer,
    /// just like the visual cursor and its next click. A keyboard focus left in a
    /// different editor must not send the pick to that other window.
    /// The Mixer has no tool pie and never participates.
    var toolWindowNow: ToolWindow? {
        guard !ToolCursor.shared.isPointerOverMixer else { return nil }
        return pointerWindow
    }

    /// KeyHost: ⌘ down temporarily activates the editor's assigned Option-pie
    /// tool and changes the actual iPad pointer to its shape. ⌘ up restores the
    /// primary Intelligent Cursor's contextual shape and editing behavior.
    func setCmdHeld(_ down: Bool, fromKey: Bool = true) {
        if down && fromKey { cmdFromKey = true }
        guard down != cmdHeld else { return }
        cmdFromKey = down && fromKey
        if !down {
            // Clear latched pie tools before notifying observers of key-up. The Tracks
            // toolbar mode is itself a primary tool and must survive the temporary ⌘ tool.
            if tracksTool != .pointer { tracksTool = .pointer }
            if rollTool != .pointer { rollTool = .pointer }
            if audioEditor.pieTool != .pointer { audioEditor.setPieTool(.pointer) }
        }
        cmdHeld = down
        // Clear any held cursor glyph, and re-resolve from the actual final state.
        if !down {
            ToolCursor.shared.pressEnded()
            ToolCursor.refresh()
        }
    }

    /// A click, touch, pointer move or wheel turn: its flags (or the keyboard's own state) turn
    /// ⌘ on, so a ⌘ key-down that went to another responder still counts. Off only for a hold the
    /// app learned of this way (CmdKeyRule.synced): a hold from a real key-down waits for the
    /// real key-up, so a lagging hover event never drops the shape; a hold whose key-down went
    /// elsewhere lets go on the next event without ⌘, so the ⌘ tool never stays after ⌘ is up.
    func syncCmd(keyboard: Bool?, eventFlags: UIKeyModifierFlags) {
        let next = CmdKeyRule.synced(now: cmdHeld, fromKey: cmdFromKey, keyboard: keyboard,
                                     flagsCommand: eventFlags.contains(.command))
        if next != cmdHeld { setCmdHeld(next, fromKey: keyboard == true) }
    }

    /// KeyHost: ⌥ went down or up. A TAP and a HOLD are separate jobs (OptionKeyRule):
    /// - a quick tap with nothing else done opens the tool pie over the Tracks area, the piano
    ///   roll or the audio editor, centred on the pointer, and it stays open: click a slice, or
    ///   point at one and tap ⌥ again, to pick the ⌘ tool;
    /// - holding ⌥ is the copy key (⌥-drag copies regions, notes, automation points and
    ///   plug-ins) and ⌥-scroll zoom / ⌥ shortcuts. A hold never opens the pie, however long.
    func setOptionHeld(_ down: Bool) {
        guard down != optionHeld else { return }
        optionHeld = down
        if down {
            optionUsedForOther = false
            optionDownAt = ProcessInfo.processInfo.systemUptime
            optionDownPoint = pointerPoint
            return
        }
        let pie = toolBubble.map { !$0.touch } ?? false
        switch OptionKeyRule.onRelease(heldFor: ProcessInfo.processInfo.systemUptime - optionDownAt,
                                       usedForOther: optionUsedForOther, pieOpen: pie,
                                       stayedPut: Session.pieWaits(from: optionDownPoint, to: pointerPoint)) {
        case .openPie:
            openOptionPie()
        case .pickHovered:
            // Tapping ⌥ again picks the slice the pointer is on as the ⌘ tool.
            if let b = toolBubble, let t = toolPieHover, b.tools.contains(t) { setCmdTool(t, window: b.window); flashCmdTool(t) }
            toolBubble = nil
        case .closePie:
            toolBubble = nil
        case .nothing:
            break
        }
    }

    /// Opens the ⌥ pie at the pointer if this ⌥ press did nothing else and the pointer is over
    /// an editing window and stayed put.
    private func openOptionPie() {
        guard !optionUsedForOther, let w = toolWindowNow,
              Session.pieWaits(from: optionDownPoint, to: pointerPoint) else { return }
        toolBubble = ToolBubble(window: w, point: pointerPoint, touch: false)
    }

    /// ⌥ is doing another job (a click / touch → ⌥-drag copy, a scroll → ⌥-scroll zoom, a key →
    /// an ⌥ shortcut): the pie stays shut for the rest of this ⌥ press.
    private func optionUsedElsewhere() {
        guard optionHeld else { return }
        optionUsedForOther = true
    }

    /// KeyHost: another key went down (not ⌘ / ⌥ / Shift / Control). With ⌥ held it is an ⌥
    /// shortcut; a keyboard pie open on screen closes.
    func keyPressedWithModifier() {
        optionUsedElsewhere()
        if toolBubble?.touch == false { toolBubble = nil }
    }

    /// A trackpad scroll with ⌥ held is ⌥-scroll zoom (UI/Trackpad.swift), not a look for the
    /// pie: the pie stays shut, or closes, for the rest of this ⌥ press.
    func optionScrolled() {
        guard optionHeld else { return }
        optionUsedForOther = true
        if toolBubble?.touch == false { toolBubble = nil }
    }

    /// ToolCursor's press watcher: a click or touch went down anywhere. With ⌥ held it is an
    /// ⌥-click / ⌥-drag (copy), so the pie stays shut for this press.
    func pointerPressed() { optionUsedElsewhere() }

    func showTouchToolBubble(_ w: ToolWindow, at point: CGPoint) { toolBubble = ToolBubble(window: w, point: point, touch: true) }

    /// A pick in the pie (a tap or click on a slice, ⌥ pie or touch pie): the tool becomes that
    /// window's pointer until Pointer is picked again, and the pie closes.
    func pickTool(_ t: EditTool) {
        guard let b = toolBubble, b.tools.contains(t) else { return }
        if b.touch {
            // The two-finger pie has no ⌘ to hold: the pick is the pointer until Pointer is picked.
            setTool(t, window: b.window)
            flashTool(t)
        } else {
            // The ⌥ pie (2026-11-05): the pick is the ⌘ tool. While ⌘ is held the
            // pointer IS that tool; let go of ⌘ and the Pointer (select, trim, drag-select) is back.
            setCmdTool(t, window: b.window)
            if optionHeld { optionUsedForOther = true }   // the pie doesn't reopen during this ⌥ press
            flashCmdTool(t)
        }
        toolBubble = nil
    }

    /// The ⌥ pie's pick: the tool used only while ⌘ is held; the window's main tool
    /// returns to Pointer. The assignment survives every ⌘ release until changed again.
    /// The arrangement's top slice assigns Marquee. In the other editors Pointer still
    /// restores the main tool without overwriting their existing secondary.
    func setCmdTool(_ pick: EditTool, window w: ToolWindow) {
        let t = w.secondaryChoice(pick)
        guard w.secondaryPieTools.contains(t) else { return }
        let keep = t == .pointer
        switch w {
        case .tracks:
            tracksTool = .pointer
            if !keep { tracksCmdTool = t }
            trackTool = .pointer
        case .pianoRoll:
            rollTool = .pointer
            if !keep { rollCmdTool = t }
        case .audioEditor:
            // Assign, never activate: ⌘ enables this tool only while physically held.
            audioEditor.setPieTool(.pointer)
            if !keep { audioEditorCmdTool = t }
        }
        ToolCursor.refresh()
    }

    /// The ⌥ pie waits for the pointer to stay put: moving more than this while ⌥ is held means
    /// ⌥ is doing something else (a drag), not looking for a tool.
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
