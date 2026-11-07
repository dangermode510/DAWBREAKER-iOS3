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
        var sampleOffset: Int32 = 0
        var length: Int = 0
        var b0: UInt8 = 0, b1: UInt8 = 0, b2: UInt8 = 0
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
enum Gain {
    static func linear(fromDecibels dB: Double) -> Double { dB <= -120 ? 0 : pow(10, dB / 20) }
    static func linear(fromDecibels dB: Float) -> Float { dB <= -120 ? 0 : powf(10, dB / 20) }
}
final class RealtimeLock {
    private let l = NSLock()
    func withLock<T>(_ body: () throws -> T) rethrows -> T { l.lock(); defer { l.unlock() }; return try body() }
    func tryLock() -> Bool { l.try() }
    func unlock() { l.unlock() }
}
