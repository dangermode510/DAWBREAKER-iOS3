// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Stereo WAV files the app renders
//
// KARATE SAMPLER's KEY SHIFT / SYNC renders (Engine/ChopAudio.swift) and the audio clip menu's
// Reverse, Transpose, Export Clip and Add to Library (Model/Session+AudioClipMenu.swift), and ⌘J's
// join across tracks (Model/Session+JoinRegions.swift).

enum StereoWav {
    /// A 32-bit float stereo WAV, written whole under a temporary name first. `channels: 1`
    /// writes `left` alone as a mono file (⌘J's Mono Mixdown).
    static func write(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int, sampleRate: Double, to url: URL,
                      channels: Int = 2) -> Bool {
        let temp = url.deletingLastPathComponent().appendingPathComponent(".part-" + url.lastPathComponent)
        try? FileManager.default.removeItem(at: temp)
        guard let w = RecordingWriter(url: temp, sampleRate: sampleRate, startFrame: 0, channels: channels == 1 ? 1 : 2, bitDepth: 32, isFloat: true) else { return false }
        var done = 0
        while done < count {
            let c = min(8192, count - done)
            w.append(left + done, right + done, count: c)
            done += c
        }
        w.finish()
        try? FileManager.default.removeItem(at: url)
        return (try? FileManager.default.moveItem(at: temp, to: url)) != nil
    }

    /// The same, from two arrays (the shorter one sets the length).
    static func write(_ left: [Float], _ right: [Float], sampleRate: Double, to url: URL, channels: Int = 2) -> Bool {
        let n = min(left.count, right.count)
        guard n > 0 else { return false }
        return left.withUnsafeBufferPointer { l in right.withUnsafeBufferPointer { r in
            write(left: l.baseAddress!, right: r.baseAddress!, count: n, sampleRate: sampleRate, to: url, channels: channels)
        } }
    }
}
