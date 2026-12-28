// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - Self-test: sounds played from where they live, on a throw-away session, R SAMPLE REFERENCE
//
// A sound outside the app imported with Reference in Place is played where it is (bookmarked,
// nothing in the Audio folder, the engine loads it); Copy into Project copies it as before; a
// moved file is found again through its bookmark; a deleted one is offline (no URL, silent, its
// readers get a path that is never there); a Library sound is referenced by its place in the
// Library. Samplers: a sound from Files is referenced by name and read where it lives, Copy into
// Project copies it, the reference list survives a relaunch, bundled kit sounds are copied.
// Uses its own ClipLocator so the song on screen is never touched. The pure rules:
// Tests/SampleReferenceSelfTest.swift.

@MainActor extension SelfTest {
    static func sampleReferenceRegressions(_ check: (Bool, String) -> Void) {
        SampleReferenceSelfTest.run(check)

        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        // "The user's drive": outside Documents, tmp and caches, so it counts as an original.
        let drive = support.appendingPathComponent("DAWBREAKER-REF-\(UUID().uuidString)", isDirectory: true)
        let root = fm.temporaryDirectory.appendingPathComponent("DAWBREAKER-REFSONG-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: drive.appendingPathComponent("Drums", isDirectory: true), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: drive); try? fm.removeItem(at: root) }
        let kick = drive.appendingPathComponent("Drums/Kick.wav")
        guard writeTestWav(kick) else { check(false, "R SAMPLE REFERENCE: couldn't write a test sound"); return }

        let app = AppSettings.shared
        let savedMode = app.sampleImportMode
        defer { app.sampleImportMode = savedMode }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: root))
        s.clipLocator = ClipLocator()
        let audioFiles = { (try? fm.contentsOfDirectory(atPath: s.store.audioFolder.path))?.count ?? 0 }

        // Reference in Place: played where it is, nothing copied.
        app.sampleImportMode = .referenceInPlace
        let before = audioFiles()
        s.importAudio(from: kick, trackID: nil, atBeat: 0)
        let ref = s.project.audioClips.last
        check(ref?.isReferenced == true && ref?.source?.bookmark != nil && ref?.fileName == "Kick.wav",
              "R SAMPLE REFERENCE: a sound from Files must be kept as a bookmark to the original")
        check(audioFiles() == before, "R SAMPLE REFERENCE: Reference in Place must copy nothing into the project's Audio folder")
        if let ref {
            check(s.playableClipURL(ref)?.standardizedFileURL.path == kick.standardizedFileURL.path,
                  "R SAMPLE REFERENCE: a referenced clip must play the original file")
            check(s.engine.clips.buffer(for: ref.id) != nil, "R SAMPLE REFERENCE: the engine must load a referenced clip at once")
        }

        // Copy into Project: the old way.
        app.sampleImportMode = .copyIntoProject
        s.importAudio(from: kick, trackID: nil, atBeat: 4)
        let copy = s.project.audioClips.last
        check(copy?.isReferenced == false && audioFiles() == before + 1
              && copy.map { fm.fileExists(atPath: s.store.audioFolder.appendingPathComponent($0.fileName).path) } == true,
              "R SAMPLE REFERENCE: Copy into Project must copy the sound into the Audio folder")

