// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Control surfaces: what the song looks like → the surface's lights, motors and displays
//
// `frame` compares the state last sent with the state now and returns only the messages that
// change something (a fader moved by automation, a mute lit, a name renamed), so a quiet song
// sends next to nothing. Meters are sent every frame while they move. A fader the hand is on
// (`touched`) is never moved under it. Pure; tools/controlsurfaces/check.sh checks every byte.

enum SurfaceEncoder {
    typealias Messages = [[UInt8]]

    // MARK: Hello and goodbye

    /// Sent when the surface connects: the handshake or mode switch, and a clean slate.
    static func greeting(_ config: SurfaceConfig) -> Messages {
        guard let model = config.model else { return [] }
        switch model.proto {
        case .mixer, .mixerExtender:
            let id: UInt8 = model.proto == .mixer ? 0x14 : 0x15
            var m: Messages = [[0xF0, 0, 0, 0x66, id, 0x00, 0xF7]]                   // device query
            m.append([0xF0, 0, 0, 0x66, id, 0x21, 0x00, 0xF7])                         // LCD meters off
            for i in 0..<8 { m.append([0xF0, 0, 0, 0x66, id, 0x20, UInt8(i), 0x03, 0xF7]) } // signal LED + peak hold
            if model.proto == .mixer { m.append([0x90, 0x72, 0x7F]) }                   // BEATS light (bars / beats display)
            return m
        case .console:
            return [[0x90, 0x00, 0x00]]
        case .grid:
            switch model.grid {
            case .programmer:
                if model.gridProduct == 0x10 { return [[0xF0, 0x00, 0x20, 0x29, 0x02, 0x10, 0x2C, 0x03, 0xF7]] }
                return [[0xF0, 0x00, 0x20, 0x29, 0x02, model.gridProduct, 0x0E, 0x01, 0xF7]]
            case .second:
                return [[0xF0, 0x00, 0x20, 0x29, 0x02, 0x18, 0x22, 0x00, 0xF7]]
            case .first:
                return [[0xB0, 0x00, 0x00], [0xB0, 0x00, 0x01]]
            }
        case .padKeyboard:
            return [[0xF0, 0x42, 0x40, 0x6E, 0x00, 0x00, 0x00, 0x01, 0xF7]]
        case .wide24, .desk32, .encoders32, .learned, .recordLight:
            return []
        }
    }

    /// Sent when the surface is removed or switched off: lights off, faders down, back to its own mode.
    static func farewell(_ config: SurfaceConfig, last: SurfaceState?) -> Messages {
        guard let model = config.model else { return [] }
        var blank = SurfaceState()
        blank.strips = Array(repeating: SurfaceStrip(), count: model.strips)
        var m = last.map { frame(config, old: $0, new: blank, touched: [], tick: 1) } ?? []
        switch model.proto {
        case .grid:
            if model.grid == .programmer && model.gridProduct != 0x10 {
                m.append([0xF0, 0x00, 0x20, 0x29, 0x02, model.gridProduct, 0x0E, 0x00, 0xF7])
            } else if model.grid == .first {
                m.append([0xB0, 0x00, 0x00])
            }
        case .padKeyboard:
            m.append([0xF0, 0x42, 0x40, 0x6E, 0x00, 0x00, 0x00, 0x00, 0xF7])
        default: break
        }
        return m
    }

    // MARK: One frame

    /// What to send to bring the surface from `old` (nil = unknown: send everything) to `new`.
    /// `tick` counts frames (20 a second): the console protocol's ping goes every 20th.
    static func frame(_ config: SurfaceConfig, old: SurfaceState?, new: SurfaceState, touched: Set<Int>, tick: Int) -> Messages {
        guard let model = config.model else { return [] }
        var out: Messages = []
        switch model.proto {
        case .mixer, .mixerExtender: mixer(model, old, new, touched, &out)
        case .console:
            if tick % 20 == 0 { out.append([0x90, 0x00, 0x00]) }
            console(old, new, touched, &out)
        case .wide24: wide24(old, new, touched, &out)
        case .desk32: desk32(old, new, &out)
        case .encoders32: encoders32(old, new, &out)
        case .grid: grid(model, old, new, &out)
        case .padKeyboard: padKeyboard(old, new, &out)
        case .learned: learned(config, old, new, touched, &out)
        case .recordLight:
            if old?.recording != new.recording {
                let on = new.recording
                let status = config.lightKind == 0xB0 ? 0xB0 | config.lightChannel : (on ? 0x90 : 0x80) | config.lightChannel
                out.append([status, config.lightNumber & 0x7F, on ? 0x7F : 0x00])
            }
        }
        return out
    }

