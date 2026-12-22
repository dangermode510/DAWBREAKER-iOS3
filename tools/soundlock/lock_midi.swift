import Foundation
// R SOUND LOCK: instruments played through the MIDI scripts (lock.swift), for the programs whose
// instruments take the host's MIDI event bytes (kit instruments, Q-Sampler).

extension SoundLock {
    /// Runs an instrument through a script in the block pattern; `render` gets the block, the
    /// events inside it (offsets from its start) and their count.
    static func instrument(_ script: (name: String, frames: Int, events: [Event]),
                           _ render: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int, UnsafePointer<AUv3Unit.MIDIEventBytes>, Int) -> Void) -> String {
        let l = UnsafeMutablePointer<Float>.allocate(capacity: maxBlock), r = UnsafeMutablePointer<Float>.allocate(capacity: maxBlock)
        let events = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 32)
        defer { l.deallocate(); r.deallocate(); events.deallocate() }
        var h = Hash()
        var i = 0, b = 0
        while i < script.frames {
            let n = min(blocks[b % blocks.count], script.frames - i)
            var c = 0
            for e in script.events where e.at >= i && e.at < i + n && c < 32 {
                events[c] = AUv3Unit.MIDIEventBytes(sampleOffset: Int32(e.at - i), length: 3, b0: e.bytes.0, b1: e.bytes.1, b2: e.bytes.2)
                c += 1
            }
            for k in 0..<n { l[k] = 0; r[k] = 0 }
            render(l, r, n, UnsafePointer(events), c)
            for k in 0..<n { h.add(l[k]); h.add(r[k]) }
            i += n; b += 1
        }
        return h.entry
    }
}
