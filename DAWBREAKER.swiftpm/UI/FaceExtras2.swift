// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Live displays for the new lineup, part two
//
// Screens, LED rows, key lamps and moving mechanisms for the last 33 faces. As with the rest,
// each is driven only by real state: the module's readout (its telemetry) or its parameters.
// Motion integrates real time into a persistent phase (MotionPhase) and stops for Reduce Motion.

struct FaceExtra2View: View {
    let extra: FaceExtra
    let instanceID: UUID
    let image: UIImage
    let size: CGSize
    @ObservedObject var meter: ModuleMeter
    @EnvironmentObject var session: Session

    private func rect(_ r: CGRect) -> CGRect { CGRect(x: r.minX * size.width, y: r.minY * size.height, width: r.width * size.width, height: r.height * size.height) }
    private func p(_ x: CGPoint) -> CGPoint { CGPoint(x: x.x * size.width, y: x.y * size.height) }
    private func live(_ id: ParameterID) -> ParameterLive { session.live(instance: instanceID, parameter: id) }

    var body: some View {
        switch extra {
        case .lcdFormat(let r, let tint, let format):
            GlowText(text: String(format: format, meter.readout), rect: rect(r), tint: tint, alignment: .trailing)
        case .algoLCD(let r, let tint, let id):
            ParamWatch(live: live(id)) { v in
                GlowText(text: "\(FaceSpecs.stepName(id, v).padding(toLength: 8, withPad: " ", startingAt: 0))\(String(format: "%5.2f", meter.readout)) s",
                         rect: rect(r), tint: tint, alignment: .center)
            }
        case .paramText(let r, let tint, let id):
            if let ir = session.impulseName(instance: instanceID) {
                // CONVEROOM playing its own impulse response: its name, cut to fit the window.
                GlowText(text: ir.count > 16 ? String(ir.prefix(15)) + "…" : ir, rect: rect(r), tint: tint, alignment: .center, monospaced: false)
            } else {
                ParamWatch(live: live(id)) { v in
                    GlowText(text: FaceSpecs.stepName(id, v), rect: rect(r), tint: tint, alignment: .center, monospaced: false)
                        .animation(.easeOut(duration: 0.15), value: v)
                }
            }
        case .vowelLetter(let r, let tint):
            let i = min(4, max(0, Int(meter.readout.rounded())))
            GlowText(text: ["A", "E", "I", "O", "U"][i], rect: rect(r), tint: tint, alignment: .center)
        case .readoutKeys(let rects, let tint):
            ForEach(Array(rects.enumerated()), id: \.offset) { i, k in
                let near = max(0, 1 - abs(meter.readout - Double(i)))
                let kr = rect(k)
                FaceGlow(on: near > 0.05, tint: tint, size: kr.size, cornerRadius: min(kr.width, kr.height) * 0.16, printedLit: false, intensity: near)
                    .animation(.easeOut(duration: 0.08), value: near)
                    .position(x: kr.midX, y: kr.midY)
                    .allowsHitTesting(false)
            }
        case .stepLEDs(let points, let d):
            // The readout's whole part is the step, its fraction the gate (0.5 while open).
            let step = Int(max(0, meter.readout))
            let open = meter.readout - floor(meter.readout) >= 0.25
            let green = LampTint(r: 0.35, g: 1.0, b: 0.4)
            ForEach(Array(points.enumerated()), id: \.offset) { i, pt in
                let on = open && step % max(1, points.count) == i
                FaceGlow(on: on, tint: green, size: CGSize(width: d * size.width, height: d * size.width), cornerRadius: d * size.width / 2, printedLit: false)
                    .opacity(on ? 1 : 0)
                    .animation(on ? .easeOut(duration: 0.02) : .easeOut(duration: 0.12), value: on)
                    .position(p(pt))
                    .allowsHitTesting(false)
            }
        case .fmScope(let r):
            FMScope500(instanceID: instanceID, rect: rect(r), meter: meter)
        case .reverseScope(let r):
            ReverseScope500(instanceID: instanceID, rect: rect(r), meter: meter)
        case .reflectionScope(let r):
            ReflectionScope500(instanceID: instanceID, rect: rect(r))
        case .correlationBar(let r):
            CorrelationBar500(rect: rect(r), meter: meter)
        case .rotaryHorn(let r):
            RotaryHorn500(instanceID: instanceID, rect: rect(r), image: image, size: size, meter: meter)
        case .shake(let r, let amount):
            Shake500(instanceID: instanceID, rect: rect(r), amount: amount * size.width / 418, image: image, size: size, meter: meter)
        default:
            EmptyView()
        }
    }
}

/// Parameter names for stepped parameters, looked up once.
enum FaceSpecs {
    private static var cache: [String: [String]] = [:]
    static func stepName(_ id: ParameterID, _ value: Double) -> String {
        let names: [String]
        if let c = cache[id.rawValue] { names = c } else {
            names = EffectCatalog.loadable.lazy.compactMap { $0.spec(id) }.first?.stepNames ?? []
            cache[id.rawValue] = names
        }
        let i = Int(value.rounded())
        return names.indices.contains(i) ? names[i] : ""
    }
}

