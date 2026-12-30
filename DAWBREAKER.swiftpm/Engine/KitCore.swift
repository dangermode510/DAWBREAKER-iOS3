// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The stock plug-in kit: the parts the audio thread uses
//
// Foundation only (the Linux checks compile it: tools/kit/check.sh). The definitions, model,
// instance and face are in Stock/Kit/KitPlugin.swift and UI/KitFace.swift.

// MARK: Parameters

struct KitParam {
    let spec: ParameterSpec
    var automatable = true

    static func knob(_ id: String, _ label: String, _ lo: Double, _ hi: Double, _ d: Double,
                     _ unit: ParameterUnit = .none, log: Bool = false, auto: Bool = true) -> KitParam {
        KitParam(spec: ParameterSpec(id: ParameterID(id), label: label, minimum: lo, maximum: hi, defaultValue: d,
                                     unit: unit, taper: log ? .logarithmic : .linear), automatable: auto)
    }
    /// A time knob that starts at zero: value = travel³ × range, so the short times (where most of
    /// the sound changes) get most of the knob.
    static func time(_ id: String, _ label: String, _ hi: Double, _ d: Double, auto: Bool = true) -> KitParam {
        KitParam(spec: ParameterSpec(id: ParameterID(id), label: label, minimum: 0, maximum: hi, defaultValue: d,
                                     unit: .milliseconds, taper: .cubic), automatable: auto)
    }
    static func steps(_ id: String, _ label: String, _ names: [String], _ d: Int = 0, auto: Bool = true) -> KitParam {
        KitParam(spec: .steps(ParameterID(id), label: label, names: names, defaultIndex: d), automatable: auto)
    }
    /// A whole number shown as itself (samples, tap numbers, voices).
    static func count(_ id: String, _ label: String, _ lo: Int, _ hi: Int, _ d: Int, auto: Bool = true) -> KitParam {
        KitParam(spec: ParameterSpec(id: ParameterID(id), label: label, minimum: Double(lo), maximum: Double(hi), defaultValue: Double(d),
                                     unit: .steps, smoothingSeconds: 0), automatable: auto)
    }
    static func toggle(_ id: String, _ label: String, on: Bool = false, auto: Bool = true) -> KitParam {
        KitParam(spec: .toggle(ParameterID(id), label: label, defaultOn: on), automatable: auto)
    }
}

/// The values the audio thread reads, by parameter index.
struct KitValues {
    let base: UnsafePointer<Double>
    @inline(__always) subscript(_ i: Int) -> Double { base[i] }
    @inline(__always) func f(_ i: Int) -> Float { Float(base[i]) }
    @inline(__always) func int(_ i: Int) -> Int { Int(base[i].rounded()) }
    @inline(__always) func on(_ i: Int) -> Bool { base[i] >= 0.5 }
}

/// State that is not a knob: named number lists (learned curves, zone tables) and strings
/// (sample files).
struct KitExtras: Codable, Equatable {
    var numbers: [String: [Double]] = [:]
    var strings: [String: String] = [:]
}

/// What a kit plug-in saves with the project (and what undo steps hold).
struct KitState: Codable, Equatable {
    var values: [String: Double] = [:]
    var extras = KitExtras()

    func encoded() -> Data? {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return try? e.encode(self)
    }
    static func decoded(_ data: Data?) -> KitState? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(KitState.self, from: data)
    }
}

/// A plug-in's parameter list with its id → index map.
struct KitIndex {
    let params: [KitParam]
    private let map: [String: Int]
    init(_ params: [KitParam]) {
        self.params = params
        var m: [String: Int] = [:]
        for (i, p) in params.enumerated() { m[p.spec.id.rawValue] = i }
        map = m
    }
    var count: Int { params.count }
    /// Traps on a typo (every plug-in's self-test touches every index).
    subscript(_ id: String) -> Int {
        guard let n = map[id] else { preconditionFailure("kit parameter \(id) missing") }
        return n
    }
    func lookup(_ id: String) -> Int? { map[id] }
    var defaults: [Double] { params.map(\.spec.defaultValue) }
    /// The values a saved state holds, in parameter order: missing ones at their default, every one in range.
    func values(from saved: [String: Double]) -> [Double] {
        params.map { p in p.spec.clamped(saved[p.spec.id.rawValue] ?? p.spec.defaultValue) }
    }
}

