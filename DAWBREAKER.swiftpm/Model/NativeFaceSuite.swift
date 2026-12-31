// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The suite layout: a whole plug-in on one face (FINISHER, STEREO SPREAD)
//
//   header    ⏻ DAWBREAKER            ‹  NAME  ›             A / B   ↶  ↷   •••   ✕
//   row       the pages as pills (FINISHER), or the preset menu (STEREO SPREAD), and its right side
//   display   the face's own panels (`FaceDesign.draw` into `Layout.graph`)   │ OUTPUT column
//   footer    words, switches and menus left and right
//
// The OUTPUT column (integrated loudness, L / R meters, true peak, Reset) reads the slot's real
// output (`FaceOutput`, measured by the host). A picked point's HUD is a card floating over the
// display's lower left (lower right when the point would sit under it), never a strip: its
// title row (⏻ name … More ›  ✕), its rings and sliders, a line of switches and menus along its
// foot. A tap on the display away from every point puts it away. Design units are the
// mock-ups' (a 1072 × 622 face); everything scales with the window.

/// A word, switch or menu in the suite's rows and on a HUD card's foot line.
enum SuiteItem: Equatable {
    /// Plain words.
    case text(String)
    /// A switch parameter and its name: bright when on, dim when off.
    case toggle(String, String)
    /// A choice parameter, named on the face ("Mode Tube ⌄"; an empty name shows the value only).
    case menu(String, String)
    /// One of the face's own keys: its code (`FaceDesign.tapLocal`), its words, lit or not.
    case local(Int, String, Bool)
    /// The preset menu: the loaded preset's name and ⌄.
    case presets
    /// The words between the item before and the next (in place of the row's own separator).
    case then(String)
}

/// What leaves the slot, measured by the host for the OUTPUT column and the stereo readings.
struct FaceOutput: Equatable {
    /// Integrated loudness (LUFS) since the last Reset.
    var lufs: Float = -120
    /// Momentary loudness now (LUFS).
    var momentary: Float = -120
    /// The highest true peak since the last Reset (dBTP).
    var truePeak: Float = -120
    /// Each side's level now (dBFS, peak with a fall).
    var left: Float = -120, right: Float = -120
    /// +1 alike … −1 opposed; nil while there is no sound to compare.
    var correlation: Float? = nil
    /// −1 left … +1 right by energy; nil in silence.
    var balance: Float? = nil
    /// The two sides differ (false: mono, or silence).
    var stereo = false
    /// Momentary loudness, oldest first, one value every `historyStep` seconds.
    var history: [Float] = []
    static let historyStep = 0.1
    static let historyLength = 240
}

enum SuiteTone {
    static let top = FaceInk.rgb(48, 50, 54)
    static let bottom = FaceInk.rgb(32, 34, 37)
    static let rule = FaceInk.rgb(60, 62, 66)
    static let panel = FaceInk.rgb(26, 28, 31)
    static let panelEdge = FaceInk.rgb(50, 53, 57)
    static let pill = FaceInk.rgb(60, 64, 69)
    static let pillEdge = FaceInk.rgb(78, 82, 88)
    static let ringTrack = FaceInk.rgb(84, 88, 94)
    static let segmentOff = FaceInk.rgb(65, 68, 72)
    static let green = FaceInk.rgb(24, 228, 156)
    static let cyan = FaceInk.rgb(2, 197, 233)
    static let violet = FaceInk.rgb(174, 83, 255)
    static let orange = FaceInk.rgb(255, 146, 27)
    static let amber = FaceInk.rgb(255, 193, 55)
    static let red = FaceInk.rgb(255, 72, 88)
    static let dash = FaceInk.rgb(196, 170, 96)
    static let bands = [green, cyan, violet, orange]
}

extension NativeFaceEngine {
    /// The mock-ups' face, design units.
    static let suiteSize = CGSize(width: 1072, height: 622)

    func suiteLayout(_ size: CGSize) -> Layout {
        let k = max(0.05, min(1.6, min(size.width / Self.suiteSize.width, size.height / Self.suiteSize.height)))
        let bar = CGRect(x: 0, y: 0, width: size.width, height: 57 * k)
        // The face's own region: right of it the OUTPUT column, under it the footer.
        let region = CGRect(x: 20 * k, y: 112 * k, width: max(10, size.width - 164 * k), height: max(10, size.height - 167 * k))
        return Layout(k: k, size: size, bar: bar, display: region, graph: region,
                      strip: CGRect(x: 0, y: size.height, width: size.width, height: 0))
    }

    private var output: FaceOutput { (design as? FaceFed)?.feed?.output ?? FaceOutput() }

