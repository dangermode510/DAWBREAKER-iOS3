// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Spatial look of the stock Audio FX and MIDI FX faces
//
// Smoked glass over a steel-blue field, machined metal knobs with a pointer and the value under
// them, dark wells for every display, and one muted accent per plug-in. A face turns it on with
// the `spatialFX` environment value; the shared pieces (StockFaceHybrid, InstrumentFaceKit,
// VirtualKnob) read it and draw this look instead of their own. Instruments, the vintage
// hardware faces and the 500-series never set it, so they are unchanged. Inside it
// `@PaletteWatch` gives the dark face palette, so text stays readable on a light shell.
// Static gradients only: nothing here runs a timer, a blur or a redraw.

private struct SpatialFXKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True inside a stock effect's Spatial face.
    var spatialFX: Bool {
        get { self[SpatialFXKey.self] }
        set { self[SpatialFXKey.self] = newValue }
    }
}

/// An accent as numbers (the spectrogram mixes it into pixels) and as a colour.
struct SpatialFXTint {
    let red: Double
    let green: Double
    let blue: Double

    init(_ hex: UInt32) {
        red = Double((hex >> 16) & 255) / 255
        green = Double((hex >> 8) & 255) / 255
        blue = Double(hex & 255) / 255
    }

    var color: Color { Color(red: red, green: green, blue: blue) }

    static let ice = SpatialFXTint(0x33BCEB)
    static let amber = SpatialFXTint(0xFFAA33)
    static let brick = SpatialFXTint(0xF07145)
    static let sage = SpatialFXTint(0x70D34B)
    static let pewter = SpatialFXTint(0xCDD2DA)
    static let teal = SpatialFXTint(0x27C9AC)
    static let sand = SpatialFXTint(0xE9B937)
    static let copper = SpatialFXTint(0xF29145)
    static let slate = SpatialFXTint(0x538FEF)
    static let leaf = SpatialFXTint(0x65D743)
    static let red = SpatialFXTint(0xE0483F)
}

/// What a face's live column shows, top to bottom.
enum SpatialFXDisplay: String, CaseIterable {
    case spectrum, wave, field, gram, reduction, meters, correlation, transfer, scope

    var title: String {
        switch self {
        case .spectrum: return "Spectrum, in and out"
        case .wave: return "Waveform"
        case .field: return "Stereo field"
        case .gram: return "Spectrogram"
        case .reduction: return "Gain reduction"
        case .meters: return "Levels"
        case .correlation: return "Correlation"
        case .transfer: return "In against out"
        case .scope: return "Oscilloscope"
        }
    }

    /// A share of the column's height.
    var weight: CGFloat {
        switch self {
        case .field: return 1.5
        case .reduction, .correlation: return 0.7
        default: return 1
        }
    }
}

/// A plug-in's accent and live column.
struct SpatialFXLook {
    let tint: SpatialFXTint
    let displays: [SpatialFXDisplay]
}

enum SpatialFX {
    static var ink: Color { ShellTheme.isCrayon ? CrayonFaceArt.ink : Color(red: 0.93, green: 0.95, blue: 0.97) }
    static var dim: Color { ShellTheme.isCrayon ? CrayonFaceArt.ink.opacity(0.75) : Color.white.opacity(0.55) }
    static var grid: Color { ShellTheme.isCrayon ? CrayonFaceArt.ink.opacity(0.14) : Color.white.opacity(0.06) }
    static var axis: Color { ShellTheme.isCrayon ? CrayonFaceArt.ink.opacity(0.25) : Color.white.opacity(0.14) }
    /// Ink on a lit key.
    static let onAccent = Color(red: 0.04, green: 0.05, blue: 0.06)
    static let clip = Color(red: 1.0, green: 0.35, blue: 0.28)
    /// The live column's width on a face's canvas.
    static let side: CGFloat = 320

    static func look(_ typeID: String) -> SpatialFXLook {
        looks[typeID] ?? SpatialFXLook(tint: .ice, displays: [.spectrum, .wave, .field])
    }

