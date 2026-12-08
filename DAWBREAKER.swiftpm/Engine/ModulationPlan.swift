// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - A track's modulation as the audio thread runs it (Model/Modulation.swift)
//
// Built on the main thread with the graph (AudioEngine.apply); everything the audio thread
// touches is allocated here: source settings and state, each target's base and range, the
// routes. Per block, on the thread rendering the track's front, after its source (so the notes
// and the level are known) and before its plug-ins: every source with a route runs once, each
// target sums its routes and is set through the same path automation uses (plug-in parameter,
// AUv3 parameter, instrument, MIX). Volume, pan and sends are set with the strip, on the audio
// thread, from the values worked out in the front. Sources without routes are not in the plan,
// and a track without routes has no plan at all.
//
// A target that has automation takes the automation's value at the block's beat as its base, so
// modulation rides on top of the lane. A target the last plan moved and this one doesn't is put
// back to its own value once (`rest`), so removing a route never leaves a parameter stranded.

final class ModulationPlan {
    struct Dest {
        let target: AutomationPlan.Target
        /// The song's own value (in the target's units) and its range.
        let base: Double
        let minimum: Double
        let maximum: Double
        /// Index of the automation lane on the same target (−1 = none): its value is the base.
        let automationLane: Int
    }
    struct Link {
        let source: Int
        let dest: Int
        let depth: Double
        let bipolar: Bool
        let invert: Bool
        let curve: Double
    }

    let sourceCount: Int
    let destCount: Int
    let linkCount: Int
    private let settings: UnsafeMutablePointer<ModSourceSettings>
    private let states: UnsafeMutablePointer<ModSourceState>
    /// Each source's value this block, 0…1 (read by the screen too: the modulation window's meters).
    let sourceValues: UnsafeMutablePointer<Double>
    private let dests: UnsafeMutablePointer<Dest>
    private let links: UnsafeMutablePointer<Link>
    /// Each target's modulated value this block, in its units (the strip reads volume, pan and
    /// sends from here; the screen draws the knobs' modulation rings from it). NaN until run.
    let destValues: UnsafeMutablePointer<Double>
    /// MACRO sources: the live knob while it is being turned (NaN = the saved value).
    let macroLive: UnsafeMutablePointer<Double>
    private let rest: [Dest]
    private var restDone = false
    private var restStripDone = false
    let readsLevel: Bool
    let readsNotes: Bool
    /// SIDECHAIN sources: each one's key (parallel to the sources; nil = none, or not a SIDECHAIN).
    /// The graph renders a keyed track after its key, so the key is from the same block.
    private let keys: [SidechainTap?]
    /// The sources' ids, in plan order (carrying state over, the screen's meters).
    let sourceIDs: [UUID]

    init(sources: [ModSource], keys: [SidechainTap?] = [], links: [Link], dests: [Dest], rest: [Dest]) {
        sourceCount = sources.count
        destCount = dests.count
        linkCount = links.count
        settings = .allocate(capacity: max(1, sources.count))
        states = .allocate(capacity: max(1, sources.count))
        sourceValues = .allocate(capacity: max(1, sources.count))
        macroLive = .allocate(capacity: max(1, sources.count))
        for (i, s) in sources.enumerated() {
            (settings + i).initialize(to: ModSourceSettings(s))
            (states + i).initialize(to: ModSourceState())
            (sourceValues + i).initialize(to: 0)
            (macroLive + i).initialize(to: .nan)
        }
        self.dests = .allocate(capacity: max(1, dests.count))
        destValues = .allocate(capacity: max(1, dests.count))
        for (i, d) in dests.enumerated() { (self.dests + i).initialize(to: d); (destValues + i).initialize(to: .nan) }
        self.links = .allocate(capacity: max(1, links.count))
        for (i, l) in links.enumerated() { (self.links + i).initialize(to: l) }
        self.rest = rest
        readsLevel = sources.contains { $0.kind == .follower }
        self.keys = sources.indices.map { $0 < keys.count && sources[$0].kind == .sidechain ? keys[$0] : nil }
        readsNotes = sources.contains { $0.kind.readsNotes }
        sourceIDs = sources.map(\.id)
    }

    deinit {
        settings.deinitialize(count: sourceCount); settings.deallocate()
        states.deinitialize(count: sourceCount); states.deallocate()
        sourceValues.deallocate(); macroLive.deallocate()
        dests.deinitialize(count: destCount); dests.deallocate()
        destValues.deallocate()
        links.deinitialize(count: linkCount); links.deallocate()
    }

