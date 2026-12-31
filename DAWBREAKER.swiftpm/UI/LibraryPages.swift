// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Library pages: Audio Patches, Loops, Samples, Plug-in Presets, Favorites
//
// There are no factory loops or samples in DAWBREAKER yet, so those pages hold what you bring
// in from Files (IMPORT FROM FILES) and what you save yourself:
//   Audio Patches    your audio patches (saved, or .dbpatch / .dbstack / .dbchain / .dbpreset
//                    files imported from Files), then the factory audio patches by folder
//                    (Vocals, Drums, Bass, Guitar & Keys). Tap: onto the selected tracks; hold:
//                    The patch menu (PatchMenuItems), Set as Default for New › Audio Track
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
        VStack(alignment: .leading, spacing: 6) {
            Text(note).font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: action) {
                HStack(spacing: 4) { Image(systemName: "square.and.arrow.down"); Text("IMPORT FROM FILES") }.font(Hardware.label(9)).kerning(1)
                    .foregroundStyle(Hardware.onAccent).padding(.horizontal, 12).frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.accent))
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
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var picking = false

    var body: some View {
        let patches = session.savedPatches.filter { !$0.isInstrumentPatch }
        VStack(spacing: 0) {
            LibraryImportBar(note: "Your audio patches and the factory ones. Tap to load onto the selected tracks; right-click or two-finger tap for Save as Default and more.") { picking = true }
            PatchTargetLine()
            LibrarySectionList {
                VStack(alignment: .leading, spacing: 0) {
                    LibraryAccordion(key: LibraryFolderKey.browserSection("Audio Patches/Your Audio Patches"), defaultOpen: true) { open in
                        LibraryFolderLabel(title: "Your Audio Patches", icon: "person.crop.square",
                                           count: patches.count, open: open)
                    } content: {
                        SavedPatchRows(instrument: false, snapshot: patches).padding(.leading, LibraryIndent.step)
                    }
                    LibraryAccordion(key: LibraryFolderKey.browserSection("Audio Patches/Factory")) { open in
                        LibraryFolderLabel(title: "Factory", icon: "folder", count: FactoryChains.audioPatchChains.count, open: open)
                    } content: {
                        ForEach(FactoryChains.audioPatchFolders, id: \.self) { folder in
                            let chains = FactoryChains.audioPatchChains.filter { $0.folder == folder }
                            LibraryAccordion(key: LibraryFolderKey.audioPatches(folder)) { open in
                                LibraryFolderLabel(title: folder.capitalized, count: chains.count, open: open, depth: 1)
                            } content: {
                                ForEach(chains) { chain in
                                    PatchRow(patch: chain.audioPatch, ref: PatchDefaults.factory(chain.id),
                                             favoriteID: LibraryFavorites.factoryAudioPatchID(chain.id), subtitle: chain.notes)
                                }
                                .padding(.leading, LibraryIndent.of(2))
                            }
                        }
                    }
                }
                .padding(.bottom, 12)
                .reportsScrollMotion(.library)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { session.importLibraryFiles(urls) }
        }
    }

}

/// "Tap to load onto AUDIO 2" over a patch list.
struct PatchTargetLine: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    var body: some View {
        let targets = session.selectedTrackList.compactMap { session.project.track($0) }
        Text(targets.isEmpty ? "Select a track to load onto"
             : targets.count == 1 ? "Tap to load onto \(targets[0].name)" : "Tap to load onto \(targets.count) selected tracks")
            .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary).padding(12)
    }
}

