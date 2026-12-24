// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation
import UIKit

// MARK: - What an approved face drives
//
// UI/PluginWebFace.swift runs the approved face; a source is the plug-in behind it: its
// parameters (read, written, one undo step per touch), the changes to watch, its live input and
// the slot it plays in. One source per kind of built-in plug-in.

@MainActor
protocol PluginFaceSource: AnyObject {
    /// The approved face's name (Resources/PluginFaces).
    var faceName: String { get }
    var faceSpecs: [ParameterSpec] { get }
    func faceValue(_ s: ParameterSpec) -> Double
    func faceSet(_ s: ParameterSpec, _ v: Double)
    func faceBegin()
    func faceEnd()
    /// Fires when any value changes outside the face (preset, undo, automation, MIDI learn).
    var faceChanges: AnyPublisher<Void, Never> { get }
    /// Values move every frame (automation lanes play).
    var faceAutomated: Bool { get }
    /// The slot's input (nil: a MIDI FX, whose face runs on the clock alone).
    var faceTap: KitFaceTap? { get }
    var faceRate: Double { get }
    /// The slot this plug-in plays in (power key, Dry / wet).
    func faceSlot(in session: Session) -> UUID?
    /// A face that keeps its whole state in one object (PRISM EQ); nil for the rest.
    var faceState: [String: Any]? { get }
    func faceApply(_ state: [String: Any])
    /// About ten times a second.
    func faceTick()
    /// A key on the face that does something once: RESET, PING, ANALYZE, IMPORT AUDIO; TIMEBOMB's
    /// JOG with how far back it is turned (beats, below 0 when let go). dbface_host.js `ACT`.
    func faceAct(_ name: String, _ value: Double)
    /// A face key that sends more than one number (PRISM EQ's instances panel dragging another
    /// instance's band: its row, slot, frequency and gain).
    func faceAct(_ name: String, fields: [String: Any])
    /// What the face draws that the song keeps in the plug-in's extras (Model/PluginFaceExtras.swift).
    var faceExtras: [String: [Double]]? { get }
    func faceApplyExtras(_ x: [String: [Double]])
    /// A line of text the face shows for the plug-in (FINISHER's reference name).
    var faceNote: String? { get }
    /// A script to run about thirty times a second, while the face wants live data the plug-in
    /// alone can't give (PRISM EQ's measured analyzer and movement, its instances panel); nil
    /// the rest of the time.
    func faceLive(in session: Session?) -> String?
    /// The face went away (its window closed).
    func faceClosed()
    /// The control Insta-Master's hand is on (a parameter ID; nil: none): the face turns to its
    /// page and marks it. nil for plug-ins Insta-Master never works.
    var faceHand: AnyPublisher<String?, Never>? { get }
    /// The numbers the plug-in writes for its face after each block (cuts per band, levels);
    /// nil: none. Native faces (UI/NativeFaceView.swift).
    var faceMeters: [Float]? { get }
    /// The plug-in's gain reduction now (dB, 0 or more).
    var faceReduction: Float { get }
    /// A curve the plug-in works out from its state (MIRROR EQ's match curve, dB per band).
    var faceCurve: [Double]? { get }
    /// A native face of the plug-in's own (PRISM EQ); nil: the one `NativeFaces` makes by name.
    func nativeDesign() -> FaceDesign?
    /// A readout that isn't the parameter's own formatting (PRISM EQ's attack in ms); nil: its own.
    func faceText(_ id: String, _ value: Double) -> String?
    /// Items the native face's options menu adds (PRISM EQ's side chain, its other instances).
    func faceMenu(in session: Session?) -> [UIMenuElement]
    /// Reset to Default in one step; false: the face sets every parameter to its default.
    func faceResetAll() -> Bool
    /// A MIDI FX's notes and controllers lately, written into its native face's feed; true when
    /// anything moved since the last call.
    func faceMidi(_ feed: MidiFaceFeed) -> Bool
}

