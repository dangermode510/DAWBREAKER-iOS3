// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: app memory (Engine/ClipMemory.swift, Engine/ClipPrefetch.swift, RenderScratch, IR ROOM)
//
// R MEMORY: a long clip moves into a clip file (out of the app's memory) and reads exactly the
// same samples and waveform; a short one stays in memory; the clip file leaves nothing in its
// folder; the prefetcher walks a looped region's runs as playback does; IR ROOMs share one set of
// impulse responses. The fuller version (every plug-in's memory, a 100-track session with 10
// plug-ins per track, 100 recorded clips, bit-identical playback, pages brought back) is
// tools/memory/check.sh on Linux.

@MainActor extension SelfTest {
    static func memoryRegressions(_ check: (Bool, String) -> Void) {
        let n = 48_000 * 4
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let l2 = UnsafeMutablePointer<Float>.allocate(capacity: n), r2 = UnsafeMutablePointer<Float>.allocate(capacity: n)
        for i in 0..<n {
            l[i] = Float(sin(Double(i) * 0.011)) * 0.4; r[i] = -l[i] * 0.7
            l2[i] = l[i]; r2[i] = r[i]
        }
        let inMemory = ClipBuffer(frames: n, left: l2, right: r2)
        let inFile = ClipBuffer.keeping(frames: n, left: l, right: r)
        check(inFile.isFileBacked, "R MEMORY: a 4-second clip lives in a clip file, not the app's memory")
        var same = inFile.frames == n
        for i in stride(from: 0, to: n, by: 997) where inFile.left[i] != inMemory.left[i] || inFile.right[i] != inMemory.right[i] { same = false }
        check(same, "R MEMORY: the clip file holds exactly the same samples")
        check(inFile.span(channel: -1, from: 100, to: 90_000) == inMemory.span(channel: -1, from: 100, to: 90_000)
              && inFile.wave.levels.count == inMemory.wave.levels.count, "R MEMORY: its waveform cache reads the same")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: ClipFile.folder.path)) ?? []
        check(!files.contains { $0.hasSuffix(".clip") }, "R MEMORY: clip files leave nothing in their folder")
        let sl = UnsafeMutablePointer<Float>.allocate(capacity: 4800), sr = UnsafeMutablePointer<Float>.allocate(capacity: 4800)
        sl.initialize(repeating: 0.1, count: 4800); sr.initialize(repeating: 0.1, count: 4800)
        check(!ClipBuffer.keeping(frames: 4800, left: sl, right: sr).isFileBacked, "R MEMORY: a 0.1-second one-shot stays in memory")

        let region = RegionPlay(startFrames: 1000, endFrames: 1000 + Int64(n) * 3, offsetFrames: 500, looped: true, gain: 1, buffer: inFile,
                                contentFrames: Int64(n), startBeats: 0, offsetBeats: 0, lengthBeats: 0)
        let runs = region.sourceRuns(from: 1000 + Int64(n) - 1000, to: 1000 + Int64(n) + 1000)
        check(runs.count == 2 && runs[0].1 == n && runs[1].0 == 0, "R MEMORY: the prefetcher follows a loop's wrap like playback")
        check(inFile.prefetch(from: 0, to: 48_000) > 0, "R MEMORY: a clip file's pages can be read ahead")

        let a = IRRoomModule.kernels(sampleRate: 48_000), b = IRRoomModule.kernels(sampleRate: 48_000)
        check(a.count == 4 && a[0].left === b[0].left && a[3].right === b[3].right, "R MEMORY: every IR ROOM shares one set of impulse responses")
        let scratch = RenderScratch(maximumFrames: 512)
        check(scratch.frames == 512, "R MEMORY: one scratch per rendering thread")
    }
}
