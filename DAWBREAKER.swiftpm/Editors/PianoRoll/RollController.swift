// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import Combine
import Foundation

// MARK: - The controller: one place every faceplate control goes through
//
// Holds the RollState, the undo history and the selection; turns edits into a new PlaybackPlan
// for the engine; drains what the engine recorded; writes the files DRAG MIDI and EXPORT hand
// over. The same object runs the standalone app and the plug-in.

final class RollController: ObservableObject {
    enum Panel { case clips, presets, settings }

    @Published private(set) var state: RollState
    @Published var selection: Set<UInt32> = []
    @Published private(set) var playheadTick: Double = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isRecording = false
    @Published private(set) var recordArmed = false
    @Published private(set) var countIn = 0
    @Published private(set) var hostSeen = false
    @Published private(set) var hostTempo: Double = 92
    @Published private(set) var litKeys: Set<Int> = []
    @Published var notice: String?
    @Published var presetName = "Init"
    @Published var panel: Panel?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published var stampTick: Int?          // where STAMP CHORD puts the chord (the last tap on the grid); nil = playhead

    let engine: RollEngine
    let isPlugin: Bool

    /// The plug-in's parameter tree follows faceplate changes through this.
    var onParameterChanged: ((PParam, Float) -> Void)?
    var onStateReplaced: (() -> Void)?

    private var undoStack: [RollState] = []
    private var redoStack: [RollState] = []
    private var timer: Timer?
    private var openRecorded: [Int: (tick: Int, velocity: Int, channel: Int)] = [:]
    private var recordUndoPushed = false
    private var planTimer: Timer?
    /// The host changed a parameter on the render thread (the engine already has it); the
    /// faceplate catches up on the next tick. Written on any thread, read on the main thread.
    let hostChanged: UnsafeMutablePointer<Bool>

