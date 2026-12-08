// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Control surfaces: the models, what they send, what they are shown
//
// A control surface is a hardware desk or box (motor faders, knobs with LED rings, buttons,
// displays, a jog wheel, transport keys, pad grids) that runs the mixer and the transport. Each
// one speaks one of a handful of wire protocols over MIDI:
//
//   mixer         The common 8-fader mixer protocol: buttons are notes, faders are pitch bend
//                 (14-bit) per channel, knobs are relative CCs 16–23 with LED rings on CCs 48–55,
//                 a 2 × 56 character display, a 10-digit timecode display, channel-pressure meters.
//                 Extenders add 8 more strips each.
//   console       The older zone / port console protocol: every button is a zone (CC 12 / 15) and
//                 a port (CC 44 / 47), faders are CC pairs, knobs relative on CCs 64–76, a ping
//                 every second keeps it online, 4-character strip names and an 8-digit timecode.
//                 Many desks and fader boxes speak it through a "console" or remote mode.
//   wide24        The 24-fader native mode: CC 0–24 faders, CC 64–88 knobs, buttons on channel 2.
//   desk32        The 32-channel mini desk: CC faders on channel 16, buttons on channels 14 / 15.
//   encoders32    The 32-knob encoder unit: 4 rows of 8 knobs, 4 two-line displays.
//   grid          8 × 8 pad grids (three generations of layout); a mixer page and a keys page.
//   padKeyboard   Keyboards with pads, sliders and knobs that switch into a native mode over SysEx.
//   learned       Any other box: press each control once in Settings and it works from then on.
//   recordLight   A light (or anything on a MIDI port) that turns on while the song records.
//
// Surfaces that connect over Ethernet through their maker's desktop software cannot connect to an
// iPad; they are not listed.
//
// This file and Model/SurfaceCodecs.swift are pure (tools/controlsurfaces/check.sh runs them on
// Linux). Engine/ControlSurfaceIO.swift takes a surface's messages off the MIDI thread and sends
// its lights; Model/Session+ControlSurfaces.swift runs the session; UI/ControlSurfaceSettings.swift
// is Settings › MIDI › Control Surfaces.

enum SurfaceProtocol: String, Codable, CaseIterable {
    case mixer, mixerExtender, console, wide24, desk32, encoders32, grid, padKeyboard, learned, recordLight
}

/// The three generations of 8 × 8 grid layout.
enum GridLayout: String, Codable {
    /// Notes 11–88 (row × 10 + column), top row CC 91–98, right column CC 89 … 19, palette colours.
    case programmer
    /// The same grid, top row CC 104–111, right column notes 89 … 19.
    case second
    /// Notes row × 16 + column, top row CC 104–111, right column notes row × 16 + 8, red / green LEDs.
    case first
}

struct SurfaceModel: Identifiable, Hashable {
    let id: String
    let name: String
    /// What it has, in one line.
    let detail: String
    /// What to set on the device, or "" when it works as it comes.
    let setup: String
    let proto: SurfaceProtocol
    /// Channel strips on one unit.
    let strips: Int
    var grid: GridLayout = .programmer
    /// The grid's SysEx product byte (programmer mode switch), 0 = none needed.
    var gridProduct: UInt8 = 0

    var hasTransport: Bool { proto != .mixerExtender && proto != .recordLight }
}

