// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Internal MIDI FX (green slots)
//
// Every one is a stock MIDI FX with its approved face (UI/PluginWebFace.swift); none is a
// 500-series module. ARPEGGIATOR, CHORD (chord trigger), CONTROL (LFO → CC modulator), REPEAT (note
// repeater), GROOVE (randomizer), KEYMAP (transposer / scale), VELOCITY (velocity processor),
// REMAP (modifier: one controller turned into another, offset and scaled).
// SCRIPT (scripter) is honestly NOT BUILT: there is no JavaScript engine in the realtime path.
// Each processor turns this block's events into new ones, sample-accurately, on the audio
// thread, with fixed-size state only.

protocol MidiProcessor: AnyObject {
    var typeID: String { get }
    func prepare(sampleRate: Double, maximumFrames: Int)
    func reset()
    func setParameter(_ id: ParameterID, value: Double)
    /// Audio thread. Returns the number of events written to `output`.
    func process(frames: Int, host: HostTiming, input: UnsafePointer<AUv3Unit.MIDIEventBytes>, inputCount: Int,
                 output: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, capacity: Int) -> Int
}

struct MidiProcessorDescriptor {
    let typeID: String
    let displayName: String
    let subtitle: String
    let category: MidiEffectCategory
    let searchTags: [String]
    let parameters: [ParameterSpec]
    let make: () -> MidiProcessor
    func spec(_ id: ParameterID) -> ParameterSpec? { parameters.first { $0.id == id } }
    var defaults: ParameterValues { var v = ParameterValues(); for p in parameters { v[p.id] = p.defaultValue }; return v }
}

enum MidiEffectCatalog {
    static let all: [MidiProcessorDescriptor] = [
        ArpModule.descriptor, ChordModule.descriptor, ControlModule.descriptor, RepeatModule.descriptor,
        GrooveModule.descriptor, KeymapModule.descriptor, VelocityModule.descriptor, RemapModule.descriptor
    ]
    static let byType: [String: MidiProcessorDescriptor] = { var m = [String: MidiProcessorDescriptor](); for d in all { m[d.typeID] = d }; return m }()
    /// MIDI FX ids from older builds and the ones that replace them: the 500-series ARP opens
    /// as the ARPEGGIATOR (the same engine and parameter ids). Songs are rewritten on open
    /// (ProjectStore.migrate); patches and favourites saved with the old id still load.
    static let renamed: [String: String] = ["danger.arp": ArpModule.descriptor.typeID]
    static func descriptor(for typeID: String) -> MidiProcessorDescriptor? { byType[typeID] ?? renamed[typeID].flatMap { byType[$0] } }
}

/// Shared plumbing: parameter arrays by descriptor index, an event writer, held-note tracking,
/// and the live activity its face shows (Engine/MidiActivity.swift).
class MidiModuleBase: MidiProcessor {
    let moduleDescriptor: MidiProcessorDescriptor
    var typeID: String { moduleDescriptor.typeID }
    /// What went in and came out, for the face's live screen.
    let activity = MidiActivity()
    private(set) var sampleRate = 48000.0
    private var values: [Float]
    init(descriptor: MidiProcessorDescriptor) { self.moduleDescriptor = descriptor; values = descriptor.parameters.map { Float($0.defaultValue) } }
    @inline(__always) final func p(_ i: Int) -> Float { values[i] }
    @inline(__always) final func step(_ i: Int) -> Int { Int(values[i].rounded()) }
    @inline(__always) final func on(_ i: Int) -> Bool { values[i] >= 0.5 }
    func prepare(sampleRate: Double, maximumFrames: Int) { self.sampleRate = sampleRate; activity.prepare(sampleRate: sampleRate); setup() }
    func setup() {}
    func reset() {}
    final func setParameter(_ id: ParameterID, value: Double) {
        for i in moduleDescriptor.parameters.indices where moduleDescriptor.parameters[i].id == id { values[i] = Float(value); changed(i); return }
    }
    func changed(_ index: Int) {}
    /// Audio thread: the module's own work, then a note of what went in and out for the face.
    final func process(frames: Int, host: HostTiming, input: UnsafePointer<AUv3Unit.MIDIEventBytes>, inputCount: Int,
                       output: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, capacity: Int) -> Int {
        let n = render(frames: frames, host: host, input: input, inputCount: inputCount, output: output, capacity: capacity)
        activity.record(frames: frames, input: input, inputCount: inputCount, output: UnsafePointer(output), outputCount: n)
        return n
    }
    func render(frames: Int, host: HostTiming, input: UnsafePointer<AUv3Unit.MIDIEventBytes>, inputCount: Int,
                output: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, capacity: Int) -> Int { 0 }

    @inline(__always) final func emit(_ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, capacity: Int,
                                      frame: Int, _ b0: UInt8, _ b1: UInt8, _ b2: UInt8) {
        guard n < capacity else { return }
        var e = AUv3Unit.MIDIEventBytes()
        e.sampleOffset = Int32(frame); e.length = 3; e.b0 = b0; e.b1 = b1; e.b2 = b2
        out[n] = e; n += 1
    }
    @inline(__always) final func emitEvent(_ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, capacity: Int, frame: Int, _ event: AUv3Unit.MIDIEventBytes) {
        guard n < capacity else { return }
        var e = event; e.sampleOffset = Int32(frame); out[n] = e; n += 1
    }
    @inline(__always) final func isNoteOn(_ e: AUv3Unit.MIDIEventBytes) -> Bool { e.b0 & 0xF0 == 0x90 && e.b2 > 0 }
    @inline(__always) final func isNoteOff(_ e: AUv3Unit.MIDIEventBytes) -> Bool { e.b0 & 0xF0 == 0x80 || (e.b0 & 0xF0 == 0x90 && e.b2 == 0) }
}

// MARK: ARP

