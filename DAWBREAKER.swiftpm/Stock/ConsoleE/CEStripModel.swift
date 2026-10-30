// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from ConsoleE. Renamed types: see Stock/ConsoleE/PORT_NOTES.md.
import SwiftUI
import Combine
import Foundation

struct StripMeters: Equatable {
    var inputL: Float = -90
    var inputR: Float = -90
    var outputL: Float = -90
    var outputR: Float = -90
    var compressor: Float = 0
    var gate: Float = 0
    var headroom = false
    var clipL = false
    var clipR = false
    /// Peak readouts hold the highest level for a moment, like the console's PK display.
    var holdL: Float = -90
    var holdR: Float = -90
}

/// Meter state lives apart from the control values so 30 Hz meter refreshes
/// only redraw the meters, never the knobs and buttons.
@MainActor final class StripMeterState: ObservableObject {
    @Published fileprivate(set) var meters = StripMeters()
    fileprivate var holdTimeL: TimeInterval = 0
    fileprivate var holdTimeR: TimeInterval = 0
    fileprivate var clipTimeL: TimeInterval = -.infinity
    fileprivate var clipTimeR: TimeInterval = -.infinity
}

/// UI state is shared by the standalone app, AUv3 editor, and Playground.
@MainActor final class StripModel: ObservableObject {
    @Published private(set) var values = StripParameter.defaults
    @Published var presetName = "Default"
    let meterState = StripMeterState()
    var meters: StripMeters { meterState.meters }
    @Published private(set) var userPresets: [StripPreset] = []
    @Published private(set) var favorites: Set<String> = []
    @Published private(set) var isB = false
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published var notice: String?

    var parameterChanged: ((StripParameter, Float) -> Void)?
    private var undoStack: [StripPreset] = []
    private var redoStack: [StripPreset] = []
    private var aUndo: [StripPreset] = []
    private var aRedo: [StripPreset] = []
    private var bUndo: [StripPreset] = []
    private var bRedo: [StripPreset] = []
    private var editStart: StripPreset?
    private var aState = StripPreset(name: "Default", values: StripParameter.defaults)
    private var bState = StripPreset(name: "Default", values: StripParameter.defaults)
    private let persistenceKey = "ConsoleE.UserPresets.v1"
    private let favoritesKey = "ConsoleE.Favorites.v1"
    var currentPreset: StripPreset { .init(name: presetName, values: values) }
    var allPresets: [StripPreset] { StripPreset.factory + userPresets }

    init() {
        if let data = UserDefaults.standard.data(forKey: persistenceKey),
           let presets = try? JSONDecoder().decode([StripPreset].self, from: data) {
            userPresets = presets.filter { Self.valid($0) }.map(Self.sanitized)
        }
        favorites = Set(UserDefaults.standard.stringArray(forKey: favoritesKey) ?? [])
    }

    func value(_ p: StripParameter) -> Float { values[p.rawValue] }
    func isOn(_ p: StripParameter) -> Bool { value(p) > 0.5 }
    func binding(_ p: StripParameter) -> Binding<Float> {
        Binding(get: { self.value(p) }, set: { self.set(p, $0) })
    }

    func beginEditing() { if editStart == nil { editStart = currentPreset } }
    func endEditing() {
        if let start = editStart, start.values != values { record(start) }
        editStart = nil
    }

    func set(_ p: StripParameter, _ value: Float) {
        let next = Self.clamp(p, value, state: values)
        guard next != values[p.rawValue] else { return }
        if editStart == nil { record(currentPreset) }
        values[p.rawValue] = next
        parameterChanged?(p, next)
        if p == .eqType || p == .hfBell || p == .lfBell {
            for gain in [StripParameter.hfGain, .hmfGain, .lmfGain, .lfGain] {
                let bounded = Self.clamp(gain, values[gain.rawValue], state: values)
                if bounded != values[gain.rawValue] {
                    values[gain.rawValue] = bounded
                    parameterChanged?(gain, bounded)
                }
            }
        }
    }

