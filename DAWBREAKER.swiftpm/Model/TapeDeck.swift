// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import CryptoKit
import Foundation

// MARK: - The Projects deck's tape
//
// Selecting a project on the PROJECTS page threads it onto the deck: the whole song is rendered
// through every track, rack, bus and the master (the same offline render as Bounce / Dub) into a
// 32-bit float WAV, the "tape". PREVIEW then plays that WAV file:
//   • Play / Space plays and pauses it, Stop pauses, Rewind (and Return) goes back to the top,
//     RESET stops and rewinds.
//   • The L and R VU needles read the WAV's own samples at the position being heard
//     (`TapeEnvelope`: peak and sum of squares per 256 frames, measured once when the tape loads),
//     through the same `ChannelMeter` ballistics as the console's VUs.
//   • The tape counter is the player's position; the reels turn while it plays.
//   • DUB encodes the tape into the chosen file type without rendering again.
// Tapes are cached in Caches/Tapes, one per project, named by a fingerprint of the project (and
// its audio files), so an unchanged song loads instantly and an edited one is rendered again.
// While a tape renders the engine belongs to the render, so choosing another project waits for
// it and then switches (`pending`).

/// Per-window levels of a tape (or any stereo float signal), for the deck's meters.
struct TapeEnvelope {
    static let window = 256

    let sampleRate: Double
    private(set) var frames: Int64 = 0
    private(set) var peakL: [Float] = []
    private(set) var peakR: [Float] = []
    private(set) var squaresL: [Float] = []
    private(set) var squaresR: [Float] = []
    /// Frames in the last window (the others hold `window`).
    private(set) var lastWindowFrames = TapeEnvelope.window

    private var curPL: Float = 0, curPR: Float = 0, curSL: Float = 0, curSR: Float = 0, curN = 0

    init(sampleRate: Double) { self.sampleRate = sampleRate }

    var windowCount: Int { peakL.count }

    /// Streams samples in; call `finish()` after the last block.
    mutating func add(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int) {
        for i in 0..<count {
            let l = left[i], r = right[i]
            let al = abs(l), ar = abs(r)
            if al > curPL { curPL = al }
            if ar > curPR { curPR = ar }
            curSL += l * l
            curSR += r * r
            curN += 1
            if curN == TapeEnvelope.window { push() }
        }
        frames += Int64(count)
    }

    mutating func finish() {
        if curN > 0 { lastWindowFrames = curN; push() }
    }

    private mutating func push() {
        peakL.append(curPL); peakR.append(curPR); squaresL.append(curSL); squaresR.append(curSR)
        curPL = 0; curPR = 0; curSL = 0; curSR = 0; curN = 0
    }

    /// What the console's meters would have measured over frames a ..< b: peaks are the maxima,
    /// the RMS sums cover every window touched. A span shorter than a window reads the window it is in.
    func telemetry(fromFrame a: Int64, toFrame b: Int64) -> ChannelTelemetry {
        var t = ChannelTelemetry()
        guard windowCount > 0, a < frames, b > 0 else { return t }
        let w = Int64(TapeEnvelope.window)
        let i0 = Int(max(0, a) / w)
        let i1 = max(i0, Int((min(b, frames) - 1) / w))
        guard i0 < windowCount else { return t }
        var n = 0
        for i in i0...min(i1, windowCount - 1) {
            t.peakLeft = max(t.peakLeft, peakL[i])
            t.peakRight = max(t.peakRight, peakR[i])
            t.sumSquaresLeft += squaresL[i]
            t.sumSquaresRight += squaresR[i]
            n += i == windowCount - 1 ? lastWindowFrames : TapeEnvelope.window
        }
        t.sumSquares = t.sumSquaresLeft + t.sumSquaresRight
        t.sampleCount = n * 2
        t.prePeakLeft = t.peakLeft
        t.prePeakRight = t.peakRight
        t.finishBlock()
        return t
    }

    /// Reads a whole audio file (any channel count; mono feeds both sides).
    static func measure(_ url: URL) throws -> TapeEnvelope {
        let file = try AVAudioFile(forReading: url)
        var env = TapeEnvelope(sampleRate: file.processingFormat.sampleRate)
        let chunk: AVAudioFrameCount = 32_768
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk) else {
            throw TapeDeck.TapeError(message: "could not make a buffer")
        }
        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: chunk)
            let n = Int(buffer.frameLength)
            if n == 0 { break }
            guard let data = buffer.floatChannelData else { break }
            let right = buffer.format.channelCount > 1 ? data[1] : data[0]
            env.add(left: data[0], right: right, count: n)
        }
        env.finish()
        return env
    }
}