        // Samplers: a sound from Files is referenced by name ("Ref-<id>"), read where it lives,
        // and its bookmark is kept on the iPad; Copy into Project copies it as before.
        app.sampleImportMode = .referenceInPlace
        let sampled = QuickSamplerHost.importFile(kick)
        check(sampled.flatMap { SampleReferenceRules.referenceID(inFileName: $0) } != nil,
              "R SAMPLE REFERENCE: a sampler's sound from Files must be referenced, not copied")
        if let sampled {
            let read = inBackground { QuickSamplerHost.fileURL(sampled) }
            check(read?.standardizedFileURL.path == kick.standardizedFileURL.path && AudioClipStore.decode(kick, to: 48_000) != nil,
                  "R SAMPLE REFERENCE: a sampler must read its referenced sound where it lives")
            check(SampleReferences.shared.source(forFileName: sampled)?.bookmark != nil
                  && !SampleReferences.shared.isOffline(sampled)
                  && SampleReferences.shared.missingNote(fileName: sampled, name: "Kick", missing: "Missing: Kick") == "Missing: Kick",
                  "R SAMPLE REFERENCE: a reachable sampler sound must never say OFFLINE")
        }
        app.sampleImportMode = .copyIntoProject
        let copiedSample = QuickSamplerHost.importFile(kick)
        check(copiedSample?.hasPrefix("QuickSampler-") == true, "R SAMPLE REFERENCE: Copy into Project must copy a sampler's sound")
        if let copiedSample { try? fm.removeItem(at: QuickSamplerHost.audioFolder.appendingPathComponent(copiedSample)) }
        // The reference list is kept on the iPad and read back.
        let listFile = root.appendingPathComponent("refs.json")
        let list = SampleReferences(storeURL: listFile)
        let kept = list.register(kick, origin: .original)
        FileLoading.queue.sync(flags: .barrier) {}
        check(kept != nil && SampleReferences(storeURL: listFile).source(forFileName: kept ?? "")?.path == kick.path,
              "R SAMPLE REFERENCE: samplers' references must be kept on the iPad between launches")
        check(SampleReferences.origin(of: Bundle.main.bundleURL.appendingPathComponent("DrumKits/x.caf"), documents: s.clipLocator.documents,
                                      audioFolder: s.store.audioFolder) == .handedCopy,
              "R SAMPLE REFERENCE: the app's own bundled kit sounds must be copied, not referenced")

        // The bookmark finds a moved file; a deleted one is offline.
        if let source = ref?.source {
            let moved = drive.appendingPathComponent("Moved Kick.wav")
            try? fm.moveItem(at: kick, to: moved)
            let found = openInBackground(source)
            check(found?.url.standardizedFileURL.path == moved.standardizedFileURL.path,
                  "R SAMPLE REFERENCE: a file moved on the same drive must be found again through its bookmark")
            found?.close()
            try? fm.removeItem(at: moved)
            let gone = openInBackground(source)
            check(gone == nil, "R SAMPLE REFERENCE: a file that is gone must be offline, never replaced by anything")
            gone?.close()
        }

        // Offline: no URL, silent, and readers get a path that is never there.
        if let ref {
            s.clipLocator.reset()
            // No explicit forget: applying the now-unresolved source must invalidate the old buffer.
            s.engine.apply(s.project)
            check(s.playableClipURL(ref) == nil && s.engine.clips.buffer(for: ref.id) == nil,
                  "R SAMPLE REFERENCE: a clip whose file isn't reachable must stay silent")
            check(!fm.fileExists(atPath: s.clipFileURL(ref).path),
                  "R SAMPLE REFERENCE: an offline clip's readers must find nothing to read (and copy nothing in its place)")
            check(s.referencedClip(regionID: s.project.tracks.flatMap(\.regions).first { $0.audioClipID == ref.id }?.id ?? UUID(),
                                   trackID: s.project.tracks.first { $0.regions.contains { $0.audioClipID == ref.id } }?.id ?? UUID())?.id == ref.id,
                  "R SAMPLE REFERENCE: a referenced clip's menu must offer Relink")
        }

