// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - CONSOLE E: the channel strip as its own stock plug-in (Library › INTERNAL › Audio FX › CHANNEL STRIP)
//
// The Console E core DSP (ChannelStripDSP, Stock/ConsoleE), run
// as a kit effect behind its own hardware face (UI/ConsoleEFace.swift, art in Resources/ConsoleEFace,
// placement in UI/ConsoleEFaceArt.swift). Every Console E feature is here: line trim, the
// transformer (XFMR), polarity, −20 pad, HPF / LPF with their slopes and PRE DYN (filters before
// the dynamics), the compressor, the gate / expander, BLACK / BROWN EQ with bell / shelf HF and
// LF, EQ into the dynamics sidechain (DYN SC), dynamics before or after the EQ, the band
// audition, stereo width, external sidechain key, bypass (POWER). The face adds what the strip
// had no control for: a MIC input (FLIP) with its own gain, compressor FAST ATTACK, automatic make-up,
// LINK (stereo-linked or separate detectors), a gate ATTACK, the section keys
// CMP IN / GATE with EXP IN · GATE IN, a peak meter with HOLD and an IN / OUT switch, a channel
// fader and an OUTPUT trim. The settings the face has no control for (LMF Q, width, slopes,
// audition, external key) are in the plug-in's control list (Quick Track, automation).

enum ConsoleEChannel {
    static let typeID = "danger.consoleechannel"
    /// MIC treats the input as a microphone 50 dB under line level: MIC 50 is unity.
    static let micReference = 50.0
    /// The fader's bottom: fully down is off (−∞).
    static let faderFloor = -60.0
    /// The LPF knob's top: fully right is OUT.
    static let lpfOut = 21_900.0

    static let params: [KitParam] = [
        .toggle("cee.power", "POWER", on: true),
        .toggle("cee.flip", "FLIP · MIC INPUT"),
        .knob("cee.line", "LINE", -20, 20, 0, .decibels),
        .knob("cee.mic", "MIC", 20, 70, 50, .decibels),
        .toggle("cee.xfmr", "XFMR"),
        .toggle("cee.phase", "PHASE"),
        .toggle("cee.pad", "−20 PAD"),
        .toggle("cee.link", "LINK", on: true),
        .toggle("cee.cmpin", "CMP IN"),
        .knob("cee.ratio", "RATIO", 1, 20, 4, log: true),
        .toggle("cee.fastattack", "F. ATK"),
        .knob("cee.threshold", "THRESHOLD", -20, 10, 0, .decibels),
        .knob("cee.release", "RELEASE", 100, 4000, 400, .milliseconds, log: true),
        .toggle("cee.gate", "GATE / EXPAND"),
        .steps("cee.gatemode", "DYN MODE", ["EXP IN", "GATE IN"], 0),
        .knob("cee.gaterange", "RANGE", 0, 40, 20, .decibels),
        .knob("cee.gatethresh", "GATE THRESH", -30, 10, -10, .decibels),
        .knob("cee.gateattack", "GATE ATTACK", 0.1, 20, 1.5, .milliseconds, log: true),
        .knob("cee.gaterelease", "GATE RELEASE", 100, 4000, 400, .milliseconds, log: true),
        .toggle("cee.hpfin", "HPF"),
        .knob("cee.hpf", "HPF FREQ", 16, 350, 80, .hertz, log: true),
        .knob("cee.lpf", "LPF FREQ", 3000, 22000, 22000, .hertz, log: true),
        .toggle("cee.predyn", "PRE DYN"),
        .knob("cee.hf", "HF", -18, 18, 0, .decibels),
        .knob("cee.hffreq", "HF FREQ", 1500, 16000, 8000, .hertz, log: true),
        .toggle("cee.hfbell", "HF BELL"),
        .knob("cee.hmf", "HMF", -18, 18, 0, .decibels),
        .knob("cee.hmffreq", "HMF FREQ", 600, 7000, 2500, .hertz, log: true),
        .knob("cee.hmfq", "HMF Q", 0.1, 3.5, 1, log: true),
        .knob("cee.lmf", "LMF", -18, 18, 0, .decibels),
        .knob("cee.lmffreq", "LMF FREQ", 200, 2500, 700, .hertz, log: true),
        .knob("cee.lmfq", "LMF Q", 0.1, 3.5, 1, log: true),
        .knob("cee.lf", "LF", -18, 18, 0, .decibels),
        .knob("cee.lffreq", "LF FREQ", 30, 450, 100, .hertz, log: true),
        .toggle("cee.lfbell", "LF BELL"),
        .toggle("cee.black", "EQ MODE BLACK"),
        .toggle("cee.eqin", "EQ IN", on: true),
        .toggle("cee.dynsc", "DYN SC"),
        .steps("cee.posteq", "DYNAMICS", ["PRE EQ", "POST EQ"], 0),
        .toggle("cee.hold", "HOLD", auto: false),
        .toggle("cee.meterin", "METER IN", auto: false),
        .knob("cee.fader", "FADER", faderFloor, 10, 0, .decibels),
        .knob("cee.output", "OUTPUT", -20, 20, 0, .decibels),
        .knob("cee.width", "WIDTH", -1, 1, 1),
        .toggle("cee.extrawide", "EXTRA WIDE"),
        .toggle("cee.widthfilter", "WIDTH BASS FILTER"),
        .steps("cee.hpfslope", "HPF SLOPE", ["EQ TYPE", "12 dB/oct", "24 dB/oct"], 0),
        .steps("cee.lpfslope", "LPF SLOPE", ["12 dB/oct", "24 dB/oct"], 0),
        .toggle("cee.solo", "AUDITION"),
        .steps("cee.soloband", "AUDITION BAND", ["HF", "HMF", "LMF", "LF"], 0),
        .toggle("cee.extsc", "EXTERNAL KEY"),
        .toggle("cee.dynin", "DYN IN", on: true),
        .toggle("cee.gatefast", "GATE F. ATK")
    ]
    static let ix = KitIndex(params)

