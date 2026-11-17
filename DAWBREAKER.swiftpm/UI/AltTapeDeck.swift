// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - The Alternate theme's tape deck (Projects page)
//
// 2026-11-06: the Alternate Projects page's tape look, with proper tape animations. The deck from
// the mockup, drawn here (no bitmap): two smoked reels with a brown tape pack showing through,
// guide rollers, the head block and the tape running between them, then the counter, the L / R
// VU meters and the transport underneath (UI/ProjectsView.swift lays those out).
//
// The animation follows the tape on the deck (Model/TapeDeck.swift), never a timer of its own:
// - the left (supply) pack shrinks and the right (take-up) pack grows with the tape's place;
// - both reels turn the way a real deck turns them, each at tape speed ÷ its pack radius, so
//   the near-empty reel spins fastest;
// - starting and stopping ease (the reels run up and coast down), a jump of the tape (to the
//   start, another song) shuttles the reels there and slows them down as they arrive;
// - the tape path moves (its highlights run from left to right) and the guide rollers turn;
// - while a song is being recorded onto its tape (rendering) the reels run and the take-up
//   pack fills with the render's progress.
// The frame clock runs only while something moves, the page is on screen and the app is
// active; with Reduce Motion on the packs still show the tape's place but nothing spins.

/// The pure numbers behind the reels (checked by the self-test).
enum TapeReelMath {
    /// Hub and full-pack radii, as fractions of the reel's flange radius.
    static let hub = 0.30
    static let full = 0.84

    /// Radius (in flange radii) of a pack holding `fraction` (0…1) of the tape. The wound area
    /// grows with the length of tape on it, so the radius follows a square root.
    static func packRadius(_ fraction: Double) -> Double {
        let f = min(1, max(0, fraction.isFinite ? fraction : 0))
        return (hub * hub + (full * full - hub * hub) * f).squareRoot()
    }

    /// Where a straight tape from `p` touches the circle (`c`, `r`): the tangent point on the
    /// left of the circle (`leftSide`) or on its right.
    static func tangent(from p: CGPoint, circle c: CGPoint, radius r: CGFloat, leftSide: Bool) -> CGPoint {
        let dx = Double(p.x - c.x), dy = Double(p.y - c.y), rr = Double(r)
        let d = (dx * dx + dy * dy).squareRoot()
        guard rr > 0, d > rr else { return CGPoint(x: c.x + (leftSide ? -r : r), y: c.y) }
        let base = atan2(dy, dx), a = acos(rr / d)
        let t1 = CGPoint(x: c.x + CGFloat(rr * cos(base + a)), y: c.y + CGFloat(rr * sin(base + a)))
        let t2 = CGPoint(x: c.x + CGFloat(rr * cos(base - a)), y: c.y + CGFloat(rr * sin(base - a)))
        return leftSide ? (t1.x < t2.x ? t1 : t2) : (t1.x > t2.x ? t1 : t2)
    }
}

/// The reels' motion, integrated frame by frame so nothing ever jumps.
final class ReelMotion {
    struct Input: Equatable {
        /// Tape running forward at play speed (playing, or recording the tape).
        var running: Bool
        /// Where the tape is, 0 (all on the left reel) … 1 (all on the right).
        var target: Double
        /// Length of the tape in seconds (how far a jump is, for the shuttle speed).
        var duration: Double
    }

    /// Play speed in inches per second, and a 10½" reel's flange radius in inches.
    static let ips = 7.5
    static let reelInches = 5.25
    /// The fastest shuttle (rewind / wind on), in multiples of play speed.
    static let maxShuttle = 8.0

    /// Where the packs are drawn (0…1, like `Input.target`).
    private(set) var shown: Double = 0
    /// Tape speed, 1 = play speed, negative = winding back.
    private(set) var speed: Double = 0
    private(set) var leftAngle: Double = 0
    private(set) var rightAngle: Double = 0
    /// The guide rollers' turn, and the tape path's highlight phase (0…1 of one dash period).
    private(set) var rollerAngle: Double = 0
    private(set) var tapePhase: Double = 0

    private var last: Date?
    private var primed = false
    private var restReported = false

    func isSettled(at target: Double) -> Bool { speed == 0 && abs(shown - target) < 0.0005 }

    /// True once each time the reels come to rest (the view then pauses its frame clock).
    func claimRest() -> Bool {
        if restReported { return false }
        restReported = true
        return true
    }

