// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation

// MARK: - Session: control surfaces
//
// The protocols are in Model/ControlSurfaces.swift, Model/SurfaceCodecs.swift and
// Model/SurfaceEncoder.swift; Engine/ControlSurfaceIO.swift takes the messages off the MIDI thread.
// Here: what each input does to the song (through the same setters the screen uses, so readouts,
// latch automation, groups, Learn MIDI and undo behave as if the control was moved by hand), and
// 20 times a second what every surface should show (`SurfaceState`), sent as only what changed.
//
// Strips follow the mixer's order (tracks, then aux buses); the master fader is the master. One
// bank is shared by every surface: the mixer protocol's main unit takes the first 8 strips of the
// bank, each extender or console unit the next 8, in the order the surfaces are listed in Settings.
// The knobs (V-Pots) are on one assignment for all: Pan, a Send, the selected track's Plug-in
// (8 parameters a page, the 32-knob unit 32), or Input Trim. Flip swaps faders and knobs.

/// Everything the surfaces need between frames. Main thread only.
final class ControlSurfaceHub: ObservableObject {
    enum Assign: Equatable {
        case pan, send(Int), plugin, trim
    }

    @Published var configs: [SurfaceConfig] = SurfaceStore.load()
    /// The learned surface listening for its next control, and which control.
    @Published var learning: (surface: UUID, control: LearnedControl)?
    /// Surfaces that answered (handshake, ping, or any input) since they were set up.
    @Published var online: Set<UUID> = []

    var bank = 0
    var assign: Assign = .pan
    /// Plug-in assignment: which filled slot of the selected track, and which page of 8 parameters.
    var pluginSlot = 0
    var pluginPage = 0
    var flip = false, zoom = false, scrub = false, shift = false, option = false
    /// Strips (global numbers; `SurfaceInput.master` = master) a hand is on, per surface.
    var touched: [UUID: Set<Int>] = [:]
    var lastSent: [UUID: SurfaceState] = [:]
    var gridPage: [UUID: GridPage] = [:]
    var gridOctave: [UUID: Int] = [:]
    var heldNotes: [UUID: [Int: Int]] = [:]        // pad (row × 8 + column) → note sounding
    var tick = 0
    var timer: Timer?
    var gestureEnd: DispatchWorkItem?
    /// A message shown on the displays for a moment (a mode change), and when it goes.
    var message = ""
    var messageUntil = 0.0
    #if canImport(CoreMIDI)
    lazy var output = ControlSurfaceOutput()
    #endif
}

extension Session {
    // MARK: Setup (Settings › MIDI › Control Surfaces)

    func startControlSurfaces() {
        engine.midiInput.surfaceRouter.deliver = { [weak self] d in self?.surfaceDelivered(d) }
        surfacesChanged(greet: true)
    }

    func addSurface(_ modelID: String) {
        guard let model = SurfaceCatalog.model(modelID) else { return }
        // The first MIDI source not already a surface's, so a plugged-in unit works at once.
        let taken = Set(surfaceHub.configs.map(\.input))
        let input = model.proto == .recordLight ? "" : (engine.midiInput.sourceNames.first { !taken.contains($0) } ?? "")
        var c = SurfaceConfig(modelID: modelID)
        c.input = input
        if model.proto == .recordLight { c.output = surfaceDestinations.first ?? "" }
        surfaceHub.configs.append(c)
        surfacesChanged(greet: true)
        flash("\(model.name.uppercased()) ADDED")
    }

    func removeSurface(_ id: UUID) {
        guard let c = surfaceHub.configs.first(where: { $0.id == id }) else { return }
        sendSurface(c, SurfaceEncoder.farewell(c, last: surfaceHub.lastSent[id]))
        surfaceHub.configs.removeAll { $0.id == id }
        surfaceHub.lastSent[id] = nil
        surfaceHub.online.remove(id)
        surfacesChanged(greet: false)
    }

    func updateSurface(_ id: UUID, _ change: (inout SurfaceConfig) -> Void) {
        guard let i = surfaceHub.configs.firstIndex(where: { $0.id == id }) else { return }
        let before = surfaceHub.configs[i]
        change(&surfaceHub.configs[i])
        let after = surfaceHub.configs[i]
        if before.enabled && (!after.enabled || before.outputName != after.outputName) {
            sendSurface(before, SurfaceEncoder.farewell(before, last: surfaceHub.lastSent[id]))
        }
        surfaceHub.lastSent[id] = nil
        surfacesChanged(greet: after.enabled)
    }

