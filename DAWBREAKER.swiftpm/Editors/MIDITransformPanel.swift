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
    @State private var curveEnabled = false
    @State private var curveStart = 100
    @State private var curveEnd = 70
    @State private var curveShape: MIDIVelocityCurve.Shape = .linear
    @State private var foldScale = false
    @State private var foldRange = false
    @State private var rangeLow = 48
    @State private var rangeHigh = 72

    private var preparedTransform: MIDITransform {
        var edit = transform
        edit.velocityCurve = curveEnabled ? MIDIVelocityCurve(start: curveStart, end: curveEnd, shape: curveShape) : nil
        edit.scaleMask = foldScale ? session.project.key.highlightMask : 0
        edit.foldRange = foldRange ? min(rangeLow, rangeHigh)...max(rangeLow, rangeHigh) : nil
        return edit
    }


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
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Stepper("Pitch  \(transform.semitones.formatted(.number.sign(strategy: .always()))) semitones",
                            value: $transform.semitones, in: -48...48)
                    Stepper("Timing  \(transform.timingTicks.formatted(.number.sign(strategy: .always()))) ticks",
                            value: $transform.timingTicks, in: -960...960)
                    Stepper("Duration  \(transform.durationPercent)%",
                            value: $transform.durationPercent, in: 25...400)
                    Stepper("Velocity offset  \(transform.velocityOffset.formatted(.number.sign(strategy: .always())))",
                            value: $transform.velocityOffset, in: -126...126)
                    Divider()
                    Toggle("Velocity curve", isOn: $curveEnabled)
                    if curveEnabled {
                        Stepper("First note  \(curveStart)", value: $curveStart, in: 1...127)
                        Stepper("Last note  \(curveEnd)", value: $curveEnd, in: 1...127)
                        Picker("Curve shape", selection: $curveShape) {
                            ForEach(MIDIVelocityCurve.Shape.allCases, id: \.self) { shape in
                                Text(shape.rawValue).tag(shape)
                            }
                        }
                        .pickerStyle(.menu)
                        Text("Notes at the same beat share a velocity. Offset is applied after the curve.")
                            .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                    }
                    Divider()
                    Toggle("Fold to scale (\(session.project.key.label))", isOn: $foldScale)
                    Toggle("Fold into range", isOn: $foldRange)
                    if foldRange {
                        Stepper("Lowest  \(NoteName.of(rangeLow))", value: $rangeLow, in: 0...127)
                        Stepper("Highest  \(NoteName.of(rangeHigh))", value: $rangeHigh, in: 0...127)
                    }
                    if foldScale || foldRange {
                        Text("Scale fold moves each note to the nearest note in the song's key. Range fold moves notes outside the range by octaves, so they keep their names.")
                            .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                    }
                    Text("960 ticks = one beat. Timing moves note starts; duration scales each note.")
                        .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                }
            }
            .frame(maxHeight: 460)
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Apply") {
                    session.applyMIDITransform(preparedTransform, regionID: regionID, trackID: trackID, selected: selected)
                    dismiss()
                }
                .disabled(preparedTransform.isIdentity || targetCount == 0)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(Hardware.textPrimary)
        .padding(18)
        .frame(minWidth: 280, idealWidth: 360, maxWidth: 400)
        .background(Hardware.popover.ignoresSafeArea())
    }
}
