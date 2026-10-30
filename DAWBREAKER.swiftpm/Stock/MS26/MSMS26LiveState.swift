// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Combine
import Foundation

// MARK: - Why this file exists
//
// SwiftUI redraws every view that watches an ObservableObject whenever ANY of its @Published
// values changes. AudioEngineHost holds a lot of state, so if the whole faceplate watched the
// engine, turning one knob would redraw ~60 knobs, 28 jacks and the keyboard, 60 times a second.
//
// So the fast-changing things live in their own small objects instead:
//
//   engine.knobs     one box per synth parameter. A knob watches only its own box.
//   engine.readout   the text the red display shows while you turn something.
//   engine.notes     which notes are sounding (lights up the onscreen keys).
//   engine.playhead  the sequencer step (lights the step lamps).
//   engine.history   whether UNDO / REDO can be pressed.
//
// A view should watch the smallest object that has what it needs.

/// One synth parameter's current value, for the UI. Written on the main thread only.
final class MS26ParameterBox: ObservableObject {
    @Published fileprivate(set) var value: Float

    init(_ value: Float) {
        self.value = value
    }
}

/// All parameter boxes, one per `MS26ParamID` number.
final class MS26ParameterBoxes {
    private let boxes: [MS26ParameterBox]

    init(values: [Float]) {
        boxes = values.map { MS26ParameterBox($0) }
    }

    subscript(_ id: MS26ParamID) -> MS26ParameterBox {
        boxes[id.rawValue]
    }

    /// Update one box. Does nothing (and redraws nothing) if the value is the same.
    func update(index: Int, to value: Float) {
        guard boxes.indices.contains(index), boxes[index].value != value else { return }
        boxes[index].value = value
    }

    /// Update every box from a full parameter list (after a preset load or an undo).
    func updateAll(from values: [Float]) {
        for index in 0..<min(values.count, boxes.count) where boxes[index].value != values[index] {
            boxes[index].value = values[index]
        }
    }
}

/// What the red matrix display shows while a control is moving ("CUTOFF  1.24 kHz").
/// `nil` means "show the preset name".
final class MS26Readout: ObservableObject {
    @Published fileprivate(set) var text: String?
    private var clearWork: DispatchWorkItem?

    /// Show `text` for 1.4 seconds, then go back to the preset name. Main thread only.
    func show(_ newText: String) {
        if text != newText { text = newText }
        clearWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.text = nil }
        clearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }
}

/// The sequencer's current step (0...11). Its own object, because it changes on every step and
/// only the step lamps need to redraw for it.
final class MS26Playhead: ObservableObject {
    @Published private(set) var step = 0

    /// Main thread only.
    func set(_ newStep: Int) {
        if step != newStep { step = newStep }
    }
}

/// Notes that are sounding right now, from any source (touch, MIDI keyboard, sequencer, pedal).
final class MS26ActiveNotes: ObservableObject {
    @Published fileprivate(set) var sounding: Set<UInt8> = []

    /// Main thread only.
    func set(_ notes: Set<UInt8>) {
        if sounding != notes { sounding = notes }
    }
}

// MARK: - Undo / redo

/// Everything one undo step puts back: every knob and switch, every cord, the sequencer,
/// and which preset was loaded.
struct MS26PatchState {
    var values: [Float]
    /// Where a double-tap sends each knob (the loaded preset's values).
    var initialValues: [Float]
    var cables: [PanelCable]
    var sequencer: MS26SequencerSnapshot
    var presetID: UUID?
    var presetName: String

    /// True when both states sound and look the same (ignores the double-tap targets).
    func samePatch(as other: MS26PatchState) -> Bool {
        values == other.values && cables == other.cables && sequencer == other.sequencer && presetID == other.presetID
    }
}

/// The undo and redo stacks. Only the engine changes them (main thread only).
///
/// How a step is made: right BEFORE something changes, the engine saves the current state here.
/// A knob drag saves once when the drag starts, so the whole drag is one step. Changes that
/// arrive without a gesture (a MIDI knob, a slider) are grouped: anything within 0.6 s of the
/// previous change joins the same step.
final class MS26UndoHistory: ObservableObject {
    @Published fileprivate(set) var canUndo = false
    @Published fileprivate(set) var canRedo = false
    /// True after any edit since the preset was loaded or saved. Shown as a dot on the display.
    @Published fileprivate(set) var isEdited = false

    static let maximumSteps = 100

    private var undoStack: [MS26PatchState] = []
    private var redoStack: [MS26PatchState] = []
    private var lastEditTime: TimeInterval = 0

    /// Save `state` as a new undo step. Any redo steps are thrown away (a new edit starts a new branch).
    func push(_ state: MS26PatchState) {
        lastEditTime = ProcessInfo.processInfo.systemUptime
        // Nothing changed since the last saved step (for example a knob was touched but not
        // turned): don't add an empty step that would make UNDO look like it did nothing.
        if let last = undoStack.last, last.samePatch(as: state) { return }
        undoStack.append(state)
        if undoStack.count > Self.maximumSteps { undoStack.removeFirst(undoStack.count - Self.maximumSteps) }
        redoStack.removeAll()
        isEdited = true
        refresh()
    }

    /// Called for every small change. Saves a step only when the previous change was a while ago.
    func pushIfNewEdit(_ makeState: () -> MS26PatchState) {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastEditTime > 0.6 {
            push(makeState())
        } else {
            lastEditTime = now
            isEdited = true
        }
    }

    /// Take the newest undo step. `current` goes onto the redo stack.
    /// Steps identical to `current` are skipped, so every press of UNDO changes something.
    func popUndo(current: MS26PatchState) -> MS26PatchState? {
        lastEditTime = 0
        while let state = undoStack.popLast() {
            if state.samePatch(as: current) { continue }
            redoStack.append(current)
            refresh()
            return state
        }
        refresh()
        return nil
    }

    /// Take the newest redo step. `current` goes back onto the undo stack.
    func popRedo(current: MS26PatchState) -> MS26PatchState? {
        lastEditTime = 0
        while let state = redoStack.popLast() {
            if state.samePatch(as: current) { continue }
            undoStack.append(current)
            refresh()
            return state
        }
        refresh()
        return nil
    }

    /// The patch on screen now matches a saved or freshly loaded preset.
    func markClean() {
        if isEdited { isEdited = false }
        lastEditTime = 0
    }

    private func refresh() {
        if canUndo != !undoStack.isEmpty { canUndo = !undoStack.isEmpty }
        if canRedo != !redoStack.isEmpty { canRedo = !redoStack.isEmpty }
    }
}
