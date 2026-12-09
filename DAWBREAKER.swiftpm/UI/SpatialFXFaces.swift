// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Spatial faces for the single-screen stock effects
//
// The effects that have no editor of their own (compressors, gates, distortions, delays, imagers,
// meters and utilities) share this face: a header, one large picture for what the effect does
// (`SpatialFXHero`), the live column beside it, and every parameter in the plate along the foot,
// with no scrolling. CONSOLE E uses the same pieces with its sections on three pages.

/// The large picture.
enum SpatialFXHero {
    case dynamics(threshold: String?)
    case drive
    case echoes
    case stereo
    case gain
    case tone
    case offset
    case tuner
    case tempo
    case correlation

    static func of(_ typeID: String, category: EffectCategory) -> SpatialFXHero {
        switch typeID {
        case "danger.studiolimiter": return .dynamics(threshold: "brick.ceiling")
        case "danger.studioadaptivelimiter": return .dynamics(threshold: "master.ceiling")
        case "danger.studioexpander", "danger.studionoisegate": return .dynamics(threshold: "silence.threshold")
        case "danger.studiodeesser": return .dynamics(threshold: "sibil.threshold")
        case "danger.studioecho", "danger.studiostereodelay", "danger.studiotapedelay": return .echoes
        case "danger.studiosampledelay", "danger.offset": return .offset
        case "danger.studiogain": return .gain
        case "danger.studiotestoscillator": return .tone
        case "danger.studiotuner": return .tuner
        case "danger.studiobpmcounter": return .tempo
        case "danger.studiocorrelation": return .correlation
        default: break
        }
        switch category {
        case .dynamics: return .dynamics(threshold: nil)
        case .imaging: return .stereo
        default: return .drive
        }
    }
}

struct SpatialFXStudioFace: View {
    let instance: KitInstance
    let category: EffectCategory

    var body: some View {
        let d = instance.definition
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader(d.name, d.subtitle, status: "")
            SpatialFXHeroView(hero: SpatialFXHero.of(d.typeID, category: category), instance: instance)
                .frame(maxHeight: .infinity)
            SpatialFXControlPlate(title: nil, specs: d.params.map(\.spec))
                .frame(height: d.params.count > 8 ? 250 : 150)
        }
    }
}

// MARK: Controls

/// Parameters laid out in one or two even rows.
struct SpatialFXControlPlate: View {
    let title: String?
    let specs: [ParameterSpec]
    var perRow = 8

