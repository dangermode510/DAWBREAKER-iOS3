#!/bin/sh
# Step Input (Step Recording) on Linux (no Xcode):
#   1. the pure rules (Model/StepInput.swift) and the sequencer's step entry (BeatGrid.withEnteredStep,
#      Model/BeatGrid.swift, with the step rows it reads, Model/StepSequencerRows.swift), every R STEP INPUT line of Tests/StepInputSelfTest.swift;
#   2. the CPU test: a key press's rules over a 64-step lane and a song of 400 clips, against a frame;
#   3. source rules: the Capture key's menu has Step Recording (and it is a context menu: two-finger
#      tap, right-click or Ctrl-click only), every key source reaches Step Input through the one MIDI
#      input funnel, entries are undo steps, nothing is entered while playing, ← / → / Delete.
# Usage: tools/stepinput/check.sh [path/to/swiftc]   (Swift 6.0.3 works)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
enum RegionKind: String, Codable { case midi, audio }
struct MidiNote: Codable, Equatable, Identifiable, Hashable {
    var id: UUID = UUID()
    var pitch: Int
    var startBeats: Double
    var lengthBeats: Double
    var velocity: Int = 100
    var chance: Double? = nil
    var muted: Bool? = nil
    var isMuted: Bool { muted == true }
    var channel: UInt8? = nil
    var endBeats: Double { startBeats + lengthBeats }
    static let minimumLengthBeats = 1.0 / 16
}
struct MidiControl: Codable, Equatable, Hashable {
    var beat: Double
    var controller: Int
    var value: Int
}
struct Region: Equatable, Identifiable {
    var id: UUID = UUID()
    var kind: RegionKind
    var name: String
    var startBeats: Double
    var lengthBeats: Double
    var offsetBeats: Double = 0
    var looped = false
    var loopLengthBeats: Double = 0
    var notes: [MidiNote] = []
    var controls: [MidiControl] = []
    var swing: Double = 0
    var swingStep: Double = 0.25
    var muted = false
    var endBeats: Double { startBeats + lengthBeats }
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
StepInputSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("step input: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }

// CPU: per key press (rare), the worst of the rules a press runs: the clip pick over 400 clips and
// a step entered into a full 64-step lane.
var clips: [(id: UUID, start: Double, end: Double)] = []
for i in 0..<400 { clips.append((id: UUID(), start: Double(i) * 8, end: Double(i) * 8 + 6)) }
var lane: [MidiNote] = []
for i in 0..<64 { lane.append(MidiNote(pitch: 48, startBeats: Double(i) * 0.25, lengthBeats: 0.25)) }
let t0 = Date()
var hits = 0
for k in 0..<200 {
    if case .existing = StepInput.regionPick(clips, at: Double(k % 3200), beatsPerBar: 4, preferred: nil) { hits += 1 }
    hits += BeatGrid.withEnteredStep(lane, k % 64, pitch: 50, velocity: 90, adding: false, count: 64).notes.count
}
let ms = Date().timeIntervalSince(t0) / 200 * 1000
print(String(format: "step input CPU: one key press %.3f ms (%d)", ms, hits % 7))
if ms > 2 { print("  FAIL a key press takes longer than 2 ms"); exit(1) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/stubs.swift" "$app/Model/BeatGrid.swift" "$app/Model/StepSequencerRows.swift" "$app/Model/StepInput.swift" "$app/Tests/StepInputSelfTest.swift" \
  "$work/main.swift" -o "$work/stepinput" 2> "$work/build.log" || { cat "$work/build.log"; exit 1; }
"$work/stepinput"

fail=0
rule() { if ! grep -qF "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule UI/CaptureKey.swift '.dawContextMenu { StepRecordingMenuItems() }' "the Capture key's context menu must offer Step Recording"
rule UI/StepInputBar.swift 'MenuCheckedLabel("Step Recording")' "Step Recording must show ticked while on"
rule UI/AltShell.swift 'MenuCheckedLabel("Step Recording")' "Step Recording must be in the ••• menu when the Capture key doesn't fit"
rule Engine/MIDIInput.swift 'if stepTapOn.load(ordering: .relaxed), StepInput.listens(status: status, data1: data1)' "every key source must reach Step Input through MIDIInput.push"
rule Model/Session+Record.swift 'engine.midiInput.push(status: 0x90' "typing keys and the Play Surface must go through MIDIInput.push"
rule Model/Session+StepInput.swift 'edit("Step Input")' "a roll entry must be one undo step"
rule Model/Session+BeatSequencer.swift 'label: "Step Input"' "a sequencer entry must be one undo step"
rule Model/Session+StepInput.swift 'if case .roll = target, !stepEntryOpen { return }' "the piano roll takes nothing while playing or recording (the Step Sequencer takes steps playing or stopped)"
rule Model/Session+StepInput.swift 'scaleLockPitch(note.pitch' "a roll entry must follow Scale Lock like a drawn note"
rule Model/Session+StepInput.swift 'ring.markAllCaptured()' "Capture must never offer notes Step Input already entered"
rule UI/Shortcuts.swift 'session.stepInputMove(key == .right ? 1 : -1)' "→ / ← must rest / go back while Step Input is on"
rule Model/Session+Notes.swift 'if stepInputDeleteLast() { return }' "Delete must take the last step back while Step Input is on"
rule Editors/PianoRollView.swift 'StepInputBar(box: session.stepInput)' "the piano roll must show the Step Input bar"
rule Editors/BeatSequencerView.swift 'StepInputBar(box: session.stepInput)' "the Step Sequencer must show the Step Input bar"
rule Editors/BeatSequencerView.swift 'StepCursorColumn(box: session.stepInput' "the Step Sequencer must show the entry cursor"
# Both legacy and native step sinks live behind a main-actor dispatcher. Verify
# every call site runs in a DispatchQueue.main.async closure, not the audio callback.
rule Engine/MIDIInput.swift '@MainActor private func deliverStep(' "native/legacy Step Input dispatcher must be main actor isolated"
rule Engine/MIDIInput.swift 'private let stepSinkLock = NSLock()' "synchronous Step Input registration must share a dedicated lock"
rule Engine/MIDIInput.swift 'let (native, legacy) = stepSinkLock.withLock { (stepNativeSink, stepSink) }' "main-actor delivery snapshots under lock before invoking a sink"
# Compile the exact registration/delivery members in strict Swift 6, isolated from CoreMIDI.
# Only the event and atomic storage are stand-ins; the lock and actor methods are production.
cat > "$work/actor.swift" <<'SWIFT'
import Foundation
private enum AtomicOrder { case relaxed }
private final class ManagedAtomic<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    func load(ordering: AtomicOrder) -> T { lock.withLock { value } }
    func store(_ value: T, ordering: AtomicOrder) { lock.withLock { self.value = value } }
}
private enum AUv3Unit { struct MIDIEventBytes: Sendable { var b0: UInt8; var b1: UInt8; var b2: UInt8; var word1: UInt32 } }
private final class Probe: @unchecked Sendable {
SWIFT
awk '/^    private let stepTapOn = /,/^    \/\/\/ Main thread. The articulation keys/ { if ($0 !~ /^    \/\/\/ Main thread. The articulation keys/) print }' "$app/Engine/MIDIInput.swift" >> "$work/actor.swift"
cat >> "$work/actor.swift" <<'SWIFT'
    var enabled: Bool { stepTapOn.load(ordering: .relaxed) }
    @MainActor func deliver(_ e: AUv3Unit.MIDIEventBytes) { deliverStep(e) }
}
// This synchronous nonisolated edit reproduces the native Xcode compiler's failing path.
private func register(_ p: Probe, _ cb: ((AUv3Unit.MIDIEventBytes) -> Void)?) { p.setStepTapNative(cb) }
private func registerLegacy(_ p: Probe, _ cb: ((UInt8, UInt8, UInt8) -> Void)?) { p.setStepTap(cb) }
@main private struct StepTapTest {
    @MainActor static func main() {
        let p = Probe(); let event = AUv3Unit.MIDIEventBytes(b0: 0x90, b1: 60, b2: 91, word1: 0xB7211234)
        var native = 0, legacy = 0
        register(p) { e in
            precondition(Thread.isMainThread && e.word1 == 0xB7211234)
            native += 1
            // Reentrant registration must not deadlock; the next event goes only to legacy.
            registerLegacy(p) { status, d1, d2 in
                precondition(Thread.isMainThread && status == 0x90 && d1 == 60 && d2 == 91)
                legacy += 1
            }
        }
        precondition(p.enabled); p.deliver(event)
        precondition(native == 1 && legacy == 0 && p.enabled); p.deliver(event)
        precondition(native == 1 && legacy == 1)
        register(p, nil); precondition(!p.enabled); p.deliver(event)
        precondition(native == 1 && legacy == 1)
        // Registration is synchronized even when an ordinary nonisolated caller races another.
        DispatchQueue.concurrentPerform(iterations: 4096) { i in
            if i & 1 == 0 { register(p) { _ in } }
            else { registerLegacy(p, nil) }
        }
        register(p) { _ in native += 1 }; p.deliver(event)
        precondition(p.enabled && native == 2 && legacy == 1)
        print("Step tap: strict Swift 6 nonisolated registration, native payload, main-thread delivery, exclusive sinks, reentrant replacement, disable and concurrent registration passed")
    }
}
SWIFT
"$swiftc" -swift-version 6 -strict-concurrency=complete -parse-as-library "$work/actor.swift" -o "$work/step-actor" 2> "$work/actor.log" || { cat "$work/actor.log"; exit 1; }
"$work/step-actor"
if awk '
  /DispatchQueue\.main\.async/ { inmain = 1; depth = 0 }
  { line = $0
    if (line ~ /deliverStep\(/ && line !~ /private func deliverStep/ && !inmain) print NR": "line
    if (inmain) { o = gsub(/\{/, "{", line); c = gsub(/\}/, "}", line); depth += o - c; if (depth <= 0) inmain = 0 }
  }
' "$app/Engine/MIDIInput.swift" | grep -q .; then
  echo "  FAIL the Step Input dispatcher may only be called on the main thread"; fail=1
fi
[ $fail -eq 0 ] && echo "step input sources: ok"
exit $fail