extension PluginFaceSource {
    var faceAutomated: Bool { false }
    var faceState: [String: Any]? { nil }
    func faceApply(_ state: [String: Any]) {}
    func faceTick() {}
    func faceAct(_ name: String, _ value: Double) {}
    func faceAct(_ name: String, fields: [String: Any]) {}
    var faceExtras: [String: [Double]]? { nil }
    func faceApplyExtras(_ x: [String: [Double]]) {}
    var faceNote: String? { nil }
    func faceLive(in session: Session?) -> String? { nil }
    func faceClosed() {}
    var faceHand: AnyPublisher<String?, Never>? { nil }
    var faceMeters: [Float]? { nil }
    var faceReduction: Float { 0 }
    var faceCurve: [Double]? { nil }
    func nativeDesign() -> FaceDesign? { nil }
    func faceText(_ id: String, _ value: Double) -> String? { nil }
    func faceMenu(in session: Session?) -> [UIMenuElement] { [] }
    func faceResetAll() -> Bool { false }
    func faceMidi(_ feed: MidiFaceFeed) -> Bool { false }
}

// MARK: Kit Audio FX

final class KitFaceSource: PluginFaceSource {
    let instance: KitInstance
    /// LOCKSTEP: the last seconds of both tracks, kept by the DSP for ANALYZE.
    private var capture: LockstepCapture?
    private var analysing = false
    /// OUTPOST / I/O: a PING sent; the latency it measures is written once it is heard.
    private var pinged = false
    /// IMPORT AUDIO (MIRROR EQ's and FINISHER's reference, DUST's sound): the window's file picker.
    var onImport: (() -> Void)?

    init(_ instance: KitInstance) {
        self.instance = instance
        if instance.definition.typeID == "danger.lockstep" {
            let c = LockstepCapture()
            instance.hand(c)
            capture = c
        }
    }

    var faceName: String { instance.definition.name }
    var faceSpecs: [ParameterSpec] { instance.definition.params.map(\.spec) }
    var faceTap: KitFaceTap? { instance.mailbox.faceTap }
    var faceRate: Double { instance.sampleRate }
    var faceAutomated: Bool { instance.mailbox.anyAutomated }
    var faceChanges: AnyPublisher<Void, Never> { instance.model.objectWillChange.map { _ in () }.eraseToAnyPublisher() }
    var faceHand: AnyPublisher<String?, Never>? { instance.model.hand.eraseToAnyPublisher() }

    /// The value the plug-in plays now: automated where a lane drives it, else its own.
    func faceValue(_ s: ParameterSpec) -> Double {
        let i = instance.definition.i(s.id.rawValue)
        if instance.mailbox.anyAutomated {
            let a = instance.mailbox.automatedNow()
            if i < a.count, !a[i].isNaN { return a[i] }
        }
        return instance.model.values[i]
    }
    func faceSet(_ s: ParameterSpec, _ v: Double) { instance.model.set(s.id.rawValue, v) }
    func faceBegin() { instance.model.beginGesture() }
    func faceEnd() { instance.model.endGesture() }
    func faceSlot(in session: Session) -> UUID? { session.engine.stockInstanceID(of: instance) }

    func faceAct(_ name: String, _ value: Double) {
        switch (instance.definition.typeID, name) {
        case ("danger.lufsmeter", "RESET"):
            instance.hand(LufsMeter.Reset())
        case ("danger.levelmeter", "RESET PEAK · CLIP"):
            instance.hand(LevelMeter.Reset())
        case ("danger.outpost", "PING"), ("danger.studioio", "PING"):
            pinged = true
            instance.hand(Outpost.Ping())
        case ("danger.lockstep", "ANALYZE"):
            analyse()
        case (_, "IMPORT AUDIO"):
            if instance.definition.takesAudio { onImport?() }
        case (Timebomb.typeID, "JOG"):
            // The scratch wheel: how far back the finger has turned it, while it is held.
            guard let dsp = instance.processor?.dsp as? TimebombDSP else { return }
            dsp.jog[0] = max(value, 0)
            dsp.jog[1] = value >= 0 ? 1 : 0
        default:
            break
        }
    }

    var faceMeters: [Float]? { instance.mailbox.readMeters() }
    var faceReduction: Float { instance.mailbox.gainReduction }
    var faceCurve: [Double]? {
        guard instance.definition.typeID == "danger.mirror" else { return nil }
        return MirrorEQ.curve(values: instance.playingValues, extras: instance.model.extras)
    }