final class ArpModule: MidiModuleBase {
    enum I { static let rate = 0, mode = 1, octaves = 2, gate = 3, latch = 4 }
    static let parameters: [ParameterSpec] = [
        .steps("arp.rate", label: "RATE", names: ["1/32", "1/16", "1/16T", "1/8", "1/8T", "1/4"], defaultIndex: 1),
        .steps("arp.mode", label: "MODE", names: ["UP", "DOWN", "UP DOWN", "RANDOM", "AS PLAYED"], defaultIndex: 0),
        .steps("arp.octaves", label: "OCTAVES", names: ["1", "2", "3", "4"], defaultIndex: 0),
        .pct("arp.gate", "GATE", 60, 5, 100), .toggle("arp.latch", label: "LATCH")]
    /// The stock ARPEGGIATOR.
    static let descriptor: MidiProcessorDescriptor = MidiProcessorDescriptor(
        typeID: "danger.arpstock", displayName: "ARPEGGIATOR", subtitle: "Arpeggiator: plays held notes one at a time, in time",
        category: .arpeggiator, searchTags: ["arp", "arpeggiator", "sequence", "stock"],
        parameters: parameters, make: { ArpModule(descriptor: ArpModule.descriptor) })
    private var held = [UInt8](repeating: 0, count: 32)      // in play order
    private var heldCount = 0
    private var rng = AudioRandom()
    private var heldVel = [UInt8](repeating: 100, count: 32)
    private var nativeHeld = [AUv3Unit.MIDIEventBytes](repeating: .init(), count: 32)
    private var nativeDown = [AUv3Unit.MIDIEventBytes](repeating: .init(), count: 32)
    private var nativePassing = [Bool](repeating: false, count: 32)
    private var nativeDownCount = 0
    private var soundingEvent = AUv3Unit.MIDIEventBytes()
    private var soundingOrigin: UInt32 = 0
    private var sortedSlots = [Int](repeating: 0, count: 32)
    private var stepIndex = 0
    private var lastStep = -1
    private var sounding: Int = -1
    private var soundingOffFrame: Int64 = -1
    private var absFrame: Int64 = 0
    /// Keys whose note-on came in and whose note-off has not (live keys and region notes alike).
    private var liveDown = [Bool](repeating: false, count: 128)
    private var liveDownCount = 0
    /// Per pitch: the held note came from a region (never latched), the note is passing through
    /// as a plain note (song stopped), the key's velocity.
    private var fromRegion = [Bool](repeating: false, count: 128)
    private var passing = [Bool](repeating: false, count: 128)
    private var keyVel = [UInt8](repeating: 100, count: 128)
    /// The block's input indices in time order.
    private var order = [Int](repeating: 0, count: 4096)
    /// Transport follow: was the song playing last block, and where that block ended on the timeline.
    private var wasPlaying = false
    private var expectedFrame: Int64 = Int64.min
    private static let divisions: [Double] = [0.125, 0.25, 1.0 / 6, 0.5, 1.0 / 3, 1]
    static let randomMode = 3, asPlayedMode = 4

    /// Which of the `total` notes (held notes × octaves, low to high, or in played order for AS
    /// PLAYED) step `step` plays, for every MODE but RANDOM. The engine and the stock face's
    /// pattern strip both use it, so the strip always shows what the ARP plays.
    static func noteIndex(mode: Int, step: Int, total: Int) -> Int {
        guard total > 0 else { return 0 }
        switch mode {
        case 1: return (total - 1) - (step % total)
        case 2:
            let span = max(1, total * 2 - 2), s = step % span
            return s < total ? s : span - s
        default: return step % total
        }
    }

    /// The pitches the first `steps` steps play for a chord held in `played` order (the face's
    /// preview). RANDOM: nil, there is no fixed order.
    static func pattern(mode: Int, octaves: Int, played: [Int], steps: Int) -> [Int]? {
        guard mode != randomMode, !played.isEmpty else { return nil }
        let order = mode == asPlayedMode ? played : played.sorted()
        let total = order.count * max(1, octaves)
        return (0..<steps).map { s in
            let k = noteIndex(mode: mode, step: s, total: total)
            return order[k % order.count] + (k / order.count) * 12
        }
    }

    override func reset() {
        heldCount = 0; stepIndex = 0; sounding = -1; lastStep = -1; activity.setArpStep(-1)
        for i in 0..<128 { liveDown[i] = false; passing[i] = false; fromRegion[i] = false }
        liveDownCount = 0; nativeDownCount = 0; wasPlaying = false; expectedFrame = Int64.min
    }

    private func add(_ p: UInt8, _ v: UInt8, _ event: AUv3Unit.MIDIEventBytes = .init()) {
        for i in 0..<heldCount where held[i] == p && (event.ump == nil ? nativeHeld[i].ump == nil : nativeHeld[i].ump != nil && nativeHeld[i].noteAddress == event.noteAddress) { return }
        guard heldCount < 32 else { return }
        held[heldCount] = p; heldVel[heldCount] = v; nativeHeld[heldCount] = event; heldCount += 1
    }
    private func remove(_ p: UInt8, _ event: AUv3Unit.MIDIEventBytes = .init()) {
        var i = 0
        while i < heldCount {
            if held[i] == p && (event.ump == nil ? nativeHeld[i].ump == nil : nativeHeld[i].ump != nil && nativeHeld[i].noteAddress == event.noteAddress) { for k in i..<(heldCount - 1) { held[k] = held[k + 1]; heldVel[k] = heldVel[k + 1]; nativeHeld[k] = nativeHeld[k + 1] }; heldCount -= 1 } else { i += 1 }
        }
    }
    /// Pitches sorted ascending, written into `sorted`, no allocation.
    private var sorted = [UInt8](repeating: 0, count: 32)
    private func sortHeld() {
        for i in 0..<heldCount { sorted[i] = held[i]; sortedSlots[i] = i }
        for i in 1..<max(1, heldCount) { var j = i; while j > 0 && sorted[j - 1] > sorted[j] { sorted.swapAt(j - 1, j); sortedSlots.swapAt(j - 1, j); j -= 1 } }
    }
    @inline(__always) private func release(_ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, capacity: Int, frame: Int) {
        guard sounding >= 0 else { return }
        if soundingEvent.ump != nil { emitEvent(out, &n, capacity: capacity, frame: frame, soundingEvent.releaseEvent()) }
        else { emit(out, &n, capacity: capacity, frame: frame, 0x80, UInt8(sounding), 0) }
        sounding = -1; soundingEvent = .init(); soundingOrigin = 0
    }
    /// The pattern starts again from its first note on the next step.
    @inline(__always) private func restartPattern() { stepIndex = 0; lastStep = -1 }

