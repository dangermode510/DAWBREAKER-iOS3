// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: transport, tempo, key, count-in, metronome and the cycle

extension Session {
    // MARK: Transport

    /// Cycle range (the yellow bar on the ruler). `snapped`: the beats are already on the snap
    /// (the ruler's drags, Model/CycleRuler.swift); otherwise both ends are put on it here.
    /// `commit` = the drag's last step (one undo step). The live steps reach the engine at once
    /// (tempo-slider style, transport settings only), so a playing cycle follows the drag as in
    /// While a take runs the laps keep the cycle they started with until the drag ends.
    /// `shown`: where the band is drawn during a live step (under the finger, unsnapped).
    func setLoopRange(start: Double, end: Double, commit: Bool, snapped: Bool = false, shown: LocatorSpan? = nil) {
        let minLen = cycleMinimumBeats
        let s = max(0, snapped ? start : snapBeat(start))
        let e = max(s + minLen, snapped ? end : snapBeat(end))
        if commit {
            edit("Cycle range") { $0.transport.loopStartBeats = s; $0.transport.loopEndBeats = e; $0.transport.loopEnabled = true }
            loopDrag.setCycle(nil)   // after the edit: the band never shows the old place for a frame
        } else {
            // Live: only the small drag box changes (the rulers and the locator lines redraw, the
            // lanes don't), and the engine follows at once so a playing cycle loops on the new range.
            loopDrag.setCycle(.init(start: s, end: e), shown: shown)
            if !takeInProgress {
                engine.post(.transportSettings(tempo: project.tempo, beatsPerBar: project.timeSignature.beatsPerBar,
                                               transport: loopDrag.applied(to: project.transport)))
            }
        }
    }

    /// A press on the punch ruler that turned out to be a scroll: the punch band goes back to
    /// where it was (the project never changed during the drag, only the drag box did).
    func restorePunch() { loopDrag.setPunch(nil) }

    /// A press on the cycle row that turned out to be a scroll: the cycle goes back to how it was
    /// (on or off, where it was). `commit` on the press's end: no undo step (nothing changed).
    func restoreLoop(_: TransportState, commit _: Bool = false) {
        // The project never changed during the drag (only the drag box did): clearing the box puts
        // the cycle back on screen, and the engine gets the project's cycle again.
        loopDrag.setCycle(nil)
        if !takeInProgress {
            engine.post(.transportSettings(tempo: project.tempo, beatsPerBar: project.timeSignature.beatsPerBar, transport: project.transport))
        }
    }

    /// The shortest cycle with the arrangement's snap (one snap step, never under a sixteenth).
    var cycleMinimumBeats: Double { CycleRange.minimumLength(snapBeats: arrangementSnapBeats) }

    func setCycle(toRegion id: UUID, trackID: UUID) {
        guard let r = project.track(trackID)?.region(id) else { return }
        edit("Cycle to region") { $0.transport.loopStartBeats = r.startBeats; $0.transport.loopEndBeats = r.endBeats; $0.transport.loopEnabled = true }
        flash("CYCLE \(Int(r.startBeats / beatsPerBar) + 1) – \(Int(r.endBeats / beatsPerBar) + 1)")
    }

    func cycleAroundSelection() {
        let span: LocatorSpan
        if let m = tracksMarquee, m.end > m.start {
            span = LocatorSpan(start: m.start, end: m.end)
        } else {
            var ids = selectedRegionIDs
            if let id = selectedRegionID { ids.insert(id) }
            guard !ids.isEmpty else { return }
            let regions = project.tracks.flatMap(\.regions).filter { ids.contains($0.id) }
            guard let start = regions.map(\.startBeats).min(), let end = regions.map(\.endBeats).max(),
                  end > start else { return }
            span = LocatorSpan(start: start, end: end)
        }
        edit("Cycle to Selection") { p in
            p.transport.loopStartBeats = span.start
            p.transport.loopEndBeats = span.end
            p.transport.loopEnabled = true
        }
    }

    var playheadBeats: Double { max(0, engine.publishedTransport.positionBeats) }

