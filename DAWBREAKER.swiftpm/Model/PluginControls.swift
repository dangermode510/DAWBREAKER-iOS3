// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Plug-in controls: Quick Track card knobs and the generic window (2026-11-10)
//
// Every plug-in, stock or AUv3, offers its parameters as `ParameterSpec`s, the one parameter
// map every control in DAWBREAKER already uses:
//
//   500-series modules, MIDI FX   their descriptors
//   stock with project state      their automation map (PRISM EQ, DOWNSHIFT, Quick Sampler, kits)
//   stock faces with own state    `StockHostControl.hostSpecs` (Red Clip, Console E, MS26)
//   AUv3                          the plug-in's own parameter tree, read into `AUv3Parameter`s
//
// A Quick Track card shows a few of them (Logic's plug-in cards): those the plug-in names for
// an overview first (AUv3 `parametersForOverview`), then the plug-in's own order, skipping
// read-only meters; a card's choices can be changed from its menu and are saved with the
// song. An AUv3 with no view of its own gets every parameter as generic controls in its
// window, grouped as the plug-in groups them.
//
// Pure: no SwiftUI, no AudioToolbox. Also run on Linux by tools/plugincontrols/check.sh.

/// One AUv3 parameter as read from its parameter tree (AudioToolbox-free).
struct AUv3Parameter: Equatable {
    enum Kind: Equatable { case continuous, toggle, choices([String]) }
    var address: UInt64
    var name: String
    /// The plug-in's unit name ("dB", "Hz", "%"), empty when it gives none.
    var unitName: String = ""
    var minimum: Double
    var maximum: Double
    var value: Double
    var kind: Kind = .continuous
    var logarithmic = false
    var writable = true
    /// The groups it sits in, outermost first ("Oscillator 1", "Filter").
    var group: [String] = []

    static let idPrefix = "au."
    static func id(_ address: UInt64) -> ParameterID { ParameterID("\(idPrefix)\(address)") }
    static func address(of id: ParameterID) -> UInt64? {
        id.rawValue.hasPrefix(idPrefix) ? UInt64(id.rawValue.dropFirst(idPrefix.count)) : nil
    }

    /// As a `ParameterSpec`: its range and kind; `defaultValue` is the value it opened with.
    func spec(defaultValue: Double? = nil) -> ParameterSpec {
        let lo = minimum.isFinite ? minimum : 0
        let hi = maximum.isFinite && maximum > lo ? maximum : lo + 1
        let d = min(max(defaultValue ?? value, lo), hi)
        let label = name.isEmpty ? "#\(address)" : name
        switch kind {
        case .toggle:
            return ParameterSpec(id: AUv3Parameter.id(address), label: label, minimum: 0, maximum: 1, defaultValue: d >= 0.5 ? 1 : 0,
                                 unit: .toggle, stepNames: ["Off", "On"], smoothingSeconds: 0)
        case .choices(let names) where !names.isEmpty && lo >= 0:
            // Indexed parameters count from their minimum; the names follow that order.
            return ParameterSpec(id: AUv3Parameter.id(address), label: label, minimum: lo, maximum: lo + Double(names.count - 1),
                                 defaultValue: min(max(d.rounded(), lo), lo + Double(names.count - 1)), unit: .steps,
                                 stepNames: Array(repeating: "", count: max(0, Int(lo.rounded()))) + names, smoothingSeconds: 0)
        default:
            return ParameterSpec(id: AUv3Parameter.id(address), label: label, minimum: lo, maximum: hi, defaultValue: d,
                                 unit: AUv3Parameter.unit(unitName),
                                 taper: logarithmic && lo > 0 ? .logarithmic : .linear, smoothingSeconds: 0)
        }
    }