    /// Each parameter's place in `params` (the audio thread reads by index).
    enum P {
        static let power = ix["cee.power"], flip = ix["cee.flip"], line = ix["cee.line"], mic = ix["cee.mic"]
        static let xfmr = ix["cee.xfmr"], phase = ix["cee.phase"], pad = ix["cee.pad"], link = ix["cee.link"]
        static let cmpIn = ix["cee.cmpin"], ratio = ix["cee.ratio"], fastAttack = ix["cee.fastattack"], threshold = ix["cee.threshold"]
        static let release = ix["cee.release"]
        static let gate = ix["cee.gate"], gateMode = ix["cee.gatemode"], gateRange = ix["cee.gaterange"], gateThresh = ix["cee.gatethresh"]
        static let gateAttack = ix["cee.gateattack"], gateRelease = ix["cee.gaterelease"]
        static let hpfIn = ix["cee.hpfin"], hpf = ix["cee.hpf"], lpf = ix["cee.lpf"], preDyn = ix["cee.predyn"]
        static let hf = ix["cee.hf"], hfFreq = ix["cee.hffreq"], hfBell = ix["cee.hfbell"]
        static let hmf = ix["cee.hmf"], hmfFreq = ix["cee.hmffreq"], hmfQ = ix["cee.hmfq"]
        static let lmf = ix["cee.lmf"], lmfFreq = ix["cee.lmffreq"], lmfQ = ix["cee.lmfq"]
        static let lf = ix["cee.lf"], lfFreq = ix["cee.lffreq"], lfBell = ix["cee.lfbell"]
        static let black = ix["cee.black"], eqIn = ix["cee.eqin"], dynSC = ix["cee.dynsc"], postEQ = ix["cee.posteq"]
        static let fader = ix["cee.fader"], output = ix["cee.output"]
        static let width = ix["cee.width"], extraWide = ix["cee.extrawide"], widthFilter = ix["cee.widthfilter"]
        static let hpfSlope = ix["cee.hpfslope"], lpfSlope = ix["cee.lpfslope"], solo = ix["cee.solo"], soloBand = ix["cee.soloband"]
        static let extSC = ix["cee.extsc"]
        static let dynIn = ix["cee.dynin"], gateFast = ix["cee.gatefast"]
    }

