// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the mixer as plain values (Model/MixerModel.swift)
//
// R MIXER: a strip redraws only when its own state changes (selecting another track redraws the
// two strips whose selection changed, a rename redraws one, the same project redraws none, a
// reorder redraws none); the layout's slot rows, track count and what each kind of strip has;
// which strips are on screen for a scroll position (meters run only there).
// Pure enough to run on Linux: tools/mixer/check.sh (which also times it).
// The same rules through a Session: Tests/MixerSessionSelfTest.swift.

enum MixerSelfTest {
    /// A plain strip for the checks (and for tools/mixer/check.sh's timing).
    static func strip(_ name: String, kind: TrackKind = .audio, stack: TrackStackKind? = nil,
                      audioFX: Int = 0, midiFX: Int = 0, busCount: Int = 2) -> MixerStripState {
        let slot = { (n: Int) in (0..<n).map { PluginSlotItem(id: UUID(), name: "FX \($0)", bypassed: false) } }
        return MixerStripState(
            id: UUID(), kind: kind, name: name, color: .blue, icon: "waveform",
            stackKind: stack, stackCollapsed: false, stackTrackCount: stack == nil ? 0 : 2,
            busIndex: kind == .bus && stack == nil ? 0 : nil, returnPlugin: nil,
            busCount: busCount, sendModes: Array(repeating: .postPan, count: busCount),
            automationMode: .read, mute: false, solo: false, armed: false, testSignalOn: false,
            monitorKey: .off, monitorHold: nil, rackCount: 0, midiCount: midiFX,
            midiFX: slot(midiFX), instrument: nil, audioFX: slot(audioFX),
            midiFull: false, audioFull: false, selected: false, rackOpen: false, clip: nil)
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

        // What each kind of strip has.
        check(a.hasSends && a.hasMonitorKey && a.hasRecordKey && a.hasClipTile && a.canHostPlugins, "R MIXER: an audio strip has sends, I, R, a clip tile and plug-ins")
        check(!b.hasMonitorKey && b.hasRecordKey && b.supportsInstrument, "R MIXER: a MIDI strip has R and an instrument but no I key")
        check(sum.hasSends && !sum.hasClipTile && !sum.hasRecordKey, "R MIXER: a Summing Stack's main has sends but no clip tile or R key")
        check(!sub.canHostPlugins && !sub.hasSends, "R MIXER: a Folder Stack's main hosts no plug-ins and has no sends")
        check(!ret.hasSends && ret.isReturn && !sum.isReturn && !ret.hasClipTile, "R MIXER: an aux return has no sends or clip tile")
        check(a.sendMode(9) == .postPan && a.sendExists(1) && !a.sendExists(2), "R MIXER: sends past the returns default to Post Pan and do not exist")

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
    }
}