/// The deck's moving numbers (counter, reel progress), in their own small object so only the
/// counter and the reels redraw while the tape plays.
final class TapePosition: ObservableObject {
    @Published fileprivate(set) var seconds: Double = 0
    @Published fileprivate(set) var duration: Double = 0
    var progress: Double { duration > 0 ? min(1, max(0, seconds / duration)) : 0 }
}

final class TapeDeck: NSObject, ObservableObject, AVAudioPlayerDelegate {
    struct TapeError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    enum Status: Equatable {
        case unloaded
        case blank                    // the song has no regions: nothing to play or dub
        case threading(Double)        // rendering the tape, 0…1
        case ready
        case failed(String)
    }

    @Published private(set) var status: Status = .unloaded
    @Published private(set) var playing = false
    @Published private(set) var dubbing = false
    /// LOOP on the deck: the tape goes back to the top and keeps playing when it runs out.
    @Published var looping = false
    /// A short note under the deck (dub done, busy…), cleared after a few seconds.
    @Published private(set) var message: String? = nil

    let position = TapePosition()
    /// The tape's level, for the deck's L / R VU needles.
    let meter = ChannelMeter()
    /// Set by the app: wakes the display clock when the tape starts.
    var wakeDisplay: (() -> Void)?

    private weak var session: Session?
    private(set) var projectURL: URL?
    private(set) var tapeURL: URL?
    private(set) var tapeKey: String?
    private(set) var envelope: TapeEnvelope?
    private var player: AVAudioPlayer?
    private var token = UUID()
    private var pending: (url: URL, thread: Bool, then: (() -> Void)?)?
    private var pendingDub: (format: DubFormat, completion: (URL?) -> Void)?
    private var playWhenReady = false
    /// Work waiting for the tape that is rendering to finish (deleting the project on the deck).
    private var afterThreading: [() -> Void] = []
    /// Last frame the meters read, so each display tick measures exactly what played since.
    private var meterFrame: Int64 = 0

    var tapesFolder: URL

    init(session: Session) {
        self.session = session
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        tapesFolder = caches.appendingPathComponent("Tapes", isDirectory: true)
        super.init()
    }

    var isThreading: Bool { if case .threading = status { return true } else { return false } }

    // MARK: Loading tapes

    /// The tape's name in the cache: changes whenever the song or one of its audio files changes.
    static func fingerprint(of project: Project, audioFolder: URL) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var hasher = SHA256()
        var sound = project
        sound.name = ""                     // renaming a tape doesn't change what is on it
        if let data = try? encoder.encode(sound) { hasher.update(data: data) }
        for clip in project.audioClips {
            let url = audioFolder.appendingPathComponent(clip.fileName)
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let stamp = "\(clip.fileName)|\(values?.fileSize ?? -1)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
            hasher.update(data: Data(stamp.utf8))
        }
        return hasher.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// Choose a project on the deck. `thread` false only switches the project (Open).
    /// While a tape is rendering the switch waits for it, then happens.
    func select(_ url: URL, thread: Bool = true, then: (() -> Void)? = nil) {
        guard let session else { return }
        if isThreading { pending = (url, thread, then); return }
        if session.store.url(for: session.project).standardizedFileURL != url.standardizedFileURL {
            stop(rewind: true)
            session.load(projectAt: url)
        }
        if thread { threadCurrent() }
        then?()
    }

    /// Puts the project on screen onto the deck (rendered or from the cache).
    func threadCurrent() {
        guard let session else { return }
        if isThreading { return }
        let project = session.project
        let url = session.store.url(for: project)
        let key = TapeDeck.fingerprint(of: project, audioFolder: session.store.audioFolder)
        if url.standardizedFileURL == projectURL?.standardizedFileURL, key == tapeKey,
           status == .ready || status == .blank { return }        // already on the deck
        unloadTape()
        projectURL = url
        tapeKey = key
        guard session.songRenderSeconds() != nil else {
            status = .blank
            settle()
            return
        }
        let file = tapesFolder.appendingPathComponent("\(project.id.uuidString)-\(key).wav")
        if FileManager.default.fileExists(atPath: file.path) {
            status = .threading(1)
            loadTape(file)
            return
        }
        let mine = UUID()
        token = mine
        status = .threading(0)
        render(project, to: file, token: mine, waited: 0)
    }

