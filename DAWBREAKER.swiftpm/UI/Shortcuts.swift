// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Keyboard shortcuts
//
// One table is the truth: it drives the UIKit key commands in `KeyHost` and the list
// shown in Settings. A shortcut whose feature is not built yet still has an entry, and
// pressing it says so on screen instead of doing nothing silently.

struct Shortcut: Identifiable {
    enum Group: String, CaseIterable {
        case transport = "TRANSPORT & VIEWS", navigation = "NAVIGATION", editing = "EDITING & PROJECT"
    }
    var id: String { name }
    let group: Group
    let name: String
    let key: KeyEquivalent
    let modifiers: EventModifiers
    let keyLabel: String
    /// nil = built; otherwise the milestone it arrives in.
    let notBuiltUntil: String?

    init(_ group: Group, _ name: String, _ key: KeyEquivalent, _ modifiers: EventModifiers = [], label: String,
         notBuiltUntil: String? = nil) {
        self.group = group
        self.name = name
        self.key = key
        self.modifiers = modifiers
        self.keyLabel = label
        self.notBuiltUntil = notBuiltUntil
    }

    /// The keys the typing keyboard plays while it owns the letters (Play Surface open, or the
    /// piano roll's TYPING on): A S D F G H J K L ; ' white keys, W E T Y U O black keys, Z / X
    /// octave (UI/KeyHost.swift). Only these stand aside then; every other shortcut (P, R, C, B,
    /// I, M, V, Shift-V, Space, Return, Delete, arrows, every ⌘ key) keeps working.
    static let typingKeys: Set<Character> = ["a", "s", "d", "f", "g", "h", "j", "k", "l", ";", "'",
                                             "w", "e", "t", "y", "u", "o", "z", "x"]

    var isTypingKey: Bool {
        modifiers.isEmpty && Self.typingKeys.contains(Character(key.character.lowercased()))
    }

    /// One of BreaKing's pad keys (Z X C V, A S D F, Q W E R) with no modifier: stands aside while
    /// BreaKing's window is in front (Stock/BreaKingPadKeys.swift).
    var isPadKey: Bool { modifiers.isEmpty && BreaKingPadKeys.owns(key.character) }

    /// A piano roll key (its name ends "(piano roll)").
    var isRollKey: Bool { name.hasSuffix("(piano roll)") }

    /// The same key and modifiers.
    func sameKey(as other: Shortcut) -> Bool {
        key.character.lowercased() == other.key.character.lowercased() && modifiers == other.modifiers
    }

    /// Its keys as stored (Model/ShortcutBindings.swift).
    var chord: KeyChord {
        let name: String
        // KeyEquivalent gained Equatable only in iOS 17. Compare its character instead so
        // custom shortcuts work on our iOS 16 deployment floor too.
        switch key.character {
        case KeyEquivalent.space.character: name = "space"
        case KeyEquivalent.return.character: name = "return"
        case KeyEquivalent.delete.character: name = "delete"
        case KeyEquivalent.tab.character: name = "tab"
        case KeyEquivalent.escape.character: name = "escape"
        case KeyEquivalent.upArrow.character: name = "up"
        case KeyEquivalent.downArrow.character: name = "down"
        case KeyEquivalent.leftArrow.character: name = "left"
        case KeyEquivalent.rightArrow.character: name = "right"
        default: name = String(key.character)
        }
        var m = 0
        if modifiers.contains(.shift) { m |= KeyChord.shift }
        if modifiers.contains(.control) { m |= KeyChord.control }
        if modifiers.contains(.option) { m |= KeyChord.option }
        if modifiers.contains(.command) { m |= KeyChord.command }
        return KeyChord(key: name, modifiers: m)
    }

    /// The same shortcut on other keys (a change made in Settings).
    func on(_ c: KeyChord) -> Shortcut {
        guard c != chord else { return self }
        let k: KeyEquivalent
        switch c.key {
        case "space": k = .space
        case "return": k = .return
        case "delete": k = .delete
        case "tab": k = .tab
        case "escape": k = .escape
        case "up": k = .upArrow
        case "down": k = .downArrow
        case "left": k = .leftArrow
        case "right": k = .rightArrow
        default: k = KeyEquivalent(c.key.first ?? " ")
        }
        var m: EventModifiers = []
        if c.modifiers & KeyChord.shift != 0 { m.insert(.shift) }
        if c.modifiers & KeyChord.control != 0 { m.insert(.control) }
        if c.modifiers & KeyChord.option != 0 { m.insert(.option) }
        if c.modifiers & KeyChord.command != 0 { m.insert(.command) }
        return Shortcut(group, name, k, m, label: c.label, notBuiltUntil: notBuiltUntil)
    }
}