    /// One input event at its own frame. Playing: notes go into the held set (a region's notes
    /// are never latched, so the ARP stops when the region's notes end). Stopped: notes pass
    /// straight through, un-arpeggiated. Everything else passes through.
    @inline(__always) private func take(_ e: AUv3Unit.MIDIEventBytes, playing: Bool, latch: Bool,
                                        _ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, capacity: Int, frame: Int) {
        let p = Int(e.b1)
        if let u = e.ump {
            if u.isNoteOn {
                if !(0..<nativeDownCount).contains(where: { nativeDown[$0].noteAddress == e.noteAddress }), nativeDownCount < nativeDown.count {
                    nativeDown[nativeDownCount] = e; nativePassing[nativeDownCount] = !playing; nativeDownCount += 1
                }
                if playing {
                    if latch && heldCount > 0 && liveDownCount + nativeDownCount == 1 { heldCount = 0 }
                    add(e.b1, e.b2, e)
                } else { emitEvent(out, &n, capacity: capacity, frame: frame, e) }
            } else if u.isNoteOff {
                if let i = (0..<nativeDownCount).first(where: { nativeDown[$0].noteAddress == e.noteAddress }) {
                    if nativePassing[i] { emitEvent(out, &n, capacity: capacity, frame: frame, e) }
                    for k in i..<(nativeDownCount - 1) { nativeDown[k] = nativeDown[k + 1]; nativePassing[k] = nativePassing[k + 1] }
                    nativeDownCount -= 1
                }
                if !latch || e.port == MidiTrackPlayer.regionPort { remove(e.b1, e) }
            } else if u.isNoteAddressed && playing {
                if sounding >= 0 && soundingOrigin == e.noteAddress.packed { emitEvent(out, &n, capacity: capacity, frame: frame, e.remappedPitch(UInt8(sounding))) }
            } else {
                emitEvent(out, &n, capacity: capacity, frame: frame, e)
                if u.kind == 0xB0 && (u.index == 120 || u.index == 123) {
                    var i = 0
                    while i < nativeDownCount {
                        let v = nativeDown[i]
                        if v.port == e.port && v.group == e.group && v.b0 & 15 == e.b0 & 15 {
                            remove(v.b1, v)
                            for k in i..<(nativeDownCount - 1) { nativeDown[k] = nativeDown[k + 1]; nativePassing[k] = nativePassing[k + 1] }
                            nativeDownCount -= 1
                        } else { i += 1 }
                    }
                }
            }
            if heldCount == 0 { release(out, &n, capacity: capacity, frame: frame); restartPattern() }
            return
        }
        if isNoteOn(e) {
            if !liveDown[p] { liveDown[p] = true; liveDownCount += 1 }
            keyVel[p] = e.b2
            if playing {
                if latch && heldCount > 0 && liveDownCount == 1 { heldCount = 0 }   // new chord after releasing everything
                add(e.b1, e.b2)
                fromRegion[p] = e.port == MidiTrackPlayer.regionPort
            } else {
                emitEvent(out, &n, capacity: capacity, frame: frame, e)
                passing[p] = true
            }
        } else if isNoteOff(e) {
            if liveDown[p] { liveDown[p] = false; liveDownCount -= 1 }
            if passing[p] { emitEvent(out, &n, capacity: capacity, frame: frame, e); passing[p] = false }
            if !latch || fromRegion[p] || e.port == MidiTrackPlayer.regionPort { remove(e.b1) }
        } else {
            emitEvent(out, &n, capacity: capacity, frame: frame, e)
            if e.b0 & 0xF0 == 0xB0 && (e.b1 == 120 || e.b1 == 123) {           // all sound / all notes off
                heldCount = 0
                for i in 0..<128 { liveDown[i] = false; passing[i] = false }
                liveDownCount = 0
            }
        }
        if heldCount == 0 { release(out, &n, capacity: capacity, frame: frame); restartPattern() }
    }

    /// Follows the transport. Playing: steps sit on the song's beat grid (sample-accurate), and a
    /// start, locate or cycle wrap starts the pattern again from its first note. Stop: the ARP goes
    /// silent at once (the sounding note ends, every held and latched note is let go). Stopped:
    /// keys play as plain notes, never arpeggiated; Play hands keys still held to the ARP.
    override func render(frames: Int, host: HostTiming, input: UnsafePointer<AUv3Unit.MIDIEventBytes>, inputCount: Int,
                         output: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, capacity: Int) -> Int {
        var n = 0
        let playing = host.playing && host.tempo > 0
        let latch = on(I.latch) && playing
        if playing != wasPlaying || (playing && host.frame != expectedFrame) {
            release(output, &n, capacity: capacity, frame: 0)
            restartPattern()
            if !playing {
                heldCount = 0
            } else if !wasPlaying {
                // Play: plain notes still sounding end, and keys still held become the ARP's chord.
                for p in 0..<128 where passing[p] { emit(output, &n, capacity: capacity, frame: 0, 0x80, UInt8(p), 0); passing[p] = false }
                for p in 0..<128 where liveDown[p] { add(UInt8(p), keyVel[p]); fromRegion[p] = false }
                for i in 0..<nativeDownCount {
                    let e = nativeDown[i]
                    if nativePassing[i] { emitEvent(output, &n, capacity: capacity, frame: 0, e.releaseEvent()); nativePassing[i] = false }
                    add(e.b1, e.b2, e)
                }
            }
        }
        wasPlaying = playing
        expectedFrame = playing ? host.frame + Int64(frames) : Int64.min

        // Events in time order (live keys and region notes arrive as two runs), no allocation.
        let count = min(inputCount, order.count)
        for i in 0..<count {
            var j = i
            while j > 0 && input[order[j - 1]].sampleOffset > input[i].sampleOffset { order[j] = order[j - 1]; j -= 1 }
            order[j] = i
        }

        let framesPerBeat = sampleRate * 60 / max(20, host.tempo > 0 ? host.tempo : 120)
        let stepFrames = ArpModule.divisions[step(I.rate)] * framesPerBeat
        let gateFrames = Int64(stepFrames * Double(p(I.gate)) / 100)
        let base = host.beat * framesPerBeat
        var next = 0
        for f in 0..<frames {
            while next < count && Int(input[order[next]].sampleOffset) <= f {
                take(input[order[next]], playing: playing, latch: latch, output, &n, capacity: capacity, frame: f); next += 1
            }
            if playing && heldCount > 0 {
                let idx = Int((base + Double(f)) / stepFrames)
                if idx != lastStep {
                    lastStep = idx
                    release(output, &n, capacity: capacity, frame: f)
                    sortHeld()
                    let total = heldCount * (step(I.octaves) + 1)
                    let mode = step(I.mode)
                    let k = mode == ArpModule.randomMode ? Int.random(in: 0..<total, using: &rng)
                                                         : ArpModule.noteIndex(mode: mode, step: stepIndex, total: total)
                    let octave = k / heldCount, slot = k % heldCount
                    let pitch = Int(mode == ArpModule.asPlayedMode ? held[slot] : sorted[slot]) + octave * 12
                    if pitch <= 127 {
                        let index = mode == ArpModule.asPlayedMode ? slot : sortedSlots[slot]
                        let event = nativeHeld[index]
                        if event.ump != nil {
                            soundingEvent = event.remappedPitch(UInt8(pitch)); soundingOrigin = event.noteAddress.packed
                            emitEvent(output, &n, capacity: capacity, frame: f, soundingEvent)
                        } else { emit(output, &n, capacity: capacity, frame: f, 0x90, UInt8(pitch), heldVel[min(slot, heldCount - 1)]) }
                        sounding = pitch
                        soundingOffFrame = absFrame + Int64(f) + gateFrames
                    }
                    stepIndex += 1
                }
            }
            if sounding >= 0 && absFrame + Int64(f) >= soundingOffFrame { release(output, &n, capacity: capacity, frame: f) }
        }
        // Events stamped past the block (should not happen) still count.
        while next < count { take(input[order[next]], playing: playing, latch: latch, output, &n, capacity: capacity, frame: max(0, frames - 1)); next += 1 }
        absFrame += Int64(frames)
        activity.setArpStep(sounding >= 0 ? stepIndex - 1 : -1)
        return n
    }
}

