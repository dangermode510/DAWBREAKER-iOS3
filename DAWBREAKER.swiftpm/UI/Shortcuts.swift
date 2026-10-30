// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Keyboard shortcuts
//
// One table is the truth: it drives the hidden key handlers in `ShortcutLayer` and the list
// shown in Settings. A shortcut whose feature is not built yet still has an entry, and
// pressing it says so on screen instead of doing nothing silently.

struct Shortcut: Identifiable {
    enum Group: String, CaseIterable {
        case transport = "TRANSPORT & VIEWS", navigation = "NAVIGATION", editing = "EDITING & PROJECT"
    }
    let id = UUID()
    let group: Group
    let name: String
    let key: KeyEquivalent
    let modifiers: EventModifiers
    let keyLabel: String
    /// nil = built; otherwise the milestone it arrives in.
    let notBuiltUntil: String?
    /// The editor's own key handler does it (CPTP's roll shortcuts) while the editor is open.
    let editorHandles: Bool

    init(_ group: Group, _ name: String, _ key: KeyEquivalent, _ modifiers: EventModifiers = [], label: String,
         notBuiltUntil: String? = nil, editorHandles: Bool = false) {
        self.group = group
        self.name = name
        self.key = key
        self.modifiers = modifiers
        self.keyLabel = label
        self.notBuiltUntil = notBuiltUntil
        self.editorHandles = editorHandles
    }

    /// Plain letters are piano keys while musical typing is on, so those stand aside then.
    var isPlainLetter: Bool { modifiers.isEmpty && key != .space && key != .return && key != .delete && key != "." && key != "," }
}

enum ShortcutTable {
    static let all: [Shortcut] = [
        Shortcut(.transport, "Play / Stop", .space, label: "Space"),
        Shortcut(.transport, "Record (selected MIDI track's roll)", "r", label: "R"),
        Shortcut(.transport, "Flashback Capture Recording", "r", .shift, label: "Shift-R", notBuiltUntil: "Milestone 4"),
        Shortcut(.transport, "Go to Beginning", .return, label: "Return"),
        Shortcut(.transport, "Cycle Mode", "c", label: "C"),
        Shortcut(.transport, "Metronome On / Off", "k", label: "K"),
        Shortcut(.transport, "Count In", "k", .shift, label: "Shift-K", notBuiltUntil: "Milestone 4"),
        Shortcut(.transport, "Mute (selected track)", "m", .command, label: "Cmd-M"),
        Shortcut(.transport, "Solo (selected track)", "s", .command, label: "Cmd-S"),
        Shortcut(.transport, "Mixer", "x", .command, label: "Cmd-X"),
        Shortcut(.transport, "Editor (Piano Roll / Audio) open / close", "e", label: "E"),
        Shortcut(.transport, "Browser (Instruments, MIDI FX, Audio FX)", "y", label: "Y"),
        Shortcut(.transport, "Inspector (selected track)", "i", label: "I"),
        Shortcut(.transport, "Play Surfaces (Keyboards / Chord Strips)", "p", label: "P", notBuiltUntil: "Milestone 3"),
        Shortcut(.transport, "Hide All Plug-in Windows", "v", label: "V"),
        Shortcut(.navigation, "Forward 1 bar", ".", label: "."),
        Shortcut(.navigation, "Fast Forward 8 bars", ".", .shift, label: "Shift-."),
        Shortcut(.navigation, "Rewind 1 bar", ",", label: ","),
        Shortcut(.navigation, "Fast Rewind 8 bars", ",", .shift, label: "Shift-,"),
        Shortcut(.editing, "Undo (mixer) · in the editor: undo notes", "z", .command, label: "Cmd-Z"),
        Shortcut(.editing, "Redo", "z", [.command, .shift], label: "Shift-Cmd-Z"),
        Shortcut(.editing, "Cut selected notes (editor)", "x", .command, label: "Cmd-X in editor", editorHandles: true),
        Shortcut(.editing, "Copy selected notes (editor)", "c", .command, label: "Cmd-C", editorHandles: true),
        Shortcut(.editing, "Paste notes (editor)", "v", .command, label: "Cmd-V", editorHandles: true),
        Shortcut(.editing, "Delete selected notes (editor)", .delete, label: "Delete", editorHandles: true),
        Shortcut(.editing, "Save Project", "s", [.command, .shift], label: "Shift-Cmd-S"),
        Shortcut(.editing, "New Project", "n", .command, label: "Cmd-N"),
        Shortcut(.editing, "Open Project", "o", .command, label: "Cmd-O"),
        Shortcut(.editing, "Close Window", "w", .command, label: "Cmd-W"),
        Shortcut(.editing, "Settings", ",", .command, label: "Cmd-,"),
        Shortcut(.editing, "Learn MIDI", "l", .command, label: "Cmd-L", notBuiltUntil: "Milestone 3")
    ]
}

