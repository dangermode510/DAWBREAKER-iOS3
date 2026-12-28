// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The approved plug-in faces: what runs them and what they exchange with a plug-in
//
// Each approved face is drawn by its approved code, unchanged (Resources/PluginFaces/dbface_*.js,
// the approved page's files byte for byte; tools/pluginfaces checks them). UI/PluginWebFace.swift
// shows it in the plug-in window; Resources/PluginFaces/dbface_host.js swaps the page's demo loop
// for the slot's real input and keeps the face's controls and the plug-in's parameters in step.
// This file is the part without UIKit: which plug-ins have a face, the page, the 32 kHz feed,
// and which face control drives which parameter, in which units.

enum PluginFaceDesigns {
    /// Every approved face, by plug-in name. CONSOLE E is not here: it keeps its hardware plate.
    static let names: Set<String> = [
        "ARPEGGIATOR", "CHORD", "CONTROL", "REPEAT", "GROOVE", "KEYMAP", "VELOCITY", "REMAP",
        "PRISM EQ", "TRUEPHASE EQ", "MIRROR EQ", "DEFUSE",
        "ADAPTIVE LIMITER", "COMPRESSOR", "DE-ESSER", "ENVELOPER", "EXPANDER", "LIMITER", "MULTIPRESSOR",
        "NOISE GATE", "FINISHER", "IMPACT", "QUADPRESS", "SPECTRAL PRESS",
        "RED CLIP", "MANGLE", "SUPER SAMPLER", "EXCITER", "BITCRUSHER", "COLOR GLOW", "CLIP DISTORTION",
        "DISTORTION", "DISTORTION PLUS", "OVERDRIVE", "PHASE DISTORTION", "SCORCH",
        "DUST", "ECHO", "MULTI-TAP DESIGNER", "SAMPLE DELAY", "STEREO DELAY", "TAPE DELAY", "TAPGRID",
        "AFTERLIFE", "HALO",
        "CHORUS", "DETONATOR", "ENSEMBLE", "FLANGER", "FRACTURE", "MEMORY", "MOTION PAD", "PHASER", "PULSE",
        "SCANNER", "TIMEBOMB",
        "BUNKER", "DOWNSHIFT", "FORMANT", "PHANTOM", "PITCHLINE", "SHAPESHIFT", "SWINGSHIFT",
        "RESONANCE", "SHRAPNEL", "WIRETAP",
        "BLAST RADIUS", "DIRECTION MIXER", "STEREO SPREAD",
        "BPM COUNTER", "CORRELATION METER", "LEVEL METER", "LUFS METER", "TUNER",
        "GAIN", "HUSH", "I/O", "LOCKSTEP", "OFFSET", "OUTPOST", "TEST OSCILLATOR",
    ]

    static func has(name: String) -> Bool { names.contains(name.uppercased()) }

    /// The face's sidechain menu: the control that picks which track keys the plug-in. Not a
    /// parameter: the slot's sidechain source (UI/PluginWebFace.swift lists the song's tracks in it).
    static func sidechainMenu(_ face: String) -> String? {
        switch face.uppercased() {
        case "PULSE", "WIRETAP": return "SIDECHAIN"
        case "LOCKSTEP": return "KEY"
        default: return nil
        }
    }

