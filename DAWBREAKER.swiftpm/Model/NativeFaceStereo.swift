// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Native face: STEREO SPREAD
//
// The display is the live vectorscope of the plug-in's output (Polar Sample, Polar Level,
// Lissajous, with the correlation meter and the balance mark; the host lays the scope's own view
// in `FaceScene.scope`). Under it, two tracks: WIDTH (0…200 %, 100 % marked) and BALANCE
// (L…R from the centre). Their points drag the parameter sideways; picking either opens the
// HUD with every control of the plug-in.

final class StereoSpreadFace: FaceDesign {
    let name = "STEREO SPREAD"
    let accent = FaceInk.rgb(84, 214, 190)

    /// Under the scope: the two tracks' row (design units).
    static let trackRow: CGFloat = 58

    func titles(_ p: FaceParams) -> (String, String) {
        ("", "")
    }

    /// No title row: the scope carries its own mode keys and title, the tracks their values.
    var titleRoom: CGFloat { 14 }
    var axisRoom: CGFloat { 10 }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: "Stereo spread",
                controls: [FaceCtl("im.width", "Width", .slider), FaceCtl("im.balance", "Balance", .slider),
                           FaceCtl("im.bassfreq", "Bass freq", .ring), FaceCtl("im.delay", "Delay", .ring)],
                more: [FaceCtl("im.output", "Output", .ring)],
                foot: [.toggle("im.bassmono", "Bass mono"), .toggle("im.monocheck", "Mono"), .toggle("im.phase", "Phase flip")])
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let row = Self.trackRow * k
        s.scope = CGRect(x: g.minX, y: g.minY, width: g.width, height: max(0, g.height - row))
        // The two tracks, side by side under the scope.
        let gap = 34 * k
        let w = (g.width - gap) / 2
        let y = g.maxY - 18 * k
        let width = CGRect(x: g.minX, y: y, width: w, height: 0)
        let balance = CGRect(x: g.minX + w + gap, y: y, width: w, height: 0)
        var nodes: [FaceNode] = []
        nodes.append(track(&s, width, k: k, label: "Width", p: p, param: "im.width", from: 0, mark: 0.5,
                           picked: picked == 0, hud: 0))
        nodes.append(track(&s, balance, k: k, label: "Balance", p: p, param: "im.balance", from: 0.5, mark: 0.5,
                           picked: picked == 1, hud: 0, ends: ("L", "R")))
        return nodes
    }

    /// One track: its name over its left end, its value over its right end, a rail lit from
    /// `from` (0…1 along it) to the value, a tick at `mark`, and the point that drags it.
    private func track(_ s: inout FaceScene, _ r: CGRect, k: CGFloat, label: String, p: FaceParams,
                       param: String, from: Double, mark: Double, picked: Bool, hud: Int,
                       ends: (String, String)? = nil) -> FaceNode {
        let inset = 9 * k
        let x0 = r.minX + inset, x1 = r.maxX - inset
        let t = min(max(p.norm(param), 0), 1)
        func x(_ u: Double) -> CGFloat { x0 + (x1 - x0) * CGFloat(u) }
        s.text(label, CGPoint(x: x0, y: r.minY - 16 * k), 12 * k, .semibold, FaceTone.ink2)
        s.text(p.text(param), CGPoint(x: x1, y: r.minY - 16 * k), 12 * k, .bold, FaceTone.ink, .right)
        if let ends {
            s.text(ends.0, CGPoint(x: x0 - 9 * k, y: r.minY + 4 * k), 11 * k, .medium, FaceTone.ink3, .right)
            s.text(ends.1, CGPoint(x: x1 + 9 * k, y: r.minY + 4 * k), 11 * k, .medium, FaceTone.ink3)
        }
        let rail = 4 * k
        s.round(CGRect(x: x0, y: r.minY - rail / 2, width: x1 - x0, height: rail), rail / 2, FaceTone.track.alpha(0.55))
        let a = x(min(from, t)), b = x(max(from, t))
        if b - a > 0.5 { s.round(CGRect(x: a, y: r.minY - rail / 2, width: b - a, height: rail), rail / 2, accent.alpha(picked ? 1 : 0.85)) }
        s.fill(CGRect(x: x(mark) - 0.75 * k, y: r.minY - 7 * k, width: 1.5 * k, height: 14 * k), FaceTone.ink2.alpha(0.8))
        return FaceNode(at: CGPoint(x: x(t), y: r.minY), hud: hud, dragX: param, spanX: (x1 - x0) / k)
    }

    func tapHUD(at: CGPoint, graph: CGRect, p: FaceParams) -> Int? { nil }
}

enum StereoFaces {
    static let names = ["STEREO SPREAD"]

    static func make(_ name: String) -> FaceDesign? {
        name == "STEREO SPREAD" ? StereoSpreadFace() : nil
    }
}
