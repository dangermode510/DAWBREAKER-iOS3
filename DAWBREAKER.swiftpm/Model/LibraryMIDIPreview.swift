// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Library › MIDI Files › Play
//
// A MIDI file in the Library (a factory pattern, one of your own, a search or Favorites result)
// plays on the selected MIDI track's own instrument, through its MIDI FX and channel strip, at
// the project tempo, looping until stopped. Nothing is added to the song, recorded or captured.
// While the song plays it is locked to the bars, so it can be tried against the arrangement.
//
// The notes reach the track's player as one immutable clip (Engine/MidiTrackPlayer.swift
// `MIDIPreviewClip`, `MIDIPreviewSlot`): every event lands on its own sample, as a region's do.
// Picking another MIDI track moves the preview to that track's instrument; picking anything
// else, closing the Library or leaving MIDI Files stops it.

/// Pure: a MIDI file → the clip the player loops.
enum MIDIPreviewBuild {
    /// Every note of every part (drum parts too: a drum kit on the track plays them), over the
    /// file's length in whole bars of its opening meter (`lengthBeats` overrides it: a factory
    /// pattern knows its own bars, and may end on a rest).
    static func clip(_ file: MIDIFile, lengthBeats: Double? = nil) -> MIDIPreviewClip? {
        let notes = file.parts.flatMap(\.notes).filter { !$0.isMuted }
        guard !notes.isEmpty else { return nil }
        let length = lengthBeats ?? loopLength(endBeats: file.endBeats, meter: file.openingMeter)
        return MIDIPreviewClip(fileNotes: notes, nativeControls: file.parts.flatMap(\.controls),
                               lengthBeats: length)
    }

    /// The file's end rounded up to a whole bar (quarter-note beats), at least one bar. A note
    /// that ends a hair past a bar line (a rounding in the file) doesn't add a silent bar.
    static func loopLength(endBeats: Double, meter: MIDIFile.MeterChange?) -> Double {
        let bar = meter.map { Double($0.numerator) * 4 / Double(max($0.denominator, 1)) } ?? 4
        guard bar > 0 else { return max(4, endBeats) }
        return max(1, (endBeats / bar - 0.001).rounded(.up)) * bar
    }
}

/// The Library's MIDI file preview (main thread): which file plays, on which track.
final class LibraryMIDIPreview: ObservableObject {
    static let shared = LibraryMIDIPreview()

    /// The file playing (its row shows Stop), nil when none.
    @Published private(set) var playing: URL? = nil
    /// The track it plays on.
    private(set) var trackID: UUID? = nil
    /// A MIDI track is selected, so Play can sound (the keys are lit, not dimmed). Kept here so
    /// rows watch this one value, never the whole session.
    @Published private(set) var hasTarget = false
    /// Clips already read, newest last. Native clips can contain many more
    /// expression events than the short factory MIDI patterns: bound cached
    /// events as well as file count (the active file is always retained).
    private var cache: [(url: URL, clip: MIDIPreviewClip)] = []
    private static let cacheSize = 24
    private static let cacheEventBudget = 100_000
    /// The newest press: a file read in the background that lands after another press is dropped.
    private var press = 0
    private var loadTicket: LoadTicket?

    /// The track a preview plays on: the selected track, if it is a MIDI track that isn't frozen.
    static func target(in session: Session) -> UUID? {
        guard let id = session.selectedChannelID, let t = session.project.track(id),
              t.kind == .midi, t.frozenClipID == nil else { return nil }
        return id
    }

    /// Reads the selection again (the Library opening, a track picked).
    func refreshTarget(_ session: Session) {
        let has = LibraryMIDIPreview.target(in: session) != nil
        if hasTarget != has { hasTarget = has }
    }

    /// Play `url` on the selected MIDI track, or stop it if it is the one playing.
    func toggle(_ url: URL, session: Session, scope: Data? = nil) {
        if playing == url { stop(session); return }
        refreshTarget(session)
        guard let track = LibraryMIDIPreview.target(in: session) else {
            session.flash("SELECT A MIDI TRACK TO PLAY THIS FILE")
            return
        }
        stop(session)
        press += 1
        let mine = press
        let ticket = LoadTicket()
        loadTicket = ticket
        playing = url
        trackID = track
        if let clip = cache.first(where: { $0.url == url })?.clip {
            session.engine.previewMIDI(trackID: track, clip)
            return
        }
        let lengthBeats = MIDIPatternLibrary.pattern(file: url).map { Double($0.bars * $0.beatsPerBar) }
        FileLoading.queue.async {
            let clip: MIDIPreviewClip? = SampleFolders.withAccess(bookmark: scope) {
                guard !ticket.isCancelled,
                      FileLoading.makeLocal(url, ticket: ticket) == .local,
                      ImportLimits.refusal(url, kind: .midi) == nil else { return nil }
                return (try? Data(contentsOf: url)).flatMap { try? MIDIFile.parse($0) }.flatMap { MIDIPreviewBuild.clip($0, lengthBeats: lengthBeats) }
            }
            DispatchQueue.main.async { [weak self, weak session] in
                guard let self, let session, self.press == mine, self.playing == url else { return }
                guard let clip else {
                    self.playing = nil
                    self.trackID = nil
                    session.flash("THIS MIDI FILE HAS NO NOTES TO PLAY")
                    return
                }
                self.cache.removeAll { $0.url == url }
                self.cache.append((url, clip))
                var eventCount = self.cache.reduce(0) { $0 + $1.clip.events.count }
                while self.cache.count > 1 &&
                    (self.cache.count > LibraryMIDIPreview.cacheSize || eventCount > LibraryMIDIPreview.cacheEventBudget) {
                    eventCount -= self.cache.removeFirst().clip.events.count
                }
                if let track = self.trackID { session.engine.previewMIDI(trackID: track, clip) }
            }
        }
    }

    /// Stops whatever plays (its notes are released on the next block).
    func stop(_ session: Session) {
        press += 1
        loadTicket?.cancel()
        loadTicket = nil
        if let id = trackID { session.engine.previewMIDI(trackID: id, nil) }
        trackID = nil
        if playing != nil { playing = nil }
    }

    /// The selection changed: the preview moves to a newly picked MIDI track's instrument, or
    /// stops when the pick isn't one.
    func selectionChanged(_ session: Session) {
        refreshTarget(session)
        guard let url = playing else { return }
        let next = LibraryMIDIPreview.target(in: session)
        guard next != trackID else { return }
        guard let next, let clip = cache.first(where: { $0.url == url })?.clip else { stop(session); return }
        if let old = trackID { session.engine.previewMIDI(trackID: old, nil) }
        trackID = next
        session.engine.previewMIDI(trackID: next, clip)
    }
}
