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
                PaletteModalCard(frosted: true, preferredWidth: 808) { bounds in
                    let compact = bounds.contentWidth < 760
                    VStack(alignment: .leading, spacing: bounds.short ? 6 : 16) {
                        if !bounds.short && !failed { header.layoutPriority(1) }
                        ModalScrollBody {
                            VStack(alignment: .leading, spacing: 12) {
                                if bounds.short || failed { header }
                                if run.phase == .done {
                                    chainRowFitting(tile: .card)
                                }
                                detail
                                if compact || bounds.short { verdictReadouts }
                            }
                        }

                        // Action keys never enter the vertically scrolling recap.
                        // On narrow windows keep the readouts above, in the recap.
                        HStack(alignment: .center, spacing: 14) {
                            if !compact && !bounds.short { verdictReadouts }
                            Spacer(minLength: 0)
                            footerKeys
                        }
                        .frame(minHeight: bounds.short ? 38 : 48)
                        .layoutPriority(1)
                    }
                }
                .transition(.modalCard)
            }
        }
        .motion(.modal, value: run.phase == .showing)
    }

    private var failed: Bool {
        if case .failed = run.phase { return true }
        return false
    }

    /// Still deciding: the chain's last tile is a dashed place for the next plug-in.
    private var deciding: Bool { run.phase == .showing && run.verdict == nil }

    // MARK: Engineer mode's strip

    private var showStrip: some View {
        GeometryReader { geometry in
            let bounds = ModalCardBounds(available: geometry.modalSafeRect, preferredWidth: 780)
            ZStack(alignment: .top) {
                // The touches go nowhere while the plug-ins are worked; the windows show through.
                Color.clear.contentShape(Rectangle()).onTapGesture {}.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "wand.and.stars").font(.system(size: 14, weight: .medium)).foregroundStyle(Hardware.accent)
                        Text("INSTA-MASTER").font(Hardware.label(12)).kerning(1.5).foregroundStyle(Hardware.textPrimary).spatialInkPlate(palette)
                        Text(showLine).font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                            .lineLimit(1).truncationMode(.tail)
                            .contentTransition(.opacity)
                            .spatialInkPlate(palette)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        InstaMasterKey(title: "SKIP", action: skip).keyboardShortcut(.cancelAction)
                    }
                    .layoutPriority(1)
                    if bounds.contentHeight >= 110 { chainRowFitting(tile: .strip) }
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .frame(width: bounds.cardWidth)
                .frame(maxHeight: bounds.cardHeight)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 10)
                    if palette.spatial {
                        SmokedGlassSurface(shape: shape, palette: palette, cover: SpatialLook.contextMenuOpacity(palette))
                    } else { shape.fill(palette.popover.opacity(SpatialLook.contextMenuOpacity(palette))) }
                }
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.highlight))
                .padding(.top, min(10, bounds.available.height * 0.04))
                .frame(height: bounds.available.height, alignment: .top)
                .position(bounds.center)
            }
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
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
            Spacer(minLength: 0)
            if let heard = run.heardLUFS {
                Text(String(format: "MIX IN %.1f LUFS", heard)).font(Hardware.label(11)).foregroundStyle(Hardware.textSecondary)
            }
        }
        .spatialInkPlate(palette)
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

    private func chainRowFitting(tile: InstaMasterTile.Size) -> some View {
        let count = run.stages.count + (deciding ? 1 : 0)
        let minimum = CGFloat(count) * (tile == .card ? 76 : 70) + CGFloat(max(0, count - 1)) * 8
        return ViewThatFits(in: .horizontal) {
            chainRow(tile: tile).frame(minWidth: minimum)
            ScrollView(.horizontal) { chainRow(tile: tile).frame(minWidth: minimum) }
        }
        .frame(height: tile == .card ? 74 : 56)
    }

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
            Text("Nothing on the master was changed.").font(.system(size: 13)).foregroundStyle(Hardware.textSecondary).spatialInkPlate(palette)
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
                    .fixedSize(horizontal: false, vertical: true)
                    .spatialInkPlate(palette)
                ProgressView(value: min(max(progress, 0), 1)).progressViewStyle(.linear).tint(Hardware.accent)
            }
        }
    }

    private func recapLine(_ name: String, _ note: String, used: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(name).font(Hardware.label(10)).foregroundStyle(used ? Hardware.textPrimary : Hardware.textDisabled)
                .lineLimit(1).frame(width: 118, alignment: .leading)
            Text(note).font(.system(size: 12)).foregroundStyle(used ? Hardware.textSecondary : Hardware.textDisabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 16)
        .spatialInkPlate(palette)
        .accessibilityElement(children: .combine)
    }

    // MARK: Verdict and keys

    @ViewBuilder private var verdictReadouts: some View {
        if run.phase == .done {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) { readouts }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 6) { readouts }
            }
        }
    }

    @ViewBuilder private var readouts: some View {
        if let v = run.verdict {
            InstaMasterReadout(label: "LOUDNESS", value: String(format: "%.1f LUFS", v.lufs), ok: v.loudnessOK)
            InstaMasterReadout(label: "TRUE PEAK", value: String(format: "%.1f dBTP", v.truePeak), ok: v.peakOK)
            InstaMasterReadout(label: "RANGE", value: String(format: "%.1f LU", v.range), ok: true)
            Text(v.ready ? "READY FOR STREAMING" : "CHECK THE MASTER").font(Hardware.label(11)).kerning(1)
                .foregroundStyle(v.ready ? Hardware.accent : Hardware.amberInk)
        }
    }

    @ViewBuilder private var footerKeys: some View {
        if run.phase == .done {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { resultKeys }
                    .fixedSize(horizontal: true, vertical: false)
                HStack(spacing: 8) {
                    Menu {
                        Button("Open Finisher", action: openFinisher)
                        Button("Export Master", action: export)
                    } label: {
                        Text("MASTER ACTIONS").font(Hardware.label(11)).foregroundStyle(Hardware.accentInk)
                            .padding(.horizontal, 10).frame(height: 38)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Hardware.accent))
                    }
                    InstaMasterKey(title: "DONE", action: close).keyboardShortcut(.defaultAction)
                }
            }
        } else if case .failed = run.phase {
            InstaMasterKey(title: "CLOSE", action: close).keyboardShortcut(.cancelAction)
        } else {
            InstaMasterKey(title: "CANCEL", action: cancel).keyboardShortcut(.cancelAction)
        }
    }

    @ViewBuilder private var resultKeys: some View {
        InstaMasterKey(title: "OPEN FINISHER", action: openFinisher)
        InstaMasterKey(title: "EXPORT MASTER", primary: true, action: export)
        InstaMasterKey(title: "DONE", action: close).keyboardShortcut(.defaultAction)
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
