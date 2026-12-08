// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Control surfaces: bytes in, bytes out
//
// `SurfaceDecoder` turns a surface's MIDI into `SurfaceInput`s (on the MIDI thread, one decoder
// per surface, Engine/ControlSurfaceIO.swift). `SurfaceEncoder` turns what the song looks like
// (`SurfaceState`) into the messages that move the surface's motor faders, light its buttons and
// rings, and write its displays, sending only what changed since the last frame. Both pure; the
// protocols are described at the top of Model/ControlSurfaces.swift.

struct SurfaceDecoder {
    let proto: SurfaceProtocol
    private let layout: GridLayout
    private let bindings: [SurfaceKey: LearnedBinding]
    /// Console protocol: the zone the next port message belongs to.
    private var zone = -1
    /// Faders sent as two CCs: the high part waiting for its low part, per fader.
    private var high = [UInt8](repeating: 0, count: 33)

    init(_ config: SurfaceConfig) {
        proto = config.model?.proto ?? .learned
        layout = config.model?.grid ?? .programmer
        var map: [SurfaceKey: LearnedBinding] = [:]
        for b in config.bindings { map[b.key] = b }
        bindings = map
    }

    /// A channel message from the surface's port. True when it belongs to the surface (it must not
    /// reach an instrument); the surface's inputs are appended to `out`.
    mutating func decode(_ m: MIDIMessage, into out: inout [SurfaceInput]) -> Bool {
        switch proto {
        case .mixer, .mixerExtender: decodeMixer(m, &out); return true
        case .console: decodeConsole(m, &out); return true
        case .wide24: decodeWide24(m, &out); return true
        case .desk32: decodeDesk32(m, &out); return true
        case .encoders32: decodeEncoders32(m, &out); return true
        case .grid: return decodeGrid(m, &out)
        case .padKeyboard: return false        // its keys, wheels and pedal still play
        case .learned: return decodeLearned(m, &out)
        case .recordLight: return false
        }
    }

    /// A complete SysEx message from the surface's port.
    mutating func decode(sysex s: [UInt8], into out: inout [SurfaceInput]) {
        switch proto {
        case .mixer, .mixerExtender:
            // F0 00 00 66 <14|15> 01 <serial ×7> <challenge ×4> F7: the unit asks the host to answer.
            guard s.count >= 7, s[1] == 0, s[2] == 0, s[3] == 0x66, s[4] == 0x14 || s[4] == 0x15 else { return }
            if s[5] == 0x01, s.count >= 18 {
                let serial = Array(s[6..<13]), l = Array(s[13..<17])
                out.append(.reply([0xF0, 0, 0, 0x66, s[4], 0x02] + serial + SurfaceDecoder.challengeAnswer(l) + [0xF7]))
            } else if s[5] == 0x01 || s[5] == 0x03 {
                out.append(.online)
            }
        case .padKeyboard:
            // F0 42 4g 6E 00 <command> … F7
            guard s.count >= 8, s[1] == 0x42, s[2] & 0xF0 == 0x40, s[3] == 0x6E, s[4] == 0 else { return }
            switch s[5] {
            case 0x40: out.append(.online)
            case 0x43:
                let n = Int(s[6]), d = SurfaceMath.twos(s[7])
                if n < 8 { out.append(.knob(strip: n, delta: d)) } else if n == 8 { out.append(.jog(d)) }
            case 0x44:
                if s[6] < 8 { out.append(.fader(strip: Int(s[6]), value: Double(s[7]) / 127)) }
            case 0x45:
                let pad = Int(s[6] & 0x0F), down = s[6] & 0x40 != 0
                if pad < 8 {
                    out.append(.strip(.select, strip: pad, down: down))
                } else {
                    out.append(.button(SurfaceDecoder.padKeyboardPads[pad - 8], down: down))
                }
            case 0x48:
                if let f = SurfaceDecoder.padKeyboardSwitches[Int(s[6])] { out.append(.button(f, down: s[7] >= 64)) }
            default: break
            }
        default:
            break
        }
    }

