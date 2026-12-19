// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Insta-Master's window: the chain being built, sped up
//
// Opens with the Master track's Insta-Master key (Model/Session+InstaMaster.swift) over the
// shared scrim. While the song renders, the chain's seven plug-ins wait unlit under a progress
// line. Each stage, as it is decided, plays for `InstaMasterPace.hold`: its plug-in lights in the
// chain (the lead), its controls sweep from where they were to where they are set (support, a
// short uneven stagger) and its line says what was heard and done. Stages decided faster than
// that queue up and play in order. Then the LUFS METER verdict: loudness, true peak and range of
// the master as delivered, and the keys OPEN FINISHER, EXPORT MASTER and DONE. Cancel (or Esc)
// stops it while it works and nothing changes. Reduce Motion: no sweeps, each stage simply shows.
// Readouts sit in fixed slots so nothing moves as values change.

enum InstaMasterPace {
    /// How long each stage holds before the next plays.
    static let hold: Double = 0.75
    static let reducedHold: Double = 0.4
    /// The controls' sweep, and when each row starts (shrinking gaps: one wave, not a queue).
    static let sweep: Double = 0.45
    static let rowDelays: [Double] = [0, 0.04, 0.07, 0.095, 0.115, 0.13]
}

struct InstaMasterWindow: View {
    @PaletteWatch() private var palette: ColorPalette
    @ObservedObject var run: InstaMasterRun
    /// The render's progress (0…1) while it listens.
    let progress: Double
    let cancel: () -> Void
    let openFinisher: () -> Void
    let export: () -> Void
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How many stages have played on the window, and when the last one started.
    @State private var shown = 0
    @State private var lastStep = Date.distantPast

    private var playing: InstaMasterChain.Stage? { shown > 0 && shown <= run.stages.count ? run.stages[shown - 1] : nil }
    private var finished: Bool { run.phase == .done && shown >= run.stages.count }

    var body: some View {
        PaletteModalCard {
            VStack(alignment: .leading, spacing: 16) {
                header
                chainRow
                detail
                    .frame(height: 176, alignment: .top)
                footer
                    .frame(height: 64)
            }
            .frame(width: 760)
        }
        .transition(.modalCard)
        .task(id: run.stages.count) { await play() }
    }

    /// Plays every decided stage not yet shown, one `hold` apart (a stage arriving early waits
    /// out the one playing; the task restarts as each arrives, so the wait is from `lastStep`).
    private func play() async {
        let hold = reduceMotion ? InstaMasterPace.reducedHold : InstaMasterPace.hold
        while shown < run.stages.count, !Task.isCancelled {
            let wait = hold - Date().timeIntervalSince(lastStep)
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
            guard !Task.isCancelled, shown < run.stages.count else { return }
            lastStep = Date()
            if reduceMotion { shown += 1 } else { withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { shown += 1 } }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "wand.and.stars").font(.system(size: 15, weight: .medium)).foregroundStyle(Hardware.accent)
            Text("INSTA-MASTER").font(Hardware.label(13)).kerning(1.5).foregroundStyle(Hardware.textPrimary)
            Text(phaseLine).font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.8)
                .contentTransition(.opacity)
            Spacer(minLength: 0)
            if let heard = run.heardLUFS {
                Text(String(format: "MIX IN %.1f LUFS", heard)).font(Hardware.label(11)).foregroundStyle(Hardware.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var phaseLine: String {
        switch run.phase {
        case .listening: return "Listening to the song… \(Int((min(max(progress, 0), 1) * 100).rounded())) %"
        case .working: return playing.map { "Setting \($0.name)…" } ?? "Building the chain…"
        case .done: return finished ? "Mastered" : (playing.map { "Setting \($0.name)…" } ?? "Building the chain…")
        case .failed(let why): return why.capitalized
        }
    }

    // MARK: The chain

    private var chainRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(InstaMasterChain.order.enumerated()), id: \.offset) { i, typeID in
                if i > 0 {
                    Rectangle().fill(i < shown ? Hardware.accent : Hardware.hairline)
                        .frame(height: 2).frame(maxWidth: .infinity)
                }
                InstaMasterTile(name: InstaMasterRunNames.name(typeID), role: InstaMasterRunNames.role(typeID),
                          lit: i < shown, current: i == shown - 1 && !finished)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Mastering chain, \(shown) of \(InstaMasterChain.order.count) set")
    }

    // MARK: The stage playing

    @ViewBuilder private var detail: some View {
        if let stage = playing {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(stage.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                    Text(stage.role).font(Hardware.label(10)).kerning(1).foregroundStyle(Hardware.accent)
                }
                Text(stage.note).font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 7) {
                    ForEach(Array(stage.moves.prefix(InstaMasterPace.rowDelays.count).enumerated()), id: \.offset) { k, move in
                        InstaMasterMoveRow(move: move, delay: InstaMasterPace.rowDelays[k], animate: !reduceMotion)
                    }
                }
            }
            .id(stage.id)
            .transition(.opacity)
            .accessibilityElement(children: .combine)
        } else if case .failed = run.phase {
            Text("Nothing on the master was changed.").font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("The whole song is played through, faster than real time, then each plug-in is set from what it hears.")
                    .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                ProgressView(value: min(max(progress, 0), 1)).progressViewStyle(.linear).tint(Hardware.accent)
            }
        }
    }

    // MARK: Verdict and keys

    private var footer: some View {
        HStack(alignment: .center, spacing: 14) {
            if finished, let v = run.verdict {
                HStack(spacing: 18) {
                    InstaMasterReadout(label: "LOUDNESS", value: String(format: "%.1f LUFS", v.lufs), ok: v.loudnessOK)
                    InstaMasterReadout(label: "TRUE PEAK", value: String(format: "%.1f dBTP", v.truePeak), ok: v.peakOK)
                    InstaMasterReadout(label: "RANGE", value: String(format: "%.1f LU", v.range), ok: true)
                    Text(v.ready ? "READY FOR STREAMING" : "CHECK THE MASTER").font(Hardware.label(11)).kerning(1)
                        .foregroundStyle(v.ready ? Hardware.accent : Hardware.amberInk)
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6)))
                Spacer(minLength: 0)
                InstaMasterKey(title: "OPEN FINISHER", action: openFinisher)
                InstaMasterKey(title: "EXPORT MASTER", primary: true, action: export)
                InstaMasterKey(title: "DONE", action: close).keyboardShortcut(.defaultAction)
            } else if case .failed = run.phase {
                Spacer(minLength: 0)
                InstaMasterKey(title: "CLOSE", action: close).keyboardShortcut(.cancelAction)
            } else {
                Spacer(minLength: 0)
                InstaMasterKey(title: "CANCEL", action: cancel).keyboardShortcut(.cancelAction)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: finished)
    }
}

