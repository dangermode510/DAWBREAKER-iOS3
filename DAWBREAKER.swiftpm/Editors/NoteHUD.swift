// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The note HUD (the NOTES page of PITCHLINE and TUNE)
//
// One floating HUD for the selected notes, in the same glass and flat rings as the plug-in
// faces' HUDs (UI/InstrumentHUD.swift). It sits just under the notes it edits, never over them
// (Editors/TuneNoteEditorView.swift places it), and follows them as they move.
//
//   Header   the note and how far off it is in cents ("A4 −12 ¢"; "3 notes" over a chord), ▼ ▲
//            a semitone (the next note of the key's scale under SCALE snap), To note (centre on
//            the nearest note), More (widens the same HUD to the right), ✕ (hides it until the
//            next pick).
//   Rings    Pitch (semitones, to the cent), Fine (cents inside the semitone), Drift, Vibrato,
//            Level; More adds Drift In and Drift Out (the scoop into the note and the fall out of
//            it), Formant, Length, Time. Drag up or down; double-tap puts the value as detected
//            back (Fine: dead on the semitone). Pitch and Time move every selected note by the
//            same amount.
//   Switches Straight (drift off), No vibrato; keys Join (two or more notes), Split (at the
//            playhead, when it crosses the note), Reset.
//
// The HUD slides up open and down shut, and More slides open and shut, on one spring (none under
// Reduce Motion); More never makes it taller. Keys reach 44 pt (`fingerTouch`). Every turn is one
// undo step.

/// What the HUD does; the page carries each one out on the selected notes.
struct NoteHUDActions {
    var begin: (NoteParam) -> Void
    var change: (NoteParam, Double) -> Void
    var end: (NoteParam) -> Void
    /// Semitone steps up (+) or down (−).
    var nudge: (Int) -> Void
    var toNote: () -> Void
    var straight: (Bool) -> Void
    var noVibrato: (Bool) -> Void
    /// nil: not possible on this selection (the key is not shown).
    var join: (() -> Void)?
    var split: (() -> Void)?
    var reset: () -> Void
    var close: () -> Void
}

struct NoteHUD: View {
    @PaletteWatch() private var palette: ColorPalette
    /// The note shown (the earliest selected one) and how many are selected.
    let note: TunedNote
    let count: Int
    let accent: Color
    @Binding var more: Bool
    let actions: NoteHUDActions
    var pitchLine: Bool = false
    /// The More part's full width (what the HUD widens by).
    @State private var moreW: CGFloat = 0

    static let ringWidth: CGFloat = 84
    /// The full width is known before More opens. Reserve it for both states so the
    /// anchor and the base/header never travel left when additional rings appear.
    static func baseWidth(pitchLine: Bool) -> CGFloat { max(432, ringWidth * CGFloat(pitchLine ? 4 : NoteParam.main.count) + 12) }
    static func expandedWidth(pitchLine: Bool) -> CGFloat {
        baseWidth(pitchLine: pitchLine) + ringWidth * CGFloat(pitchLine ? 6 : NoteParam.more.count) + 13
    }