// MARK: DSP protocols

protocol KitClockedEffect: AnyObject {
    var transportClock: HostClockBox? { get set }
}

protocol KitEffectDSP: AnyObject {
    /// Fixed for a sample rate (the slot delays the dry path by it).
    var latencySamples: Int { get }
    func prepare(sampleRate: Double, maximumFrames: Int)
    func reset()
    /// Audio thread. In place.
    func process(_ block: StereoBlock, _ v: KitValues)
    /// Audio thread: an object the instance prepared on the main thread.
    func take(_ object: AnyObject)
    /// Gain change of the dynamics in dB, 0 or negative (−6 = 6 dB of reduction).
    var gainReductionDB: Float { get }
    var readout: Float { get }
    /// Audio thread, after each block: up to `KitMailbox.meterCount` numbers for the face.
    func meter(_ out: UnsafeMutablePointer<Float>)
    /// See `AudioProcessor.silentTailSeconds` (TAPGRID's longest tap).
    var silentTailSeconds: Double { get }
}

extension KitEffectDSP {
    var silentTailSeconds: Double { 0 }
    func take(_ object: AnyObject) {}
    func meter(_ out: UnsafeMutablePointer<Float>) {}
    var gainReductionDB: Float { 0 }
    var readout: Float { 0 }
}

protocol KitSynthDSP: AnyObject {
    func prepare(sampleRate: Double, maximumFrames: Int, clock: HostClockBox)
    /// Audio thread: one MIDI message at the current render position.
    func midi(_ m: KitMIDI, _ v: KitValues)
    /// Audio thread: ADD frames `from ..< to` of every sounding voice into the block.
    func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from: Int, to: Int, _ v: KitValues)
    func allNotesOff()
    func take(_ object: AnyObject)
    /// Audio thread, after each block: up to `KitMailbox.meterCount` numbers for the face.
    func meter(_ out: UnsafeMutablePointer<Float>)
}

extension KitSynthDSP {
    func take(_ object: AnyObject) {}
    func meter(_ out: UnsafeMutablePointer<Float>) {}
}

/// A kit instrument with extra stereo outputs (OUT 2 …). The host clears
/// them before every block; the DSP adds into them alongside the main output.
protocol KitAuxOutputs: AnyObject {
    var auxCount: Int { get }
    func auxLeft(_ i: Int) -> UnsafeMutablePointer<Float>
    func auxRight(_ i: Int) -> UnsafeMutablePointer<Float>
}

/// A built-in instrument's extra stereo outputs as the engine reads them: after the instrument
/// renders, the graph adds output `i` into the aux it is routed to (Engine/AudioGraph.swift).
protocol StockMultiOutput: AnyObject {
    var auxOutputCount: Int { get }
    func auxOutput(_ i: Int) -> (left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>)
}

/// A built-in instrument whose extra outputs are chosen on its own face (BreaKing's pad Output),
/// not from its saved state: the engine reads the routes live and tells it which outputs really
/// reach an aux (a route to an aux that has gone plays through the main output instead).
protocol StockLiveOutputs: AnyObject {
    /// Main thread: the aux id each extra output plays into ("" = none), as the face has them now.
    var outputRoutes: [String] { get }
    /// Set by the engine: the face changed a route (the engine re-reads them).
    var outputRoutesChanged: (() -> Void)? { get set }
    /// Main thread, at every engine apply: the outputs whose aux exists, and the song's auxes
    /// (id, name) the face can offer.
    func outputsRouted(_ outputs: Set<Int>, auxes: [(id: String, name: String)])
}

// MARK: The face's live sound

/// What an effect takes in and what its slot puts out, kept only while a face shows it. The rings
/// are made and dropped on the main thread; the audio thread only tries the lock, so it never
/// waits, and with no face open it finds no rings and does nothing.
final class KitFaceTap: FaceInputTap {
    struct Rings {
        let input: StereoFieldRing
        let output: StereoFieldRing
    }
    private let lock = RealtimeLock()
    private var rings: Rings?
    /// The rate the rings are written at (set in the owner's `prepare`, main thread).
    var sampleRate = 48_000.0
    /// Main thread: the faces showing this effect.
    private var faces = 0

    /// Main thread: a face opens.
    func open() -> Rings {
        faces += 1
        if let rings { return rings }
        let made = Rings(input: StereoFieldRing(), output: StereoFieldRing())
        made.input.startWatching()
        made.output.startWatching()
        lock.withLock { rings = made }
        return made
    }