        // Actual AVAudioFile decode: same UUID, rate and duration but a different project/file
        // must never reuse its prior waveform. Relink/Undo/Redo replace the same dictionary ID.
        let mediaA = drive.appendingPathComponent("Cache A.wav"), mediaB = drive.appendingPathComponent("Cache B.wav")
        if writeTestWav(mediaA), writeTestWav(mediaB, phaseStep: 0.10) {
            let store = AudioClipStore()
            let first = AudioClip(name: "Cache", fileName: mediaA.lastPathComponent, sampleRate: 44_100, frames: 4_410, channels: 1)
            var second = first; second.fileName = mediaB.lastPathComponent
            let id = first.id
            store.beginProject(UUID())
            store.load([first], file: { _ in mediaA }, sampleRate: 44_100)
            let a = store.buffer(for: id)
            store.load([second], file: { _ in mediaB }, sampleRate: 44_100)
            let b = store.buffer(for: id)
            check(a != nil && b != nil && a !== b && a?.left[100] != b?.left[100],
                  "R SAMPLE REFERENCE: relink same UUID/rate must decode actual replacement WAV")
            store.load([first], file: { _ in mediaA }, sampleRate: 44_100)
            check(store.buffer(for: id)?.left[100] == a?.left[100],
                  "R SAMPLE REFERENCE: undo plays the original WAV")
            store.load([second], file: { _ in mediaB }, sampleRate: 44_100)
            check(store.buffer(for: id)?.left[100] == b?.left[100],
                  "R SAMPLE REFERENCE: redo plays the relinked WAV")
            store.beginProject(UUID())
            check(store.buffer(for: id) == nil, "R SAMPLE REFERENCE: new project clears previous UUID's decoded media")
            store.load([second], file: { _ in nil }, sampleRate: 44_100)
            check(store.buffer(for: id) == nil, "R SAMPLE REFERENCE: imported offline clip never reuses another project's content")
        } else { check(false, "R SAMPLE REFERENCE: could not create replacement WAV fixtures") }

        // A sound in the Library is referenced by its place there.
        let docs = s.clipLocator.documents
        let lib = docs.appendingPathComponent("Samples/DAWBREAKER-REF-\(UUID().uuidString).wav")
        try? fm.createDirectory(at: lib.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: lib) }
        if writeTestWav(lib) {
            let origin = s.sampleOrigin(lib)
            check(origin == .library("Samples/" + lib.lastPathComponent), "R SAMPLE REFERENCE: a Library sound must be found by its place in the Library")
            let src = ClipLocator.source(for: lib, origin: origin, documents: docs)
            check(src?.libraryPath == "Samples/" + lib.lastPathComponent && src?.bookmark == nil,
                  "R SAMPLE REFERENCE: a Library sound needs no bookmark")
            if let src {
                let opened = openInBackground(src, documents: docs)
                check(opened?.url.standardizedFileURL.path == lib.standardizedFileURL.path, "R SAMPLE REFERENCE: a Library sound must open from the Library")
                opened?.close()
            }
        }
        check(s.sampleOrigin(s.store.audioFolder.appendingPathComponent("x.wav")) == .handedCopy
              && s.sampleOrigin(fm.temporaryDirectory.appendingPathComponent("FileDrop-1/0/x.wav")) == .handedCopy,
              "R SAMPLE REFERENCE: a drop's temporary copy and the project's own files must be copied, not referenced")
        s.clipLocator.reset()
    }

    /// `ClipLocator.open` waits on the file (FileLoading.makeLocal), so it runs off the main thread.
    private static func openInBackground(_ source: ClipSource, documents: URL? = nil) -> ClipLocator.Opened? {
        let docs = documents ?? ClipLocator.shared.documents
        return inBackground { ClipLocator.open(source, documents: docs) }
    }

    /// Runs `work` on a background queue and waits for it (at most 10 s).
    private static func inBackground<T>(_ work: @escaping () -> T?) -> T? {
        let done = DispatchSemaphore(value: 0)
        var out: T?
        DispatchQueue.global(qos: .userInitiated).async {
            out = work()
            done.signal()
        }
        _ = done.wait(timeout: .now() + 10)
        return out
    }

    /// A short 16-bit mono sine at 44.1 kHz.
    private static func writeTestWav(_ url: URL, phaseStep: Double = 0.05) -> Bool {
        let rate = 44_100.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_410), let ch = buf.floatChannelData else { return false }
        buf.frameLength = 4_410
        for i in 0..<4_410 { ch[0][i] = Float(sin(Double(i) * phaseStep)) * 0.5 }
        guard let out = try? AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                                                                    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]) else { return false }
        return (try? out.write(from: buf)) != nil
    }
}
