// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Automation lanes (Tracks Area, automation view on)
//
// Under each track: a header cell with the lane's target (VOLUME, PAN, SEND A, any module
// knob…) and the track's mode (OFF / READ / LATCH), and a lane drawing the curve over the
// timeline. Tap empty space to add a point, drag a point to move it, double-tap to delete.
// LATCH writes whatever you touch on the mixer or a module while the transport plays.

let automationLaneHeight: Double = 64

struct AutomationHeaderCell: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    @EnvironmentObject var session: Session

    var body: some View {
        let target = session.shownAutomationTarget(track.id)
        HStack(spacing: 6) {
            Rectangle().fill(track.color.color.opacity(0.5)).frame(width: 34)
            VStack(alignment: .leading, spacing: 4) {
                Menu {
                    ForEach(Array(track.automationTargets.enumerated()), id: \.offset) { _, t in
                        Button(t.label(in: track) + (track.lane(for: t) != nil ? "  •" : "")) { session.automationTarget[track.id] = t }
                    }
                    Divider()
                    Button("Clear this lane", role: .destructive) { session.clearAutomation(trackID: track.id, target: target) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "waveform.path").font(.system(size: 9, weight: .semibold))
                        Text(target.label(in: track)).font(.system(size: 10, weight: .medium)).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 7))
                    }
                    .foregroundStyle(Hardware.textPrimary).padding(.horizontal, 6).frame(height: 20)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.rail))
                }
                HStack(spacing: 2) {
                    ForEach(AutomationMode.allCases, id: \.self) { m in
                        Button { session.setAutomationMode(track.id, m) } label: {
                            Text(m.rawValue).font(Hardware.label(8)).kerning(1)
                                .foregroundStyle(track.automationMode == m ? Color.black.opacity(0.85) : Hardware.textSecondary)
                                .padding(.horizontal, 6).frame(height: 18)
                                .background(RoundedRectangle(cornerRadius: 3).fill(track.automationMode == m ? (m == .latch ? Hardware.ledRed : Hardware.accent) : Hardware.rail))
                        }.buttonStyle(.plain)
                    }
                }
            }
            .padding(.leading, 6)
            Spacer(minLength: 0)
        }
        .background(Hardware.panel.opacity(0.7))
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1) }
    }
}

struct AutomationLaneView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let width: CGFloat
    let startBeat: Double
    let pointsPerBeat: Double
    @EnvironmentObject var session: Session
    @State private var dragging: UUID? = nil
    @State private var lastTap: (UUID, TimeInterval)? = nil

    private var target: AutomationTarget { session.shownAutomationTarget(track.id) }
    private var range: ClosedRange<Double> { target.range(in: track) }
    private var lane: AutomationLane? { track.lane(for: target) }
    private let pad: CGFloat = 6

    private func x(_ beat: Double) -> CGFloat { CGFloat((beat - startBeat) * pointsPerBeat) }
    private func y(_ value: Double, _ h: CGFloat) -> CGFloat {
        let t = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
        return h - pad - CGFloat(t) * (h - 2 * pad)
    }
    private func value(forY yy: CGFloat, _ h: CGFloat) -> Double {
        let t = Double((h - pad - yy) / max(h - 2 * pad, 1))
        return min(range.upperBound, max(range.lowerBound, range.lowerBound + t * (range.upperBound - range.lowerBound)))
    }
    /// The current (un-automated) value, for the flat line when there are no points.
    private var baseValue: Double {
        switch target {
        case .volume: return track.faderDecibels
        case .pan: return track.pan
        case .send(let k): return track.sendLevels.indices.contains(k) ? track.sendLevels[k] : 0
        case .dryWet(let i): return track.rack.slot(withInstance: i)?.slot.dryWet ?? 1
        case .parameter(let i, let id):
            if let f = track.rack.slot(withInstance: i) { return f.slot.baseValue(id) ?? 0 }
            if let f = track.midiRack.slot(withInstance: i) { return f.slot.parameters[id] ?? (f.slot.midiDescriptor?.spec(id)?.defaultValue ?? 0) }
            if let inst = track.instrument, inst.instanceID == i { return inst.baseValue(id) ?? 0 }
            return 0
        }
    }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let pts = lane?.sorted ?? []
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.black.opacity(0.25)))
                let color = track.automationMode == .off ? Hardware.textSecondary : track.color.color
                if pts.isEmpty {
                    let yy = y(baseValue, h)
                    ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: yy)); $0.addLine(to: CGPoint(x: size.width, y: yy)) },
                               with: .color(color.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                } else {
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: y(pts[0].value, h)))
                    for p in pts { path.addLine(to: CGPoint(x: x(p.beat), y: y(p.value, h))) }
                    path.addLine(to: CGPoint(x: size.width, y: y(pts[pts.count - 1].value, h)))
                    var fill = path
                    fill.addLine(to: CGPoint(x: size.width, y: h)); fill.addLine(to: CGPoint(x: 0, y: h)); fill.closeSubpath()
                    ctx.fill(fill, with: .color(color.opacity(0.18)))
                    ctx.stroke(path, with: .color(color), lineWidth: 1.5)
                    for p in pts {
                        let r = CGRect(x: x(p.beat) - 5, y: y(p.value, h) - 5, width: 10, height: 10)
                        ctx.fill(Path(ellipseIn: r), with: .color(dragging == p.id ? Hardware.capAmber : Hardware.textPrimary))
                        ctx.stroke(Path(ellipseIn: r), with: .color(.black.opacity(0.6)), lineWidth: 1)
                    }
                }
                ctx.draw(Text(target.shortLabel).font(.system(size: 8, weight: .semibold, design: .monospaced)).foregroundColor(Hardware.textSecondary),
                         at: CGPoint(x: 30, y: 8))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if dragging == nil {
                        if let hit = pts.first(where: { abs(x($0.beat) - g.startLocation.x) < 10 && abs(y($0.value, h) - g.startLocation.y) < 10 }) {
                            dragging = hit.id
                        } else { return }
                    }
                    guard let id = dragging else { return }
                    session.moveAutomationPoint(trackID: track.id, target: target, pointID: id,
                                                beat: session.snapBeat(startBeat + Double(g.location.x) / pointsPerBeat), value: value(forY: g.location.y, h), commit: false)
                }
                .onEnded { g in
                    let moved = abs(g.translation.width) > 3 || abs(g.translation.height) > 3
                    if let id = dragging {
                        if moved {
                            session.moveAutomationPoint(trackID: track.id, target: target, pointID: id,
                                                        beat: session.snapBeat(startBeat + Double(g.location.x) / pointsPerBeat), value: value(forY: g.location.y, h), commit: true)
                        } else {
                            // Tap on a point: a second tap within 0.35 s deletes it.
                            let now = Date().timeIntervalSinceReferenceDate
                            if let (lastID, t) = lastTap, lastID == id, now - t < 0.35 {
                                session.deleteAutomationPoint(trackID: track.id, target: target, pointID: id); lastTap = nil
                            } else { lastTap = (id, now) }
                        }
                        dragging = nil
                    } else if !moved {
                        session.select(track.id)
                        session.addAutomationPoint(trackID: track.id, target: target,
                                                   beat: session.snapBeat(startBeat + Double(g.startLocation.x) / pointsPerBeat), value: value(forY: g.startLocation.y, h))
                    }
                })
        }
        .frame(width: width)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1) }
    }
}
