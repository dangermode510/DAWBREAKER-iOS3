// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - MIC CHECK's face
//
// The HUD layout (UI/InstrumentHUD.swift): a slim bar of sections, the display as large as the
// face allows, one floating HUD at its foot. The display, on dark glass: the microphone playing
// (its picture, name, kind and sound, ‹ › to step through all 74), the collections (large-diaphragm
// row, small-diaphragm row), the whole chain's curve as it sounds now (`MicCheck.response`, the
// same filters the audio plays) and the collection's microphones as pictures: a tap plays one
// (one undo step). Pictures: Resources/MicCheck/mic_<name>.jpg, loaded once each.

extension SpatialFXTint {
    static let rose = SpatialFXTint(0xE58FA8)
}

enum MicCheckFaces {
    @MainActor static func face(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: FaceAccent(light: SpatialFXTint.rose.color, dark: SpatialFXTint.rose.color)) {
            MicCheckFace()
        })
    }
}

/// The microphone pictures, loaded once each from the bundle (root or its MicCheck folder).
enum MicArt {
    @MainActor private static var cache: [String: UIImage] = [:]
    @MainActor static func image(_ art: String) -> UIImage? {
        let name = "mic_" + art
        if let hit = cache[name] { return hit }
        var found: UIImage?
        for bundle in [Bundle.main] + Bundle.allBundles {
            if let url = bundle.url(forResource: name, withExtension: "jpg") ?? bundle.url(forResource: name, withExtension: "jpg", subdirectory: "MicCheck"),
               let img = UIImage(contentsOfFile: url.path) { found = img; break }
        }
        if let found { cache[name] = found }
        return found
    }
}

private struct MicPicture: View {
    @PaletteWatch() private var palette: ColorPalette
    let art: String
    var body: some View {
        if let img = MicArt.image(art) {
            Image(uiImage: palette.crayon ? CrayonFaceArt.part(img, name: "mic_\(art)") : img).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "mic").resizable().aspectRatio(contentMode: .fit).padding(24).foregroundStyle(FaceGlass.ink.opacity(0.4))
        }
    }
}

struct MicCheckFace: View {
    @EnvironmentObject private var face: FaceState
    /// The collection the pictures show; nil = the playing microphone's.
    @State private var browsing: String?

    private static let sections: [FaceHUDSection] = [
        FaceHUDSection("Placement", [
            .ring("miccheck.distance", "Distance"), .ring("miccheck.axis", "Off axis"),
            .choice("miccheck.pattern", "Pattern"), .choice("miccheck.lowcut", "Low cut")]),
        FaceHUDSection("Character", [.ring("miccheck.drive", "Drive"), .choice("miccheck.source", "Recorded on")]),
        FaceHUDSection("Output", [.ring("miccheck.mix", "Mix"), .slider("miccheck.output", "Output")]),
    ]

    private var micIndex: Int { min(max(face.index("miccheck.mic"), 0), MicCheck.models.count - 1) }
    private var setting: MicCheck.Setting {
        MicCheck.Setting(mic: micIndex, source: face.index("miccheck.source"), pattern: face.index("miccheck.pattern"),
                         lowCut: face.index("miccheck.lowcut"), distanceCM: face.value("miccheck.distance"),
                         axisDegrees: face.value("miccheck.axis"))
    }

    var body: some View {
        let playingCollection = MicCheck.model(micIndex).collection
        FaceHUDLayout(sections: Self.sections) {
            // The picture column takes about a third of the display (200–300 pt), so the
            // collections, curve and grid keep room at every window size.
            GeometryReader { geo in
                HStack(spacing: 10) {
                    MicHero(index: micIndex, pattern: face.index("miccheck.pattern"), step: step)
                        .frame(width: min(300, max(200, geo.size.width * 0.34)))
                    VStack(spacing: 8) {
                        MicCollectionBar(shown: browsing ?? playingCollection, playing: playingCollection) { browsing = $0 }
                        MicCurve(setting: setting)
                            .frame(height: 150)
                        MicGrid(collection: browsing ?? playingCollection, playing: micIndex) { pick($0) }
                    }
                }
            }
        } below: {
            EmptyView()
        }
    }

    private func pick(_ i: Int) { face.tap("miccheck.mic", Double(i)) }

