// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Plug-in browsers
//
// Two faces of one list:
//   EffectBrowserView  the sheet a slot opens, for one kind (instrument / MIDI FX / audio FX)
//   BrowserPanel       the left-hand panel (Y) with all three kinds; a tap adds to the
//                      selected track's matching section
//
// Every list has two sections. INTERNAL: Danger Audio's own plug-ins by type, then category
// folder (Synthesizer, Drums … / EQ, Dynamics …, A to Z inside; Model/PluginFolders.swift).
// EXTERNAL: the AUv3s installed on this iPad, arranged by company name.
// Audio FX split INTERNAL in two (Rack.isSeries500): STOCK AUDIO FX are regular plug-ins
// (no 500-series face) that go in the track's Audio FX like an AUv3; 500 SERIES are the plug-ins with
// a 500-series face, for the Efx Rack. The Efx Rack's own browser (`series500Only`) lists
// only those.

struct EffectBrowserView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let kind: PluginKind
    /// The Efx Rack's browser: only plug-ins with a 500-series face.
    var series500Only = false
    let onPick: (PluginSource) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var session: Session
    @State private var query = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("ADD \(kind.rawValue)").font(.system(size: 16, weight: .bold, design: .monospaced)).foregroundStyle(Hardware.textPrimary).kerning(1.5)
                Spacer()
                Button("Cancel") { dismiss() }.font(Hardware.label(11)).foregroundStyle(Hardware.accent)
            }
            .padding(16)
            SearchField(query: $query)
                .padding(.horizontal, 16)
            PluginListView(kind: kind, query: query, registry: session.plugins, series500Only: series500Only, onPick: onPick)
        }
        .background(Hardware.popover.ignoresSafeArea())
    }
}

struct SearchField: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var query: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Hardware.textSecondary)
            TextField("Search", text: $query)
                .font(Hardware.readout(14))
                .foregroundStyle(Hardware.textPrimary)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Hardware.textSecondary) }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.glass))
    }
}

// MARK: - The list