    /// Main thread: a face closes; the last one drops the rings (released here, never by the audio).
    func close() {
        faces = max(0, faces - 1)
        guard faces == 0 else { return }
        let old = rings
        lock.withLock { rings = nil }
        withExtendedLifetime(old) {}
    }

    /// Audio thread.
    @inline(__always) func writeInput(_ block: StereoBlock) {
        guard lock.tryLock() else { return }
        rings?.input.write(block.left, block.right, frames: block.frames)
        lock.unlock()
    }

    /// Audio thread.
    @inline(__always) func writeOutput(_ block: StereoBlock) {
        guard lock.tryLock() else { return }
        rings?.output.write(block.left, block.right, frames: block.frames)
        lock.unlock()
    }
}

// MARK: Mailbox

final class KitMailbox {
    /// The open face's live sound (UI/SpatialFXFeed.swift).
    let faceTap = KitFaceTap()
    let count: Int
    private let lock = RealtimeLock()
    // Main side (under the lock).
    private let pending: UnsafeMutablePointer<Double>
    private var version: UInt64 = 1
    private let pendingMask: UnsafeMutablePointer<Bool>
    private var maskVersion: UInt64 = 1
    private var pendingObject: AnyObject?
    private var objectVersion: UInt64 = 0
    private struct HandedObject { let version: UInt64; let object: AnyObject }
    private var retained: [HandedObject] = []
    // A version acknowledged at the next pull, after the preceding take has returned.
    private var completedObjectVersion: UInt64 = 0
    private let shown: UnsafeMutablePointer<Double>
    // Audio side.
    private let base: UnsafeMutablePointer<Double>
    private let effective: UnsafeMutablePointer<Double>
    private let auto: UnsafeMutablePointer<Double>
    private let mask: UnsafeMutablePointer<Bool>
    /// What the DSP hears: `effective` after each knob's glide (`advance`).
    private let played: UnsafeMutablePointer<Double>
    private let glides: UnsafeMutablePointer<SmoothedValue>
    private let travel: UnsafeMutablePointer<KitTravel>
    /// The target each glide was last set to (a new `effective` value starts a glide).
    private let aimed: UnsafeMutablePointer<Double>
    /// True while any knob is still gliding.
    private(set) var moving = false
    /// Set by `prepareGlide` and `skipGlide`: the next block takes every value at once (what is
    /// there when the sound starts, a lane's value at the playhead after a seek, is not glided to).
    private var fresh = true
    private var seen: UInt64 = 0
    private var maskSeen: UInt64 = 0
    private var objectSeen: UInt64 = 0
    private var dirty = true
    private var automationReadoutDirty = false
    /// The newest sound out (for the face's spectrum).
    let scope = KitScopeRing()
    /// Written by the audio thread, read by faces (no lock: one word).
    var readout: Float = 0
    var gainReduction: Float = 0
    /// Numbers the DSP writes after each block for its face (gain reductions, playheads…).
    static let meterCount = 64
    let meters: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: KitMailbox.meterCount)
        p.initialize(repeating: 0, count: KitMailbox.meterCount)
        return p
    }()
    /// Notes played from the face (drum pads, the face's keys): main → audio, packed
    /// status | d1 << 8 | d2 << 16, at most `auditionCapacity` per block.
    static let auditionCapacity = 32
    private let auditionQueue: UnsafeMutablePointer<UInt32> = .allocate(capacity: KitMailbox.auditionCapacity)
    private var auditionCount = 0

    /// Main thread: play a MIDI message from the face (dropped when 32 are already waiting).
    func audition(_ status: UInt8, _ d1: UInt8, _ d2: UInt8) {
        lock.withLock {
            guard auditionCount < KitMailbox.auditionCapacity else { return }
            auditionQueue[auditionCount] = UInt32(status) | UInt32(d1) << 8 | UInt32(d2) << 16
            auditionCount += 1
        }
    }

    /// Audio thread: the face's waiting notes (they wait a block when the lock is busy).
    @inline(__always) func drainAudition(_ play: (UInt8, UInt8, UInt8) -> Void) {
        guard lock.tryLock() else { return }
        for i in 0..<auditionCount {
            let m = auditionQueue[i]
            play(UInt8(m & 0xFF), UInt8(m >> 8 & 0xFF), UInt8(m >> 16 & 0xFF))
        }
        auditionCount = 0
        lock.unlock()
    }

    /// Main thread: a copy of the meters.
    func readMeters() -> [Float] { Array(UnsafeBufferPointer(start: meters, count: KitMailbox.meterCount)) }

    init(values: [Double]) {
        count = values.count
        pending = .allocate(capacity: max(count, 1)); pending.initialize(repeating: 0, count: max(count, 1))
        base = .allocate(capacity: max(count, 1)); base.initialize(repeating: 0, count: max(count, 1))
        effective = .allocate(capacity: max(count, 1)); effective.initialize(repeating: 0, count: max(count, 1))
        auto = .allocate(capacity: max(count, 1)); auto.initialize(repeating: .nan, count: max(count, 1))
        shown = .allocate(capacity: max(count, 1)); shown.initialize(repeating: .nan, count: max(count, 1))
        pendingMask = .allocate(capacity: max(count, 1)); pendingMask.initialize(repeating: false, count: max(count, 1))
        mask = .allocate(capacity: max(count, 1)); mask.initialize(repeating: false, count: max(count, 1))
        played = .allocate(capacity: max(count, 1)); played.initialize(repeating: 0, count: max(count, 1))
        aimed = .allocate(capacity: max(count, 1)); aimed.initialize(repeating: 0, count: max(count, 1))
        glides = .allocate(capacity: max(count, 1)); glides.initialize(repeating: SmoothedValue(0), count: max(count, 1))
        travel = .allocate(capacity: max(count, 1)); travel.initialize(repeating: KitTravel(), count: max(count, 1))
        for i in 0..<count { pending[i] = values[i]; base[i] = values[i]; effective[i] = values[i]; played[i] = values[i]; aimed[i] = values[i] }
    }

    /// Main thread, from the host's `prepare`: every continuous knob glides on its travel for
    /// `ControlGlide.seconds` (1.5 ms; a frequency in octaves, a time in ratios); switches, steps
    /// and counts change at once. Without this call (the self-tests' bare mailboxes) every value
    /// changes at the block it arrives in.
    func prepareGlide(_ index: KitIndex, sampleRate: Double) {
        for i in 0..<min(count, index.count) {
            let s = index.params[i].spec
            travel[i] = KitTravel(s)
            glides[i] = SmoothedValue(travel[i].unit(effective[i]))
            glides[i].configure(smoothingSeconds: s.isSwitch ? 0 : s.smoothingSeconds, sampleRate: sampleRate)
            played[i] = effective[i]; aimed[i] = effective[i]
        }
        moving = false; fresh = true
    }

    deinit {
        pending.deallocate(); base.deallocate(); effective.deallocate(); auto.deallocate()
        shown.deallocate(); pendingMask.deallocate(); mask.deallocate(); meters.deallocate()
        played.deallocate(); aimed.deallocate(); glides.deallocate(); travel.deallocate()
        auditionQueue.deallocate()
    }

    /// Main thread: the face's values.
    func publish(_ values: [Double]) {
        lock.withLock {
            for i in 0..<min(count, values.count) { pending[i] = values[i] }
            version &+= 1
        }
    }

    /// Main thread only: some parameter has an automation lane (the face polls only then).
    private(set) var anyAutomated = false

    /// Main thread: which parameters have automation lanes.
    func setAutomated(_ on: [Bool]) {
        anyAutomated = on.prefix(count).contains(true)
        lock.withLock {
            for i in 0..<min(count, on.count) { pendingMask[i] = on[i] }
            maskVersion &+= 1
        }
    }

    /// Main thread: retain the last completed handoff, any in-flight handoff, and the newest
    /// pending object. A fixed history could discard the DSP's source during a burst of edits,
    /// making its next swap free large buffers on the audio thread. Unseen requests can go now.
    func hand(_ object: AnyObject) {
        let versions = lock.withLock {
            pendingObject = object
            objectVersion &+= 1
            return (objectVersion, objectSeen, completedObjectVersion)
        }
        retained.append(HandedObject(version: versions.0, object: object))
        retained.removeAll { $0.version != versions.0 && $0.version != versions.1 && $0.version != versions.2 }
    }

    /// Main thread: the automated values the audio is running with (NaN = not automated).
    func automatedNow() -> [Double] {
        lock.withLock { Array(UnsafeBufferPointer(start: shown, count: count)) }
    }

    /// Audio thread, start of each block: new values / mask / object when there are any.
    @inline(__always) func pull(_ take: (AnyObject) -> Void) -> KitValues {
        var object: AnyObject? = nil
        if lock.tryLock() {
            completedObjectVersion = objectSeen
            if version != seen {
                for i in 0..<count { base[i] = pending[i] }
                seen = version
                dirty = true
            }
            if maskVersion != maskSeen {
                for i in 0..<count {
                    mask[i] = pendingMask[i]
                    if !mask[i] { auto[i] = .nan }
                }
                automationReadoutDirty = true
                maskSeen = maskVersion
                dirty = true
            }
            if objectVersion != objectSeen {
                object = pendingObject
                objectSeen = objectVersion
            }
            if automationReadoutDirty {
                for i in 0..<count { shown[i] = mask[i] ? auto[i] : .nan }
                automationReadoutDirty = false
            }
            lock.unlock()
        }
        if let object { take(object) }
        if dirty {
            dirty = false
            for i in 0..<count {
                let e = mask[i] && !auto[i].isNaN ? auto[i] : base[i]
                effective[i] = e
                guard e != aimed[i] else { continue }
                aimed[i] = e
                glides[i].set(travel[i].unit(e))
                if fresh { glides[i].snap() }
                if glides[i].isSettled { played[i] = e } else { moving = true }
            }
        }
        fresh = false
        return KitValues(base: UnsafePointer(played))
    }

    /// Audio thread, after `pull`: the values the knobs are gliding to. A note takes these when it
    /// starts (its tuning, envelope times, velocity response), so a note played as a knob or lane
    /// moves starts at the new setting, not part-way through the 1.5 ms glide.
    var targets: KitValues { KitValues(base: UnsafePointer(effective)) }

    /// Audio thread, before each slice while `moving`: every gliding knob moves `frames` on.
    /// The hosts render in `KitMailbox.sliceFrames` slices while anything glides, so a knob is
    /// heard within the glide time at any buffer size, as `ModuleBase` does for the 500-series.
    @inline(__always) func advance(frames: Int) {
        guard moving else { return }
        var still = false
        for i in 0..<count where !glides[i].isSettled {
            glides[i].advance(frames: frames)
            if glides[i].isSettled { played[i] = aimed[i] } else { played[i] = travel[i].value(glides[i].current); still = true }
        }
        moving = still
    }

    /// Audio thread (a reset): every glide jumps to its target.
    func skipGlide() {
        for i in 0..<count where !glides[i].isSettled { glides[i].snap(); played[i] = aimed[i] }
        moving = false; fresh = true
    }

    static let sliceFrames = 16  // as ModuleBase.sliceFrames

    /// Audio thread: an automation lane's value (already in the parameter's units).
    @inline(__always) func setAutomated(index i: Int, _ value: Double) {
        guard i >= 0, i < count, value.isFinite, auto[i] != value else { return }
        auto[i] = value
        automationReadoutDirty = true
        dirty = true
    }
}

