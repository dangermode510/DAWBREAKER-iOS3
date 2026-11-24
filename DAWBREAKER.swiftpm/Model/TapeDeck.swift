// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import CryptoKit
import Foundation

// MARK: - The Projects deck's tape
//
// Tapping a project on the PROJECTS page only puts it on the deck: its file is read (name, tempo,
// key, its J37 settings) and nothing of the song loads, no instrument, plug-in or audio file.
// Only OPEN PROJECT (or a double-tap) opens the song in the arrangement (`openSong`).
// PLAY threads the tape: the song's 32-bit float WAV, the "tape", from the cache when one was
// made for this exact song, which costs nothing but reading the file. Only when there is none
// yet (a new or edited song) is the song opened and rendered through every track, rack, bus and
// the master (the same offline render as Bounce / Dub), once. PREVIEW then plays that WAV file
// on the deck's own tape machine (Engine/TapeMachine.swift):
//   • Play / Space plays and pauses it, Stop pauses, Rewind (and Return) goes back to the top,
//     RESET stops and rewinds.
//   • J37 ON (the deck's J37 row, `j37`) plays the tape through the J37 Tape machine live, every
//     knob heard at once; OFF plays it plain. Each project keeps its own J37 settings.
//   • The L and R VU needles read what the machine played, through the same `ChannelMeter`
//     ballistics as the console's VUs.
//   • The tape counter is the machine's position; the reels turn while it plays.
//   • DUB encodes the tape into the chosen file type without rendering the song again; with J37
//     ON the tape goes through J37 first, so the file has the tape sound baked in.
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

final class TapeDeck: NSObject, ObservableObject {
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
    @Published var looping = false { didSet { machine.looping = looping } }
    /// The J37 row's settings for the project on the deck (saved per project).
    @Published private(set) var j37 = DeckTapeSettings()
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
    private let machine = TapeMachine()
    private var token = UUID()
    private var pending: (url: URL, thread: Bool, then: (() -> Void)?)?
    private var pendingDub: (format: DubFormat, completion: (URL?) -> Void)?
    private var playWhenReady = false
    /// Work waiting for the tape that is rendering to finish (deleting the project on the deck).
    private var afterThreading: [() -> Void] = []
    /// The tape's render is running in the engine (not still waiting for plug-ins to load).
    private var renderRunning = false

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
    /// `file` is where a clip's audio is (nil: a referenced file not looked up, which counts by
    /// its reference only). Where the song was left on screen (`view`) is not part of it.
    static func fingerprint(of project: Project, file: (AudioClip) -> URL?) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var hasher = SHA256()
        var sound = project
        sound.name = ""                     // renaming a tape doesn't change what is on it
        sound.view = nil                    // nor does scrolling or zooming the song
        if let data = try? encoder.encode(sound) { hasher.update(data: data) }
        for clip in project.audioClips {
            guard let url = file(clip) else { continue }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let stamp = "\(clip.fileName)|\(values?.fileSize ?? -1)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
            hasher.update(data: Data(stamp.utf8))
        }
        return hasher.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// The song on the deck, as its file holds it (nothing of it is loaded). Nil: none picked.
    @Published private(set) var song: Project?

    /// Choose a project on the deck: only its file is read. `thread` false leaves it at that: its
    /// tape threads when PLAY is pressed. While a tape is rendering the switch waits for it.
    func select(_ url: URL, thread: Bool, then: (() -> Void)? = nil) {
        if isThreading { pending = (url, thread, then); return }
        if url.standardizedFileURL != projectURL?.standardizedFileURL || song == nil {
            stop(rewind: true)
            forgetTape()        // the last song's tape is not this one's
            projectURL = url
            song = readSong(url)
            if let song { loadJ37(for: song) }
        }
        if thread { threadCurrent() }
        then?()
    }

    /// OPEN PROJECT / double-tap: the song goes into the arrangement, the only way a song loads
    /// from this page. A tape still rendering finishes first (the engine is the render's).
    func openSong(_ url: URL, then: @escaping () -> Void) {
        whenIdle(note: "OPENING AFTER THE TAPE IS THREADED") { [weak self] in
            guard let self, let session = self.session else { return }
            self.stop(rewind: true)
            if session.store.url(for: session.project).standardizedFileURL != url.standardizedFileURL {
                session.load(projectAt: url)
            }
            then()
        }
    }

    /// The song at `url` as Open would show it (its file, or its newer autosave). The open song
    /// before it was ever saved has no file: it is read from memory.
    private func readSong(_ url: URL) -> Project? {
        guard let session else { return nil }
        if let p = try? session.store.loadLatest(url) { return p }
        return session.store.url(for: session.project).standardizedFileURL == url.standardizedFileURL ? session.project : nil
    }

