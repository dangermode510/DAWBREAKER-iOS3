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
    func faceSetPair(_ first: ParameterSpec, _ a: Double, _ second: ParameterSpec, _ b: Double)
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
    func faceSetSuspended(_ suspended: Bool)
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
}

extension PluginFaceSource {
    func faceSetPair(_ first: ParameterSpec, _ a: Double, _ second: ParameterSpec, _ b: Double) {
        faceSet(first, a); faceSet(second, b)
    }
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
    func faceSetSuspended(_ suspended: Bool) {}
    var faceHand: AnyPublisher<String?, Never>? { nil }
    var faceMeters: [Float]? { nil }
    var faceReduction: Float { 0 }
    var faceCurve: [Double]? { nil }
    func nativeDesign() -> FaceDesign? { nil }
    func faceText(_ id: String, _ value: Double) -> String? { nil }
    func faceMenu(in session: Session?) -> [UIMenuElement] { [] }
    func faceResetAll() -> Bool { false }
}

// MARK: Kit Audio FX

final class KitFaceSource: PluginFaceSource {
    let instance: KitInstance
    /// LOCKSTEP: the last seconds of both tracks, kept by the DSP for ANALYZE.
    private var capture: LockstepCapture?
    private var analysing = false
    /// OUTPOST / I/O: a PING sent; the latency it measures is written once it is heard.
    private var pinged = false
    private var pitchLearnApplied = false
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
        if instance.definition.typeID == "danger.pitchline" {
            let heard = instance.mailbox.meters[PitchLine.Meter.learnHeard]
            let learned = instance.mailbox.meters[PitchLine.Meter.learned]
            // A new measurement re-arms this face; an undo/reopen while the meter is still
            // publishing the old result never repeatedly commits that same measurement.
            if heard < 1 { pitchLearnApplied = false }
            guard instance.model.value("pitchline.learn") >= 0.5, !pitchLearnApplied,
                  heard >= 1, learned.isFinite, learned >= 0, learned < Float(PitchLine.voices.count) else { return }
            pitchLearnApplied = true
            instance.model.setMany("Learn Voice") { values, _ in
                values[PitchLine.voice] = Double(learned)
                values[PitchLine.learn] = 0
            }
            return
        }
        guard pinged else { return }
        let state = instance.mailbox.meters[Outpost.Meter.ping]
        if state == Outpost.PingState.failed { pinged = false; return }
        let heard = instance.mailbox.meters[Outpost.Meter.measured]
        guard state == Outpost.PingState.heard, heard > 0 else { return }
        pinged = false
        instance.model.set("outpost.latency", Double(heard))
    }

    func faceClosed() { capture?.stop() }

    /// The captured key and track's latest real samples, at the same moments. The bounded
    /// main-thread read reuses the existing analysis capture; audio processing is unchanged.
    func refreshUtilityAlignment(_ samples: UtilitySamples, session: Session?) -> Bool {
        guard let capture else { return false }
        let count = min(8192, max(128, Int(instance.sampleRate * 0.08)))
        let wave = capture.read(count)
        var label = "None"
        if let session, let id = faceSlot(in: session), let key = session.sidechainSource(instance: id) {
            label = session.sidechainChoices(instance: id).first { $0.id == key }?.name ?? "Unavailable"
        }
        let changed = wave.track != samples.track || wave.key != samples.key || label != samples.keyName
        if changed { samples.track = wave.track; samples.key = wave.key; samples.keyName = label }
        return changed
    }

    /// LOCKSTEP: finds the delay, polarity and phase turn between the two tracks from the last
    /// seconds played, off the main thread, and sets DELAY, INVERT and ROTATE as one undo step.
    private func analyse() {
        guard let capture, !analysing else { return }
        let rate = instance.sampleRate
        let (track, key) = capture.read(LockstepCapture.size)
        guard track.count >= LockstepCapture.minimumAnalysisSamples(at: rate) else { return }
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

    func nativeDesign() -> FaceDesign? {
        let history = RedClipNativeHistory(), shared = instance.face.shared
        return RedClipNativeDesign { history.read(shared) }
    }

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
    func faceValue(_ s: ParameterSpec) -> Double {
        guard let p = param(s) else { return s.defaultValue }
        if p == .dry || p == .wet { return Double(instance.face.params.mixerBinding(wet: p == .wet).wrappedValue) }
        return Double(instance.face.params[p])
    }
    func faceText(_ id: String, _ value: Double) -> String? {
        guard let i = Int(id.dropFirst("redclip.".count)), id.hasPrefix("redclip."), let p = Param(rawValue: i) else { return nil }
        return RedClipStock.text(p, Float(value))
    }
    func faceSet(_ s: ParameterSpec, _ v: Double) {
        guard let p = param(s) else { return }
        if p == .dry || p == .wet { instance.face.params.mixerBinding(wet: p == .wet).wrappedValue = Float(v) }
        else { instance.face.params[p] = Float(v) }
    }
    func faceBegin() { instance.beginFaceGesture() }
    func faceEnd() { instance.endFaceGesture() }
    func faceResetAll() -> Bool { instance.resetNativeFace(); return true }
    /// MIDI learn and the shared memory can move a value without the store hearing it.
    func faceTick() { instance.face.params.syncFromShared() }
    func faceSlot(in session: Session) -> UUID? { session.engine.stockInstanceID(of: instance) }
}

