// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import Atomics
#if canImport(Darwin)
import Darwin
#endif

// MARK: - Multi-core rendering (Settings › Audio › General › Use All CPU Cores)
//
// The expensive part of a track is its own: the regions or instrument that make its sound and
// the plug-ins on it. Nothing else reads or writes that track's buffers until it mixes into a
// bus or the master. So each block, GraphSnapshot hands every track's "front" (automation,
// source, plug-ins) to this pool as one task; the audio thread and the workers claim tasks
// one at a time until none are left, then the audio thread does the rest of the mix (sends,
// faders, stack mains, auxes, master) in the usual order. The sound is identical to one core:
// every track runs the same code on the same input and the mix order never changes.
//
// Realtime rules (CODE_GUIDE rule 1): no allocation and no locks on the audio thread. A
// task is claimed with one compare-and-swap on a word that carries the block's generation,
// so a worker that wakes late can never run a task of a block that has already finished.
// The audio thread only waits for tasks already running (busy-wait, they are realtime too).
// The workers are time-constraint (realtime) threads, sized to the I/O buffer, and each joins
// the audio device's workgroup (Apple's os_workgroup, `setWorkgroup`, called through
// Engine/RealtimeCalls.swift because Swift is not given those calls): the system then knows
// they work to the device's deadline and keeps them on the performance cores with it, instead
// of treating them as unrelated threads that may land on the efficiency cores. Workers past
// the workgroup's recommended thread count stay asleep.

/// One block's inputs every track front needs. Plain values and pointers (no references), so
/// copying it on the audio thread never retains or releases anything.
struct TrackBlockArgs {
    var frames: Int
    var playing: Bool
    var host: HostTiming
    var positionFrames: Int64
    var midi: UnsafePointer<AUv3Unit.MIDIEventBytes>
    var midiCount: Int
    var midiTarget: UUID?
    var inputL: UnsafePointer<Float>
    var inputR: UnsafePointer<Float>
    var capture: CaptureTap?
    var monitorInput: Bool
    /// Render-ahead may serve and take tracks this block (live playback with its workers).
    var aheadOn = false

    /// The same block from `k` frames in: the rest after a render-ahead buffer ran short.
    /// Live MIDI is left out (a track with live notes never renders ahead).
    func advanced(by k: Int) -> TrackBlockArgs {
        guard k > 0 else { return self }
        var b = self
        b.frames -= k
        b.midiCount = 0
        b.inputL += k
        b.inputR += k
        b.host.clock += Int64(k)
        if playing {
            b.positionFrames += Int64(k)
            b.host.frame = b.positionFrames
            b.host.beat = Double(b.positionFrames) / host.sampleRate * host.tempo / 60
        }
        return b
    }
}

final class RenderWorkers {
    /// Worker threads (the audio thread works too): one fewer than the cores, at most 5 (more
    /// would mostly land on the efficiency cores, where a late task holds up the block).
    let workerCount: Int
    /// Packed claim word: generation (bits 32…62) | task count (bits 16…31) | next task (bits 0…15).
    private let claim = ManagedAtomic<Int>(0)
    /// Tasks claimed but not finished, plus tasks not yet claimed.
    private let remaining = ManagedAtomic<Int>(0)
    /// One caller at a time (the live engine); anyone else renders on one core.
    private let busy = ManagedAtomic<Bool>(false)
    private let alive = ManagedAtomic<Bool>(true)
    /// DSP meter: the clock ticks the workers spent on tasks since the caller last took them
    /// (`takeWorkerTicks`), added before each task counts as finished.
    private let workerTicks = ManagedAtomic<Int>(0)
    /// DSP meter: how long the caller waited in its last `run` for tasks still running on the
    /// workers (caller's thread only).
    private(set) var lastWaitTicks: UInt64 = 0
    private let wake = DispatchSemaphore(value: 0)
    private var generation = 0
    /// The block in flight. Written by the caller before the claim word is published, read by
    /// a worker only after it has claimed a task of that block (and the block cannot end until
    /// that task is done), so it never changes under a reader. Unowned: the audio thread never
    /// retains or frees a snapshot.
    private unowned(unsafe) var snapshot: GraphSnapshot? = nil
    private var args: TrackBlockArgs? = nil
    private var threads: [Thread] = []
    /// Workers woken per block: `workerCount`, or fewer when the audio workgroup recommends
    /// fewer parallel threads (written on the main thread, read by the caller).
    private let wakeable: ManagedAtomic<Int>
    #if canImport(Darwin)
    private let portsLock = NSLock()
    private var ports: [mach_port_t] = []
    private var bufferSeconds = 256.0 / 48_000      // under portsLock
    /// The audio device's workgroup (under portsLock) and a counter bumped whenever it changes:
    /// each worker compares the counter (one atomic load per wake) and only then takes the lock
    /// to leave the old group and join the new one, which happens on a route or device change.
    private var workgroup: AudioWorkgroup? = nil
    private let workgroupGeneration = ManagedAtomic<Int>(0)
    #endif