    private static func strip(_ s: SurfaceState?, _ i: Int) -> SurfaceStrip? {
        guard let s, i < s.strips.count else { return nil }
        return s.strips[i]
    }

    // MARK: Mixer protocol

    static let mixerLights: [SurfaceFunction: UInt8] = [
        .assignTrack: 0x28, .assignSends: 0x29, .assignPan: 0x2A, .assignPlugin: 0x2B, .flip: 0x32,
        .autoRead: 0x4A, .autoWrite: 0x4B, .autoTrim: 0x4C, .autoTouch: 0x4D, .autoLatch: 0x4E,
        .cycle: 0x56, .punch: 0x57, .click: 0x59, .soloClear: 0x5A,
        .stop: 0x5D, .play: 0x5E, .record: 0x5F, .zoom: 0x64, .scrub: 0x65, .shift: 0x46, .option: 0x47,
    ]

    /// The 7-segment displays' character code (digits and capitals; +0x40 lights the dot).
    static func segment(_ c: Character, dot: Bool) -> UInt8 {
        var v: UInt8 = 0x20
        if let a = c.asciiValue {
            switch a {
            case 0x40...0x5F: v = a - 0x40
            case 0x60...0x7F: v = a - 0x60
            case 0x20...0x3F: v = a
            default: v = 0x20
            }
        }
        return dot ? v | 0x40 : v
    }

    /// Characters of a dotted display string, right to left, each with whether a dot follows it.
    static func digitsRightToLeft(_ s: String, count: Int) -> [(Character, Bool)] {
        var cells: [(Character, Bool)] = []
        for ch in s {
            if ch == ".", !cells.isEmpty { cells[cells.count - 1].1 = true } else { cells.append((ch, false)) }
        }
        while cells.count < count { cells.insert((" ", false), at: 0) }
        return Array(cells.suffix(count).reversed())
    }

    /// A knob ring in the mixer protocol: mode in bits 4–5, position 1–11 in bits 0–3 (0 = dark).
    static func mixerRing(_ s: SurfaceStrip) -> UInt8 {
        guard s.exists else { return 0 }
        let pos = UInt8(1 + Int((min(max(s.ring, 0), 1) * 10).rounded()))
        switch s.ringStyle {
        case .dot: return pos
        case .centred: return 0x10 | pos
        case .fill: return s.ring <= 0 ? 0 : 0x20 | pos
        }
    }

    /// The mixer protocol's meter step (0…12) for 0…1 of the meter.
    static func mixerMeter(_ v: Double) -> UInt8 { UInt8((min(max(v, 0), 1) * 12).rounded()) }