/// A kit knob's range and taper, unpacked for the audio thread.
struct KitTravel {
    var lo = 0.0, hi = 1.0, log = false
    init() {}
    init(_ s: ParameterSpec) {
        log = s.taper == .logarithmic
        lo = log ? max(s.minimum, 1e-6) : s.minimum
        hi = log ? max(s.maximum, lo * 1.000001) : max(s.maximum, s.minimum)
    }
    @inline(__always) func unit(_ v: Double) -> Double {
        guard hi > lo else { return 0 }
        let c = min(max(v, lo), hi)
        return log ? Foundation.log(c / lo) / Foundation.log(hi / lo) : (c - lo) / (hi - lo)
    }
    @inline(__always) func value(_ u: Float) -> Double {
        let x = min(max(Double(u), 0), 1)
        return log ? lo * pow(hi / lo, x) : lo + x * (hi - lo)
    }
}

// MARK: The engine-facing wrappers

/// A kit effect that takes a sidechain key (WIRETAP's carrier). The processor hands it the key
/// for each slice it processes (offset with the slice), right before `process`; nil = no key.
protocol KitSidechainDSP: AnyObject {
    var acceptsSidechain: Bool { get }
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int)
}

extension KitSidechainDSP { var acceptsSidechain: Bool { true } }

