// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from BreakBoss. Renamed types: see Stock/BreakBoss/PORT_NOTES.md.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - What Face 2 shares with the rest of BreakBoss
//
// BreakBoss inside DAWBREAKER is only its Face 2 sequencer (Tyrone, Nov 5 2026): Face 1 (the
// faceplate), its pads and scope, the tutorial, the performance pads, the material test and the
// bug reporter are gone. These are the pieces of the old faceplate files that Face 2, its menus
// and the SAMPLER still use.

// MARK: - Dropping sound files on pads (faceplate pads and drum roll channels)

extension KnockController {
    /// Loads a dropped audio file onto a pad (WAV, AIFF, CAF, MP3, M4A, FLAC…).
    func importDropped(_ providers: [NSItemProvider], toPad pad: Int) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                if let url { DispatchQueue.main.async { self?.importSample(url, toPad: pad) } }
            }
            return true
        }
        guard provider.hasItemConformingToTypeIdentifier(UTType.audio.identifier) else { return false }
        provider.loadFileRepresentation(forTypeIdentifier: UTType.audio.identifier) { [weak self] url, _ in
            guard let url else { return }
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: copy)
            try? FileManager.default.copyItem(at: url, to: copy)
            DispatchQueue.main.async { self?.importSample(copy, toPad: pad) }
        }
        return true
    }
}

// MARK: - Sounds dragged from DAWBREAKER's Library (Tyrone, Nov 5)

extension LibrarySound {
    /// A sound dragged from DAWBREAKER's Library (a Sample Folder file, UI/DragPayload.swift), ready to
    /// land on a Face 2 track header or a Step Sequencer row. The file is copied out while its Sample
    /// Folder's access is open (a URL that went through a drag has lost it), and the copy is what loads.
    static func fromLibrary(_ payload: DragPayload) -> LibrarySound? {
        guard payload.kind == .sample, let url = payload.fileURL else { return nil }
        return payload.withScope { copied(url, pack: "LIBRARY") }
    }

    /// A sound file picked with Import from Files… or dragged in from the Files app: copied while its
    /// security scope is open (the pick's scope ends when this returns).
    static func fromFile(_ url: URL) -> LibrarySound? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return copied(url, pack: "IMPORTED")
    }

    private static func copied(_ url: URL, pack: String) -> LibrarySound? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LibraryDrops", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let id = UUID().uuidString
        let copy = folder.appendingPathComponent(id + "-" + url.lastPathComponent)
        guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { return nil }
        return LibrarySound(id: "file:" + id, url: copy, name: url.deletingPathExtension().lastPathComponent.uppercased(),
                            type: SoundType.guess(url.lastPathComponent), pack: pack, user: true)
    }
}

// MARK: - Placement helpers

extension View {
    /// Sizes and places a view over a rectangle given in art pixels: [x0, y0, x1, y1].
    func place(_ r: [Double], _ s: CGFloat) -> some View {
        let rect = r.count == 4 ? CGRect(x: r[0], y: r[1], width: r[2] - r[0], height: r[3] - r[1]) : .zero
        return self
            .frame(width: rect.width * s, height: rect.height * s)
            .position(x: rect.midX * s, y: rect.midY * s)
    }
}

extension SoundMode {
    /// The mode's light on notes and lamps: red on Modern, cream on Vintage, blue on Texture.
    var lightColor: Color {
        switch self {
        case .modern: return Color(red: 1, green: 0.20, blue: 0.14)
        case .vintage: return Color(red: 1, green: 0.93, blue: 0.62)
        case .texture: return Color(red: 0.25, green: 0.62, blue: 1)
        }
    }
}

/// Each face's light, taken off its picture (the scope trace and lamps): red on Modern Black and
/// Platinum, blue on Texture, amber on Vintage.
struct FaceLight {
    let core: Color
    let glow: Color
    /// The two colours as 0...1 RGB, for blending between them.
    let coreRGB: SIMD3<Double>
    let glowRGB: SIMD3<Double>

    init(core: SIMD3<Double>, glow: SIMD3<Double>) {
        coreRGB = core / 255; glowRGB = glow / 255
        self.core = Color(red: coreRGB.x, green: coreRGB.y, blue: coreRGB.z)
        self.glow = Color(red: glowRGB.x, green: glowRGB.y, blue: glowRGB.z)
    }

    static func of(_ face: String) -> FaceLight {
        switch face {
        case "texture": return FaceLight(core: [189, 236, 254], glow: [24, 100, 220])
        case "vintage": return FaceLight(core: [255, 250, 185], glow: [236, 186, 72])
        case "platinum": return FaceLight(core: [253, 159, 90], glow: [214, 50, 22])
        default: return FaceLight(core: [255, 198, 142], glow: [232, 52, 24])
        }
    }

    /// Between the face's two colours: 0 = its deep glow, 1 = its bright core.
    func blend(_ t: Double) -> Color {
        let c = glowRGB + (coreRGB - glowRGB) * min(1, max(0, t))
        return Color(red: c.x, green: c.y, blue: c.z)
    }
}

/// An invisible button that darkens a little while pressed (like a real button going in).
struct PressableArea: View {
    /// Held for half a second (optional): this instead of `action`.
    var longAction: (() -> Void)? = nil
    let action: () -> Void
    @State private var down = false
    @State private var downAt = Date()

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Color.black.opacity(down ? 0.3 : 0.001))
            .scaleEffect(down ? 0.96 : 1)
            .animation(.easeOut(duration: 0.08), value: down)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !down { down = true; downAt = Date() } }
                    .onEnded { g in
                        down = false
                        guard abs(g.translation.width) < 40 && abs(g.translation.height) < 40 else { return }
                        if let longAction, Date().timeIntervalSince(downAt) > 0.5 { longAction() } else { action() }
                    }
            )
    }
}

// MARK: - Knobs

/// How heavy the knobs turn (Tyrone, Oct 28: "they feel AI"): a long throw like a real pot, and
/// the first few points of a drag only take up the slack, so a touch never nudges the value.
enum KnobFeel {
    /// Points of drag for the whole travel (Face 2's knobs and the SAMPLER's).
    static let small: CGFloat = 400
    static let slack: CGFloat = 5

    static func delta(_ t: CGSize, travel: CGFloat) -> Float {
        let raw = -t.height + t.width * 0.6
        let moved = raw > 0 ? max(0, raw - slack) : min(0, raw + slack)
        return Float(moved / travel)
    }

    /// Pointer travel: 135° either side of straight up, like the printed scale.
    static func angle(_ v: Float) -> Double { -135 + 270 * Double(v) }
}

// MARK: - Resources

/// Swift Playgrounds doesn't always make SwiftPM's resource accessor for app packages, and
/// may put processed resources in the app, in a Resources folder or in a .bundle: look everywhere.
func knockResourceURL(_ name: String, _ ext: String) -> URL? {
    let filename = "\(name).\(ext)"
    for bundle in [Bundle.main] + Bundle.allBundles + Bundle.allFrameworks {
        if let url = bundle.url(forResource: name, withExtension: ext) { return url }
    }
    guard let root = Bundle.main.resourceURL else { return nil }
    for candidate in [root.appendingPathComponent(filename), root.appendingPathComponent("Resources").appendingPathComponent(filename)]
    where FileManager.default.fileExists(atPath: candidate.path) {
        return candidate
    }
    if let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
        for case let url as URL in walker where url.lastPathComponent == filename { return url }
    }
    return nil
}