    private static func mixer(_ model: SurfaceModel, _ old: SurfaceState?, _ new: SurfaceState, _ touched: Set<Int>, _ out: inout Messages) {
        let id: UInt8 = model.proto == .mixer ? 0x14 : 0x15
        // Display: two rows of 56, seven characters per strip.
        func row(_ s: SurfaceState, top: Bool) -> String {
            if top && !s.message.isEmpty { return SurfaceMath.fit(s.message, 56) }
            var r = ""
            for i in 0..<8 {
                let st = i < s.strips.count ? s.strips[i] : SurfaceStrip()
                r += SurfaceMath.short(st.exists ? (top ? st.name : st.value) : "", 6) + " "
            }
            return r
        }
        for (offset, top) in [(0, true), (56, false)] {
            let text = row(new, top: top)
            if old.map({ row($0, top: top) }) != text {
                out.append([0xF0, 0, 0, 0x66, id, 0x12, UInt8(offset)] + Array(text.utf8) + [0xF7])
            }
        }
        for i in 0..<8 {
            let n = strip(new, i) ?? SurfaceStrip(), o = strip(old, i)
            let buttons: [(Bool, Bool?, UInt8)] = [(n.arm, o?.arm, 0x00), (n.solo, o?.solo, 0x08), (n.mute, o?.mute, 0x10), (n.select, o?.select, 0x18)]
            for (now, was, base) in buttons where now != was { out.append([0x90, base + UInt8(i), now ? 0x7F : 0x00]) }
            if !touched.contains(i), o?.fader != n.fader || o?.exists != n.exists {
                let (lsb, msb) = SurfaceMath.bytes14(n.exists ? n.fader : 0)
                out.append([0xE0 | UInt8(i), lsb, msb])
            }
            let ring = mixerRing(n)
            if o.map(mixerRing) != ring { out.append([0xB0, 0x30 + UInt8(i), ring]) }
            if n.meter > 0 || (o?.meter ?? 1) > 0 { out.append([0xD0, UInt8(i) << 4 | mixerMeter(n.meter)]) }
        }
        guard model.proto == .mixer else { return }
        if !touched.contains(SurfaceInput.master), old?.master != new.master {
            let (lsb, msb) = SurfaceMath.bytes14(new.master)
            out.append([0xE8, lsb, msb])
        }
        for (f, note) in mixerLights {
            let on = new.lights.contains(f)
            if old.map({ $0.lights.contains(f) }) != on { out.append([0x90, note, on ? 0x7F : 0x00]) }
        }
        if old?.timecode != new.timecode {
            let before = old.map { digitsRightToLeft($0.timecode, count: 10) }
            for (k, cell) in digitsRightToLeft(new.timecode, count: 10).enumerated() {
                if let b = before, b[k].0 == cell.0 && b[k].1 == cell.1 { continue }
                out.append([0xB0, 0x40 + UInt8(k), segment(cell.0, dot: cell.1)])
            }
        }
        if old?.assignment != new.assignment {
            let a = Array(SurfaceMath.fit(new.assignment, 2))
            out.append([0xB0, 0x4B, segment(a[0], dot: false)])
            out.append([0xB0, 0x4A, segment(a[1], dot: false)])
        }
    }

    // MARK: Console protocol

    /// (zone, port) of each light outside the strips.
    static let consoleLights: [SurfaceFunction: (UInt8, UInt8)] = [
        .assignTrack: (0x0B, 1), .assignPan: (0x0B, 2), .assignSends: (0x0B, 7),
        .rewind: (0x0E, 1), .forward: (0x0E, 2), .stop: (0x0E, 3), .play: (0x0E, 4), .record: (0x0E, 5),
        .cycle: (0x0F, 3), .punch: (0x0F, 4), .zoom: (0x0D, 2), .scrub: (0x0D, 5),
        .autoTrim: (0x18, 0), .autoLatch: (0x18, 1), .autoRead: (0x18, 2), .autoOff: (0x18, 3), .autoWrite: (0x18, 4), .autoTouch: (0x18, 5),
        .click: (0x1B, 0), .shift: (0x08, 1), .option: (0x08, 5),
    ]

    /// A knob ring in the console protocol's pattern table.
    static func consoleRing(_ s: SurfaceStrip) -> UInt8 {
        guard s.exists else { return 0 }
        let r = min(max(s.ring, 0), 1)
        switch s.ringStyle {
        case .dot: return 0x01 + UInt8((r * 10).rounded())
        case .centred: return 0x11 + UInt8((r * 10).rounded())
        case .fill: return 0x20 + UInt8((r * 11).rounded(.up))
        }
    }

    /// The console protocol's meter step (0…12) on its dB scale.
    static func consoleMeter(_ v: Double) -> UInt8 {
        let db = min(max(v, 0), 1) * 60 - 60
        let steps: [Double] = [-60, -50, -40, -30, -20, -14, -10, -8, -6, -4, -2, 0]
        var level: UInt8 = 0
        for (i, s) in steps.enumerated() where db >= s - 0.001 { level = UInt8(i + 1) }
        return v <= 0 ? 0 : level
    }

    /// Timecode digits for the console protocol, rightmost first (0–9, +0x10 for a dot).
    static func consoleDigits(_ s: String) -> [UInt8] {
        digitsRightToLeft(s, count: 8).enumerated().map { k, cell in
            let d = cell.0.wholeNumberValue.map(UInt8.init) ?? 0
            return k > 0 && cell.1 ? d | 0x10 : d
        }
    }

