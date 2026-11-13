// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The piano roll's Next Chord sparkle and bubble
//
// Drawn over the note grid (Editors/RollNoteGrid.swift), inside its frame, as part of the roll:
//   • Sparkle (closed): a small cyan sparkle at the end of the last chord, only while a
//     progression is being built (ChordAssistGate): never while melody or single notes are being
//     drawn, selected or dragged. Tap it to open.
//   • Bubble (open): "Next Chord" with ✦ and ⓘ, the lead suggestion large with its direction
//     (Resolve / Movement / Tension / Color) and three more beneath. Tap a chord to put it in;
//     touch and hold to hear it (through the track's instrument) without putting it in; slide
//     off to cancel. ↻ cycles the voicing (root position, inversions, open). ⓘ shows the key and
//     what the chord before was read as. A touch on the grid outside closes it.
//   • It points at where the next chord goes, sits beside it clear of notes, flips at the edges,
//     and outlines the selected chord's notes in place while open.
// Only the parts drawn take touches; the rest of the grid is untouched.

struct ChordAssistLayer: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var live: ChordAssistLive
    @ObservedObject private var app = AppSettings.shared
    @SessionRef private var session: Session

    let trackID: UUID
    let region: Region
    let key: MusicalKey
    let selectedIDs: Set<UUID>
    let sequencerLane: Bool
    /// A note gesture is under way (draw, move, trim, select, paint): the sparkle steps aside and
    /// nothing is analysed until it ends.
    let editing: Bool
    /// The tool writes notes (Pointer, Pencil, Stamp).
    let toolAllows: Bool
    let snap: Double
    let beatsPerBar: Double
    // The grid's mapping.
    let scrollBeats: Double
    let scrollRows: Double
    let ppb: Double
    let rowH: Double
    let rulerHeight: CGFloat
    let size: CGSize

    static let cyan = Color(red: 0.27, green: 0.85, blue: 0.97)
    static let bubbleWidth: CGFloat = 236

    private var options: ChordAssistOptions { app.chordAssist }

    private var inputs: ChordAssistLive.Inputs {
        ChordAssistLive.Inputs(regionID: region.id, notes: region.notes, key: key, options: options, anchor: live.anchor,
                               snap: snap, beatsPerBar: beatsPerBar, contentStart: region.offsetBeats)
    }

    /// The answer, if it is for this region.
    private var answer: ChordSuggestionSet? {
        guard live.resultRegionID == region.id, let r = live.result, r.suggestions.count == 4 else { return nil }
        return r
    }

    private func x(content b: Double) -> CGFloat { CGFloat((region.startBeats + b - region.offsetBeats - scrollBeats) * ppb) }
    private func y(pitch p: Double) -> CGFloat { CGFloat((scrollRows - p) * rowH) + rulerHeight + CGFloat(rowH / 2) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let ans = answer {
                if ChordAssistGate.showsBubble(options: options, sequencerLane: sequencerLane, editing: editing, expanded: live.expanded) {
                    preview(ans)
                    bubble(ans)
                } else if sparkleShows(ans) {
                    sparkle(ans)
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .onAppear { refresh() }
        .onChange(of: inputs) { _ in refresh() }
        .onChange(of: editing) { on in if on { session.chordAssistAuditionStop() } else { refresh() } }
        .onChange(of: region.id) { _ in session.chordAssistClose() }
        .onChange(of: options.enabled) { on in if !on { session.chordAssistClose() } }
        .onDisappear { session.chordAssistAuditionStop() }
    }

    private func refresh() {
        guard !editing, !sequencerLane else { return }
        session.chordAssistRefresh(region: region, snap: snap)
    }

    private func sparkleShows(_ ans: ChordSuggestionSet) -> Bool {
        guard ans.recognized, ans.lastEnd != nil else { return false }
        let selected: [MidiNote] = selectedIDs.isEmpty ? [] : region.notes.filter { selectedIDs.contains($0.id) }
        return ChordAssistGate.showsSparkle(options: options, sequencerLane: sequencerLane, editing: editing, toolAllows: toolAllows,
                                            melodySelected: ChordAssistGate.melodySelected(selected), reading: ans.progression)
    }

    /// Middle of the chord before (or C4 with nothing before).
    private func midPitch(_ ans: ChordSuggestionSet) -> Double {
        guard let lo = ans.lowPitch, let hi = ans.highPitch else { return 60 }
        return Double(lo + hi) / 2
    }

    // MARK: Sparkle

    @ViewBuilder private func sparkle(_ ans: ChordSuggestionSet) -> some View {
        let px = x(content: ans.lastEnd ?? ans.start) + 14
        let py = y(pitch: Double(ans.highPitch ?? 60)) - 4
        if px > 8, px < size.width - 8, py > rulerHeight + 8, py < size.height - 8 {
            Button { Motion.run(.menu) { session.chordAssistOpen() } } label: {
                Image(systemName: "sparkles").font(.system(size: 11, weight: .semibold)).foregroundStyle(Self.cyan)
                    .frame(width: 24, height: 24)
                    .background(NeuCircle(style: .raised, fill: Hardware.popover, depth: 1.5))
                    .overlay(Circle().strokeBorder(Self.cyan.opacity(0.55), lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .position(x: px, y: py)
            .accessibilityLabel("Next Chord suggestions")
            .accessibilityHint("Opens four ideas for the next chord")
            .transition(.opacity)
        }
    }

    // MARK: Preview of the selected chord, in place

    private func preview(_ ans: ChordSuggestionSet) -> some View {
        let i = live.pressed ?? 0
        let pitches = ans.suggestions[i].voicing(live.voicingStep)?.pitches ?? []
        let x0 = x(content: ans.start), w = max(3, CGFloat(ans.length * ppb) - 1)
        let cyan = Self.cyan
        let rows = rowH, scroll = scrollRows, top = rulerHeight
        return Canvas { ctx, _ in
            for p in pitches {
                let r = CGRect(x: x0, y: CGFloat((scroll - Double(p)) * rows) + top + 1, width: w, height: CGFloat(rows) - 2)
                let shape = Path(roundedRect: r, cornerRadius: 2)
                ctx.fill(shape, with: .color(cyan.opacity(0.16)))
                ctx.stroke(shape, with: .color(cyan.opacity(0.85)), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    // MARK: Bubble

    private func bubble(_ ans: ChordSuggestionSet) -> some View {
        let anchor = CGPoint(x: x(content: ans.start), y: y(pitch: midPitch(ans)))
        let height: CGFloat = live.showInfo ? 196 : 122
        let bounds = CGRect(x: 0, y: rulerHeight, width: size.width, height: max(height + 4, size.height - rulerHeight))
        let place = ChordBubbleLayout.place(anchor: anchor, size: CGSize(width: Self.bubbleWidth, height: height),
                                            bounds: bounds, obstacles: obstacles(near: anchor))
        return ChordAssistBubble(live: live, ans: ans, trackID: trackID, regionID: region.id, pointer: place.pointer,
                                 pointerY: place.pointerY, height: height)
            .position(x: place.frame.midX, y: place.frame.midY)
            .transition(.opacity)
    }

    /// The notes on screen near the next chord (the bubble avoids them).
    private func obstacles(near a: CGPoint) -> [CGRect] {
        var out: [CGRect] = []
        let reach = Self.bubbleWidth + 40
        for n in region.notes {
            let r = CGRect(x: x(content: n.startBeats), y: y(pitch: Double(n.pitch)) - CGFloat(rowH / 2),
                           width: CGFloat(n.lengthBeats * ppb), height: CGFloat(rowH))
            guard r.maxX > a.x - reach, r.minX < a.x + reach, r.maxY > 0, r.minY < size.height else { continue }
            out.append(r)
            if out.count >= 400 { break }
        }
        return out
    }
}

// MARK: - The open bubble

private struct ChordAssistBubble: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var live: ChordAssistLive
    @SessionRef private var session: Session
    let ans: ChordSuggestionSet
    let trackID: UUID
    let regionID: UUID
    let pointer: ChordBubbleLayout.Side
    let pointerY: CGFloat
    let height: CGFloat

    private static let pointerDepth: CGFloat = 8
    private var pointerEdge: Edge.Set { pointer == .left ? Edge.Set.leading : Edge.Set.trailing }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            chip(0, large: true)
            HStack(spacing: 6) {
                chip(1, large: false)
                chip(2, large: false)
                chip(3, large: false)
            }
            if live.showInfo { info }
        }
        .padding(10)
        .frame(width: ChordAssistLayer.bubbleWidth - Self.pointerDepth, height: height, alignment: .top)
        .padding(pointerEdge, Self.pointerDepth)
        .background(BubbleBack(pointer: pointer, pointerY: pointerY, depth: Self.pointerDepth))
        .contentShape(Rectangle())
        // Its own window as far as scrolls and menus go: nothing behind it reacts (UI/GestureShield.swift).
        .shieldsGestures()
        .onDisappear { session.chordAssistAuditionStop() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Next Chord")
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold)).foregroundStyle(ChordAssistLayer.cyan)
            Text("Next Chord").font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
            Spacer(minLength: 4)
            Button { session.chordAssistCycleVoicing(trackID: trackID) } label: {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Hardware.textSecondary).frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next voicing")
            .accessibilityValue(voicingName)
            Button { Motion.run(.menu) { live.showInfo.toggle() } } label: {
                Image(systemName: "info.circle").font(.system(size: 13, weight: .regular))
                    .foregroundStyle(live.showInfo ? ChordAssistLayer.cyan : Hardware.textSecondary)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("About these suggestions")
        }
    }

    private var voicingName: String { ans.suggestions[live.pressed ?? 0].voicing(live.voicingStep)?.kind.rawValue ?? "" }

    private var info: some View {
        let keyLine: String
        if ans.key.locked { keyLine = "Key \(ans.key.name) · Scale Lock" }
        else if ans.recognized { keyLine = "Key \(ans.key.name) · from the notes" }
        else { keyLine = "Key \(ans.key.name) · no chords read yet" }
        var after = "Start of the progression"
        if let n = ans.lastName, let p = ans.lastPlace { after = "After \(n) · \(p.roman) · \(p.function.rawValue)" }
        let romans = ans.suggestions.map { "\($0.name) \($0.place.roman)" }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 3) {
            Text(keyLine)
            Text(after)
            Text(romans)
            Text("\(voicingName) · \(ans.style.rawValue)")
        }
        .font(.system(size: 10).monospacedDigit())
        .foregroundStyle(Hardware.textSecondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ i: Int, large: Bool) -> some View {
        let s = ans.suggestions[i]
        return ChordAssistChip(suggestion: s, large: large, selected: (live.pressed ?? 0) == i,
                               down: {
                                   live.pressed = i
                                   session.chordAssistAuditionStart(i, trackID: trackID)
                               },
                               up: { tap in
                                   session.chordAssistAuditionStop()
                                   if tap { session.chordAssistInsert(i, trackID: trackID, regionID: regionID) }
                                   live.pressed = nil
                               },
                               cancel: {
                                   session.chordAssistAuditionStop()
                                   live.pressed = nil
                               },
                               insert: { session.chordAssistInsert(i, trackID: trackID, regionID: regionID) })
    }
}

/// One suggestion. Tap = insert; touch and hold = hear it only; slide off = cancel. A trackpad
/// scroll passing over it (nothing pressed) does nothing.
private struct ChordAssistChip: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let suggestion: ChordSuggestion
    let large: Bool
    let selected: Bool
    let down: () -> Void
    let up: (_ tap: Bool) -> Void
    let cancel: () -> Void
    let insert: () -> Void
    @State private var began: TimeInterval? = nil
    @State private var cancelled = false

    private static let green = Hardware.ledGreen

    var body: some View {
        face
            .contentShape(RoundedRectangle(cornerRadius: large ? 10 : 8, style: .continuous))
            .gesture(press)
            .onDisappear { if began != nil { began = nil; cancel() } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(suggestion.name), \(suggestion.role.rawValue)")
            .accessibilityHint("Puts the chord in. Touch and hold to hear it.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { insert() }
    }

    @ViewBuilder private var face: some View {
        let shape = RoundedRectangle(cornerRadius: large ? 10 : 8, style: .continuous)
        if large {
            HStack(spacing: 6) {
                Text(suggestion.name).font(.system(size: 22, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 4)
                Text(suggestion.role.rawValue).font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Self.green)
                    .padding(.horizontal, 7).frame(height: 18)
                    .background(Capsule().fill(Self.green.opacity(0.16)))
                    .lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(NeuSurface(style: .inset, fill: selected ? Self.green.opacity(0.10) : Hardware.control, corner: 10, depth: 1.5))
            .overlay(shape.strokeBorder(selected ? Self.green.opacity(0.85) : Hardware.hairline, lineWidth: selected ? 1.4 : 1))
        } else {
            Text(suggestion.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(NeuSurface(style: selected ? .inset : .raised, fill: selected ? Self.green.opacity(0.10) : Hardware.control, corner: 8, depth: 1.5))
                .overlay(shape.strokeBorder(selected ? Self.green.opacity(0.85) : Hardware.hairline, lineWidth: 1))
        }
    }

    private var press: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                if began == nil {
                    guard PressDown.grabMayStart(started: false) else { return }
                    began = ProcessInfo.processInfo.systemUptime
                    cancelled = false
                    down()
                } else if !cancelled && (abs(g.translation.width) > 30 || abs(g.translation.height) > 30 || PressDown.count >= 2) {
                    cancelled = true
                    cancel()
                }
            }
            .onEnded { _ in
                guard let b = began else { return }
                began = nil
                if cancelled { cancelled = false; return }
                up(ProcessInfo.processInfo.systemUptime - b < ChordAssistLive.tapSeconds)
            }
    }
}

/// The bubble's body: dark rounded panel, a pointer on one side, a thin cyan outline with a
/// restrained glow and a soft drop (shape-style shadow, never the view modifier).
private struct BubbleBack: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let pointer: ChordBubbleLayout.Side
    let pointerY: CGFloat
    let depth: CGFloat

    var body: some View {
        let shape = BubbleShape(pointer: pointer, pointerY: pointerY, depth: depth, corner: 12)
        let cyan = ChordAssistLayer.cyan
        shape
            .fill(Hardware.popover
                .shadow(.drop(color: Color.black.opacity(0.55), radius: 10, x: 0, y: 4))
                .shadow(.drop(color: Neu.light(paletteWatch), radius: 2, x: -1, y: -1)))
            .overlay(shape.stroke(cyan.opacity(0.22), lineWidth: 4))
            .overlay(shape.stroke(cyan.opacity(0.9), lineWidth: 1))
    }
}

/// A rounded rectangle with a small triangle on its left or right edge at `pointerY`.
private struct BubbleShape: Shape {
    let pointer: ChordBubbleLayout.Side
    let pointerY: CGFloat
    let depth: CGFloat
    let corner: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = pointer == .left
            ? CGRect(x: rect.minX + depth, y: rect.minY, width: rect.width - depth, height: rect.height)
            : CGRect(x: rect.minX, y: rect.minY, width: rect.width - depth, height: rect.height)
        let c = min(corner, r.height / 2, r.width / 2)
        let y = min(max(pointerY, c + 7), rect.height - c - 7)
        var p = Path()
        p.move(to: CGPoint(x: r.minX + c, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - c, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + c), radius: c)
        if pointer == .right {
            p.addLine(to: CGPoint(x: r.maxX, y: y - 7))
            p.addLine(to: CGPoint(x: rect.maxX, y: y))
            p.addLine(to: CGPoint(x: r.maxX, y: y + 7))
        }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - c, y: r.maxY), radius: c)
        p.addLine(to: CGPoint(x: r.minX + c, y: r.maxY))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - c), radius: c)
        if pointer == .left {
            p.addLine(to: CGPoint(x: r.minX, y: y + 7))
            p.addLine(to: CGPoint(x: rect.minX, y: y))
            p.addLine(to: CGPoint(x: r.minX, y: y - 7))
        }
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + c, y: r.minY), radius: c)
        p.closeSubpath()
        return p
    }
}
