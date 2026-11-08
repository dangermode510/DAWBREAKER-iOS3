// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Library › Instrument Patches: every MS26 preset
//
// MS26 is a built-in instrument (Stock/MS26Stock.swift), so its whole preset memory lives in
// the Library: every factory bank (ANALOG, WEST COAST, TRAP, R&B, PATCH LAB) and the presets
// you saved or imported in MS26's own Patch Memory (USER and imported banks). Pick a bank and a
// category, then tap a preset to load it onto the MS26 on the selected track (MS26 is added
// when the track has none, or a new track is made when the selection can't hold an
// instrument). Hold a preset for Load / New Track / Add to Favorites.

/// The pure part: banks, categories and filtering, shared by the page and the self-test.
enum MS26PatchList {
    /// Every factory preset, built once.
    static let factory: [MS26Preset] = MS26FactoryBank.makeAll()

    /// Factory preset positions, for the Library ids ("ms26.f<index>", LibraryIndex.builtInItems).
    private static let factoryIndex: [UUID: Int] = Dictionary(factory.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })

    /// The preset's Library id (the same one search and Favorites use): "ms26.f<index>" for a
    /// factory preset, "ms26.u.<name>" for one you saved or imported.
    static func libraryID(_ p: MS26Preset) -> String {
        if p.isFactory, let i = factoryIndex[p.id] { return "ms26.f\(i)" }
        return "ms26.u." + p.name
    }

    /// Factory banks first in MS26's own order, then USER, then imported banks A–Z.
    static func banks(_ presets: [MS26Preset]) -> [String] {
        var seen = Set<String>()
        let names = presets.map(\.bankName).filter { seen.insert($0).inserted }
        let factory = MS26Banks.factory.filter { names.contains($0) }
        let user = names.contains(MS26Banks.user) ? [MS26Banks.user] : []
        let rest = names.filter { !MS26Banks.factory.contains($0) && $0 != MS26Banks.user }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return factory + user + rest
    }

    /// The categories in a bank (or every bank), A–Z.
    static func categories(_ presets: [MS26Preset], bank: String?) -> [String] {
        Array(Set(presets.filter { bank == nil || $0.bankName == bank }.map { $0.category.uppercased() }))
            .sorted()
    }

    /// The presets in a bank and category, in the bank's own order.
    static func filtered(_ presets: [MS26Preset], bank: String?, category: String?) -> [MS26Preset] {
        presets.filter { (bank == nil || $0.bankName == bank) && (category == nil || $0.category.uppercased() == category) }
    }
}

struct MS26PatchesView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var saved: [MS26Preset] = []
    @State private var bank: String? = MS26Banks.analog
    @State private var category: String? = nil

    private var all: [MS26Preset] { MS26PatchList.factory + saved }

    var body: some View {
        let presets = all
        let banks = MS26PatchList.banks(presets)
        let categories = MS26PatchList.categories(presets, bank: bank)
        let list = MS26PatchList.filtered(presets, bank: bank, category: category)
        VStack(alignment: .leading, spacing: 0) {
            Text(targetLine).font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
                .padding(.horizontal, 12).padding(.top, 4)
            chips(["ALL"] + banks, selected: bank ?? "ALL") { name in
                bank = name == "ALL" ? nil : name
                category = nil
            }
            chips(["ALL"] + categories, selected: category ?? "ALL") { name in
                category = name == "ALL" ? nil : name
            }
            .padding(.top, -6)
            Text("\(list.count) MS26 preset\(list.count == 1 ? "" : "s")")
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                .padding(.horizontal, 14).padding(.bottom, 4)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(list) { preset in presetRow(preset) }
                }
            }
        }
        .onAppear(perform: loadSaved)
    }

    private var targetLine: String {
        if let id = session.selectedChannelID, let t = session.project.track(id), t.kind == .midi, t.supportsInstrument, t.sequencer == nil {
            return "Tap to load onto MS26 on \(t.name)"
        }
        return "Tap to load onto MS26 on a new track"
    }

    /// Saved and imported presets live in MS26's own store files: read off main.
    private func loadSaved() {
        DispatchQueue.global(qos: .userInitiated).async {
            let list = LibraryIndex.savedMS26Presets()
            DispatchQueue.main.async { saved = list }
        }
    }

    private func chips(_ names: [String], selected: String, pick: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(names, id: \.self) { name in
                    let on = name == selected
                    if ShellTheme.isAlternate {
                        LibraryChip(title: name, selected: on) { pick(name) }
                    } else {
                    Button { pick(name) } label: {
                        Text(name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                            .foregroundStyle(on ? Hardware.amberInk : Hardware.textPrimary)
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(on ? Hardware.panelLight : Hardware.panel))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
    }

    private func presetRow(_ preset: MS26Preset) -> some View {
        Button { session.libraryLoadPreset(.ms26Preset(preset)) } label: {
            HStack(spacing: 10) {
                Image(systemName: "pianokeys").font(.system(size: 13)).foregroundStyle(Hardware.amberInk).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.name).font(.system(size: 14)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                    Text(subtitle(preset)).font(.system(size: 10)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).frame(height: 48)
            .background(Hardware.panel)
            .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1).padding(.leading, 46) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Loads this MS26 preset onto the selected track")
        .dawContextMenu {
            Button { session.libraryLoadPreset(.ms26Preset(preset)) } label: { Label("Load", systemImage: "square.and.arrow.down.on.square") }
            Button { session.libraryNewMS26Track(with: preset) } label: { Label("New Track with This Preset", systemImage: "plus.rectangle") }
            FavoriteMenuButton(id: MS26PatchList.libraryID(preset))
        }
    }

    /// "MS26 · ANALOG · BASS · 3 cords"
    private func subtitle(_ p: MS26Preset) -> String {
        var parts = ["MS26", p.bankName, p.category.uppercased()]
        if p.cordCount > 0 { parts.append("\(p.cordCount) cord\(p.cordCount == 1 ? "" : "s")") }
        if p.sequencer != nil { parts.append("sequence") }
        if !p.isFactory { parts.append(p.author.map { "by \($0)" } ?? "yours") }
        return parts.joined(separator: " · ")
    }
}
