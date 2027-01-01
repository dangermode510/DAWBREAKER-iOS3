#!/bin/sh
# Input monitoring's rules on Linux (no Xcode): compiles Model/InputMonitoring.swift, the input
# ring (InputRing, lifted out of Engine/AudioInput.swift) with a stand-in RealtimeLock, a
# stand-in MonitorMode (the real one lives in Model/Project.swift) and Tests/MonitorSelfTest.swift.
# Usage: tools/monitor/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/lock.swift" <<'SWIFT'
import Foundation
final class RealtimeLock {
    private let m = NSLock()
    func lock() { m.lock() }
    func unlock() { m.unlock() }
    func tryLock() -> Bool { m.try() }
    func withLock<T>(_ body: () throws -> T) rethrows -> T { m.lock(); defer { m.unlock() }; return try body() }
}
SWIFT
{ echo "import Foundation"; awk '/^enum MonitorMode/,/^}/' "$app/Model/Project.swift"; } > "$work/mode.swift"
{ echo "import Foundation"; awk '/^final class InputRing/,/^}/' "$app/Engine/AudioInput.swift"; } > "$work/ring.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
MonitorSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("monitor: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/lock.swift" "$work/mode.swift" "$work/ring.swift" "$app/Model/InputMonitoring.swift" "$app/Tests/MonitorSelfTest.swift" "$work/main.swift" -o "$work/monitor"
"$work/monitor"

# The actual device session has one place that requests a buffer. Track/monitor changes
# cannot run a second request or falsify the requested-size health row.
python3 - "$app" <<'PYGUARD'
from pathlib import Path
import sys
app=Path(sys.argv[1]); engine=(app/"Engine/AudioEngine.swift").read_text(); model=(app/"Model/InputMonitoring.swift").read_text()
session=(app/"Model/Session+Monitoring.swift").read_text(); ui=(app/"UI/SettingsAppPanes.swift").read_text()
assert engine.count("setPreferredIOBufferDuration(") == 1
assert "setPreferredIOBufferDuration(IOBufferPreference.duration(frames: preferredBufferFrames," in engine
assert "health.requestedBufferFrames = preferredBufferFrames" in engine
assert "health.bufferFrames = IOBufferPreference.negotiatedFrames(duration: session.ioBufferDuration," in engine
assert "inputQuantum.store(max(32, min(8192, frames)), ordering: .relaxed)" in engine
assert "renderAhead?.setBuffer(frames: frames, seconds: session.ioBufferDuration)" in engine
assert "IOBufferPreference.frames(saved: saved)" in engine
assert "session.setIOBufferFrames(n)" in ui
sync=session.split("func syncInputMonitoring()",1)[1].split("func setIOBufferFrames(",1)[0]
assert "preferredBufferFrames" not in sync and "setPreferredIOBufferDuration" not in sync
assert "setMonitoringBuffer" not in engine+session and "monitoringBufferFrames" not in engine+session+model
manual=session.split("func setIOBufferFrames(",1)[1].split("/// The engine's howl detector tripped",1)[0]
assert "engine.preferredBufferFrames = frames" in manual and "refreshRecordLatency" in manual
assert "let livePaths = LowLatency.livePaths(" in engine
assert "liveMonitoring: livePitchChannels.contains(track.id)" in engine
assert "tune.lowLatencyWanted = lowLatencyChannels.contains(track.id)" in engine
print("manual I/O buffer source paths and live processing guards passed")
PYGUARD