struct PluginListView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let kind: PluginKind
    let query: String
    @ObservedObject var registry: PluginRegistry
    /// Audio FX for the Efx Rack: only the 500-series list (no stock audio FX, no AUv3s).
    var series500Only = false
    let onPick: (PluginSource) -> Void
    @State private var audioCategory: EffectCategory? = nil
    @State private var midiCategory: MidiEffectCategory? = nil
    @State private var instrumentCategory: InstrumentCategory? = nil

    private var needle: String { query.trimmingCharacters(in: .whitespaces).lowercased() }
    private func matches(_ name: String) -> Bool { needle.isEmpty || name.lowercased().contains(needle) }

    var body: some View {
        VStack(spacing: 0) {
            if kind == .audioEffect {
                categoryChips(EffectCategory.allCases.map { ($0.rawValue, $0 == audioCategory) }) { i in
                    audioCategory = i.map { EffectCategory.allCases[$0] }
                }
            } else if kind == .instrument {
                categoryChips(InstrumentCategory.allCases.map { ($0.rawValue, $0 == instrumentCategory) }) { i in
                    instrumentCategory = i.map { InstrumentCategory.allCases[$0] }
                }
            } else if kind == .midiEffect {
                categoryChips(MidiEffectCategory.allCases.map { ($0.rawValue, $0 == midiCategory) }) { i in
                    midiCategory = i.map { MidiEffectCategory.allCases[$0] }
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    internalSection
                    if !(series500Only && kind == .audioEffect) { externalSection }
                }
                .reportsScrollMotion(.library)
                .padding(.horizontal, ShellTheme.isAlternate ? LibraryLook.inset : 16)
                .padding(.top, ShellTheme.isAlternate ? 4 : 0)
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
            .padding(.horizontal, ShellTheme.isAlternate ? LibraryLook.inset : 16)
            .padding(.vertical, 10)
        }
    }

    // INTERNAL: Danger Audio by type, then category folder (Model/PluginFolders.swift).
    @ViewBuilder private var internalSection: some View {
        let isAudio = kind == .audioEffect
        // Built in, and the Danger Audio apps with a category (DangerAudioApp): every one of this kind
        // that matches, by category.
        let builtIn = StockCatalog.entries(kind, registry: registry).filter { d in
            inCategory(d) && (matches(d.displayName) || matches(d.subtitle) || d.searchTags.contains { matches($0) })
        }
        // Danger Audio's other apps still hosted as AUv3s (not compiled in, no category yet).
        let builtInNames = Set(StockCatalog.all.map { $0.displayName.lowercased() })
        let stockAU = registry.stock(for: kind).filter {
            matches($0.component.name) && !builtInNames.contains($0.component.name.lowercased())
                && DangerAudioApp.of(fourCharCodes: $0.component.fourCharCodes) == nil
        }
        // Audio FX: regular stock plug-ins (no 500-series face) for the track's Audio FX, then
        // the 500-series modules and panels (Console E, Red Clip) as the Efx Rack's own group.
        // The Efx Rack's browser shows only the 500-series group.
        let regular = isAudio ? builtIn.filter { !Rack.isSeries500($0.source) } : builtIn
        let regularFolders = PluginFolders.group(regular, order: StockCatalog.folderOrder(kind), folder: \.folderKey, name: \.displayName)
        let series500: [Series500Entry] = isAudio
            ? Series500Entry.all.filter { e in
                (audioCategory == nil || e.category == audioCategory) && (matches(e.displayName) || matches(e.subtitle) || e.searchTags.contains { matches($0) })
            }
            : []
        let readyMidi: [MidiProcessorDescriptor] = kind == .midiEffect
            ? MidiEffectCatalog.all.filter { (midiCategory == nil || $0.category == midiCategory) && matches($0.displayName) }
            : []
        let showsStock = !(isAudio && series500Only)
        if showsStock && kind != .midiEffect {
            sectionHeader(isAudio ? "STOCK AUDIO FX — DANGER AUDIO" : "STOCK INSTRUMENTS — DANGER AUDIO", color: Hardware.amberInk)
            ForEach(regularFolders, id: \.key) { folder in
                pluginFolder(LibraryFolderKey.pluginCategory(kindKey, folder.key), title: folder.title, count: folder.items.count) {
                    ForEach(folder.items, id: \.id) { d in
                        pluginRow(d.source, name: d.displayName, subtitle: d.subtitle,
                                  tag: isAudio ? "STOCK · AUDIO FX" : "STOCK · INSTRUMENT")
                    }
                }
            }
            if !stockAU.isEmpty {
                pluginFolder(LibraryFolderKey.pluginCategory(kindKey, "danger-audio-auv3"), title: "Danger Audio AUv3", count: stockAU.count) {
                    stockAURows(stockAU)
                }
            }
            if regularFolders.isEmpty && stockAU.isEmpty {
                nothingMatches
            }
        }
        if isAudio {
            sectionHeader("500 SERIES — EFX RACK", color: Hardware.amberInk)
                .padding(.top, showsStock ? 10 : 0)
            ForEach(Series500Entry.folders(series500), id: \.key) { folder in
                pluginFolder(LibraryFolderKey.pluginCategory(kindKey, "500/" + folder.key), title: folder.title, count: folder.items.count) {
                    ForEach(folder.items, id: \.typeID) { e in
                        pluginRow(.internalModule(typeID: e.typeID), name: e.displayName, subtitle: e.subtitle, tag: "500 SERIES")
                    }
                }
            }
            if series500.isEmpty { nothingMatches }
        }
        if kind == .midiEffect {
            // Stock MIDI FX (their own soft face), then the 500-series MIDI FX (500-series faceplates).
            let stockMidi = readyMidi.filter { $0.stock }, series500Midi = readyMidi.filter { !$0.stock }
            sectionHeader("STOCK MIDI FX — DANGER AUDIO", color: Hardware.amberInk)
            ForEach(stockMidi, id: \.typeID) { d in
                pluginRow(.internalModule(typeID: d.typeID), name: d.displayName, subtitle: d.subtitle, tag: "STOCK · MIDI FX")
            }
            stockAURows(stockAU)
            if stockMidi.isEmpty && stockAU.isEmpty { nothingMatches }
            sectionHeader("500 SERIES — MIDI FX", color: Hardware.amberInk)
                .padding(.top, 10)
            ForEach(series500Midi, id: \.typeID) { d in
                pluginRow(.internalModule(typeID: d.typeID), name: d.displayName, subtitle: d.subtitle, tag: "500 SERIES · " + d.category.rawValue)
            }
            if series500Midi.isEmpty { nothingMatches }
        }
    }

    /// The category chip picked (ALL = none) lets this stock plug-in through.
    private func inCategory(_ d: StockEntry) -> Bool {
        switch kind {
        case .audioEffect: return audioCategory == nil || d.category == audioCategory
        case .instrument: return instrumentCategory == nil || d.instrumentCategory == instrumentCategory
        case .midiEffect: return true
        }
    }

    private var nothingMatches: some View {
        Text("Nothing matches.").font(Hardware.readout(11)).foregroundStyle(Hardware.textSecondary).padding(.vertical, 6)
    }

    /// A tappable, draggable Danger Audio plug-in (hold for Favorites).
    private func pluginRow(_ source: PluginSource, name: String, subtitle: String, tag: String) -> some View {
        Button { onPick(source) } label: {
            row(name: name, subtitle: subtitle, tag: tag, enabled: true)
        }
        .buttonStyle(.plain)
        .onDrag { DragPayload(kind: .plugin, source: source, pluginKind: kind).itemProvider }
        .dawContextMenu { FavoriteMenuButton(id: LibraryFavorites.pluginID(source, kind: kind)) }
    }

    /// The page's key for remembered folders (Model/LibraryFolderMemory.swift).
    private var kindKey: String { "\(kind)" }

    /// A category or company folder that opens in place over its plug-ins (UI/LibraryAccordion.swift);
    /// every folder shows open while the search filters the list.
    private func pluginFolder<Rows: View>(_ key: String, title: String, tint: Color = Hardware.amberInk, count: Int,
                                          @ViewBuilder rows: @escaping () -> Rows) -> some View {
        LibraryAccordion(key: key, forcedOpen: !needle.isEmpty) { open in
            folderHeader(title, count: count, tint: tint, open: open)
        } content: {
            VStack(alignment: .leading, spacing: 6) { rows() }.padding(.top, 6)
        }
    }

    /// A folder's name over its plug-ins, with the open / closed chevron.
    @ViewBuilder private func folderHeader(_ title: String, count: Int, tint: Color, open: Bool) -> some View {
        if ShellTheme.isAlternate {
            LibraryFolderHeader(title: title, icon: "folder", iconTint: tint, count: count, open: open, height: 40)
                .padding(.top, 8)
        } else {
            HStack(spacing: 6) {
                EngravedLabel(text: "\(title.uppercased())  ·  \(count)", size: 9, color: Hardware.textPrimary)
                Spacer(minLength: 4)
                FolderChevron(open: open, size: 9)
            }
            .padding(.top, 8).padding(.bottom, 2)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(open ? "Expanded" : "Collapsed")
        }
    }

    /// Danger Audio apps installed as AUv3s: regular plug-ins, never 500-series.
    @ViewBuilder private func stockAURows(_ plugins: [InstalledPlugin]) -> some View {
        ForEach(plugins) { plugin in
            Button { onPick(.auv3(plugin.component)) } label: {
                row(name: plugin.component.name, subtitle: "Danger Audio · installed as AUv3", tag: "STOCK", enabled: true)
            }
            .buttonStyle(.plain)
            .onDrag { DragPayload(kind: .plugin, source: .auv3(plugin.component), pluginKind: kind).itemProvider }
            .dawContextMenu { FavoriteMenuButton(id: LibraryFavorites.pluginID(.auv3(plugin.component), kind: kind)) }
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
                .font(Hardware.readout(11)).foregroundStyle(Hardware.textSecondary).padding(.vertical, 6)
        }
        ForEach(companies) { company in
            pluginFolder(LibraryFolderKey.pluginCompany(kindKey, company.name), title: company.name, tint: Hardware.accent, count: company.plugins.count) {
                ForEach(company.plugins) { plugin in
                    Button { onPick(.auv3(plugin.component)) } label: {
                        row(name: plugin.component.name, subtitle: company.name, tag: "AUv3", enabled: true)
                    }
                    .buttonStyle(.plain)
                    .onDrag { DragPayload(kind: .plugin, source: .auv3(plugin.component), pluginKind: kind).itemProvider }
                    .dawContextMenu { FavoriteMenuButton(id: LibraryFavorites.pluginID(.auv3(plugin.component), kind: kind)) }
                }
            }
        }
    }

    @ViewBuilder private func sectionHeader(_ text: String, color: Color) -> some View {
        if ShellTheme.isAlternate {
            // The Library's rounded folder header (UI/LibraryLook.swift).
            LibraryFolderHeader(title: text, icon: color == Hardware.capBlue ? "puzzlepiece.extension" : "shippingbox", iconTint: color)
                .padding(.top, 6)
        } else {
            classicSectionHeader(text, color: color)
        }
    }

    private func classicSectionHeader(_ text: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Rectangle().fill(color).frame(width: 3, height: 12)
            EngravedLabel(text: text, size: 9, color: color)
            Spacer()
        }
        .padding(.top, 6)
    }

    @ViewBuilder private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        if ShellTheme.isAlternate {
            LibraryChip(title: title, selected: selected, action: action)
        } else {
            classicChip(title, selected: selected, action: action)
        }
    }

    private func classicChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Hardware.label(9)).kerning(1)
                .foregroundStyle(selected ? Hardware.onAccent : Hardware.textPrimary)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 3).fill(selected ? Hardware.accent : Hardware.panelLight))
        }
        .buttonStyle(.plain)
    }

    private func row(name: String, subtitle: String, tag: String, enabled: Bool) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(enabled ? (kind == .midiEffect ? Hardware.capGreen : (kind == .instrument ? Hardware.capAmber : Hardware.capBlue)) : Hardware.textSecondary.opacity(0.4))
                .frame(width: 4, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(enabled ? Hardware.textPrimary : Hardware.textSecondary)
                    .lineLimit(1)
                Text(subtitle).font(.system(size: 10)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            }
            Spacer()
            EngravedLabel(text: tag, size: 8, color: Hardware.textSecondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(PanelBackground(fill: enabled ? Hardware.panel : Hardware.panel.opacity(0.5)))
        .contentShape(Rectangle())
    }
}

