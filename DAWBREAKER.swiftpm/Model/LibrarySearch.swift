// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import Combine

// MARK: - Library search: everything the Library holds, in one list
//
// The search field at the top of the Library (both shell themes, every page) looks through:
//   Instruments / Audio FX / MIDI FX   stock plug-ins, Danger Audio modules, AUv3s on this iPad
//   Drum Kits, Drum Patterns           the step sequencer's kits and patterns
//   Sounds                             every sound in the Sample Folders (all their subfolders)
//                                      and every kit sound that ships with the app
//   Folders                            every Sample Folder and subfolder
//   Patches                            saved instrument / audio patches and track stack patches
//   Presets                            MS26 and Red Clip presets (factory + saved),
//                                      Efx Rack chains (factory + saved)
//   MIDI Files                         the MIDI files kept in Library › MIDI Files
//
// What each kind does when it is used from the results (UI/LibrarySearchView.swift) is the
// same as on its own page: plug-ins tap to add / drag onto a track, sounds tap to preview /
// drag onto a track or an editor, folders open in Sample Folders / drag in whole, patches and
// presets tap to load onto the selected track.
//
// Sample Folders are walked once in the background (never on the main thread: a cloud folder
// can wait on its provider) and again when a folder is added or removed or the Library opens.
// Nothing reads a sound's bytes here: only names.

struct LibraryItem: Identifiable {
    enum Group: Int, CaseIterable, Identifiable {
        case instruments, audioEffects, midiEffects, kits, patterns, sounds, folders, patches, presets, midiFiles
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .instruments: return "Instruments"
            case .audioEffects: return "Audio FX"
            case .midiEffects: return "MIDI FX"
            case .kits: return "Drum Kits"
            case .patterns: return "Drum Patterns"
            case .sounds: return "Sounds"
            case .folders: return "Folders"
            case .patches: return "Patches"
            case .presets: return "Presets"
            case .midiFiles: return "MIDI Files"
            }
        }
    }

    enum Action {
        case plugin(PluginSource, PluginKind)
        /// A sound file; `scope` is its Sample Folder's bookmark (nil for the app's own kit sounds).
        case sound(URL, scope: Data?)
        case folder(SampleFolders.Folder)
        /// A copied folder under Library › Samples or Loops.
        case importedFolder(URL, ImportedSounds)
        /// A linked sound remains searchable when its provider is unavailable.
        case offlineSound(LibraryLink, ImportedSounds)
        case kit(String)
        case pattern(String)
        case channelPatch(ChannelStripSetting)
        case stackPatch(TrackStackPatch)
        case chain(ChainPreset)
        case ms26Preset(MS26Preset)
        case redClipPreset(Int)
        /// One of your plug-in presets (Library › Plug-in Presets).
        case pluginPreset(PluginPreset)
        /// A preset inside an AUv3 (its factory presets, or ones saved in its own window).
        case auv3Preset(AUv3PresetRef)
        /// A factory preset of a stock plug-in (PRISM EQ, DOWNSHIFT, Q-Sampler, the kit plug-ins).
        case stockPreset(StockFactoryPreset)
        /// A MIDI file kept in Library › MIDI Files (drags onto the Tracks area).
        case midiFile(URL)
        case scopedMIDIFile(URL, Data)
    }

    /// A patch (a factory audio patch or one you saved): its Set as Default for New reference
    /// (Model/AudioTrackInput.swift › PatchDefaults); nil for every other item.
    var patchRef: String? {
        guard case .channelPatch(let patch) = action else { return nil }
        let factory = LibraryFavorites.factoryAudioPatchID("")
        return id.hasPrefix(factory) ? PatchDefaults.factory(String(id.dropFirst(factory.count))) : PatchDefaults.user(patch.name)
    }

    let id: String
    let group: Group
    let title: String
    let subtitle: String
    let icon: String
    let action: Action
    /// Folded (LibrarySearchRank.fold) for matching.
    let foldedTitle: String
    let foldedKeywords: String

    init(id: String, group: Group, title: String, subtitle: String, icon: String, keywords: [String] = [], action: Action) {
        self.id = id
        self.group = group
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.action = action
        foldedTitle = LibrarySearchRank.fold(title)
        var words = [subtitle, group.title] + keywords
        switch action {
        case .sound(let url, _):
            // Full names, abbreviated drum types, tags and genre names work alike.
            let nameWords = SoundFacts.words(url.deletingPathExtension().lastPathComponent)
            let parents = url.deletingLastPathComponent().pathComponents.suffix(3)
            let folderWords = parents.flatMap(SoundFacts.words)
            words += ["audio file sound sample", url.lastPathComponent] + nameWords + folderWords
            if let type = SampleType.classify(nameWords) ?? parents.reversed().lazy.compactMap({ SampleType.classify(SoundFacts.words($0)) }).first {
                words.append(type.rawValue)
                words += SampleType.words.first { $0.0 == type }?.1 ?? []
            }
        case .midiFile(let url), .scopedMIDIFile(let url, _):
            words += ["midi file", url.lastPathComponent]
        case .offlineSound(let link, _):
            words += ["audio file sound sample offline", link.path]
        default: break
        }
        foldedKeywords = LibrarySearchRank.fold(words.joined(separator: " "))
    }

    /// What a drag of this item carries (nil = it doesn't drag: patterns, patches, presets).
    var dragPayload: DragPayload? {
        switch action {
        case .plugin(let source, let kind):
            return DragPayload(kind: .plugin, source: source, pluginKind: kind)
        case .sound(let url, let scope):
            return DragPayload(kind: .sample, fileURL: url, scopeBookmark: scope)
        case .folder(let f):
            return DragPayload(kind: .folder, fileURL: f.url, scopeBookmark: f.scope)
        case .importedFolder(let url, _):
            return DragPayload(kind: .folder, fileURL: url)
        case .midiFile(let url):
            return DragPayload(kind: .midiFile, fileURL: url)
        case .scopedMIDIFile(let url, let scope):
            return DragPayload(kind: .midiFile, fileURL: url, scopeBookmark: scope)
        case .kit(let id):
            // The kit's sounds, in pad order: on a header they make a Sequencer Stack (or join
            // SEQ n); on the tracks they load as audio end to end.
            guard let kit = DrumKitLibrary.kit(id) else { return nil }
            let urls = kit.sounds.sorted { $0.pad < $1.pad }.compactMap { DrumKitLibrary.sampleURL($0.file) }
            guard let first = urls.first else { return nil }
            return DragPayload(kind: .sample, fileURL: first, fileURLs: urls.count > 1 ? urls : nil)
        default:
            return nil
        }
    }
}