    func suiteScene(_ size: CGSize, _ p: FaceParams) -> FaceScene {
        var s = FaceScene()
        s.crayon = crayon
        s.spatialSpectrum = spatialSpectrum
        let L = suiteLayout(size), k = L.k
        hits.removeAll(keepingCapacity: true)
        // The face: a soft fall from the header's grey to the footer's.
        let slices = 8
        for i in 0..<slices {
            let y0 = size.height * CGFloat(i) / CGFloat(slices), y1 = size.height * CGFloat(i + 1) / CGFloat(slices)
            s.fill(CGRect(x: 0, y: y0, width: size.width, height: y1 - y0 + 0.5), SuiteTone.top.mix(SuiteTone.bottom, Double(i) / Double(slices - 1)))
        }
        suiteHeader(&s, L, p)
        suiteRow(&s, L, p)
        nodes = design.draw(&s, graph: L.graph, k: k, p: p, picked: hudIndex)
        syncHUDAnchor(L)
        // (A suite face is handed the open HUD's number as `picked`, not a point's index.)
        for (r, code) in s.localKeys { hits.append((r, .local(code))) }
        drawNodes(&s, k)
        suiteOutput(&s, L)
        suiteFooter(&s, L, p)
        if openT > 0.001 { suiteCard(&s, L, p) }
        return s
    }

    // MARK: Header

    private func suiteHeader(_ s: inout FaceScene, _ L: Layout, _ p: FaceParams) {
        let k = L.k, w = L.size.width, mid = 34 * k
        s.fill(CGRect(x: 0, y: 57 * k, width: w, height: max(1, 0.8 * k)), SuiteTone.rule)
        // ⏻ DAWBREAKER: the slot's power.
        drawPower(&s, CGPoint(x: 22 * k, y: mid), 7.5 * k, slotOn ? SuiteTone.cyan : FaceTone.ink3)
        hits.append((CGRect(x: 4 * k, y: 0, width: 34 * k, height: 57 * k), .power(nil)))
        s.text("DAWBREAKER", CGPoint(x: 39 * k, y: mid + 5 * k), 13.5 * k, .bold, FaceTone.ink)
        // ‹ NAME ›: the presets, one by one or from the menu.
        let cx = w / 2
        s.text(design.name, CGPoint(x: cx, y: mid + 7.5 * k), 21 * k, .bold, FaceTone.ink, .center)
        let half = max(FaceMetrics.width(design.name, 21 * k, bold: true) / 2 + 40 * k, 120 * k)
        for (x, dir) in [(cx - half, CGFloat(1)), (cx + half, CGFloat(-1))] {
            s.line([CGPoint(x: x + 3.5 * k * dir, y: mid - 7 * k), CGPoint(x: x - 3.5 * k * dir, y: mid),
                    CGPoint(x: x + 3.5 * k * dir, y: mid + 7 * k)], 1.7 * k, FaceTone.ink2)
            hits.append((CGRect(x: x - 18 * k, y: 0, width: 36 * k, height: 57 * k), dir > 0 ? .prev : .next))
        }
        hits.append((CGRect(x: cx - half + 18 * k, y: 0, width: 2 * half - 36 * k, height: 57 * k), .name))
        // A / B   ↶ ↷   •••   ✕
        let ab = w - 236 * k
        s.text("A / B", CGPoint(x: ab, y: mid + 4.5 * k), 13 * k, .bold, FaceTone.ink2, .center)
        hits.append((CGRect(x: ab - 26 * k, y: 0, width: 52 * k, height: 57 * k), .compare))
        for (x, mirror, hit) in [(w - 184 * k, CGFloat(1), Hit.undo), (w - 146 * k, CGFloat(-1), Hit.redo)] {
            suiteArrow(&s, CGPoint(x: x, y: mid), mirror: mirror, k: k)
            hits.append((CGRect(x: x - 18 * k, y: 0, width: 36 * k, height: 57 * k), hit))
        }
        let dots = w - 97 * k
        for i in -1...1 { s.dot(CGPoint(x: dots + CGFloat(i) * 6.5 * k, y: mid + 1 * k), 2.1 * k, FaceTone.ink2) }
        hits.append((CGRect(x: dots - 22 * k, y: 0, width: 44 * k, height: 57 * k), .options))
        let xx = w - 48 * k
        s.line([CGPoint(x: xx - 6 * k, y: mid - 6 * k), CGPoint(x: xx + 6 * k, y: mid + 6 * k)], 2 * k, FaceTone.ink)
        s.line([CGPoint(x: xx - 6 * k, y: mid + 6 * k), CGPoint(x: xx + 6 * k, y: mid - 6 * k)], 2 * k, FaceTone.ink)
        hits.append((CGRect(x: xx - 20 * k, y: 0, width: 40 * k, height: 57 * k), .closeWindow))
    }

