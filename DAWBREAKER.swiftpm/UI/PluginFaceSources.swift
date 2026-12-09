// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation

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
}

extension PluginFaceSource {
    var faceAutomated: Bool { false }
    var faceState: [String: Any]? { nil }
    func faceApply(_ state: [String: Any]) {}
    func faceTick() {}
}

// MARK: Kit Audio FX

final class KitFaceSource: PluginFaceSource {
    let instance: KitInstance
    init(_ instance: KitInstance) { self.instance = instance }

    var faceName: String { instance.definition.name }
    var faceSpecs: [ParameterSpec] { instance.definition.params.map(\.spec) }
    var faceTap: KitFaceTap? { instance.mailbox.faceTap }
    var faceRate: Double { instance.sampleRate }
    var faceAutomated: Bool { instance.mailbox.anyAutomated }
    var faceChanges: AnyPublisher<Void, Never> { instance.model.objectWillChange.map { _ in () }.eraseToAnyPublisher() }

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
    init(_ instance: PrismEQInstance) { self.instance = instance }

    var faceName: String { PrismEQStock.descriptor.displayName }
    /// Every band, mode and knob goes through the face's state object, none by label.
    var faceSpecs: [ParameterSpec] { [] }
    var faceTap: KitFaceTap? { instance.faceTap }
    var faceRate: Double { instance.faceTap.sampleRate }
    var faceChanges: AnyPublisher<Void, Never> { instance.model.objectWillChange.map { _ in () }.eraseToAnyPublisher() }
    func faceValue(_ s: ParameterSpec) -> Double { s.defaultValue }
    func faceSet(_ s: ParameterSpec, _ v: Double) {}

    var faceState: [String: Any]? { PluginFacePrism.state(instance.model.patch, solo: instance.model.soloBand) }
    func faceApply(_ state: [String: Any]) {
        let m = instance.model
        let (patch, solo) = PluginFacePrism.patch(state, over: m.patch)
        if patch != m.patch { m.update(label: "PRISM EQ") { $0 = patch } }
        m.setSolo(solo)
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
}
