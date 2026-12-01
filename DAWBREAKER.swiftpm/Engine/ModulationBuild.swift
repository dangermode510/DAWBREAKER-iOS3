// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Building a track's modulation plan with the graph (Engine/ModulationPlan.swift)

extension AudioEngine {
    /// Main thread, while the graph is built: the track's plan (nil without routes), with the
    /// last plan's running state carried over and its no-longer-moved targets put back.
    func modulationPlan(for track: Track, automationTargets lanes: [AutomationTarget],
                        keyTap: (UUID) -> SidechainTap? = { _ in nil },
                        resolve: (AutomationTarget) -> AutomationPlan.Target?) -> ModulationPlan? {
        let rack = track.modulation
        let old = modulationPlans[track.id]
        func dest(_ t: AutomationTarget) -> ModulationPlan.Dest? {
            guard let target = resolve(t), let r = modulationResolver?(track.id, t), r.maximum > r.minimum else { return nil }
            return ModulationPlan.Dest(target: target, base: min(r.maximum, max(r.minimum, r.base)), minimum: r.minimum, maximum: r.maximum,
                                       automationLane: lanes.firstIndex(of: t) ?? -1)
        }
        // Only sources with a route run; only targets that resolve are driven.
        var dests: [ModulationPlan.Dest] = []
        var targets: [AutomationTarget] = []
        var links: [ModulationPlan.Link] = []
        var used: [ModSource] = []
        let instrument = track.instrument?.instanceID
        for r in rack.routes where r.depth != 0 && rack.allows(source: r.source, target: r.target, instrumentInstance: instrument) {
            guard let s = rack.source(r.source) else { continue }
            let di: Int
            if let i = targets.firstIndex(of: r.target) { di = i }
            else if let d = dest(r.target) { dests.append(d); targets.append(r.target); di = dests.count - 1 }
            else { continue }
            let si: Int
            if let i = used.firstIndex(where: { $0.id == s.id }) { si = i } else { used.append(s); si = used.count - 1 }
            links.append(ModulationPlan.Link(source: si, dest: di, depth: min(1, max(-1, r.depth)), bipolar: r.bipolar, invert: r.invert, curve: min(1, max(-1, r.curve))))
        }
        // What the last plan moved and this one leaves alone goes back to its own value.
        let rest = (modulationTargets[track.id] ?? []).filter { !targets.contains($0) }.compactMap(dest)
        guard !dests.isEmpty || !rest.isEmpty else { modulationPlans[track.id] = nil; modulationTargets[track.id] = nil; return nil }
        let keys = used.map { s -> SidechainTap? in s.kind == .sidechain ? s.keySource.flatMap(keyTap) : nil }
        let plan = ModulationPlan(sources: used, keys: keys, links: links, dests: dests, rest: rest)
        if let old { plan.takeState(from: old) }
        modulationPlans[track.id] = dests.isEmpty ? nil : plan
        modulationTargets[track.id] = dests.isEmpty ? nil : targets
        return plan
    }
}