    /// Advance to `now`. `snap` (Reduce Motion, page hidden): the packs go straight to the
    /// tape's place and nothing turns.
    func step(_ now: Date, _ input: Input, snap: Bool = false) {
        let target = min(1, max(0, input.target.isFinite ? input.target : 0))
        defer { last = now }
        if !primed || snap {
            primed = true
            shown = target
            speed = 0
            return
        }
        guard let last else { return }
        let raw = now.timeIntervalSince(last)
        guard raw > 0 else { return }
        let dt = raw > 0.25 ? 1.0 / 60 : raw          // first frame after a pause
        let gap = target - shown
        let want: Double
        if abs(gap) > (input.running ? 0.05 : 0.0005) {
            // A jump: shuttle there, slowing down on arrival.
            let move = gap * min(1, dt * 3.5)
            shown += move
            let span = max(input.duration, 1)
            want = max(-Self.maxShuttle, min(Self.maxShuttle, move * span / dt))
        } else if input.running {
            shown += gap * min(1, dt * 8)               // the packs stay on the tape's place
            want = 1
        } else {
            shown = target
            want = 0
        }
        // Run-up, coast-down and shuttle time constants (seconds).
        let tc = want == 0 ? 0.32 : (abs(want) > 1.01 ? 0.12 : 0.22)
        speed = want + (speed - want) * exp(-dt / tc)
        if want == 0 && abs(speed) < 0.004 { speed = 0 }
        if !isSettled(at: target) { restReported = false }

        // Both reels turn anticlockwise playing forward (tape leaves the left reel on its left
        // side and climbs onto the right reel on its right side): ω = v / r.
        let v = speed * Self.ips
        let rL = TapeReelMath.packRadius(1 - shown) * Self.reelInches
        let rR = TapeReelMath.packRadius(shown) * Self.reelInches
        leftAngle = Self.wrap(leftAngle - v / rL * dt)
        rightAngle = Self.wrap(rightAngle - v / rR * dt)
        rollerAngle = Self.wrap(rollerAngle + v / 0.35 * dt)
        tapePhase = (tapePhase + v * dt / 0.75).truncatingRemainder(dividingBy: 1)
        if tapePhase < 0 { tapePhase += 1 }
    }

    private static func wrap(_ a: Double) -> Double {
        var x = a.truncatingRemainder(dividingBy: 2 * .pi)
        if x < 0 { x += 2 * .pi }
        return x
    }
}

/// The reels, rollers, head block and tape (the top of the deck), animated.
struct AltTapeReels: View {
    @ObservedObject var deck: TapeDeck
    @ObservedObject var position: TapePosition
    var isVisible: Bool

    @State private var motion = ReelMotion()
    @State private var rests = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var input: ReelMotion.Input {
        if case .threading(let p) = deck.status {
            return ReelMotion.Input(running: true, target: p, duration: max(position.duration, 1))
        }
        return ReelMotion.Input(running: deck.playing, target: position.progress, duration: position.duration)
    }