    private static func console(_ old: SurfaceState?, _ new: SurfaceState, _ touched: Set<Int>, _ out: inout Messages) {
        var zone: UInt8 = 0xFF
        func light(_ z: UInt8, _ p: UInt8, _ on: Bool) {
            if zone != z { out.append([0xB0, 0x0C, z]); zone = z }
            out.append([0xB0, 0x2C, (on ? 0x40 : 0x00) | p])
        }
        for i in 0..<8 {
            let n = strip(new, i) ?? SurfaceStrip(), o = strip(old, i)
            let ports: [(Bool, Bool?, UInt8)] = [(n.select, o?.select, 1), (n.mute, o?.mute, 2), (n.solo, o?.solo, 3), (n.arm, o?.arm, 7)]
            for (now, was, port) in ports where now != was { light(UInt8(i), port, now) }
            if !touched.contains(i), o?.fader != n.fader || o?.exists != n.exists {
                let (lsb, msb) = SurfaceMath.bytes14(n.exists ? n.fader : 0)
                out.append([0xB0, UInt8(i), msb]); out.append([0xB0, 0x20 + UInt8(i), lsb])
            }
            let ring = consoleRing(n)
            if o.map(consoleRing) != ring { out.append([0xB0, 0x10 + UInt8(i), ring]) }
            let name = SurfaceMath.short(n.exists ? n.name : "", 4)
            if o.map({ SurfaceMath.short($0.exists ? $0.name : "", 4) }) != name {
                out.append([0xF0, 0, 0, 0x66, 0x05, 0x00, 0x10, UInt8(i)] + Array(name.utf8) + [0xF7])
            }
            if n.meter > 0 || (o?.meter ?? 1) > 0 {
                let level = consoleMeter(n.meter)
                out.append([0xA0, UInt8(i), level]); out.append([0xA0, UInt8(i), 0x10 | level])
            }
        }
        for (f, zp) in consoleLights {
            let on = new.lights.contains(f)
            if old.map({ $0.lights.contains(f) }) != on { light(zp.0, zp.1, on) }
        }
        // The 2 × 40 display: names over values, five characters a strip, sent by zone (10 characters).
        func zones(_ s: SurfaceState) -> [String] {
            var top = "", bottom = ""
            for i in 0..<8 {
                let st = i < s.strips.count ? s.strips[i] : SurfaceStrip()
                top += SurfaceMath.short(st.exists ? st.name : "", 4) + " "
                bottom += SurfaceMath.short(st.exists ? st.value : "", 4) + " "
            }
            if !s.message.isEmpty { top = SurfaceMath.fit(s.message, 40) }
            let all = Array(top + bottom)
            return (0..<8).map { String(all[$0 * 10..<$0 * 10 + 10]) }
        }
        let now = zones(new), before = old.map(zones)
        var changed: [UInt8] = []
        for z in 0..<8 where before?[z] != now[z] { changed += [UInt8(z)] + Array(now[z].utf8) }
        var start = 0
        while start < changed.count {
            let end = min(changed.count, start + 44)                 // at most four zones a message
            out.append([0xF0, 0, 0, 0x66, 0x05, 0x00, 0x12] + Array(changed[start..<end]) + [0xF7])
            start = end
        }
        if old?.timecode != new.timecode {
            out.append([0xF0, 0, 0, 0x66, 0x05, 0x00, 0x11] + consoleDigits(new.timecode) + [0xF7])
        }
    }

    // MARK: 24-fader native mode

    static let wide24Lights: [SurfaceFunction: UInt8] = [
        .soloClear: 0x02, .flip: 0x03, .assignSends: 0x05, .assignPan: 0x09, .scrub: 0x0F, .shift: 0x14,
        .rewind: 0x15, .forward: 0x16, .stop: 0x17, .play: 0x18, .record: 0x19,
    ]
    /// The native mode's LED states: on 0x00, flashing 0x01, off 0x7F.
    static let wide24On: UInt8 = 0x00, wide24Off: UInt8 = 0x7F

    static func wide24Ring(_ s: SurfaceStrip) -> UInt8 {
        guard s.exists else { return 0 }
        let pos = UInt8((min(max(s.ring, 0), 1) * 15).rounded())
        switch s.ringStyle {
        case .dot: return pos
        case .centred: return 0x10 | pos
        case .fill: return 0x30 | pos
        }
    }