/// Invisible buttons that give the shortcuts to the window. Lives once, in `RootView`.
struct ShortcutLayer: View {
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @Binding var page: WorkspacePage
    @Binding var showSettings: Bool
    @Binding var showInspector: Bool
    @Binding var showOpen: Bool

    var body: some View {
        let typing = session.typingOwnsKeys
        let editorOpen = session.editorOpen
        ZStack {
            ForEach(ShortcutTable.all) { s in
                // Editor-handled keys (Cmd-C/V/X on notes, Delete) belong to the roll while it
                // is open; Cmd-X means MIXER only when the editor is closed.
                let suspended = (typing && s.isPlainLetter) || (s.editorHandles && editorOpen)
                    || (s.name == "Mixer" && editorOpen)
                if !s.editorHandles {
                    Button(s.name) { perform(s) }
                        .keyboardShortcut(suspended ? nil : KeyboardShortcut(s.key, modifiers: s.modifiers))
                }
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private var editorHasFocus: Bool {
        guard session.editorOpen, let id = session.selectedChannelID else { return false }
        return session.project.track(id)?.kind == .midi
    }

    private func perform(_ s: Shortcut) {
        if let when = s.notBuiltUntil {
            session.flash("\(s.name.uppercased()) — NOT BUILT YET (\(when.uppercased()))")
            return
        }
        switch s.name {
        case "Play / Stop": session.togglePlay(isPlaying: clock.transport.playing)
        case "Record (selected MIDI track's roll)": session.toggleRecord()
        case "Go to Beginning": session.returnToStart()
        case "Cycle Mode": session.toggleLoop()
        case "Metronome On / Off": session.toggleMetronome()
        case "Solo (selected track)": if let id = session.selectedChannelID { session.setSolo(id, !(session.project.track(id)?.solo ?? false)) }
        case "Mute (selected track)": if let id = session.selectedChannelID { session.setMute(id, !(session.project.track(id)?.mute ?? false)) }
        case "Mixer": page = .mixer; session.editorOpen = false
        case "Editor (Piano Roll / Audio) open / close": session.editorOpen.toggle()
        case "Save Project": session.save(); session.flash("SAVED")
        case "Browser (Instruments, MIDI FX, Audio FX)": session.browserVisible.toggle()
        case "Inspector (selected track)": showInspector.toggle()
        case "Hide All Plug-in Windows": session.hideAllPluginWindows()
        case "Forward 1 bar": session.nudge(bars: 1)
        case "Fast Forward 8 bars": session.nudge(bars: 8)
        case "Rewind 1 bar": session.nudge(bars: -1)
        case "Fast Rewind 8 bars": session.nudge(bars: -8)
        case "Undo (mixer) · in the editor: undo notes":
            if editorHasFocus { session.rollController(for: session.selectedChannelID ?? UUID())?.undo() } else { session.undo() }
        case "Redo":
            if editorHasFocus { session.rollController(for: session.selectedChannelID ?? UUID())?.redo() } else { session.redo() }
        case "New Project": session.newProject()
        case "Open Project": showOpen = true
        case "Close Window":
            if !session.openPluginWindows.isEmpty { session.hideAllPluginWindows() }
            else if session.editorOpen { session.editorOpen = false }
            else if session.openRackChannelID != nil { session.closeRack() }
            else if session.browserVisible { session.browserVisible = false }
            else { showSettings = false; showInspector = false }
        case "Settings": showSettings.toggle()
        default: break
        }
    }
}

/// The shortcut list shown in Settings.
struct ShortcutListView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Shortcut.Group.allCases, id: \.self) { group in
                EngravedLabel(text: group.rawValue, size: 9, color: Hardware.amber).padding(.top, 6)
                ForEach(ShortcutTable.all.filter { $0.group == group }) { s in
                    HStack {
                        Text(s.keyLabel).font(Hardware.readout(11)).foregroundStyle(Hardware.cream).frame(width: 100, alignment: .leading)
                        Text(s.name).font(.system(size: 11)).foregroundStyle(s.notBuiltUntil == nil ? Hardware.cream : Hardware.dim)
                        Spacer()
                        if let when = s.notBuiltUntil { EngravedLabel(text: when.uppercased(), size: 7, color: Hardware.dim) }
                    }
                }
            }
        }
    }
}
