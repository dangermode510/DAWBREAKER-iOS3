// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Immersive mixing: the pure rules
//
// An immersive project mixes in 3D. The model is the one Atmos music uses:
//   • a BED: a 7.1.2 channel mix (L R C LFE Ls Rs Lrs Rrs Ltm Rtm). A Bed channel is panned
//     across those ten channels like a surround panner.
//   • OBJECTS: up to 118 mono sounds that keep their own position (x, y, z), size and LFE send
//     as metadata, so any room or headphone renderer can place them. Every DAWBREAKER channel is
//     stereo, so an Object channel is two objects (its left and right sides, `spread` apart).
// Only channels that play straight into the master are placed (tracks, aux returns, stack mains
// whose output is Stereo Output); what feeds a bus or a Summing Stack is mixed there in stereo
// and placed with it.
//
// Monitoring renders bed + objects onto 7.1.4 (L R C LFE Ls Rs Lrs Rrs Ltf Rtf Ltr Rtr), then
// folds that down for 5.1.4 / 7.1 / 5.1 speakers, a stereo downmix, or binaural headphones
// (Engine/BinauralRenderer.swift). Export writes the bed and every object to an ADM BWF master
// (Engine/ADMWriter.swift), or the binaural / speaker render to a WAV.
//
// Room coordinates (the ADM's Cartesian ones): x −1 left … +1 right, y −1 back … +1 front,
// z 0 ear height … 1 ceiling. Gains are constant power: Σ g² = 1 for every position and size.

/// The project's immersive switch (Mix › Immersive). Off: the project is a stereo mix as before.
struct ImmersiveMix: Codable, Equatable {
    var enabled = false

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
    }
}

enum ImmersiveRole: String, Codable, CaseIterable, Identifiable {
    case bed, object
    var id: String { rawValue }
    var label: String { self == .bed ? "BED" : "OBJECT" }
}

/// Where one channel sits in the room, saved with the track.
struct ImmersivePlacement: Codable, Equatable {
    var role: ImmersiveRole = .bed
    /// −1 left … +1 right.
    var x: Double = 0
    /// −1 back … +1 front (the default: the front wall, where a stereo mix plays).
    var y: Double = 1
    /// 0 ear height … 1 ceiling.
    var z: Double = 0
    /// 0 a point … 1 the whole room.
    var size: Double = 0
    /// How far the left and right sides sit from `x`: 1 = the front L and R speakers (the default,
    /// so a stereo track sounds as it did), 0 = both sides at the same point.
    var spread: Double = 1
    /// LFE send, dB (−120 = off). Low-passed at 120 Hz on its way to the LFE channel.
    var lfeDecibels: Double = -120

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ImmersivePlacement()
        role = (try? c.decodeIfPresent(ImmersiveRole.self, forKey: .role)) ?? d.role
        x = (try? c.decodeIfPresent(Double.self, forKey: .x)) ?? d.x
        y = (try? c.decodeIfPresent(Double.self, forKey: .y)) ?? d.y
        z = (try? c.decodeIfPresent(Double.self, forKey: .z)) ?? d.z
        size = (try? c.decodeIfPresent(Double.self, forKey: .size)) ?? d.size
        spread = (try? c.decodeIfPresent(Double.self, forKey: .spread)) ?? d.spread
        lfeDecibels = (try? c.decodeIfPresent(Double.self, forKey: .lfeDecibels)) ?? d.lfeDecibels
        clamp()
    }

    mutating func clamp() {
        x = min(max(x, -1), 1); y = min(max(y, -1), 1); z = min(max(z, 0), 1)
        size = min(max(size, 0), 1); spread = min(max(spread, 0), 1); lfeDecibels = min(max(lfeDecibels, -120), 0)
    }

    func value(_ axis: ImmersiveAxis) -> Double {
        switch axis {
        case .x: return x
        case .y: return y
        case .z: return z
        case .size: return size
        case .spread: return spread
        case .lfe: return lfeDecibels
        }
    }

    mutating func set(_ axis: ImmersiveAxis, _ v: Double) {
        let c = min(max(v, axis.range.lowerBound), axis.range.upperBound)
        switch axis {
        case .x: x = c
        case .y: y = c
        case .z: z = c
        case .size: size = c
        case .spread: spread = c
        case .lfe: lfeDecibels = c
        }
    }

    /// The two sides' x: left at x − spread, right at x + spread, kept inside the room.
    var leftX: Double { min(max(x - spread, -1), 1) }
    var rightX: Double { min(max(x + spread, -1), 1) }
}