/// What filtering and Find Similar read, taken on the main thread for one search.
struct SoundContext {
    let analysis: [String: FileAnalysis]
    let tags: [String: SoundUserTags]
    let songTempo: Double
    let songKey: (root: Int, minor: Bool)
}

/// One group of results, best first.
struct LibraryResultGroup: Identifiable {
    let group: LibraryItem.Group
    let items: [LibraryItem]
    var id: Int { group.rawValue }
}

final class LibraryIndex: ObservableObject {
    static let shared = LibraryIndex()

    /// The newest results (main thread), for `query`.
    @Published private(set) var results: [LibraryResultGroup] = []
    @Published private(set) var query = ""
    /// Sample Folders are being walked.
    @Published private(set) var scanningFolders = false
    /// Sounds found in the Sample Folders (for the "N sounds" line).
    @Published private(set) var folderSoundCount = 0
    /// Never present a stale result or a false "nothing found" while work is still outstanding.
    @Published private(set) var searchPending = false
    @Published private(set) var scanningImports = false
    @Published private(set) var refreshingSaved = false
    @Published private(set) var indexVersion = 0
    var isIndexing: Bool { scanningFolders || scanningImports || refreshingSaved || buildingBuiltIn }

    /// Kits, patterns, kit sounds, factory presets and chains: built once.
    private var builtIn: [LibraryItem] = []
    private var builtInReady = false
    @Published private var buildingBuiltIn = false
    /// Saved patches, saved presets and chains (refreshed when the Library opens / saves).
    private var saved: [LibraryItem] = []
    /// Plug-ins (refreshed when the plug-in list changes).
    private var plugins: [LibraryItem] = []
    /// Every sound and folder in the Sample Folders.
    private var folderItems: [LibraryItem] = []
    /// The loops and samples imported from Files.
    private var importedItems: [LibraryItem] = []
    /// The presets inside AUv3 plug-ins (Engine/AUv3PresetCatalog.swift).
    private var auv3PresetItems: [LibraryItem] = []
    /// What the Plug-in Presets page lists, one folder per plug-in (rebuilt with the lists).
    @Published private(set) var presetFolders: [PresetFolder] = []

    private let work = DispatchQueue(label: "DAWBREAKER.LibrarySearch", qos: .userInitiated)
    private var generation = 0
    private var auv3Generation = 0
    private var folderGeneration = 0
    private var scanTicket: LoadTicket?
    private var importedTicket: LoadTicket?
    private var lastImportedScan: TimeInterval?
    private var lastFolderScan: TimeInterval?
    private static let openScanInterval: TimeInterval = 30
    private var searchTicket: LoadTicket?
    private var savedGeneration = 0
    private var analysisVersion = -1
    private var analysisSnapshot: [String: FileAnalysis] = [:]
    private var analysisWatch: AnyCancellable?

    /// Scans and matching are cancellable and never block the realtime audio thread.
    private let scans = DispatchQueue(label: "DAWBREAKER.LibrarySearch.Files", qos: .utility, attributes: .concurrent)

    /// Results shown per group before "Show all".
    static let groupPreview = 40

