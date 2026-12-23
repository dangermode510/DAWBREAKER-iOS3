// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - A decoded sound the kit plug-ins play (PLATINUM SYNTH, DUST)

/// Decoded audio the audio thread plays (decoded at the engine's rate on the main side).
/// `owner` keeps whatever owns the memory (a ClipBuffer) alive as long as this is.
final class KitSampleData {
    let left: UnsafePointer<Float>
    let right: UnsafePointer<Float>
    let frames: Int
    let owner: AnyObject?
    let name: String

    init(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, owner: AnyObject?, name: String) {
        self.left = left
        self.right = right
        self.frames = frames
        self.owner = owner
        self.name = name
    }

    /// Owns its own copy (tests, generated sounds).
    convenience init(left: [Float], right: [Float], name: String) {
        let n = min(left.count, right.count)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: max(n, 1)), r = UnsafeMutablePointer<Float>.allocate(capacity: max(n, 1))
        for i in 0..<n { l[i] = left[i]; r[i] = right[i] }
        self.init(left: l, right: r, frames: n, owner: KitOwnedPointers(l, r), name: name)
    }

    /// Cubic read at a fractional frame (0 outside).
    @inline(__always) func read(_ pos: Double) -> (Float, Float) {
        let i = Int(floor(pos))
        guard i >= 1 && i < frames - 2 else {
            guard i >= 0 && i < frames else { return (0, 0) }
            return (left[i], right[i])
        }
        let f = Float(pos - Double(i))
        @inline(__always) func h(_ p: UnsafePointer<Float>) -> Float {
            let xm1 = p[i - 1], x0 = p[i], x1 = p[i + 1], x2 = p[i + 2]
            let c1 = 0.5 * (x1 - xm1), c2 = xm1 - 2.5 * x0 + 2 * x1 - 0.5 * x2, c3 = 0.5 * (x2 - xm1) + 1.5 * (x0 - x1)
            return ((c3 * f + c2) * f + c1) * f + x0
        }
        return (h(left), h(right))
    }
}

final class KitOwnedPointers {
    let l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>
    init(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>) { self.l = l; self.r = r }
    deinit { l.deallocate(); r.deallocate() }
}
