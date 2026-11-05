// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: sends, aux returns, the test signal and the master's monitoring

extension Session {
    // MARK: Sends and aux returns (Logic-style)

    /// Send slot `slot` (nil = a new slot at the end) feeds aux `bus`. Moving a slot to another
    /// aux carries its level across.
    func assignSend(_ channelID: UUID, slot: Int?, toBus bus: Int) {
        guard bus >= 0, bus < project.buses.count, let t = project.track(channelID) else { return }
        if t.sendSlots.contains(bus) && slot.map({ t.sendSlots.indices.contains($0) && t.sendSlots[$0] == bus }) != true {
            flash("\(project.buses[bus].name) ALREADY HAS A SEND FROM \(t.name)"); return
        }
        let oldBus = slot.flatMap { t.sendSlots.indices.contains($0) ? t.sendSlots[$0] : nil }
        let level = oldBus.map { t.sendLevels.indices.contains($0) ? t.sendLevels[$0] : 0 } ?? 0.7
        edit("Send to \(project.buses[bus].name)") { p in
            p.update(channelID) { t in
                if let slot, t.sendSlots.indices.contains(slot) { t.sendSlots[slot] = bus } else { t.sendSlots.append(bus) }
                while t.sendLevels.count <= bus { t.sendLevels.append(0) }
                if let oldBus, oldBus != bus, t.sendLevels.indices.contains(oldBus) { t.sendLevels[oldBus] = 0 }
                t.sendLevels[bus] = level
            }
        }
        live(channelID).update(from: project.track(channelID)!)
    }

    /// Sends › Create New Bus: a new aux, fed by this slot, and Quick Track shows the aux.
    func sendToNewBus(_ channelID: UUID, slot: Int?) {
        guard let bus = addSendBus(name: "AUX \(project.buses.count + 1)") else { return }
        assignSend(channelID, slot: slot, toBus: bus)
        quickAuxID = project.buses[bus].id
    }

    /// Sends › Remove Send: the slot goes and its level drops to zero.
    func removeSend(_ channelID: UUID, slot: Int) {
        guard let t = project.track(channelID), t.sendSlots.indices.contains(slot) else { return }
        let bus = t.sendSlots[slot]
        edit("Remove send") { p in
            p.update(channelID) { t in
                t.sendSlots.remove(at: slot)
                if t.sendLevels.indices.contains(bus) { t.sendLevels[bus] = 0 }
            }
        }
        if let b = project.buses.indices.contains(bus) ? project.buses[bus].id : nil, quickAuxID == b { quickAuxID = nil }
        live(channelID).update(from: project.track(channelID)!)
    }

    /// Pre/post fader for one send on one channel.
    func setSendPre(_ channelID: UUID, index: Int, _ pre: Bool) {
        guard index >= 0 && index < ChannelNode.maxSends else { return }
        edit(pre ? "Send pre-fader" : "Send post-fader") { p in
            p.update(channelID) { t in
                while t.sendPre.count <= index { t.sendPre.append(false) }
                t.sendPre[index] = pre
            }
        }
    }

    /// A new aux return (empty rack), returning its send index. Up to eight, like the engine.
    @discardableResult
    func addSendBus(name: String? = nil) -> Int? {
        guard project.buses.count < ChannelNode.maxSends else { flash("EIGHT SENDS IS THE MAXIMUM"); return nil }
        let index = project.buses.count
        var bus = Track(name: name ?? "SEND \(index + 1)", kind: .bus)
        bus.color = TrackColor.allCases[(index + 4) % TrackColor.allCases.count]
        edit("New aux") { $0.buses.append(bus) }
        flash("\(bus.name) ADDED — ADD AUDIO FX TO IT FROM ITS RACK")
        return index
    }

    /// Logic's "send to new aux": makes the return, turns this channel's send up to 0 dB-ish.
    func sendToNewAux(from channelID: UUID) {
        guard let index = addSendBus() else { return }
        beginGesture(); setSend(channelID, index: index, level: 0.7); endGesture(label: "Send")
    }

    func renameBus(_ busID: UUID, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces).uppercased()
        guard !n.isEmpty else { return }
        edit("Rename aux") { $0.update(busID) { $0.name = n } }
    }

    /// Removes an aux return; every channel's sends after it shift down so indexes stay matched.
    func removeSendBus(_ busID: UUID) {
        guard let index = project.buses.firstIndex(where: { $0.id == busID }) else { return }
        edit("Remove aux") { p in
            p.buses.remove(at: index)
            func shift(_ t: inout Track) {
                if t.sendLevels.count > index { t.sendLevels.remove(at: index) }
                if t.sendPre.count > index { t.sendPre.remove(at: index) }
                t.sendSlots = t.sendSlots.filter { $0 != index }.map { $0 > index ? $0 - 1 : $0 }
                t.automation.removeAll { if case .send(let k) = $0.target { return k == index }; return false }
                for i in t.automation.indices { if case .send(let k) = t.automation[i].target, k > index { t.automation[i].target = .send(k - 1) } }
            }
            for i in p.tracks.indices { shift(&p.tracks[i]) }
            // Channels that played into this aux go back to their default output.
            p.normalizeOutputs()
        }
        if selectedChannelID == busID { select(project.tracks.first?.id) }
    }

    // MARK: Monitoring: test signal, MONO check, monitor level

    func setTestSignal(_ channelID: UUID, _ signal: TestSignal?) {
        edit(signal == nil ? "Test signal off" : "Test signal on") { $0.update(channelID) { $0.testSignal = signal } }
    }

    /// Continuous tweak of the test tone (knob drag): straight to the engine, one undo step
    /// per gesture via begin/endGesture.
    func setTestSignalLive(_ channelID: UUID, _ signal: TestSignal) {
        project.update(channelID) { $0.testSignal = signal }
        showReadout(channelID, "Test Signal", String(format: "%.0f Hz · ", signal.frequencyHz) + PanReadout.decibels(signal.levelDecibels))
        if let node = engine.uiSnapshot?.channel(channelID) {
            engine.post(.testTone(node, enabled: true, frequencyHz: signal.frequencyHz, levelDecibels: signal.levelDecibels))
        }
    }

    func setMonoCheck(_ on: Bool) {
        monoCheck = on
        showReadout(nil, "Mono Check", on ? "On" : "Off")
        engine.post(.monitorMono(on))
    }

    func setMonitorLevel(_ level: Double) {
        let v = min(max(level, 0), 1)
        project.monitorLevel = v
        showReadout(nil, "Monitor", PanReadout.decibels(v <= 0.0001 ? -120 : 20 * log10(v)))
        engine.post(.monitorLevel(v))
    }
}
