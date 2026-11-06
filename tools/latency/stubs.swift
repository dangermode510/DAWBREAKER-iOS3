// Linux stand-ins for app types the stock modules touch but these checks don't use.
enum PanReadout { static func text(_ v: Double) -> String { "" } }
enum MusicalKey { static let noteNames = ["C","C#","D","D#","E","F","F#","G","G#","A","A#","B"] }
final class HostClockBox { var tempo: Double = 120; var beat: Double = 0; var playing = false; var beatsPerBar: Double = 4; var sampleRate: Double = 48000 }
final class RealtimeLock { func tryLock() -> Bool { true }; func lock() {}; func unlock() {} }
enum LowLatency { static func bypasses(latencySamples: Int, limitMilliseconds: Double, sampleRate: Double) -> Bool { latencySamples > 0 && Double(latencySamples) > limitMilliseconds / 1000 * sampleRate } }
