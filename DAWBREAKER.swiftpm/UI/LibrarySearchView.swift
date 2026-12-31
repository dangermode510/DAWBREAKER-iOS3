// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Library search: the field and the results (Model/LibrarySearch.swift)
//
// One search field sits at the top of the Library in both shell themes, on the list of pages
// and on every page. While something is typed the results take the page's place (the page
// comes back when the field is cleared); the group for the page you searched from is listed
// first. Each result works the way it does on its own page:
//   plug-in        tap = add to the selected track (an instrument makes a new track when no
//                  MIDI track is selected); drag onto a lane, a header, an editor
//   sound          tap = hear it in the preview player under the results; drag to add
//   folder         tap = open it in Sample Folders; drag = every sound in it
//   drum kit       tap = onto the selected sequencer stack, else a new Step Sequencer;
//                  drag = its sounds (a header makes a Sequencer Stack of them)
//   drum pattern   tap = onto the selected sequencer stack, else a new Step Sequencer
//   patch          tap = load (onto the selected tracks / a stack below the selection)
//   preset         tap = onto that plug-in on the selected track (added first if missing)
// The preview player sits under the list in its own box; nothing covers a row.

/// The search field, in the look of the shell theme.
struct LibrarySearchField: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var query: String
    /// The sound filter key at its end (UI/SoundFilterBar.swift); nil = none.
    var filtersOpen: Binding<Bool>? = nil

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundStyle(Hardware.textSecondary)
            TextField("Search the Library", text: $query).font(.system(size: 17)).foregroundStyle(Hardware.textPrimary)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Hardware.textSecondary).frame(width: 30, height: 30).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
            if let filtersOpen { SoundFilterKey(open: filtersOpen) }
        }
        .padding(.horizontal, 14).frame(height: 46)
        .background { field }
    }

    /// Spatial: a glass field (a plate of the panel colour, the frost's light, the glass rim) on the
    /// thin frost, like the rows under it; elsewhere and under Reduce Transparency the recessed well.
    @ViewBuilder private var field: some View {
        let shape = RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous)
        if paletteWatch.spatial && !paletteWatch.solidGlass {
            shape.fill(paletteWatch.panel.opacity(SpatialLook.plateOpacity(paletteWatch)))
                .overlay { shape.strokeBorder(SpatialLook.rim(paletteWatch), lineWidth: 1) }
                .allowsHitTesting(false)
        } else {
            Color.clear.neuInset(paletteWatch.control, corner: AltShell.corner, depth: 2)
        }
    }
}

