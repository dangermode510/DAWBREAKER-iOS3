// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - Velocity lane (CPTP's look: a fold arrow, Draw / Ramp, 127 · 64 · 0, one stem with a
// dot per note in the note's velocity colour, the text colour when selected)

struct VelocityLane: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let region: Region
    let scrollBeats: Double
    /// The roll's zoom (Session.rollZoom), handed in so a pinch redraws the lane.
    let ppb: Double
    let labelWidth: CGFloat
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @Environment(\.gestureShieldLayer) private var shieldLayer
    @State private var ramp = false
    @State private var rampStart: CGPoint? = nil
    @State private var rampNow: CGPoint? = nil
    /// Draw on a SELECTED note's stem with more than one note selected: a group edit. The
    /// selected notes' velocities when the finger went down, and the grabbed note's.
    @State private var groupOrigin: [UUID: Int]? = nil
    @State private var groupGrab = 0
    @State private var drawStarted = false

    /// The lane's height open, and folded (the top row only: 30 pt keys + 4 pt above and below).
    static let openHeight: CGFloat = 176
    static let foldedHeight: CGFloat = 38
    static func height(folded: Bool) -> CGFloat { folded ? foldedHeight : openHeight }

    static let red = Color(red: 0.93, green: 0.16, blue: 0.20)
    private let pad: CGFloat = 8

    private func x(forSongBeat b: Double) -> CGFloat { CGFloat((b - scrollBeats) * ppb) }
    private func contentBeat(forX x: CGFloat) -> Double { scrollBeats + Double(x) / ppb - region.startBeats + region.offsetBeats }
    static func value(forY y: CGFloat, height h: CGFloat, pad: CGFloat) -> Int { Int((max(0, min(1, 1 - (y - pad) / (h - 2 * pad))) * 127).rounded()) }
    private func y(forValue v: Int, height h: CGFloat) -> CGFloat { pad + CGFloat(1 - Double(v) / 127) * (h - 2 * pad) }

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    private var gestureBody: some View {
        let folded = session.velocityLaneFolded
        return VStack(spacing: 0) {
            HStack(spacing: 2) {
                // The fold arrow, the lane's only fold control: points right when folded, down when
                // open, like a disclosure triangle.
                Button {
                    // The lane drops down under its top row and slides back up into it (UI/Motion.swift).
                    Motion.run(.folder) { session.velocityLaneFolded.toggle() }
                } label: {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
                        .rotationEffect(.degrees(folded ? 0 : 90))
                        .frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Hardware.wash(0.05)))
                        .foregroundStyle(Hardware.textPrimary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(folded ? "Unfold velocity lane" : "Fold velocity lane")
                Spacer()
                if !folded {
                    laneTool("Draw", icon: "pencil", on: !ramp) { ramp = false }
                    laneTool("Ramp", icon: "line.diagonal", on: ramp) { ramp = true }
                    laneTool("Randomize", icon: "dice.fill", on: false) {
                        session.randomizeNoteVelocities(regionID: region.id, trackID: track.id)
                    }
                }
            }
            .padding(.horizontal, 10).frame(height: Self.foldedHeight)
            .background(Hardware.surround)
            if !folded {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        Text("127").frame(maxHeight: .infinity, alignment: .top)
                        Text("64").frame(maxHeight: .infinity, alignment: .center)
                        Text("0").frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                    .padding(.vertical, pad - 6)
                    .frame(width: labelWidth - 8, alignment: .trailing).padding(.trailing, 8)
                    GeometryReader { g in lane(size: g.size) }
                }
                .transition(.folderDrop)
            }
        }
        .background(Hardware.surround)
        .clipped()
        .contentShape(Rectangle())
        .overlay(alignment: .top) { Rectangle().fill(Hardware.hairline).frame(height: 1).allowsHitTesting(false) }
    }

    private func laneTool(_ title: String, icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                Text(title).font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(on ? Self.red : Hardware.textPrimary)
            .padding(.horizontal, 12).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 5).fill(on ? Self.red.opacity(0.18) : Hardware.wash(0.05)))
        }
        .buttonStyle(.plain)
    }

    private func lane(size: CGSize) -> some View {
        let h = size.height
        return Canvas { ctx, sz in
            // Beat / bar lines and the 64 line, like CPTP.
            let bpb = session.beatsPerBar
            var b = scrollBeats.rounded(.down)
            while b <= scrollBeats + Double(sz.width) / ppb {
                let xx = x(forSongBeat: b)
                let bar = abs(b / bpb - (b / bpb).rounded()) < 1e-6
                ctx.fill(Path(CGRect(x: xx, y: 0, width: 1, height: sz.height)), with: .color(Color.white.opacity(bar ? 0.14 : 0.06)))
                b += 1
            }
            ctx.fill(Path(CGRect(x: 0, y: y(forValue: 64, height: h), width: sz.width, height: 1)), with: .color(Color.white.opacity(0.08)))
            ctx.fill(Path(CGRect(x: 0, y: sz.height - 1, width: sz.width, height: 1)), with: .color(Color.white.opacity(0.14)))
            // One stem per note.
            for n in region.notes {
                let s = region.startBeats + n.startBeats - region.offsetBeats
                guard s >= region.startBeats, s < region.endBeats else { continue }
                let xx = x(forSongBeat: s)
                guard xx >= -6, xx <= sz.width + 6 else { continue }
                let top = y(forValue: n.velocity, height: h)
                // The stem takes the note's velocity colour (as in the grid above); selected, the text
                // colour (white on dark tones, dark on Alternate's Grey / White, where white vanished).
                let color = session.selectedNoteIDs.contains(n.id) ? Hardware.textPrimary : VelocityPaint.note(n.velocity)
                ctx.fill(Path(CGRect(x: xx - 1, y: top, width: 2, height: sz.height - 1 - top)), with: .color(color))
                ctx.fill(Path(ellipseIn: CGRect(x: xx - 5, y: top - 5, width: 10, height: 10)), with: .color(color))
            }
            if let a = rampStart, let c = rampNow {
                var p = Path(); p.move(to: a); p.addLine(to: c)
                ctx.stroke(p, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
            }
        }
        // The playhead: a Core Animation layer (UI/LayerPlayhead.swift), so neither the lane nor a
        // SwiftUI view is redrawn every frame to move it.
        .overlay(LayerPlayhead(position: clock.position, scrollBeats: scrollBeats, pointsPerBeat: ppb, lineWidth: 2, xShift: -1,
                              clampAtZero: true, color: Hardware.textPrimary.opacity(0.6)))
        .clipShape(Rectangle())
        .contentShape(Rectangle())
        // Trackpad / mouse: the velocity pointer (Intelligent Cursor); every press here sets velocities.
        .cursorEditorSurface(.pianoRoll)
        .cursorEditorTarget(.pianoRoll) { phase in
            let engine = CursorEngine.shared
            let source = "roll.velocity." + region.id.uuidString
            if case .active = phase {
                engine.claim(source, CursorClaim(kind: .velocity, level: CursorLevel.surface, layer: shieldLayer), live: true)
            } else { engine.leaveImmediately(source) }
        }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                if ramp {
                    if rampStart == nil { rampStart = g.startLocation }
                    rampNow = g.location
                } else {
                    if !drawStarted {
                        drawStarted = true
                        // A selected note's stem under the finger, with others selected too: every
                        // selected note moves by the same amount, keeping their differences.
                        let at = contentBeat(forX: g.startLocation.x)
                        let sel = session.selectedNoteIDs
                        if sel.count > 1,
                           let hit = region.notes.filter({ sel.contains($0.id) && abs($0.startBeats - at) <= 8 / ppb })
                                                  .min(by: { abs($0.startBeats - at) < abs($1.startBeats - at) }) {
                            groupGrab = hit.velocity
                            groupOrigin = Dictionary(uniqueKeysWithValues: region.notes.filter { sel.contains($0.id) }.map { ($0.id, $0.velocity) })
                        }
                    }
                    if let origin = groupOrigin {
                        let delta = Self.value(forY: g.location.y, height: h, pad: pad) - groupGrab
                        session.offsetVelocities(regionID: region.id, trackID: track.id, from: origin, by: delta, commit: false)
                        return
                    }
                    // Draw: the note(s) under the finger take the height of the finger.
                    session.setVelocities(regionID: region.id, trackID: track.id, nearContentBeat: contentBeat(forX: g.location.x),
                                          tolerance: 8 / ppb, value: Self.value(forY: g.location.y, height: h, pad: pad), commit: false)
                }
            }
            .onEnded { g in
                guard pressGate.end(g.startLocation) else { return }
                if ramp, let a = rampStart {
                    session.rampVelocities(regionID: region.id, trackID: track.id,
                                           from: contentBeat(forX: a.x), Self.value(forY: a.y, height: h, pad: pad),
                                           to: contentBeat(forX: g.location.x), Self.value(forY: g.location.y, height: h, pad: pad))
                } else if let origin = groupOrigin {
                    let delta = Self.value(forY: g.location.y, height: h, pad: pad) - groupGrab
                    session.offsetVelocities(regionID: region.id, trackID: track.id, from: origin, by: delta, commit: true)
                } else {
                    session.setVelocities(regionID: region.id, trackID: track.id, nearContentBeat: contentBeat(forX: g.location.x),
                                          tolerance: 8 / ppb, value: Self.value(forY: g.location.y, height: h, pad: pad), commit: true)
                }
                rampStart = nil; rampNow = nil
                groupOrigin = nil; drawStarted = false
            })
    }
}
