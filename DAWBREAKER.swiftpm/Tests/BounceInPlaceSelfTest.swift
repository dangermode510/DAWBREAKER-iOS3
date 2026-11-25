// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Self-test: Bounce in Place, R BOUNCE IN PLACE
//
// The window's defaults, the saved choices (older saves missing keys), the prefilled name, the
// tap each switch combination picks, one file per track vs per region, the tail kept or cut,
// Normalize's gain, the region's length with and without the tail, and the window's size.
// Pure: run on Linux by tools/bounceinplace/check.sh.

enum BounceInPlaceSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        settings(check)
        names(check)
        taps(check)
        jobs(check)
        tails(check)
        normalize(check)
        #if canImport(CoreGraphics)
        window(check)
        #endif
    }

    private static func settings(_ check: (Bool, String) -> Void) {
        let d = BounceInPlaceSettings.defaults
        check(d.destination == .newTrack && d.fileMode == .perTrack && d.source == .mute,
              "R BOUNCE IN PLACE: defaults must be New Track, One File per Track, Mute")
        check(d.includeEffects && d.tailInFile && d.tailInRegion && d.includeVolumePan && d.normalize == .preventOverload,
              "R BOUNCE IN PLACE: every Include switch must start on and Normalize on Prevent Overload")
        var s = d
        s.destination = .replaceTrack; s.fileMode = .perRegion; s.source = .delete
        s.includeEffects = false; s.tailInRegion = false; s.normalize = .on
        let back = (try? JSONEncoder().encode(s)).flatMap { try? JSONDecoder().decode(BounceInPlaceSettings.self, from: $0) }
        check(back == s, "R BOUNCE IN PLACE: the choices must come back exactly as saved")
        let old = try? JSONDecoder().decode(BounceInPlaceSettings.self, from: Data(#"{"source":"leave","normalize":"off"}"#.utf8))
        check(old?.source == .leave && old?.normalize == .off && old?.includeEffects == true && old?.destination == .newTrack,
              "R BOUNCE IN PLACE: a save missing keys must keep what it has and default the rest")
        check(!BounceInPlaceSettings(destinationReplace: true).sourceApplies && d.sourceApplies,
              "R BOUNCE IN PLACE: Source applies to New Track only")
        var t = d; t.tailInFile = false
        check(!t.tailInRegionApplies && !t.regionKeepsTail, "R BOUNCE IN PLACE: no tail in the file means none in the region")
        check(BounceDestination.allCases.map(\.label) == ["New Track", "Replace Track"]
              && BounceFileMode.allCases.map(\.label) == ["One File per Track", "One File per Region"]
              && BounceSourceAction.allCases.map(\.label) == ["Mute", "Leave", "Delete"]
              && BounceNormalize.allCases.map(\.label) == ["Off", "Prevent Overload", "On"],
              "R BOUNCE IN PLACE: the menus must read as the window shows them, in that order")
    }

    private static func names(_ check: (Bool, String) -> Void) {
        check(BounceInPlace.defaultName(regionName: "Untitled") == "Untitled_bip", "R BOUNCE IN PLACE: the name must be the region's + _bip")
        check(BounceInPlace.defaultName(regionName: "  ") == "Region_bip", "R BOUNCE IN PLACE: a blank region name must still give a name")
        check(BounceInPlace.cleanName("  Keys  ", regionName: "Verse") == "Keys", "R BOUNCE IN PLACE: a typed name is trimmed")
        check(BounceInPlace.cleanName(" ", regionName: "Verse") == "Verse_bip", "R BOUNCE IN PLACE: an emptied name falls back to the default")
    }

    private static func taps(_ check: (Bool, String) -> Void) {
        var s = BounceInPlaceSettings.defaults
        check(BounceInPlace.tap(s) == .afterFaderPan(effects: true), "R BOUNCE IN PLACE: effects + volume/pan must tap after the fader and pan")
        s.includeEffects = false
        check(BounceInPlace.tap(s) == .afterFaderPan(effects: false), "R BOUNCE IN PLACE: volume/pan without effects must tap after the fader, plug-ins bypassed")
        s.includeVolumePan = false
        check(BounceInPlace.tap(s) == .source, "R BOUNCE IN PLACE: neither must tap the source alone")
        s.includeEffects = true
        check(BounceInPlace.tap(s) == .afterEffects, "R BOUNCE IN PLACE: effects only must tap after the plug-ins, before the fader")
    }

    private static func jobs(_ check: (Bool, String) -> Void) {
        let track = UUID(), a = UUID(), b = UUID(), c = UUID()
        let rs: [(id: UUID, start: Double, end: Double)] = [(id: b, start: 8, end: 12), (id: a, start: 0, end: 4), (id: c, start: 16, end: 16)]
        let one = BounceInPlace.jobs(trackID: track, regions: rs, mode: .perTrack, name: "Keys")
        check(one.count == 1 && one[0].startBeats == 0 && one[0].endBeats == 12 && one[0].regionIDs == [a, b] && one[0].name == "Keys",
              "R BOUNCE IN PLACE: One File per Track must span first start to last end, empty regions left out (got \(one))")
        let each = BounceInPlace.jobs(trackID: track, regions: rs, mode: .perRegion, name: "Keys")
        check(each.map(\.regionIDs) == [[a], [b]] && each.map(\.name) == ["Keys 1", "Keys 2"] && each[1].startBeats == 8 && each[1].lengthBeats == 4,
              "R BOUNCE IN PLACE: One File per Region must make one numbered file per region in song order (got \(each))")
        let single = BounceInPlace.jobs(trackID: track, regions: [(id: a, start: 2, end: 6)], mode: .perRegion, name: "Keys")
        check(single.map(\.name) == ["Keys"], "R BOUNCE IN PLACE: one region keeps the name unnumbered")
        check(BounceInPlace.jobs(trackID: track, regions: [], mode: .perTrack, name: "x").isEmpty, "R BOUNCE IN PLACE: no regions, no renders")
    }

    private static func tails(_ check: (Bool, String) -> Void) {
        let sr = 48_000.0, pad = Int64(BounceInPlace.tailPadSeconds * sr)
        check(BounceInPlace.keptFrames(base: 96_000, rendered: 576_000, lastAudible: 150_000, tail: true, sampleRate: sr) == 150_001 + pad,
              "R BOUNCE IN PLACE: the tail must be kept to its last audible sample plus the pad")
        check(BounceInPlace.keptFrames(base: 96_000, rendered: 576_000, lastAudible: 50_000, tail: true, sampleRate: sr) == 96_000,
              "R BOUNCE IN PLACE: a tail never makes the file shorter than the region")
        check(BounceInPlace.keptFrames(base: 96_000, rendered: 576_000, lastAudible: 575_990, tail: true, sampleRate: sr) == 576_000,
              "R BOUNCE IN PLACE: a tail still ringing at the limit is kept to the limit")
        check(BounceInPlace.keptFrames(base: 96_000, rendered: 576_000, lastAudible: 400_000, tail: false, sampleRate: sr) == 96_000,
              "R BOUNCE IN PLACE: without the tail the file is exactly the region")
        check(BounceInPlace.keptFrames(base: 96_000, rendered: 576_000, lastAudible: nil, tail: true, sampleRate: sr) == 96_000,
              "R BOUNCE IN PLACE: a silent render keeps the region's length")
        var l = [Float](repeating: 0, count: 100), r = l
        l[10] = 0.5; r[70] = 0.001; l[90] = 0.000_01
        check(l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in BounceInPlace.lastAudibleFrame(lp.baseAddress!, rp.baseAddress!, count: 100) } } == 70,
              "R BOUNCE IN PLACE: the last audible frame is the last over −96 dBFS on either side")
        let z = [Float](repeating: 0, count: 8)
        check(z.withUnsafeBufferPointer { p in BounceInPlace.lastAudibleFrame(p.baseAddress!, p.baseAddress!, count: 8) } == nil,
              "R BOUNCE IN PLACE: silence has no audible frame")
        // Region length: 2 bars at 120 BPM = 8 beats = 4 s; a 1 s tail makes it 10 beats.
        let job = BounceJob(trackID: UUID(), regionIDs: [], startBeats: 4, endBeats: 12, name: "x")
        check(BounceInPlace.regionLengthBeats(job: job, keptFrames: Int64(5 * sr), sampleRate: sr, tempo: 120, keepTail: true) == 10,
              "R BOUNCE IN PLACE: Tail in Region must lengthen the region to the file")
        check(BounceInPlace.regionLengthBeats(job: job, keptFrames: Int64(5 * sr), sampleRate: sr, tempo: 120, keepTail: false) == 8,
              "R BOUNCE IN PLACE: without Tail in Region the region keeps the original length")
    }

    private static func normalize(_ check: (Bool, String) -> Void) {
        check(BounceInPlace.normalizeGain(peak: 2, mode: .off) == 1, "R BOUNCE IN PLACE: Normalize Off never changes the level")
        check(BounceInPlace.normalizeGain(peak: 2, mode: .preventOverload) == 0.5, "R BOUNCE IN PLACE: Prevent Overload must bring a peak over 0 dBFS down to 0 dBFS")
        check(BounceInPlace.normalizeGain(peak: 0.25, mode: .preventOverload) == 1, "R BOUNCE IN PLACE: Prevent Overload never turns a file up")
        check(BounceInPlace.normalizeGain(peak: 0.25, mode: .on) == 4 && BounceInPlace.normalizeGain(peak: 2, mode: .on) == 0.5,
              "R BOUNCE IN PLACE: Normalize On must put the peak on 0 dBFS, up or down")
        check(BounceInPlace.normalizeGain(peak: 0, mode: .on) == 1 && BounceInPlace.normalizeGain(peak: .nan, mode: .on) == 1,
              "R BOUNCE IN PLACE: silence or a broken peak is left alone")
    }

    #if canImport(CoreGraphics)
    private static func window(_ check: (Bool, String) -> Void) {
        typealias G = BounceInPlaceGeometry
        let big = G.defaultFrame(in: CGSize(width: 1366, height: 1024))
        check(big.width == 520 && big.height == 640 && abs(big.midX - 683) < 1 && abs(big.midY - 512) < 1,
              "R BOUNCE IN PLACE: the window must open centred at 520 × 640 (got \(big))")
        let small = G.defaultFrame(in: CGSize(width: 1024, height: 500))
        check(small.height <= 500 && small.minY >= 0, "R BOUNCE IN PLACE: on a short screen the window fits and scrolls its rows")
    }
    #endif
}

private extension BounceInPlaceSettings {
    init(destinationReplace: Bool) {
        self.init()
        destination = destinationReplace ? .replaceTrack : .newTrack
    }
}
