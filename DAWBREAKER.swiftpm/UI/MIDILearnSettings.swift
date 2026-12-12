// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Settings › MIDI › Controller Assignments (Learn MIDI, ⌘L)
//
// Learn on / off, and every assignment: which hardware control, what it drives, how it moves
// it (Absolute, Relative, Toggle), the part of the travel it covers, and a delete key.

struct MIDIAssignmentsPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    var body: some View {
        let _ = session.settingsVersion
        let list = session.allMIDIAssignments
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(footer: "⌘L (or this switch) turns Learn on: touch a control on screen (a fader, pan, send, a plug-in knob, Mute / Solo / Record, a transport key), then move a knob, fader or button on your MIDI controller, or press a pad or key. Learn stays on so you can assign more; ⌘L ends it. An assigned control drives only its target and never plays the instrument.") {
                SettingsRow(title: "Learn MIDI", subtitle: session.midiLearnOn ? session.learnStatus : nil) {
                    SettingsSwitch(isOn: Binding(get: { session.midiLearnOn }, set: { on in if on != session.midiLearnOn { session.toggleMIDILearn() } }))
                }
                SettingsRow(title: "Clear All Assignments", last: true) {
                    HardwareKey(title: "CLEAR ALL", height: 28) { session.clearMIDIAssignments() }
                        .disabled(list.isEmpty)
                }
            }
            SettingsSection(header: "Controller Assignments",
                            footer: "Absolute: the control's position is the target's. Relative: for endless encoders (1–63 turn up, 65–127 turn down). Toggle: each press flips the target or steps to its next choice. Hot Cue pads are momentary. From / To set the part of the travel the control covers; From above To turns it around. Track and plug-in assignments are saved with the project; transport ones work in every project.") {
                TableHeader(columns: [("Control", 150), ("Drives", nil), ("Mode", 230), ("From – To", 150), ("", 44)])
                if list.isEmpty {
                    SettingsRow(title: "No assignments yet", last: true) { EmptyView() }
                }
                ForEach(Array(list.enumerated()), id: \.element.id) { i, a in
                    row(a, last: i == list.count - 1)
                }
            }
        }
    }

    private func row(_ a: MIDIAssignment, last: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(a.key.label).font(Hardware.readout(12)).foregroundStyle(Hardware.textPrimary)
                    .frame(width: 150, alignment: .leading)
                Text(session.learnLabel(a.target)).font(.system(size: 13)).foregroundStyle(Hardware.textPrimary)
                    .lineLimit(2).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading)
                if case .hotCue = a.target {
                    Text("Momentary").font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                        .frame(width: 230, alignment: .leading)
                    Text("—").font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                        .frame(width: 150, alignment: .leading)
                } else {
                    SettingsChoice(options: LearnValueMode.allCases, selected: a.mode, label: \.rawValue) { m in
                        session.setMIDIAssignment(a.id) { $0.mode = m }
                    }
                    .frame(width: 230)
                    HStack(spacing: 4) {
                        SettingsNumber(value: Int((a.minimum * 100).rounded()), range: 0...100, width: 44) { v in
                            session.setMIDIAssignment(a.id) { $0.minimum = Double(v) / 100 }
                        }
                        Text("–").foregroundStyle(Hardware.textSecondary)
                        SettingsNumber(value: Int((a.maximum * 100).rounded()), range: 0...100, width: 44) { v in
                            session.setMIDIAssignment(a.id) { $0.maximum = Double(v) / 100 }
                        }
                        Text("%").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                    }
                    .frame(width: 150)
                }
                HardwareKey(title: "✕", width: 36, height: 28) { session.removeMIDIAssignment(a.id) }
                    .frame(width: 44)
            }
            .padding(.horizontal, 14).frame(minHeight: 46)
            if !last { Rectangle().fill(Hardware.hairline.opacity(0.6)).frame(height: 1).padding(.leading, 14) }
        }
    }
}