/// One automatable value of a placement (the 3D panner's controls).
enum ImmersiveAxis: String, Codable, CaseIterable, Identifiable {
    case x, y, z, size, spread, lfe
    var id: String { rawValue }

    var range: ClosedRange<Double> {
        switch self {
        case .x, .y: return -1...1
        case .z, .size, .spread: return 0...1
        case .lfe: return -120...0
        }
    }

    /// Automation lane names (Logic's: Left/Right, Front/Back, Height, Size, Spread, LFE).
    var label: String {
        switch self {
        case .x: return "3D LEFT/RIGHT"
        case .y: return "3D FRONT/BACK"
        case .z: return "3D HEIGHT"
        case .size: return "3D SIZE"
        case .spread: return "3D SPREAD"
        case .lfe: return "3D LFE"
        }
    }

    func text(_ v: Double) -> String {
        switch self {
        case .x: return abs(v) < 0.005 ? "C" : (v < 0 ? String(format: "L%.0f", -v * 100) : String(format: "R%.0f", v * 100))
        case .y: return abs(v) < 0.005 ? "MID" : (v < 0 ? String(format: "B%.0f", -v * 100) : String(format: "F%.0f", v * 100))
        case .z, .size, .spread: return String(format: "%.0f%%", v * 100)
        case .lfe: return v <= -119 ? "OFF" : String(format: "%.1f dB", v)
        }
    }
}

// MARK: - Channels and layouts

/// The monitoring render's channels (7.1.4) and the bed's (7.1.2), in the Dolby / SMPTE order.
enum ImmersiveChannels {
    static let monitorCount = 12
    static let bedCount = 10
    static let monitorNames = ["L", "R", "C", "LFE", "Ls", "Rs", "Lrs", "Rrs", "Ltf", "Rtf", "Ltr", "Rtr"]
    static let bedNames = ["L", "R", "C", "LFE", "Ls", "Rs", "Lrs", "Rrs", "Ltm", "Rtm"]
    static let lfe = 3
    /// The most objects an Atmos master holds (128 tracks − the 10 bed channels).
    static let maxObjects = 118
    /// Every channel is stereo: an Object channel takes two objects.
    static let objectsPerChannel = 2
    static let maxObjectChannels = maxObjects / objectsPerChannel

    /// Speaker directions for the binaural render (azimuth: + left, degrees; elevation, degrees).
    /// The 7.1.4 layout of ITU-R BS.2051 / Dolby's home setup.
    static let monitorDirections: [(azimuth: Double, elevation: Double)] = [
        (30, 0), (-30, 0), (0, 0), (0, -30), (90, 0), (-90, 0), (150, 0), (-150, 0),
        (45, 45), (-45, 45), (135, 45), (-135, 45)
    ]
    /// The bed's speakers for the ADM file (BS.2051 labels and directions).
    static let bedLabels = ["M+030", "M-030", "M+000", "LFE1", "M+090", "M-090", "M+135", "M-135", "U+090", "U-090"]
    static let bedDirections: [(azimuth: Double, elevation: Double)] = [
        (30, 0), (-30, 0), (0, 0), (0, 0), (90, 0), (-90, 0), (135, 0), (-135, 0), (90, 45), (-90, 45)
    ]
}

