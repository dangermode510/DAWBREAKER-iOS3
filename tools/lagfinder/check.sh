#!/bin/sh
# Lag Finder on Linux (no Xcode): the arithmetic and verdicts the on-screen card shows
# (Model/LagReport.swift), and the readout pace the LCD follows (Model/Timeline.swift › ReadoutPace).
#   1. a sample reads back per second (busy share, fps, ms per part, redraws, views time);
#   2. late frames are counted from the tick gaps;
#   3. each verdict names the right cause: heat, full cores, the main thread's top cost (and
#      the view redrawing most), Low Power Mode, bursts, and graphics when the main thread keeps up;
#   4. the playhead and LCD are not blamed for following the song while it plays;
#   5. threads sort into groups by name;
#   6. the LCD readouts redraw 30 times a second while playing (120 and 60 Hz screens), every tick stopped.
# Usage: tools/lagfinder/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$app/Model/LagReport.swift" "$work/lag.swift"
awk '/^enum ReadoutPace /,/^}/' "$app/Model/Timeline.swift" > "$work/pace.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var pass = 0, fail = 0
func check(_ ok: Bool, _ name: String) { if ok { pass += 1 } else { fail += 1; print("  FAIL \(name)") } }
func near(_ a: Double, _ b: Double, _ e: Double = 1e-9) -> Bool { abs(a - b) <= e }

// 1. Per second
var t = LagTally()
t.busy(0.3); t.busy(0.2)
t.add(.clock, seconds: 0.01); t.add(.meters, seconds: 0.02); t.add(.waveforms, seconds: 0.03)
for _ in 0..<10 { t.redraw(.tracksArea) }
t.sessionPublished()
for _ in 0..<120 { t.tick(gap: 1.0 / 120, frame: 1.0 / 120) }
var s = t.finish(seconds: 2)
var r = LagReport(sample: s)
check(near(r.mainBusy, 0.25), "busy share")
check(near(r.fps, 60), "fps")
check(near(r.ms(.meters), 10), "meters ms a second")
check(near(r.redraws(.tracksArea), 5), "redraws a second")
check(near(r.sessionPublishes, 0.5), "session publishes a second")
check(near(r.viewsMs, 250 - 30), "views time is busy less the timed parts")
check(t.current == LagSample(), "finish starts a fresh sample")

// 2. Late frames
var l = LagTally()
l.tick(gap: 1.0 / 120, frame: 1.0 / 120)
l.tick(gap: 3.0 / 120, frame: 1.0 / 120)
check(l.current.lateTicks == 2, "a 3-frame gap is 2 missed frames")
check(near(l.current.longestGap, 3.0 / 120), "longest gap")

// 3. Verdicts
func sample(busy: Double, cpu: [Double] = [0.3, 0.1, 0, 0], cores: Int = 6, thermal: Int = 0, lowPower: Bool = false,
            playing: Bool = true, redraws: [LagView: Int] = [:], late: Int = 0, ticks: Int = 120) -> LagReport {
    var x = LagSample()
    x.seconds = 1; x.busy = busy; x.cpu = cpu; x.cores = cores; x.thermal = thermal; x.lowPower = lowPower
    x.playing = playing; x.ticks = ticks; x.lateTicks = late
    for (v, n) in redraws { x.redraws[v.rawValue] = n }
    return LagReport(sample: x)
}
check(sample(busy: 0.2, thermal: 2).verdict.contains("hot"), "heat comes first")
check(sample(busy: 0.2, cpu: [0.5, 0.5, 4.5, 0.1]).verdict.contains("render helpers"), "full cores name the heaviest threads")
let busyViews = sample(busy: 0.9, redraws: [.tracksArea: 118, .clip: 40, .playhead: 120])
check(busyViews.verdict.contains("Drawing views") && busyViews.verdict.contains("tracks area redraw 118"), "busy main names the view: \(busyViews.verdict)")
check(!busyViews.redrawOffenders.contains { $0.0 == .playhead }, "playhead following the song is not blamed")
check(sample(busy: 0.2, playing: false, redraws: [.playhead: 30]).redrawOffenders.first?.0 == .playhead, "a playhead redrawing while stopped is")
var metersHeavy = LagSample(); metersHeavy.seconds = 1; metersHeavy.busy = 0.8; metersHeavy.parts[LagPart.meters.rawValue] = 0.6
check(LagReport(sample: metersHeavy).verdict.contains("Meters"), "a timed part over the views is named")
var saveHeavy = LagSample(); saveHeavy.seconds = 1; saveHeavy.busy = 0.9
saveHeavy.parts[LagPart.pluginState.rawValue] = 0.75
check(LagReport(sample: saveHeavy).verdict.contains("Plug-in state (save)"), "plug-in state collection is separated from other drawing")

check(sample(busy: 0.2, lowPower: true).verdict.contains("Low Power"), "Low Power Mode")
check(sample(busy: 0.2, late: 30, ticks: 90).verdict.contains("bursts"), "late frames with a quiet main thread")
check(sample(busy: 0.2).verdict.contains("graphics"), "main thread keeps up: the graphics")

// 5. Threads
check(LagThreadGroup.of(name: "", isMain: true) == .main, "main by identity")
check(LagThreadGroup.of(name: "DAWBREAKER ahead 2", isMain: false) == .helpers, "ahead workers")
check(LagThreadGroup.of(name: "DAWBREAKER render 1", isMain: false) == .helpers, "render workers")
check(LagThreadGroup.of(name: "AURemoteIO::IOThread", isMain: false) == .audio, "audio device thread")
check(LagThreadGroup.of(name: "com.apple.uikit.eventfetch-thread", isMain: false) == .other, "other")

// 6. Readout pace
let at120 = (0..<120).filter { ReadoutPace.due(frame: $0, clockHz: 120, playing: true) }.count
let at60 = (0..<60).filter { ReadoutPace.due(frame: $0, clockHz: 60, playing: true) }.count
check(at120 == 30 && at60 == 30, "30 readouts a second at 120 and 60 Hz (\(at120), \(at60))")
check((0..<10).allSatisfy { ReadoutPace.due(frame: $0, clockHz: 120, playing: false) }, "every tick while stopped")

print("R LAG FINDER \(pass) passed, \(fail) failed")
exit(fail == 0 ? 0 : 1)
SWIFT
"$swiftc" -O "$work/lag.swift" "$work/pace.swift" "$work/main.swift" -o "$work/lag" 2> "$work/build.log" || { cat "$work/build.log"; exit 1; }
"$work/lag"