// MARK: PRISM EQ

final class PrismFaceSource: PluginFaceSource {
    let instance: PrismEQInstance
    /// The analyzer, movement and meter, measured by the processor (UI/PrismFaceLive.swift).
    private let live: PrismFaceLive
    private let collisions: () -> [Bool]
    private let workspace: Bool
    private var watching = false
    private var label = "PRISM EQ"
    init(_ instance: PrismEQInstance, live: PrismFaceLive? = nil, collisions: @escaping () -> [Bool] = { [] }) {
        self.instance = instance; self.live = live ?? PrismFaceLive(); self.collisions = collisions; workspace = live != nil
    }
    func faceSetSuspended(_ suspended: Bool) {
        guard watching == suspended else { return }
        watching = !suspended
        if watching { instance.processor.tap.startWatching() }
        else { instance.processor.tap.stopWatching() }
    }
    func faceClosed() { faceSetSuspended(true) }

    /// The native face (Model/NativeFacePrism.swift), drawn with the plug-in's own band sums.
    func nativeDesign() -> FaceDesign? {
        let model = instance.model, processor = instance.processor
        faceSetSuspended(false)
        return PrismFace(maths: PrismFaceMaths(
            eqRanges: PrismPatch.displayRanges, analyzerBottoms: PrismPatch.analyzerBottoms,
            band: { [weak model] slot, extra, hz in
                guard let p = model?.patch, p.bands.indices.contains(slot) else { return hz.map { _ in 0 } }
                let b = p.bands[slot]
                return PrismEQMath.curve(b, gainDB: PrismEQMath.staticGain(b, scale: p.gainScale) + (b.shape.hasGain ? extra : 0),
                                         frequencies: hz, sampleRate: processor.tap.sampleRate, options: p.designOptions)
            },
            live: { [weak self] in self.map { $0.live.reading($0.instance) } }, collisions: collisions))
    }

    var faceName: String { PrismEQStock.descriptor.displayName }
    var faceSpecs: [ParameterSpec] { PrismFaceSpecs.all }
    // PRISM has its own pre/post analyzer. Do not also retain duplicate generic face input rings.
    var faceTap: KitFaceTap? { nil }
    var faceRate: Double { instance.faceTap.sampleRate }
    var faceChanges: AnyPublisher<Void, Never> { instance.model.objectWillChange.map { _ in () }.eraseToAnyPublisher() }
    /// The analyzer and the dynamic bands move every frame; the workspace also reads collision references.
    var faceAutomated: Bool { workspace || instance.model.patch.analyzer > 0 || instance.model.patch.bands.contains { $0.used && $0.dynamic } }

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

    func faceSetPair(_ first: ParameterSpec, _ a: Double, _ second: ParameterSpec, _ b: Double) {
        guard let low = PrismFaceSpecs.bandField(first.id.rawValue), let high = PrismFaceSpecs.bandField(second.id.rawValue),
              low.band == high.band, low.word == "low", high.word == "high" else {
            faceSet(first, a); faceSet(second, b); return
        }
        let m = instance.model
        m.update(label: "EQ band \(low.band + 1) sidechain range") {
            PrismFaceSpecs.setFreeRange(low.band, low: a, high: b, in: &$0)
        }
        let range = m.patch.bands[low.band]
        m.report?("SIDECHAIN RANGE", PrismEQModel.hz(range.triggerLow) + " – " + PrismEQModel.hz(range.triggerHigh))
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
    func nativeDesign() -> FaceDesign? {
        guard NativeMidiFace.names.contains(faceName) else { return nil }
        let face = NativeMidiFace(faceName)
        face.activity = { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return nil }
                return (self.session?.engine.midiProcessor(for: self.instanceID) as? MidiModuleBase)?.activity
            }
        }
        return face
    }
    func faceText(_ id: String, _ value: Double) -> String? {
        switch id {
        case "control.rate": return String(format: "%.2f Hz", value)
        case "control.cc", "control.offset", "repeat.count", "remap.in", "remap.out", "velocity.min", "velocity.max":
            return String(Int(value.rounded()))
        case "groove.pitch": return String(format: "%.0f st", value)
        case "velocity.curve": return String(format: "%+.2f", value)
        default: return nil
        }
    }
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
}