    /// Meter slots the face reads (KitMailbox.meters).
    enum Meter {
        /// Peak level (linear) falling 20 dB a second: `input` is the incoming signal after the
        /// input stage (LINE or MIC, and PAD), `output` what leaves the plug-in (after the fader and OUTPUT).
        static let input = 0, output = 1
        /// Gain reduction (dB, positive) the compressor (`compReduction`) and the gate / expander
        /// (`gateReduction`) are applying: the deepest of the last screen frame (`ReductionHold`).
        static let compReduction = 2, gateReduction = 5
        /// 1 while the input stage is over 0 dBFS (held 0.3 s): OVLD.
        static let inputOverload = 3
        /// 1 while the EQ's output is within 3 dB of full scale (held 0.3 s): OVERLOAD.
        static let eqOverload = 4
        /// The LED column's level: the meter switch's IN reads the incoming signal, OUT the output.
        static func shown(_ meters: (Int) -> Float, inputSelected: Bool) -> Float {
            meters(inputSelected ? input : output)
        }
        /// A GR LED is lit once the reduction reaches its mark (to the nearest 0.05 dB, so a gate
        /// shut by exactly its RANGE lights that mark).
        static func lit(_ reductionDB: Double, mark: Double) -> Bool { reductionDB >= mark - 0.05 }
    }

    /// Holds independent peaks until the next visible frame, including the first frame after
    /// an idle display wakes. Readers have separate cursors. Only the control thread may wait.
    final class DisplayFeed {
        typealias Levels = SIMD8<Float>
        private let lock = RealtimeLock()
        private var observers = 0
        // RestingTimeline checks a quiet face every 200 ms. A busy UI frame can delay that
        // check; 32 buckets at 120 Hz retained only 267 ms and lost brief GR events. One
        // second of fixed storage (4 KiB) preserves them without work while the face is shut.
        private var history = Array(repeating: Levels.zero, count: 128)
        private var serial = 0
        private var elapsed = 0.0
        private var current = Levels.zero

        func attach() {
            lock.withLock {
                if observers == 0 { elapsed = 0; current = .zero; serial = 0 }
                observers += 1
            }
        }
        func detach() { lock.withLock { observers = max(0, observers - 1) } }

        func publish(_ levels: Levels, seconds: Double) {
            guard lock.tryLock() else { return }
            defer { lock.unlock() }
            guard observers > 0 else { return }
            if elapsed >= 1.0 / 120 {
                history[serial % history.count] = current
                serial += 1
                current = .zero
                elapsed = 0
            }
            current = current.replacing(with: levels, where: levels .> current)
            elapsed += seconds
        }

        /// A cursor older than the retained history resumes at the oldest available bucket.
        func read(after cursor: Int) -> (serial: Int, levels: Levels) {
            lock.withLock {
                var levels = current
                let first = max(0, serial - history.count, min(cursor, serial))
                for i in first..<serial {
                    let bucket = history[i % history.count]
                    levels = levels.replacing(with: bucket, where: bucket .> levels)
                }
                return (serial, levels)
            }
        }
    }

    /// A gain-reduction reading for a face that looks 30 times a second. It is the reduction right
    /// now, except when the reduction rose and fell again within the last screen frame: then it is
    /// that peak, so no dip between redraws is missed. A plain fall (the section letting go) is
    /// shown as it happens, never held back.
    struct ReductionHold {
        /// One screen frame (the face redraws its meters 30 times a second).
        static let window = 1.0 / 30
        /// Seven full steps cover the window; the eighth is filling.
        static let step = window / 7
        /// Each step's deepest reduction and the reduction it started with.
        private var deepest = SIMD8<Float>(repeating: 0), first = SIMD8<Float>(repeating: 0)
        private var index = 0, elapsed = 0.0, latest: Float = 0
        mutating func reset() { self = ReductionHold() }
        mutating func add(_ db: Float, seconds: Double) {
            if elapsed >= Self.step {
                index = (index + 1) & 7; deepest[index] = db; first[index] = db; elapsed = 0
            }
            deepest[index] = max(deepest[index], db)
            latest = db
            elapsed += seconds
        }
        var shown: Float {
            let peak = deepest.max(), start = first[(index + 1) & 7]
            return peak > max(start, latest) + 0.01 ? peak : latest
        }
    }