    /// The mixer protocol's challenge: four bytes the host must answer to be trusted.
    static func challengeAnswer(_ l: [UInt8]) -> [UInt8] {
        let a = Int(l[0]), b = Int(l[1]), c = Int(l[2]), d = Int(l[3])
        return [UInt8(0x7F & (a + (b ^ 0x0A) - d)),
                UInt8(0x7F & ((c >> d) ^ (a + d))),
                UInt8(0x7F & ((d - (c << 2)) ^ (a | b))),
                UInt8(0x7F & (b - c + (0xF0 ^ (d << 4))))]
    }

    // MARK: Mixer protocol

    /// Note → function, for the mixer protocol's buttons.
    static let mixerButtons: [UInt8: SurfaceFunction] = [
        0x28: .assignTrack, 0x29: .assignSends, 0x2A: .assignPan, 0x2B: .assignPlugin, 0x2C: .assignPlugin, 0x2D: .assignPlugin,
        0x2E: .bankLeft, 0x2F: .bankRight, 0x30: .channelLeft, 0x31: .channelRight, 0x32: .flip, 0x33: .mixer,
        0x36: .mixer, 0x37: .editor, 0x38: .capture, 0x39: .countIn, 0x3A: .playbackMode, 0x3B: .returnToStart,
        0x3C: .goToEnd, 0x3D: .muteClear,
        0x46: .shift, 0x47: .option,
        0x4A: .autoRead, 0x4B: .autoWrite, 0x4C: .autoTrim, 0x4D: .autoTouch, 0x4E: .autoLatch,
        0x50: .save, 0x51: .undo, 0x52: .redo, 0x56: .cycle, 0x57: .punch, 0x58: .punch, 0x59: .click, 0x5A: .soloClear,
        0x5B: .rewind, 0x5C: .forward, 0x5D: .stop, 0x5E: .play, 0x5F: .record,
        0x60: .up, 0x61: .down, 0x62: .left, 0x63: .right, 0x64: .zoom, 0x65: .scrub,
    ]

    private func decodeMixer(_ m: MIDIMessage, _ out: inout [SurfaceInput]) {
        let c = m.status & 0xF0
        if c == 0x90 || c == 0x80 {
            let n = m.data1, down = c == 0x90 && m.data2 > 0
            switch n {
            case 0x00...0x07: out.append(.strip(.arm, strip: Int(n), down: down))
            case 0x08...0x0F: out.append(.strip(.solo, strip: Int(n - 0x08), down: down))
            case 0x10...0x17: out.append(.strip(.mute, strip: Int(n - 0x10), down: down))
            case 0x18...0x1F: out.append(.strip(.select, strip: Int(n - 0x18), down: down))
            case 0x20...0x27: if down { out.append(.knobPress(strip: Int(n - 0x20))) }
            case 0x68...0x6F: out.append(.touch(strip: Int(n - 0x68), down: down))
            case 0x70: out.append(.touch(strip: SurfaceInput.master, down: down))
            default:
                if proto == .mixer, let f = SurfaceDecoder.mixerButtons[n] { out.append(.button(f, down: down)) }
            }
        } else if c == 0xE0 {
            let ch = Int(m.status & 0x0F)
            let v = SurfaceMath.unit14(m.data1, m.data2)
            if ch < 8 { out.append(.fader(strip: ch, value: v)) } else if ch == 8 { out.append(.fader(strip: SurfaceInput.master, value: v)) }
        } else if c == 0xB0 {
            if (0x10...0x17).contains(m.data1) { out.append(.knob(strip: Int(m.data1 - 0x10), delta: SurfaceMath.signBit(m.data2))) }
            else if m.data1 == 0x3C && proto == .mixer { out.append(.jog(SurfaceMath.signBit(m.data2))) }
        }
    }

    // MARK: Console protocol