enum SurfaceCatalog {
    static let models: [SurfaceModel] = [
        SurfaceModel(id: "mixer8", name: "Mixer Controller · 8 Motor Faders",
                     detail: "8 touch faders + master, knobs with LED rings, 2 × 56 display, timecode, meters, transport, jog",
                     setup: "Set the unit to its standard mixer protocol mode (the one most desks call their universal mode).",
                     proto: .mixer, strips: 8),
        SurfaceModel(id: "mixer8x", name: "Mixer Controller Extender · 8 Faders",
                     detail: "8 more touch faders, knobs and display; add one per unit, each on its own port",
                     setup: "Same mode as the main unit. Each extender takes the next 8 tracks.",
                     proto: .mixerExtender, strips: 8),
        SurfaceModel(id: "console8", name: "Console Controller · 8 Motor Faders",
                     detail: "8 touch faders, knobs, 4-character strip names, 2 × 40 display, timecode, meters, transport, jog",
                     setup: "", proto: .console, strips: 8),
        SurfaceModel(id: "console-compact", name: "Compact Console Controller · 8 Faders",
                     detail: "8 faders, strip buttons, transport, cursor keys and jog (the console protocol's smaller set)",
                     setup: "", proto: .console, strips: 8),
        SurfaceModel(id: "console-motor8", name: "Motorized 8-Fader Box (console mode)",
                     detail: "8 motor faders, knobs, LCD, strip buttons and transport",
                     setup: "Switch the box into its console mode (on most units: hold PLAY and press ESCAPE).",
                     proto: .console, strips: 8),
        SurfaceModel(id: "console-large", name: "Large Fader Controller (console mode)",
                     detail: "Motor faders, knobs, strip buttons, transport, jog",
                     setup: "Pick the console protocol in the unit's setup menu.",
                     proto: .console, strips: 8),
        SurfaceModel(id: "desk-remote", name: "Digital Mixing Desk · Remote Layer",
                     detail: "The desk's faders, ON / SEL / SOLO keys, rotary encoders and transport drive the song, 8 channels per remote port",
                     setup: "Set the desk's Remote layer target to its console-protocol emulation. A desk that emulates two or three console units sends each on its own port: add one surface per port.",
                     proto: .console, strips: 8),
        SurfaceModel(id: "wide24", name: "24-Fader Controller (native mode)",
                     detail: "24 touch faders + master, 24 knobs with rings, strip buttons, transport, jog",
                     setup: "Set the unit to native mode (not its mixer-protocol emulation).",
                     proto: .wide24, strips: 24),
        SurfaceModel(id: "desk32", name: "32-Channel Mini Desk",
                     detail: "32 channel faders, select / mute / solo / arm per channel, 6 knobs, transport, F-keys, cursor, jog",
                     setup: "", proto: .desk32, strips: 32),
        SurfaceModel(id: "encoders32", name: "Encoder Controller · 32 Knobs",
                     detail: "4 rows of 8 knobs with rings and push switches, four 2-line displays",
                     setup: "", proto: .encoders32, strips: 32),
        SurfaceModel(id: "grid-mini3", name: "Grid Controller 8 × 8 · Mini (third generation)",
                     detail: "64 colour pads, 16 round buttons: mixer, volume, pan and keys pages",
                     setup: "", proto: .grid, strips: 8, grid: .programmer, gridProduct: 0x0D),
        SurfaceModel(id: "grid-x", name: "Grid Controller 8 × 8 · Keys Edition",
                     detail: "64 velocity pads, 16 round buttons: mixer, volume, pan and keys pages",
                     setup: "", proto: .grid, strips: 8, grid: .programmer, gridProduct: 0x0C),
        SurfaceModel(id: "grid-pro3", name: "Grid Controller 8 × 8 · Pro (third generation)",
                     detail: "64 velocity pads, 32 round buttons: mixer, volume, pan and keys pages",
                     setup: "", proto: .grid, strips: 8, grid: .programmer, gridProduct: 0x0E),
        SurfaceModel(id: "grid-pro1", name: "Grid Controller 8 × 8 · Pro (first generation)",
                     detail: "64 velocity pads, 32 round buttons: mixer, volume, pan and keys pages",
                     setup: "", proto: .grid, strips: 8, grid: .programmer, gridProduct: 0x10),
        SurfaceModel(id: "grid-2", name: "Grid Controller 8 × 8 · Second Generation",
                     detail: "64 colour pads, 16 round buttons: mixer, volume, pan and keys pages",
                     setup: "", proto: .grid, strips: 8, grid: .second, gridProduct: 0x18),
        SurfaceModel(id: "grid-1", name: "Grid Controller 8 × 8 · First Generation",
                     detail: "64 red / green pads, 16 round buttons: mixer, volume, pan and keys pages",
                     setup: "", proto: .grid, strips: 8, grid: .first),
        SurfaceModel(id: "padkeys", name: "Pad Keyboard (native mode)",
                     detail: "16 pads, 8 sliders, 8 knobs, 8 small displays, data dial; keys still play",
                     setup: "Native mode is switched on and off by the app over the keyboard's port.",
                     proto: .padKeyboard, strips: 8),
        SurfaceModel(id: "learned", name: "Any Other Controller (learn each control)",
                     detail: "Up to 16 faders, 16 knobs, strip buttons, transport, cursor keys and jog: press each control once",
                     setup: "Open the surface and press LEARN beside each control, then move or press it on the unit.",
                     proto: .learned, strips: 16),
        SurfaceModel(id: "recordlight", name: "Recording Light",
                     detail: "Sends a note or controller on a MIDI port while the song records, and its release when it stops",
                     setup: "", proto: .recordLight, strips: 0),
    ]