    /// Play (Space). With Cycle on, playback always restarts from the cycle's first bar; with
    /// Cycle off it resumes where it paused. A take's count-in position is left alone.
    func play(fromBeat insertion: Double? = nil) {
        if waitsForExport("PLAYBACK") { return }
        let liveBeat = insertion ?? (playheadBeats >= project.songEndBeats ? 0 : playheadBeats)
        if liveLAN?.routeTransport(playing: true, beat: liveBeat) == true { return }
        marqueeInsertionBeat = nil
        engine.ensureRunning()
        engine.refreshPluginLatencies()
        let tr = project.transport
        // At or past the Song End marker (Cycle off): playback starts again from bar 1.
        if !takeInProgress, let insertion {
            engine.post(.locate(beats: max(0, insertion)))
        } else if !takeInProgress, let from = SongEnd.playStart(position: engine.publishedTransport.positionBeats,
                                                         end: project.songEndBeats, cycleOn: tr.loopEnabled) {
            engine.post(.locate(beats: from))
        }
        // Cycle on: every restart begins at the first bar of the cycle. Cycle off: playback
        // continues from wherever it was paused.
        if insertion == nil && tr.loopEnabled && !takeInProgress {
            engine.post(.locate(beats: tr.loopStartBeats))
        }
        engine.post(.play)
        noteTransport(true)
    }

    func locate(beats: Double) {
        if liveLAN?.routeTransport(playing: isTransportPlaying, beat: beats) == true { return }
        marqueeInsertionBeat = nil
        engine.post(.locate(beats: max(0, beats)))
    }

    /// Dragging the playhead: drawn at `beats` at once, and the engine follows.
    func scrubPlayhead(to beats: Double) {
        marqueeInsertionBeat = nil
        let b = max(0, beats)
        playheadScrub.move(to: b)
        engine.post(.locate(beats: b))
    }

    /// The playhead drag is over.
    func endScrub() {
        let beat = playheadScrub.dragging
        playheadScrub.release()
        if let beat { _ = liveLAN?.routeTransport(playing: isTransportPlaying, beat: beat) }
    }

    /// External MIDI Clock: Start or Continue came in. The engine starts the song on the clock's
    /// first tick (where the clock says, nothing to locate here); the screen shows it playing.
    func followExternalStart() {
        if waitsForExport("PLAYBACK") { return }
        liveLAN?.endForUnsupportedRuntime("External clock")
        engine.ensureRunning()
        noteTransport(true)
    }

    func stop() {
        nitrousPerformance.cancelForStop(session: self)
        if liveLAN?.routeTransport(playing: false, beat: playheadBeats) == true { return }
        marqueeInsertionBeat = nil
        engine.post(.stop)
        noteTransport(false)
        if takeInProgress { finishTake() }
    }

    /// Return / Enter (and the to-start keys), from any window: Cycle on = the playhead goes to
    /// the first beat of the cycle, wherever the cycle sits in the arrangement; Cycle off = the
    /// song start (1 1 1 1). Playing keeps playing from there.
    func returnToStart() {
        marqueeInsertionBeat = nil
        learnTouched(.command(.goToStart))
        let beats = Session.returnTarget(project.transport)
        if liveLAN?.routeTransport(playing: isTransportPlaying, beat: beats) == true { return }
        if beats > 0 {
            engine.post(.locate(beats: beats))
        } else {
            engine.post(.returnToStart)
        }
    }

    /// Where Return puts the playhead, in beats.
    static func returnTarget(_ t: TransportState) -> Double {
        guard t.loopEnabled, t.loopEndBeats > t.loopStartBeats else { return 0 }
        return max(0, t.loopStartBeats)
    }

    /// Space / the Play key: play, or pause if playing. Decided from what this session last
    /// told the engine (for half a second), then from the engine itself — never from the
    /// screen's display clock, which updates only 10× a second when idle and made quick
    /// presses start playback again instead of pausing.
    func togglePlay() {
        learnTouched(.command(.playStop))
        // Honour the most recent transport command before checking device state: the engine
        // can still be starting when Space arrives immediately after Play.
        if isTransportPlaying || takeInProgress { stop(); return }
        // play() restarts a stopped device before posting the transport command.
        play(fromBeat: keyFocus == .tracks ? marqueeInsertionBeat : nil)
    }

    func togglePlay(isPlaying _: Bool) { togglePlay() }

    var isTransportPlaying: Bool {
        if let intent = liveLAN?.playingIntent { return intent }
        if let i = transportIntent, ProcessInfo.processInfo.systemUptime - i.at < 0.5 { return i.playing }
        return engine.publishedTransport.playing
    }

