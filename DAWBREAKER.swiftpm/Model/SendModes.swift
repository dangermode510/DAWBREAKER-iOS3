// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Send modes: where a send taps the channel strip (2026-11-06)
//
// Signal flow on a channel strip:
//   1. Audio FX inserts, top to bottom (Quick Track Audio FX, then the Efx Rack, or the other way
//      round with Route Effects Rack before Audio FX).
//   2. Send taps, by each send's mode:
//        Post Pan   (green ring)           after the Audio FX, the fader and the pan
//        Post Fader (blue ring)            after the Audio FX and the fader, before the pan
//        Pre Fader  (blue ring with a line) straight after the Audio FX: no fader, no pan
//   3. Fader and pan.
//   4. The output: Stereo Out, a bus or a Summing Stack main.
// So every send carries what the inserts did to the sound. The engine side is
// `GraphSnapshot.render` / `ChannelNode.send` (Engine/AudioGraph.swift); the ring is
// `SendModeRing` (UI/SendModeRing.swift).

enum SendMode: String, Codable, CaseIterable, Equatable {
    case postPan, postFader, preFader

    /// The mode of the send to bus `bus` in a channel's list (Post Pan when never set).
    static func of(_ modes: [SendMode], bus: Int) -> SendMode { modes.indices.contains(bus) ? modes[bus] : .postPan }

    /// The names, in the menu order.
    var title: String {
        switch self {
        case .postPan: return "Post Pan"
        case .postFader: return "Post Fader"
        case .preFader: return "Pre Fader"
        }
    }

    /// What the send carries, in a line.
    var detail: String {
        switch self {
        case .postPan: return "After the Audio FX, fader and pan"
        case .postFader: return "After the Audio FX and fader, before pan"
        case .preFader: return "After the Audio FX, before fader and pan"
        }
    }

    /// The short tag on the Sends card keys.
    var short: String {
        switch self {
        case .postPan: return "POST PAN"
        case .postFader: return "POST"
        case .preFader: return "PRE"
        }
    }

    /// Menu order: Post Pan, Post Fader, Pre Fader.
    static let menuOrder: [SendMode] = [.postPan, .postFader, .preFader]
}

/// Projects saved before send modes kept a PRE / POST switch under this key.
enum SendModeLegacyKeys: String, CodingKey { case sendPre }

extension Track {
    /// The mode of the send to bus `bus` (Post Pan when never set).
    func sendMode(_ bus: Int) -> SendMode { SendMode.of(sendModes, bus: bus) }

    mutating func setSendMode(_ bus: Int, _ mode: SendMode) {
        guard bus >= 0 else { return }
        while sendModes.count <= bus { sendModes.append(.postPan) }
        sendModes[bus] = mode
    }
}

extension Session {
    /// One send's mode on one channel (the send to bus `index`). One undo step; the engine
    /// takes it at the next block, no rebuild.
    func setSendMode(_ channelID: UUID, index: Int, _ mode: SendMode) {
        guard index >= 0 && index < project.buses.count, let t = project.track(channelID), t.sendMode(index) != mode else { return }
        edit("Send \(mode.title)") { p in
            p.update(channelID) { $0.setSendMode(index, mode) }
        }
        let name = project.buses.indices.contains(index) ? project.buses[index].name : "BUS \(index + 1)"
        showReadout(channelID, "Send → \(name)", mode.title.uppercased())
    }
}
