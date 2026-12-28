// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import CoreMIDI
import Foundation

// MARK: - MIDI clock out and external clock in (Settings › Project › Synchronization)
//
// OUT  The audio thread works out, for every block, where the 24-per-quarter-note clock ticks
//      fall and stamps each with the host time its audio reaches the output (the block's own
//      timestamp + the frame offset). Start / Stop / Continue and Song Position Pointer go the
//      same way when the transport starts, stops or jumps (a cycle jump included). Events go
//      into a fixed ring (try-lock, no allocation); a sender queue drains it every 2 ms and
//      sends timestamped UMP messages (CoreMIDI converts legacy destinations), to every destination that has Clock on, adding that row's
//      Delay and, with PDC on, the audio output's latency so the clock lines up with what you
//      hear. "DAWBREAKER Virtual Out" is a virtual source other apps can listen to.
//      Pattern mode: Start every time Play is pressed, nothing on a jump. Song Position Pointer
//      mode: SPP + Continue (Start at the clock start), Stop + SPP + Continue on every jump.
//      Clock Start: nothing is sent before that bar position, and SPP counts from it.
//      Clock While Stopped: ticks keep coming at the tempo while the song is stopped (no Start),
//      for hardware arpeggiators, LFOs and delays that run on clock.
// PULSE Sync Pulse: a full-scale pulse per beat division on one audio output, in the same
//      stream as the mix (so no latency to make up), for gear with a pulse sync input.
// IN   Sync Mode › External MIDI Clock: see MIDIClockFollower below.

final class MIDIClockOutput: ObservableObject {
    static let virtualName = "DAWBREAKER Virtual Out"

    /// Destinations shown in Settings (hardware, network sessions, other apps), plus ours.
    @Published private(set) var destinationNames: [String] = []

    private struct Event { var bytes: (UInt8, UInt8, UInt8) = (0, 0, 0); var length = 1; var hostTime: UInt64 = 0 }

    // Ring the audio thread fills and the sender drains.
    private let ringLock = RealtimeLock()
    private var ring = [Event](repeating: Event(), count: 1024)
    private var ringHead = 0, ringCount = 0

    // Audio-thread state.
    private var wasPlaying = false
    private var sentStart = false
    private var lastRun: UInt32 = 0
    private var lastLap: UInt32 = 0

    // Set on the main thread, read on the audio thread (whole words).
    private(set) var enabled = false
    private(set) var songPositionMode = true
    private(set) var startBeat: Double = 0
    private(set) var whileStopped = false
    /// Sync Pulse: pulses per beat and pulse length (seconds); the engine owns its output.
    private(set) var pulsesPerBeat = 2
    private(set) var pulseSeconds = 0.005
    /// Audio thread: frames since the last tick sent while stopped (0 = the next block's first
    /// sample gets one).
    private var idleFrames: Double = 0
    private var pulses = PulseWriter()

    // CoreMIDI (main thread sets up; the sender queue sends).
    private var client = MIDIClientRef()
    private var outPort = MIDIPortRef()
    private var virtualSource = MIDIEndpointRef()
    private struct Target { var endpoint: MIDIEndpointRef; var isVirtual: Bool; var delayHost: Int64; var pdc: Bool }
    private let targetLock = NSLock()
    private var targets: [Target] = []
    private var pdcHost: Int64 = 0
    private let queue = DispatchQueue(label: "DAWBREAKER.midi-clock", qos: .userInteractive)
    private var timer: DispatchSourceTimer?

