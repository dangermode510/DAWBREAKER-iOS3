// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Live parts for the new lineup's faces
//
// Everything here is driven by real state only: the module's parameters, or its telemetry
// (output level per channel, gain reduction, readout).
//   lamps    — FaceLampSpec: the printed lamp, lit by what it means on that face (the module is
//              running, a key is in, the overload readout). Warms up fast and glows down slowly,
//              and a running lamp breathes a little with the signal.
//   LEDs     — FaceLEDArt: the face's own lit LED segments (cut from the lit panel) shown up to
//              the level, over a panel whose LEDs are dark.
//   levers   — FaceToggleLeverView: a bat lever thrown along its printed line (flipped over its
//              nut), a 3-position centre pointing straight out, or a lever drawn leaning over a
//              printed straight-out one.

extension LampTint {
    /// A red BYPASS cap lit from behind.
    static let bypassRed = LampTint(r: 1.0, g: 0.22, b: 0.16)
}

struct FaceLampSpec {
    enum Source {
        /// Lit while the module runs (its BYPASS is off).
        case active(ParameterID)
        /// Lit while this toggle is on.
        case param(ParameterID)
        /// Lit while the module's readout is above 0 (CHORUS-1's OVERLOAD).
        case readoutPositive
        /// A pilot jewel: always lit.
        case always
        /// Lit while the readout is below 0 (FLANGER's R lamp: the other half of the sweep).
        case readoutNegative
        /// Brightness follows the readout from `lo` (dark) to `hi` (full): an opto bulb, an envelope.
        case readoutLevel(lo: Double, hi: Double)
        /// Lit while a parameter is at or above this value (MULTI CHORUS's voice lamps).
        case paramAtLeast(ParameterID, Double)
        /// Flashes once per period of the readout × `scale` seconds (a TAP lamp at the delay time).
        case readoutBlink(scale: Double)
    }
    let point: CGPoint
    /// Lens diameter, as a fraction of the face width.
    let d: CGFloat
    let source: Source
}

struct FaceLEDArt {
    enum Source {
        case output(minDB: Double, maxDB: Double)
        case gainReduction(maxDB: Double)
        /// Output level scaled by how hard a band is driven (SAT-X's three band bars).
        case drivenOutput(ParameterID, minDB: Double, maxDB: Double)
    }
    let rect: CGRect
    /// 0 = continuous; otherwise the level snaps to whole segments.
    let segments: Int
    let vertical: Bool
    /// Lights from the top (a gain-reduction column) instead of from the bottom / left.
    let fromTop: Bool
    let source: Source
}

/// A needle shown only on one step of a parameter (BLACK 76's METER keys).
struct FaceNeedleGate: View {
    let needle: FaceNeedle
    @ObservedObject var live: ParameterLive
    @ObservedObject var meter: ModuleMeter
    let size: CGSize
    var body: some View {
        let on = Int(live.value.rounded()) == (needle.showWhen?.step ?? 0)
        FaceNeedleView(needle: needle, meter: meter, size: size)
            .opacity(on ? 1 : 0)
            .animation(.easeInOut(duration: 0.12), value: on)
    }
}

struct FaceLampSpecView: View {
    let lamp: FaceLampSpec
    let instanceID: UUID
    @ObservedObject var meter: ModuleMeter
    let size: CGSize
    let image: UIImage?
    let imageName: String
    /// The Series500 3D lens registered on this lamp (drawn instead of the glow over the art).
    var s5: Series500Lamp? = nil
    @EnvironmentObject var session: Session

    var body: some View {
        switch lamp.source {
        case .active(let id): Watch(live: session.live(instance: instanceID, parameter: id)) { glow(on: $0 < 0.5, breathe: true) }
        case .param(let id): Watch(live: session.live(instance: instanceID, parameter: id)) { glow(on: $0 >= 0.5, breathe: false) }
        case .readoutPositive: glow(on: meter.readout > 0, breathe: false)
        case .always: glow(on: true, breathe: false)
        case .readoutNegative: glow(on: meter.readout < 0, breathe: false)
        case .readoutLevel(let lo, let hi):
            let t = min(1, max(0, (meter.readout - lo) / max(1e-6, hi - lo)))
            glow(on: t > 0.04, breathe: false, intensity: 0.25 + 0.75 * t)
        case .paramAtLeast(let id, let v): Watch(live: session.live(instance: instanceID, parameter: id)) { glow(on: $0 >= v - 0.001, breathe: false) }
        case .readoutBlink(let scale):
            BlinkClock(period: meter.readout * scale) { glow(on: $0, breathe: false) }
        }
    }

