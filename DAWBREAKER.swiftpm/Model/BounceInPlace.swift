// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Bounce in Place: the choices and the rules (UI/BounceInPlaceWindow.swift)
//
// A region's menu › Bounce in Place… opens the Bounce In Place window first; nothing renders
// until its Bounce key. The window holds a Name (the region's name + "_bip", typed over freely)
// and the choices below, kept on this iPad for the next bounce (Restore Defaults puts them back).
// The work: Model/Session+BounceInPlace.swift. Pure (no UIKit, no audio) so
// tools/bounceinplace/check.sh runs these rules on Linux.

/// Where the bounced audio goes.
enum BounceDestination: String, Codable, CaseIterable, Sendable {
    /// A new audio track right under the source track.
    case newTrack
    /// An audio track takes the source track's place (name, colour, mixer settings); the source
    /// track leaves (one undo brings it back).
    case replaceTrack

    var label: String { self == .newTrack ? "New Track" : "Replace Track" }
}

/// How the bounced regions of one track are written.
enum BounceFileMode: String, Codable, CaseIterable, Sendable {
    /// One file from the first region's start to the last one's end (the gaps rendered too).
    case perTrack
    /// One file and one new region for each bounced region.
    case perRegion

    var label: String { self == .perTrack ? "One File per Track" : "One File per Region" }
}

/// What happens to the regions that were bounced (New Track only).
enum BounceSourceAction: String, Codable, CaseIterable, Sendable {
    case mute, leave, delete

    var label: String {
        switch self {
        case .mute: return "Mute"
        case .leave: return "Leave"
        case .delete: return "Delete"
        }
    }
}

/// The bounced file's level.
enum BounceNormalize: String, Codable, CaseIterable, Sendable {
    /// The level as rendered (anything over 0 dBFS clips in the 24-bit file).
    case off
    /// Turned down only when it would go over 0 dBFS, so it never clips; never turned up.
    case preventOverload
    /// The loudest sample lands on 0 dBFS, up or down.
    case on

    var label: String {
        switch self {
        case .off: return "Off"
        case .preventOverload: return "Prevent Overload"
        case .on: return "On"
        }
    }
}

/// The Bounce In Place window's choices. The Name is per bounce and not kept.
struct BounceInPlaceSettings: Codable, Equatable, Sendable {
    var destination: BounceDestination = .newTrack
    var fileMode: BounceFileMode = .perTrack
    var source: BounceSourceAction = .mute
    /// Through the track's Audio FX and Efx Rack; off = the instrument or the regions alone.
    var includeEffects = true
    /// The file keeps rendering past the region's end while effects or the instrument still ring.
    var tailInFile = true
    /// The new region is as long as the file (tail included); off = as long as the original.
    var tailInRegion = true
    /// Through the track's fader and pan (and their automation); off = before them, and the new
    /// track takes over the fader, pan and their automation lanes so it plays back the same.
    var includeVolumePan = true
    var normalize: BounceNormalize = .preventOverload

    static let defaults = BounceInPlaceSettings()

    /// Older saves may lack newer keys: each one missing falls back to its default.
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = BounceInPlaceSettings.defaults
        destination = (try? c.decode(BounceDestination.self, forKey: .destination)) ?? d.destination
        fileMode = (try? c.decode(BounceFileMode.self, forKey: .fileMode)) ?? d.fileMode
        source = (try? c.decode(BounceSourceAction.self, forKey: .source)) ?? d.source
        includeEffects = (try? c.decode(Bool.self, forKey: .includeEffects)) ?? d.includeEffects
        tailInFile = (try? c.decode(Bool.self, forKey: .tailInFile)) ?? d.tailInFile
        tailInRegion = (try? c.decode(Bool.self, forKey: .tailInRegion)) ?? d.tailInRegion
        includeVolumePan = (try? c.decode(Bool.self, forKey: .includeVolumePan)) ?? d.includeVolumePan
        normalize = (try? c.decode(BounceNormalize.self, forKey: .normalize)) ?? d.normalize
    }

    /// Source only means something when the source track stays.
    var sourceApplies: Bool { destination == .newTrack }
    /// The region can only hold a tail the file has.
    var tailInRegionApplies: Bool { tailInFile }
    /// What the region really gets: no tail in the file, none in the region.
    var regionKeepsTail: Bool { tailInFile && tailInRegion }
}

/// Where in the channel the bounce is taken.
enum BounceTap: Equatable, Sendable {
    /// The instrument or regions alone, before every plug-in.
    case source
    /// After the plug-ins, before the fader.
    case afterEffects
    /// After the fader and pan (the plug-ins bypassed for the render when `effects` is false).
    case afterFaderPan(effects: Bool)
}

/// One render: a track's regions from `startBeats` to `endBeats` into one file.
struct BounceJob: Equatable, Sendable {
    var trackID: UUID
    var regionIDs: [UUID]
    var startBeats: Double
    var endBeats: Double
    /// The name of the clip and region this file makes.
    var name: String
    var lengthBeats: Double { endBeats - startBeats }
}