    private func noteTransport(_ playing: Bool) {
        transportIntent = (playing, ProcessInfo.processInfo.systemUptime)
        noteAnalysisTransport()
    }

    /// Background stem splits wait while the song plays or records (Model/AudioAnalysisCenter.swift).
    func noteAnalysisTransport() {
        AudioAnalysisCenter.shared.transport(playing: transportIntent?.playing ?? false, recording: takeInProgress)
    }

    func toggleLoop() {
        learnTouched(.command(.cycle))
        edit(project.transport.loopEnabled ? "Cycle off" : "Cycle on") { $0.transport.loopEnabled.toggle() }
        flash(project.transport.loopEnabled ? "CYCLE ON" : "CYCLE OFF")
    }

    // MARK: Label Punch (punch in / punch out recording)

    var punchOn: Bool { project.transport.punchEnabled }

    /// The Cycle key's menu › Label Punch: shows the red punch locators in the ruler; while on,
    /// takes only write between them (audio and MIDI). The cycle is left exactly as it was.
    func togglePunch() {
        learnTouched(.command(.punch))
        let on = !project.transport.punchEnabled
        edit(on ? "Label Punch on" : "Label Punch off") { p in
            p.transport.punchEnabled = on
            let r = PunchRange.normalized(p.transport.punchInBeats, p.transport.punchOutBeats)
            p.transport.punchInBeats = r.punchIn; p.transport.punchOutBeats = r.punchOut
        }
        flash(on ? "LABEL PUNCH ON — \(punchLabel)" : "LABEL PUNCH OFF")
    }

    /// The punch locators (the red band in the punch ruler). Snapped to the arrangement's snap
    /// (`snapped`: already on it, from the punch ruler's drags, Model/CycleRuler.swift);
    /// `commit` = the drag's last step (one undo step), otherwise a live screen-only change, drawn
    /// at `shown` (under the finger) while it lands on the snapped range.
    func setPunchRange(punchIn: Double, punchOut: Double, commit: Bool, snapped: Bool = false, shown: LocatorSpan? = nil) {
        let r = PunchRange.normalized(snapped ? punchIn : snapBeat(punchIn), snapped ? punchOut : snapBeat(punchOut))
        let change: (inout Project) -> Void = { p in
            p.transport.punchInBeats = r.punchIn; p.transport.punchOutBeats = r.punchOut; p.transport.punchEnabled = true
        }
        if commit {
            edit("Punch range", change)
            loopDrag.setPunch(nil)
        } else {
            loopDrag.setPunch(.init(start: r.punchIn, end: r.punchOut), shown: shown)   // live: the rulers only
        }
    }

    /// "PUNCH 2.1 – 4.1" (bar.beat of each locator).
    var punchLabel: String {
        "PUNCH \(punchPosition(project.transport.punchInBeats)) – \(punchPosition(project.transport.punchOutBeats))"
    }

    /// A locator's bar.beat ("5.1"), as the punch ruler's tabs show it.
    func punchPosition(_ beats: Double) -> String {
        let bpb = max(beatsPerBar, 1)
        let b = max(0, beats) + 1e-9
        return "\(Int(floor(b / bpb)) + 1).\(Int(floor(b.truncatingRemainder(dividingBy: bpb))) + 1)"
    }

    /// The punch ruler's Run-Up (bars before punch in when a take starts with Cycle off; 0 =
    /// from the playhead). One undo step.
    func setPunchRunUp(bars: Int) {
        let v = PunchRunUp.valid(bars)
        guard v != project.transport.punchRunUpBars else { return }
        edit("Punch run-up") { $0.transport.punchRunUpBars = v }
        flash("RUN-UP \(PunchRunUp.label(v).uppercased())")
    }

    /// Punch In / Punch Out at the playhead (snapped). Moving one past the other keeps the
    /// shortest range on the far side.
    func setPunchInAtPlayhead() {
        let at = max(0, engine.publishedTransport.positionBeats)
        let out = max(project.transport.punchOutBeats, snapBeat(at) + max(PunchRange.minimumBeats, arrangementSnapBeats))
        setPunchRange(punchIn: at, punchOut: out, commit: true)
        flash(punchLabel)
    }

