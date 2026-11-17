// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Live displays in the 500-series art
//
// Each one reuses the supplied artwork wherever it can (the lit and unlit PULSE FX keys, the
// printed spools and reels cut out and turned) and is driven only by real state: telemetry
// from the module, its parameters, or the song position. Mechanical motion integrates elapsed
// time into a persistent phase (MotionPhase), runs only while the machine is running, and stops
// for Reduce Motion; readouts keep working.

struct FaceExtraView: View {
    let extra: FaceExtra
    let instanceID: UUID
    let image: UIImage
    let size: CGSize
    @ObservedObject var meter: ModuleMeter
    let vinylMode: Bool
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    private func p(_ x: CGPoint) -> CGPoint { CGPoint(x: x.x * size.width, y: x.y * size.height) }
    private func rect(_ r: CGRect) -> CGRect { CGRect(x: r.minX * size.width, y: r.minY * size.height, width: r.width * size.width, height: r.height * size.height) }
    private func v(_ id: ParameterID) -> Double { session.live(instance: instanceID, parameter: id).value }

    var body: some View {
        switch extra {
        case .gateLamp(let c, let r):
            // Printed lamp is lit; closed = dim lens. Open needs real signal through and no
            // gate reduction; a 1 dB band keeps it from chattering at the threshold.
            // Lit like a real LED in its printed green (FaceGlow): hot core, spill, dark when shut.
            let open = meter.outputDecibels > -75 && meter.gainReductionDecibels < 1
            let d = r * size.width * 2
            let rh = r * 2 * size.width / max(1, size.height)
            FaceGlow(on: open, tint: ApprovedFaces.lampTint(image: image, key: "gateLamp#\(c.x)#\(c.y)",
                                                            rect: CGRect(x: c.x - r, y: c.y - rh / 2, width: r * 2, height: rh)) ?? LampTint(r: 0.35, g: 1, b: 0.45),
                     size: CGSize(width: d, height: d), cornerRadius: d / 2, printedLit: true)
                .position(p(c))
        case .steps(let points, let lit, let unlit, let s):
            // Only the keys follow the song position (the face around them doesn't redraw).
            TransportReader(clock.position) { _ in stepsView(points: points, lit: lit, unlit: unlit, keySize: s * size.width) }
        case .noteWindow(let r, let dark):
            noteWindow(rect(r), dark: dark)
        case .scope(let r):
            ScopeScreen500(instanceID: instanceID, rect: rect(r),
                           mode: session.live(instance: instanceID, parameter: "scope.mode"),
                           gain: session.live(instance: instanceID, parameter: "scope.gain"))
        case .rotors(let rotors):
            if !vinylMode {
                RotorsView500(instanceID: instanceID, rotors: rotors, image: image, size: size, meter: meter)
            }
        case .modScope(let r):
            ModScope500(instanceID: instanceID, rect: rect(r), meter: meter)
        case .lcdText(let r, let tint):
            LCDText500(rect: rect(r), tint: tint, meter: meter)
        case .lcdFormat, .algoLCD, .paramText, .vowelLetter, .readoutKeys, .stepLEDs, .fmScope, .reverseScope,
             .reflectionScope, .correlationBar, .rotaryHorn, .shake:
            FaceExtra2View(extra: extra, instanceID: instanceID, image: image, size: size, meter: meter)
        case .vinyl(_, let c, let r):
            if vinylMode {
                VinylView500(instanceID: instanceID, image: image, center: p(c), radius: r * size.width, size: size, meter: meter)
            }
        }
    }

