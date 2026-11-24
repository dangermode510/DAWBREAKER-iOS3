// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: Export Mix and Dubbing (rendering the project's audio)

extension Session {
    // MARK: Bounce

    /// Writes every running plug-in's current state into the project and returns it: what a
    /// render (Bounce in Place, Join, Freeze) restores when it is done.
    func storeLivePluginStates() -> Project {
        engine.collectPluginStates(into: &project)
        return project
    }

    /// The render running in the background (Bounce, Dub, Freeze, Bounce in Place, Join): its
    /// title and 0…1 progress, for the progress card. Nil when nothing renders. While it runs the
    /// card covers the screen (an edit mid-render would change what is being rendered).
    /// `cancellable`: the card shows a Cancel key (Freeze). `cancelling`: it was pressed and the
    /// render is stopping.
    struct RenderJob: Equatable {
        var title: String
        var progress: Double
        var cancellable = false
        var cancelling = false
    }

    /// Starts a render job's card; the engine's progress updates it; `endRender` removes it.
    func beginRender(_ title: String, cancellable: Bool = false) -> Bool {
        guard renderJob == nil, !engine.offlineRenderActive else { flash("WAIT — STILL RENDERING"); return false }
        renderJob = RenderJob(title: title, progress: 0, cancellable: cancellable)
        return true
    }

    /// The progress card's Cancel key (and Esc): stops a cancellable render. Its completion
    /// sees `renderJob.cancelling` and puts everything back as it was.
    func cancelRender() {
        guard let job = renderJob, job.cancellable, !job.cancelling else { return }
        renderJob?.cancelling = true
        engine.cancelOfflineRender()
    }

    func renderProgress(_ p: Double) {
        renderJob?.progress = p
        if bounceProgress != nil { bounceProgress = p }
    }

    func endRender() { renderJob = nil; bounceProgress = nil }

    // MARK: Export Mix (WAV first, MP3, and the other formats)

    /// The project menu's Export Mix… and the top bar's share key: opens the export window.
    func bounceMix() {
        guard songRenderSeconds() != nil else { flash("NOTHING TO EXPORT — THE SONG IS EMPTY"); return }
        exportWindowOpen = true
    }