/// A kit effect that listens to the track's notes (PULSE's MIDI trigger). The processor hands it
/// each note-on of the block, at its place in the slice about to be processed, before `process`.
protocol KitNoteTriggerDSP: AnyObject {
    func noteOn(sampleOffset: Int, note: UInt8, velocity: UInt8)
}

/// A kit effect as a rack processor.
final class KitEffectProcessor: AudioProcessor, SidechainReceiver, NoteListeningProcessor {
    let typeID: String
    let dsp: KitEffectDSP
    let mailbox: KitMailbox
    private let index: KitIndex
    private var peakL: Float = 0, peakR: Float = 0
    /// The DSP when it takes a sidechain key (found once, never on the audio thread).
    private let keyed: KitSidechainDSP?
    private var keyL: UnsafePointer<Float>?, keyR: UnsafePointer<Float>?
    private var keyFrames = 0
    /// The DSP when it listens to notes, and this block's note-ons (offset, note, velocity).
    let noteTarget: KitNoteTriggerDSP?
    private let notes = UnsafeMutablePointer<(Int32, UInt8, UInt8)>.allocate(capacity: 64)
    private var noteCount = 0
    /// The output's L, R pairs for a face's stereo field (STEREO SPREAD, FINISHER); nil for every
    /// other effect. The engine hands every instance of one slot the same ring (`shareStereoField`),
    /// so a face that is open while its plug-in is made again (a sample-rate change, a track's
    /// plug-ins unloaded and loaded) keeps receiving the new instance's sound.
    private(set) var stereoField: StereoFieldRing?

