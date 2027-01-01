from pathlib import Path
import sys
p = Path(sys.argv[1]) / "Engine"
g = (p/"AudioGraph.swift").read_text()
m = (p/"MidiTrackPlayer.swift").read_text()
for check in [
    "if !playing && entry.instrumentKey == nil && instrumentSleep.isAsleep" in g,
    "if !inst.render(block, withInput: false)" in g,
    "instrumentSleep.rendered(silent: peak < SlotNode.silenceFloor, frames: frames)" in g,
    "VectorOps.scaleAndPeak(l, by: gL, inputPeak: preL, count: frames)" in g,
    "VectorOps.scaleAndPeak(r, by: gR, inputPeak: preR, count: frames)" in g,
    "telemetry.sampleCount += 2 * frames" in g,
    "guard limit > 0, work.mayHaveWork, lock.tryLock()" in m,
    "work.set(count > 0)" in m,
    "guard work.mayHaveWork, lock.tryLock()" in m,
    "chaseScratch.usedSlots" in m,
]:
    assert check
print("R TRACK DSP source: 10 wiring/continuity guards passed; playing AUv3 render, tails and actual meters remain.")