    /// The strip value each plug-in control stands for (the face's sections switch whole
    /// parts in and out: CMP IN off is ratio 1 and no make-up, GATE off is no range).
    static func stripValue(_ p: StripParameter, _ values: KitValues) -> Float {
        func v(_ i: Int) -> Double { values[i] }
        func on(_ i: Int) -> Bool { values[i] >= 0.5 }
        let value: Double
        switch p {
        case .inputTrim, .micGain, .outputGain, .meterInput, .gateFast, .dynBypass: value = 0
        case .compFast: value = on(P.fastAttack) ? 1 : 0
        case .analog: value = on(P.xfmr) ? 1 : 0
        case .pad: value = on(P.pad) ? 1 : 0
        case .polarity: value = on(P.phase) ? 1 : 0
        case .hpf: value = on(P.hpfIn) ? v(P.hpf) : 0
        case .lpf: value = v(P.lpf) >= lpfOut ? 0 : v(P.lpf)
        case .filterSplit: value = on(P.preDyn) ? 1 : 0
        case .dynPostEQ: value = on(P.postEQ) ? 1 : 0
        case .compThreshold: value = v(P.threshold)
        case .compRatio: value = on(P.dynIn) && on(P.cmpIn) ? v(P.ratio) : 1
        case .compRelease: value = v(P.release) / 1000
        case .gateThreshold: value = v(P.gateThresh)
        case .gateRange: value = on(P.dynIn) && on(P.gate) ? v(P.gateRange) : 0
        case .gateRelease: value = v(P.gateRelease) / 1000
        case .gateMode: value = on(P.gateMode) ? 1 : 0
        case .eqType: value = on(P.black) ? 1 : 0
        case .eqBypass: value = on(P.eqIn) ? 0 : 1
        case .eqSidechain: value = on(P.dynSC) ? 1 : 0
        case .hfGain: value = v(P.hf)
        case .hfFrequency: value = v(P.hfFreq)
        case .hfBell: value = on(P.hfBell) ? 1 : 0
        case .hmfGain: value = v(P.hmf)
        case .hmfFrequency: value = v(P.hmfFreq)
        case .hmfQ: value = v(P.hmfQ)
        case .lmfGain: value = v(P.lmf)
        case .lmfFrequency: value = v(P.lmfFreq)
        case .lmfQ: value = v(P.lmfQ)
        case .lfGain: value = v(P.lf)
        case .lfFrequency: value = v(P.lfFreq)
        case .lfBell: value = on(P.lfBell) ? 1 : 0
        case .eqSolo: value = on(P.solo) ? 1 : 0
        case .soloBand: value = v(P.soloBand).rounded()
        case .width: value = v(P.width)
        case .extraWide: value = on(P.extraWide) ? 1 : 0
        case .widthFilter: value = on(P.widthFilter) ? 1 : 0
        case .bypass: value = on(P.power) ? 0 : 1
        case .externalSidechain: value = on(P.extSC) ? 1 : 0
        case .lpfSlope: value = v(P.lpfSlope).rounded()
        case .hpfSlope: value = v(P.hpfSlope).rounded()
        // The E compressor has program-dependent attack, automatic make-up and manual release.
        case .compAttack, .compMakeup, .compAutoRelease: value = 0
        case .dynUnlink: value = on(P.link) ? 0 : 1
        case .gateAttack: value = on(P.gateFast) ? 0.1 : v(P.gateAttack)
        }
        return Float(value)
    }

    /// The input stage's gain (dB): LINE, or MIC − 50 with FLIP in.
    static func inputDB(_ v: KitValues) -> Double {
        v[P.flip] >= 0.5 ? v[P.mic] - micReference : v[P.line]
    }

    /// The fader and OUTPUT together (linear); the fader's bottom is off.
    static func outputGain(_ v: KitValues) -> Float {
        let fader = v[P.fader] <= faderFloor + 0.01 ? Float(0) : KitMath.dbGain(Float(v[P.fader]))
        return fader * KitMath.dbGain(Float(v[P.output]))
    }
}

