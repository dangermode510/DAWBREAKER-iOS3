import Foundation
// The actual importProject and importPackageAudio bodies are extracted by check.sh.
// Only unrelated app/UI/engine types and Apple security-scope IO are stood in.
enum ExportSet { static func cleanName(_ name: String) -> String { name.replacingOccurrences(of: "/", with: "-") } }
struct ClipSource: Codable { var path: String; var bookmark: Data? = nil }
struct AudioClip: Codable { var id = UUID(); var fileName: String; var source: ClipSource? = nil; var isReferenced: Bool { source != nil } }
struct PluginSource: Codable { var internalTypeID: String?; var legacyAlias = false }
struct InstrumentSlot: Codable { var source: PluginSource; var auState: Data? }
struct RackSlot: Codable { var source: PluginSource; var auState: Data?; var impulseFile: String? = nil; var impulseName: String? = nil }
struct Rack: Codable { var slots: [RackSlot?] = [] }
struct Track: Codable { var id = UUID(); var instrument: InstrumentSlot? = nil; var rack = Rack(); var midiRack = MidiRack() }
struct MidiRack: Codable { var slots: [RackSlot?] = [] }
struct PluginPreset: Codable { var source: PluginSource; var auState: Data? }
struct ChannelStripSetting: Codable { var instrument: InstrumentSlot?; var rack: Rack; var midiRack: MidiRack }
struct Auxiliary: Codable { var channel: Track }
struct TrackStackPatch: Codable { var tracks: [Track]; var auxes: [Auxiliary] }
struct ChainPreset: Codable { var slots: [RackSlot?] }
// Model of existing BuiltInApps migration; exercise that sanitization runs after migration.
enum BuiltInApps {
    static func builtIn(_ v: InstrumentSlot) -> InstrumentSlot {
        var s = v
        if s.source.legacyAlias { s.source = PluginSource(internalTypeID:"danger.quicksampler") }
        return s
    }
    static func builtIn(_ v: RackSlot) -> RackSlot {
        var s = v
        if s.source.legacyAlias { s.source = PluginSource(internalTypeID:"danger.quicksampler") }
        return s
    }
    static func builtIn(_ v: PluginPreset) -> PluginPreset? {
        var s = v
        if s.source.legacyAlias { s.source = PluginSource(internalTypeID:"danger.quicksampler") }
        return s
    }
    static func builtIn(_ rack: inout Rack) { rack.slots = rack.slots.map { $0.map(builtIn) } }
    static func builtIn(_ track: inout Track) { track.instrument = track.instrument.map(builtIn); builtIn(&track.rack) }
}
enum RetiredModules {
    static func replaced(_ v: RackSlot) -> RackSlot { v }
    static func replaced(_ v: PluginPreset) -> PluginPreset { v }
    static func replaced(_ v: inout Track) {}
}
struct Project: Codable {
    var id = UUID(); var name: String; var audioClips: [AudioClip]; var tracks: [Track] = []
    var allChannels: [Track] { tracks }
    mutating func update(_ id: UUID, _ edit: (inout Track) -> Void) {
        if let i = tracks.firstIndex(where: { $0.id == id }) { edit(&tracks[i]) }
    }
}
#if !canImport(Darwin)
extension URL {
    func startAccessingSecurityScopedResource() -> Bool { false }
    func stopAccessingSecurityScopedResource() {}
}
extension ImportLimits {
    static func refusal(_ url: URL, kind: Kind, checkExtension: Bool = true) -> String? {
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey,.fileSizeKey])
        guard values?.isRegularFile == true else { return "NOT A FILE" }
        return refusal(name: url.lastPathComponent, bytes: values?.fileSize.map(Int64.init), kind: kind, checkExtension: checkExtension)
    }
}
#endif
final class ProjectStore {
    let documents: URL
    let audioFolder: URL
    static let encoder = JSONEncoder()
    init(_ root: URL) throws {
        documents = root; audioFolder = root.appendingPathComponent("Audio", isDirectory: true)
        try FileManager.default.createDirectory(at: audioFolder, withIntermediateDirectories: true)
    }
    func load(_ url: URL) throws -> Project { try JSONDecoder().decode(Project.self, from: Data(contentsOf: url)) }
    func url(for project: Project) -> URL { documents.appendingPathComponent(ProjectRename.fileStem(project.name) + ".dawbreaker") }
    func projectStems() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "dawbreaker" }.map { $0.deletingPathExtension().lastPathComponent }
    }
