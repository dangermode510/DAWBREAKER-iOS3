// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import Combine

// MARK: - The live spectrum on every stock plug-in display
//
// `FaceSpectrumFeed` runs a `KitAnalyzer` (Engine/Kit/KitAnalyzer.swift) on the plug-in's scope
// ring 60 times a second: instant attack, a fast fall, peak hold. It publishes only while there
// is something to draw, so a silent plug-in costs nothing. `FaceSpectrumLayer` draws it: a
// filled body in the plug-in's colour that brightens with the level, a glowing edge, and the
// held peaks as a thin line above. TRUEPHASE EQ, MIRROR EQ, QUADPRESS, HALO and MANGLE draw it
// behind their curves.

final class FaceSpectrumFeed: ObservableObject {
    struct Frame: Equatable {
        var levels: [Float] = []
        var peaks: [Float] = []
        var energy: Float = 0
    }

    @Published private(set) var frame = Frame()
    private weak var instance: KitInstance?
    private var analyzer: KitAnalyzer
    private var timer: Timer?
    private var lastWritten = -1
    private var drawing = false

    init(instance: KitInstance, bins: Int = 160) {
        self.instance = instance
        analyzer = KitAnalyzer(bins: bins, sampleRate: instance.sampleRate)
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    deinit { timer?.invalidate() }

    private func tick() {
        guard let instance else { return }
        let ring = instance.mailbox.scope
        let written = ring.written
        let fresh = written != lastWritten
        lastWritten = written
        guard fresh || drawing else { return }
        drawing = analyzer.update(fresh ? ring.read(KitAnalyzer.fftSize) : nil)
        let f = Frame(levels: analyzer.levels.map { ($0 * 4).rounded() / 4 },
                      peaks: analyzer.peaks.map { ($0 * 4).rounded() / 4 },
                      energy: (analyzer.energy * 50).rounded() / 50)
        if f != frame { frame = f }
    }
}

/// Draws a spectrum frame: `top` dB at the top of the rect, `bottom` dB at its foot.
enum FaceSpectrumDraw {
    static func draw(_ ctx: GraphicsContext, _ f: FaceSpectrumFeed.Frame, in r: CGRect, color: Color,
                     top: Float = -6, bottom: Float = -84, strength: Double = 1) {
        let n = f.levels.count
        guard n > 1 else { return }
        func y(_ db: Float) -> CGFloat { r.minY + r.height * CGFloat(min(max((top - db) / (top - bottom), 0), 1)) }
        let dx = r.width / CGFloat(n - 1)
        var edge = Path()
        for i in 0..<n {
            let p = CGPoint(x: r.minX + CGFloat(i) * dx, y: y(f.levels[i]))
            if i == 0 { edge.move(to: p) } else { edge.addLine(to: p) }
        }
        guard f.energy > 0 || f.levels.contains(where: { $0 > bottom }) else { return }
        var body = edge
        body.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        body.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        body.closeSubpath()
        // Brighter the louder it is.
        let lift = Double(min(f.energy * 1.6, 1))
        let a = (0.28 + 0.4 * lift) * strength
        ctx.fill(body, with: .linearGradient(Gradient(colors: [color.opacity(a), color.opacity(a * 0.25)]),
                                             startPoint: CGPoint(x: r.midX, y: r.minY), endPoint: CGPoint(x: r.midX, y: r.maxY)))
        ctx.stroke(edge, with: .color(color.opacity((0.18 + 0.3 * lift) * strength)), style: StrokeStyle(lineWidth: 4 + 3 * lift, lineJoin: .round))
        ctx.stroke(edge, with: .color(color.opacity(0.9 * strength)), style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
        // Held peaks.
        var held = Path()
        var open = false
        for i in 0..<f.peaks.count where i < n {
            let v = f.peaks[i]
            guard v > bottom + 1 else { open = false; continue }
            let p = CGPoint(x: r.minX + CGFloat(i) * dx, y: y(v))
            if open { held.addLine(to: p) } else { held.move(to: p); open = true }
        }
        ctx.stroke(held, with: .color(Color.white.opacity(0.45 * strength)), style: StrokeStyle(lineWidth: 0.8, lineJoin: .round))
    }
}

/// A live spectrum filling its frame (used in the dark screens and the soft displays).
struct FaceSpectrumLayer: View {
    @StateObject private var feed: FaceSpectrumFeed
    let color: Color
    var top: Float
    var bottom: Float
    var strength: Double

    init(instance: KitInstance, color: Color, top: Float = -6, bottom: Float = -84, strength: Double = 1) {
        _feed = StateObject(wrappedValue: FaceSpectrumFeed(instance: instance))
        self.color = color
        self.top = top
        self.bottom = bottom
        self.strength = strength
    }

    var body: some View {
        let f = feed.frame
        let color = self.color, top = self.top, bottom = self.bottom, strength = self.strength
        Canvas { ctx, size in
            FaceSpectrumDraw.draw(ctx, f, in: CGRect(origin: .zero, size: size), color: color, top: top, bottom: bottom, strength: strength)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Whether sound is going through a plug-in right now (its scope ring is being written): the
/// faces' ACTIVE / IDLE badges. Polls 10 times a second, publishes only on change.
final class FaceActivity: ObservableObject {
    @Published private(set) var active = false
    private weak var instance: KitInstance?
    private var timer: Timer?
    private var last = -1
    private var quietTicks = 0

    init(_ instance: KitInstance) {
        self.instance = instance
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    deinit { timer?.invalidate() }

    private func tick() {
        guard let ring = instance?.mailbox.scope else { return }
        let w = ring.written
        if w != last {
            last = w
            // Silence still writes the ring until the slot sleeps: count only real sound.
            let loud = KitPreview.peak(ring.read(512), floor: 0) > 1e-4
            quietTicks = loud ? 0 : quietTicks + 1
        } else {
            quietTicks += 1
        }
        let now = quietTicks < 5
        if now != active { active = now }
    }
}