// MARK: CHORD

final class ChordModule: MidiModuleBase {
    enum I { static let type = 0, voicing = 1, scaleAware = 2 }
    static let descriptor: MidiProcessorDescriptor = MidiProcessorDescriptor(
        typeID: "danger.chord", displayName: "CHORD", subtitle: "Chord trigger: one key plays a chord", category: .chordTrigger, searchTags: ["chord", "trigger", "harmony"],
        parameters: [.steps("chord.type", label: "CHORD", names: ["MAJ", "MIN", "MAJ7", "MIN7", "DOM7", "SUS2", "SUS4", "DIM", "AUG", "POWER", "OCTAVE"], defaultIndex: 0),
                     .steps("chord.voicing", label: "VOICING", names: ["CLOSE", "OPEN", "DROP 2"], defaultIndex: 0),
                     .toggle("chord.scale", label: "IN KEY", defaultOn: true)],
        make: { ChordModule(descriptor: ChordModule.descriptor) })
    static let shapes: [[Int]] = [[0, 4, 7], [0, 3, 7], [0, 4, 7, 11], [0, 3, 7, 10], [0, 4, 7, 10], [0, 2, 7], [0, 5, 7], [0, 3, 6], [0, 4, 8], [0, 7], [0, 12]]

    /// The chord pitch `k` of `shape` on `root` at VOICING `voicing` (CLOSE, OPEN, DROP 2),
    /// snapped into the key when `mask` is not 0; nil when it falls off the keyboard. The engine
    /// and the face's keyboard both use it, so the face always shows what CHORD plays.
    @inline(__always) static func pitch(_ k: Int, of shape: [Int], root: Int, voicing: Int, mask: UInt16) -> Int? {
        var pitch = root + shape[k]
        if voicing == 1 && k % 2 == 1 { pitch += 12 }
        if voicing == 2 && k == 1 { pitch -= 12 }
        if mask != 0 { pitch = MusicScale.snap(pitch, mask: mask) }
        return pitch >= 0 && pitch <= 127 ? pitch : nil
    }

    /// Every pitch one key plays (the face's preview; the engine writes them as it goes).
    static func chord(root: Int, type: Int, voicing: Int, mask: UInt16) -> [Int] {
        let shape = shapes[max(0, min(type, shapes.count - 1))]
        return shape.indices.compactMap { pitch($0, of: shape, root: root, voicing: voicing, mask: mask) }.prefix(5).map { $0 }
    }
    /// Which chord pitches each played key is sounding (so the right notes get released): 5 per key, flat.
    private var table = [UInt8](repeating: 0, count: 128 * 5)
    private var counts = [UInt8](repeating: 0, count: 128)
    private let nativeChord = MIDIActiveTable(capacity: MIDIActiveTable.liveCapacity)
    private var nativePitches = [UInt8](repeating: 0, count: MIDIActiveTable.liveCapacity * 5)
    override func reset() { nativeChord.clear(); for i in counts.indices { counts[i] = 0 } }
    var scaleMask: UInt16 = 0

