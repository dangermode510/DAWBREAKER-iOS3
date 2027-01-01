// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

extension AUv3Unit.MIDIEventBytes {
    /// Raw native message if one was supplied. A zero word0 is an absent payload,
    /// not a native event. Existing MIDI 1.0 project/typing events keep byte values.
    var ump: UMPVoice? {
        get { UMPVoice(word0: umpWord0, word1: umpWord1) }
        set {
            guard let newValue else { umpWord0 = 0; umpWord1 = 0; return }
            umpWord0 = newValue.word0; umpWord1 = newValue.word1
            (b0, b1, b2) = newValue.projection
            length = newValue.legacyLength
        }
    }
    var nativeVoice: UMPVoice? {
        guard let u = ump else { return UMPVoice.fromLegacy(status: b0, data1: b1, data2: b2) }
        return u.reconciled(status: b0, data1: b1, data2: b2)
    }
    init(ump: UMPVoice, sampleOffset: Int32 = 0, port: UInt8 = 0) {
        self.init()
        self.sampleOffset = sampleOffset; self.port = port
        self.ump = ump
    }
    var group: UInt8 { ump?.group ?? 0 }
    var noteAddress: MIDINoteAddress { MIDINoteAddress(port: port, group: group, channel: b0 & 15, pitch: b1 & 127) }
    /// A stock instrument can retain address identity while deriving actual pitch
    /// from the low seven bits. Legacy audition keys still sound the same pitch.
    var stockKey: Int { ump == nil ? Int(b1 & 127) : (1 << 24) | Int(noteAddress.packed - 1) }
    var pitchAttributeOffset: Double { nativeVoice?.pitchAttributeOffset ?? 0 }
    var velocityUnit: Double {
        if let u = ump, let v = nativeVoice, u.kind == 0x90 || u.kind == 0x80 { return Double(v.velocity16) / 65535 }
        return Double(b2 & 127) / 127
    }
    var controllerUnit: Double {
        if let u = ump, let v = nativeVoice, u.kind != 0x80 && u.kind != 0x90 { return Double(v.controller32) / Double(UInt32.max) }
        return Double((b0 & 0xF0) == 0xD0 ? b1 & 127 : b2 & 127) / 127
    }
    var bendUnit: Double {
        if ump != nil, let u = nativeVoice, u.kind == 0xE0 || u.kind == 0x60 {
            let v = Int64(u.controller32) - 0x80000000
            return Double(v) / (v < 0 ? 2147483648 : 2147483647)
        }
        return Double((Int(b1 & 127) | (Int(b2 & 127) << 7)) - 8192) / 8192
    }
}

extension AUv3Unit.MIDIEventBytes {
    func remappedPitch(_ pitch: UInt8, velocity: UInt8? = nil) -> AUv3Unit.MIDIEventBytes {
        var event = self
        event.b1 = pitch
        if let u = nativeVoice, ump != nil {
            var native = u.withPitch(pitch)
            if let v = velocity, v != b2, native.isNoteOn {
                // Offset in the same domain as the visible velocity control, retaining
                // the captured low bits rather than requantizing an untouched note.
                let delta = (Int(v) - Int(b2)) * 512
                native = native.withVelocity(UInt16(clamping: Int(native.velocity16) + delta))
            }
            event.ump = native
        } else if let velocity { event.b2 = velocity }
        return event
    }
    func releaseEvent() -> AUv3Unit.MIDIEventBytes {
        var event = self
        event.b0 = 0x80 | (b0 & 15); event.b2 = 0
        if let u = nativeVoice, ump != nil { event.ump = u.noteOff() }
        return event
    }
}

