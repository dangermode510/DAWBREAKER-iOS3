// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: send modes and the channel strip's order (Model/SendModes.swift)
//
// R SEND MODES, through the engine's own render: a track whose Audio FX insert halves the
// sound, its fader at −12 dB and its pan hard left, one send into an aux. Every mode must
// carry the insert's sound; Pre Fader ignores the fader and pan, Post Fader takes the fader but
// not the pan, Post Pan takes both; a muted track sends nothing. Then the model (old PRE / POST
// projects, undo, copy / paste, remove aux) and the Plug-ins dock when an Audio FX opens its
// window (the Tracks area keeps its room, ‹ goes back to Quick Track).

/// A stand-in Audio FX: multiplies the sound by `gain`.
private final class SendTestGain: AudioProcessor {
    let typeID = "test.sendgain"
    let gain: Float
    init(gain: Float) { self.gain = gain }
    func prepare(sampleRate: Double, maximumFrames: Int) {}
    func reset() {}
    func setParameter(_ id: ParameterID, value: Double) {}
    var latencySamples: Int { 0 }
    func process(_ block: StereoBlock) {
        for i in 0..<block.frames { block.left[i] *= gain; block.right[i] *= gain }
    }
    func publishTelemetry(into slot: inout ModuleTelemetry) {}
}

@MainActor extension SelfTest {
    static func sendModeRegressions(_ check: (Bool, String) -> Void) {
        sendModeEngineRegressions(check)
        sendModeModelRegressions(check)
        pluginDockTakeoverRegressions(check)
    }

