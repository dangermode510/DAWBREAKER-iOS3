import Foundation
// Single-threaded stand-in for the swift-atomics calls Red Clip makes (Stock/RedClip), so its
// DSP can be timed on Linux. Plain loads and stores: fine for a one-thread CPU check only.
enum ShimOrdering { case relaxed, releasing, acquiring, acquiringAndReleasing, sequentiallyConsistent }
typealias AtomicLoadOrdering = ShimOrdering
typealias AtomicStoreOrdering = ShimOrdering
typealias AtomicUpdateOrdering = ShimOrdering
struct UnsafeAtomic<Value> {
    struct Storage { var value: Value; init(_ v: Value) { value = v } }
    let pointer: UnsafeMutablePointer<Storage>
    init(at p: UnsafeMutablePointer<Storage>) { pointer = p }
    static func create(_ v: Value) -> UnsafeAtomic<Value> {
        let p = UnsafeMutablePointer<Storage>.allocate(capacity: 1); p.initialize(to: Storage(v)); return UnsafeAtomic(at: p)
    }
    func destroy() -> Value { let v = pointer.pointee.value; pointer.deallocate(); return v }
    @inline(__always) func load(ordering: ShimOrdering) -> Value { pointer.pointee.value }
    @inline(__always) func store(_ v: Value, ordering: ShimOrdering) { pointer.pointee.value = v }
    @inline(__always) func exchange(_ v: Value, ordering: ShimOrdering) -> Value { let o = pointer.pointee.value; pointer.pointee.value = v; return o }
}
extension UnsafeAtomic where Value: Equatable {
    @inline(__always) func weakCompareExchange(expected: Value, desired: Value, ordering: ShimOrdering) -> (exchanged: Bool, original: Value) {
        let o = pointer.pointee.value
        if o == expected { pointer.pointee.value = desired; return (true, o) }
        return (false, o)
    }
    @inline(__always) func compareExchange(expected: Value, desired: Value, ordering: ShimOrdering) -> (exchanged: Bool, original: Value) {
        weakCompareExchange(expected: expected, desired: desired, ordering: ordering)
    }
}
extension UnsafeAtomic where Value: FixedWidthInteger {
    @inline(__always) func loadThenWrappingIncrement(by d: Value = 1, ordering: ShimOrdering) -> Value { let o = pointer.pointee.value; pointer.pointee.value = o &+ d; return o }
    @inline(__always) func wrappingIncrement(by d: Value = 1, ordering: ShimOrdering) { pointer.pointee.value = pointer.pointee.value &+ d }
}