    // PULSE FX: 16 printed keys. Each is redrawn from the art's own lit or unlit key, lit by
    // the real pattern, with the current step (song position at the RATE division) brightest.
    @ViewBuilder private func stepsView(points: [CGPoint], lit: CGPoint, unlit: CGPoint, keySize: CGFloat) -> some View {
        let spec = EffectCatalog.descriptor(for: "danger.pulsefx")?.spec("pulse.pattern")
        let pi = Int(v("pulse.pattern").rounded())
        let pattern = Array(spec.flatMap { $0.stepNames.indices.contains(pi) ? $0.stepNames[pi] : nil } ?? "X.X.")
        let isRandom = pattern.count > 4
        let rateSpec = EffectCatalog.descriptor(for: "danger.pulsefx")?.spec("pulse.sync")
        let ri = Int(v("pulse.sync").rounded())
        let rateName = rateSpec.flatMap { $0.stepNames.indices.contains(ri) ? $0.stepNames[ri] : nil } ?? "1/16"
        let division = syncDivisions.first { $0.0 == rateName }?.1 ?? 0.25
        // Playing: the song position. Stopped: the gate keeps time on its own clock and reports
        // the step it is on (its readout), so the keys keep walking like the hardware.
        // The song position comes from the clock's small box, so only these keys redraw as it moves.
        TransportReader(clock.position) { t in
        let step = t.playing ? Int(floor(max(0, t.positionBeats) / max(division, 0.03125))) % 16
                             : min(15, max(0, Int(meter.readout.rounded())))
        ForEach(Array(points.enumerated()), id: \.offset) { i, pt in
            let on = isRandom ? (i % 3 != 1) : pattern[i % pattern.count] == "X"
            let src = p(on ? lit : unlit), dst = p(pt)
            Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
                .mask(Rectangle().frame(width: keySize, height: keySize).position(src))
                .offset(x: dst.x - src.x, y: dst.y - src.y)
                .brightness(on && i == step ? 0.18 : (on && step >= 0 ? -0.08 : 0))
                .allowsHitTesting(false)
            // The step playing now throws real light (the art's lit key is the lens).
            FaceGlow(on: on && i == step, tint: .amber, size: CGSize(width: keySize * 0.8, height: keySize * 0.8),
                     cornerRadius: keySize * 0.12, printedLit: false, intensity: 0.7)
                .position(dst)
        }
        }
    }

    // TUNE: the detected note in the dark glass. TUNER: note and octave in the cream window.
    @ViewBuilder private func noteWindow(_ r: CGRect, dark: Bool) -> some View {
        let hz = meter.detectedHz, ref = meter.referenceHz > 0 ? meter.referenceHz : 440
        let midi = hz > 0 ? Int((69 + 12 * log2(hz / ref)).rounded()) : -1
        let name = midi >= 0 ? MusicalKey.noteNames[((midi % 12) + 12) % 12] : "—"
        let octave = midi >= 0 ? "\(midi / 12 - 1)" : ""
        ZStack {
            if dark {
                RoundedRectangle(cornerRadius: r.height * 0.06).fill(Color(red: 0.02, green: 0.03, blue: 0.04))
                HStack(alignment: .firstTextBaseline, spacing: r.width * 0.02) {
                    Text(name).font(.system(size: r.height * 0.62, weight: .medium, design: .rounded))
                    Text(octave).font(.system(size: r.height * 0.62, weight: .medium, design: .rounded))
                }
                .foregroundStyle(Color(red: 0.62, green: 0.88, blue: 1.0).opacity(hz > 0 ? 1 : 0.35))
                .shadow(color: Color(red: 0.3, green: 0.75, blue: 1.0).opacity(0.8), radius: r.height * 0.05)
            } else {
                RoundedRectangle(cornerRadius: r.height * 0.06).fill(LinearGradient(colors: [Color(red: 0.97, green: 0.90, blue: 0.74), Color(red: 0.93, green: 0.84, blue: 0.66)], startPoint: .top, endPoint: .bottom))
                HStack(alignment: .lastTextBaseline, spacing: r.width * 0.02) {
                    Text(name).font(.system(size: r.height * 0.78, weight: .heavy))
                    Text(octave).font(.system(size: r.height * 0.48, weight: .bold))
                }
                .foregroundStyle(Color(red: 0.06, green: 0.12, blue: 0.30).opacity(hz > 0 ? 1 : 0.3))
            }
        }
        .frame(width: r.width, height: r.height)
        .position(x: r.midX, y: r.midY)
        .allowsHitTesting(false)
    }
}

// MARK: SCOPE screen (graticule + live trace from the module's buffer)

struct ScopeScreen500: View {
    let instanceID: UUID
    let rect: CGRect
    /// The VIEW and GAIN knobs' live values, watched here so turning VIEW redraws the screen
    /// at once (the face around it doesn't redraw for a knob).
    @ObservedObject var mode: ParameterLive
    @ObservedObject var gain: ParameterLive
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var scratch = ScopeScratch()