    private init() {
        NotificationCenter.default.addObserver(forName: SampleFolders.changed, object: nil, queue: .main) { [weak self] _ in
            self?.scanFolders()
        }
        for name in [ImportedSounds.changed, MIDIFileLibrary.changed] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.scanImported()
            }
        }
    }

    // MARK: Keeping the index up to date (main thread)

    /// The Library opened (or a page changed): bring every part of the index up to date.
    func prepare(session: Session, force: Bool = false) {
        if analysisWatch == nil {
            analysisWatch = AudioAnalysisCenter.shared.$resultsVersion.dropFirst()
                .debounce(for: .milliseconds(400), scheduler: DispatchQueue.main)
                .sink { [weak self] _ in
                    guard let self, !LibrarySearchRank.terms(self.query).isEmpty || self.showsSounds else { return }
                    self.rerun()
                }
        }
        AUv3PresetCatalog.shared.prepare(session: session)
        refreshPlugins(session.plugins)
        refreshSaved(session: session)
        buildBuiltInIfNeeded()
        scanFolders(force: force)
        scanImported(force: force)
    }

    /// The imported loops and samples (background).
    func scanImported(force: Bool = true) {
        // Merely moving between library pages must not restart a full scan. Imports,
        // filesystem notifications and explicit Rescan still invalidate immediately.
        if !force {
            if importedTicket != nil { return }
            if let lastImportedScan, ProcessInfo.processInfo.systemUptime - lastImportedScan < Self.openScanInterval { return }
        }
        importedTicket?.cancel()
        let ticket = LoadTicket()
        importedTicket = ticket
        scanningImports = true
        scans.async { [weak self] in
            let items = LibraryIndex.importedItems(ticket: ticket)
            DispatchQueue.main.async {
                guard let self, self.importedTicket === ticket, !ticket.isCancelled else { return }
                self.importedItems = items
                self.scanningImports = false
                self.importedTicket = nil
                self.lastImportedScan = ProcessInfo.processInfo.systemUptime
                self.sourcesChanged()
            }
        }
    }

    /// Favorites must refresh even when the text query is empty.
    private func sourcesChanged() {
        indexVersion &+= 1
        rerun()
    }

    // MARK: Favorites

    /// Every item the Library knows about now, by id.
    func item(withID id: String) -> LibraryItem? {
        for list in [plugins, saved, builtIn, auv3PresetItems, importedItems, folderItems] {
            if let found = list.first(where: { $0.id == id }) { return found }
        }
        return nil
    }

    /// The favorites the Library can find, grouped like search results, newest first in each group.
    func favoriteGroups(_ ids: [String]) -> [LibraryResultGroup] {
        guard !ids.isEmpty else { return [] }
        let wanted = Set(ids)
        var lookup: [String: LibraryItem] = [:]
        for list in [plugins, saved, builtIn, auv3PresetItems, importedItems, folderItems] {
            for item in list where wanted.contains(item.id) && lookup[item.id] == nil { lookup[item.id] = item }
        }
        let items = ids.compactMap { lookup[$0] }
        return LibraryItem.Group.allCases.compactMap { g in
            let hits = items.filter { $0.group == g }
            return hits.isEmpty ? nil : LibraryResultGroup(group: g, items: hits)
        }
    }

    /// The loops and samples imported from Files, the factory MIDI patterns and the kept MIDI
    /// files (any thread).
    static func importedItems(ticket: LoadTicket = LoadTicket()) -> [LibraryItem] {
        var items: [LibraryItem] = []
        for kind in ImportedSounds.allCases {
            guard !ticket.isCancelled else { return [] }
            let root = kind.folder
            LibrarySearchFiles.walk(root, cancelled: { ticket.isCancelled }) { url, isFolder in
                let relative = LibrarySearchFiles.relative(url, to: root)
                let inside = (relative as NSString).deletingLastPathComponent
                if isFolder {
                    items.append(LibraryItem(id: LibraryFavorites.importedFolderID(url), group: .folders,
                                             title: url.lastPathComponent, subtitle: kind.rawValue + (inside.isEmpty ? "" : " · " + inside),
                                             icon: "folder", keywords: ["imported folder", relative],
                                             action: .importedFolder(url, kind)))
                } else if SampleFolders.audioExtensions.contains(url.pathExtension.lowercased()) {
                    let name = url.deletingPathExtension().lastPathComponent
                    var parts = [kind == .loops ? "Loop" : "Sample", url.pathExtension.uppercased()]
                    if kind == .loops, let bpm = ImportedSounds.tempo(inName: name) { parts.append("\(bpm) BPM") }
                    else if SoundNameTags.readsName(url) {
                        let tag = SoundNameTags.info(name: url.lastPathComponent).tag
                        if !tag.isEmpty { parts.append(tag) }
                    }
                    if !inside.isEmpty { parts.append(inside.replacingOccurrences(of: "/", with: " / ")) }
                    items.append(LibraryItem(id: LibraryFavorites.importedSoundID(url), group: .sounds, title: name,
                                             subtitle: parts.joined(separator: " · "), icon: kind == .loops ? "repeat" : "waveform",
                                             keywords: [kind.rawValue.lowercased(), "imported", relative, url.lastPathComponent],
                                             action: .sound(url, scope: nil)))
                } else if MIDIFileLibrary.isMIDI(url) {
                    items.append(midiItem(url, subtitle: "MIDI File · " + kind.rawValue + " · " + inside, keywords: [relative], scope: nil, kept: false))
                }
            }
            // Links stay searchable by their stored name even if their drive is offline.
            for link in kind.links {
                guard !ticket.isCancelled else { return [] }
                let online = LibraryLinks.open(link)
                let url = online ?? URL(fileURLWithPath: link.path)
                items.append(LibraryItem(id: LibraryFavorites.importedSoundID(url), group: .sounds, title: link.name,
                                         subtitle: [kind == .loops ? "Loop" : "Sample", url.pathExtension.uppercased(), online == nil ? "Offline" : "Linked"].joined(separator: " · "),
                                         icon: online == nil ? "exclamationmark.triangle" : "link",
                                         keywords: [kind.rawValue.lowercased(), "linked", link.path, url.lastPathComponent],
                                         action: online.map { .sound($0, scope: link.bookmark) } ?? .offlineSound(link, kind)))
            }
        }
        // Factory MIDI patterns: genre, part, key, tempo and chords. File names work too.
        for p in MIDIPatternLibrary.all {
            guard !ticket.isCancelled else { return [] }
            guard let url = MIDIPatternLibrary.url(p) else { continue }
            items.append(LibraryItem(id: p.favoriteID, group: .midiFiles, title: p.title,
                                     subtitle: p.browserMetadata, icon: p.icon,
                                     keywords: MIDIPatternLibrary.keywords(p), action: .midiFile(url)))
        }
        let midiRoot = MIDIFileLibrary.folder
        LibrarySearchFiles.walk(midiRoot, cancelled: { ticket.isCancelled }) { url, isFolder in
            guard !isFolder, MIDIFileLibrary.isMIDI(url) else { return }
            items.append(midiItem(url, subtitle: "MIDI File · " + url.pathExtension.uppercased(),
                                  keywords: [LibrarySearchFiles.relative(url, to: midiRoot)], scope: nil, kept: true))
        }
        return items
    }

    /// A MIDI file outside the MIDI Files store uses a distinct ID; only kept files can be
    /// deleted from the search result. A security-scoped file carries its original bookmark.
    static func midiItem(_ url: URL, subtitle: String, keywords: [String], scope: Data?, kept: Bool) -> LibraryItem {
        let action: LibraryItem.Action = scope.map { .scopedMIDIFile(url, $0) } ?? .midiFile(url)
        let id = (kept ? "" : "linked.") + LibraryFavorites.midiFileID(url)
        return LibraryItem(id: id, group: .midiFiles, title: url.deletingPathExtension().lastPathComponent,
                           subtitle: subtitle, icon: "music.note.list", keywords: ["midi", "imported", url.lastPathComponent] + keywords, action: action)
    }

    func refreshPlugins(_ registry: PluginRegistry) {
        plugins = LibraryIndex.pluginItems(registry)
        sourcesChanged()
    }

    func refreshSaved(session: Session) {
        savedGeneration += 1
        let mine = savedGeneration
        refreshingSaved = true
        let patches = session.savedPatches
        let stacks = session.savedStackPatches
        let store = session.store
        // Saved chains (one file each) and MS26 presets live on disk: read off main, so opening
        // the Library never waits on a folder listing.
        work.async { [weak self] in
            let items = LibraryIndex.savedItems(patches: patches, stacks: stacks, chains: store.listChains())
            DispatchQueue.main.async {
                guard let self, self.savedGeneration == mine else { return }
                self.saved = items
                self.refreshingSaved = false
                self.rebuildPresetFolders()
                self.sourcesChanged()
            }
        }
    }

    /// The AUv3 preset lists changed (read from a plug-in, or the cache loaded).
    /// Built off the main thread (a big collection holds tens of thousands of presets); the
    /// newest list wins.
    func refreshAUv3Presets(_ sheets: [AUv3PresetSheet]) {
        auv3Generation += 1
        let mine = auv3Generation
        work.async { [weak self] in
            let items = LibraryIndex.auv3PresetItems(sheets)
            DispatchQueue.main.async {
                guard let self, self.auv3Generation == mine else { return }
                self.auv3PresetItems = items
                self.rebuildPresetFolders()
                self.sourcesChanged()
            }
        }
    }

    private func rebuildPresetFolders() {
        folderGeneration += 1
        let mine = folderGeneration
        let all = builtIn + saved + auv3PresetItems
        work.async { [weak self] in
            let folders = LibraryIndex.presetFolders(all)
            let signature = LibraryIndex.signature(folders)
            DispatchQueue.main.async {
                guard let self, self.folderGeneration == mine else { return }
                // Re-opening the Library re-reads the same lists: only a real change redraws.
                guard signature != self.presetSignature else { return }
                self.presetSignature = signature
                self.presetFolders = folders
            }
        }
    }

    /// What the Plug-in Presets page shows, hashed off the main thread (a big collection holds
    /// tens of thousands of presets): equal signatures draw the same page, so only one compare of
    /// two numbers happens on the main thread.
    private var presetSignature: Int?
    static func signature(_ folders: [PresetFolder]) -> Int {
        var h = Hasher()
        h.combine(folders.count)
        for f in folders {
            h.combine(f.id); h.combine(f.title); h.combine(f.company); h.combine(f.items.count)
            for item in f.items { h.combine(item.id); h.combine(item.title) }
        }
        return h.finalize()
    }

    private func buildBuiltInIfNeeded() {
        guard !builtInReady, !buildingBuiltIn else { return }
        buildingBuiltIn = true
        work.async { [weak self] in
            let items = LibraryIndex.builtInItems()
            DispatchQueue.main.async {
                self?.builtIn = items
                self?.builtInReady = true
                self?.buildingBuiltIn = false
                self?.rebuildPresetFolders()
                self?.sourcesChanged()
            }
        }
    }

    /// Walks every Sample Folder in the background (a newer walk cancels an older one).
    func scanFolders(force: Bool = true) {
        if !force {
            if scanTicket != nil { return }
            if let lastFolderScan, ProcessInfo.processInfo.systemUptime - lastFolderScan < Self.openScanInterval { return }
        }
        scanTicket?.cancel()
        let ticket = LoadTicket()
        scanTicket = ticket
        scanningFolders = true
        scans.async { [weak self] in
            let tops = SampleFolders.bookmarkedFolders()
            let items = LibraryIndex.folderItems(tops, ticket: ticket)
            DispatchQueue.main.async {
                guard let self, self.scanTicket === ticket, !ticket.isCancelled else { return }
                self.folderItems = items
                let sounds = items.filter { if case .sound = $0.action { return true } else { return false } }.count
                if self.folderSoundCount != sounds { self.folderSoundCount = sounds }
                if self.scanningFolders { self.scanningFolders = false }
                self.scanTicket = nil
                self.lastFolderScan = ProcessInfo.processInfo.systemUptime
                self.sourcesChanged()
            }
        }
    }

    // MARK: Searching

    func search(_ text: String) {
        guard text != query else { return }
        query = text
        // A new typed search is a new task, not a continuation of Find Similar.
        if !LibrarySearchRank.terms(text).isEmpty { similarTo = nil }
        results = []
        rerun()
    }

    /// Matches every item against `query` off the main thread; the newest search wins. A sound
    /// filter narrows the results to the sounds it passes (typed text or not); Find Similar
    /// lists the sounds most like the one picked instead.
    private func rerun() {
        generation += 1
        let mine = generation
        searchTicket?.cancel()
        let ticket = LoadTicket()
        searchTicket = ticket
        let terms = LibrarySearchRank.terms(query)
        let filter = soundFilter, similar = similarTo
        // No search typed and no filter (every plain Library open): nothing to match, nothing to redraw.
        guard !terms.isEmpty || filter.isActive || similar != nil else {
            searchPending = false
            if !results.isEmpty { results = [] }
            return
        }
        searchPending = true
        let all = [plugins, saved, builtIn, auv3PresetItems, importedItems, folderItems]
        let center = AudioAnalysisCenter.shared
        if analysisVersion != center.resultsVersion {
            analysisVersion = center.resultsVersion
            analysisSnapshot = center.knownResults()
        }
        let context = SoundContext(analysis: analysisSnapshot, tags: SoundTagStore.shared.tags,
                                   songTempo: songTempo, songKey: songKey)
        let favorites = Set(LibraryFavorites.shared.ids)
        work.async { [weak self] in
            guard !ticket.isCancelled else { return }
            var groups: [LibraryResultGroup]
            // Sounds worth measuring in the background: for Find Similar the picked one and the
            // closest (their timbre); for a tempo or key filter the sounds not analysed yet.
            var toMeasure: [LibraryItem] = []
            if let similar {
                groups = LibraryIndex.similar(to: similar, in: all, context)
                toMeasure = [similar] + (groups.first?.items ?? [])
            } else {
                groups = terms.isEmpty ? LibraryIndex.allSounds(all) : LibraryIndex.match(all, terms: terms, context: context, favorites: favorites, ticket: ticket)
                if filter.isActive {
                    if filter.tempo != nil || filter.key != nil {
                        toMeasure = (groups.first { $0.group == .sounds }?.items ?? []).filter { item in
                            guard case .sound(let url, _) = item.action else { return false }
                            return context.analysis[url.standardizedFileURL.path] == nil
                        }
                    }
                    groups = LibraryIndex.filtered(groups, filter, context)
                }
            }
            DispatchQueue.main.async {
                guard let self, self.generation == mine, !ticket.isCancelled else { return }
                self.results = groups
                self.searchPending = false
                if !toMeasure.isEmpty { self.measure(toMeasure, context) }
            }
        }
    }

    // MARK: Sound filters and Find Similar (Model/SoundFilters.swift)

    /// The filter bar's choices (main thread): any choice lists the sounds that pass, typed text or not.
    @Published var soundFilter = SoundFilter() { didSet { if soundFilter != oldValue { rerun() } } }
    /// Find Similar: the sound the list is ranked against (nil = off).
    @Published private(set) var similarTo: LibraryItem? = nil
    /// The song's tempo and key (Song Tempo / Song Key), set by the Library as it shows.
    var songTempo = 120.0
    var songKey: (root: Int, minor: Bool) = (0, false)
    /// The results are sounds filtered or ranked (shown with nothing typed).
    var showsSounds: Bool { soundFilter.isActive || similarTo != nil }
    /// Sounds already sent to be measured, so a re-rank never asks twice.
    private var measureAsked: Set<String> = []
    private var measureRerunArmed = false
    /// The most sounds measured per filter or Find Similar.
    static let measureLimit = 60

    func findSimilar(_ item: LibraryItem) {
        guard case .sound = item.action else { return }
        similarTo = item
        rerun()
    }

    func endSimilar() {
        guard similarTo != nil else { return }
        similarTo = nil
        rerun()
    }

    func setSong(tempo: Double, key: MusicalKey) {
        let changed = tempo != songTempo || key.root != songKey.root || key.minor != songKey.minor
        songTempo = tempo
        songKey = (key.root, key.minor)
        if changed, soundFilter.tempo == .nearSong || soundFilter.key == .fitsSong { rerun() }
    }

    /// Your tags changed (Model/SoundTagStore.swift).
    func soundTagsChanged() { if showsSounds || !LibrarySearchRank.terms(query).isEmpty { rerun() } }
    func favoritesChanged() { if !LibrarySearchRank.terms(query).isEmpty { rerun() } }

    /// Sounds a tempo / key filter or Find Similar needs measured (not analysed yet, or without
    /// timbre), in order, at most `measureLimit` per search, in the background. The list
    /// re-filters or re-ranks as results land.
    private func measure(_ sounds: [LibraryItem], _ context: SoundContext) {
        var asked = 0
        for item in sounds {
            guard asked < LibraryIndex.measureLimit, case .sound(let url, let scope) = item.action else { continue }
            let path = url.standardizedFileURL.path
            if let a = context.analysis[path], a.timbre != nil { continue }
            guard !measureAsked.contains(path) else { continue }
            measureAsked.insert(path)
            asked += 1
            AudioAnalysisCenter.shared.analyseTimbre(url, scope: scope) { [weak self] _ in self?.measured() }
        }
    }

    /// One measurement landed: re-rank once for a burst of them.
    private func measured() {
        guard !measureRerunArmed else { return }
        measureRerunArmed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.measureRerunArmed = false
            if self.showsSounds { self.rerun() }
        }
    }

    /// Every sound the Library lists (no text typed), A to Z.
    static func allSounds(_ lists: [[LibraryItem]]) -> [LibraryResultGroup] {
        let sounds = lists.joined().filter { $0.group == .sounds }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        return sounds.isEmpty ? [] : [LibraryResultGroup(group: .sounds, items: sounds)]
    }

    /// The sounds of `groups` that pass `filter` (every other group drops out).
    static func filtered(_ groups: [LibraryResultGroup], _ filter: SoundFilter, _ c: SoundContext) -> [LibraryResultGroup] {
        guard let sounds = groups.first(where: { $0.group == .sounds }) else { return [] }
        let kept = sounds.items.filter { item in
            facts(item, c).map { filter.matches($0, songTempo: c.songTempo, songKey: c.songKey) } ?? false
        }
        return kept.isEmpty ? [] : [LibraryResultGroup(group: .sounds, items: kept)]
    }

    /// The sounds most like `target`, best first (at most 100; itself left out).
    static func similar(to target: LibraryItem, in lists: [[LibraryItem]], _ c: SoundContext) -> [LibraryResultGroup] {
        guard let mine = facts(target, c) else { return [] }
        var seen = Set<String>()
        let pool = lists.joined().filter { item in
            guard item.group == .sounds, item.id != target.id, case .sound(let url, _) = item.action else { return false }
            return seen.insert(url.standardizedFileURL.path).inserted
        }
        let ranked = SoundSimilarity.rank(mine, pool.map { facts($0, c) ?? SoundFacts() })
        let items = ranked.prefix(100).map { pool[$0] }
        return items.isEmpty ? [] : [LibraryResultGroup(group: .sounds, items: Array(items))]
    }

    /// What the Library knows about one sound item (nil for anything else).
    static func facts(_ item: LibraryItem, _ c: SoundContext) -> SoundFacts? {
        guard case .sound(let url, _) = item.action else { return nil }
        let a = c.analysis[url.standardizedFileURL.path]
        let folders = Array(url.deletingLastPathComponent().pathComponents.suffix(3))
        return SoundFacts.of(name: url.lastPathComponent, folders: folders, tempo: a?.tempo, keyRoot: a?.keyRoot, minor: a?.minor ?? false,
                             analysed: a != nil, timbre: a?.timbre, seconds: a?.seconds, user: c.tags[item.id])
    }

    /// Every item that matches, grouped, best first in each group.
    static func match(_ lists: [[LibraryItem]], terms: [String], context: SoundContext? = nil,
                      favorites: Set<String> = [], ticket: LoadTicket = LoadTicket()) -> [LibraryResultGroup] {
        guard !terms.isEmpty else { return [] }
        var found: [LibraryItem.Group: [(score: Int, item: LibraryItem)]] = [:]
        var seen = Set<String>()
        for list in lists {
            for item in list {
                if ticket.isCancelled { return [] }
                var extra: [String] = []
                if favorites.contains(item.id) { extra.append("favorite favorites starred") }
                if let tags = context?.tags[item.id] {
                    extra += Array(tags.tags) + Array(tags.genres)
                    if let type = tags.type { extra.append(type.rawValue) }
                }
                if case .sound(let url, _) = item.action, let analysis = context?.analysis[url.standardizedFileURL.path] {
                    extra.append(analysis.label)
                    if let root = analysis.keyRoot, SoundNameTags.noteNames.indices.contains(root) {
                        let note = SoundNameTags.noteNames[root]
                        extra += [note + (analysis.minor ? "m" : " major"), note + (analysis.minor ? " minor" : " major")]
                    }
                }
                let keywords = extra.isEmpty ? item.foldedKeywords : item.foldedKeywords + " " + LibrarySearchRank.fold(extra.joined(separator: " "))
                guard let s = LibrarySearchRank.score(title: item.foldedTitle, keywords: keywords, terms: terms),
                      seen.insert(item.id).inserted else { continue }
                found[item.group, default: []].append((s, item))
            }
        }
        return LibraryItem.Group.allCases.compactMap { (g: LibraryItem.Group) -> LibraryResultGroup? in
            guard !ticket.isCancelled, let hits = found[g], !hits.isEmpty else { return nil }
            var sorted = hits.sorted { LibrarySearchRank.better(($0.score, $0.item.title), than: ($1.score, $1.item.title)) }
            // Plug-ins: Danger Audio's own before the AUv3s, best first in each.
            if g == .instruments || g == .audioEffects || g == .midiEffects {
                sorted = sorted.filter { PluginFolders.isDangerAudioItemID($0.item.id) } + sorted.filter { !PluginFolders.isDangerAudioItemID($0.item.id) }
            }
            return LibraryResultGroup(group: g, items: sorted.map { $0.item })
        }
    }

    // MARK: Building the lists

    static func pluginItems(_ registry: PluginRegistry) -> [LibraryItem] {
        var items: [LibraryItem] = []
        var stockNames = Set<String>()
        for d in StockCatalog.all {
            stockNames.insert(d.displayName.lowercased())
            let g = LibraryIndex.group(for: d.kind)
            let series500 = d.kind == .audioEffect && Rack.isSeries500(.internalModule(typeID: d.typeID))
            items.append(LibraryItem(id: "stock." + d.typeID, group: g, title: d.displayName,
                                     subtitle: (series500 ? "500 Series · " : "Stock · ") + d.folderTitle + " · " + d.subtitle,
                                     icon: icon(for: d.kind), keywords: d.searchTags + [d.folderKey, "danger audio", "stock"],
                                     action: .plugin(.internalModule(typeID: d.typeID), d.kind)))
        }
        for d in EffectCatalog.all {
            items.append(LibraryItem(id: "module." + d.typeID, group: .audioEffects, title: d.displayName,
                                     subtitle: "500 Series · " + PluginFolders.title(d.category.rawValue) + " · " + d.subtitle, icon: icon(for: .audioEffect),
                                     keywords: d.searchTags + [d.category.rawValue, "danger audio", "500 series", "efx rack"],
                                     action: .plugin(.internalModule(typeID: d.typeID), .audioEffect)))
        }
        for d in MidiEffectCatalog.all {
            items.append(LibraryItem(id: "midi." + d.typeID, group: .midiEffects, title: d.displayName,
                                     subtitle: "Stock · " + d.subtitle, icon: icon(for: .midiEffect),
                                     keywords: d.searchTags + [d.category.rawValue, "danger audio", "midi fx", "stock"],
                                     action: .plugin(.internalModule(typeID: d.typeID), .midiEffect)))
        }
        for kind in PluginKind.allCases {
            for company in registry.companies(for: kind) {
                for plugin in company.plugins {
                    let danger = PluginRegistry.isDangerAudio(plugin.component)
                    if danger && stockNames.contains(plugin.component.name.lowercased()) { continue }   // built in already
                    var keywords = [company.name, plugin.component.manufacturerName, "auv3", "audio unit", kind.rawValue]
                    var subtitle = "AUv3 · " + company.name
                    // A Danger Audio app with a category (DangerAudioApp) reads like the stock plug-ins: its folder.
                    if let app = DangerAudioApp.of(fourCharCodes: plugin.id) {
                        let entry = StockEntry.app(plugin.component, app)
                        subtitle = "Stock · " + entry.folderTitle + " · " + entry.subtitle
                        keywords += entry.searchTags + [entry.folderKey, "danger audio", "stock"]
                    }
                    items.append(LibraryItem(id: "au.\(kind.rawValue).\(plugin.id)", group: LibraryIndex.group(for: kind), title: plugin.component.name,
                                             subtitle: subtitle, icon: icon(for: kind), keywords: keywords,
                                             action: .plugin(.auv3(plugin.component), kind)))
                }
            }
        }
        return items
    }

    /// Kits, patterns, the kits' sounds and one-shots, factory presets and chains (any thread).
    static func builtInItems() -> [LibraryItem] {
        var items: [LibraryItem] = []
        var seenSounds = Set<String>()
        for kit in DrumKitLibrary.kits {
            let names = kit.sounds.map(\.name)
            items.append(LibraryItem(id: "kit." + kit.id, group: .kits, title: kit.name,
                                     subtitle: (kit.bank == DrumKitLibrary.Bank.machineEra.rawValue ? "Vintage · Drum Machine Era" : kit.bank.capitalized) + " · \(kit.tab.capitalized) · \(kit.genre) · \(kit.sounds.count) sounds",
                                     icon: "square.grid.3x3.fill", keywords: [kit.bank, kit.tab, kit.genre, "drum kit", "kit"] + names,
                                     action: .kit(kit.id)))
            for sound in kit.sounds where seenSounds.insert(sound.file).inserted {
                guard let url = DrumKitLibrary.sampleURL(sound.file) else { continue }
                let pad = DrumPad(rawValue: sound.pad)?.title ?? ""
                items.append(LibraryItem(id: "kitsound." + sound.file, group: .sounds, title: sound.name,
                                         subtitle: "Kit sound · \(kit.name)" + (pad.isEmpty ? "" : " · \(pad)"),
                                         icon: "waveform", keywords: [pad, kit.genre, kit.tab, sound.file, "drum", "one shot"],
                                         action: .sound(url, scope: nil)))
            }
        }
        // The one-shots no kit plays (the packs' other sounds), same as a kit sound.
        for shot in DrumKitLibrary.oneShots where seenSounds.insert(shot.file).inserted {
            guard let url = DrumKitLibrary.sampleURL(shot.file) else { continue }
            let kind = shot.name.split(separator: " ").drop { $0 == "NO" || Int($0) != nil }.joined(separator: " ")
            items.append(LibraryItem(id: "kitsound." + shot.file, group: .sounds, title: shot.name,
                                     subtitle: "One-shot" + (kind.isEmpty ? "" : " · \(kind)"),
                                     icon: "waveform", keywords: [kind, shot.file, "drum", "one shot"],
                                     action: .sound(url, scope: nil)))
        }
        for (i, p) in DrumKitLibrary.patterns.enumerated() {
            items.append(LibraryItem(id: "pattern.\(i)." + p.name, group: .patterns, title: p.name,
                                     subtitle: (DrumKitLibrary.isVintage(style: p.style) ? "Vintage · " : "") + "\(p.style) · \(Int(p.bpm.rounded())) BPM",
                                     icon: "square.grid.4x3.fill",
                                     keywords: [p.style, "drum pattern", "beat", "groove"] + (DrumKitLibrary.isVintage(style: p.style) ? ["vintage", "live drummer"] : []),
                                     action: .pattern(p.name)))
        }
        // Library › Audio Patches › Factory: the track chains as audio patches.
        for chain in FactoryChains.audioPatchChains {
            items.append(LibraryItem(id: LibraryFavorites.factoryAudioPatchID(chain.id), group: .patches, title: chain.name,
                                     subtitle: "Audio patch · factory · \(chain.folder.capitalized)", icon: "waveform",
                                     keywords: [chain.folder, chain.notes, "audio patch", "patch", "factory"], action: .channelPatch(chain.audioPatch)))
        }
        for chain in FactoryChains.all where chain.folder != "VOCALS" && chain.id != "voice.over" {
            items.append(LibraryItem(id: "chain.factory." + chain.id, group: .presets, title: chain.name,
                                     subtitle: "Efx Rack chain · \(chain.folder.capitalized)", icon: "rectangle.stack",
                                     keywords: [chain.folder, chain.notes, "chain", "efx rack", "factory"], action: .chain(chain.preset)))
        }
        for (i, preset) in MS26FactoryBank.makeAll().enumerated() {
            items.append(ms26Item(preset, id: "ms26.f\(i)"))
        }
        for (i, preset) in Preset.factory.enumerated() {
            items.append(LibraryItem(id: "redclip.\(preset.id)", group: .presets, title: preset.name,
                                     subtitle: "Red Clip preset · \(preset.bank.capitalized)", icon: "slider.horizontal.3",
                                     keywords: [preset.bank, "red clip", "clipper", "preset", "factory"], action: .redClipPreset(i)))
        }
        for preset in Session.builtInFactoryPresets {
            let plugin = Session.factoryPresetPluginName(preset)
            items.append(LibraryItem(id: preset.id, group: .presets, title: preset.name,
                                     subtitle: "\(plugin) preset · \(preset.folder) · factory", icon: "slider.horizontal.3",
                                     keywords: [plugin, preset.folder, "preset", "factory"], action: .stockPreset(preset)))
        }
        return items
    }

    /// Saved patches, chains and the MS26 presets you saved (any thread).
    static func savedItems(patches: [ChannelStripSetting], stacks: [TrackStackPatch], chains: [ChainPreset]) -> [LibraryItem] {
        var items: [LibraryItem] = []
        for patch in patches {
            let instrument = patch.isInstrumentPatch
            items.append(LibraryItem(id: LibraryFavorites.patchID(patch.name), group: .patches, title: patch.name,
                                     subtitle: (instrument ? "Instrument patch · " : "Audio patch · ") + patch.summary, icon: instrument ? "pianokeys" : "waveform",
                                     keywords: ["patch", "your patches", "channel strip"], action: .channelPatch(patch)))
        }
        for patch in stacks {
            items.append(LibraryItem(id: LibraryFavorites.stackPatchID(patch.name), group: .patches, title: patch.name,
                                     subtitle: "Track stack patch · " + patch.summary, icon: patch.kind == .folder ? "folder" : "sum",
                                     keywords: ["patch", "track stack", "stack"], action: .stackPatch(patch)))
        }
        for chain in chains {
            items.append(LibraryItem(id: LibraryFavorites.chainID(chain.name), group: .presets, title: chain.name,
                                     subtitle: "Efx Rack chain · yours", icon: "rectangle.stack",
                                     keywords: ["chain", "efx rack", "your chains"], action: .chain(chain)))
        }
        for preset in savedMS26Presets() { items.append(ms26Item(preset, id: "ms26.u." + preset.name)) }
        for preset in PluginPresetStore.list() {
            items.append(LibraryItem(id: LibraryFavorites.presetID(preset), group: .presets, title: preset.name,
                                     subtitle: "\(preset.pluginName) preset · yours", icon: "slider.horizontal.3",
                                     keywords: [preset.pluginName, "preset", "plug-in preset", "yours"], action: .pluginPreset(preset)))
        }
        return items
    }

    private static func ms26Item(_ p: MS26Preset, id: String) -> LibraryItem {
        LibraryItem(id: id, group: .presets, title: p.name,
                    subtitle: "MS26 preset · \(p.bankName.capitalized) · \(p.category.capitalized)", icon: "pianokeys",
                    keywords: [p.bankName, p.category, "ms26", "synth", "preset", p.isFactory ? "factory" : "yours", p.author ?? ""],
                    action: .ms26Preset(p))
    }

    /// The MS26 presets you saved: where MS26 keeps them (its archive, then the older
    /// settings key). Read only; MS26's own store stays in charge of them.
    static func savedMS26Presets() -> [MS26Preset] {
        var data: Data?
        if let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            for folder in ["MS26", "MS20K"] where data == nil {
                data = try? Data(contentsOf: base.appendingPathComponent(folder, isDirectory: true).appendingPathComponent("UserPresets.json"))
            }
        }
        for key in ["MS26.UserPresets.v1", "MS20K.UserPresets.v2", "MS20EmulationPRO.UserPresets.v1"] where data == nil {
            data = UserDefaults.standard.data(forKey: key)
        }
        guard let data, let list = try? JSONDecoder().decode([MS26Preset].self, from: data) else { return [] }
        return list.filter { PresetStore.acceptedValueCounts.contains($0.values.count) }
    }

    /// Every folder and sound under the Sample Folders (background; opens each top folder).
    static func folderItems(_ tops: [SampleFolders.Folder], ticket: LoadTicket) -> [LibraryItem] {
        var items: [LibraryItem] = []
        for top in tops {
            if ticket.isCancelled { break }
            SampleFolders.withAccess(bookmark: top.scope) { () -> Void in
                items.append(LibraryItem(id: "folder." + top.id, group: .folders, title: top.name, subtitle: "Sample Folder",
                                         icon: "folder", keywords: ["sample folder"], action: .folder(top)))
                LibrarySearchFiles.walk(top.url, cancelled: { ticket.isCancelled }) { url, isFolder in
                    let relative = LibrarySearchFiles.relative(url, to: top.url)
                    let parentRelative = (relative as NSString).deletingLastPathComponent
                    let where_ = parentRelative.isEmpty ? top.name : top.name + " / " + parentRelative.replacingOccurrences(of: "/", with: " / ")
                    if isFolder {
                        let folder = SampleFolders.Folder(id: top.id + "/" + relative, name: url.lastPathComponent, url: url, scope: top.scope)
                        items.append(LibraryItem(id: "folder." + folder.id, group: .folders, title: folder.name, subtitle: "In " + where_,
                                                 icon: "folder", keywords: [where_, "folder"], action: .folder(folder)))
                    } else if SampleFolders.audioExtensions.contains(url.pathExtension.lowercased()) {
                        let tag = SoundNameTags.readsName(url) ? SoundNameTags.info(name: url.lastPathComponent).tag : ""
                        items.append(LibraryItem(id: "sound." + top.id + "/" + relative, group: .sounds, title: url.deletingPathExtension().lastPathComponent,
                                                 subtitle: "\(url.pathExtension.uppercased()) · " + (tag.isEmpty ? "" : tag + " · ") + where_, icon: "waveform",
                                                 keywords: [where_, url.lastPathComponent, tag], action: .sound(url, scope: top.scope)))
                    } else if MIDIFileLibrary.isMIDI(url) {
                        items.append(midiItem(url, subtitle: "MIDI File · " + where_, keywords: [where_, relative], scope: top.scope, kept: false))
                    }
                }
            }
        }
        return items
    }

    static func group(for kind: PluginKind) -> LibraryItem.Group {
        switch kind {
        case .instrument: return .instruments
        case .audioEffect: return .audioEffects
        case .midiEffect: return .midiEffects
        }
    }

    static func icon(for kind: PluginKind) -> String {
        switch kind {
        case .instrument: return "pianokeys"
        case .audioEffect: return "dial.medium"
        case .midiEffect: return "arrow.triangle.branch"
        }
    }
}