    override func render(frames: Int, host: HostTiming, input: UnsafePointer<AUv3Unit.MIDIEventBytes>, inputCount: Int,
                         output: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, capacity: Int) -> Int {
        var n = 0
        let shape = ChordModule.shapes[step(I.type)]
        let voicing = step(I.voicing)
        let inKey = on(I.scaleAware) && scaleMask != 0
        for i in 0..<inputCount {
            let e = input[i]
            let f = Int(e.sampleOffset)
            if let u = e.ump {
                if u.isNoteOn {
                    guard let slot = nativeChord.acquire(e.noteAddress.packed) else { continue }
                    var c = 0
                    for k in shape.indices {
                        guard c < 5, let pitch = ChordModule.pitch(k, of: shape, root: Int(e.b1), voicing: voicing, mask: inKey ? scaleMask : 0) else { continue }
                        nativePitches[slot * 5 + c] = UInt8(pitch); c += 1
                        emitEvent(output, &n, capacity: capacity, frame: f, e.remappedPitch(UInt8(pitch)))
                    }
                    nativeChord.entries[slot].count = UInt16(c)
                } else if u.isNoteAddressed {
                    if let slot = nativeChord.find(e.noteAddress.packed) {
                        for k in 0..<Int(nativeChord.entries[slot].count) { emitEvent(output, &n, capacity: capacity, frame: f, e.remappedPitch(nativePitches[slot * 5 + k])) }
                        if u.isNoteOff { nativeChord.remove(slot) }
                    }
                } else { emitEvent(output, &n, capacity: capacity, frame: f, e) }
                continue
            }
            if isNoteOn(e) {
                let root = Int(e.b1)
                var c = 0
                for k in shape.indices {
                    guard c < 5, let pitch = ChordModule.pitch(k, of: shape, root: root, voicing: voicing, mask: inKey ? scaleMask : 0) else { continue }
                    table[root * 5 + c] = UInt8(pitch); c += 1
                    emit(output, &n, capacity: capacity, frame: f, 0x90, UInt8(pitch), e.b2)
                }
                counts[root] = UInt8(c)
            } else if isNoteOff(e) {
                let root = Int(e.b1)
                for k in 0..<Int(counts[root]) { emit(output, &n, capacity: capacity, frame: f, 0x80, table[root * 5 + k], 0) }
                counts[root] = 0
            } else { emitEvent(output, &n, capacity: capacity, frame: f, e) }
        }
        return n
    }
}

// MARK: CONTROL (LFO → CC)

final class ControlModule: MidiModuleBase {
    enum I { static let cc = 0, rate = 1, shape = 2, depth = 3, offset = 4 }
    static let descriptor: MidiProcessorDescriptor = MidiProcessorDescriptor(
        typeID: "danger.control", displayName: "CONTROL", subtitle: "LFO to MIDI CC", category: .modulator, searchTags: ["lfo", "cc", "modulator", "modwheel", "automation"],
        parameters: [.num("control.cc", "CC", 0, 127, 1), .num("control.rate", "RATE", 0.05, 20, 1),
                     .steps("control.shape", label: "SHAPE", names: ["SINE", "TRI", "SQUARE", "SAW", "RANDOM"], defaultIndex: 0),
                     .pct("control.depth", "DEPTH", 100), .num("control.offset", "CENTER", 0, 127, 64)],
        make: { ControlModule(descriptor: ControlModule.descriptor) })
    private var lfo = LFO()
    private var last = -1
    private static let stride = 64
    private var untilNextCC = 0
    /// The CC value for an LFO output of −1…1 at CENTER and DEPTH (%). The face's preview uses it too.
    @inline(__always) static func value(_ lfo: Float, center: Float, depth: Float) -> Int {
        max(0, min(127, Int((center + lfo * 63.5 * depth / 100).rounded())))
    }
    override func changed(_ index: Int) {
        // One LFO tick represents 64 audio frames, not 1/64 of one frame.
        lfo.set(rateHz: Double(p(I.rate)), sampleRate: sampleRate / Double(Self.stride))
        lfo.shape = LFO.Shape(rawValue: step(I.shape)) ?? .sine
        if index == I.cc { last = -1 }
    }
    override func setup() { changed(0) }
    override func reset() { lfo.reset(); untilNextCC = 0; last = -1 }
    override func render(frames: Int, host: HostTiming, input: UnsafePointer<AUv3Unit.MIDIEventBytes>, inputCount: Int,
                         output: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, capacity: Int) -> Int {
        var n = 0
        for i in 0..<inputCount { let e = input[i]; emitEvent(output, &n, capacity: capacity, frame: Int(e.sampleOffset), e) }
        // A CC every 64 samples at most: plenty for a modulator, kind to the receiver.
        var f = untilNextCC
        while f < frames {
            let clamped = ControlModule.value(lfo.next(), center: p(I.offset), depth: p(I.depth))
            if clamped != last, n < capacity {
                last = clamped
                emit(output, &n, capacity: capacity, frame: f, 0xB0, UInt8(max(0, min(127, step(I.cc)))), UInt8(clamped))
            }
            f += Self.stride
        }
        // Preserve the sample-grid phase across arbitrary host buffer sizes.
        untilNextCC = f - frames
        return n
    }
}

// MARK: REPEAT

final class RepeatModule: MidiModuleBase {
    enum I { static let rate = 0, repeats = 1, decay = 2 }
    static let descriptor: MidiProcessorDescriptor = MidiProcessorDescriptor(
        typeID: "danger.repeat", displayName: "REPEAT", subtitle: "Note repeater / roll", category: .noteRepeater, searchTags: ["repeat", "roll", "ratchet", "stutter"],
        parameters: [.steps("repeat.rate", label: "RATE", names: ["1/32", "1/16", "1/16T", "1/8", "1/8T", "1/4"], defaultIndex: 1),
                     .num("repeat.count", "REPEATS", 1, 16, 4), .pct("repeat.decay", "DECAY", 30)],
        make: { RepeatModule(descriptor: RepeatModule.descriptor) })
    private struct Pending { var pitch: UInt8 = 0; var vel: UInt8 = 0; var frame: Int64 = 0; var left = 0; var active = false; var event = AUv3Unit.MIDIEventBytes() }
    private var pending = [Pending](repeating: Pending(), count: 64)
    private var absFrame: Int64 = 0
    static let divisions: [Double] = [0.125, 0.25, 1.0 / 6, 0.5, 1.0 / 3, 1]

    /// The velocity of the repeat after one of `velocity` (DECAY 0–100 %). The engine and the
    /// face's preview both use it.
    @inline(__always) static func decayed(_ velocity: UInt8, decay: Float) -> UInt8 {
        UInt8(max(1, Float(velocity) * (1 - decay / 100 * 0.5)))
    }