enum ShortcutTable {
    /// A piano roll key may share its key with an app-wide one (a change in Settings › Keyboard
    /// Shortcuts can give the roll's row an app-wide row's keys). The key is published once, under the app-wide row;
    /// `resolve` hands the press to the roll's row while the piano roll has the key focus.
    static var published: [Shortcut] {
        let rows = all
        return rows.filter { s in !(s.isRollKey && rows.contains { !$0.isRollKey && $0.sameKey(as: s) }) }
    }

    /// Posted when a shortcut's keys change: the key host publishes its commands again.
    static let changedNotification = Notification.Name("DAWBREAKER.shortcutsChanged")

    /// Every shortcut on the keys it has on this iPad (Settings › Keyboard Shortcuts changes over
    /// the defaults; Model/ShortcutBindings.swift has the rules).
    static var all: [Shortcut] {
        let overrides = AppSettings.shared.shortcutOverrides
        guard !overrides.isEmpty else { return defaults }
        // UIKit asks for the key commands often: the table is rebuilt only when a change is made.
        if let cached = applied, cached.overrides == overrides { return cached.rows }
        let keys = ShortcutCustomizing.effective(defaults: defaults.map { ($0.name, $0.chord) }, overrides: overrides)
        let rows = defaults.map { s in keys[s.name].map { s.on($0) } ?? s }
        applied = (overrides, rows)
        return rows
    }
    /// Only read and written on the main thread (key commands, Settings).
    private static var applied: (overrides: [String: KeyChord], rows: [Shortcut])?