    var body: some View {
        let rows = split
        FacePlate(title, titleSize: 13, padding: 8) {
            VStack(spacing: 8) {
                ForEach(rows.indices, id: \.self) { r in
                    HStack(alignment: .center, spacing: 8) {
                        ForEach(rows[r], id: \.id.rawValue) { spec in
                            SpatialFXControl(spec: spec)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }

    private var split: [[ParameterSpec]] {
        let n = specs.count
        guard n > perRow else { return [specs] }
        let lines = (n + perRow - 1) / perRow
        let each = (n + lines - 1) / lines
        return stride(from: 0, to: n, by: each).map { Array(specs[$0..<min($0 + each, n)]) }
    }
}

/// One parameter: a key for a switch, keys or a menu for choices, else a knob.
struct SpatialFXControl: View {
    @EnvironmentObject private var face: FaceState
    let spec: ParameterSpec

    var body: some View {
        let id = spec.id.rawValue
        let names = spec.stepNames
        if spec.unit == .toggle {
            FaceLatch(id, title: spec.label, width: 110, height: 36)
        } else if !names.isEmpty {
            VStack(spacing: 6) {
                FaceLabel(spec.label, size: 10, secondary: true)
                if names.count <= 3 {
                    FaceKeys(id, height: 32, fontSize: 10.5, look: .solid, lamp: false)
                        .frame(maxWidth: CGFloat(names.count) * 84)
                } else {
                    FaceMenu(id, width: 112) { i in names.indices.contains(i) ? names[i] : "" }
                }
            }
        } else {
            KitFaceKnob(id, size: 82, labelSize: 10.5)
        }
    }
}

// MARK: The large pictures

struct SpatialFXHeroView: View {
    @EnvironmentObject private var feed: SpatialFXFeed
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let hero: SpatialFXHero
    let instance: KitInstance

    var body: some View {
        switch hero {
        case .dynamics(let id): dynamics(id)
        case .drive: drive
        case .echoes: pair("Repeats", AnyView(echoes))
        case .stereo: SpatialFXDisplayView(kind: .field)
        case .gain: pair("Before and after", AnyView(waveform))
        case .tone: SpatialFXDisplayView(kind: .scope)
        case .offset: pair("Left and right", AnyView(offsetPicture))
        case .tuner: pair("Tuner", AnyView(tuner))
        case .tempo: pair("Tempo", AnyView(tempo))
        case .correlation: pair("Phase correlation", AnyView(correlation))
        }
    }

    private func pair(_ title: String, _ picture: AnyView) -> some View {
        SpatialFXWell(title: title) { picture }
    }

    // Waveform with the gain reduction over it, and what the effect does to the level.
    private func dynamics(_ id: String?) -> some View {
        let feed = self.feed, accent = self.accent
        let threshold: Float? = id.map { Float(face.value($0)) }
        let name: String = id.map { face.spec($0).label.capitalized + " " + face.spec($0).formatted(face.value($0)) } ?? ""
        return HStack(spacing: KitFaceLayout.gap) {
            SpatialFXWell(title: "Waveform and gain reduction") {
                SpatialFXLive(feed: feed) { c, s in
                    SpatialFXDraw.wave(c, s, feed, accent, reduction: true, threshold: threshold, thresholdName: name)
                }
            }
            VStack(spacing: KitFaceLayout.gap) {
                SpatialFXDisplayView(kind: .transfer)
                SpatialFXDisplayView(kind: .reduction)
                    .frame(height: 120)
            }
            .frame(width: 270)
        }
    }

    private var drive: some View {
        HStack(spacing: KitFaceLayout.gap) {
            SpatialFXDisplayView(kind: .transfer)
                .frame(width: 380)
            VStack(spacing: KitFaceLayout.gap) {
                SpatialFXDisplayView(kind: .scope)
                SpatialFXDisplayView(kind: .wave)
            }
        }
    }

    private var waveform: some View {
        let feed = self.feed, accent = self.accent
        return SpatialFXLive(feed: feed) { c, s in
            SpatialFXDraw.wave(c, s, feed, accent, reduction: false, threshold: 0, thresholdName: "0 dB")
        }
    }

    // Where each repeat falls and how loud it is, from the delay's own settings.
    private var echoes: some View {
        let accent = self.accent
        let lanes = SpatialFXEchoes.lanes(face)
        let second = SpatialFXTint.sand.color
        return Canvas { ctx, size in
            let c = ctx
            let longest: CGFloat = lanes.map { CGFloat($0.time) }.max() ?? 500
            let span = max(longest * 6.5, 400)
            let count = CGFloat(max(lanes.count, 1))
            let lane = (size.height - 18) / count
            let tick: CGFloat = span > 6000 ? 2000 : (span > 2500 ? 500 : 250)
            var t: CGFloat = 0
            while t < span {
                let x = 24 + t / span * (size.width - 30)
                SpatialFXDraw.line(c, x, 0, x, size.height - 16, SpatialFX.grid)
                SpatialFXDraw.label(c, "\(Int(t)) ms", x, size.height - 7, .center, size: 9)
                t += tick
            }
            for (k, l) in lanes.enumerated() {
                let foot = lane * CGFloat(k + 1) - 6
                let top = lane * CGFloat(k) + 14
                SpatialFXDraw.label(c, l.name, 8, (foot + top) / 2, .center, size: 12, color: SpatialFX.ink, weight: .semibold)
                SpatialFXDraw.line(c, 24, foot, size.width, foot, SpatialFX.axis)
                var gain: CGFloat = 1
                var n = 0
                while n < 40 && gain > 0.01 {
                    let at = CGFloat(n) * CGFloat(l.time)
                    if at > span { break }
                    let x = 24 + at / span * (size.width - 30)
                    let h = (foot - top) * max(0.04, 1 + CGFloat(log10(Double(gain))) / 2)
                    let color: Color = n == 0 ? Color.white : (k == 0 ? accent : second)
                    c.fill(Path(roundedRect: CGRect(x: x - 4, y: foot - h, width: 8, height: h), cornerRadius: 4), with: .color(color.opacity(n == 0 ? 0.9 : 0.8)))
                    if n > 0 && n < 7 {
                        SpatialFXDraw.label(c, SpatialFXDraw.number(Float(20 * log10(Double(gain))), 0) + " dB", x, foot - h - 8, .center, size: 9.5)
                    }
                    gain *= CGFloat(l.feedback)
                    n += 1
                }
            }
        }
        .allowsHitTesting(false)
    }

    private var offsetPicture: some View {
        let left = face.value("offset.left"), right = face.value("offset.right")
        let rate = instance.sampleRate
        let accent = self.accent
        let second = SpatialFXTint.brick.color
        return Canvas { ctx, size in
            let c = ctx
            let span = max(max(left, right) * 1.4, 480)
            let rows: [(String, Double, Color)] = [("Left", left, accent), ("Right", right, second)]
            for (k, row) in rows.enumerated() {
                let y = size.height * (k == 0 ? 0.32 : 0.74)
                let x = 80 + CGFloat(row.1 / span) * (size.width - 150)
                SpatialFXDraw.line(c, 70, y, size.width, y, SpatialFX.axis)
                SpatialFXDraw.label(c, row.0, 12, y, size: 14, color: row.2, weight: .semibold)
                var wave = Path()
                wave.move(to: CGPoint(x: 70, y: y))
                wave.addLine(to: CGPoint(x: x, y: y))
                for i in 0...120 {
                    let u = Double(i) / 120
                    let v = sin(u * 26) * exp(-u * 4)
                    wave.addLine(to: CGPoint(x: x + CGFloat(i) * 0.6, y: y - CGFloat(v) * size.height * 0.16))
                }
                c.stroke(wave, with: .color(row.2), lineWidth: 2)
                let ms = row.1 / rate * 1000
                SpatialFXDraw.label(c, "\(Int(row.1)) samples, " + String(format: "%.2f ms", ms), 80, y - size.height * 0.22, size: 13, color: SpatialFX.ink)
            }
        }
        .allowsHitTesting(false)
    }

    private var tuner: some View {
        let feed = self.feed, accent = self.accent
        return SpatialFXLive(feed: feed) { c, s in
            let hz = Double(feed.mailbox.meters[3])
            let reference = Double(max(400, feed.mailbox.meters[4]))
            let note = hz > 0 ? 69 + 12 * log2(hz / reference) : 0
            let nearest = Int(note.rounded())
            let cents = hz > 0 ? (note - Double(nearest)) * 100 : 0
            let close = hz > 0 && abs(cents) < 5
            let color: Color = close ? SpatialFXTint.leaf.color : accent
            SpatialFXDraw.label(c, hz > 0 ? NoteName.of(nearest) : "—", s.width / 2, s.height * 0.32, .center, size: 92, color: hz > 0 ? color : SpatialFX.dim, weight: .bold)
            SpatialFXDraw.label(c, hz > 0 ? String(format: "%.2f Hz", hz) : "Play a note", s.width / 2, s.height * 0.56, .center, size: 18, color: SpatialFX.ink)
            let y = s.height * 0.76
            for k in -10...10 {
                let x = s.width / 2 + CGFloat(k) / 10 * s.width * 0.42
                let tall: CGFloat = k % 5 == 0 ? 20 : 11
                SpatialFXDraw.line(c, x, y - tall, x, y + tall, k == 0 ? Color.white : SpatialFX.axis, k == 0 ? 2 : 1)
                if k % 5 == 0 { SpatialFXDraw.label(c, "\(k * 5)", x, y + 32, .center, size: 11) }
            }
            if hz > 0 {
                let x = s.width / 2 + CGFloat(min(max(cents, -50), 50) / 50) * s.width * 0.42
                c.fill(Path(roundedRect: CGRect(x: x - 4, y: y - 26, width: 8, height: 52), cornerRadius: 4), with: .color(color))
                SpatialFXDraw.label(c, String(format: "%+.1f cents", cents), s.width / 2, s.height * 0.94, .center, size: 14, color: SpatialFX.ink)
            }
        }
    }

    private var tempo: some View {
        let feed = self.feed, accent = self.accent
        return SpatialFXLive(feed: feed) { c, s in
            let bpm = feed.mailbox.meters[0]
            let sure = CGFloat(min(max(feed.mailbox.meters[1], 0), 1))
            SpatialFXDraw.label(c, bpm > 0 ? String(format: "%.1f", bpm) : "—", s.width / 2, s.height * 0.38, .center, size: 112, color: bpm > 0 ? accent : SpatialFX.dim, weight: .bold)
            SpatialFXDraw.label(c, bpm > 0 ? "BPM" : "Listening for beats", s.width / 2, s.height * 0.64, .center, size: 18, color: SpatialFX.ink)
            let w = s.width * 0.6, x = s.width * 0.2, y = s.height * 0.82
            c.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: 10), cornerRadius: 5), with: .color(Color.white.opacity(0.08)))
            c.fill(Path(roundedRect: CGRect(x: x, y: y, width: max(w * sure, 1), height: 10), cornerRadius: 5), with: .color(accent))
            SpatialFXDraw.label(c, "Confidence \(Int(sure * 100))%", s.width / 2, y + 26, .center, size: 12)
        }
    }

    private var correlation: some View {
        let feed = self.feed, accent = self.accent
        return SpatialFXLive(feed: feed) { c, s in
            let v = min(max(feed.mailbox.meters[0], -1), 1)
            let bad = v < -0.25
            let color: Color = bad ? SpatialFX.clip : accent
            SpatialFXDraw.label(c, SpatialFXDraw.number(v, 2), s.width / 2, s.height * 0.3, .center, size: 84, color: color, weight: .bold)
            SpatialFXDraw.label(c, bad ? "Cancels in mono" : "Safe in mono", s.width / 2, s.height * 0.52, .center, size: 16, color: SpatialFX.ink)
            let x = s.width * 0.08, w = s.width * 0.84, y = s.height * 0.7
            c.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: 16), cornerRadius: 8),
                   with: .linearGradient(Gradient(colors: [SpatialFX.clip.opacity(0.5), Color.white.opacity(0.1), accent.opacity(0.5)]),
                                         startPoint: CGPoint(x: x, y: y), endPoint: CGPoint(x: x + w, y: y)))
            let at = x + w * CGFloat((v + 1) / 2)
            c.fill(Path(ellipseIn: CGRect(x: at - 13, y: y - 5, width: 26, height: 26)), with: .color(Color.white))
            SpatialFXDraw.label(c, "−1 out of phase", x, y + 38, size: 12)
            SpatialFXDraw.label(c, "0 wide", s.width / 2, y + 38, .center, size: 12)
            SpatialFXDraw.label(c, "+1 mono", x + w, y + 38, .trailing, size: 12)
        }
    }
}