    static func model(_ id: String) -> SurfaceModel? { models.first { $0.id == id } }
}

// MARK: - What a surface sends

/// The functions a button can press. Each protocol's map points its buttons here.
enum SurfaceFunction: String, Codable, CaseIterable {
    case play, stop, record, rewind, forward, cycle, click, returnToStart, goToEnd, capture, punch, countIn
    case undo, redo, save
    case bankLeft, bankRight, channelLeft, channelRight, up, down, left, right, zoom, scrub, flip
    case assignPan, assignSends, assignPlugin, assignTrack
    case autoOff, autoRead, autoTouch, autoLatch, autoWrite, autoTrim
    case shift, option
    case mixer, editor, soloClear, muteClear, playbackMode
    case gridMix, gridVolume, gridPan, gridKeys

    var label: String {
        switch self {
        case .play: return "Play"
        case .stop: return "Stop"
        case .record: return "Record"
        case .rewind: return "Rewind (Back 1 Bar)"
        case .forward: return "Forward (On 1 Bar)"
        case .cycle: return "Cycle"
        case .click: return "Metronome"
        case .returnToStart: return "Go to Start"
        case .goToEnd: return "Go to Song End"
        case .capture: return "Capture Recording"
        case .punch: return "Label Punch"
        case .countIn: return "Count In"
        case .undo: return "Undo"
        case .redo: return "Redo"
        case .save: return "Save"
        case .bankLeft: return "Bank Left (8 Tracks)"
        case .bankRight: return "Bank Right (8 Tracks)"
        case .channelLeft: return "Channel Left (1 Track)"
        case .channelRight: return "Channel Right (1 Track)"
        case .up: return "Cursor Up"
        case .down: return "Cursor Down"
        case .left: return "Cursor Left"
        case .right: return "Cursor Right"
        case .zoom: return "Zoom"
        case .scrub: return "Scrub"
        case .flip: return "Flip (Faders ↔ Knobs)"
        case .assignPan: return "Knobs: Pan"
        case .assignSends: return "Knobs: Sends"
        case .assignPlugin: return "Knobs: Plug-in"
        case .assignTrack: return "Knobs: Input Trim"
        case .autoOff: return "Automation Off"
        case .autoRead: return "Automation Read"
        case .autoTouch: return "Automation Touch"
        case .autoLatch: return "Automation Latch"
        case .autoWrite: return "Automation Write"
        case .autoTrim: return "Automation Trim"
        case .shift: return "Shift"
        case .option: return "Option"
        case .mixer: return "Show Mixer"
        case .editor: return "Show Editor"
        case .soloClear: return "Solo Off All"
        case .muteClear: return "Mute Off All"
        case .playbackMode: return "Pattern / Song"
        case .gridMix: return "Grid: Mixer Page"
        case .gridVolume: return "Grid: Volume Page"
        case .gridPan: return "Grid: Pan Page"
        case .gridKeys: return "Grid: Keys Page"
        }
    }
}

enum StripButton: String, Codable, CaseIterable {
    case select, mute, solo, arm
    var label: String {
        switch self {
        case .select: return "Select"
        case .mute: return "Mute"
        case .solo: return "Solo"
        case .arm: return "Record"
        }
    }
}

/// One thing that happened on a surface. Strip numbers count from the unit's first strip
/// (0 = leftmost); the session adds the bank and the unit's place. Strip `SurfaceInput.master`
/// is the master fader.
enum SurfaceInput: Equatable {
    /// A fader moved, 0…1 of its travel.
    case fader(strip: Int, value: Double)
    case touch(strip: Int, down: Bool)
    /// A knob turned by `delta` clicks (clockwise positive).
    case knob(strip: Int, delta: Int)
    /// A knob that reports where it is, 0…1.
    case knobAt(strip: Int, value: Double)
    case knobPress(strip: Int)
    case strip(StripButton, strip: Int, down: Bool)
    case button(SurfaceFunction, down: Bool)
    case jog(Int)
    /// A grid pad (row 0 = bottom, column 0 = left), velocity 0 = released.
    case pad(row: Int, column: Int, velocity: Int)
    /// The surface answered (a ping reply or its handshake): it is online.
    case online
    /// The surface asked the host to prove itself (the mixer protocol's challenge): send these bytes.
    case reply([UInt8])

    static let master = -1
}

// MARK: - What a surface shows

enum RingStyle: Codable, Equatable {
    /// One LED walks round (plug-in values).
    case dot
    /// Lit from the centre out (pan).
    case centred
    /// Lit from the left (sends, trim).
    case fill
}

