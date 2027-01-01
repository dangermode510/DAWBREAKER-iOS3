// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Atomics

/// A single shared wake hint for the pump, not a dispatch source. Producers publish
/// only after writing local state. A consumer clears this before draining, so
/// overlapping publication either joins this poll or leaves the next poll armed.
final class AUv3ObserverWork: @unchecked Sendable {
    private let pending = ManagedAtomic(false)
    func publish() { pending.store(true, ordering: .releasing) }
    func take() -> Bool { pending.exchange(false, ordering: .acquiring) }
}

/// Immutable address index + preallocated atomics. Any observer thread publishes; only the
/// main thread consumes. No lock, Set mutation, main-queue dispatch or AU object lookup
/// in the producer. The hint is published AFTER the dirty bit/stamp; an overlapping
/// drain may see an extra empty batch but cannot strand a bit.
final class AUv3ParameterChanges: @unchecked Sendable {
    struct Touch {
        let address: UInt64
        let order: UInt64
    }
    struct Drain {
        let moved: Set<UInt64>?   // nil = refresh the entire tree
        let touches: [Touch]
        var hasMoves: Bool { moved?.isEmpty == false || moved == nil }
    }

    static let detailedLimit = 64
    private let addresses: [UInt64]
    private let words: [ManagedAtomic<UInt64>]
    private let touches: [ManagedAtomic<UInt64>]
    private let pending = ManagedAtomic<UInt64>(0)
    private let work: AUv3ObserverWork
    private let serial: ManagedAtomic<UInt64>

    init(writable: Set<UInt64>, serial: ManagedAtomic<UInt64>, work: AUv3ObserverWork = AUv3ObserverWork()) {
        addresses = writable.sorted()
        words = (0..<((writable.count + 63) / 64)).map { _ in ManagedAtomic(0) }
        touches = (0..<writable.count).map { _ in ManagedAtomic(0) }
        self.serial = serial
        self.work = work
    }

    private func index(_ address: UInt64) -> Int? {
        var lo = 0, hi = addresses.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if addresses[mid] < address { lo = mid + 1 } else { hi = mid }
        }
        return lo < addresses.count && addresses[lo] == address ? lo : nil
    }

    func recordMove(_ address: UInt64) {
        guard let i = index(address) else { return }
        _ = words[i / 64].loadThenBitwiseOr(with: UInt64(1) << (i % 64), ordering: .relaxed)
        _ = pending.loadThenBitwiseOr(with: 1, ordering: .releasing)
        work.publish()
    }

    func recordTouch(_ address: UInt64) {
        guard let i = index(address) else { return }
        let order = serial.wrappingIncrementThenLoad(ordering: .relaxed)
        // Gesture begins are sparse; retain the newest sequence even if producers
        // publishing to the same parameter race. Each failed CAS observes progress.
        let slot = touches[i]
        var prior = slot.load(ordering: .relaxed)
        while prior < order {
            let attempt = slot.compareExchange(expected: prior, desired: order, ordering: .relaxed)
            if attempt.exchanged { break }
            prior = attempt.original
        }
        _ = pending.loadThenBitwiseOr(with: 2, ordering: .releasing)
        work.publish()
    }

    func drain() -> Drain? {
        let flags = pending.exchange(0, ordering: .acquiring)
        guard flags != 0 else { return nil }
        var moved = Set<UInt64>(), overflow = false
        if flags & 1 != 0 {
            for i in words.indices {
                var bits = words[i].exchange(0, ordering: .acquiringAndReleasing)
                while bits != 0 {
                    let bit = bits.trailingZeroBitCount
                    bits &= bits - 1
                    if overflow { continue }
                    if moved.count >= Self.detailedLimit { overflow = true; moved.removeAll(); continue }
                    moved.insert(addresses[i * 64 + bit])
                }
            }
        }
        var found: [Touch] = []
        if flags & 2 != 0 {
            for i in touches.indices {
                let order = touches[i].exchange(0, ordering: .acquiringAndReleasing)
                if order != 0 { found.append(Touch(address: addresses[i], order: order)) }
            }
        }
        return Drain(moved: overflow ? nil : moved, touches: found)
    }
}
