// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AudioToolbox
import AVFoundation
import Foundation

// MARK: - Reading every AUv3's own presets (Library › Plug-in Presets, search, Favorites)
//
// The rules (what is kept, which plug-ins are read, the cache file) are in
// Model/AUv3PresetList.swift. This side does the iOS work, on the main thread:
//   • When the Library opens, plug-ins never read before (or updated since) are loaded one at
//     a time, out of process, WITHOUT render resources (nothing plays, no audio thread work),
//     their factoryPresets and userPresets are copied, and the plug-in is closed again. A
//     plug-in that does not answer within `timeout` is marked and skipped.
//   • Nothing is loaded while the transport is playing or recording (loading an extension
//     costs the iPad a process); the scan waits for Stop.
//   • A plug-in already loaded on a track is read from that copy (no extra load), every time
//     the Library opens, so presets you just saved in it show.
// What was read is saved in Application Support/DAWBREAKER/AUv3Presets.json.

final class AUv3PresetCatalog: ObservableObject {
    static let shared = AUv3PresetCatalog()

    /// Every plug-in read so far, by key ("aumu/Synt/Dngr").
    @Published private(set) var sheets: [String: AUv3PresetSheet] = [:] {
        didSet { scheduleIndexRefresh() }
    }
    /// The plug-in being read now (nil = not reading).
    @Published private(set) var reading: String? = nil
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    /// Waiting for the transport to stop before loading the next plug-in.
    @Published private(set) var waitingForStop = false

    /// Seconds a plug-in gets to load before it is skipped.
    static let timeout: TimeInterval = 8

    private struct Job { let component: AUv3Component; let kind: PluginKind }
    private var pending: [Job] = []
    private var cacheLoaded = false
    private var loadingCache = false
    private var ticket = 0
    /// Asked before each load: true = the app is busy (playing / recording), wait.
    private var busy: () -> Bool = { false }
    private var indexRefreshQueued = false
    private var retryQueued = false
    private var saveQueued = false
    private weak var deferredLiveSession: Session?

    private init() {}

    /// The cache file is read and written here, in order, off the main thread.
    private static let disk = DispatchQueue(label: "DAWBREAKER.AUv3Presets", qos: .utility)

    static var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("DAWBREAKER", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("AUv3Presets.json")
    }

    // MARK: Which plug-ins

    /// The installed AUv3s whose presets the Library lists. Danger Audio's own app AUv3s that
    /// are built in (MS26, Red Clip, Console E…) list their presets as the built-in plug-in.
    static func installed(_ registry: PluginRegistry) -> [(AUv3Component, PluginKind)] {
        let stockNames = Set(StockCatalog.all.map { $0.displayName.lowercased() })
        var out: [(AUv3Component, PluginKind)] = []
        for kind in PluginKind.allCases {
            for company in registry.companies(for: kind) {
                for p in company.plugins {
                    let c = p.component
                    if BuiltInApps.isAppAUv3(c) { continue }
                    if PluginRegistry.isDangerAudio(c) && stockNames.contains(c.name.lowercased()) { continue }
                    out.append((c, kind))
                }
            }
        }
        return out
    }

    // MARK: Reading (main thread)

