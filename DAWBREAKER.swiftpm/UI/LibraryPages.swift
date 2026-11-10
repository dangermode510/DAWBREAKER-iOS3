// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Library pages: Audio Patches, Loops, Samples, Plug-in Presets, Favorites
//
// There are no factory audio patches, loops or samples in DAWBREAKER yet, so these pages hold
// what you bring in from Files (IMPORT FROM FILES) and what you save yourself:
//   Audio Patches    every audio patch you saved, plus .dbpatch / .dbstack / .dbchain /
//                    .dbpreset files imported from Files (Share / Save to Files… sends them out)
//   Loops, Samples   audio files or whole folders copied in from Files (Model/LibraryFavorites.swift);
//                    tap to hear, drag onto a track, an editor or a header to add
//   Plug-in Presets  one folder per plug-in that has presets: built-in factory presets, every
//                    AUv3's own presets (factory + saved in its window) and the ones you saved
//                    (PRESET key › Save Preset…); tap to load onto that plug-in on the selected track
//   Favorites        everything you starred, with the same tap / drag / menu as search

/// Share / Save to Files… for one file.
struct LibraryShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

private struct SharedFile: Identifiable { let url: URL; var id: URL { url } }

extension View {
    /// Presents the share sheet while `url` is set.
    func libraryShareSheet(_ url: Binding<URL?>) -> some View {
        sheet(item: Binding(get: { url.wrappedValue.map(SharedFile.init) }, set: { url.wrappedValue = $0?.url })) { f in
            LibraryShareSheet(url: f.url)
        }
    }
}

/// The page's top bar: what the page holds, and IMPORT FROM FILES.
struct LibraryImportBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let note: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(note).font(.system(size: 11)).foregroundStyle(Hardware.textSecondary).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: action) {
                HStack(spacing: 4) { Image(systemName: "square.and.arrow.down"); Text("IMPORT FROM FILES") }.font(Hardware.label(9)).kerning(1)
                    .foregroundStyle(Hardware.onAccent).padding(.horizontal, ShellTheme.isAlternate ? 12 : 8).frame(height: ShellTheme.isAlternate ? 32 : 26)
                    .background {
                        if ShellTheme.isAlternate { NeuSurface(style: .raised, fill: Hardware.accent, corner: AltShell.corner, depth: 2) }
                        else { RoundedRectangle(cornerRadius: 4).fill(Hardware.accent) }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Import from Files")
        }
        .padding(10)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
    }
}

// MARK: Audio Patches

struct AudioPatchesPage: View {
    @EnvironmentObject var session: Session
    @State private var picking = false

    var body: some View {
        VStack(spacing: 0) {
            LibraryImportBar(note: "No factory audio patches yet. Your saved audio patches, and patch, chain and preset files imported from Files.") { picking = true }
            SavedPatchesView(instrument: false)
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { session.importLibraryFiles(urls) }
        }
    }
}

// MARK: Loops and Samples