// MARK: - The left-hand browser panel (Y)

struct BrowserPanel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject var registry: PluginRegistry
    @State private var page: Page? = nil
    @State private var query = ""

    /// The Browser: a list of sections, each opening a page (UI/LibraryPages.swift holds
    /// Audio Patches, Loops, Samples, Plug-in Presets and Favorites).
    enum Page: String, Identifiable {
        case instrumentPatches = "Instrument Patches", audioPatches = "Audio Patches", loops = "Loops", samples = "Samples"
        case pluginPresets = "Plug-in Presets", midiFiles = "MIDI Files"
        case instruments = "Instruments (stock + AUv3)", midiEffects = "MIDI Effects (stock + AUv3)", audioEffects = "Audio Effects (stock + AUv3)"
        case auInstruments = "AUv3 Instruments", auMidiEffects = "AUv3 MIDI FX", auAudioEffects = "AUv3 Effects"
        case sampleFolders = "Sample Folders", yourInstrumentPatches = "Your Instrument Patches", yourAudioPatches = "Your Audio Patches", yourStackPatches = "Your Track Stack Patches", favorites = "Favorites"
        var id: String { rawValue }
        /// The page's title in the Alternate layout (the names on the Library's list).
        var altTitle: String {
            switch self {
            case .instruments: return "Instruments"
            case .midiEffects: return "MIDI Effects"
            case .audioEffects: return "Audio Effects"
            case .yourInstrumentPatches: return "Patches"
            case .yourStackPatches: return "Track Stack Patches"
            default: return rawValue
            }
        }
        var icon: String {
            switch self {
            case .instrumentPatches, .yourInstrumentPatches: return "pianokeys"
            case .audioPatches, .yourAudioPatches: return "waveform"
            case .yourStackPatches: return "square.stack.3d.up"
            case .loops: return "repeat"
            case .samples, .sampleFolders: return "folder"
            case .pluginPresets: return "slider.horizontal.3"
            case .midiFiles: return "music.note.list"
            case .instruments: return "music.note"
            case .auInstruments: return "pianokeys.inverse"
            case .auMidiEffects: return "arrow.triangle.branch"
            case .auAudioEffects: return "slider.vertical.3"
            case .midiEffects: return "arrow.triangle.branch"
            case .audioEffects: return "dial.medium"
            case .favorites: return "heart"
            }
        }
        var kind: PluginKind? {
            switch self {
            case .instruments, .auInstruments: return .instrument
            case .midiEffects, .auMidiEffects: return .midiEffect
            case .audioEffects, .auAudioEffects: return .audioEffect
            default: return nil
            }
        }
        /// The patch page for a track of `kind` when `current` is a patch page (nil: not a patch
        /// page, or no patches for that kind of track).
        static func patchPage(_ current: Page, for kind: TrackKind) -> Page? {
            let audio: Set<Page> = [.audioPatches, .yourAudioPatches], instrument: Set<Page> = [.instrumentPatches, .yourInstrumentPatches]
            guard audio.contains(current) || instrument.contains(current) else { return nil }
            switch kind {
            case .audio: return audio.contains(current) ? current : .audioPatches
            case .midi: return instrument.contains(current) ? current : .instrumentPatches
            case .bus, .master: return nil
            }
        }
        /// The search results group listed first while searching from this page.
        var searchGroup: LibraryItem.Group? {
            switch self {
            case .instruments, .auInstruments: return .instruments
            case .instrumentPatches: return .presets
            case .audioEffects, .auAudioEffects: return .audioEffects
            case .midiEffects, .auMidiEffects: return .midiEffects
            case .samples, .loops, .sampleFolders: return .sounds
            case .yourInstrumentPatches, .yourAudioPatches, .yourStackPatches, .audioPatches: return .patches
            case .pluginPresets: return .presets
            case .midiFiles: return .midiFiles
            case .favorites: return nil
            }
        }
    }

    /// A folder picked in the search results: Sample Folders opens on it.
    @State private var folderStart: SampleFolders.Folder? = nil

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        Group {
            if ShellTheme.isAlternate {
                // Alternate: the list of pages and every page share one look
                // (UI/LibraryLook.swift): big title, rounded search, rounded folder headers.
                // A page slides in from the right over the list, ‹ back slides it out again
                // and the list back in from the left (UI/Motion.swift).
                ZStack {
                    if let page { altPage(page).id(page).transition(.pageForward) } else { altRoot.transition(.pageBack) }
                }
                .onAppear { takeRequestedPage() }
                .onChange(of: session.browserRequestedPage) { _ in takeRequestedPage() }
            } else {
                classicBody
            }
        }
        // MIDI files dropped on the Library from outside the app are kept in MIDI Files for
        // later (Model/Session+MIDIFileDrop.swift), and that page opens. Only files are taken
        // here, so the Library's own drags pass over it untouched.
        .onDrop(of: [.midi, .fileURL], isTargeted: nil) { providers in
            guard FileDrop.holdsFiles(providers) else { return false }
            FileDrop.load(providers) { urls in
                MIDIFileLibrary.keep(urls) { kept, skipped in
                    session.flash(kept == 0 ? "ONLY MIDI FILES ARE KEPT HERE"
                                            : "\(kept) MIDI FILE\(kept == 1 ? "" : "S") KEPT IN LIBRARY" + (skipped > 0 ? " · \(skipped) SKIPPED" : ""))
                    if kept > 0 { Motion.run(.page) { page = .midiFiles } }
                }
            }
            return true
        }
        // Library search (Model/LibrarySearch.swift): one index for every page.
        .onAppear { LibraryIndex.shared.prepare(session: session); LibraryIndex.shared.search(query) }
        .onChange(of: query) { q in LibraryIndex.shared.search(q) }
        .onChange(of: registry.totalCount) { _ in LibraryIndex.shared.refreshPlugins(registry) }
        .onChange(of: registry.lastScan) { _ in LibraryIndex.shared.refreshPlugins(registry) }
        .onChange(of: session.patchListVersion) { _ in LibraryIndex.shared.refreshSaved(session: session) }
        .onChange(of: page) { p in if p != .sampleFolders { folderStart = nil } }
        // On a patch page, picking another kind of track turns to its patches (an audio
        // track's Library is Audio Patches, a software instrument track's Instrument Patches).
        .onChange(of: session.selectedChannelID) { id in
            guard let p = page, let kind = id.flatMap({ session.project.track($0)?.kind }),
                  let next = Page.patchPage(p, for: kind), next != p else { return }
            Motion.run(.page) { page = next }
        }
    }

    /// The results, in place of the page while something is typed.
    private var searchResults: some View {
        LibrarySearchView(firstGroup: page?.searchGroup) { folder in
            folderStart = folder
            query = ""
            Motion.run(.page) { page = .sampleFolders }
        }
    }

    // MARK: Alternate root (UI/ShellTheme.swift): search, categories, INTERNAL cards, EXTERNAL

    private var altRoot: some View {
        VStack(spacing: 0) {
            altTitleBar("Browser", back: false)
            LibrarySearchField(query: $query)
                .padding(.horizontal, LibraryLook.inset).padding(.bottom, 10)
            if !searching {
                ScrollView {
                    VStack(spacing: 8) {
                        VStack(spacing: 8) {
                            altRow("Instruments", icon: "pianokeys", page: .instruments)
                            altRow("Audio Effects", icon: "waveform.path", page: .audioEffects)
                            altRow("MIDI Effects", icon: "circle.grid.3x3", page: .midiEffects)
                            altRow("Samples", icon: "chart.bar.xaxis", page: .samples)
                            altRow("Sample Folders", icon: "folder", page: .sampleFolders)
                            altRow("Loops", icon: "repeat", page: .loops)
                            altRow("MIDI Files", icon: "music.note.list", page: .midiFiles)
                            altRow("Instrument Patches", icon: "pianokeys", page: .instrumentPatches)
                            altRow("Patches", icon: "square.3.layers.3d", page: .yourInstrumentPatches)
                            altRow("Audio Patches", icon: "waveform", page: .audioPatches)
                            altRow("Track Stack Patches", icon: "square.stack.3d.up", page: .yourStackPatches)
                            altRow("Plug-in Presets", icon: "slider.horizontal.3", page: .pluginPresets)
                            altRow("Favorites", icon: "star", page: .favorites, last: true)
                        }
                        // INTERNAL / EXTERNAL are folders that open in place: their cards drop
                        // down from under the header and slide back up into it, and each is
                        // remembered (UI/LibraryAccordion.swift).
                        LibraryAccordion(key: LibraryFolderKey.browserSection("INTERNAL"), defaultOpen: true) { open in
                            altSection("INTERNAL", open: open)
                        } content: {
                            VStack(spacing: 8) {
                                // Stock instruments by category folder (Model/PluginFolders.swift),
                                // each one opening in place too.
                                ForEach(StockCatalog.folders(.instrument, registry: registry), id: \.key) { folder in
                                    LibraryAccordion(key: LibraryFolderKey.browserSection("INTERNAL/" + folder.key), defaultOpen: true) { open in
                                        altFolderCaption(folder.title, count: folder.items.count, open: open)
                                    } content: {
                                        VStack(spacing: 8) {
                                            ForEach(folder.items, id: \.id) { d in altInstrumentCard(d) }
                                        }
                                        .padding(.top, 8)
                                    }
                                }
                            }
                            .padding(.top, 8)
                        }
                        LibraryAccordion(key: LibraryFolderKey.browserSection("EXTERNAL")) { open in
                            altSection("EXTERNAL", open: open)
                        } content: {
                            VStack(spacing: 8) {
                                altRow("AUv3 Instruments", icon: "pianokeys.inverse", page: .auInstruments)
                                altRow("AUv3 MIDI FX", icon: "arrow.triangle.branch", page: .auMidiEffects)
                                altRow("AUv3 Effects", icon: "slider.vertical.3", page: .auAudioEffects, last: true)
                                Text("\(registry.totalCount) AUv3 extensions found").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
                            }
                            .padding(.top, 8)
                        }
                    }
                    .reportsScrollMotion(.library)
                    .padding(.horizontal, LibraryLook.inset).padding(.top, 4).padding(.bottom, 12)
                }
            } else {
                // Search: everything in the Library (UI/LibrarySearchView.swift).
                searchResults
            }
        }
        .background(Hardware.panel)
        .overlay(alignment: .trailing) { Rectangle().fill(Hardware.hairline).frame(width: 1) }
    }

    /// The Library title bar in the Alternate layout: ‹ back (on a page), the title, rescan, ✕.
    private func altTitleBar(_ title: String, back: Bool) -> some View {
        HStack(spacing: 4) {
            if back {
                Button { Motion.run(.page) { page = nil } } label: {
                    Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                        .frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to the Library")
            }
            Text(title).font(.system(size: back ? 22 : 26, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            Button { registry.rescan() } label: {
                Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                    .frame(width: 40, height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Rescan plug-ins")
            Button { session.browserVisible = false } label: {
                Image(systemName: "xmark").font(.system(size: 20, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close library")
        }
        .padding(.leading, back ? 4 : 14).padding(.trailing, 14).frame(height: 58)
    }

    /// A page in the Alternate layout: the same title bar and search field as the list of
    /// pages, then the page itself on the same background.
    private func altPage(_ p: Page) -> some View {
        VStack(spacing: 0) {
            altTitleBar(p.altTitle, back: true)
            LibrarySearchField(query: $query)
                .padding(.horizontal, LibraryLook.inset).padding(.bottom, 10)
            if searching {
                searchResults
            } else {
                pageView(p)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Hardware.panel)
        .overlay(alignment: .trailing) { Rectangle().fill(Hardware.hairline).frame(width: 1) }
    }

    /// A page of the Library: a rounded folder header that opens it.
    private func altRow(_ title: String, icon: String, page p: Page, last: Bool = false) -> some View {
        Button { Motion.run(.page) { page = p } } label: {
            LibraryFolderHeader(title: title, icon: icon, goes: true, height: 50)
        }
        .buttonStyle(.plain)
    }

    /// INTERNAL / EXTERNAL: the rounded folder header of a group that opens in place.
    private func altSection(_ title: String, open: Bool) -> some View {
        LibraryFolderHeader(title: title, icon: title == "INTERNAL" ? "shippingbox" : "puzzlepiece.extension", open: open)
            .padding(.top, 8)
    }

    /// A category's name over its instrument cards, with the open / closed chevron.
    private func altFolderCaption(_ title: String, count: Int, open: Bool) -> some View {
        HStack(spacing: 8) {
            Text(title.uppercased()).font(.system(size: 12, weight: .semibold)).kerning(0.8).foregroundStyle(Hardware.textSecondary)
            Spacer()
            Text("\(count)").font(.system(size: 12, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
            FolderChevron(open: open, size: 10)
        }
        .padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(open ? "Expanded" : "Collapsed")
    }

    /// The card's picture for a category.
    private func altInstrumentIcon(_ d: StockEntry) -> String {
        switch d.instrumentCategory ?? .synthesizer {
        case .synthesizer: return "dial.medium"
        case .sampler: return "waveform"
        case .drums: return "square.grid.3x3.fill"
        case .keyboards: return "pianokeys"
        case .bass: return "guitars"
        case .orchestral: return "music.quarternote.3"
        }
    }

    /// A stock instrument: icon, name, what it is, + (a new track with it). Drag it onto a header too.
    private func altInstrumentCard(_ d: StockEntry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: altInstrumentIcon(d))
                .font(.system(size: 20)).foregroundStyle(Hardware.textPrimary)
                .frame(width: 52, height: 52)
                .neuInset(Hardware.control, corner: AltShell.corner, depth: 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.displayName).font(.system(size: 18, weight: .medium)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Text(d.subtitle).font(.system(size: 13)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { session.addInstrumentTrack(d.source) } label: {
                Image(systemName: "plus").font(.system(size: 20, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                    .frame(width: 44, height: 44)
                    .neuRaised(Hardware.control, corner: AltShell.corner, depth: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New track with \(d.displayName)")
        }
        .padding(8)
        .neuRaised(paletteWatch.panelRaised, corner: 10, depth: 2)
        .accessibilityElement(children: .contain)
    }

    private var classicBody: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if let page {
                    Button { Motion.run(.page) { self.page = nil } } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                            Text("Browser").font(.system(size: 14))
                        }
                        .foregroundStyle(Hardware.amberInk)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Text(page.rawValue).font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                } else {
                    Text("Browser").font(.system(size: 16, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                }
                Spacer()
                Button { registry.rescan() } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                        .frame(width: 26, height: 22).background(RoundedRectangle(cornerRadius: 3).fill(Hardware.panelLight))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Rescan plug-ins")
                Button { session.browserVisible = false } label: {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .heavy)).foregroundStyle(Hardware.textPrimary)
                        .frame(width: 48, height: 34).background(RoundedRectangle(cornerRadius: 4).fill(Hardware.panelLight))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close library")
            }
            .padding(.horizontal, 12).frame(height: 44)
            Rectangle().fill(Hardware.hairline).frame(height: 1)
            // The Library's search field, on the list of pages and on every page.
            LibrarySearchField(query: $query)
                .padding(.horizontal, ShellTheme.isAlternate ? 12 : 10).padding(.vertical, 8)
            if searching {
                searchResults
            } else {
                // A page slides in from the right over the list, ‹ Browser slides it out again
                // and the list back in from the left (UI/Motion.swift).
                ZStack(alignment: .top) {
                    if let page {
                        VStack(spacing: 0) { pageView(page) }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .background(Hardware.rail)
                            .id(page)
                            .transition(.pageForward)
                    } else {
                        sections
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .background(Hardware.rail)
                            .transition(.pageBack)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipped().contentShape(Rectangle())
            }
        }
        .background(Hardware.rail)
        .overlay(alignment: .trailing) { Rectangle().fill(Hardware.hairline).frame(width: 2) }
        // Track menu › Show Patches opens a page here.
        .onAppear { takeRequestedPage() }
        .onChange(of: session.browserRequestedPage) { _ in takeRequestedPage() }
    }

    private func takeRequestedPage() {
        guard let name = session.browserRequestedPage else { return }
        session.browserRequestedPage = nil
        if let p = Page(rawValue: name) { Motion.run(.page) { page = p } }
    }

    private var sections: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                sectionHeader("DANGER AUDIO SOUNDS")
                row(.instrumentPatches); row(.audioPatches); row(.loops); row(.samples); row(.pluginPresets)
                sectionHeader("PLUG-INS")
                row(.instruments); row(.midiEffects); row(.audioEffects)
                sectionHeader("AUDIO UNITS ON THIS IPAD")
                row(.auInstruments); row(.auMidiEffects); row(.auAudioEffects)
                sectionHeader("YOUR SOUNDS")
                row(.sampleFolders); row(.midiFiles); row(.yourInstrumentPatches); row(.yourAudioPatches); row(.yourStackPatches); row(.favorites)
                Text("\(registry.totalCount) AUv3 extensions found").font(.system(size: 9)).foregroundStyle(Hardware.textSecondary).padding(12)
            }
            .reportsScrollMotion(.library)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            .padding(.horizontal, 14).padding(.top, 16).padding(.bottom, 6)
    }

    private func row(_ p: Page) -> some View {
        Button { Motion.run(.page) { page = p } } label: {
            HStack(spacing: 10) {
                Image(systemName: p.icon).font(.system(size: 14)).foregroundStyle(Hardware.amberInk).frame(width: 22)
                Text(p.rawValue).font(.system(size: 14)).foregroundStyle(Hardware.textPrimary)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            }
            .padding(.horizontal, 14).frame(height: 40)
            .background(Hardware.panel)
            .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1).padding(.leading, 46) }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func pageView(_ p: Page) -> some View {
        if p == .sampleFolders {
            SampleFoldersView(startAt: folderStart)
        } else if p == .instrumentPatches {
            MS26PatchesView()
        } else if p == .yourInstrumentPatches || p == .yourAudioPatches {
            SavedPatchesView(instrument: p == .yourInstrumentPatches)
        } else if p == .yourStackPatches {
            SavedStackPatchesView()
        } else if p == .auInstruments || p == .auMidiEffects || p == .auAudioEffects, let kind = p.kind {
            AUv3FolderView(kind: kind, registry: registry, showsSearch: false)
        } else if let kind = p.kind {
            Text(targetLine).font(.system(size: 10)).foregroundStyle(Hardware.textSecondary).padding(.horizontal, 12).padding(.bottom, 6)
            PluginListView(kind: kind, query: "", registry: registry) { source in
                session.flash(session.addToSelectedTrack(source, kind: kind))
            }
        } else if p == .audioPatches {
            AudioPatchesPage()
        } else if p == .loops || p == .samples {
            ImportedSoundsPage(kind: p == .loops ? .loops : .samples).id(p)
        } else if p == .pluginPresets {
            PluginPresetsPage()
        } else if p == .midiFiles {
            MIDIFilesPage()
        } else {
            FavoritesPage { folder in
                folderStart = folder
                Motion.run(.page) { page = .sampleFolders }
            }
        }
    }

    private var targetLine: String {
        if let id = session.selectedChannelID, let t = session.project.track(id) {
            return "Tap to add to \(t.name)"
        }
        return "Select a track to add to"
    }
}

// MARK: - Your saved patches (Track menu › Show Patches, Save Patch; mixer strip › Save Patch)

/// The patches you saved (channel strips: instrument, MIDI FX, Audio FX, console), split like
/// The Library: instrument patches (with an instrument) and audio patches (without). Tap
/// one to load it onto every selected track; hold for the patch menu (UI/LibraryPages.swift ›
/// PatchMenuItems).
struct SavedPatchesView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let instrument: Bool
    @EnvironmentObject var session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PatchTargetLine()
            ScrollView {
                SavedPatchRows(instrument: instrument)
                    .reportsScrollMotion(.library)
            }
        }
    }
}

// MARK: - Your track stack patches (Model/TrackStackPatches.swift)

/// Whole Folder / Summing Stacks saved with Save Patch on a stack's main. Tap one to bring the
/// stack in (main, subtracks, instruments, plug-ins, sends, auxes, routing) below the selected
/// track; hold for Load / Delete.
struct SavedStackPatchesView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    /// Share / Save to Files… (the patch file).
    @State private var shareURL: URL? = nil

    var body: some View { list.libraryShareSheet($shareURL) }

    @ViewBuilder private var list: some View {
        let patches = session.savedStackPatches
        let below = session.selectedTrackList.last.flatMap { session.project.track($0) }
        VStack(alignment: .leading, spacing: 0) {
            Text(below.map { "Tap to add the stack below \($0.name)" } ?? "Tap to add the stack at the bottom")
                .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary).padding(12)
            if patches.isEmpty {
                LibraryEmptyNote(icon: "square.stack.3d.up", title: "No saved track stack patches yet",
                                 detail: "Select a Folder or Summing Stack's main, then Track menu › Save Patch (or its mixer strip's menu › Save Patch)")
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(patches, id: \.name) { patch in
                            Button { session.loadStackPatch(patch) } label: {
                                LibraryItemRow(icon: patch.kind == .folder ? "folder" : "sum", title: patch.name, subtitle: patch.summary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint(patch.summary)
                            .dawContextMenu {
                                Button { session.loadStackPatch(patch) } label: { Label("Load", systemImage: "square.and.arrow.down.on.square") }
                                Button { shareURL = session.store.stackPatchFileURL(patch.name) } label: { Label("Share / Save to Files…", systemImage: "square.and.arrow.up") }
                                FavoriteMenuButton(id: LibraryFavorites.stackPatchID(patch.name))
                                Button(role: .destructive) { session.deleteStackPatch(patch) } label: { Label("Delete Patch", systemImage: "trash") }
                            }
                        }
                    }
                    .reportsScrollMotion(.library)
                }
            }
        }
    }
}
