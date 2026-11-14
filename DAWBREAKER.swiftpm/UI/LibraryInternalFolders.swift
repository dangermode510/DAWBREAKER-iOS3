// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Library › INTERNAL and EXTERNAL: every plug-in, in exactly one place
//
// The two folders at the top of the Library. Each holds the same three types in the same order
// (signal order on a track: Instruments, MIDI FX, Audio FX), so nothing is listed twice:
//
//   INTERNAL ▾   Danger Audio's own plug-ins, opening in place (Alternate layout):
//     Instruments ▾   category folders (Model/PluginFolders.swift) of cards; + makes a new track
//     MIDI FX ▸       Stock, then 500 Series; + adds it to the selected track
//     Audio FX ▸      Stock by category, then 500 Series by category; + adds it to the selected track
//     Danger Audio's other apps still installed as AUv3s (no category) close each type in a
//     "Danger Audio AUv3" folder.
//   EXTERNAL ▾   every other developer's AUv3s: one page per type, company folders inside
//                (UI/AUv3FolderView.swift).
//
// Every folder opens in place and is remembered (UI/LibraryAccordion.swift). Drag a card onto
// a track header; hold it for New Track / Load / Add and Favorites.

/// The three plug-in types as the Library names them: one title and one icon each, shared by
/// INTERNAL, EXTERNAL and the pages they open.
enum LibraryPluginType {
    static let order: [PluginKind] = [.instrument, .midiEffect, .audioEffect]

    static func title(_ kind: PluginKind) -> String {
        switch kind {
        case .instrument: return "Instruments"
        case .midiEffect: return "MIDI FX"
        case .audioEffect: return "Audio FX"
        }
    }

    static func icon(_ kind: PluginKind) -> String {
        switch kind {
        case .instrument: return "pianokeys"
        case .midiEffect: return "arrow.triangle.branch"
        case .audioEffect: return "slider.vertical.3"
        }
    }
}