    var body: some View {
        let module = session.engine.uiSnapshot?.slot(instanceID)?.processor as? ScopeModule
        let green = Color(red: 0.45, green: 1.0, blue: 0.85)
        let view = Int(mode.value.rounded())
        let g = Float(pow(10, gain.value / 20))
        // Redrawn every display frame while the trace moves (also while stopped: a live input or a
        // held note still moves it), straight from what the module captured; rests on a flat trace.
        RestingTimeline(minimumInterval: 1.0 / 60, moving: { scratch.moving(module) }) { _ in
            Canvas { ctx, sz in
                let a = scratch.refresh(from: module)
                // Phosphor glass (covers the art's demo trace), then the graticule.
                ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: sz), cornerRadius: sz.width * 0.02),
                         with: .linearGradient(Gradient(colors: [Color(red: 0.03, green: 0.13, blue: 0.11), Color(red: 0.02, green: 0.09, blue: 0.08)]),
                                               startPoint: .zero, endPoint: CGPoint(x: 0, y: sz.height)))
                if view == 2 {
                    // Lissajous graticule: the mono (vertical) and side (horizontal) axes and the
                    // L / R diagonals, like a goniometer.
                    let c = CGPoint(x: sz.width / 2, y: sz.height / 2), r = min(sz.width, sz.height) * 0.45
                    for (dx, dy, o) in [(0.0, 1.0, 0.28), (1.0, 0.0, 0.28), (0.7071, 0.7071, 0.14), (-0.7071, 0.7071, 0.14)] {
                        ctx.stroke(Path { $0.move(to: CGPoint(x: c.x - CGFloat(dx) * r, y: c.y - CGFloat(dy) * r)); $0.addLine(to: CGPoint(x: c.x + CGFloat(dx) * r, y: c.y + CGFloat(dy) * r)) },
                                   with: .color(green.opacity(o)), lineWidth: 0.7)
                    }
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(green.opacity(0.12)), lineWidth: 0.7)
                    let font = Font.system(size: max(7, sz.height * 0.06), weight: .bold, design: .monospaced)
                    ctx.draw(Text("L").font(font).foregroundColor(green.opacity(0.5)), at: CGPoint(x: c.x - r * 0.72, y: c.y - r * 0.78))
                    ctx.draw(Text("R").font(font).foregroundColor(green.opacity(0.5)), at: CGPoint(x: c.x + r * 0.72, y: c.y - r * 0.78))
                } else {
                    for k in 1..<10 {
                        let x = sz.width * CGFloat(k) / 10
                        ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: sz.height)) }, with: .color(green.opacity(k == 5 ? 0.28 : 0.12)), lineWidth: 0.7)
                    }
                    for k in 1..<8 {
                        let y = sz.height * CGFloat(k) / 8
                        ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: sz.width, y: y)) }, with: .color(green.opacity(k == 4 ? 0.28 : 0.12)), lineWidth: 0.7)
                    }
                }
                guard module != nil else { return }
                switch view {
                case 2:
                    ScopeLissajous.draw(a, gain: g, in: &ctx, size: sz, color: green)
                case 1:   // spectrum: 64 log bands from a light DFT
                    var path = Path()
                    let bands = ScopeScreen500.bands(a, sampleRate: clock.transport.sampleRate)
                    let w = sz.width / CGFloat(bands.count)
                    for (i, m) in bands.enumerated() {
                        let db = max(-60, 20 * log10(Double(m * g) + 1e-6))
                        let h = CGFloat((db + 60) / 60) * sz.height
                        path.addRect(CGRect(x: CGFloat(i) * w + 1, y: sz.height - h, width: max(1, w - 2), height: h))
                    }
                    ctx.fill(path, with: .color(green.opacity(0.8)))
                default:  // waveform, triggered on a rising zero crossing
                    var path = Path()
                    var start = 0
                    for i in 1..<(a.count / 4) where a[i - 1] <= 0 && a[i] > 0 { start = i; break }
                    let n = a.count - start
                    for i in 0..<n {
                        let x = CGFloat(i) / CGFloat(max(1, n - 1)) * sz.width
                        let y = sz.height / 2 - CGFloat(max(-1, min(1, a[start + i] * g))) * sz.height * 0.46
                        if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    ctx.stroke(path, with: .color(green.opacity(0.35)), lineWidth: 5)
                    ctx.stroke(path, with: .color(green), lineWidth: 1.6)
                }
            }
        }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
        .allowsHitTesting(false)
    }

    static func bands(_ a: [Float], sampleRate: Double) -> [Float] {
        let n = 1024, offset = a.count - n
        var out = [Float](repeating: 0, count: 64)
        let fMin = 40.0, fMax = min(sampleRate / 2, 18000)
        for k in 0..<64 {
            let f = fMin * pow(fMax / fMin, Double(k) / 63)
            let w = Float(2 * Double.pi * f / sampleRate)
            var re: Float = 0, im: Float = 0
            var i = 0
            while i < n {
                let s = a[offset + i] * Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n)))
                re += s * cosf(w * Float(i)); im -= s * sinf(w * Float(i))
                i += 2
            }
            out[k] = sqrtf(re * re + im * im) / Float(n / 4)
        }
        return out
    }
}