    /// The Library opened: read what is new, re-read plug-ins that are loaded on tracks.
    func prepare(session: Session, everything: Bool = false) {
        busy = { [weak session] in
            guard let session else { return false }
            let t = session.engine.publishedTransport
            return t.playing || t.recording || session.engine.midiInput.heldKeys.performanceStatus().active
        }
        let installed = AUv3PresetCatalog.installed(session.plugins)
        guard cacheLoaded else {
            guard !loadingCache else { return }
            loadingCache = true
            let url = AUv3PresetCatalog.cacheURL
            AUv3PresetCatalog.disk.async { [weak self] in
                let cache = (try? Data(contentsOf: url)).map(AUv3PresetList.decode) ?? [:]
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.sheets = cache
                    self.cacheLoaded = true
                    self.loadingCache = false
                    self.plan(installed, session: session, everything: everything)
                }
            }
            return
        }
        plan(installed, session: session, everything: everything)
    }

    /// RESCAN: read every plug-in again.
    func rescan(session: Session) { prepare(session: session, everything: true) }

    private func plan(_ installed: [(AUv3Component, PluginKind)], session: Session, everything: Bool) {
        let list = installed.map { AUv3PresetList.Installed(key: $0.0.fourCharCodes, version: $0.0.version) }
        // An app deleted from the iPad drops out (only once the scan has found something:
        // the first query after launch can come back empty).
        if !installed.isEmpty {
            let kept = AUv3PresetList.installedOnly(sheets, installed: list)
            if kept.count != sheets.count { sheets = kept; saveCache() }
        }
        if busy() { deferredLiveSession = session }
        else { deferredLiveSession = nil; refreshLive(session) }
        let keys = AUv3PresetList.toRead(installed: list, cache: sheets, everything: everything)
        let queued = Set(pending.map { $0.component.fourCharCodes })
        let fresh = keys.compactMap { k in installed.first { $0.0.fourCharCodes == k } }
            .filter { !queued.contains($0.0.fourCharCodes) && $0.0.fourCharCodes != readingKey }
            .map { Job(component: $0.0, kind: $0.1) }
        guard !fresh.isEmpty else { next(); return }
        if reading == nil && pending.isEmpty { done = 0; total = 0 }
        pending += fresh
        total += fresh.count
        next()
    }

    private var readingKey: String?

    private func next() {
        guard reading == nil else { return }
        guard !pending.isEmpty || deferredLiveSession != nil else { waitingForStop = false; return }
        if busy() {
            if !waitingForStop { waitingForStop = true }
            guard !retryQueued else { return }
            retryQueued = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self else { return }
                self.retryQueued = false
                self.next()
            }
            return
        }
        if waitingForStop { waitingForStop = false }
        if let session = deferredLiveSession {
            deferredLiveSession = nil
            refreshLive(session)
        }
        guard let job = pending.first else { return }
        pending.removeFirst()
        reading = job.component.name
        readingKey = job.component.fourCharCodes
        ticket += 1
        let mine = ticket
        AUAudioUnit.instantiate(with: job.component.description, options: [.loadOutOfProcess]) { [weak self] unit, _ in
            DispatchQueue.main.async {
                guard let self, self.ticket == mine else { return }   // timed out already
                self.finish(job, unit: unit)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + AUv3PresetCatalog.timeout) { [weak self] in
            guard let self, self.ticket == mine, self.reading != nil else { return }
            self.finish(job, unit: nil)
        }
    }

    private func finish(_ job: Job, unit: AUAudioUnit?) {
        ticket += 1                                    // a late answer is ignored
        var sheet = AUv3PresetCatalog.blankSheet(job.component, kind: job.kind)
        if let unit { AUv3PresetCatalog.copyPresets(from: unit, into: &sheet) } else { sheet.failed = true }
        sheets[sheet.key] = sheet                      // the plug-in closes when `unit` goes
        reading = nil
        readingKey = nil
        done += 1
        saveCache()
        next()
    }

    /// Plug-ins loaded on tracks (or just `only`): read their lists straight from the live copy.
    func refreshLive(_ session: Session, only: UUID? = nil) {
        var changed = sheets
        for c in session.project.allChannels {
            var live: [(UUID, AUv3Component, PluginKind)] = []
            for s in c.rack.slots.compactMap({ $0 }) { if let comp = s.source.auv3Component { live.append((s.instanceID, comp, .audioEffect)) } }
            for s in c.midiRack.slots.compactMap({ $0 }) { if let comp = s.source.auv3Component { live.append((s.instanceID, comp, .midiEffect)) } }
            if let i = c.instrument, let comp = i.source.auv3Component { live.append((i.instanceID, comp, .instrument)) }
            for (instance, comp, kind) in live where only == nil || only == instance {
                guard let u = session.engine.unit(for: instance), u.state == .ready, let au = u.audioUnit else { continue }
                var sheet = AUv3PresetCatalog.blankSheet(comp, kind: kind)
                AUv3PresetCatalog.copyPresets(from: au, into: &sheet)
                if changed[sheet.key]?.factory != sheet.factory || changed[sheet.key]?.user != sheet.user || changed[sheet.key]?.failed == true {
                    changed[sheet.key] = sheet
                }
            }
        }
        if changed != sheets { sheets = changed; saveCache() }
    }

    private static func blankSheet(_ c: AUv3Component, kind: PluginKind) -> AUv3PresetSheet {
        AUv3PresetSheet(type: c.type, subType: c.subType, manufacturer: c.manufacturer, name: c.name,
                        manufacturerName: c.manufacturerName, version: c.version, kind: kind.rawValue)
    }

    private static func copyPresets(from au: AUAudioUnit, into sheet: inout AUv3PresetSheet) {
        let factory = (au.factoryPresets ?? []).map { ($0.number, $0.name) }
        let user = au.supportsUserPresets ? au.userPresets.map { ($0.number, $0.name) } : []
        let clean = AUv3PresetList.clean(factory: factory, user: user)
        sheet.factory = clean.factory
        sheet.user = clean.user
        sheet.failed = false
        sheet.read = Date()
    }

    /// The Library's items follow, at most a few times a second while a scan runs.
    private func scheduleIndexRefresh() {
        guard !indexRefreshQueued else { return }
        indexRefreshQueued = true
        DispatchQueue.main.asyncAfter(deadline: .now() + (busy() ? 1 : 0.3)) { [weak self] in
            guard let self else { return }
            self.indexRefreshQueued = false
            if self.busy() { self.scheduleIndexRefresh(); return }
            LibraryIndex.shared.refreshAUv3Presets(Array(self.sheets.values))
        }
    }

    private func saveCache() {
        guard !saveQueued else { return }
        saveQueued = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            self.saveQueued = false
            let snapshot = self.sheets
            AUv3PresetCatalog.disk.async {
                guard let data = AUv3PresetList.encode(snapshot) else { return }
                try? data.write(to: AUv3PresetCatalog.cacheURL, options: .atomic)
            }
        }
    }

    // MARK: Lookups

    /// The presets the Library has for this plug-in (empty if it was never read).
    func sheet(for component: AUv3Component) -> AUv3PresetSheet? { sheets[component.fourCharCodes] }

    /// Plug-ins read that have no presets, and ones that would not load (for the status line).
    var emptyCount: Int { sheets.values.filter { $0.count == 0 && !$0.failed }.count }
    var failedCount: Int { sheets.values.filter(\.failed).count }

    // MARK: Loading a preset into a live plug-in

    /// Tells the plug-in to load one of its own presets. False when the plug-in no longer has it.
    @discardableResult
    static func apply(_ record: AUv3PresetRecord, to au: AUAudioUnit) -> Bool {
        if record.isUser {
            guard au.supportsUserPresets else { return false }
            let list = au.userPresets
            guard let p = list.first(where: { $0.number == record.number && $0.name == record.name })
                    ?? list.first(where: { $0.name == record.name }) else { return false }
            // The saved state itself, when the plug-in hands it over; else ask it to load it.
            if let state = try? au.presetState(for: p) {
                au.fullStateForDocument = state
            } else {
                au.currentPreset = p
            }
            return true
        }
        let list = au.factoryPresets ?? []
        guard let p = list.first(where: { $0.number == record.number && $0.name == record.name })
                ?? list.first(where: { $0.number == record.number })
                ?? list.first(where: { $0.name == record.name }) else { return false }
        au.currentPreset = p
        return true
    }
}

extension AUv3Component {
    /// Rebuilds the component from what the preset cache stored.
    init(sheet: AUv3PresetSheet) {
        self.init(type: sheet.type, subType: sheet.subType, manufacturer: sheet.manufacturer,
                  name: sheet.name, manufacturerName: sheet.manufacturerName, version: sheet.version)
    }
}
