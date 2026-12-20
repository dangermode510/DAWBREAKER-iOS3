// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Insta-Master's window
//
// Opens with the Master track's Insta-Master key (Model/Session+InstaMaster.swift). Three looks:
//   - listening and choosing: a card over the scrim. The chain's seven plug-ins wait unlit; the
//     song's render fills the progress line; as each stage is decided its tile marks and its line
//     says what was heard and done. CANCEL (Esc) stops it and nothing changes.
//   - the show (Model/InstaMasterShow.swift): the card gives way to a strip at the top, with no
//     scrim, so the plug-in windows opening below are the picture: the strip's chain lights the
//     plug-in being worked and its line says what it is doing. The strip holds the touches meanwhile
//     (a hand on a control would fight the show's); SKIP (Esc) sets everything at once.
//   - the verdict: the card again, every stage's line, the master's loudness, true peak and range,
//     and OPEN FINISHER, EXPORT MASTER and DONE.
// Readouts sit in fixed slots so nothing moves as values change. Reduce Motion: no show (the
// verdict follows the choosing) and looks swap with a fade.

struct InstaMasterWindow: View {
    @PaletteWatch() private var palette: ColorPalette
    @ObservedObject var run: InstaMasterRun
    /// The render's progress (0…1) while it listens.
    let progress: Double
    let cancel: () -> Void
    let skip: () -> Void
    let openFinisher: () -> Void
    let export: () -> Void
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if run.phase == .showing {
                showStrip
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            } else {
                PaletteModalCard {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        chainRow(tile: InstaMasterTile.Size.card)
                        detail
                            .frame(height: 176, alignment: .top)
                        footer
                            .frame(height: 64)
                    }
                    .frame(width: 760)
                }
                .transition(.modalCard)
            }
        }
        .animation(Motion.animation(.modal), value: run.phase == .showing)
    }

    /// How many tiles are lit, and which one is current.
    private var lit: Int {
        switch run.phase {
        case .listening: return 0
        case .working: return run.stages.count
        case .showing: return run.act + 1
        case .done, .failed: return run.stages.count
        }
    }
    private var currentTile: Int? {
        switch run.phase {
        case .working: return run.stages.isEmpty ? nil : run.stages.count - 1
        case .showing: return run.act
        default: return nil
        }
    }

    // MARK: The show's strip

    private var showStrip: some View {
        ZStack(alignment: .top) {
            // The touches go nowhere while the plug-ins are worked; the windows show through.
            Color.clear.contentShape(Rectangle()).onTapGesture {}.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "wand.and.stars").font(.system(size: 14, weight: .medium)).foregroundStyle(Hardware.accent)
                    Text("INSTA-MASTER").font(Hardware.label(12)).kerning(1.5).foregroundStyle(Hardware.textPrimary)
                    Text(showLine).font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                        .lineLimit(1).truncationMode(.tail)
                        .contentTransition(.opacity)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    InstaMasterKey(title: "SKIP", action: skip).keyboardShortcut(.cancelAction)
                }
                chainRow(tile: InstaMasterTile.Size.strip)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .frame(width: 720)
            .background(RoundedRectangle(cornerRadius: 10).fill(palette.popover))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.highlight))
            .shadow(color: .black.opacity(0.45), radius: 12, y: 5)
            .padding(.top, 10)
        }
        .shieldsGestures(true)
        .accessibilityElement(children: .contain)
    }

    private var showLine: String {
        guard run.stages.indices.contains(run.act) else { return "Setting the chain…" }
        let stage = run.stages[run.act]
        return "\(stage.name) · \(stage.note)"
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
        case .working: return run.stages.last.map { "Choosing \($0.name)…" } ?? "Choosing the chain…"
        case .showing: return "Setting the plug-ins…"
        case .done: return "Mastered"
        case .failed(let why): return why.capitalized
        }
    }

    // MARK: The chain

    private func chainRow(tile: InstaMasterTile.Size) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(InstaMasterChain.order.enumerated()), id: \.offset) { i, typeID in
                if i > 0 {
                    Rectangle().fill(i < lit ? Hardware.accent : Hardware.hairline)
                        .frame(height: 2).frame(maxWidth: .infinity)
                }
                InstaMasterTile(name: InstaMasterRunNames.name(typeID), role: InstaMasterRunNames.role(typeID),
                                size: tile, lit: i < lit, current: i == currentTile)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86), value: lit)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Mastering chain, \(lit) of \(InstaMasterChain.order.count) set")
    }

    // MARK: What it heard and did

    @ViewBuilder private var detail: some View {
        switch run.phase {
        case .failed:
            Text("Nothing on the master was changed.").font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
        case .done, .showing:
            // Every stage, one line each: the recap of the show.
            VStack(alignment: .leading, spacing: 6) {
                ForEach(run.stages) { stage in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(stage.name).font(Hardware.label(10)).foregroundStyle(Hardware.textPrimary)
                            .lineLimit(1).frame(width: 118, alignment: .leading)
                        Text(stage.note).font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                            .lineLimit(1).truncationMode(.tail)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        case .listening, .working:
            VStack(alignment: .leading, spacing: 10) {
                if let stage = run.stages.last, run.phase == .working {
                    Text(stage.note).font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .id(stage.id)
                        .transition(.opacity)
                } else {
                    Text("The whole song is played through, faster than real time, and each plug-in is set from what it hears. Then each one opens and you watch it being set.")
                        .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                }
                ProgressView(value: min(max(progress, 0), 1)).progressViewStyle(.linear).tint(Hardware.accent)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: run.stages.count)
        }
    }

    // MARK: Verdict and keys

    private var footer: some View {
        HStack(alignment: .center, spacing: 14) {
            if run.phase == .done, let v = run.verdict {
                HStack(spacing: 18) {
                    InstaMasterReadout(label: "LOUDNESS", value: String(format: "%.1f LUFS", v.lufs), ok: v.loudnessOK)
                    InstaMasterReadout(label: "TRUE PEAK", value: String(format: "%.1f dBTP", v.truePeak), ok: v.peakOK)
                    InstaMasterReadout(label: "RANGE", value: String(format: "%.1f LU", v.range), ok: true)
                    Text(v.ready ? "READY FOR STREAMING" : "CHECK THE MASTER").font(Hardware.label(11)).kerning(1)
                        .foregroundStyle(v.ready ? Hardware.accent : Hardware.amberInk)
                }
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
struct InstaMasterTile: View {
    /// The card's tiles, and the show strip's smaller ones.
    enum Size { case card, strip }
    @PaletteWatch() private var palette: ColorPalette
    let name: String
    let role: String
    let size: Size
    let lit: Bool
    let current: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let card = size == .card
        VStack(spacing: card ? 4 : 2) {
            Text(role).font(Hardware.label(card ? 9 : 8)).kerning(1)
                .foregroundStyle(lit ? Hardware.accent : Hardware.textDisabled)
            Text(name).font(.system(size: card ? 11 : 10, weight: .semibold)).foregroundStyle(lit ? Hardware.textPrimary : Hardware.textDisabled)
                .lineLimit(1).minimumScaleFactor(0.75)
            Circle().fill(lit ? Hardware.accent : Hardware.hairline).frame(width: card ? 6 : 5, height: card ? 6 : 5)
        }
        .frame(width: card ? 84 : 76, height: card ? 62 : 46)
        .background(RoundedRectangle(cornerRadius: 8).fill(lit ? Hardware.wash(0.08) : Hardware.shade(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(current ? Hardware.accent : Hardware.hairline, lineWidth: current ? 1.5 : 1))
        .scaleEffect(current && !reduceMotion ? 1.06 : 1)
        .shadow(color: current ? Hardware.accent.opacity(0.35) : .clear, radius: 8)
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
