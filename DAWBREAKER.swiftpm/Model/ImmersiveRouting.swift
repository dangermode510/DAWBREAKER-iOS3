// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Which channels are placed

extension Project {
    /// One flag per channel (tracks, then buses): it plays straight into the master, so it has
    /// a place in the room when the project is immersive.
    func immersiveMasterFeeds() -> [Bool] {
        signalRouting().targets.map { $0 == -1 }
    }

    /// Every Object channel, in the order the engine and the ADM file number them (tracks, then
    /// buses), at most `ImmersiveChannels.maxObjectChannels`.
    func immersiveObjectChannels() -> [UUID] {
        let feeds = immersiveMasterFeeds()
        let channels = tracks + buses
        var out: [UUID] = []
        for (i, c) in channels.enumerated() where i < feeds.count && feeds[i] && c.immersive.role == .object {
            guard out.count < ImmersiveChannels.maxObjectChannels else { break }
            out.append(c.id)
        }
        return out
    }

    /// Objects in use (two per Object channel) against the 118 an Atmos master holds.
    var immersiveObjectCount: Int { immersiveObjectChannels().count * ImmersiveChannels.objectsPerChannel }

    /// True when `channelID` is placed in the room (immersive on, and it feeds the master).
    func isImmersivePlaced(_ channelID: UUID) -> Bool {
        guard immersive.enabled else { return false }
        let feeds = immersiveMasterFeeds()
        guard let i = (tracks + buses).firstIndex(where: { $0.id == channelID }), i < feeds.count else { return false }
        return feeds[i]
    }
}

/// Can `channelID` become an Object? (The budget: 59 Object channels = 118 objects.)
enum ImmersiveBudget {
    static func canMakeObject(_ project: Project, _ channelID: UUID) -> Bool {
        let objects = project.immersiveObjectChannels()
        return objects.contains(channelID) || objects.count < ImmersiveChannels.maxObjectChannels
    }
}
