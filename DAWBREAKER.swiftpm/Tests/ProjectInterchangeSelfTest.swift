// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import AVFoundation

/// Native diagnostic path: synthetic source in a throwaway folder, same staged-package
/// preparation and strict ProjectStore import used by the Projects button. No real user
/// tape, library, or session is touched.
enum ProjectInterchangeSelfTest {
    private final class Outcome: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Result<ProjectInterchangeImport.Prepared, Error>?
        func set(_ result: Result<ProjectInterchangeImport.Prepared, Error>) {
            lock.lock(); defer { lock.unlock() }; value = result
        }
        func get() -> Result<ProjectInterchangeImport.Prepared, Error>? {
            lock.lock(); defer { lock.unlock() }; return value
        }
    }

    static func run(_ check: (Bool, String) -> Void) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("InterchangeSelfTest-" + UUID().uuidString, isDirectory: true)
        let input = root.appendingPathComponent("Exports", isDirectory: true)
        let projectRoot = root.appendingPathComponent("Store", isDirectory: true)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        do {
            try fm.createDirectory(at: input, withIntermediateDirectories: true)
            let store = ProjectStore(root: projectRoot)
            // Format-0 one-note MIDI with an opening 120 BPM meta event and explicit note-off.
            let midi = Data([0x4d,0x54,0x68,0x64,0,0,0,6,0,0,0,1,0,96,
                             0x4d,0x54,0x72,0x6b,0,0,0,19,
                             0,0xff,0x51,3,0x07,0xa1,0x20,0,0x90,60,100,96,0x80,60,0,0,0xff,0x2f,0])
            let midiURL = input.appendingPathComponent("note.mid")
            try midi.write(to: midiURL)
            let wav = input.appendingPathComponent("tone.wav")
            let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800)!
            buffer.frameLength = 4_800
            for i in 0..<4800 { buffer.floatChannelData?[0][i] = Float(sin(2 * Double.pi * 440 * Double(i) / 48_000)) * 0.1 }
            do {
                let file = try AVAudioFile(forWriting: wav, settings: format.settings)
                try file.write(from: buffer)
            }
            let originalBytes = try Data(contentsOf: wav)
            let ticket = LoadTicket(), box = Outcome(), done = DispatchSemaphore(value: 0)
            FileLoading.queue.async {
                let result = Result { try ProjectInterchangeImport.prepare(input, store: store, ticket: ticket) }
                if ticket.isCancelled, case .success(let prepared) = result { prepared.discard() }
                box.set(result); done.signal()
            }
            guard done.wait(timeout: .now() + 15) == .success else {
                ticket.cancel(); check(false, "R IMPORT: preparation timed out"); return
            }
            guard let result = box.get() else { check(false, "R IMPORT: no preparation result"); return }
            let prepared = try result.get()
            defer { prepared.discard() }
            check(store.listProjects().isEmpty, "R IMPORT: staging creates no tape before acceptance")
            check((try? fm.contentsOfDirectory(atPath: store.audioFolder.path).isEmpty) == true,
                  "R IMPORT: staging copies no media into the store before acceptance")
            let importedURL = try store.importProject(from: prepared.directory, requireAllPackageMedia: true)
            let reopened = try store.load(importedURL)
            check(reopened.tracks.count == 2 && reopened.audioClips.count == 1, "R IMPORT: audio and MIDI tracks survive reopening")
            check(reopened.tempo == 120, "R IMPORT: MIDI opening tempo survives reopening")
            let region = reopened.tracks.first(where: { $0.kind == .midi })?.regions.first
            check(region?.notes.count == 1 && region?.notes.first?.pitch == 60 &&
                  region?.notes.first?.velocity == 100 && region?.notes.first?.lengthBeats == 1,
                  "R IMPORT: MIDI note remains editable with exact timing and velocity")
            if let clip = reopened.audioClips.first {
                let local = store.audioFolder.appendingPathComponent(clip.fileName)
                check(!clip.isReferenced && local != wav && (try? Data(contentsOf: local)) == originalBytes,
                      "R IMPORT: collected media is copied bit-identically to a fresh local name")
            } else { check(false, "R IMPORT: copied audio missing") }
            let audioRegion = reopened.tracks.first(where: { $0.kind == .audio })?.regions.first
            check(audioRegion?.startBeats == 0 && abs((audioRegion?.lengthBeats ?? -1) - 0.2) < 1e-8,
                  "R IMPORT: aligned audio starts at bar 1, duration derived from real file")
            let again = try store.importProject(from: prepared.directory, requireAllPackageMedia: true)
            check(again != importedURL && (try? store.load(again).id) != reopened.id,
                  "R IMPORT: repeated imports never overwrite an existing tape")
            check((try? Data(contentsOf: wav)) == originalBytes && (try? Data(contentsOf: midiURL)) == midi,
                  "R IMPORT: source project files untouched")
        } catch { check(false, "R IMPORT: \(error.localizedDescription)") }
    }
}
