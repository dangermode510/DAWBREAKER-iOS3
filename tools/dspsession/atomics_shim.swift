import Synchronization
enum AtomicOrderingShim { case relaxed, releasing, acquiring, acquiringAndReleasing, sequentiallyConsistent }
protocol IntBox { init(word: Int); var word: Int { get } }
extension Bool: IntBox { init(word: Int) { self = word != 0 }; var word: Int { self ? 1 : 0 } }
extension Int: IntBox { init(word: Int) { self = word }; var word: Int { self } }
final class ManagedAtomic<V: IntBox> {
    let a: Atomic<Int>
    init(_ v: V) { a = Atomic(v.word) }
    @inline(__always) func load(ordering: AtomicOrderingShim) -> V {
        V(word: ordering == .sequentiallyConsistent ? a.load(ordering: .sequentiallyConsistent) : a.load(ordering: .acquiring))
    }
    @inline(__always) func store(_ v: V, ordering: AtomicOrderingShim) {
        if ordering == .sequentiallyConsistent { a.store(v.word, ordering: .sequentiallyConsistent) } else { a.store(v.word, ordering: .releasing) }
    }
    @inline(__always) func exchange(_ v: V, ordering: AtomicOrderingShim) -> V { V(word: a.exchange(v.word, ordering: .acquiringAndReleasing)) }
    @inline(__always) func compareExchange(expected: V, desired: V, ordering: AtomicOrderingShim) -> (exchanged: Bool, original: V) {
        let r = ordering == .sequentiallyConsistent
            ? a.compareExchange(expected: expected.word, desired: desired.word, ordering: .sequentiallyConsistent)
            : a.compareExchange(expected: expected.word, desired: desired.word, ordering: .acquiringAndReleasing)
        return (r.exchanged, V(word: r.original))
    }
    @inline(__always) func wrappingDecrement(ordering: AtomicOrderingShim) { _ = a.wrappingSubtract(1, ordering: .acquiringAndReleasing) }
    @inline(__always) func wrappingIncrement(ordering: AtomicOrderingShim) { _ = a.wrappingAdd(1, ordering: .acquiringAndReleasing) }
    @inline(__always) func wrappingIncrement(by d: Int, ordering: AtomicOrderingShim) { _ = a.wrappingAdd(d, ordering: .acquiringAndReleasing) }
    @inline(__always) func loadThenWrappingIncrement(by d: Int = 1, ordering: AtomicOrderingShim) -> V { V(word: a.wrappingAdd(d, ordering: .acquiringAndReleasing).oldValue) }
}
/// Engine/MidiActivity.swift's ring: plain storage (the Linux checks read it on the writing thread).
struct UnsafeAtomic<Value> {
    struct Storage { var value: Value; init(_ v: Value) { value = v } }
    let pointer: UnsafeMutablePointer<Storage>
    init(at p: UnsafeMutablePointer<Storage>) { pointer = p }
    static func create(_ v: Value) -> UnsafeAtomic<Value> {
        let p = UnsafeMutablePointer<Storage>.allocate(capacity: 1); p.initialize(to: Storage(v)); return UnsafeAtomic(at: p)
    }
    func destroy() -> Value { let v = pointer.pointee.value; pointer.deallocate(); return v }
    @inline(__always) func load(ordering: AtomicOrderingShim) -> Value { pointer.pointee.value }
    @inline(__always) func store(_ v: Value, ordering: AtomicOrderingShim) { pointer.pointee.value = v }
}
