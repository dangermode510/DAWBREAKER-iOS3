// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The choice after a sound lands on the track headers
//
// A popover at the drop point (Model/HeaderDrop.swift) with three choices, as Tyrone asked:
//   Sample to Keyboard   a new track, Quick Sampler in its instrument slot, mapped from C1
//   Add to BreakBoss     then a pad (BreakBoss's own layout: 808 … CYMBAL over KICK … OPEN HAT),
//                        the pad the sound's name suggests already lit
//   Cancel               nothing happens
// It is the one intentional pop-up of a header drop (listed in docs/STATUS.md); tapping
// outside it is Cancel.

struct SampleDropChoiceView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let choice: SampleDropChoice
    @ObservedObject var session: Session
    @State private var pickingPad = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(choice.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Text(pickingPad ? "Pick a pad · \(session.breakBossTargetText(near: choice.trackID))" : "What should this sound do?")
                    .font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            }
            if pickingPad { padGrid } else { choices }
        }
        .padding(16)
        .frame(width: pickingPad ? 420 : 340)
        .background(Hardware.popover)
    }

    private var choices: some View {
        VStack(spacing: 8) {
            row("Sample to Keyboard", detail: "New track · Quick Sampler, mapped from \(QSPatch.noteName(QSPatch.defaultRootKey))", icon: "pianokeys", accent: true) {
                let payload = choice.payload
                session.sampleDropChoice = nil
                session.sampleToKeyboard(payload)
            }
            row("Add to BreakBoss", detail: session.breakBossTargetText(near: choice.trackID), icon: "square.grid.3x2", accent: false) {
                pickingPad = true
            }
            row("Cancel", detail: nil, icon: "xmark", accent: false) {
                session.sampleDropChoice = nil
            }
        }
    }

    private func row(_ title: String, detail: String?, icon: String, accent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent ? Hardware.accentInk : Hardware.textPrimary)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 7).fill(accent ? Hardware.accent : Hardware.control))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                    if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(Hardware.textSecondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 9).fill(Hardware.panelLight.opacity(0.6)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// BreakBoss's twelve pads as they sit on its face: pads 7–12 over pads 1–6.
    private var padGrid: some View {
        let suggested = session.suggestedPad(for: choice.name, trackID: choice.trackID)
        return VStack(spacing: 8) {
            ForEach([Array(6..<12), Array(0..<6)], id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(row, id: \.self) { pad in
                        Button {
                            let payload = choice.payload, track = choice.trackID
                            session.sampleDropChoice = nil
                            session.addSampleToBreakBoss(payload, pad: pad, near: track)
                        } label: {
                            VStack(spacing: 2) {
                                Text("\(pad + 1)").font(.system(size: 10, weight: .bold, design: .monospaced))
                                Text(Pad(rawValue: pad)?.label ?? "").font(.system(size: 9, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .foregroundStyle(pad == suggested ? Hardware.accentInk : Hardware.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(RoundedRectangle(cornerRadius: 7).fill(pad == suggested ? Hardware.accent : Hardware.control))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Pad \(pad + 1), \(Pad(rawValue: pad)?.label ?? "")")
                    }
                }
            }
            HStack {
                Button { pickingPad = false } label: {
                    Label("Back", systemImage: "chevron.left").font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                        .frame(height: 34).padding(.horizontal, 10).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                Button { session.sampleDropChoice = nil } label: {
                    Text("Cancel").font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                        .frame(height: 34).padding(.horizontal, 14)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Hardware.control))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
