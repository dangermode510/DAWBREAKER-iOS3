// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - OPTICAL's SIDECHAIN BUS SELECT link (bus 1, bus 2)
//
// The hardware joins units through a rear-panel bus that carries the control voltage of their
// timing circuits; the unit asking for the most reduction controls every unit on the bus, and each
// unit's own RATIO turns that voltage into its reduction. No audio crosses the link, and the link
// is not an audio sidechain input (that is a separate thing the plug-in does not have).
//
// Here: one `OpticalLinkDomain` per audio engine (the live graph and its offline renders share an
// engine, so two projects or two engines never meet), and one `OpticalLinkPort` per OPTICAL.
//
// Realtime rules: no locks, no allocation on the audio thread. Each port owns one slot of two
// cells (even and odd render cycles). In cycle k a port writes only its own cell k & 1 and reads
// the other ports' cells (k − 1) & 1, stamped with the cycle that wrote them, so:
//   • the order tracks render in (one core or several, in any order) never changes the result:
//     every unit hears every other unit's control voltage from the previous cycle, deterministic;
//   • a writer and a reader never touch the same cell in one cycle (the engine's block barrier
//     separates cycles), so nothing tears;
//   • a unit that stops writing (bus OFF, switched OUT, powered off, removed, asleep) drops out
//     of the bus on the next cycle on its own: its last cell carries an old stamp.
// The others' value is ramped over 64 frames at each cycle so a slave's gain never steps.
// Tracks holding an OPTICAL never render ahead (Engine/AudioGraph.swift), so every unit is in the
// same cycle.

final class OpticalLinkDomain: @unchecked Sendable {
    static let capacity = 256

    struct Cell {
        var cycle: UInt32
        var bus: Int32
        var cv: Float
    }

    private let cells: UnsafeMutablePointer<Cell>
    /// [0] the render cycle; [1] one past the highest claimed slot.
    private let words: UnsafeMutablePointer<UInt32>
    private var used = [Bool](repeating: false, count: OpticalLinkDomain.capacity)
    private let lock = NSLock()

    init() {
        cells = .allocate(capacity: Self.capacity * 2)
        cells.initialize(repeating: Cell(cycle: .max, bus: 0, cv: 0), count: Self.capacity * 2)
        words = .allocate(capacity: 2)
        words.initialize(repeating: 0, count: 2)
        words[0] = 1
    }
    deinit {
        cells.deinitialize(count: Self.capacity * 2); cells.deallocate()
        words.deinitialize(count: 2); words.deallocate()
    }

    /// Audio thread, once per rendered block, before any track renders.
    @inline(__always) func beginCycle() { words[0] = words[0] == .max - 1 ? 1 : words[0] &+ 1 }
    @inline(__always) var cycle: UInt32 { words[0] }

    /// Main thread (any non-audio thread): a slot for a new unit; nil when every slot is taken
    /// (the unit then runs on its own).
    func claim() -> Int? {
        lock.lock(); defer { lock.unlock() }
        guard let s = used.firstIndex(of: false) else { return nil }
        used[s] = true
        cells[2 * s] = Cell(cycle: .max, bus: 0, cv: 0); cells[2 * s + 1] = Cell(cycle: .max, bus: 0, cv: 0)
        words[1] = max(words[1], UInt32(s + 1))
        return s
    }

    func release(_ s: Int) {
        lock.lock(); defer { lock.unlock() }
        guard s >= 0 && s < Self.capacity else { return }
        used[s] = false
        cells[2 * s] = Cell(cycle: .max, bus: 0, cv: 0); cells[2 * s + 1] = Cell(cycle: .max, bus: 0, cv: 0)
        var top = 0
        for i in 0..<Self.capacity where used[i] { top = i + 1 }
        words[1] = UInt32(top)
    }

    /// Audio thread: this unit's control voltage (dB over threshold) for `cycle`; several slices
    /// in one cycle keep the highest.
    @inline(__always) func publish(slot s: Int, cycle c: UInt32, bus: Int, cv: Float) {
        let p = cells + (2 * s + Int(c & 1))
        if p.pointee.cycle == c && p.pointee.bus == Int32(bus) {
            p.pointee.cv = max(p.pointee.cv, cv)
        } else {
            p.pointee = Cell(cycle: c, bus: Int32(bus), cv: cv)
        }
    }

    /// Audio thread: the highest control voltage the other units on `bus` wrote in cycle `c`.
    @inline(__always) func peerMax(bus: Int, excluding own: Int, cycle c: UInt32) -> Float {
        let top = min(Int(words[1]), Self.capacity), b = Int32(bus), parity = Int(c & 1)
        var m: Float = 0
        for s in 0..<top where s != own {
            let cell = cells[2 * s + parity]
            if cell.cycle == c && cell.bus == b && cell.cv > m { m = cell.cv }
        }
        return m
    }
}

/// One unit's place on the link. `join` / `leave` on the main thread (before the unit is in a
/// graph, or when it is freed); the rest on the audio thread.
final class OpticalLinkPort {
    private var domain: OpticalLinkDomain?
    private var slot = -1
    private var bus = 0
    private var cycle: UInt32 = 0
    private var from: Float = 0, to: Float = 0, current: Float = 0
    private var rampLeft = 0
    static let rampFrames = 64
    private var blockMax: Float = 0
    /// This unit's own voltage is at least the others' (it is the one controlling the bus).
    private(set) var driving = false

    func join(_ d: OpticalLinkDomain) {
        leave()
        guard let s = d.claim() else { return }
        domain = d; slot = s
    }

    func leave() {
        if slot >= 0 { domain?.release(slot) }
        slot = -1; domain = nil
    }
    deinit { leave() }

    var isJoined: Bool { slot >= 0 }

    func reset() { from = 0; to = 0; current = 0; rampLeft = 0; blockMax = 0; driving = false }

    /// Audio thread, before a slice: `bus` 0 = OFF (or not engaged).
    @inline(__always) func begin(bus b: Int) {
        blockMax = 0
        guard b != 0, slot >= 0, let d = domain else {
            bus = 0; from = 0; to = 0; current = 0; rampLeft = 0; driving = false
            return
        }
        if b != bus { bus = b; cycle = 0; current = 0 }
        let c = d.cycle
        if c != cycle {
            cycle = c
            from = current
            to = d.peerMax(bus: bus, excluding: slot, cycle: c == 1 ? .max - 1 : c &- 1)
            rampLeft = Self.rampFrames
        }
    }

    /// Audio thread, per frame: the control voltage this unit obeys.
    @inline(__always) func combine(_ own: Float, frame: Int) -> Float {
        if own > blockMax { blockMax = own }
        guard bus != 0 else { return own }
        if rampLeft > 0 {
            rampLeft -= 1
            current = to + (from - to) * Float(rampLeft) / Float(Self.rampFrames)
        } else {
            current = to
        }
        driving = own >= current
        return max(own, current)
    }

    /// Audio thread, after a slice: publish this unit's voltage for the others' next cycle.
    @inline(__always) func end() {
        guard bus != 0, slot >= 0, let d = domain else { return }
        d.publish(slot: slot, cycle: cycle, bus: bus, cv: blockMax)
    }
}
