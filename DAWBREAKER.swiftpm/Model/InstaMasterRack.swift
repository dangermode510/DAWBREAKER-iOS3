// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Where Insta-Master's chain sits on the master
//
// The chain's plug-ins carry the slot name "Insta-Master" (`RackSlot.modulePresetName`), so a
// second press finds them and sets them again in place (same instances, same windows). The
// FINISHER the chain uses is its own, or else the master's last FINISHER (one the user added).
// The master's other Audio FX keep their order: those before the chain stay before it, those
// after it stay after; on a first press they all play before it. The Efx Rack bays are never
// touched. Pure rules; Model/Session+InstaMaster.swift applies them in one undo step.

enum InstaMasterRack {
    static func isChain(_ slot: RackSlot?) -> Bool { slot?.modulePresetName == InstaMasterChain.slotMark }

    /// The Audio FX positions holding a plug-in, in the order they play.
    static func playing(_ rack: Rack) -> [Int] {
        rack.processingOrder.filter { Rack.zone(ofIndex: $0) == .quick && rack.slots.indices.contains($0) && rack.slots[$0] != nil }
    }

    /// The FINISHER the chain uses: the chain's own, else the master's last.
    static func finisherIndex(_ rack: Rack) -> Int? {
        let order = playing(rack)
        let isFinisher = { (i: Int) in rack.slots[i]?.source.internalTypeID == InstaMasterChain.finisher }
        return order.last { isFinisher($0) && isChain(rack.slots[$0]) } ?? order.last(where: isFinisher)
    }

    /// The slots that belong to the chain (its marked plug-ins and its FINISHER).
    static func chainIndices(_ rack: Rack) -> Set<Int> {
        var s = Set(playing(rack).filter { isChain(rack.slots[$0]) })
        if let f = finisherIndex(rack) { s.insert(f) }
        return s
    }

    /// The slot already on the master that the chain's `typeID` stage takes over (nil = a new one).
    static func reusable(_ rack: Rack, typeID: String) -> RackSlot? {
        let chain = chainIndices(rack)
        return playing(rack).lazy.filter { chain.contains($0) }.compactMap { rack.slots[$0] }.first { $0.source.internalTypeID == typeID }
    }

    /// What the chain listens to: the rack with the chain and every plug-in after it bypassed
    /// (Efx Rack bays too, when they play after the Audio FX).
    static func listening(_ rack: Rack) -> Rack {
        var out = rack
        let chain = chainIndices(rack)
        guard let start = rack.processingOrder.firstIndex(where: { chain.contains($0) }) else { return out }
        for i in rack.processingOrder[start...] where out.slots.indices.contains(i) && out.slots[i] != nil {
            out.slots[i]?.bypassed = true
        }
        return out
    }

    /// The rack with `chain` (in play order) in place of the old chain: the master's own Audio FX
    /// before it stay before, those after stay after; old chain slots not in `chain` go.
    static func applied(_ rack: Rack, chain: [RackSlot]) -> Rack {
        let old = chainIndices(rack)
        let order = playing(rack)
        let first = order.firstIndex { old.contains($0) }
        var before: [RackSlot] = [], after: [RackSlot] = []
        for (position, i) in order.enumerated() where !old.contains(i) {
            guard let s = rack.slots[i] else { continue }
            if let first, position > first { after.append(s) } else { before.append(s) }
        }
        var out = rack
        let list = before + chain + after
        out.slots = Array(rack.slots.prefix(Rack.slotCount))
        while out.slots.count < Rack.slotCount { out.slots.append(nil) }
        out.slots += list.map { Optional($0) }
        while out.slots.count < Rack.totalSlots { out.slots.append(nil) }
        out.makeQuickRoom()
        return out
    }
}

// MARK: - The run the window shows (UI/InstaMasterWindow.swift)

/// One Insta-Master press as it happens: the stages as they are decided (worker → main thread),
/// the verdict, and the Cancel flag the worker reads. Only the window watches it.
final class InstaMasterRun: ObservableObject {
    /// listening: the song renders; showing: engineer mode, each plug-in decided, put on the master
    /// and worked on screen (Model/InstaMasterShow.swift); done: the verdict.
    enum Phase: Equatable { case listening, showing, done, failed(String) }
    @Published private(set) var phase: Phase = .listening
    @Published private(set) var stages: [InstaMasterChain.Stage] = []
    @Published private(set) var verdict: InstaMasterChain.Verdict?
    @Published private(set) var heardLUFS: Double?
    /// The plug-ins the song didn't need, with why.
    @Published private(set) var passed: [InstaMasterChain.Stage] = []
    /// The plug-in the show is working (index into `stages`).
    @Published private(set) var act = 0
    /// The master's FINISHER once the chain is on (OPEN FINISHER).
    private(set) var finisherID: UUID?
    private let lock = NSLock()
    private var cancelFlag = false

    /// Any thread.
    var cancelRequested: Bool { lock.lock(); defer { lock.unlock() }; return cancelFlag }
    func requestCancel() { lock.lock(); cancelFlag = true; lock.unlock() }

    func start() {
        lock.lock(); cancelFlag = false; lock.unlock()
        phase = .listening; stages = []; passed = []; verdict = nil; heardLUFS = nil; finisherID = nil; act = 0
    }
    func add(_ stage: InstaMasterChain.Stage) { stages.append(stage) }
    /// Listening is over: engineer mode, the plug-ins put on and worked as they are decided.
    func engineerMode() { act = 0; phase = .showing }
    /// The whole chain decided (the show may still be playing).
    func decided(_ result: InstaMasterChain.Result, finisherID: UUID?) {
        verdict = result.verdict
        heardLUFS = result.heardLUFS
        passed = result.passed
        self.finisherID = finisherID
    }
    func showing(_ k: Int) { act = k }
    func finish() { act = stages.count; phase = .done }
    func fail(_ why: String) { phase = .failed(why) }
}