    /// Face controls whose name alone can't find their parameter: a face label → the parameter's id.
    /// The face names a band or lane by number (FINISHER's CT1, SCORCH's SOLO 2), where the plug-in
    /// repeats the same label in every band, or it uses a shorter name. tools/pluginfaces/audit.sh
    /// lists every face control left with no parameter.
    static func pins(_ face: String) -> [String: String] {
        var p: [String: String] = [:]
        switch face.uppercased() {
        case "FINISHER":
            let dyn = ["D ON": "on", "D SOLO": "solo", "CT": "cthr", "CR": "cratio", "CA": "catt", "CL": "crel", "CK": "cknee",
                       "LT": "lthr", "LR": "lratio", "LA": "latt", "LL": "lrel", "LK": "lknee", "PAR": "par", "BG": "gain"]
            let exc = ["E ON": "on", "E SOLO": "solo", "EA": "amount", "EM": "mix", "ET": "type"]
            let img = ["I ON": "on", "I SOLO": "solo", "IW": "width"]
            for b in 1...4 {
                for (f, id) in dyn { p["\(f)\(b)"] = "finisher.dyn.\(id)\(b)" }
                for (f, id) in exc { p["\(f)\(b)"] = "finisher.exc.\(id)\(b)" }
                for (f, id) in img { p["\(f)\(b)"] = "finisher.img.\(id)\(b)" }
            }
            for x in 1...3 {
                p["DX\(x)"] = "finisher.dyn.x\(x)"
                p["EX\(x)"] = "finisher.exc.x\(x)"
                p["IX\(x)"] = "finisher.img.x\(x)"
            }
        case "SCORCH":
            for b in 1...4 { for f in ["DRIVE", "TYPE", "LEVEL", "SOLO"] { p["\(f) \(b)"] = "scorch.\(f.lowercased())\(b)" } }
        case "BLAST RADIUS":
            for b in 1...4 { for f in ["WIDTH", "GAIN", "SOLO"] { p["\(f) \(b)"] = "blast.\(f.lowercased())\(b)" } }
        case "DETONATOR":
            for lane in ["FILTER", "DRIVE", "PAN", "GATE"] {
                let l = lane.lowercased()
                p[lane] = "det.\(l).on"
                for f in ["LENGTH", "RATE", "GLIDE"] { p["\(lane) \(f)"] = "det.\(l).\(f.lowercased())" }
                for k in 1...16 { p["\(lane) STEP \(k)"] = "det.\(l).s\(k)" }
            }
        case "PITCHLINE":
            p["LEARN VOICE"] = "pitchline.learn"
            for k in 0..<12 { p["BYP\(k)"] = "pitchline.bypass\(k)" }
        case "QUADPRESS":
            for x in 1...3 { p["X\(x)"] = "quadpress.x\(x)" }
        case "GAIN":
            p["GAIN"] = "trim.input"
        case "SUPER SAMPLER":
            p["RATE ON"] = "ss.rs.on"; p["RATE"] = "ss.rate"
            p["BITS ON"] = "ss.bc.on"
            p["DRIVE ON"] = "ss.drv.on"; p["DRIVE"] = "ss.drv.drive"
            p["NOISE ON"] = "ss.noise.on"
        default:
            break
        }
        return p
    }

    /// The approved page's files in the order it loads them, then the faces rebuilt since (made
    /// from the same building blocks, FORMANT), then the HUD faces (every face but PRISM EQ and
    /// CONSOLE E drawn as its screens plus one floating HUD, dbface_hud.js), then the app's host.
    static let files = ["engine", "f1", "f2", "f3", "sp", "f4", "f5", "f6", "f7", "f8", "rebuilt", "hud", "host"]