    /// Main thread. `workers` nil = the device's cores − 1.
    init(workers: Int? = nil) {
        let cores = ProcessInfo.processInfo.activeProcessorCount
        workerCount = max(0, min(5, workers ?? (cores - 1)))
        wakeable = ManagedAtomic<Int>(workerCount)
        #if canImport(Darwin)
        RealtimeCalls.prepare()
        #endif
        for k in 0..<workerCount {
            // Strong: the pool lives until its threads have seen `stop()` and returned.
            let t = Thread { self.workerLoop() }
            t.name = "DAWBREAKER render \(k + 1)"
            t.qualityOfService = .userInteractive
            t.stackSize = 512 * 1024
            threads.append(t)
            t.start()
        }
    }

    /// Main thread. Ends the workers (they finish the task they hold first).
    func stop() {
        guard alive.exchange(false, ordering: .acquiringAndReleasing) else { return }
        for _ in threads { wake.signal() }
    }

    /// Main thread. The I/O buffer the workers must keep up with (their realtime deadline).
    func setBuffer(seconds: Double) {
        #if canImport(Darwin)
        portsLock.lock()
        guard seconds > 0, abs(seconds - bufferSeconds) > 1e-6 else { portsLock.unlock(); return }
        bufferSeconds = seconds
        let all = ports
        portsLock.unlock()
        for p in all { RenderWorkers.makeRealtime(port: p, bufferSeconds: seconds) }
        #endif
    }

    #if canImport(Darwin)
    /// Main thread. The audio device's workgroup (`AudioWorkgroup.of(outputUnit:)`), checked about
    /// once a second; nil while the device is stopped. A new or cancelled group makes every
    /// worker leave the old one and join the new one the next time it wakes.
    func setWorkgroup(_ group: AudioWorkgroup?) {
        portsLock.lock()
        let usable = group.flatMap { $0.isCancelled ? nil : $0 }
        let current = workgroup.flatMap { $0.isCancelled ? nil : $0 }
        guard usable?.object !== current?.object || (workgroup != nil && current == nil) else { portsLock.unlock(); return }
        workgroup = usable
        portsLock.unlock()
        // Apple's recommended number of threads working in parallel for this group (the audio
        // thread is one of them); 0 or less means no advice.
        var helpers = workerCount
        if let usable {
            let recommended = usable.maxParallelThreads
            if recommended > 0 { helpers = max(0, min(workerCount, recommended - 1)) }
        }
        wakeable.store(helpers, ordering: .relaxed)
        workgroupGeneration.wrappingIncrement(ordering: .releasing)
    }
    #endif

    /// Audio thread (or the stress test's thread). Runs tasks 0..<count of `snap` on the workers
    /// and the calling thread; returns once all have finished. false = nothing ran (no workers,
    /// or another caller holds them): the caller renders those tracks itself.
    func run(_ snap: GraphSnapshot, _ blockArgs: TrackBlockArgs, count: Int) -> Bool {
        lastWaitTicks = 0
        guard count > 1, count < 0xFFFF, workerCount > 0, alive.load(ordering: .relaxed) else { return false }
        guard busy.compareExchange(expected: false, desired: true, ordering: .acquiring).exchanged else { return false }
        snapshot = snap
        args = blockArgs
        generation = generation >= 0x7FFF_FFFF ? 1 : generation + 1
        remaining.store(count, ordering: .relaxed)
        claim.store(generation << 32 | count << 16, ordering: .releasing)
        for _ in 0..<min(wakeable.load(ordering: .relaxed), count - 1) { wake.signal() }
        drain(timed: false, scratch: nil)
        // Everything is claimed; wait for the tasks still running on the workers.
        if remaining.load(ordering: .acquiring) > 0 {
            let waitStart = DSPClock.now()
            var spins = 0
            while remaining.load(ordering: .acquiring) > 0 {
                spins += 1
                if spins & 1023 == 0 { sched_yield() }
            }
            lastWaitTicks = DSPClock.now() &- waitStart
        }
        snapshot = nil
        args = nil
        busy.store(false, ordering: .releasing)
        return true
    }

