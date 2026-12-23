// The artist vocal styles' classic recording chain (Catalog/FactoryChains.swift): every value
// names a real control in range, the chain runs class-A pre (VINTAGE CONSOLE EQ) → OPTICAL →
// FET / OPTO → CONSOLE E in that order, and the chain through CONSOLE E stays near the dry
// vocal's level at −18 dBFS RMS. The chains were levelled on a real sung lead (within about
// 0.3 dB); this vocal is synthetic (gliding pitch, vibrato, formants, breath, sibilant
// consonants, gaps between phrases) and steadier than a real one, so the compressors take a
// little more from it: the window catches a broken make-up or a runaway, not a fraction of a dB.
import Foundation

let rate = 48000.0, frames = 256
let core: [String: ([KitParam], () -> KitEffectDSP)] = [
    "danger.studioconsoleeq": (VintageConsoleEQ.params, { VintageConsoleEQDSP() }),
    "danger.optical": (Optical.params, { OpticalDSP() }),
    "danger.fet": (CompFet.params, { CompFetDSP() }),
    "danger.opto": (CompOpto.params, { CompOptoDSP() }),
    "danger.consoleechannel": (ConsoleEChannel.params, { ConsoleEChannelDSP() }),
]
let artistIDs: Set<String> = ["vox.gunna", "vox.thug", "vox.future", "vox.don", "vox.chris", "vox.laroi", "vox.yeat", "vox.sza"]
/// Level window against the dry vocal, dB, and the highest peak allowed after the first second.
let window = (low: -6.0, high: 3.0), peakLimitDB = 3.0

func rmsDB(_ x: ArraySlice<Float>) -> Double {
    var s = 0.0; for v in x { s += Double(v) * Double(v) }
    return 10 * log10(s / Double(max(x.count, 1)) + 1e-30)
}

// MARK: The vocal

func vocal() -> [Float] {
    var seed: UInt32 = 0x2545_F491
    func noise() -> Double { seed = seed &* 1_664_525 &+ 1_013_904_223; return Double(seed) / Double(UInt32.max) * 2 - 1 }
    let count = Int(rate * 12)
    var out = [Float](repeating: 0, count: count)
    let formants: [(hz: Double, width: Double, gain: Double)] = [(600, 150, 1), (1000, 200, 0.7), (2500, 350, 0.12), (3300, 450, 0.06)]
    var phase = 0.0, hiss = 0.0
    var at = Int(rate * 0.2)
    var note = 0
    while at < count - Int(rate * 0.6) {
        let length = Int(rate * (0.22 + 0.18 * Double(note % 4)))
        let pitch = [131.0, 147, 165, 175, 196, 165, 147, 220][note % 8]
        let loud = [1.0, 0.7, 0.85, 1.2, 0.6, 0.9, 1.4, 0.75][note % 8]
        for i in 0..<length where at + i < count {
            let t = Double(i) / rate
            let glide = pitch * pow(2, (-0.6 * exp(-t * 18)) / 12)
            let f0 = glide * pow(2, 0.25 * sin(2 * .pi * 5.5 * t) * min(t * 3, 1) / 12)
            phase += f0 / rate
            var y = 0.0
            for k in 1...24 {
                let hz = f0 * Double(k)
                if hz > 7000 { break }
                var amp = 0.0
                for f in formants { amp += f.gain / (1 + pow((hz - f.hz) / f.width, 2)) }
                y += (amp + 0.02) / Double(k).squareRoot() * sin(2 * .pi * phase * Double(k))
            }
            hiss = 0.9 * hiss + 0.1 * noise()
            let attack = min(t / 0.015, 1), release = min(Double(length - i) / (rate * 0.04), 1)
            out[at + i] = Float(loud * attack * release * (0.22 * y + 0.02 * hiss))
        }
        // A consonant on every other note: a short burst of sibilant noise (about 3 … 9 kHz).
        if note % 2 == 0 {
            var low = 0.0, high = 0.0
            for i in 0..<Int(rate * 0.06) where at + i < count {
                let n = noise()
                low += (n - low) * 0.7; high += (n - high) * 0.33
                out[at + i] += Float(0.12 * (low - high) * exp(-Double(i) / (rate * 0.02)))
            }
        }
        at += length + (note % 4 == 3 ? Int(rate * 0.45) : Int(rate * 0.03))
        note += 1
    }
    let gain = Float(pow(10, (-18 - rmsDB(out[...])) / 20))
    return out.map { $0 * gain }
}

