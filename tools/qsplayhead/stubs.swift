// Stand-ins for the app types Engine/QuickSamplerDSP.swift needs (Linux check only).
import Foundation

final class ClipBuffer {
    let frames: Int
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>
    let wave: WavePeaks
    init(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        self.frames = frames; self.left = left; self.right = right
        wave = WavePeaks(left: left, right: right, frames: frames)
    }
}
struct StereoBlock {
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>
    let frames: Int
}
enum AUv3Unit {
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
}
protocol StockInstrument: AnyObject {}
protocol StockAutomatedInstrument: AnyObject {}
final class HostClockBox {
    var tempo: Double = 120
    var beat: Double = 0
    var playing = false
    var beatsPerBar: Double = 4
    var sampleRate: Double = 48000
}
final class RealtimeLock {
    private let l = NSLock()
    func withLock<T>(_ body: () throws -> T) rethrows -> T { l.lock(); defer { l.unlock() }; return try body() }
    func tryLock() -> Bool { l.try() }
    func unlock() { l.unlock() }
}
enum PanReadout { static func text(_ v: Double) -> String { String(v) } }
enum QuickSamplerHost { static func tempo(fromName name: String) -> Double? { nil } }   // the file-name tempo reader (app only)