    private var motion: Animation { Motion.animation(.folder) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.frame(width: Self.baseWidth(pitchLine: pitchLine))
            Rectangle().fill(palette.textPrimary.opacity(0.1)).frame(height: 1).padding(.horizontal, 10)
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(pitchLine ? [.pitch, .drift, .vibrato, .time] : NoteParam.main) { ring($0) }
                    }
                    .padding(.horizontal, 6).padding(.vertical, 8)
                    switches
                }
                .frame(width: Self.baseWidth(pitchLine: pitchLine))
                // The wall reveals the extra rings to the right in their final positions.
                HStack(alignment: .top, spacing: 0) {
                    Rectangle().fill(palette.textPrimary.opacity(0.1)).frame(width: 1).padding(.vertical, 10)
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(pitchLine ? [.fine, .level, .driftIn, .driftOut, .formant, .length] : NoteParam.more) { ring($0) }
                    }
                    .padding(.horizontal, 6).padding(.vertical, 8)
                }
                .fixedSize()
                .background(GeometryReader { g in
                    Color.clear.onAppear { moreW = g.size.width }.onChange(of: g.size.width) { moreW = $0 }
                })
                .frame(width: more ? moreW : 0, alignment: .leading)
                .clipped()
                .allowsHitTesting(more)
                .accessibilityHidden(!more)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .modifier(FaceHUDGlass())
        .environment(\.faceAccent, accent)
        .environment(\.faceFlatDial, true)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Note controls")
    }

    // MARK: Header

    private var header: some View {
        let name = NoteTuneDoc.name(Int(note.targetPitch.rounded()))
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                Text(count > 1 ? "\(count) notes" : name)
                    .font(.system(size: 12.5, weight: .bold)).foregroundStyle(palette.textPrimary).lineLimit(1)
                Text(count > 1 ? "\(name) \(NoteHUD.cents(note.targetPitch))" : NoteHUD.cents(note.targetPitch))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced)).foregroundStyle(accent).lineLimit(1)
            }
            .frame(minWidth: 70, alignment: .leading)
            Spacer(minLength: 8)
            key(symbol: "chevron.down", label: "Down a semitone") { actions.nudge(-1) }
            key(symbol: "chevron.up", label: "Up a semitone") { actions.nudge(1) }
            key(title: "To note", symbol: "tuningfork", label: "Centre on the nearest note") { actions.toNote() }
            Button { withAnimation(motion) { more.toggle() } } label: {
                HStack(spacing: 3) {
                    // Points the way the HUD slides: right to open, back left to close.
                    Image(systemName: more ? "chevron.left" : "chevron.right").font(.system(size: 10, weight: .bold))
                    Text("More").font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(palette.textPrimary)
                .padding(.horizontal, 10)
                .frame(minWidth: 72, minHeight: 26)
                .background(RoundedRectangle(cornerRadius: 7).fill(more ? accent.opacity(0.3) : palette.textPrimary.opacity(0.07)))
                .fingerTouch()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(more ? "Hide drift in and out, formant, length and time" : "Drift in and out, formant, length and time")
            Button(action: actions.close) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 30, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(palette.textPrimary.opacity(0.06)))
                    .fingerTouch()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hide the note controls")
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .frame(height: 40)
    }

    private func key(title: String? = nil, symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10.5, weight: .bold))
                if let title { Text(title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1) }
            }
            .foregroundStyle(palette.textPrimary)
            .padding(.horizontal, title == nil ? 0 : 8)
            .frame(minWidth: 30, minHeight: 26)
            .background(RoundedRectangle(cornerRadius: 7).fill(palette.textPrimary.opacity(0.08)))
            .fingerTouch()
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(label)
    }

    // MARK: Rings and switches

    private func ring(_ p: NoteParam) -> some View {
        NoteHUDRing(param: p, value: p.value(note), accent: accent,
                    onBegin: { actions.begin(p) }, onChange: { actions.change(p, $0) }, onEnd: { actions.end(p) }, timingLabel: pitchLine)
            .frame(width: NoteHUD.ringWidth)
    }

    private var switches: some View {
        HStack(spacing: 6) {
            NoteHUDSwitch(label: "Straight", on: note.drift == 0, accent: accent) { actions.straight(note.drift != 0) }
            NoteHUDSwitch(label: "No vibrato", on: note.vibrato == 0, accent: accent) { actions.noVibrato(note.vibrato != 0) }
            Spacer(minLength: 0)
            if let join = actions.join { key(title: "Join", symbol: "link", label: "Join the selected notes into one", action: join) }
            if let split = actions.split { key(title: "Split", symbol: "scissors", label: "Cut the note in two at the playhead", action: split) }
            key(title: "Reset", symbol: "arrow.counterclockwise", label: "Take every edit off the selected notes", action: actions.reset)
        }
        .padding(.horizontal, 10).padding(.bottom, 10)
    }

    static func cents(_ p: Double) -> String {
        let c = Int(((p - p.rounded()) * 100).rounded())
        return c == 0 ? "±0 ¢" : String(format: "%+d ¢", c)
    }
}

