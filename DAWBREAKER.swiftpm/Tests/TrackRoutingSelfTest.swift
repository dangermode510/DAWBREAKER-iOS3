// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the Fader window's routing menu (Model/TrackRouting.swift)
//
// On a throw-away session: the default outputs (Stereo Output, a summing subtrack into its
// sum), the Bus numbers (auxes, then Summing Stack mains), Output to a bus / Stereo Output /
// Remove Output Assignment and what the engine's table does with each, a loop refused, a
// removed aux handing its channels back, Create New Bus, Sub Master Fader in and out, Pan
// Options and the Stereo Pan law.

@MainActor extension SelfTest {
    static func trackRoutingRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-RT-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let tracks = (1...4).map { Track(name: "R\($0)", kind: .audio) }
        s.edit("RT tracks") { p in
            p.tracks.append(contentsOf: tracks)
            p.buses = [Track(name: "AUX 1", kind: .bus), Track(name: "AUX 2", kind: .bus)]
        }
        let ids = tracks.map(\.id)
        guard let aux1 = s.project.buses.first?.id else { check(false, "R ROUTING: two auxes are needed for the test"); return }
        s.createTrackStack(.summing, from: [ids[1]])
        guard let sum = s.project.tracks.first(where: { $0.stackKind == .summing })?.id else { check(false, "R ROUTING: a Summing Stack is needed for the test"); return }

        // Defaults.
        check(s.project.outputDestination(of: ids[0]) == .stereo, "R ROUTING: a new track must play to the Stereo Output")
        check(s.project.outputDestination(of: ids[1]) == .channel(sum), "R ROUTING: a summing subtrack must play into its sum by default")
        let buses = s.project.routingBuses
        check(buses.map(\.number) == [1, 2, 3] && buses[test: 0]?.channelID == aux1 && buses[test: 2]?.channelID == sum,
              "R ROUTING: Bus 1, 2 must be the auxes and Bus 3 the Summing Stack main")

        // Output › Bus 1.
        s.setOutputBus(ids[0], to: aux1)
        check(s.project.outputDestination(of: ids[0]) == .channel(aux1), "R ROUTING: Bus 1 must route the track into Aux 1")
        var r = s.project.signalRouting()
        let nt = s.project.tracks.count
        let t0 = s.project.tracks.firstIndex { $0.id == ids[0] } ?? -1
        check(r.targets[test: t0] == nt, "R ROUTING: the engine must send the track into Aux 1")
        check((r.order.firstIndex(of: t0) ?? 99) < (r.order.firstIndex(of: nt) ?? -1), "R ROUTING: a track must render before the aux it plays into")
        s.undo()
        check(s.project.outputDestination(of: ids[0]) == .stereo, "R ROUTING: undo must put the output back")
        s.redo()

        // Output › Stereo Output takes a subtrack out of its sum; Remove Output Assignment.
        s.setOutputStereo(ids[1])
        check(s.project.outputDestination(of: ids[1]) == .stereo, "R ROUTING: Stereo Output must take a summing subtrack past its sum")
        s.removeOutputAssignment(ids[2])
        r = s.project.signalRouting()
        let t2 = s.project.tracks.firstIndex { $0.id == ids[2] } ?? -1
        check(r.targets[test: t2] == -2, "R ROUTING: Remove Output Assignment must leave the track playing nowhere")

        // A loop is refused: the sum sends into Aux 1, so Aux 1 can't play into the sum.
        s.edit("RT send") { $0.update(sum) { t in t.sendLevels = [0.5, 0, 0]; t.sendSlots = [0] } }
        check(!s.project.availableBuses(for: aux1).contains { $0.channelID == sum }, "R ROUTING: a bus that would feed itself must not be offered")
        s.setOutputBus(aux1, to: sum)
        check(s.project.outputDestination(of: aux1) == .stereo, "R ROUTING: a loop must never be made")
        var p = s.project
        p.update(aux1) { $0.output = .bus(sum) }           // forced in (an old file): the engine breaks it
        r = p.signalRouting()
        check(r.targets[test: p.tracks.count] == -1 && Set(r.order) == Set(0..<(p.tracks.count + p.buses.count)),
              "R ROUTING: a loop in a saved file must fall back to the Stereo Output")