/// What the immersive mix is heard on (Settings › Audio › Immersive Monitoring, this iPad).
enum ImmersiveMonitor: String, Codable, CaseIterable, Identifiable {
    case binaural, stereo
    case s714 = "7.1.4", s514 = "5.1.4", s71 = "7.1", s51 = "5.1"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .binaural: return "Binaural (Headphones)"
        case .stereo: return "Stereo Downmix"
        default: return "\(rawValue) Speakers"
        }
    }
    var shortLabel: String {
        switch self {
        case .binaural: return "BINAURAL"
        case .stereo: return "STEREO"
        default: return rawValue
        }
    }

    /// Speaker layouts (nil for binaural and stereo, which play on outputs 1-2).
    var layout: SpeakerLayout? {
        switch self {
        case .s714: return .l714
        case .s514: return .l514
        case .s71: return .l71
        case .s51: return .l51
        default: return nil
        }
    }
    /// Outputs the monitoring needs.
    var outputCount: Int { layout?.count ?? 2 }
}

/// A speaker layout the 7.1.4 render folds down to (monitoring and multichannel export).
enum SpeakerLayout: String, Codable, CaseIterable, Identifiable {
    case l714 = "7.1.4", l514 = "5.1.4", l71 = "7.1", l51 = "5.1"
    var id: String { rawValue }

    /// Its channels, in the Dolby / SMPTE order (the order outputs are wired).
    var names: [String] {
        switch self {
        case .l714: return ImmersiveChannels.monitorNames
        case .l514: return ["L", "R", "C", "LFE", "Ls", "Rs", "Ltf", "Rtf", "Ltr", "Rtr"]
        case .l71: return ["L", "R", "C", "LFE", "Ls", "Rs", "Lrs", "Rrs"]
        case .l51: return ["L", "R", "C", "LFE", "Ls", "Rs"]
        }
    }
    var count: Int { names.count }

    /// The fold-down from 7.1.4: for each output channel, the (7.1.4 channel, gain) pairs that feed
    /// it. Channels missing from the layout go to their nearest neighbour at −3 dB (heights to
    /// the layer below: front tops into L / R, rear tops into the surrounds; rear surrounds into
    /// the sides), the usual folds of Dolby's renderer.
    var fold: [[(Int, Float)]] {
        switch self {
        case .l714: return SpeakerLayout.fold714
        case .l514: return SpeakerLayout.fold514
        case .l71: return SpeakerLayout.fold71
        case .l51: return SpeakerLayout.fold51
        }
    }
    // Stored once: the audio thread reads them every block (a computed table would allocate).
    private static let h: Float = 0.70710678
    private static let fold714: [[(Int, Float)]] = (0..<12).map { [($0, 1)] }
    private static let fold514: [[(Int, Float)]] = [[(0, 1)], [(1, 1)], [(2, 1)], [(3, 1)],
                                                    [(4, h), (6, h)], [(5, h), (7, h)],
                                                    [(8, 1)], [(9, 1)], [(10, 1)], [(11, 1)]]
    private static let fold71: [[(Int, Float)]] = [[(0, 1), (8, h)], [(1, 1), (9, h)], [(2, 1)], [(3, 1)],
                                                   [(4, 1)], [(5, 1)], [(6, 1), (10, h)], [(7, 1), (11, h)]]
    private static let fold51: [[(Int, Float)]] = [[(0, 1), (8, h)], [(1, 1), (9, h)], [(2, 1)], [(3, 1)],
                                                   [(4, h), (6, h), (10, h)], [(5, h), (7, h), (11, h)]]

