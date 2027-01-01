import Foundation

var checks = 0, failures: [String] = []
func check(_ ok: Bool, _ detail: String) {
    checks += 1
    if !ok { failures.append(detail) }
}
let g = BeatWindowGeometry.self, v = BeatViewport.self
let bounds = CGSize(width: 1366, height: 900)
let opening = g.defaultFrame(in: bounds)
check(opening.width == g.twoBarWidth && opening.minX == (bounds.width - g.twoBarWidth) / 2, "opening width and position")
check(g.keyViewport(windowWidth: opening.width, inspectorShown: false).barsShown == 2, "closed inspector opens two bars")
check(g.keyViewport(windowWidth: opening.width, inspectorShown: false).keyWidth == v.openKeyWidth, "opening key size")
check(g.keyViewport(windowWidth: g.fourBarWidth - 1, inspectorShown: false).barsShown == 2, "before 4-bar breakpoint")
check(g.keyViewport(windowWidth: g.fourBarWidth, inspectorShown: false).barsShown == 4, "at 4-bar breakpoint")
check(g.keyViewport(windowWidth: g.minimumSize.width, inspectorShown: false).visibleSteps == 0..<32, "compact full two bars")
check(g.keyViewport(windowWidth: g.minimumSize.width, inspectorShown: true).visibleSteps == 0..<32, "compact overlay preserves complete grid")
check(g.keyViewport(windowWidth: g.fourBarWidth, inspectorShown: true).barsShown == 2, "docked inspector preserves two bars")
check(g.keyViewport(windowWidth: g.inspectorChromeWidth + v.fourBarMinimum, inspectorShown: true).visibleSteps == 0..<64, "wide docked inspector preserves four bars")
let dockThreshold = g.inspectorChromeWidth + v.twoBarMinimum
let beforeDock = g.keyViewport(windowWidth: dockThreshold - 1, inspectorShown: true)
let afterDock = g.keyViewport(windowWidth: dockThreshold, inspectorShown: true)
check(beforeDock.width > afterDock.width && afterDock.visibleSteps == 0..<32, "dock transition never consumes last two bars")
for w in stride(from: 320.0, through: 1800.0, by: 5.0) {
    for show in [false, true] {
        let face = max(0, w - 2 * g.edge)
        let docked = show && BeatSequencerView.inspectorFits(width: face)
        let editorWidth = max(0, face - (docked ? BeatSequencerView.inspectorWidth + BeatSequencerView.pad : 0))
        let measured = max(60, editorWidth - BeatSequencerView.headerWidth - BeatSequencerView.sideWidth)
        let viewport = g.keyViewport(windowWidth: w, inspectorShown: show)
        check(abs(viewport.width - measured) < 1e-9, "window matches real editor width \(w) \(show)")
        check(viewport.keyWidth >= v.fourBarKeyWidth && viewport.visibleSteps.upperBound <= 64, "key bounds \(w) \(show)")
        if w >= g.minimumSize.width { check(viewport.visibleSteps.count >= 32, "minimum two bars \(w) \(show)") }
        let right = g.keyViewport(windowWidth: w, inspectorShown: show, scroll: 100_000)
        check(right.scroll >= 0 && right.visibleSteps.upperBound == 64 && right.step(at: -1) == nil, "right scroll and hit test \(w) \(show)")
    }
    let small = CGSize(width: w, height: 400)
    let f = g.defaultFrame(in: small)
    check(f.minX >= 0 && f.minY >= 0 && f.maxX <= small.width && f.maxY <= small.height, "small workspace clamps")
}
let wide = g.dragged(CGRect(x: 0, y: 0, width: g.twoBarWidth, height: 500), handle: .right, by: CGSize(width: 600, height: 0), in: bounds)
let tiny = g.dragged(CGRect(x: 10, y: 10, width: 900, height: 500), handle: .corner, by: CGSize(width: -3000, height: -3000), in: bounds)
check(g.keyViewport(windowWidth: wide.width, inspectorShown: false).barsShown == 4 && tiny.size == g.minimumSize, "drag grows and clamps")
let main = UUID(), lane = UUID(), s = Session()
s.add(main, lane: lane)
s.windowTrackID = lane
s.seed(main, frame: CGRect(x: 40, y: 40, width: g.fourBarWidth, height: 500))
s.setInspector(true, rotation: 8, lane: lane)
s.openSequencerWindow(main)
check(s.isOpen(main) && s.raised && !s.popUpsHidden && s.focusChanges == 0, "lane window focus and visibility")
check(!s.inspector && s.rotations.isEmpty && s.sequencerWindowFrame(main)?.width == g.twoBarWidth && s.sequencerWindowFrame(main)?.origin == CGPoint(x: 40, y: 40), "fresh open clears inspector and restores two bars")
s.setInspector(true, rotation: 2, lane: lane)
s.openSequencerWindow(main)
check(s.inspector && s.rotations[lane] == 2, "refocusing already-open window preserves inspector and rotation")
s.close(main)
s.openSequencerWindow(main)
check(!s.inspector && s.rotations.isEmpty, "close and reopen defaults closed")
s.openSequencerWindow(UUID())
check(s.isOpen(main), "invalid stack cannot change the valid window")
let pie = ToolPieGeometry.self
for (window, touch, expected) in [
    (ToolWindow.tracks, false, [EditTool.marquee, .pencil, .gain, .scissors, .fade, .eraser]),
    (.tracks, true, [.pointer, .marquee, .pencil, .gain, .scissors, .fade, .eraser]),
    (.pianoRoll, false, [.pointer, .pencil, .paint, .scissors, .eraser, .stamp]),
    (.pianoRoll, true, [.pointer, .pencil, .paint, .scissors, .eraser, .stamp]),
    (.audioEditor, false, [.pointer, .scissors, .fade, .gain, .loop, .stretch, .copy, .eraser]),
    (.audioEditor, true, [.pointer, .scissors, .fade, .gain, .loop, .stretch, .copy, .eraser])
] {
    let tools = Session.ToolBubble(window: window, point: .zero, touch: touch).tools
    check(tools == expected, "actual tool pie order")
    for (i, t) in tools.enumerated() {
        let a = pie.angle(of: i, count: tools.count)
        let actual = pie.slice(dx: cos(a) * pie.iconRadius, dy: sin(a) * pie.iconRadius, count: tools.count)
        check(actual.map { tools[$0] } == t, "tool geometry selects displayed slice")
    }
}
check(ToolWindow.tracks.secondaryChoice(.pointer) == .marquee && ToolWindow.pianoRoll.secondaryChoice(.pointer) == .pointer, "secondary pointer migration retains editor scope")
check(pie.slice(dx: 0, dy: 0, count: 7) == nil && pie.slice(dx: 1000, dy: 0, count: 7, reach: 116) == nil, "pie dead zone and touch reach")
let ppbs = [2.0, 5, 8, 16, 30, 60, 120, 240, 480, 2000]
let expected = ["Smart Bar", "Smart Bar", "Smart 1/2", "Smart 1/4", "Smart 1/8", "Smart 1/16", "Smart 1/32", "Smart 1/64", "Smart 1/128", "Smart 1/128 beat"]
let readouts = ppbs.map { SnapValue.line.readout(beatsPerBar: 4, lineBeats: ZoomGrid.lineBeats(pointsPerBeat: $0, beatsPerBar: 4)) }
check(readouts == expected, "actual adaptive Smart readouts")
let expectedFine = ["Fine 1/2", "Fine 1/2", "Fine 1/4", "Fine 1/8", "Fine 1/16", "Fine 1/32", "Fine 1/64", "Fine 1/128", "Fine 1/64 beat", "Fine 1/256 beat"]
let fineReadouts = ppbs.map { SnapValue.smartFine.readout(beatsPerBar: 4, lineBeats: ZoomGrid.lineBeats(pointsPerBeat: $0, beatsPerBar: 4)) }
check(fineReadouts == expectedFine, "actual adaptive Fine readouts")
let grid = ZoomGrid.lineBeats(pointsPerBeat: 60, beatsPerBar: 4)
check(SnapValue.cell.readout(beatsPerBar: 4, lineBeats: grid) == "Cell 1/16", "Cell shows its distinct mode")
check(SnapValue.line.beats(beatsPerBar: 4, lineBeats: 8) == 4, "zoomed out line not coarser than bar")
check(abs(SnapValue.line.place(2.3, grid: grid) - 2.25) < 1e-9 && SnapValue.cell.place(2.45, grid: grid) == 2.25, "actual placement remains correct")
check(SnapValue.beat.readout(beatsPerBar: 4, lineBeats: grid) == "Beat", "fixed snap label")
for hz in [30.0, 60, 120] {
    let f = 1 / hz
    var pressure = MixerScrollPressure()
    var tally = FrameTally()
    for tick in 0..<10 {
        let now = 10 + Double(tick)*f
        pressure.observe(moving: .mixer, now: now, gap: f, frameSeconds: f)
        tally.add(.mixer, gap: f, frameSeconds: f)
        check(!pressure.active(moving: .mixer, now: now) && !MeterPace.slows(.mixer, mixerUnderPressure: pressure.active(moving: .mixer, now: now)), "smooth mixer full cadence \(hz)")
    }
    let gap = 0.078
    tally.add(.mixer, gap: gap, frameSeconds: f)
    pressure.observe(moving: .mixer, now: 11, gap: gap, frameSeconds: f)
    check(tally.stalls[FrameArea.mixer.rawValue] == 1 && tally.longestMs[FrameArea.mixer.rawValue] == 78, "first real stall still recorded at \(hz)")
    check(pressure.active(moving: .mixer, now: 11.1) && MeterPace.slows(.mixer, mixerUnderPressure: true), "temporary presentation pressure \(hz)")
    check(!pressure.active(moving: .tracks, now: 11.1) && !pressure.active(moving: nil, now: 11.1), "pressure confined to mixer")
    pressure.observe(moving: .mixer, now: 11.25, gap: 0.060, frameSeconds: f)
    check(pressure.active(moving: .mixer, now: 11.4), "further real stall extends recovery")
    check(!pressure.active(moving: .mixer, now: 11.61), "recovery expires")
    check(tally.stalls[FrameArea.mixer.rawValue] == 1, "pressure does not mutate actual tally")
    var unrelated = MixerScrollPressure()
    unrelated.observe(moving: .tracks, now: 11, gap: 1, frameSeconds: f)
    check(!unrelated.active(moving: .mixer, now: 11.1), "other area cannot pressure mixer")
    unrelated.observe(moving: .mixer, now: 11, gap: .nan, frameSeconds: f)
    check(!unrelated.active(moving: .mixer, now: 11.1), "nonfinite observation ignored")
}
print("Native UI diagnostic: \(checks - failures.count) passed, \(failures.count) failed")
for f in failures.prefix(30) { print("FAIL " + f) }
if !failures.isEmpty { exit(1) }