    init(typeID: String, index: KitIndex, dsp: KitEffectDSP, mailbox: KitMailbox, stereoField: Bool = false) {
        self.typeID = typeID
        self.index = index
        self.dsp = dsp
        self.mailbox = mailbox
        self.stereoField = stereoField ? StereoFieldRing() : nil
        keyed = dsp as? KitSidechainDSP
        noteTarget = dsp as? KitNoteTriggerDSP
        notes.initialize(repeating: (0, 0, 0), count: 64)
    }
    deinit { notes.deallocate() }

    var acceptsSidechain: Bool { keyed?.acceptsSidechain == true }
    var listensToNotes: Bool { noteTarget != nil }

    /// Audio thread, before `process`: a note-on of the coming block (the engine's MIDI out).
    func noteOn(sampleOffset: Int, note: UInt8, velocity: UInt8) {
        guard noteTarget != nil, velocity > 0, noteCount < 64 else { return }
        notes[noteCount] = (Int32(max(0, sampleOffset)), note, velocity); noteCount += 1
    }

    /// The note-ons inside the slice `offset ..< offset + frames`, moved to the slice's start.
    @inline(__always) private func feedNotes(_ offset: Int, _ frames: Int, last: Bool) {
        guard let target = noteTarget, noteCount > 0 else { return }
        for k in 0..<noteCount {
            let at = Int(notes[k].0)
            if at >= offset && (at < offset + frames || last) {
                target.noteOn(sampleOffset: min(at - offset, frames - 1), note: notes[k].1, velocity: notes[k].2)
            }
        }
    }

