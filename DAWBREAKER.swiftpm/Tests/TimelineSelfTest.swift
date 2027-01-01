// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Self-test: the Tracks area's timeline (Model/Timeline.swift), R TIMELINE
//
// Pure: no Session, no views. Also run on Linux by tools/timeline/check.sh.
//   BeatMap   one beat ↔ x mapping for the ruler, grid, regions and playhead; lines exactly on beats
//   ZoomLock  a pinch keeps the beat under the fingers under them, zooming in and out, near bar 1 too
//   ScrubRule the dragged playhead is exactly at the finger, never snapped, never jumping on release

enum TimelineSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        for ppb in [2.0, 13, 56, 333, 2000] {
            for start in [0.0, 0.25, 25, 314, 4000] {
                let page = BeatMap(startBeat: floor(start * ppb / 512) * 512 / ppb, pointsPerBeat: ppb)
                for bleed in [CGFloat(0), 80, 200, 600, 1024] {
                    let drawing = ArrangementBackdropGeometry.drawingMap(page, leading: bleed)
                    for beat in [0.0, 0.5, 1, 4, 64, 4096] {
                        let x = drawing.x(beat)
                        check(abs(x - bleed - page.x(beat)) < 1e-8, "R FROST: covered drawing retains the same song position")
                        check(abs(ArrangementBackdropGeometry.pageX(x, drawingStart: drawing.startBeat, pageStart: page.startBeat, pointsPerBeat: ppb) - page.x(beat)) < 1e-8, "R FROST: expanded lane gestures retain page coordinates")
                    }
                }
            }
        }

        // R EDGE SCROLL: a drag-select at an edge of the Tracks area or the piano roll scrolls
        // that way (Model/EdgeScroll.swift), faster the further past, only towards the edge
        // the drag is heading for, and never in the middle of the view.
        do {
            let view = CGRect(x: 0, y: 0, width: 1000, height: 600)
            let mid = EdgeScroll.step(finger: CGPoint(x: 500, y: 300), heading: CGSize(width: 50, height: 50), view: view, dt: 1)
            check(mid == .zero, "R EDGE SCROLL: a finger in the middle of the view must not scroll it")
            let right = EdgeScroll.step(finger: CGPoint(x: 995, y: 300), heading: CGSize(width: 300, height: 0), view: view, dt: 1)
            let farRight = EdgeScroll.step(finger: CGPoint(x: 1150, y: 300), heading: CGSize(width: 450, height: 0), view: view, dt: 1)
            check(right.width > 0 && right.height == 0 && farRight.width > right.width,
                  "R EDGE SCROLL: at the right edge it scrolls right, faster further past the edge")
            let left = EdgeScroll.step(finger: CGPoint(x: -40, y: 300), heading: CGSize(width: -200, height: 0), view: view, dt: 1)
            let up = EdgeScroll.step(finger: CGPoint(x: 500, y: 3), heading: CGSize(width: 0, height: -120), view: view, dt: 1)
            let down = EdgeScroll.step(finger: CGPoint(x: 500, y: 640), heading: CGSize(width: 0, height: 120), view: view, dt: 1)
            check(left.width < 0 && up.height < 0 && down.height > 0,
                  "R EDGE SCROLL: left, up and down edges scroll that way")
            let corner = EdgeScroll.step(finger: CGPoint(x: 1010, y: 610), heading: CGSize(width: 80, height: 80), view: view, dt: 1)
            check(corner.width > 0 && corner.height > 0, "R EDGE SCROLL: a corner scrolls both ways at once")
            let away = EdgeScroll.step(finger: CGPoint(x: 990, y: 300), heading: CGSize(width: -60, height: 0), view: view, dt: 1)
            check(away == .zero, "R EDGE SCROLL: a box started at an edge and dragged away from it must not scroll that edge")
            let cap = EdgeScroll.speed(5000, heading: 1, lo: 0, hi: 1000)
            check(cap == EdgeScroll.fastest && EdgeScroll.speed(1000 - EdgeScroll.zone + 0.01, heading: 1, lo: 0, hi: 1000) < 2 * EdgeScroll.slowest,
                  "R EDGE SCROLL: speed starts slow at the zone and tops out at the fastest")
            check(EdgeScroll.speed(5, heading: -1, lo: 0, hi: 0) == 0, "R EDGE SCROLL: an unlaid view never scrolls")
            let half = EdgeScroll.step(finger: CGPoint(x: 1100, y: 0), heading: CGSize(width: 1, height: 0), view: view, dt: 0.5)
            let whole = EdgeScroll.step(finger: CGPoint(x: 1100, y: 0), heading: CGSize(width: 1, height: 0), view: view, dt: 1)
            check(abs(Double(whole.width) - 2 * Double(half.width)) < 1e-9, "R EDGE SCROLL: distance is speed × frame time")
        }
        // R ROLL MOVE SCROLL: notes dragged to an edge of the piano roll keep following a still
        // finger while the roll scrolls under it, sideways and up / down (NoteMoveScroll).
        do {
            let still = NoteMoveScroll.translation(drag: CGSize(width: 300, height: -40), scrolledBeats: 0, scrolledRows: 0,
                                                   pointsPerBeat: 40, rowHeight: 16)
            let right = NoteMoveScroll.translation(drag: CGSize(width: 300, height: 0), scrolledBeats: 2, scrolledRows: 0,
                                                   pointsPerBeat: 40, rowHeight: 16)
            let up = NoteMoveScroll.translation(drag: CGSize(width: 0, height: -40), scrolledBeats: 0, scrolledRows: 3,
                                                pointsPerBeat: 40, rowHeight: 16)
            let left = NoteMoveScroll.translation(drag: CGSize(width: -100, height: 0), scrolledBeats: -1.5, scrolledRows: 0,
                                                  pointsPerBeat: 40, rowHeight: 16)
            let down = NoteMoveScroll.translation(drag: CGSize(width: 0, height: 40), scrolledBeats: 0, scrolledRows: -2,
                                                  pointsPerBeat: 40, rowHeight: 16)
            check(still == CGSize(width: 300, height: -40), "R ROLL MOVE SCROLL: no scroll = the finger's own travel")
            check(right.width == 380 && left.width == -160, "R ROLL MOVE SCROLL: scrolled right / left carries the notes later / earlier")
            check(up.height == -88 && down.height == 72, "R ROLL MOVE SCROLL: scrolled up / down carries the notes higher / lower")
        }
        // R LANE SELECT: the Tracks area's drag-select keeps its start in song terms, so the box
        // grows to the song point under a still finger while the lanes scroll.
        do {
            var s = LaneSelect(kind: .box, lane: nil, start: CGPoint(x: 96, y: 100),
                               finger: CGPoint(x: 960, y: 400), beats: 4, y: 0, pointsPerBeat: 24, pressAt: 1)
            let before = s.end(beats: 4, y: 0, pointsPerBeat: 24)
            let after = s.end(beats: 12, y: 200, pointsPerBeat: 24)
            check(before.beat == 44 && before.y == 400 && after.beat == 52 && after.y == 600,
                  "R LANE SELECT: the box's end follows the scroll under a finger that holds still")
            check(s.heading == CGSize(width: 864, height: 300),
                  "R LANE SELECT: physical heading is independent of scrolling underneath")
            check(s.startBeat == 8 && s.startY == 100, "R LANE SELECT: selection has a fixed song anchor")
            var atEdge = LaneSelect(kind: .box, lane: nil, start: CGPoint(x: 970, y: 390),
                                    finger: CGPoint(x: 970, y: 390), beats: 56, y: 1200, pointsPerBeat: 80, pressAt: 2)
            let resize = CGRect(x: 0, y: 0, width: 980, height: 400)
            check(!EdgeScroll.atEdge(finger: atEdge.finger, heading: atEdge.heading, view: resize),
                  "R LANE SELECT: a stationary finger near an edge cannot start scrolling because the page changed")
            atEdge.finger.x = 960
            atEdge.finger.y = 385
            check(!EdgeScroll.atEdge(finger: atEdge.finger, heading: atEdge.heading, view: resize),
                  "R LANE SELECT: moving away from an edge must keep the viewport still")
            atEdge.finger.x = 979
            atEdge.finger.y = 399
            check(EdgeScroll.atEdge(finger: atEdge.finger, heading: atEdge.heading, view: resize),
                  "R LANE SELECT: intentional edge scroll still works in both directions")
            s.finger = CGPoint(x: -30, y: 10)
            check(s.end(beats: 0, y: 0, pointsPerBeat: 24).beat == 0, "R LANE SELECT: never before bar 1")
        }
        // R CLIP EDGE DRAG: a clip moved or copied past an edge of the lanes stays under the
        // finger while they scroll: it moves by the scroll as well as by the finger.
        do {
            var d = ClipEdgeDrag(finger: CGPoint(x: 240, y: 50), beats: 8, y: 100, pointsPerBeat: 24)
            check(d.startBeat == 18 && d.startY == 150, "R CLIP EDGE DRAG: the grab is kept as the song point under the finger")
            let still = d.moved(beats: 8, y: 100, pointsPerBeat: 24)
            check(still.beats == 0 && still.y == 0, "R CLIP EDGE DRAG: no move, no scroll: the clip stays put")
            d.finger = CGPoint(x: 1010, y: 50)
            let atEdge = d.moved(beats: 8, y: 100, pointsPerBeat: 24)
            let scrolled = d.moved(beats: 20, y: 100, pointsPerBeat: 24)
            check(abs(scrolled.beats - atEdge.beats - 12) < 1e-9, "R CLIP EDGE DRAG: a still finger at the edge carries the clip on with the scroll")
            d.finger = CGPoint(x: -60, y: -20)
            let back = d.moved(beats: 2, y: 40, pointsPerBeat: 24)
            check(abs(back.beats - (-18.5)) < 1e-9 && back.y == -130, "R CLIP EDGE DRAG: past the headers and the ruler it follows back and up")
            let h = d.heading(beats: 8, y: 100, pointsPerBeat: 24)
            check(h.width < 0 && h.height < 0, "R CLIP EDGE DRAG: heading points the way the finger went")
            let scroll = EdgeScroll.step(finger: d.finger, heading: h, view: CGRect(x: 0, y: 0, width: 1000, height: 600), dt: 1)
            check(scroll.width < 0 && scroll.height < 0, "R CLIP EDGE DRAG: past the headers and the ruler the lanes scroll left and up")
        }
        // R PINCH LIFT: a finger pinch ended by lifting one finger, then the other. The pinch
        // recognizer then reports one touch, and finally none: that last report must still end
        // the touch, or the trackpad pinch (which stands aside while fingers are down) stays off.
        do {
            let pair = [CGPoint(x: 100, y: 200), CGPoint(x: 200, y: 200)]
            let wide = [CGPoint(x: 60, y: 200), CGPoint(x: 240, y: 200)]
            var s = TwoFingerSession()
            var all = s.report(.tracker, count: 2, points: pair)
            all += s.pinch(touches: 2, began: true, live: true, scale: 1, points: { wide }) ?? []
            all += s.report(.tracker, count: 1, points: [])
            all += s.pinch(touches: 1, began: false, live: true, scale: 1.6, points: { [] }) ?? []
            all += s.report(.tracker, count: 0, points: [])
            let lift = s.pinch(touches: 0, began: false, live: false, scale: 1.6, points: { [] })
            check(all.first == .fingers(true) && lift == [.fingers(false)] && !s.twoDown,
                  "R PINCH LIFT: a pinch ended one finger at a time must end the touch (trackpad pinch back on)")
            check(s.pinch(touches: 0, began: true, live: true, scale: 1, points: { [] }) == nil && !s.twoDown,
                  "R PINCH LIFT: a trackpad pinch (no touches) is never taken for the fingers' pinch")
        }
        // R METER PACE: meters redraw at most 60 a second, 30 while a scroll moves (the mixer's
        // own scroll keeps the full pace), spread over frames.
        do {
            check(MeterPace.every(clockHz: 120, scrolling: false) == 2 && MeterPace.every(clockHz: 120, scrolling: true) == 4
                  && MeterPace.every(clockHz: 60, scrolling: false) == 1 && MeterPace.every(clockHz: 60, scrolling: true) == 2
                  && MeterPace.every(clockHz: 30, scrolling: true) == 1,
                  "R METER PACE: 120 Hz clock shows meters every 2nd tick (4th while scrolling); 60 Hz every tick (2nd while scrolling)")
            check(!MeterPace.slows(.mixer) && !MeterPace.slows(nil) && MeterPace.slows(.tracks) && MeterPace.slows(.windows),
                  "R METER PACE: the mixer's meters keep the full pace on smooth mixer scrolling; other scrolls and window moves slow them")
            var pressure = MixerScrollPressure()
            pressure.observe(moving: .mixer, now: 10, gap: 1.0 / 60, frameSeconds: 1.0 / 120)
            check(!pressure.active(moving: .mixer, now: 10), "R MIXER PRESSURE: ordinary scrolling retains full-rate meters")
            pressure.observe(moving: .mixer, now: 10.1, gap: 0.078, frameSeconds: 1.0 / 120)
            check(pressure.active(moving: .mixer, now: 10.2)
                  && MeterPace.slows(.mixer, mixerUnderPressure: pressure.active(moving: .mixer, now: 10.2))
                  && !pressure.active(moving: nil, now: 10.2)
                  && !pressure.active(moving: .mixer, now: 10.5),
                  "R MIXER PRESSURE: real stall temporarily reduces meter redraws, preserves rest and recovers")
            var spread = true, each = true
            for every in 1...4 {
                var perFrame = [Int](repeating: 0, count: every)
                for phase in 0..<40 {
                    var shown = 0
                    for frame in 0..<(every * 10) where MeterPace.due(frame: frame, phase: phase, every: every) {
                        shown += 1; perFrame[frame % every] += 1
                    }
                    if shown != 10 { each = false }
                }
                if (perFrame.max() ?? 0) - (perFrame.min() ?? 0) > 10 { spread = false }
            }
            check(each, "R METER PACE: every meter redraws exactly once per pace period")
            check(spread, "R METER PACE: meters take turns, so each frame redraws about the same number")
            check(MeterPace.scrolling(now: 10.1, lastMove: 10) && !MeterPace.scrolling(now: 10.5, lastMove: 10)
                  && !MeterPace.scrolling(now: 9, lastMove: 10),
                  "R METER PACE: a scroll counts as moving for 0.2 s after its last step")
        }
        // R FRAME WATCH: each area's dropped frames, counted from the display clock's tick gaps.
        do {
            let f = 1.0 / 120
            check(FrameTally.missed(gap: f, frameSeconds: f) == 0 && FrameTally.missed(gap: f * 1.4, frameSeconds: f) == 0
                  && FrameTally.missed(gap: f * 2, frameSeconds: f) == 1 && FrameTally.missed(gap: f * 3.1, frameSeconds: f) == 2
                  && FrameTally.missed(gap: 5, frameSeconds: f) == 120 && FrameTally.missed(gap: 1, frameSeconds: 0) == 0,
                  "R FRAME WATCH: an on-time tick misses nothing, a late one misses the frames in its gap (at most 120)")
            var t = FrameTally()
            for _ in 0..<98 { t.add(.mixer, gap: f, frameSeconds: f) }
            t.add(.mixer, gap: f * 2, frameSeconds: f); t.add(.mixer, gap: f * 2, frameSeconds: f)
            for _ in 0..<50 { t.add(.tracks, gap: f, frameSeconds: f) }
            check(abs((t.dropShare(.mixer) ?? 0) - 2.0 / 102) < 1e-9 && t.dropShare(.tracks) == 0 && t.dropShare(.library) == nil
                  && t.ranked == [.mixer, .tracks],
                  "R FRAME WATCH: drop share = dropped / (shown + dropped); areas never moved are left out; worst first")
            var w = FrameTally()
            for _ in 0..<30 { w.add(.windows, gap: f, frameSeconds: f, kind: "folder") }
            for _ in 0..<20 { w.add(.windows, gap: f * 3, frameSeconds: f, kind: "dock") }
            for _ in 0..<2 { w.add(.windows, gap: f * 9, frameSeconds: f, kind: "menu") }   // 18 frames: too few to name
            check(w.worstKind()?.kind == "dock" && abs((w.worstKind()?.share ?? 0) - 40.0 / 60) < 1e-9
                  && w.shown[FrameArea.windows.rawValue] == 52 && FrameTally().worstKind() == nil,
                  "R FRAME WATCH: window moves are split by kind and the slowest kind with enough frames is named")
            var s = FrameTally()
            s.add(.mixer, gap: f, frameSeconds: f); s.add(.mixer, gap: 0.08, frameSeconds: f); s.add(.mixer, gap: 0.03, frameSeconds: f)
            check(s.stalls[FrameArea.mixer.rawValue] == 1 && abs(s.longestMs[FrameArea.mixer.rawValue] - 80) < 1e-6 && s.stalls[FrameArea.tracks.rawValue] == 0,
                  "R FRAME WATCH: a frame over 50 ms counts as a stall and the longest frame is kept, per area")
            s.add(.sequencer, gap: f, frameSeconds: f); s.add(.sequencer, gap: 0.06, frameSeconds: f)
            check(s.stalls[FrameArea.sequencer.rawValue] == 1 && s.stalls[FrameArea.mixer.rawValue] == 1
                  && FrameArea.sequencer.title == "Step Sequencer Scroll" && FrameArea.mixer.rawValue == 2 && FrameArea.windows.rawValue == 4,
                  "R FRAME WATCH: the Step Sequencer's scroll is its own area (R SEQ STALL), the older areas keep their places")
            let r = FreezeRecord(seconds: 14.24, doing: FreezeRule.doing(area: .mixer, kind: "", sinceMove: 0.1), playing: true, at: Date(timeIntervalSince1970: 0))
            check(FreezeRule.summary(r) == "14.2 s while Mixer Scroll, playing"
                  && FreezeRule.doing(area: .windows, kind: "folder", sinceMove: 0) == "Windows Opening / Closing (folder)"
                  && FreezeRule.doing(area: .mixer, kind: "", sinceMove: 5) == "nothing moving"
                  && (try? JSONDecoder().decode(FreezeRecord.self, from: JSONEncoder().encode(r))) == r,
                  "R FREEZE WATCH: a freeze names what moved just before it, and its record survives a relaunch")
            check(FrameTally.missed(gap: 1.0 / 60, frameSeconds: 1.0 / 60) == 0,
                  "R FRAME WATCH: a screen held at 60 Hz counts its on-time frames as shown, not dropped")
            ScrollMotion.moved(.pianoRoll)
            check(ScrollMotion.movingArea(now: ScrollMotion.lastMove + 0.1) == .pianoRoll
                  && ScrollMotion.movingArea(now: ScrollMotion.lastMove + 0.5) == nil,
                  "R FRAME WATCH: a scroll counts against its area while it moves, then nothing does")
        }
        // Lines sit exactly on whole multiples of their step, however far along and however fine.
        do {
            var exact = true, count = 0
            for (start, ppb) in [(0.0, 24.0), (0.37, 37.3), (9_999.9, 2000), (123.456, 611.7), (-3.2, 15)] {
                let m = BeatMap(startBeat: start, pointsPerBeat: ppb)
                for step in [16.0, 4, 1, 0.25, 1.0 / 128] {
                    let lines = m.lines(step: step, width: 1366)
                    count += lines.count
                    for b in lines {
                        let k = b / step
                        if abs(k - k.rounded()) > 1e-9 || b < 0 || m.x(b) < -1e-6 || m.x(b) > 1366 + 1e-6 { exact = false }
                    }
                }
            }
            check(exact && count > 0, "R TIMELINE: every grid / ruler line must be a whole multiple of its step and on screen")
            let m = BeatMap(startBeat: 0, pointsPerBeat: 30)
            let bars = m.lines(step: 4, width: 600)
            check(bars.first == 0 && bars.count == 6 && bars.map { m.x($0) } == [0, 120, 240, 360, 480, 600],
                  "R TIMELINE: bar lines at 30 pt a beat must be 120 pt apart from x 0 (got \(bars.map { m.x($0) }))")
            let neg = BeatMap(startBeat: -2, pointsPerBeat: 50)
            check(neg.lines(step: 1, width: 300).first == 0 && neg.x(0) == 100,
                  "R TIMELINE: before bar 1 no lines are drawn, and bar 1 sits where the map puts it")
            // A region drawn at its beat and the grid line on that beat share the exact x.
            let deep = BeatMap(startBeat: 5_000.123, pointsPerBeat: 1_777)
            let regionX = deep.x(5_000.5)
            check(deep.lines(step: 0.5, width: 2000).contains { deep.x($0) == regionX },
                  "R TIMELINE: a clip on a beat and the grid line on that beat must have the same x at any zoom")
            check(BeatMap.lands(12, on: 4) && !BeatMap.lands(13, on: 4) && BeatMap.lands(0.75, on: 0.25),
                  "R TIMELINE: bar / beat test")
            check(BeatMap.scrollAfterPan(start: 4, by: 10) == 0 && BeatMap.scrollAfterPan(start: 4, by: -2) == 6,
                  "R TIMELINE: a hand scroll stops at the song start")
        }

        // Pinch zoom: the beat under the fingers stays under the fingers for the whole pinch.
        do {
            var lock = ZoomLock()
            var m = BeatMap(startBeat: 400, pointsPerBeat: 24)   // far from bar 1
            let fingers = 420.0
            let held = m.beat(at: CGFloat(fingers))
            var worst = 0.0
            for s in [1.03, 1.05, 1.1, 1.2, 1.4, 0.9, 0.7, 0.5, 0.3, 0.2, 1.7, 2.5, 3, 3, 3, 3, 3, 3] {
                m = lock.step(m, scale: s, at: fingers, width: 1200)
                worst = max(worst, abs(Double(m.x(held)) - fingers))
            }
            check(worst < 1e-6, "R TIMELINE: a pinch in and out must keep the beat under the fingers under them (off by \(worst) pt)")
            check(m.pointsPerBeat == ZoomLock.maxPointsPerBeat, "R TIMELINE: zoom stops at the closest zoom")
            lock.end()
            check(!lock.active, "R TIMELINE: lifting the fingers ends the pinch")

            // Near bar 1: zooming out never pulls the grid right (no space before bar 1); bar 1
            // stays on the left edge.
            var start = ZoomLock()
            var z = BeatMap(startBeat: 0, pointsPerBeat: 120)
            for _ in 0..<6 { z = start.step(z, scale: 0.8, at: 600, width: 1200) }
            check(z.startBeat == 0 && z.x(0) == 0,
                  "R TIMELINE: zooming out near the song start must keep bar 1 on the left edge (start \(z.startBeat))")
            // The fingers move during the pinch: the held beat follows them.
            var move = ZoomLock()
            var f = BeatMap(startBeat: 2, pointsPerBeat: 40)
            let under = f.beat(at: 300)
            f = move.step(f, scale: 1.1, at: 300, width: 1000)
            f = move.step(f, scale: 1.1, at: 340, width: 1000)
            check(abs(Double(f.x(under)) - 340) < 1e-6, "R TIMELINE: the clip under the fingers must move with the fingers while pinching")
            // Zoom keys / ⌥-scroll: one step around the anchor.
            let k = ZoomLock.once(BeatMap(startBeat: 4, pointsPerBeat: 30), scale: 1.25, at: 500, width: 1000)
            check(abs(Double(k.x(4 + 500.0 / 30)) - 500) < 1e-6 && k.pointsPerBeat == 37.5,
                  "R TIMELINE: a zoom key step keeps the beat at its anchor")
            // Trackpad steps use the fractional beat currently under the moving cursor.
            var pointerMap = BeatMap(startBeat: 40, pointsPerBeat: 31)
            for (x, factor) in [(17.25, 1.2), (420.5, 0.94), (199.75, 1.1)] {
                let beat = pointerMap.beat(at: CGFloat(x))
                pointerMap = ZoomLock.once(pointerMap, scale: factor, at: x, width: 800)
                let page = ArrangePage(beats: pointerMap.startBeat, y: 0, pointsPerBeat: pointerMap.pointsPerBeat)
                let laneX = Double(page.map.x(beat)) - page.shiftX(beats: pointerMap.startBeat)
                check(abs(laneX - x) < 1e-6 && abs(Double(pointerMap.x(beat)) - x) < 1e-6,
                      "R TIMELINE: clip and ruler agree at each moving fractional cursor anchor")
            }
            let atEnd = BeatMap(startBeat: 98, pointsPerBeat: 20)
            check(atEnd.boundedStart(songEnd: 100, width: 800) == 60,
                  "R TIMELINE: zoom bounds use the destination scale")
            // Zooming in from the start keeps the view at or after bar 1.
            let fromStart = ZoomLock.once(BeatMap(startBeat: 0, pointsPerBeat: 10), scale: 4, at: 2, width: 1000)
            check(fromStart.startBeat >= 0, "R TIMELINE: the view never starts before bar 1")
        }

        // Scrubbing the playhead.
        do {
            let m = BeatMap(startBeat: 0, pointsPerBeat: 48)
            var beats: [Double] = []
            for px in stride(from: CGFloat(100), through: 160, by: 1) { beats.append(ScrubRule.beat(fingerX: px, grabOffset: 3, map: m)) }
            let steps = zip(beats.dropFirst(), beats).map { $0 - $1 }
            check(steps.allSatisfy { abs($0 - 1.0 / 48) < 1e-12 } && abs(beats[0] - 97.0 / 48) < 1e-12,
                  "R SCRUB: the dragged playhead must follow every point the finger moves (no snapping, no jumps)")
            check(ScrubRule.beat(fingerX: -40, grabOffset: 0, map: m) == 0, "R SCRUB: never before the song start")
            check(ScrubRule.shown(dragging: 7.5, released: nil, releasedAt: 0, now: 0, engine: 2) == 7.5,
                  "R SCRUB: while dragging the playhead is drawn at the finger, not the engine")
            check(ScrubRule.shown(dragging: nil, released: 7.5, releasedAt: 10, now: 10.1, engine: 2) == 7.5
                  && ScrubRule.shown(dragging: nil, released: 7.5, releasedAt: 10, now: 10.1, engine: 7.5001) == 7.5001
                  && ScrubRule.shown(dragging: nil, released: 7.5, releasedAt: 10, now: 11, engine: 2) == 2,
                  "R SCRUB: after the release the playhead waits for the engine, then follows it")
        }

        // A clip drag while the view is scrolled by hand (a trackpad two-finger scroll reaching
        // the clip's drag) is that scroll: the edit is taken back.
        do {
            check(ScrollEditRule.editStands(handMovesAtStart: 4, now: 4), "R SCROLL EDIT: a drag with the view held still is an edit")
            check(!ScrollEditRule.editStands(handMovesAtStart: 4, now: 5), "R SCROLL EDIT: a drag during a hand scroll / zoom must never move or trim a clip")
        }

        // Click and drag (trackpad, mouse), press and drag (Pencil), touch, hold, then drag (finger).
        do {
            check(!EditDragRule.mayStart(kind: nil, heldFor: 5, swiped: false), "R DRAG START: nothing pressed (a trackpad scroll) never drags a clip")
            check(EditDragRule.mayStart(kind: .pointer, heldFor: 0, swiped: false), "R DRAG START: a click and drag drags at once")
            check(EditDragRule.mayStart(kind: .pencil, heldFor: 0, swiped: false), "R DRAG START: Pencil press and drag drags at once")
            check(!EditDragRule.mayStart(kind: .finger, heldFor: 0.1, swiped: false), "R DRAG START: a finger must hold before it drags a clip")
            check(EditDragRule.mayStart(kind: .finger, heldFor: 0.3, swiped: false), "R DRAG START: a finger held a moment then moved drags the clip")
            check(!EditDragRule.mayStart(kind: .finger, heldFor: 2, swiped: true), "R DRAG START: a finger swipe never turns into a clip drag later")
            check(EditDragRule.isSwipe(heldFor: 0.1, moved: 20) && !EditDragRule.isSwipe(heldFor: 0.1, moved: 4)
                  && !EditDragRule.isSwipe(heldFor: 0.4, moved: 40), "R DRAG START: only a move past the slop before the hold is a swipe")
            check(EditDragRule.fingerHoldSeconds < 0.5, "R DRAG START: the hold to drag a clip stays short")
            check(!EditDragRule.mayStart(kind: .finger, heldFor: 3, swiped: false, multiTouched: true),
                  "R DRAG START: a two-finger scroll whose first finger lifts first never drags the clip under the other")
            check(!EditDragRule.mayStart(kind: .pointer, heldFor: 0, swiped: false, sinceHandScroll: 0.1)
                  && !EditDragRule.mayStart(kind: .finger, heldFor: 1, swiped: false, sinceHandScroll: 0.2),
                  "R DRAG START: no clip drag starts while a scroll or its glide is still moving the view")
            check(EditDragRule.mayStart(kind: .pointer, heldFor: 0, swiped: false, sinceHandScroll: 1),
                  "R DRAG START: a click and drag works again once the scroll has stopped")
            check(EditDragRule.takeBack(multiTouched: true, touches: 1) && EditDragRule.takeBack(multiTouched: false, touches: 2)
                  && !EditDragRule.takeBack(multiTouched: false, touches: 1),
                  "R DRAG START: a clip drag is taken back when a second finger joins, even after it lifts")
        }

        // Zoomed in close only the part of a clip on screen is drawn (never a view many screens wide).
        do {
            let zoomed = BeatMap(startBeat: 10, pointsPerBeat: 2000)
            let left = Double(zoomed.x(0)), width = Double(zoomed.width(16))           // a 4-bar clip from bar 1
            let s = ClipSlice.visible(left: left, width: width, laneWidth: 1200)
            check(s.hi - s.lo <= 1200 + 2 * ClipSlice.margin + 1e-9 && s.lo > 0 && s.hi < width,
                  "R CLIP SLICE: a clip many screens wide is drawn only over the screen and its margins")
            check(abs((left + s.lo) - (-ClipSlice.margin)) < 1e-9,
                  "R CLIP SLICE: the drawn part starts one margin left of the lane, so the clip stays on its bars")
            let small = ClipSlice.visible(left: 100, width: 300, laneWidth: 1200)
            check(small.lo == 0 && small.hi == 300, "R CLIP SLICE: a clip that fits on screen is drawn whole")
            let gone = ClipSlice.visible(left: 5000, width: 300, laneWidth: 1200)
            check(gone.hi <= gone.lo, "R CLIP SLICE: a clip off screen draws nothing")
        }

        // Scrolling by pages (ArrangePage): the lanes are drawn from the page start and moved by
        // the rest; every beat lands on the same screen x as the live map puts it; the drawn
        // lanes always cover the screen; the page changes only every `quantum` points.
        do {
            var exact = true, covered = true, inPage = true
            for (beats, ppb) in [(0.0, 24.0), (3.7, 24), (1234.567, 61.3), (17.2, 2000), (0.001, 4)] {
                let page = ArrangePage(beats: beats, y: 0, pointsPerBeat: ppb)
                let live = BeatMap(startBeat: beats, pointsPerBeat: ppb)
                let shift = page.shiftX(beats: beats)
                if shift < 0 || shift >= ArrangePage.quantum + 1e-6 { inPage = false }
                for b in [beats, beats + 1, beats + 13.25, page.anchorBeat] {
                    if abs(Double(page.map.x(b)) - shift - Double(live.x(b))) > 1e-6 { exact = false }
                }
                let screen = 1180.0
                if shift + screen > ArrangePage.laneWidth(screen: screen) + 1e-9 { covered = false }
            }
            check(exact, "R SMOOTH SCROLL: a beat drawn on a page and moved by the shift lands where the live scroll puts it")
            check(inPage, "R SMOOTH SCROLL: the shift inside a page is never negative and never a whole page")
            check(covered, "R SMOOTH SCROLL: the drawn lanes reach the screen's right edge at every shift")
            var flips = 0
            var last = ArrangePage(beats: 0, y: 0, pointsPerBeat: 24)
            for step in 1...2400 {                   // 2,400 one-point scroll steps
                let p = ArrangePage(beats: Double(step) / 24, y: Double(step) * 0.5, pointsPerBeat: 24)
                if p != last { flips += 1; last = p }
            }
            check(flips <= 2400 / Int(ArrangePage.quantum) + 2400 / 2 / Int(ArrangePage.quantum) + 2,
                  "R SMOOTH SCROLL: lanes and headers are rebuilt about once a page, not on every scroll step (\(flips) for 2,400 steps)")
            let up = ArrangePage(beats: 0, y: 700, pointsPerBeat: 24)
            check(up.anchorY == ArrangePage.quantum && up.shiftY(y: 700) == 700 - ArrangePage.quantum,
                  "R SMOOTH SCROLL: the up / down scroll pages the same way")
            check(ArrangePage(beats: 5, y: 0, pointsPerBeat: 24) != ArrangePage(beats: 5, y: 0, pointsPerBeat: 30),
                  "R SMOOTH SCROLL: a zoom step always redraws the lanes")
            check(ArrangePage(beats: -4, y: -9, pointsPerBeat: 24).anchorBeat == 0,
                  "R SMOOTH SCROLL: never a page before bar 1")
        }

        // Vertical zoom resizes the one height every track shares; headers shrink to fit their rows.
        do {
            check(LaneHeights.zoomed(80, by: 1.25) == 100, "R LANE HEIGHTS: a vertical zoom scales the shared track height")
            check(LaneHeights.zoomed(104, by: 10) == LaneHeights.maxHeight && LaneHeights.zoomed(104, by: 0.1) == LaneHeights.minHeight,
                  "R LANE HEIGHTS: zooming stops at the limits")
            check(LaneHeights.zoomed(90, by: .nan) == 90 && LaneHeights.zoomed(90, by: 0) == 90, "R LANE HEIGHTS: a bad factor changes nothing")
            check(LaneHeights.shared([60, 104, 60, 80]) == 60 && LaneHeights.shared([80, 104]) == 80 && LaneHeights.shared([]) == LaneHeights.standard
                  && LaneHeights.shared([500]) == LaneHeights.maxHeight,
                  "R LANE HEIGHTS: a song saved with mixed heights opens at the height most of its tracks had")
            check(HeaderFit.scale(rowHeight: 120, design: 84) == 1 && abs(HeaderFit.scale(rowHeight: 42, design: 84) - 0.5) < 1e-9,
                  "R LANE HEIGHTS: a header shorter than its controls scales them down to fit")
        }
    }
}