        // Create New Bus, and removing an aux hands its channels back.
        let before = s.project.buses.count
        s.setOutputNewAux(ids[3])
        check(s.project.buses.count == before + 1, "R ROUTING: Create New Bus must add an aux")
        guard let newAux = s.project.buses.last?.id else { check(false, "R ROUTING: Create New Bus must add an aux"); return }
        check(s.project.outputDestination(of: ids[3]) == .channel(newAux), "R ROUTING: the track must play into the new aux")
        s.removeSendBus(newAux)
        check(s.project.track(ids[3])?.output == .automatic && s.project.outputDestination(of: ids[3]) == .stereo,
              "R ROUTING: removing an aux must send its channels back to the Stereo Output")

        // Sub Master Fader in and out.
        s.createTrackStack(.folder, from: [ids[2]])
        guard let sub = s.project.tracks.first(where: { $0.stackKind == .folder })?.id else { check(false, "R ROUTING: a Folder Stack is needed for the test"); return }
        check(s.project.subMasterFaders.first?.channelID == sub, "R ROUTING: a Folder Stack main must be Sub 1")
        s.setSubMaster(ids[0], to: sub)
        check(s.project.subMaster(of: ids[0]) == sub && s.project.track(ids[0])?.stackParentID == sub, "R ROUTING: Sub 1 must put the track under the folder")
        s.setSubMaster(ids[0], to: nil)
        check(s.project.subMaster(of: ids[0]) == nil, "R ROUTING: No Sub Master Fader must take it out")

        // Pan Options and the Stereo Pan law.
        s.setPanMode(ids[0], .stereoPan)
        check(s.project.track(ids[0])?.panMode == .stereoPan && s.live(ids[0]).panMode == .stereoPan, "R ROUTING: Pan Options must switch to Stereo Pan")
        s.beginGesture(); s.setStereoWidth(ids[0], 0.25); s.endGesture(label: "Spread")
        check(abs((s.project.track(ids[0])?.stereoWidth ?? 0) - 0.25) < 1e-9, "R ROUTING: the spread must be kept")
        let node = ChannelNode(id: UUID(), kind: .audio, maximumFrames: 8)
        node.stereoPan = true
        node.stereoWidth.set(0)
        node.left.pointer[0] = 1; node.right.pointer[0] = 0
        node.renderFaderAndPan(frames: 1, soloActive: false)
        check(abs(node.left.pointer[0] - node.right.pointer[0]) < 1e-4 && abs(node.left.pointer[0] - 0.7071) < 1e-3,
              "R ROUTING: Stereo Pan at zero spread must put the left input in the middle")
        node.stereoWidth.set(1)
        node.left.pointer[0] = 1; node.right.pointer[0] = 0
        node.renderFaderAndPan(frames: 1, soloActive: false)
        check(abs(node.left.pointer[0] - 1) < 1e-4 && abs(node.right.pointer[0]) < 1e-4, "R ROUTING: Stereo Pan at full spread must leave the image alone")