    /// Engine/Sidechain.swift: the key for the coming block (only slots with a sidechain source get one).
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        keyL = left; keyR = right; keyFrames = left == nil ? 0 : frames
    }

    /// The key from `offset` on, for the slice about to be processed.
    @inline(__always) private func feedKey(_ offset: Int) {
        guard let keyed else { return }
        if let l = keyL, let r = keyR {
            let at = min(offset, keyFrames)
            keyed.setSidechain(left: l + at, right: r + at, frames: keyFrames - at)
        } else {
            keyed.setSidechain(left: nil, right: nil, frames: 0)
        }
    }

    var latencySamples: Int { dsp.latencySamples }
    var silentTailSeconds: Double { dsp.silentTailSeconds }
    /// A stock test oscillator creates sound even on a silent channel. Hardware I/O
    /// can return live sound without a DAW input. Both must never be slept just
    /// because their input was previously silent. All other Kit effects keep
    /// their original sleep policy.
    var sleepsWhenSilent: Bool {
        // A plug-in following the track's notes keeps its place through silence (PULSE's MIDI trigger).
        typeID != "danger.studiotestoscillator" && typeID != "danger.studioio" && noteTarget == nil
    }
    var staysAwakeWhilePlaying: Bool {
        typeID == "danger.studiotestoscillator" || typeID == "danger.studioio"
    }
    func prepare(sampleRate: Double, maximumFrames: Int) {
        dsp.prepare(sampleRate: sampleRate, maximumFrames: maximumFrames)
        mailbox.prepareGlide(index, sampleRate: sampleRate)
    }
    func reset() { mailbox.skipGlide(); dsp.reset() }

    func setParameter(_ id: ParameterID, value: Double) {
        guard let i = index.lookup(id.rawValue) else { return }
        mailbox.setAutomated(index: i, index.params[i].spec.clamped(value))
    }

    func process(_ block: StereoBlock) {
        mailbox.faceTap.writeInput(block)
        let dsp = self.dsp
        let v = mailbox.pull { dsp.take($0) }
        if mailbox.moving {
            // A knob is gliding: short slices, each with the glide moved on (see `advance`).
            var done = 0
            while done < block.frames {
                let n = mailbox.moving ? min(KitMailbox.sliceFrames, block.frames - done) : block.frames - done
                mailbox.advance(frames: n)
                feedKey(done)
                feedNotes(done, n, last: done + n >= block.frames)
                dsp.process(StereoBlock(left: block.left + done, right: block.right + done, frames: n), v)
                done += n
            }
        } else {
            feedKey(0)
            feedNotes(0, block.frames, last: true)
            dsp.process(block, v)
        }
        keyL = nil; keyR = nil; keyFrames = 0; noteCount = 0
        mailbox.scope.write(block.left, block.right, frames: block.frames)
        var pl: Float = 0, pr: Float = 0
        for i in 0..<block.frames { pl = max(pl, abs(block.left[i])); pr = max(pr, abs(block.right[i])) }
        peakL = pl; peakR = pr
        mailbox.readout = dsp.readout
        mailbox.gainReduction = dsp.gainReductionDB
        dsp.meter(mailbox.meters)
    }

    /// Main thread, before the processor is in any graph: write into `ring` (the slot's ring the
    /// engine keeps for its whole life) instead of a ring of its own.
    func shareStereoField(_ ring: StereoFieldRing) {
        if stereoField != nil { stereoField = ring }
    }

    func observeSlotOutput(_ block: StereoBlock) {
        stereoField?.write(block.left, block.right, frames: block.frames)
        mailbox.faceTap.writeOutput(block)
        if let pitch = dsp as? PitchLineDSP { pitch.observeOutput(block, meters: mailbox.meters) }
    }

    func publishTelemetry(into slot: inout ModuleTelemetry) {
        slot.peakLeft = peakL
        slot.peakRight = peakR
        // Kit dynamics report reduction as a negative gain (−6 = 6 dB pulled down); the
        // telemetry's convention is positive dB of reduction, as every GR meter reads it.
        slot.gainReductionDecibels = max(0, -dsp.gainReductionDB)
        slot.readout = dsp.readout
    }
}

/// Audio thread: the song is playing (set by the engine each block, beside
/// `SlotNode.transportPlaying`). Kit instruments never rest while it is.
enum KitTransport {
    static var playing = false
}

/// A kit instrument as the engine drives it.
final class KitSynthHost: StockInstrument, StockAutomatedInstrument, StockMultiOutput {
    let dsp: KitSynthDSP
    let mailbox: KitMailbox
    private let index: KitIndex
    /// The DSP's extra outputs, when it has any (found once, never on the audio thread).
    private let aux: KitAuxOutputs?
    private var panic = false
    /// Sleep: frames in a row with no MIDI and silent output; after two seconds with the song
    /// stopped the instrument is skipped (its output is silence) until the next MIDI message,
    /// face note or play.
    private(set) var quietFrames = 0
    private var sleepAfter = 96_000
    var isAsleep: Bool { quietFrames >= sleepAfter }

    init(index: KitIndex, dsp: KitSynthDSP, mailbox: KitMailbox) {
        self.index = index
        self.dsp = dsp
        self.mailbox = mailbox
        aux = dsp as? KitAuxOutputs
    }

    var auxOutputCount: Int { aux?.auxCount ?? 0 }
    func auxOutput(_ i: Int) -> (left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        guard let aux, i >= 0, i < aux.auxCount else { preconditionFailure("no extra output \(i)") }
        return (aux.auxLeft(i), aux.auxRight(i))
    }

