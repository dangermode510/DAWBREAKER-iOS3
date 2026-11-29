# Self-test triage — 2026-11-29
Device report: 66 of 6517 checks failed, supplied in two screenshots. Build number not visible. Treat this as an observed device baseline, not a current-main result.

## First pass
- Unknown-effect test previously used an invalid legacy bay for an unknown Audio FX; now tests rejection in the correct zone and unchanged chain.
- Replace obsolete stock/500-series window equivalence with separate assertions for the optional native insert and stock window routing.
- Round-trip exercises promoted native rack state and checks child parameters and empty legacy bays.
- TRIM measures default bypass, then explicitly enables both native insert and child before the existing -6 dB and dry/wet assertions. No tolerance relaxed.
- Copy Report captures build label, exact count and all failing messages on demand.

## Still open (not verified fixed)
- Project/preset recall, rack window legacy expectations, track windows and built-in migration: compare against current optional insert architecture; preserve valid independent insert state.
- Low-latency monitoring bypass/restore and send level: test actual active insert path and compensation; do not bypass unrelated DSP.
- Mixer scrolling: device reported nine frames over 50 ms, longest 137 ms. Repeat with playback stopped and active; measure main-thread and render costs, retain the 50 ms threshold.
- Cursor modifier release, tool menu, stamp, drag-select, Space transport, roll two-finger touches.
- Palette contrast, context menu routing, pan balance, key detection, extracted drum classification, scale lock, sidechain undo, MIDI record point, slot copy/move, freeze and silent track sleep.
- Export clipping: current TPDF source already clamps to signed 16-bit limits; reproduce on current build rather than assuming the device report is from current main.
- Remaining failure text: obtain full copyable report from the candidate build.

No iPad run or new pass count claimed. Keep all real regression assertions; update only demonstrably obsolete fixtures. No runtime performance budget changes in this pass.