    /// For a WAV file: the WAVE_FORMAT_EXTENSIBLE channel mask, and the file's channel order
    /// (the mask's bit order) as indices into `names`. Side surrounds are SL / SR, rear
    /// surrounds BL / BR, tops TFL / TFR / TBL / TBR.
    var waveMask: UInt32 {
        let FL: UInt32 = 0x1, FR: UInt32 = 0x2, FC: UInt32 = 0x4, LF: UInt32 = 0x8, BL: UInt32 = 0x10, BR: UInt32 = 0x20
        let SL: UInt32 = 0x200, SR: UInt32 = 0x400, TFL: UInt32 = 0x1000, TFR: UInt32 = 0x4000, TBL: UInt32 = 0x8000, TBR: UInt32 = 0x20000
        let front = FL | FR | FC | LF
        switch self {
        case .l714: return front | BL | BR | SL | SR | TFL | TFR | TBL | TBR
        case .l514: return front | SL | SR | TFL | TFR | TBL | TBR
        case .l71: return front | BL | BR | SL | SR
        case .l51: return front | SL | SR
        }
    }
    var waveOrder: [Int] {
        switch self {
        case .l714: return [0, 1, 2, 3, 6, 7, 4, 5, 8, 9, 10, 11]    // BL BR (Lrs Rrs) come before SL SR (Ls Rs)
        case .l514: return Array(0..<10)
        case .l71: return [0, 1, 2, 3, 6, 7, 4, 5]
        case .l51: return Array(0..<6)
        }
    }
}

/// The stereo downmix of the 7.1.4 render (Lo / Ro): centre, surrounds and heights at −3 dB, no LFE.
enum ImmersiveDownmix {
    static let left: [(Int, Float)] = [(0, 1), (2, 0.70710678), (4, 0.70710678), (6, 0.70710678), (8, 0.70710678), (10, 0.70710678)]
    static let right: [(Int, Float)] = [(1, 1), (2, 0.70710678), (5, 0.70710678), (7, 0.70710678), (9, 0.70710678), (11, 0.70710678)]
}

// MARK: - The panner

/// Allocentric (room-based) constant-power panning, the way Atmos renderers place a point:
/// the height picks between the floor and ceiling layers, front / back picks between rows of
/// speakers, left / right pans along each row. Size blends the point into a wider spread of
/// speakers around it (Gaussian by distance), keeping the power at 1.
enum ImmersivePanner {
    private struct Speaker { let x: Double; let y: Double; let z: Double }
    /// 7.1.4 positions in room coordinates (the LFE has none).
    private static let monitorSpeakers: [Speaker?] = [
        Speaker(x: -1, y: 1, z: 0), Speaker(x: 1, y: 1, z: 0), Speaker(x: 0, y: 1, z: 0), nil,
        Speaker(x: -1, y: 0, z: 0), Speaker(x: 1, y: 0, z: 0), Speaker(x: -1, y: -1, z: 0), Speaker(x: 1, y: -1, z: 0),
        Speaker(x: -1, y: 1, z: 1), Speaker(x: 1, y: 1, z: 1), Speaker(x: -1, y: -1, z: 1), Speaker(x: 1, y: -1, z: 1)
    ]
    /// 7.1.2 bed positions (the tops in the middle of the ceiling).
    private static let bedSpeakers: [Speaker?] = [
        Speaker(x: -1, y: 1, z: 0), Speaker(x: 1, y: 1, z: 0), Speaker(x: 0, y: 1, z: 0), nil,
        Speaker(x: -1, y: 0, z: 0), Speaker(x: 1, y: 0, z: 0), Speaker(x: -1, y: -1, z: 0), Speaker(x: 1, y: -1, z: 0),
        Speaker(x: -1, y: 0, z: 1), Speaker(x: 1, y: 0, z: 1)
    ]

    /// Constant-power pan between two neighbours: t 0 → all `a`, 1 → all `b`.
    @inline(__always) private static func pair(_ t: Double) -> (Double, Double) {
        let c = min(max(t, 0), 1) * Double.pi / 2
        return (cos(c), sin(c))
    }

    /// Point gains (size 0) onto the floor row of three (L C R at x −1, 0, 1).
    @inline(__always) private static func frontRow(_ x: Double) -> (Double, Double, Double) {
        if x <= 0 { let (a, b) = pair(x + 1); return (a, b, 0) }
        let (a, b) = pair(x); return (0, a, b)
    }

