// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The effect browser
//
// Searchable, grouped by category. Only effects with real DSP can be tapped. The spec'd but
// unbuilt catalog shows greyed with "NOT YET BUILT", so the state of the catalog is visible
// without a single pass-through module being loadable.

struct EffectBrowserView: View {
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var category: EffectCategory? = nil

    private var results: [ProcessorDescriptor] { EffectCatalog.search(query, category: category) }
    private var plannedResults: [(name: String, category: EffectCategory)] {
        EffectCatalog.planned.filter { p in
            if let category, p.category != category { return false }
            let q = query.trimmingCharacters(in: .whitespaces).lowercased()
            return q.isEmpty || p.name.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("ADD EFFECT").font(.system(size: 16, weight: .bold, design: .monospaced)).foregroundStyle(Hardware.cream).kerning(1.5)
                Spacer()
                Button("Cancel") { dismiss() }.font(Hardware.label(11)).foregroundStyle(Hardware.amber)
            }
            .padding(16)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Hardware.dim)
                TextField("Search effects", text: $query)
                    .font(Hardware.readout(14))
                    .foregroundStyle(Hardware.cream)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.glass))
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    chip("ALL", selected: category == nil) { category = nil }
                    ForEach(EffectCategory.allCases, id: \.self) { c in
                        chip(c.rawValue, selected: category == c) { category = c }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if !results.isEmpty {
                        EngravedLabel(text: "READY TO LOAD", size: 9, color: Hardware.dim).padding(.top, 6)
                        ForEach(results, id: \.typeID) { d in
                            Button { onPick(d.typeID) } label: {
                                row(name: d.displayName, subtitle: d.subtitle, category: d.category.rawValue, enabled: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if !plannedResults.isEmpty {
                        EngravedLabel(text: "NOT YET BUILT — SEE docs/STATUS.md", size: 9, color: Hardware.dim).padding(.top, 12)
                        ForEach(plannedResults, id: \.name) { p in
                            row(name: p.name, subtitle: "Planned", category: p.category.rawValue, enabled: false)
                        }
                    }
                    if results.isEmpty && plannedResults.isEmpty {
                        Text("Nothing matches.").font(Hardware.readout(12)).foregroundStyle(Hardware.dim).padding()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
        }
        .background(Hardware.surround)
        .preferredColorScheme(.dark)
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

    private func row(name: String, subtitle: String, category: String, enabled: Bool) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(enabled ? Hardware.capAmber : Hardware.dim.opacity(0.4))
                .frame(width: 4, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(enabled ? Hardware.cream : Hardware.dim)
                Text(subtitle).font(.system(size: 10)).foregroundStyle(Hardware.dim)
            }
            Spacer()
            EngravedLabel(text: category, size: 8, color: Hardware.dim)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(PanelBackground(fill: enabled ? Hardware.panel : Hardware.panel.opacity(0.5)))
        .contentShape(Rectangle())
    }
}