    init(engine: RollEngine, isPlugin: Bool) {
        self.engine = engine
        self.isPlugin = isPlugin
        hostChanged = .allocate(capacity: 1)
        hostChanged.initialize(to: false)
        var s = RollState()
        if isPlugin { s.playAllClips = false; s.hostSync = true }
        state = s
        pushAllToEngine()
        // The 30 Hz tick lives on the main run loop (a host may make the controller off-main).
        if Thread.isMainThread { startTimer() } else { DispatchQueue.main.async { [weak self] in self?.startTimer() } }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    deinit {
        timer?.invalidate()
        planTimer?.invalidate()
        hostChanged.deallocate()
    }

    // MARK: State in and out

    var scale: MusicScale { MusicScale.named(state.scaleName) }
    var clip: Clip { state.clip }
    var barTicks: Int { state.ticksPerBar }
    var loopBars: Int { max(1, Int(((Double(state.loopEnd - state.loopStart)) / Double(barTicks)).rounded(.up))) }

    func stateData() -> Data? { Presets.encode(state) }

    func restore(_ data: Data) {
        guard let s = Presets.decode(data) else { return }
        replace(s)
    }

    /// Loads a whole state (preset, host project), keeping the undo history.
    func replace(_ s: RollState, undoable: Bool = true) {
        if undoable { pushUndo() }
        var next = s
        if next.clips.count != 3 {
            let names = ["Melody", "Chords", "Bass"]
            while next.clips.count < 3 { next.clips.append(Clip(name: names[next.clips.count], channel: next.clips.count)) }
            next.clips = Array(next.clips.prefix(3))
        }
        // A hand-edited or old preset never gets to crash the face.
        next.activeClip = max(0, min(2, next.activeClip))
        next.scaleRoot = max(0, min(11, next.scaleRoot))
        if !MusicScale.all.contains(where: { $0.name == next.scaleName }) { next.scaleName = "Natural Minor" }
        next.chordDegree = max(1, min(7, next.chordDegree))
        next.barsVisible = next.barsVisible.isFinite ? max(Self.zoomRange.lowerBound, min(Self.zoomRange.upperBound, next.barsVisible)) : 4
        next.lowNote = max(MusicScale.lowestNote, min(MusicScale.highestNote - 12, next.lowNote))
        next.scrollTick = max(0, next.scrollTick)
        next.timeSigNum = max(1, min(16, next.timeSigNum))
        next.timeSigDen = [1, 2, 4, 8, 16].contains(next.timeSigDen) ? next.timeSigDen : 4
        next.tempo = max(20, min(300, next.tempo))
        for i in next.clips.indices {
            next.clips[i].bars = max(1, min(64, next.clips[i].bars))
            next.clips[i].channel = max(0, min(15, next.clips[i].channel))
            for j in next.clips[i].notes.indices {
                next.clips[i].notes[j].pitch = max(0, min(127, next.clips[i].notes[j].pitch))
                next.clips[i].notes[j].velocity = max(1, min(127, next.clips[i].notes[j].velocity))
                next.clips[i].notes[j].length = max(1, next.clips[i].notes[j].length)
                next.clips[i].notes[j].start = max(0, next.clips[i].notes[j].start)
            }
        }
        next.loopStart = max(0, next.loopStart)
        next.loopEnd = max(next.loopStart + Ticks.quarter, next.loopEnd)
        state = next
        selection = []
        pushAllToEngine()
        for p in PParam.allCases { onParameterChanged?(p, param(p)) }
        onStateReplaced?()
    }

    /// Every change to the roll goes through here: undo entry, the change, then the engine's new plan.
    func edit(undoable: Bool = true, _ body: (inout RollState) -> Void) {
        if undoable { pushUndo() }
        body(&state)
        publishPlan()
    }

    /// A stroke (a lane drawn, a slider moved) is one undo step: call this before its first change.
    func beginStroke() { pushUndo() }

    private func pushUndo() {
        undoStack.append(state)
        if undoStack.count > 120 { undoStack.removeFirst() }
        redoStack.removeAll()
        canUndo = true
        canRedo = false
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(state)
        state = previous
        selection = selection.filter { id in state.clip.notes.contains { $0.id == id } }
        canUndo = !undoStack.isEmpty
        canRedo = true
        pushAllToEngine()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(state)
        state = next
        selection = selection.filter { id in state.clip.notes.contains { $0.id == id } }
        canUndo = true
        canRedo = !redoStack.isEmpty
        pushAllToEngine()
    }

    // MARK: Engine

    private func pushAllToEngine() {
        for p in PParam.allCases { engine.params.set(p, param(p)) }
        engine.setScale(mask: scale.mask(root: state.scaleRoot))
        engine.setBar(ticks: barTicks)
        engine.setCountIn(bars: state.countInBars)
        engine.setMetronome(state.metronome)
        publishChordMap()
        publishPlan()
    }

    /// Chord mode's table: C3 = the I chord of the key in the chips' type and voicing.
    func publishChordMap() {
        engine.chordHandoff.publish(ChordMap.build(scale: scale, root: state.scaleRoot, type: state.chordType, voicing: state.voicing))
    }

    /// CHORD MODE: one key plays one chord of the key (C3 = I on a MIDI keyboard; A = C3 on the typing keys).
    func setChordMode(_ on: Bool) {
        setParam(.chordMode, on ? 1 : 0)
        if on { typingOctave = 3; notice = "Chord mode: C3 = I, D3 = ii … (A S D F G H J on the typing keys)" }
        else { notice = "Chord mode off" }
    }
    func toggleChordMode() { setChordMode(!state.chordMode) }

    func publishPlan() {
        let clips = state.playAllClips ? Array(state.clips.indices) : [state.activeClip]
        engine.planHandoff.publish(PlaybackPlan.build(state: state, clips: clips))
    }

    /// The value of a host parameter, read from the state (the one source).
    func param(_ p: PParam) -> Float {
        switch p {
        case .hostSync: return state.hostSync ? 1 : 0
        case .scaleLock: return state.scaleLock ? 1 : 0
        case .chordMode: return state.chordMode ? 1 : 0
        case .scaleRoot: return Float(state.scaleRoot)
        case .scaleType: return Float(MusicScale.index(of: state.scaleName))
        case .humanize: return state.humanizeMs
        case .strum: return state.strumMs
        case .flam: return state.flamMs
        case .swing: return state.swing
        case .transpose: return Float(state.transpose)
        case .activeClip: return Float(state.activeClip)
        case .tempo: return Float(state.tempo)
        }
    }

    /// Sets a parameter from the faceplate (tells the host) or from the host (`fromHost`).
    func setParam(_ p: PParam, _ raw: Float, fromHost: Bool = false) {
        let value = p.clamp(raw)
        guard abs(param(p) - value) > 0.0001 else { return }
        engine.params.set(p, value)
        objectWillChange.send()
        switch p {
        case .hostSync: state.hostSync = value > 0.5
        case .scaleLock: state.scaleLock = value > 0.5
        case .chordMode: state.chordMode = value > 0.5
        case .scaleRoot:
            state.scaleRoot = Int(value.rounded())
            engine.setScale(mask: scale.mask(root: state.scaleRoot))
            publishChordMap()
        case .scaleType:
            let i = min(max(Int(value.rounded()), 0), MusicScale.all.count - 1)
            state.scaleName = MusicScale.all[i].name
            engine.setScale(mask: scale.mask(root: state.scaleRoot))
            publishChordMap()
        case .humanize: state.humanizeMs = value
        case .strum: state.strumMs = value
        case .flam: state.flamMs = value
        case .swing: state.swing = value
        case .transpose: state.transpose = Int(value.rounded())
        case .activeClip:
            state.activeClip = Int(value.rounded())
            selection = []
        case .tempo: state.tempo = Double(value)
        }
        if [.humanize, .strum, .flam, .swing, .transpose, .activeClip].contains(p) { publishPlanSoon() }
        if !fromHost { onParameterChanged?(p, value) }
    }

    /// Sliders fire many times a second; the plan is rebuilt a moment after the last change.
    private func publishPlanSoon() {
        planTimer?.invalidate()
        planTimer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: false) { [weak self] _ in self?.publishPlan() }
    }

    private func tick() {
        if hostChanged.pointee {
            hostChanged.pointee = false
            for p in PParam.allCases where abs(engine.params.get(p) - param(p)) > 0.0001 {
                setParam(p, engine.params.get(p), fromHost: true)
            }
        }
        let t = engine.displayTick
        if t != playheadTick { playheadTick = t }
        if engine.displayPlaying != isPlaying { isPlaying = engine.displayPlaying }
        if engine.displayRecording != isRecording {
            isRecording = engine.displayRecording
            if isRecording { recordArmed = false }
        }
        if engine.displayCountIn != countIn { countIn = engine.displayCountIn }
        if engine.displayHostSeen != hostSeen { hostSeen = engine.displayHostSeen }
        if abs(engine.displayTempo - hostTempo) > 0.01 { hostTempo = engine.displayTempo }
        drainRecorded()
    }

    private func drainRecorded() {
        var lit = litKeys
        var changed = false
        var added: [(pitch: Int, start: Int, length: Int, velocity: Int, channel: Int)] = []
        let loopLen = max(Ticks.quarter, state.loopEnd - state.loopStart)
        engine.record.drain { e in
            if e.tick == -2 { lit.removeAll(); changed = true; return }
            if e.velocity > 0 { lit.insert(Int(e.pitch)) } else { lit.remove(Int(e.pitch)) }
            changed = true
            guard e.live, e.tick >= 0 else { return }
            let key = Int(e.channel) * 128 + Int(e.pitch)
            if e.velocity > 0 {
                openRecorded[key] = (Int(e.tick), Int(e.velocity), Int(e.channel))
            } else if let on = openRecorded.removeValue(forKey: key) {
                var length = Int(e.tick) - on.tick
                if length <= 0 { length += loopLen }
                added.append((Int(e.pitch), on.tick, max(Ticks.quarter / 16, length), on.velocity, on.channel))
            }
        }
        if changed { litKeys = lit }
        if !added.isEmpty {
            if !recordUndoPushed { pushUndo(); recordUndoPushed = true }
            edit(undoable: false) { s in
                for a in added {
                    let start = max(0, min(a.start, s.clip.lengthTicks(barTicks: s.ticksPerBar) - 1))
                    _ = s.clip.add(pitch: a.pitch, start: start, length: a.length, velocity: a.velocity)
                }
            }
        }
        if !isRecording { recordUndoPushed = false; if !openRecorded.isEmpty && !engine.displayPlaying { openRecorded.removeAll() } }
    }