    /// Where a clip's audio is, without the song loaded: a recorded or imported clip is in the
    /// Audio folder; a referenced one counts by its reference (looking it up would open the song).
    private func clipFile(_ clip: AudioClip) -> URL? {
        guard let session, !clip.isReferenced else { return nil }
        return session.store.audioFolder.appendingPathComponent(clip.fileName)
    }

    /// Threads the tape of the song on the deck (the open song if none was picked): from the
    /// cache when this exact song has one, else the song is opened and rendered, once.
    func threadCurrent() {
        guard let session else { return }
        if isThreading { return }
        let url = projectURL ?? session.store.url(for: session.project)
        guard let project = (url.standardizedFileURL == projectURL?.standardizedFileURL ? song : nil) ?? readSong(url) else {
            status = .failed("TAPE FAILED — THE PROJECT FILE COULD NOT BE READ")
            settle()
            return
        }
        let key = TapeDeck.fingerprint(of: project, file: { clipFile($0) })
        if url.standardizedFileURL == projectURL?.standardizedFileURL, key == tapeKey,
           status == .ready || status == .blank { return }        // already on the deck
        unloadTape()
        projectURL = url
        song = project
        tapeKey = key
        loadJ37(for: project)
        guard Session.renderSeconds(of: project) != nil else {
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
        // No tape of this song yet: it has to be played through its instruments and effects
        // once, so it is opened (behind the page; MIDI input stays shut there) and rendered.
        if session.store.url(for: session.project).standardizedFileURL != url.standardizedFileURL {
            session.load(projectAt: url)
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
            self.renderRunning = false
            guard self.token == mine else { try? FileManager.default.removeItem(at: tmp); return }
            guard ok else {
                try? FileManager.default.removeItem(at: tmp)
                if self.abandonThreading {
                    // Cancelled (leaving the page, New Tape): nothing failed, the tape is simply not made.
                    self.abandonThreading = false
                    self.forgetTape()
                    self.settle()
                    return
                }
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
        renderRunning = started
        if !started {
            status = .failed("BUSY RENDERING — PRESS PLAY TO TRY AGAIN")
            settle()
        }
    }

    private func loadTape(_ file: URL) {
        let mine = UUID()
        token = mine
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // Mapped and its first seconds read in here, never on the main thread (Model/FileLoading.swift).
            let result = Result { () -> MappedTape in
                let t = try MappedTape(url: file)
                t.touch(from: 0, to: Int(6 * t.sampleRate))
                return t
            }
            DispatchQueue.main.async {
                guard let self, self.token == mine else { return }
                do {
                    let t = try result.get()
                    self.machine.load(t)
                    self.machine.looping = self.looping
                    self.applyJ37()
                    self.tapeURL = file
                    self.position.duration = self.machine.duration
                    self.position.seconds = 0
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
        machine.load(nil)
        tapeURL = nil
        playing = false
        position.seconds = 0
        position.duration = 0
    }

    // MARK: J37

    private func loadJ37(for project: Project) {
        j37 = DeckTapeStore.shared.settings(for: project.id)
        applyJ37()
    }

    private func applyJ37() {
        machine.apply(j37, tempo: song?.tempo ?? session?.project.tempo ?? 120)
    }

    /// A change on the J37 row: heard at once, saved with the project on the deck.
    func setJ37(_ s: DeckTapeSettings) {
        guard s != j37 else { return }
        j37 = s
        applyJ37()
        if let id = song?.id ?? session?.project.id { DeckTapeStore.shared.save(s, for: id) }
    }

    // MARK: New Tape first

    /// New Tape comes before anything the deck is doing: a tape still threading is stopped (it
    /// threads again on PLAY), a waiting switch, play or dub is dropped, and `work` runs at once,
    /// or as soon as the engine has stopped the render (within a buffer).
    func dropEverything(then work: @escaping () -> Void) {
        pending = nil
        playWhenReady = false
        if let d = pendingDub { pendingDub = nil; d.completion(nil) }
        stop(rewind: true)
        if isThreading && renderRunning {
            afterThreading.append(work)          // runs once the engine has let the render go
            cancelThreading()
        } else {
            if isThreading { cancelThreading() } // still waiting for plug-ins: nothing rendered yet
            work()
        }
    }

    /// Stops the tape that is threading. A running render is cancelled in the engine and its
    /// completion lets go of the tape; one still waiting for plug-ins is simply forgotten.
    private func cancelThreading() {
        if renderRunning {
            abandonThreading = true
            session?.engine.cancelOfflineRender()
        } else {
            forgetTape()
            settle()
        }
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
        song = nil
        tapeKey = nil
        pending = nil
        playWhenReady = false
        if let d = pendingDub { pendingDub = nil; d.completion(nil) }
        status = .unloaded
    }

    /// A tape was renamed: the deck keeps it (and its tape: renaming changes nothing on it).
    func renamed(from old: URL, to new: URL, name: String) {
        guard old.standardizedFileURL == projectURL?.standardizedFileURL else { return }
        projectURL = new
        song?.name = name
    }

    /// A project was deleted: a switch waiting to go to it is dropped, the deck lets it go if
    /// it was on it, and every cached tape of it (any fingerprint, plus a half-written render) is
    /// removed from Caches/Tapes.
    func forget(projectAt url: URL, id: UUID) {
        if url.standardizedFileURL == projectURL?.standardizedFileURL { eject() }
        if let p = pending, p.url.standardizedFileURL == url.standardizedFileURL {
            pending = nil
            if let d = pendingDub { pendingDub = nil; d.completion(nil) }
        }
        removeTapes(for: id)
        DeckTapeStore.shared.forget(id)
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
            session?.stop()                        // the arrangement's transport stays quiet
            if machine.play() {
                playing = true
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
        machine.pause()
        playing = false
        playWhenReady = false
        if rewind { seek(to: 0) } else { position.seconds = machine.seconds }
    }

    /// Back to the top; keeps playing if it was.
    func rewind() { seek(to: 0) }

    func seek(to seconds: Double) {
        let s = max(0, min(seconds, machine.duration))
        machine.seek(to: s)
        position.seconds = s
    }

    /// RECORD on the deck: records the song onto a fresh tape. The cached tape is thrown away
    /// and the song is rendered again (after an AUv3 was updated, or to hear it from scratch);
    /// the reels turn while it records. Playing carries on from the top once it is recorded.
    func recordAgain() {
        guard let session, !isThreading else { return }
        guard let project = song ?? projectURL.flatMap({ readSong($0) }) ?? Optional(session.project),
              Session.renderSeconds(of: project) != nil else {
            say("BLANK TAPE — NOTHING TO RECORD")
            return
        }
        let wasPlaying = playing
        unloadTape()
        tapeKey = nil
        removeTapes(for: project.id)
        playWhenReady = wasPlaying
        threadCurrent()
    }

    /// True while the Projects page is on screen. Off it, the deck runs nothing: no tape is
    /// rendered, mapped or played, and the display clock skips it.
    private(set) var onPage = false

    /// Arriving on the Projects page: the deck may load and play again.
    func arrive() { onPage = true }

    /// Leaving the Projects page: everything the deck holds goes, so the open song has the
    /// engine and the CPU to itself. A tape still rendering is cancelled (the next visit
    /// renders it again), the mapped tape is let go and the deck's audio engine stops.
    func leave() {
        onPage = false
        stop(rewind: false)
        pendingDub = nil
        // A project chosen while the tape rendered still opens, without a tape of its own.
        if let p = pending { pending = (p.url, false, p.then) }
        if isThreading { cancelThreading() } else { forgetTape() }
        machine.sleep()
    }

    /// The tape render was cancelled (leaving the page, or New Tape).
    private var abandonThreading = false

    /// No tape on the deck and none remembered: the next visit threads the song afresh (from
    /// the cache when it is unchanged).
    private func forgetTape() {
        unloadTape()
        projectURL = nil
        song = nil
        tapeKey = nil
        playWhenReady = false
        status = .unloaded
    }

    // MARK: Display (called by DisplayClock every tick)

    func tick(dt: Double) {
        guard status == .ready else {
            meter.apply(ChannelTelemetry(), dt: dt, fresh: false)
            return
        }
        if playing {
            let now = machine.seconds
            if abs(now - position.seconds) > 0.004 { position.seconds = now }
            meter.apply(machine.takeMeters(), dt: dt, fresh: true)
            if machine.takeFinished() {
                // The tape ran out (LOOP keeps it going inside the machine).
                playing = false
                position.seconds = machine.duration
            }
        } else {
            _ = machine.takeMeters()
            meter.apply(ChannelTelemetry(), dt: dt, fresh: false)
        }
    }

    // MARK: Dub

    /// Exports the tape on the deck (or `target`'s, which is threaded first) in `format`.
    func dub(_ format: DubFormat, target: URL? = nil, completion: @escaping (URL?) -> Void) {
        guard let session else { completion(nil); return }
        if let target, target.standardizedFileURL != projectURL?.standardizedFileURL {
            pendingDub = (format, completion)
            // Dubbing another project needs its tape threaded before the queued export.
            select(target, thread: true)
            return
        }
        switch status {
        case .ready:
            guard let tapeURL else { completion(nil); return }
            dubbing = true
            let p = song ?? session.project
            session.dub(format, fromTape: tapeURL, title: p.name, tempo: p.tempo, j37: j37.on ? j37 : nil) { [weak self] url, note in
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