    private static let looks: [String: SpatialFXLook] = {
        var m: [String: SpatialFXLook] = [:]
        func add(_ id: String, _ tint: SpatialFXTint, _ displays: [SpatialFXDisplay]) {
            m["danger." + id] = SpatialFXLook(tint: tint, displays: displays)
        }
        // EQ
        add("truephase", .pewter, [.wave, .meters])
        add("mirror", .teal, [.wave, .field])
        add("defuse", .sage, [.gram, .wave])
        add("consoleechannel", .amber, [])
        // Dynamics
        add("studioadaptivelimiter", .sage, [.spectrum, .field])
        add("studiocompressor", .ice, [.spectrum, .reduction, .meters])
        add("studiodeesser", .sand, [.spectrum, .gram])
        add("studioenveloper", .copper, [.spectrum, .meters])
        add("studioexpander", .teal, [.spectrum, .meters])
        add("studiolimiter", .brick, [.spectrum, .meters])
        add("studiomultipressor", .amber, [.spectrum, .field])
        add("studionoisegate", .slate, [.spectrum, .meters])
        add("finisher", .amber, [])
        add("impact", .sand, [.wave, .spectrum])
        add("quadpress", .amber, [.wave, .field])
        add("spectralpress", .copper, [.gram, .wave])
        // Distortion
        add("mangle", .sage, [.spectrum, .wave])
        add("supersampler", .sage, [.scope, .wave])
        add("stockexciter", .sand, [.spectrum, .wave])
        add("studiobitcrusher", .leaf, [.spectrum, .field])
        add("studiocolorglow", .copper, [.spectrum, .field])
        add("studioclipdistortion", .brick, [.spectrum, .meters])
        add("studiodistortion", .brick, [.spectrum, .meters])
        add("studiodistortionplus", .slate, [.spectrum, .meters])
        add("studiooverdrive", .amber, [.spectrum, .meters])
        add("studiophasedistortion", .ice, [.spectrum, .field])
        add("scorch", .copper, [.wave, .field])
        // Delay and reverb
        add("dust", .sand, [.wave, .field])
        add("studioecho", .sage, [.spectrum, .field])
        add("studiodelaydesigner", .sage, [.wave, .field])
        add("studiosampledelay", .slate, [.spectrum, .field])
        add("studiostereodelay", .teal, [.spectrum, .field])
        add("studiotapedelay", .amber, [.spectrum, .field])
        add("tapgrid", .sage, [.wave, .field])
        add("afterlife", .pewter, [.gram, .field])
        add("halo", .sand, [.gram, .field])
        // Modulation and performance
        add("stockchorus", .slate, [.scope, .field])
        add("detonator", .brick, [.wave, .spectrum])
        add("stockensemble", .sand, [.wave, .field])
        add("stockflanger", .brick, [.spectrum, .gram])
        add("fracture", .slate, [.wave, .gram])
        add("memory", .sand, [.spectrum, .field])
        add("motionpad", .slate, [.spectrum, .field])
        add("stockphaser", .teal, [.gram, .field])
        add("pulsecurve", .sage, [.wave, .spectrum])
        add("scanner", .amber, [.scope, .field])
        add("timebomb", .brick, [.wave, .gram])
        // Pitch and voice
        add("bunker", .amber, [.spectrum, .wave])
        add("vocalformant", .ice, [.spectrum, .wave])
        add("phantom", .pewter, [.gram, .field])
        add("pitchline", .ice, [])
        add("shapeshift", .sage, [.spectrum, .field])
        add("swingshift", .teal, [.wave, .spectrum])
        add("resonance", .sand, [.spectrum, .field])
        add("shrapnel", .brick, [.spectrum, .wave])
        add("wiretap", .sage, [.spectrum, .gram])
        // Imaging, metering, utility
        add("blastradius", .sage, [.field, .correlation])
        add("studiodirectionmixer", .copper, [.spectrum, .correlation])
        add("studiostereospread", .ice, [.spectrum, .correlation, .meters])
        add("studiobpmcounter", .amber, [.wave, .spectrum])
        add("studiocorrelation", .teal, [.field, .meters])
        add("levelmeter", .sage, [.wave, .spectrum])
        add("lufsmeter", .ice, [.wave, .meters])
        add("studiotuner", .leaf, [.scope, .spectrum])
        add("studiogain", .copper, [.meters, .field])
        add("hush", .slate, [.gram, .wave])
        add("miccheck", .rose, [])
        add("studioio", .brick, [.wave, .meters])
        add("lockstep", .ice, [.spectrum, .field])
        add("offset", .copper, [.spectrum, .field])
        add("outpost", .copper, [.wave, .meters])
        add("studiotestoscillator", .sage, [.spectrum, .meters])
        return m
    }()
}

// MARK: Machined knob

/// The scale round a knob: 21 marks, every fifth longer.
struct SpatialFXTicks: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let outer: CGFloat = min(rect.width, rect.height) / 2
        for i in 0...20 {
            let angle = CGFloat((KnobTurn.angle(Double(i) / 20) - 90) * Double.pi / 180)
            let length: CGFloat = outer * (i % 5 == 0 ? 0.13 : 0.07)
            let inner: CGFloat = outer - length
            p.move(to: CGPoint(x: c.x + cos(angle) * inner, y: c.y + sin(angle) * inner))
            p.addLine(to: CGPoint(x: c.x + cos(angle) * outer, y: c.y + sin(angle) * outer))
        }
        return p
    }
}

/// The knob's picture: marks, the value along its ring, a turned metal cap and its pointer.
struct SpatialFXKnobArt: View {
    @PaletteWatch() private var palette: ColorPalette
    let normalized: Double
    let origin: Double
    let diameter: CGFloat
    let accent: Color
    let turning: Bool