    // MARK: Transport

    func play() { engine.send(REvent(kind: .play)) }
    func stop() {
        engine.send(REvent(kind: .stop))
        recordArmed = false
    }
    func togglePlay() { isPlaying ? stop() : play() }

    // MARK: Musical typing (the hardware keyboard as a piano)

    /// Musical typing (the Magic Keyboard as piano keys). Off by default in DAWBREAKER so the
    /// DAW's single-letter shortcuts work; the TYPING key in the editor turns it on.
    @Published var typingEnabled = false
    @Published var typingOctave = 4                       // A = C4 (C3 in chord mode)
    @Published private(set) var typingVelocity = 100
    func shiftTypingOctave(_ by: Int) {
        typingOctave = max(0, min(8, typingOctave + by))
        notice = "Typing keys: C\(typingOctave) – E\(typingOctave + 1)"
    }
    func shiftTypingVelocity(_ by: Int) {
        typingVelocity = max(1, min(127, typingVelocity + by))
        notice = "Typing velocity \(typingVelocity)"
    }
    /// Whether the space bar should run CPTP's own transport right now.
    var spaceBarRunsTransport: Bool {
        if panel == .presets { return false }
        if isPlugin && state.hostSync && hostSeen { return false }
        return true
    }
    func toggleRecord() {
        if isRecording || recordArmed {
            engine.send(REvent(kind: .record, a: 0))
            recordArmed = false
        } else {
            recordArmed = true
            engine.send(REvent(kind: .record, a: 1))
        }
    }
    func locate(tick: Int) { engine.send(REvent(kind: .locate, value: Double(tick))) }

    func setTempo(_ tempo: Double) { setParam(.tempo, Float(tempo)) }
    func setTimeSignature(num: Int, den: Int) {
        edit { s in
            s.timeSigNum = max(1, min(16, num))
            s.timeSigDen = [1, 2, 4, 8, 16].contains(den) ? den : 4
        }
        engine.setBar(ticks: barTicks)
    }

    /// The keyboard column: a tapped key sounds (through the scale lock, like a real keyboard).
    func keyDown(_ pitch: Int, velocity: Int = 100) {
        engine.send(REvent(kind: .noteOn, a: Int32(pitch), b: Int32(velocity), c: Int32(clip.channel)))
    }
    func keyUp(_ pitch: Int) {
        engine.send(REvent(kind: .noteOff, a: Int32(pitch), c: Int32(clip.channel)))
    }

    // MARK: Clips, loop, view

    func setActiveClip(_ index: Int) { setParam(.activeClip, Float(index)) }

    func setLoop(start: Int, end: Int) {
        edit(undoable: false) { s in
            s.loopStart = max(0, start)
            s.loopEnd = max(s.loopStart + Ticks.quarter, end)
        }
    }

    func setBars(_ bars: Int) {
        edit { s in
            let b = max(1, min(64, bars))
            for i in s.clips.indices { s.clips[i].bars = b }
            s.loopStart = min(s.loopStart, (b - 1) * s.ticksPerBar)
            s.loopEnd = min(max(s.loopEnd, s.loopStart + Ticks.quarter), b * s.ticksPerBar)
        }
    }

    static let zoomRange: ClosedRange<Double> = 0.5...32

    /// − / + : the next step out or in from wherever a pinch left the zoom.
    func zoom(_ direction: Int) {
        let steps: [Double] = [0.5, 1, 2, 4, 8, 16, 32]
        let current = state.barsVisible
        let next: Double
        if direction > 0 { next = steps.first { $0 > current + 0.01 } ?? steps.last! }
        else { next = steps.last { $0 < current - 0.01 } ?? steps.first! }
        setZoom(bars: next, anchorX: 0.5)
    }

    /// Pinch: `bars` across the grid, keeping the tick at `anchorX` (0...1 across the grid) where it is.
    func setZoom(bars: Double, anchorX: Double) {
        let clamped = max(Self.zoomRange.lowerBound, min(Self.zoomRange.upperBound, bars))
        let anchorTick = state.scrollTick + anchorX * state.barsVisible * Double(barTicks)
        objectWillChange.send()
        state.barsVisible = clamped
        state.scrollTick = max(0, anchorTick - anchorX * clamped * Double(barTicks))
    }

    func setView(scrollTick: Double? = nil, lowNote: Int? = nil) {
        objectWillChange.send()
        if let scrollTick { state.scrollTick = max(0, scrollTick) }
        if let lowNote { state.lowNote = max(MusicScale.lowestNote, min(MusicScale.highestNote - 12, lowNote)) }
    }

    func set(_ body: (inout RollState) -> Void) {
        objectWillChange.send()
        body(&state)
    }

    // MARK: Notes

    /// Holding ⌥ (Option) or ⇧ (Shift) on a hardware keyboard bypasses the snap while dragging or resizing;
    /// ⇧ + tap adds a note to the selection.
    @Published var altHeld = false
    @Published var shiftHeld = false
    private var freeDrag: Bool { altHeld || shiftHeld }