    /// (zone, port) → function, for the console protocol's buttons outside the strips.
    static let consoleButtons: [Int: SurfaceFunction] = {
        var t: [Int: SurfaceFunction] = [:]
        func put(_ z: Int, _ p: Int, _ f: SurfaceFunction) { t[z << 3 | p] = f }
        put(0x08, 1, .shift); put(0x08, 3, .undo); put(0x08, 5, .option); put(0x08, 7, .save)
        put(0x09, 0, .mixer); put(0x09, 1, .editor)
        put(0x0A, 0, .channelLeft); put(0x0A, 1, .bankLeft); put(0x0A, 2, .channelRight); put(0x0A, 3, .bankRight)
        put(0x0B, 1, .assignTrack); put(0x0B, 2, .assignPan)
        for p in 3...7 { put(0x0B, p, .assignSends) }
        put(0x0D, 0, .down); put(0x0D, 1, .left); put(0x0D, 2, .zoom); put(0x0D, 3, .right); put(0x0D, 4, .up); put(0x0D, 5, .scrub)
        put(0x0E, 1, .rewind); put(0x0E, 2, .forward); put(0x0E, 3, .stop); put(0x0E, 4, .play); put(0x0E, 5, .record)
        put(0x0F, 0, .returnToStart); put(0x0F, 1, .goToEnd); put(0x0F, 3, .cycle); put(0x0F, 4, .punch)
        put(0x18, 0, .autoTrim); put(0x18, 1, .autoLatch); put(0x18, 2, .autoRead); put(0x18, 3, .autoOff)
        put(0x18, 4, .autoWrite); put(0x18, 5, .autoTouch)
        put(0x1A, 2, .capture)
        let fkeys: [SurfaceFunction] = [.click, .countIn, .capture, .playbackMode, .soloClear, .muteClear, .redo, .save]
        for (i, f) in fkeys.enumerated() { put(0x1B, i, f) }
        put(0x1D, 0, .play); put(0x1D, 1, .record)
        return t
    }()

    private mutating func decodeConsole(_ m: MIDIMessage, _ out: inout [SurfaceInput]) {
        let c = m.status & 0xF0
        if c == 0x90 {
            if m.data1 == 0 && m.data2 == 0x7F { out.append(.online) }
            return
        }
        guard c == 0xB0 else { return }
        let d = m.data1, v = m.data2
        switch d {
        case 0x0F: zone = Int(v)
        case 0x2F:
            guard zone >= 0 else { return }
            let port = Int(v & 0x07), down = v & 0x40 != 0
            if zone < 8 {
                switch port {
                case 0: out.append(.touch(strip: zone, down: down))
                case 1: out.append(.strip(.select, strip: zone, down: down))
                case 2: out.append(.strip(.mute, strip: zone, down: down))
                case 3: out.append(.strip(.solo, strip: zone, down: down))
                case 5: if down { out.append(.knobPress(strip: zone)) }
                case 7: out.append(.strip(.arm, strip: zone, down: down))
                default: break
                }
            } else if let f = SurfaceDecoder.consoleButtons[zone << 3 | port] {
                out.append(.button(f, down: down))
            }
        case 0x00...0x07: high[Int(d)] = v
        case 0x20...0x27:
            let i = Int(d - 0x20)
            out.append(.fader(strip: i, value: SurfaceMath.unit14(v, high[i])))
        case 0x40...0x47: out.append(.knob(strip: Int(d - 0x40), delta: SurfaceMath.offset(v)))
        case 0x4C, 0x0D: out.append(.jog(SurfaceMath.offset(v)))
        default: break
        }
    }

    // MARK: 24-fader native mode

    /// The master section's numbers (channel 2, region 3).
    static let wide24Master: [Int: SurfaceFunction] = [
        0x02: .soloClear, 0x03: .flip, 0x05: .assignSends, 0x06: .assignSends, 0x07: .assignSends, 0x09: .assignPan,
        0x0A: .assignSends, 0x0B: .assignSends, 0x0C: .assignSends, 0x0D: .option, 0x0F: .scrub,
        0x10: .bankRight, 0x11: .bankLeft, 0x12: .punch, 0x14: .shift,
        0x15: .rewind, 0x16: .forward, 0x17: .stop, 0x18: .play, 0x19: .record,
    ]

