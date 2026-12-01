// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - MOTION PAD's face (signal orange-red)
//
// The pad fills the left: press and hold to play the MODE's effect, move to play X and Y (their
// controls are written along the edges), let go and it returns over RELEASE. The dot shows where
// the effect is, a recorded GESTURE playing back included; the five lamps under the pad light for
// the units sounding (REPEAT, TAPE, GATE, FILTER, ECHO). Right: the MODE keys (the performance
// macros), HOLD and SYNC, and CUSTOM's X CONTROL and Y CONTROL. Bottom: GESTURE (OFF · RECORD ·
// PLAY) with LENGTH, ECHO LEVEL, RELEASE, MIX and OUTPUT. A touch of the pad is one undo step.
// Follows the shell's palette and theme; the pad is dark glass.

extension FaceAccent {
    /// Signal orange-red: no other stock plug-in uses it.
    static let motionPad = FaceAccent(light: Color(red: 0.82, green: 0.24, blue: 0.10), dark: Color(red: 1.0, green: 0.45, blue: 0.26))
}

extension InstrumentFaces {
    @MainActor static func motionPad(_ i: KitInstance) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: i, accent: .motionPad, design: CGSize(width: 1020, height: 660)) { MotionPadFace(instance: i) })
    }
}

private struct MotionPadFace: View {
    @EnvironmentObject private var face: FaceState
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance

    var body: some View {
        let mode = MotionPad.Mode(rawValue: min(max(face.index("mp.mode"), 0), MotionPad.modes.count - 1)) ?? .filter
        let custom = mode == .custom
        let (ax, ay) = MotionPad.axes(mode, x: target("mp.xtarget"), y: target("mp.ytarget"))
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader("MOTION PAD", "Touch effects · hold to play, let go to return", status: status(mode, ax, ay)) {
                HStack(spacing: 8) {
                    FaceLatch("mp.hold", title: "HOLD", width: 86)
                    FaceLatch("mp.sync", title: "SYNC", width: 86)
                }
            }
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                MotionPadSurface(instance: instance, xName: MotionPad.targets[ax.rawValue], yName: MotionPad.targets[ay.rawValue])
                VStack(spacing: KitFaceLayout.gap) {
                    FacePlate("MODE", titleSize: 15, padding: 8) {
                        FaceKeys("mp.mode", height: 30, fontSize: 11, vertical: true, look: .solid)
                    }
                    FacePlate("CUSTOM", titleSize: 15, padding: 8) {
                        VStack(spacing: 6) {
                            HStack(spacing: 6) {
                                Text("X").font(.system(size: 12, weight: .heavy)).foregroundStyle(palette.textSecondary).frame(width: 16)
                                FaceSelector("mp.xtarget", width: 196, height: 32, arrows: true, fontSize: 11)
                            }
                            HStack(spacing: 6) {
                                Text("Y").font(.system(size: 12, weight: .heavy)).foregroundStyle(palette.textSecondary).frame(width: 16)
                                FaceSelector("mp.ytarget", width: 196, height: 32, arrows: true, fontSize: 11)
                            }
                        }
                        .opacity(custom ? 1 : 0.42)
                    }
                    .frame(height: 112)
                }
                .frame(width: 260)
            }
            .frame(maxHeight: .infinity)
            HStack(alignment: .top, spacing: KitFaceLayout.gap) {
                FacePlate("GESTURE", titleSize: 15, padding: 8) {
                    HStack(spacing: 8) {
                        FaceKeys("mp.gesture", height: 30, fontSize: 10.5)
                        FaceSelector("mp.gestureLen", width: 120, height: 34, arrows: true, fontSize: 10.5)
                    }
                }
                .frame(width: 420)
                FacePlate("OUTPUT", titleSize: 15, padding: 8) {
                    HStack(alignment: .top, spacing: 6) {
                        KitFaceKnob("mp.echo", size: 48, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("mp.release", size: 48, top: true, labelSize: 10).frame(maxWidth: .infinity)
                        KitFaceKnob("mp.mix", size: 58, top: true, labelSize: 10.5).frame(maxWidth: .infinity)
                        KitFaceKnob("mp.output", size: 48, top: true, labelSize: 10).frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 118)
        }
    }

    private func target(_ id: String) -> MotionPad.Target {
        MotionPad.Target(rawValue: min(max(face.index(id), 0), MotionPad.targets.count - 1)) ?? .none
    }

    /// FILTER · X FILTER · Y RESONANCE · RECORDING.
    private func status(_ mode: MotionPad.Mode, _ ax: MotionPad.Target, _ ay: MotionPad.Target) -> String {
        var text = MotionPad.modes[mode.rawValue] + "  ·  X " + (ax == .none ? "—" : MotionPad.targets[ax.rawValue])
            + "  ·  Y " + (ay == .none ? "—" : MotionPad.targets[ay.rawValue])
        switch face.index("mp.gesture") {
        case 1: text += "  ·  RECORDING"
        case 2: text += face.model.extras.numbers["gesture"] == nil ? "  ·  NOTHING RECORDED" : "  ·  PLAYING GESTURE"
        default: break
        }
        return text
    }
}

/// The XY pad: the touch, X and Y, and what is sounding.
private struct MotionPadSurface: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @State private var pressing = false
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    /// Held here, not in the face: only the pad redraws as the effect moves.
    @StateObject private var meters: FaceMeterRow
    let xName: String
    let yName: String

