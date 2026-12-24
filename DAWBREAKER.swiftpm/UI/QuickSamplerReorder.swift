// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Q-Sampler REORDER (Slice)
//
// The slices as cards under the waveform, in the order the keys will play them. Drag a card to
// a new place (the cards make room as it passes); tap one to hear it and see it on the waveform.
// Preview plays the staged order through once with the sampler's own sound; Reset puts the cards
// back in time order; Cancel leaves the keys as they were; Apply makes the staged order the keys'
// order, one undo step (`QSPatch.sliceOrder`). Nothing here renders or changes the source: the
// WAV, the slice markers, the cues and each slice's pitch and time stay as they are.

struct QSReorderPanel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance
    /// The card being dragged (its index when picked up) and how far.
    @State private var dragged: Int? = nil
    @State private var offset: CGSize = .zero
    /// Where the dragged card's centre was when the finger took it (the finger's track starts there).
    @State private var grabHome: CGPoint? = nil
    /// A two-finger trackpad / mouse scroll passing over never takes a card (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    /// The cards' row width (how many fit side by side).
    @State private var rowWidth: CGFloat = 8 * (cardWidth + gap)

    static let cardWidth: CGFloat = 118
    static let cardHeight: CGFloat = 84
    static let gap: CGFloat = 8

    var body: some View {
        let stage = sampler.reorderStage ?? sampler.patch.keyStarts
        let p = sampler.patch
        let starts = p.sliceStarts
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("REORDER").font(.system(size: 12, weight: .bold)).kerning(0.6).foregroundStyle(QSLook.mod)
                Text("Drag slices into a new order").font(.system(size: 13)).foregroundStyle(Hardware.Face.textSecondary)
                Spacer(minLength: 8)
                let previewing = sampler.previewCard != nil
                QSPageKey(title: previewing ? "Stop" : "Preview", on: true, tint: QSLook.mod, minWidth: 84) {
                    previewing ? sampler.stopPreview() : sampler.previewReorder()
                }
                .accessibilityLabel(previewing ? "Stop the preview" : "Preview the new order")
                QSPageKey(title: "Reset", on: false, minWidth: 84) { sampler.stopPreview(); sampler.reorderStage = starts }
                    .disabled(stage == starts)
                    .accessibilityLabel("Reset the cards to time order")
                QSPageKey(title: "Cancel", on: false, minWidth: 84) { sampler.cancelReorder() }
                    .accessibilityLabel("Cancel: keep the keys as they were")
                QSPageKey(title: "Apply", on: true, minWidth: 84) { sampler.applyReorder() }
                    .accessibilityLabel("Apply the new order to the keys")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(stage == starts ? "Time order · keys play the slices as cut" : "New order · non-destructive preview")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Hardware.Face.textSecondary)
                let perRow = Self.perRow(rowWidth)
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(stage.enumerated()), id: \.element) { k, start in
                            let slice = starts.firstIndex { abs($0 - start) < 1e-9 } ?? 0
                            QSReorderCard(sampler: sampler, position: k, slice: slice, start: start,
                                        playing: sampler.previewCard == k, picked: sampler.selectedSlice == slice,
                                        lifted: dragged == k)
                                .offset(dragged == k ? offset : .zero)
                                .position(Self.center(k, perRow: perRow))
                                .zIndex(dragged == k ? 1 : 0)
                                // The lifted card follows the finger, never an animation.
                                .transaction { if dragged == k { $0.animation = nil } }
                                .gesture(drag(k, perRow: perRow, count: stage.count))
                                .simultaneousGesture(TapGesture().onEnded {
                                    sampler.selectedSlice = slice
                                    sampler.auditionSlice(start)
                                })
                        }
                    }
                    .animation(dragged == nil ? .spring(response: 0.3, dampingFraction: 0.86) : .easeOut(duration: 0.16), value: stage)
                    .onAppear { rowWidth = geo.size.width }
                    .onChange(of: geo.size.width) { rowWidth = $0 }
                }
                .frame(height: Self.height(count: stage.count, perRow: perRow))
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Hardware.Face.strip))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(QSLook.edge, lineWidth: 1))
            if p.isReordered && stage == p.keyStarts {
                Text("Keys play the applied order: the first card on \(NoteName.of(p.sliceStartKey)), the next a key up.")
                    .font(.system(size: 11)).foregroundStyle(Hardware.Face.textSecondary)
            }
        }
        .onDisappear { sampler.stopPreview() }
    }

    static func perRow(_ width: CGFloat) -> Int { max(1, Int((width + gap) / (cardWidth + gap))) }

    /// The cards' height: as many rows as `count` cards need, `perRow` to a row.
    static func height(count: Int, perRow: Int) -> CGFloat {
        let rows = max(1, (count + perRow - 1) / perRow)
        return CGFloat(rows) * (cardHeight + gap) - gap
    }

    static func center(_ k: Int, perRow: Int) -> CGPoint {
        CGPoint(x: CGFloat(k % perRow) * (cardWidth + gap) + cardWidth / 2,
                y: CGFloat(k / perRow) * (cardHeight + gap) + cardHeight / 2)
    }

    /// The card under the finger tracks it 1:1; the others make room as it crosses them; the lift
    /// settles into its new place.
    private func drag(_ k: Int, perRow: Int, count: Int) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { g in
                guard pressGate.admit(g.startLocation), var stage = sampler.reorderStage else { return }
                if dragged == nil { dragged = k; grabHome = Self.center(k, perRow: perRow); sampler.stopPreview() }
                guard let from = dragged, let start = grabHome else { return }
                let at = CGPoint(x: start.x + g.translation.width, y: start.y + g.translation.height)
                let col = min(max(Int(at.x / (Self.cardWidth + Self.gap)), 0), perRow - 1)
                let row = max(Int(at.y / (Self.cardHeight + Self.gap)), 0)
                let to = min(max(row * perRow + col, 0), count - 1)
                if to != from {
                    let card = stage.remove(at: from)
                    stage.insert(card, at: to)
                    sampler.reorderStage = stage
                    dragged = to
                }
                // The card stays under the finger wherever its home is now.
                let home = Self.center(dragged ?? from, perRow: perRow)
                offset = CGSize(width: at.x - home.x, height: at.y - home.y)
            }
            .onEnded { g in
                guard pressGate.end(g.startLocation) else { return }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { offset = .zero }
                dragged = nil
                grabHome = nil
            }
    }
}