/// One line of repeats: a delay time in milliseconds and what each repeat keeps of the last.
struct SpatialFXEchoLane {
    let name: String
    let time: Double
    let feedback: Double
}

enum SpatialFXEchoes {
    /// ECHO, STEREO DELAY and TAPE DELAY's repeats, from their own parameters and the tempo.
    static func lanes(_ face: FaceState) -> [SpatialFXEchoLane] {
        func time(_ id: String, _ sync: String) -> Double {
            let k = face.index(sync)
            guard k > 0, syncDivisions.indices.contains(k) else { return face.value(id) }
            return syncDivisions[k].1 * 60_000 / ModuleClock.tempo
        }
        switch face.definition.typeID {
        case "danger.studiostereodelay":
            let back = min(face.value("dd.feedback") / 10, 0.98)
            let l = face.value("dd.timel")
            let r = face.on("dd.link") ? l : face.value("dd.timer")
            return [SpatialFXEchoLane(name: "L", time: l, feedback: back), SpatialFXEchoLane(name: "R", time: r, feedback: back)]
        case "danger.studiotapedelay":
            return [SpatialFXEchoLane(name: "", time: time("tape.time", "tape.sync"), feedback: min(face.value("tape.feedback") / 100, 1))]
        default:
            let t = time("echo.time", "echo.sync"), back = face.value("echo.feedback") / 100
            guard face.on("echo.pingpong") else { return [SpatialFXEchoLane(name: "", time: t, feedback: back)] }
            return [SpatialFXEchoLane(name: "L", time: t, feedback: back), SpatialFXEchoLane(name: "R", time: t, feedback: back)]
        }
    }
}