/// A flat ring over a note value: dragged up or down (fine with the fine key), double-tap for the
/// value as detected. The name sits above, the value inside.
struct NoteHUDRing: View {
    @PaletteWatch() private var palette: ColorPalette
    let param: NoteParam
    let value: Double
    let accent: Color
    let onBegin: () -> Void
    let onChange: (Double) -> Void
    let onEnd: () -> Void
    var timingLabel = false
    @State private var turning = false

    var body: some View {
        let r = param.range
        let span = r.upperBound - r.lowerBound
        let norm = min(max((value - r.lowerBound) / span, 0), 1)
        let origin = min(max((param.neutral - r.lowerBound) / span, 0), 1)
        let text = param.text(value)
        let set: (Double) -> Void = { onChange(r.lowerBound + $0 * span) }
        VStack(spacing: 4) {
            Text(timingLabel && param == .time ? "Timing" : param.rawValue).font(.system(size: 11, weight: .medium)).foregroundStyle(palette.textSecondary).lineLimit(1)
            if timingLabel && (param == .pitch || param == .time) {
                // The reference puts Pitch and Timing on bipolar horizontal sliders. The same
                // NoteParam apply path and one begin/end gesture still own the actual note edit.
                Text(param == .pitch ? String(format: "%+.0f ct", value*100) : text.value + " " + text.unit)
                    .font(.system(size: 14, weight: .bold)).monospacedDigit()
                    .foregroundStyle(palette.textPrimary).lineLimit(1).minimumScaleFactor(0.65)
                GeometryReader { geo in
                    let width = max(geo.size.width,1)
                    let x = width * CGFloat(norm)
                    let middle = width * CGFloat(origin)
                    ZStack(alignment: .leading) {
                        Capsule().fill(palette.textPrimary.opacity(0.24)).frame(height: 3)
                        Capsule().fill(accent).frame(width: abs(x-middle),height:3).offset(x:min(x,middle))
                        RoundedRectangle(cornerRadius:1.5).fill(palette.textPrimary).frame(width:4,height:15).offset(x:x-2)
                    }
                    .frame(width:width,height:30)
                    .contentShape(Rectangle())
                    .sliderDrag(position:norm,run:width,defaultPosition:origin,
                                onBegin:onBegin,onChange:set,onEnd:onEnd)
                }
                .frame(height:30).padding(.horizontal,8)
            } else {
                FaceDial(normalized: norm, origin: origin, size: 50, value: text.value, unit: text.unit, accent: accent, turning: turning)
                .contentShape(Rectangle())
                .knobTurn(value: norm,
                          onBegin: { turning = true; onBegin() },
                          onChange: set,
                          onEnd: { turning = false; onEnd() },
                          onDoubleTap: { onBegin(); set(origin); onEnd() },
                          cursor: ControlCursor.knob(named: param.rawValue))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(timingLabel && param == .time ? "Timing" : param.rawValue)
        .accessibilityValue("\(text.value) \(text.unit)")
        .accessibilityAdjustableAction { direction in
            onBegin()
            set(min(max(norm + (direction == .increment ? 0.02 : -0.02), 0), 1))
            onEnd()
        }
    }
}

/// An on / off pill with a switch in it (the plug-in HUDs' switch, for a note edit).
struct NoteHUDSwitch: View {
    @PaletteWatch() private var palette: ColorPalette
    let label: String
    let on: Bool
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Capsule().fill(on ? accent : palette.textPrimary.opacity(0.22)).frame(width: 26, height: 15)
                    .overlay(alignment: on ? .trailing : .leading) {
                        Circle().fill(Color.white).frame(width: 11, height: 11).padding(2)
                    }
                Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.textPrimary).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 9).fill(on ? accent.opacity(0.24) : palette.textPrimary.opacity(0.07)))
            .animation(.easeOut(duration: 0.16), value: on)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