    /// Renders once every AUv3 of the song has loaded (it waits up to 20 s), so the tape has
    /// every instrument and effect on it.
    private func render(_ project: Project, to file: URL, token mine: UUID, waited: Double) {
        guard let session, token == mine else { return }
        if session.engine.pluginsLoading && waited < 20 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.render(project, to: file, token: mine, waited: waited + 0.25)
            }
            return
        }
        try? FileManager.default.createDirectory(at: tapesFolder, withIntermediateDirectories: true)
        let tmp = tapesFolder.appendingPathComponent("\(UUID().uuidString).rendering.wav")
        let started = session.renderTape(to: tmp, progress: { [weak self] p in
            guard let self, self.token == mine else { return }
            self.status = .threading(min(0.99, p))
        }) { [weak self] ok in
            guard let self else { return }
            guard self.token == mine else { try? FileManager.default.removeItem(at: tmp); return }
            guard ok else {
                try? FileManager.default.removeItem(at: tmp)
                self.status = .failed("TAPE FAILED — PRESS PLAY TO TRY AGAIN")
                self.settle()
                return
            }
            self.removeOldTapes(for: project.id, keeping: file)
            try? FileManager.default.removeItem(at: file)
            do { try FileManager.default.moveItem(at: tmp, to: file) } catch {
                self.status = .failed("TAPE FAILED — \(error.localizedDescription.uppercased())")
                self.settle()
                return
            }
            self.loadTape(file)
        }
        if !started {
            status = .failed("BUSY RENDERING — PRESS PLAY TO TRY AGAIN")
            settle()
        }
    }

    private func loadTape(_ file: URL) {
        let mine = UUID()
        token = mine
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // The player is opened here too, never on the main thread (Model/FileLoading.swift).
            let result = Result { () -> (TapeEnvelope, AVAudioPlayer) in
                let env = try TapeEnvelope.measure(file)
                let p = try AVAudioPlayer(contentsOf: file)
                p.prepareToPlay()
                return (env, p)
            }
            DispatchQueue.main.async {
                guard let self, self.token == mine else { return }
                do {
                    let (env, p) = try result.get()
                    p.delegate = self
                    self.player = p
                    self.envelope = env
                    self.tapeURL = file
                    self.position.duration = p.duration
                    self.position.seconds = 0
                    self.meterFrame = 0
                    self.status = .ready
                } catch {
                    self.status = .failed("TAPE FAILED — \(error.localizedDescription.uppercased())")
                }
                self.settle()
            }
        }
    }

    /// After threading ends: switch to a project chosen meanwhile, run a waiting dub, start playing.
    private func settle() {
        if !afterThreading.isEmpty {
            let work = afterThreading
            afterThreading = []
            work.forEach { $0() }
        }
        if let p = pending {
            pending = nil
            playWhenReady = false
            select(p.url, thread: p.thread, then: p.then)
            return
        }
        if let d = pendingDub {
            pendingDub = nil
            dub(d.format, completion: d.completion)
        }
        if playWhenReady {
            playWhenReady = false
            if status == .ready { play() }
        }
    }

    private func unloadTape() {
        token = UUID()
        player?.stop()
        player = nil
        envelope = nil
        tapeURL = nil
        playing = false
        position.seconds = 0
        position.duration = 0
        meterFrame = 0
    }

    // MARK: Deleting a project

    /// Runs `work` now, or as soon as the tape that is rendering is finished (the engine belongs
    /// to the render until then).
    func whenIdle(note: String? = nil, _ work: @escaping () -> Void) {
        if isThreading {
            afterThreading.append(work)
            if let note { say(note) }
        } else {
            work()
        }
    }

    /// Takes the tape off the deck: stops it, forgets its project and drops any dub or switch
    /// that was waiting for it. The deck shows NO TAPE until another project is threaded.
    func eject() {
        unloadTape()
        projectURL = nil
        tapeKey = nil
        pending = nil
        playWhenReady = false
        if let d = pendingDub { pendingDub = nil; d.completion(nil) }
        status = .unloaded
    }

    /// A project was deleted: a switch waiting to go to it is dropped, and every cached tape
    /// of it (any fingerprint, plus a half-written render) is removed from Caches/Tapes.
    func forget(projectAt url: URL, id: UUID) {
        if let p = pending, p.url.standardizedFileURL == url.standardizedFileURL {
            pending = nil
            if let d = pendingDub { pendingDub = nil; d.completion(nil) }
        }
        removeTapes(for: id)
    }

    /// Every cached tape of the project with this id.
    func removeTapes(for id: UUID) {
        let items = (try? FileManager.default.contentsOfDirectory(at: tapesFolder, includingPropertiesForKeys: nil)) ?? []
        for u in items where u.lastPathComponent.hasPrefix(id.uuidString) {
            try? FileManager.default.removeItem(at: u)
        }
    }

    private func removeOldTapes(for id: UUID, keeping: URL) {
        let items = (try? FileManager.default.contentsOfDirectory(at: tapesFolder, includingPropertiesForKeys: nil)) ?? []
        for u in items where u.lastPathComponent.hasPrefix(id.uuidString) && u.standardizedFileURL != keeping.standardizedFileURL {
            try? FileManager.default.removeItem(at: u)
        }
    }

    // MARK: Transport

    func togglePlay() { playing ? stop(rewind: false) : play() }

    func play() {
        switch status {
        case .ready:
            guard let player else { return }
            if player.currentTime >= player.duration - 0.01 { seek(to: 0) }
            session?.stop()                        // the arrangement's transport stays quiet
            if player.play() {
                playing = true
                meterFrame = frame(at: player.currentTime)
                wakeDisplay?()
            } else {
                say("THE TAPE COULD NOT PLAY")
            }
        case .threading:
            playWhenReady = true
        case .blank:
            say("BLANK TAPE — NOTHING RECORDED ON THIS PROJECT")
        case .failed, .unloaded:
            playWhenReady = true
            threadCurrent()
        }
    }

    /// Pauses; `rewind` also goes back to the top (RESET, choosing another tape).
    func stop(rewind: Bool) {
        player?.pause()
        playing = false
        playWhenReady = false
        if rewind { seek(to: 0) } else { position.seconds = player?.currentTime ?? 0 }
    }

    /// Back to the top; keeps playing if it was.
    func rewind() { seek(to: 0) }

    func seek(to seconds: Double) {
        let s = max(0, min(seconds, player?.duration ?? 0))
        player?.currentTime = s
        position.seconds = s
        meterFrame = frame(at: s)
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, player === self.player else { return }
            self.playing = false
            self.position.seconds = player.duration
            if self.looping && flag && player.duration > 0.05 {
                self.seek(to: 0)
                self.play()
            }
        }
    }

    /// RECORD on the deck: records the song onto a fresh tape. The cached tape is thrown away
    /// and the song is rendered again (after an AUv3 was updated, or to hear it from scratch);
    /// the reels turn while it records. Playing carries on from the top once it is recorded.
    func recordAgain() {
        guard let session, !isThreading else { return }
        guard session.songRenderSeconds() != nil else {
            say("BLANK TAPE — NOTHING TO RECORD")
            return
        }
        let wasPlaying = playing
        unloadTape()
        tapeKey = nil
        removeTapes(for: session.project.id)
        playWhenReady = wasPlaying
        threadCurrent()
    }

    /// Leaving the Projects page.
    func leave() {
        stop(rewind: false)
        pendingDub = nil
    }

    private func frame(at seconds: Double) -> Int64 {
        Int64(max(0, seconds) * (envelope?.sampleRate ?? 48_000))
    }

    // MARK: Display (called by DisplayClock every tick)

    func tick(dt: Double) {
        guard let player, let envelope else {
            meter.apply(ChannelTelemetry(), dt: dt, fresh: false)
            return
        }
        if playing {
            let now = player.currentTime
            if abs(now - position.seconds) > 0.004 { position.seconds = now }
            // The needles follow what is coming out of the speaker, not what the player has
            // just handed to the hardware.
            let audio = AVAudioSession.sharedInstance()
            let heard = max(0, now - audio.outputLatency - audio.ioBufferDuration)
            let to = frame(at: heard)
            let from = min(meterFrame, to)
            meter.apply(envelope.telemetry(fromFrame: from, toFrame: max(to, from + 1)), dt: dt, fresh: true)
            meterFrame = to
        } else {
            meter.apply(ChannelTelemetry(), dt: dt, fresh: false)
        }
    }

    // MARK: Dub

    /// Exports the tape on the deck (or `target`'s, which is threaded first) in `format`.
    func dub(_ format: DubFormat, target: URL? = nil, completion: @escaping (URL?) -> Void) {
        guard let session else { completion(nil); return }
        if let target, target.standardizedFileURL != projectURL?.standardizedFileURL {
            pendingDub = (format, completion)
            select(target)
            return
        }
        switch status {
        case .ready:
            guard let tapeURL else { completion(nil); return }
            dubbing = true
            session.dub(format, fromTape: tapeURL) { [weak self] url, note in
                self?.dubbing = false
                self?.say(note)
                completion(url)
            }
        case .threading:
            pendingDub = (format, completion)
        case .blank:
            say("BLANK TAPE — NOTHING TO DUB")
            completion(nil)
        case .failed, .unloaded:
            pendingDub = (format, completion)
            threadCurrent()
        }
    }

    private func say(_ text: String) {
        message = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.message == text { self?.message = nil }
        }
    }
}
