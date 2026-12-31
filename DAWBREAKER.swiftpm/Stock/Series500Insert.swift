// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
import Foundation
import SwiftUI
import Combine

/// The entire modular insert lives in its ordinary Audio FX slot's saved state.
struct Series500InsertState: Codable, Equatable {
    static let bayCount = 8
    var bays: [RackSlot?] = Array(repeating: nil, count: 8)
    var name = "DEFAULT"

    static func decoded(_ data: Data?) -> Self {
        guard let data, var state = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        state.bays = Array(state.bays.prefix(bayCount))
        while state.bays.count < bayCount { state.bays.append(nil) }
        var seen = Set<UUID>()
        for i in state.bays.indices {
            guard var s = state.bays[i] else { continue }
            guard let id = s.source.internalTypeID,
                  EffectCatalog.descriptor(for: id) != nil || id == RedClipStock.descriptor.typeID else {
                state.bays[i] = nil; continue
            }
            if !seen.insert(s.instanceID).inserted { s.instanceID = UUID(); seen.insert(s.instanceID) }
            s.dryWet = min(1, max(0, s.dryWet))
            state.bays[i] = s
        }
        return state
    }

    func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(self)
    }

    static func newModule(_ source: PluginSource) -> RackSlot? {
        guard let id = source.internalTypeID else { return nil }
        if let d = EffectCatalog.descriptor(for: id) {
            var s = RackSlot(source: source, parameters: d.defaults)
            s.bypassed = true
            return s
        }
        if id == RedClipStock.descriptor.typeID {
            var s = RackSlot(source: source, parameters: [:])
            s.bypassed = true
            return s
        }
        return nil
    }

    mutating func load(_ source: PluginSource, at i: Int) {
        guard bays.indices.contains(i), var slot = Self.newModule(source) else { return }
        if let previous = bays[i] { slot.bypassed = previous.bypassed; slot.dryWet = previous.dryWet }
        bays[i] = slot
    }

    func insertSlot(bypassed: Bool = true) -> RackSlot {
        var s = RackSlot(source: .internalModule(typeID: Series500Stock.typeID), parameters: [:])
        s.bypassed = bypassed
        s.auState = encoded()
        return s
    }
}

extension RackSlot {
    /// A 500 RACK insert: each module inside it takes the identity `unique` gives it (project
    /// migration makes saved IDs unique across every channel). The state is written back only
    /// when an identity changed, so a clean project opens byte for byte as saved.
    mutating func uniqueNestedModules(_ unique: (UUID) -> UUID) {
        guard source.internalTypeID == Series500Stock.typeID else { return }
        var state = Series500InsertState.decoded(auState)
        var changed = false
        for i in state.bays.indices {
            guard let old = state.bays[i]?.instanceID else { continue }
            let new = unique(old)
            if new != old { state.bays[i]?.instanceID = new; changed = true }
        }
        if changed { auState = state.encoded() }
    }
}

/// Convert old factory chain and patch models at the project boundary. No legacy child
/// automation or individual sidechain mapping is promised by this conversion.
extension Rack {
    mutating func promoteLegacy500() {
        guard hasSeries500 else { return }
        var state = Series500InsertState()
        state.name = chainPresetName
        for i in Rack.efxRange where slots.indices.contains(i) { state.bays[i] = slots[i] }
        var inserts = quickLoaded
        inserts.insert(state.insertSlot(bypassed: chainBypassed), at: efxRackFirst ? 0 : inserts.count)
        slots = Array(repeating: nil, count: max(Rack.totalSlots, Rack.slotCount + inserts.count))
        for (i, s) in inserts.enumerated() { slots[Rack.slotCount + i] = s }
        series500Installed = false
        chainBypassed = true
        efxRackFirst = false
        chainPresetName = "DEFAULT"
    }
}

enum Series500Stock {
    static let typeID = "danger.series500"
    static let descriptor = StockDescriptor(
        typeID: typeID, displayName: "500 RACK",
        subtitle: "Eight-bay analog modular effects",
        kind: .audioEffect, category: .utility,
        searchTags: ["rack", "500", "series", "analog", "modular", "chain"],
        make: { Series500InsertInstance() }
    )
}