    private mutating func decodeWide24(_ m: MIDIMessage, _ out: inout [SurfaceInput]) {
        guard m.status & 0xF0 == 0xB0 else { return }
        let ch = m.status & 0x0F, d = m.data1, v = m.data2
        if ch == 1 {
            let region = Int(d >> 5) & 0x03, down = v != 0
            if region < 3 {
                let strip = region * 8 + Int(d >> 2) & 0x07
                switch d & 0x03 {
                case 0: out.append(.touch(strip: strip, down: down))
                case 1: out.append(.strip(.select, strip: strip, down: down))
                case 2: out.append(.strip(.solo, strip: strip, down: down))
                default: out.append(.strip(.mute, strip: strip, down: down))
                }
            } else {
                let n = Int(d & 0x1F)
                if n == 0 { out.append(.touch(strip: SurfaceInput.master, down: down)) }
                else if let f = SurfaceDecoder.wide24Master[n] { out.append(.button(f, down: down)) }
            }
            return
        }
        guard ch == 0 else { return }
        switch d {
        case 0x00...0x18: high[Int(d)] = v
        case 0x20...0x38:
            let i = Int(d - 0x20)
            let value = Double(Int(high[i]) << 3 | Int(v >> 4)) / 1023
            out.append(.fader(strip: i == 24 ? SurfaceInput.master : i, value: value))
        case 0x40...0x57: out.append(.knob(strip: Int(d - 0x40), delta: SurfaceMath.signBit(v)))
        case 0x59: out.append(.jog(SurfaceMath.signBit(v)))
        default: break
        }
    }

    // MARK: 32-channel mini desk

    static let desk32Buttons: [UInt8: SurfaceFunction] = [
        0x40: .bankRight, 0x41: .shift,
        0x42: .mixer, 0x43: .editor, 0x44: .click, 0x45: .countIn, 0x46: .capture, 0x47: .playbackMode,
        0x48: .soloClear, 0x49: .muteClear, 0x4A: .save,
        0x4B: .rewind, 0x4C: .play, 0x4D: .forward, 0x4E: .stop, 0x4F: .record,
        0x50: .scrub, 0x51: .cycle, 0x52: .up, 0x53: .down, 0x54: .left, 0x55: .right, 0x56: .play,
    ]

    private func decodeDesk32(_ m: MIDIMessage, _ out: inout [SurfaceInput]) {
        guard m.status & 0xF0 == 0xB0 else { return }
        let ch = m.status & 0x0F, d = m.data1, v = m.data2, down = v >= 64
        switch ch {
        case 15:
            if d < 0x20 { out.append(.fader(strip: Int(d), value: Double(v) / 127)) }
            else if (0x40...0x45).contains(d) { out.append(.knobAt(strip: Int(d - 0x40), value: Double(v) / 127)) }
            else if d == 0x60 { out.append(.jog(SurfaceMath.twos(v))) }
        case 14:
            if d < 0x20 { if down { out.append(.knobPress(strip: Int(d))) } }
            else if d < 0x40 { out.append(.strip(.select, strip: Int(d - 0x20), down: down)) }
            else if let f = SurfaceDecoder.desk32Buttons[d] { out.append(.button(f, down: down)) }
        case 13:
            if d < 0x20 { out.append(.strip(.mute, strip: Int(d), down: down)) }
            else if d < 0x40 { out.append(.strip(.arm, strip: Int(d - 0x20), down: down)) }
            else if d < 0x60 { out.append(.strip(.solo, strip: Int(d - 0x40), down: down)) }
        default: break
        }
    }

    // MARK: 32-knob encoder unit

    static let encoderButtons: [UInt8: SurfaceFunction] = [
        0x05: .assignTrack, 0x06: .assignSends, 0x07: .assignPan, 0x08: .assignPlugin,
        0x09: .bankLeft, 0x0A: .bankRight, 0x0B: .channelLeft, 0x0C: .channelRight,
        0x0D: .shift, 0x0E: .option, 0x11: .up, 0x12: .down, 0x13: .left, 0x14: .right,
    ]

    private func decodeEncoders32(_ m: MIDIMessage, _ out: inout [SurfaceInput]) {
        let c = m.status & 0xF0
        if c == 0xB0, m.data1 < 0x20 {
            out.append(.knob(strip: Int(m.data1), delta: SurfaceMath.signBit(m.data2)))
        } else if c == 0x90 || c == 0x80 {
            let down = c == 0x90 && m.data2 > 0
            if (0x20...0x3F).contains(m.data1) { if down { out.append(.knobPress(strip: Int(m.data1 - 0x20))) } }
            else if let f = SurfaceDecoder.encoderButtons[m.data1] { out.append(.button(f, down: down)) }
        }
    }

    // MARK: Grids