struct LibrarySearchView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject var index: LibraryIndex = .shared
    /// The group of the page the search was typed on (listed first).
    var firstGroup: LibraryItem.Group? = nil
    /// Library › Favorites: these groups instead of the search results.
    var fixed: [LibraryResultGroup]? = nil
    /// A folder result was tapped: open it in Sample Folders.
    var openImportedFolder: ((URL, ImportedSounds) -> Void)? = nil
    let openFolder: (SampleFolders.Folder) -> Void
    /// Share / Save to Files… for one of your presets.
    @State private var shareURL: URL? = nil
    @ObservedObject private var favorites = LibraryFavorites.shared
    @StateObject private var preview = SamplePreview()
    /// Groups showing every result (the rest show `LibraryIndex.groupPreview`).
    @State private var visibleCounts: [Int: Int] = [:]

    private var shown: [LibraryResultGroup] { fixed ?? index.results }

    private var groups: [LibraryResultGroup] {
        guard let firstGroup, let i = shown.firstIndex(where: { $0.group == firstGroup }) else { return shown }
        var g = shown
        let first = g.remove(at: i)
        return [first] + g
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(targetLine).font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.bottom, 6)
            if shown.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: fixed == nil ? "magnifyingglass" : "star").font(.system(size: 26)).foregroundStyle(Hardware.textSecondary)
                    Text(fixed != nil ? (index.isIndexing ? "Loading favorites…" : "No favorites yet")
                         : index.searchPending || index.isIndexing ? "Searching the Library…"
                         : index.similarTo != nil ? "No sounds like this one yet"
                         : index.query.trimmingCharacters(in: .whitespaces).isEmpty ? "No sounds pass these filters"
                         : "Nothing in the Library matches “\(index.query.trimmingCharacters(in: .whitespaces))”")
                        .font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).multilineTextAlignment(.center)
                    Text(fixed != nil ? "Hold (or right-click) anything in the Library — a plug-in, a sound, a folder, a kit, a patch, a chain, a preset — and pick Add to Favorites."
                         : index.searchPending || index.isIndexing ? "Checking every Library section…"
                         : "Searches all plug-ins, sounds, files, folders, kits, patterns, patches and presets.")
                        .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary).multilineTextAlignment(.center)
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LibrarySectionList {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups) { g in
                            LibraryAccordion(key: LibraryFolderKey.browserSection((fixed == nil ? "Search/" : "Favorites/") + g.group.title),
                                             defaultOpen: true, remember: fixed != nil,
                                             onToggle: { if !$0 && g.group == .midiFiles { LibraryMIDIPreview.shared.stop(session) } }) { open in
                                LibraryFolderLabel(title: g.group.title, count: g.items.count, open: open)
                            } content: {
                                let count = visibleCounts[g.id] ?? LibraryIndex.groupPreview
                                ForEach(Array(g.items.prefix(count))) { item in row(item) }
                                if count < g.items.count {
                                    let next = min(g.items.count, count + 200)
                                    Button { Motion.run(.folder) { visibleCounts[g.id] = next } } label: {
                                        Text(next == g.items.count ? "Show all \(g.items.count) \(g.group.title)"
                                             : "Show more \(g.group.title) (\(count) of \(g.items.count))").font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(Hardware.accent)
                                            .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            // Every fresh query begins open, without touching the accordion's remembered browse state.
                            .id(fixed == nil ? "\(g.id):\(index.query)" : "\(g.id)")
                        }
                        if index.isIndexing && fixed == nil {
                            Text("Still indexing your Library…").font(.system(size: 10)).foregroundStyle(Hardware.textSecondary).padding(12)
                        }
                    }
                    .reportsScrollMotion(.library)
                    .padding(.bottom, 12)
                }
            }
            // The preview player sits under the results in its own box (it never covers a row).
            if preview.fileURL != nil {
                Rectangle().fill(Hardware.hairline).frame(height: 1)
                SamplePreviewPanel(preview: preview)
            }
        }
        .onDisappear { preview.unload(); LibraryMIDIPreview.shared.stop(session) }
        .onChange(of: index.query) { _ in
            visibleCounts = [:]
            preview.unload()
            LibraryMIDIPreview.shared.stop(session)
        }
        .libraryShareSheet($shareURL)
    }

    private var targetLine: String {
        if let id = session.selectedChannelID, let t = session.project.track(id) {
            return "Tap to add or load on \(t.name) · tap a sound to hear it · drag to add"
        }
        return "Select a track to add to · tap a sound to hear it · drag to add"
    }

    private func row(_ item: LibraryItem) -> some View {
        LibraryResultRow(item: item, preview: preview, shareURL: $shareURL,
                         openImportedFolder: openImportedFolder, openFolder: openFolder)
    }
}