    init(instance: KitInstance, xName: String, yName: String) {
        _meters = StateObject(wrappedValue: FaceMeterRow(instance, 0..<7, step: 0.002))
        self.xName = xName
        self.yName = yName
    }

    var body: some View {
        let m = meters.values
        let color = accent
        let x = m.count > MotionPad.Meter.x ? CGFloat(m[MotionPad.Meter.x]) : CGFloat(face.value("mp.x") / 100)
        let y = m.count > MotionPad.Meter.y ? CGFloat(m[MotionPad.Meter.y]) : CGFloat(face.value("mp.y") / 100)
        let on = m.count > MotionPad.Meter.touch && m[MotionPad.Meter.touch] > 0.5
        let units = m.count > MotionPad.Meter.units ? Int(m[MotionPad.Meter.units].rounded()) : 0
        let phase = m.count > MotionPad.Meter.phase ? m[MotionPad.Meter.phase] : -1
        GeometryReader { g in
            FaceScreen(glow: on ? 0.5 : 0.08) {
                Canvas { ctx, size in
                    let ink = FaceGlass.ink
                    let r = MotionPadSurface.area(size)
                    for k in 1..<8 {
                        let fx = r.minX + r.width * CGFloat(k) / 8, fy = r.minY + r.height * CGFloat(k) / 8
                        var v = Path(); v.move(to: CGPoint(x: fx, y: r.minY)); v.addLine(to: CGPoint(x: fx, y: r.maxY))
                        var h = Path(); h.move(to: CGPoint(x: r.minX, y: fy)); h.addLine(to: CGPoint(x: r.maxX, y: fy))
                        ctx.stroke(v, with: .color(ink.opacity(k == 4 ? 0.2 : 0.07)), lineWidth: 1)
                        ctx.stroke(h, with: .color(ink.opacity(k == 4 ? 0.2 : 0.07)), lineWidth: 1)
                    }
                    ctx.draw(Text("X  " + xName).font(.system(size: 10.5, weight: .heavy)).kerning(1.2).foregroundColor(ink.opacity(0.6)),
                             at: CGPoint(x: r.maxX, y: r.maxY + 12), anchor: .trailing)
                    ctx.draw(Text("Y  " + yName).font(.system(size: 10.5, weight: .heavy)).kerning(1.2).foregroundColor(ink.opacity(0.6)),
                             at: CGPoint(x: r.minX, y: r.minY - 10), anchor: .leading)
                    // The dot: where the effect is (filled while it plays).
                    let p = CGPoint(x: r.minX + x * r.width, y: r.maxY - y * r.height)
                    if on {
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 34, y: p.y - 34, width: 68, height: 68)), with: .color(color.opacity(0.18)))
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 13, y: p.y - 13, width: 26, height: 26)), with: .color(color))
                    } else {
                        ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 13, y: p.y - 13, width: 26, height: 26)), with: .color(ink.opacity(0.7)), lineWidth: 2)
                    }
                    // The units sounding, and the GESTURE loop's place.
                    let names = ["REPEAT", "TAPE", "GATE", "FILTER", "ECHO"]
                    for (k, name) in names.enumerated() {
                        let cx = r.minX + 8 + CGFloat(k) * 74
                        let lit = units & (1 << k) != 0
                        ctx.fill(Path(ellipseIn: CGRect(x: cx, y: r.maxY + 7, width: 9, height: 9)), with: .color(lit ? color : ink.opacity(0.18)))
                        ctx.draw(Text(name).font(.system(size: 9.5, weight: .bold)).foregroundColor(ink.opacity(lit ? 0.9 : 0.45)),
                                 at: CGPoint(x: cx + 14, y: r.maxY + 12), anchor: .leading)
                    }
                    if phase >= 0 {
                        let gx = r.minX + CGFloat(phase) * r.width
                        ctx.fill(Path(CGRect(x: gx - 1, y: r.minY, width: 2, height: 6)), with: .color(ink.opacity(0.85)))
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { gs in
                    guard pressGate.admit(gs.startLocation) else { return }
                    let r = MotionPadSurface.area(g.size)
                    if !pressing { pressing = true; face.begin(); face.set("mp.touch", 1) }
                    face.set("mp.x", Double(min(max((gs.location.x - r.minX) / max(r.width, 1), 0), 1)) * 100)
                    face.set("mp.y", Double(min(max((r.maxY - gs.location.y) / max(r.height, 1), 0), 1)) * 100)
                }
                .onEnded { gs in
                    guard pressGate.end(gs.startLocation) else { return }
                    if pressing {
                        face.set("mp.touch", 0)
                        face.end()
                    }
                    pressing = false
                })
            .accessibilityElement()
            .accessibilityLabel("Effect pad")
            .accessibilityValue("X \(Int(x * 100)) percent, Y \(Int(y * 100)) percent" + (on ? ", playing" : ""))
        }
    }

    /// The pad inside the glass (room above for Y's name and below for X's and the lamps).
    static func area(_ size: CGSize) -> CGRect { CGRect(x: 14, y: 24, width: max(1, size.width - 28), height: max(1, size.height - 50)) }
}
