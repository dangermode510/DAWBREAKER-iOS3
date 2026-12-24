// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Native faces: before and after, one lane over the other
//
// DOWNSHIFT and SWINGSHIFT draw the slot's input in the upper lane (grey: Original, Straight) and
// its output in the lower one, in the face's colour (Half speed, Swung), the last seconds of each
// from the same `FaceHistory`, on one grid of sixteen columns. A point on each lane opens the
// face's one card; the lower point drags the setting that changes the lower lane (DOWNSHIFT's
// Mix up and down, SWINGSHIFT's Swing sideways).

final class LaneFace: FaceDesign, FaceFed {
    let name: String
    let accent: FaceInk
    var feed: FaceFeed?
    let upper: String
    /// The lower lane's name for the face's values ("Half speed").
    let lower: (FaceParams) -> String
    let card: FaceHUD
    let dragX: String?
    let dragY: String?
    /// The options menu's extra settings (switches and choices the card has no room for).
    let extra: [String]
    var titleRoom: CGFloat { 0 }
    var axisRoom: CGFloat { 0 }

    init(_ name: String, _ accent: FaceInk, upper: String, lower: @escaping (FaceParams) -> String, hud: FaceHUD,
         dragX: String? = nil, dragY: String? = nil, settings: [String] = []) {
        self.name = name
        self.accent = accent
        self.upper = upper
        self.lower = lower
        self.card = hud
        self.dragX = dragX
        self.dragY = dragY
        self.extra = settings
    }

    func titles(_ p: FaceParams) -> (String, String) { ("", "") }
    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD { card }
    func settings(_ hud: Int?, _ p: FaceParams) -> [String] { extra }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        // The display from the bar down (no title row): the lanes' box as the mock-ups lay it.
        let d = CGRect(x: g.minX - 17 * k, y: g.minY, width: g.width + 34 * k, height: g.height)
        let box = CGRect(x: d.minX + 16.5 * k, y: d.minY + d.height * 0.084, width: d.width - 37.5 * k, height: d.height * 0.85)
        let split = box.midY
        FaceGrid.draw(&s, box, columns: 16, rows: 2, k: k, ink: FaceTone.grid)
        let lanes = [CGRect(x: box.minX, y: box.minY, width: box.width, height: split - box.minY),
                     CGRect(x: box.minX, y: split, width: box.width, height: box.maxY - split)]
        let names = [upper, lower(p)]
        var nodes: [FaceNode] = []
        for (i, lane) in lanes.enumerated() {
            let mid = lane.midY, amp = lane.height * 0.58
            s.line([CGPoint(x: lane.minX, y: mid), CGPoint(x: lane.maxX, y: mid)], max(0.6, 0.7 * k), FaceTone.ink3.alpha(0.5))
            MeterDraw.wave(&s, feed?.history, x0: lane.minX, x1: lane.maxX, mid: mid, amp: amp, output: i == 1,
                           ink: i == 0 ? FaceTone.ink2.alpha(0.82) : accent.alpha(0.9), clip: lane)
            s.text(names[i], CGPoint(x: lane.minX + 3 * k, y: lane.minY + 24 * k), 14 * k, .regular, FaceTone.ink)
            let x = lane.minX + lane.width * (i == 0 ? 0.26 : 0.625)
            nodes.append(i == 0 ? FaceNode(at: CGPoint(x: x, y: mid), hud: 0, ink: FaceTone.ink2)
                                : FaceNode(at: CGPoint(x: x, y: mid), hud: 0, dragX: dragX, dragY: dragY, spanX: 400, spanY: 200))
        }
        return nodes
    }
}

enum LaneFaces {
    static let names = ["DOWNSHIFT", "SWINGSHIFT"]
    static let gold = FaceInk.rgb(240, 182, 22)
    static let green = FaceInk.rgb(22, 214, 140)

    /// DOWNSHIFT's gears (DownshiftMath.gears: 1.5×, 2×, 4×) as the lower lane names them.
    static let speeds = ["Two-thirds speed", "Half speed", "Quarter speed"]

    static func make(_ name: String) -> FaceDesign? {
        switch name {
        case "DOWNSHIFT":
            return LaneFace(name, gold, upper: "Original",
                            lower: { p in speeds[min(max(Int(p.value("downshift.gear").rounded()), 0), speeds.count - 1)] },
                            hud: FaceHUD(title: "Original", power: "downshift.power", chip: "downshift.loop",
                                         controls: [FaceCtl("downshift.smooth", "Smooth", .ring), FaceCtl("downshift.bandlow", "Band low", .slider),
                                                    FaceCtl("downshift.bandhigh", "Band high", .slider), FaceCtl("downshift.mix", "Mix", .slider)],
                                         foot: [.menu("downshift.gear")]),
                            dragY: "downshift.mix",
                            settings: ["downshift.smoothmode", "downshift.bandsolo", "downshift.fadein", "downshift.fadeout"])
        case "SWINGSHIFT":
            return LaneFace(name, green, upper: "Straight", lower: { _ in "Swung" },
                            hud: FaceHUD(title: "Straight", chip: "swing.grid",
                                         controls: [FaceCtl("swing.amount", "Swing", .slider), FaceCtl("swing.grain", "Grain", .slider),
                                                    FaceCtl("swing.mix", "Mix", .slider)],
                                         foot: [.menu("swing.mode")]),
                            dragX: "swing.amount")
        default:
            return nil
        }
    }
}
