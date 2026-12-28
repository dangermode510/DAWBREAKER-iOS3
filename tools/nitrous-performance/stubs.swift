@propertyWrapper struct Published<Value> { var wrappedValue: Value }
protocol ObservableObject {}
enum TrackKind { case midi, audio }
struct Track { var kind: TrackKind = .midi }
struct Scale { var degrees = [0,2,3,5,7,8,10] }
struct Key { var root = 4; var scale = Scale(); var scaleLock = false }
struct Project {
    var key = Key()
    var tempo: Double = 120
    var kind: TrackKind = .midi
    func track(_ id: String) -> Track? { Track(kind: kind) }
}
struct RenderJob { let background: Bool }
final class Session {
    var playSurfaceNitrous = true, playSurfaceOpen = true, popUpsHidden = false, projectsPageShowing = false
    var renderJob: RenderJob?
    var selectedChannelID: String? = "midi"
    var project = Project()
    var playSurfaceTypingOctave = 3, noteVelocity = 100
    var sounds = Set<Int>(), events: [(Bool, Int)] = []
    var reject = false
    func liveChordOn(_ pitches: [Int], velocity: Int) -> Bool {
        guard !reject else { return false }
        for pitch in pitches {
            precondition(sounds.insert(pitch).inserted, "duplicate note-on")
            events.append((true,pitch))
        }
        return true
    }
    func liveChordOff(_ pitches: [Int]) {
        for pitch in pitches {
            precondition(sounds.remove(pitch) != nil, "unowned note-off")
            events.append((false,pitch))
        }
    }
}
enum MIDIPortIDs { static let chordSurface: UInt8 = 201; static let onScreen: UInt8 = 0 }
struct UMPVoice {
    static func fromLegacy(status: UInt8, data1: UInt8, data2: UInt8) -> UMPVoice? { UMPVoice() }
}
enum AUv3Unit {
    struct MIDIEventBytes {
        var length = 0
        var b0: UInt8 = 0, b1: UInt8 = 0, b2: UInt8 = 0, port: UInt8 = 0
        var ump: UMPVoice?
    }
}
enum MIDIInputRouting {
    static func isRelease(status: UInt8, data1: UInt8, data2: UInt8) -> Bool {
        status & 0xF0 == 0x80 || (status & 0xF0 == 0x90 && data2 == 0)
    }
}
enum StepInput { static func listens(status: UInt8, data1: UInt8) -> Bool { false } }
final class Lock { func withLock<T>(_ body: () -> T) -> T { body() } }
enum Ordering { case relaxed }
final class StepTap { func load(ordering: Ordering) -> Bool { false } }
final class HeldKeys { func note(status: UInt8, data1: UInt8, data2: UInt8) {} }
final class MIDIInputProbe {
    let ringLock = Lock(), stepTapOn = StepTap(), heldKeys = HeldKeys()
    var ringCapacity = 1152, normalRingCapacity = 1024, ringHead = 0, ringCount = 0
    var ring = Array(repeating: AUv3Unit.MIDIEventBytes(), count: 1152)
    var notesBlocked = false
    var releaseCredits = Array(repeating: 0, count: 128), releaseCreditCount = 0
    func permitsWhileBlocked(_ event: AUv3Unit.MIDIEventBytes) -> Bool { MIDIInputRouting.isRelease(status: event.b0, data1: event.b1, data2: event.b2) }
    func deliverStep(_ event: AUv3Unit.MIDIEventBytes) {}
    func ordinary() {
        var event = AUv3Unit.MIDIEventBytes()
        event.b0 = 0x90; event.b1 = 60; event.b2 = 100
        enqueue(event: event)
    }
}
