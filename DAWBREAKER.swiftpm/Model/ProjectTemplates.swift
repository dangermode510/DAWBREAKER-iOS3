// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Project templates (the project name's menu › Save as Template…, Templates)
//
// A template is a song kept as a starting point: Documents/Templates/<name>.dbtemplate, JSON
// with the template's name, what it keeps (the six include switches, saved under these keys)
// and the song itself, already cut down to what it keeps. There is no limit to how many are
// kept. One at a time can be the default: every new project (New Project, New Tape) starts from
// it; with none, a new project starts empty. Pure (no Session), so tools/templates/check.sh runs
// it on Linux.

/// What a template keeps. Saved with exactly these keys.
struct TemplateOptions: Codable, Equatable {
    /// Faders, pan, trim, mute / solo, sends and their modes, outputs, pan law, console settings.
    var includeMixer = true
    /// Instruments, MIDI FX, Audio FX (with their settings), Quick Track picks, controller assignments.
    var includePlugins = true
    /// Tempo, time signature, key and scale, song transpose.
    var includeTempo = true
    /// The clips on the tracks (MIDI clips, sequencer steps; audio clips too with Media).
    var includeClips = false
    /// Automation lanes and every track's automation mode.
    var includeAutomation = false
    /// Audio clips and their recordings (only with Clips).
    var includeMedia = false

    init(includeMixer: Bool = true, includePlugins: Bool = true, includeTempo: Bool = true,
         includeClips: Bool = false, includeAutomation: Bool = false, includeMedia: Bool = false) {
        self.includeMixer = includeMixer
        self.includePlugins = includePlugins
        self.includeTempo = includeTempo
        self.includeClips = includeClips
        self.includeAutomation = includeAutomation
        self.includeMedia = includeMedia
    }

    private enum CodingKeys: String, CodingKey {
        case includeMixer, includePlugins, includeTempo, includeClips, includeAutomation, includeMedia
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TemplateOptions()
        includeMixer = try c.decodeIfPresent(Bool.self, forKey: .includeMixer) ?? d.includeMixer
        includePlugins = try c.decodeIfPresent(Bool.self, forKey: .includePlugins) ?? d.includePlugins
        includeTempo = try c.decodeIfPresent(Bool.self, forKey: .includeTempo) ?? d.includeTempo
        includeClips = try c.decodeIfPresent(Bool.self, forKey: .includeClips) ?? d.includeClips
        includeAutomation = try c.decodeIfPresent(Bool.self, forKey: .includeAutomation) ?? d.includeAutomation
        includeMedia = try c.decodeIfPresent(Bool.self, forKey: .includeMedia) ?? d.includeMedia
    }

    /// Media rides on Clips: without clips there are no audio clips to keep.
    var keepsMedia: Bool { includeClips && includeMedia }
}

/// One saved template: `templateName`, the include switches beside it, then the song.
struct ProjectTemplate: Codable, Equatable {
    var templateName: String
    var options: TemplateOptions
    var created: Date
    var project: Project

    init(templateName: String, options: TemplateOptions, created: Date = Date(), project: Project) {
        self.templateName = templateName
        self.options = options
        // Whole seconds: the file keeps the date as ISO 8601, so it reads back the same.
        self.created = Date(timeIntervalSince1970: created.timeIntervalSince1970.rounded(.down))
        self.project = project
    }

    private enum CodingKeys: String, CodingKey { case templateName, created, project }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        templateName = try c.decode(String.self, forKey: .templateName)
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date(timeIntervalSince1970: 0)
        project = try c.decode(Project.self, forKey: .project)
        options = try TemplateOptions(from: decoder)      // the switches sit beside the name
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(templateName, forKey: .templateName)
        try c.encode(created, forKey: .created)
        try c.encode(project, forKey: .project)
        try options.encode(to: encoder)
    }
}

enum ProjectTemplateRule {
    /// What is wrong with a template name (already cleaned), or nil. A name another template
    /// has is allowed: saving replaces that template (`replaces` says which).
    static func problem(_ name: String) -> String? {
        if name.isEmpty { return "Type a name for the template." }
        if name.hasPrefix(".") { return "A template name can't start with a dot." }
        if name.count > ProjectRename.maxLength { return "Keep the name under \(ProjectRename.maxLength) characters." }
        return nil
    }

    /// The saved template a new one called `name` would replace (compared without case, as
    /// the iPad's files are), or nil.
    static func replaces(_ name: String, stems: [String]) -> String? {
        let stem = ProjectRename.fileStem(name).lowercased()
        return stems.first { $0.lowercased() == stem }
    }

