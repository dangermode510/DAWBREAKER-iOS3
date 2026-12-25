// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the mixer as plain values (Model/MixerModel.swift)
//
// R MIXER: a strip redraws only when its own state changes (selecting another track redraws the
// two strips whose selection changed, a rename redraws one, the same project redraws none, a
// reorder redraws none); the layout's slot rows, track count and what each kind of strip has;
// which strips are on screen for a scroll position (meters run only there). R MIXER WARM / R MIXER
// SCROLL: strips built ahead of time, and a scroll changing only the strips at the screen's edges.
// Pure enough to run on Linux: tools/mixer/check.sh (which also times it).
// The same rules through a Session: Tests/MixerSessionSelfTest.swift.

enum MixerSelfTest {
    /// A plain strip for the checks (and for tools/mixer/check.sh's timing).
    static func strip(_ name: String, kind: TrackKind = .audio, stack: TrackStackKind? = nil,
                      audioFX: Int = 0, midiFX: Int = 0, sends: [Int] = [3]) -> MixerStripState {
        let slot = { (n: Int) in (0..<n).map { PluginSlotItem(id: UUID(), name: "FX \($0)", bypassed: false) } }
        return MixerStripState(
            id: UUID(), kind: kind, name: name, color: .blue, icon: "waveform",
            stackKind: stack, stackCollapsed: false, stackTrackCount: stack == nil ? 0 : 2,
            busIndex: kind == .bus && stack == nil ? 0 : nil, returnPlugin: nil,
            sends: sends.map { MixerSend(bus: $0, mode: .postPan) },
            automationMode: .read, mute: false, solo: false, armed: false, testSignalOn: false,
            monitorKey: .off, monitorHold: nil, rackCount: 0, midiCount: midiFX,
            midiFX: slot(midiFX), instrument: nil, audioFX: slot(audioFX),
            selected: false, rackOpen: false, clip: nil)
    }