    func setPunchOutAtPlayhead() {
        let at = max(0, engine.publishedTransport.positionBeats)
        let pin = min(project.transport.punchInBeats, snapBeat(at) - max(PunchRange.minimumBeats, arrangementSnapBeats))
        setPunchRange(punchIn: max(0, pin), punchOut: at, commit: true)
        flash(punchLabel)
    }

    /// Move the playhead by whole bars from where it is now (the last published position).
    func nudge(bars: Int) {
        marqueeInsertionBeat = nil
        if bars == 1 || bars == -1 { learnTouched(.command(bars > 0 ? .forwardBar : .rewindBar)) }
        let t = engine.publishedTransport
        let beatsPerBar = Double(max(project.timeSignature.beatsPerBar, 1))
        let currentBar = floor(t.positionBeats / beatsPerBar)
        let target = max(0, (currentBar + Double(bars)) * beatsPerBar)
        engine.post(.locate(beats: target))
    }

    // MARK: Count-in and metronome

    /// COUNT IN: clicks before the take's first beat. Saved with the project
    /// (Settings › Project › Recording › Count-in: None, 1–4 bars or 1/4 … 16/4); the COUNT IN
    /// key turns it off and back on to the last length used.
    var countIn: CountIn { project.settings.countIn }

    var countInOn: Bool {
        get { !countIn.isNone }
        set { setCountIn(newValue ? lastCountIn : .none) }
    }

    func setCountIn(_ c: CountIn) {
        if !c.isNone { lastCountIn = c }
        updateSettings { $0.countIn = c }
    }

    /// Shift-K and the metronome menu's Count In: off, or back on at the last length used.
    func toggleCountIn() {
        learnTouched(.command(.countIn))
        countInOn.toggle()
        flash(countInOn ? "COUNT IN \(countIn.label.uppercased())" : "COUNT IN OFF")
    }

    /// The metronome menu's choices: Simple Mode, Click While Recording, …only During
    /// Count-in, Click While Playing. Saved with the project, like Settings › Metronome.
    func setMetronomeMode(simple: Bool? = nil, whileRecording: Bool? = nil, onlyCountIn: Bool? = nil, whilePlaying: Bool? = nil) {
        updateSettings { s in
            if let simple { s.metronome.simpleMode = simple }
            if let whileRecording { s.metronome.clickWhileRecording = whileRecording }
            if let onlyCountIn {
                s.metronome.onlyDuringCountIn = onlyCountIn
                // Only the count-in clicks while recording: recording clicks must be on for it to mean anything.
                if onlyCountIn { s.metronome.clickWhileRecording = true }
            }
            if whileRecording == false { s.metronome.onlyDuringCountIn = false }
            if let whilePlaying { s.metronome.clickWhilePlaying = whilePlaying }
        }
    }

    /// Low Latency Mode (Settings › App › Recording), from the top bar's key.
    func toggleLowLatencyMode() {
        let app = AppSettings.shared
        app.lowLatencyMode.toggle()
        appSettingsChanged()
        flash(app.lowLatencyMode ? "LOW LATENCY MODE ON" : "LOW LATENCY MODE OFF")
    }

    func toggleMetronome() {
        learnTouched(.command(.metronome))
        metronomeOn.toggle()
        engine.setMetronome(metronomeOn)
        flash(metronomeOn ? "METRONOME ON" : "METRONOME OFF")
    }

    // MARK: Tempo (TAP) and key

    /// The whole-app key: root, scale and Scale Lock (LCD, piano roll, Play Surface).
    /// Map to Whites / Reject Out are Scale Lock's options: switching one on switches Scale
    /// Lock on too, so the box never shows an option ticked that is doing nothing.
    func setKey(root: Int? = nil, scaleID: String? = nil, scaleLock: Bool? = nil,
                mapToWhites: Bool? = nil, rejectOut: Bool? = nil) {
        edit("Key") { p in
            let old = p.key
            if let root { p.key.root = max(0, min(11, root)) }
            if let scaleID { p.key.scaleID = scaleID; p.key.minor = scaleID.contains("minor") }
            if let scaleLock { p.key.scaleLock = scaleLock }
            if let mapToWhites { p.key.mapToWhites = mapToWhites; if mapToWhites { p.key.scaleLock = true } }
            if let rejectOut { p.key.rejectOut = rejectOut; if rejectOut { p.key.scaleLock = true } }
            snapRegionsToKey(&p, from: old)        // Scale Lock snaps the piano roll's notes too
        }
        if let mapToWhites { showReadout(nil, "Map to Whites", mapToWhites ? "ON" : "OFF") }
        else if let rejectOut { showReadout(nil, "Reject Out", rejectOut ? "ON" : "OFF") }
        else if let scaleLock, root == nil, scaleID == nil { showReadout(nil, "Scale Lock", scaleLock ? "ON" : "OFF") }
        else { showReadout(nil, "Key", project.key.label) }
    }

