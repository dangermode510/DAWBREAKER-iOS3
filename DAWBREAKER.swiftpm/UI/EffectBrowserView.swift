// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Plug-in browsers
//
// Two faces of one list:
//   EffectBrowserView  the sheet a slot opens, for one kind (instrument / MIDI FX / audio FX)
//   BrowserPanel       the left-hand panel (Y) with all three kinds; a tap adds to the
//                      selected track's matching section
//
// Every list has two sections. INTERNAL: Danger Audio's own modules (only ones with real
// DSP can be tapped; the rest show greyed as NOT YET BUILT, under the user's categories).
// EXTERNAL: the AUv3s installed on this iPad, arranged by company name.

struct EffectBrowserView: View {
    let kind: PluginKind
    let onPick: (PluginSource) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var session: Session
    @State private var query = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("ADD \(kind.rawValue)").font(.system(size: 16, weight: .bold, design: .monospaced)).foregroundStyle(Hardware.cream).kerning(1.5)
                Spacer()
                Button("Cancel") { dismiss() }.font(Hardware.label(11)).foregroundStyle(Hardware.amber)
            }
            .padding(16)
            SearchField(query: $query)
                .padding(.horizontal, 16)
            PluginListView(kind: kind, query: query, registry: session.plugins, onPick: onPick)
        }
        .background(Hardware.surround)
        .preferredColorScheme(.dark)
    }
}

struct SearchField: View {
    @Binding var query: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Hardware.dim)
            TextField("Search", text: $query)
                .font(Hardware.readout(14))
                .foregroundStyle(Hardware.cream)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Hardware.dim) }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.glass))
    }
}

// MARK: - The list

struct PluginListView: View {
    let kind: PluginKind
    let query: String
    @ObservedObject var registry: PluginRegistry
    let onPick: (PluginSource) -> Void
    @State private var audioCategory: EffectCategory? = nil
    @State private var midiCategory: MidiEffectCategory? = nil

    private var needle: String { query.trimmingCharacters(in: .whitespaces).lowercased() }
    private func matches(_ name: String) -> Bool { needle.isEmpty || name.lowercased().contains(needle) }