    /// Undo (mirror 1) or redo (−1): a hooked arrow.
    private func suiteArrow(_ s: inout FaceScene, _ c: CGPoint, mirror: CGFloat, k: CGFloat) {
        func m(_ q: CGPoint) -> CGPoint { CGPoint(x: c.x + (q.x - c.x) * mirror, y: q.y) }
        let r = 6 * k, o = CGPoint(x: c.x + 1.5 * k, y: c.y + 1.5 * k)
        var path = FaceGeometry.arc(o, r, from: -.pi * 0.95, to: .pi * 0.15, step: 0.2)
        path.insert(CGPoint(x: o.x - r, y: o.y - 0.5 * k), at: 0)
        s.line(path.map(m), 1.8 * k, FaceTone.ink2)
        let head = CGPoint(x: o.x - r, y: o.y - 1 * k)
        s.line([CGPoint(x: head.x - 3.5 * k, y: head.y - 3.5 * k), head, CGPoint(x: head.x + 3.5 * k, y: head.y - 3.5 * k)].map(m), 1.8 * k, FaceTone.ink2)
    }

    // MARK: The row under the header

    /// The pills' pitch and size (design units).
    static let pillWidth: CGFloat = 106
    static let pillHeight: CGFloat = 30

    private func suiteRow(_ s: inout FaceScene, _ L: Layout, _ p: FaceParams) {
        let k = L.k, w = L.size.width, y = 78 * k
        s.fill(CGRect(x: 15 * k, y: 100 * k, width: w - 27 * k, height: max(1, 0.8 * k)), SuiteTone.rule)
        let (left, right) = design.subheader(p)
        var x = 15 * k
        for (i, name) in design.tabs.enumerated() {
            let r = CGRect(x: x, y: y - Self.pillHeight / 2 * k, width: Self.pillWidth * k, height: Self.pillHeight * k)
            Self.pill(&s, r, name, on: i == design.tab, k: k)
            hits.append((r.insetBy(dx: 0, dy: -6 * k), .tab(i)))
            x += Self.pillWidth * k
        }
        if !left.isEmpty { suiteItems(&s, left, x: x + 5 * k, y: y + 4.5 * k, size: 12.5 * k, k: k, right: false, p: p, sep: " · ") }
        if !right.isEmpty { suiteItems(&s, right, x: w - 24 * k, y: y + 4.5 * k, size: 12.5 * k, k: k, right: true, p: p, sep: " • ") }
    }

    /// A page key: the shown one raised, with the face's colour under its word.
    static func pill(_ s: inout FaceScene, _ r: CGRect, _ name: String, on: Bool, k: CGFloat, ink: FaceInk = SuiteTone.cyan) {
        if on {
            s.round(r, 8 * k, SuiteTone.pillEdge)
            s.round(r.insetBy(dx: 1 * k, dy: 1 * k), 7 * k, SuiteTone.pill)
            let u = FaceMetrics.width(name, 13 * k, bold: true) + 24 * k
            s.round(CGRect(x: r.midX - u / 2, y: r.maxY - 3.2 * k, width: u, height: 2.2 * k), 1.1 * k, ink)
        }
        s.text(name, CGPoint(x: r.midX, y: r.midY + 4.6 * k), 13 * k, on ? .bold : .regular, on ? FaceTone.ink : FaceTone.ink2, .center)
    }

    // MARK: Words, switches and menus