/// The plug-in's audio: the input stage, Console E's strip, the fader and OUTPUT, the meters.
final class ConsoleEChannelDSP: KitEffectDSP, KitSidechainDSP {
    private let strip = ChannelStripDSP(sampleRate: 48_000)
    private let saved = KitStore(repeating: Double.nan, count: ConsoleEChannel.params.count)
    private var pre = GainRamp(), post = GainRamp()
    private var rate: Double = 48_000
    private var inputLevel: Float = 0, outputLevel: Float = 0
    let displayFeed = ConsoleEChannel.DisplayFeed()
    private var compHold = ConsoleEChannel.ReductionHold(), gateHold = ConsoleEChannel.ReductionHold()
    private var inputOverHold = 0, eqOverHold = 0
    private var keyLeft: UnsafePointer<Float>?, keyRight: UnsafePointer<Float>?
    private var keyFrames = 0
    /// The first block after a reset takes every setting at once (no glide in from the defaults).
    private var fresh = true
    var latencySamples: Int { 0 }
    deinit { saved.free() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = max(8000, sampleRate)
        strip.prepare(sampleRate: rate)
        for i in saved.indices { saved[i] = .nan }
        reset()
    }

    func reset() {
        strip.reset()
        pre.snap(); post.snap()
        inputLevel = 0; outputLevel = 0; compHold.reset(); gateHold.reset(); inputOverHold = 0; eqOverHold = 0
        fresh = true
    }

    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        keyLeft = left; keyRight = right; keyFrames = left == nil && right == nil ? 0 : frames
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        typealias P = ConsoleEChannel.P
        var changed = false
        for i in 0..<ConsoleEChannel.params.count where saved[i] != v[i] { saved[i] = v[i]; changed = true }
        if changed {
            for p in StripParameter.allCases { strip.setParameter(p, value: ConsoleEChannel.stripValue(p, v)) }
        }
        let power = v.on(P.power)
        pre.set(power ? KitMath.dbGain(Float(ConsoleEChannel.inputDB(v))) : 1)
        post.set(power ? ConsoleEChannel.outputGain(v) : 1)
        if fresh { strip.reset(); pre.snap(); post.snap(); fresh = false }
        let n = block.frames
        pre.begin(frames: n); post.begin(frames: n)
        let l = block.left, r = block.right
        var inPeak: Float = 0, outPeak: Float = 0
        let keyed = keyLeft != nil || keyRight != nil
        for i in 0..<n {
            let g = pre.next()
            let a = l[i] * g, b = r[i] * g
            inPeak = max(inPeak, max(abs(a), abs(b)))
            let out: (Float, Float)
            if keyed {
                let l = i < keyFrames ? (keyLeft?[i] ?? 0) : 0
                let r = i < keyFrames ? (keyRight?[i] ?? l) : 0
                out = strip.process(left: a, right: b, sidechainLeft: l, sidechainRight: r)
            } else {
                out = strip.process(left: a, right: b)
            }
            let h = post.next()
            l[i] = out.0 * h
            r[i] = out.1 * h
            outPeak = max(outPeak, max(abs(l[i]), abs(r[i])))
        }
        keyFrames = 0; keyLeft = nil; keyRight = nil
        // Meters fall 20 dB a second between peaks; overload lamps hold 0.3 s.
        let fall = Float(pow(10, -20.0 / 20 * Double(n) / rate))
        // PAD sits inside the strip; the input meter and OVLD read the signal after it.
        let padded = v.on(P.pad) ? inPeak * 0.1 : inPeak
        inputLevel = max(padded, inputLevel * fall)
        outputLevel = max(outPeak, outputLevel * fall)
        let seconds = Double(n) / rate
        compHold.add(power ? strip.compressorReductionDB : 0, seconds: seconds)
        gateHold.add(power ? strip.gateReductionDB : 0, seconds: seconds)
        let hold = Int(0.3 * rate)
        inputOverHold = power && padded >= 1 ? hold : max(0, inputOverHold - n)
        eqOverHold = power && strip.eqHeadroom ? hold : max(0, eqOverHold - n)
        displayFeed.publish(.init(inputLevel, outputLevel, compHold.shown, inputOverHold > 0 ? 1 : 0,
                                  eqOverHold > 0 ? 1 : 0, gateHold.shown, 0, 0), seconds: seconds)
        strip.resetMeters()
    }

    /// Both sections together, for the slot's GR readout outside the face.
    var gainReductionDB: Float { -(compHold.shown + gateHold.shown) }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        typealias M = ConsoleEChannel.Meter
        out[M.input] = inputLevel
        out[M.output] = outputLevel
        out[M.compReduction] = compHold.shown
        out[M.gateReduction] = gateHold.shown
        out[M.inputOverload] = inputOverHold > 0 ? 1 : 0
        out[M.eqOverload] = eqOverHold > 0 ? 1 : 0
    }
}
