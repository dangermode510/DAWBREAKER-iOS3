import Foundation
final class RealtimeLock {
    private let l = NSLock()
    func lock() { l.lock() }
    func unlock() { l.unlock() }
    func tryLock() -> Bool { l.try() }
    func withLock<T>(_ body: () throws -> T) rethrows -> T { l.lock(); defer { l.unlock() }; return try body() }
}
final class AUv3Unit {
    struct MIDIEventBytes {
        // Keep 24-byte stride with the native two-word payload: the 4096-event
        // track MIDI-out buffer otherwise wastes 32KiB/track on alignment holes.
        var length: Int = 0
        var umpWord0: UInt32 = 0
        var umpWord1: UInt32 = 0
        var sampleOffset: Int32 = 0
        var b0: UInt8 = 0, b1: UInt8 = 0, b2: UInt8 = 0
        var port: UInt8 = 0
        init(sampleOffset: Int32 = 0, length: Int = 0, b0: UInt8 = 0, b1: UInt8 = 0, b2: UInt8 = 0,
             umpWord0: UInt32 = 0, umpWord1: UInt32 = 0, port: UInt8 = 0) {
            self.sampleOffset = sampleOffset; self.length = length; self.b0 = b0; self.b1 = b1; self.b2 = b2
            self.umpWord0 = umpWord0; self.umpWord1 = umpWord1; self.port = port
        }
    }
    // A stand-in instrument for the resting check: `ready` makes it render, `sounding` makes
    // its output loud, `renders` counts the calls into it.
    var ready = false, sounding = false, renders = 0
    var tailSeconds = 5.0
    var latencySamples = 0
    var isReadyForAudio: Bool { ready }
    func scheduleMIDI(sampleOffset: Int, _ b0: UInt8, _ b1: UInt8, _ b2: UInt8, length: Int) {}
    func scheduleMIDI(event: MIDIEventBytes) {}
    @discardableResult func render(_ block: StereoBlock, withInput: Bool) -> Bool {
        guard ready else { return false }
        renders += 1
        let v: Float = sounding ? 0.5 : 0
        for i in 0..<block.frames { block.left[i] = v; block.right[i] = v }
        return true
    }
    func skip(frames: Int) {}
    func beginMIDIBlock() {}
    func drainMIDIOutput(_ body: (MIDIEventBytes) -> Void) {}
    func setAutomatedParameter(_ address: UInt64, _ value: Double) {}
}
enum AudioEngine { static let maximumFrames = 4096 }
enum PanReadout { static func text(_ v: Double) -> String { String(v) } }