    /// A tick snapped by the current Snap value and zoom (free while ⌥ is held).
    func snapTick(_ tick: Int) -> Int { snapper()(tick) }
    /// The start of the grid division a tick is in (free while ⌥ is held).
    func snapFloor(_ tick: Int) -> Int { floorer()(tick) }
    /// The snap as a plain function of the current settings, safe to use inside `edit`.
    private func snapper() -> (Int) -> Int {
        if freeDrag { return { $0 } }
        let snap = state.snap, bars = state.barsVisible, bar = barTicks
        return { snap.snapped($0, barsVisible: bars, barTicks: bar) }
    }
    private func floorer() -> (Int) -> Int {
        if freeDrag { return { $0 } }
        let snap = state.snap, bars = state.barsVisible, bar = barTicks
        return { snap.floor($0, barsVisible: bars, barTicks: bar) }
    }
    /// Ticks between the grid lines the roll draws for the current Snap value (0 = free).
    var gridTicks: Int {
        let t = state.snap.ticks(barsVisible: state.barsVisible, barTicks: barTicks)
        return t > 0 ? t : SnapValue.lineTicks(barsVisible: state.barsVisible, barTicks: barTicks)
    }

    /// ⌃Q: the selection (or everything) moves to the nearest division of the current snap.
    func quantize() {
        let step = state.snap.ticks(barsVisible: state.barsVisible, barTicks: barTicks)
        guard step > 0 else { notice = "Snap is None: nothing to quantize to"; return }
        edit { s in
            for i in targetIndices(s) {
                let n = s.clip.notes[i]
                s.clip.notes[i].start = max(0, Int((Double(n.start) / Double(step)).rounded()) * step)
            }
        }
        notice = "Quantized to \(state.snap.title)"
    }

    /// The whole clip or the selection, as indices into the clip's notes.
    private func targetIndices(_ s: RollState) -> [Int] {
        let notes = s.clip.notes
        let chosen = notes.indices.filter { selection.contains(notes[$0].id) }
        return chosen.isEmpty ? Array(notes.indices) : chosen
    }

    @discardableResult
    func addNote(pitch: Int, tick: Int, length: Int? = nil, velocity: Int = 100, snap: Bool = true) -> UInt32? {
        let floor = floorer()
        var id: UInt32?
        edit { s in
            var p = pitch
            if s.scaleLock { p = MusicScale.named(s.scaleName).snap(p, root: s.scaleRoot) }
            p = max(0, min(127, p))
            let start = max(0, snap ? floor(tick) : tick)
            let len = max(Ticks.quarter / 16, length ?? s.noteLength.noteLength)
            let note = s.clip.add(pitch: p, start: start, length: len, velocity: velocity)
            id = note.id
        }
        if let id { selection = [id] }
        return id
    }

    func deleteNotes(_ ids: Set<UInt32>) {
        guard !ids.isEmpty else { return }
        edit { s in s.clip.notes.removeAll { ids.contains($0.id) } }
        selection.subtract(ids)
    }

    func deleteSelection() { deleteNotes(selection) }

    func selectAll() { selection = Set(clip.notes.map(\.id)) }

    // MARK: Selection shortcuts (FL Studio's)

    func toggleSelect(_ id: UInt32) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    func invertSelection() { selection = Set(clip.notes.map(\.id)).subtracting(selection) }

    /// ⇧M: about half the notes, at random (of the selection when there is one).
    func selectRandom() {
        let pool = selection.isEmpty ? clip.notes.map(\.id) : Array(selection)
        selection = Set(pool.filter { _ in Bool.random() })
        if selection.isEmpty, let one = pool.randomElement() { selection = [one] }
    }

    private var clipboard: [Note] = []

    /// The selected notes (or all), with their starts counted from the earliest one.
    private func selectedOrAll() -> [Note] {
        let notes = clip.notes
        let chosen = selection.isEmpty ? notes : notes.filter { selection.contains($0.id) }
        return chosen.sorted { $0.start < $1.start }
    }

    func copySelection() {
        let chosen = selectedOrAll()
        guard let first = chosen.map(\.start).min() else { return }
        clipboard = chosen.map { var n = $0; n.start -= first; return n }
        notice = "Copied \(clipboard.count) notes"
    }

    func cutSelection() {
        copySelection()
        deleteNotes(selection.isEmpty ? Set(clip.notes.map(\.id)) : selection)
    }

    /// ⌘V: at the last tapped spot (or the playhead), snapped to the grid.
    func paste() {
        guard !clipboard.isEmpty else { notice = "Nothing copied yet"; return }
        let at = snapFloor(max(0, stampTick ?? Int(playheadTick)))
        insert(clipboard, at: at)
    }

    /// ⌘D: a copy of the selection right after itself.
    func duplicateSelection() {
        let chosen = selectedOrAll()
        guard let first = chosen.map(\.start).min(), let last = chosen.map(\.end).max() else { return }
        let span = snapTick(last - first) > 0 ? snapTick(last - first) : last - first
        insert(chosen.map { var n = $0; n.start -= first; return n }, at: first + span)
    }

    private func insert(_ notes: [Note], at tick: Int) {
        var ids: Set<UInt32> = []
        edit { s in
            let total = s.clip.lengthTicks(barTicks: s.ticksPerBar)
            for n in notes {
                let start = tick + n.start
                guard start < total else { continue }
                ids.insert(s.clip.add(pitch: n.pitch, start: start, length: min(n.length, total - start), velocity: n.velocity, muted: n.muted, mpe: n.mpe).id)
            }
        }
        if !ids.isEmpty { selection = ids }
    }

    /// ⇧← / ⇧→: the selection by one snap step (a 16th when the snap is free).
    func nudge(steps: Int) {
        var step = state.snap.ticks(barsVisible: state.barsVisible, barTicks: barTicks)
        if step <= 0 { step = Ticks.quarter / 4 }
        edit { s in
            let total = s.clip.lengthTicks(barTicks: s.ticksPerBar)
            for i in targetIndices(s) {
                s.clip.notes[i].start = max(0, min(total - Ticks.quarter / 16, s.clip.notes[i].start + steps * step))
            }
        }
    }