    /// Draws `items` from `x` (or ending at `x` when `right`) on the baseline `y`; each switch,
    /// menu and key takes a press.
    func suiteItems(_ s: inout FaceScene, _ items: [SuiteItem], x: CGFloat, y: CGFloat, size: CGFloat, k: CGFloat,
                    right: Bool, p: FaceParams, sep: String) {
        struct Piece { var text: String; var ink: FaceInk; var hit: Hit?; var chevron: Bool; var sep: String? = nil }
        var pieces: [Piece] = []
        var nextSep: String?
        for item in items {
            let before = pieces.count
            switch item {
            case .then(let t):
                nextSep = t
                continue
            case .text(let t):
                pieces.append(Piece(text: t, ink: FaceTone.ink, hit: nil, chevron: false))
            case .toggle(let id, let label):
                guard p.has(id) else { continue }
                pieces.append(Piece(text: label, ink: p.on(id) ? FaceTone.ink : FaceTone.ink3, hit: .foot(.toggle(id, label)), chevron: false))
            case .menu(let id, let label):
                guard p.has(id) else { continue }
                let v = Self.shown(p.text(id))
                pieces.append(Piece(text: label.isEmpty ? v : label + " " + v, ink: FaceTone.ink, hit: .foot(.labeled(id, label)), chevron: true))
            case .local(let code, let t, let lit):
                pieces.append(Piece(text: t, ink: lit ? FaceTone.ink : FaceTone.ink3, hit: .local(code), chevron: false))
            case .presets:
                pieces.append(Piece(text: presetName, ink: FaceTone.ink2, hit: .name, chevron: true))
            }
            if pieces.count > before { pieces[before].sep = nextSep; nextSep = nil }
        }
        let seps = pieces.enumerated().map { i, piece in i == 0 ? "" : piece.sep ?? sep }
        let widths = pieces.map { FaceMetrics.width($0.text, size) + ($0.chevron ? 13 * k : 0) }
        let total = widths.reduce(0, +) + seps.map { FaceMetrics.width($0, size) }.reduce(0, +)
        var cx = right ? x - total : x
        for (i, piece) in pieces.enumerated() {
            if !seps[i].isEmpty {
                s.text(seps[i], CGPoint(x: cx, y: y), size, .regular, FaceTone.ink2)
                cx += FaceMetrics.width(seps[i], size)
            }
            s.text(piece.text, CGPoint(x: cx, y: y), size, .regular, piece.ink)
            let tw = FaceMetrics.width(piece.text, size)
            if piece.chevron {
                let vx = cx + tw + 7 * k, vy = y - size * 0.3
                s.line([CGPoint(x: vx - 3 * k, y: vy - 1.8 * k), CGPoint(x: vx, y: vy + 1.2 * k), CGPoint(x: vx + 3 * k, y: vy - 1.8 * k)], 1.3 * k, piece.ink)
            }
            if let h = piece.hit {
                hits.append((CGRect(x: cx - 4 * k, y: y - size - 8 * k, width: widths[i] + 8 * k, height: size + 16 * k), h))
            }
            cx += widths[i]
        }
    }

    // MARK: Footer

    private func suiteFooter(_ s: inout FaceScene, _ L: Layout, _ p: FaceParams) {
        let k = L.k, w = L.size.width, h = L.size.height
        s.fill(CGRect(x: 15 * k, y: h - 47 * k, width: w - 27 * k, height: max(1, 0.8 * k)), SuiteTone.rule)
        let (left, right) = design.footer(p)
        let y = h - 20 * k
        suiteItems(&s, left, x: 20 * k, y: y, size: 12 * k, k: k, right: false, p: p, sep: " · ")
        suiteItems(&s, right, x: w - 24 * k, y: y, size: 12 * k, k: k, right: true, p: p, sep: " • ")
    }

    // MARK: OUTPUT column

    private func suiteOutput(_ s: inout FaceScene, _ L: Layout) {
        let k = L.k, w = L.size.width, h = L.size.height, o = output
        s.fill(CGRect(x: w - 129 * k, y: 104 * k, width: max(1, 0.8 * k), height: h - 156 * k), SuiteTone.rule)
        let cx = w - 69 * k
        s.text("OUTPUT", CGPoint(x: cx, y: 124 * k), 9.5 * k, .semibold, FaceTone.ink2, .center)
        s.text(o.lufs > -70 ? FaceReadout.number(Double(o.lufs)) : "−∞", CGPoint(x: cx, y: 154 * k), 22 * k, .bold, FaceTone.ink, .center)
        s.text("LUFS-I", CGPoint(x: cx, y: 168 * k), 8.5 * k, .regular, FaceTone.ink3, .center)
        let lx = cx - 24.5 * k, rx = cx - 4.5 * k
        s.text("L", CGPoint(x: lx, y: 183 * k), 8.5 * k, .regular, FaceTone.ink2, .center)
        s.text("R", CGPoint(x: rx, y: 183 * k), 8.5 * k, .regular, FaceTone.ink2, .center)
        let top = 190 * k, bottom = h - 126 * k
        let pitch = 6.3 * k, cell = 4.4 * k
        var off: [CGRect] = [], green: [CGRect] = [], amber: [CGRect] = [], red: [CGRect] = []
        for (x, level) in [(lx, o.left), (rx, o.right)] {
            var y = bottom - cell
            while y >= top {
                let db = -60 * Double((y + cell / 2 - top) / (bottom - top))
                let r = CGRect(x: x - 7.5 * k, y: y, width: 15 * k, height: cell)
                if Double(level) < db { off.append(r) } else if db > -3 { red.append(r) } else if db > -12 { amber.append(r) } else { green.append(r) }
                y -= pitch
            }
        }
        for (list, ink) in [(off, SuiteTone.segmentOff), (green, SuiteTone.green), (amber, SuiteTone.amber), (red, SuiteTone.red)] where !list.isEmpty {
            var l = DrawLayer(ink); l.rects = list; s.shapes.add(l)
        }
        for i in 0...6 {
            let y = top + (bottom - top) * CGFloat(i) / 6
            s.text(i == 0 ? "0" : "−\(i * 10)", CGPoint(x: cx + 9 * k, y: y + 3 * k), 8.5 * k, .regular, FaceTone.ink3)
        }
        s.text(o.truePeak > -70 ? FaceReadout.number(Double(o.truePeak)) : "−∞", CGPoint(x: cx, y: h - 92 * k), 19 * k, .bold, FaceTone.ink, .center)
        s.text("dBTP", CGPoint(x: cx, y: h - 79 * k), 8.5 * k, .regular, FaceTone.ink3, .center)
        s.text("Reset", CGPoint(x: cx, y: h - 59 * k), 10 * k, .regular, FaceTone.ink2, .center)
        hits.append((CGRect(x: cx - 30 * k, y: h - 76 * k, width: 60 * k, height: 26 * k), .resetMeters))
    }