/// Your saved patches of one kind (instrument or audio), each a PatchRow; Rename asks for a name.
struct SavedPatchRows: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let instrument: Bool
    var snapshot: [ChannelStripSetting]? = nil
    @EnvironmentObject var session: Session
    /// Share / Save to Files… (the patch file).
    @State private var shareURL: URL? = nil
    @State private var renaming: ChannelStripSetting? = nil
    @State private var newName = ""

    var body: some View {
        let patches = snapshot ?? session.savedPatches.filter { $0.isInstrumentPatch == instrument }
        VStack(spacing: 0) {
            if patches.isEmpty {
                LibraryEmptyNote(icon: instrument ? "pianokeys" : "waveform", title: "No saved \(instrument ? "instrument" : "audio") patches yet",
                                 detail: "Two-finger tap a patch › Save Patch for Selected Track…, Track menu › Save Patch, or a mixer strip's menu › Save Patch")
                    .dawContextMenu { saveForSelected }
            }
            ForEach(patches, id: \.name) { patch in
                PatchRow(patch: patch, ref: PatchDefaults.user(patch.name), favoriteID: LibraryFavorites.patchID(patch.name),
                         subtitle: patch.summary,
                         onRename: { newName = patch.name; renaming = patch },
                         onShare: { shareURL = session.store.patchFileURL(patch.name) })
            }
        }
        .libraryShareSheet($shareURL)
        .alert("Rename Patch", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Patch name", text: $newName)
            Button("Rename") { if let p = renaming { session.renameChannelPatch(p, to: newName) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    @ViewBuilder private var saveForSelected: some View {
        Button { session.savePatchTracksRequest = session.selectedTrackList } label: {
            Label("Save Patch for Selected Track…", systemImage: "square.and.arrow.down")
        }
        .disabled(session.selectedTrackList.isEmpty)
    }
}

/// One patch in a Library list: tap loads it onto the selected tracks (Replace Patch); the
/// default for new tracks wears DEFAULT; two-finger tap or right-click for the patch menu.
struct PatchRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let patch: ChannelStripSetting
    /// Its PatchDefaults reference ("factory:<id>" or "user:<name>").
    let ref: String
    let favoriteID: String
    let subtitle: String
    var onRename: (() -> Void)? = nil
    var onShare: (() -> Void)? = nil
    @EnvironmentObject var session: Session

    var body: some View {
        let _ = session.patchListVersion
        let isDefault = session.defaultPatchRef(for: Session.trackKind(for: patch)) == ref
        Button { session.loadPatchOntoSelectedTracks(patch) } label: {
            LibraryItemRow(icon: patch.isInstrumentPatch ? "pianokeys" : "waveform", title: patch.name, subtitle: subtitle) {
                if isDefault {
                    Text("DEFAULT").font(Hardware.label(8)).kerning(1).foregroundStyle(Hardware.onAccent)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.accent))
                }
            }
        }
        .buttonStyle(.plain)
        .dawContextMenu {
            PatchMenuItems(patch: patch, ref: ref, favoriteID: favoriteID, onRename: onRename, onShare: onShare)
        }
        .accessibilityHint(isDefault ? "Default for new tracks. Tap to load onto the selected tracks." : "Tap to load onto the selected tracks.")
    }
}

/// The patch menu (a factory or saved patch, in its page, search or Favorites):
/// New Track with Patch · Replace Patch · Set as Default for New › Audio Track (Software
/// Instrument Track) · Rename · Share · Delete · Favorites · Save Patch for Selected Track…
struct PatchMenuItems: View {
    let patch: ChannelStripSetting
    let ref: String
    let favoriteID: String
    var onRename: (() -> Void)? = nil
    var onShare: (() -> Void)? = nil
    @EnvironmentObject var session: Session