/// Re-renders when one parameter changes.
private struct ParamWatch<Content: View>: View {
    @ObservedObject var live: ParameterLive
    let content: (Double) -> Content
    var body: some View { content(live.value) }
}

/// Lit segment text in a display window, with the glow of a real LED / VFD.
private struct GlowText: View {
    let text: String
    let rect: CGRect
    let tint: LampTint
    var alignment: Alignment = .center
    var monospaced = true
    var body: some View {
        Text(text)
            .font(.system(size: rect.height * 0.62, weight: .semibold, design: monospaced ? .monospaced : .default))
            .lineLimit(1).minimumScaleFactor(0.4)
            .foregroundStyle(tint.hot)
            .shadow(color: tint.color.opacity(0.95), radius: 2)
            .shadow(color: tint.color.opacity(0.6), radius: 6)
            .frame(width: rect.width * 0.9, height: rect.height, alignment: alignment)
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)
    }
}

// MARK: FM MODULATION's screen

/// The carrier's swing on the audio: its WAVE, cycles across the screen from CARRIER, height from
/// INDEX, drifting at MOD RATE.
struct FMScope500: View {
    let instanceID: UUID
    let rect: CGRect
    let meter: ModuleMeter
    @EnvironmentObject var session: Session
    private func v(_ id: ParameterID) -> Double { session.live(instance: instanceID, parameter: id).value }

    private static func shape(_ ph: Double, _ wave: Int) -> Double {
        let f = ph - floor(ph)
        switch wave {
        case 1: return f < 0.5 ? f * 4 - 1 : 3 - f * 4
        case 2: return tanh(sin(2 * .pi * f) * 8)
        case 3: return 2 * f - 1
        default: return sin(2 * .pi * f)
        }
    }

    var body: some View {
        let cycles = min(10, max(1, log2(max(v("fm.carrier"), 20) / 20) * 1.3))
        let height = min(1, v("fm.index") / 10) * 0.42
        let wave = Int(v("fm.wave").rounded())
        let rate = v("fm.modrate")
        let amber = Color(red: 1.0, green: 0.62, blue: 0.2)
        // Moves while sound passes the module or the song plays; still at rest (SignalMotionGate).
        SignalMotionGate(meter: meter) { paused, _ in
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate * min(rate, 4)
            Path { p in
                let n = 180
                for i in 0...n {
                    let x = Double(i) / Double(n)
                    let y = Self.shape(x * cycles + t, wave) * height
                    let pt = CGPoint(x: rect.minX + CGFloat(x) * rect.width, y: rect.midY - CGFloat(y) * rect.height)
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
            }
            .stroke(amber, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
            .shadow(color: amber.opacity(0.8), radius: 3)
        }
        }
        .allowsHitTesting(false)
    }
}

// MARK: REVERSE's screen

/// The current window: its fade-in / fade-out shape (CROSSFADE) and the play head running
/// backwards through it (the readout). FREEZE turns the trace white-hot.
struct ReverseScope500: View {
    let instanceID: UUID
    let rect: CGRect
    @ObservedObject var meter: ModuleMeter
    @EnvironmentObject var session: Session
    private func v(_ id: ParameterID) -> Double { session.live(instance: instanceID, parameter: id).value }

    var body: some View {
        let fade = max(0.02, v("rv.crossfade") / 100 * 0.5)
        let frozen = v("rv.freeze") >= 0.5
        let violet = frozen ? Color(red: 0.95, green: 0.85, blue: 1.0) : Color(red: 0.78, green: 0.45, blue: 1.0)
        let inset = rect.insetBy(dx: rect.width * 0.05, dy: rect.height * 0.18)
        let head = inset.maxX - CGFloat(min(1, max(0, meter.readout))) * inset.width
        ZStack {
            Path { p in
                p.move(to: CGPoint(x: inset.minX, y: inset.maxY))
                p.addLine(to: CGPoint(x: inset.minX + inset.width * CGFloat(fade), y: inset.minY))
                p.addLine(to: CGPoint(x: inset.maxX - inset.width * CGFloat(fade), y: inset.minY))
                p.addLine(to: CGPoint(x: inset.maxX, y: inset.maxY))
            }
            .stroke(violet.opacity(0.55), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
            Rectangle().fill(violet).frame(width: 2, height: inset.height * 1.1)
                .shadow(color: violet, radius: 4)
                .position(x: head, y: inset.midY)
        }
        .allowsHitTesting(false)
    }
}

// MARK: DIRECT's screen

/// The direct sound and the two reflections as spikes: where they land (DELAY L / R), how loud
/// (LEVEL L / R), the right one flipped by POLARITY and following the left with LINK.
struct ReflectionScope500: View {
    let instanceID: UUID
    let rect: CGRect
    @EnvironmentObject var session: Session
    private func v(_ id: ParameterID) -> Double { session.live(instance: instanceID, parameter: id).value }