    static let hostPerSecond: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return 1_000_000_000 * Double(info.denom) / Double(info.numer)
    }()
    static func hostTicks(seconds: Double) -> Int64 { Int64(seconds * hostPerSecond) }

    init(connectHardware: Bool) {
        guard connectHardware else { return }
        let status = MIDIClientCreateWithBlock("DAWBREAKER Clock" as CFString, &client) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshDestinations() }
        }
        if status == noErr {
            MIDIOutputPortCreate(client, "DAWBREAKER Clock Out" as CFString, &outPort)
            MIDISourceCreateWithProtocol(client, MIDIClockOutput.virtualName as CFString, ._2_0, &virtualSource)
        }
        refreshDestinations()
    }

    deinit {
        timer?.cancel()
        if virtualSource != 0 { MIDIEndpointDispose(virtualSource) }
        if outPort != 0 { MIDIPortDispose(outPort) }
        if client != 0 { MIDIClientDispose(client) }
    }

    // MARK: Main thread

    func refreshDestinations() {
        guard client != 0 else { return }
        var names: [String] = []
        for i in 0..<MIDIGetNumberOfDestinations() {
            let e = MIDIGetDestination(i)
            guard e != 0 else { continue }
            names.append(MIDIClockOutput.name(of: e, fallback: "MIDI Out \(i + 1)"))
        }
        names.append(MIDIClockOutput.virtualName)
        if names != destinationNames { destinationNames = names }
        if let last = lastSettings { configure(last.settings, startBeat: last.startBeat, pdcSeconds: last.pdc) }
    }

    private var lastSettings: (settings: ProjectSettings, startBeat: Double, pdc: Double)?

    /// Main thread. Which destinations get clock, the mode, where the clock starts (beats), the
    /// output latency PDC rows add, clock while stopped and the sync pulse.
    func configure(_ settings: ProjectSettings, startBeat: Double, pdcSeconds: Double) {
        let p = settings.syncPulse
        pulsesPerBeat = p.perBeat.rawValue
        pulseSeconds = p.milliseconds / 1000
        whileStopped = settings.clockWhileStopped
        self.startBeat = max(0, startBeat)
        guard client != 0 else { return }
        let destinations = settings.clockDestinations, mode = settings.clockMode
        lastSettings = (settings, startBeat, pdcSeconds)
        var list: [Target] = []
        for i in 0..<MIDIGetNumberOfDestinations() {
            let e = MIDIGetDestination(i)
            guard e != 0, let d = destinations[MIDIClockOutput.name(of: e, fallback: "MIDI Out \(i + 1)")], d.clock else { continue }
            list.append(Target(endpoint: e, isVirtual: false, delayHost: MIDIClockOutput.hostTicks(seconds: d.delayMilliseconds / 1000), pdc: d.pdc))
        }
        if virtualSource != 0, let d = destinations[MIDIClockOutput.virtualName], d.clock {
            list.append(Target(endpoint: virtualSource, isVirtual: true, delayHost: MIDIClockOutput.hostTicks(seconds: d.delayMilliseconds / 1000), pdc: d.pdc))
        }
        targetLock.lock()
        targets = list
        pdcHost = MIDIClockOutput.hostTicks(seconds: max(0, pdcSeconds))
        targetLock.unlock()
        songPositionMode = mode == .songPositionPointer
        let on = !list.isEmpty
        if on && timer == nil {
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now(), repeating: .milliseconds(2), leeway: .microseconds(500))
            t.setEventHandler { [weak self] in self?.sendPending() }
            t.resume()
            timer = t
        } else if !on, let t = timer {
            t.cancel()
            timer = nil
        }
        enabled = on
    }

    static func name(of endpoint: MIDIEndpointRef, fallback: String) -> String {
        var unmanaged: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &unmanaged) == noErr, let unmanaged {
            return unmanaged.takeRetainedValue() as String
        }
        return fallback
    }

    // MARK: Audio thread

    @inline(__always) private func push(_ b0: UInt8, _ b1: UInt8 = 0, _ b2: UInt8 = 0, length: Int = 1, at host: UInt64) {
        guard ringLock.tryLock() else { return }
        if ringCount < ring.count {
            ring[(ringHead + ringCount) % ring.count] = Event(bytes: (b0, b1, b2), length: length, hostTime: host)
            ringCount += 1
        }
        ringLock.unlock()
    }

    /// Audio thread, once per rendered sub-block, before the transport advances.
    /// A jump is a new transport run (locate, start) or cycle lap; the playhead's small moves
    /// under an external clock and a tempo change (which rescales the frame) are not.
    @inline(__always) func audioBlock(hostTime: UInt64, frames: Int, sampleRate: Double, tempo: Double, positionFrames: Int64, playing: Bool,
                                      run: UInt32, lap: UInt32) {
        guard enabled, sampleRate > 0, tempo > 0 else { wasPlaying = playing; idleFrames = 0; return }
        let hostPerFrame = MIDIClockOutput.hostPerSecond / sampleRate
        func host(_ frame: Double) -> UInt64 { hostTime &+ UInt64(max(0, frame) * hostPerFrame) }
        let framesPerBeat = sampleRate * 60 / tempo
        let framesPerTick = framesPerBeat / 24
        guard playing else {
            if wasPlaying && sentStart { push(0xFC, at: hostTime); idleFrames = 0 }
            wasPlaying = false
            sentStart = false
            if whileStopped {
                // Free-running ticks at the tempo; Play then sends Start and the song's own grid.
                ClockGrid.freeRun(phase: &idleFrames, spacing: framesPerTick, frames: frames) { at in push(0xF8, at: host(at)) }
            }
            return
        }
        let startFrame = startBeat * framesPerBeat
        let pos = Double(positionFrames)
        let jumped = wasPlaying && (run != lastRun || lap != lastLap)
        if !wasPlaying || jumped {
            if songPositionMode {
                if sentStart { push(0xFC, at: hostTime) }
                sentStart = false
                if pos >= startFrame - 0.5 {
                    let sixteenths = Int(((pos - startFrame) / framesPerBeat * 4).rounded(.down))
                    if sixteenths <= 0 {
                        push(0xFA, at: hostTime)
                    } else {
                        let v = min(sixteenths, 16383)
                        push(0xF2, UInt8(v & 0x7F), UInt8((v >> 7) & 0x7F), length: 3, at: hostTime)
                        push(0xFB, at: hostTime)
                    }
                    sentStart = true
                }
            } else if !wasPlaying {
                sentStart = false
                if pos >= startFrame - 0.5 { push(0xFA, at: hostTime); sentStart = true }
            }
        }
        let end = pos + Double(frames)
        if !sentStart && startFrame >= pos && startFrame < end {
            push(0xFA, at: host(startFrame - pos))
            sentStart = true
        }
        if sentStart {
            ClockGrid.forEach(origin: startFrame, spacing: framesPerTick, position: pos, frames: frames) { at in
                push(0xF8, at: host(at))
            }
        }
        wasPlaying = true
        lastRun = run
        lastLap = lap
    }

    /// Audio thread, once per rendered sub-block. Writes the sync pulse into `out` (`frames`
    /// samples) when Sync Pulse is on; `heardFrame` = the song frame heard at the first sample
    /// (the playhead less the mix's delay compensation). Pulses start at the Clock Start.
    @inline(__always) func renderPulse(into out: UnsafeMutablePointer<Float>, frames: Int, sampleRate: Double, tempo: Double,
                                       heardFrame: Int64, playing: Bool) {
        guard sampleRate > 0, tempo > 0 else { return }
        let framesPerBeat = sampleRate * 60 / tempo
        pulses.write(out, frames: frames, playing: playing, origin: startBeat * framesPerBeat,
                     spacing: framesPerBeat / Double(max(1, pulsesPerBeat)), position: Double(heardFrame),
                     pulseFrames: Int(pulseSeconds * sampleRate))
    }

    // MARK: Sender queue

    private func sendPending() {
        var events: [Event] = []
        ringLock.lock()
        while ringCount > 0 {
            events.append(ring[ringHead])
            ringHead = (ringHead + 1) % ring.count
            ringCount -= 1
        }
        ringLock.unlock()
        guard !events.isEmpty else { return }
        targetLock.lock()
        let list = targets
        let pdc = pdcHost
        targetLock.unlock()
        let now = Int64(mach_absolute_time())
        var storage = [UInt8](repeating: 0, count: 2048)
        for t in list {
            // At most 64 events per packet list (each packet is ~14 bytes), so it never fills.
            var from = 0
            while from < events.count {
                let chunk = events[from..<min(events.count, from + 64)]
                from += chunk.count
                storage.withUnsafeMutableBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    let packets = base.assumingMemoryBound(to: MIDIEventList.self)
                    var packet = MIDIEventListInit(packets, ._2_0)
                    for e in chunk {
                        var stamp = Int64(bitPattern: e.hostTime) + t.delayHost + (t.pdc ? pdc : 0)
                        if stamp < now { stamp = 0 }   // late: send now
                        // System Real Time and Song Position are type 1 UMP, shared by MIDI1/2.
                        var word = MIDIUMPApple.legacyWord(e.bytes.0, e.bytes.1, e.bytes.2)
                        packet = withUnsafePointer(to: &word) { w in
                            MIDIEventListAdd(packets, raw.count, packet, MIDITimeStamp(stamp), 1, w)
                        }
                    }
                    if t.isVirtual { MIDIReceivedEventList(t.endpoint, packets) }
                    else { MIDISendEventList(outPort, t.endpoint, packets) }
                }
            }
        }
    }
}