    func toggle(_ p: StripParameter) { set(p, isOn(p) ? 0 : 1) }
    func reset(_ p: StripParameter) { set(p, p.spec.defaultValue) }
    func reset() { load(.init(name: "Default", values: StripParameter.defaults)) }

    /// Host automation uses this method with recordHistory false.
    func replaceValues(_ next: [Float], name: String = "Custom", recordHistory: Bool = false) {
        guard next.count == StripParameter.allCases.count else { return }
        if recordHistory { record(currentPreset) }
        let safe = StripParameter.allCases.map { $0.spec.clamp(next[$0.rawValue]) }
        values = StripParameter.allCases.map { Self.clamp($0, safe[$0.rawValue], state: safe) }
        presetName = name
        for p in StripParameter.allCases { parameterChanged?(p, values[p.rawValue]) }
    }

    func load(_ preset: StripPreset) {
        guard Self.valid(preset) else { notice = "This preset does not match this channel strip."; return }
        endEditing()
        replaceValues(preset.values, name: preset.name, recordHistory: true)
    }

    func stepPreset(_ offset: Int) {
        let presets = allPresets
        guard !presets.isEmpty else { return }
        let current = presets.firstIndex(where: { $0.name == presetName }) ?? 0
        load(presets[(current + offset + presets.count) % presets.count])
    }

    func savePreset(name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let preset = StripPreset(name: name, values: values)
        if let existing = userPresets.firstIndex(where: { $0.name == name }) {
            userPresets[existing] = preset
        } else { userPresets.append(preset) }
        presetName = name
        persist()
    }

    /// True when the controls no longer match the preset named in the display.
    var isModified: Bool {
        guard let preset = allPresets.last(where: { $0.name == presetName }) else { return true }
        return preset.values != values
    }

    var isUserPreset: Bool { userPresets.contains { $0.name == presetName } }

    func toggleFavorite(_ name: String) {
        if favorites.contains(name) { favorites.remove(name) } else { favorites.insert(name) }
        UserDefaults.standard.set(Array(favorites).sorted(), forKey: favoritesKey)
    }

    func deleteUserPreset(_ name: String) {
        userPresets.removeAll { $0.name == name }
        if favorites.contains(name) { toggleFavorite(name) }
        persist()
    }

    func importPreset(data: Data) throws {
        let preset = try JSONDecoder().decode(StripPreset.self, from: data)
        guard Self.valid(preset) else { throw PresetError.invalid }
        load(Self.sanitized(preset))
        savePreset(name: preset.name)
    }

    func undo() {
        endEditing()
        guard let prior = undoStack.popLast() else { return }
        redoStack.append(currentPreset)
        replaceValues(prior.values, name: prior.name)
        refreshHistory()
    }

    func redo() {
        endEditing()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(currentPreset)
        replaceValues(next.values, name: next.name)
        refreshHistory()
    }

    func switchAB() {
        endEditing()
        if isB {
            bState = currentPreset; bUndo = undoStack; bRedo = redoStack
            undoStack = aUndo; redoStack = aRedo
        } else {
            aState = currentPreset; aUndo = undoStack; aRedo = redoStack
            undoStack = bUndo; redoStack = bRedo
        }
        let next = isB ? aState : bState
        isB.toggle()
        replaceValues(next.values, name: next.name)
        refreshHistory()
    }

    func copyToOtherSlot() {
        if isB {
            aUndo.append(aState); aRedo.removeAll(); aState = currentPreset
        } else {
            bUndo.append(bState); bRedo.removeAll(); bState = currentPreset
        }
        notice = "Copied \(isB ? "B to A" : "A to B")."
    }