    override func reset() { for i in pending.indices { pending[i].active = false } }
    override func render(frames: Int, host: HostTiming, input: UnsafePointer<AUv3Unit.MIDIEventBytes>, inputCount: Int,
                         output: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, capacity: Int) -> Int {
        var n = 0
        let framesPerBeat = sampleRate * 60 / max(20, host.tempo)
        let stepFrames = Int64(RepeatModule.divisions[step(I.rate)] * framesPerBeat)
        let noteLen = max(16, stepFrames / 2)
        for i in 0..<inputCount {
            let e = input[i]
            emitEvent(output, &n, capacity: capacity, frame: Int(e.sampleOffset), e)
            if isNoteOn(e), let slot = pending.firstIndex(where: { !$0.active }) {
                pending[slot] = Pending(pitch: e.b1, vel: e.b2, frame: absFrame + Int64(e.sampleOffset) + stepFrames, left: step(I.repeats), active: true, event: e)
            }
        }
        let decay = p(I.decay)
        for s in pending.indices where pending[s].active {
            while pending[s].active && pending[s].frame < absFrame + Int64(frames) {
                let f = Int(max(0, pending[s].frame - absFrame))
                let v = pending[s].vel
                if let u = pending[s].event.nativeVoice, pending[s].event.ump != nil {
                    let event = pending[s].event
                    emitEvent(output, &n, capacity: capacity, frame: f, event)
                    emitEvent(output, &n, capacity: capacity, frame: min(frames - 1, f + Int(noteLen)), event.releaseEvent())
                    pending[s].event.ump = u.withVelocity(UInt16(Double(u.velocity16) * Double(1 - decay / 200)))
                } else {
                    emit(output, &n, capacity: capacity, frame: f, 0x90, pending[s].pitch, max(1, v))
                    emit(output, &n, capacity: capacity, frame: min(frames - 1, f + Int(noteLen)), 0x80, pending[s].pitch, 0)
                    pending[s].vel = RepeatModule.decayed(v, decay: decay)
                }
                pending[s].left -= 1
                pending[s].frame += stepFrames
                if pending[s].left <= 0 { pending[s].active = false }
            }
        }
        absFrame += Int64(frames)
        return n
    }
}

// MARK: GROOVE (randomizer)
//
// TIMING pushes each note later by a random 0 … TIMING ms. Late notes wait in a fixed queue
// across blocks (a 60 ms push is many blocks long), and a note's release waits as long as its
// start did, so every note keeps its length. VELOCITY, CHANCE and PITCH ± act on the start.

final class GrooveModule: MidiModuleBase {
    enum I { static let timing = 0, velocity = 1, chance = 2, pitch = 3 }
    static let descriptor: MidiProcessorDescriptor = MidiProcessorDescriptor(
        typeID: "danger.groove", displayName: "GROOVE", subtitle: "Humanize / randomize", category: .randomizer, searchTags: ["random", "humanize", "groove", "chance", "velocity"],
        parameters: [.ms("groove.timing", "TIMING", 0, 60, 8, log: false), .pct("groove.velocity", "VELOCITY", 15), .pct("groove.chance", "CHANCE", 100), .num("groove.pitch", "PITCH ±", 0, 12, 0)],
        make: { GrooveModule(descriptor: GrooveModule.descriptor) })
    private var map = [Int16](repeating: -1, count: 128)     // played pitch → sounded pitch (or -1 = dropped)
    private var push = [Int64](repeating: 0, count: 128)     // played pitch → how late its start went out
    private let nativeMap = MIDIActiveTable(capacity: MIDIActiveTable.liveCapacity)
    private struct Late { var at: Int64 = 0; var event = AUv3Unit.MIDIEventBytes() }
    private static let queueSize = 256
    private var late = [Late](repeating: Late(), count: GrooveModule.queueSize)
    private var lateCount = 0
    private var absFrame: Int64 = 0
    private var rng = AudioRandom()
    override func reset() { lateCount = 0; nativeMap.clear(); for i in map.indices { map[i] = -1 } }
    /// Holds an event until `at` (frames on this module's clock); when the queue is full it goes out now.
    private func holdEvent(_ at: Int64, _ event: AUv3Unit.MIDIEventBytes, now: Int, _ output: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, _ capacity: Int, _ frames: Int) {
        if at < absFrame + Int64(frames) { emitEvent(output, &n, capacity: capacity, frame: Int(at - absFrame), event); return }
        guard lateCount < GrooveModule.queueSize else { emitEvent(output, &n, capacity: capacity, frame: now, event); return }
        late[lateCount] = Late(at: at, event: event)
        lateCount += 1
    }
    private func hold(_ at: Int64, _ b0: UInt8, _ b1: UInt8, _ b2: UInt8, now: Int, _ output: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, _ capacity: Int, _ frames: Int) {
        var e = AUv3Unit.MIDIEventBytes(); e.length = 3; e.b0 = b0; e.b1 = b1; e.b2 = b2
        holdEvent(at, e, now: now, output, &n, capacity, frames)
    }
    override func render(frames: Int, host: HostTiming, input: UnsafePointer<AUv3Unit.MIDIEventBytes>, inputCount: Int,
                         output: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, capacity: Int) -> Int {
        var n = 0
        // Notes pushed late in earlier blocks whose time has come.
        let end = absFrame + Int64(frames)
        var k = 0
        while k < lateCount {
            if late[k].at < end {
                let e = late[k]
                emitEvent(output, &n, capacity: capacity, frame: Int(max(0, e.at - absFrame)), e.event)
                lateCount -= 1
                late[k] = late[lateCount]
            } else { k += 1 }
        }
        let jitter = Int64(Double(p(I.timing)) / 1000 * sampleRate)
        for i in 0..<inputCount {
            let e = input[i]
            let f = Int(e.sampleOffset)
            let at = absFrame + Int64(f)
            if let u = e.ump {
                if u.isNoteOn {
                    guard let slot = nativeMap.acquire(e.noteAddress.packed) else { continue }
                    if Float.random(in: 0..<100, using: &rng) >= p(I.chance) { nativeMap.entries[slot].mapped = -1; continue }
                    let d = jitter > 0 ? Int64.random(in: 0...jitter, using: &rng) : 0
                    let delta = Double(Float.random(in: -1...1, using: &rng) * p(I.velocity) / 100) * 32768
                    let shift = step(I.pitch) > 0 ? Int.random(in: -step(I.pitch)...step(I.pitch), using: &rng) : 0
                    let pitch = UInt8(clamping: max(0, min(127, Int(e.b1) + shift)))
                    nativeMap.entries[slot].mapped = Int16(pitch); nativeMap.entries[slot].start = Double(d)
                    var event = e.remappedPitch(pitch)
                    if let native = event.nativeVoice { event.ump = native.withVelocity(UInt16(clamping: Int(Double(u.velocity16) + delta))) }
                    holdEvent(at + d, event, now: f, output, &n, capacity, frames)
                } else if u.isNoteAddressed {
                    if let slot = nativeMap.find(e.noteAddress.packed) {
                        let pitch = nativeMap.entries[slot].mapped
                        if pitch >= 0 { holdEvent(at + Int64(nativeMap.entries[slot].start), e.remappedPitch(UInt8(pitch)), now: f, output, &n, capacity, frames) }
                        if u.isNoteOff { nativeMap.remove(slot) }
                    }
                } else { emitEvent(output, &n, capacity: capacity, frame: f, e) }
                continue
            }
            if isNoteOn(e) {
                if Float.random(in: 0..<100, using: &rng) >= p(I.chance) { map[Int(e.b1)] = -1; continue }
                let d = jitter > 0 ? Int64.random(in: 0...jitter, using: &rng) : 0
                let v = max(1, min(127, Int(e.b2) + Int(Float.random(in: -1...1, using: &rng) * p(I.velocity) / 100 * 64)))
                let shift = step(I.pitch) > 0 ? Int.random(in: -step(I.pitch)...step(I.pitch), using: &rng) : 0
                let pitch = max(0, min(127, Int(e.b1) + shift))
                map[Int(e.b1)] = Int16(pitch)
                push[Int(e.b1)] = d
                hold(at + d, 0x90 | (e.b0 & 0x0F), UInt8(pitch), UInt8(v), now: f, output, &n, capacity, frames)
            } else if isNoteOff(e) {
                let m = map[Int(e.b1)]
                if m >= 0 { hold(at + push[Int(e.b1)], 0x80 | (e.b0 & 0x0F), UInt8(m), 0, now: f, output, &n, capacity, frames); map[Int(e.b1)] = -1 }
            } else { emitEvent(output, &n, capacity: capacity, frame: f, e) }
        }
        absFrame = end
        return n
    }
}