    // MARK: The HUD card

    static let cardPad: CGFloat = 22
    static let cardColumn: CGFloat = 128
    static let cardHeight: CGFloat = 147

    /// Where the card sits for `hud`: over the display's lower left, or its lower right when the
    /// picked point would be under it; More expands right with the base fixed.
    func suiteCard(_ L: Layout, _ hud: FaceHUD) -> (card: CGRect, base: CGFloat) {
        let k = L.k
        let n = CGFloat(max(hud.controls.count, 1))
        let base = (Self.cardPad * 2 + Self.cardColumn * (n - 1) + Self.ctlWidth) * k
        let extra = hud.more.isEmpty ? 0 : (14 + 80 * CGFloat(hud.more.count - 1) + Self.moreWidth + Self.cardPad) * k
        let width = base + extra * CGFloat(ease(moreT)), widest = base + extra
        let height = Self.cardHeight * k
        let g = L.graph
        // Test the fully open footprint when choosing the side so More cannot jump the
        // base underneath the picked point. Keep its left edge fixed as the wall reveals right.
        let lowerY = g.maxY - 36 * k - height
        let left = g.minX + 14 * k
        let right = min(L.size.width - 6 * k, max(left + widest, g.maxX - 14 * k))
        let leftCandidate = CGRect(x: left, y: lowerY, width: widest, height: height)
        let rightCandidate = CGRect(x: right - widest, y: lowerY, width: widest, height: height)
        var anchorLeft = leftCandidate.minX
        let at = hudAnchor(L)
        if leftCandidate.insetBy(dx: -12 * k, dy: -12 * k).contains(at) {
            anchorLeft = rightCandidate.minX
        }
        anchorLeft = min(max(anchorLeft, 6 * k), max(6 * k, L.size.width - 6 * k - widest))
        var y = lowerY
        if CGRect(x: anchorLeft, y: lowerY, width: widest, height: height).insetBy(dx: -12 * k, dy: -12 * k).contains(at) {
            let upperY = g.minY + 14 * k
            if !CGRect(x: anchorLeft, y: upperY, width: widest, height: height).insetBy(dx: -12 * k, dy: -12 * k).contains(at) { y = upperY }
        }
        let r = CGRect(x: anchorLeft, y: y + CGFloat(1 - ease(openT)) * 18 * k, width: width, height: height)
        return (r, base)
    }