    var body: some View {
        let inp = input
        let still = reduceMotion || !isVisible || scenePhase != .active
        let paused = still || (!inp.running && motion.isSettled(at: inp.target))
        let _ = rests
        TimelineView(.animation(minimumInterval: nil, paused: paused)) { timeline in
            Canvas { ctx, size in
                motion.step(timeline.date, inp, snap: still)
                if !inp.running && motion.isSettled(at: inp.target) && motion.claimRest() {
                    DispatchQueue.main.async { rests &+= 1 }
                }
                TapeDeckArt.draw(in: ctx, size: size, motion: motion, recording: deck.isThreading)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Drawing the deck top. The deck face, screws, guide rollers, head block and the tape between
/// them are the mockup itself (`AltDeckPlate`, cut from the picture with the reels and the
/// climbing tape painted out); the reels, their packs and the climbing tape are drawn on it in
/// the picture's own places, sizes and colours (864 × 416 plate points), so at rest it reads
/// as the mockup and in motion everything that turns, turns.
enum TapeDeckArt {
    static let size = CGSize(width: 864, height: 416)
    static let leftReel = CGPoint(x: 204, y: 171)
    static let rightReel = CGPoint(x: 654, y: 171)
    static let reelRadius: CGFloat = 176
    static let leftGuide = CGPoint(x: 175.5, y: 372.5)
    static let rightGuide = CGPoint(x: 669.5, y: 372.5)
    static let guideRadius: CGFloat = 17
    /// The tape that is part of the picture: guide → head roller on each side.
    static let leftRun = (CGPoint(x: 188, y: 387.5), CGPoint(x: 308, y: 376))
    static let rightRun = (CGPoint(x: 533, y: 376), CGPoint(x: 655.5, y: 387.5))
    static let headLamp = CGPoint(x: 418, y: 349)
    /// Where the windows sit at rest in the picture (radians, y down).
    static let leftPhase = -105.0 * .pi / 180
    static let rightPhase = -75.0 * .pi / 180

    static let tapeBrown = Color(red: 0.48, green: 0.33, blue: 0.24)
    static let tapeShine = Color(red: 0.74, green: 0.56, blue: 0.42)
    static let packBrown = Color(red: 0.169, green: 0.133, blue: 0.118)

    static let plate: UIImage? = TapeArt.image("AltDeckPlate")

    static func draw(in context: GraphicsContext, size: CGSize, motion: ReelMotion, recording: Bool) {
        var ctx = context
        let s = min(size.width / Self.size.width, size.height / Self.size.height)
        guard s > 0, s.isFinite else { return }
        ctx.translateBy(x: (size.width - Self.size.width * s) / 2, y: (size.height - Self.size.height * s) / 2)
        ctx.scaleBy(x: s, y: s)
        let frame = CGRect(origin: .zero, size: Self.size)
        if let plate {
            ctx.draw(Image(uiImage: plate), in: frame)
        } else {
            ctx.fill(Path(frame), with: .linearGradient(Gradient(colors: [Color(white: 0.19), Color(white: 0.14)]),
                                                        startPoint: .zero, endPoint: CGPoint(x: 0, y: Self.size.height)))
        }
        let left = CGFloat(TapeReelMath.packRadius(1 - motion.shown)) * reelRadius
        let right = CGFloat(TapeReelMath.packRadius(motion.shown)) * reelRadius
        reel(ctx, center: leftReel, pack: left, angle: leftPhase + motion.leftAngle)
        reel(ctx, center: rightReel, pack: right, angle: rightPhase + motion.rightAngle)
        tape(ctx, leftPack: left, rightPack: right, phase: motion.tapePhase)
        if recording {
            ctx.fill(circle(headLamp, 4), with: .color(AltShell.meterRed))
            ctx.fill(circle(headLamp, 9), with: .radialGradient(Gradient(colors: [AltShell.meterRed.opacity(0.45), .clear]),
                                                                center: headLamp, startRadius: 3, endRadius: 9))
        }
    }

    private static func circle(_ c: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    }

    private static func polar(_ c: CGPoint, _ r: CGFloat, _ a: Double) -> CGPoint {
        CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
    }

    /// Corner rounding (Chaikin) for a closed outline.
    private static func rounded(_ points: [CGPoint], passes: Int) -> [CGPoint] {
        var pts = points
        for _ in 0..<passes {
            var out: [CGPoint] = []
            out.reserveCapacity(pts.count * 2)
            for i in 0..<pts.count {
                let p = pts[i], q = pts[(i + 1) % pts.count]
                out.append(CGPoint(x: 0.75 * p.x + 0.25 * q.x, y: 0.75 * p.y + 0.25 * q.y))
                out.append(CGPoint(x: 0.25 * p.x + 0.75 * q.x, y: 0.25 * p.y + 0.75 * q.y))
            }
            pts = out
        }
        return pts
    }

    /// One of a reel's three windows: wide at the rim, narrower at the hub, rounded corners.
    private static func window(_ c: CGPoint, a: Double) -> Path {
        let ri = reelRadius * 0.36, ro = reelRadius * 0.85
        let outerHalf = 0.58, innerHalf = 0.50, n = 10
        var pts: [CGPoint] = []
        for i in 0...n { pts.append(polar(c, ro, a - outerHalf + 2 * outerHalf * Double(i) / Double(n))) }
        for i in 0...n { pts.append(polar(c, ri, a + innerHalf - 2 * innerHalf * Double(i) / Double(n))) }
        var p = Path()
        p.addLines(rounded(pts, passes: 3))
        p.closeSubpath()
        return p
    }

    /// A smoked reel: its shadow on the deck, the tape pack, the translucent flange with three
    /// windows (the pack shows through the smoke and clearly through the windows), the hub
    /// and its silver spindle.
    private static func reel(_ ctx: GraphicsContext, center c: CGPoint, pack: CGFloat, angle: Double) {
        let R = reelRadius
        let shadowCentre = CGPoint(x: c.x, y: c.y + 4)
        ctx.fill(circle(shadowCentre, R + 14), with: .radialGradient(Gradient(colors: [Color.black.opacity(0.45), .clear]),
                                                                    center: shadowCentre, startRadius: R - 6, endRadius: R + 14))
        ctx.fill(circle(c, R * 0.9), with: .color(Color.black.opacity(0.2)))
        // The pack: dark brown with fine winding rings.
        let hub = CGFloat(TapeReelMath.hub) * R
        ctx.fill(circle(c, pack), with: .color(packBrown))
        var ring = hub + 2
        var odd = false
        while ring < pack - 1 {
            ctx.stroke(circle(c, ring), with: .color(odd ? Color(red: 1, green: 0.86, blue: 0.78).opacity(0.045) : Color.black.opacity(0.18)), lineWidth: 1)
            ring += 2.2
            odd.toggle()
        }
        ctx.stroke(circle(c, pack), with: .color(Color(red: 0.47, green: 0.35, blue: 0.29).opacity(0.55)), lineWidth: 1.2)
        // Flange.
        var face = circle(c, R)
        var windows = Path()
        for k in 0..<3 {
            let w = window(c, a: angle + Double(k) * 2 * .pi / 3)
            face.addPath(w)
            windows.addPath(w)
        }
        ctx.fill(face, with: .linearGradient(Gradient(colors: [Color(red: 0.345, green: 0.345, blue: 0.36).opacity(0.8),
                                                               Color(red: 0.26, green: 0.26, blue: 0.275).opacity(0.8)]),
                                             startPoint: CGPoint(x: c.x, y: c.y - R), endPoint: CGPoint(x: c.x, y: c.y + R)),
                 style: FillStyle(eoFill: true))
        ctx.stroke(windows, with: .color(Color.black.opacity(0.35)), lineWidth: 1.5)
        ctx.stroke(windows, with: .color(Color.white.opacity(0.05)), lineWidth: 0.8)
        ctx.stroke(circle(c, R - 1), with: .color(Color.white.opacity(0.16)), lineWidth: 2)
        ctx.stroke(circle(c, R * 0.92), with: .color(Color.white.opacity(0.04)), lineWidth: 1)
        // Hub and spindle.
        ctx.fill(circle(CGPoint(x: c.x, y: c.y + 3), R * 0.30 + 4), with: .color(Color.black.opacity(0.45)))
        ctx.fill(circle(c, R * 0.30), with: .color(Color(red: 0.11, green: 0.11, blue: 0.118)))
        ctx.fill(circle(c, R * 0.245), with: .linearGradient(Gradient(colors: [Color(red: 0.19, green: 0.19, blue: 0.2), Color(red: 0.133, green: 0.133, blue: 0.145)]),
                                                             startPoint: CGPoint(x: c.x, y: c.y - R * 0.245), endPoint: CGPoint(x: c.x, y: c.y + R * 0.245)))
        ctx.stroke(circle(c, R * 0.245), with: .color(Color.white.opacity(0.08)), lineWidth: 1)
        ctx.fill(circle(c, 8), with: .color(Color(red: 0.56, green: 0.56, blue: 0.57)))
        ctx.fill(circle(CGPoint(x: c.x - 2, y: c.y - 2), 3.5), with: .color(Color.white.opacity(0.55)))
    }

    /// The tape climbing from each guide to its pack (drawn, since its angle follows the pack),
    /// and the moving highlights along the whole path, the picture's guide-to-head runs included.
    private static func tape(_ ctx: GraphicsContext, leftPack: CGFloat, rightPack: CGFloat, phase: Double) {
        let leftOff = CGPoint(x: leftGuide.x - guideRadius, y: leftGuide.y)
        let rightOn = CGPoint(x: rightGuide.x + guideRadius, y: rightGuide.y)
        let leftTouch = TapeReelMath.tangent(from: leftOff, circle: leftReel, radius: leftPack, leftSide: true)
        let rightTouch = TapeReelMath.tangent(from: rightOn, circle: rightReel, radius: rightPack, leftSide: false)
        var climb = Path()
        climb.move(to: leftTouch); climb.addLine(to: leftOff)
        climb.move(to: rightOn); climb.addLine(to: rightTouch)
        ctx.stroke(climb, with: .color(tapeBrown.opacity(0.9)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
        // Highlights, in the direction the tape runs (supply → heads → take-up).
        var path = Path()
        path.move(to: leftTouch); path.addLine(to: leftOff)
        path.addLine(to: leftRun.0); path.addLine(to: leftRun.1)
        path.move(to: rightRun.0); path.addLine(to: rightRun.1)
        path.addLine(to: rightOn); path.addLine(to: rightTouch)
        let period: CGFloat = 18
        ctx.stroke(path, with: .color(tapeShine.opacity(0.7)),
                   style: StrokeStyle(lineWidth: 1.6, lineCap: .butt, lineJoin: .round, dash: [4, period - 4], dashPhase: -CGFloat(phase) * period))
    }
}

/// One of the deck's VU meters: a black window, green · yellow · red scale, a white needle.
struct AltDeckVU: View {
    @PaletteWatch() private var deckPalette: ColorPalette
    let meter: ChannelMeter
    let caption: String

    static let sweep = 96.0

    /// Needle angle (degrees from straight up) for a level, on the same scale as the Alternate
    /// arc meters (-60 … +6 dB).
    static func angle(_ dB: Double) -> Double { AltArcVU.angle(dB) * sweep / AltArcVU.sweep }

    static func geometry(_ size: CGSize) -> (pivot: CGPoint, radius: CGFloat) {
        (CGPoint(x: size.width / 2, y: size.height * 1.02), min(size.width * 0.52, size.height * 0.86))
    }

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let g = AltDeckVU.geometry(size)
                let yellowFrom = AltDeckVU.angle(-6), redFrom = AltDeckVU.angle(0)
                let ticks = 25
                for i in 0..<ticks {
                    let deg = -AltDeckVU.sweep / 2 + AltDeckVU.sweep * Double(i) / Double(ticks - 1)
                    let long = i % 4 == 0
                    let colour = deg >= redFrom ? AltShell.meterRed : deg >= yellowFrom ? Color(red: 0.98, green: 0.84, blue: 0.20) : Color(red: 0.55, green: 0.86, blue: 0.24)
                    var p = Path()
                    p.move(to: AltArcVU.point(g, degrees: deg, r: long ? 0.80 : 0.85))
                    p.addLine(to: AltArcVU.point(g, degrees: deg, r: 0.94))
                    ctx.stroke(p, with: .color(colour), lineWidth: long ? 2 : 1.3)
                }
                var arc = Path()
                for i in 0...40 {
                    let deg = -AltDeckVU.sweep / 2 + AltDeckVU.sweep * Double(i) / 40
                    let pt = AltArcVU.point(g, degrees: deg, r: 0.94)
                    if i == 0 { arc.move(to: pt) } else { arc.addLine(to: pt) }
                }
                ctx.stroke(arc, with: .color(Color.white.opacity(0.25)), lineWidth: 1)
            }
            .accessibilityHidden(true)
            Text(caption).font(.system(size: 13, weight: .bold)).foregroundStyle(DeckLook.text)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 6)
                .accessibilityHidden(true)
            AltDeckVUNeedle(meter: meter, caption: caption)
        }
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(DeckLook.well))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(DeckLook.divider, lineWidth: 1).allowsHitTesting(false))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// The needle alone, so only it redraws as the meter moves.
private struct AltDeckVUNeedle: View {
    @ObservedObject var meter: ChannelMeter
    let caption: String

    var body: some View {
        let level = caption == "L" ? meter.vuLeftDecibels : meter.vuRightDecibels
        Canvas { ctx, size in
            let g = AltDeckVU.geometry(size)
            let deg = AltDeckVU.angle(level)
            var p = Path()
            p.move(to: AltArcVU.point(g, degrees: deg, r: 0.42))
            p.addLine(to: AltArcVU.point(g, degrees: deg, r: 0.97))
            ctx.stroke(p, with: .color(Color(white: 0.94)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        .accessibilityElement()
        .accessibilityLabel("Meter \(caption)")
        .accessibilityValue(String(format: "%.0f dB", level))
    }
}

/// The deck's counter: hours : minutes : seconds : hundredths of the tape on the deck.
struct AltTapeCounter: View {
    @PaletteWatch() private var deckPalette: ColorPalette
    @ObservedObject var position: TapePosition

    static func clock(_ seconds: Double) -> String {
        let s = max(0, seconds.isFinite ? seconds : 0)
        let whole = Int(s)
        let hundredths = min(99, Int((s - Double(whole)) * 100))
        return String(format: "%02d:%02d:%02d:%02d", whole / 3600, (whole / 60) % 60, whole % 60, hundredths)
    }

    var body: some View {
        Text(AltTapeCounter.clock(position.seconds))
            .font(.system(size: 24, weight: .regular, design: .monospaced)).italic()
            .foregroundStyle(Color(red: 0.81, green: 0.82, blue: 0.82))
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(DeckLook.well))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(DeckLook.divider, lineWidth: 1).allowsHitTesting(false))
            .accessibilityLabel("Tape counter")
            .accessibilityValue(AltTapeCounter.clock(position.seconds))
    }
}

/// The small reel mark on each tape card and the New Tape key: a disc with three holes.
struct AltReelGlyph: View {
    var color: Color
    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            var disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            for k in 0..<3 {
                let a = -Double.pi / 2 + Double(k) * 2 * .pi / 3
                let h = CGPoint(x: c.x + r * 0.52 * CGFloat(cos(a)), y: c.y + r * 0.52 * CGFloat(sin(a)))
                disc.addEllipse(in: CGRect(x: h.x - r * 0.27, y: h.y - r * 0.27, width: r * 0.54, height: r * 0.54))
            }
            disc.addEllipse(in: CGRect(x: c.x - r * 0.16, y: c.y - r * 0.16, width: r * 0.32, height: r * 0.32))
            ctx.fill(disc, with: .color(color.opacity(0.85)), style: FillStyle(eoFill: true))
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r + 1, y: c.y - r + 1, width: 2 * r - 2, height: 2 * r - 2)), with: .color(color), lineWidth: 2)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.07, y: c.y - r * 0.07, width: r * 0.14, height: r * 0.14)), with: .color(color))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - The page's look (the tape-deck mockup, in the colour palette)
//
// 2026-11-17: the Projects page follows the colour palette and tone like the rest of the app
// (it was fixed to the mockup's charcoal and blue from 2026-11-06). Studio Black in the Dark
// tone keeps the exact mockup colours; every other palette and tone maps the same roles onto
// its own canvas, panel, popover, control, well, text and accent. The layout, the reels and
// the green PLAY never change. Views that read these carry @PaletteWatch so they recolour.