// MARK: Turning spools / reels (cut from the art, turned about their measured axles)

struct RotorsView500: View {
    let instanceID: UUID
    let rotors: [FaceRotor]
    let image: UIImage
    let size: CGSize
    @ObservedObject var meter: ModuleMeter
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    // Watches the display clock's small box only (UI/DisplayClock.swift), so only this view redraws.
    var body: some View { PlayStateReader(clock.state) { _ in clockedBody } }

    @ViewBuilder private var clockedBody: some View {
        // The machine runs while the song plays or audio is passing through the module.
        // A ROTARY SPEAKER's motor runs whether or not sound is passing.
        let running = (rotors.contains { $0.kind == .rotaryDrum } || clock.transport.playing || meter.outputDecibels > -70) && !clock.reduceMotion
        let speeds = rotors.map { speed(for: $0.kind) }
        MotionGate(running: running, reduce: clock.reduceMotion) { paused in
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused)) { tl in
            let now = tl.date.timeIntervalSinceReferenceDate
            ZStack(alignment: .topLeading) {
                ForEach(Array(rotors.enumerated()), id: \.offset) { i, r in
                    let angle = MotionPhase.of(instanceID, "rotor\(i)").advance(now: now, speed: speeds[i], target: running ? 1 : 0, tau: 0.5)
                    let c = CGPoint(x: r.center.x * size.width, y: r.center.y * size.height)
                    let rad = r.r * size.width
                    Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
                        .mask(Circle().frame(width: rad * 2, height: rad * 2).position(c))
                        .rotationEffect(.degrees(angle), anchor: UnitPoint(x: r.center.x, y: r.center.y))
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        }
        .allowsHitTesting(false)
    }

    /// Degrees per second from the module's real settings.
    private func speed(for kind: FaceRotor.Kind) -> Double {
        switch kind {
        case .tapeEchoSpool, .tapeEchoRoller:
            // Fixed head spacing: a shorter delay runs the tape faster.
            let sync = Int(session.live(instance: instanceID, parameter: "tape.sync").value.rounded())
            let ms = sync == 0 || !syncDivisions.indices.contains(sync)
                ? session.live(instance: instanceID, parameter: "tape.time").value
                : syncDivisions[sync].1 * 60000 / max(clock.transport.tempo, 1)
            let ips = 1.6 / max(ms / 1000, 0.02)
            let radius = kind == .tapeEchoSpool ? 1.0 : 0.25
            return ips / radius * 180 / .pi
        case .phonoRecord:
            // 33⅓, 45 or 78 turns a minute.
            let rpm = [33.33, 45, 78][max(0, min(2, Int(session.live(instance: instanceID, parameter: "phono.rpm").value.rounded())))]
            return rpm * 6
        case .cassetteSupply, .cassetteTakeUp:
            // 1⅞ ips: the full hub turns slower than the empty one; WOW makes the speed drift.
            let pack = kind == .cassetteSupply ? 0.85 : 0.6
            let wow = session.live(instance: instanceID, parameter: "tc.wow").value / 10
            return 1.875 / pack * 180 / .pi * (1 + wow * 0.03 * sin(Date().timeIntervalSinceReferenceDate * 2 * .pi * 0.6))
        case .readoutSpool, .readoutRoller:
            // The readout is the tape's speed (1 = 375 ms); the roller is a quarter the spool's size.
            return max(0, meter.readout) * 140 * (kind == .readoutRoller ? 4 : 1)
        case .rotaryDrum:
            // The drum runs a little behind the horn (the readout, in turns a second).
            return max(0, meter.readout) * 0.88 * 360
        case .reelSupply, .reelTakeUp:
            let ips = [7.5, 15, 30][max(0, min(2, Int(session.live(instance: instanceID, parameter: "reel.speed").value.rounded())))]
            let pack = kind == .reelSupply ? 4.0 : 2.6   // steady-state pack radii (in)
            let wow = session.live(instance: instanceID, parameter: "reel.wow").value / 100
            return ips / pack * 180 / .pi * (1 + wow * 0.02 * sin(Date().timeIntervalSinceReferenceDate * 2 * .pi * 0.55))
        }
    }
}

// MARK: VINYL record (label and inner grooves turn; tonearm and cartridge stay put)

struct VinylView500: View {
    let instanceID: UUID
    let image: UIImage
    let center: CGPoint
    let radius: CGFloat
    let size: CGSize
    @ObservedObject var meter: ModuleMeter
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    // Watches the display clock's small box only (UI/DisplayClock.swift), so only this view redraws.
    var body: some View { PlayStateReader(clock.state) { _ in clockedBody } }