/// Sync Mode › External MIDI Clock: the song plays, stops and keeps time with incoming clock.
///
/// The MIDI thread logs every tick (ClockTickLog, Model/ClockSync.swift) and keeps a small state
/// the audio thread copies once a block (`read`, try-lock): the audio thread starts the song on
/// the first tick of a run and keeps the playhead on the clock (AudioEngine.followExternalClock).
/// The screen hears Start / Continue / Stop / Song Position and tempo changes on the main thread.
final class MIDIClockFollower {
    /// Main thread callbacks (set by the session).
    var onStart: (() -> Void)?
    var onStop: (() -> Void)?
    var onSongPosition: (() -> Void)?
    var onTempo: ((Double) -> Void)?

    /// Main thread writes; the MIDI and audio threads read (whole words).
    var active = false
    /// How far ahead of now the song is heard: the output latency plus the Offset setting.
    var leadSeconds: Double = 0

    private let lock = RealtimeLock()
    private var log = ClockTickLog()
    private var state = ClockFollowState()
    // MIDI thread only.
    private var lastReport: Double = 0
    private var reportedTempo: Double = 0
    private var stoppedBeat: Double = 0
    private var runTicks = 0

    /// A reported tempo has to move at least this far (BPM) before the song tempo follows; the
    /// playhead lock takes up anything smaller.
    static let tempoStep = 0.05