    // MARK: ⌥ tools, on the selection (or everything)

    /// ⌥A: the selected notes become an arpeggio over their span, cycling their pitches upward
    /// at the Length value.
    func arpeggiateSelection() {
        let chosen = selectedOrAll()
        guard chosen.count >= 2, let first = chosen.map(\.start).min(), let last = chosen.map(\.end).max() else { notice = "Select a chord to arpeggiate"; return }
        let pitches = Array(Set(chosen.map(\.pitch))).sorted()
        let rate = max(Ticks.quarter / 16, state.noteLength.noteLength)
        let ids = Set(chosen.map(\.id))
        var made: Set<UInt32> = []
        edit { s in
            s.clip.notes.removeAll { ids.contains($0.id) }
            var t = first, i = 0
            while t < last {
                let n = s.clip.add(pitch: pitches[i % pitches.count], start: t, length: min(rate, last - t), velocity: chosen[i % chosen.count].velocity)
                made.insert(n.id)
                t += rate; i += 1
            }
        }
        selection = made
    }

    /// ⌥R: velocity ±20 and, one note in four, a scale step up or down.
    func randomizeSelection() {
        edit { s in
            let scale = MusicScale.named(s.scaleName)
            for i in targetIndices(s) {
                s.clip.notes[i].velocity = max(1, min(127, s.clip.notes[i].velocity + Int.random(in: -20...20)))
                if Int.random(in: 0..<4) == 0 {
                    let p = s.clip.notes[i].pitch
                    let moved = s.scaleLock ? scale.step(p, by: Bool.random() ? 1 : -1, root: s.scaleRoot) : p + (Bool.random() ? 1 : -1)
                    s.clip.notes[i].pitch = max(0, min(127, moved))
                }
            }
        }
    }

    /// ⌥S: bakes the STRUM setting into the notes: stacked notes start a little later, bottom to top.
    func strumSelection() {
        let tempo = state.hostSync && hostSeen ? hostTempo : state.tempo
        let ticksPerMs = tempo / 60 / 1000 * Double(Ticks.ppq)
        let offset = max(1, Int((Double(max(state.strumMs, 5)) * ticksPerMs).rounded()))
        edit { s in
            let idx = targetIndices(s).sorted { s.clip.notes[$0].start != s.clip.notes[$1].start ? s.clip.notes[$0].start < s.clip.notes[$1].start : s.clip.notes[$0].pitch < s.clip.notes[$1].pitch }
            var i = 0
            while i < idx.count {
                var j = i + 1
                while j < idx.count, abs(s.clip.notes[idx[j]].start - s.clip.notes[idx[i]].start) <= 2 { j += 1 }
                for (k, n) in idx[i..<j].enumerated() where k > 0 {
                    s.clip.notes[n].start += k * offset
                    s.clip.notes[n].length = max(Ticks.quarter / 16, s.clip.notes[n].length - k * offset)
                }
                i = j
            }
        }
    }

    /// ⌥U: every selected note is chopped into pieces of the Length value (hi-hat rolls).
    func chopSelection() {
        let piece = max(Ticks.quarter / 16, state.noteLength.noteLength)
        var made: Set<UInt32> = []
        edit { s in
            let targets = targetIndices(s).map { s.clip.notes[$0] }
            let ids = Set(targets.map(\.id))
            s.clip.notes.removeAll { ids.contains($0.id) }
            for n in targets {
                var t = n.start
                while t < n.end {
                    made.insert(s.clip.add(pitch: n.pitch, start: t, length: min(piece, n.end - t), velocity: n.velocity, muted: n.muted, mpe: n.mpe).id)
                    t += piece
                }
            }
        }
        selection = made
    }

    /// ⌥X / ⌥⇧X: velocities multiplied.
    func scaleVelocity(_ factor: Double) {
        edit { s in
            for i in targetIndices(s) {
                s.clip.notes[i].velocity = max(1, min(127, Int((Double(s.clip.notes[i].velocity) * factor).rounded())))
            }
        }
    }

    /// ⌥Y: the selection flipped upside down around its middle (by scale steps when Scale Lock is on).
    func flipSelection() {
        edit { s in
            let idx = targetIndices(s)
            guard let lo = idx.map({ s.clip.notes[$0].pitch }).min(), let hi = idx.map({ s.clip.notes[$0].pitch }).max() else { return }
            let scale = MusicScale.named(s.scaleName)
            for i in idx {
                let p = s.clip.notes[i].pitch
                var flipped = lo + hi - p
                if s.scaleLock { flipped = scale.snap(flipped, root: s.scaleRoot) }
                s.clip.notes[i].pitch = max(0, min(127, flipped))
            }
        }
    }

    /// Moves notes by whole rows and ticks (a drag). `commit` false = preview without an undo entry.
    func moveNotes(_ ids: Set<UInt32>, deltaPitch: Int, deltaTick: Int, from original: [Note], commit: Bool) {
        let snap = snapper()
        edit(undoable: commit) { s in
            let total = s.clip.lengthTicks(barTicks: s.ticksPerBar)
            let scale = MusicScale.named(s.scaleName)
            for o in original where ids.contains(o.id) {
                guard let i = s.clip.notes.firstIndex(where: { $0.id == o.id }) else { continue }
                var p = o.pitch + deltaPitch
                if s.scaleLock && deltaPitch != 0 { p = scale.snap(p, root: s.scaleRoot) }
                s.clip.notes[i].pitch = max(0, min(127, p))
                let start = deltaTick == 0 ? o.start : snap(o.start + deltaTick)
                s.clip.notes[i].start = max(0, min(total - Ticks.quarter / 16, start))
            }
        }
    }