    /// Main thread: carry the running state over from the plan this one replaces, so a rebuild
    /// (any edit in the song) never restarts an LFO or an envelope.
    func takeState(from old: ModulationPlan) {
        for (i, id) in sourceIDs.enumerated() {
            guard let j = old.sourceIDs.firstIndex(of: id) else { continue }
            states[i] = old.states[j]
            sourceValues[i] = old.sourceValues[j]
        }
    }

    /// The thread rendering the track's front, after its source and before its plug-ins.
    @inline(__always) func runFront(node: ChannelNode, frames: Int, host: HostTiming, playing: Bool, automation: AutomationPlan?) {
        if !restDone {
            restDone = true
            for d in rest { set(d.target, d.base) }
        }
        var block = ModBlock(frames: frames, sampleRate: host.sampleRate, beat: host.beat, tempo: host.tempo, playing: playing)
        if readsNotes {
            for i in 0..<node.midiOutCount {
                let e = node.midiOut[i]
                switch e.b0 & 0xF0 {
                case 0x90 where e.b2 > 0: block.noteOns += 1; block.lastPitch = Int(e.b1); block.lastVelocity = Int(e.b2)
                case 0x80, 0x90: block.noteOffs += 1
                case 0xD0: block.pressure = Int(e.b1)
                case 0xA0: block.pressure = Int(e.b2)
                default: break
                }
            }
        }
        if readsLevel {
            var peak: Float = 0
            let l = node.left.pointer, r = node.right.pointer
            for i in 0..<frames { peak = max(peak, abs(l[i]), abs(r[i])) }
            block.level = Double(peak)
        }
        for i in 0..<sourceCount {
            if settings[i].kind == .macro, !macroLive[i].isNaN { settings[i].macroValue = macroLive[i] }
            if settings[i].kind == .sidechain {
                // Its key's peak this block (silence with no key).
                var keyed = block
                keyed.level = 0
                if let tap = keys[i] {
                    let n = min(tap.frames, frames)
                    let l = tap.left.pointer, r = tap.right.pointer
                    var peak: Float = 0
                    for k in 0..<n { peak = max(peak, abs(l[k]), abs(r[k])) }
                    keyed.level = Double(peak)
                }
                sourceValues[i] = ModCore.run(settings[i], &states[i], keyed)
            } else {
                sourceValues[i] = ModCore.run(settings[i], &states[i], block)
            }
        }
        // Each target: its base (the automation's value when it has a lane) plus its routes.
        for d in 0..<destCount {
            let dest = dests[d]
            var base = dest.base
            if dest.automationLane >= 0, playing, let auto = automation {
                let v = auto.value(lane: dest.automationLane, at: host.beat)
                if !v.isNaN { base = v }
            }
            var pushes = 0.0
            for k in 0..<linkCount where links[k].dest == d {
                let l = links[k]
                pushes += ModCore.push(source: sourceValues[l.source], depth: l.depth, bipolar: l.bipolar, invert: l.invert, curve: l.curve)
            }
            let v = ModCore.apply(base: base, pushes: pushes, minimum: dest.minimum, maximum: dest.maximum)
            destValues[d] = v
            set(dest.target, v)
        }
    }

    /// Audio thread, with the strip (after the strip's automation): volume, pan, sends.
    @inline(__always) func applyStrip(node: ChannelNode) {
        if !restStripDone {
            restStripDone = true
            for d in rest { setStrip(node, d.target, d.base) }
        }
        for d in 0..<destCount where !destValues[d].isNaN { setStrip(node, dests[d].target, destValues[d]) }
    }

    @inline(__always) private func set(_ t: AutomationPlan.Target, _ v: Double) {
        switch t {
        case .slot(let s, let id): s.processor.setParameter(id, value: v)
        case .instrument(let inst, let id): inst.setAutomatedValue(id, v)
        case .unit(let u, let address): u.setAutomatedParameter(address, v)
        case .dryWet(let s): s.dryWet.set(v)
        case .fader, .pan, .send, .immersive, .vca: break
        }
    }

    @inline(__always) private func setStrip(_ node: ChannelNode, _ t: AutomationPlan.Target, _ v: Double) {
        switch t {
        case .fader: node.fader.set(Gain.linear(fromDecibels: v))
        case .pan: node.pan.set(v)
        case .send(let k): if k >= 0 && k < node.sendCapacity { node.sends[k].set(v) }
        case .immersive(let pan, let axis): pan.target.set(axis, v)
        case .vca(let floor, let muted): node.vcaGain = AutomationPlan.vcaGain(v, floor: floor, muted: muted)
        case .slot, .instrument, .unit, .dryWet: break
        }
    }
}