/// The names the chain row shows before a stage is decided.
enum InstaMasterRunNames {
    static func name(_ typeID: String) -> String {
        switch typeID {
        case InstaMasterChain.consoleE: return "CONSOLE E"
        case InstaMasterChain.defuse: return "DEFUSE"
        case InstaMasterChain.busComp: return "BUS COMP"
        case InstaMasterChain.tubeEQ: return "TUBE EQ"
        case InstaMasterChain.scorch: return "SCORCH"
        case InstaMasterChain.finisher: return "FINISHER"
        default: return "LUFS METER"
        }
    }
    static func role(_ typeID: String) -> String {
        switch typeID {
        case InstaMasterChain.consoleE: return "STRIP"
        case InstaMasterChain.defuse: return "RINGS"
        case InstaMasterChain.busComp: return "GLUE"
        case InstaMasterChain.tubeEQ: return "TONE"
        case InstaMasterChain.scorch: return "WARMTH"
        case InstaMasterChain.finisher: return "MASTER"
        default: return "CHECK"
        }
    }
}

/// One plug-in of the chain: unlit, lit, or the one being set (lifted with an accent ring).
private struct InstaMasterTile: View {
    @PaletteWatch() private var palette: ColorPalette
    let name: String
    let role: String
    let lit: Bool
    let current: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 4) {
            Text(role).font(Hardware.label(9)).kerning(1)
                .foregroundStyle(lit ? Hardware.accent : Hardware.textDisabled)
            Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(lit ? Hardware.textPrimary : Hardware.textDisabled)
                .lineLimit(1).minimumScaleFactor(0.75)
            Circle().fill(lit ? Hardware.accent : Hardware.hairline).frame(width: 6, height: 6)
        }
        .frame(width: 84, height: 62)
        .background(RoundedRectangle(cornerRadius: 8).fill(lit ? Hardware.wash(0.08) : Hardware.shade(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(current ? Hardware.accent : Hardware.hairline, lineWidth: current ? 1.5 : 1))
        .scaleEffect(current && !reduceMotion ? 1.06 : 1)
        .shadow(color: current ? Hardware.accent.opacity(0.35) : .clear, radius: 8)
    }
}

/// One control sweeping from where it was to where it is set.
private struct InstaMasterMoveRow: View {
    @PaletteWatch() private var palette: ColorPalette
    let move: InstaMasterChain.Move
    let delay: Double
    let animate: Bool
    @State private var t: Double = 0

    var body: some View {
        HStack(spacing: 12) {
            Text(move.label).font(Hardware.label(10)).foregroundStyle(Hardware.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 150, alignment: .leading)
            GeometryReader { g in
                let from = min(max(move.from, 0), 1), to = min(max(move.to, 0), 1)
                let now = from + (to - from) * t
                ZStack(alignment: .leading) {
                    Capsule().fill(Hardware.rail)
                    // The fill runs from where the control was to where it is going.
                    Capsule().fill(Hardware.accent)
                        .frame(width: max(4, g.size.width * abs(now - from)))
                        .offset(x: g.size.width * min(from, now))
                    Circle().fill(Hardware.ink).frame(width: 10, height: 10)
                        .offset(x: g.size.width * now - 5)
                }
            }
            .frame(height: 10)
            Text(move.text).font(Hardware.readout(12)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 110, alignment: .trailing)
                .opacity(animate ? min(1, t * 2) : 1)
        }
        .frame(height: 18)
        .onAppear {
            guard animate else { t = 1; return }
            withAnimation(.easeOut(duration: InstaMasterPace.sweep).delay(delay)) { t = 1 }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(move.label) \(move.text)")
    }
}

private struct InstaMasterReadout: View {
    let label: String
    let value: String
    let ok: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Hardware.label(9)).kerning(1).foregroundStyle(Hardware.textSecondary)
            Text(value).font(Hardware.readout(14)).foregroundStyle(ok ? Hardware.textPrimary : Hardware.amberInk)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct InstaMasterKey: View {
    let title: String
    var primary = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(Hardware.label(11)).kerning(1)
                .foregroundStyle(primary ? Hardware.accentInk : Hardware.textPrimary)
                .padding(.horizontal, 14).frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 8).fill(primary ? Hardware.accent : Hardware.control))
                .contentShape(Rectangle())
        }
        .shellKeyPress()
    }
}
