// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Export Mix with stems, mix versions and extra formats (Model/ExportSet.swift)
//
// One render after another, each the whole song through the real graph (AudioEngine.bounce with
// the render's project, the live project put back after each), then each render written in
// every chosen format into Documents/Bounces/<song> <time stamp>/. The card counts the renders
// and can be cancelled between and during them; a cancelled or failed set keeps the files
// already written and says how many. The share sheet offers the folder.

extension Session {
    /// Export Mix when the window asked for more than the one mix file.
    func exportSet(_ options: ExportOptions, _ set: ExportSetOptions, completion: @escaping (URL?) -> Void = { _ in }) {
        guard let seconds = songRenderSeconds() else { flash("NOTHING TO EXPORT — THE SONG IS EMPTY"); completion(nil); return }
        let live = storeLivePluginStates()
        let renders = ExportSet.renders(live, set)
        let formats = set.formats(main: options.format)
        let folder = bounceFileURL(suffix: "")
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            flash("EXPORT FAILED — \(error.localizedDescription.uppercased())"); completion(nil); return
        }
        guard beginRender(ExportSetRun.title(0, of: renders.count, part: renders[0].part), cancellable: true, background: true) else { completion(nil); return }
        bounceProgress = 0
        let run = ExportSetRun(renders: renders, formats: formats, options: options, folder: folder, song: live.name,
                               frames: Int64(seconds * engine.sampleRate), live: live)
        exportSetStep(run, index: 0, written: 0, completion: completion)
    }

    private func exportSetStep(_ run: ExportSetRun, index: Int, written: Int, completion: @escaping (URL?) -> Void) {
        guard index < run.renders.count else { exportSetDone(run, written: written, failure: nil, completion: completion); return }
        if renderJob?.cancelling == true { exportSetDone(run, written: written, failure: "CANCELLED", completion: completion); return }
        let render = run.renders[index]
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        renderJob?.title = ExportSetRun.title(index, of: run.renders.count, part: render.part)
        renderJob?.progress = 0
        let count = Double(run.renders.count)
        engine.bounce(to: wav, frames: run.frames, using: render.project, restore: run.live,
                      progress: { [weak self] p in self?.renderProgress((Double(index) + p * 0.8) / count) }) { [weak self] ok in
            guard let self else { try? FileManager.default.removeItem(at: wav); return }
            guard ok else {
                try? FileManager.default.removeItem(at: wav)
                self.exportSetDone(run, written: written, failure: self.renderJob?.cancelling == true ? "CANCELLED" : "\(render.part.uppercased()) DID NOT RENDER",
                                   completion: completion)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var made = 0
                var failure: String? = nil
                for format in run.formats {
                    let url = run.folder.appendingPathComponent(ExportSet.fileName(song: run.song, part: render.part, suffix: format.fileSuffix))
                    do {
                        _ = try DubEncoder.encode(wav: wav, to: url, format: format, options: run.options, title: "\(run.song) - \(render.part)")
                        made += 1
                    } catch {
                        try? FileManager.default.removeItem(at: url)
                        failure = "\(render.part.uppercased()) \(format.label): \(error.localizedDescription.uppercased())"
                        break
                    }
                }
                try? FileManager.default.removeItem(at: wav)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.renderProgress(Double(index + 1) / count)
                    if let failure {
                        self.exportSetDone(run, written: written + made, failure: failure, completion: completion)
                    } else {
                        self.exportSetStep(run, index: index + 1, written: written + made, completion: completion)
                    }
                }
            }
        }
    }

    private func exportSetDone(_ run: ExportSetRun, written: Int, failure: String?, completion: (URL?) -> Void) {
        endRender()
        let files = written == 1 ? "1 FILE" : "\(written) FILES"
        if written == 0 { try? FileManager.default.removeItem(at: run.folder) }
        if let failure {
            flash(written == 0 ? "EXPORT STOPPED — \(failure)" : "EXPORT STOPPED — \(failure) — \(files) KEPT")
        } else {
            flash("EXPORT DONE — \(files) IN \(run.folder.lastPathComponent.uppercased())")
        }
        guard written > 0 else { completion(nil); return }
        exportURL = run.folder
        completion(run.folder)
    }
}

/// One export set as it runs.
struct ExportSetRun {
    let renders: [ExportRender]
    let formats: [DubFormat]
    let options: ExportOptions
    let folder: URL
    let song: String
    let frames: Int64
    /// The project as it was when EXPORT was pressed: put back after every render.
    let live: Project

    /// The card's title: "EXPORTING 3 OF 12 — KICK".
    static func title(_ index: Int, of count: Int, part: String) -> String {
        "EXPORTING \(index + 1) OF \(count) — \(part.uppercased())"
    }
}