    private func glow(on: Bool, breathe: Bool, intensity: Double = 1) -> some View {
        let d = lamp.d * size.width
        // A running lamp is a touch brighter with signal through it, like a lamp on the same supply.
        let level = min(1, max(0, (meter.outputDecibels + 50) / 50))
        return Group {
            if let s5, let asset = Series500Registration.assets[s5.asset] {
                Series500LampView(lamp: s5, asset: asset, on: on, intensity: (breathe ? 0.85 + 0.15 * level : 1) * intensity,
                                  faceWidth: size.width, center: CGPoint(x: lamp.point.x * size.width, y: lamp.point.y * size.height))
            } else {
                glowArt(on: on, breathe: breathe, intensity: intensity, level: level, d: d)
            }
        }
    }

    private func glowArt(on: Bool, breathe: Bool, intensity: Double, level: Double, d: CGFloat) -> some View {
        FaceGlow(on: on, tint: tint, size: CGSize(width: d, height: d), cornerRadius: d / 2, printedLit: true,
                        intensity: (breathe ? 0.78 + 0.22 * level : 1) * intensity)
            .animation(.easeOut(duration: 0.12), value: level)
            .position(x: lamp.point.x * size.width, y: lamp.point.y * size.height)
    }

    private var tint: LampTint {
        guard let image else { return .amber }
        let rw = Double(lamp.d) * 0.7, rh = rw * Double(size.width / max(1, size.height))
        let r = CGRect(x: lamp.point.x - rw / 2, y: lamp.point.y - rh / 2, width: rw, height: rh)
        return ApprovedFaces.lampTint(image: image, key: "\(imageName)#lampspec#\(lamp.point.x)#\(lamp.point.y)", rect: r) ?? .amber
    }

    /// Re-renders when one parameter changes.
    private struct Watch<Content: View>: View {
        @ObservedObject var live: ParameterLive
        let content: (Double) -> Content
        var body: some View { content(live.value) }
    }

    /// On for the first quarter of each `period` seconds (wall clock), like a tempo LED.
    private struct BlinkClock<Content: View>: View {
        let period: Double
        let content: (Bool) -> Content
        @EnvironmentObject var clock: DisplayClock
        var body: some View {
            // Redraws only at the lamp's own on and off edges (was 30 times a second).
            TimelineView(BlinkEdges(period: period, running: !clock.reduceMotion && period >= 0.02)) { tl in
                let t = tl.date.timeIntervalSinceReferenceDate
                let p = max(0.02, period)
                content(period >= 0.02 && t.truncatingRemainder(dividingBy: p) < BlinkEdges.onTime(p))
            }
        }
    }

    /// The dates a blink lamp changes: each period's start (on) and `onTime` later (off), a
    /// millisecond past each edge so the redraw lands on the new side of it.
    private struct BlinkEdges: TimelineSchedule {
        let period: Double
        let running: Bool
        static func onTime(_ p: Double) -> Double { min(0.12, p * 0.25) }

        func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
            var first: Date? = start
            guard running else { return AnyIterator { defer { first = nil }; return first } }
            let p = max(0.02, period), on = BlinkEdges.onTime(p), nudge = 0.001
            let t0 = start.timeIntervalSinceReferenceDate
            var k = (t0 / p).rounded(.down)
            // Next edge after `start`: this period's off edge, or the next period's on edge.
            var offNext = t0 < k * p + on + nudge
            return AnyIterator {
                if let f = first { first = nil; return f }
                let edge = offNext ? k * p + on + nudge : (k + 1) * p + nudge
                if !offNext { k += 1 }
                offNext.toggle()
                return Date(timeIntervalSinceReferenceDate: edge)
            }
        }
    }
}

struct FaceLEDArtView: View {
    let art: FaceLEDArt
    let instanceID: UUID
    let lit: UIImage?
    @ObservedObject var meter: ModuleMeter
    let size: CGSize
    @EnvironmentObject var session: Session

    var body: some View {
        if let lit {
            switch art.source {
            case .drivenOutput(let id, _, _):
                Driven(live: session.live(instance: instanceID, parameter: id)) { drive in bar(lit: lit, drive: drive) }
            default:
                bar(lit: lit, drive: 10)
            }
        }
    }

    private func level(drive: Double) -> Double {
        switch art.source {
        case .output(let lo, let hi):
            return (meter.outputDecibels - lo) / (hi - lo)
        case .gainReduction(let maxDB):
            return meter.gainReductionDecibels / maxDB
        case .drivenOutput(_, let lo, let hi):
            return (meter.outputDecibels - lo) / (hi - lo) * (0.35 + 0.65 * drive / 10)
        }
    }