    func resizeNotes(_ ids: Set<UInt32>, deltaTick: Int, from original: [Note], commit: Bool) {
        let snap = snapper()
        edit(undoable: commit) { s in
            for o in original where ids.contains(o.id) {
                guard let i = s.clip.notes.firstIndex(where: { $0.id == o.id }) else { continue }
                let end = snap(o.end + deltaTick)
                s.clip.notes[i].length = max(Ticks.quarter / 16, end - o.start)
            }
        }
    }

    /// TIME HANDLES: stretches the selected block so its end lands `deltaTick` later.
    func stretchSelection(deltaTick: Int, from original: [Note], commit: Bool) {
        let chosen = original.filter { selection.contains($0.id) }
        guard let first = chosen.map(\.start).min(), let last = chosen.map(\.end).max(), last > first else { return }
        let ratio = Double(max(Ticks.quarter / 8, last + deltaTick - first)) / Double(last - first)
        scaleTime(ratio: ratio, anchor: first, ids: selection, from: original, commit: commit)
    }

    /// STRETCH menu: scales the selection (or everything) in time from the loop start.
    func stretch(percent: Int) {
        let notes = clip.notes
        let ids = selection.isEmpty ? Set(notes.map(\.id)) : selection
        let anchor = notes.filter { ids.contains($0.id) }.map(\.start).min() ?? 0
        scaleTime(ratio: Double(percent) / 100, anchor: anchor, ids: ids, from: notes, commit: true)
    }

    private func scaleTime(ratio: Double, anchor: Int, ids: Set<UInt32>, from original: [Note], commit: Bool) {
        edit(undoable: commit) { s in
            let total = s.clip.lengthTicks(barTicks: s.ticksPerBar)
            for o in original where ids.contains(o.id) {
                guard let i = s.clip.notes.firstIndex(where: { $0.id == o.id }) else { continue }
                let start = anchor + Int((Double(o.start - anchor) * ratio).rounded())
                let length = max(Ticks.quarter / 16, Int((Double(o.length) * ratio).rounded()))
                s.clip.notes[i].start = max(0, min(total - Ticks.quarter / 16, start))
                s.clip.notes[i].length = length
            }
        }
    }

    func setVelocity(_ ids: Set<UInt32>, value: Int, commit: Bool) {
        edit(undoable: commit) { s in
            for i in s.clip.notes.indices where ids.contains(s.clip.notes[i].id) { s.clip.notes[i].velocity = max(1, min(127, value)) }
        }
    }

    func setMPE(_ ids: Set<UInt32>, value: Int, commit: Bool) {
        edit(undoable: commit) { s in
            for i in s.clip.notes.indices where ids.contains(s.clip.notes[i].id) { s.clip.notes[i].mpe = max(0, min(127, value)) }
        }
    }

    func toggleMute(_ ids: Set<UInt32>) {
        edit { s in for i in s.clip.notes.indices where ids.contains(s.clip.notes[i].id) { s.clip.notes[i].muted.toggle() } }
    }

    /// Cuts a note in two at a tick.
    func slice(_ id: UInt32, at tick: Int) {
        let snap = snapper()
        edit { s in
            guard let i = s.clip.notes.firstIndex(where: { $0.id == id }) else { return }
            let n = s.clip.notes[i]
            let cut = snap(tick)
            guard cut > n.start + Ticks.quarter / 32, cut < n.end - Ticks.quarter / 32 else { return }
            s.clip.notes[i].length = cut - n.start
            _ = s.clip.add(pitch: n.pitch, start: cut, length: n.end - cut, velocity: n.velocity, muted: n.muted, mpe: n.mpe)
        }
    }

    /// Joins a note to the next one on its row (or every pair in the selection).
    func join(_ ids: Set<UInt32>) {
        edit { s in
            let targets = ids.isEmpty ? Set(s.clip.notes.map(\.id)) : ids
            var notes = s.clip.notes.sorted { $0.pitch != $1.pitch ? $0.pitch < $1.pitch : $0.start < $1.start }
            var i = 0
            while i + 1 < notes.count {
                let a = notes[i], b = notes[i + 1]
                if a.pitch == b.pitch, targets.contains(a.id), (ids.isEmpty ? b.start - a.end <= Ticks.quarter / 8 : targets.contains(b.id)) {
                    notes[i].length = max(a.length, b.end - a.start)
                    notes.remove(at: i + 1)
                } else { i += 1 }
            }
            s.clip.notes = notes
        }
    }

    /// TRANSPOSE −/+: a semitone (a scale step when Scale Lock is on). OCTAVE −/+: 12 semitones.
    func transpose(_ semitones: Int, scaleSteps: Bool) {
        edit { s in
            let scale = MusicScale.named(s.scaleName)
            for i in targetIndices(s) {
                let p = s.clip.notes[i].pitch
                let moved = scaleSteps && s.scaleLock ? scale.step(p, by: semitones, root: s.scaleRoot) : p + semitones
                s.clip.notes[i].pitch = max(0, min(127, moved))
            }
        }
    }

    func fitToScale() {
        edit { s in
            let scale = MusicScale.named(s.scaleName)
            for i in targetIndices(s) { s.clip.notes[i].pitch = scale.snap(s.clip.notes[i].pitch, root: s.scaleRoot) }
        }
    }

    // MARK: Lanes

    /// A point on a continuous lane; replaces anything within a 32nd of it.
    func laneDraw(_ kind: LaneKind, tick: Int, value: Float, commit: Bool) {
        guard !kind.perNote else { return }
        edit(undoable: commit) { s in
            var points = s.clip.lanes[kind]
            let window = Ticks.quarter / 8
            points.removeAll { abs($0.tick - tick) < window }
            points.append(LanePoint(tick: max(0, tick), value: min(max(value, 0), 1)))
            points.sort { $0.tick < $1.tick }
            s.clip.lanes[kind] = points
        }
    }