    /// Where an export goes: Documents/Bounces/<project> <time stamp><suffix> (the folder is made).
    func bounceFileURL(suffix: String) -> URL {
        let folder = store.audioFolder.deletingLastPathComponent().appendingPathComponent("Bounces", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        return folder.appendingPathComponent("\(project.name) \(stamp)\(suffix)")
    }

    /// The end of every export (stereo and immersive, main thread): the card goes away, the
    /// file is offered for sharing, and the result is flashed.
    func exportFinished(_ result: Result<URL, Error>, completion: (URL?) -> Void) {
        endRender()
        switch result {
        case .success(let url):
            exportURL = url
            flash("EXPORT DONE — \(url.lastPathComponent.uppercased())")
            completion(url)
        case .failure(let e):
            flash("EXPORT FAILED — \(e.localizedDescription.uppercased())")
            completion(nil)
        }
    }

    /// Renders the whole song (bar 1 to the Song End marker, plus a tail) through every track,
    /// rack, bus and the master to a 32-bit float WAV, then writes it with `options` (format, bit
    /// depth, sample rate, dither, MP3 bit rate) into Documents/Bounces and opens the share sheet.
    /// Completion (main thread) gets the file, or nil with the reason flashed.
    func exportMix(_ options: ExportOptions, completion: @escaping (URL?) -> Void = { _ in }) {
        guard let seconds = songRenderSeconds() else { flash("NOTHING TO EXPORT — THE SONG IS EMPTY"); completion(nil); return }
        let format = options.format
        let frames = Int64(seconds * engine.sampleRate)
        let out = bounceFileURL(suffix: format.fileSuffix)
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        let title = project.name
        guard beginRender("EXPORTING \(format.label) — RENDERING") else { completion(nil); return }
        bounceProgress = 0
        engine.bounce(to: wav, frames: frames, progress: { [weak self] p in self?.renderProgress(p) }) { [weak self] ok in
            guard let self else { return }
            guard ok else { self.endRender(); self.flash("EXPORT FAILED — THE MIX DID NOT RENDER"); completion(nil); return }
            // Keep the card up while the file is written (MP3 encoding takes a few seconds).
            self.renderJob = RenderJob(title: "EXPORTING \(format.label) — WRITING", progress: 0)
            DispatchQueue.global(qos: .userInitiated).async {
                var lastPercent = -1
                let result: Result<URL, Error> = Result {
                    try DubEncoder.encode(wav: wav, to: out, format: format, options: options, title: title) { p in
                        let percent = Int(p * 100)
                        guard percent != lastPercent else { return }
                        lastPercent = percent
                        DispatchQueue.main.async { [weak self] in self?.renderJob?.progress = p }
                    }
                }
                try? FileManager.default.removeItem(at: wav)
                if case .failure = result { try? FileManager.default.removeItem(at: out) }
                DispatchQueue.main.async { self.exportFinished(result, completion: completion) }
            }
        }
    }

    /// How long a full-song render runs: bar 1 to the Song End marker, plus a two-second tail for
    /// the effects (the transport stops on the marker, so nothing past it plays; Model/SongEnd.swift).
    /// Nil when the song has no regions.
    func songRenderSeconds() -> Double? { Session.renderSeconds(of: project) }

    /// The same for any song, loaded or not (the Projects deck reads it from the file).
    static func renderSeconds(of project: Project) -> Double? {
        SongEnd.exportSeconds(end: project.songEndBeats, tempo: project.tempo,
                              hasRegions: project.tracks.contains { !$0.regions.isEmpty })
    }

    /// The Projects deck's tape: the whole song rendered to a 32-bit float WAV at `url` (the same
    /// render as Bounce). Returns false (and calls nothing) when another render is running.
    @discardableResult
    func renderTape(to url: URL, progress: @escaping (Double) -> Void, completion: @escaping (Bool) -> Void) -> Bool {
        guard let seconds = songRenderSeconds() else { return false }
        guard renderJob == nil, !engine.offlineRenderActive else { return false }
        renderJob = RenderJob(title: "THREADING TAPE", progress: 0)
        stop()
        engine.bounce(to: url, frames: Int64(seconds * engine.sampleRate), progress: { [weak self] p in
            self?.renderProgress(p); progress(p)
        }) { [weak self] ok in
            self?.endRender()
            completion(ok)
        }
        return true
    }

    /// DUB from the deck: encodes an already rendered tape in `format` with the saved export
    /// options (bit depth, sample rate, dither, MP3 bit rate; no second render). With `j37` (the
    /// deck's J37 is ON) the tape goes through the J37 Tape machine first, so the file has the tape
    /// sound baked in, and its name ends in "J37". `title` and `tempo` are the tape's song (on the
    /// deck, not necessarily open). Completion (main thread) gets the file, or nil, and a line for the deck.
    func dub(_ format: DubFormat, fromTape wav: URL, title: String, tempo: Double, j37: DeckTapeSettings? = nil,
             completion: @escaping (URL?, String) -> Void) {
        let options = AppSettings.shared.exportOptions
        let folder = store.documents.appendingPathComponent("Dubs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let out = folder.appendingPathComponent("\(title) \(stamp)\(j37 != nil ? " J37" : "")\(format.fileSuffix)")
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<URL, Error> = Result {
                guard let j37 else { return try DubEncoder.encode(wav: wav, to: out, format: format, options: options, title: title) }
                let taped = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
                defer { try? FileManager.default.removeItem(at: taped) }
                let tape = try MappedTape(url: wav)
                guard TapeMachine.renderThroughJ37(tape: tape, settings: j37, tempo: tempo, to: taped, progress: { _ in }) else {
                    throw MappedTape.Failure(message: "the J37 dub could not be written")
                }
                return try DubEncoder.encode(wav: taped, to: out, format: format, options: options, title: title)
            }
            DispatchQueue.main.async {
                switch result {
                case .success(let url): completion(url, "DUB DONE — \(url.lastPathComponent.uppercased())")
                case .failure(let e): completion(nil, "DUB FAILED — \(e.localizedDescription.uppercased())")
                }
            }
        }
    }
}