    /// The current keys of every shortcut, by name (for the change rules).
    static var currentChords: [String: KeyChord] {
        Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0.chord) })
    }

    /// The row a press runs: the roll's twin of `s` while the roll has the key focus, else `s`.
    static func resolve(_ s: Shortcut, rollFocused: Bool) -> Shortcut {
        guard rollFocused, !s.isRollKey, let twin = all.first(where: { $0.isRollKey && $0.sameKey(as: s) }) else { return s }
        return twin
    }

    /// The shortcuts as the app ships them.
    static let defaults: [Shortcut] = [
        Shortcut(.transport, "Play / Stop", .space, label: "Space"),
        Shortcut(.transport, "Record", "r", label: "R"),
        Shortcut(.transport, "Flashback Capture Recording", "r", .shift, label: "Shift-R"),
        Shortcut(.transport, "Go to Beginning", .return, label: "Return"),
        Shortcut(.transport, "Cycle Mode", "c", label: "C"),
        Shortcut(.transport, "Label Punch", "c", .shift, label: "Shift-C"),
        Shortcut(.transport, "Pattern / Song Mode", "p", .shift, label: "Shift-P"),
        Shortcut(.transport, "Modulation (focused track)", "m", .shift, label: "Shift-M"),
        Shortcut(.transport, "Back to Arrangement", "b", .shift, label: "Shift-B"),
        Shortcut(.transport, "Metronome On / Off", "k", label: "K"),
        Shortcut(.transport, "Count In On / Off", "k", .shift, label: "Shift-K"),
        Shortcut(.transport, "Mixer", "x", label: "X"),
        Shortcut(.transport, "Plug-in area (track quick access)", "b", label: "B"),
        Shortcut(.transport, "Fader (Inspector channel strip)", "v", label: "V"),
        Shortcut(.transport, "Solo (selected track)", "s", label: "S"),
        Shortcut(.transport, "Solo Off (all tracks)", "s", [.control, .option, .command], label: "Ctrl-Opt-Cmd-S"),
        Shortcut(.transport, "Mute / Unmute (all tracks)", "m", [.control, .option, .command], label: "Ctrl-Opt-Cmd-M"),
        Shortcut(.transport, "Mute (selected track)", "m", label: "M"),
        Shortcut(.transport, "Editor (Piano Roll / Audio)", "e", label: "E"),
        Shortcut(.transport, "Flex View (audio editor)", "f", .command, label: "Cmd-F"),
        Shortcut(.transport, "Browser (Library)", "y", label: "Y"),
        Shortcut(.transport, "Inspector (selected track)", "i", label: "I"),
        Shortcut(.transport, "Play Surfaces (Keyboard)", "p", label: "P"),
        Shortcut(.transport, "Pop-up Windows (hide; again brings them back)", "v", .shift, label: "Shift-V"),
        Shortcut(.navigation, "Forward 1 bar", ".", label: "."),
        Shortcut(.navigation, "Fast Forward 8 bars", ".", .shift, label: "Shift-."),
        Shortcut(.navigation, "Rewind 1 bar", ",", label: ","),
        Shortcut(.navigation, "Fast Rewind 8 bars", ",", .shift, label: "Shift-,"),
        Shortcut(.navigation, "Command Palette", "k", .command, label: "Cmd-K"),
        Shortcut(.editing, "Undo", "z", .command, label: "Cmd-Z"),
        Shortcut(.editing, "Redo", "z", [.command, .shift], label: "Shift-Cmd-Z"),
        Shortcut(.editing, "Cut (clips, or notes in the editor)", "x", .command, label: "Cmd-X"),
        Shortcut(.editing, "Copy (clips, notes in the editor, or the mixer plug-in)", "c", .command, label: "Cmd-C"),
        Shortcut(.editing, "Paste (clips at the playhead, or a plug-in, on the selected track)", "v", .command, label: "Cmd-V"),
        Shortcut(.editing, "Delete selection", .delete, label: "Delete"),
        Shortcut(.editing, "Raise Clip Gain", .upArrow, [.control, .shift], label: "Ctrl-Shift-↑"),
        Shortcut(.editing, "Lower Clip Gain", .downArrow, [.control, .shift], label: "Ctrl-Shift-↓"),
        Shortcut(.navigation, "Next key focus window (Tracks, Editor, Mixer)", .tab, label: "Tab"),
        Shortcut(.navigation, "Previous key focus window", .tab, .shift, label: "Shift-Tab"),
        Shortcut(.navigation, "Up: previous track · notes up a semitone", .upArrow, label: "↑"),
        Shortcut(.navigation, "Down: next track · notes down a semitone", .downArrow, label: "↓"),
        Shortcut(.navigation, "Left: previous region · note · channel strip", .leftArrow, label: "←"),
        Shortcut(.navigation, "Right: next region · note · channel strip", .rightArrow, label: "→"),
        Shortcut(.editing, "Transpose notes up an octave", .upArrow, .shift, label: "Shift-↑"),
        Shortcut(.editing, "Transpose notes down an octave", .downArrow, .shift, label: "Shift-↓"),
        Shortcut(.editing, "Nudge notes left (Nudge Value)", .leftArrow, .shift, label: "Shift-←"),
        Shortcut(.editing, "Nudge notes right (Nudge Value)", .rightArrow, .shift, label: "Shift-→"),
        Shortcut(.editing, "Select highest notes", .upArrow, .option, label: "Opt-↑"),
        Shortcut(.editing, "Select lowest notes", .downArrow, .option, label: "Opt-↓"),
        Shortcut(.editing, "Longer Stamp, or longer selected notes (piano roll)", .upArrow, .command, label: "Cmd-↑"),
        Shortcut(.editing, "Shorter Stamp, or shorter selected notes (piano roll)", .downArrow, .command, label: "Cmd-↓"),
        Shortcut(.editing, "Select All (clips or editor notes)", "a", .command, label: "Cmd-A"),
        Shortcut(.editing, "Align and Extend Note Starts (piano roll)", "[", .shift, label: "Shift-["),
        Shortcut(.editing, "Align and Extend Note Ends (piano roll)", "]", .shift, label: "Shift-]"),
        Shortcut(.editing, "Invert selected notes (piano roll)", "i", .shift, label: "Shift-I"),
        Shortcut(.editing, "Trim Note End to Remove Overlaps (piano roll)", "\\", label: "\\"),
        Shortcut(.editing, "Align and Trim Note Starts (piano roll)", "/", .shift, label: "Shift-/"),
        Shortcut(.editing, "Align and Trim Note Ends (piano roll)", "\\", .shift, label: "Shift-\\"),
        Shortcut(.editing, "Extend Ends to Next Chord (piano roll)", "\\", [.option, .shift], label: "Opt-Shift-\\"),
        Shortcut(.editing, "Split Notes at Playhead (piano roll)", "t", .command, label: "Cmd-T"),
        Shortcut(.editing, "Join Selected Regions (across tracks: mono or stereo mixdown)", "j", .command, label: "Cmd-J"),
        Shortcut(.editing, "Join Selected Notes (piano roll)", "j", .command, label: "Cmd-J"),
        Shortcut(.editing, "Strip Silence (selected audio clips)", "x", .control, label: "Ctrl-X"),
        Shortcut(.editing, "Mute / Unmute Selected Clips", "m", .control, label: "Ctrl-M"),
        Shortcut(.editing, "Mute / Unmute Selected Notes (piano roll)", "m", .control, label: "Ctrl-M"),
        Shortcut(.editing, "Repeat Notes (piano roll)", "r", .command, label: "Cmd-R"),
        Shortcut(.editing, "Strum & Expression (piano roll)", "s", .command, label: "Cmd-S"),
        Shortcut(.editing, "Save Project", "s", [.command, .shift], label: "Shift-Cmd-S"),
        Shortcut(.editing, "New Project", "n", .command, label: "Cmd-N"),
        Shortcut(.editing, "Open Project", "o", .command, label: "Cmd-O"),
        Shortcut(.editing, "Close Window", "w", .command, label: "Cmd-W"),
        Shortcut(.editing, "Settings", ",", .command, label: "Cmd-,"),
        Shortcut(.editing, "Learn MIDI (controller assignments)", "l", .command, label: "Cmd-L")
    ]
}