    @ViewBuilder private var clockedBody: some View {
        let running = (clock.transport.playing || meter.outputDecibels > -70) && !clock.reduceMotion
        // SPEED keeps its own 7.5 / 15 / 30 choices; in VINYL mode they play the disc at 33⅓ / 45 / 78.
        let rpm = [33.333, 45, 78][max(0, min(2, Int(session.live(instance: instanceID, parameter: "reel.speed").value.rounded())))]
        MotionGate(running: running, reduce: clock.reduceMotion) { paused in
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused)) { tl in
            let angle = MotionPhase.of(instanceID, "vinyl").advance(now: tl.date.timeIntervalSinceReferenceDate, speed: rpm * 6, target: running ? 1 : 0, tau: 0.7)
            ZStack(alignment: .topLeading) {
                Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
                    .mask(Circle().frame(width: radius * 2, height: radius * 2).position(center))
                    .overlay(
                        // A small printed mark on the label so the turn reads.
                        Text("DANGER AUDIO").font(.system(size: radius * 0.085, weight: .heavy)).kerning(1)
                            .foregroundStyle(Color(red: 0.25, green: 0.22, blue: 0.18).opacity(0.65))
                            .position(x: center.x, y: center.y - radius * 0.42)
                    )
                    .rotationEffect(.degrees(angle), anchor: UnitPoint(x: center.x / size.width, y: center.y / size.height))
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        }
        .allowsHitTesting(false)
    }
}

/// The scope's capture, copied once per drawn frame (a reference, so a Canvas can refill it
/// without touching view state).
final class ScopeScratch {
    private(set) var a = [Float](repeating: 0, count: ScopeBuffer.size)
    /// The last refresh held nothing above -100 dB (a flat trace: the screen's redraw may rest).
    private(set) var quiet = true
    @discardableResult func refresh(from module: ScopeModule?) -> [Float] {
        module?.bufferA.copy(into: &a)
        quiet = a.withUnsafeBufferPointer { b in !b.contains { abs($0) > 1e-5 } }
        return a
    }
    /// For a resting screen: refreshes and says whether the trace moves.
    func moving(_ module: ScopeModule?) -> Bool { refresh(from: module); return !quiet }
}

/// LISSAJOUS (goniometer): each L, R pair is one point. Mono sits on the vertical line, wide
/// stereo spreads sideways, out-of-phase lies flat. Drawn in four age bands, oldest faint and
/// newest bright, like phosphor fading.
enum ScopeLissajous {
    /// The screen point for one pair, in a unit square centred on 0 (x = side, y = mid).
    static func point(l: Float, r: Float) -> (x: Float, y: Float) { ((l - r) * 0.70710678, (l + r) * 0.70710678) }

    static func draw(_ pairs: [Float], gain: Float, in ctx: inout GraphicsContext, size: CGSize, color: Color) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let r = min(size.width, size.height) * 0.45
        let count = pairs.count / 2
        let bands = 4, perBand = max(1, count / bands)
        for band in 0..<bands {
            var path = Path()
            let from = band * perBand, to = band == bands - 1 ? count : from + perBand
            for k in from..<to {
                let p = point(l: pairs[2 * k] * gain, r: pairs[2 * k + 1] * gain)
                let pt = CGPoint(x: c.x + CGFloat(max(-1.2, min(1.2, p.x))) * r, y: c.y - CGFloat(max(-1.2, min(1.2, p.y))) * r)
                if k == from { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            let age = Double(band + 1) / Double(bands)
            if band == bands - 1 { ctx.stroke(path, with: .color(color.opacity(0.3)), lineWidth: 4) }
            ctx.stroke(path, with: .color(color.opacity(0.2 + 0.8 * age)), lineWidth: band == bands - 1 ? 1.6 : 1)
        }
    }
}