    private func suiteCard(_ s: inout FaceScene, _ L: Layout, _ p: FaceParams) {
        let hud = design.hud(hudIndex ?? lastHUD, p)
        let k = L.k, a = hud.accent ?? design.accent
        cardAccent = a
        let (c, base) = suiteCard(L, hud)
        // The card is on top: the display's words and keys under it go (the host masks the scope).
        s.texts.removeAll { c.contains($0.at) }
        hits.removeAll { c.contains(CGPoint(x: $0.0.midX, y: $0.0.midY)) }
        s.cover = c
        // A flat smoked pane, not a raised plastic card. Blend the underlying
        // live graph in the existing Metal pass; no extra texture or clock.
        s.round(c, 12 * k, HUDSmoke.fill(solid: solidHUDGlass, clear: clearHUDGlass))
        s.roundEdge(c, 12 * k, max(1, 0.9 * k), HUDSmoke.edge)
        hits.append((c, .hudBody))
        if clearHUDGlass && !solidHUDGlass {
            s.round(CGRect(x: c.minX + 5 * k, y: c.minY + 4 * k, width: c.width - 10 * k, height: 30 * k), 4 * k, HUDSmoke.labelPlate)
        }
        // Title row: ⏻ name … More ›  ✕
        let baseLeft = c.minX
        let baseRight = baseLeft + base
        let hy = c.minY + 24 * k
        let powered = hud.power.map { p.on($0) } ?? slotOn
        drawPower(&s, CGPoint(x: baseLeft + 19 * k, y: hy - 5 * k), 7 * k, powered ? a : FaceTone.ink3)
        hits.append((CGRect(x: baseLeft + 2 * k, y: c.minY, width: 34 * k, height: 36 * k), .power(hud.power)))
        s.text(hud.title, CGPoint(x: baseLeft + 36 * k, y: hy), 13.5 * k, .bold)
        let xx = baseRight - 22 * k, xy = hy - 4.5 * k
        s.line([CGPoint(x: xx - 4.5 * k, y: xy - 4.5 * k), CGPoint(x: xx + 4.5 * k, y: xy + 4.5 * k)], 1.6 * k, FaceTone.ink)
        s.line([CGPoint(x: xx - 4.5 * k, y: xy + 4.5 * k), CGPoint(x: xx + 4.5 * k, y: xy - 4.5 * k)], 1.6 * k, FaceTone.ink)
        hits.append((CGRect(x: xx - 18 * k, y: c.minY, width: 36 * k, height: 36 * k), .close))
        if !hud.more.isEmpty {
            let word = moreOpen ? "‹ Less" : "More ›"
            let mx = xx - 26 * k
            s.text(word, CGPoint(x: mx, y: hy), 11.5 * k, .semibold, moreOpen ? a : FaceTone.ink2, .right)
            hits.append((CGRect(x: mx - 54 * k, y: c.minY, width: 60 * k, height: 36 * k), .more))
        }
        s.fill(CGRect(x: c.minX + 10 * k, y: c.minY + 36 * k, width: c.width - 20 * k, height: max(1, 0.8 * k)), HUDSmoke.seam)
        // Controls.
        for (i, ctl) in hud.controls.enumerated() {
            let cx = baseLeft + (Self.cardPad + Self.ctlWidth / 2 + Self.cardColumn * CGFloat(i)) * k
            suiteControl(&s, ctl, centre: cx, top: c.minY, k: k, p: p, a: a, clip: nil)
        }
        if !hud.more.isEmpty && moreT > 0.001 {
            let wall = CGRect(x: baseRight, y: c.minY, width: max(0, c.maxX - baseRight), height: c.height)
            s.fill(CGRect(x: baseRight, y: c.minY + 46 * k, width: max(1, 0.8 * k), height: c.height - 70 * k), HUDSmoke.seam, clip: wall)
            for (i, ctl) in hud.more.enumerated() {
                let cx = baseRight + (14 + Self.moreWidth / 2 + 80 * CGFloat(i)) * k
                guard cx + 46 * k <= c.maxX + 0.01 else { continue }
                suiteControl(&s, ctl, centre: cx, top: c.minY, k: k, p: p, a: a, clip: wall, small: true)
            }
        }
        // The foot line: the choice chip, the band's listen key, then the foot keys.
        var items: [SuiteItem] = []
        if let chip = hud.chip { items.append(.menu(chip, "Mode")) }
        if let listen = hud.listen { items.append(.toggle(listen, "Solo band")) }
        for f in hud.foot {
            switch f {
            case .toggle(let id, let label): items.append(.toggle(id, label))
            case .menu(let id): items.append(.menu(id, ""))
            case .labeled(let id, let label): items.append(.menu(id, label))
            case .reset(let label): items.append(.local(Self.resetCode, label, true))
            }
        }
        let before = hits.count
        suiteItems(&s, items, x: baseLeft + Self.cardPad * k, y: c.minY + 134 * k, size: 10.5 * k, k: k, right: false, p: p, sep: " • ")
        // Reset on a card resets the card's controls (not a key of the face's own).
        for i in before..<hits.count {
            if case .local(Self.resetCode) = hits[i].1 { hits[i].1 = .foot(.reset("Reset")) }
        }
    }

    static let resetCode = -1

