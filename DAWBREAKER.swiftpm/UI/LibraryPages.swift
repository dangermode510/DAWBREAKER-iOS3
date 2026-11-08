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
//   Plug-in Presets  the presets you saved from any plug-in (PRESET key › Save Preset…),
//                    by plug-in; tap to load onto that plug-in on the selected track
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
            .padding(.horizontal, 14).frame(height: 38).background(Hardware.panel)
            .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1).padding(.leading, 46) }
            .contentShape(Rectangle())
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
            .padding(.horizontal, 14).frame(height: 36)
            .background(selected ? Hardware.accent.opacity(0.18) : Hardware.panel)
            .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1).padding(.leading, 46) }
            .contentShape(Rectangle())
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

struct PluginPresetsPage: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var picking = false
    @State private var shareURL: URL? = nil

    var body: some View {
        let presets = session.savedPluginPresets
        let plugins = Array(Set(presets.map(\.pluginName))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let targets = session.selectedChannelID.flatMap { session.project.track($0) }
        VStack(spacing: 0) {
            LibraryImportBar(note: "Your presets, saved from any plug-in (PRESET › Save Preset… on its window or rack unit). Factory presets come with each stock plug-in.") { picking = true }
            Text(targets.map { "Tap to load onto that plug-in on \($0.name) (added if it isn't there)" } ?? "Select a track to load onto")
                .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 6)
            if presets.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 26)).foregroundStyle(Hardware.textSecondary)
                    Text("No plug-in presets yet").font(.system(size: 13)).foregroundStyle(Hardware.textPrimary)
                    Text("Open a plug-in, set it up, then PRESET › Save Preset…").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(plugins, id: \.self) { plugin in
                            if ShellTheme.isAlternate {
                                // The Library's rounded folder header (UI/LibraryLook.swift).
                                LibraryFolderHeader(title: plugin, icon: "folder", iconTint: Hardware.accent,
                                                    count: presets.filter { $0.pluginName == plugin }.count, height: 42)
                                    .padding(.horizontal, LibraryLook.inset).padding(.top, 12).padding(.bottom, 4)
                            } else {
                                Text(plugin.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                                    .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 6)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            ForEach(presets.filter { $0.pluginName == plugin }) { row($0) }
                        }
                    }
                    .padding(.bottom, 12)
                }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { session.importLibraryFiles(urls) }
        }
        .libraryShareSheet($shareURL)
    }

    private func row(_ p: PluginPreset) -> some View {
        Button { session.libraryLoadPluginPreset(p) } label: {
            HStack(spacing: 10) {
                Image(systemName: "slider.horizontal.3").font(.system(size: 13)).foregroundStyle(Hardware.amberInk).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).font(.system(size: 14)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                    Text("\(p.pluginName) · \(p.kind == .instrument ? "Instrument" : p.kind == .midiEffect ? "MIDI FX" : "Audio FX")")
                        .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if LibraryFavorites.shared.contains(LibraryFavorites.presetID(p)) {
                    Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(Hardware.amberInk)
                }
            }
            .padding(.horizontal, 14).frame(height: 48)
            .background(Hardware.panel)
            .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1).padding(.leading, 46) }
            .contentShape(Rectangle())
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
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        Menu {
            Button { name = ""; naming = true } label: { SwiftUI.Label("Save Preset…", systemImage: "square.and.arrow.down") }
            let presets = session.pluginPresets(for: instanceID)
            if !presets.isEmpty {
                Divider()
                ForEach(presets) { p in
                    Button(p.name) { session.loadPluginPreset(p, instance: instanceID) }
                }
            }
            Divider()
            Button { session.libraryOpenPage("Plug-in Presets") } label: { SwiftUI.Label("Show Plug-in Presets", systemImage: "books.vertical") }
            if let snap = session.pluginSnapshot(instance: instanceID) {
                FavoriteMenuButton(id: LibraryFavorites.pluginID(snap.source, kind: snap.kind))
            }
        } label: {
            label()
        }
        .alert("Save Preset", isPresented: $naming) {
            TextField("Preset name", text: $name)
            Button("Save") { session.savePluginPreset(instance: instanceID, name: name) }
            Button("Cancel", role: .cancel) {}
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