enum BounceInPlace {
    /// Longest tail rendered past the end, in seconds (a long hall still fades out in it).
    static let maximumTailSeconds = 10.0
    /// A tail ends where the sound stays under this for good (−96 dBFS, the 16-bit floor).
    static let tailFloor: Float = 0.000_016
    /// A whisker of quiet kept after the last audible sample, so the end is never cut sharp.
    static let tailPadSeconds = 0.05

    /// The Name box's starting text: the region's name + "_bip".
    static func defaultName(regionName: String) -> String {
        let base = regionName.trimmingCharacters(in: .whitespacesAndNewlines)
        return (base.isEmpty ? "Region" : base) + "_bip"
    }

    /// The typed name, tidied: trimmed; empty falls back to the default.
    static func cleanName(_ typed: String, regionName: String) -> String {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? defaultName(regionName: regionName) : String(t.prefix(100))
    }

    static func tap(_ s: BounceInPlaceSettings) -> BounceTap {
        if s.includeVolumePan { return .afterFaderPan(effects: s.includeEffects) }
        return s.includeEffects ? .afterEffects : .source
    }

    /// The renders for one track's regions (start, end in beats), in song order. One File per
    /// Track: one render over all of them; per Region: one each. Several files are numbered
    /// "Name 1", "Name 2"….
    static func jobs(trackID: UUID, regions: [(id: UUID, start: Double, end: Double)], mode: BounceFileMode, name: String) -> [BounceJob] {
        let sorted = regions.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        guard let first = sorted.first else { return [] }
        switch mode {
        case .perTrack:
            let end = sorted.map(\.end).max() ?? first.end
            return [BounceJob(trackID: trackID, regionIDs: sorted.map(\.id), startBeats: first.start, endBeats: end, name: name)]
        case .perRegion:
            let many = sorted.count > 1
            return sorted.enumerated().map { i, r in
                BounceJob(trackID: trackID, regionIDs: [r.id], startBeats: r.start, endBeats: r.end, name: many ? "\(name) \(i + 1)" : name)
            }
        }
    }

    /// Frames to keep of a render of `rendered` frames whose region part is `base` frames:
    /// with the tail, up to the last sample over the floor (plus a short pad), never under
    /// `base`; without it, exactly `base`.
    static func keptFrames(base: Int64, rendered: Int64, lastAudible: Int64?, tail: Bool, sampleRate: Double) -> Int64 {
        guard tail else { return min(base, rendered) }
        guard let last = lastAudible else { return min(base, rendered) }
        let pad = Int64(tailPadSeconds * sampleRate)
        return min(rendered, max(base, last + 1 + pad))
    }

    /// The gain Normalize puts on a file whose loudest sample is `peak` (linear).
    static func normalizeGain(peak: Float, mode: BounceNormalize) -> Float {
        guard peak.isFinite, peak > 0 else { return 1 }
        switch mode {
        case .off: return 1
        case .preventOverload: return peak > 1 ? 1 / peak : 1
        case .on: return 1 / peak
        }
    }

    /// The last frame of a stereo pair where either side is over the floor (nil = all quiet).
    static func lastAudibleFrame(_ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, count: Int, floor: Float = tailFloor) -> Int? {
        var i = count - 1
        while i >= 0 {
            if abs(left[i]) > floor || abs(right[i]) > floor { return i }
            i -= 1
        }
        return nil
    }

    /// The new region's length in beats: the file's, or the original span's.
    static func regionLengthBeats(job: BounceJob, keptFrames: Int64, sampleRate: Double, tempo: Double, keepTail: Bool) -> Double {
        guard keepTail else { return job.lengthBeats }
        let beats = Double(keptFrames) / max(sampleRate, 1) * max(tempo, 1) / 60
        return max(job.lengthBeats, beats)
    }
}

#if canImport(CoreGraphics)
/// The Bounce In Place window's size and place (UI/BounceInPlaceWindow.swift).
enum BounceInPlaceGeometry {
    static let titleHeight: CGFloat = 52
    static let edge: CGFloat = 14
    static let gap: CGFloat = 18
    static let minimumSize = CGSize(width: 380, height: 300)

    /// The first open: one column, centred in the workspace.
    static func defaultFrame(in bounds: CGSize) -> CGRect {
        let w = min(520, bounds.width), h = min(640, bounds.height)
        return clamp(CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h), in: bounds)
    }

    static func clamp(_ r: CGRect, in bounds: CGSize) -> CGRect {
        WindowFrames.clamp(r, in: bounds, minimum: minimumSize)
    }

    static func dragged(_ r: CGRect, handle: WindowFrames.Handle, by d: CGSize, in bounds: CGSize) -> CGRect {
        WindowFrames.dragged(r, handle: handle, by: d, in: bounds, minimum: minimumSize)
    }
}
#endif