/// Invisible buttons that give the shortcuts to the window. Lives once, in `RootView`.
struct ShortcutLayer: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @Binding var showSettings: Bool
    @Binding var showOpen: Bool
    @Binding var newTrackTrigger: UUID?

    var body: some View {
        KeyHost(session: session, modalInputBlocked: newTrackTrigger != nil, perform: perform)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onAppear { installPaletteRunner() }
    }

    /// The region the piano roll is working on (for note copy / paste / delete).
    private var editingRegion: (UUID, UUID)? {
        session.rollRegion(atBeat: clock.transport.positionBeats).map { ($0.regionID, $0.trackID) }
    }

    /// The audio track the Editor shows, when it is open (Cmd-X / C / V / A act on its regions).
    private var audioEditorTrack: UUID? {
        guard session.editorOpen, let id = session.selectedChannelID, session.project.track(id)?.kind == .audio else { return nil }
        return id
    }

    /// The audio Editor has regions or a range picked (⌘X / ⌘C act on those).
    private var audioEditorPicked: Bool {
        !session.audioEditor.selection.isEmpty || session.audioEditor.range != nil
    }

    /// The clip picked in the Tracks area, with its track (⌘X / ⌘C; a multi-selection goes
    /// along, since Copy on one picked clip copies them all).
    private var pickedClip: (UUID, UUID)? {
        let ids = session.selectedRegionIDs.isEmpty ? Set(session.selectedRegionID.map { [$0] } ?? []) : session.selectedRegionIDs
        let anchor = session.selectedRegionID.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
        guard let rid = anchor, let t = session.project.tracks.first(where: { $0.region(rid) != nil }) else { return nil }
        return (rid, t.id)
    }

    private func arrow(_ key: ArrowKey, shift: Bool = false, option: Bool = false) {
        // Step Input (Model/Session+StepInput.swift): → skips a step (a rest), ← goes back one.
        if session.stepInputOn, !shift, !option, key == .left || key == .right, session.currentStepTarget() != nil {
            session.stepInputMove(key == .right ? 1 : -1)
            return
        }
        session.arrowKey(key, shift: shift, option: option, atBeat: clock.transport.positionBeats)
    }

    private func stepLength(_ steps: Int) {
        guard let (rid, tid) = editingRegion else { session.flash("OPEN THE PIANO ROLL (E) TO SET LENGTHS"); return }
        if session.stampLengthKeysOn { session.stepStampLength(steps) }
        else { session.stepSelectedNoteLengths(regionID: rid, trackID: tid, steps: steps, commit: true) }
    }

    private func perform(_ pressed: Shortcut) {
        // Keep the previous popover's modal editing boundary: Cmd-W dismisses, no
        // arrangement command runs while the picker owns the keyboard.
        if newTrackTrigger != nil {
            if pressed.name == "Close Window" { Motion.run(.modal, closing: true) { newTrackTrigger = nil } }
            return
        }
        // A key the roll shares with an app-wide shortcut is the roll's while it has the key focus.
        let s = ShortcutTable.resolve(pressed, rollFocused: session.keyFocus == .editor && editingRegion != nil)
        // PROJECTS page: nothing plays there, so Space and Return do nothing (the song behind it stays still).
        if showOpen {
            switch s.name {
            case "Play / Stop", "Go to Beginning": return
            default: break
            }
        }
        // A Freeze / Bounce / Join holds the screen; keys wait until it is done. An export
        // leaves the song editable (play and record say they wait).
        if session.renderJob?.background == false { return }
        // The ⌘S window is open: the transport and the window keys (E, P, X, Shift-V…) still
        // work, ⌘S accepts, ⌘W closes it; edits (Undo, note and clip edits) wait, so none can
        // land in the middle of its preview.
        if session.expressionOpen {
            switch s.name {
            case "Strum & Expression (piano roll)": session.acceptExpression(); return
            case "Close Window": session.cancelExpression(); return
            default: if s.group != .transport { return }
            }
        }
        // The Quick Quantize window is open: Accept keeps the quantized notes, ⌘W puts them back.
        if session.quickQuantizeOpen {
            switch s.name {
             case "Close Window": session.cancelQuickQuantize(); return
            default: if s.group != .transport { return }
            }
        }
        // The Ctrl-X window is open: the same, Ctrl-X keeps the cuts, ⌘W closes and leaves the clips.
        if session.stripSilenceOpen {
            switch s.name {
            case "Strip Silence (selected audio clips)": session.acceptStripSilence(); return
            case "Close Window": session.cancelStripSilence(); return
            default: if s.group != .transport { return }
            }
        }
        // Bounce In Place is open: ⌘W is its Cancel (Return is its Bounce key, in the window).
        if session.bounceInPlaceOpen {
            switch s.name {
            case "Close Window": session.cancelBounceInPlace(); return
            default: if s.group != .transport { return }
            }
        }
        if let when = s.notBuiltUntil {
            session.flash("\(s.name.uppercased()) — NOT BUILT YET (\(when.uppercased()))")
            return
        }
        switch s.name {
        case "Play / Stop": session.togglePlay()
        case "Record": session.recordButton()
        case "Flashback Capture Recording": session.captureRecording()
        case "Go to Beginning": session.returnToStart()
        case "Cycle Mode": session.toggleLoop()
        case "Label Punch": session.togglePunch()
        case "Pattern / Song Mode": session.togglePlaybackMode()
        case "Modulation (focused track)": session.toggleModulationWindow()
        case "Back to Arrangement": session.backToArrangement()
        case "Metronome On / Off": session.toggleMetronome()
        case "Count In On / Off": session.toggleCountIn()
        case "Solo (selected track)": if let id = session.selectedChannelID { session.setSolo(id, !(session.project.track(id)?.solo ?? false)) }
        case "Solo Off (all tracks)": session.clearAllSolos()
        case "Mute / Unmute (all tracks)": session.toggleMuteAll()
        case "Mute (selected track)": if let id = session.selectedChannelID { session.setMute(id, !(session.project.track(id)?.mute ?? false)) }
        case "Mixer": session.toggleMixerPane()
        case "Plug-in area (track quick access)": session.togglePluginArea()
        case "Fader (Inspector channel strip)": session.toggleFader()
        case "Play Surfaces (Keyboard)": session.togglePlaySurface()
        case "Editor (Piano Roll / Audio)": session.toggleEditor()
        // ⌘F: Flex on / off in the audio editor (opens it on the selected audio track first).
        case "Flex View (audio editor)":
            guard let id = session.selectedChannelID, session.project.track(id)?.kind == .audio else {
                session.flash("SELECT AN AUDIO TRACK FOR FLEX"); return
            }
            // A closed editor opens with Flex on (left on when it already was).
            if !session.editorOpen { session.showEditor(); if session.audioEditor.flexOn { return } }
            session.toggleAudioFlex(id)
        case "Save Project": if session.save(offerCopyOnRefusal: true) { session.flash("SAVED") }
        case "Browser (Library)": session.toggleBrowser()
        case "Inspector (selected track)": session.toggleInspector()
        // Shift-V: the pop-up windows hide (plug-in windows, floating FX rack, Step Sequencer,
        // Strum & Expression); again brings them back. Docks and panels stay (Model/PopUpWindows.swift).
        case "Pop-up Windows (hide; again brings them back)":
            session.togglePopUpWindows()
        case "Forward 1 bar": session.nudge(bars: 1)
        case "Fast Forward 8 bars": session.nudge(bars: 8)
        case "Rewind 1 bar": session.nudge(bars: -1)
        case "Fast Rewind 8 bars": session.nudge(bars: -8)
        case "Undo": session.undo()
        case "Redo": session.redo()
        // ⌘X / ⌘C act on what is picked: notes in the open piano roll, regions in the open audio
        // Editor, the plug-in slot last tapped in the open mixer, else the clips picked in the
        // Tracks area. ⌘V pastes whatever was copied last; clips go on the selected track at the
        // playhead (pick another track first to copy a clip onto it, audio on audio and MIDI on
        // MIDI); a plug-in goes on the selected track after its picked slot or at the end.
        case "Cut (clips, or notes in the editor)":
            if session.keyFocus == .tracks, session.tracksMarquee != nil {
                session.flash("CMD-C SEPARATES MARQUEE · DELETE CLEARS IT")
            } else if let (rid, tid) = editingRegion, !session.selectedNoteIDs.isEmpty {
                session.copySelectedNotes(regionID: rid, trackID: tid); session.deleteSelectedNotes(trackID: tid)
            } else if let id = audioEditorTrack, audioEditorPicked { session.audioCut(id) }
            else if let (rid, tid) = pickedClip { session.cutRegion(rid, trackID: tid) }
            else { session.flash("PICK A CLIP OR NOTES TO CUT") }
        case "Copy (clips, notes in the editor, or the mixer plug-in)":
            if session.keyFocus == .tracks, let m = session.tracksMarquee { session.isolateMarquee(m) }
            else if let (rid, tid) = editingRegion, !session.selectedNoteIDs.isEmpty { session.copySelectedNotes(regionID: rid, trackID: tid) }
            else if let id = audioEditorTrack, audioEditorPicked { session.audioCopy(id) }
            else if session.mixerPaneOpen, session.copyFocusedPluginSlot() {}
            else if let (rid, tid) = pickedClip { session.copyRegionToClipboard(rid, trackID: tid) }
            else { session.flash("PICK A CLIP OR NOTES TO COPY") }
        case "Paste (clips at the playhead, or a plug-in, on the selected track)":
            switch session.lastCopySource {
            case .notes where editingRegion != nil:
                if let (rid, tid) = editingRegion, let r = session.rollRegion(rid, trackID: tid) {
                    session.pasteNotes(regionID: rid, trackID: tid, atBeat: max(0, clock.transport.positionBeats - r.startBeats + r.offsetBeats))
                }
            case .audioEditor where audioEditorTrack != nil:
                session.audioPaste(audioEditorTrack!)
            case .plugin:
                session.pastePluginOnSelectedTrack()
            default:
                if session.regionClipboard != nil {
                    session.pasteRegion(onTrack: nil, atBeat: clock.transport.positionBeats)
                } else if session.lastCopySource == .notes {
                    session.flash("OPEN THE PIANO ROLL (E) TO PASTE NOTES")
                } else { session.flash("NOTHING TO PASTE") }
            }
        // Delete: the selection of the window with the key focus only (Model/KeyFocus.swift › DeleteScope).
        case "Delete selection": session.deleteSelection(atBeat: clock.transport.positionBeats)
        case "Raise Clip Gain": session.stepTracksClipGain(by: 1)
        case "Lower Clip Gain": session.stepTracksClipGain(by: -1)
        // Arrow keys: the job of the window with the key focus (Model/Session+KeyFocus.swift).
        case "Next key focus window (Tracks, Editor, Mixer)": session.cycleKeyFocus()
        case "Previous key focus window": session.cycleKeyFocus(back: true)
        case "Up: previous track · notes up a semitone": arrow(.up)
        case "Down: next track · notes down a semitone": arrow(.down)
        case "Left: previous region · note · channel strip": arrow(.left)
        case "Right: next region · note · channel strip": arrow(.right)
        case "Transpose notes up an octave": arrow(.up, shift: true)
        case "Transpose notes down an octave": arrow(.down, shift: true)
        case "Nudge notes left (Nudge Value)": arrow(.left, shift: true)
        case "Nudge notes right (Nudge Value)": arrow(.right, shift: true)
        case "Select highest notes": arrow(.up, option: true)
        case "Select lowest notes": arrow(.down, option: true)
        // ⌘↑ / ⌘↓ (a trackpad's ⌘ + mouse wheel, Model/RollWheel.swift): the Stamp one snap
        // step longer / shorter while it is picked, else the selected notes.
        case "Longer Stamp, or longer selected notes (piano roll)": stepLength(1)
        case "Shorter Stamp, or shorter selected notes (piano roll)": stepLength(-1)
        case "Select All (clips or editor notes)":
            guard !showOpen, !showSettings, !session.projectsPageShowing else { return }
            session.selectAllInKeyFocus(atBeat: clock.transport.positionBeats)
        case "Invert selected notes (piano roll)":
            if let (rid, tid) = editingRegion { session.invertSelectedNotes(regionID: rid, trackID: tid) }
            else { session.flash("OPEN THE PIANO ROLL (E) TO INVERT NOTES") }
        case "Trim Note End to Remove Overlaps (piano roll)":
            if let (rid, tid) = editingRegion { session.trimNoteEndsToRemoveOverlaps(regionID: rid, trackID: tid) }
            else { session.flash("OPEN THE PIANO ROLL (E) TO TRIM NOTE ENDS") }
        case "Align and Extend Note Starts (piano roll)", "Align and Extend Note Ends (piano roll)":
            guard !showOpen, session.keyFocus == .editor, let (rid, tid) = editingRegion else { return }
            session.alignSelectedNoteEdge(regionID: rid, trackID: tid, edge: s.name == "Align and Extend Note Starts (piano roll)" ? .start : .end)
        case "Align and Trim Note Starts (piano roll)", "Align and Trim Note Ends (piano roll)":
            guard !showOpen, !showSettings, !session.projectsPageShowing, session.keyFocus == .editor,
                  let (rid, tid) = editingRegion else { return }
            session.trimSelectedNoteEdge(regionID: rid, trackID: tid, edge: s.name == "Align and Trim Note Starts (piano roll)" ? .start : .end)
        case "Extend Ends to Next Chord (piano roll)":
            if let (rid, tid) = editingRegion { session.extendNoteEndsToNextChord(regionID: rid, trackID: tid) }
            else { session.flash("OPEN THE PIANO ROLL (E) TO TRIM NOTE ENDS") }
        case "Split Notes at Playhead (piano roll)":
            if let (rid, tid) = editingRegion { session.splitNotesAtPlayhead(regionID: rid, trackID: tid, atBeat: clock.transport.positionBeats) }
        case "Join Selected Notes (piano roll)":
            if let (rid, tid) = editingRegion { session.joinSelectedNotes(regionID: rid, trackID: tid) }
            else { session.flash("OPEN THE PIANO ROLL (E) TO JOIN NOTES") }
        // ⌘J outside the piano roll: the selected regions (Model/Session+JoinRegions.swift).
        case "Join Selected Regions (across tracks: mono or stereo mixdown)": session.joinSelectedRegions()
        case "Strip Silence (selected audio clips)": session.openStripSilence()
        // ⌃M outside the piano roll: every selected clip, audio and MIDI, on any track.
        case "Mute / Unmute Selected Clips": session.toggleMuteSelectedRegions()
        case "Mute / Unmute Selected Notes (piano roll)":
            if let (rid, tid) = editingRegion { session.toggleMuteSelectedNotes(regionID: rid, trackID: tid) }
            else { session.flash("OPEN THE PIANO ROLL (E) TO MUTE NOTES") }
        case "Repeat Notes (piano roll)":
            if let (rid, tid) = editingRegion { session.repeatSelectedNotes(regionID: rid, trackID: tid) }
            else { session.flash("OPEN THE PIANO ROLL (E) TO REPEAT NOTES") }
         case "Strum & Expression (piano roll)":
            // ⌘S is only Strum & Expression (no ⌘S save, so nothing is confused).
            // Save Project is Shift-⌘S.
            if let (rid, tid) = editingRegion { session.openExpression(regionID: rid, trackID: tid) }
            else { session.flash("OPEN THE PIANO ROLL (E) FOR STRUM & EXPRESSION · SAVE IS SHIFT-⌘S") }
        case "Learn MIDI (controller assignments)": session.toggleMIDILearn()
        case "New Project": session.newProject()
        case "Open Project": if session.saveBeforeLeaving(offerCopyOnRefusal: true) { showOpen = true }
        case "Close Window":
            if showSettings { showSettings = false }      // the Settings window first
            else if session.modulationOpen && session.windowStack.front(among: session.shownFloatingWindows) == .modulation { session.closeModulationWindow() }
            else if session.hasPluginWindows { session.closeAllPluginWindows() }
            else if session.editorOpen || session.mixerPaneOpen { session.editorOpen = false; session.mixerPaneOpen = false }
            else if session.openRackChannelID != nil { session.closeRack() }
            else if session.leftPanel != nil { session.leftPanel = nil }
            else { showSettings = false }
        case "Settings": showSettings.toggle()
        case "Command Palette": session.commandPaletteOpen = true
        default: break
        }
    }

    /// The command palette's entries run the same way their keys do (UI/CommandPaletteView.swift).
    private func installPaletteRunner() {
        CommandPaletteRunner.shared.run = { name in
            guard let s = ShortcutTable.all.first(where: { $0.name == name }) else { return }
            perform(s)
        }
    }
}