enum DeckLook {
    private static func hex(_ v: UInt32) -> Color {
        Color(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255, opacity: 1)
    }
    private static var p: ColorPalette { ColorPalette.current }
    /// Studio Black, Dark tone, not Precision Dark: the mockup's own sampled colours.
    static var isMockup: Bool { p.id == .studioBlack && p.tone == .dark && !p.hud }
    private static func pick(_ mockup: UInt32, _ role: PaletteRGB) -> Color { isMockup ? hex(mockup) : role.color }
    /// Light tones lighten toward white and shade toward black the other way round.
    private static func lift(_ c: PaletteRGB, _ t: Double) -> PaletteRGB { p.isLight ? c.darker(t * 0.6) : c.lighter(t) }

    static var header: Color { pick(0x101012, p.canvasRGB) }
    static var toolbar: Color { pick(0x1C1D20, p.panelRGB) }
    static var canvas: Color { pick(0x1B1B1D, p.panelRGB) }          // the deck column
    static var listColumn: Color { pick(0x141317, p.canvasRGB.mixed(with: p.panelRGB, 0.35)) }
    static var bar: Color { pick(0x1E1E21, p.panelRGB) }             // bottom bar
    static var panel: Color { pick(0x1B1B1D, p.panelRGB) }
    static var raised: Color { pick(0x242426, p.popoverRGB) }        // tape cards
    static var selectedCard: Color { pick(0x272C36, p.popoverRGB.mixed(with: p.accentRGB, 0.10)) }
    static var deckTop: Color { pick(0x2F3032, lift(p.controlRGB, 0.04)) }       // deck box, top to bottom
    static var deckBottom: Color { pick(0x1F2022, p.panelRGB) }
    static var deckLine: Color { pick(0x444446, lift(p.controlRGB, 0.12)) }     // the light line under the reels
    static var field: Color { pick(0x202124, p.wellRGB) }             // search box
    static var control: Color { pick(0x303032, p.controlRGB) }
    static var controlTop: Color { pick(0x3A3A3D, lift(p.controlRGB, 0.06)) }
    static var controlBottom: Color { pick(0x2B2B2E, p.controlRGB.darker(0.06)) }
    static var well: Color { pick(0x0A0B0C, p.wellRGB) }
    static var divider: Color { isMockup ? Color.black.opacity(0.55) : p.divider }
    static var separator: Color { pick(0x2E2F32, p.panelRGB.mixed(with: p.textPrimaryRGB, 0.12)) }
    static var text: Color { pick(0xF3F4F6, p.textPrimaryRGB) }
    static var textDim: Color { pick(0xB6BAC3, p.textSecondaryRGB) }
    static var accent: Color { pick(0x2E9EF1, p.accentRGB) }        // selected tape outline
    /// Letters on an accent fill (OPEN PROJECT, a lit key): white on the mockup's blue, else
    /// the palette's ink for its accent.
    static var accentInk: Color { isMockup ? .white : p.accentInk }
    static var openTop: Color { pick(0x279BFB, p.accentRGB.lighter(0.06)) }      // OPEN PROJECT
    static var openBottom: Color { pick(0x1B8BFA, p.accentRGB) }
    static let playBottom = hex(0x32D65F)
}