    var body: some View {
        VStack(spacing: 0) {
            if kind == .audioEffect {
                categoryChips(EffectCategory.allCases.map { ($0.rawValue, $0 == audioCategory) }) { i in
                    audioCategory = i.map { EffectCategory.allCases[$0] }
                }
            } else if kind == .midiEffect {
                categoryChips(MidiEffectCategory.allCases.map { ($0.rawValue, $0 == midiCategory) }) { i in
                    midiCategory = i.map { MidiEffectCategory.allCases[$0] }
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    internalSection
                    externalSection
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
        }
    }

    private func categoryChips(_ items: [(String, Bool)], select: @escaping (Int?) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("ALL", selected: !items.contains { $0.1 }) { select(nil) }
                ForEach(items.indices, id: \.self) { i in
                    chip(items[i].0, selected: items[i].1) { select(i) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    // INTERNAL
    @ViewBuilder private var internalSection: some View {
        let ready: [ProcessorDescriptor] = kind == .audioEffect
            ? EffectCatalog.all.filter { (audioCategory == nil || $0.category == audioCategory) && matches($0.displayName) }
            : []
        let plannedAudio: [(name: String, category: EffectCategory)] = kind == .audioEffect
            ? EffectCatalog.planned.filter { (audioCategory == nil || $0.category == audioCategory) && matches($0.name) }
            : []
        let plannedMidi: [(name: String, category: MidiEffectCategory)] = kind == .midiEffect
            ? EffectCatalog.plannedMidi.filter { (midiCategory == nil || $0.category == midiCategory) && matches($0.name) }
            : []
        let plannedInstruments: [String] = kind == .instrument
            ? ["VOLT", "VECTOR", "PHASE", "SPECTRA", "GRAIN", "STRINGLAB", "VAULT", "CHOP", "PADWORK", "PULSE", "SUBLINE", "KITROOM",
               "GRAND", "TINES", "ROTARY", "CHAMBER", "POCKET", "VOXFORM"].filter { matches($0) }
            : []

        sectionHeader("INTERNAL — DANGER AUDIO", color: Hardware.amber)
        // Built in: Danger Audio's apps compiled into DAWBREAKER.
        let builtIn = StockCatalog.stock(of: kind).filter { d in
            (kind != .audioEffect || audioCategory == nil || d.category == audioCategory) && (matches(d.displayName) || d.searchTags.contains { matches($0) })
        }
        ForEach(builtIn, id: \.typeID) { d in
            Button { onPick(.internalModule(typeID: d.typeID)) } label: {
                row(name: d.displayName, subtitle: d.subtitle, tag: "STOCK · BUILT IN", enabled: true)
            }
            .buttonStyle(.plain)
        }
        // Danger Audio's own apps that are still hosted as AUv3s (not compiled in yet).
        let builtInNames = Set(builtIn.map { $0.displayName.lowercased() })
        let stock = registry.stock(for: kind).filter { matches($0.component.name) && !builtInNames.contains($0.component.name.lowercased()) }
        ForEach(stock) { plugin in
            Button { onPick(.auv3(plugin.component)) } label: {
                row(name: plugin.component.name, subtitle: "Danger Audio · installed as AUv3", tag: "STOCK", enabled: true)
            }
            .buttonStyle(.plain)
        }
        if !ready.isEmpty {
            ForEach(ready, id: \.typeID) { d in
                Button { onPick(.internalModule(typeID: d.typeID)) } label: {
                    row(name: d.displayName, subtitle: d.subtitle, tag: d.category.rawValue, enabled: true)
                }
                .buttonStyle(.plain)
            }
        }
        ForEach(plannedAudio, id: \.name) { p in
            row(name: p.name, subtitle: "Not yet built", tag: p.category.rawValue, enabled: false)
        }
        ForEach(plannedMidi, id: \.name) { p in
            row(name: p.name, subtitle: "Not yet built · Milestone 3", tag: p.category.rawValue, enabled: false)
        }
        ForEach(plannedInstruments, id: \.self) { name in
            row(name: name, subtitle: "Not yet built · Milestone 3", tag: "INSTRUMENT", enabled: false)
        }
        if ready.isEmpty && plannedAudio.isEmpty && plannedMidi.isEmpty && plannedInstruments.isEmpty {
            Text("Nothing matches.").font(Hardware.readout(11)).foregroundStyle(Hardware.dim).padding(.vertical, 6)
        }
    }

    // EXTERNAL
    @ViewBuilder private var externalSection: some View {
        let companies = registry.companies(for: kind)
            .map { PluginCompany(name: $0.name, plugins: $0.plugins.filter { !PluginRegistry.isDangerAudio($0.component) && (matches($0.component.name) || matches($0.component.manufacturerName)) }) }
            .filter { !$0.plugins.isEmpty }
        sectionHeader("EXTERNAL — AUv3 ON THIS iPAD, BY COMPANY", color: Hardware.capBlue)
            .padding(.top, 10)
        if companies.isEmpty {
            Text(registry.totalCount == 0
                 ? "No AUv3 \(kind.rawValue.lowercased()) extensions found on this iPad."
                 : "Nothing matches.")
                .font(Hardware.readout(11)).foregroundStyle(Hardware.dim).padding(.vertical, 6)
        }
        ForEach(companies) { company in
            EngravedLabel(text: company.name.uppercased(), size: 9, color: Hardware.cream).padding(.top, 8)
            ForEach(company.plugins) { plugin in
                Button { onPick(.auv3(plugin.component)) } label: {
                    row(name: plugin.component.name, subtitle: company.name, tag: "AUv3", enabled: true)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func sectionHeader(_ text: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Rectangle().fill(color).frame(width: 3, height: 12)
            EngravedLabel(text: text, size: 9, color: color)
            Spacer()
        }
        .padding(.top, 6)
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Hardware.label(9)).kerning(1)
                .foregroundStyle(selected ? Color.black.opacity(0.85) : Hardware.cream)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 3).fill(selected ? Hardware.capAmber : Hardware.panelLight))
        }
        .buttonStyle(.plain)
    }

    private func row(name: String, subtitle: String, tag: String, enabled: Bool) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(enabled ? (kind == .midiEffect ? Hardware.capGreen : (kind == .instrument ? Hardware.capAmber : Hardware.capBlue)) : Hardware.dim.opacity(0.4))
                .frame(width: 4, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(enabled ? Hardware.cream : Hardware.dim)
                    .lineLimit(1)
                Text(subtitle).font(.system(size: 10)).foregroundStyle(Hardware.dim).lineLimit(1)
            }
            Spacer()
            EngravedLabel(text: tag, size: 8, color: Hardware.dim)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(PanelBackground(fill: enabled ? Hardware.panel : Hardware.panel.opacity(0.5)))
        .contentShape(Rectangle())
    }
}

// MARK: - The left-hand browser panel (Y)

struct BrowserPanel: View {
    @EnvironmentObject var session: Session
    @ObservedObject var registry: PluginRegistry
    @State private var kind: PluginKind = .instrument
    @State private var query = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("BROWSER").font(.system(size: 14, weight: .bold, design: .monospaced)).kerning(2).foregroundStyle(Hardware.cream)
                Spacer()
                Button { registry.rescan() } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .bold)).foregroundStyle(Hardware.cream)
                        .frame(width: 26, height: 22).background(RoundedRectangle(cornerRadius: 3).fill(Hardware.panelLight))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Rescan plug-ins")
                Button { session.browserVisible = false } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Hardware.cream)
                        .frame(width: 26, height: 22).background(RoundedRectangle(cornerRadius: 3).fill(Hardware.panelLight))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close browser")
            }
            .padding(12)
            HStack(spacing: 3) {
                SquareSwitch(title: "INSTR", isOn: kind == .instrument, onColor: Hardware.capAmber, width: 60) { kind = .instrument }
                SquareSwitch(title: "MIDI FX", isOn: kind == .midiEffect, onColor: Hardware.capGreen, width: 66) { kind = .midiEffect }
                SquareSwitch(title: "AUDIO FX", isOn: kind == .audioEffect, onColor: Hardware.capBlue, width: 72) { kind = .audioEffect }
            }
            .padding(.horizontal, 12)
            SearchField(query: $query).padding(12)
            Text(targetLine).font(.system(size: 10)).foregroundStyle(Hardware.dim).padding(.horizontal, 12).padding(.bottom, 6)
            PluginListView(kind: kind, query: query, registry: registry) { source in
                session.flash(session.addToSelectedTrack(source, kind: kind))
            }
            Text("\(registry.totalCount) AUv3 extensions found").font(.system(size: 9)).foregroundStyle(Hardware.dim).padding(8)
        }
        .frame(width: 300)
        .background(Hardware.rail)
        .overlay(alignment: .trailing) { Rectangle().fill(Hardware.seam).frame(width: 2) }
    }

    private var targetLine: String {
        if let id = session.selectedChannelID, let t = session.project.track(id) {
            return "Tap to add to \(t.name)"
        }
        return "Select a track to add to"
    }
}
