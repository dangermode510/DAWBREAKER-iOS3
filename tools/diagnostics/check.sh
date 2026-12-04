#!/bin/sh
# Full Diagnostics on Linux (no Xcode): compiles Tests/DiagnosticTrail.swift and checks the
# crash breadcrumb (written per stage, survives a stop, cleared on finish, never torn), then
# checks the staged runner's source rules: every regression is a named stage, no check writes
# to the report directly, Settings runs the staged runner, not the blocking one.
# Usage: tools/diagnostics/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append(msg) } }
let dir = FileManager.default.temporaryDirectory.appendingPathComponent("diagtrail-\(getpid())")
DiagnosticTrail.fileURL = dir.appendingPathComponent("Diagnostics/trail.json")
DiagnosticTrail.interruptedRun = DiagnosticTrail.read()
check(DiagnosticTrail.interruptedRun == nil, "R DIAGNOSTICS: no breadcrumb before any run")
let t0 = Date(timeIntervalSince1970: 1_800_000_000)
DiagnosticTrail.begin(stages: 115, build: "Version 0.1.0 (build 1)", now: t0)
check(DiagnosticTrail.read()?.stage == "starting", "R DIAGNOSTICS: begin writes a breadcrumb")
DiagnosticTrail.mark(stage: "mixer", index: 41, of: 115, now: t0.addingTimeInterval(9))
// The app stops here: a fresh launch reads what the run left.
let left = DiagnosticTrail.read()
check(left?.stage == "mixer" && left?.index == 41 && left?.count == 115 && left?.build == "Version 0.1.0 (build 1)"
      && left?.started == t0, "R DIAGNOSTICS: the breadcrumb names the running stage, its place, the build and the start")
let line = left.map(DiagnosticTrail.describe) ?? ""
check(line.contains("stage 42 of 115") && line.contains("“mixer”"), "R DIAGNOSTICS: Settings line names the stage (1-based)")
DiagnosticTrail.interruptedRun = left
// A new run keeps the old breadcrumb visible until it finishes.
DiagnosticTrail.begin(stages: 115, build: "b2", now: t0)
check(DiagnosticTrail.interruptedRun?.stage == "mixer", "R DIAGNOSTICS: a new run keeps showing the stopped run until it ends")
DiagnosticTrail.finish()
check(DiagnosticTrail.read() == nil && DiagnosticTrail.interruptedRun == nil
      && !FileManager.default.fileExists(atPath: DiagnosticTrail.fileURL.path), "R DIAGNOSTICS: finishing removes the breadcrumb")
// A mark with no run started writes nothing (nothing happens unless a run is asked for).
DiagnosticTrail.mark(stage: "x", index: 0, of: 1)
check(DiagnosticTrail.read() == nil, "R DIAGNOSTICS: no file is written outside a run")
// A torn or foreign file is ignored, never a crash.
try? FileManager.default.createDirectory(at: DiagnosticTrail.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try? Data("{\"stage\":".utf8).write(to: DiagnosticTrail.fileURL)
check(DiagnosticTrail.read() == nil, "R DIAGNOSTICS: a damaged breadcrumb reads as none")
// Cost: one stage marker (an atomic write of ~150 bytes), done 115 times per run.
let n = 200, c0 = Date()
DiagnosticTrail.begin(stages: n, build: "b", now: t0)
for i in 0..<n { DiagnosticTrail.mark(stage: "s\(i)", index: i, of: n) }
DiagnosticTrail.finish()
let ms = Date().timeIntervalSince(c0) * 1000 / Double(n)
check(ms < 5, "R DIAGNOSTICS: a stage marker costs under 5 ms")
try? FileManager.default.removeItem(at: dir)
print(String(format: "diagnostics: %d passed, %d failed (a stage marker %.3f ms)", passed, failed.count, ms))
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Tests/DiagnosticTrail.swift" "$work/main.swift" -o "$work/diag" 2>&1 | grep -v warning || true
"$work/diag"
cd "$app"
bad=0
body=$(awk '/static var regressionStages: \[Stage\]/{f=1} f{print} f&&/^    }$/{exit}' Tests/SelfTest.swift)
calls=$(printf '%s\n' "$body" | grep -c 'Stage("')
[ "$calls" -ge 100 ] || { echo "  FAIL R DIAGNOSTICS: regression stages missing ($calls)"; bad=1; }
dupes=$(printf '%s\n' "$body" | grep -o 'Stage("[^"]*")' | sort | uniq -d)
[ -z "$dupes" ] || { echo "  FAIL R DIAGNOSTICS: stage names must be unique: $dupes"; bad=1; }
grep -v 'self.report.failures.append(message)' Tests/SelfTest.swift | grep -q 'report.failures.append' && { echo "  FAIL R DIAGNOSTICS: checks must go through check(), never the report"; bad=1; }
grep -q 'SelfTest.runStaged(' UI/SettingsAppPanes.swift || { echo "  FAIL R DIAGNOSTICS: Settings must run the staged runner"; bad=1; }
grep -q 'SelfTest.runReport()' UI/SettingsAppPanes.swift && { echo "  FAIL R DIAGNOSTICS: Settings must not block on the whole run"; bad=1; }
grep -q 'autoreleasepool' Tests/SelfTest.swift || { echo "  FAIL R DIAGNOSTICS: each stage must release its objects"; bad=1; }
grep -q 'DiagnosticTrail.mark(stage:' Tests/SelfTest.swift || { echo "  FAIL R DIAGNOSTICS: each stage must leave a breadcrumb"; bad=1; }
grep -q 'DiagnosticTrail.interruptedRun' UI/SettingsAppPanes.swift || { echo "  FAIL R DIAGNOSTICS: Settings must show a stopped run"; bad=1; }
grep -q 'engine = AudioEngine(ownsAudioDevice: true)' DAWBREAKERApp.swift || { echo "  FAIL R DIAGNOSTICS: the app must own the device"; bad=1; }
grep -q 'init(ownsAudioDevice: Bool = false)' Engine/AudioEngine.swift || { echo "  FAIL R DIAGNOSTICS: fixture engines must start isolated"; bad=1; }
grep -q 'SelfTest.run' DAWBREAKERApp.swift && { echo "  FAIL R DIAGNOSTICS: diagnostics must be requested in Settings"; bad=1; }
if grep -REq 'ModuleClock.host[[:space:]]+=[^=]|OutboardIO.shared.changed[[:space:]]*=' Tests; then
    echo "  FAIL R DIAGNOSTICS: tests may not take ownership of live hooks"; bad=1
fi
[ $bad -eq 0 ] && echo "diagnostics wiring: ok"
exit $bad