    func prepare(sampleRate: Double, maximumFrames: Int, clock: HostClockBox) {
        dsp.prepare(sampleRate: sampleRate, maximumFrames: maximumFrames, clock: clock)
        mailbox.prepareGlide(index, sampleRate: sampleRate)
        sleepAfter = Int(sampleRate * 2)
        quietFrames = 0
    }

    func render(_ block: StereoBlock, midi: UnsafePointer<AUv3Unit.MIDIEventBytes>, midiCount: Int) {
        let n = block.frames
        for i in 0..<n { block.left[i] = 0; block.right[i] = 0 }
        if let aux {
            for k in 0..<aux.auxCount { VectorOps.clear(aux.auxLeft(k), count: n); VectorOps.clear(aux.auxRight(k), count: n) }
        }
        let dsp = self.dsp
        let v = mailbox.pull { dsp.take($0) }, notes = mailbox.targets
        if panic { panic = false; dsp.allNotesOff() }
        var heard = midiCount > 0
        mailbox.drainAudition { heard = true; dsp.midi(KitMIDI.decode(status: $0, $1, $2), notes) }
        // Asleep: nothing played and nothing sounding for two seconds while the song is stopped;
        // the block stays silent. While the song plays an instrument always renders, so one that
        // plays by itself with the transport never misses a beat.
        if !heard && !KitTransport.playing && quietFrames >= sleepAfter { return }
        var done = 0, e = 0
        while done < n {
            while e < midiCount && Int(max(0, midi[e].sampleOffset)) <= done {
                let m = midi[e]
                if m.length > 0 { dsp.midi(KitMIDI.decode(event: m), notes) }
                e += 1
            }
            var next = e < midiCount ? min(n, max(done + 1, Int(midi[e].sampleOffset))) : n
            // A knob is gliding: short slices, each with the glide moved on (see `advance`).
            if mailbox.moving { next = min(next, done + KitMailbox.sliceFrames); mailbox.advance(frames: next - done) }
            dsp.render(block.left, block.right, from: done, to: next, v)
            done = next
        }
        while e < midiCount {
            let m = midi[e]
            if m.length > 0 { dsp.midi(KitMIDI.decode(event: m), notes) }
            e += 1
        }
        mailbox.scope.write(block.left, block.right, frames: n)
        dsp.meter(mailbox.meters)
        let floor: Float = 1e-6
        var silent = VectorOps.isSilent(block.left, block.right, count: n, floor: floor)
        if silent, let aux {
            for k in 0..<aux.auxCount where !VectorOps.isSilent(aux.auxLeft(k), aux.auxRight(k), count: n, floor: floor) { silent = false; break }
        }
        if !heard && silent {
            quietFrames = min(quietFrames + n, Int.max / 2)
        } else {
            quietFrames = 0
        }
    }

    func allNotesOff() { dsp.allNotesOff() }

    func setAutomatedValue(_ id: String, _ value: Double) {
        guard let i = index.lookup(id) else { return }
        mailbox.setAutomated(index: i, index.params[i].spec.clamped(value))
    }
}



extension KitMIDI {
    static func decode(event e: AUv3Unit.MIDIEventBytes) -> KitMIDI {
        switch e.b0 & 0xF0 {
        case 0x90 where e.b2 > 0:
            return .noteOn(note: e.stockKey, velocity: Float(e.velocityUnit * 127), pitchOffset: Float(e.pitchAttributeOffset))
        case 0x80, 0x90: return .noteOff(note: e.stockKey)
        case 0xB0 where e.ump != nil && (e.b1 == 120 || e.b1 == 123): return .channelOff(address: e.stockKey >> 7, hard: e.b1 == 120)
        case 0xB0: return .controller(cc: Int(e.b1), value: Float(e.controllerUnit * 127))
        case 0xE0: return .bend(Float(e.bendUnit))
        case 0xD0: return .pressure(Float(e.controllerUnit))
        case 0x60 where e.ump != nil: return .perNoteBend(note: e.stockKey, value: Float(e.bendUnit))
        case 0xA0 where e.ump != nil: return .perNotePressure(note: e.stockKey, value: Float(e.controllerUnit))
        default: return .other
        }
    }
}