/// A generation is prepared on the main thread before publishing it to the audio graph.
/// Its children use the existing processors and their existing SlotNode bypass and mix.
final class Series500InsertProcessor: AudioProcessor, SidechainReceiver, SongKeyFollower {
    // The ordinary Audio FX slot has one shared key source for its supported bay detectors.
    // Individual bays still do not have independent sidechain routes.
    var acceptsSidechain: Bool { children.contains { $0.receiver != nil } }
    final class Child {
        let saved: RackSlot
        let node: SlotNode
        let stock: RedClipInstance?
        let receiver: SidechainReceiver?
        let keyDelay: SidechainKeyLine?
        var appliedStockState: Data?
        init(saved: RackSlot, node: SlotNode, stock: RedClipInstance?, precedingLatency: Int, maximumFrames: Int) {
            self.saved = saved; self.node = node; self.stock = stock
            appliedStockState = saved.auState
            if let r = node.processor as? SidechainReceiver, r.acceptsSidechain {
                receiver = r
                // The graph compensates the rack's input. Wait additionally for units
                // before this bay so it hears the same key time as its local program.
                keyDelay = precedingLatency > 0 ? SidechainKeyLine(delay: precedingLatency, maximumFrames: maximumFrames) : nil
            } else { receiver = nil; keyDelay = nil }
        }
    }

    let typeID = Series500Stock.typeID
    private let initial: Series500InsertState
    private let runtimeIDs: [UUID: UUID]
    private(set) var children: [Child] = []
    private var dryL: SampleBuffer?
    private var dryR: SampleBuffer?
    private var keyL: SampleBuffer?, keyR: SampleBuffer?
    private var externalKey = ExternalDetectorKey()
    private var keySerial: UInt32 = 0
    private(set) var latencySamples = 0
    private(set) var silentTailSeconds: Double = 0
    private(set) var sleepsWhenSilent = true
    private(set) var staysAwakeWhilePlaying = false
    var songMask: UInt16 = 0x0fff {
        didSet {
            for c in children {
                if let f = c.node.processor as? SongKeyFollower { f.songMask = songMask }
            }
        }
    }

    init(state: Series500InsertState, runtimeIDs: [UUID: UUID]) {
        initial = state; self.runtimeIDs = runtimeIDs
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        children.removeAll(keepingCapacity: true)
        latencySamples = 0; silentTailSeconds = 0
        sleepsWhenSilent = true; staysAwakeWhilePlaying = false
        for slot in initial.bays.compactMap({ $0 }) {
            guard let id = slot.source.internalTypeID, let runtimeID = runtimeIDs[slot.instanceID] else { continue }
            let processor: AudioProcessor
            let correlated: Bool
            var stock: RedClipInstance?
            if let d = EffectCatalog.descriptor(for: id) {
                processor = d.make(); correlated = d.dryWetIsCorrelated
            } else if id == RedClipStock.descriptor.typeID,
                      let rc = RedClipStock.descriptor.make() as? RedClipInstance {
                if let data = slot.auState { rc.restore(data) }
                processor = rc.processor; correlated = true; stock = rc
            } else { continue }
            processor.prepare(sampleRate: sampleRate, maximumFrames: maximumFrames)
            for (key, value) in slot.parameters { processor.setParameter(key, value: value) }
            if let room = processor as? ConveroomModule { room.useImpulse(file: slot.impulseFile) }
            if let tune = processor as? TuneModule { tune.latencyChoice = Int((slot.parameters["tune.latency"] ?? 0).rounded()) }
            if let follower = processor as? SongKeyFollower { follower.songMask = songMask }
            let node = SlotNode(instanceID: runtimeID, processor: processor, correlated: correlated, maximumFrames: maximumFrames)
            node.configureSmoothing(sampleRate: sampleRate)
            node.dryWet.set(slot.dryWet); node.dryWet.snap()
            node.setBypassed(slot.bypassed); node.inCircuit.snap()
            node.appliedParameters = slot.parameters
            node.appliedDryWet = slot.dryWet
            node.appliedBypass = slot.bypassed
            let precedingLatency = latencySamples
            latencySamples += max(0, processor.latencySamples)
            silentTailSeconds += max(0, processor.silentTailSeconds)
            sleepsWhenSilent = sleepsWhenSilent && processor.sleepsWhenSilent
            staysAwakeWhilePlaying = staysAwakeWhilePlaying || processor.staysAwakeWhilePlaying
            children.append(Child(saved: slot, node: node, stock: stock, precedingLatency: precedingLatency, maximumFrames: maximumFrames))
        }
        dryL = children.isEmpty ? nil : SampleBuffer(capacity: maximumFrames)
        dryR = children.isEmpty ? nil : SampleBuffer(capacity: maximumFrames)
        keyL = acceptsSidechain ? SampleBuffer(capacity: maximumFrames) : nil
        keyR = acceptsSidechain ? SampleBuffer(capacity: maximumFrames) : nil
        keySerial = 0; externalKey.clear()
    }