// MARK: - Using a result (the same as on the item's own page)

extension Session {
    /// The sequencer stack the selected track belongs to (its main, or one of its lanes).
    var selectedSequencerMainID: UUID? {
        guard let id = selectedChannelID, let t = project.track(id) else { return nil }
        if t.sequencer != nil { return t.id }
        if let p = t.stackParentID, project.track(p)?.sequencer != nil { return p }
        return nil
    }

    /// An instrument: onto the selected MIDI track, else a new track with it (like the AUv3
    /// pages). Effects: into the selected track's next free slot.
    func libraryAddPlugin(_ source: PluginSource, kind: PluginKind) {
        if kind == .instrument {
            if let id = selectedChannelID, project.track(id)?.kind == .midi, project.track(id)?.sequencer == nil {
                flash(addToSelectedTrack(source, kind: .instrument))
            } else {
                addInstrumentTrack(source)
                flash("\(source.displayName) → NEW TRACK")
            }
        } else {
            flash(addToSelectedTrack(source, kind: kind))
        }
    }

    /// A kit: onto the selected sequencer stack, else a new Step Sequencer with it.
    func libraryLoadKit(_ kitID: String) {
        if let main = selectedSequencerMainID {
            loadDrumKit(mainID: main, kitID: kitID)
            openSequencerWindow(main)
        } else {
            createDrumSequencer(kitID: kitID)
        }
    }