/// A flat rounded key in the deck's colours: the control fill, or lit in `tint` (blue by default).
struct DeckKeyFace<Label: View>: View {
    @PaletteWatch() private var deckPalette: ColorPalette
    var lit = false
    var tint: Color? = nil
    var width: CGFloat? = nil
    var height: CGFloat = 40
    var whiteInk = true
    let label: Label

    init(lit: Bool = false, tint: Color? = nil, width: CGFloat? = nil, height: CGFloat = 40, whiteInk: Bool = true,
         @ViewBuilder label: () -> Label) {
        self.lit = lit; self.tint = tint; self.width = width; self.height = height; self.whiteInk = whiteInk; self.label = label()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous)
        label
            .foregroundStyle(lit && whiteInk ? (tint == nil ? DeckLook.accentInk : Color.white) : DeckLook.text)
            .padding(.horizontal, width == nil ? 14 : 0)
            .frame(width: width, height: height)
            .background(shape.fill(lit ? AnyShapeStyle(tint ?? DeckLook.accent)
                                       : AnyShapeStyle(LinearGradient(colors: [DeckLook.controlTop, DeckLook.controlBottom], startPoint: .top, endPoint: .bottom))))
            .overlay(shape.strokeBorder(DeckLook.divider, lineWidth: 1).allowsHitTesting(false))
            .contentShape(shape)
    }
}