    func reset() {
        externalKey.clear()
        for c in children {
            c.node.resetNested()
            c.receiver?.setSidechain(left: nil, right: nil, frames: 0)
            c.keyDelay?.reset()
        }
    }
    func setParameter(_ id: ParameterID, value: Double) {}
    func publishTelemetry(into slot: inout ModuleTelemetry) {}
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        // The graph also clears a borrowed key when the whole rack was bypassed and
        // skipped. In that case (not consumed by process), invalidate its old history.
        if left == nil && right == nil && externalKey.connected {
            for c in children { c.keyDelay?.reset() }
        }
        externalKey.set(left: left, right: right, frames: frames)
    }
    func process(_ block: StereoBlock) {
        defer { externalKey.clear() }
        guard let dryL, let dryR, block.frames <= dryL.capacity else { return }
        let connected = externalKey.connected
        if connected, let keyL, let keyR {
            // One bounded scratch pair: pad short keys with silence and sanitize nonfinite
            // input. Neither the actual key tap nor the program samples are modified.
            let source = externalKey
            for i in 0..<block.frames {
                let (l, r) = source.pair(i, 0, 0)
                keyL.pointer[i] = l; keyR.pointer[i] = r
            }
            keySerial &+= 1
        }
        for c in children {
            var keyed = false
            if let receiver = c.receiver {
                if connected, let keyL, let keyR {
                    if let line = c.keyDelay {
                        let n = line.run(keyL.pointer, keyR.pointer, frames: block.frames, serial: keySerial)
                        receiver.setSidechain(left: line.left.pointer, right: line.right.pointer, frames: n)
                    } else {
                        receiver.setSidechain(left: keyL.pointer, right: keyR.pointer, frames: block.frames)
                    }
                    keyed = true
                } else {
                    c.keyDelay?.reset()
                    receiver.setSidechain(left: nil, right: nil, frames: 0)
                }
            }
            c.node.process(block, dryL: dryL.pointer, dryR: dryR.pointer, keyActive: keyed)
            // A bypassed bay can skip its processor; don't hold a borrowed pointer.
            c.receiver?.setSidechain(left: nil, right: nil, frames: 0)
        }
    }
}

/// One stock instance per insert, including independently addressed bay controls.
final class Series500InsertInstance: StockInstance, StockProjectState, ObservableObject {
    private(set) var state = Series500InsertState()
    @Published private(set) var revision = 0
    private(set) var processor: Series500InsertProcessor?
    var ownerID: UUID?
    var parameterReadout: ((String, String) -> Void)?
    var stateEdited: ((Data, StockEditPhase, String, [(ParameterID, Double)]) -> Void)?
    var post: ((AudioEngine.EngineMessage) -> Void)?
    var graphChanged: (() -> Void)?
    private var runtimeIDs: [UUID: UUID] = [:]
    private var lives: [UUID: [ParameterID: ParameterLive]] = [:]
    private var rate = 0.0
    private var frames = 0
    private var offline = false

    var audioProcessor: AudioProcessor? { processor }
    var instrument: StockInstrument? { nil }
    func automatedParameters(_ ids: Set<ParameterID>) {}
    func stateData() -> Data? { state.encoded() }
    func restore(_ data: Data) { projectStateChanged(data) }
    @MainActor func makeFace() -> AnyView { AnyView(Series500InsertFace(instance: self)) }

    func runtimeID(for savedID: UUID) -> UUID? { runtimeIDs[savedID] }
    func index(for runtimeID: UUID) -> Int? {
        state.bays.firstIndex { s in s.map { runtimeIDs[$0.instanceID] == runtimeID } ?? false }
    }
    func child(_ runtimeID: UUID) -> Series500InsertProcessor.Child? {
        processor?.children.first { $0.node.instanceID == runtimeID }
    }
    func live(_ runtimeID: UUID, _ id: ParameterID) -> ParameterLive? {
        guard let i = index(for: runtimeID), let s = state.bays[i] else { return nil }
        if let existing = lives[runtimeID]?[id] { return existing }
        let value = id == ParameterLive.dryWetID ? s.dryWet : (s.parameters[id] ?? s.descriptor?.spec(id)?.defaultValue ?? 0)
        let l = ParameterLive(value: value)
        lives[runtimeID, default: [:]][id] = l
        return l
    }