    var faceExtras: [String: [Double]]? {
        let m = instance.model
        return PluginFaceExtras.read(instance.definition.typeID, value: { m.value($0) }, extras: m.extras)
    }

    /// A line drawn or a pattern painted on the face: saved in the song inside the touch (one undo step).
    func faceApplyExtras(_ x: [String: [Double]]) {
        let d = instance.definition
        instance.model.setMany("\(d.name.capitalized) Edit") { values, extras in
            PluginFaceExtras.write(d.typeID, x, index: { id in d.params.firstIndex { $0.spec.id.rawValue == id } }, values: &values, extras: &extras)
        }
    }

    var faceNote: String? {
        guard instance.definition.typeID == "danger.finisher" else { return nil }
        return instance.model.extras.strings["referenceName"] ?? "No reference"
    }

    /// OUTPOST / I/O: when the PING comes back, its round trip becomes LATENCY (one undo step).
    func faceTick() {
        guard pinged else { return }
        let state = instance.mailbox.meters[Outpost.Meter.ping]
        if state == Outpost.PingState.failed { pinged = false; return }
        let heard = instance.mailbox.meters[Outpost.Meter.measured]
        guard state == Outpost.PingState.heard, heard > 0 else { return }
        pinged = false
        instance.model.set("outpost.latency", Double(heard))
    }

    /// LOCKSTEP: finds the delay, polarity and phase turn between the two tracks from the last
    /// seconds played, off the main thread, and sets DELAY, INVERT and ROTATE as one undo step.
    private func analyse() {
        guard let capture, !analysing else { return }
        let rate = instance.sampleRate
        let (track, key) = capture.read(LockstepCapture.size)
        guard track.count >= Int(rate) else { return }
        analysing = true
        let model = instance.model, d = instance.definition
        DispatchQueue.global(qos: .userInitiated).async {
            let f = Lockstep.analyse(track: track, key: key, rate: rate)
            DispatchQueue.main.async { [weak self] in
                self?.analysing = false
                guard let f else { return }
                model.setMany("Analyze Alignment") { values, _ in
                    values[d.i("ls.delay")] = f.delayMs
                    values[d.i("ls.invert")] = f.invert ? 1 : 0
                    values[d.i("ls.rotate")] = f.rotateDegrees
                }
            }
        }
    }
}

// MARK: DOWNSHIFT

final class DownshiftFaceSource: PluginFaceSource {
    let instance: DownshiftInstance
    init(_ instance: DownshiftInstance) { self.instance = instance }

    var faceName: String { DownshiftStock.descriptor.displayName }
    var faceSpecs: [ParameterSpec] { DownshiftParam.specs }
    var faceTap: KitFaceTap? { instance.faceTap }
    var faceRate: Double { instance.faceTap.sampleRate }
    var faceChanges: AnyPublisher<Void, Never> { instance.model.objectWillChange.map { _ in () }.eraseToAnyPublisher() }

    func faceValue(_ s: ParameterSpec) -> Double {
        DownshiftParam.index(of: s.id).map { DownshiftParam.value($0, in: instance.model.patch) } ?? s.defaultValue
    }
    func faceSet(_ s: ParameterSpec, _ v: Double) {
        guard let i = DownshiftParam.index(of: s.id) else { return }
        var values = [Double](repeating: .nan, count: DownshiftParam.count)
        values[i] = v
        instance.model.set(s.label) { $0 = DownshiftParam.applying(values, to: $0) }
    }
    func faceBegin() { instance.model.beginGesture() }
    func faceEnd() { instance.model.endGesture() }
    func faceSlot(in session: Session) -> UUID? { session.engine.stockInstanceID(of: instance) }
}

// MARK: RED CLIP

final class RedClipFaceSource: PluginFaceSource {
    let instance: RedClipInstance
    init(_ instance: RedClipInstance) { self.instance = instance }

    var faceName: String { RedClipStock.descriptor.displayName }
    var faceSpecs: [ParameterSpec] { Self.specs }