    private static func wide24(_ old: SurfaceState?, _ new: SurfaceState, _ touched: Set<Int>, _ out: inout Messages) {
        for i in 0..<24 {
            let n = strip(new, i) ?? SurfaceStrip(), o = strip(old, i)
            let base = UInt8((i / 8) << 5 | (i % 8) << 2)
            let buttons: [(Bool, Bool?, UInt8)] = [(n.select, o?.select, 1), (n.solo, o?.solo, 2), (n.mute, o?.mute, 3)]
            for (now, was, k) in buttons where now != was { out.append([0xB1, base | k, now ? wide24On : wide24Off]) }
            if !touched.contains(i), o?.fader != n.fader || o?.exists != n.exists {
                let v = Int((min(max(n.exists ? n.fader : 0, 0), 1) * 1023).rounded())
                out.append([0xB0, UInt8(i), UInt8(v >> 3)]); out.append([0xB0, 0x20 + UInt8(i), UInt8(v & 0x07) << 4])
            }
            let ring = wide24Ring(n)
            if o.map(wide24Ring) != ring { out.append([0xB0, 0x40 + UInt8(i), ring]) }
            if n.meter > 0 || (o?.meter ?? 1) > 0 { out.append([0xB0, 0x60 + UInt8(i), UInt8((min(max(n.meter, 0), 1) * 15).rounded())]) }
        }
        if !touched.contains(SurfaceInput.master), old?.master != new.master {
            let v = Int((min(max(new.master, 0), 1) * 1023).rounded())
            out.append([0xB0, 0x18, UInt8(v >> 3)]); out.append([0xB0, 0x38, UInt8(v & 0x07) << 4])
        }
        for (f, n) in wide24Lights {
            let on = new.lights.contains(f)
            if old.map({ $0.lights.contains(f) }) != on { out.append([0xB1, 0x60 | n, on ? wide24On : wide24Off]) }
        }
    }

    // MARK: 32-channel mini desk (lights echo the buttons' own messages)

    private static func desk32(_ old: SurfaceState?, _ new: SurfaceState, _ out: inout Messages) {
        for i in 0..<32 {
            let n = strip(new, i) ?? SurfaceStrip(), o = strip(old, i)
            let lights: [(Bool, Bool?, UInt8, UInt8)] = [(n.select, o?.select, 0xBE, 0x20), (n.mute, o?.mute, 0xBD, 0x00),
                                                         (n.arm, o?.arm, 0xBD, 0x20), (n.solo, o?.solo, 0xBD, 0x40)]
            for (now, was, status, base) in lights where now != was { out.append([status, base + UInt8(i), now ? 0x7F : 0x00]) }
        }
        for (cc, f) in SurfaceDecoder.desk32Buttons where f != .shift && cc != 0x56 {
            let on = new.lights.contains(f)
            if old.map({ $0.lights.contains(f) }) != on { out.append([0xBE, cc, on ? 0x7F : 0x00]) }
        }
    }

    // MARK: 32-knob encoder unit

    private static func encoders32(_ old: SurfaceState?, _ new: SurfaceState, _ out: inout Messages) {
        for i in 0..<32 {
            let n = strip(new, i) ?? SurfaceStrip(), o = strip(old, i)
            let ring = mixerRing(n)
            if o.map(mixerRing) != ring { out.append([0xB0, 0x20 + UInt8(i), ring]) }
        }
        // Four displays, one per row of knobs: names over values, seven characters a knob (55 shown).
        func lines(_ s: SurfaceState, _ row: Int) -> String {
            var top = "", bottom = ""
            for k in 0..<8 {
                let i = row * 8 + k
                let st = i < s.strips.count ? s.strips[i] : SurfaceStrip()
                top += SurfaceMath.short(st.exists ? st.name : "", 6) + " "
                bottom += SurfaceMath.short(st.exists ? st.value : "", 6) + " "
            }
            return String(top.prefix(55)) + String(bottom.prefix(55))
        }
        for row in 0..<4 {
            let text = lines(new, row)
            if old.map({ lines($0, row) }) != text {
                out.append([0xF0, 0, 0, 0x66, 0x17, 0x30 + UInt8(row), 0x00] + Array(text.utf8) + [0xF7])
            }
        }
    }

    // MARK: Grids

    /// Palette colours (the programmer layout's numbers).
    enum Pad: UInt8 {
        case off = 0, dim = 1, white = 3, red = 5, dimRed = 7, orange = 9, dimOrange = 11, yellow = 13, dimYellow = 15
        case green = 21, dimGreen = 23, blue = 45, dimBlue = 47, purple = 53

