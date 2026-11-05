// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: Bounce and Dubbing (rendering the project's audio)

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
    struct RenderJob: Equatable { var title: String; var progress: Double }

    /// Starts a render job's card; the engine's progress updates it; `endRender` removes it.
    func beginRender(_ title: String) -> Bool {
        guard renderJob == nil, !engine.offlineRenderActive else { flash("WAIT — STILL RENDERING"); return false }
        renderJob = RenderJob(title: title, progress: 0)
        return true
    }

    func renderProgress(_ p: Double) {
        renderJob?.progress = p
        if bounceProgress != nil { bounceProgress = p }
    }

    func endRender() { renderJob = nil; bounceProgress = nil }

    /// Bounce the whole song (to the end of the last region plus a tail) to a WAV in Documents/Bounces.
    func bounceMix() {
        let lastEnd = project.tracks.flatMap { $0.regions }.map(\.endBeats).max() ?? 0
        guard lastEnd > 0 else { flash("NOTHING TO BOUNCE — THE SONG IS EMPTY"); return }
        let seconds = lastEnd * 60 / project.tempo + 2.0
        let frames = Int64(seconds * engine.sampleRate)
        let folder = store.audioFolder.deletingLastPathComponent().appendingPathComponent("Bounces", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = folder.appendingPathComponent("\(project.name) \(stamp).wav")
        guard beginRender("BOUNCING MIX") else { return }
        bounceProgress = 0
        engine.bounce(to: url, frames: frames, progress: { [weak self] p in self?.renderProgress(p) }) { [weak self] ok in
            guard let self else { return }
            self.endRender()
            if ok { self.exportURL = url; self.flash("BOUNCE DONE — \(url.lastPathComponent.uppercased())") } else { self.flash("BOUNCE FAILED") }
        }
    }

    // MARK: Dubbing (export the project's audio)

    /// Renders the whole song through every track, rack, bus and the master, then encodes it in
    /// `format`. Completion (main thread) gets the file, or nil with the reason flashed.
    func dub(_ format: DubFormat, completion: @escaping (URL?) -> Void) {
        guard format.isSupported else { flash("\(format.label) — \(format.unsupportedReason ?? "NOT AVAILABLE")"); completion(nil); return }
        guard let seconds = songRenderSeconds() else { flash("NOTHING TO DUB — THE SONG IS EMPTY"); completion(nil); return }
        let frames = Int64(seconds * engine.sampleRate)
        let folder = store.documents.appendingPathComponent("Dubs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let base = "\(project.name) \(stamp)"
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        let out = folder.appendingPathComponent("\(base)\(format.fileSuffix)")
        guard beginRender("DUBBING \(format.label)") else { completion(nil); return }
        bounceProgress = 0
        engine.bounce(to: wav, frames: frames, progress: { [weak self] p in self?.renderProgress(p) }) { [weak self] ok in
            guard let self else { return }
            self.endRender()
            guard ok else { self.flash("DUB FAILED"); completion(nil); return }
            DispatchQueue.global(qos: .userInitiated).async {
                let result: Result<URL, Error> = Result { try DubEncoder.encode(wav: wav, to: out, format: format) }
                try? FileManager.default.removeItem(at: wav)
                DispatchQueue.main.async {
                    switch result {
                    case .success(let url): self.flash("DUB DONE — \(url.lastPathComponent.uppercased())"); completion(url)
                    case .failure(let e): self.flash("DUB FAILED — \(e.localizedDescription)"); completion(nil)
                    }
                }
            }
        }
    }

    /// How long a full-song render runs: to the end of the last region plus a two-second tail.
    /// Nil when the song has no regions.
    func songRenderSeconds() -> Double? {
        let lastEnd = project.tracks.flatMap { $0.regions }.map(\.endBeats).max() ?? 0
        guard lastEnd > 0 else { return nil }
        return lastEnd * 60 / project.tempo + 2.0
    }

    /// The Projects deck's tape: the whole song rendered to a 24-bit WAV at `url` (the same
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

    /// DUB from the deck: encodes an already rendered tape in `format` (no second render).
    /// Completion (main thread) gets the file, or nil, and a line for the deck.
    func dub(_ format: DubFormat, fromTape wav: URL, completion: @escaping (URL?, String) -> Void) {
        guard format.isSupported else { completion(nil, "\(format.label) — \(format.unsupportedReason ?? "NOT AVAILABLE")"); return }
        let folder = store.documents.appendingPathComponent("Dubs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let out = folder.appendingPathComponent("\(project.name) \(stamp)\(format.fileSuffix)")
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<URL, Error> = Result { try DubEncoder.encode(wav: wav, to: out, format: format) }
            DispatchQueue.main.async {
                switch result {
                case .success(let url): completion(url, "DUB DONE — \(url.lastPathComponent.uppercased())")
                case .failure(let e): completion(nil, "DUB FAILED — \(e.localizedDescription.uppercased())")
                }
            }
        }
    }
}
