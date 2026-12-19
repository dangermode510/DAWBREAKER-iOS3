// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PRISM EQ's approved face ↔ its patch
//
// PRISM EQ's approved face keeps its bands and modes in one object of its own (`F.E` in
// Resources/PluginFaces/dbface_f7.js): a list of the bands in use, the PHASE / RESOLUTION /
// CHARACTER keys, the analyzer menu, GAIN-Q, AUTO GAIN, Ø, SOLO and the SCALE / OUTPUT / PAN
// knobs. Each band carries its own dynamics (THRESH or AUTO, RANGE, ATTACK, RELEASE,
// DENSITY, TILT, BAND / FREE triggering with its low and high cuts). This turns a `PrismPatch` into that object and back (dbface_host.js
// `__dbf.state`). Each band carries `s`, its slot in the patch, so a band keeps its automation
// lanes while others are added or deleted. What only the face keeps (selection, tool, freeze,
// the EQ MATCH panel) stays on the face.

enum PluginFacePrism {
    /// The patch as the face's state object (JSON types only).
    static func state(_ p: PrismPatch, solo: Int?) -> [String: Any] {
        var bands: [[String: Any]] = []
        var soloAt: Any = NSNull()
        for (slot, b) in p.bands.enumerated() where b.used {
            if slot == solo { soloAt = bands.count }
            bands.append([
                "s": slot, "used": 1, "on": b.enabled ? 1 : 0, "sh": b.shape.rawValue,
                "f": b.frequency, "g": b.gain, "q": b.q, "sl": b.slope, "pl": b.placement.rawValue,
                "dy": b.dynamic ? 1 : 0, "rg": b.dynamicRange, "th": b.threshold, "ex": b.externalKey ? 1 : 0,
                "sp": b.spectral ? 1 : 0, "rs": b.resonance ? 1 : 0, "dn": b.spectralDensity,
                "at": b.attack, "re": b.release, "au": b.autoThreshold ? 1 : 0,
                "tf": b.triggerFree ? 1 : 0, "tlo": b.triggerLow, "thi": b.triggerHigh, "tl": b.spectralTilt ? 1 : 0
            ])
        }
        return [
            "bands": bands,
            "phase": p.linearPhase ? 2 : p.naturalPhase ? 1 : 0, "res": p.resolution, "chr": p.character,
            "an": p.analyzer, "ares": p.analyzerResolution, "spd": p.analyzerSpeed, "arg": p.analyzerRange,
            "tlt": p.analyzerTilt, "rng": p.displayRange, "piano": p.piano ? 1 : 0,
            "gq": p.gainQ ? 1 : 0, "ag": p.autoGain ? 1 : 0, "inv": p.invert ? 1 : 0, "solo": soloAt,
            "k": ["SCALE": p.gainScale,
                  "OUTPUT": p.outputGain, "PAN": p.outputPan * 100]
        ]
    }