// MARK: CONSOLE E

/// CONSOLE E's Advanced screen: the whole strip on three pages, with live displays and the
/// strip's own meters, in the plate's shape. BASIC turns back to the hardware plate.
struct SpatialFXConsoleFace: View {
    let instance: KitInstance
    let basic: () -> Void
    @State private var page = 0

    private static let pages: [(String, [String])] = [
        ("Equaliser and filters", ["EQ", "FILTERS"]),
        ("Dynamics", ["DYNAMICS", "GATE / EXPAND"]),
        ("Input and output", ["INPUT", "OUTPUT"])
    ]

    var body: some View {
        let d = instance.definition
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader(d.name, "Channel strip, advanced", status: "") {
                FaceActionKey(title: "BASIC", symbol: "rectangle.portrait", width: 130) { basic() }
            }
            HStack(spacing: KitFaceLayout.gap) {
                SpatialFXDisplayView(kind: .wave)
                SpatialFXConsoleMeters()
                    .frame(width: 300)
            }
            .frame(height: 290)
            HStack(spacing: KitFaceLayout.gap) {
                SpatialFXDisplayView(kind: .spectrum)
                SpatialFXDisplayView(kind: .field)
                    .frame(width: 300)
            }
            .frame(height: 290)
            HStack(spacing: 7) {
                ForEach(SpatialFXConsoleFace.pages.indices, id: \.self) { i in
                    SpatialFXPageKey(title: SpatialFXConsoleFace.pages[i].0, on: i == page) { page = i }
                }
            }
            .frame(height: 38)
            VStack(spacing: KitFaceLayout.gap) {
                ForEach(SpatialFXConsoleFace.pages[page].1, id: \.self) { name in
                    SpatialFXControlPlate(title: name.capitalized, specs: specs(name), perRow: 8)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func specs(_ section: String) -> [ParameterSpec] {
        let d = instance.definition
        var ids: [String] = []
        for s in d.sections where s.title == section {
            for control in s.controls {
                switch control {
                case .knob(let id), .big(let id), .keys(let id), .stepKnob(let id), .toggle(let id): ids.append(id)
                }
            }
        }
        // The two meter switches the printed plate had.
        if section == "GATE / EXPAND" { ids.append("cee.hold") }
        if section == "OUTPUT" { ids.append("cee.meterin") }
        return ids.compactMap { d.spec($0) }
    }
}

/// The strip's own meters: the level (input or output, held with HOLD), the compressor's and the
/// gate's gain reduction, and the two overload lamps.
struct SpatialFXConsoleMeters: View {
    @EnvironmentObject private var feed: SpatialFXFeed
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    @State private var peak = SpatialFXHold()

    var body: some View {
        let feed = self.feed, accent = self.accent, peak = self.peak
        let input = face.on("cee.meterin"), holding = face.on("cee.hold")
        return SpatialFXWell(title: input ? "Input, compressor, gate" : "Output, compressor, gate") {
            SpatialFXLive(feed: feed) { c, s in
                let m = feed.mailbox.meters
                let level = SpatialFXDraw.dB(m[input ? ConsoleEChannel.Meter.input : ConsoleEChannel.Meter.output])
                let shown = peak.shown(level, holding: holding)
                let rows: [(String, Float, Float, String)] = [
                    ("Level", (shown + 60) / 66, 0, shown < -60 ? "−∞" : SpatialFXDraw.number(shown) + " dB"),
                    ("Comp", m[ConsoleEChannel.Meter.compReduction] / 20, 1, SpatialFXDraw.number(-m[ConsoleEChannel.Meter.compReduction]) + " dB"),
                    ("Gate", m[ConsoleEChannel.Meter.gateReduction] / 40, 2, SpatialFXDraw.number(-m[ConsoleEChannel.Meter.gateReduction]) + " dB")
                ]
                let lane = (s.height - 26) / 3
                for (k, row) in rows.enumerated() {
                    let y = lane * CGFloat(k) + lane * 0.62
                    SpatialFXDraw.label(c, row.0, 6, y - 14, size: 11, color: SpatialFX.ink, weight: .semibold)
                    SpatialFXDraw.label(c, row.3, s.width - 6, y - 14, .trailing, size: 11, color: SpatialFX.ink)
                    let full = CGRect(x: 6, y: y - 4, width: s.width - 12, height: 10)
                    c.fill(Path(roundedRect: full, cornerRadius: 3), with: .color(Color.white.opacity(0.07)))
                    let lit = CGRect(x: 6, y: y - 4, width: full.width * CGFloat(min(max(row.1, 0), 1)), height: 10)
                    let color: Color = k == 0 ? (shown > 0 ? SpatialFX.clip : accent) : SpatialFXTint.brick.color
                    c.fill(Path(roundedRect: lit, cornerRadius: 3), with: .color(color))
                }
                let lamps: [(String, Float)] = [("Input over", m[ConsoleEChannel.Meter.inputOverload]), ("EQ over", m[ConsoleEChannel.Meter.eqOverload])]
                for (k, lamp) in lamps.enumerated() {
                    let x = 12 + CGFloat(k) * s.width / 2
                    let on = lamp.1 > 0
                    c.fill(Path(ellipseIn: CGRect(x: x, y: s.height - 16, width: 9, height: 9)), with: .color(on ? SpatialFX.clip : Color.white.opacity(0.12)))
                    SpatialFXDraw.label(c, lamp.0, x + 15, s.height - 11, size: 10.5, color: on ? SpatialFX.ink : SpatialFX.dim)
                }
            }
        }
    }
}

/// A level held for two seconds.
final class SpatialFXHold {
    private var level: Float = -200
    private var time: Double = 0

    func shown(_ now: Float, holding: Bool) -> Float {
        guard holding else { level = -200; return now }
        let t = CFAbsoluteTimeGetCurrent()
        if now >= level || t - time > 2 { level = now; time = t }
        return max(now, level)
    }
}

struct SpatialFXPageKey: View {
    @Environment(\.faceAccent) private var accent
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(on ? SpatialFX.onAccent : SpatialFX.ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .faceKey(on: on, accent: accent, look: .solid)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