    var body: some View {
        let ring: CGFloat = max(2, diameter * 0.05)
        let arc: CGFloat = diameter * 0.8
        let cap: CGFloat = diameter * 0.68
        ZStack {
            SpatialFXTicks()
                .stroke(palette.crayon ? CrayonFaceArt.ink.opacity(0.6) : Color.white.opacity(0.28), lineWidth: 1)
                .frame(width: diameter, height: diameter)
            KnobArc(from: 0, to: 1)
                .stroke(palette.crayon ? CrayonFaceArt.ink.opacity(0.24) : Color.black.opacity(0.7), style: StrokeStyle(lineWidth: ring + 1, lineCap: .round))
                .frame(width: arc, height: arc)
            KnobArc(from: origin, to: normalized)
                .stroke(accent, style: StrokeStyle(lineWidth: ring, lineCap: .round))
                .frame(width: arc, height: arc)
            Circle()
                .fill(palette.crayon ? CrayonFaceArt.paper : StockHybrid.tone(0x282B30))
                .overlay(Circle().strokeBorder(turning ? accent : palette.crayon ? CrayonFaceArt.ink.opacity(0.7) : Color.white.opacity(0.22), lineWidth: 1))
                .frame(width: cap, height: cap)
            Capsule()
                .fill(palette.crayon ? CrayonFaceArt.ink : Color.white)
                .frame(width: max(2, diameter * 0.035), height: cap * 0.3)
                .offset(y: -cap * 0.29)
                .rotationEffect(.degrees(KnobTurn.angle(normalized)))
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}

/// A face knob in the Spatial look: the art with its value in the gap under it. The same square
/// as `FaceDial`, so no face's layout moves.
struct SpatialFXDial: View {
    let normalized: Double
    let origin: Double
    let size: CGFloat
    let value: String
    let unit: String?
    let title: String?
    let accent: Color
    let turning: Bool

    var body: some View {
        let d: CGFloat = size * 0.9
        ZStack(alignment: .bottom) {
            SpatialFXKnobArt(normalized: normalized, origin: origin, diameter: d, accent: accent, turning: turning)
                .frame(maxHeight: .infinity, alignment: .top)
            VStack(spacing: 0) {
                if let title {
                    Text(title)
                        .font(.system(size: max(7, size * 0.11), weight: .semibold))
                        .foregroundStyle(SpatialFX.dim)
                }
                Text(unit == nil ? value : value + " " + (unit ?? ""))
                    .font(.system(size: max(9, size * 0.155), weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(SpatialFX.ink)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        }
        .frame(width: size + 4, height: size + 4)
        .accessibilityHidden(true)
    }
}

// MARK: Wells and the face's frame

/// A dark display well with its title.
struct SpatialFXWell<Content: View>: View {
    @PaletteWatch() private var palette: ColorPalette
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, title.isEmpty ? 6 : 25)
            .padding([.horizontal, .bottom], 6)
            .background { if palette.crayon { CrayonFacePaper().clipShape(shape) } else { shape.fill(StockHybrid.tone(0x0C0E12)) } }
            .overlay(alignment: .topLeading) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SpatialFX.dim)
                    .lineLimit(1)
                    .padding(.leading, 11)
                    .padding(.top, 7)
                    .allowsHitTesting(false)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(palette.crayon ? CrayonFaceArt.ink.opacity(0.72) : Color.white.opacity(0.16), lineWidth: 1)
                .allowsHitTesting(false))
    }
}

/// An effect's face with its live column beside it, on one canvas scaled to the window.
struct SpatialFXFrame<Content: View>: View {
    @StateObject private var feed: SpatialFXFeed
    private let design: CGSize
    private let displays: [SpatialFXDisplay]
    private let content: () -> Content

    init(instance: KitInstance, design: CGSize, look: SpatialFXLook, @ViewBuilder content: @escaping () -> Content) {
        _feed = StateObject(wrappedValue: SpatialFXFeed(instance: instance, tint: look.tint))
        self.design = design
        displays = look.displays
        self.content = content
    }

    var body: some View {
        let side: CGFloat = displays.isEmpty ? 0 : SpatialFX.side
        FaceCanvas(design: CGSize(width: design.width + side, height: design.height)) {
            HStack(spacing: 0) {
                content()
                    .frame(width: design.width, height: design.height)
                if !displays.isEmpty {
                    column
                        .padding(.vertical, KitFaceLayout.gap)
                        .padding(.trailing, KitFaceLayout.gap)
                        .frame(width: side, height: design.height)
                }
            }
        }
        .environmentObject(feed)
    }

    private var column: some View {
        GeometryReader { g in
            let gap: CGFloat = KitFaceLayout.gap
            let total: CGFloat = displays.reduce(CGFloat(0)) { $0 + $1.weight }
            let room: CGFloat = max(g.size.height - gap * CGFloat(displays.count - 1), 1)
            VStack(spacing: gap) {
                ForEach(displays, id: \.self) { d in
                    SpatialFXDisplayView(kind: d)
                        .frame(height: room * d.weight / max(total, 0.1))
                }
            }
        }
    }
}