/// Preallocated stable-slot map. Half-loaded, avalanche-hashed buckets with
/// backward-shift deletion keep probe chains short during long-held-note churn.
/// The raw buffers belong exclusively to their render-thread owner; no Array COW.
final class MIDIActiveTable {
    struct Entry {
        var key: UInt32 = 0
        var epoch: UInt32 = 0
        var count: UInt16 = 0
        var skipped: UInt16 = 0
        var start: Double = 0
        var mapped: Int16 = -1
        var output: Int16 = -1
        var event = AUv3Unit.MIDIEventBytes()
    }
    static let capacity = 2048
    static let liveCapacity = 256
    let entries: UnsafeMutableBufferPointer<Entry>
    private let buckets: UnsafeMutableBufferPointer<UInt16>
    private let bucketEpoch: UnsafeMutableBufferPointer<UInt32>
    private let released: UnsafeMutableBufferPointer<UInt16>
    private var releasedCount = 0
    private var nextUnused = 0
    /// Slots beyond the high-water mark have never been acquired in this epoch.
    /// Preserve ascending slot order and holes; callers still test contains(i).
    @inline(__always) var usedSlots: Range<Int> { 0..<nextUnused }
    private let mask: Int
    private(set) var active = 0
    private var epoch: UInt32 = 1
    init(capacity: Int = MIDIActiveTable.capacity) {
        precondition(capacity > 0 && capacity <= Self.capacity && capacity.nonzeroBitCount == 1)
        entries = .allocate(capacity: capacity); entries.initialize(repeating: Entry())
        buckets = .allocate(capacity: capacity * 2); buckets.initialize(repeating: 0)
        bucketEpoch = .allocate(capacity: capacity * 2); bucketEpoch.initialize(repeating: 0)
        released = .allocate(capacity: capacity); released.initialize(repeating: 0)
        mask = capacity * 2 - 1
    }
    deinit {
        entries.deinitialize(); entries.deallocate()
        buckets.deinitialize(); buckets.deallocate()
        bucketEpoch.deinitialize(); bucketEpoch.deallocate()
        released.deinitialize(); released.deallocate()
    }
    @inline(__always) private func home(_ key: UInt32) -> Int {
        var x = key
        x ^= x >> 16; x &*= 0x7FEB352D; x ^= x >> 15; x &*= 0x846CA68B; x ^= x >> 16
        return Int(x) & mask
    }
    @inline(__always) private func index(_ bucket: Int) -> Int? {
        guard bucketEpoch[bucket] == epoch, buckets[bucket] != 0 else { return nil }
        return Int(buckets[bucket]) - 1
    }
    @inline(__always) private func set(_ bucket: Int, _ slot: Int?) {
        bucketEpoch[bucket] = epoch; buckets[bucket] = slot.map { UInt16($0 + 1) } ?? 0
    }
    @inline(__always) private func probe(_ key: UInt32) -> Int {
        var i = home(key)
        while let slot = index(i), entries[slot].key != key { i = (i + 1) & mask }
        return i
    }
    @inline(__always) func find(_ key: UInt32) -> Int? { key == 0 ? nil : index(probe(key)) }
    @inline(__always) func acquire(_ key: UInt32) -> Int? {
        guard key != 0 else { return nil }
        let bucket = probe(key)
        if let slot = index(bucket) { return slot }
        guard active < entries.count else { return nil }
        let slot: Int
        if releasedCount > 0 { releasedCount -= 1; slot = Int(released[releasedCount]) }
        else { slot = nextUnused; nextUnused += 1 }
        entries[slot] = Entry(key: key, epoch: epoch)
        set(bucket, slot); active += 1
        return slot
    }
    @inline(__always) func contains(_ i: Int) -> Bool { entries[i].epoch == epoch && entries[i].key != 0 }
    @inline(__always) func remove(_ slot: Int) {
        guard contains(slot) else { return }
        var hole = probe(entries[slot].key), next = (hole + 1) & mask
        while let entry = index(next) {
            let start = home(entries[entry].key)
            if ((hole - start) & mask) < ((next - start) & mask) { set(hole, entry); hole = next }
            next = (next + 1) & mask
        }
        set(hole, nil); entries[slot] = Entry()
        released[releasedCount] = UInt16(slot); releasedCount += 1; active -= 1
        if active == 0 { clear() }
    }
    @inline(__always) func copyValue(_ entry: Entry, at i: Int) {
        var value = entry; value.epoch = epoch; entries[i] = value
    }
    @inline(__always) func clear() {
        epoch &+= 1
        if epoch == 0 {
            for i in entries.indices { entries[i] = Entry() }
            for i in bucketEpoch.indices { bucketEpoch[i] = 0 }
            epoch = 1
        }
        active = 0; releasedCount = 0; nextUnused = 0
    }
    var reservedBytes: Int {
        entries.count * MemoryLayout<Entry>.stride + buckets.count * MemoryLayout<UInt16>.stride + bucketEpoch.count * MemoryLayout<UInt32>.stride + released.count * MemoryLayout<UInt16>.stride
    }
}
