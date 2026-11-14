// Stand-ins for the app types BrowserPanel.Page reads.
enum PluginKind: String { case instrument = "INSTRUMENT", midiEffect = "MIDI FX", audioEffect = "AUDIO FX" }
enum TrackKind { case audio, midi, bus, master }
struct LibraryItem { enum Group { case instruments, audioEffects, midiEffects, patches, presets, sounds, midiFiles } }
enum LibraryIndex {
    static func group(for kind: PluginKind) -> LibraryItem.Group {
        switch kind {
        case .instrument: return .instruments
        case .audioEffect: return .audioEffects
        case .midiEffect: return .midiEffects
        }
    }
}