    /// A pattern: onto the selected sequencer stack, else a new Step Sequencer playing it.
    /// The 13 live-drummer styles play only on Vintage kits and the other styles never on one, so a
    /// pattern the stack's kit doesn't list brings the first kit that lists it.
    func libraryLoadPattern(_ name: String) {
        let fitting = DrumKitLibrary.pattern(named: name).flatMap { DrumKitLibrary.firstKit(listing: $0.style) }
        guard let main = selectedSequencerMainID ?? createDrumSequencer(kitID: fitting?.id) else { return }
        if let style = DrumKitLibrary.pattern(named: name)?.style, let fitting,
           !DrumKitLibrary.styles(for: DrumKitLibrary.mode(forKit: project.track(main)?.sequencer?.kitID)).contains(style) {
            loadDrumKit(mainID: main, kitID: fitting.id)
        }
        loadDrumPattern(mainID: main, name: name)
        openSequencerWindow(main)
    }

    /// An Efx Rack chain onto the selected track.
    func libraryRecallChain(_ chain: ChainPreset) {
        guard let id = selectedChannelID, let t = project.track(id) else { flash("SELECT A TRACK FOR THE CHAIN"); return }
        guard t.canHostPlugins else { flash("SELECT A TRACK WHICH CAN HOST PLUG-INS"); return }
        recallChain(chain, channelID: id)
        flash("\(chain.name) → \(t.name)")
    }