    /// A ring or a slider on the card, centred on `centre`.
    private func suiteControl(_ s: inout FaceScene, _ ctl: FaceCtl, centre cx: CGFloat, top: CGFloat, k: CGFloat,
                              p: FaceParams, a: FaceInk, clip: CGRect?, small: Bool = false) {
        guard p.has(ctl.id) else { return }
        if clearHUDGlass && !solidHUDGlass { s.round(CGRect(x: cx - 42 * k, y: top + 42 * k, width: 84 * k, height: 85 * k), 5 * k, HUDSmoke.labelPlate, clip: clip) }
        let t = CGFloat(min(max(p.norm(ctl.id), 0), 1))
        let value = p.text(ctl.id).replacingOccurrences(of: " %", with: "%")
        let range = p.range(ctl.id), bipolar = range.lowerBound < 0 && range.upperBound > 0
        var text = FaceScene()
        text.text(ctl.label, CGPoint(x: cx, y: top + 56 * k), 11 * k, .regular, FaceTone.ink2, .center)
        switch ctl.style {
        case .ring:
            let c = CGPoint(x: cx, y: top + 93 * k), r = (small ? 23 : 27) * k, w = 4.5 * k
            let a0 = 0.75 * .pi, a1 = 2.25 * .pi
            s.line(FaceGeometry.arc(c, r, from: a0, to: a1), w, SuiteTone.ringTrack, round: true, clip: clip)
            let from = bipolar ? 1.5 * .pi : a0, to = a0 + (a1 - a0) * Double(t)
            if abs(to - from) > 0.01 { s.line(FaceGeometry.arc(c, r, from: min(from, to), to: max(from, to)), w, a, round: true, clip: clip) }
            text.text(value, CGPoint(x: c.x, y: c.y + 5 * k), (small ? 12 : 13.5) * k, .bold, FaceTone.ink, .center)
            hits.append((CGRect(x: cx - 46 * k, y: top + 40 * k, width: 92 * k, height: 88 * k), .ctl(ctl)))
        case .slider:
            let bw = (small ? 66 : 78) * k, y = top + 104 * k, h = 4 * k
            text.text(value, CGPoint(x: cx, y: top + 85 * k), (small ? 13 : 15.5) * k, .bold, FaceTone.ink, .center)
            let x0 = cx - bw / 2
            s.round(CGRect(x: x0, y: y - h / 2, width: bw, height: h), h / 2, SuiteTone.ringTrack)
            let at = x0 + bw * t, from = bipolar ? cx : x0
            if abs(at - from) > 0.5 { s.round(CGRect(x: min(at, from), y: y - h / 2, width: abs(at - from), height: h), h / 2, a) }
            s.round(CGRect(x: at - 1.6 * k, y: y - 6.5 * k, width: 3.2 * k, height: 13 * k), 1.6 * k, FaceTone.thumb)
            hits.append((CGRect(x: cx - 46 * k, y: top + 40 * k, width: 92 * k, height: 88 * k), .ctl(ctl)))
        }
        // Words in the widened part stay inside it.
        if let clip { s.texts += text.texts.filter { clip.minX <= $0.at.x - 20 * k } } else { s.texts += text.texts }
    }
}

// MARK: - Shared suite drawings (band columns, the stereo readings)

enum SuiteDraw {
    /// A panel: dark glass with a hairline edge.
    static func panel(_ s: inout FaceScene, _ r: CGRect, k: CGFloat) {
        s.round(r, 9 * k, SuiteTone.panelEdge)
        s.round(r.insetBy(dx: 1 * k, dy: 1 * k), 8 * k, SuiteTone.panel)
    }

    /// A small heading in capitals ("CORRELATION", "LOUDNESS HISTORY").
    static func heading(_ s: inout FaceScene, _ t: String, _ at: CGPoint, k: CGFloat, align: FaceAlign = .left) {
        s.text(t, at, 8.5 * k, .bold, FaceTone.ink2, align)
    }

    /// The scope's page keys: three pills centred on `midX`; the shown one raised.
    static func modeKeys(_ s: inout FaceScene, midX: CGFloat, y: CGFloat, mode: Int, k: CGFloat, code: (Int) -> Int) {
        let names = ["Polar Sample", "Polar Level", "Lissajous"]
        let w: CGFloat = 118 * k, h: CGFloat = 30 * k
        for (i, name) in names.enumerated() {
            let r = CGRect(x: midX - 1.5 * w + CGFloat(i) * w + 2 * k, y: y - h / 2, width: w - 4 * k, height: h)
            NativeFaceEngine.pill(&s, r, name, on: SuiteScope.order[i] == mode, k: k, ink: SuiteTone.green)
            s.localKeys.append((r, code(SuiteScope.order[i])))
        }
    }