        // Saved and opened again.
        if let data = try? JSONEncoder().encode(s.project), let back = try? JSONDecoder().decode(Project.self, from: data) {
            check(back.track(ids[2])?.output == TrackOutput.none && back.track(ids[0])?.panMode == .stereoPan, "R ROUTING: routing must be saved with the song")
        } else { check(false, "R ROUTING: the project must save and open") }
    }

    /// The signal flow beyond one strip: an aux sends to another aux (the receiving aux
    /// renders after it), a send that would loop is refused, and a solo keeps its whole path
    /// sounding (the auxes it feeds, and what is routed into a soloed aux) and nothing else.
    static func signalFlowRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-SF-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let tracks = (1...3).map { Track(name: "F\($0)", kind: .audio) }
        let auxes = [Track(name: "VERB", kind: .bus), Track(name: "DELAY", kind: .bus), Track(name: "DRUMS", kind: .bus)]
        s.edit("SF channels") { p in p.tracks.append(contentsOf: tracks); p.buses = auxes }
        let ids = tracks.map(\.id), aux = auxes.map(\.id)

        // Track 0 → VERB (send), DELAY → VERB (aux send), track 1 → DRUMS (output).
        s.assignSend(ids[0], slot: nil, toBus: 0)
        s.assignSend(aux[1], slot: nil, toBus: 0)
        s.setOutputBus(ids[1], to: aux[2])
        let r = s.project.signalRouting()
        let nt = s.project.tracks.count
        let pos = { (i: Int) in r.order.firstIndex(of: i) ?? -1 }
        check(pos(nt + 1) < pos(nt), "R SIGNAL FLOW: an aux that sends to another must render before it")
        check(s.project.sendLoops(from: aux[0], toBus: 0) && s.project.sendLoops(from: aux[0], toBus: 1) && !s.project.sendLoops(from: aux[0], toBus: 2),
              "R SIGNAL FLOW: an aux must not send to itself or back into an aux that feeds it")
        s.assignSend(aux[0], slot: nil, toBus: 1)
        check(s.project.track(aux[0])?.sendSlots.isEmpty == true, "R SIGNAL FLOW: a send that would loop must be refused")

        // Solo.
        check(s.project.soloedChannels().isEmpty, "R SIGNAL FLOW: nothing soloed, nothing on a solo path")
        s.setSolo(ids[0], true)
        check(s.project.soloedChannels() == [ids[0], aux[0]], "R SIGNAL FLOW: soloing a track keeps the aux it sends to sounding, nothing else")
        s.setSolo(ids[0], false)
        s.setSolo(aux[2], true)
        check(s.project.soloedChannels() == [aux[2], ids[1]], "R SIGNAL FLOW: soloing an aux brings the tracks routed into it")
        s.setSolo(aux[2], false)
        s.setSolo(aux[1], true)
        check(s.project.soloedChannels() == [aux[1], aux[0]], "R SIGNAL FLOW: soloing an aux keeps the aux it sends to sounding")
        s.setSolo(aux[1], false)

        // Solo Safe, implicit mute, Exclusive Solo (Model/TrackRouting.swift).
        s.setSolo(ids[0], true)
        check(s.project.implicitlyMutedChannels().contains(ids[1]) && !s.project.implicitlyMutedChannels().contains(aux[0]),
              "R SIGNAL FLOW: a solo must flash the channels it silences, not the aux on its path")
        check(s.live(ids[1]).implicitMute && !s.live(ids[0]).implicitMute, "R SIGNAL FLOW: the strip state must carry the implicit mute")
        s.setSoloSafe([ids[1]], true)
        check(s.project.soloedChannels().contains(ids[1]) && !s.live(ids[1]).implicitMute && s.live(ids[1]).soloSafe,
              "R SIGNAL FLOW: a Solo Safe track must keep sounding through another solo")
        s.setSoloSafe([ids[1]], false)
        s.setSolo(ids[1], true)
        s.setOptionHeld(true)
        s.pressSolo(ids[1])
        s.setOptionHeld(false)
        check(s.toolBubble == nil, "R SIGNAL FLOW: ⌥ used on S must not open the tool pie")
        check(s.project.allChannels.filter(\.solo).map(\.id) == [ids[1]], "R SIGNAL FLOW: ⌥ on S must leave only that channel soloed")
        s.undo()
        check(Set(s.project.allChannels.filter(\.solo).map(\.id)) == [ids[0], ids[1]], "R SIGNAL FLOW: Exclusive Solo must undo in one step")
        s.clearAllSolos()
        // Swipe across M: both tracks muted, one undo step back.
        s.swipeSwitch(.mute, from: ids[0], over: ids[0])
        s.swipeSwitch(.mute, from: ids[0], over: ids[2])
        s.swipeSwitch(.mute, from: ids[0], over: ids[0])
        s.endSwitchSwipe()
        check(s.project.track(ids[0])?.mute == true && s.project.track(ids[2])?.mute == true, "R SIGNAL FLOW: a swipe across M must mute every track passed")
        check(!s.switchTapAllowed(ids[0]) && s.switchTapAllowed(ids[2]), "R SIGNAL FLOW: the swiped key's own tap must not toggle it back")
        s.undo()
        check(s.project.track(ids[0])?.mute == false && s.project.track(ids[2])?.mute == false, "R SIGNAL FLOW: a swipe must undo in one step")
        check(s.project.implicitlyMutedChannels().isEmpty && !s.live(ids[1]).implicitMute, "R SIGNAL FLOW: with no solo nothing flashes")

        // Removing an aux shifts the other auxes' sends too.
        s.removeSendBus(aux[0])
        check(s.project.track(aux[1])?.sendSlots.isEmpty == true && (s.project.track(aux[1])?.sendLevels.allSatisfy { $0 == 0 } ?? false),
              "R SIGNAL FLOW: removing an aux must drop the other auxes' sends to it")
    }
}
