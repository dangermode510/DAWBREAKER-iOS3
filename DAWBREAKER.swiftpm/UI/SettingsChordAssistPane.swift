// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Settings › App Settings › Chord Assist
//
// The piano roll's Next Chord bubble (Editors/ChordAssistBubble.swift). Kept on this iPad
// (AppSettings.chordAssist); nothing about it lives in the piano roll's toolbar.

struct AppChordAssistPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject private var app = AppSettings.shared

    private var o: ChordAssistOptions { app.chordAssist }

    /// One setting changed (each write is saved and the bubble re-reads its suggestions).
    private func update(_ change: (inout ChordAssistOptions) -> Void) {
        var v = app.chordAssist
        change(&v)
        if v != app.chordAssist { app.chordAssist = v }
    }

    private func binding(_ kp: WritableKeyPath<ChordAssistOptions, Bool>) -> Binding<Bool> {
        Binding(get: { app.chordAssist[keyPath: kp] }, set: { new in update { $0[keyPath: kp] = new } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(header: "Chord Assist",
                            footer: "Automatic: while you build a chord progression in the piano roll, a small sparkle appears at the end of the last chord. Tap it for four ideas for the next chord. It stays away while you draw melodies or edit single notes. Manual: no sparkle; touch and hold empty grid with the Pointer to open the suggestions at that spot.") {
                SettingsRow(title: "Chord Assist") { SettingsSwitch(isOn: binding(\.enabled)) }
                SettingsRow(title: "Suggestions", last: true) {
                    SettingsChoice(options: [true, false], selected: o.automatic, label: { $0 ? "Automatic" : "Manual" }) { v in
                        update { $0.automatic = v }
                    }
                }
            }
            SettingsSection(header: "Harmony",
                            footer: "Style shifts which chords rank first (it never fixes a progression). Simple keeps to triads and seventh chords; Advanced adds ninths, elevenths, thirteenths, altered dominants, substitutions and chromatic approach chords. Borrowed Chords adds chords from the parallel key and chromatic chords; with Scale Lock on and this off, every suggestion stays in the key.") {
                SettingsRow(title: "Harmonic Style") {
                    SettingsChoice(options: HarmonyStyle.allCases, selected: o.style, label: \.rawValue) { v in update { $0.style = v } }
                }
                SettingsRow(title: "Complexity") {
                    SettingsChoice(options: [false, true], selected: o.advanced, label: { $0 ? "Advanced" : "Simple" }) { v in
                        update { $0.advanced = v }
                    }
                }
                SettingsRow(title: "Include Borrowed Chords", last: true) { SettingsSwitch(isOn: binding(\.includeBorrowed)) }
            }
            SettingsSection(header: "Voicing and Preview",
                            footer: "Auto Voice Leading places each chord as close as it can to the one before (inversions included); off, chords go in root position. ↻ in the bubble cycles the voicings either way. Audition: touch and hold a suggestion to hear it through the track's instrument before you put it in.") {
                SettingsRow(title: "Auto Voice Leading") { SettingsSwitch(isOn: binding(\.autoVoiceLeading)) }
                SettingsRow(title: "Audition Suggestions", last: true) { SettingsSwitch(isOn: binding(\.audition)) }
            }
        }
    }
}