struct SurfaceStrip: Equatable {
    var exists = false
    var name = ""
    /// The display's second line under the name (the knob's value).
    var value = ""
    /// 0…1 of the fader's travel.
    var fader = 0.0
    /// 0…1 of the knob's range.
    var ring = 0.0
    var ringStyle: RingStyle = .centred
    var select = false, mute = false, solo = false, arm = false
    /// 0…1 over −60…0 dBFS.
    var meter = 0.0
}

enum GridPage: String, Codable, CaseIterable {
    case mix, volume, pan, keys
}

struct SurfaceState: Equatable {
    /// The unit's strips, its first strip first.
    var strips: [SurfaceStrip] = []
    var master = 0.0
    /// Buttons whose lights are on.
    var lights: Set<SurfaceFunction> = []
    /// "BBB.BB.SS.TTT": bar, beat, sixteenth, ticks (digits only, dots between).
    var timecode = ""
    /// Two characters for the assignment display ("PN", "S1", "PI", "TR").
    var assignment = ""
    /// The top of a large display when the surface shows a message instead of names.
    var message = ""
    var gridPage: GridPage = .mix
    /// Keys page: octaves up (+) or down (−) from the lowest row's C2.
    var gridOctave = 1
    /// Keys page: the song's root (0 = C) and its scale degrees.
    var keyRoot = 0
    var scale: [Int] = [0, 2, 4, 5, 7, 9, 11]
    /// Keys page: notes held now.
    var heldNotes: Set<Int> = []
    var recording = false
}

// MARK: - Ranges

enum SurfaceMath {
    /// 14-bit value → 0…1.
    @inline(__always) static func unit14(_ lsb: UInt8, _ msb: UInt8) -> Double { Double(Int(msb) << 7 | Int(lsb)) / 16383 }

    /// 0…1 → (lsb, msb).
    @inline(__always) static func bytes14(_ v: Double) -> (UInt8, UInt8) {
        let i = Int((min(max(v, 0), 1) * 16383).rounded())
        return (UInt8(i & 0x7F), UInt8(i >> 7))
    }

    /// A relative knob byte where bit 6 is the sign and bits 0–5 the clicks (0x01 = +1, 0x41 = −1).
    @inline(__always) static func signBit(_ v: UInt8) -> Int { v & 0x40 != 0 ? -Int(v & 0x3F) : Int(v & 0x3F) }

    /// A relative knob byte in two's complement (0x01 = +1, 0x7F = −1).
    @inline(__always) static func twos(_ v: UInt8) -> Int { v >= 0x40 ? Int(v) - 128 : Int(v) }

    /// A relative byte offset from 0x40 the console way (0x41 = +1, 0x01 = −1).
    @inline(__always) static func offset(_ v: UInt8) -> Int { v > 0x40 ? Int(v) - 0x40 : -Int(v) }

    /// dBFS → 0…1 over −60…0.
    static func meter(decibels: Double) -> Double { min(max((decibels + 60) / 60, 0), 1) }

    /// A peak sample (0…1+) → 0…1 meter.
    static func meter(peak: Float) -> Double {
        guard peak > 0.000_001 else { return 0 }
        return meter(decibels: 20 * log10(Double(peak)))
    }

    /// The bar / beat / sixteenth / tick position for the timecode display: "  1.1.1.000".
    static func timecode(beats: Double, beatsPerBar: Int) -> String {
        let b = max(0, beats) + 1e-9
        let bpb = Double(max(beatsPerBar, 1))
        let bar = Int(b / bpb) + 1
        let inBar = b.truncatingRemainder(dividingBy: bpb)
        let beat = Int(inBar) + 1
        let sixteenths = (inBar - floor(inBar)) * 4
        let sixteenth = Int(sixteenths) + 1
        let ticks = Int((sixteenths - floor(sixteenths)) * 240)
        let barText = String(min(bar, 999))
        return String(repeating: " ", count: 3 - barText.count) + barText + "." + String(beat % 100) + "." + String(sixteenth) + "."
            + String(format: "%03d", ticks)
    }

    /// Text fitted to exactly `width` characters (cut or padded), plain ASCII only.
    static func fit(_ s: String, _ width: Int) -> String {
        var out = ""
        for ch in s.unicodeScalars {
            guard out.count < width else { break }
            out.unicodeScalars.append(ch.isASCII && ch.value >= 0x20 && ch.value < 0x7F ? ch : "?")
        }
        return out + String(repeating: " ", count: max(0, width - out.count))
    }