    static func seconds(hostTime: UInt64) -> Double { Double(hostTime) / MIDIClockOutput.hostPerSecond }

    /// MIDI thread. A system realtime / common message from any input.
    func handle(status: UInt8, data1: UInt8, data2: UInt8, timeStamp: UInt64) {
        guard active else { return }
        let t = MIDIClockFollower.seconds(hostTime: timeStamp != 0 ? timeStamp : mach_absolute_time())
        switch status {
        case 0xF8: tick(at: t)
        case 0xFA, 0xFB:
            // Start: from the song start. Continue: from the last Song Position (or where it stopped).
            lock.lock()
            log.reset()
            state.originBeat = status == 0xFA ? 0 : stoppedBeat
            state.running = true
            state.run &+= 1
            copyLog()
            lock.unlock()
            runTicks = 0
            DispatchQueue.main.async { [weak self] in self?.onStart?() }
        case 0xFC:
            lock.lock()
            if state.running { stoppedBeat = state.originBeat + Double(log.ticks) / 24 }
            state.running = false
            lock.unlock()
            DispatchQueue.main.async { [weak self] in self?.onStop?() }
        case 0xF2:
            let beat = Double(Int(data1) | (Int(data2) << 7)) / 4
            lock.lock()
            stoppedBeat = beat
            if !state.running { state.locateBeat = beat; state.located &+= 1 }
            lock.unlock()
            DispatchQueue.main.async { [weak self] in self?.onSongPosition?() }
        default: break
        }
    }

    private func copyLog() {
        state.ticks = log.ticks
        state.lastSeconds = log.lastSeconds
        state.secondsPerTick = log.secondsPerTick
        state.fitTick = log.fitTick
        state.fitSeconds = log.fitSeconds
    }

    private func tick(at t: Double) {
        lock.lock()
        log.add(seconds: t)
        copyLog()
        let bpm = log.tempo
        let stored = log.stored
        lock.unlock()
        runTicks += 1
        // The first reading after half a beat (a new run may come at a new tempo), then once the
        // fit holds two beats, at most once a second and only when it moved by `tempoStep`.
        let first = reportedTempo == 0 || runTicks == 12
        guard bpm >= 20, bpm <= 400, stored >= 12, first || (stored >= 48 && t - lastReport >= 1) else { return }
        guard first || abs(bpm - reportedTempo) >= MIDIClockFollower.tempoStep else { return }
        lastReport = t
        reportedTempo = bpm
        let rounded = (bpm * 100).rounded() / 100
        DispatchQueue.main.async { [weak self] in self?.onTempo?(rounded) }
    }

    /// Audio thread. Copies the clock's state into `into`; keeps the last copy if the MIDI
    /// thread holds the lock this instant.
    @inline(__always) func read(into copy: inout ClockFollowState) {
        guard lock.tryLock() else { return }
        copy = state
        lock.unlock()
    }

    /// The tempo a run of clock intervals (seconds per tick) means. For the self-test.
    static func tempo(secondsPerTick: Double) -> Double { 60 / (secondsPerTick * 24) }
}