    /// The page a face runs in: every file inline, so nothing depends on how the bundle lays out
    /// its folders. Read once; nil if a file is missing from the bundle.
    static func page(_ read: (String) -> String?) -> String? {
        var scripts = ""
        for f in files {
            guard let s = read("dbface_" + f) else { return nil }
            // A script's own text can't end its tag early.
            scripts += "<script>" + s.replacingOccurrences(of: "</script", with: "<\\/script") + "</script>\n"
        }
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; font-src data:; connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'">
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
        <style>html,body{margin:0;height:100%;overflow:hidden;background:transparent;-webkit-user-select:none;-webkit-touch-callout:none}
        canvas{position:absolute;touch-action:none}</style></head>
        <body><canvas id="fc"></canvas>
        \(scripts)</body></html>
        """
    }
}

// MARK: The sound the displays draw

/// The slot's input, as the face's code expects it: stereo pairs at 32 kHz. Linear interpolation
/// between the slot's samples; state carries across calls, so the stream has no seams.
struct PluginFaceResampler {
    static let rate = 32_000.0
    private let step: Double
    private var phase = 0.0
    private var lastL: Float = 0
    private var lastR: Float = 0

    init(from sampleRate: Double) {
        step = max(sampleRate, 1) / Self.rate
    }

    /// `pairs`: interleaved L R, `count` pairs. Appends interleaved 32 kHz pairs to `out`.
    mutating func push(_ pairs: UnsafePointer<Float>, count: Int, into out: inout [Float]) {
        guard count > 0 else { return }
        // phase: the next output's place in this block's samples; −1 is the last block's last.
        while phase < Double(count - 1) {
            let i = Int(phase.rounded(.down))
            let t = Float(phase - Double(i))
            let l0 = i < 0 ? lastL : pairs[2 * i], r0 = i < 0 ? lastR : pairs[2 * i + 1]
            let l1 = pairs[2 * (i + 1)], r1 = pairs[2 * (i + 1) + 1]
            out.append(l0 + (l1 - l0) * t)
            out.append(r0 + (r1 - r0) * t)
            phase += step
        }
        phase -= Double(count)
        lastL = pairs[2 * (count - 1)]
        lastR = pairs[2 * (count - 1) + 1]
    }
}

enum PluginFaceWire {
    /// Little-endian Float32 bytes as base64 (the face decodes them into a Float32Array).
    static func base64(_ samples: [Float]) -> String {
        samples.withUnsafeBufferPointer { Data(buffer: $0).base64EncodedString() }
    }

    /// A value as JSON text for a script call.
    static func json(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let d = try? JSONSerialization.data(withJSONObject: object),
              let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }

    /// Bridge values are parsed JSON, not JavaScript object-literal source. Reject prototype
    /// meta-keys and non-finite/oversized structures before binding any native operation.
    static func valid(_ value: Any) -> Bool {
        var budget = 65_536
        func visit(_ x: Any, _ depth: Int) -> Bool {
            budget -= 1
            guard budget >= 0, depth <= 16 else { return false }
            if x is NSNull { return true }
            if let n = x as? NSNumber { return n.doubleValue.isFinite && abs(n.doubleValue) <= 1e12 }
            if let s = x as? String { return s.utf8.count <= 16_384 }
            if let a = x as? [Any] { return a.count <= 16_384 && a.allSatisfy { visit($0, depth+1) } }
            if let d = x as? [String: Any] {
                return d.count <= 4096 && d.allSatisfy { key, item in
                    key.utf8.count <= 256 && !["__proto__", "constructor", "prototype"].contains(key) && visit(item, depth+1)
                }
            }
            return false
        }
        return visit(value, 0)
    }

    static func expression(_ value: Any) -> String {
        guard valid(value), let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]),
              let json = String(data: data, encoding: .utf8),
              let encoded = try? JSONSerialization.data(withJSONObject: json, options: [.fragmentsAllowed]),
              let quoted = String(data: encoded, encoding: .utf8) else { return "null" }
        return "JSON.parse(" + quoted.replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029") + ")"
    }

}

// MARK: Which control drives which parameter

/// One control on an approved face, as the face's code describes it.
struct PluginFaceControl: Equatable {
    /// "k" knob, "t" switch, "s" choices.
    let kind: String
    let label: String
    let lo: Double?
    let hi: Double?
    let choices: Int?

    init(kind: String, label: String, lo: Double? = nil, hi: Double? = nil, choices: Int? = nil) {
        self.kind = kind
        self.label = label
        self.lo = lo
        self.hi = hi
        self.choices = choices
    }

    /// From the face's `params` message: [{k, l, lo, hi, n}].
    static func list(_ any: Any?) -> [PluginFaceControl] {
        guard let rows = any as? [[String: Any]], rows.count <= 1024, PluginFaceWire.valid(rows) else { return [] }
        return rows.compactMap { r in
            guard let k = r["k"] as? String, ["k","t","s"].contains(k), let l = r["l"] as? String, l.utf8.count <= 256 else { return nil }
            return PluginFaceControl(kind: k, label: l, lo: (r["lo"] as? NSNumber)?.doubleValue,
                                     hi: (r["hi"] as? NSNumber)?.doubleValue, choices: (r["n"] as? NSNumber)?.intValue)
        }
    }
}

/// The face's controls tied to the plug-in's parameters: by name first, then by kind, range and
/// number. A control that matches nothing stays on the face, unbound (reported by tools/pluginfaces).
struct PluginFaceBinding {
    /// Face label → parameter.
    let specs: [String: ParameterSpec]
    /// Face label → the factor between the face's units and the parameter's (100: a 0…1 parameter
    /// on a face that reads in percent).
    let scale: [String: Double]

    init(_ controls: [PluginFaceControl], _ all: [ParameterSpec], pins: [String: String] = [:]) {
        var specs: [String: ParameterSpec] = [:]
        var scale: [String: Double] = [:]
        var usedA = Set<Int>(), usedM = Set<Int>()
        func take(_ mi: Int, _ ai: Int) {
            usedA.insert(ai)
            usedM.insert(mi)
            let m = controls[mi], a = all[ai]
            specs[m.label] = a
            // A 0…1 percent or a −1…1 pan, on a face that reads in percent (TAPGRID's tap PAN ±100).
            let unitScale = (a.unit == .percent || a.unit == .pan) && a.maximum <= 1.0001 && (m.hi ?? 0) > 1.5
            scale[m.label] = unitScale ? 100 : 1
        }
        // Pinned controls first: they never go to the name match.
        for (mi, m) in controls.enumerated() {
            guard let id = pins[m.label], let ai = all.firstIndex(where: { $0.id.rawValue == id }), !usedA.contains(ai) else { continue }
            take(mi, ai)
        }
        var pairs: [(score: Double, m: Int, a: Int)] = []
        for (mi, m) in controls.enumerated() where !usedM.contains(mi) {
            for (ai, a) in all.enumerated() where !usedA.contains(ai) {
                let s = Self.score(m, a)
                guard s >= 4 else { continue }
                let order = abs(Double(mi) / Double(max(controls.count, 1)) - Double(ai) / Double(max(all.count, 1)))
                pairs.append((s - order, mi, ai))
            }
        }
        pairs.sort { $0.score > $1.score }
        for p in pairs where !usedA.contains(p.a) && !usedM.contains(p.m) { take(p.m, p.a) }
        self.specs = specs
        self.scale = scale
    }

    /// What `__dbf.bind` takes: each bound label's real range, default, value and choices.
    func ranges(_ value: (ParameterSpec) -> Double) -> [String: Any] {
        var out: [String: Any] = [:]
        for (label, s) in specs {
            let steps = s.unit == .steps
            var r: [String: Any] = ["lo": steps ? 0 : s.minimum, "hi": steps ? s.maximum - s.minimum : s.maximum,
                                    "d": toFace(s, s.defaultValue), "v": toFace(s, value(s)),
                                    "sc": scale[label] ?? 1, "lg": s.taper == .logarithmic]
            if steps { r["o"] = Self.choiceNames(s) }
            out[label] = r
        }
        return out
    }

    /// A parameter value in the face's terms (a choice is counted from 0).
    func toFace(_ s: ParameterSpec, _ v: Double) -> Double {
        s.unit == .steps ? v - s.minimum : v
    }

    /// A face value back in the parameter's terms, inside its range.
    func fromFace(_ s: ParameterSpec, _ v: Double) -> Double {
        let x = s.unit == .steps ? (v + s.minimum).rounded() : s.unit == .toggle ? (v >= 0.5 ? 1 : 0) : v
        return min(max(x, s.minimum), s.maximum)
    }

    static func choiceNames(_ s: ParameterSpec) -> [String] {
        let n = Int((s.maximum - s.minimum).rounded()) + 1
        return (0..<max(n, 1)).map { i in
            i < s.stepNames.count && !s.stepNames[i].isEmpty ? s.stepNames[i] : String(Int(s.minimum) + i)
        }
    }

    private static func kind(_ a: ParameterSpec) -> String {
        if a.unit == .toggle { return "t" }
        if a.unit == .steps || !a.stepNames.isEmpty { return "s" }
        return "k"
    }

    private static func squashed(_ s: String) -> String {
        String(s.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private static func words(_ s: String) -> (letters: [String], number: Int?) {
        var letters: [String] = []
        var current = "", digits = ""
        var number: Int?
        func flush() {
            if !current.isEmpty { letters.append(current) }
            if !digits.isEmpty { number = Int(digits) }
            current = ""
            digits = ""
        }
        for ch in s.lowercased() {
            if ch.isLetter {
                if !digits.isEmpty { flush() }
                current.append(ch)
            } else if ch.isNumber {
                if !current.isEmpty { letters.append(current); current = "" }
                digits.append(ch)
            } else {
                flush()
            }
        }
        flush()
        return (letters, number)
    }

    private static func near(_ x: Double, _ y: Double) -> Bool {
        abs(x - y) <= max(0.001, 0.01 * max(abs(x), abs(y)))
    }

    static func score(_ m: PluginFaceControl, _ a: ParameterSpec) -> Double {
        // A knob of the same name on a stepped parameter (DOWNSHIFT's FADE IN): the knob turns
        // through the steps and reads each step's name (dbface_host.js).
        if m.kind == "k", kind(a) == "s", squashed(m.label) == squashed(a.label) { return 90 }
        // Otherwise the same kind always: a choice control can't drive a knob's range, nor a knob a switch.
        guard m.kind == kind(a) else { return 0 }
        if squashed(m.label) == squashed(a.label) { return 100 }
        let mine = words(m.label)
        let theirs = words(a.label + " " + a.id.rawValue)
        var s: Double = 0
        for w in mine.letters {
            if theirs.letters.contains(w) {
                s += 3
            } else if theirs.letters.contains(where: { $0.hasPrefix(w) || (w.count > 2 && w.hasPrefix($0) && $0.count > 2) }) {
                s += w.count > 1 ? 2 : 1
            }
        }
        if let n = mine.number {
            if let t = theirs.number { s += n == t ? 2 : -4 } else { s -= 1 }
        }
        switch m.kind {
        case "k":
            if let lo = m.lo, let hi = m.hi {
                let pct = a.unit == .percent && a.maximum <= 1.0001 && hi > 1.5 ? 100.0 : 1
                s += near(lo, a.minimum * pct) && near(hi, a.maximum * pct) ? 3 : -2
            }
        case "s":
            if let n = m.choices { s += n == choiceNames(a).count ? 3 : -2 }
        default:
            break
        }
        return s
    }
}
