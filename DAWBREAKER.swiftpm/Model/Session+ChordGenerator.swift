// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import CoreGraphics

// MARK: - Session: LOCKSMITH window (Shift-G; UI/ChordGeneratorWindow.swift)
//
// The window makes a progression in the project's key (Model/ChordGenerator.swift), plays it
// on a MIDI track to hear it (PREVIEW), and the sphere drags onto the tracks: the clip lands
// where it is dropped (a MIDI lane: on that track; the empty space, an audio lane or a header:
// a new MIDI track with the default instrument, MS26 unless another is set), one undo step.
// It is one of the pop-up windows: Shift-V hides and shows it with the others.

/// The clip a sphere drag carries (DragPayload `.chords`): a name, its length and its notes.
struct ChordClipPayload: Codable, Equatable {
    var name: String
    var lengthBeats: Double
    var notes: [MidiNote]
}

/// The generator's own state: what it shows changes often (a new progression, the preview's
/// chord) without redrawing the app.
final class ChordGeneratorLive: ObservableObject {
    static let settingsKey = "DAWBREAKER.ChordGeneratorSettings.v1"

    @Published var settings: ChordGeneratorSettings = ChordGeneratorLive.savedSettings() {
        didSet { if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: Self.settingsKey) } }
    }
    /// The progression on show (nil = the TYPE has nothing in this scale).
    @Published private(set) var progression: GeneratedProgression?
    /// Counts new progressions: the sphere reshuffles its notes each time it changes.
    @Published private(set) var shuffle = 0
    /// The chord the preview is playing (an index into the progression's spans), nil = stopped.
    @Published private(set) var playingSpan: Int?

    private var pool: [MIDIPattern] = []
    private var poolKey = ""
    /// The key it was last made in: root and scale.
    private var root = 0, scaleID = "minor", minor = true

    // Preview
    private weak var previewSession: Session?
    private var previewTrack: UUID?
    private var timer: Timer?
    private var started = Date()
    private var tempo = 120.0
    private var nextEvent = 0
    private var events: [(beat: Double, pitch: Int, velocity: Int)] = []
    private var sounding = Set<Int>()

    static func savedSettings() -> ChordGeneratorSettings {
        guard let data = UserDefaults.standard.data(forKey: settingsKey),
              var s = try? JSONDecoder().decode(ChordGeneratorSettings.self, from: data) else { return ChordGeneratorSettings() }
        if !MIDIPatternLibrary.genres.isEmpty && !MIDIPatternLibrary.genres.contains(s.genre) { s.genre = MIDIPatternLibrary.genres[0] }
        return s
    }

    var genres: [String] { MIDIPatternLibrary.genres }

    /// The project's key changed (or the window opened): the same progression, moved into it.
    func follow(_ key: MusicalKey) {
        let id = key.scaleID ?? (key.minor ? "minor" : "major")
        guard key.root != root || id != scaleID || key.minor != minor || progression == nil else { return }
        root = key.root; scaleID = id; minor = key.minor
        rebuild(keepSource: true)
    }

    /// A control changed: the clip is rebuilt; the TYPE or LENGTH picks a new progression.
    func set(_ change: (inout ChordGeneratorSettings) -> Void) {
        var s = settings
        change(&s)
        guard s != settings else { return }
        let newPool = s.genre != settings.genre || s.bars != settings.bars
        settings = s
        rebuild(keepSource: !newPool)
        if newPool { shuffle += 1 }
    }

    /// GENERATE: another progression of the TYPE, with a new humanize.
    func generate() {
        settings.seed = settings.seed &* 6364136223846793005 &+ 1442695040888963407
        rebuild(keepSource: false)
        shuffle += 1
    }

    /// ‹ / ›: the previous or next progression of the TYPE, in order.
    func step(_ by: Int) {
        refreshPool()
        guard !pool.isEmpty else { return }
        let at = pool.firstIndex { $0.id == progression?.sourceID } ?? 0
        let p = pool[((at + by) % pool.count + pool.count) % pool.count]
        make(from: p)
        shuffle += 1
    }

    /// Which of the pool is showing, "12 / 248".
    var position: String {
        guard let id = progression?.sourceID, let i = pool.firstIndex(where: { $0.id == id }) else { return "" }
        return "\(i + 1) / \(pool.count)"
    }

    private func refreshPool() {
        let key = "\(settings.genre)|\(scaleID)|\(minor)|\(settings.bars)"
        guard key != poolKey else { return }
        poolKey = key
        pool = ChordGenerator.pool(MIDIPatternLibrary.all, genre: settings.genre, scaleID: scaleID, minor: minor, bars: settings.bars)
    }

    private func rebuild(keepSource: Bool) {
        refreshPool()
        let current = progression?.sourceID
        if keepSource, let id = current, let p = pool.first(where: { $0.id == id }) {
            make(from: p)
        } else if let p = ChordGenerator.pick(pool, seed: settings.seed, avoiding: current) {
            make(from: p)
        } else {
            progression = nil
        }
    }

    private func make(from p: MIDIPattern) {
        let wasPlaying = timer != nil
        progression = ChordGenerator.make(from: p, settings: settings, root: root, scaleID: scaleID, minor: minor)
        if wasPlaying { restartPreview() }
    }

    /// What a drag or Place carries.
    var clip: ChordClipPayload? {
        guard let p = progression else { return nil }
        return ChordClipPayload(name: "\(settings.genre) Chords", lengthBeats: p.lengthBeats, notes: p.notes)
    }

    // MARK: Preview

    var isPreviewing: Bool { timer != nil }

    /// Plays the progression on `trackID` at the project's tempo, round and round, until stopped.
    func startPreview(_ session: Session, trackID: UUID) {
        stopPreview()
        previewSession = session
        previewTrack = trackID
        tempo = max(20, session.project.tempo)
        restartPreview()
    }

    private func restartPreview() {
        guard let p = progression, previewSession != nil else { return }
        allOff()
        var ev: [(beat: Double, pitch: Int, velocity: Int)] = []
        for n in p.notes {
            ev.append((n.startBeats, n.pitch, n.velocity))
            ev.append((n.endBeats - 0.001, n.pitch, 0))
        }
        // Offs before ons at the same moment.
        events = ev.sorted { $0.beat != $1.beat ? $0.beat < $1.beat : $0.velocity < $1.velocity }
        nextEvent = 0
        started = Date()
        timer?.invalidate()
        let t = Timer(timeInterval: 0.005, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    private func tick() {
        guard let p = progression, let session = previewSession, let track = previewTrack, p.lengthBeats > 0 else { stopPreview(); return }
        var beat = Date().timeIntervalSince(started) * tempo / 60
        if beat >= p.lengthBeats {
            // Round again: everything off, from the top.
            allOff()
            started = started.addingTimeInterval(p.lengthBeats * 60 / tempo)
            nextEvent = 0
            beat -= p.lengthBeats
        }
        while nextEvent < events.count, events[nextEvent].beat <= beat {
            let e = events[nextEvent]
            if e.velocity > 0 {
                session.auditionNoteOn(e.pitch, velocity: e.velocity, trackID: track)
                sounding.insert(e.pitch)
            } else if sounding.remove(e.pitch) != nil {
                session.auditionNoteOff(e.pitch, trackID: track)
            }
            nextEvent += 1
        }
        let span = p.spans.lastIndex { $0.startBeats <= beat + 1e-9 }
        if span != playingSpan { playingSpan = span }
    }

    private func allOff() {
        if let session = previewSession, let track = previewTrack {
            for pitch in sounding { session.auditionNoteOff(pitch, trackID: track) }
        }
        sounding.removeAll()
    }

    func stopPreview() {
        timer?.invalidate()
        timer = nil
        allOff()
        if playingSpan != nil { playingSpan = nil }
    }
}

extension Session {
    /// Shift-G, or the Tracks area's generator key: opens the window (in the project's key), or
    /// closes it.
    func toggleChordGenerator() {
        if chordGeneratorOpen && !popUpsHidden {
            closeChordGenerator()
        } else {
            chordGenerator.follow(project.key)
            if popUpsHidden { showPopUpWindows() }
            chordGeneratorOpen = true
            raiseFloatingWindow(.locksmith)
        }
    }

    func closeChordGenerator() {
        chordGenerator.stopPreview()
        chordGeneratorOpen = false
    }

    /// The MIDI track PREVIEW plays on: the focused one when it is a MIDI track, else the first
    /// MIDI track (sequencer lanes and stacks left out).
    var chordPreviewTrack: UUID? {
        if let t = midiDropTrack(selectedChannelID) { return t.id }
        return project.tracks.first { midiDropTrack($0.id) != nil }?.id
    }

    func toggleChordPreview() {
        let g = chordGenerator
        if g.isPreviewing { g.stopPreview(); return }
        guard let id = chordPreviewTrack else { flash("ADD A MIDI TRACK TO HEAR THE CHORDS"); return }
        g.startPreview(self, trackID: id)
    }

    /// The generator's clip dropped at `atBeat` on `trackID` (a plain MIDI track takes it; anything
    /// else, or nil, makes a new MIDI track with the default instrument). One undo step.
    @discardableResult
    func placeGeneratedChords(_ clip: ChordClipPayload, onTrack trackID: UUID?, atBeat: Double) -> UUID? {
        guard !clip.notes.isEmpty, clip.lengthBeats > 0 else { flash("NO CHORDS TO PLACE"); return nil }
        let start = max(0, atBeat)
        var region = Region(kind: .midi, name: clip.name, startBeats: start, lengthBeats: clip.lengthBeats)
        // Fresh note ids: the same progression dropped twice is two clips of their own.
        region.notes = clip.notes.map { MidiNote(pitch: $0.pitch, startBeats: $0.startBeats, lengthBeats: $0.lengthBeats, velocity: $0.velocity) }
        let onto = midiDropTrack(trackID)?.id
        var made: Track? = nil
        if onto == nil {
            var t = Track(name: "CHORDS", kind: .midi)
            t.color = TrackColor.allCases[project.tracks.count % TrackColor.allCases.count]
            equipNewInstrumentTrack(&t)      // the default instrument patch, else MS26: it plays at once
            t.regions = [region]
            made = t
        }
        let newTrack = made
        let placed = region
        edit("Add Chords") { p in
            if let onto { p.update(onto) { $0.regions.append(placed) } } else if let newTrack { p.tracks.append(newTrack) }
        }
        if let id = onto ?? newTrack?.id { focusTrack(id) }
        selectedRegionID = region.id
        growSong(to: region.endBeats)
        let bars = Int((clip.lengthBeats / Double(max(1, project.timeSignature.beatsPerBar))).rounded())
        flash("\(clip.name.uppercased()) PLACED · \(bars) BARS" + (onto == nil ? " · NEW TRACK" : ""))
        return region.id
    }

    /// The window's PLACE key: the clip at the playhead on the focused MIDI track (or a new one).
    func placeChordsAtPlayhead() {
        guard let clip = chordGenerator.clip else { flash("NO CHORDS TO PLACE"); return }
        placeGeneratedChords(clip, onTrack: selectedChannelID, atBeat: snapBeat(playheadBeats))
    }
}
