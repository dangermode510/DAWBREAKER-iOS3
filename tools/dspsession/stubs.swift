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
        var sampleOffset: Int32 = 0
        var length: Int = 0
        var b0: UInt8 = 0, b1: UInt8 = 0, b2: UInt8 = 0
        var port: UInt8 = 0
    }
    var isReadyForAudio: Bool { false }
    func scheduleMIDI(sampleOffset: Int, _ b0: UInt8, _ b1: UInt8, _ b2: UInt8, length: Int) {}
    @discardableResult func render(_ block: StereoBlock, withInput: Bool) -> Bool { false }
    func beginMIDIBlock() {}
    func drainMIDIOutput(_ body: (MIDIEventBytes) -> Void) {}
    func setAutomatedParameter(_ address: UInt64, _ value: Double) {}
}
enum AudioEngine { static let maximumFrames = 4096 }
final class CEParameterMailbox {}
final class ConsoleEProcessor {
    init(parameters: CEParameterMailbox) {}
    func prepare(sampleRate: Double, maximumFrames: Int) {}
    func reset() {}
    func process(_ block: StereoBlock) {}
    var compressorReductionDB: Float = 0
    var gateReductionDB: Float = 0
}
enum PanReadout { static func text(_ v: Double) -> String { String(v) } }