        /// The first generation's red / green LED value (with its copy and clear flags).
        var firstGeneration: UInt8 {
            switch self {
            case .off: return 0x0C
            case .dim, .dimGreen, .dimBlue: return 0x1C
            case .white, .yellow: return 0x3F
            case .red, .purple: return 0x0F
            case .dimRed: return 0x0D
            case .orange: return 0x2F
            case .dimOrange, .dimYellow: return 0x1D
            case .green, .blue: return 0x3C
            }
        }
    }

    /// The keys page: which note a pad plays (rows a fourth of the scale apart, columns up the scale).
    static func keyNote(row: Int, column: Int, root: Int, scale: [Int], octave: Int) -> Int {
        let degrees = scale.isEmpty ? [0] : scale
        let degree = row * 3 + column
        let n = 36 + 12 * octave + root + degrees[degree % degrees.count] + 12 * (degree / degrees.count)
        return min(max(n, 0), 127)
    }

    /// The 8 × 8 picture of one page, [row from the bottom][column].
    static func gridCells(_ s: SurfaceState, octave: Int) -> [[Pad]] {
        var cells = Array(repeating: Array(repeating: Pad.off, count: 8), count: 8)
        switch s.gridPage {
        case .mix:
            for c in 0..<8 {
                guard let st = strip(s, c), st.exists else { continue }
                cells[7][c] = st.select ? .white : .dim
                cells[6][c] = st.arm ? .red : .dimRed
                cells[5][c] = st.solo ? .yellow : .dimYellow
                cells[4][c] = st.mute ? .orange : .dimOrange
                let lit = Int((st.meter * 4).rounded())
                for r in 0..<4 where r < lit { cells[r][c] = r == 3 ? .red : (r == 2 ? .yellow : .green) }
            }
        case .volume, .pan:
            for c in 0..<8 {
                guard let st = strip(s, c), st.exists else { continue }
                if s.gridPage == .volume {
                    let lit = Int((st.fader * 8).rounded())
                    for r in 0..<8 { cells[r][c] = r < lit ? .green : .dimGreen }
                } else {
                    let p = st.ring * 2 - 1                   // −1 … 1, pan
                    for r in 0..<8 {
                        let centre = (Double(r) - 3.5) / 3.5    // −1 at the bottom … 1 at the top
                        let on = p >= 0 ? (centre >= 0 && centre <= p + 0.15) : (centre <= 0 && centre >= p - 0.15)
                        cells[r][c] = on ? .blue : .dimBlue
                    }
                }
            }
        case .keys:
            for r in 0..<8 {
                for c in 0..<8 {
                    let note = keyNote(row: r, column: c, root: s.keyRoot, scale: s.scale, octave: octave)
                    if s.heldNotes.contains(note) { cells[r][c] = .green }
                    else { cells[r][c] = (note - s.keyRoot) % 12 == 0 ? .blue : .dim }
                }
            }
        }
        return cells
    }

    static func gridButton(_ f: SurfaceFunction, _ s: SurfaceState) -> Pad {
        switch f {
        case .gridMix: return s.gridPage == .mix ? .white : .dim
        case .gridVolume: return s.gridPage == .volume ? .green : .dim
        case .gridPan: return s.gridPage == .pan ? .blue : .dim
        case .gridKeys: return s.gridPage == .keys ? .purple : .dim
        case .play: return s.lights.contains(.play) ? .green : .dimGreen
        case .record: return s.lights.contains(.record) ? .red : .dimRed
        case .cycle: return s.lights.contains(.cycle) ? .yellow : .dimYellow
        case .click: return s.lights.contains(.click) ? .blue : .dimBlue
        default: return .dim
        }
    }

    private static func grid(_ model: SurfaceModel, _ old: SurfaceState?, _ new: SurfaceState, _ out: inout Messages) {
        let octave = new.gridOctave
        let now = gridCells(new, octave: octave), before = old.map { gridCells($0, octave: $0.gridOctave) }
        func send(note n: Int, _ p: Pad) {
            out.append([0x90, UInt8(n), model.grid == .first ? p.firstGeneration : p.rawValue])
        }
        func send(cc n: Int, _ p: Pad) {
            out.append([0xB0, UInt8(n), model.grid == .first ? p.firstGeneration : p.rawValue])
        }
        for r in 0..<8 {
            for c in 0..<8 where before?[r][c] != now[r][c] {
                send(note: model.grid == .first ? (7 - r) * 16 + c : (r + 1) * 10 + c + 1, now[r][c])
            }
        }
        for (k, f) in SurfaceDecoder.gridTop.enumerated() {
            let p = gridButton(f, new)
            if old.map({ gridButton(f, $0) }) != p { send(cc: model.grid == .programmer ? 91 + k : 104 + k, p) }
        }
        for (k, f) in SurfaceDecoder.gridSide.enumerated() {
            let p = gridButton(f, new)
            guard old.map({ gridButton(f, $0) }) != p else { continue }
            switch model.grid {
            case .programmer: send(cc: (8 - k) * 10 + 9, p)
            case .second: send(note: (8 - k) * 10 + 9, p)
            case .first: send(note: k * 16 + 8, p)
            }
        }
    }