    private func bar(lit: UIImage, drive: Double) -> some View {
        var t = min(1, max(0, level(drive: drive)))
        if art.segments > 0 { t = (t * Double(art.segments)).rounded(.down) / Double(art.segments) }
        let r = CGRect(x: art.rect.minX * size.width, y: art.rect.minY * size.height,
                       width: art.rect.width * size.width, height: art.rect.height * size.height)
        let shown: CGRect = {
            if art.vertical {
                let h = r.height * CGFloat(t)
                return CGRect(x: r.minX, y: art.fromTop ? r.minY : r.maxY - h, width: r.width, height: h)
            }
            return CGRect(x: r.minX, y: r.minY, width: r.width * CGFloat(t), height: r.height)
        }()
        return Image(uiImage: lit).resizable().frame(width: size.width, height: size.height)
            .mask(Rectangle().frame(width: max(0, shown.width), height: max(0, shown.height)).position(x: shown.midX, y: shown.midY))
            .animation(.linear(duration: 0.05), value: t)
            .allowsHitTesting(false)
    }

    private struct Driven<Content: View>: View {
        @ObservedObject var live: ParameterLive
        let content: (Double) -> Content
        var body: some View { content(live.value) }
    }
}

/// A printed bat lever thrown along its own line. Tap: next position. Drag along the line: the
/// lever goes the way it is pushed.
struct FaceToggleLeverView: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    let toggle: FaceToggle
    let spec: ParameterSpec
    @ObservedObject var live: ParameterLive
    let image: UIImage
    let size: CGSize
    let set: (Double) -> Void

    private var poses: [FaceTogglePose] { toggle.poses ?? [.printed] }
    private var count: Int { toggle.radio != nil ? 2 : max(1, min(poses.count, max(1, spec.stepNames.count))) }
    /// A radio lever shows its second pose while the parameter is on its step.
    private var index: Int {
        if let r = toggle.radio { return Int(live.value.rounded()) == r ? 1 : 0 }
        return min(count - 1, max(0, Int(live.value.rounded())))
    }
    /// What choosing pose `i` sets the parameter to.
    private func value(for i: Int) -> Double {
        if let r = toggle.radio { return i == 1 ? Double(r) : live.value }
        return Double(i)
    }

    /// Where along the throw line each pose puts the ball: −1 = up / left, +1 = down / right.
    private func place(_ p: FaceTogglePose) -> Double {
        switch p {
        case .printed: return printedSign
        case .flipped: return -printedSign
        case .centre: return 0
        case .lean(let a):
            let rad = a * .pi / 180
            return toggle.axis == .vertical ? -cos(rad) : sin(rad)
        }
    }
    private var printedSign: Double { toggle.printedToward }

    var body: some View {
        let c = CGPoint(x: toggle.x * size.width, y: toggle.y * size.height)
        let r = toggle.r * size.width
        let pose = poses[index]
        let leanAngle: Double? = { if case .lean(let a) = pose { return a }; return nil }()
        let flip: CGFloat = pose == .flipped ? -1 : 1
        let anchor = UnitPoint(x: toggle.x, y: toggle.y)
        let solid = max(0, min(1, 1 - toggle.feather))
        let disc = Circle()
            .fill(RadialGradient(gradient: Gradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: solid),
                                                            .init(color: .clear, location: 1)]),
                                 center: .center, startRadius: 0, endRadius: r))
            .frame(width: r * 2, height: r * 2).position(c)
        ZStack(alignment: .topLeading) {
            // The printed lever and nut, mirrored over the nut to the other end of the throw. The
            // spring passes the lever through centre on the way, like a real bat snapping over.
            Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
                .mask(disc)
                .scaleEffect(x: toggle.axis == .horizontal ? flip : 1, y: toggle.axis == .vertical ? flip : 1, anchor: anchor)
                .animation(FaceMotion.lever, value: flip)
            if pose == .centre {
                // Centre: the printed lever's half covered with the bare nut from the other half,
                // and the ball seen end-on.
                let half = CGSize(width: toggle.axis == .vertical ? r * 2 : r, height: toggle.axis == .vertical ? r : r * 2)
                let toward = printedSign < 0 ? -r / 2 : r / 2
                Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
                    .mask(disc)
                    .scaleEffect(x: toggle.axis == .horizontal ? -1 : 1, y: toggle.axis == .vertical ? -1 : 1, anchor: anchor)
                    .mask(Rectangle().frame(width: half.width, height: half.height)
                        .position(x: c.x + (toggle.axis == .horizontal ? toward : 0), y: c.y + (toggle.axis == .vertical ? toward : 0)))
                LeverBall(radius: r * 0.24).position(c)
            }
            if let a = leanAngle {
                DrawnLever(angle: a, r: r).position(c)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .animation(FaceMotion.lever, value: index)
        .allowsHitTesting(false)
        Circle().fill(Color.white.opacity(0.001)).frame(width: max(44, r * 2), height: max(44, r * 2)).position(c)
            .onTapGesture { if toggle.radio != nil { set(value(for: 1)) } else { set(Double((index + 1) % count)) } }
            .gesture(DragGesture(minimumDistance: 6).onChanged { g in _ = pressGate.admit(g.startLocation) }.onEnded { g in
                guard pressGate.end(g.startLocation) else { return }
                let along = toggle.axis == .vertical ? g.translation.height : g.translation.width
                let across = toggle.axis == .vertical ? g.translation.width : g.translation.height
                guard abs(along) > abs(across) else { return }
                let here = place(pose)
                let ahead = (0..<count).filter { along > 0 ? place(poses[$0]) > here + 0.01 : place(poses[$0]) < here - 0.01 }
                if let next = ahead.min(by: { abs(place(poses[$0]) - here) < abs(place(poses[$1]) - here) }) {
                    let v = value(for: next)
                    if v != live.value { set(v) }
                }
            })
            .accessibilityElement().accessibilityLabel(spec.label).accessibilityValue(spec.formatted(live.value))
            .accessibilityAddTraits(.isButton)
    }
}