    /// RED CLIP's parameters as its approved face names them: the face reads RED, RED MODE, FIRE
    /// and UNITY GAIN, and its on / off switches are switches, not two-step choices.
    private static let faceLabels = ["GOLD": "RED", "GOLD MODE": "RED MODE", "ALCHEMY": "FIRE", "UNITY": "UNITY GAIN"]
    private static let specs: [ParameterSpec] = RedClipStock.parameters.map { s in
        let label = faceLabels[s.label] ?? s.label
        if s.unit == .steps, s.minimum == 0, s.maximum == 1, s.stepNames.last == "ON" {
            return .toggle(s.id, label: label, defaultOn: s.defaultValue >= 0.5)
        }
        return ParameterSpec(id: s.id, label: label, minimum: s.minimum, maximum: s.maximum, defaultValue: s.defaultValue,
                             unit: s.unit, taper: s.taper, stepNames: s.stepNames, smoothingSeconds: s.smoothingSeconds)
    }
    var faceTap: KitFaceTap? { instance.processor.faceTap }
    var faceRate: Double { instance.processor.faceTap.sampleRate }
    var faceChanges: AnyPublisher<Void, Never> { instance.face.params.objectWillChange.map { _ in () }.eraseToAnyPublisher() }

    private func param(_ s: ParameterSpec) -> Param? {
        guard s.id.rawValue.hasPrefix("redclip."), let n = Int(s.id.rawValue.dropFirst(8)) else { return nil }
        return Param(rawValue: n)
    }
    func faceValue(_ s: ParameterSpec) -> Double { param(s).map { Double(instance.face.params[$0]) } ?? s.defaultValue }
    /// RED CLIP keeps its own undo (edits close together are one step).
    func faceSet(_ s: ParameterSpec, _ v: Double) {
        guard let p = param(s) else { return }
        instance.face.params[p] = Float(v)
    }
    func faceBegin() {}
    func faceEnd() {}
    /// MIDI learn and the shared memory can move a value without the store hearing it.
    func faceTick() { instance.face.params.syncFromShared() }
    func faceSlot(in session: Session) -> UUID? { session.engine.stockInstanceID(of: instance) }
}

// MARK: PRISM EQ

final class PrismFaceSource: PluginFaceSource {
    let instance: PrismEQInstance
    /// The analyzer, movement and meter, measured by the processor (UI/PrismFaceLive.swift).
    private let live = PrismFaceLive()
    private var label = "PRISM EQ"
    init(_ instance: PrismEQInstance) { self.instance = instance }

    /// The native face (Model/NativeFacePrism.swift), drawn with the plug-in's own band sums.
    func nativeDesign() -> FaceDesign? {
        let model = instance.model, processor = instance.processor
        return PrismFace(maths: PrismFaceMaths(
            band: { [weak model] slot, extra, hz in
                guard let p = model?.patch, p.bands.indices.contains(slot) else { return hz.map { _ in 0 } }
                let b = p.bands[slot]
                return PrismEQMath.curve(b, gainDB: PrismEQMath.staticGain(b, scale: p.gainScale) + (b.shape.hasGain ? extra : 0),
                                         frequencies: hz, sampleRate: processor.tap.sampleRate, options: p.designOptions)
            },
            live: { [weak self] in self.map { $0.live.reading($0.instance) } }))
    }

    var faceName: String { PrismEQStock.descriptor.displayName }
    var faceSpecs: [ParameterSpec] { PrismFaceSpecs.all }
    var faceTap: KitFaceTap? { instance.faceTap }
    var faceRate: Double { instance.faceTap.sampleRate }
    var faceChanges: AnyPublisher<Void, Never> { instance.model.objectWillChange.map { _ in () }.eraseToAnyPublisher() }
    /// The analyzer and the dynamic bands move every frame.
    var faceAutomated: Bool { instance.model.patch.analyzer > 0 || instance.model.patch.bands.contains { $0.used && $0.dynamic } }

    func faceValue(_ s: ParameterSpec) -> Double {
        PrismFaceSpecs.value(s.id.rawValue, instance.model.patch, solo: instance.model.soloBand) ?? s.defaultValue
    }