// MARK: KEYMAP (transposer)

final class KeymapModule: MidiModuleBase {
    enum I { static let semitones = 0, octave = 1, snap = 2, root = 3, scale = 4, follow = 5 }
    static let descriptor: MidiProcessorDescriptor = MidiProcessorDescriptor(
        typeID: "danger.keymap", displayName: "KEYMAP", subtitle: "Transposer with scale snap", category: .transposer, searchTags: ["transpose", "scale", "key", "snap", "octave"],
        parameters: [.num("keymap.semitones", "SEMITONES", -12, 12, 0), .num("keymap.octave", "OCTAVE", -3, 3, 0), .toggle("keymap.snap", label: "SNAP"),
                     .steps("keymap.root", label: "ROOT", names: MusicalKey.noteNames, defaultIndex: 0),
                     .steps("keymap.scale", label: "SCALE", names: MusicScale.all.map { $0.name }, defaultIndex: 0),
                     // PROJECT KEY: ROOT and SCALE are the project's and change with it; picking
                     // either turns it off (Model/ProjectKeyFollow.swift). The session writes them.
                     .toggle("keymap.follow", label: "PROJECT KEY", defaultOn: true)],
        make: { KeymapModule(descriptor: KeymapModule.descriptor) })
    private var map = [Int16](repeating: -1, count: 128)
    private let nativeMap = MIDIActiveTable(capacity: MIDIActiveTable.liveCapacity)
    override func reset() { nativeMap.clear(); for i in map.indices { map[i] = -1 } }
    private var mask: UInt16 = 0
    /// Where a played key lands: moved by `shift` semitones, then snapped into `snap` (0 = no snap).
    /// The engine and the face's keyboard both use it.
    @inline(__always) static func mapped(_ pitch: Int, shift: Int, snap: UInt16) -> Int {
        var p = pitch + shift
        if snap != 0 { p = MusicScale.snap(p, mask: snap) }
        return max(0, min(127, p))
    }
    override func changed(_ index: Int) { mask = MusicScale.all[min(step(I.scale), MusicScale.all.count - 1)].mask(root: step(I.root)) }
    override func setup() { changed(0) }
    override func render(frames: Int, host: HostTiming, input: UnsafePointer<AUv3Unit.MIDIEventBytes>, inputCount: Int,
                         output: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, capacity: Int) -> Int {
        var n = 0
        let shift = step(I.semitones) + step(I.octave) * 12
        for i in 0..<inputCount {
            let e = input[i]
            let f = Int(e.sampleOffset)
            if let u = e.ump {
                if u.isNoteOn {
                    let pitch = KeymapModule.mapped(Int(e.b1), shift: shift, snap: on(I.snap) ? mask : 0)
                    if let slot = nativeMap.acquire(e.noteAddress.packed) { nativeMap.entries[slot].mapped = Int16(pitch); emitEvent(output, &n, capacity: capacity, frame: f, e.remappedPitch(UInt8(pitch))) }
                } else if u.isNoteAddressed {
                    if let slot = nativeMap.find(e.noteAddress.packed) {
                        emitEvent(output, &n, capacity: capacity, frame: f, e.remappedPitch(UInt8(nativeMap.entries[slot].mapped)))
                        if u.isNoteOff { nativeMap.remove(slot) }
                    }
                } else { emitEvent(output, &n, capacity: capacity, frame: f, e) }
                continue
            }
            if isNoteOn(e) {
                let pitch = KeymapModule.mapped(Int(e.b1), shift: shift, snap: on(I.snap) ? mask : 0)
                map[Int(e.b1)] = Int16(pitch)
                emit(output, &n, capacity: capacity, frame: f, 0x90, UInt8(pitch), e.b2)
            } else if isNoteOff(e) {
                let m = map[Int(e.b1)]
                emit(output, &n, capacity: capacity, frame: f, 0x80, UInt8(m >= 0 ? m : Int16(e.b1)), 0); map[Int(e.b1)] = -1
            } else { emitEvent(output, &n, capacity: capacity, frame: f, e) }
        }
        return n
    }
}

// MARK: VELOCITY