    /// A plug-in preset: onto that plug-in on the selected track; when the track has none, the
    /// plug-in is added first (an instrument on a new track if the selected one can't hold it).
    func libraryLoadPreset(_ action: LibraryItem.Action) {
        switch action {
        case .ms26Preset(let preset):
            withStockInstance(typeID: MS26Stock.descriptor.typeID, kind: .instrument) { (inst: MS26Instance, track: String) in
                inst.presets.load(preset)
                self.flash("\(preset.name) → \(track) MS26")
            }
        case .redClipPreset(let index):
            withStockInstance(typeID: RedClipStock.descriptor.typeID, kind: .audioEffect) { (inst: RedClipInstance, track: String) in
                MainActor.assumeIsolated { inst.face.params.apply(index) }
                self.flash("\(Preset.factory.indices.contains(index) ? Preset.factory[index].name : "Preset") → \(track) RED CLIP")
            }
        default:
            break
        }
    }

    /// An MS26 preset on a new instrument track with the built-in MS26 (Library › Plug-in Presets › MS26, hold › New Track with This Preset).
    func libraryNewMS26Track(with preset: MS26Preset) {
        let id = addInstrumentTrack(.internalModule(typeID: MS26Stock.descriptor.typeID))
        guard let found = stockInstanceID(typeID: MS26Stock.descriptor.typeID, kind: .instrument, on: id) else { return }
        deliver(found, track: id, attempts: 20) { (inst: MS26Instance, track: String) in
            inst.presets.load(preset)
            self.flash("\(preset.name) → \(track) MS26")
        }
    }

