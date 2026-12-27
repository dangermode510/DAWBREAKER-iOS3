// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - CONVEROOM's impulse files (Documents/Impulses)
//
// IR LOAD copies the picked file in under a new name (the original's extension kept), so a song
// keeps playing its impulse after the original moves or goes. `read` decodes one to stereo at the
// engine's rate (AudioClipStore.decode: any format AVAudioFile reads, resampled) for
// `ConveroomModule.reader`, installed by the engine at start.

enum ImpulseFiles {
    /// Set by `ProjectStore` (its documents folder).
    static var folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Impulses", isDirectory: true)

    /// Copies `url` in after checking it decodes; the new file's name, nil if it isn't audio.
    static func copyIn(_ url: URL) -> String? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0 else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "wav" : url.pathExtension.lowercased()
        let name = "\(UUID().uuidString).\(ext)"
        do {
            try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(name))
        } catch {
            return nil
        }
        return name
    }

    /// The file's left and right at `rate` (nil when it's gone or unreadable).
    static func read(_ name: String, rate: Double) -> (left: [Float], right: [Float])? {
        guard let url = InputPath.inside(folder, name, media: true) else { return nil }
        // Read no more than CONVEROOM plays (and a little over, for the fade at the cut).
        guard let b = AudioClipStore.decode(url, to: rate, toFile: false) else { return nil }
        let n = min(b.frames, Int((ConveroomModule.maxImpulseSeconds + 0.5) * rate))
        return (Array(UnsafeBufferPointer(start: b.left, count: n)), Array(UnsafeBufferPointer(start: b.right, count: n)))
    }

    /// Installs the reader CONVEROOM builds its impulses with.
    static func install() {
        ConveroomModule.reader = { name, rate in read(name, rate: rate) }
    }
}
