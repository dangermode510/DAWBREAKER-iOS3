// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Native face: STEREO SPREAD on the suite layout
//
// The preset menu under the header, the output's format at the right of that row. The display
// is the live stereo field of the plug-in's output (Polar Sample, Polar Level, Lissajous: the
// face draws the pills, grid and words, the host's scope view the sound), the correlation beside
// it and the balance under it. A tap on the field opens the Spread HUD: Width, Bass freq, Delay,
// More widens to Balance and Output; Bass mono, Mono audition, Phase flip and Reset on its foot.

final class StereoSpreadFace: FaceDesign, FaceFed {
    let name = "STEREO SPREAD"
    let accent = SuiteTone.cyan
    var feed: FaceFeed?
    var suite: Bool { true }
    /// The field's picture (`StereoScopeMode.rawValue`).
    private(set) var scopeMode = StereoScopeMode.level.rawValue
    /// The pills' codes (`SuiteItem.local`): this + a scope mode.
    static let scopeKey = 100

    func titles(_ p: FaceParams) -> (String, String) { ("", "") }

    func tapLocal(_ code: Int) {
        if (Self.scopeKey...(Self.scopeKey + 2)).contains(code) { scopeMode = code - Self.scopeKey }
    }

    func subheader(_ p: FaceParams) -> (left: [SuiteItem], right: [SuiteItem]) {
        let o = feed?.output ?? FaceOutput()
        return ([.presets], [.text(o.stereo ? "Stereo" : "Mono"), .text("Post")])
    }

    func footer(_ p: FaceParams) -> (left: [SuiteItem], right: [SuiteItem]) {
        ([.text("Width " + p.text("im.width").replacingOccurrences(of: " %", with: "%")),
          .text("Bass mono " + (p.on("im.bassmono") ? "below " + p.text("im.bassfreq") : "Off"))],
         [.toggle("im.monocheck", "Mono"), .toggle("im.phase", "Phase flip")])
    }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: "Spread",
                controls: [FaceCtl("im.width", "Width", .ring), FaceCtl("im.bassfreq", "Bass freq", .ring), FaceCtl("im.delay", "Delay", .ring)],
                more: [FaceCtl("im.balance", "Balance", .ring), FaceCtl("im.output", "Output", .ring)],
                foot: [.toggle("im.bassmono", "Bass mono"), .toggle("im.monocheck", "Mono audition"), .toggle("im.phase", "Phase flip"),
                       .reset("Reset")])
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let side = 99 * k
        let field = CGRect(x: g.minX, y: g.minY + 42 * k, width: g.width - side, height: g.height - 94 * k)
        SuiteDraw.modeKeys(&s, midX: field.midX, y: g.minY + 16 * k, mode: scopeMode, k: k) { Self.scopeKey + $0 }
        SuiteDraw.panel(&s, field, k: k)
        if picked != nil { s.roundEdge(field, 9 * k, max(1, 1.2 * k), accent.alpha(0.7)) }
        let inner = field.insetBy(dx: 2 * k, dy: 2 * k)
        SuiteScope.grid(&s, inner, mode: scopeMode, k: k)
        s.scope = inner
        s.scopeMode = scopeMode
        let o = feed?.output ?? FaceOutput()
        SuiteDraw.correlation(&s, CGRect(x: field.maxX + 16 * k, y: field.minY + 6 * k, width: side - 16 * k, height: field.height + 36 * k),
                              o.correlation, k: k)
        SuiteDraw.balance(&s, midX: field.midX, y: g.maxY - 16 * k, width: 313 * k, o.balance, k: k)
        return []
    }

    /// The field opens the Spread HUD.
    func tapHUD(at: CGPoint, graph g: CGRect, p: FaceParams) -> Int? {
        at.y > g.minY + 34 * k(g) ? 0 : nil
    }

    private func k(_ g: CGRect) -> CGFloat { max(0.5, min(1.6, g.width / 908)) }
}

enum StereoFaces {
    static let names = ["STEREO SPREAD"]

    static func make(_ name: String) -> FaceDesign? {
        name == "STEREO SPREAD" ? StereoSpreadFace() : nil
    }
}