    /// The song cut down to what the template keeps. Tracks, buses, their names, colours,
    /// icons, stacks, sequencers and routing structure always stay. `defaultInstrument` is what
    /// a software instrument track gets when plug-ins are left out (a track is never empty).
    static func strip(_ source: Project, _ o: TemplateOptions, defaultInstrument: PluginSource) -> Project {
        var p = source
        let fresh = Project()
        if !o.includeTempo {
            p.tempo = fresh.tempo
            p.timeSignature = fresh.timeSignature
            p.key = fresh.key
            p.songTranspose = fresh.songTranspose
            p.masterPitchSemitones = fresh.masterPitchSemitones
        }
        if !o.includeMixer { p.monitorLevel = fresh.monitorLevel }
        if !o.includePlugins {
            p.quickControls = fresh.quickControls
            p.midiAssignments = []
        }
        var keptAudio = Set<UUID>()
        func shape(_ t: inout Track) {
            t.recordArmed = false
            t.testSignal = nil
            if !o.includeMixer {
                let blank = Track(name: t.name, kind: t.kind)
                t.inputTrimDecibels = blank.inputTrimDecibels
                t.pan = blank.pan
                t.faderDecibels = blank.faderDecibels
                t.mute = blank.mute
                t.solo = blank.solo
                t.sendLevels = blank.sendLevels
                t.sendModes = blank.sendModes
                t.sendSlots = blank.sendSlots
                t.console = blank.console
                t.panMode = blank.panMode
                t.stereoWidth = blank.stereoWidth
            }
            if !o.includePlugins {
                t.midiRack = MidiRack()
                t.rack = Rack()
                t.freezeThrough = nil
                // A step sequencer's lanes keep their kit sound: it is the sequencer, not an added plug-in.
                if t.seqLane == nil {
                    t.instrument = t.kind.takesInstrument ? InstrumentSlot(source: defaultInstrument) : nil
                }
                t.automation.removeAll { lane in
                    switch lane.target {
                    case .parameter, .dryWet: return true
                    default: return false
                    }
                }
            }
            if !o.includeAutomation {
                t.automation = []
                t.automationMode = Track(name: t.name, kind: t.kind).automationMode
            }
            if !o.includeClips {
                t.regions = []
            } else if !o.keepsMedia {
                t.regions.removeAll { $0.kind == .audio }
            }
            // A frozen track's render is a recording of its clips through its plug-ins.
            if !(o.includePlugins && o.includeClips && o.keepsMedia) { t.frozenClipID = nil }
            for r in t.regions {
                if let id = r.audioClipID { keptAudio.insert(id) }
                for take in r.takes { if let id = take.audioClipID { keptAudio.insert(id) } }
            }
            if let id = t.frozenClipID { keptAudio.insert(id) }
        }
        for i in p.tracks.indices { shape(&p.tracks[i]) }
        for i in p.buses.indices { shape(&p.buses[i]) }
        shape(&p.master)
        p.audioClips.removeAll { !keptAudio.contains($0.id) }
        p.view = nil
        p.windows = fresh.windows
        p.patternFocusID = nil
        return p
    }

    /// A new song from a template: its own id (its own file, autosave and deck settings),
    /// the given name, opened with the first track focused.
    static func start(_ t: ProjectTemplate, name: String) -> Project {
        var p = t.project
        p.id = UUID()
        p.name = name
        p.view = nil
        p.windows = TrackWindows()
        p.patternFocusID = nil
        return p
    }
}

/// The templates folder and which template is the default. Lists only file names (cheap
/// enough for a menu); a template is read when it is used.
final class ProjectTemplateStore {
    let folder: URL
    private let defaults: UserDefaults
    static let defaultKey = "templates.default"
    static let fileExtension = "dbtemplate"

    init(documents: URL, defaults: UserDefaults = .standard) {
        folder = documents.appendingPathComponent("Templates", isDirectory: true)
        self.defaults = defaults
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    func url(forName name: String) -> URL {
        folder.appendingPathComponent("\(ProjectRename.fileStem(name)).\(ProjectTemplateStore.fileExtension)")
    }

    /// Every template's name (its file name), A to Z.
    func names() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == ProjectTemplateStore.fileExtension }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Writes the template; one with the same name (any case) is replaced, and stays the
    /// default if it was.
    func save(_ t: ProjectTemplate) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stems = names()
        let old = ProjectTemplateRule.replaces(t.templateName, stems: stems)
        let wasDefault = old.map { isDefault($0) } ?? false
        if let old, old != ProjectRename.fileStem(t.templateName) {
            try? FileManager.default.removeItem(at: url(forName: old))   // only the case changed
        }
        let data = try ProjectTemplateStore.encoder.encode(t)
        try data.write(to: url(forName: t.templateName), options: .atomic)
        if wasDefault { defaultName = ProjectRename.fileStem(t.templateName) }
    }

    func load(_ name: String) throws -> ProjectTemplate {
        try ProjectTemplateStore.decoder.decode(ProjectTemplate.self, from: Data(contentsOf: url(forName: name)))
    }

    func delete(_ name: String) {
        if isDefault(name) { defaultName = nil }
        try? FileManager.default.removeItem(at: url(forName: name))
    }

    /// The template new projects start from (nil = empty). A default whose file is gone reads nil.
    var defaultName: String? {
        get {
            guard let stored = defaults.string(forKey: ProjectTemplateStore.defaultKey) else { return nil }
            return names().first { $0.lowercased() == stored.lowercased() }
        }
        set {
            if let newValue { defaults.set(newValue, forKey: ProjectTemplateStore.defaultKey) }
            else { defaults.removeObject(forKey: ProjectTemplateStore.defaultKey) }
        }
    }

    func isDefault(_ name: String) -> Bool {
        guard let stored = defaults.string(forKey: ProjectTemplateStore.defaultKey) else { return false }
        return stored.lowercased() == name.lowercased()
    }
}