    /// Point gains for 7.1.4 (12 channels; LFE always 0) into `g`.
    static func monitorPoint(x: Double, y: Double, z: Double, into g: UnsafeMutablePointer<Float>) {
        for i in 0..<12 { g[i] = 0 }
        let (bottom, top) = pair(z)
        // Floor: front row L C R, side row Ls Rs, back row Lrs Rrs.
        let (lr0, lr1) = pair((x + 1) / 2)
        if y >= 0 {
            let (side, front) = pair(y)
            let (l, c, r) = frontRow(x)
            g[0] = Float(bottom * front * l); g[2] = Float(bottom * front * c); g[1] = Float(bottom * front * r)
            g[4] = Float(bottom * side * lr0); g[5] = Float(bottom * side * lr1)
        } else {
            let (side, back) = pair(-y)
            g[4] = Float(bottom * side * lr0); g[5] = Float(bottom * side * lr1)
            g[6] = Float(bottom * back * lr0); g[7] = Float(bottom * back * lr1)
        }
        // Ceiling: front tops and rear tops.
        let (rear, front) = pair((y + 1) / 2)
        g[8] = Float(top * front * lr0); g[9] = Float(top * front * lr1)
        g[10] = Float(top * rear * lr0); g[11] = Float(top * rear * lr1)
    }

    /// Point gains for the 7.1.2 bed (10 channels; LFE always 0) into `g`.
    static func bedPoint(x: Double, y: Double, z: Double, into g: UnsafeMutablePointer<Float>) {
        for i in 0..<10 { g[i] = 0 }
        let (bottom, top) = pair(z)
        let (lr0, lr1) = pair((x + 1) / 2)
        if y >= 0 {
            let (side, front) = pair(y)
            let (l, c, r) = frontRow(x)
            g[0] = Float(bottom * front * l); g[2] = Float(bottom * front * c); g[1] = Float(bottom * front * r)
            g[4] = Float(bottom * side * lr0); g[5] = Float(bottom * side * lr1)
        } else {
            let (side, back) = pair(-y)
            g[4] = Float(bottom * side * lr0); g[5] = Float(bottom * side * lr1)
            g[6] = Float(bottom * back * lr0); g[7] = Float(bottom * back * lr1)
        }
        g[8] = Float(top * lr0); g[9] = Float(top * lr1)
    }

    /// Size: the point gains `g` (`count` channels) blended with a spread over the speakers near
    /// the point, Σ g² kept at 1. Size 0 leaves the point as it is.
    static func applySize(_ size: Double, x: Double, y: Double, z: Double, bed: Bool, gains g: UnsafeMutablePointer<Float>, count: Int) {
        guard size > 0.0005 else { return }
        let s = min(size, 1)
        let speakers = bed ? bedSpeakers : monitorSpeakers
        let sigma: Double = 0.15 + s * 1.6
        let n = min(count, 12)
        // Two passes (the total, then the gains) so nothing is stored: this runs on the audio thread.
        var total = 0.0
        for i in 0..<n { total += weight(speakers[i], x: x, y: y, z: z, sigma: sigma) }
        guard total > 0 else { return }
        for i in 0..<n {
            let p = Double(g[i])
            let w = weight(speakers[i], x: x, y: y, z: z, sigma: sigma) / total
            let blended: Double = (1 - s) * p * p + s * w
            g[i] = Float(blended.squareRoot())
        }
    }

    /// How much of a sized source speaker `sp` gets (a Gaussian of its distance; heights count double).
    @inline(__always) private static func weight(_ sp: Speaker?, x: Double, y: Double, z: Double, sigma: Double) -> Double {
        guard let sp else { return 0 }
        let dx: Double = sp.x - x
        let dy: Double = sp.y - y
        let dz: Double = (sp.z - z) * 2
        let d2: Double = dx * dx + dy * dy + dz * dz
        return exp(-d2 / (2 * sigma * sigma))
    }

    /// Bed gains heard on 7.1.4: the 7.1.2 bed's top middles split between the front and rear tops.
    static func bedToMonitor(_ bed: UnsafePointer<Float>, into g: UnsafeMutablePointer<Float>) {
        for i in 0..<8 { g[i] = bed[i] }
        let h: Float = 0.70710678
        g[8] = bed[8] * h; g[10] = bed[8] * h
        g[9] = bed[9] * h; g[11] = bed[9] * h
    }
}