    var body: some View {
        let kind = Session.trackKind(for: patch)
        let isDefault = session.defaultPatchRef(for: kind) == ref
        Button { session.newTrack(with: patch) } label: { Label("New Track with Patch", systemImage: "plus.rectangle.on.rectangle") }
        Button { session.loadPatchOntoSelectedTracks(patch) } label: { Label("Replace Patch", systemImage: "arrow.triangle.2.circlepath") }
        if kind == .audio {
            Button { session.setDefaultPatch(isDefault ? "" : ref, for: .audio) } label: {
                Label(isDefault ? "Clear Default" : "Save as Default", systemImage: isDefault ? "star.slash" : "star.square")
            }
        } else {
            Menu {
                Button { session.setDefaultPatch(isDefault ? "" : ref, for: kind) } label: {
                    if isDefault { Label("Software Instrument Track", systemImage: "checkmark") }
                    else { Text("Software Instrument Track") }
                }
            } label: { Label("Set as Default for New", systemImage: "star.square") }
        }
        if let onRename { Button { onRename() } label: { Label("Rename", systemImage: "pencil") } }
        if let onShare { Button { onShare() } label: { Label("Share / Save to Files…", systemImage: "square.and.arrow.up") } }
        if PatchDefaults.userName(ref) != nil {
            Button(role: .destructive) { session.deleteChannelPatch(patch) } label: { Label("Delete", systemImage: "trash") }
        }
        FavoriteMenuButton(id: favoriteID)
        Button { session.savePatchTracksRequest = session.selectedTrackList } label: {
            Label("Save Patch for Selected Track…", systemImage: "square.and.arrow.down")
        }
        .disabled(session.selectedTrackList.isEmpty)
    }
}

// MARK: Loops and Samples