    /// ‹ › on the picture: the next or previous microphone of all 74, the pictures following it.
    private func step(_ by: Int) {
        let n = MicCheck.models.count
        let next = (micIndex + by + n) % n
        pick(next)
        browsing = MicCheck.model(next).collection
    }
}

// MARK: The microphone playing

private struct MicHero: View {
    @Environment(\.faceAccent) private var accent
    let index: Int
    let pattern: Int
    let step: (Int) -> Void

    var body: some View {
        let m = MicCheck.model(index)
        let playingPattern = MicCheck.playingPattern(m, pattern)
        FaceScreen {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(m.collection).font(.system(size: 11, weight: .bold)).kerning(1.2).foregroundStyle(accent)
                    Spacer()
                    Text(m.large ? "LARGE" : "SMALL").font(.system(size: 10, weight: .bold)).kerning(1).foregroundStyle(FaceGlass.ink.opacity(0.7))
                }
                ZStack {
                    MicPicture(art: m.art)
                        .frame(maxWidth: .infinity, maxHeight: 250)
                        .id(m.art)
                        .transition(.opacity)
                    HStack {
                        arrow("chevron.left", "Previous microphone") { step(-1) }
                        Spacer()
                        arrow("chevron.right", "Next microphone") { step(1) }
                    }
                }
                .animation(.easeOut(duration: 0.15), value: m.art)
                Text(m.name).font(.system(size: 22, weight: .heavy)).foregroundStyle(FaceGlass.ink).lineLimit(1).minimumScaleFactor(0.6)
                Text(m.body.title + " · " + (m.multi ? playingPattern.title.lowercased() + " (switchable)" : playingPattern.title.lowercased()))
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(FaceGlass.ink.opacity(0.7))
                Text(m.sound).font(.system(size: 12.5)).foregroundStyle(FaceGlass.ink.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(12)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(m.name), \(m.kindLine). \(m.sound)")
    }

    private func arrow(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .bold)).foregroundStyle(FaceGlass.ink.opacity(0.8))
                .frame(width: 44, height: 44)
                .background(Circle().fill(FaceGlass.ink.opacity(0.08)).frame(width: 30, height: 30))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: Collections

private struct MicCollectionBar: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.faceAccent) private var accent
    let shown: String
    /// The collection of the microphone playing: marked with a dot while another is browsed.
    let playing: String
    let pick: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("LARGE", MicCheck.largeCollections)
            row("SMALL", MicCheck.smallCollections)
        }
    }

    private func row(_ title: String, _ names: [String]) -> some View {
        HStack(spacing: 5) {
            Text(title).font(.system(size: 10, weight: .bold)).kerning(1).foregroundStyle(palette.textSecondary).frame(width: 44, alignment: .leading)
            // Names are never cut short: a row wider than the column scrolls sideways.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(names, id: \.self) { chip($0) }
                }
            }
        }
    }

    /// Drawn 28 pt tall; the press area is the row's full 44 pt.
    private func chip(_ name: String) -> some View {
        let lit = name == shown
        let holdsPlaying = name == playing && !lit
        return Button { pick(name) } label: {
            HStack(spacing: 4) {
                if holdsPlaying {
                    Circle().fill(accent).frame(width: 5, height: 5)
                }
                Text(name).font(.system(size: 11, weight: lit ? .bold : .semibold)).lineLimit(1).fixedSize()
                Text("\(MicCheck.members(name).count)").font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(palette.textSecondary)
            }
            .foregroundStyle(palette.textPrimary)
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7).fill(lit ? accent.opacity(0.28) : palette.textPrimary.opacity(0.07)))
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name), \(MicCheck.members(name).count) microphones" + (holdsPlaying ? ", playing microphone here" : ""))
        .accessibilityAddTraits(lit ? .isSelected : [])
    }
}

// MARK: The curve

/// The whole chain's response, 20 Hz – 20 kHz, ±18 dB: what the take gets from the microphone,
/// SOURCE, PATTERN, DISTANCE, AXIS and LOW CUT together (DRIVE adds harmonics, not tone).
private struct MicCurve: View {
    @Environment(\.faceAccent) private var accent
    let setting: MicCheck.Setting
    private static let freqs: [Double] = (0..<160).map { 20 * pow(1_000, Double($0) / 159) }
    private static let range = 18.0

