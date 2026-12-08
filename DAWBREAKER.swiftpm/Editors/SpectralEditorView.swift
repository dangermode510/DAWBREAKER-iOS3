// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Spectral Edit… (an audio clip's menu; rules in Model/SpectralEdit.swift)
//
// The part of the file the clip plays, as a picture: time across, frequency up on a log scale,
// brighter = louder. Drag across it to box a sound (the box's times and frequencies read out at
// the top), then CUT, −12 dB, −6 dB, +6 dB or KEEP ONLY. Each is one undo step (UNDO here, or
// ⌘Z / a three-finger tap); the picture redraws from the new audio. The picture uses the plug-in
// faces' dark palette so it reads the same in every theme.

struct SpectralEditorView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    let request: SpectralEditRequest

    /// The picture, and the file it was drawn from (a new file after each Apply).
    @State private var picture: CGImage?
    @State private var pictureClip: UUID?
    /// The box in file seconds and Hz.
    @State private var box: SpectralSelection?
    @State private var dragFrom: CGPoint?
    @State private var busy = false
    /// A two-finger trackpad scroll passing over the picture never draws a box.
    @State private var pressGate = PressGate()

    static let columns = 1024, rows = 256
    static let freqTicks: [Double] = [50, 100, 200, 500, 1000, 2000, 5000, 10_000, 20_000]

    private struct Target {
        let region: Region
        let clip: AudioClip
        let buffer: ClipBuffer
        let span: ClosedRange<Double>
        let axis: SpectralAxis
        let rate: Double
    }

    private var target: Target? {
        guard let r = session.project.track(request.trackID)?.region(request.regionID), let clip = session.audioClip(for: r),
              let b = session.engine.clips.buffer(for: clip.id) else { return nil }
        let rate = session.engine.sampleRate
        let span = session.spectralSpan(of: r, fileSeconds: Double(b.frames) / rate)
        return Target(region: r, clip: clip, buffer: b, span: span, axis: SpectralAxis(highHz: rate / 2), rate: rate)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let t = target {
                GeometryReader { g in
                    ZStack(alignment: .topLeading) {
                        pictureLayer(g.size)
                        gridLayer(t, g.size)
                        if let b = box { boxLayer(t, b, g.size) }
                    }
                    .contentShape(Rectangle())
                    .gesture(drag(t, g.size))
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 14)
                .task(id: t.clip.id) { await draw(t) }
                keys
            } else {
                Spacer()
                Text("THE CLIP IS GONE").font(Hardware.label(12)).foregroundStyle(Hardware.textSecondary)
                Spacer()
            }
        }
        .background(Hardware.popover.ignoresSafeArea())
    }

    // MARK: Header and keys

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("SPECTRAL EDIT").font(Hardware.label(12)).kerning(1.5).foregroundStyle(Hardware.textPrimary)
                Text(target?.region.name ?? "").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            }
            Spacer()
            // The box's readout in a fixed slot, so nothing moves while it is drawn.
            Text(readout).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                .frame(width: 300, alignment: .trailing).lineLimit(1)
            key("UNDO", enabled: session.history.canUndo && !busy) { session.undo() }
            key("DONE", enabled: true, filled: true) { session.spectralEditRequest = nil }
        }
        .padding(.horizontal, 14)
        .frame(height: 56)
    }

    private var readout: String {
        guard let b = box, let t = target else { return "DRAG ACROSS THE PICTURE TO BOX A SOUND" }
        let a = b.startSeconds - t.span.lowerBound, e = b.endSeconds - t.span.lowerBound
        return String(format: "%.2f–%.2f s · ", a, e) + "\(SpectralAxis.label(b.lowHz))–\(SpectralAxis.label(b.highHz))"
    }

    private var keys: some View {
        HStack(spacing: 8) {
            ForEach(SpectralAction.keys, id: \.self) { action in
                key(action.label, enabled: box != nil && !busy) { apply(action) }
            }
            Spacer()
            if busy { ProgressView().tint(Hardware.accent) }
            key("CLEAR BOX", enabled: box != nil && !busy) { box = nil }
        }
        .padding(.horizontal, 14)
        .frame(height: 60)
    }

    private func key(_ title: String, enabled: Bool, filled: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Hardware.label(11)).kerning(1.2)
                .foregroundStyle(filled ? Hardware.accentInk : (enabled ? Hardware.textPrimary : Hardware.textDisabled))
                .padding(.horizontal, 14).frame(minWidth: 72, minHeight: 36)
                .background(RoundedRectangle(cornerRadius: 6).fill(filled ? Hardware.accent : Hardware.control))
                .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .shellKeyPress()
        .disabled(!enabled)
    }

    private func apply(_ action: SpectralAction) {
        guard let b = box, !busy else { return }
        busy = true
        session.applySpectralEdit(regionID: request.regionID, trackID: request.trackID, box: b, action: action) { _ in busy = false }
    }

    // MARK: Picture

    @ViewBuilder
    private func pictureLayer(_ size: CGSize) -> some View {
        if let picture {
            Image(decorative: picture, scale: 1).resizable().interpolation(.medium)
                .frame(width: size.width, height: size.height)
        } else {
            ZStack {
                ColorPalette.face.well
                ProgressView().tint(Hardware.accent)
            }
        }
    }

    private func gridLayer(_ t: Target, _ size: CGSize) -> some View {
        Canvas { ctx, s in
            let ink = ColorPalette.face.textSecondary
            for hz in Self.freqTicks where hz < t.axis.highHz {
                let y = CGFloat(1 - t.axis.position(ofHz: hz)) * s.height
                ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: s.width, y: y)) }, with: .color(ink.opacity(0.18)), lineWidth: 1)
                ctx.draw(Text(SpectralAxis.label(hz)).font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundColor(ink),
                         at: CGPoint(x: 6, y: y - 7), anchor: .leading)
            }
            let len = t.span.upperBound - t.span.lowerBound
            guard len > 0 else { return }
            let step = Self.timeStep(len)
            var sec = step
            while sec < len {
                let x = CGFloat(sec / len) * s.width
                ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: s.height)) }, with: .color(ink.opacity(0.12)), lineWidth: 1)
                ctx.draw(Text(Self.timeLabel(sec, step: step)).font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundColor(ink),
                         at: CGPoint(x: x + 3, y: s.height - 8), anchor: .leading)
                sec += step
            }
        }
        .allowsHitTesting(false)
    }

    /// A tidy time-line spacing for `len` seconds: about eight lines.
    static func timeStep(_ len: Double) -> Double {
        let steps = [0.05, 0.1, 0.25, 0.5, 1, 2, 5, 10, 15, 30, 60]
        return steps.first { len / $0 <= 10 } ?? 120
    }

    static func timeLabel(_ s: Double, step: Double) -> String {
        step < 1 ? String(format: "%.2f s", s) : (s >= 60 ? String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) : "\(Int(s)) s")
    }

    private func boxLayer(_ t: Target, _ b: SpectralSelection, _ size: CGSize) -> some View {
        let r = rect(of: b, t, size)
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(Hardware.accent.opacity(0.16))
            Rectangle().strokeBorder(Hardware.accent, lineWidth: 1.5)
        }
        .frame(width: max(1, r.width), height: max(1, r.height))
        .offset(x: r.minX, y: r.minY)
        .allowsHitTesting(false)
    }

    // MARK: Mapping and the drag

    private func seconds(atX x: CGFloat, _ t: Target, _ size: CGSize) -> Double {
        t.span.lowerBound + Double(max(0, min(size.width, x)) / max(size.width, 1)) * (t.span.upperBound - t.span.lowerBound)
    }

    private func hz(atY y: CGFloat, _ t: Target, _ size: CGSize) -> Double {
        t.axis.hz(atPosition: 1 - Double(max(0, min(size.height, y)) / max(size.height, 1)))
    }

    private func rect(of b: SpectralSelection, _ t: Target, _ size: CGSize) -> CGRect {
        let len = max(t.span.upperBound - t.span.lowerBound, 1e-9)
        let x0 = CGFloat((b.startSeconds - t.span.lowerBound) / len) * size.width, x1 = CGFloat((b.endSeconds - t.span.lowerBound) / len) * size.width
        let y0 = CGFloat(1 - t.axis.position(ofHz: b.highHz)) * size.height, y1 = CGFloat(1 - t.axis.position(ofHz: b.lowHz)) * size.height
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// The box follows the finger 1:1 from where it went down; a tap (no move) clears it.
    private func drag(_ t: Target, _ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard pressGate.admit(g.startLocation), !busy else { return }
                let from = dragFrom ?? g.startLocation
                dragFrom = from
                let a = seconds(atX: from.x, t, size), b = seconds(atX: g.location.x, t, size)
                let h1 = hz(atY: from.y, t, size), h2 = hz(atY: g.location.y, t, size)
                box = SpectralSelection(startSeconds: min(a, b), endSeconds: max(a, b), lowHz: min(h1, h2), highHz: max(h1, h2))
            }
            .onEnded { g in
                defer { dragFrom = nil }
                guard pressGate.end(g.startLocation) else { return }
                if hypot(g.translation.width, g.translation.height) < 4 { box = nil; return }
                if let b = box, b.isEmpty { box = nil }
            }
    }

    // MARK: Drawing the picture (off the main thread)

    private func draw(_ t: Target) async {
        if pictureClip != t.clip.id { picture = nil }
        let buffer = t.buffer, rate = t.rate
        let from = Int(t.span.lowerBound * rate), to = max(from + 1, Int(t.span.upperBound * rate))
        let lut = Self.colours()
        let image: CGImage? = await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                // Mono for the picture: both channels added (the edit itself runs on each channel).
                let n = buffer.frames
                let mono = UnsafeMutablePointer<Float>.allocate(capacity: max(n, 1))
                defer { mono.deallocate() }
                for i in 0..<n { mono[i] = (buffer.left[i] + buffer.right[i]) * 0.5 }
                let bytes = SpectralEdit.spectrogram(mono, frames: n, from: from, to: to, sampleRate: rate,
                                                     columns: SpectralEditorView.columns, rows: SpectralEditorView.rows)
                done.resume(returning: SpectralEditorView.image(bytes, lut: lut))
            }
        }
        guard !Task.isCancelled else { return }
        picture = image
        pictureClip = t.clip.id
    }

    /// 256 colours from silent to loud: the faces' well, their accent, then their text colour.
    static func colours() -> [UInt32] {
        let p = ColorPalette.face
        return (0..<256).map { i in
            let v = Double(i) / 255
            let c = v < 0.6 ? p.wellRGB.mixed(with: p.accentRGB, v / 0.6) : p.accentRGB.mixed(with: p.textPrimaryRGB, (v - 0.6) / 0.4)
            let r = UInt32((c.r * 255).rounded()), g = UInt32((c.g * 255).rounded()), b = UInt32((c.b * 255).rounded())
            return 0xFF00_0000 | (b << 16) | (g << 8) | r              // RGBA bytes, little-endian
        }
    }

    /// The bytes (column-major from the bottom row) as an image: low frequencies at the bottom.
    static func image(_ bytes: [UInt8], lut: [UInt32]) -> CGImage? {
        let w = columns, h = rows
        guard bytes.count == w * h else { return nil }
        var pixels = [UInt32](repeating: 0, count: w * h)
        for x in 0..<w {
            for y in 0..<h { pixels[(h - 1 - y) * w + x] = lut[Int(bytes[x * h + y])] }
        }
        let data = pixels.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// The Spectral Edit window over the screen (`Session.spectralEditRequest`). Attached once, at the root.
struct SpectralEditSheet: ViewModifier {
    @EnvironmentObject var session: Session

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { session.spectralEditRequest != nil },
                                           set: { if !$0 { session.spectralEditRequest = nil } })) {
            if let q = session.spectralEditRequest {
                SpectralEditorView(request: q)
                    .sessionScene(session)
                    .paletteScene()
            }
        }
    }
}
