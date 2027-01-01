import Atomics
import Dispatch
import Foundation

var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    guard condition() else { fatalError(label) }
    checks += 1
}
let all = Set((0..<257).map(UInt64.init)).union([UInt64.max])
let serial = ManagedAtomic<UInt64>(0)
let batch = AUv3ParameterChanges(writable: all, serial: serial)
check(batch.drain() == nil, "empty")
batch.recordMove(258)
batch.recordTouch(258)
check(batch.drain() == nil, "unrecognized/read-only")
for a in [UInt64(0), 63, 64, 127, 128, 255, 256, .max] {
    batch.recordMove(a); batch.recordMove(a)
}
check(batch.drain()?.moved == Set([0,63,64,127,128,255,256,UInt64.max]), "word boundaries")
for a in UInt64(0)..<64 { batch.recordMove(a) }
check(batch.drain()?.moved?.count == 64, "exact capacity")
for a in UInt64(0)..<65 { batch.recordMove(a) }
if let d = batch.drain() { check(d.hasMoves && d.moved == nil, "full refresh") }
else { fatalError("missing overflow") }
batch.recordMove(.max)
check(batch.drain()?.moved == [.max], "overflow reset")

let empty = AUv3ParameterChanges(writable: [], serial: serial)
empty.recordMove(0); empty.recordTouch(0)
check(empty.drain() == nil, "empty tree")
let second = AUv3ParameterChanges(writable: all, serial: serial)
batch.recordTouch(3); second.recordTouch(17); batch.recordTouch(4); batch.recordTouch(3)
let touches = [batch,second].flatMap { $0.drain()?.touches ?? [] }.sorted { $0.order < $1.order }
check(touches.map(\.address) == [17,4,3], "cross-unit/latest touch ordering")
for _ in 0..<100 {
    DispatchQueue.concurrentPerform(iterations: 64) { i in batch.recordMove(UInt64(i)); batch.recordMove(UInt64(i)) }
    check(batch.drain()?.moved?.count == 64, "concurrent duplicate producers")
    DispatchQueue.concurrentPerform(iterations: 258) { i in batch.recordTouch(i == 257 ? .max : UInt64(i)) }
    let t = batch.drain()?.touches ?? []
    check(Set(t.map(\.address)) == all, "all unique simultaneous touches")
    check(Set(t.map(\.order)).count == 258, "unique ordering")
}
for _ in 0..<100 {
    let done = ManagedAtomic(false)
    let hint = AUv3ObserverWork()
    let simultaneous = AUv3ParameterChanges(writable: all, serial: serial, work: hint)
    DispatchQueue.global().async {
        DispatchQueue.concurrentPerform(iterations: 64) { i in
            for _ in 0..<100 { simultaneous.recordMove(UInt64(i)); simultaneous.recordTouch(UInt64(i)) }
        }
        done.store(true, ordering: .releasing)
    }
    var moved = Set<UInt64>(), touched = Set<UInt64>()
    func collect() {
        guard hint.take() else { return }
        if let d = simultaneous.drain() {
            if let m = d.moved { moved.formUnion(m) } else { fatalError("unexpected overflow") }
            touched.formUnion(d.touches.map(\.address))
        }
    }
    while !done.load(ordering: .acquiring) { collect() }
    collect(); collect()
    check(moved.count == 64 && touched.count == 64, "producer/drain interleavings")
    check(simultaneous.drain() == nil, "no stranded work after producers finish")
}
let sharedWork = AUv3ObserverWork()
let idle1 = AUv3ParameterChanges(writable: [1], serial: serial, work: sharedWork)
let idle2 = AUv3ParameterChanges(writable: [2], serial: serial, work: sharedWork)
idle1.recordMove(2); idle2.recordTouch(1)
check(!sharedWork.take(), "unknown/read-only does not wake pump")
idle1.recordTouch(1); idle2.recordMove(2)
check(sharedWork.take() && !sharedWork.take(), "one shared wake for multiple AUs")
check(idle1.drain()?.touches.first?.address == 1 && idle2.drain()?.moved == [2], "shared wake delivers both")
let old = AUv3ParameterChanges(writable: [7], serial: serial)
let replaced = AUv3ParameterChanges(writable: [9], serial: serial)
old.recordMove(7); old.recordTouch(7)
replaced.recordMove(7); replaced.recordTouch(7)
check(replaced.drain() == nil && old.drain()?.moved == [7], "retired tree mailbox isolated")
print("AUv3 atomic observer: \(checks) checks passed")
