// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Insta-Master's window
//
// Opens with the Master track's Insta-Master key (Model/Session+InstaMaster.swift). Three looks:
//   - listening: a card over the scrim, the song's render filling its progress line. CANCEL (Esc)
//     stops it and nothing changes.
//   - engineer mode (Model/InstaMasterShow.swift), the moment listening ends: a strip at the top,
//     with no scrim, so the plug-in windows opening below are the picture. Its chain grows a tile
//     for each plug-in as it is decided (a dashed one while the next is being decided), lights the
//     one being worked, and its line says what that plug-in does. The strip holds the touches
//     meanwhile (a hand on a control would fight the show's); SKIP (Esc) sets everything at once.
//   - the verdict: the card again, a line for every plug-in used and every one left out (and why),
//     the master's loudness, true peak and range, and OPEN FINISHER, EXPORT MASTER and DONE.
// Readouts sit in fixed slots so nothing moves as values change. Reduce Motion: no plug-in windows
// open (the strip shows the chain being decided) and looks swap with a fade.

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
                        if run.phase == .done { chainRow(tile: InstaMasterTile.Size.card) }
                        detail
                            .frame(height: run.phase == .done ? 186 : 70, alignment: .top)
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

    /// Still deciding: the chain's last tile is a dashed place for the next plug-in.
    private var deciding: Bool { run.phase == .showing && run.verdict == nil }

    // MARK: Engineer mode's strip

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
            .frame(width: 780)
            .background(RoundedRectangle(cornerRadius: 10).fill(palette.popover))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.highlight))
            .shadow(color: .black.opacity(0.45), radius: 12, y: 5)
            .padding(.top, 10)
        }
        .shieldsGestures(true)
        .accessibilityElement(children: .contain)
    }

    private var showLine: String {
        if run.stages.indices.contains(run.act) {
            let stage = run.stages[run.act]
            return "\(stage.name) · \(stage.note)"
        }
        return deciding ? "Listening for what the song needs next…" : "Setting the chain…"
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
        case .showing: return "Engineer mode…"
        case .done: return "Mastered with \(run.stages.count) plug-ins"
        case .failed(let why): return why.capitalized
        }
    }

    // MARK: The chain

    private func chainRow(tile: InstaMasterTile.Size) -> some View {
        let lit = run.phase == .done ? run.stages.count : min(run.act + 1, run.stages.count)
        return HStack(spacing: 0) {
            ForEach(Array(run.stages.enumerated()), id: \.element.id) { i, stage in
                if i > 0 {
                    Rectangle().fill(i < lit ? Hardware.accent : Hardware.hairline)
                        .frame(height: 2).frame(maxWidth: .infinity)
                }
                InstaMasterTile(name: InstaMasterRunNames.name(stage.typeID, stage.name), role: stage.role,
                                size: tile, lit: i < lit, current: run.phase == .showing && i == run.act)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
            }
            if deciding {
                if !run.stages.isEmpty { Rectangle().fill(Hardware.hairline).frame(height: 2).frame(maxWidth: .infinity) }
                InstaMasterTile(name: "…", role: "NEXT", size: tile, lit: false, current: false, pending: true)
            }
            Spacer(minLength: 0)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86), value: lit)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86), value: run.stages.count)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Mastering chain, \(lit) of \(run.stages.count) plug-ins set")
    }

    // MARK: What it heard and did

    @ViewBuilder private var detail: some View {
        switch run.phase {
        case .failed:
            Text("Nothing on the master was changed.").font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
        case .done, .showing:
            // Every plug-in used, then every one left out and why: the recap of engineer mode.
            VStack(alignment: .leading, spacing: 4) {
                ForEach(run.stages) { stage in recapLine(stage.name, stage.note, used: true) }
                ForEach(run.passed) { stage in recapLine(stage.name, "Not needed · " + stage.note, used: false) }
            }
        case .listening:
            VStack(alignment: .leading, spacing: 10) {
                Text("The whole song is played through, faster than real time. Then engineer mode: each plug-in the song needs opens and is set in front of you.")
                    .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                ProgressView(value: min(max(progress, 0), 1)).progressViewStyle(.linear).tint(Hardware.accent)
            }
        }
    }

    private func recapLine(_ name: String, _ note: String, used: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(name).font(Hardware.label(10)).foregroundStyle(used ? Hardware.textPrimary : Hardware.textDisabled)
                .lineLimit(1).frame(width: 118, alignment: .leading)
            Text(note).font(.system(size: 12)).foregroundStyle(used ? Hardware.textSecondary : Hardware.textDisabled)
                .lineLimit(1).truncationMode(.tail)
        }
        .frame(height: 16)
        .accessibilityElement(children: .combine)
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

/// The short names the chain's tiles show.
enum InstaMasterRunNames {
    static func name(_ typeID: String, _ full: String) -> String {
        switch typeID {
        case InstaMasterChain.tubeEQ: return "TUBE EQ"
        default: return full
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
    /// The place for the plug-in being decided: dashed outline, no fill.
    var pending = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let card = size == .card
        VStack(spacing: card ? 4 : 2) {
            Text(role).font(Hardware.label(card ? 9 : 8)).kerning(1)
                .foregroundStyle(lit ? Hardware.accent : Hardware.textDisabled)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(name).font(.system(size: card ? 11 : 10, weight: .semibold)).foregroundStyle(lit ? Hardware.textPrimary : Hardware.textDisabled)
                .lineLimit(1).minimumScaleFactor(0.75)
            Circle().fill(lit ? Hardware.accent : Hardware.hairline).frame(width: card ? 6 : 5, height: card ? 6 : 5)
        }
        .frame(width: card ? 76 : 70, height: card ? 62 : 46)
        .background(RoundedRectangle(cornerRadius: 8).fill(pending ? Color.clear : lit ? Hardware.wash(0.08) : Hardware.shade(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(current ? Hardware.accent : Hardware.hairline,
                                                                style: StrokeStyle(lineWidth: current ? 1.5 : 1, dash: pending ? [4, 3] : [])))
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