    static let tempoRange: ClosedRange<Double> = 20...400

    /// `announce: false` keeps the control bar's display as it is (the Tap to Tempo pop-up shows
    /// the number itself and hangs from the display, so the display must not blank under it).
    func setTempo(_ tempo: Double, announce: Bool = true) {
        let t = (min(max(tempo, Self.tempoRange.lowerBound), Self.tempoRange.upperBound) * 10).rounded() / 10
        edit("Tempo") { $0.tempo = t }
        if announce { showReadout(nil, "Tempo", Self.tempoText(t)) }
    }

    /// "97.3 BPM", or "120 BPM" when there is no decimal (as the top bar shows it).
    static func tempoText(_ t: Double) -> String { FileAnalysis.tempoText(t) }

    /// The tempo slider while it moves: the engine follows at once (clicks, MIDI timing), one
    /// undo step when it lets go (`commit`). Audio regions re-place on commit.
    /// `announce: false` keeps the control bar's display as it is: the top bar's tempo slider
    /// lives in that display and shows the number itself, so it must not be hidden mid-drag.
    func setTempoLive(_ tempo: Double, commit: Bool, announce: Bool = true) {
        let t = (min(max(tempo, Self.tempoRange.lowerBound), Self.tempoRange.upperBound) * 10).rounded() / 10
        if announce { showReadout(nil, "Tempo", Self.tempoText(t)) }
        if commit { edit("Tempo") { $0.tempo = t }; return }
        liveEdit(wide: true) { $0.tempo = t }
        engine.post(.transportSettings(tempo: t, beatsPerBar: project.timeSignature.beatsPerBar, transport: project.transport))
    }

    @discardableResult
    func tapTempo(at time: TimeInterval = ProcessInfo.processInfo.systemUptime, announce: Bool = true) -> Double? {
        if let last = tapTimes.last, time - last > Self.tapResetGap { tapTimes.removeAll() }
        tapTimes.append(time)
        if tapTimes.count > 9 { tapTimes.removeFirst(tapTimes.count - 9) }
        guard tapTimes.count >= 2 else { if announce { flash("TAP AGAIN…") }; return nil }
        let intervals = zip(tapTimes.dropFirst(), tapTimes).map { $0 - $1 }
        let bpm = 60 / (intervals.reduce(0, +) / Double(intervals.count))
        setTempo(bpm, announce: announce)
        return project.tempo
    }

    /// A pause longer than this (seconds) starts a new tap count.
    static let tapResetGap: TimeInterval = 2

    /// How many taps the current count holds (0 once a pause has started a new count).
    func tapCount(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Int {
        guard let last = tapTimes.last, time - last <= Self.tapResetGap else { return 0 }
        return tapTimes.count
    }

    /// Forget the taps (the pop-up closing), so the next visit starts a fresh count.
    func resetTapTempo() { tapTimes.removeAll() }

    /// A typed tempo: "128", "97.3" or "97,3"; nil when it isn't a number. Clamped to 20…400.
    static func parseTempo(_ text: String) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "BPM", with: "", options: .caseInsensitive).trimmingCharacters(in: .whitespaces)
        guard let v = Double(cleaned), v.isFinite else { return nil }
        return min(max(v, tempoRange.lowerBound), tempoRange.upperBound)
    }

    func setKey(root: Int, minor: Bool) {
        // Root and Major / Minor only: Scale Lock and its options stay as they were.
        edit("Key") { p in
            let old = p.key
            p.key.root = max(0, min(11, root)); p.key.minor = minor; p.key.scaleID = nil
            snapRegionsToKey(&p, from: old)
        }
        showReadout(nil, "Key", project.key.label)
    }
}
