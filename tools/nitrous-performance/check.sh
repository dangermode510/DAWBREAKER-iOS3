#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
    cat "$app/Model/NitrousHarmony.swift"
    cat "$here/stubs.swift"
    awk '/^final class NitrousPerformance:/,/^}/' "$app/UI/NitrousSurface.swift"
    echo 'extension MIDIInputProbe {'
    awk '/^    func pushChord\(/,/^    }/' "$app/Engine/MIDIInput.swift"
    awk '/^    private func enqueue\(event:/,/^    }/' "$app/Engine/MIDIInput.swift"
    echo '}'
    cat "$here/main.swift"
} > "$work/main.swift"
"${SWIFTC:-swiftc}" "$work/main.swift" -o "$work/test"
"$work/test"
grep -q 'private let normalRingCapacity = 1024' "$app/Engine/MIDIInput.swift"
grep -q 'private let ringCapacity = 1024 + 128' "$app/Engine/MIDIInput.swift"
grep -A9 'func liveChordOff(' "$app/Model/Session+Record.swift" | grep -q 'port: MIDIPortIDs.chordSurface'
grep -A3 'func stop()' "$app/Model/Session+Transport.swift" | grep -q 'nitrousPerformance.cancelForStop'
grep -A8 'func pushMIDITarget(' "$app/Model/Session+Record.swift" | grep -q 'nitrousPerformance.releaseAll'
# Both raw UIKit and GameController use the same physical key down/up.
grep -Fq 'typingKeyDown(usage, source: .gameController)' "$app/UI/KeyHost.swift"
grep -Fq 'typingKeyDown(key.keyCode, source: .press)' "$app/UI/KeyHost.swift"
grep -Fq 'NitrousHarmony.hardwareInput(usage: code.rawValue, input: KeyHost.gcInput[code.rawValue])' "$app/UI/KeyHost.swift"
grep -Fq 'session.nitrousPerformance.up("hid:" + String(code.rawValue), session: session)' "$app/UI/KeyHost.swift"
grep -Fq 'NitrousHarmony.rootKeys.enumerated()' "$app/UI/NitrousSurface.swift"
"${SWIFTC:-swiftc}" -frontend -parse "$app/UI/KeyHost.swift" "$app/UI/NitrousSurface.swift" "$app/Model/NitrousHarmony.swift" "$app/Engine/MIDIInput.swift" "$app/Model/Session+Record.swift" "$app/Model/Session+Transport.swift"