// MARK: The checks

var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("  FAIL \(what)") } }

let chains = FactoryChains.stockVocals.filter { artistIDs.contains($0.id) } + FactoryChains.signatureStyles
check(chains.count == 26, "26 artist vocal styles (8 leads, 18 signature), found \(chains.count)")
let dry = vocal()
let dryDB = rmsDB(dry[...])
if let path = ProcessInfo.processInfo.environment["VC_DUMP"] { try! dry.withUnsafeBytes { Data($0) }.write(to: URL(fileURLWithPath: path)) }
if ProcessInfo.processInfo.environment["VC_VERBOSE"] != nil {
    print(String(format: "  dry vocal: %.1f dBFS RMS, peak %.1f dBFS", dryDB, 20 * log10(Double(dry.reduce(Float(0)) { max($0, abs($1)) }))))
}
for c in chains {
    let types = c.modules.map(\.typeID)
    let pre = types.firstIndex(of: "danger.studioconsoleeq"), optical = types.firstIndex(of: "danger.optical")
    let strip = types.firstIndex(of: "danger.consoleechannel")
    let levelers = types.indices.filter { types[$0] == "danger.fet" || types[$0] == "danger.opto" }
    let ordered = pre != nil && optical != nil && strip != nil && pre! < optical! && !levelers.isEmpty
        && levelers.allSatisfy { optical! < $0 && $0 < strip! }
    check(ordered, "\(c.name): class-A pre → OPTICAL → FET / OPTO → CONSOLE E, got \(types)")
    var l = dry, r = dry
    for module in c.modules {
        guard let (params, make) = core[module.typeID] else { continue }
        var values = params.map(\.spec.defaultValue)
        for (key, v) in module.values {
            guard let i = params.firstIndex(where: { $0.spec.id.rawValue == key }) else { check(false, "\(c.name): \(module.typeID) has no \(key)"); continue }
            check(v >= params[i].spec.minimum && v <= params[i].spec.maximum, "\(c.name): \(key) = \(v) is out of range")
            values[i] = params[i].spec.clamped(v)
        }
        let dsp = make()
        dsp.prepare(sampleRate: rate, maximumFrames: frames)
        let store = UnsafeMutablePointer<Double>.allocate(capacity: values.count)
        store.initialize(from: values, count: values.count)
        let bl = UnsafeMutablePointer<Float>.allocate(capacity: frames), br = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        var at = 0
        while at < l.count {
            let n = min(frames, l.count - at)
            for i in 0..<n { bl[i] = l[at + i]; br[i] = r[at + i] }
            dsp.process(StereoBlock(left: bl, right: br, frames: n), KitValues(base: UnsafePointer(store)))
            for i in 0..<n { l[at + i] = bl[i]; r[at + i] = br[i] }
            at += n
        }
        store.deallocate(); bl.deallocate(); br.deallocate()
    }
    let level = rmsDB(l[...]) - dryDB
    let peak = l.dropFirst(Int(rate)).reduce(Float(0)) { max($0, abs($1)) }
    check(level.isFinite && level >= window.low && level <= window.high,
          String(format: "%@: core level %+.2f dB (window %+.0f … %+.0f)", c.name, level, window.low, window.high))
    check(peak.isFinite && 20 * log10(Double(peak)) <= peakLimitDB, String(format: "%@: peak %.1f dBFS after the first second", c.name, 20 * log10(Double(peak))))
    if ProcessInfo.processInfo.environment["VC_VERBOSE"] != nil {
        print(String(format: "  %-38@ %+.2f dB  peak %.1f dBFS", c.name, level, 20 * log10(Double(peak))))
    }
}
print(failures == 0 ? "vocal chains: \(chains.count) artist styles pass" : "vocal chains: \(failures) failures")
exit(failures == 0 ? 0 : 1)
