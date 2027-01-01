#!/bin/sh
# The actual pure press owner and realtime audition queue, with a platform lock stand-in on Linux.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${SWIFTC:-swiftc}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
  sed -n '1,/^\/\/ MARK:/p' "$app/Engine/MidiTrackPlayer.swift" | sed '$d'
  cat <<'SWIFT'
final class RealtimeLock {
    private let lock = NSLock()
    func withLock(_ body: () -> Void) { lock.lock(); defer { lock.unlock() }; body() }
    func tryLock() -> Bool { lock.try() }
    func unlock() { lock.unlock() }
}
SWIFT
  awk '/^final class RenderMailboxFlag/,/^}/' "$app/Engine/MidiTrackPlayer.swift"
  awk '/^final class AuditionRing/,/^}/' "$app/Engine/MidiTrackPlayer.swift"
  cat "$app/Model/RollEditPress.swift"
  cat <<'SWIFT'
var passed = 0, failed = 0
func check(_ ok: Bool, _ label: String) {
    if ok { passed += 1 } else { failed += 1; print("FAIL: " + label) }
}
let press = RollEditPress()
let point = CGPoint(x: 10, y: 20)
let other = CGPoint(x: 30, y: 40)
check(!press.admit(sequence: 1, start: point, pressed: false, multi: false), "trackpad scroll cannot start edit")
check(!press.admit(sequence: 2, start: point, pressed: true, multi: true), "two fingers cannot admit edit")
check(press.admit(sequence: 3, start: point, pressed: true, multi: false), "one finger begins trim")
check(press.mayEdit(sequence: 3, pressed: true, multi: false), "real held edge drag may follow scroll")
check(!press.mayEdit(sequence: 3, pressed: true, multi: true), "two-finger takeover forbids scroll-driven edit")
press.cancel(sequence: 3)
check(!press.mayEdit(sequence: 3, pressed: false, multi: false), "scroll momentum cannot move old chord")
check(!press.end(sequence: 3, start: point, multi: false), "late release after second finger cannot tap")
check(!press.admit(sequence: 3, start: point, pressed: true, multi: false), "same press cannot resurrect after second finger lifts")
press.cancel(sequence: 3)
check(press.isRefused(sequence: 3), "repeated cancellation remains idempotent")
check(press.admit(sequence: 4, start: point, pressed: true, multi: false), "next one-finger edit starts immediately")
check(!press.matches(sequence: 3, start: point), "old press cannot finish new one")
check(!press.end(sequence: 4, start: other, multi: false), "different start cannot consume current press")
check(press.end(sequence: 4, start: point, multi: false), "normal trim release commits")
check(!press.mayEdit(sequence: 4, pressed: false, multi: false), "completed trim cannot change with scroll")
check(!press.end(sequence: 4, start: point, multi: false), "duplicate end is ignored")
check(press.admit(sequence: 5, start: point, pressed: true, multi: false), "cancelled by system without release")
press.cancel(sequence: 5)
check(press.admit(sequence: 6, start: point, pressed: true, multi: false), "fresh same-point press after lost end")
check(press.end(sequence: 6, start: point, multi: false), "new touch remains valid")
let track = UUID(), clipA = UUID(), clipB = UUID(), clipC = UUID()
let a = RollEditScope(track: track, regions: [clipA, clipB])
let b = RollEditScope(track: track, regions: [clipB, clipC])
check(a != b, "two joined sets never share drag state")
check(a != RollEditScope(track: UUID(), regions: a.regions), "tracks never share drag state")
check(a == RollEditScope(track: track, regions: [clipB, clipA]), "member order alone does not reset grid")
check(RollGridIdentity(scope: a, focusRevision: 1) != RollGridIdentity(scope: a, focusRevision: 2), "same clip reselect gets fresh grid")
func drain(_ ring: AuditionRing, limit: Int = 128) -> [String] {
    var result: [String] = []
    ring.drain(limit: limit) { result.append("\($0.pitch):\($0.velocity)") }
    return result
}
let ring = AuditionRing()
let chord = [60, 64, 67]
for p in chord { ring.push(pitch: p, velocity: 100); ring.push(pitch: p, velocity: 0) }
check(drain(ring) == chord.map { "\($0):0" }, "expired notes contain no attack before sort")
check(drain(ring).isEmpty, "returning to inactive track cannot replay completed note")
for p in chord { ring.push(pitch: p, velocity: 100) }
check(drain(ring) == chord.map { "\($0):100" }, "legitimate chord remains intact")
ring.cancel()
check(drain(ring) == chord.map { "\($0):0" }, "focus change releases held audition notes")
ring.cancel()
check(drain(ring).isEmpty, "second cancel and reselect not audible")
for p in chord { ring.push(pitch: p, velocity: 90) }
ring.cancel()
check(drain(ring) == chord.map { "\($0):0" }, "cancel before rendering removes queued attacks")
ring.push(pitch: 60, velocity: 100); ring.push(pitch: 60, velocity: 0); ring.push(pitch: 60, velocity: 80)
check(drain(ring) == ["60:80"], "newest same-pitch attack stays, old release does not invert order")
ring.push(pitch: 60, velocity: 0)
check(drain(ring) == ["60:0"], "real release reaches held audition")
for p in 0..<128 { ring.push(pitch: p, velocity: 100) }
check(drain(ring, limit: 7).count == 7, "audio callback remains bounded")
ring.cancel()
let allOff = drain(ring)
check(allOff.count == 128 && allOff.allSatisfy { $0.hasSuffix(":0") }, "held and not-yet-rendered notes release without queue overflow")
check(drain(ring).isEmpty, "no deferred stale chord after complete drain")
for seq in 10..<250 {
    let token = UInt64(seq)
    check(press.admit(sequence: token, start: point, pressed: true, multi: false), "fresh press \(seq)")
    if seq % 2 == 0 {
        press.cancel(sequence: token)
        check(!press.end(sequence: token, start: point, multi: true), "multi touch late end \(seq)")
    } else {
        check(press.end(sequence: token, start: point, multi: false), "one finger finish \(seq)")
    }
}
print("roll focus/audition: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
SWIFT
} > "$work/main.swift"
if [ "${1:-}" != --source-only ]; then
    "$swiftc" -O "$work/main.swift" -o "$work/check"
    "$work/check"
fi
python3 "$here/source_check.py" "$app"