/// An SF Symbol key in the deck's colours.
struct DeckIconKey: View {
    @PaletteWatch() private var deckPalette: ColorPalette
    let icon: String
    var lit = false
    var tint: Color? = nil
    var width: CGFloat = 44
    var height: CGFloat = 40
    var iconSize: CGFloat = 17
    var whiteInk = true
    var name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            DeckKeyFace(lit: lit, tint: tint, width: width, height: height, whiteInk: whiteInk) {
                Image(systemName: icon).font(.system(size: iconSize, weight: .semibold))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(lit ? [.isButton, .isSelected] : .isButton)
    }
}

/// A dropdown's face in the deck's colours ("Recent ⌄").
struct DeckDropdownFace: View {
    @PaletteWatch() private var deckPalette: ColorPalette
    let text: String
    var width: CGFloat = 150
    var height: CGFloat = 40

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous)
        HStack(spacing: 8) {
            Text(text).font(.system(size: 17, weight: .medium)).foregroundStyle(DeckLook.text).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            Image(systemName: "chevron.down").font(.system(size: 14, weight: .semibold)).foregroundStyle(DeckLook.text)
        }
        .padding(.horizontal, 14)
        .frame(width: width, height: height)
        .background(shape.fill(DeckLook.control))
        .overlay(shape.strokeBorder(DeckLook.divider, lineWidth: 1).allowsHitTesting(false))
        .contentShape(Rectangle())
    }
}

/// // DAWBREAKER in the deck's colours.
struct DeckWordmark: View {
    @PaletteWatch() private var deckPalette: ColorPalette
    var size: CGFloat = 24
    var body: some View {
        HStack(spacing: 8) {
            Text("//").font(.system(size: size, weight: .black)).italic().foregroundStyle(AltShell.brandOrange)
            Text("DAWBREAKER").font(.system(size: size, weight: .heavy)).foregroundStyle(DeckLook.text).lineLimit(1).fixedSize()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("DAWBREAKER")
    }
}