    func faceSet(_ s: ParameterSpec, _ v: Double) {
        let m = instance.model, id = s.id.rawValue
        if let f = PrismFaceSpecs.bandField(id), f.word == "solo" {
            m.setSolo(v >= 0.5 ? f.band : nil)
            return
        }
        label = String(s.label.prefix(1)) + s.label.dropFirst().lowercased()
        m.update(label: label) { PrismFaceSpecs.set(id, v, in: &$0) }
        m.report?(s.label, PrismFaceSpecs.text(id, v, m.patch) ?? s.formatted(v))
    }

    func faceText(_ id: String, _ value: Double) -> String? { PrismFaceSpecs.text(id, value, instance.model.patch) }

    func faceAct(_ name: String, fields: [String: Any]) {
        let m = instance.model
        switch name {
        case "ADD":
            guard let hz = fields["hz"] as? Double else { return }
            m.addBand(frequency: hz, gain: fields["db"] as? Double ?? 0)
        case "REMOVE":
            guard let slot = (fields["hud"] as? Double).map({ Int($0) }), m.patch.bands.indices.contains(slot) else { return }
            if m.soloBand == slot { m.setSolo(nil) }
            m.update(label: "Delete EQ band") { $0.bands[slot] = PrismBand() }
        default:
            break
        }
    }

    func faceResetAll() -> Bool {
        instance.model.setSolo(nil)
        instance.model.load(PrismPatch(), label: "Reset PRISM EQ")
        return true
    }

    func faceMenu(in session: Session?) -> [UIMenuElement] {
        guard let session, let slot = faceSlot(in: session) else { return [] }
        return [PrismFaceLive.sideChainMenu(slot: slot, session: session)]
            + [PrismFaceLive.othersMenu(current: instance, session: session)].compactMap { $0 }
    }

    func faceBegin() { instance.model.beginGesture() }
    func faceEnd() { instance.model.endGesture() }
    func faceSlot(in session: Session) -> UUID? { instance.instanceID ?? session.engine.stockInstanceID(of: instance) }
}

// MARK: MIDI FX

final class MidiFaceSource: PluginFaceSource {
    let instanceID: UUID
    let descriptor: MidiProcessorDescriptor
    private weak var session: Session?
    private var label = ""

    init(session: Session, instanceID: UUID, descriptor: MidiProcessorDescriptor) {
        self.session = session
        self.instanceID = instanceID
        self.descriptor = descriptor
    }

    var faceName: String { descriptor.displayName }
    var faceSpecs: [ParameterSpec] { descriptor.parameters }
    var faceTap: KitFaceTap? { nil }
    var faceRate: Double { PluginFaceResampler.rate }
    var faceChanges: AnyPublisher<Void, Never> {
        guard let session else { return Empty<Void, Never>().eraseToAnyPublisher() }
        return Publishers.MergeMany(descriptor.parameters.map {
            session.live(instance: instanceID, parameter: $0.id).objectWillChange.map { _ in () }.eraseToAnyPublisher()
        }).eraseToAnyPublisher()
    }

    func faceValue(_ s: ParameterSpec) -> Double { session?.live(instance: instanceID, parameter: s.id).value ?? s.defaultValue }
    func faceSet(_ s: ParameterSpec, _ v: Double) {
        label = s.label
        session?.setParameter(instance: instanceID, s.id, value: v)
    }
    func faceBegin() {
        label = descriptor.displayName
        session?.beginGesture()
    }
    func faceEnd() { session?.endGesture(label: label) }
    func faceSlot(in session: Session) -> UUID? { instanceID }

    // The native face (Model/NativeFaceMidi.swift).

    func nativeDesign() -> FaceDesign? { MidiFaces.make(descriptor.displayName, maths: maths) }

