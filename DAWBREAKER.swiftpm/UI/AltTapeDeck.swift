// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Alternate theme's tape deck (Projects page)
//
// Tyrone, 2026-11-06: "in alternate mode i really prefer this look we had for the projects menu,
// i like the look of the tape, please add the proper tape animations to this". The deck from his
// mockup, drawn here (no bitmap): two smoked reels with a brown tape pack showing through,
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

/// Drawing the deck top in its own 890 × 430 design space, fitted and centred in the view.
enum TapeDeckArt {
    static let size = CGSize(width: 890, height: 430)
    static let leftReel = CGPoint(x: 218, y: 192)
    static let rightReel = CGPoint(x: 672, y: 192)
    static let reelRadius: CGFloat = 176
    static let leftGuide = CGPoint(x: 186, y: 386)
    static let rightGuide = CGPoint(x: 704, y: 386)
    static let guideRadius: CGFloat = 14
    static let headBlock = CGRect(x: 362, y: 344, width: 166, height: 62)
    static let leftHeadRoller = CGPoint(x: 362, y: 392)
    static let rightHeadRoller = CGPoint(x: 528, y: 392)
    static let headRollerRadius: CGFloat = 11

    static let tapeBrown = Color(red: 0.43, green: 0.28, blue: 0.19)
    static let tapeShine = Color(red: 0.70, green: 0.52, blue: 0.38)
    static let packBrown = Color(red: 0.25, green: 0.16, blue: 0.11)

    static func draw(in context: GraphicsContext, size: CGSize, motion: ReelMotion, recording: Bool) {
        var ctx = context
        let s = min(size.width / Self.size.width, size.height / Self.size.height)
        guard s > 0, s.isFinite else { return }
        ctx.translateBy(x: (size.width - Self.size.width * s) / 2, y: (size.height - Self.size.height * s) / 2)
        ctx.scaleBy(x: s, y: s)

        for p in [CGPoint(x: 26, y: 26), CGPoint(x: 864, y: 26), CGPoint(x: 26, y: 404), CGPoint(x: 864, y: 404)] {
            screw(ctx, p)
        }
        let left = TapeReelMath.packRadius(1 - motion.shown) * Double(reelRadius)
        let right = TapeReelMath.packRadius(motion.shown) * Double(reelRadius)
        pack(ctx, center: leftReel, radius: CGFloat(left), angle: motion.leftAngle)
        pack(ctx, center: rightReel, radius: CGFloat(right), angle: motion.rightAngle)
        tape(ctx, leftPack: CGFloat(left), rightPack: CGFloat(right), phase: motion.tapePhase)
        flange(ctx, center: leftReel, angle: motion.leftAngle)
        flange(ctx, center: rightReel, angle: motion.rightAngle)
        roller(ctx, leftGuide, radius: guideRadius, angle: motion.rollerAngle)
        roller(ctx, rightGuide, radius: guideRadius, angle: motion.rollerAngle)
        head(ctx, recording: recording)
        roller(ctx, leftHeadRoller, radius: headRollerRadius, angle: motion.rollerAngle * 1.27)
        roller(ctx, rightHeadRoller, radius: headRollerRadius, angle: motion.rollerAngle * 1.27)
    }

    private static func circle(_ c: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    }

    private static func polar(_ c: CGPoint, _ r: CGFloat, _ a: Double) -> CGPoint {
        CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
    }

    private static func screw(_ ctx: GraphicsContext, _ p: CGPoint) {
        ctx.fill(circle(p, 7), with: .color(Color(white: 0.20)))
        ctx.stroke(circle(p, 7), with: .color(Color.black.opacity(0.6)), lineWidth: 1.2)
        var slot = Path()
        slot.move(to: polar(p, 4.5, 2.4)); slot.addLine(to: polar(p, 4.5, 2.4 + .pi))
        ctx.stroke(slot, with: .color(Color.black.opacity(0.75)), lineWidth: 1.6)
    }