    var body: some View {
        let db = MicCheck.response(setting, frequencies: Self.freqs)
        FaceScreen(corner: 10) {
            Canvas { ctx, size in
                let r = CGRect(origin: .zero, size: size).insetBy(dx: 10, dy: 10)
                func x(_ f: Double) -> CGFloat { r.minX + r.width * CGFloat(log10(f / 20) / 3) }
                func y(_ d: Double) -> CGFloat { r.midY - r.height / 2 * CGFloat(min(max(d, -Self.range), Self.range) / Self.range) }
                var grid = Path()
                for f in [50.0, 100, 200, 500, 1_000, 2_000, 5_000, 10_000] { grid.move(to: CGPoint(x: x(f), y: r.minY)); grid.addLine(to: CGPoint(x: x(f), y: r.maxY)) }
                for d in [-12.0, -6, 6, 12] { grid.move(to: CGPoint(x: r.minX, y: y(d))); grid.addLine(to: CGPoint(x: r.maxX, y: y(d))) }
                ctx.stroke(grid, with: .color(FaceGlass.ink.opacity(0.07)), lineWidth: 1)
                var zero = Path()
                zero.move(to: CGPoint(x: r.minX, y: y(0))); zero.addLine(to: CGPoint(x: r.maxX, y: y(0)))
                ctx.stroke(zero, with: .color(FaceGlass.ink.opacity(0.22)), lineWidth: 1)
                var line = Path()
                for (k, f) in Self.freqs.enumerated() {
                    let p = CGPoint(x: x(f), y: y(db[k]))
                    if k == 0 { line.move(to: p) } else { line.addLine(to: p) }
                }
                var fill = line
                fill.addLine(to: CGPoint(x: r.maxX, y: y(0))); fill.addLine(to: CGPoint(x: r.minX, y: y(0))); fill.closeSubpath()
                ctx.fill(fill, with: .color(accent.opacity(0.16)))
                ctx.stroke(line, with: .color(accent), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                for (f, t) in [(100.0, "100"), (1_000.0, "1k"), (10_000.0, "10k")] {
                    ctx.draw(Text(t).font(.system(size: 9.5, weight: .semibold)).foregroundColor(FaceGlass.ink.opacity(0.62)),
                             at: CGPoint(x: x(f) + 3, y: r.maxY - 5), anchor: .bottomLeading)
                }
                for d in [-12.0, 12] {
                    ctx.draw(Text(String(format: "%+.0f", d)).font(.system(size: 9.5, weight: .semibold)).foregroundColor(FaceGlass.ink.opacity(0.62)),
                             at: CGPoint(x: r.minX + 2, y: y(d) - 2), anchor: .bottomLeading)
                }
            }
            .overlay(alignment: .topLeading) {
                FaceScreenCaption(left: "WHAT THE TAKE GETS", right: nil).padding(.horizontal, 12).padding(.top, 8)
            }
        }
        .accessibilityLabel("Frequency curve of the microphone as set")
    }
}

// MARK: The collection's microphones

private struct MicGrid: View {
    @Environment(\.faceAccent) private var accent
    let collection: String
    let playing: Int
    let pick: (Int) -> Void

    var body: some View {
        FaceScreen(corner: 10) {
            ScrollView(.vertical, showsIndicators: true) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96, maximum: 120), spacing: 8)], spacing: 8) {
                    ForEach(MicCheck.members(collection), id: \.self) { i in
                        cell(i)
                    }
                }
                .padding(10)
                // Room under the last row for the HUD floating at the display's foot.
                .padding(.bottom, 150)
            }
        }
    }

    private func cell(_ i: Int) -> some View {
        let m = MicCheck.model(i)
        let lit = i == playing
        return Button { pick(i) } label: {
            VStack(spacing: 4) {
                MicPicture(art: m.art).frame(height: 92)
                Text(m.name).font(.system(size: 10.5, weight: lit ? .bold : .semibold))
                    .foregroundStyle(lit ? accent : FaceGlass.ink.opacity(0.85))
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
                    .frame(height: 28)
            }
            .padding(6)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8).fill(lit ? accent.opacity(0.18) : FaceGlass.ink.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(lit ? accent : Color.clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(m.name)
        .accessibilityHint(m.sound)
        .accessibilityAddTraits(lit ? .isSelected : [])
    }
}