    /// Finds (or adds) a stock plug-in on the selected track and hands its live instance over
    /// once the engine has made it.
    private func withStockInstance<T: StockInstance>(typeID: String, kind: PluginKind, _ body: @escaping (T, String) -> Void) {
        let source = PluginSource.internalModule(typeID: typeID)
        var trackID = selectedChannelID
        if let id = trackID, let found = stockInstanceID(typeID: typeID, kind: kind, on: id) {
            deliver(found, track: id, attempts: 20, body)
            return
        }
        if kind == .instrument {
            if let id = trackID, let t = project.track(id), t.kind == .midi, t.supportsInstrument, t.sequencer == nil {
                setInstrument(source, channelID: id)
            } else {
                trackID = addInstrumentTrack(source)
            }
        } else {
            guard let id = trackID, let t = project.track(id), t.canHostPlugins else { flash("SELECT A TRACK FOR THE PRESET"); return }
            let message = addToSelectedTrack(source, kind: kind)
            guard stockInstanceID(typeID: typeID, kind: kind, on: id) != nil else { flash(message); return }
        }
        guard let id = trackID, let found = stockInstanceID(typeID: typeID, kind: kind, on: id) else { return }
        deliver(found, track: id, attempts: 20, body)
    }

    private func stockInstanceID(typeID: String, kind: PluginKind, on trackID: UUID) -> UUID? {
        guard let t = project.track(trackID) else { return nil }
        if kind == .instrument {
            guard let inst = t.instrument, inst.source.internalTypeID == typeID else { return nil }
            return inst.instanceID
        }
        return t.rack.slots.compactMap { $0 }.first { $0.source.internalTypeID == typeID }?.instanceID
    }

    /// The engine makes a new plug-in when the project is applied (a track that waited for
    /// content loads its plug-ins when selected): wait a moment for it if it isn't there yet.
    private func deliver<T: StockInstance>(_ instanceID: UUID, track: UUID, attempts: Int, _ body: @escaping (T, String) -> Void) {
        if let inst = engine.stockInstance(for: instanceID) as? T {
            body(inst, project.track(track)?.name ?? "TRACK")
            return
        }
        guard attempts > 0 else { flash("THE PLUG-IN ISN'T READY YET — TRY AGAIN"); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.deliver(instanceID, track: track, attempts: attempts - 1, body)
        }
    }
}