/// INTERNAL's contents in the Alternate layout.
struct LibraryInternalFolders: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject var registry: PluginRegistry

    static let stock = "Stock", series500 = "500 Series", otherApps = "Danger Audio AUv3"

    var body: some View {
        VStack(spacing: 8) {
            ForEach(LibraryPluginType.order, id: \.self) { kind in
                LibraryAccordion(key: key(LibraryPluginType.title(kind)), defaultOpen: kind == .instrument) { open in
                    LibraryFolderLabel(title: LibraryPluginType.title(kind), icon: LibraryPluginType.icon(kind), iconTint: Hardware.amberInk,
                                       count: count(kind), open: open, depth: 1)
                } content: {
                    VStack(spacing: 8) {
                        switch kind {
                        case .instrument: instruments
                        case .midiEffect: midiEffects
                        case .audioEffect: audioEffects
                        }
                        otherApps(kind)
                    }
                    .padding(.top, 8)
                }
            }
        }
        .padding(.top, 8)
    }

    // MARK: Types

    /// Instruments: category folders of cards, open as before (keys "INTERNAL/<category>").
    @ViewBuilder private var instruments: some View {
        ForEach(StockCatalog.folders(.instrument, registry: registry), id: \.key) { folder in
            LibraryAccordion(key: key(folder.key), defaultOpen: true) { open in
                caption(folder.title, count: folder.items.count, open: open, depth: 2)
            } content: {
                cardStack(depth: 2) {
                    ForEach(folder.items, id: \.id) { d in
                        card(d.source, kind: .instrument, name: d.displayName, subtitle: d.subtitle, icon: Self.icon(d.instrumentCategory ?? .synthesizer))
                    }
                }
            }
        }
    }

    /// MIDI FX: the stock ones (their own soft face), then the 500-series ones.
    @ViewBuilder private var midiEffects: some View {
        let title = LibraryPluginType.title(.midiEffect)
        ForEach([true, false], id: \.self) { stock in
            let list = MidiEffectCatalog.all.filter { $0.stock == stock }
            if !list.isEmpty {
                group(stock ? Self.stock : Self.series500, key: key(title + "/" + (stock ? Self.stock : Self.series500)), count: list.count) {
                    cardStack(depth: 3) {
                        ForEach(list, id: \.typeID) { d in
                            card(.internalModule(typeID: d.typeID), kind: .midiEffect, name: d.displayName, subtitle: d.subtitle,
                                 icon: stock ? LibraryPluginType.icon(.midiEffect) : Self.series500Icon)
                        }
                    }
                }
            }
        }
    }

    /// Audio FX: the regular stock plug-ins by category, then the 500-series modules and panels
    /// (Console E, Red Clip) by category, as the slot's ADD list splits them (Rack.isSeries500).
    @ViewBuilder private var audioEffects: some View {
        let title = LibraryPluginType.title(.audioEffect)
        let stock = StockCatalog.folders(.audioEffect, registry: registry, include: { !Rack.isSeries500($0.source) })
        let modules = Series500Entry.all
        let stockKey = key(title + "/" + Self.stock), moduleKey = key(title + "/" + Self.series500)
        group(Self.stock, key: stockKey, count: stock.reduce(0) { $0 + $1.items.count }) {
            ForEach(stock, id: \.key) { folder in
                LibraryAccordion(key: stockKey + "/" + folder.key) { open in
                    caption(folder.title, count: folder.items.count, open: open, depth: 3)
                } content: {
                    cardStack(depth: 3) {
                        ForEach(folder.items, id: \.id) { d in
                            card(d.source, kind: .audioEffect, name: d.displayName, subtitle: d.subtitle, icon: LibraryPluginType.icon(.audioEffect))
                        }
                    }
                }
            }
        }
        group(Self.series500, key: moduleKey, count: modules.count) {
            ForEach(Series500Entry.folders(modules), id: \.key) { folder in
                LibraryAccordion(key: moduleKey + "/" + folder.key) { open in
                    caption(folder.title, count: folder.items.count, open: open, depth: 3)
                } content: {
                    cardStack(depth: 3) {
                        ForEach(folder.items, id: \.typeID) { e in
                            card(.internalModule(typeID: e.typeID), kind: .audioEffect, name: e.displayName, subtitle: e.subtitle, icon: Self.series500Icon)
                        }
                    }
                }
            }
        }
    }

    /// Danger Audio's apps installed as AUv3s without a category: the last folder of the type.
    @ViewBuilder private func otherApps(_ kind: PluginKind) -> some View {
        let apps = StockCatalog.otherApps(kind, registry: registry)
        if !apps.isEmpty {
            group(Self.otherApps, key: key(LibraryPluginType.title(kind) + "/" + Self.otherApps), count: apps.count) {
                cardStack(depth: 3) {
                    ForEach(apps) { p in
                        card(.auv3(p.component), kind: kind, name: p.component.name, subtitle: "Danger Audio · installed as AUv3", icon: LibraryPluginType.icon(kind))
                    }
                }
            }
        }
    }

    /// How many plug-ins a type holds (a 500-series module listed in two categories counts once).
    private func count(_ kind: PluginKind) -> Int {
        let apps = StockCatalog.otherApps(kind, registry: registry).count
        switch kind {
        case .instrument: return StockCatalog.entries(.instrument, registry: registry).count + apps
        case .midiEffect: return MidiEffectCatalog.all.count + apps
        case .audioEffect:
            return StockCatalog.entries(.audioEffect, registry: registry).filter { !Rack.isSeries500($0.source) }.count + Series500Entry.all.count + apps
        }
    }

    // MARK: Pieces

    private func key(_ path: String) -> String { LibraryFolderKey.browserSection("INTERNAL/" + path) }

    /// Stock / 500 Series / Danger Audio AUv3: a folder one step in under its type.
    private func group<Content: View>(_ title: String, key: String, count: Int, @ViewBuilder content: @escaping () -> Content) -> some View {
        LibraryAccordion(key: key) { open in
            LibraryFolderLabel(title: title, icon: "folder", iconTint: Hardware.amberInk, count: count, open: open, depth: 2, altHeight: 40)
        } content: {
            VStack(spacing: 8) { content() }.padding(.top, 8)
        }
    }

    /// A category's name over its cards, with the open / closed chevron.
    private func caption(_ title: String, count: Int, open: Bool, depth: Int) -> some View {
        HStack(spacing: 8) {
            Text(title.uppercased()).font(.system(size: 12, weight: .semibold)).kerning(0.8).foregroundStyle(Hardware.textSecondary)
            Spacer()
            Text("\(count)").font(.system(size: 12, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
            FolderChevron(open: open, size: 10)
        }
        .padding(.leading, 6 + LibraryIndent.of(depth)).padding(.trailing, 6).padding(.top, 6).padding(.bottom, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(open ? "Expanded" : "Collapsed")
    }

    /// Cards stepped in to line up with the caption or folder over them.
    private func cardStack<Content: View>(depth: Int, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 8) { content() }
            .padding(.leading, LibraryIndent.of(depth)).padding(.top, 8)
    }

    /// The card's picture for an instrument category.
    static func icon(_ category: InstrumentCategory) -> String {
        switch category {
        case .synthesizer: return "dial.medium"
        case .sampler: return "waveform"
        case .drums: return "square.grid.3x3.fill"
        case .keyboards: return "pianokeys"
        case .bass: return "guitars"
        case .orchestral: return "music.quarternote.3"
        }
    }

    static let series500Icon = "rectangle.split.3x1"

    /// A plug-in card: icon, name, what it is, and +: an instrument makes a new track with it,
    /// an effect goes on the selected track. Drag it onto a header; hold for the rest.
    private func card(_ source: PluginSource, kind: PluginKind, name: String, subtitle: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 20)).foregroundStyle(Hardware.textPrimary)
                .frame(width: 52, height: 52)
                .neuInset(Hardware.control, corner: AltShell.corner, depth: 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 18, weight: .medium)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Text(subtitle).font(.system(size: 13)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { plus(source, kind: kind) } label: {
                Image(systemName: "plus").font(.system(size: 20, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                    .frame(width: 44, height: 44)
                    .neuRaised(Hardware.control, corner: AltShell.corner, depth: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(kind == .instrument ? "New track with \(name)" : "Add \(name) to the selected track")
        }
        .padding(8)
        .neuRaised(paletteWatch.panelRaised, corner: 10, depth: 2)
        .accessibilityElement(children: .contain)
        .onDrag { DragPayload(kind: .plugin, source: source, pluginKind: kind).itemProvider }
        .dawContextMenu {
            if kind == .instrument {
                Button("New track with \(name)") { plus(source, kind: kind) }
                Button("Load on selected track") { session.flash(session.addToSelectedTrack(source, kind: kind)) }
            } else {
                Button("Add to selected track") { plus(source, kind: kind) }
            }
            FavoriteMenuButton(id: LibraryFavorites.pluginID(source, kind: kind))
        }
    }

    private func plus(_ source: PluginSource, kind: PluginKind) {
        if kind == .instrument {
            session.addInstrumentTrack(source)
        } else {
            session.flash(session.addToSelectedTrack(source, kind: kind))
        }
    }
}
