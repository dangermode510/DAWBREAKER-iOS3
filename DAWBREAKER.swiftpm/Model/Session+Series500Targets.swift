// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// The 500 RACK presents transient runtime IDs to its face, while songs must store the
// child IDs encoded in the insert. Resolve both at the project boundary.
extension Session {
    func series500Child(_ instance: UUID, in track: Track) -> (saved: RackSlot, runtimeID: UUID?)? {
        if let owner = engine.series500Owner(ofChild: instance), let parent = owner.ownerID,
           track.rack.slot(withInstance: parent) != nil, let index = owner.index(for: instance),
           let child = owner.state.bays[index] {
            return (child, instance)
        }
        for parent in track.rack.loaded where parent.source.internalTypeID == Series500Stock.typeID {
            let owner = engine.stockInstance(for: parent.instanceID) as? Series500InsertInstance
            for child in Series500InsertState.decoded(parent.auState).bays.compactMap({ $0 }) {
                let runtimeID = owner?.runtimeID(for: child.instanceID)
                if child.instanceID == instance || runtimeID == instance {
                    return (child, runtimeID)
                }
            }
        }
        return nil
    }

    func savedSeries500Target(_ target: AutomationTarget, channel: UUID) -> AutomationTarget {
        guard let track = project.track(channel) else { return target }
        switch target {
        case .parameter(let instance, let id):
            guard let child = series500Child(instance, in: track) else { return target }
            return .parameter(instance: child.saved.instanceID, id: id)
        case .dryWet(let instance):
            guard let child = series500Child(instance, in: track) else { return target }
            return .dryWet(instance: child.saved.instanceID)
        default:
            return target
        }
    }
}
