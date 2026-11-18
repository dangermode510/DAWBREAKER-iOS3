// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Clip Gain tool's volume slider
//
// With the Clip Gain tool picked (Tracks toolbar or tool pie), a selected audio clip's slider
// slides out from behind the clip's left edge; deselect the clip or pick another tool and it
// slides back behind the clip (RegionView draws it as the clip's background, so the clip covers
// it on the way in and out). Drag the thumb, or anywhere on the slider, up or down: the thumb
// follows the finger over −48 … +24 dB (Shift: a quarter as far), catching at 0 dB. With several
// clips selected every one moves by the same amount, one undo step per drag. Double-tap: 0 dB.
// Rules: Model/ClipGain.swift (ClipGainSlider).

struct ClipGainSliderView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    let track: Track
    let region: Region
    let clipHeight: CGFloat
    /// A scroll passing over never takes the slider (UI/ToolCursor.swift).
    @State private var gate = PressGate()
    /// The drag under way: every clip it moves and each one's gain when it began.
    @State private var origins: [UUID: (track: UUID, decibels: Double)]? = nil

    private var height: CGFloat { CGFloat(ClipGainSlider.height(clipHeight: Double(clipHeight))) }
    private var trackLength: CGFloat { CGFloat(ClipGainSlider.trackLength(height: Double(height))) }

    var body: some View {
        let db = region.gainDecibels
        let pos = CGFloat(ClipGainSlider.position(db))
        let unity = CGFloat(ClipGainSlider.position(0))
        let lit = origins != nil
        VStack(spacing: 0) {
            Text(ClipGain.shortText(db))
                .font(.system(size: 10, weight: .semibold, design: .monospaced)).monospacedDigit()
                .foregroundStyle(lit ? paletteWatch.accent : Hardware.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(height: CGFloat(ClipGainSlider.readoutHeight))
            // The track: its slot, the level filled up to the thumb, a tick at 0 dB, the thumb.
            ZStack(alignment: .bottom) {
                Capsule().fill(Hardware.textSecondary.opacity(0.35)).frame(width: 3)
                Capsule().fill(paletteWatch.accent).frame(width: 3, height: max(3, trackLength * pos))
                Rectangle().fill(Hardware.textSecondary).frame(width: 12, height: 1)
                    .offset(y: -trackLength * unity)
                RoundedRectangle(cornerRadius: 2.5)
                    .fill(lit ? paletteWatch.accent : Hardware.textPrimary)
                    .overlay(Rectangle().fill(Hardware.popover.opacity(0.8)).frame(height: 1))
                    .frame(width: 20, height: 9)
                    .offset(y: -(trackLength * pos - 4.5))
            }
            .frame(width: CGFloat(ClipGainSlider.width), height: trackLength)
            .padding(.bottom, CGFloat(ClipGainSlider.padding))
        }
        .padding(.top, CGFloat(ClipGainSlider.padding))
        .frame(width: CGFloat(ClipGainSlider.width), height: height)
        .background(RoundedRectangle(cornerRadius: 7).fill(Hardware.popover))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(lit ? paletteWatch.accent : ColorPalette.current.divider, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 7))
        .cursorZone(.fader)
        .highPriorityGesture(drag)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            session.changeClipGain(regionID: region.id, trackID: track.id, by: nil)
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Clip gain")
        .accessibilityValue(ClipGain.text(db))
        .accessibilityAdjustableAction { dir in
            let o = session.clipGainOrigins(regionID: region.id, trackID: track.id)
            session.setClipGain(o, delta: dir == .increment ? 1 : -1, anchor: region.id, commit: true)
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .local)
            .onChanged { g in
                guard gate.admit(g.startLocation) else { return }
                if origins == nil { origins = session.clipGainOrigins(regionID: region.id, trackID: track.id) }
                step(g, commit: false)
            }
            .onEnded { g in
                if gate.end(g.startLocation), origins != nil { step(g, commit: true) }
                origins = nil
            }
    }

    private func step(_ g: DragGesture.Value, commit: Bool) {
        guard let o = origins else { return }
        let d = ClipGainSlider.delta(dy: Double(g.translation.height), length: Double(trackLength), fine: session.shiftHeld)
        session.setClipGain(o, delta: d, anchor: region.id, commit: commit)
    }
}