    /// CORRELATION: the name, the number (green above zero, amber below, a dash with no sound) and
    /// a bar from zero.
    static func correlation(_ s: inout FaceScene, _ r: CGRect, _ c: Float?, k: CGFloat) {
        let cx = r.midX
        heading(&s, "CORRELATION", CGPoint(x: cx, y: r.minY + 4 * k), k: k, align: .center)
        let ink = (c ?? 0) >= 0 ? SuiteTone.green : SuiteTone.amber
        s.text(c.map { String(format: "%+.2f", $0).replacingOccurrences(of: "-", with: "−") } ?? "—",
               CGPoint(x: cx, y: r.minY + 27 * k), 18 * k, .bold, c == nil ? FaceTone.ink3 : ink, .center)
        let bar = CGRect(x: cx - 4.5 * k, y: r.minY + 44 * k, width: 9 * k, height: max(20 * k, r.height - 50 * k))
        s.round(bar, 4.5 * k, SuiteTone.segmentOff.mix(SuiteTone.panel, 0.3))
        let zero = bar.midY
        if let c {
            let y = zero - CGFloat(c) * bar.height / 2
            s.round(CGRect(x: bar.minX + 1 * k, y: min(y, zero), width: bar.width - 2 * k, height: abs(zero - y)), 3.5 * k, ink)
        }
        s.fill(CGRect(x: bar.minX - 3 * k, y: zero - 0.5 * k, width: bar.width + 6 * k, height: max(1, 1 * k)), FaceTone.ink2)
        for (t, y) in [("+1", bar.minY), ("0", zero), ("−1", bar.maxY)] {
            s.text(t, CGPoint(x: bar.maxX + 9 * k, y: y + 3 * k), 8 * k, .regular, FaceTone.ink3)
        }
    }

    /// STEREO BALANCE: L … R, a centre tick, lit from the centre to the balance.
    static func balance(_ s: inout FaceScene, midX: CGFloat, y: CGFloat, width: CGFloat, _ b: Float?, k: CGFloat) {
        heading(&s, "STEREO BALANCE", CGPoint(x: midX, y: y - 16 * k), k: k, align: .center)
        s.text("L", CGPoint(x: midX - width / 2, y: y - 16 * k), 9.5 * k, .bold, FaceTone.ink2, .center)
        s.text("R", CGPoint(x: midX + width / 2, y: y - 16 * k), 9.5 * k, .bold, FaceTone.ink2, .center)
        let h = 6 * k
        s.round(CGRect(x: midX - width / 2, y: y - h / 2, width: width, height: h), h / 2, SuiteTone.segmentOff)
        let v = CGFloat(b ?? 0), at = midX + v * width / 2
        if abs(at - midX) > 0.5 { s.round(CGRect(x: min(at, midX), y: y - h / 2, width: abs(at - midX), height: h), h / 2, SuiteTone.green) }
        s.fill(CGRect(x: midX - 0.6 * k, y: y - 8 * k, width: max(1, 1.2 * k), height: 16 * k), SuiteTone.green)
        if b != nil { s.dot(CGPoint(x: at, y: y), 4.5 * k, FaceTone.thumb) }
    }
}

/// The scope's grid and words, drawn by the face under the live picture (the host's scope view
/// draws only the sound: UI/StereoFieldScope.swift, chromeless).
enum SuiteScope {
    /// The pills' order on the face (Polar Sample, Polar Level, Lissajous) as scope modes.
    static let order = [StereoScopeMode.sample.rawValue, StereoScopeMode.level.rawValue, StereoScopeMode.lissajous.rawValue]

    static func grid(_ s: inout FaceScene, _ r: CGRect, mode: Int, k: CGFloat) {
        let g = StereoScopeLayout(size: r.size, mode: StereoScopeMode(rawValue: mode) ?? .sample, chromeless: true)
        func at(_ p: CGPoint) -> CGPoint { CGPoint(x: r.minX + p.x, y: r.minY + p.y) }
        let ink = FaceTone.ink3.alpha(0.42)
        s.lines(g.grid.map { $0.map(at) }, max(0.7, 0.9 * k), ink)
        // The speakers' lines, dashed.
        for line in g.speakers {
            let a = at(line.0), b = at(line.1)
            let len = hypot(b.x - a.x, b.y - a.y), step = 6 * k
            guard len > 1 else { continue }
            var dashes: [[CGPoint]] = []
            var d: CGFloat = 0
            while d < len {
                let e = min(d + 3.5 * k, len)
                dashes.append([CGPoint(x: a.x + (b.x - a.x) * d / len, y: a.y + (b.y - a.y) * d / len),
                               CGPoint(x: a.x + (b.x - a.x) * e / len, y: a.y + (b.y - a.y) * e / len)])
                d += step
            }
            s.lines(dashes, max(0.8, 1 * k), SuiteTone.dash.alpha(0.8))
        }
        for (t, p) in g.labels {
            let q = at(p)
            s.text(t, CGPoint(x: q.x, y: q.y + 3.5 * k), 9.5 * k, .semibold, FaceTone.ink2, .center)
        }
    }
}
