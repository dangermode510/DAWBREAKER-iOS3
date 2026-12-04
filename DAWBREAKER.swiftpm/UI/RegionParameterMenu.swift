// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// A MIDI region's Quantize and playback items in its menu (RegionMenu, two-finger tap /
/// right-click / Control-click): Quantize › every grid, Q-Swing ›, Q-Strength ›, Q-Algorithm ›,
/// Apply Quantize to Notes, Quantize Details… (the Inspector's Region page), Groove Pool, then Transpose ›,
/// Velocity ›, Dynamics ›, Gate Time ›, Delay ›, Apply Region Parameters to Notes and Reset.
/// Every pick acts on all the selected MIDI regions when this one is among them
/// (Model/Session+RegionParams.swift). Rules: Model/RegionQuantize.swift.
struct RegionParameterMenuItems: View {
    let region: Region
    let trackID: UUID
    @EnvironmentObject var session: Session

    private var p: RegionParameters { region.params }

    var body: some View {
        Menu {
            QuantizeGridMenuItems(current: p.quantize) { session.setRegionQuantize(region.id, trackID: trackID, $0) }
        } label: { Label("Quantize (\(p.quantize.label))", systemImage: "square.grid.3x3") }
        Menu {
            pick("Q-Swing", [50, 54, 58, 62, 66, 71, 75], p.qSwing, 50, RegionParameters.percent) { $0.qSwing = $1 }
            pick("Q-Strength", [100, 90, 75, 50, 25], p.qStrength, 100, RegionParameters.percent) { $0.qStrength = $1 }
            Menu {
                QuantizeAlgorithmMenuItems(current: p.qAlgorithm) { a in
                    session.setRegionParams(region.id, trackID: trackID, "Q-Algorithm") { $0.qAlgorithm = a }
                }
            } label: { Text("Q-Algorithm (\(p.qAlgorithm.label))") }
            Divider()
            Button { session.showRegionInspector() } label: {
                Label("Quantize Details…", systemImage: "slider.horizontal.3")
            }
            Button { session.setRegionParams(region.id, trackID: trackID, "Reset Quantize Details") { $0.resetQuantizeDetails() } } label: {
                Label("Reset Q-Values", systemImage: "arrow.counterclockwise")
            }
        } label: { Label("Quantize Settings", systemImage: "metronome") }
        Button { session.applyRegionQuantize(region.id, trackID: trackID) } label: {
            Label("Apply Quantize to Notes", systemImage: "checkmark.rectangle")
        }
        .disabled(!p.quantizes)
        Menu {
            Button { session.captureGroove(regionID: region.id, trackID: trackID) } label: {
                Label("Extract Groove from Clip", systemImage: "square.and.arrow.down")
            }
            .disabled(region.notes.isEmpty || session.project.groovePool.count >= GrooveTemplate.maximumCount)
            if !session.project.groovePool.isEmpty {
                Divider()
                grooveChoices(removing: false)
                Menu("Remove from Groove Pool") {
                    grooveChoices(removing: true)
                }
            }
        } label: { Label("Groove Pool", systemImage: "waveform.path") }
        Menu {
            pick("Transpose", RegionParameters.transposeSteps, p.transpose, 0, RegionParameters.signed) { $0.transpose = $1 }
            pick("Velocity", RegionParameters.velocitySteps, p.velocity, 0, RegionParameters.signed) { $0.velocity = $1 }
            pick("Dynamics", RegionParameters.dynamicsSteps, p.dynamics, 100, RegionParameters.percent) { $0.dynamics = $1 }
            pick("Gate Time", RegionParameters.gateTimeSteps, p.gateTime, 100, RegionParameters.percent) { $0.gateTime = $1 }
            pick("Delay", RegionParameters.delaySteps, p.delayTicks, 0, { RegionParameters.ticks($0) + " ticks" }) { $0.delayTicks = $1 }
            Divider()
            Button { session.applyRegionParams(region.id, trackID: trackID) } label: {
                Label("Apply Region Parameters to Notes", systemImage: "checkmark.rectangle.stack")
            }
            .disabled(!p.quantizes && !p.shapesNotes)
            Button(role: .destructive) { session.resetRegionParams(region.id, trackID: trackID) } label: {
                Label("Reset Region Parameters", systemImage: "arrow.counterclockwise")
            }
            .disabled(p.isNeutral)
        } label: { Label(p.isNeutral ? "Region Parameters" : "Region Parameters (Changed)", systemImage: "dial.medium") }
    }

    /// A native menu stays short even when the project's 64 template slots are full.
    @ViewBuilder private func grooveChoices(removing: Bool) -> some View {
        let pool = session.project.groovePool
        if pool.count <= 16 {
            ForEach(pool) { groove in grooveChoice(groove, removing: removing) }
        } else {
            ForEach(0..<((pool.count + 15) / 16), id: \.self) { group in
                let first = group * 16
                let last = min(pool.count, first + 16)
                Menu("Grooves \(first + 1)–\(last)") {
                    ForEach(Array(pool[first..<last])) { groove in grooveChoice(groove, removing: removing) }
                }
            }
        }
    }

    @ViewBuilder private func grooveChoice(_ groove: GrooveTemplate, removing: Bool) -> some View {
        if removing {
            Button(groove.name, role: .destructive) { session.removeGroove(groove.id) }
                .help(groove.name)
        } else {
            Button(groove.name) { session.applyGroove(groove.id, regionID: region.id, trackID: trackID) }
                .help(groove.name)
        }
    }

    /// A row's submenu: its presets (the current one ticked), plus the default when it isn't listed.
    @ViewBuilder
    private func pick(_ title: String, _ steps: [Int], _ current: Int, _ neutral: Int, _ text: @escaping (Int) -> String,
                      _ set: @escaping (inout RegionParameters, Int) -> Void) -> some View {
        let values = (steps.contains(neutral) ? steps : (steps + [neutral]).sorted())
            + (steps.contains(current) || current == neutral ? [] : [current])
        Menu {
            ForEach(values, id: \.self) { v in
                Button { session.setRegionParams(region.id, trackID: trackID, title) { set(&$0, v) } } label: {
                    MenuCheckedRowLabel(checked: current == v) { Text(text(v) + (v == neutral ? " (default)" : "")) }
                }
            }
        } label: { Text("\(title) (\(text(current)))") }
    }
}

/// Every Quantize grid in its groups (dividers between), the current one ticked. The clip menu,
/// the piano roll menu and the Inspector's Region page all list it from here.
struct QuantizeGridMenuItems: View {
    let current: QuantizeGrid
    let pick: (QuantizeGrid) -> Void

    var body: some View {
        ForEach(Array(QuantizeGrid.groups.enumerated()), id: \.offset) { i, group in
            if i > 0 { Divider() }
            ForEach(group, id: \.self) { g in
                Button { pick(g) } label: { MenuCheckedRowLabel(checked: current == g) { Text(g.label) } }
            }
        }
    }
}

/// Classic / Smart, the current one ticked (clip menu and Inspector).
struct QuantizeAlgorithmMenuItems: View {
    let current: QuantizeAlgorithm
    let pick: (QuantizeAlgorithm) -> Void

    var body: some View {
        ForEach(QuantizeAlgorithm.allCases, id: \.self) { a in
            Button { pick(a) } label: { MenuCheckedRowLabel(checked: current == a) { Text(a.label) } }
        }
    }
}