    func projectStateChanged(_ data: Data?) {
        let next = Series500InsertState.decoded(data)
        guard state != next else { return }
        state = next
        let savedIDs = Set(next.bays.compactMap { $0?.instanceID })
        runtimeIDs = runtimeIDs.filter { savedIDs.contains($0.key) }
        for id in savedIDs where runtimeIDs[id] == nil { runtimeIDs[id] = UUID() }
        let active = Set(runtimeIDs.values)
        lives = lives.filter { active.contains($0.key) }
        for s in next.bays.compactMap({ $0 }) {
            guard let id = runtimeIDs[s.instanceID], let boxes = lives[id] else { continue }
            for (key, box) in boxes {
                let v = key == ParameterLive.dryWetID ? s.dryWet : (s.parameters[key] ?? s.descriptor?.spec(key)?.defaultValue ?? 0)
                if box.value != v { box.value = v }
            }
        }
        revision += 1
    }

    /// Build a replacement generation only for topology, latency, or device-rate changes.
    /// Ordinary parameter changes use the engine mailbox, preserving the active DSP.
    func syncGraph(_ data: Data?, sampleRate: Double, maximumFrames: Int) -> Series500InsertProcessor {
        projectStateChanged(data)
        let loaded = state.bays.compactMap { $0 }
        var rebuild = processor == nil || rate != sampleRate || frames != maximumFrames || offline != RenderContext.offline
        if let p = processor, !rebuild {
            if p.children.count != loaded.count { rebuild = true }
            else {
                for (c, s) in zip(p.children, loaded) {
                    if c.saved.instanceID != s.instanceID || c.saved.source != s.source ||
                        c.saved.impulseFile != s.impulseFile ||
                        c.saved.parameters["tune.latency"] != s.parameters["tune.latency"] ||
                        c.node.isStale {
                        rebuild = true; break
                    }
                    if c.stock != nil, c.appliedStockState != s.auState {
                        rebuild = true; break
                    }
                }
            }
        }
        if rebuild {
            rate = sampleRate; frames = maximumFrames; offline = RenderContext.offline
            let p = Series500InsertProcessor(state: state, runtimeIDs: runtimeIDs)
            p.prepare(sampleRate: sampleRate, maximumFrames: maximumFrames)
            processor = p
            bindRedClips(p)
            revision += 1
            return p
        }
        let p = processor!
        for (c, s) in zip(p.children, loaded) {
            let n = c.node
            if let d = s.descriptor {
                for spec in d.parameters {
                    let v = s.parameters[spec.id] ?? spec.defaultValue
                    if n.appliedParameters[spec.id] != v {
                        post?(.parameter(slot: n, id: spec.id, value: v))
                        n.appliedParameters[spec.id] = v
                    }
                }
            }
            if n.appliedDryWet != s.dryWet {
                post?(.dryWet(slot: n, value: s.dryWet)); n.appliedDryWet = s.dryWet
            }
            if n.appliedBypass != s.bypassed {
                post?(.bypass(slot: n, bypassed: s.bypassed)); n.appliedBypass = s.bypassed
            }
        }
        return p
    }

    @discardableResult func set(_ runtimeID: UUID, _ id: ParameterID, _ value: Double) -> Bool {
        guard let i = index(for: runtimeID), var s = state.bays[i] else { return false }
        let label: String
        if id == ParameterLive.dryWetID {
            s.dryWet = min(1, max(0, value)); label = "Dry/Wet"
            if let n = child(runtimeID)?.node {
                post?(.dryWet(slot: n, value: s.dryWet)); n.appliedDryWet = s.dryWet
            }
            if let l = live(runtimeID, id) { l.value = s.dryWet }
        } else {
            guard let spec = s.descriptor?.spec(id) else { return false }
            let v = spec.clamped(value); s.parameters[id] = v; label = spec.label
            if let n = child(runtimeID)?.node, id != ParameterID("tune.latency") {
                post?(.parameter(slot: n, id: id, value: v)); n.appliedParameters[id] = v
            }
            if let l = live(runtimeID, id) { l.value = v }
            parameterReadout?(label, spec.formatted(v))
        }
        guard state.bays[i] != s else { return true }
        state.bays[i] = s
        if let data = state.encoded() { stateEdited?(data, .changed, label, []) }
        if id == ParameterID("tune.latency") { graphChanged?() }
        return true
    }

    private func bindRedClips(_ p: Series500InsertProcessor) {
        MainActor.assumeIsolated {
            for c in p.children {
                guard let rc = c.stock else { continue }
                let id = c.node.instanceID
                rc.face.params.onChange = { [weak self] _, _ in self?.captureRedClip(id) }
            }
        }
    }

    func captureRedClip(_ id: UUID) {
        guard let i = index(for: id), let c = child(id), let rc = c.stock,
              let data = rc.stateData(), state.bays[i]?.auState != data else { return }
        state.bays[i]?.auState = data
        c.appliedStockState = data
        if let all = state.encoded() { stateEdited?(all, .discrete, "Red Clip", []) }
        if c.node.isStale { graphChanged?() }
    }
}