final class VelocityModule: MidiModuleBase {
    enum I { static let scale = 0, offset = 1, curve = 2, min = 3, max = 4 }
    static let descriptor: MidiProcessorDescriptor = MidiProcessorDescriptor(
        typeID: "danger.velocity", displayName: "VELOCITY", subtitle: "Velocity scale, curve, limits", category: .velocityProcessor, searchTags: ["velocity", "compress", "curve", "limit"],
        parameters: [.pct("velocity.scale", "SCALE", 100, 0, 200), .num("velocity.offset", "OFFSET", -64, 64, 0), .num("velocity.curve", "CURVE", -1, 1, 0),
                     .num("velocity.min", "MIN", 1, 127, 1), .num("velocity.max", "MAX", 1, 127, 127)],
        make: { VelocityModule(descriptor: VelocityModule.descriptor) })

    /// A played velocity through CURVE (−1…1), SCALE (%), OFFSET and the MIN / MAX limits. The
    /// engine and the face's curve both use it.
    @inline(__always) static func mapped(_ velocity: Int, scale: Float, offset: Float, curve: Float, min lo: Int, max hi: Int) -> UInt8 {
        var v = Float(velocity) / 127
        v = curve >= 0 ? powf(v, 1 / (1 + curve * 3)) : powf(v, 1 - curve * 3)
        let out = Swift.max(lo, Swift.min(hi, Int((v * 127 * scale / 100 + offset).rounded())))
        return UInt8(Swift.max(1, Swift.min(127, out)))
    }
    override func render(frames: Int, host: HostTiming, input: UnsafePointer<AUv3Unit.MIDIEventBytes>, inputCount: Int,
                         output: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, capacity: Int) -> Int {
        var n = 0
        for i in 0..<inputCount {
            let e = input[i]
            if let u = e.ump, u.isNoteOn {
                var event = e
                if p(I.scale) != 100 || p(I.offset) != 0 || p(I.curve) != 0 || step(I.min) != 1 || step(I.max) != 127 {
                    let curve = Double(p(I.curve)), v = e.velocityUnit
                    let shaped = pow(v, curve >= 0 ? 1 / (1 + curve * 3) : 1 - curve * 3)
                    let lower = Double(step(I.min) == 1 ? 0 : step(I.min)) / 127
                    let upper = Double(step(I.max)) / 127
                    let mapped = max(lower, min(upper, shaped * Double(p(I.scale)) / 100 + Double(p(I.offset)) / 127))
                    event.ump = (e.nativeVoice ?? u).withVelocity(UInt16(clamping: Int((mapped * 65535).rounded())))
                }
                emitEvent(output, &n, capacity: capacity, frame: Int(e.sampleOffset), event)
            } else if isNoteOn(e) {
                let out = VelocityModule.mapped(Int(e.b2), scale: p(I.scale), offset: p(I.offset), curve: p(I.curve), min: step(I.min), max: step(I.max))
                emit(output, &n, capacity: capacity, frame: Int(e.sampleOffset), e.b0, e.b1, out)
            } else { emitEvent(output, &n, capacity: capacity, frame: Int(e.sampleOffset), e) }
        }
        return n
    }
}

// MARK: REMAP (modifier)

/// The Modifier: one controller (a CC, channel aftertouch or pitch bend) comes out as
/// another CC, with Add then Scale applied (Add −127 with Scale −100 % turns it upside down).
/// THRU keeps the original as well. Everything else passes straight through.
final class RemapModule: MidiModuleBase {
    enum I { static let source = 0, inCC = 1, outCC = 2, add = 3, scale = 4, thru = 5 }
    static let descriptor: MidiProcessorDescriptor = MidiProcessorDescriptor(
        typeID: "danger.remap", displayName: "REMAP", subtitle: "Modifier: map a controller to another CC", category: .modifier,
        searchTags: ["modifier", "remap", "cc", "map", "controller", "aftertouch", "invert"],
        parameters: [.steps("remap.source", label: "SOURCE", names: ["CC", "AFTERTOUCH", "PITCH BEND"], defaultIndex: 0),
                     .num("remap.in", "IN CC", 0, 127, 1), .num("remap.out", "OUT CC", 0, 127, 11),
                     .num("remap.add", "ADD", -127, 127, 0), .pct("remap.scale", "SCALE", 100, -200, 200),
                     .toggle("remap.thru", label: "THRU")],
        make: { RemapModule(descriptor: RemapModule.descriptor) })

    /// The 0–127 value `e` carries when it is the chosen source, else nil.
    @inline(__always) private func sourceValue(_ e: AUv3Unit.MIDIEventBytes) -> Int? {
        switch (step(I.source), e.b0 & 0xF0) {
        case (0, 0xB0) where Int(e.b1) == step(I.inCC): return Int(e.b2)
        case (1, 0xD0): return Int(e.b1)
        case (2, 0xE0): return Int(e.b2)            // the bend's top seven bits
        default: return nil
        }
    }

    /// Add, then Scale, clamped to a MIDI value.
    static func mapped(_ v: Int, add: Float, scale: Float) -> UInt8 {
        UInt8(max(0, min(127, Int(((Float(v) + add) * scale / 100).rounded()))))
    }

    override func render(frames: Int, host: HostTiming, input: UnsafePointer<AUv3Unit.MIDIEventBytes>, inputCount: Int,
                         output: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, capacity: Int) -> Int {
        var n = 0
        let out = UInt8(max(0, min(127, step(I.outCC))))
        for i in 0..<inputCount {
            let e = input[i]
            let f = Int(e.sampleOffset)
            guard let v = sourceValue(e) else { emitEvent(output, &n, capacity: capacity, frame: f, e); continue }
            if on(I.thru) { emitEvent(output, &n, capacity: capacity, frame: f, e) }
            if let u = e.ump, let original = e.nativeVoice {
                let mapped = max(0, min(1, (Double(original.controller32) / Double(UInt32.max) + Double(p(I.add)) / 127) * Double(p(I.scale)) / 100))
                if let voice = UMPVoice(word0: 0x40B00000 | UInt32(u.group) << 24 | UInt32(u.channel) << 16 | UInt32(out) << 8, word1: UInt32((mapped * Double(UInt32.max)).rounded())) {
                    emitEvent(output, &n, capacity: capacity, frame: f, .init(ump: voice, sampleOffset: e.sampleOffset, port: e.port))
                }
            } else { emit(output, &n, capacity: capacity, frame: f, 0xB0 | (e.b0 & 0x0F), out, RemapModule.mapped(v, add: p(I.add), scale: p(I.scale))) }
        }
        return n
    }
}