    /// The round buttons along the top (left to right) and down the right side (top to bottom).
    static let gridTop: [SurfaceFunction] = [.up, .down, .bankLeft, .bankRight, .gridMix, .gridKeys, .gridVolume, .gridPan]
    static let gridSide: [SurfaceFunction] = [.play, .stop, .record, .cycle, .click, .undo, .capture, .returnToStart]

    private func decodeGrid(_ m: MIDIMessage, _ out: inout [SurfaceInput]) -> Bool {
        let c = m.status & 0xF0
        guard c == 0x90 || c == 0x80 || c == 0xB0 else { return true }
        let velocity = c == 0x80 ? 0 : Int(m.data2)
        let n = Int(m.data1)
        switch layout {
        case .programmer, .second:
            if c == 0xB0 {
                if (91...98).contains(n) && layout == .programmer { out.append(.button(SurfaceDecoder.gridTop[n - 91], down: velocity > 0)) }
                else if (104...111).contains(n) { out.append(.button(SurfaceDecoder.gridTop[n - 104], down: velocity > 0)) }
                else if n % 10 == 9, (1...8).contains(n / 10) { out.append(.button(SurfaceDecoder.gridSide[8 - n / 10], down: velocity > 0)) }
                return true
            }
            let row = n / 10 - 1, col = n % 10 - 1
            if (0...7).contains(row) && (0...7).contains(col) { out.append(.pad(row: row, column: col, velocity: velocity)) }
            else if col == 8, (0...7).contains(row) { out.append(.button(SurfaceDecoder.gridSide[7 - row], down: velocity > 0)) }
        case .first:
            if c == 0xB0 {
                if (104...111).contains(n) { out.append(.button(SurfaceDecoder.gridTop[n - 104], down: velocity > 0)) }
                return true
            }
            let rowFromTop = n / 16, col = n % 16
            guard rowFromTop < 8 else { return true }
            if col == 8 { out.append(.button(SurfaceDecoder.gridSide[rowFromTop], down: velocity > 0)) }
            else if col < 8 { out.append(.pad(row: 7 - rowFromTop, column: col, velocity: velocity)) }
        }
        return true
    }

    // MARK: Pad keyboard

    static let padKeyboardPads: [SurfaceFunction] = [.rewind, .forward, .stop, .play, .record, .cycle, .click, .undo]
    static let padKeyboardSwitches: [Int: SurfaceFunction] = [0: .bankLeft, 1: .bankRight, 2: .play, 4: .stop]

    // MARK: Learned

    private func decodeLearned(_ m: MIDIMessage, _ out: inout [SurfaceInput]) -> Bool {
        guard let key = SurfaceKey(m), let b = bindings[key] else { return false }
        let c = m.status & 0xF0
        let value: Double = c == 0xE0 ? SurfaceMath.unit14(m.data1, m.data2) : Double(m.data2) / 127
        let down = c == 0x90 ? m.data2 > 0 : (c == 0x80 ? false : m.data2 >= 64)
        switch b.control {
        case .fader(let i): out.append(.fader(strip: i, value: value))
        case .masterFader: out.append(.fader(strip: SurfaceInput.master, value: value))
        case .knob(let i):
            if b.relative { out.append(.knob(strip: i, delta: SurfaceDecoder.relative(m.data2))) }
            else { out.append(.knobAt(strip: i, value: value)) }
        case .strip(let s, let i): out.append(.strip(s, strip: i, down: down))
        case .button(let f): out.append(.button(f, down: down))
        case .jog: out.append(.jog(SurfaceDecoder.relative(m.data2)))
        }
        return true
    }

    /// A relative knob byte of either common kind: two's complement (0x7F = −1) or sign bit
    /// (0x41 = −1). Large sign-bit turns (0x50…0x6F) are rare, so 0x70 and up is read as two's
    /// complement.
    static func relative(_ v: UInt8) -> Int {
        if v == 0 || v == 0x40 { return 0 }
        if v < 0x40 { return Int(v) }
        return v >= 0x70 ? Int(v) - 128 : -Int(v - 0x40)
    }

    /// True when a learned knob's first value looks like a relative click rather than a position.
    static func looksRelative(_ v: UInt8) -> Bool { v == 0x01 || v == 0x7F || v == 0x41 || v == 0x3F }
}