    /// A straight ramp between two points, replacing what was in between (sent as 16ths).
    func laneRamp(_ kind: LaneKind, fromTick: Int, fromValue: Float, toTick: Int, toValue: Float, commit: Bool, from original: Lanes) {
        guard !kind.perNote else { return }
        let a = min(fromTick, toTick), b = max(fromTick, toTick)
        let va = fromTick <= toTick ? fromValue : toValue, vb = fromTick <= toTick ? toValue : fromValue
        edit(undoable: commit) { s in
            var points = original[kind].filter { $0.tick < a || $0.tick > b }
            let step = Ticks.quarter / 4
            var t = a
            while t <= b {
                let f = b == a ? 1 : Float(t - a) / Float(b - a)
                points.append(LanePoint(tick: t, value: va + (vb - va) * f))
                t += step
            }
            if (b - a) % step != 0 { points.append(LanePoint(tick: b, value: vb)) }
            points.sort { $0.tick < $1.tick }
            s.clip.lanes[kind] = points
        }
    }

    /// Velocity / MPE lanes: the notes starting near a tick take the value (draw) or a ramp.
    func laneNotes(near tick: Int) -> Set<UInt32> {
        let window = max(Ticks.quarter / 8, Int(Double(barTicks) * state.barsVisible / 1040 * 6))
        return Set(clip.notes.filter { abs($0.start - tick) <= window }.map(\.id))
    }

    func rampPerNote(_ kind: LaneKind, fromTick: Int, fromValue: Int, toTick: Int, toValue: Int, commit: Bool) {
        let a = min(fromTick, toTick), b = max(fromTick, toTick)
        let va = fromTick <= toTick ? fromValue : toValue, vb = fromTick <= toTick ? toValue : fromValue
        edit(undoable: commit) { s in
            for i in s.clip.notes.indices where s.clip.notes[i].start >= a && s.clip.notes[i].start <= b {
                let f = b == a ? 1 : Double(s.clip.notes[i].start - a) / Double(b - a)
                let v = Int((Double(va) + Double(vb - va) * f).rounded())
                if kind == .velocity { s.clip.notes[i].velocity = max(1, min(127, v)) } else { s.clip.notes[i].mpe = max(0, min(127, v)) }
            }
        }
    }

    func clearLane(_ kind: LaneKind) {
        guard !kind.perNote else { return }
        edit { s in s.clip.lanes[kind] = [] }
    }

    // MARK: Chords and generators

    func setChord(type: ChordType? = nil, degree: Int? = nil, voicing: Voicing? = nil) {
        set { s in
            if let type { s.chordType = type }
            if let degree { s.chordDegree = max(1, min(7, degree)) }
            if let voicing { s.voicing = voicing }
        }
        publishChordMap()
    }

    /// Puts the chord at the last tapped spot (or the playhead), in the octave of the tapped row.
    // MARK: Chord stamps (FL style, Tyrone Oct 28)
    //
    // STAMP CHORD arms a stamp: hovering (pointer) or touching the roll shows it as a ghost under
    // the finger, a tap puts it there. Long-press the button for the menu of chords by type.

    @Published private(set) var stamp: StampShape? = nil
    @Published var stampPreview: (root: Int, tick: Int)? = nil
    var stampArmed: Bool { stamp != nil }

    /// The chips' chord (Triad / 7th / 9th / Sus on the Degree, in the Voicing).
    func armKeyStamp() {
        stamp = StampMenu.keyShape(type: state.chordType, voicing: state.voicing)
        notice = "Stamp: \(stamp!.name) — tap the roll to place it, Esc to stop"
    }
    func arm(_ shape: StampShape) {
        stamp = shape
        notice = "Stamp: \(shape.name) — tap the roll to place it, Esc to stop"
    }
    func toggleKeyStamp() { if stampArmed { disarmStamp() } else { armKeyStamp() } }
    func disarmStamp() { stamp = nil; stampPreview = nil }

    /// The pitches the armed stamp would put at a row.
    func stampPitches(root: Int) -> [Int] {
        guard let stamp else { return [] }
        return StampMenu.pitches(stamp, root: root, scale: scale, scaleRoot: state.scaleRoot, type: state.chordType, voicing: state.voicing, lock: state.scaleLock)
    }

    /// Puts the armed stamp down with its root on `root` at `tick` (snapped). The stamp stays armed.
    func placeStamp(root: Int, tick: Int) {
        let pitches = stampPitches(root: root)
        guard !pitches.isEmpty else { return }
        let floor = floorer()
        var ids: Set<UInt32> = []
        edit { s in
            let start = floor(max(0, tick))
            let length = max(s.noteLength.noteLength, Ticks.quarter)
            for p in pitches { ids.insert(s.clip.add(pitch: p, start: start, length: length, velocity: 92).id) }
        }
        selection = ids
        stampPreview = nil
        audition(pitches)
    }

    /// STAMP CHORD when nothing is armed yet, from the keyboard: the chips' chord at the playhead.
    func stampChord() {
        if stampArmed { disarmStamp(); return }
        armKeyStamp()
    }

