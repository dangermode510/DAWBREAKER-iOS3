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

    init(_ group: Group, _ name: String, _ key: KeyEquivalent, _ modifiers: EventModifiers = [], label: String, notBuiltUntil: String? = nil) {
        self.group = group
        self.name = name
        self.key = key
        self.modifiers = modifiers
        self.keyLabel = label
        self.notBuiltUntil = notBuiltUntil
    }
}

enum ShortcutTable {
    static let all: [Shortcut] = [
        Shortcut(.transport, "Play / Stop", .space, label: "Space"),
        Shortcut(.transport, "Record", "r", label: "R", notBuiltUntil: "Milestone 4"),
        Shortcut(.transport, "Flashback Capture Recording", "r", .shift, label: "Shift-R", notBuiltUntil: "Milestone 4"),
        Shortcut(.transport, "Go to Beginning", .return, label: "Return"),
        Shortcut(.transport, "Cycle Mode", "c", label: "C"),
        Shortcut(.transport, "Metronome Click", "k", label: "K", notBuiltUntil: "Milestone 3"),
        Shortcut(.transport, "Count In", "k", .shift, label: "Shift-K", notBuiltUntil: "Milestone 4"),
        Shortcut(.transport, "Solo (selected track)", "s", label: "S"),
        Shortcut(.transport, "Mute (selected track)", "m", label: "M"),
        Shortcut(.transport, "Mixer", "x", label: "X"),
        Shortcut(.transport, "Editor (Piano Roll / Step / Region)", "e", label: "E", notBuiltUntil: "Milestone 3"),
        Shortcut(.transport, "Browser (Instruments, MIDI FX, Audio FX)", "y", label: "Y"),
        Shortcut(.transport, "Inspector (selected track)", "i", label: "I"),
        Shortcut(.transport, "Play Surfaces (Keyboards / Chord Strips)", "p", label: "P", notBuiltUntil: "Milestone 3"),
        Shortcut(.transport, "Hide All Plug-in Windows", "v", label: "V"),
        Shortcut(.navigation, "Forward 1 bar", ".", label: "."),
        Shortcut(.navigation, "Fast Forward 8 bars", ".", .shift, label: "Shift-."),
        Shortcut(.navigation, "Rewind 1 bar", ",", label: ","),
        Shortcut(.navigation, "Fast Rewind 8 bars", ",", .shift, label: "Shift-,"),
        Shortcut(.editing, "Undo", "z", .command, label: "Cmd-Z"),
        Shortcut(.editing, "Redo", "z", [.command, .shift], label: "Shift-Cmd-Z"),
        Shortcut(.editing, "Cut", "x", .command, label: "Cmd-X", notBuiltUntil: "Milestone 4"),
        Shortcut(.editing, "Copy", "c", .command, label: "Cmd-C", notBuiltUntil: "Milestone 4"),
        Shortcut(.editing, "Paste", "v", .command, label: "Cmd-V", notBuiltUntil: "Milestone 4"),
        Shortcut(.editing, "Delete", .delete, label: "Delete", notBuiltUntil: "Milestone 4"),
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
        ZStack {
            ForEach(ShortcutTable.all) { s in
                Button(s.name) { perform(s) }
                    .keyboardShortcut(s.key, modifiers: s.modifiers)
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func perform(_ s: Shortcut) {
        if let when = s.notBuiltUntil {
            session.flash("\(s.name.uppercased()) — NOT BUILT YET (\(when.uppercased()))")
            return
        }
        switch s.name {
        case "Play / Stop": session.togglePlay(isPlaying: clock.transport.playing)
        case "Go to Beginning": session.returnToStart()
        case "Cycle Mode": session.toggleLoop()
        case "Solo (selected track)": if let id = session.selectedChannelID { session.setSolo(id, !(session.project.track(id)?.solo ?? false)) }
        case "Mute (selected track)": if let id = session.selectedChannelID { session.setMute(id, !(session.project.track(id)?.mute ?? false)) }
        case "Mixer": page = .mixer
        case "Browser (Instruments, MIDI FX, Audio FX)": session.browserVisible.toggle()
        case "Inspector (selected track)": showInspector.toggle()
        case "Hide All Plug-in Windows": session.hideAllPluginWindows()
        case "Forward 1 bar": session.nudge(bars: 1)
        case "Fast Forward 8 bars": session.nudge(bars: 8)
        case "Rewind 1 bar": session.nudge(bars: -1)
        case "Fast Rewind 8 bars": session.nudge(bars: -8)
        case "Undo": session.undo()
        case "Redo": session.redo()
        case "New Project": session.newProject()
        case "Open Project": showOpen = true
        case "Close Window":
            if !session.openPluginWindows.isEmpty { session.hideAllPluginWindows() }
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