    static func run(_ check: (Bool, String) -> Void) {
        let a = strip("A"), b = strip("B", kind: .midi, midiFX: 2), c = strip("C", audioFX: 3)
        let sum = strip("SUM 1", kind: .bus, stack: .summing), sub = strip("SUB 1", kind: .bus, stack: .folder, audioFX: 7)
        let ret = strip("BUS 1", kind: .bus, audioFX: 1)
        let before = [a, b, c, sum, sub, ret]

        // Redraws.
        check(MixerModel.redrawn(from: before, to: before) == 0, "R MIXER: the same project must redraw no strip")
        var picked = before
        picked[0].selected = false; picked[2].selected = true
        var was = before
        was[0].selected = true
        check(MixerModel.redrawn(from: was, to: picked) == 2, "R MIXER: selecting another track must redraw only the two strips whose selection changed")
        var renamed = before
        renamed[1].name = "BASS"
        check(MixerModel.redrawn(from: before, to: renamed) == 1, "R MIXER: renaming a track must redraw only its strip")
        check(MixerModel.redrawn(from: before, to: before.reversed()) == 0, "R MIXER: moving strips must not redraw them")
        check(MixerModel.redrawn(from: before, to: before + [strip("D")]) == 1, "R MIXER: a new track must draw only its own strip")
        var muted = before
        muted[5].mute = true
        check(MixerModel.redrawn(from: before, to: muted) == 1, "R MIXER: muting a return must redraw only that strip")

        // Layout.
        let layout = MixerModel.layout(strips: before, folderRows: [])
        check(layout.trackCount == 5, "R MIXER: stack mains sit among the tracks; the track count stops at the first aux return (got \(layout.trackCount))")
        check(layout.slotRows == PluginSlotRows(midi: 3, audio: 4),
              "R MIXER: every strip must get the most slots any plug-in strip needs, plus the + row (got \(layout.slotRows))")
        check(MixerModel.layout(strips: [sum, ret], folderRows: []).slotRows.midi == nil, "R MIXER: a mixer of returns has no MIDI FX rows")
        check(MixerModel.layout(strips: [], folderRows: []).trackCount == 0, "R MIXER: an empty mixer has no tracks")

        // R MIXER ALIGN: mixed track/stack/return rows reserve preview and send
        // space uniformly. Pure return rows need no otherwise empty clip section.
        check(layout.hasClipRow, "R MIXER ALIGN: clips reserve a row even alongside stack mains and returns")
        check(!MixerModel.layout(strips: [sum, ret], folderRows: []).hasClipRow
              && !MixerModel.layout(strips: [], folderRows: []).hasClipRow,
              "R MIXER ALIGN: no clip row when every channel lacks clips")
        let key = MixerStripMetrics.automationWidth(stripWidth: MixerStripMetrics.width, inset: MixerStripMetrics.sideInset)
        check(key == 96 && key + 2 * (MixerStripMetrics.sideInset + 4) <= MixerStripMetrics.width,
              "R MIXER ALIGN: automation face and bevel fit inside track width")
        check(MixerStripMetrics.automationWidth(stripWidth: 128, inset: 10) == 96
              && MixerStripMetrics.automationWidth(stripWidth: 86, inset: 5) == 68,
              "R MIXER ALIGN: VCA and narrower strip stay safely inset")
        check(MixerStripMetrics.sendSectionHeight == 62 && MixerStripMetrics.panHeight == 48,
              "R MIXER ALIGN: fixed send and pan rows match the populated controls")
        let switchTouch = MixerStripMetrics.switchTouchWidth
        check(switchTouch >= 23 && abs(4 * switchTouch + 2 * MixerStripMetrics.sideInset - MixerStripMetrics.width) < 1e-6,
              "R MIXER TOUCH: four switch hit cells fill only their own strip; no overlap")

        // What each kind of strip has.
        check(a.hasSends && a.hasMonitorKey && a.hasRecordKey && a.hasClipTile && a.canHostPlugins, "R MIXER: an audio strip has sends, I, R, a clip tile and plug-ins")
        check(!b.hasMonitorKey && b.hasRecordKey && b.supportsInstrument, "R MIXER: a MIDI strip has R and an instrument but no I key")
        check(sum.hasSends && !sum.hasClipTile && !sum.hasRecordKey, "R MIXER: a Summing Stack's main has sends but no clip tile or R key")
        // R AUDIO TRACK: an audio strip holds Audio FX only; its Input slot sits where an Instrument slot would.
        var vox = strip("VOX"); vox.input = .left
        let inputRows = MixerModel.layout(strips: [vox, ret], folderRows: []).slotRows
        check(!vox.supportsInstrument && inputRows.midi == nil && inputRows.input && inputRows.sourceRow,
              "R AUDIO TRACK: an audio strip has no MIDI FX or instrument, and every strip gets its Input row")
        let pm = PluginSlotMetrics.standard
        check(pm.totalHeight(inputRows) == pm.sectionHeight(rows: inputRows.audio) + pm.sourceRowHeight + pm.sectionGap
              && pm.totalHeight(PluginSlotRows(midi: 2, audio: 3)) == pm.sectionHeight(rows: 3) + pm.sectionHeight(rows: 2) + pm.sourceRowHeight + 2 * pm.sectionGap,
              "R AUDIO TRACK: the slot stack is MIDI FX, the Instrument / Input row, then Audio FX")
        check(!sub.canHostPlugins && !sub.hasSends, "R MIXER: a Folder Stack's main hosts no plug-ins and has no sends")
        check(ret.hasSends && ret.isReturn && !sum.isReturn && !ret.hasClipTile, "R MIXER: an aux return has sends (an aux can feed another) but no clip tile")
        check(a.send(0)?.bus == 3 && a.send(1) == nil, "R MIXER: a strip's send row shows the aux its send slot feeds (any aux), an empty row none")

        // Which strips are on screen.
        check(MixerViewport.visible(minX: 0, width: 500, lead: 6, pitch: 100, count: 50) == 0...6,
              "R MIXER: at the left edge the strips on screen plus one are live")
        check(MixerViewport.visible(minX: 1000, width: 500, lead: 6, pitch: 100, count: 50) == 8...16,
              "R MIXER: scrolled, only the strips on screen plus one each side are live")
        check(MixerViewport.visible(minX: 4800, width: 500, lead: 6, pitch: 100, count: 50) == 46...49,
              "R MIXER: at the right edge the range stops at the last strip")
        check(MixerViewport.visible(minX: 10_000, width: 500, lead: 6, pitch: 100, count: 50) == nil, "R MIXER: scrolled past every strip, none is live")
        check(MixerViewport.visible(minX: 0, width: 500, lead: 6, pitch: 100, count: 0) == nil
              && MixerViewport.visible(minX: 0, width: 0, lead: 6, pitch: 100, count: 9) == nil
              && MixerViewport.visible(minX: .nan, width: 500, lead: 6, pitch: 100, count: 9) == nil,
              "R MIXER: no strips, no width or no scroll position means no live strips")

        // R MIXER WARM: a 100-track mixer builds every strip ahead of time, nearest the screen first.
        check(MixerWarm.eager(count: 12) && MixerWarm.eager(count: 108) && MixerWarm.eager(count: MixerWarm.eagerLimit)
              && !MixerWarm.eager(count: MixerWarm.eagerLimit + 1),
              "R MIXER WARM: up to \(MixerWarm.eagerLimit) strips (100 tracks and their returns) are built ahead of time, bigger mixers stay lazy")
        check(MixerWarm.firstBuilt(viewportWidth: 1000, stripWidth: 164, count: 20) == 9
              && MixerWarm.firstBuilt(viewportWidth: 1000, stripWidth: 164, count: 4) == 4
              && MixerWarm.firstBuilt(viewportWidth: 0, stripWidth: 164, count: 4) == 2
              && MixerWarm.firstBuilt(viewportWidth: 1000, stripWidth: 0, count: 7) == 7,
              "R MIXER WARM: the strips on screen (plus one either side) are built at once, never more than there are")
        check(MixerWarm.stepSeconds * Double(MixerWarm.eagerLimit) < 3.5 && MixerWarm.startDelaySeconds < 1,
              "R MIXER WARM: a full mixer is warm within about three and a half seconds of opening")
        check(MixerWarm.next(built: [true, false, true, false, false], around: 2) == 1
              && MixerWarm.next(built: [true, true, true, false], around: 0) == 3
              && MixerWarm.next(built: [false, true], around: 9) == 0
              && MixerWarm.next(built: [true, true], around: 1) == nil && MixerWarm.next(built: [], around: 0) == nil,
              "R MIXER WARM: the next strip built is the unbuilt one nearest the screen; none once all are built")

        // R MIXER SCROLL: a scroll changes only the strips at the screen's edges and never leaves
        // an empty place on screen.
        do {
            var plan = MixerScrollPlan()
            _ = plan.configure(built: Array(repeating: false, count: 50).enumerated().map { $0.offset < 7 }, lead: 6, pitch: 100)
            check((0..<50).allSatisfy { plan.isLive($0) }, "R MIXER SCROLL: before the first scroll report every strip's meters are live")
            let first = plan.scrolled(minX: 0, width: 500)
            check(first.meterOff == Array(7..<50) && first.meterOn.isEmpty && first.build.isEmpty,
                  "R MIXER SCROLL: the first report rests every strip off screen and builds none already built")
            let step = plan.scrolled(minX: 2, width: 500)
            check(step.isEmpty, "R MIXER SCROLL: a scroll step inside the same strips changes nothing")
            let edge = plan.scrolled(minX: 30, width: 500)
            check(edge.meterOn == [7] && edge.meterOff == [] && edge.build == [7],
                  "R MIXER SCROLL: a strip coming in goes live and, not built yet, is built at once (got \(edge))")
            let jump = plan.scrolled(minX: 4000, width: 500)
            check(jump.meterOff == Array(0...7) && jump.meterOn == Array(38...46) && jump.build == Array(38...46),
                  "R MIXER SCROLL: a jump rests the strips left behind and builds the ones arrived at (got \(jump))")
            check((38...46).allSatisfy { plan.built[$0] && plan.isLive($0) } && !plan.isLive(0),
                  "R MIXER SCROLL: every strip on screen is built and live")
            check(plan.warmNext() == 37 && plan.warmNext() == 47 && plan.warmNext() == 36,
                  "R MIXER SCROLL: warming builds outwards from the screen")
            var warmed = 3
            while plan.warmNext() != nil { warmed += 1 }
            check(warmed == 50 - 7 - 1 - 9 && plan.built.allSatisfy { $0 }, "R MIXER SCROLL: warming builds every strip once")
            check(plan.scrolled(minX: 0, width: 500).build.isEmpty, "R MIXER SCROLL: once warm, a scroll builds nothing")
            let moved = plan.configure(built: Array(repeating: true, count: 51), lead: 6, pitch: 100)
            check(moved.isEmpty && plan.count == 51, "R MIXER SCROLL: a new track on a warm mixer builds nothing else")
        }

        // R SCROLL BAR: the always-shown bars (Model/ScrollSpan.swift). 10 screens of strips in a
        // 400 pt bar: a 40 pt thumb, at the start, the middle and the end as the strips scroll;
        // dragging the thumb puts the strips back where it says; nothing to scroll = a full thumb.
        let wide = ScrollSpan(offset: 0, content: 10_000, viewport: 1_000)
        var t = wide.thumb(track: 400, minimum: 28)
        check(t.start == 0 && t.length == 40, "R SCROLL BAR: the thumb is the part on screen (got \(t))")
        var mid = wide; mid.offset = 4_500
        t = mid.thumb(track: 400, minimum: 28)
        check(abs(t.start - 180) < 1e-9, "R SCROLL BAR: halfway along, the thumb is halfway (got \(t.start))")
        var end = wide; end.offset = 9_000
        check(abs(end.thumb(track: 400, minimum: 28).start - 360) < 1e-9, "R SCROLL BAR: at the end, the thumb is at the end")
        var over = wide; over.offset = -50
        check(over.thumb(track: 400, minimum: 28).start == 0, "R SCROLL BAR: a rubber-band keeps the thumb at its end")
        check(abs(wide.offset(thumbStart: 180, track: 400, minimum: 28) - 4_500) < 1e-9
              && wide.offset(thumbStart: 999, track: 400, minimum: 28) == 9_000 && wide.offset(thumbStart: -5, track: 400, minimum: 28) == 0,
              "R SCROLL BAR: dragging the thumb scrolls to where it is, never past either end")
        let many = ScrollSpan(offset: 0, content: 1_000_000, viewport: 1_000)
        check(many.thumb(track: 400, minimum: 28).length == 28, "R SCROLL BAR: a long mixer keeps a thumb big enough to grab")
        let fits = ScrollSpan(offset: 0, content: 900, viewport: 1_000)
        t = fits.thumb(track: 400, minimum: 28)
        check(!fits.scrolls && t.start == 0 && t.length == 400 && fits.offset(thumbStart: 100, track: 400, minimum: 28) == 0,
              "R SCROLL BAR: with nothing to scroll the bar is still shown, its thumb full length")
    }
}
