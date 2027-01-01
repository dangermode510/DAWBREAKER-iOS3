#!/bin/sh
# Executes the actual MIDI mailbox, sparse note-state and settled strip fast paths.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
  sed -n '1,/^\/\/ MARK:/p' "$app/Engine/MidiTrackPlayer.swift" | sed '$d'
  cat <<'SWIFT'
final class RealtimeLock {
    private let lock = NSLock()
    static var attempts = 0
    static var refuseNext = false
    func withLock<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    func tryLock() -> Bool {
        Self.attempts += 1
        if Self.refuseNext { Self.refuseNext = false; return false }
        return lock.try()
    }
    func unlock() { lock.unlock() }
}
final class MIDIPreviewClip {}
final class MIDIPreviewPlayback { init(_ clip: MIDIPreviewClip) {} }
enum AUv3Unit { struct MIDIEventBytes { var pitch = 0 } }
SWIFT
  awk '/^final class RenderMailboxFlag/,/^}/; /^final class AuditionRing/,/^}/; /^final class MIDIPreviewSlot/,/^}/' "$app/Engine/MidiTrackPlayer.swift"
  awk '/^final class MIDIActiveTable/,/^}/' "$app/Engine/MIDI2Event.swift"
} > "$work/lifted.swift"
cp "$here/main.swift" "$work/main.swift"
"${SWIFTC:-swiftc}" -O -swift-version 5 "$work/lifted.swift" "$app/Engine/VectorOps.swift" "$work/main.swift" -o "$work/check"
"$work/check"
python3 "$here/source_check.py" "$app"