    /// The face's state laid over `base`: every band the face lists, in the slot it names (a new
    /// band takes the first free one), every other slot emptied. Returns the solo band's slot too.
    static func patch(_ e: [String: Any], over base: PrismPatch) -> (patch: PrismPatch, solo: Int?) {
        var p = base
        let rows = e["bands"] as? [[String: Any]] ?? []
        // Slots the face names, each once; the rest of the face's bands take the free slots.
        var slots = [Int?](repeating: nil, count: rows.count)
        var taken = Set<Int>()
        for (i, r) in rows.enumerated() {
            if let s = int(r["s"]), s >= 0, s < PrismPatch.bandCount, !taken.contains(s) { slots[i] = s; taken.insert(s) }
        }
        var free = (0..<PrismPatch.bandCount).filter { !taken.contains($0) }.makeIterator()
        for i in slots.indices where slots[i] == nil { slots[i] = free.next() }
        var bands = [PrismBand](repeating: PrismBand(), count: PrismPatch.bandCount)
        var solo: Int?
        let soloRow = int(e["solo"])
        for (i, r) in rows.enumerated() {
            guard let slot = slots[i] else { continue }       // more than 24: the face can't make them
            var b = base.bands[slot].used ? base.bands[slot] : PrismBand()
            b.used = true
            if let v = bool(r["on"]) { b.enabled = v }
            if let v = int(r["sh"]), let s = PrismShape(rawValue: v) { b.shape = s }
            if let v = num(r["f"]) { b.frequency = v }
            if let v = num(r["g"]) { b.gain = v }
            if let v = num(r["q"]) { b.q = v }
            if let v = int(r["sl"]), PrismBand.slopes.contains(v) { b.slope = v }
            if let v = int(r["pl"]), let pl = PrismPlacement(rawValue: v) { b.placement = pl }
            if let v = bool(r["dy"]) { b.dynamic = v }
            if let v = num(r["rg"]) { b.dynamicRange = v }
            if let v = num(r["th"]) { b.threshold = v }
            if let v = bool(r["ex"]) { b.externalKey = v }
            if let v = bool(r["sp"]) { b.spectral = v }
            if let v = bool(r["rs"]) { b.resonance = v }
            if let v = num(r["dn"]) { b.spectralDensity = v }
            if let v = num(r["at"]) { b.attack = v }
            if let v = num(r["re"]) { b.release = v }
            if let v = bool(r["au"]) { b.autoThreshold = v }
            if let v = bool(r["tf"]) { b.triggerFree = v }
            if let v = num(r["tlo"]) { b.triggerLow = v }
            if let v = num(r["thi"]) { b.triggerHigh = v }
            if let v = bool(r["tl"]) { b.spectralTilt = v }
            bands[slot] = b
            if soloRow == i { solo = slot }
        }
        p.bands = bands
        if let v = int(e["phase"]) { p.linearPhase = v == 2; p.naturalPhase = v == 1 }
        if let v = int(e["res"]) { p.resolution = v }
        if let v = int(e["chr"]) { p.character = v }
        if let v = int(e["an"]) { p.analyzer = v }
        if let v = int(e["ares"]) { p.analyzerResolution = v }
        if let v = int(e["spd"]) { p.analyzerSpeed = v }
        if let v = int(e["arg"]) { p.analyzerRange = v }
        if let v = int(e["tlt"]) { p.analyzerTilt = v }
        if let v = num(e["rng"]) { p.displayRange = v }
        if let v = bool(e["piano"]) { p.piano = v }
        if let v = bool(e["gq"]) { p.gainQ = v }
        if let v = bool(e["ag"]) { p.autoGain = v }
        if let v = bool(e["inv"]) { p.invert = v }
        if let k = e["k"] as? [String: Any] {
            if let v = num(k["SCALE"]) { p.gainScale = v }
            if let v = num(k["OUTPUT"]) { p.outputGain = v }
            if let v = num(k["PAN"]) { p.outputPan = v / 100 }
        }
        p.sanitize()
        return (p, solo)
    }

    private static func num(_ a: Any?) -> Double? {
        guard let n = a as? NSNumber else { return nil }
        let v = n.doubleValue
        return v.isFinite ? v : nil
    }
    private static func int(_ a: Any?) -> Int? { num(a).map { Int($0.rounded()) } }
    private static func bool(_ a: Any?) -> Bool? { num(a).map { $0 >= 0.5 } }

    /// The whole EQ's static curve in dB at `count` frequencies from 20 Hz to 20 kHz (log spaced):
    /// every used, switched-on band at its gain × SCALE, plus OUTPUT. The Instances page draws it.
    static func response(_ patch: PrismPatch, count: Int = 96, sampleRate: Double = 48_000) -> [Double] {
        let n = max(count, 2)
        let freqs = (0..<n).map { 20 * pow(1000, Double($0) / Double(n - 1)) }
        var sum = [Double](repeating: patch.outputGain, count: n)
        for b in patch.bands where b.used && b.enabled {
            let c = PrismEQMath.curve(b, gainDB: PrismEQMath.staticGain(b, scale: patch.gainScale), frequencies: freqs, sampleRate: sampleRate)
            for k in 0..<n { sum[k] += c[k] }
        }
        return sum
    }
}