    func updateMeters(inputL: Float, inputR: Float, outputL: Float, outputR: Float,
                      comp: Float, gate: Float, headroom: Bool) {
        var next = meterState.meters
        next.inputL = inputL.isFinite ? inputL : -90
        next.inputR = inputR.isFinite ? inputR : -90
        next.outputL = outputL.isFinite ? outputL : -90
        next.outputR = outputR.isFinite ? outputR : -90
        next.compressor = max(0, comp.isFinite ? comp : 0)
        next.gate = max(0, gate.isFinite ? gate : 0)
        next.headroom = headroom
        let meterL = isOn(.meterInput) ? next.inputL : next.outputL
        let meterR = isOn(.meterInput) ? next.inputR : next.outputR
        let now = Date.timeIntervalSinceReferenceDate
        // A clip light is lit only while its meter reaches 0 dBFS, held for a
        // moment so a single over is still seen, then it goes out on its own.
        if meterL >= 0 { meterState.clipTimeL = now }
        if meterR >= 0 { meterState.clipTimeR = now }
        next.clipL = now - meterState.clipTimeL < Self.clipHold
        next.clipR = now - meterState.clipTimeR < Self.clipHold
        if meterL >= next.holdL || now - meterState.holdTimeL > 1.5 {
            next.holdL = meterL; meterState.holdTimeL = now
        }
        if meterR >= next.holdR || now - meterState.holdTimeR > 1.5 {
            next.holdR = meterR; meterState.holdTimeR = now
        }
        // Publishing an unchanged value would still redraw; silence stays idle.
        if next != meterState.meters { meterState.meters = next }
    }

    private static let clipHold: TimeInterval = 1

    func clearClip() {
        meterState.clipTimeL = -.infinity; meterState.clipTimeR = -.infinity
        var next = meterState.meters
        next.clipL = false; next.clipR = false
        meterState.meters = next
    }

    var routingDescription: String {
        if isOn(.bypass) { return "INPUT  →  BYPASS  →  OUTPUT" }
        let dyn = isOn(.dynBypass) ? "DYN BYP" : "DYN"
        let eq = isOn(.eqBypass) ? "EQ BYP" : "EQ"
        if isOn(.eqSidechain) {
            return isOn(.filterSplit)
                ? "INPUT  →  FILTERS  →  \(dyn)  →  OUTPUT    ·    \(eq) → DETECTOR"
                : "INPUT  →  \(dyn)  →  OUTPUT    ·    FILTERS + \(eq) → DETECTOR"
        }
        if isOn(.dynPostEQ) { return "INPUT  →  FILTERS  →  \(eq)  →  \(dyn)  →  OUTPUT" }
        if isOn(.filterSplit) { return "INPUT  →  FILTERS  →  \(dyn)  →  \(eq)  →  OUTPUT" }
        return "INPUT  →  \(dyn)  →  FILTERS  →  \(eq)  →  OUTPUT"
    }

    private func record(_ state: StripPreset) {
        undoStack.append(state)
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack.removeAll()
        refreshHistory()
    }
    private func refreshHistory() { canUndo = !undoStack.isEmpty; canRedo = !redoStack.isEmpty }
    private func persist() {
        if let data = try? JSONEncoder().encode(userPresets) { UserDefaults.standard.set(data, forKey: persistenceKey) }
    }
    private static func valid(_ p: StripPreset) -> Bool {
        p.values.count == StripParameter.allCases.count && p.values.allSatisfy(\.isFinite)
            && !p.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private static func sanitized(_ p: StripPreset) -> StripPreset {
        .init(name: String(p.name.prefix(80)), values: StripParameter.allCases.map { $0.spec.clamp(p.values[$0.rawValue]) })
    }
    private static func clamp(_ p: StripParameter, _ v: Float, state: [Float]) -> Float {
        let value = p.spec.clamp(v)
        let limit: Float
        switch p {
        case .hfGain: limit = state[StripParameter.eqType.rawValue] > 0.5 && state[StripParameter.hfBell.rawValue] > 0.5 ? 18 : 15
        case .lfGain: limit = state[StripParameter.eqType.rawValue] > 0.5 && state[StripParameter.lfBell.rawValue] > 0.5 ? 18 : 15
        case .hmfGain, .lmfGain: limit = state[StripParameter.eqType.rawValue] > 0.5 ? 18 : 15
        default: return value
        }
        return max(-limit, min(limit, value))
    }
    enum PresetError: LocalizedError {
        case invalid
        var errorDescription: String? { "This file is not a compatible Console E preset." }
    }
}