    /// The wound tape: dark brown, fine rings, a few streaks that turn with the reel.
    private static func pack(_ ctx: GraphicsContext, center c: CGPoint, radius r: CGFloat, angle: Double) {
        let hub = CGFloat(TapeReelMath.hub) * reelRadius
        ctx.fill(circle(c, r), with: .color(packBrown))
        var ring = hub + 2
        var odd = false
        while ring < r - 1 {
            ctx.stroke(circle(c, ring), with: .color(odd ? Color.white.opacity(0.035) : Color.black.opacity(0.12)), lineWidth: 1)
            ring += 3
            odd.toggle()
        }
        for k in 0..<5 {
            let a = angle + Double(k) * 2 * .pi / 5 + 0.3
            var streak = Path()
            streak.move(to: polar(c, hub + 4, a))
            streak.addLine(to: polar(c, max(hub + 4, r - 2), a + 0.06))
            ctx.stroke(streak, with: .color(Color.white.opacity(0.05)), lineWidth: 2.5)
        }
        ctx.stroke(circle(c, r), with: .color(Color(red: 0.52, green: 0.36, blue: 0.25)), lineWidth: 1.5)
    }

    /// The tape from the supply pack round the guide, under the heads, round the other guide
    /// and up onto the take-up pack; its highlights run in the direction the tape moves.
    private static func tape(_ ctx: GraphicsContext, leftPack: CGFloat, rightPack: CGFloat, phase: Double) {
        let g = guideRadius, h = headRollerRadius
        let leftOff = CGPoint(x: leftGuide.x - g, y: leftGuide.y)
        let rightOn = CGPoint(x: rightGuide.x + g, y: rightGuide.y)
        var path = Path()
        path.move(to: TapeReelMath.tangent(from: leftOff, circle: leftReel, radius: leftPack, leftSide: true))
        path.addLine(to: leftOff)
        path.addQuadCurve(to: CGPoint(x: leftGuide.x, y: leftGuide.y + g), control: CGPoint(x: leftGuide.x - g, y: leftGuide.y + g))
        path.addLine(to: CGPoint(x: leftHeadRoller.x, y: leftHeadRoller.y + h))
        path.addLine(to: CGPoint(x: rightHeadRoller.x, y: rightHeadRoller.y + h))
        path.addLine(to: CGPoint(x: rightGuide.x, y: rightGuide.y + g))
        path.addQuadCurve(to: rightOn, control: CGPoint(x: rightGuide.x + g, y: rightGuide.y + g))
        path.addLine(to: TapeReelMath.tangent(from: rightOn, circle: rightReel, radius: rightPack, leftSide: false))
        ctx.stroke(path, with: .color(tapeBrown), style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round))
        let period: CGFloat = 18
        ctx.stroke(path, with: .color(tapeShine.opacity(0.75)),
                   style: StrokeStyle(lineWidth: 2, lineCap: .butt, dash: [4, period - 4], dashPhase: -CGFloat(phase) * period))
    }

    /// One window of a reel: the ring segment between `inner` and `outer` around angle `a`.
    private static func window(_ c: CGPoint, inner: CGFloat, outer: CGFloat, a: Double, half: Double) -> Path {
        var p = Path()
        let n = 14
        for i in 0...n {
            let t = a - half + 2 * half * Double(i) / Double(n)
            let pt = polar(c, outer, t)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        let innerHalf = half * 0.78
        for i in 0...n {
            let t = a + innerHalf - 2 * innerHalf * Double(i) / Double(n)
            p.addLine(to: polar(c, inner, t))
        }
        p.closeSubpath()
        return p
    }

    /// The smoked flange with its three windows, the hub and the spindle. The flange and hub
    /// turn; the spindle cap and the studio light's reflection stay put.
    private static func flange(_ ctx: GraphicsContext, center c: CGPoint, angle: Double) {
        let R = reelRadius
        var face = circle(c, R)
        var windows = Path()
        for k in 0..<3 {
            let w = window(c, inner: R * 0.36, outer: R * 0.88, a: angle + Double(k) * 2 * .pi / 3 - .pi / 2, half: 0.62)
            face.addPath(w)
            windows.addPath(w)
        }
        ctx.fill(face, with: .color(Color(white: 0.27).opacity(0.78)), style: FillStyle(eoFill: true))
        ctx.stroke(windows, with: .color(Color.black.opacity(0.45)), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        ctx.stroke(circle(c, R), with: .color(Color.white.opacity(0.20)), lineWidth: 2)
        ctx.stroke(circle(c, R - 7), with: .color(Color.white.opacity(0.06)), lineWidth: 1)
        ctx.fill(circle(c, R), with: .linearGradient(Gradient(colors: [Color.white.opacity(0.07), Color.clear, Color.black.opacity(0.08)]),
                                                     startPoint: CGPoint(x: c.x - R, y: c.y - R), endPoint: CGPoint(x: c.x + R, y: c.y + R)))
        // Hub: the NAB centre with three drive slots that turn with the reel.
        ctx.fill(circle(c, R * 0.25), with: .color(Color(white: 0.11)))
        ctx.stroke(circle(c, R * 0.25), with: .color(Color.white.opacity(0.14)), lineWidth: 2)
        ctx.fill(circle(c, R * 0.16), with: .color(Color(white: 0.17)))
        ctx.stroke(circle(c, R * 0.16), with: .color(Color.black.opacity(0.6)), lineWidth: 1.5)
        for k in 0..<3 {
            let a = angle + Double(k) * 2 * .pi / 3
            var slot = Path()
            slot.move(to: polar(c, R * 0.075, a))
            slot.addLine(to: polar(c, R * 0.14, a))
            ctx.stroke(slot, with: .color(Color.black.opacity(0.8)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
        }
        ctx.fill(circle(c, R * 0.05), with: .color(Color(white: 0.72)))
        ctx.fill(circle(CGPoint(x: c.x - R * 0.015, y: c.y - R * 0.015), R * 0.02), with: .color(Color.white.opacity(0.6)))
    }

    private static func roller(_ ctx: GraphicsContext, _ c: CGPoint, radius r: CGFloat, angle: Double) {
        ctx.fill(circle(c, r), with: .color(Color(white: 0.58)))
        ctx.stroke(circle(c, r), with: .color(Color.black.opacity(0.55)), lineWidth: 1.2)
        ctx.fill(circle(c, r * 0.55), with: .color(Color(white: 0.34)))
        ctx.fill(circle(polar(c, r * 0.78, angle), r * 0.12), with: .color(Color(white: 0.25)))
        ctx.fill(circle(c, r * 0.2), with: .color(Color(white: 0.78)))
    }

    /// The head block; its lamp lights red while the song is being recorded onto the tape.
    private static func head(_ ctx: GraphicsContext, recording: Bool) {
        let block = Path(roundedRect: headBlock, cornerRadius: 8, style: .continuous)
        ctx.fill(block, with: .color(Color(white: 0.12)))
        ctx.stroke(block, with: .color(Color.white.opacity(0.10)), lineWidth: 1.2)
        var top = Path()
        top.move(to: CGPoint(x: headBlock.minX + 8, y: headBlock.minY + 1.5))
        top.addLine(to: CGPoint(x: headBlock.maxX - 8, y: headBlock.minY + 1.5))
        ctx.stroke(top, with: .color(Color.white.opacity(0.10)), lineWidth: 1)
        let lamp = CGPoint(x: headBlock.midX, y: headBlock.minY + 16)
        ctx.fill(circle(lamp, 4), with: .color(recording ? AltShell.meterRed : Color(white: 0.22)))
    }
}

/// One of the deck's VU meters: a black window, green · yellow · red scale, a white needle.
struct AltDeckVU: View {
    let meter: ChannelMeter
    let caption: String

    static let sweep = 96.0

    /// Needle angle (degrees from straight up) for a level, on the same scale as the Alternate
    /// arc meters (-60 … +6 dB).
    static func angle(_ dB: Double) -> Double { AltArcVU.angle(dB) * sweep / AltArcVU.sweep }

    static func geometry(_ size: CGSize) -> (pivot: CGPoint, radius: CGFloat) {
        (CGPoint(x: size.width / 2, y: size.height * 1.02), min(size.width * 0.52, size.height * 0.86))
    }

    static func point(_ g: (pivot: CGPoint, radius: CGFloat), degrees: Double, r: CGFloat) -> CGPoint {
        let a = degrees * .pi / 180
        return CGPoint(x: g.pivot.x + CGFloat(sin(a)) * g.radius * r, y: g.pivot.y - CGFloat(cos(a)) * g.radius * r)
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
                    p.move(to: AltDeckVU.point(g, degrees: deg, r: long ? 0.80 : 0.85))
                    p.addLine(to: AltDeckVU.point(g, degrees: deg, r: 0.94))
                    ctx.stroke(p, with: .color(colour), lineWidth: long ? 2 : 1.3)
                }
                var arc = Path()
                for i in 0...40 {
                    let deg = -AltDeckVU.sweep / 2 + AltDeckVU.sweep * Double(i) / 40
                    let pt = AltDeckVU.point(g, degrees: deg, r: 0.94)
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
            p.move(to: AltDeckVU.point(g, degrees: deg, r: 0.42))
            p.addLine(to: AltDeckVU.point(g, degrees: deg, r: 0.97))
            ctx.stroke(p, with: .color(Color(white: 0.94)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        .accessibilityElement()
        .accessibilityLabel("Meter \(caption)")
        .accessibilityValue(String(format: "%.0f dB", level))
    }
}

/// The deck's counter: hours : minutes : seconds : hundredths of the tape on the deck.
struct AltTapeCounter: View {
    @ObservedObject var position: TapePosition

    static func clock(_ seconds: Double) -> String {
        let s = max(0, seconds.isFinite ? seconds : 0)
        let whole = Int(s)
        let hundredths = min(99, Int((s - Double(whole)) * 100))
        return String(format: "%02d:%02d:%02d:%02d", whole / 3600, (whole / 60) % 60, whole % 60, hundredths)
    }

    var body: some View {
        Text(AltTapeCounter.clock(position.seconds))
            .font(.system(size: 28, weight: .medium, design: .monospaced))
            .foregroundStyle(DeckLook.text)
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity).frame(height: 56)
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
            ctx.fill(disc, with: .color(color), style: FillStyle(eoFill: true))
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.07, y: c.y - r * 0.07, width: r * 0.14, height: r * 0.14)), with: .color(color))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - The page's own fixed look (Tyrone's tape-deck mockup)
//
// Tyrone, 2026-11-06: the Projects page must look like the mockup (charcoal greys, the blue
// OPEN PROJECT, green play, blue outline on the tape on the deck) whatever colour palette or
// Alternate tone the rest of the app is in, so this page reads these fixed colours instead of
// the palette roles. Its keys below are the Alternate keys' shapes in these colours.

enum DeckLook {
    private static func hex(_ v: UInt32) -> Color {
        Color(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255, opacity: 1)
    }
    static let canvas = hex(0x161618)
    static let bar = hex(0x121214)
    static let panel = hex(0x1C1C1F)
    static let raised = hex(0x26262A)
    static let control = hex(0x303035)
    static let well = hex(0x0B0B0D)
    static let divider = Color.black.opacity(0.55)
    static let text = hex(0xF3F4F6)
    static let textDim = hex(0xB6BAC3)
    static let accent = hex(0x2E8BFF)
}

/// A flat rounded key in the deck's colours: the control fill, or lit in `tint` (blue by default).
struct DeckKeyFace<Label: View>: View {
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
            .foregroundStyle(lit && whiteInk ? Color.white : DeckLook.text)
            .padding(.horizontal, width == nil ? 14 : 0)
            .frame(width: width, height: height)
            .background(shape.fill(lit ? (tint ?? DeckLook.accent) : DeckLook.control))
            .overlay(shape.strokeBorder(DeckLook.divider, lineWidth: 1).allowsHitTesting(false))
            .contentShape(shape)
    }
}

/// An SF Symbol key in the deck's colours.
struct DeckIconKey: View {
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