    /// The parameter map's unit for the plug-in's unit name (its readout).
    static func unit(_ name: String) -> ParameterUnit {
        switch name.trimmingCharacters(in: .whitespaces).lowercased() {
        case "db", "decibels": return .decibels
        case "hz", "hertz": return .hertz
        case "%", "percent": return .percent
        case "ms", "milliseconds": return .milliseconds
        default: return .none
        }
    }
}

enum PluginControls {
    /// How many controls a Quick Track card shows.
    static let cardCount = 3

    /// The card's controls: `picked` (the song's choice for this card) when set, else the
    /// plug-in's overview, then its own order. Switches and choices count too; at most `count`.
    static func card(_ specs: [ParameterSpec], overview: [ParameterID] = [], picked: [ParameterID]? = nil,
                     count: Int = cardCount) -> [ParameterSpec] {
        // A handful of lookups: no table of every parameter (a card redraws often, AUv3s can have thousands).
        func find(_ id: ParameterID) -> ParameterSpec? { specs.first { $0.id == id } }
        if let picked {
            return Array(picked.prefix(count * 2).compactMap(find).prefix(count))
        }
        var out: [ParameterSpec] = []
        var seen = Set<ParameterID>()
        for id in overview where out.count < count && !seen.contains(id) {
            if let s = find(id) { out.append(s); seen.insert(id) }
        }
        for s in specs where out.count < count && seen.insert(s.id).inserted { out.append(s) }
        return out
    }

    /// A card's choice with `id` put at `position` (replacing what was there; a control
    /// already on the card swaps places with it).
    static func picking(_ id: ParameterID, at position: Int, current: [ParameterID]) -> [ParameterID] {
        var out = current
        guard position >= 0 else { return out }
        if let i = out.firstIndex(of: id) {
            if position < out.count { out.swapAt(i, position) }
            return out
        }
        if position < out.count { out[position] = id } else { out.append(id) }
        return Array(out.prefix(cardCount))
    }

    /// A control's name on a card: engraved upper-case labels read as words ("CUTOFF" →
    /// "Cutoff"); a plug-in's own mixed-case names stay as they are ("LFO Rate").
    static func title(_ label: String) -> String {
        label == label.uppercased() ? label.capitalized : label
    }

    /// The writable parameters, in the plug-in's order (read-only ones are meters).
    static func controls(_ params: [AUv3Parameter]) -> [AUv3Parameter] { params.filter(\.writable) }

    /// The generic window's sections: parameters by group, in the order the groups first
    /// appear; parameters in no group come first under the plug-in's name.
    static func sections(_ params: [AUv3Parameter], untitled: String) -> [PluginControlSection] {
        var order: [String] = []
        var groups: [String: [AUv3Parameter]] = [:]
        for p in params {
            let title = p.group.isEmpty ? untitled : p.group.joined(separator: " › ")
            if groups[title] == nil { order.append(title) }
            groups[title, default: []].append(p)
        }
        return order.map { PluginControlSection(title: $0, params: groups[$0]!) }
    }

    /// Filters the generic list by a search ("cut" finds "Cutoff", "Filter › Cutoff").
    static func matching(_ params: [AUv3Parameter], _ query: String) -> [AUv3Parameter] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return params }
        return params.filter { p in p.name.lowercased().contains(q) || p.group.contains { $0.lowercased().contains(q) } }
    }
}

/// One group of the generic window.
struct PluginControlSection: Identifiable {
    let title: String
    let params: [AUv3Parameter]
    var id: String { title }
}

/// A Quick Track card's picked controls, saved with the song by plug-in instance (view state,
/// no undo step). Missing = the card's own choice.
struct QuickControlPicks: Codable, Equatable {
    var byInstance: [UUID: [ParameterID]] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        byInstance = (try? c.decode([UUID: [ParameterID]].self)) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(byInstance)
    }

    /// Only instances still in the song.
    func pruned(_ exists: (UUID) -> Bool) -> QuickControlPicks {
        var p = self
        p.byInstance = byInstance.filter { exists($0.key) }
        return p
    }
}