    /// LEARN beside a learned surface's control: the next control moved on that unit is it.
    func learnSurfaceControl(_ id: UUID, _ control: LearnedControl?) {
        if let control, !(surfaceHub.learning?.surface == id && surfaceHub.learning?.control == control) {
            surfaceHub.learning = (id, control)
        } else {
            surfaceHub.learning = nil
        }
        refreshSurfaceRouter()
    }

    func clearSurfaceControl(_ id: UUID, _ control: LearnedControl) {
        updateSurface(id) { $0.bindings.removeAll { $0.control == control } }
    }

    var surfaceDestinations: [String] {
        #if canImport(CoreMIDI)
        surfaceHub.output.refresh()
        return surfaceHub.output.destinationNames
        #else
        return []
        #endif
    }

    private func surfacesChanged(greet: Bool) {
        SurfaceStore.save(surfaceHub.configs)
        refreshSurfaceRouter()
        if greet {
            for c in surfaceHub.configs where c.enabled && surfaceHub.lastSent[c.id] == nil { sendSurface(c, SurfaceEncoder.greeting(c)) }
        }
        let anyOn = surfaceHub.configs.contains { $0.enabled }
        if anyOn && surfaceHub.timer == nil {
            let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.surfaceFrame() }
            RunLoop.main.add(t, forMode: .common)
            surfaceHub.timer = t
        } else if !anyOn {
            surfaceHub.timer?.invalidate()
            surfaceHub.timer = nil
        }
        settingsVersion += 1
    }

    func refreshSurfaceRouter() {
        engine.midiInput.surfaceRouter.configure(surfaceHub.configs, learning: surfaceHub.learning?.surface)
    }

    private func sendSurface(_ c: SurfaceConfig, _ messages: [[UInt8]]) {
        #if canImport(CoreMIDI)
        guard !c.outputName.isEmpty else { return }
        surfaceHub.output.send(messages, to: c.outputName)
        #endif
    }

    // MARK: Strips

    /// The mixer's channels in order: tracks, then aux buses.
    var surfaceChannels: [Track] { project.tracks + project.buses }

    /// Where a surface's first strip sits after the bank: fader units stack left to right.
    func surfaceOffset(_ id: UUID) -> Int {
        var offset = 0
        for c in surfaceHub.configs where c.enabled {
            if c.id == id { return offset }
            if let m = c.model, [.mixer, .mixerExtender, .console].contains(m.proto) { offset += m.strips }
        }
        return offset
    }

    private func surfaceChannel(_ id: UUID, _ strip: Int) -> Track? {
        if strip == SurfaceInput.master { return project.master }
        let i = surfaceHub.bank + surfaceOffset(id) + strip
        let channels = surfaceChannels
        return channels.indices.contains(i) ? channels[i] : nil
    }

    /// The selected track's plug-ins that have parameters, in rack order.
    private var surfacePluginSlots: [RackSlot] {
        guard let id = selectedChannelID, let t = project.track(id) else { return [] }
        return t.rack.slots.compactMap { $0 }.filter { !$0.automatableParameters.isEmpty }
    }

    private var surfacePlugin: RackSlot? {
        let slots = surfacePluginSlots
        guard !slots.isEmpty else { return nil }
        return slots[min(surfaceHub.pluginSlot, slots.count - 1)]
    }

    // MARK: Inputs

    func surfaceDelivered(_ d: ControlSurfaceRouter.Delivery) {
        switch d {
        case .learned(let id, let m):
            guard let learning = surfaceHub.learning, learning.surface == id, let key = SurfaceKey(m) else { return }
            surfaceHub.learning = nil
            updateSurface(id) { c in
                c.bindings.removeAll { $0.key == key || $0.control == learning.control }
                var relative = false
                if case .knob = learning.control { relative = m.status & 0xF0 == 0xB0 && SurfaceDecoder.looksRelative(m.data2) }
                c.bindings.append(LearnedBinding(key: key, control: learning.control, relative: relative))
            }
            flash("\(key.label) → \(learning.control.label.uppercased())")
        case .inputs(let id, let inputs):
            guard let c = surfaceHub.configs.first(where: { $0.id == id }) else { return }
            if !surfaceHub.online.contains(id) { surfaceHub.online.insert(id) }
            for input in inputs { surfaceInput(c, input) }
        }
    }

    private func surfaceInput(_ c: SurfaceConfig, _ input: SurfaceInput) {
        let hub = surfaceHub
        switch input {
        case .online: break
        case .reply(let bytes): sendSurface(c, [bytes])
        case .touch(let strip, let down):
            var set = hub.touched[c.id] ?? []
            if down {
                set.insert(strip)
                hub.gestureEnd?.cancel(); hub.gestureEnd = nil
                endMIDIGesture()
                if gestureBefore == nil { beginGesture() }
            } else {
                set.remove(strip)
                if set.isEmpty && gestureBefore != nil { endGesture(label: "Surface Fader") }
                hub.lastSent[c.id] = nil                                // put the fader back where the song has it
            }
            hub.touched[c.id] = set
        case .fader(let strip, let value):
            guard let ch = surfaceChannel(c.id, strip) else { return }
            surfaceMove(c) {
                if hub.flip && strip != SurfaceInput.master { setSurfaceKnob(c, strip, channel: ch, to: value) }
                else { setFader(ch.id, decibels: LongFader.decibels(forPosition: value)) }
            }
        case .knob(let strip, let delta):
            guard delta != 0 else { return }
            surfaceMove(c) { turnSurfaceKnob(c, strip, delta: delta) }
        case .knobAt(let strip, let value):
            surfaceMove(c) {
                guard let ch = surfaceChannel(c.id, strip) else { return }
                setSurfaceKnob(c, strip, channel: ch, to: value)
            }
        case .knobPress(let strip):
            pressSurfaceKnob(c, strip)
        case .strip(let button, let strip, let down):
            guard down, let ch = surfaceChannel(c.id, strip) else { return }
            endMIDIGesture()
            switch button {
            case .select: selectTrackFromHeader(ch.id)
            case .mute: setMute(ch.id, !ch.mute)
            case .solo: if hub.option { exclusiveSolo(ch.id) } else { setSolo(ch.id, !ch.solo) }
            case .arm: if ch.id != project.master.id { setArmed(ch.id, !ch.recordArmed) }
            }
        case .button(let f, let down):
            if f == .shift { hub.shift = down; return }
            if f == .option { hub.option = down; return }
            guard down else { return }
            endMIDIGesture()
            pressSurfaceButton(c, f)
        case .jog(let delta):
            guard delta != 0 else { return }
            if hub.zoom { zoomBySurface(delta); return }
            let step = hub.scrub ? 0.25 : 1.0
            if takeInProgress { return }
            scrubPlayhead(to: max(0, playheadBeats + Double(delta) * step))
            endScrub()
        case .pad(let row, let column, let velocity):
            surfacePad(c, row: row, column: column, velocity: velocity)
        }
    }

    /// A move from a surface: one undo step per gesture, closed by the hand leaving the fader, or
    /// half a second after the last move on surfaces without touch.
    private func surfaceMove(_ c: SurfaceConfig, _ apply: () -> Void) {
        if gestureBefore == nil { endMIDIGesture(); beginGesture() }
        apply()
        guard (surfaceHub.touched[c.id] ?? []).isEmpty else { return }
        surfaceHub.gestureEnd?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.surfaceHub.gestureEnd = nil
            if self.surfaceHub.touched.values.allSatisfy({ $0.isEmpty }) && self.gestureBefore != nil { self.endGesture(label: "Surface") }
        }
        surfaceHub.gestureEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    // MARK: Knobs

    /// The plug-in parameter a knob drives in the Plug-in assignment.
    private func surfaceParameter(_ c: SurfaceConfig, _ strip: Int) -> ParameterSpec? {
        guard let slot = surfacePlugin else { return nil }
        let perPage = c.model?.proto == .encoders32 ? 32 : 8
        let i = surfaceHub.pluginPage * perPage + strip
        let params = slot.automatableParameters
        return params.indices.contains(i) ? params[i] : nil
    }

    private func turnSurfaceKnob(_ c: SurfaceConfig, _ strip: Int, delta: Int) {
        let fine = surfaceHub.shift
        if surfaceHub.flip, let ch = surfaceChannel(c.id, strip) {
            let p = LongFader.position(forDecibels: ch.faderDecibels) + Double(delta) * (fine ? 0.002 : 0.01)
            setFader(ch.id, decibels: LongFader.decibels(forPosition: p))
            return
        }
        let step = Double(delta) * (fine ? 0.002 : 0.01)
        switch surfaceHub.assign {
        case .plugin:
            guard let slot = surfacePlugin, let spec = surfaceParameter(c, strip) else { return }
            let now = slot.baseValue(spec.id) ?? spec.defaultValue
            if spec.isSwitch || !spec.stepNames.isEmpty {
                let next = min(max(now + Double(delta.signum()), spec.minimum), spec.maximum)
                setPluginControl(slot.instanceID, spec.id, next)
            } else {
                setPluginControl(slot.instanceID, spec.id, spec.denormalized(min(max(spec.normalized(now) + step, 0), 1)))
            }
        default:
            guard let ch = surfaceChannel(c.id, strip) else { return }
            setSurfaceKnob(c, strip, channel: ch, to: min(max(surfaceKnobValue(ch) + step, 0), 1))
        }
    }

    /// The knob's target on `ch`, 0…1.
    private func surfaceKnobValue(_ ch: Track) -> Double {
        switch surfaceHub.assign {
        case .pan, .plugin: return (ch.pan + 1) / 2
        case .send(let i): return ch.sendLevels.indices.contains(i) ? ch.sendLevels[i] : 0
        case .trim: return (ch.inputTrimDecibels + 24) / 48
        }
    }

    private func setSurfaceKnob(_ c: SurfaceConfig, _ strip: Int, channel ch: Track, to v: Double) {
        let v = min(max(v, 0), 1)
        switch surfaceHub.assign {
        case .pan: setPan(ch.id, v * 2 - 1)
        case .send(let i): if ch.id != project.master.id { setSend(ch.id, index: i, level: v) }
        case .trim: setTrim(ch.id, decibels: v * 48 - 24)
        case .plugin:
            guard let slot = surfacePlugin, let spec = surfaceParameter(c, strip) else { return }
            setPluginControl(slot.instanceID, spec.id, spec.denormalized(v))
        }
    }

    /// A knob's push: back to centre / off / the parameter's default.
    private func pressSurfaceKnob(_ c: SurfaceConfig, _ strip: Int) {
        endMIDIGesture()
        beginGesture()
        switch surfaceHub.assign {
        case .plugin:
            if let slot = surfacePlugin, let spec = surfaceParameter(c, strip) { setPluginControl(slot.instanceID, spec.id, spec.defaultValue) }
        case .pan:
            if let ch = surfaceChannel(c.id, strip) { setPan(ch.id, 0) }
        case .send(let i):
            if let ch = surfaceChannel(c.id, strip), ch.id != project.master.id {
                let now = ch.sendLevels.indices.contains(i) ? ch.sendLevels[i] : 0
                setSend(ch.id, index: i, level: now > 0 ? 0 : 1)
            }
        case .trim:
            if let ch = surfaceChannel(c.id, strip) { setTrim(ch.id, decibels: 0) }
        }
        endGesture(label: "Surface Knob")
    }

    // MARK: Buttons

    private func surfaceSay(_ text: String) {
        surfaceHub.message = text
        surfaceHub.messageUntil = ProcessInfo.processInfo.systemUptime + 1.5
        flash(text.uppercased())
    }

    private func moveSurfaceBank(_ by: Int) {
        let count = surfaceChannels.count
        let next = min(max(surfaceHub.bank + by, 0), max(0, count - 1))
        guard next != surfaceHub.bank else { return }
        surfaceHub.bank = next
        surfaceSay("TRACKS \(next + 1)–\(min(count, next + 8))")
    }

    private func selectSurfaceNeighbour(_ by: Int) {
        let channels = surfaceChannels
        guard !channels.isEmpty else { return }
        let now = selectedChannelID.flatMap { id in channels.firstIndex { $0.id == id } } ?? -1
        let next = min(max(now + by, 0), channels.count - 1)
        selectTrackFromHeader(channels[next].id)
        // Keep the selected track inside the bank.
        if next < surfaceHub.bank { surfaceHub.bank = next } else if next >= surfaceHub.bank + 8 { surfaceHub.bank = next - 7 }
    }

    private func zoomBySurface(_ delta: Int) {
        var map = arrangeScroll.map
        map.pointsPerBeat = min(max(map.pointsPerBeat * pow(1.08, Double(delta)), 2), 2000)
        setArrangementZoom(map, width: arrangeScroll.lanesViewWidth)
    }

    private func pressSurfaceButton(_ c: SurfaceConfig, _ f: SurfaceFunction) {
        let hub = surfaceHub
        switch f {
        case .play: if !isTransportPlaying { play() }
        case .stop: if isTransportPlaying || takeInProgress { stop() } else { returnToStart() }
        case .record: recordButton()
        case .rewind: nudge(bars: -1)
        case .forward: nudge(bars: 1)
        case .cycle: toggleLoop()
        case .click: toggleMetronome()
        case .returnToStart: returnToStart()
        case .goToEnd: locate(beats: project.songEndBeats)
        case .capture: captureRecording()
        case .punch: togglePunch()
        case .countIn: toggleCountIn()
        case .undo: if hub.shift { redo() } else { undo() }
        case .redo: redo()
        case .save: if save() { flash("SAVED") }
        case .bankLeft:
            if hub.assign == .plugin && c.model?.proto != .grid { hub.pluginPage = max(0, hub.pluginPage - 1); surfaceSay("PAGE \(hub.pluginPage + 1)") }
            else { moveSurfaceBank(-8) }
        case .bankRight:
            if hub.assign == .plugin && c.model?.proto != .grid {
                let perPage = c.model?.proto == .encoders32 ? 32 : 8
                let count = surfacePlugin?.automatableParameters.count ?? 0
                if (hub.pluginPage + 1) * perPage < count { hub.pluginPage += 1; surfaceSay("PAGE \(hub.pluginPage + 1)") }
            } else { moveSurfaceBank(8) }
        case .channelLeft:
            if hub.assign == .plugin { stepSurfacePlugin(-1) } else { moveSurfaceBank(-1) }
        case .channelRight:
            if hub.assign == .plugin { stepSurfacePlugin(1) } else { moveSurfaceBank(1) }
        case .up:
            if c.model?.proto == .grid && hub.gridPage[c.id] == .keys { shiftGridOctave(c, 1) } else { selectSurfaceNeighbour(-1) }
        case .down:
            if c.model?.proto == .grid && hub.gridPage[c.id] == .keys { shiftGridOctave(c, -1) } else { selectSurfaceNeighbour(1) }
        case .left: if hub.zoom { zoomBySurface(-4) } else { nudge(bars: -1) }
        case .right: if hub.zoom { zoomBySurface(4) } else { nudge(bars: 1) }
        case .zoom: hub.zoom.toggle(); surfaceSay(hub.zoom ? "ZOOM ON" : "ZOOM OFF")
        case .scrub: hub.scrub.toggle(); surfaceSay(hub.scrub ? "SCRUB: FINE" : "SCRUB: BARS")
        case .flip: hub.flip.toggle(); surfaceSay(hub.flip ? "FLIP: FADERS ON KNOBS" : "FLIP OFF")
        case .assignPan: hub.assign = .pan; surfaceSay("KNOBS: PAN")
        case .assignSends:
            let buses = max(project.buses.count, 1)
            if case .send(let i) = hub.assign { hub.assign = .send((i + 1) % buses) } else { hub.assign = .send(0) }
            if case .send(let i) = hub.assign { surfaceSay("KNOBS: SEND \(i + 1)" + (project.buses.indices.contains(i) ? " · \(project.buses[i].name)" : "")) }
        case .assignPlugin:
            hub.assign = .plugin; hub.pluginPage = 0
            surfaceSay(surfacePlugin.map { "KNOBS: \($0.displayName)" } ?? "NO PLUG-IN ON THIS TRACK")
        case .assignTrack: hub.assign = .trim; surfaceSay("KNOBS: INPUT TRIM")
        case .autoOff, .autoRead, .autoTouch, .autoLatch, .autoWrite, .autoTrim:
            guard let id = selectedChannelID, let mode = surfaceAutomationMode(f, shift: hub.shift) else { return }
            setAutomationMode(id, mode)
        case .shift, .option: break
        case .mixer: toggleMixerPane()
        case .editor: toggleEditor()
        case .soloClear: clearAllSolos()
        case .muteClear: if anyMute { toggleMuteAll() }
        case .playbackMode: togglePlaybackMode()
        case .gridMix, .gridVolume, .gridPan, .gridKeys:
            let page: GridPage = f == .gridMix ? .mix : f == .gridVolume ? .volume : f == .gridPan ? .pan : .keys
            releaseGridNotes(c)
            hub.gridPage[c.id] = page
            flash("GRID: \(page.rawValue.uppercased())")
        }
    }

    /// The automation key's mode (Shift + Read is Off on surfaces with no Off key).
    func surfaceAutomationMode(_ f: SurfaceFunction, shift: Bool) -> AutomationMode? {
        switch f {
        case .autoOff: return .off
        case .autoRead: return shift ? .off : .read
        case .autoTouch: return .touch
        case .autoLatch: return .latch
        case .autoWrite: return .write
        case .autoTrim: return .trim
        default: return nil
        }
    }

    private func stepSurfacePlugin(_ by: Int) {
        let slots = surfacePluginSlots
        guard !slots.isEmpty else { surfaceSay("NO PLUG-IN ON THIS TRACK"); return }
        surfaceHub.pluginSlot = min(max(surfaceHub.pluginSlot + by, 0), slots.count - 1)
        surfaceHub.pluginPage = 0
        surfaceSay("KNOBS: \(slots[surfaceHub.pluginSlot].displayName)")
    }

    // MARK: Grid pads

    private func surfacePad(_ c: SurfaceConfig, row: Int, column: Int, velocity: Int) {
        let page = surfaceHub.gridPage[c.id] ?? .mix
        switch page {
        case .keys:
            let pad = row * 8 + column
            let port = engine.midiInput.portID(named: c.input)
            if velocity > 0 {
                let note = SurfaceEncoder.keyNote(row: row, column: column, root: project.key.root,
                                                  scale: project.key.scale.degrees, octave: surfaceHub.gridOctave[c.id] ?? 1)
                surfaceHub.heldNotes[c.id, default: [:]][pad] = note
                engine.midiInput.push(status: 0x90, data1: UInt8(note), data2: UInt8(min(velocity, 127)), port: port)
            } else if let note = surfaceHub.heldNotes[c.id]?[pad] {
                surfaceHub.heldNotes[c.id]?[pad] = nil
                engine.midiInput.push(status: 0x80, data1: UInt8(note), data2: 0, port: port)
            }
        case .mix:
            guard velocity > 0 else { return }
            if row < 4 { return }
            surfaceInput(c, .strip([StripButton.mute, .solo, .arm, .select][row - 4], strip: column, down: true))
        case .volume:
            guard velocity > 0, let ch = surfaceChannel(c.id, column) else { return }
            beginGesture()
            setFader(ch.id, decibels: LongFader.decibels(forPosition: row == 0 && LongFader.position(forDecibels: ch.faderDecibels) < 0.13 ? 0 : Double(row + 1) / 8))
            endGesture(label: "Surface Volume")
        case .pan:
            guard velocity > 0, let ch = surfaceChannel(c.id, column) else { return }
            beginGesture()
            setPan(ch.id, (Double(row) - 3.5) / 3.5)
            endGesture(label: "Surface Pan")
        }
    }

    private func shiftGridOctave(_ c: SurfaceConfig, _ by: Int) {
        releaseGridNotes(c)
        let next = min(max((surfaceHub.gridOctave[c.id] ?? 1) + by, -2), 6)
        surfaceHub.gridOctave[c.id] = next
        flash("GRID KEYS: OCTAVE \(next >= 0 ? "+" : "")\(next)")
    }

    private func releaseGridNotes(_ c: SurfaceConfig) {
        let port = engine.midiInput.portID(named: c.input)
        for note in (surfaceHub.heldNotes[c.id] ?? [:]).values { engine.midiInput.push(status: 0x80, data1: UInt8(note), data2: 0, port: port) }
        surfaceHub.heldNotes[c.id] = [:]
    }

    // MARK: Frames: what every surface should show

    private func surfaceFrame() {
        let hub = surfaceHub
        hub.tick &+= 1
        if !hub.message.isEmpty && ProcessInfo.processInfo.systemUptime > hub.messageUntil { hub.message = "" }
        for c in hub.configs where c.enabled {
            let state = surfaceState(c)
            let touched = hub.touched[c.id] ?? []
            let messages = SurfaceEncoder.frame(c, old: hub.lastSent[c.id], new: state, touched: touched, tick: hub.tick)
            hub.lastSent[c.id] = state
            if !messages.isEmpty { sendSurface(c, messages) }
        }
    }

    func surfaceState(_ c: SurfaceConfig) -> SurfaceState {
        let hub = surfaceHub
        var s = SurfaceState()
        guard let model = c.model else { return s }
        let playing = isTransportPlaying
        s.recording = takeInProgress
        s.timecode = SurfaceMath.timecode(beats: playheadBeats, beatsPerBar: project.timeSignature.beatsPerBar)
        s.message = hub.message
        s.master = LongFader.position(forDecibels: project.master.faderDecibels)
        var lights: Set<SurfaceFunction> = []
        if playing { lights.insert(.play) }
        if takeInProgress { lights.insert(.record) }
        if !playing { lights.insert(.stop) }
        if project.transport.loopEnabled { lights.insert(.cycle) }
        if metronomeOn { lights.insert(.click) }
        if punchOn { lights.insert(.punch) }
        if anySolo { lights.insert(.soloClear) }
        if anyMute { lights.insert(.muteClear) }
        if hub.flip { lights.insert(.flip) }
        if hub.zoom { lights.insert(.zoom) }
        if hub.scrub { lights.insert(.scrub) }
        if hub.shift { lights.insert(.shift) }
        if hub.option { lights.insert(.option) }
        switch hub.assign {
        case .pan: lights.insert(.assignPan); s.assignment = "PN"
        case .send(let i): lights.insert(.assignSends); s.assignment = "S\(i + 1)"
        case .plugin: lights.insert(.assignPlugin); s.assignment = "PI"
        case .trim: lights.insert(.assignTrack); s.assignment = "TR"
        }
        if let id = selectedChannelID, let mode = project.track(id)?.automationMode {
            switch mode {
            case .off: lights.insert(.autoOff)
            case .read: lights.insert(.autoRead)
            case .touch: lights.insert(.autoTouch)
            case .latch: lights.insert(.autoLatch)
            case .write: lights.insert(.autoWrite)
            case .trim: lights.insert(.autoTrim)
            }
        }
        s.lights = lights
        s.gridPage = hub.gridPage[c.id] ?? .mix
        s.gridOctave = hub.gridOctave[c.id] ?? 1
        s.keyRoot = project.key.root
        s.scale = project.key.scale.degrees
        s.heldNotes = Set((hub.heldNotes[c.id] ?? [:]).values)

        let offset = surfaceOffset(c.id)
        let channels = surfaceChannels
        let plugin = hub.assign == .plugin ? surfacePlugin : nil
        let params = plugin?.automatableParameters ?? []
        let perPage = model.proto == .encoders32 ? 32 : 8
        s.strips = (0..<model.strips).map { i in
            var st = SurfaceStrip()
            let g = hub.bank + offset + i
            let ch = channels.indices.contains(g) ? channels[g] : nil
            if let ch {
                st.exists = true
                st.name = ch.name
                st.fader = LongFader.position(forDecibels: ch.faderDecibels)
                switch hub.assign {
                case .pan, .plugin: st.ring = (ch.pan + 1) / 2; st.ringStyle = .centred; st.value = PanReadout.signed(ch.pan)
                case .send(let k):
                    let level = ch.sendLevels.indices.contains(k) ? ch.sendLevels[k] : 0
                    st.ring = level; st.ringStyle = .fill
                    st.value = level <= 0.0001 ? "OFF" : PanReadout.decibels(MixGroups.sendDecibels(level))
                case .trim: st.ring = (ch.inputTrimDecibels + 24) / 48; st.ringStyle = .centred; st.value = PanReadout.decibels(ch.inputTrimDecibels)
                }
                st.select = selectedChannelID == ch.id || selectedTrackIDs.contains(ch.id)
                st.mute = ch.mute; st.solo = ch.solo; st.arm = ch.recordArmed
                if let t = engine.publishedChannels[ch.id] { st.meter = SurfaceMath.meter(peak: max(t.peakLeft, t.peakRight)) }
            }
            // Plug-in assignment: the knobs and the display are the selected track's plug-in.
            if let plugin {
                let p = hub.pluginPage * perPage + i
                if params.indices.contains(p) {
                    let spec = params[p]
                    let v = plugin.baseValue(spec.id) ?? spec.defaultValue
                    st.exists = true
                    st.name = spec.label
                    st.ring = spec.normalized(v); st.ringStyle = .dot
                    st.value = spec.formatted(v)
                } else if ch != nil {
                    st.ring = 0; st.value = ""
                }
            }
            if hub.flip && ch != nil { let f = st.fader; st.fader = st.ring; st.ring = f; st.ringStyle = .fill }
            return st
        }
        return s
    }
}