    /// A name squeezed into `width` characters: vowels after the first letter go first.
    static func short(_ s: String, _ width: Int) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.count <= width { return fit(t, width) }
        var chars = Array(t)
        var i = chars.count - 1
        while chars.count > width && i > 0 {
            if "aeiouAEIOU ".contains(chars[i]) { chars.remove(at: i) }
            i -= 1
        }
        return fit(String(chars), width)
    }
}

// MARK: - A learned surface: which message is which control

/// One message a learned control sends: a note, a controller or pitch bend on one channel.
struct SurfaceKey: Codable, Hashable {
    /// 0x90 note, 0xB0 controller, 0xE0 pitch bend, 0xC0 program change.
    var kind: UInt8
    var channel: UInt8
    var number: UInt8

    init(kind: UInt8, channel: UInt8, number: UInt8) {
        self.kind = kind; self.channel = channel; self.number = number
    }

    /// The key of a channel message (a note-off is the note's key), nil for others.
    init?(_ m: MIDIMessage) {
        let c = m.status & 0xF0
        switch c {
        case 0x80, 0x90: kind = 0x90; number = m.data1
        case 0xB0: kind = 0xB0; number = m.data1
        case 0xE0: kind = 0xE0; number = 0
        case 0xC0: kind = 0xC0; number = m.data1
        default: return nil
        }
        channel = m.status & 0x0F
    }

    var label: String {
        switch kind {
        case 0x90: return "CH \(channel + 1) · NOTE \(number)"
        case 0xB0: return "CH \(channel + 1) · CC \(number)"
        case 0xE0: return "CH \(channel + 1) · PITCH BEND"
        default: return "CH \(channel + 1) · PROGRAM \(number + 1)"
        }
    }
}

/// A control on a learned surface.
enum LearnedControl: Codable, Hashable {
    case fader(Int)
    case knob(Int)
    case strip(StripButton, Int)
    case button(SurfaceFunction)
    case jog
    case masterFader

    var label: String {
        switch self {
        case .fader(let i): return "Fader \(i + 1)"
        case .knob(let i): return "Knob \(i + 1)"
        case .strip(let b, let i): return "\(b.label) \(i + 1)"
        case .button(let f): return f.label
        case .jog: return "Jog Wheel"
        case .masterFader: return "Master Fader"
        }
    }

    /// Everything a learned surface can have, in the order Settings lists it.
    static func all(strips: Int) -> [LearnedControl] {
        var list: [LearnedControl] = [.masterFader, .jog]
        let transport: [SurfaceFunction] = [.play, .stop, .record, .rewind, .forward, .cycle, .click, .returnToStart, .undo,
                                            .bankLeft, .bankRight, .channelLeft, .channelRight, .up, .down, .left, .right]
        list += transport.map { .button($0) }
        for i in 0..<strips { list.append(.fader(i)) }
        for i in 0..<strips { list.append(.knob(i)) }
        for b in StripButton.allCases { for i in 0..<strips { list.append(.strip(b, i)) } }
        return list
    }
}

struct LearnedBinding: Codable, Hashable {
    var key: SurfaceKey
    var control: LearnedControl
    /// Knobs only: the control sends relative clicks (true) or where it is (false). Found from
    /// the first values it sends.
    var relative = false
}

// MARK: - One configured surface (saved app-wide)

struct SurfaceConfig: Codable, Identifiable, Equatable {
    var id = UUID()
    var modelID: String
    /// The MIDI source it sends on (by name), "" = none picked yet.
    var input = ""
    /// The MIDI destination its lights and motors go to, "" = the same name as the input.
    var output = ""
    var enabled = true
    /// Learned surfaces: what each control sends.
    var bindings: [LearnedBinding] = []
    /// Recording Light: the message to send (note or controller, channel 0–15) while recording.
    var lightKind: UInt8 = 0x90
    var lightChannel: UInt8 = 0
    var lightNumber: UInt8 = 60

    var model: SurfaceModel? { SurfaceCatalog.model(modelID) }
    var outputName: String { output.isEmpty ? input : output }
}

enum SurfaceStore {
    static let key = "DAWBREAKER.controlSurfaces"

    static func load(_ defaults: UserDefaults = .standard) -> [SurfaceConfig] {
        guard let data = defaults.data(forKey: key), let list = try? JSONDecoder().decode([SurfaceConfig].self, from: data) else { return [] }
        return list.filter { $0.model != nil }
    }

    static func save(_ list: [SurfaceConfig], _ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: key) }
    }
}