struct ImportedSoundsPage: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    let kind: ImportedSounds
    @StateObject private var preview = SamplePreview()
    @State private var picking = false
    @State private var importing = false
    @State private var version = 0
    /// Folders open in place (and remembered; UI/LibraryAccordion.swift).
    @State private var opened = LibraryOpenFolders()
    /// Each folder's list, read once while the page is up.
    @State private var listings = LibraryListingCache<(folders: [URL], files: [URL])>()

    /// A row of the open tree: a folder, a sound, or the note under an open empty folder.
    enum Node: Hashable {
        case folder(URL), file(URL), empty(URL)
    }

    /// The folder's remembered key: its path under the page's own folder.
    private func key(_ url: URL) -> String {
        let base = kind.folder.standardizedFileURL.path, path = url.standardizedFileURL.path
        return LibraryFolderKey.imported(kind.rawValue, relativePath: path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : path)
    }

    private func listing(_ url: URL) -> (folders: [URL], files: [URL]) {
        listings.value(url.standardizedFileURL.path) { ImportedSounds.contents(of: url) }
    }

    /// What shows inside a folder: its folders, then its sounds (a note when it holds neither).
    private func nodes(in url: URL) -> [Node] {
        let l = listing(url)
        let inside = l.folders.map(Node.folder) + l.files.map(Node.file)
        return inside.isEmpty ? [.empty(url)] : inside
    }
    /// Settings › General › Sample Files › Reference in Place: imports link instead of copying.
    private var linking: Bool { AppSettings.shared.sampleImportMode == .referenceInPlace }

    static func linkedMessage(linked: Int, folders: Int, skipped: Int, kind: ImportedSounds) -> String {
        var parts: [String] = []
        if linked > 0 { parts.append("LINKED \(linked) \(kind == .loops ? "LOOP" : "SAMPLE")\(linked == 1 ? "" : "S")") }
        if folders > 0 { parts.append("\(folders) FOLDER\(folders == 1 ? "" : "S") ADDED TO SAMPLE FOLDERS") }
        if skipped > 0 { parts.append("\(skipped) SKIPPED") }
        return parts.isEmpty ? "NOTHING NEW TO LINK" : parts.joined(separator: " · ")
    }

    var body: some View {
        let _ = listings.sync(version)
        let top = listing(kind.folder)
        let links = kind.links
        // The open tree as one lazy list: each folder's contents follow it while it is open.
        let rows = LibraryFolderTree.rows(top.folders.map(Node.folder) + top.files.map(Node.file),
                                          id: { (n: Node) -> String in if case .folder(let u) = n { return key(u) } else { return "" } },
                                          isOpen: { (k: String) -> Bool in !k.isEmpty && opened.isOpen(k) },
                                          children: { (n: Node) -> [Node]? in if case .folder(let u) = n { return nodes(in: u) } else { return nil } })
        VStack(spacing: 0) {
            LibraryImportBar(note: kind == .loops
                             ? "No factory loops yet. Import audio loops (or whole folders) from Files; each one's tempo, key and scale are found by themselves and show here."
                             : "No factory samples yet. Import sounds (or whole folders) from Files. Your own folders on a drive stay in Sample Folders.") { picking = true }
            LibrarySectionList {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if importing {
                        Text(linking ? "Linking from Files…" : "Copying from Files…").font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).padding(14)
                    }
                    // Sounds linked where they live (Model/LibraryLinks.swift), at the top.
                    ForEach(links) { linkRow($0) }
                    ForEach(rows, id: \.node) { r in
                        treeRow(r.node, depth: r.depth)
                            .transition(.folderDrop)
                            .zIndex(isFolder(r.node) ? 1 : 0)
                    }
                    if rows.isEmpty && links.isEmpty && !importing {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No \(kind.rawValue.lowercased()) yet.")
                                .font(.system(size: 13)).foregroundStyle(Hardware.textPrimary)
                            Text(linking
                                 ? "IMPORT FROM FILES links sounds where they are (nothing is copied; folders go to Sample Folders). Tap a sound to hear it; drag it onto a track, an editor or a track header to add it."
                                 : "IMPORT FROM FILES copies audio files or folders in. Tap a sound to hear it; drag it onto a track, an editor or a track header to add it.")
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
            // Reference in Place: linked where they are, nothing copied (Model/LibraryLinks.swift).
            if linking {
                kind.linkFiles(urls) { linked, folders, skipped in
                    importing = false
                    version += 1
                    session.flash(Self.linkedMessage(linked: linked, folders: folders, skipped: skipped, kind: kind))
                }
                return
            }
            kind.importFiles(urls) { count, skipped in
                importing = false
                version += 1
                session.flash("IMPORTED \(count) \(kind == .loops ? "LOOP" : "SAMPLE")\(count == 1 ? "" : "S")" + (skipped > 0 ? " · \(skipped) SKIPPED" : ""))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ImportedSounds.changed)) { _ in version += 1 }
        .onDisappear { preview.unload() }
    }

    private func isFolder(_ n: Node) -> Bool { if case .folder = n { return true } else { return false } }

    @ViewBuilder private func treeRow(_ node: Node, depth: Int) -> some View {
        switch node {
        case .folder(let url): folderRow(url, depth: depth)
        case .file(let url): fileRow(url, depth: depth)
        case .empty: LibraryEmptyFolderRow(depth: depth)
        }
    }

    /// A folder: a tap opens it in place under its header, another closes it.
    private func folderRow(_ url: URL, depth: Int) -> some View {
        let k = key(url)
        let open = opened.isOpen(k)
        return Button { Motion.run(.folder) { opened.toggle(k) } } label: {
            LibraryFolderLabel(title: url.lastPathComponent, open: open, depth: depth)
                .padding(.horizontal, LibraryLook.inset).padding(.top, 8)
        }
        .buttonStyle(.plain)
        .dawContextMenu {
            Button(role: .destructive) {
                if let playing = preview.fileURL, playing.path.hasPrefix(url.path + "/") { preview.unload() }
                opened.forget(k)
                ImportedSounds.delete(url)
            } label: { Label("Delete Folder", systemImage: "trash") }
        }
        .onDrag { DragPayload(kind: .folder, fileURL: url).itemProvider }
        .id(k)
        .accessibilityHint(open ? "Tap to close. Drag onto a track or an editor to add every sound in it."
                                : "Tap to open in place. Drag onto a track or an editor to add every sound in it.")
    }

    /// A sound linked where it lives: previewed and dragged with its bookmark; OFFLINE when its
    /// drive isn't there.
    @ViewBuilder private func linkRow(_ link: LibraryLink) -> some View {
        if let url = LibraryLinks.open(link) {
            let selected = preview.fileURL == url
            Button { preview.select(url, scope: link.bookmark) } label: {
                HStack(spacing: 10) {
                    Image(systemName: SamplePreviewPanel.rowIcon(selected ? preview.phase : .idle, playing: selected && preview.isPlaying))
                        .foregroundStyle(selected ? Hardware.accent : Hardware.capBlue).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(url.lastPathComponent).font(.system(size: 13, weight: selected ? .semibold : .regular))
                            .foregroundStyle(Hardware.textPrimary).fixedSize(horizontal: false, vertical: true)
                        LibraryAnalysisReadout(url: url, nameTempo: kind == .loops ? ImportedSounds.tempo(inName: link.name) : nil)
                    }.frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
                    Image(systemName: "link").font(.system(size: 10, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                }
                .libraryRow(minHeight: 40, vertical: 5, fill: selected ? Hardware.accent.opacity(0.18) : Hardware.listRow)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Linked where it lives. Tap to preview. Drag onto a track or an editor to add it.")
            .dawContextMenu { linkMenu(link, url: url) }
            .onDrag { DragPayload(kind: .sample, fileURL: url, scopeBookmark: link.bookmark).itemProvider }
        } else {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Hardware.ledRed).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(link.name).font(.system(size: 13)).foregroundStyle(Hardware.textSecondary).fixedSize(horizontal: false, vertical: true)
                    Text(SampleReferenceRules.offlineLabel(volume: link.volume)).font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Hardware.ledRed).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .libraryRow(minHeight: 40, vertical: 5, fill: Hardware.listRow)
            .dawContextMenu { linkMenu(link, url: nil) }
        }
    }

    @ViewBuilder private func linkMenu(_ link: LibraryLink, url: URL?) -> some View {
        Text(link.path)
        if let url {
            Button { preview.select(url, scope: link.bookmark) } label: { Label("Preview", systemImage: "play") }
            FavoriteMenuButton(id: LibraryFavorites.importedSoundID(url))
        }
        Button(role: .destructive) {
            if let url, preview.fileURL == url { preview.unload() }
            kind.removeLink(link)
        } label: { Label("Remove Link", systemImage: "xmark") }
    }

    private func fileRow(_ url: URL, depth: Int) -> some View {
        let selected = preview.fileURL == url
        let name = url.deletingPathExtension().lastPathComponent
        let bpm = kind == .loops ? ImportedSounds.tempo(inName: name) : nil
        return Button { preview.select(url, scope: nil) } label: {
            HStack(spacing: 10) {
                Image(systemName: SamplePreviewPanel.rowIcon(selected ? preview.phase : .idle, playing: selected && preview.isPlaying))
                    .foregroundStyle(selected ? Hardware.accent : Hardware.capBlue).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(url.lastPathComponent).font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(Hardware.textPrimary).fixedSize(horizontal: false, vertical: true)
                    // Tempo, key and scale found by automatic analysis (UI/AutoAnalysisViews.swift).
                    LibraryAnalysisReadout(url: url, nameTempo: bpm)
                }.frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
            }
            .padding(.leading, LibraryIndent.of(depth))
            .libraryRow(minHeight: 40, vertical: 5, fill: selected ? Hardware.accent.opacity(0.18) : Hardware.listRow)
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
/// its window, read by Engine/AUv3PresetCatalog.swift) and yours. A folder opens in place under
/// its header (several at once, each remembered; UI/LibraryAccordion.swift); tap a preset to
/// load it onto that plug-in on the selected track.
struct PluginPresetsPage: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var index = LibraryIndex.shared
    @ObservedObject private var catalog = AUv3PresetCatalog.shared
    @State private var picking = false
    @State private var shareURL: URL? = nil
    /// Folders open on this page (and remembered).
    @State private var opened = LibraryOpenFolders()
    /// The rows' preview player (presets never play one; the rows share the search's row).
    @StateObject private var preview = SamplePreview()

    static let yours = "yours"

    var body: some View {
        let folders = index.presetFolders
        let presets = session.savedPluginPresets
        VStack(spacing: 0) {
            LibraryImportBar(note: "Presets from every plug-in: the built-in ones, every AUv3's own presets, and yours (PRESET › Save Preset…).") { picking = true }
            scanLine
            LibrarySectionList {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !presets.isEmpty {
                        let key = LibraryFolderKey.presetFolder(PluginPresetsPage.yours)
                        folderRow(key: key, title: "Your Presets", subtitle: "Saved from any plug-in · \(count(presets.count))", icon: "person.crop.square", count: presets.count)
                        if opened.isOpen(key) { yoursRows(presets) }
                    }
                    let builtIn = folders.filter { !$0.isAUv3 }
                    if !builtIn.isEmpty {
                        LibraryAccordion(key: LibraryFolderKey.presetFolder("group/builtin")) { open in
                            LibraryFolderLabel(title: "Built-in Plug-ins", count: builtIn.count, open: open)
                        } content: {
                            ForEach(builtIn) { f in presetFolder(f, appIcon: nil) }
                                .padding(.leading, LibraryIndent.step)
                        }
                    }
                    let au = folders.filter(\.isAUv3)
                    let companies = au.reduce(into: [String]()) { if !$0.contains($1.company) { $0.append($1.company) } }
                    ForEach(companies, id: \.self) { company in
                        let companyPresets = au.filter { $0.company == company }
                        LibraryAccordion(key: LibraryFolderKey.presetFolder("group/auv3/" + company)) { open in
                            LibraryFolderLabel(title: company + " · AUv3", count: companyPresets.count, open: open)
                        } content: {
                            ForEach(companyPresets) { f in
                                presetFolder(f, appIcon: f.source.auv3Component.flatMap { session.plugins.icons[$0.fourCharCodes] })
                            }
                            .padding(.leading, LibraryIndent.step)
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
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { session.importLibraryFiles(urls) }
        }
        .libraryShareSheet($shareURL)
        .onAppear { catalog.prepare(session: session) }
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
                    .neuKey(on: false, fill: Hardware.control, onFill: Hardware.accent, corner: 6, depth: 2)
                    .contentShape(Rectangle())
            }
            .shellKeyPress()
            .disabled(catalog.reading != nil)
            .accessibilityLabel("Read every AUv3's presets again")
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }


    /// One plug-in's folder: its header, and its presets under it while open.
    @ViewBuilder
    private func presetFolder(_ f: PresetFolder, appIcon: UIImage?) -> some View {
        let key = LibraryFolderKey.presetFolder(f.id)
        folderRow(key: key, title: f.title, subtitle: "\(kindName(f.kind)) · \(count(f.items.count))", icon: icon(f.kind),
                  count: f.items.count, appIcon: appIcon)
        if opened.isOpen(key) {
            if let banks = ms26Banks(f) {
                // MS26: a folder per bank (factory banks in MS26's own order, then USER and
                // imported banks), each opening in place.
                ForEach(banks, id: \.name) { bank in
                    let bankKey = LibraryFolderKey.presetFolder(f.id + "/" + bank.name)
                    folderRow(key: bankKey, title: bank.name, subtitle: "MS26 bank · \(count(bank.items.count))", icon: "folder",
                              count: bank.items.count, depth: 1)
                        .transition(.folderDrop)
                    if opened.isOpen(bankKey) {
                        ForEach(bank.items) { item in
                            LibraryResultRow(item: item, preview: preview, shareURL: $shareURL, openFolder: { _ in }, depth: 2)
                                .transition(.folderDrop)
                        }
                    }
                }
            } else {
                ForEach(f.items) { item in
                    LibraryResultRow(item: item, preview: preview, shareURL: $shareURL, openFolder: { _ in }, depth: 1)
                        .transition(.folderDrop)
                }
            }
        }
    }

    /// MS26's presets by bank (nil for any other plug-in's folder).
    private func ms26Banks(_ f: PresetFolder) -> [MS26PatchList.Bank<LibraryItem>]? {
        let presets = f.items.compactMap { item -> (MS26Preset, LibraryItem)? in
            if case .ms26Preset(let p) = item.action { return (p, item) } else { return nil }
        }
        guard !presets.isEmpty, presets.count == f.items.count else { return nil }
        return MS26PatchList.byBank(presets) { $0.0 }.map { MS26PatchList.Bank(name: $0.name, items: $0.items.map { $0.1 }) }
    }

    /// A folder header: a tap opens it in place, another closes it (the chevron turns).
    private func folderRow(key: String, title: String, subtitle: String, icon: String, count: Int? = nil, appIcon: UIImage? = nil, depth: Int = 0) -> some View {
        let open = opened.isOpen(key)
        return Button { Motion.run(.folder) { opened.toggle(key) } } label: {
            LibraryFolderLabel(title: title, icon: icon, appIcon: appIcon, count: count, open: open, depth: depth)
                .padding(.horizontal, LibraryLook.inset).padding(.top, 8)
        }
        .buttonStyle(.plain)
        .zIndex(1)
        .accessibilityLabel("\(title), \(subtitle)")
        .accessibilityValue(open ? "Expanded" : "Collapsed")
        .accessibilityHint(open ? "Tap to close this folder." : "Tap to open this plug-in's presets in place.")
    }

    /// Your .dbpreset files, a folder per plug-in inside Your Presets.
    @ViewBuilder
    private func yoursRows(_ presets: [PluginPreset]) -> some View {
        let plugins = Array(Set(presets.map(\.pluginName))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        Text(session.selectedChannelID.flatMap { session.project.track($0) }.map { "Tap to load onto that plug-in on \($0.name) (added if it isn't there)" } ?? "Select a track to load onto")
            .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12 + LibraryIndent.step).padding(.trailing, 12).padding(.vertical, 6)
            .transition(.folderDrop)
        ForEach(plugins, id: \.self) { plugin in
            let mine = presets.filter { $0.pluginName == plugin }
            let key = LibraryFolderKey.yourPresets(plugin)
            folderRow(key: key, title: plugin, subtitle: count(mine.count), icon: "folder", count: mine.count, depth: 1)
                .transition(.folderDrop)
            if opened.isOpen(key) {
                ForEach(mine) { row($0).transition(.folderDrop) }
            }
        }
    }

    private func row(_ p: PluginPreset) -> some View {
        Button { session.libraryLoadPluginPreset(p) } label: {
            LibraryItemRow(icon: "slider.horizontal.3", title: p.name, subtitle: "\(p.pluginName) · \(kindName(p.kind))", depth: 2) {
                if LibraryFavorites.shared.contains(LibraryFavorites.presetID(p)) {
                    Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(Hardware.amberInk)
                }
            }
        }
        .buttonStyle(.plain)
        .modifier(PrismPresetDragModifier(id: p.source.internalTypeID == PrismEQStock.descriptor.typeID ? p.id : nil))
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
    var openImportedFolder: ((URL, ImportedSounds) -> Void)? = nil
    let openFolder: (SampleFolders.Folder) -> Void

    var body: some View {
        // Re-read when the index changes (a list it holds finished loading).
        let _ = index.indexVersion
        LibrarySearchView(fixed: index.favoriteGroups(favorites.ids), openImportedFolder: openImportedFolder, openFolder: openFolder)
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

// MARK: MIDI Files

/// Library › MIDI Files: the factory patterns (UI/MIDIPatternFolders.swift) over the MIDI files
/// kept for later (dropped on the Library from outside the app, or picked with IMPORT FROM FILES),
/// in Documents/MIDI Files. Drag one onto the Tracks area: Import Tempo / Match Project Tempo
/// (Model/Session+MIDIFileDrop.swift). Each row's Play key loops the file on the selected MIDI
/// track's instrument (Model/LibraryMIDIPreview.swift).
struct MIDIFilesPage: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var picking = false
    /// File → "F MIN · 128 BPM · 4/4 · 3 tracks", read in the background.
    @State private var details: [URL: String] = [:]
    @State private var files: [URL] = []

    var body: some View {
        VStack(spacing: 0) {
            LibraryImportBar(note: "Play hears one on the selected MIDI track. Drag one onto the tracks; drop .mid files here to keep them.") { picking = true }
            LibrarySectionList {
                LazyVStack(alignment: .leading, spacing: 0) {
                    // The factory chord loops in genre folders (UI/MIDIPatternFolders.swift).
                    LibraryAccordion(key: LibraryFolderKey.browserSection("MIDI Files/Factory Patterns"),
                                     onToggle: { if !$0 { LibraryMIDIPreview.shared.stop(session) } }) { open in
                        LibraryFolderLabel(title: "Factory Patterns", count: MIDIPatternLibrary.all.count, open: open)
                    } content: {
                        MIDIPatternFolders().padding(.leading, LibraryIndent.step)
                    }
                    LibraryAccordion(key: LibraryFolderKey.browserSection("MIDI Files/Your MIDI Files"),
                                     onToggle: { if !$0 { LibraryMIDIPreview.shared.stop(session) } }) { open in
                        LibraryFolderLabel(title: "Your MIDI Files", count: files.count, open: open)
                    } content: {
                        ForEach(files, id: \.self) { row($0) }
                        if files.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("No MIDI files of your own yet.").font(.system(size: 13)).foregroundStyle(Hardware.textPrimary)
                                Text("Drop a .mid file on the Library to keep it here. Drag it onto a track or the empty space below the tracks: Import Tempo or Match Project Tempo.")
                                    .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                            }.padding(14)
                        }
                    }
                }
                .reportsScrollMotion(.library)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.midi, .dawMIDI2Clip], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            MIDIFileLibrary.keep(urls) { kept, skipped in
                session.flash("IMPORTED \(kept) MIDI FILE\(kept == 1 ? "" : "S")" + (skipped > 0 ? " · \(skipped) SKIPPED" : ""))
            }
        }
        .onAppear(perform: reload)
        .onDisappear { LibraryMIDIPreview.shared.stop(session) }
        .onReceive(NotificationCenter.default.publisher(for: MIDIFileLibrary.changed)) { _ in reload() }
    }

    private func reload() {
        let list = MIDIFileLibrary.files()
        files = list
        FileLoading.queue.async {
            var found: [URL: String] = [:]
            for url in list {
                guard let data = try? Data(contentsOf: url), let f = try? MIDIFile.parse(data) else { continue }
                var parts: [String] = []
                // Key and scale of its melodic parts (Model/MidiKeyDetect.swift), as on its clips.
                if let k = MidiKeyDetect.key(parts: f.parts.map { (channel: $0.channel, notes: $0.notes) }) { parts.append(k.label) }
                if let t = f.openingTempo { parts.append("\(MIDIFileImport.bpmText((t * 10).rounded() / 10)) BPM") }
                if let m = f.openingMeter { parts.append("\(m.numerator)/\(m.denominator)") }
                parts.append(f.parts.count == 1 ? "1 track" : "\(f.parts.count) tracks")
                found[url] = parts.joined(separator: " · ")
            }
            DispatchQueue.main.async { details = found }
        }
    }


    private func row(_ url: URL) -> some View {
        // Name over its details (key · tempo · meter · tracks) and the Play key: the details no
        // longer share the name's line, so neither is cut at the row's edge.
        MIDIFileRowLayout(icon: "music.note.list", title: url.deletingPathExtension().lastPathComponent,
                          details: details[url] ?? "", url: url)
        .accessibilityElement(children: .contain)
        .accessibilityHint("Drag onto the Tracks area to add it: Import Tempo or Match Project Tempo.")
        .dawContextMenu {
            FavoriteMenuButton(id: LibraryFavorites.midiFileID(url))
            Button(role: .destructive) { MIDIFileLibrary.delete(url) } label: { Label("Delete", systemImage: "trash") }
        }
        .onDrag { DragPayload(kind: .midiFile, fileURL: url).itemProvider }
    }
}