/// The shortcut list shown in Settings: every shortcut with its keys, Change (then press the
/// new keys; Esc cancels) and, once changed, Reset (Model/ShortcutBindings.swift).
struct ShortcutListView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var app = AppSettings.shared

    var body: some View {
        let changed = !app.shortcutOverrides.isEmpty
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(session.shortcutCapture.map { "Press the new keys for \($0). Esc cancels." }
                     ?? session.shortcutProblem ?? "Change gives a shortcut other keys.")
                    .font(.system(size: 11)).foregroundStyle(session.shortcutProblem != nil && session.shortcutCapture == nil ? Hardware.amberInk : Hardware.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if changed {
                    Button("Reset All") { session.resetAllShortcuts() }
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                        .buttonStyle(.plain)
                }
            }
            ForEach(Shortcut.Group.allCases, id: \.self) { group in
                EngravedLabel(text: group.rawValue, size: 9, color: Hardware.amberInk).padding(.top, 6)
                ForEach(ShortcutTable.all.filter { $0.group == group }) { s in
                    let capturing = session.shortcutCapture == s.name
                    HStack {
                        Text(capturing ? "…" : s.keyLabel).font(Hardware.readout(11))
                            .foregroundStyle(app.shortcutOverrides[s.name] != nil ? Hardware.amberInk : Hardware.textPrimary)
                            .frame(width: 100, alignment: .leading)
                        Text(s.name).font(.system(size: 11)).foregroundStyle(s.notBuiltUntil == nil ? Hardware.textPrimary : Hardware.textSecondary)
                        Spacer()
                        if let when = s.notBuiltUntil { EngravedLabel(text: when.uppercased(), size: 7, color: Hardware.textSecondary) }
                        if app.shortcutOverrides[s.name] != nil {
                            Button("Reset") { session.resetShortcut(s.name) }
                                .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary).buttonStyle(.plain)
                        }
                        Button(capturing ? "Cancel" : "Change") {
                            if capturing { session.finishShortcutCapture(nil) } else { session.captureShortcut(s.name) }
                        }
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                        .frame(minWidth: 56, minHeight: 28).contentShape(Rectangle())
                        .buttonStyle(.plain)
                        .accessibilityLabel(capturing ? "Cancel change of \(s.name)" : "Change keys for \(s.name)")
                    }
                }
            }
        }
    }
}