    /// The plug-ins' own rules for their faces; CHORD's In key snaps into the song's key.
    private var maths: MidiMaths {
        MidiMaths(
            arpPattern: { mode, octaves, played, steps in ArpModule.pattern(mode: mode, octaves: octaves, played: played, steps: steps) },
            chord: { [weak session] root, type, voicing, inKey in
                let mask: UInt16 = inKey ? MainActor.assumeIsolated { session?.project.key.mask ?? 0 } : 0
                return ChordModule.chord(root: root, type: type, voicing: voicing, mask: mask)
            },
            lfo: { shape, phase in
                var l = LFO()
                l.shape = LFO.Shape(rawValue: shape) ?? .sine
                return Double(l.peek(phaseOffset: Float(phase)))
            },
            ccValue: { lfo, center, depth in ControlModule.value(Float(lfo), center: Float(center), depth: Float(depth)) },
            decayed: { v, decay in Int(RepeatModule.decayed(UInt8(max(1, min(127, v))), decay: Float(decay))) },
            humanized: { v, r, amount in GrooveModule.humanized(v, Float(r), amount: Float(amount)) },
            velocity: { v, p in
                Int(VelocityModule.mapped(v, scale: Float(p.value("velocity.scale")), offset: Float(p.value("velocity.offset")),
                                          curve: Float(p.value("velocity.curve")), min: Int(p.value("velocity.min").rounded()),
                                          max: Int(p.value("velocity.max").rounded())))
            },
            remap: { v, add, scale in Int(RemapModule.mapped(v, add: Float(add), scale: Float(scale))) })
    }

    /// Readouts as the face shows them: whole numbers for controller numbers and counts, units
    /// where the plug-in's own readout has none.
    func faceText(_ id: String, _ v: Double) -> String? {
        let n = Int(v.rounded())
        let signed = n > 0 ? "+\(n)" : "\(n)"
        switch id {
        case "control.cc", "control.offset", "repeat.count", "velocity.min", "velocity.max", "remap.in", "remap.out": return "\(n)"
        case "velocity.offset", "remap.add": return signed
        case "control.rate": return String(format: "%.2f Hz", v)
        case "velocity.curve": return n == 0 && abs(v) < 0.05 ? "0.0" : String(format: "%+.1f", v)
        case "groove.pitch": return n == 0 ? "0 st" : "±\(n) st"
        case "arp.octaves": return "\(n + 1) oct"
        case "remap.scale": return String(format: "%+.0f%%", v)
        case "remap.source": return ["CC in", "Aftertouch", "Pitch bend"][max(0, min(2, n))]
        default: return nil
        }
    }

    private var seen = -1

    func faceMidi(_ feed: MidiFaceFeed) -> Bool {
        guard let session else { return false }
        let t = session.engine.publishedTransport
        var moved = t.playing != feed.playing || (t.playing && abs(session.playheadBeats - feed.beat) > 0.01) || t.tempo != feed.tempo
        feed.playing = t.playing
        feed.beat = session.playheadBeats
        feed.tempo = t.tempo
        guard let module = session.engine.midiProcessor(for: instanceID) as? MidiModuleBase else { return moved }
        let a = module.activity
        let rate = a.sampleRate, now = a.now
        feed.seconds = Double(now) / rate
        let total = a.total
        // Ages grow while anything recent is still on the face.
        let fresh = feed.notes.contains { $0.age < 3 } || (feed.lastCC.map { $0.age < 0.5 } ?? false)
        guard total != seen || fresh || !feed.heldIn.isEmpty else { return moved }
        seen = total
        let events = a.recent(seconds: 3)
        var notes: [MidiFaceFeed.Note] = [], pressed: [Int: Int64] = [:], cc: (Int, Double)?
        for e in events.reversed() {
            let age = Double(now - e.frame) / rate
            if e.isNoteOn {
                if notes.count < 64 { notes.append(.init(pitch: Int(e.data1), velocity: Int(e.data2), out: e.out, age: age)) }
                if !e.out, pressed[Int(e.data1)] == nil { pressed[Int(e.data1)] = e.frame }
            } else if e.kind == 0xB0, e.out, cc == nil {
                cc = (Int(e.data2), age)
            }
        }
        // Held keys in the order they went down (AS PLAYED), the ones pressed earliest first.
        let held = a.heldPitches(out: false).sorted { (pressed[$0] ?? .min) < (pressed[$1] ?? .min) }
        let heldOut = a.heldPitches(out: true)
        moved = moved || held != feed.heldIn || heldOut != feed.heldOut || notes != feed.notes
            || cc?.0 != feed.lastCC?.value || cc?.1 != feed.lastCC?.age
        feed.heldIn = held
        feed.heldOut = heldOut
        feed.notes = notes
        feed.lastCC = cc.map { (value: $0.0, age: $0.1) }
        return moved
    }
}
