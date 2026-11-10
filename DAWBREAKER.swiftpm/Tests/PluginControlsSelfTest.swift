// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: plug-in controls (Model/PluginControls.swift), R PLUGIN CONTROLS
//
// AUv3 parameters as the parameter map's specs, the Quick Track card's picks, the generic
// window's groups and search. Pure: also run on Linux by tools/plugincontrols/check.sh.

enum PluginControlsSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let cutoff = AUv3Parameter(address: 7, name: "Cutoff", unitName: "Hz", minimum: 20, maximum: 20000, value: 1000,
                                   logarithmic: true, group: ["Filter"])
        let s = cutoff.spec()
        check(s.id == AUv3Parameter.id(7) && AUv3Parameter.address(of: s.id) == 7 && s.unit == .hertz && s.taper == .logarithmic
              && s.defaultValue == 1000, "R PLUGIN CONTROLS: an AUv3 parameter becomes a spec with its range, unit and law")
        let wave = AUv3Parameter(address: 3, name: "Wave", minimum: 0, maximum: 2, value: 1, kind: .choices(["Saw", "Square", "Sine"]))
        let w = wave.spec()
        check(w.unit == .steps && w.stepNames == ["Saw", "Square", "Sine"] && w.formatted(2) == "Sine",
              "R PLUGIN CONTROLS: an indexed AUv3 parameter is a choice with the plug-in's names")
        let on = AUv3Parameter(address: 4, name: "Sync", minimum: 0, maximum: 1, value: 1, kind: .toggle)
        check(on.spec().unit == .toggle && on.spec().defaultValue == 1, "R PLUGIN CONTROLS: a boolean AUv3 parameter is a switch")
        let meter = AUv3Parameter(address: 9, name: "Meter", minimum: 0, maximum: 1, value: 0, writable: false)
        check(PluginControls.controls([cutoff, meter, wave]).map(\.address) == [7, 3],
              "R PLUGIN CONTROLS: read-only parameters (meters) are not controls")
        check(cutoff.spec(defaultValue: 440).defaultValue == 440 && AUv3Parameter.address(of: "prism.0.freq") == nil,
              "R PLUGIN CONTROLS: a double-tap goes back to the value it opened with; other IDs are not AUv3 addresses")
        let odd = AUv3Parameter(address: 1, name: "", minimum: .nan, maximum: -5, value: 3)
        check(odd.spec().maximum > odd.spec().minimum && odd.spec().label == "#1", "R PLUGIN CONTROLS: a parameter with a bad range still makes a knob")

        let specs = (0..<6).map { ParameterSpec(id: ParameterID("p\($0)"), label: "P\($0)", minimum: 0, maximum: 1, defaultValue: 0, unit: .none) }
        check(PluginControls.card(specs).map(\.id.rawValue) == ["p0", "p1", "p2"], "R PLUGIN CONTROLS: a card shows the plug-in's first three")
        check(PluginControls.card(specs, overview: ["p4", "zz", "p4"]).map(\.id.rawValue) == ["p4", "p0", "p1"],
              "R PLUGIN CONTROLS: the plug-in's overview comes first (unknown and repeated ones skipped)")
        check(PluginControls.card(specs, picked: ["p5", "p2"]).map(\.id.rawValue) == ["p5", "p2"],
              "R PLUGIN CONTROLS: a card's picked controls win")
        check(PluginControls.picking("p5", at: 1, current: ["p0", "p1", "p2"]) == ["p0", "p5", "p2"]
              && PluginControls.picking("p2", at: 0, current: ["p0", "p1", "p2"]) == ["p2", "p1", "p0"]
              && PluginControls.picking("p4", at: 2, current: ["p0"]) == ["p0", "p4"],
              "R PLUGIN CONTROLS: picking a control replaces that knob, swaps one already shown, or adds one")
        check(PluginControls.title("CUTOFF") == "Cutoff" && PluginControls.title("LFO Rate") == "LFO Rate",
              "R PLUGIN CONTROLS: engraved labels read as words; a plug-in's own names stay")

        let groups = PluginControls.sections([cutoff, wave, AUv3Parameter(address: 8, name: "Res", minimum: 0, maximum: 1, value: 0, group: ["Filter"])],
                                             untitled: "Synth")
        check(groups.map(\.title) == ["Filter", "Synth"] && groups[0].params.map(\.address) == [7, 8],
              "R PLUGIN CONTROLS: the generic window groups parameters as the plug-in does, in its order")
        check(PluginControls.matching([cutoff, wave], "filt").map(\.address) == [7] && PluginControls.matching([cutoff, wave], " ").count == 2,
              "R PLUGIN CONTROLS: search finds a parameter by its name or its group")

        var picks = QuickControlPicks()
        let a = UUID(), b = UUID()
        picks.byInstance[a] = ["p1"]; picks.byInstance[b] = ["au.4"]
        if let data = try? JSONEncoder().encode(picks), let back = try? JSONDecoder().decode(QuickControlPicks.self, from: data) {
            check(back == picks && back.pruned { $0 == a }.byInstance.keys.sorted { $0.uuidString < $1.uuidString } == [a],
                  "R PLUGIN CONTROLS: a card's picks are saved with the song and dropped with the plug-in")
        } else { check(false, "R PLUGIN CONTROLS: picks encode") }
    }
}