    var body: some View {
        let link = v("di.link") >= 0.5
        let dl = v("di.delayl") / 100, dr = (link ? v("di.delayl") : v("di.delayr")) / 100
        let ll = lvl(v("di.levell")), lr = lvl(link ? v("di.levell") : v("di.levelr"))
        let flip = v("di.polarity") >= 0.5 ? -1.0 : 1.0
        let green = Color(red: 0.45, green: 1.0, blue: 0.6), amber = Color(red: 1.0, green: 0.7, blue: 0.3)
        let base = rect.midY, h = rect.height * 0.4
        let x0 = rect.minX + rect.width * 0.06, w = rect.width * 0.88
        ZStack {
            Path { p in p.move(to: CGPoint(x: x0, y: base)); p.addLine(to: CGPoint(x: x0 + w, y: base)) }
                .stroke(green.opacity(0.3), lineWidth: 1)
            spike(x: x0, height: h, color: green)
            spike(x: x0 + w * CGFloat(dl), height: h * CGFloat(ll) * 0.9, color: green)
            spike(x: x0 + w * CGFloat(dr) + 2, height: h * CGFloat(lr * flip) * 0.9, color: amber)
        }
        .animation(.easeOut(duration: 0.12), value: dl + dr + ll + lr + flip)
        .allowsHitTesting(false)
    }
    private func lvl(_ db: Double) -> Double { db <= -59.5 ? 0 : min(1.2, pow(10, db / 20)) }
    private func spike(x: CGFloat, height: CGFloat, color: Color) -> some View {
        Path { p in p.move(to: CGPoint(x: x, y: rect.midY)); p.addLine(to: CGPoint(x: x, y: rect.midY - height)) }
            .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .shadow(color: color.opacity(0.9), radius: 3)
    }
}

// MARK: STEREO IMAGER's correlation bar

/// A glowing marker at the correlation (−1 … +1, the readout), with a glide like a real meter.
struct CorrelationBar500: View {
    let rect: CGRect
    @ObservedObject var meter: ModuleMeter
    var body: some View {
        let c = min(1, max(-1, meter.readout))
        let x = rect.minX + CGFloat((c + 1) / 2) * rect.width
        let cyan = Color(red: 0.3, green: 0.95, blue: 1.0)
        let mid = rect.midX
        ZStack(alignment: .topLeading) {
            Rectangle().fill(cyan.opacity(0.35))
                .frame(width: abs(x - mid), height: rect.height * 0.18)
                .position(x: (x + mid) / 2, y: rect.midY)
                .blur(radius: 2)
            Capsule().fill(Color.white)
                .frame(width: 3, height: rect.height * 0.9)
                .shadow(color: cyan, radius: 4).shadow(color: cyan.opacity(0.7), radius: 8)
                .position(x: x, y: rect.midY)
        }
        .animation(.easeOut(duration: 0.25), value: c)
        .allowsHitTesting(false)
    }
}

// MARK: ROTARY SPEAKER's horn

/// The horn turning behind its grille: the mouth's shadow sweeps across the window and the
/// window brightens as the horn faces out, at the horn's real speed (the readout, turns a second).
struct RotaryHorn500: View {
    let instanceID: UUID
    let rect: CGRect
    let image: UIImage
    let size: CGSize
    @ObservedObject var meter: ModuleMeter
    @EnvironmentObject var clock: DisplayClock

    var body: some View {
        let hz = max(0, meter.readout)
        // A stopped motor (0 turns a second) leaves the horn where it is: no frames to draw.
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: clock.reduceMotion || hz <= 0)) { tl in
            let a = MotionPhase.of(instanceID, "horn").advance(now: tl.date.timeIntervalSinceReferenceDate, speed: hz * 360, target: 1, tau: 0.15) * .pi / 180
            let u = 0.5 + 0.42 * sin(a)
            let facing = cos(a)
            ZStack {
                Rectangle().fill(LinearGradient(stops: [
                    .init(color: .clear, location: max(0, u - 0.22)),
                    .init(color: .black.opacity(0.55), location: u),
                    .init(color: .clear, location: min(1, u + 0.22))], startPoint: .leading, endPoint: .trailing))
                Rectangle().fill(Color.white.opacity(max(0, facing) * 0.12)).blendMode(.screen)
            }
            .frame(width: rect.width, height: rect.height)
            .clipShape(RoundedRectangle(cornerRadius: rect.height * 0.12, style: .continuous))
            .position(x: rect.midX, y: rect.midY)
        }
        .allowsHitTesting(false)
    }
}

// MARK: SPRING REVERB's springs

/// The springs in the window shiver with what's in the tank (the readout, its level).
struct Shake500: View {
    let instanceID: UUID
    let rect: CGRect
    let amount: CGFloat
    let image: UIImage
    let size: CGSize
    @ObservedObject var meter: ModuleMeter
    @EnvironmentObject var clock: DisplayClock

    var body: some View {
        let level = min(1, max(0, meter.readout * 3))
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: clock.reduceMotion || level < 0.01)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let dx = amount * CGFloat(level) * CGFloat(sin(t * 2 * .pi * 11) * 0.7 + sin(t * 2 * .pi * 17.3) * 0.3)
            Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
                .offset(x: dx)
                .mask(Rectangle().frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY))
        }
        .allowsHitTesting(false)
    }
}