/// One Library item as a row that works the way it does on its own page (tap, drag, its menu):
/// the search results, Favorites and the Plug-in Presets folders.
struct LibraryResultRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    let item: LibraryItem
    /// The page's preview player (a sound's tap plays it there).
    @ObservedObject var preview: SamplePreview
    /// Share / Save to Files… for one of your presets.
    @Binding var shareURL: URL?
    var openImportedFolder: ((URL, ImportedSounds) -> Void)? = nil
    let openFolder: (SampleFolders.Folder) -> Void
    /// Steps the row in under its folder (UI/LibraryAccordion.swift).
    var depth: Int = 0
    /// Tags › New Tag… asked for this sound's id.
    @State private var taggingID: String? = nil
    /// Library › MIDI Files › Play: a MIDI file's tap loops it on the selected MIDI track.
    @ObservedObject private var midiPreview = LibraryMIDIPreview.shared

    @ViewBuilder var body: some View {
        let base = Button { use(item) } label: { rowLabel(item) }
            .buttonStyle(.plain)
            .accessibilityHint(hint(item))
            .dawContextMenu { menu(item) }
            .modifier(SoundNewTagAlert(soundID: $taggingID))
        if item.dragPayload != nil {
            base.onDrag { item.dragPayload?.itemProvider ?? NSItemProvider() }
        } else if case .pluginPreset(let p) = item.action, p.source.internalTypeID == PrismEQStock.descriptor.typeID {
            base.onDrag { PrismWorkspacePreset.provider(p.id) }
        } else if case .stockPreset(let p) = item.action, p.typeID == PrismEQStock.descriptor.typeID {
            base.onDrag { PrismWorkspacePreset.provider(p.id) }
        } else {
            base
        }
    }

    private func rowLabel(_ item: LibraryItem) -> some View {
        let playingURL: URL? = { if case .sound(let url, _) = item.action { return url } else { return nil } }()
        let midiURL: URL? = {
            switch item.action {
            case .midiFile(let url), .scopedMIDIFile(let url, _): return url
            default: return nil
            }
        }()
        let midiPlaying = midiURL != nil && midiPreview.playing == midiURL
        let selected = (playingURL != nil && preview.fileURL == playingURL) || midiPlaying
        let icon = midiPlaying ? "stop.fill"
            : (selected ? SamplePreviewPanel.rowIcon(preview.phase, playing: preview.isPlaying) : item.icon)
        return HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 14))
                .foregroundStyle(selected ? Hardware.accent : Hardware.textPrimary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 14, weight: selected ? .semibold : .regular))
                    .foregroundStyle(Hardware.textPrimary).fixedSize(horizontal: false, vertical: true)
                Text(item.subtitle).font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
            if item.group == .folders {
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            }
        }
        .padding(.leading, LibraryIndent.of(depth))
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .frame(minHeight: 44)
        .background(LibraryRowPlate(fill: selected ? Hardware.accent.opacity(0.18) : Color.clear))
        .contentShape(Rectangle())
    }

    private func hint(_ item: LibraryItem) -> String {
        switch item.action {
        case .plugin: return "Tap to add. Drag onto a track or an editor."
        case .sound: return "Tap to preview. Drag onto a track or an editor to add it."
        case .folder, .importedFolder: return "Tap to reveal this folder inline. Drag onto a track or an editor to add every sound in it."
        case .offlineSound: return "This linked sound is offline. Reconnect its drive or Files provider and rescan."
        case .midiFile, .scopedMIDIFile: return "Tap to play it on the selected MIDI track's instrument, again to stop. Drag onto the Tracks area: Import Tempo or Match Project Tempo."
        case .kit: return "Tap to load on the selected sequencer, or a new Step Sequencer. Drag onto a track header for a Sequencer Stack."
        case .pattern: return "Tap to load on the selected sequencer, or a new Step Sequencer."
        case .channelPatch: return "Tap to load onto the selected tracks."
        case .stackPatch: return "Tap to add the stack below the selected track."
        case .chain: return "Tap to load the chain onto the selected track's Efx Rack."
        case .ms26Preset, .redClipPreset, .pluginPreset, .auv3Preset, .stockPreset: return "Tap to load onto the plug-in on the selected track."
        }
    }

    private func use(_ item: LibraryItem) {
        switch item.action {
        case .plugin(let source, let kind): session.libraryAddPlugin(source, kind: kind)
        case .sound(let url, let scope): preview.select(url, scope: scope)
        case .folder(let f): openFolder(f)
        case .importedFolder(let url, let kind): openImportedFolder?(url, kind)
        case .offlineSound: session.flash("SOUND OFFLINE · RECONNECT ITS DRIVE OR FILES PROVIDER")
        case .midiFile(let url): midiPreview.toggle(url, session: session)
        case .scopedMIDIFile(let url, let scope): midiPreview.toggle(url, session: session, scope: scope)
        case .kit(let id): session.libraryLoadKit(id)
        case .pattern(let name): session.libraryLoadPattern(name)
        case .channelPatch(let patch): session.loadPatchOntoSelectedTracks(patch)
        case .stackPatch(let patch): _ = session.loadStackPatch(patch)
        case .chain(let chain): session.libraryRecallChain(chain)
        case .ms26Preset, .redClipPreset: session.libraryLoadPreset(item.action)
        case .pluginPreset(let p): session.libraryLoadPluginPreset(p)
        case .auv3Preset(let ref): session.libraryLoadAUv3Preset(ref)
        case .stockPreset(let p): session.libraryLoadStockFactoryPreset(p)
        }
    }

    @ViewBuilder
    private func menu(_ item: LibraryItem) -> some View {
        switch item.action {
        case .plugin(let source, let kind):
            if kind == .instrument {
                Button("New track with \(source.displayName)") { _ = session.addInstrumentTrack(source); session.flash("\(source.displayName) → NEW TRACK") }
                Button("Load on selected track") { session.flash(session.addToSelectedTrack(source, kind: .instrument)) }
            } else {
                Button("Add to selected track") { session.flash(session.addToSelectedTrack(source, kind: kind)) }
            }
        case .sound(let url, let scope):
            Button("Preview") { preview.select(url, scope: scope) }
            Button { LibraryIndex.shared.findSimilar(item) } label: { Label("Find Similar Sounds", systemImage: "waveform.badge.magnifyingglass") }
            SoundTagMenu(id: item.id) { taggingID = item.id }
        case .folder(let f):
            Button("Open in Sample Folders") { openFolder(f) }
        case .importedFolder(let url, let kind):
            Button("Open in " + kind.rawValue) { openImportedFolder?(url, kind) }
        case .offlineSound(let link, let kind):
            Text(link.path)
            Button("Rescan Library") { LibraryIndex.shared.prepare(session: session, force: true) }
            Button(role: .destructive) { kind.removeLink(link) } label: { Label("Remove Link", systemImage: "xmark") }
        case .scopedMIDIFile:
            Button("Play") { use(item) }
        case .midiFile(let url):
            // Factory patterns ship inside the app: kept files only can be deleted.
            if !MIDIPatternLibrary.isFactory(item.id) && item.id == LibraryFavorites.midiFileID(url) {
                Button(role: .destructive) { MIDIFileLibrary.delete(url) } label: { Label("Delete", systemImage: "trash") }
            }
        case .kit(let id):
            if let main = session.selectedSequencerMainID {
                Button("Load on \(session.project.track(main)?.name ?? "selected sequencer")") { session.libraryLoadKit(id) }
            }
            Button("New Step Sequencer with this kit") { _ = session.createDrumSequencer(kitID: id) }
        case .pattern(let name):
            if let main = session.selectedSequencerMainID {
                Button("Load on \(session.project.track(main)?.name ?? "selected sequencer")") { session.libraryLoadPattern(name) }
            }
            Button("New Step Sequencer with this pattern") {
                if let main = session.createDrumSequencer() {
                    session.loadDrumPattern(mainID: main, name: name)
                }
            }
        case .pluginPreset(let p):
            Button { use(item) } label: { Label("Load", systemImage: "square.and.arrow.down.on.square") }
            Button { shareURL = PluginPresetStore.url(for: p) } label: { Label("Share / Save to Files…", systemImage: "square.and.arrow.up") }
            Button(role: .destructive) { session.deletePluginPreset(p) } label: { Label("Delete Preset", systemImage: "trash") }
        case .auv3Preset(let ref):
            Button { use(item) } label: { Label("Load", systemImage: "square.and.arrow.down.on.square") }
            if ref.kind == .instrument {
                Button { session.libraryNewAUv3Track(with: ref) } label: { Label("New Track with This Preset", systemImage: "plus.rectangle.on.rectangle") }
            }
        case .channelPatch(let patch):
            // The patch menu (it has Favorites in it).
            PatchMenuItems(patch: patch, ref: item.patchRef ?? "", favoriteID: item.id)
        case .ms26Preset(let preset):
            Button { use(item) } label: { Label("Load", systemImage: "square.and.arrow.down.on.square") }
            Button { session.libraryNewMS26Track(with: preset) } label: { Label("New Track with This Preset", systemImage: "plus.rectangle.on.rectangle") }
        case .stackPatch, .chain, .redClipPreset, .stockPreset:
            Button("Load") { use(item) }
        }
        if item.patchRef == nil { FavoriteMenuButton(id: item.id) }
    }
}

/// "Add to Favorites" / "Remove from Favorites" for any Library item's menu.
struct FavoriteMenuButton: View {
    let id: String
    @ObservedObject private var favorites = LibraryFavorites.shared

    var body: some View {
        if favorites.contains(id) {
            Button { favorites.remove(id) } label: { Label("Remove from Favorites", systemImage: "star.slash") }
        } else {
            Button { favorites.add(id) } label: { Label("Add to Favorites", systemImage: "star") }
        }
    }
}