struct ImportedSoundsPage: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    let kind: ImportedSounds
    @StateObject private var preview = SamplePreview()
    /// The folder shown (nil = the top).
    @State private var path: [URL] = []
    @State private var picking = false
    @State private var importing = false
    @State private var version = 0

    private var here: URL { path.last ?? kind.folder }

    var body: some View {
        let _ = version
        let listing = ImportedSounds.contents(of: here)
        VStack(spacing: 0) {
            LibraryImportBar(note: kind == .loops
                             ? "No factory loops yet. Import audio loops (or whole folders) from Files; a tempo in the file name (\"96 BPM\") shows here."
                             : "No factory samples yet. Import sounds (or whole folders) from Files. Your own folders on a drive stay in Sample Folders.") { picking = true }
            if !path.isEmpty {
                Button { _ = path.popLast() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text(path.count > 1 ? path[path.count - 2].lastPathComponent : kind.rawValue)
                        Spacer()
                        Text(here.lastPathComponent).fontWeight(.semibold).foregroundStyle(Hardware.textPrimary)
                    }
                    .font(.system(size: 13)).foregroundStyle(Hardware.accent)
                    .padding(.horizontal, 12).frame(height: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if importing {
                        Text("Copying from Files…").font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).padding(14)
                    }
                    ForEach(listing.folders, id: \.self) { folderRow($0) }
                    ForEach(listing.files, id: \.self) { fileRow($0) }
                    if listing.folders.isEmpty && listing.files.isEmpty && !importing {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(path.isEmpty ? "No \(kind.rawValue.lowercased()) yet." : "This folder is empty.")
                                .font(.system(size: 13)).foregroundStyle(Hardware.textPrimary)
                            Text("IMPORT FROM FILES copies audio files or folders in. Tap a sound to hear it; drag it onto a track, an editor or a track header to add it.")
                                .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                        }
                        .padding(14)
                    }
                }
                .reportsScrollMotion(.library)
            }
            if preview.fileURL != nil {
                Rectangle().fill(Hardware.hairline).frame(height: 1)
                SamplePreviewPanel(preview: preview)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio, .folder], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            importing = true
            kind.importFiles(urls) { count, skipped in
                importing = false
                version += 1
                session.flash("IMPORTED \(count) \(kind == .loops ? "LOOP" : "SAMPLE")\(count == 1 ? "" : "S")" + (skipped > 0 ? " · \(skipped) SKIPPED" : ""))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ImportedSounds.changed)) { _ in version += 1 }
        .onDisappear { preview.unload() }
    }

    private func folderRow(_ url: URL) -> some View {
        Button { preview.unload(); path.append(url) } label: {
            if ShellTheme.isAlternate {
                // The Library's rounded folder header (UI/LibraryLook.swift).
                LibraryFolderHeader(title: url.lastPathComponent, icon: "folder", iconTint: Hardware.accent, goes: true, height: 44)
                    .padding(.horizontal, LibraryLook.inset).padding(.top, 8)
            } else {
            HStack(spacing: 10) {
                Image(systemName: "folder").foregroundStyle(Hardware.accent).frame(width: 22)
                Text(url.lastPathComponent).font(.system(size: 13)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            }
            .libraryRow(height: 38)
            }
        }
        .buttonStyle(.plain)
        .dawContextMenu {
            Button(role: .destructive) { ImportedSounds.delete(url) } label: { Label("Delete Folder", systemImage: "trash") }
        }
        .onDrag { DragPayload(kind: .folder, fileURL: url).itemProvider }
        .accessibilityHint("Tap to open. Drag onto a track or an editor to add every sound in it.")
    }

    private func fileRow(_ url: URL) -> some View {
        let selected = preview.fileURL == url
        let name = url.deletingPathExtension().lastPathComponent
        let bpm = kind == .loops ? ImportedSounds.tempo(inName: name) : nil
        return Button { preview.select(url, scope: nil) } label: {
            HStack(spacing: 10) {
                Image(systemName: SamplePreviewPanel.rowIcon(selected ? preview.phase : .idle, playing: selected && preview.isPlaying))
                    .foregroundStyle(selected ? Hardware.accent : Hardware.capBlue).frame(width: 22)
                Text(url.lastPathComponent).font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Spacer()
                if let bpm { Text("\(bpm) BPM").font(Hardware.readout(10)).foregroundStyle(Hardware.textSecondary) }
            }
            .libraryRow(height: 36, fill: selected ? Hardware.accent.opacity(0.18) : Hardware.panel)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("Tap to preview. Drag onto a track or an editor to add it.")
        .dawContextMenu {
            Button { preview.select(url, scope: nil) } label: { Label("Preview", systemImage: "play") }
            FavoriteMenuButton(id: LibraryFavorites.importedSoundID(url))
            Button(role: .destructive) {
                if preview.fileURL == url { preview.unload() }
                ImportedSounds.delete(url)
            } label: { Label("Delete", systemImage: "trash") }
        }
        .onDrag { DragPayload(kind: .sample, fileURL: url).itemProvider }
    }
}

// MARK: Plug-in Presets

/// Every plug-in that has presets, one folder each (Model/LibraryPresetFolders.swift): the
/// built-in plug-ins' factory presets, every AUv3's own presets (factory and the ones saved in
/// its window, read by Engine/AUv3PresetCatalog.swift) and yours. Tap a folder to open it, tap
/// a preset to load it onto that plug-in on the selected track.
struct PluginPresetsPage: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var index = LibraryIndex.shared
    @ObservedObject private var catalog = AUv3PresetCatalog.shared
    @State private var picking = false
    @State private var shareURL: URL? = nil
    /// The folder open now (a PresetFolder id, or `PluginPresetsPage.yours`).
    @State private var open: String? = nil

    static let yours = "yours"

    var body: some View {
        let folders = index.presetFolders
        let presets = session.savedPluginPresets
        VStack(spacing: 0) {
            LibraryImportBar(note: "Presets from every plug-in: the built-in ones, every AUv3's own presets, and yours (PRESET › Save Preset…).") { picking = true }
            // A folder opens as a page sliding in from the right; ‹ back slides the list back
            // in from the left (UI/Motion.swift).
            ZStack(alignment: .top) {
            if let open, open == PluginPresetsPage.yours {
                VStack(spacing: 0) {
                    backBar("Your Presets")
                    yoursList(presets)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(LibraryPageFill())
                .transition(.pageForward)
            } else if let open, let folder = folders.first(where: { $0.id == open }) {
                VStack(spacing: 0) {
                    backBar(folder.title)
                    LibrarySearchView(fixed: [LibraryResultGroup(group: .presets, items: folder.items)], showsEverything: true) { _ in }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(LibraryPageFill())
                .id(open)
                .transition(.pageForward)
            } else {
                VStack(spacing: 0) {
                scanLine
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !presets.isEmpty {
                            folderRow(id: PluginPresetsPage.yours, title: "Your Presets", subtitle: "Saved from any plug-in · \(count(presets.count))", icon: "person.crop.square", count: presets.count)
                        }
                        let builtIn = folders.filter { !$0.isAUv3 }
                        if !builtIn.isEmpty {
                            sectionHeader("BUILT-IN PLUG-INS")
                            ForEach(builtIn) { f in folderRow(id: f.id, title: f.title, subtitle: "\(kindName(f.kind)) · \(count(f.items.count))", icon: icon(f.kind), count: f.items.count) }
                        }
                        let au = folders.filter(\.isAUv3)
                        let companies = au.reduce(into: [String]()) { if !$0.contains($1.company) { $0.append($1.company) } }
                        ForEach(companies, id: \.self) { company in
                            sectionHeader(company.uppercased() + " · AUV3")
                            ForEach(au.filter { $0.company == company }) { f in
                                folderRow(id: f.id, title: f.title, subtitle: "\(kindName(f.kind)) · \(count(f.items.count))", icon: icon(f.kind),
                                          count: f.items.count, appIcon: f.source.auv3Component.flatMap { session.plugins.icons[$0.fourCharCodes] })
                            }
                        }
                        if folders.isEmpty && presets.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("No plug-in presets yet").font(.system(size: 13)).foregroundStyle(Hardware.textPrimary)
                                Text("AUv3 presets show here once they are read. Open a plug-in, set it up, then PRESET › Save Preset… to add your own.")
                                    .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                            }
                            .padding(14)
                        }
                    }
                    .reportsScrollMotion(.library)
                    .padding(.bottom, 12)
                }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(LibraryPageFill())
                .transition(.pageBack)
            }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped().contentShape(Rectangle())
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { session.importLibraryFiles(urls) }
        }
        .libraryShareSheet($shareURL)
        .onAppear { catalog.prepare(session: session) }
        // A folder that empties (its plug-in deleted, its last preset deleted) closes.
        .onChange(of: folders.map(\.id)) { ids in
            if let o = open, o != PluginPresetsPage.yours, !ids.contains(o) { open = nil }
        }
    }

    private func count(_ n: Int) -> String { "\(n) preset\(n == 1 ? "" : "s")" }
    private func kindName(_ k: PluginKind) -> String { k == .instrument ? "Instrument" : k == .midiEffect ? "MIDI FX" : "Audio FX" }
    private func icon(_ k: PluginKind) -> String { k == .instrument ? "pianokeys" : k == .midiEffect ? "arrow.triangle.branch" : "slider.vertical.3" }

    /// Which AUv3s are being read, or what was found, and READ AGAIN.
    private var scanLine: some View {
        let read = catalog.sheets.count
        let text: String
        if catalog.waitingForStop {
            text = "Reading AUv3 presets when the transport stops…"
        } else if let name = catalog.reading {
            text = "Reading presets from \(name) (\(catalog.done + 1) of \(max(catalog.total, catalog.done + 1)))…"
        } else {
            var parts = ["\(read) AUv3\(read == 1 ? "" : "s") read"]
            if catalog.emptyCount > 0 { parts.append("\(catalog.emptyCount) without presets") }
            if catalog.failedCount > 0 { parts.append("\(catalog.failedCount) would not open") }
            text = parts.joined(separator: " · ")
        }
        return HStack(spacing: 8) {
            if catalog.reading != nil { ProgressView().controlSize(.small) }
            Text(text).font(.system(size: 10)).foregroundStyle(Hardware.textSecondary).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { catalog.rescan(session: session) } label: {
                Text("READ AGAIN").font(Hardware.label(9)).kerning(1).foregroundStyle(Hardware.textPrimary)
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.control))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(catalog.reading != nil)
            .accessibilityLabel("Read every AUv3's presets again")
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    /// A group title (BUILT-IN PLUG-INS, a company, a plug-in in Your Presets).
    @ViewBuilder
    private func sectionHeader(_ text: String) -> some View {
        if ShellTheme.isAlternate {
            Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                .padding(.horizontal, LibraryLook.inset + 4).padding(.top, 16).padding(.bottom, 2)
                .accessibilityAddTraits(.isHeader)
        } else {
            Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 6)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func backBar(_ title: String) -> some View {
        Button { Motion.run(.page) { open = nil } } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                Text("Plug-in Presets")
                Spacer()
                Text(title).fontWeight(.semibold).foregroundStyle(Hardware.textPrimary).lineLimit(1)
            }
            .font(.system(size: 13)).foregroundStyle(Hardware.accent)
            .padding(.horizontal, 12).frame(height: 34).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func folderRow(id: String, title: String, subtitle: String, icon: String, count: Int? = nil, appIcon: UIImage? = nil) -> some View {
        Button { Motion.run(.page) { open = id } } label: {
            if ShellTheme.isAlternate {
                // The Library's rounded folder header (UI/LibraryLook.swift).
                LibraryFolderHeader(title: title, icon: icon, appIcon: appIcon, iconTint: Hardware.accent, count: count, goes: true, height: 44)
                    .padding(.horizontal, LibraryLook.inset).padding(.top, 8)
            } else {
            LibraryItemRow(icon: icon, tint: Hardware.accent, title: title, subtitle: subtitle) {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(subtitle)")
        .accessibilityHint("Opens this plug-in's presets.")
    }

    /// Your .dbpreset files, by plug-in.
    @ViewBuilder
    private func yoursList(_ presets: [PluginPreset]) -> some View {
        let plugins = Array(Set(presets.map(\.pluginName))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        Text(session.selectedChannelID.flatMap { session.project.track($0) }.map { "Tap to load onto that plug-in on \($0.name) (added if it isn't there)" } ?? "Select a track to load onto")
            .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 6)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(plugins, id: \.self) { plugin in
                    if ShellTheme.isAlternate {
                        // The Library's rounded folder header (UI/LibraryLook.swift).
                        LibraryFolderHeader(title: plugin, icon: "folder", iconTint: Hardware.accent,
                                            count: presets.filter { $0.pluginName == plugin }.count, height: 42)
                            .padding(.horizontal, LibraryLook.inset).padding(.top, 12).padding(.bottom, 4)
                    } else {
                        sectionHeader(plugin.uppercased())
                    }
                    ForEach(presets.filter { $0.pluginName == plugin }) { row($0) }
                }
            }
            .reportsScrollMotion(.library)
            .padding(.bottom, 12)
        }
    }

    private func row(_ p: PluginPreset) -> some View {
        Button { session.libraryLoadPluginPreset(p) } label: {
            LibraryItemRow(icon: "slider.horizontal.3", title: p.name, subtitle: "\(p.pluginName) · \(kindName(p.kind))") {
                if LibraryFavorites.shared.contains(LibraryFavorites.presetID(p)) {
                    Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(Hardware.amberInk)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Tap to load onto \(p.pluginName) on the selected track.")
        .dawContextMenu {
            Button { session.libraryLoadPluginPreset(p) } label: { Label("Load", systemImage: "square.and.arrow.down.on.square") }
            Button { shareURL = PluginPresetStore.url(for: p) } label: { Label("Share / Save to Files…", systemImage: "square.and.arrow.up") }
            FavoriteMenuButton(id: LibraryFavorites.presetID(p))
            Button(role: .destructive) { session.deletePluginPreset(p) } label: { Label("Delete Preset", systemImage: "trash") }
        }
    }
}

// MARK: Favorites

struct FavoritesPage: View {
    @EnvironmentObject var session: Session
    @ObservedObject private var favorites = LibraryFavorites.shared
    @ObservedObject private var index = LibraryIndex.shared
    let openFolder: (SampleFolders.Folder) -> Void

    var body: some View {
        // Re-read when the index changes (a list it holds finished loading).
        let _ = index.results.count
        LibrarySearchView(fixed: index.favoriteGroups(favorites.ids), openFolder: openFolder)
            .padding(.top, 6)
    }
}

// MARK: - The PRESET key (plug-in window bar, rack unit bar)

/// Save Preset… and the presets saved for this plug-in. Works for every plug-in.
struct PluginPresetKey<Label: View>: View {
    @EnvironmentObject var session: Session
    let instanceID: UUID
    @ViewBuilder let label: () -> Label

    var body: some View {
        Menu {
            PluginPresetItems(instanceID: instanceID)
        } label: {
            label()
        }
        // Presets just saved inside an AUv3's own window show in the menu.
        .onAppear { AUv3PresetCatalog.shared.refreshLive(session, only: instanceID) }
    }
}

/// A plug-in's presets as menu items: Save Preset…, its saved presets, an AUv3's own factory and
/// saved presets, and the Library's page. The window bar's PRESET key and every slot and
/// card menu's Show Presets list these.
struct PluginPresetItems: View {
    @EnvironmentObject var session: Session
    let instanceID: UUID

    var body: some View {
        Button { session.presetNamingFor = instanceID } label: { SwiftUI.Label("Save Preset…", systemImage: "square.and.arrow.down") }
        // A stock plug-in's factory presets, by its own groups.
        let factory = session.stockFactoryPresets(for: instanceID)
        if !factory.isEmpty {
            Divider()
            Menu("Factory Presets (\(factory.count))") {
                let folders = factory.reduce(into: [String]()) { if !$0.contains($1.folder) { $0.append($1.folder) } }
                ForEach(folders, id: \.self) { folder in
                    Section(folder) {
                        ForEach(factory.filter { $0.folder == folder }) { p in
                            Button(p.name) { session.loadStockFactoryPreset(p, instance: instanceID) }
                        }
                    }
                }
            }
        }
        let presets = session.pluginPresets(for: instanceID)
        if !presets.isEmpty {
            Divider()
            ForEach(presets) { p in
                Button(p.name) { session.loadPluginPreset(p, instance: instanceID) }
            }
        }
        // An AUv3's own presets: its factory presets and the ones saved in its window.
        if let own = session.ownPresets(instance: instanceID), !(own.factory.isEmpty && own.user.isEmpty) {
            Divider()
            if !own.factory.isEmpty {
                Menu("Factory Presets (\(own.factory.count))") {
                    ForEach(own.factory, id: \.self) { r in
                        Button(r.name) { session.loadAUv3Preset(AUv3PresetRef(component: own.component, kind: own.kind, record: r), instance: instanceID) }
                    }
                }
            }
            if !own.user.isEmpty {
                Menu("Saved in \(own.component.name) (\(own.user.count))") {
                    ForEach(own.user, id: \.self) { r in
                        Button(r.name) { session.loadAUv3Preset(AUv3PresetRef(component: own.component, kind: own.kind, record: r), instance: instanceID) }
                    }
                }
            }
        }
        Divider()
        Button { session.libraryOpenPage("Plug-in Presets") } label: { SwiftUI.Label("Show Plug-in Presets", systemImage: "books.vertical") }
        if let snap = session.pluginSnapshot(instance: instanceID) {
            FavoriteMenuButton(id: LibraryFavorites.pluginID(snap.source, kind: snap.kind))
        }
    }
}

/// A slot or card menu's Show Presets: the plug-in's presets as a submenu.
struct ShowPresetsMenu: View {
    @EnvironmentObject var session: Session
    let instanceID: UUID

    var body: some View {
        Menu {
            PluginPresetItems(instanceID: instanceID)
        } label: {
            SwiftUI.Label("Show Presets", systemImage: "slider.horizontal.3")
        }
    }
}

/// Save Preset…'s name prompt, for whichever menu asked (`Session.presetNamingFor`). Attached once, at the root.
struct SavePresetAlert: ViewModifier {
    @EnvironmentObject var session: Session
    @State private var name = ""

    func body(content: Content) -> some View {
        content.alert("Save Preset", isPresented: Binding(get: { session.presetNamingFor != nil },
                                                          set: { if !$0 { session.presetNamingFor = nil } })) {
            TextField("Preset name", text: $name)
            Button("Save") {
                if let id = session.presetNamingFor { session.savePluginPreset(instance: id, name: name) }
                session.presetNamingFor = nil
                name = ""
            }
            Button("Cancel", role: .cancel) { session.presetNamingFor = nil; name = "" }
        } message: {
            Text("Saves this plug-in's settings. Find it in the Library under Plug-in Presets.")
        }
    }
}

extension Session {
    /// Opens the Library on a page (by its title).
    func libraryOpenPage(_ title: String) {
        browserRequestedPage = title
        browserVisible = true
    }
}