/// One slice as a card: its new place and its slice number, its waveform in its colour, the key
/// it plays on now, a grip.
private struct QSReorderCard: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var sampler: QuickSamplerInstance
    let position: Int
    let slice: Int
    let start: Double
    let playing: Bool
    let picked: Bool
    let lifted: Bool

    var body: some View {
        let p = sampler.patch
        let tint = TrackColor.spectrum((slice * 11) % TrackColor.spectrumSteps).color
        let starts = p.sliceStarts
        let end = slice + 1 < starts.count ? starts[slice + 1] : p.end
        VStack(alignment: .leading, spacing: 0) {
            Text(String(format: "%02d / SLICE %d", position + 1, slice + 1))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(QSPadLook.readableInk(on: tint))
                .lineLimit(1)
                .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                .background(tint)
            ZStack(alignment: .bottomLeading) {
                QSCardWave(sample: sampler.sample, lo: start, hi: end, tint: tint)
                HStack {
                    Text(QSHeader.sliceKey(p, position))
                        .font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(Hardware.Face.textSecondary)
                    Spacer()
                    Image(systemName: "line.3.horizontal").font(.system(size: 10, weight: .bold)).foregroundStyle(Hardware.Face.textSecondary)
                }
                .padding(.horizontal, 6).padding(.bottom, 4)
            }
        }
        .frame(width: QSReorderPanel.cardWidth, height: QSReorderPanel.cardHeight)
        .background(Hardware.Face.glass)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(playing || picked ? Hardware.Face.textPrimary : tint.opacity(0.6), lineWidth: playing ? 2 : 1))
        .scaleEffect(lifted ? 1.05 : 1)
        .shadow(color: .black.opacity(lifted ? 0.4 : 0), radius: lifted ? 8 : 0, y: lifted ? 4 : 0)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Place \(position + 1), slice \(slice + 1)")
        .accessibilityHint("Drag to move it. Tap to hear it.")
        .accessibilityAction(named: "Move earlier") { move(-1) }
        .accessibilityAction(named: "Move later") { move(1) }
    }

    private func move(_ by: Int) {
        guard var stage = sampler.reorderStage else { return }
        let to = position + by
        guard stage.indices.contains(position), stage.indices.contains(to) else { return }
        stage.swapAt(position, to)
        sampler.reorderStage = stage
    }
}

/// A slice's waveform in a card: peak columns from the sample's own peak cache.
private struct QSCardWave: View {
    @Environment(\.displayScale) private var displayScale
    let sample: ClipBuffer?
    let lo: Double
    let hi: Double
    let tint: Color

    var body: some View {
        MetalDrawing { size in
            var list = DrawList<Color>()
            guard let sample, sample.frames > 0, size.width > 0, hi > lo else { return list }
            let lane = WaveLane(channel: -1, mid: size.height / 2 - 4, half: size.height / 2 - 10)
            let window = QSWaveWindow(lo: lo, hi: hi)
            WaveformPainter.add(to: &list, buffer: sample, segments: window.segments(width: Double(size.width), frames: sample.frames),
                                lanes: [lane], scale: displayScale, color: tint)
            return list
        }
        .allowsHitTesting(false)
    }
}