/// A chrome bat lever drawn over a printed straight-out one, leaning `angle` (0 = up, clockwise).
private struct DrawnLever: View {
    let angle: Double
    let r: CGFloat
    var body: some View {
        let L = r * 0.78, w = r * 0.2
        ZStack {
            Capsule().fill(Color.black.opacity(0.35)).frame(width: w, height: L)
                .offset(x: 2, y: -L / 2 + 3).blur(radius: 1.5)
            Capsule().fill(LinearGradient(colors: [Color(white: 0.42), Color(white: 0.95), Color(white: 0.5)], startPoint: .leading, endPoint: .trailing))
                .frame(width: w, height: L).offset(y: -L / 2)
            LeverBall(radius: r * 0.22).offset(y: -L)
        }
        .frame(width: r * 2, height: r * 2)
        .rotationEffect(.degrees(angle))
    }
}

private struct LeverBall: View {
    let radius: CGFloat
    var body: some View {
        Circle().fill(RadialGradient(colors: [.white, Color(white: 0.78), Color(white: 0.32)], center: UnitPoint(x: 0.36, y: 0.3),
                                     startRadius: 0, endRadius: radius * 1.1))
            .frame(width: radius * 2, height: radius * 2)
            .shadow(color: .black.opacity(0.45), radius: 1.5, x: 1, y: 2)
    }
}

/// AM MODULATION's screen: the gain the carrier puts on the audio, as a green trace. Its shape
/// comes from DEPTH, BIAS and AM / RING, the cycles across the screen from CARRIER, and it
/// drifts at the RATE sweep.
struct ModScope500: View {
    let instanceID: UUID
    let rect: CGRect
    let meter: ModuleMeter
    @EnvironmentObject var session: Session
    private func v(_ id: ParameterID) -> Double { session.live(instance: instanceID, parameter: id).value }

    var body: some View {
        let depth = v("am.depth") / 100, bias = v("am.bias") / 100, ring = v("am.mode") >= 0.5
        let cycles = min(12, max(1.5, log2(max(v("am.carrier"), 0.5) / 0.5) * 1.1))
        let rateHz = 0.05 * pow(200, v("am.rate") / 10)
        let green = Color(red: 0.35, green: 1.0, blue: 0.55)
        // Moves while sound passes the module or the song plays; still at rest (SignalMotionGate).
        SignalMotionGate(meter: meter) { paused, _ in
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate * rateHz
            Path { p in
                let n = 160
                for i in 0...n {
                    let x = Double(i) / Double(n)
                    let c = sin(2 * .pi * (x * cycles + t))
                    let u = bias + (1 - bias) * (c * 0.5 + 0.5)
                    let g = ring ? (1 - depth) + depth * c : 1 - depth * (1 - u)   // −1 … 1
                    let pt = CGPoint(x: rect.minX + CGFloat(x) * rect.width, y: rect.midY - CGFloat(g) * rect.height * 0.4)
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
            }
            .stroke(green, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
            .shadow(color: green.opacity(0.8), radius: 3)
        }
        }
        .allowsHitTesting(false)
    }
}

/// A numeric LCD over the printed window's ghost digits (DIGITAL DISTORTION's drive in dB).
struct LCDText500: View {
    let rect: CGRect
    let tint: LampTint
    @ObservedObject var meter: ModuleMeter
    var body: some View {
        Text(String(format: "%.1f", meter.readout))
            .font(.system(size: rect.height * 0.7, weight: .semibold, design: .monospaced))
            .foregroundStyle(tint.color)
            .shadow(color: tint.color.opacity(0.85), radius: 3)
            .frame(width: rect.width * 0.8, height: rect.height, alignment: .trailing)
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)
    }
}
