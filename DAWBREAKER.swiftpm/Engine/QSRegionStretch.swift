// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// The same offline algorithms as Arrangement / Flex Time, on an individual Q-Sampler
/// region. Each print is an immutable, ordinary stereo buffer; no FFT or file IO on a voice.
enum QSRegionStretch {
    /// Guard against pathological memory requests (for example, a long recording pitched
    /// up two octaves at quarter speed). The caller reports the realtime preview fallback.
    /// Bounds the intermediate and final stereo buffers; ordinary slices are much smaller.
    static let maxFrames = 8_388_608

    static func algorithm(_ mode: QSTimeMode) -> StretchMode {
        switch mode {
        case .auto: return .auto
        case .drums: return .slice
        case .tonal: return .monophonic
        case .texture: return .polyphonic
        case .tape: return .varispeed
        }
    }

    /// Exact same slice/key geometry as the MIDI render path (including the end marker).
    /// No identity or tape/varispeed request goes to the worker.
    static func requests(patch: QSPatch, params: QSParams, slices: [Int],
                         slicePads: [QSSlicePadSettings], pads: [QSPadPlay], frames: Int) -> [QSRegionStretchKey] {
        guard frames > 1 else { return [] }
        var result = [QSRegionStretchKey]()
        let tuning = params.coarse + params.fine / 100 - params.rootCents / 100
        if patch.mode == .slice {
            for i in slices.indices where i < slicePads.count {
                let s = slicePads[i]
                let end = min(i + 1 < slices.count ? slices[i + 1] : params.endFrame, frames)
                if let k = QSRegionStretchKey(start: slices[i], end: end, pitch: s.pitch + s.fine / 100 + tuning, time: s.time) {
                    result.append(k)
                }
            }
        }
        if patch.hotCuesOn {
            for pad in pads where pad.start >= 0 {
                let (a, b) = QSRegionStretchKey.deckBounds(from: pad.start, padEnd: pad.end,
                                                           endMarker: params.endFrame, frames: frames)
                if let k = QSRegionStretchKey(start: a, end: b, pitch: pad.pitch + tuning, time: pad.time) { result.append(k) }
            }
        }
        // Preserve time-order so the queue starts on the first slice. Identical overlapping
        // hot-cue / slice requests share the same print.
        var seen = Set<QSRegionStretchKey>()
        return result.filter { seen.insert($0).inserted }
    }

    static func targetFrames(_ key: QSRegionStretchKey) -> Int {
        max(2, Int((Double(key.end - key.start) / key.speed).rounded()))
    }

    /// Pitch shifting follows AudioClipEdits.pitchShifted: stretch with pitch held, then
    /// resample the stretched signal to move pitch back into the *requested* duration.
    /// Here cents are supported too, and the user selects the actual Flex algorithm.
    static func render(_ key: QSRegionStretchKey, source: ClipBuffer, sampleRate: Double,
                       cancelled: () -> Bool = { false }) -> ClipBuffer? {
        guard key.start >= 0, key.end <= source.frames, sampleRate.isFinite, sampleRate > 0, !cancelled() else { return nil }
        let n = key.end - key.start
        let outputFrames = targetFrames(key)
        let pitchFactor = pow(2, key.pitch / 12)
        let intermediateFrames = max(2, Int((Double(outputFrames) * pitchFactor).rounded()))
        guard intermediateFrames <= maxFrames, outputFrames <= maxFrames else { return nil }
        let left = UnsafePointer(source.left + key.start), right = UnsafePointer(source.right + key.start)
        let marks = TransientDetector.detect(left: left, right: right, frames: n, sampleRate: sampleRate, cancelled: cancelled)
        if cancelled() { return nil }
        let requested = algorithm(key.mode)
        let mode = requested == .auto
            ? StretchEngine.classify(left: left, right: right, frames: n, sampleRate: sampleRate, transients: marks)
            : requested
        if cancelled() { return nil }
        let aL = UnsafeMutablePointer<Float>.allocate(capacity: intermediateFrames)
        let aR = UnsafeMutablePointer<Float>.allocate(capacity: intermediateFrames)
        let timeline = StretchTimeline.uniform(sourceLength: n, factor: Double(intermediateFrames) / Double(n))
        guard StretchEngine.render(left: left, right: right, frames: n, sampleRate: sampleRate,
                                   timeline: timeline, mode: mode, transients: marks,
                                   outLeft: aL, outRight: aR, cancelled: cancelled), !cancelled() else {
            aL.deallocate(); aR.deallocate(); return nil
        }
        if outputFrames == intermediateFrames {
            return ClipBuffer.keeping(frames: outputFrames, left: aL, right: aR)
        }
        defer { aL.deallocate(); aR.deallocate() }
        let bL = UnsafeMutablePointer<Float>.allocate(capacity: outputFrames)
        let bR = UnsafeMutablePointer<Float>.allocate(capacity: outputFrames)
        let speed = StretchTimeline.uniform(sourceLength: intermediateFrames, factor: Double(outputFrames) / Double(intermediateFrames))
        guard StretchEngine.render(left: aL, right: aR, frames: intermediateFrames, sampleRate: sampleRate,
                                   timeline: speed, mode: .varispeed, transients: [],
                                   outLeft: bL, outRight: bR, cancelled: cancelled), !cancelled() else {
            bL.deallocate(); bR.deallocate(); return nil
        }
        return ClipBuffer.keeping(frames: outputFrames, left: bL, right: bR)
    }
}