    /// A short sound of a chord (the preview synth, or the host's instrument).
    private var auditionTimer: Timer?
    func audition(_ pitches: [Int]) {
        for p in pitches { keyDown(p, velocity: 84) }
        auditionTimer?.invalidate()
        auditionTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            for p in pitches { self?.keyUp(p) }
        }
    }

    private func generatorContext() -> Generators.Context {
        Generators.Context(scale: scale, root: state.scaleRoot, seed: state.seed, bars: loopBars, barTicks: barTicks,
                           clipIndex: state.activeClip, chordType: state.chordType, chordDegree: state.chordDegree,
                           voicing: state.voicing, chordsClip: state.activeClip == 1 ? nil : state.clips[1],
                           style: state.genStyle(forClip: state.activeClip))
    }

    /// The style for the clip being edited (the Seed label's menu).
    var genStyle: GenStyle { state.genStyle(forClip: state.activeClip) }
    func setGenStyle(_ style: GenStyle) {
        set { s in s.setGenStyle(style, forClip: s.activeClip) }
        generate()
    }

    func generate() {
        let notes = Generators.generate(kind: state.genKind, context: generatorContext(), existing: clip.notes)
        replaceNotes(notes, offset: state.loopStart)
    }

    func mutate() {
        let notes = Generators.mutate(context: generatorContext(), existing: clip.notes)
        replaceNotes(notes, offset: 0)
        set { s in s.seed = (s.seed + 1) % 1000 }
    }

    func rollDice() {
        set { s in s.seed = Int.random(in: 0...999) }
        generate()
    }

    func setSeed(_ seed: Int) { set { s in s.seed = max(0, min(999, seed)) } }

    private func replaceNotes(_ notes: [Note], offset: Int) {
        edit { s in
            let total = s.clip.lengthTicks(barTicks: s.ticksPerBar)
            s.clip.notes.removeAll()
            for n in notes {
                let start = n.start + offset
                guard start < total else { continue }
                _ = s.clip.add(pitch: n.pitch, start: start, length: min(n.length, total - start), velocity: n.velocity, muted: n.muted, mpe: n.mpe)
            }
        }
        selection = []
    }

    // MARK: Files

    /// The clips that go into a .mid: every clip with notes when more than one has some, else the active one.
    private func exportClips() -> [Int] {
        let withNotes = state.clips.indices.filter { !state.clips[$0].notes.isEmpty }
        return withNotes.count > 1 ? withNotes : [state.activeClip]
    }

    func midiData() -> Data {
        let tempo = state.hostSync && hostSeen ? hostTempo : state.tempo
        var tracks: [MIDITrack] = []
        for i in exportClips() {
            let plan = PlaybackPlan.build(state: state, clipIndex: i)
            tracks.append(MIDITrack(name: state.clips[i].name, events: plan.events(tempo: tempo)))
        }
        return MIDIFile.data(tracks: tracks, tempo: tempo, timeSigNum: state.timeSigNum, timeSigDen: state.timeSigDen)
    }

    var exportName: String {
        let clips = exportClips()
        let part = clips.count == 1 ? state.clips[clips[0]].name : "Clips"
        return RollFolders.safe("CPTP \(MusicScale.noteNames[state.scaleRoot]) \(state.scaleName) \(part) \(loopBars) bars")
    }

    /// The file DRAG MIDI hands to the DAW (a fresh temporary file every drag).
    func dragFile() -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("drag", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(exportName).appendingPathExtension("mid")
        do {
            try midiData().write(to: url, options: .atomic)
            return url
        } catch {
            notice = "Couldn't write the MIDI file: \(error.localizedDescription)"
            return nil
        }
    }

    /// EXPORT: a .mid in Files › CPTP › Exports.
    @discardableResult
    func exportMIDI() -> URL? {
        let url = RollFolders.exports.appendingPathComponent(exportName).appendingPathExtension("mid")
        do {
            try midiData().write(to: url, options: .atomic)
            notice = "Saved \(url.lastPathComponent) to Files › CPTP › Exports"
            return url
        } catch {
            notice = "Export failed: \(error.localizedDescription)"
            return nil
        }
    }

    /// Opens a Standard MIDI File into the active clip.
    func importMIDI(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let imported = MIDIFile.read(data), !imported.notes.isEmpty else {
            notice = "Nothing to import from \(url.lastPathComponent)"
            return
        }
        edit { s in
            let bars = max(s.clip.bars, Int((Double(imported.ticks) / Double(s.ticksPerBar)).rounded(.up)))
            for i in s.clips.indices { s.clips[i].bars = min(64, bars) }
            s.clip.notes.removeAll()
            for n in imported.notes {
                _ = s.clip.add(pitch: n.pitch, start: n.start, length: n.length, velocity: n.velocity, mpe: n.mpe)
            }
            s.clip.lanes = imported.lanes
            if let t = imported.tempo { s.tempo = t }
            s.loopEnd = min(s.clip.lengthTicks(barTicks: s.ticksPerBar), max(s.loopEnd, SnapValue.beat.snapped(imported.ticks, barsVisible: 4, barTicks: s.ticksPerBar)))
        }
        selection = []
        notice = "Imported \(imported.notes.count) notes from \(url.lastPathComponent)"
    }

    // MARK: Presets

    func presets() -> [PresetFile] { Presets.list() }

    func load(_ preset: PresetFile) {
        guard let s = Presets.load(preset) else { notice = "Couldn't read \(preset.name)"; return }
        replace(s)
        presetName = preset.name
    }

    func savePreset(name: String) {
        do {
            let file = try Presets.save(state, name: name)
            presetName = file.name
            notice = "Saved preset \(file.name)"
        } catch {
            notice = "Couldn't save the preset: \(error.localizedDescription)"
        }
    }

    func delete(_ preset: PresetFile) { Presets.delete(preset) }

    func clearClip() {
        edit { s in s.clip.notes.removeAll(); s.clip.lanes = Lanes() }
        selection = []
    }

    // MARK: Settings

    func setCountIn(bars: Int) { set { s in s.countInBars = max(0, min(4, bars)) }; engine.setCountIn(bars: state.countInBars) }
    func setMetronome(_ on: Bool) { set { s in s.metronome = on }; engine.setMetronome(on) }
    func setPlayAllClips(_ on: Bool) { set { s in s.playAllClips = on }; publishPlan() }
    func setMPEMode(_ on: Bool) { set { s in s.mpeMode = on }; publishPlan() }
    func setClipChannel(_ clipIndex: Int, channel: Int) {
        edit { s in
            guard s.clips.indices.contains(clipIndex) else { return }
            s.clips[clipIndex].channel = max(0, min(15, channel))
            for i in s.clips[clipIndex].notes.indices { s.clips[clipIndex].notes[i].channel = s.clips[clipIndex].channel }
        }
    }
    func setLaneController(_ cc: Int) { edit(undoable: false) { s in s.laneController = max(0, min(127, cc)) } }
}
