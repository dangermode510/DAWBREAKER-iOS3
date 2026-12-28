#!/bin/sh
# Linux: lift actual production geometry/tools/window-open rules and exercise the exact
# updated native assertions. Frame pressure must not conceal real dropped-frame samples.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${SWIFTC:-swiftc}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 "$here/lift.py" "$app" > "$work/lifted.swift"
"$swiftc" -O -swift-version 5 "$work/lifted.swift" "$app/Model/Timeline.swift" "$here/main.swift" -o "$work/check"
"$work/check"
python3 - "$app" <<'PY'
from pathlib import Path
import sys
app=Path(sys.argv[1])
face=(app/'Editors/BeatSequencerView.swift').read_text()
win=(app/'UI/BeatSequencerWindow.swift').read_text()
clock=(app/'UI/DisplayClock.swift').read_text()
assert 'let docked = Self.inspectorFits(width: geometry.size.width)' in face
assert 'geometry.size.width - (show && docked ? Self.inspectorWidth + Self.pad : 0)' in face
assert 'let available = max(60, geo.size.width - Self.headerWidth - Self.sideWidth)' in face
assert '.padding(.horizontal, G.edge)' in win
assert 'session.stepSeq.inspectorShown = false' in face and 'st.inspectorShown.toggle()' in face
assert clock.index('frameWatch.tally.add(area') < clock.index('mixerScrollPressure.observe') < clock.index('mixerScrollPressure.active')
assert 'engine.fetchTelemetry()' in clock and 'engine.displayTick?(newTransport)' in clock
assert 'm.apply(t, dt: dt, fresh: fresh, publish: MeterPace.due' in clock
assert 'var renderDrops: Int { engineHealth.renderDrops + pendingRenderDrops }' in clock
assert 'pendingRenderDrops += 1' in clock and 'engineHealth.renderDrops += dropped' in clock
assert clock.count('flushRenderDrops()') == 3 # health, stop and declaration
assert 'check(n == 0, String(format: "R MIXER STALL:' in (app/'Tests/MixerSessionSelfTest.swift').read_text()
assert 'if ms > FrameTally.stallMs { stalls[area.rawValue] += 1 }' in (app/'Model/Timeline.swift').read_text()
print("Native UI diagnostic wiring: 13 safeguards passed; live stall assertion retained")
PY
"$swiftc" -frontend -parse "$app/Model/Session+BeatSequencer.swift" "$app/Model/Timeline.swift" "$app/Tests/BeatSequencerSelfTest.swift" "$app/Tests/SelfTest.swift" "$app/Tests/TimelineSelfTest.swift" "$app/UI/BeatSequencerWindow.swift" "$app/UI/DisplayClock.swift"