    /// What reaches the aux (and so the speakers: the track itself plays nowhere) for one mode.
    /// Returns the last block's (left, right) sample.
    private static func renderSend(mode: SendMode, faderDB: Double, pan: Double, mute: Bool = false, insert: Bool = true) -> (Float, Float) {
        let frames = 256, sr = 48000.0
        let clipFrames = frames * 64
        let l = UnsafeMutablePointer<Float>.allocate(capacity: clipFrames), r = UnsafeMutablePointer<Float>.allocate(capacity: clipFrames)
        for i in 0..<clipFrames { l[i] = 0.8; r[i] = 0.8 }
        let clip = ClipBuffer(frames: clipFrames, left: l, right: r)
        let region = RegionPlay(startFrames: 0, endFrames: Int64(clipFrames), offsetFrames: 0, looped: false, gain: 1,
                                buffer: clip, contentFrames: Int64(clipFrames), startBeats: 0, offsetBeats: 0, lengthBeats: 0)
        func entry(_ n: ChannelNode, slots: [SlotNode?], regions: [RegionPlay]) -> ChannelEntry {
            ChannelEntry(node: n, slots: slots, midiStages: [], instrument: nil, stockInstrument: nil, inputMonitor: false,
                         automation: nil, player: nil, plan: nil, preview: nil, regions: regions)
        }
        let t = ChannelNode(id: UUID(), kind: .audio, maximumFrames: frames)
        t.configureSmoothing(sampleRate: sr)
        t.fader.set(Gain.linear(fromDecibels: faderDB)); t.fader.snap()
        t.pan.set(pan); t.pan.snap()
        t.sends[0].set(0.5); t.sends[0].snap()
        t.sendMode[0] = mode
        t.mute = mute
        var slots = [SlotNode?](repeating: nil, count: Rack.totalSlots)
        if insert {
            let sn = SlotNode(instanceID: UUID(), processor: SendTestGain(gain: 0.5), correlated: true, maximumFrames: frames)
            sn.configureSmoothing(sampleRate: sr)
            slots[0] = sn
        }
        let aux = ChannelNode(id: UUID(), kind: .bus, maximumFrames: frames)
        aux.configureSmoothing(sampleRate: sr)
        let master = ChannelNode(id: UUID(), kind: .master, maximumFrames: frames)
        master.configureSmoothing(sampleRate: sr)
        // The track plays nowhere (−2), the aux to the Stereo Out: the output is the send alone.
        let snap = GraphSnapshot(generation: 0, tracks: [entry(t, slots: slots, regions: [region])], buses: [entry(aux, slots: [], regions: [])],
                                 master: entry(master, slots: [], regions: []), maximumFrames: frames,
                                 trackTargets: [-2, -1], renderOrder: [0, 1], stackMains: [false, false])
        let outL = UnsafeMutablePointer<Float>.allocate(capacity: frames), outR = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        let silence = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        silence.initialize(repeating: 0, count: frames)
        let midi = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1)
        midi.initialize(to: AUv3Unit.MIDIEventBytes())
        defer { outL.deallocate(); outR.deallocate(); silence.deallocate(); midi.deallocate() }
        var monitor = SmoothedValue(1)
        var host = HostTiming(tempo: 120, beat: 0, playing: true, recording: false, sampleRate: sr, valid: true)
        var position: Int64 = 0
        // Enough blocks for every smoother (mute's fade included) to settle.
        for _ in 0..<40 {
            host.frame = position
            snap.render(frames: frames, playing: true, host: host, positionFrames: position, monitorLevel: &monitor,
                        midi: UnsafePointer(midi), midiCount: 0, midiTarget: nil,
                        inputL: UnsafePointer(silence), inputR: UnsafePointer(silence), outL: outL, outR: outR)
            position += Int64(frames)
        }
        return (outL[frames - 1], outR[frames - 1])
    }

    static func sendModeEngineRegressions(_ check: (Bool, String) -> Void) {
        let fader = Float(Gain.linear(fromDecibels: Double(-12)))
        func near(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 1e-4 }
        // 0.8 in, the insert halves it: 0.4; the send is at 0.5.
        let post = 0.4 * 0.5 as Float
        let pre = renderSend(mode: .preFader, faderDB: -12, pan: -1)
        check(near(pre.0, post) && near(pre.1, post),
              String(format: "R SEND MODES: Pre Fader must carry the Audio FX's sound, before the fader and pan (got %.4f / %.4f)", pre.0, pre.1))
        let pf = renderSend(mode: .postFader, faderDB: -12, pan: -1)
        check(near(pf.0, post * fader) && near(pf.1, post * fader),
              String(format: "R SEND MODES: Post Fader must carry the Audio FX's sound at the fader's level, unpanned (got %.4f / %.4f)", pf.0, pf.1))
        let pp = renderSend(mode: .postPan, faderDB: -12, pan: -1)
        // Hard left, constant power (×√2 at the centre): left × √2, right silent.
        check(near(pp.0, post * fader * 1.41421356) && abs(pp.1) < 1e-5,
              String(format: "R SEND MODES: Post Pan must carry the Audio FX's sound after the fader and pan (got %.4f / %.4f)", pp.0, pp.1))
        let dry = renderSend(mode: .preFader, faderDB: 0, pan: 0, insert: false)
        check(near(dry.0, 0.8 * 0.5), "R SEND MODES: with no insert a send carries the source as it is")
        for m in SendMode.allCases {
            let muted = renderSend(mode: m, faderDB: 0, pan: 0, mute: true)
            check(abs(muted.0) < 1e-5 && abs(muted.1) < 1e-5, "R SEND MODES: a muted track must send nothing (\(m.title))")
        }
        // A moving fader: Post Fader follows it sample by sample, the same gain the track plays.
        let n = ChannelNode(id: UUID(), kind: .audio, maximumFrames: 64)
        n.configureSmoothing(sampleRate: 48000)
        let bus = ChannelNode(id: UUID(), kind: .bus, maximumFrames: 64)
        n.sends[0].set(1); n.sends[0].snap()
        n.sendMode[0] = .postFader
        n.fader.set(0.25)                       // gliding from 1 to 0.25
        for i in 0..<64 { n.left.pointer[i] = 1; n.right.pointer[i] = 1 }
        bus.left.clear(64); bus.right.clear(64)
        n.keepFaderTap(frames: 64, sendCount: 1)
        n.renderFaderAndPan(frames: 64, soloActive: false)
        n.send(into: bus, index: 0, frames: 64)
        var worst: Float = 0
        for i in 0..<64 { worst = max(worst, abs(bus.left.pointer[i] - n.left.pointer[i])) }
        check(n.tapGainRampUsed && worst < 1e-5 && bus.left.pointer[63] < bus.left.pointer[0],
              "R SEND MODES: a Post Fader send must follow a moving fader exactly (centre pan = the track's own level)")
        // No Post Fader send turned up: nothing is copied for it.
        n.sendMode[0] = .postPan
        n.keepFaderTap(frames: 64, sendCount: 1)
        check(!n.faderTapNeeded, "R SEND MODES: the Post Fader copy is only kept when a Post Fader send is turned up")
    }

    static func sendModeModelRegressions(_ check: (Bool, String) -> Void) {
        // Old projects: PRE = Pre Fader, POST = Post Pan (what POST always was).
        let legacy = #"{"name":"OLD","kind":"audio","sendLevels":[0.5,0.3],"sendPre":[true,false]}"#
        if let t = try? JSONDecoder().decode(Track.self, from: Data(legacy.utf8)) {
            check(t.sendMode(0) == .preFader && t.sendMode(1) == .postPan && t.sendMode(5) == .postPan,
                  "R SEND MODES: an old project's PRE / POST must open as Pre Fader / Post Pan")
        } else { check(false, "R SEND MODES: an old track with sendPre must still decode") }
        var t = Track(name: "NEW", kind: .audio)
        t.setSendMode(2, .postFader)
        if let data = try? JSONEncoder().encode(t), let back = try? JSONDecoder().decode(Track.self, from: data) {
            check(back.sendMode(2) == .postFader && back.sendMode(0) == .postPan, "R SEND MODES: send modes must save and open")
        } else { check(false, "R SEND MODES: a track with send modes must save and open") }
        check(SendMode.menuOrder == [.postPan, .postFader, .preFader], "R SEND MODES: the menu lists Post Pan, Post Fader, Pre Fader")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-SM-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let a = Track(name: "SM A", kind: .audio), b = Track(name: "SM B", kind: .audio)
        s.edit("SM tracks") { p in
            p.tracks.append(contentsOf: [a, b])
            p.buses = [Track(name: "AUX 1", kind: .bus), Track(name: "AUX 2", kind: .bus), Track(name: "AUX 3", kind: .bus)]
        }
        s.assignSend(a.id, slot: nil, toBus: 1)
        s.setSendMode(a.id, index: 1, .preFader)
        check(s.project.track(a.id)?.sendMode(1) == .preFader, "R SEND MODES: setting a send's mode must stick")
        let node = s.engine.uiSnapshot?.channel(a.id)
        check(node?.applied.sendModes[1] == .preFader, "R SEND MODES: the engine must be told the send's mode")
        s.undo()
        check(s.project.track(a.id)?.sendMode(1) == .postPan, "R SEND MODES: a mode change must be one undo step")
        s.redo()
        s.copySend(channelID: a.id, slot: 0)
        s.pasteSend(channelID: b.id, slot: nil)
        check(s.project.track(b.id)?.sendMode(1) == .preFader, "R SEND MODES: a pasted send must keep its mode")
        // Removing the first aux shifts every send down, modes too.
        s.setSendMode(a.id, index: 2, .postFader)
        if let first = s.project.buses.first?.id { s.removeSendBus(first) }
        check(s.project.track(a.id)?.sendMode(0) == .preFader && s.project.track(a.id)?.sendMode(1) == .postFader,
              "R SEND MODES: removing an aux must keep each send's mode with its aux")
        s.removeAllSends(a.id)
        check(s.project.track(a.id)?.sendModes.isEmpty == true, "R SEND MODES: Remove All Sends must reset the modes")
    }

    /// Adding an Audio FX that opens its window (PRISM EQ, DOWNSHIFT) must not crush the Tracks
    /// area or strand Quick Track's Track · Sends tabs.
    static func pluginDockTakeoverRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-PD-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let t = Track(name: "PD", kind: .audio)
        s.edit("PD track") { $0.tracks.append(t) }
        s.select(t.id)
        s.pluginAreaOpen = true
        s.mixerPaneOpen = true
        s.editorOpen = false
        let column: CGFloat = 900
        func tracksLeft() -> CGFloat {
            let layout = s.dockLayout(column: column)
            let bars = CGFloat(s.openDocks.filter { s.hasDragBar($0) }.count) * Session.dockBarHeight
            return column - layout.values.reduce(0, +) - bars
        }
        check(s.pluginDockContent == .quickTrack, "R PLUG-IN DOCK: Quick Track shows to begin with")
        let before = tracksLeft()
        if s.loadEffect(.internalModule(typeID: PrismEQStock.descriptor.typeID), channelID: t.id, into: nil) != nil {
            check(false, "R PLUG-IN DOCK: PRISM EQ must load into Audio FX"); return
        }
        guard case .window = s.pluginDockContent else { check(false, "R PLUG-IN DOCK: PRISM EQ still opens its window when added"); return }
        let after = tracksLeft()
        check(after >= before - 30, String(format: "R PLUG-IN DOCK: opening an added plug-in's window must not crush the Tracks area (%.0f → %.0f pt)", before, after))
        s.mixerPaneOpen = false
        let alone = tracksLeft()
        check(alone >= column * Session.tracksShareBesidePluginWindow - 1,
              String(format: "R PLUG-IN DOCK: beside a plug-in window the Tracks area keeps its share (%.0f pt)", alone))
        check(s.pluginWindowBackTitle == "Quick Track", "R PLUG-IN DOCK: the window's ‹ names Quick Track")
        s.backFromPluginWindows()
        check(s.pluginDockContent == .quickTrack && s.project.track(t.id)?.rack.quickLoaded.count == 1,
              "R PLUG-IN DOCK: ‹ goes back to Quick Track with the plug-in still in Audio FX")
        s.pluginTab = 1
        check(s.pluginDockContent == .quickTrack && s.pluginTab == 1, "R PLUG-IN DOCK: the Sends tab works again after an Audio FX is added")
    }
}