    // MARK: Pad keyboard

    private static func padKeyboard(_ old: SurfaceState?, _ new: SurfaceState, _ out: inout Messages) {
        let header: [UInt8] = [0xF0, 0x42, 0x40, 0x6E, 0x00]
        for i in 0..<8 {
            let n = strip(new, i) ?? SurfaceStrip(), o = strip(old, i)
            // Small displays: the track's name; green backlight on the selected one, red when armed.
            let light: UInt8 = !n.exists ? 0 : (n.arm ? 1 : (n.select ? 2 : 3))
            let name = SurfaceMath.short(n.exists ? n.name : "", 8)
            let oldLight: UInt8? = o.map { !$0.exists ? 0 : ($0.arm ? 1 : ($0.select ? 2 : 3)) }
            if o.map({ SurfaceMath.short($0.exists ? $0.name : "", 8) }) != name || oldLight != light {
                out.append(header + [0x22, 0x09, light << 4 | UInt8(i)] + Array(name.utf8) + [0xF7])
            }
            if o?.select != n.select { out.append(header + [0x01, UInt8(i), n.select ? 0x20 : 0x00, 0xF7]) }
        }
        for (k, f) in SurfaceDecoder.padKeyboardPads.enumerated() {
            let on = new.lights.contains(f)
            if old.map({ $0.lights.contains(f) }) != on { out.append(header + [0x01, UInt8(8 + k), on ? 0x20 : 0x00, 0xF7]) }
        }
        let main = SurfaceMath.fit(new.timecode.trimmingCharacters(in: .whitespaces), 8)
        if old.map({ SurfaceMath.fit($0.timecode.trimmingCharacters(in: .whitespaces), 8) }) != main {
            out.append(header + [0x22, 0x09, 0x08] + Array(main.utf8) + [0xF7])
        }
    }

    // MARK: Learned surfaces: lights and motor faders on the controls' own messages

    private static func learned(_ config: SurfaceConfig, _ old: SurfaceState?, _ new: SurfaceState, _ touched: Set<Int>, _ out: inout Messages) {
        func send(_ key: SurfaceKey, value: Double) {
            switch key.kind {
            case 0xE0:
                let (lsb, msb) = SurfaceMath.bytes14(value)
                out.append([0xE0 | key.channel, lsb, msb])
            case 0x90: out.append([0x90 | key.channel, key.number, UInt8((value * 127).rounded())])
            case 0xB0: out.append([0xB0 | key.channel, key.number, UInt8((value * 127).rounded())])
            default: break
            }
        }
        for b in config.bindings {
            switch b.control {
            case .fader(let i):
                guard !touched.contains(i), let n = strip(new, i) else { continue }
                if strip(old, i)?.fader != n.fader { send(b.key, value: n.fader) }
            case .masterFader:
                if !touched.contains(SurfaceInput.master), old?.master != new.master { send(b.key, value: new.master) }
            case .knob(let i):
                guard !b.relative, let n = strip(new, i) else { continue }
                if strip(old, i)?.ring != n.ring { send(b.key, value: n.ring) }
            case .strip(let s, let i):
                guard let n = strip(new, i) else { continue }
                func on(_ x: SurfaceStrip) -> Bool {
                    switch s { case .select: return x.select; case .mute: return x.mute; case .solo: return x.solo; case .arm: return x.arm }
                }
                if strip(old, i).map(on) != on(n) { send(b.key, value: on(n) ? 1 : 0) }
            case .button(let f):
                let lit = new.lights.contains(f)
                if old.map({ $0.lights.contains(f) }) != lit { send(b.key, value: lit ? 1 : 0) }
            case .jog: break
            }
        }
    }
}
