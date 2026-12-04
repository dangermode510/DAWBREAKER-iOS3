// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// Batch MIDI edit from the piano roll's note menu. The chosen note IDs are captured when the
/// panel opens; a single Apply goes through Session.edit and is one undo/redo step.
struct MIDITransformPanel: View {
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    let regionID: UUID
    let trackID: UUID
    let selected: Set<UUID>
    @State private var transform = MIDITransform()

    private var targetCount: Int {
        let notes = session.rollRegion(regionID, trackID: trackID)?.notes ?? []
        return selected.isEmpty ? notes.count : notes.reduce(0) { $0 + (selected.contains($1.id) ? 1 : 0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("MIDI TRANSFORM")
                .font(Hardware.label(11)).kerning(1.5).foregroundStyle(Hardware.textPrimary)
            Text(selected.isEmpty ? "All \(targetCount) \(targetCount == 1 ? "note" : "notes") in the editing region"
                                  : "\(targetCount) selected \(targetCount == 1 ? "note" : "notes")")
                .font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
            Stepper("Pitch  \(transform.semitones.formatted(.number.sign(strategy: .always()))) semitones",
                    value: $transform.semitones, in: -48...48)
            Stepper("Timing  \(transform.timingTicks.formatted(.number.sign(strategy: .always()))) ticks",
                    value: $transform.timingTicks, in: -960...960)
            Stepper("Duration  \(transform.durationPercent)%",
                    value: $transform.durationPercent, in: 25...400)
            Stepper("Velocity  \(transform.velocityOffset.formatted(.number.sign(strategy: .always())))",
                    value: $transform.velocityOffset, in: -126...126)
            Text("960 ticks = one beat. Timing moves note starts; duration scales each note.")
                .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Apply") {
                    session.applyMIDITransform(transform, regionID: regionID, trackID: trackID, selected: selected)
                    dismiss()
                }
                .disabled(transform.isIdentity || targetCount == 0)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(Hardware.textPrimary)
        .padding(18)
        .frame(minWidth: 280, idealWidth: 360, maxWidth: 400)
        .background(Hardware.popover.ignoresSafeArea())
    }
}