    /// The caller's thread: the ticks the workers spent on tasks since the last call (the
    /// meter adds them to the caller's own time to get the mix's work on one core).
    func takeWorkerTicks() -> UInt64 {
        UInt64(max(0, workerTicks.exchange(0, ordering: .relaxed)))
    }

    /// Claims and runs tasks of the current block until none are left. `timed` (the workers):
    /// each task's time goes to `workerTicks` before the task counts as finished.
    /// `scratch`: the worker's own (nil = the caller's, the snapshot's).
    private func drain(timed: Bool, scratch: RenderScratch?) {
        while true {
            let word = claim.load(ordering: .acquiring)
            let count = (word >> 16) & 0xFFFF, next = word & 0xFFFF
            guard next < count else { return }
            guard claim.compareExchange(expected: word, desired: word + 1, ordering: .acquiringAndReleasing).exchanged else { continue }
            let started = timed ? DSPClock.now() : 0
            if let snap = snapshot, let a = args { snap.renderTrackFront(task: next, a, scratch: scratch) }
            if timed { workerTicks.wrappingIncrement(by: Int(truncatingIfNeeded: DSPClock.now() &- started), ordering: .relaxed) }
            remaining.wrappingDecrement(ordering: .releasing)
        }
    }

    private func workerLoop() {
        #if canImport(Darwin)
        let port = pthread_mach_thread_np(pthread_self())
        portsLock.lock()
        ports.append(port)
        let seconds = bufferSeconds
        portsLock.unlock()
        RenderWorkers.makeRealtime(port: port, bufferSeconds: seconds)
        #endif
        // This worker's own scratch (Engine/AudioGraph.swift), made before it ever renders.
        let scratch = RenderScratch()
        #if canImport(Darwin)
        let membership = AudioWorkgroup.Membership()
        var joinedGeneration = 0
        #endif
        while true {
            wake.wait()
            guard alive.load(ordering: .acquiring) else { return }
            #if canImport(Darwin)
            let generation = workgroupGeneration.load(ordering: .acquiring)
            if generation != joinedGeneration {
                portsLock.lock()
                let group = workgroup
                portsLock.unlock()
                joinedGeneration = generation
                membership.join(group)
            }
            #endif
            DenormalGuard.flushToZero()
            drain(timed: true, scratch: scratch)
        }
    }

    #if canImport(Darwin)
    /// A time-constraint (realtime) thread: every buffer period it needs up to most of the
    /// period, finished within the period, like the audio device's own thread.
    static func makeRealtime(port: mach_port_t, bufferSeconds: Double) {
        makeRealtime(port: port, periodSeconds: bufferSeconds, computationShare: 0.75)
    }

    /// The same with any period, and the share of it the thread may compute before it must yield.
    static func makeRealtime(port: mach_port_t, periodSeconds: Double, computationShare: Double) {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        guard timebase.numer > 0 else { return }
        let ticksPerSecond = 1e9 * Double(timebase.denom) / Double(timebase.numer)
        let period = UInt32(min(Double(UInt32.max), max(1, periodSeconds * ticksPerSecond)))
        var policy = thread_time_constraint_policy_data_t(period: period,
                                                          computation: max(1, UInt32(Double(period) * computationShare)),
                                                          constraint: period,
                                                          preemptible: 1)
        let count = mach_msg_type_number_t(MemoryLayout<thread_time_constraint_policy_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &policy) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { q in
                thread_policy_set(port, thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), q, count)
            }
        }
    }
    #endif
}
