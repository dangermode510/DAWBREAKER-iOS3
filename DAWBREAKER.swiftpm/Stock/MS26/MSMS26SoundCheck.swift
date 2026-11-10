// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import AudioToolbox
import AVFoundation
import Foundation

// MARK: - Sound check: every faceplate control, heard through a real voice
//
// Plays short notes through MS26Voice offline (no audio hardware, no engine, no timing) and
// checks two things:
//   1. every knob and switch on the faceplate changes the sound, and
//   2. ENV 1 and ENV 2 do what each of their labels says (ATTACK, DECAY, SUSTAIN, SUS TIME,
//      RELEASE, ENV AMT), measured as loudness (ENV 1) and brightness (ENV 2) over time.
//
// It takes a few seconds of CPU, so it only runs when the environment variable
// MS26_SOUND_CHECK=1 is set. The GitHub build machine sets it when it runs the self-test on the
// iPad simulator; normal launches (Swift Playgrounds, TestFlight, App Store) never run it.

enum MS26SoundCheck {
    static var isRequested: Bool {
        ProcessInfo.processInfo.environment["MS26_SOUND_CHECK"] == "1"
    }

    /// Low sample rate: plenty to hear every control, and half the work of 44.1 kHz.
    static let sampleRate = 22_050.0

    /// One offline note.
    struct Take {
        var values: [Float]
        var cables: [PanelCable] = []
        var noteHz = 110.0
        /// Seconds of running before the key goes down (the LFO runs, nothing sounds yet).
        var preRoll = 0.0
        /// Seconds the key is held.
        var hold = 0.5
        /// Seconds after the key is released.
        var tail = 0.3
        var modWheel = 0.0
        /// Run FOLLOW (the engine does this whenever something uses it). It listens to the note.
        var follower = false
        /// A note already held during the pre-roll (legato), so the main note slides from it
        /// (GLIDE: a note out of silence starts on its own pitch).
        var leadInHz: Double? = nil
        /// The tempo LFO SYNC follows (BPM, 0 = none).
        var lfoTempo = 0.0

        init(_ values: [Float]) { self.values = values }

        subscript(_ id: MS26ParamID) -> Float {
            get { values[id.rawValue] }
            set { values[id.rawValue] = newValue }
        }
    }

    static func render(_ take: Take) -> [Double] {
        var voice = MS26Voice()
        voice.setSampleRate(sampleRate)
        voice.apply(parameters: take.values)
        let routing = PanelRouting(take.cables)
        voice.setRouting(routing)
        voice.routingActive = PanelRoutingFlags(routing).hasPatches
        voice.espProcessingEnabled = take.follower
        voice.midiModWheel = take.modWheel
        voice.setLFOClock(tempo: take.lfoTempo, beat: .nan)
        voice.prepareForRenderBlock()
        let pre = Int(take.preRoll * sampleRate)
        let held = Int(take.hold * sampleRate)
        let total = pre + held + Int(take.tail * sampleRate)
        var output = [Double](repeating: 0, count: total)
        if pre > 0, let leadIn = take.leadInHz { voice.noteOn(freqHz: leadIn, velocity: 1) }
        guard held > 0 else {
            play(&voice, into: &output, from: 0, count: total)
            return output
        }
        play(&voice, into: &output, from: 0, count: pre)
        voice.noteOn(freqHz: take.noteHz, velocity: 1)
        play(&voice, into: &output, from: pre, count: held)
        voice.noteOff()
        play(&voice, into: &output, from: pre + held, count: total - pre - held)
        return output
    }

    /// `count` samples of `voice` into `output` from `start`, in 256-frame blocks the way the
    /// engine renders them.
    static func play(_ voice: inout MS26Voice, into output: inout [Double], from start: Int, count: Int) {
        let frames = 256
        var left = [Double](repeating: 0, count: frames), right = left
        var position = start
        while position < start + count {
            let n = min(frames, start + count - position)
            for i in 0..<n { left[i] = 0; right[i] = 0 }
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in
                    voice.renderBlock(start: 0, end: n, panPatched: false, left: l.baseAddress!, right: r.baseAddress!)
                }
            }
            for i in 0..<n { output[position + i] = left[i] }
            position += n
        }
    }

    // MARK: Measuring

    /// The samples between two times (seconds from the start of the take).
    static func slice(_ x: [Double], _ from: Double, _ to: Double) -> ArraySlice<Double> {
        let a = max(0, min(x.count, Int(from * sampleRate)))
        let b = max(a, min(x.count, Int(to * sampleRate)))
        return x[a..<b]
    }

    static func rms(_ x: ArraySlice<Double>) -> Double {
        guard !x.isEmpty else { return 0 }
        var sum = 0.0
        for v in x { sum += v * v }
        return (sum / Double(x.count)).squareRoot()
    }

    /// How bright a stretch of sound is: the energy of the sample-to-sample change against the
    /// energy of the sound. A closed low-pass gives a small number, an open one a large number.
    static func brightness(_ x: ArraySlice<Double>) -> Double {
        var change = 0.0
        var energy = 1e-12
        var previous = x.first ?? 0
        for v in x {
            change += (v - previous) * (v - previous)
            energy += v * v
            previous = v
        }
        return change / energy
    }

    /// 0 when two takes are identical; around 1 when they have nothing in common.
    static func difference(_ a: [Double], _ b: [Double]) -> Double {
        var diff = 0.0
        var energy = 1e-12
        for i in 0..<min(a.count, b.count) {
            let d = a[i] - b[i]
            diff += d * d
            energy += a[i] * a[i] + b[i] * b[i]
        }
        return diff / energy
    }

    /// Deterministic random numbers, so every run checks the same playing.
    struct Dice {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z &>> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z &>> 27)) &* 0x94D049BB133111EB
            return z ^ (z &>> 31)
        }
        mutating func unit() -> Double { Double(next() &>> 11) / 9_007_199_254_740_992.0 }
        mutating func int(_ count: Int) -> Int { Int(next() % UInt64(count)) }
    }

    /// Sets a voice up for `take`, the way `render` does.
    static func configure(_ voice: inout MS26Voice, _ take: Take) {
        voice.setSampleRate(sampleRate)
        voice.apply(parameters: take.values)
        let routing = PanelRouting(take.cables)
        voice.setRouting(routing)
        voice.routingActive = PanelRoutingFlags(routing).hasPatches
        voice.espProcessingEnabled = take.follower
        voice.midiModWheel = take.modWheel
        voice.setLFOClock(tempo: take.lfoTempo, beat: .nan)
        voice.prepareForRenderBlock()
    }

    // MARK: Test patches

    /// A dark saw bass whose brightness comes only from ENV 2 (CUTOFF low, ENV AMT up), with the
    /// amplifier held open so only the filter moves.
    static func filterEnvelopeSetup(_ take: inout Take) {
        take[.vco2Level] = 0
        take[.vco1Wave] = 0
        take[.lpfCutoff] = 120
        take[.lpfPeak] = 0.1
        take[.lpfEG] = 0.8
        take[.eg1Sustain] = 1
        take[.eg1Release] = 1.5
    }

    /// FOLLOW hears the note and opens a dark low-pass through a cord into LP CUTOFF, so every
    /// follower knob shows up as brightness.
    static func followerSetup(_ take: inout Take) {
        take.follower = true
        take.hold = 0.6
        take.tail = 0.4
        take[.lpfCutoff] = 200
        take.cables = [PanelCable(output: .espEnvelope, input: .lpf, colorIndex: 0, amount: 1)]
    }

    /// GATE switch / THRESHOLD: a pluck (ENV 1 dies away) that an LFO square into AMP keeps
    /// swelling back. With GATE on, each swell past THRESHOLD restarts ENV 1 and ENV 2 (a filter
    /// pluck through ENV AMT) while the key is held.
    static func restrikeSetup(_ take: inout Take) {
        take.follower = true
        take.hold = 1.0
        take.tail = 0.3
        take[.followGateOn] = 1
        take[.espGain] = 4
        take[.followSensitivity] = 0
        take[.espRelease] = 0.03
        take[.espThreshold] = 0.05
        take[.eg1Attack] = 0.002
        take[.eg1Decay] = 0.06
        take[.eg1Sustain] = 0
        take[.eg2Decay] = 0.08
        take[.eg2Sustain] = 0
        take[.lpfCutoff] = 300
        take[.lpfEG] = 0.8
        take[.lfoWave] = 2
        take[.lfoRate] = 6
        take.cables = [PanelCable(output: .mgTriangle, input: .initialGain, colorIndex: 0, amount: 0.6)]
    }

    /// Sets up the patch so `knob` can be heard (for example PW needs a pulse wave).
    static func prepare(_ take: inout Take, for knob: String) {
        switch knob {
        case "oscAWave", "oscAOct", "masterTune":
            take[.vco2Level] = 0
        case "oscAPW", "oscAPWMAmt":
            take[.vco2Level] = 0
            take[.vco1Wave] = 1
        case "oscAPWMSrc":
            take[.vco2Level] = 0
            take[.vco1Wave] = 1
            take[.vco1PWMAmount] = 0.8
        case "oscBWave", "oscBOct", "oscBDetune":
            take[.vco1Level] = 0
            take[.vco2Level] = 0.8
        case "oscBPW", "oscBPWMAmt":
            take[.vco1Level] = 0
            take[.vco2Level] = 0.8
            take[.vco2Wave] = 1
        case "oscBPWMSrc":
            take[.vco1Level] = 0
            take[.vco2Level] = 0.8
            take[.vco2Wave] = 1
            take[.vco2PWMAmount] = 0.8
        case "extInLevel":
            take.follower = true      // EXT IN turned up runs FOLLOW in the engine
        case "hpfPeak":
            take[.hpfCutoff] = 600
        case "envAmount":
            take[.lpfCutoff] = 200
        case "modRate", "lfoFade", "lfoShape":
            take[.lpfMG] = 0.6
        case "lfoRetrig":
            take[.lpfMG] = 0.6
            take.preRoll = 0.12
        case "lfoSync":
            // Free, the knob runs the LFO at 0.5 Hz. Synced, it points at 1/2: 1.25 Hz at 150 BPM.
            take[.lpfMG] = 0.6
            take[.lfoRate] = 0.5
            take.lfoTempo = 150
            take.hold = 1.0
        case "env1Decay":
            take[.eg1Sustain] = 0.2
        case "env2Attack", "env2Sustain", "env2SustainTime", "env2Release":
            filterEnvelopeSetup(&take)
        case "env2Decay":
            filterEnvelopeSetup(&take)
            take[.eg2Sustain] = 0.1
        case "followGain", "followSensitivity", "followAttack", "followRelease", "followOutput":
            followerSetup(&take)
        case "followGate", "followGateSwitch":
            restrikeSetup(&take)
        case "glide":
            take.leadInHz = 55       // an octave below, held first: GLIDE slides up from it
            take.preRoll = 0.15
        default:
            break
        }
    }

    /// The two settings a knob is compared at (switches use all their positions).
    static func settings(for spec: PanelKnobSpec) -> [Double] {
        if let positions = spec.values { return positions }
        switch spec.id {
        case "oscAPW", "oscBPW": return [0.5, 0.1]   // 5% and 95% are the same sound upside down
        case "followGate": return [0.05, spec.maximum]  // at 0 the gate never closes, so nothing restarts
        default: return [spec.minimum, spec.maximum]
        }
    }

    static func section(of knob: String) -> String {
        if knob.hasPrefix("env1") { return "ENV 1" }
        if knob.hasPrefix("env2") { return "ENV 2" }
        if knob.hasPrefix("follow") { return "FOLLOW" }
        if ["oscALevel", "oscBLevel", "noiseLevel", "extInLevel"].contains(knob) { return "MIXER" }
        if knob.hasPrefix("oscA") || knob == "masterTune" { return "OSC A" }
        if knob.hasPrefix("oscB") { return "OSC B" }
        if ["modRate", "lfoFade", "lfoShape", "lfoRetrig", "lfoSync", "glide", "drone"].contains(knob) { return "MODULATION" }
        return "FILTER"
    }

    static func percent(_ value: Double) -> String { String(format: "%.0f%%", value * 100) }
    static func times(_ value: Double) -> String { value > 99 ? "x99+" : String(format: "x%.1f", value) }

    // MARK: The checks

    struct Outcome {
        var checks = 0
        var failures: [String] = []
        /// Summary lines for the build report.
        var report: [String] = []
    }

    static func run() -> Outcome {
        var checks = 0
        var failures: [String] = []
        func expect(_ condition: Bool, _ message: @autoclosure () -> String) {
            checks += 1
            if !condition { failures.append(message()) }
        }
        var report: [String] = []
        var base = AudioEngineHost.initValues()
        base[MS26ParamID.lpfCutoff.rawValue] = 1500
        base[MS26ParamID.lpfPeak.rawValue] = 0.3

        // 1. Every knob and switch on the faceplate changes the sound.
        var bySection: [String: [String]] = [:]
        for spec in PanelLayout.shared.knobs where spec.x >= 0 && spec.y >= 0 {
            guard let id = MS26ParamID(rawValue: spec.parameter) else { continue }
            var take = Take(base)
            prepare(&take, for: spec.id)
            let positions = settings(for: spec)
            var takes: [[Double]] = []
            for setting in positions {
                var variant = take
                variant[id] = Float(setting)
                takes.append(render(variant))
            }
            var smallest = Double.infinity
            for i in 1..<takes.count {
                let d = difference(takes[i - 1], takes[i])
                smallest = min(smallest, d)
                expect(d > 0.02, "SOUND: \(section(of: spec.id)) \(spec.label) (\(spec.id)) sounds the same at \(positions[i - 1]) and \(positions[i])")
            }
            bySection[section(of: spec.id), default: []].append("\(spec.label) \(percent(smallest))")
        }
        for name in ["OSC A", "OSC B", "MIXER", "FILTER", "MODULATION", "ENV 1", "ENV 2", "FOLLOW"] {
            if let entries = bySection[name] { report.append("\(name): " + entries.joined(separator: " · ")) }
        }

        // 2. ENV 1 (AMP): loudness over time follows each knob.
        var ampPatch = Take(base)
        ampPatch[.lpfCutoff] = 15000
        ampPatch[.vco2Level] = 0
        ampPatch.noteHz = 220
        let amp = ampPatch
        func loudness(_ from: Double, _ to: Double, _ change: (inout Take) -> Void) -> Double {
            var take = amp
            change(&take)
            return rms(slice(render(take), from, to))
        }
        var env1: [String] = []
        func compare(_ list: inout [String], _ name: String, _ more: Double, _ less: Double, atLeast factor: Double) {
            let ratio = more / max(less, 1e-9)
            expect(ratio >= factor, "ENVELOPE: \(name) barely changes the sound (\(times(ratio)), expected \(times(factor)) or more)")
            list.append("\(name.split(separator: " ").dropFirst(2).joined(separator: " ")) \(times(ratio))")
        }
        compare(&env1, "ENV 1 ATTACK",
                loudness(0, 0.03) { $0[.eg1Attack] = 0.001 },
                loudness(0, 0.03) { $0[.eg1Attack] = 1.0 }, atLeast: 3)
        compare(&env1, "ENV 1 DECAY",
                loudness(0.25, 0.35) { $0[.eg1Sustain] = 0.2; $0[.eg1Decay] = 2.0 },
                loudness(0.25, 0.35) { $0[.eg1Sustain] = 0.2; $0[.eg1Decay] = 0.05 }, atLeast: 1.8)
        compare(&env1, "ENV 1 SUSTAIN",
                loudness(0.4, 0.5) { $0[.eg1Decay] = 0.05; $0[.eg1Sustain] = 1 },
                loudness(0.4, 0.5) { $0[.eg1Decay] = 0.05; $0[.eg1Sustain] = 0.25 }, atLeast: 3)
        compare(&env1, "ENV 1 SUS TIME",
                loudness(0.4, 0.5) { $0[.eg1Decay] = 0.05; $0[.eg1SustainTime] = 30 },
                loudness(0.4, 0.5) { $0[.eg1Decay] = 0.05; $0[.eg1SustainTime] = 0.15 }, atLeast: 3)
        compare(&env1, "ENV 1 RELEASE",
                loudness(0.6, 0.7) { $0[.eg1Release] = 1.0 },
                loudness(0.6, 0.7) { $0[.eg1Release] = 0.02 }, atLeast: 5)
        report.append("ENV 1 loudness: " + env1.joined(separator: " · "))

        // 3. ENV 2 (MOD): the filter's brightness over time follows each knob.
        var modPatch = Take(base)
        filterEnvelopeSetup(&modPatch)
        let mod = modPatch
        func bright(_ from: Double, _ to: Double, _ change: (inout Take) -> Void) -> Double {
            var take = mod
            change(&take)
            return brightness(slice(render(take), from, to))
        }
        var env2: [String] = []
        compare(&env2, "ENV 2 ENV AMT",
                bright(0.02, 0.06) { $0[.lpfEG] = 0.8 },
                bright(0.02, 0.06) { $0[.lpfEG] = 0 }, atLeast: 2)
        compare(&env2, "ENV 2 ATTACK",
                bright(0.005, 0.04) { $0[.eg2Attack] = 0.002 },
                bright(0.005, 0.04) { $0[.eg2Attack] = 0.6 }, atLeast: 1.5)
        compare(&env2, "ENV 2 DECAY",
                bright(0.15, 0.25) { $0[.eg2Sustain] = 0; $0[.eg2Decay] = 2.0 },
                bright(0.15, 0.25) { $0[.eg2Sustain] = 0; $0[.eg2Decay] = 0.05 }, atLeast: 1.5)
        compare(&env2, "ENV 2 SUSTAIN",
                bright(0.4, 0.5) { $0[.eg2Decay] = 0.05; $0[.eg2Sustain] = 1 },
                bright(0.4, 0.5) { $0[.eg2Decay] = 0.05; $0[.eg2Sustain] = 0 }, atLeast: 2)
        compare(&env2, "ENV 2 SUS TIME",
                bright(0.4, 0.5) { $0[.eg2Decay] = 0.05; $0[.eg2Sustain] = 1; $0[.eg2SustainTime] = 30 },
                bright(0.4, 0.5) { $0[.eg2Decay] = 0.05; $0[.eg2Sustain] = 1; $0[.eg2SustainTime] = 0.1 }, atLeast: 1.5)
        compare(&env2, "ENV 2 RELEASE",
                bright(0.6, 0.75) { $0[.eg2Sustain] = 1; $0[.eg2Release] = 2.0 },
                bright(0.6, 0.75) { $0[.eg2Sustain] = 1; $0[.eg2Release] = 0.02 }, atLeast: 1.5)
        // A cord in LP CUTOFF used to switch ENV AMT off. Now it adds to it.
        let lfoCord = [PanelCable(output: .mgTriangle, input: .lpf, colorIndex: 0, amount: 0.3)]
        compare(&env2, "ENV 2 ENV AMT+CORD",
                bright(0.02, 0.06) { $0.cables = lfoCord; $0[.lpfEG] = 0.8 },
                bright(0.02, 0.06) { $0.cables = lfoCord; $0[.lpfEG] = 0 }, atLeast: 2)
        report.append("ENV 2 brightness: " + env2.joined(separator: " · "))

        // 4. LFO TRIANGLE and SAW are different shapes (in INIT they used to be the same ramp).
        var shapes = Take(base)
        shapes[.lpfMG] = 0.6
        shapes[.lfoRate] = 2
        shapes[.lfoWave] = 1
        let triangle = render(shapes)
        shapes[.lfoWave] = 3
        let shapeDifference = difference(triangle, render(shapes))
        expect(shapeDifference > 0.02, "SOUND: LFO TRIANGLE and SAW sound the same (\(percent(shapeDifference)))")
        report.append("LFO TRIANGLE vs SAW: \(percent(shapeDifference))")

        // 5. MOD wheel: LFO vibrato when it goes up.
        var wheel = Take(base)
        wheel[.vco2Level] = 0
        let still = render(wheel)
        wheel.modWheel = 1
        let vibrato = difference(still, render(wheel))
        expect(vibrato > 0.05, "SOUND: the MOD wheel does not add vibrato (\(percent(vibrato)))")
        report.append("MOD wheel vibrato: \(percent(vibrato))")

        // 7. The voice bank (MS26VoiceBank), as the render callback drives it: random playing,
        //    pedal and POLY / MONO switches, then every key let go, must leave nothing sounding;
        //    and a voice reused for a new note must play exactly like a brand-new voice.
        var dice = Dice(state: 0x5EED_0778)
        let bankLeft = UnsafeMutablePointer<Double>.allocate(capacity: 128)
        let bankRight = UnsafeMutablePointer<Double>.allocate(capacity: 128)
        defer { bankLeft.deallocate(); bankRight.deallocate() }
        var stuckRounds = 0
        for round in 0..<6 {
            let bank = MS26VoiceBank(maxFrames: 128)
            let player = MS26PlayState()
            player.change { $0.sampleRate = sampleRate }
            player.reset(polyphonic: round % 2 == 0)
            var values = base
            values[MS26ParamID.eg1Release.rawValue] = 0.2
            let routing = PanelRouting()
            let flags = PanelRoutingFlags()
            var firstBlock = true
            func block() -> Double {
                bankLeft.update(repeating: 0, count: 128)
                bankRight.update(repeating: 0, count: 128)
                bank.follow(player, parameters: values, routing: routing, flags: flags, espNeeded: false)
                if bank.needsRendering(initialGainOn: false, flags: flags) {
                    bank.prepareVoices(parameters: firstBlock ? values : nil, routing: firstBlock ? routing : nil,
                                       flags: flags, espNeeded: false)
                    bank.render(start: 0, end: 128, panPatched: false, left: bankLeft, right: bankRight)
                } else if firstBlock {
                    bank.prepareIdle(parameters: values, routing: routing, flags: flags, espNeeded: false)
                }
                firstBlock = false
                var peak = 0.0
                for i in 0..<128 { peak = max(peak, bankLeft[i].magnitude) }
                return peak
            }
            var pressed: [UInt8] = []
            for _ in 0..<300 {
                let roll = dice.unit()
                if roll < 0.45 {
                    let note = UInt8(36 + dice.int(48))
                    player.press(note, velocity: UInt8(1 + dice.int(127)))
                    pressed.append(note)
                } else if roll < 0.8, !pressed.isEmpty {
                    player.release(pressed.remove(at: dice.int(pressed.count)))
                } else if roll < 0.9 {
                    player.setPedal(dice.unit() < 0.5)
                } else if roll < 0.92 {
                    player.reset(polyphonic: dice.unit() < 0.5)
                    pressed.removeAll()
                }
                for _ in 0..<dice.int(4) { _ = block() }
            }
            for note in player.soundingKeys { player.release(note) }
            player.setPedal(false)
            for _ in 0..<Int(sampleRate) / 128 { _ = block() }
            if bank.needsRendering(initialGainOn: false, flags: flags) || block() > 1e-9 { stuckRounds += 1 }
        }
        expect(stuckRounds == 0, "VOICES: \(stuckRounds) of 6 rounds of random playing left a note sounding after every key was let go")

        var reuseDifferences = 0
        for index in 0..<4 {
            var used = Take(base)
            prepare(&used, for: ["oscAPWMSrc", "lfoShape", "followOutput", "env2Decay"][index])
            var target = Take(base)
            target[.lpfCutoff] = Float(300 + 400 * index)
            target[.lpfEG] = 0.5
            if index % 2 == 0 { target.cables = [PanelCable(output: .mgTriangle, input: .lpf, colorIndex: 0, amount: 0.3)] }
            var reused = MS26Voice()
            configure(&reused, used)
            reused.noteOn(freqHz: 220, velocity: 0.9)
            var played = [Double](repeating: 0, count: 4000)
            play(&reused, into: &played, from: 0, count: 3000)
            reused.noteOff()
            play(&reused, into: &played, from: 3000, count: 1000)
            reused.restartClean()
            configure(&reused, target)
            var fresh = MS26Voice()
            configure(&fresh, target)
            reused.noteOn(freqHz: 330, velocity: 0.7)
            fresh.noteOn(freqHz: 330, velocity: 0.7)
            var again = [Double](repeating: 0, count: 4000), new = again
            play(&reused, into: &again, from: 0, count: 4000)
            play(&fresh, into: &new, from: 0, count: 4000)
            var largest = 0.0
            for n in 0..<4000 { largest = max(largest, (again[n] - new[n]).magnitude) }
            if largest > 0 { reuseDifferences += 1 }
        }
        expect(reuseDifferences == 0, "VOICES: a reused voice played \(reuseDifferences) of 4 patches differently from a new voice")
        report.append("VOICES: random playing left \(stuckRounds) notes stuck in 6 rounds · reused voice = new voice in \(4 - reuseDifferences) of 4 patches")

        // 8. FOLLOW listens to the synth itself, so it could feed a note back into itself. Every
        //    such loop must still end when the key is let go: FOLLOW into AMP, EXT IN into AMP,
        //    FOLLOW into ENV 2 TRIG, the GATE switch, and EXT IN feedback, all turned up hard.
        var loops: [(String, Take)] = []
        func loop(_ name: String, _ cables: [PanelCable]) {
            var take = Take(base)
            take.follower = true
            take.hold = 0.5
            take.tail = 3.0
            take[.espGain] = 10
            take[.followSensitivity] = 1
            take[.followOutput] = 1
            take[.followGateOn] = 1
            take[.extLevel] = 1
            take[.eg1Release] = 0.3
            take.cables = cables
            loops.append((name, take))
        }
        loop("FOLLOW > AMP", [PanelCable(output: .espEnvelope, input: .initialGain, colorIndex: 0, amount: 1)])
        loop("EXT IN > AMP", [PanelCable(output: .espAmp, input: .initialGain, colorIndex: 0, amount: 1)])
        loop("FOLLOW > ENV 2 TRIG", [PanelCable(output: .espEnvelope, input: .trigger, colorIndex: 0, amount: 1)])
        loop("GATE + EXT IN", [])
        var held: [String] = []
        for (name, take) in loops {
            let sound = render(take)
            let playing = rms(slice(sound, 0.1, 0.5))
            let end = rms(slice(sound, 3.0, 3.5))
            expect(playing > 0.001, "FOLLOW: the \(name) loop test patch makes no sound while the key is held")
            if !(end < 1e-6) { held.append(name) }
            expect(end < 1e-6, "FOLLOW: \(name) kept the note sounding after the key was let go")
        }
        report.append("FOLLOW loops after the key is let go: " + (held.isEmpty ? "all \(loops.count) stopped" : "still sounding: " + held.joined(separator: ", ")))

        // 6. Factory presets after the 0.7.7 conversion: how many wanted a cutoff below the
        //    knob's 50 Hz floor (those few sound very slightly brighter than in 0.7.6).
        let cutoffFloor = PanelLayout.shared.knob(for: .lpfCutoff)?.minimum ?? 50
        let belowFloor = MS26FactoryBank.makeAll().filter { Double($0.values[MS26ParamID.lpfCutoff.rawValue]) < cutoffFloor - 0.5 }
        report.append("Factory presets at the 50 Hz cutoff floor after conversion: \(belowFloor.count)"
                      + (belowFloor.isEmpty ? "" : " (" + belowFloor.prefix(8).map(\.name).joined(separator: ", ") + ")"))

        // 9. Every factory sound whose triangle is leaned by PW or moved by PWM can be heard: that
        //    oscillator alone, as the preset has it, against the same preset with PW at 50% and
        //    no PWM. (Up to 0.8.3 such a triangle stuck at its limit: silence.)
        var leanedTriangles = 0
        var quietest = 0.0
        for preset in MS26FactoryBank.makeAll() {
            for oscA in [true, false] {
                let wave: MS26ParamID = oscA ? .vco1Wave : .vco2Wave
                guard preset.values[wave.rawValue].rounded() == 2 else { continue }
                let pw: MS26ParamID = oscA ? .vco1PulseWidth : .vco2PulseWidth
                let pwm: MS26ParamID = oscA ? .vco1PWMAmount : .vco2PWMAmount
                let other: MS26ParamID = oscA ? .vco2Level : .vco1Level
                let jack: MS26Jack = oscA ? .pwmA : .pwmB
                let cables = preset.cables ?? []
                let moved = abs(preset.values[pw.rawValue] - 0.5) > 0.01 || preset.values[pwm.rawValue] > 0.001
                    || cables.contains { $0.input == jack }
                guard moved else { continue }
                var take = Take(preset.values)
                take.cables = cables
                take.noteHz = 261.625565
                take.hold = 0.6
                take.tail = 0
                take[other] = 0
                take[.noiseLevel] = 0
                take[.ringModDepth] = 0
                var centred = take
                centred[pw] = 0.5
                centred[pwm] = 0
                centred.cables = cables.filter { $0.input != jack }
                let reference = rms(slice(render(centred), 0.05, 0.6))
                guard reference > 1e-4 else { continue }   // that oscillator is turned down in this preset
                let level = rms(slice(render(take), 0.05, 0.6))
                let dB = 20 * log10(max(level, 1e-9) / reference)
                leanedTriangles += 1
                quietest = min(quietest, dB)
                expect(dB > -9, "SOUND: \(preset.name): OSC \(oscA ? "A" : "B")'s triangle is \(Int(dB)) dB quieter than at PW 50%")
            }
        }
        report.append("TRIANGLE: \(leanedTriangles) factory triangles leaned by PW or moved by PWM, all heard (quietest \(String(format: "%.1f", quietest)) dB against PW 50%)")

        // 10. The plug-in engine (what Logic, Cubasis and AUM run), driven the way a host drives
        //     it: notes land on their exact sample, automation reaches the sound, a note let go
        //     stops, HOST SYNC steps with the DAW's clock and stops with it, and a saved project
        //     comes back exactly. Then the installed AUv3 itself, if the simulator lists it.
        report.append(contentsOf: pluginChecks(expect))

        // 11. MOD AMOUNT: the host's automation turns a cord's depth exactly like loading it
        //     at that depth, and a knob with no cord waits for the next cord plugged in.
        report.append(contentsOf: modAmountChecks(expect))

        return Outcome(checks: checks, failures: failures, report: report)
    }

    static func modAmountChecks(_ expect: (Bool, @autoclosure () -> String) -> Void) -> [String] {
        let frames = 512
        let lpfAmount = MS26ParamID.modAmountLPF.rawValue
        // Three plug-ins play the same note with LFO > LP CUTOFF: at full depth, at full depth
        // automated to 0 on the first sample, and loaded at 0.
        func take(cordAmount: Float, automateTo: Float?) -> [Float] {
            let host = AudioEngineHost(hosting: .plugin)
            host.prepareForHost(sampleRate: 48_000, musicalContext: nil, transportState: nil)
            var values = AudioEngineHost.initValues()
            values[MS26ParamID.lfoRate.rawValue] = 6
            host.applyPresetValues(values, cables: [PanelCable(output: .mgTriangle, input: .lpf, colorIndex: 0, amount: cordAmount)])
            let left = UnsafeMutablePointer<Float>.allocate(capacity: frames)
            let list = AudioBufferList.allocate(maximumBuffers: 1)
            defer { left.deallocate(); free(list.unsafeMutablePointer) }
            list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: left)
            let note = UnsafeMutablePointer<AURenderEvent>.allocate(capacity: 1)
            note.initialize(to: AURenderEvent(MIDI: AUMIDIEvent(next: nil, eventSampleTime: 0, eventType: .MIDI, reserved: 0,
                                                                 length: 3, cable: 0, data: (0x90, 48, 110))))
            let automation = UnsafeMutablePointer<AURenderEvent>.allocate(capacity: 1)
            automation.initialize(to: AURenderEvent(parameter: AUParameterEvent(
                next: nil, eventSampleTime: 0, eventType: .parameter, reserved: (0, 0, 0),
                rampDurationSampleFrames: 0, parameterAddress: AUParameterAddress(lpfAmount), value: automateTo ?? 0)))
            defer { note.deallocate(); automation.deallocate() }
            if automateTo != nil { note.pointee.head.next = UnsafeMutablePointer(automation) }
            var out: [Float] = []
            for block in 0..<60 {
                _ = host.renderForHost(frameCount: frames, output: list.unsafeMutablePointer, sampleTime: Double(block * frames),
                                       events: block == 0 ? UnsafePointer(note) : nil)
                out.append(contentsOf: UnsafeBufferPointer(start: left, count: frames))
            }
            return out
        }
        func biggestGap(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).reduce(0) { max($0, abs($1.0 - $1.1)) } }
        let full = take(cordAmount: 1, automateTo: nil)
        let automated = take(cordAmount: 1, automateTo: 0)
        let loadedAtZero = take(cordAmount: 0, automateTo: nil)
        let moved = biggestGap(full, automated), same = biggestGap(automated, loadedAtZero)
        expect(moved > 0.01, "MOD AMOUNT: automating AMT LP CUT to 0 didn't change the sound (\(moved))")
        expect(same < 0.0001, "MOD AMOUNT: automated to 0 doesn't sound like the cord loaded at 0 (\(same))")

        // On the panel: a knob set with no cord in waits, and the next cord plays at it.
        let engine = AudioEngineHost(hosting: .plugin)
        var waiting = AudioEngineHost.initValues()
        waiting[MS26ParamID.modAmountPitchA.rawValue] = -0.4
        engine.applyPresetValues(waiting)
        engine.connectCable(output: .mgTriangle, input: .pitchA)
        let cord = engine.panelCables.first { $0.input == .pitchA }
        expect(cord.map { abs($0.amount + 0.4) < 0.0001 } == true, "MOD AMOUNT: a new cord didn't take its knob's depth (\(cord?.amount ?? .nan))")
        // A second cord in the same jack stacks (it doesn't unplug the first), has its own depth,
        // and the knob stays with the first cord until that one is pulled out.
        engine.connectCable(output: .eg2Out, input: .pitchA)
        let pitchCords = engine.panelCables.filter { $0.input == .pitchA }
        expect(pitchCords.map(\.output) == [.mgTriangle, .eg2Out], "PATCH ROUTER: a second cord into A PITCH didn't stack (\(pitchCords.map(\.output)))")
        if let second = pitchCords.last, let first = pitchCords.first {
            engine.setCableAmount(second.id, 0.7)
            expect(abs(engine.modAmount(.pitchA) + 0.4) < 0.0001, "PATCH ROUTER: the stacked cord's knob turned the jack's MOD AMOUNT")
            engine.removeCable(first.id)
            expect(abs(engine.modAmount(.pitchA) - 0.7) < 0.0001, "PATCH ROUTER: the knob didn't pass to the cord left in the jack")
        }
        return [String(format: "MOD AMOUNT: LP CUT automated to 0: moved the sound by %.3f, same as loading it at 0 (%.6f); a new cord takes its knob's depth", moved, same)]
    }

    private final class FakeHostClock {
        var beat = 0.0
        var playing = false
    }

    static func pluginChecks(_ expect: (Bool, @autoclosure () -> String) -> Void) -> [String] {
        var lines: [String] = []
        let rate = 48_000.0
        let frames = 512
        let host = AudioEngineHost(hosting: .plugin)
        let clock = FakeHostClock()
        let context: AUHostMusicalContextBlock = { tempo, _, _, beat, _, _ in
            tempo?.pointee = 120
            beat?.pointee = clock.beat
            return true
        }
        let transport: AUHostTransportStateBlock = { flags, position, _, _ in
            flags?.pointee = clock.playing ? .moving : []
            position?.pointee = clock.beat * rate / 2
            return true
        }
        host.prepareForHost(sampleRate: rate, musicalContext: context, transportState: transport)

        let left = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        let list = AudioBufferList.allocate(maximumBuffers: 2)
        defer { left.deallocate(); right.deallocate(); free(list.unsafeMutablePointer) }
        list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: left)
        list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: right)
        var sampleTime = 0.0
        func render(_ events: UnsafePointer<AURenderEvent>? = nil) -> [Float] {
            clock.beat = sampleTime / rate * 2      // 120 BPM: two beats a second
            _ = host.renderForHost(frameCount: frames, output: list.unsafeMutablePointer, sampleTime: sampleTime, events: events)
            sampleTime += Double(frames)
            return Array(UnsafeBufferPointer(start: left, count: frames))
        }
        func midiEvent(at offset: Int, _ status: UInt8, _ data1: UInt8, _ data2: UInt8) -> UnsafeMutablePointer<AURenderEvent> {
            let event = UnsafeMutablePointer<AURenderEvent>.allocate(capacity: 1)
            event.initialize(to: AURenderEvent(MIDI: AUMIDIEvent(next: nil, eventSampleTime: AUEventSampleTime(sampleTime) + AUEventSampleTime(offset),
                                                                  eventType: .MIDI, reserved: 0, length: 3, cable: 0, data: (status, data1, data2))))
            return event
        }
        func peak(_ x: ArraySlice<Float>) -> Float { x.reduce(0) { max($0, abs($1)) } }

        // A note on sample 200 of a buffer: silence before it, sound after it.
        _ = render()
        let on = midiEvent(at: 200, 0x90, 60, 110)
        let struck = render(UnsafePointer(on))
        on.deallocate()
        let before = peak(struck[0..<200]), after = peak(struck[200..<frames])
        expect(before == 0 && after > 0.0001, "PLUG-IN: a host note at sample 200 sounded at the wrong time (before \(before), after \(after))")
        lines.append("PLUG-IN: host note on sample 200: silent before it, \(after > 0.0001 ? "sounding" : "SILENT") from it")

        // Automation: OUTPUT to zero from the host's automation lane.
        for _ in 0..<10 { _ = render() }
        let loud = peak(render()[...])
        let automation = UnsafeMutablePointer<AURenderEvent>.allocate(capacity: 1)
        automation.initialize(to: AURenderEvent(parameter: AUParameterEvent(
            next: nil, eventSampleTime: AUEventSampleTime(sampleTime), eventType: .parameter, reserved: (0, 0, 0),
            rampDurationSampleFrames: 0, parameterAddress: AUParameterAddress(MS26ParamID.masterVolume.rawValue), value: 0)))
        _ = render(UnsafePointer(automation))
        automation.deallocate()
        for _ in 0..<6 { _ = render() }
        let quiet = peak(render()[...])
        expect(loud > 0.001 && quiet < loud * 0.05, "PLUG-IN: OUTPUT automation didn't reach the sound (\(loud) → \(quiet))")
        lines.append(String(format: "PLUG-IN: OUTPUT automated to 0: level %.4f → %.5f", loud, quiet))
        let restore = UnsafeMutablePointer<AURenderEvent>.allocate(capacity: 1)
        restore.initialize(to: AURenderEvent(parameter: AUParameterEvent(
            next: nil, eventSampleTime: AUEventSampleTime(sampleTime), eventType: .parameter, reserved: (0, 0, 0),
            rampDurationSampleFrames: 0, parameterAddress: AUParameterAddress(MS26ParamID.masterVolume.rawValue), value: 0.82)))
        _ = render(UnsafePointer(restore))
        restore.deallocate()

        // Let go: the note stops (no stuck notes through the host path either).
        let off = midiEvent(at: 0, 0x80, 60, 0)
        _ = render(UnsafePointer(off))
        off.deallocate()
        for _ in 0..<120 { _ = render() }
        let released = peak(render()[...])
        expect(released < 0.00001, "PLUG-IN: a host note kept sounding after its note-off (\(released))")

        // HOST SYNC: armed, the DAW plays one second at 120 BPM = 8 sixteenths (9 boundaries
        // counting the one the second ends on), then stops; the sequencer stops with it.
        sampleTime = 0
        host.setSequencerRunning(true)
        clock.playing = true
        let startSteps = host.hostSequencerStepsPlayed
        var heard: Float = 0
        for _ in 0..<94 { heard = max(heard, peak(render()[...])) }
        let steps = host.hostSequencerStepsPlayed - startSteps
        clock.playing = false
        for _ in 0..<120 { _ = render() }
        let afterStop = peak(render()[...])
        host.setSequencerRunning(false)
        expect(steps >= 8 && steps <= 9 && heard > 0.001, "PLUG-IN: HOST SYNC played \(steps) steps in one second at 120 BPM (expected 8-9), level \(heard)")
        expect(afterStop < 0.00001, "PLUG-IN: the sequencer kept sounding after the DAW stopped (\(afterStop))")
        lines.append("PLUG-IN: HOST SYNC, one second at 120 BPM: \(steps) steps, stopped with the DAW: \(afterStop < 0.00001 ? "yes" : "NO")")

        // A saved project comes back exactly.
        var values = AudioEngineHost.initValues()
        values[MS26ParamID.lpfCutoff.rawValue] = 777
        values[MS26ParamID.vco1Wave.rawValue] = 2
        let cords = [PanelCable(output: .mgTriangle, input: .lpf, colorIndex: 1, amount: 0.4)]
        host.applyPresetValues(values, cables: cords)
        var pattern = MS26SequencerSnapshot.initPattern
        pattern.channelA[3] = 0.5
        pattern.gates[5] = false
        host.applySequencerSnapshot(pattern)
        let saved = host.pluginStateData()
        let reopened = AudioEngineHost(hosting: .plugin)
        let restored = saved.map { reopened.restorePluginState($0) } ?? false
        expect(restored && reopened.capturePresetValues() == host.capturePresetValues() && reopened.panelCables == host.panelCables
               && reopened.captureSequencerSnapshot() == host.captureSequencerSnapshot(),
               "PLUG-IN: a saved project doesn't come back the same")
        lines.append("PLUG-IN: project saved and reopened: " + (restored ? "same knobs, cords and sequencer" : "FAILED"))

        lines.append(installedPluginCheck(expect))
        return lines
    }

    /// The real AUv3, loaded the way a host loads it, plays a note. The simulator has to have
    /// registered the plug-in when the app was installed; if it hasn't, that is reported.
    static func installedPluginCheck(_ expect: (Bool, @autoclosure () -> String) -> Void) -> String {
        func code(_ text: String) -> OSType { text.utf8.reduce(0) { ($0 << 8) | OSType($1) } }
        var description = AudioComponentDescription(componentType: kAudioUnitType_MusicDevice, componentSubType: code("ms26"),
                                                    componentManufacturer: code("Tdgr"), componentFlags: 0, componentFlagsMask: 0)
        guard AudioComponentFindNext(nil, &description) != nil else {
            return "PLUG-IN: the installed AUv3 isn't listed in this simulator (not checked here)"
        }
        let done = DispatchSemaphore(value: 0)
        var loaded: AVAudioUnit?
        var failure = ""
        AVAudioUnit.instantiate(with: description, options: .loadOutOfProcess) { unit, error in
            loaded = unit
            failure = error.map { "\($0)" } ?? ""
            done.signal()
        }
        guard done.wait(timeout: .now() + 20) == .success, let unit = loaded else {
            return "PLUG-IN: the installed AUv3 is listed but didn't load in the simulator (\(failure.isEmpty ? "timed out" : failure))"
        }
        let engine = AVAudioEngine()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2) else { return "PLUG-IN: no audio format" }
        do {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
            engine.attach(unit)
            engine.connect(unit, to: engine.mainMixerNode, format: format)
            try engine.start()
        } catch {
            return "PLUG-IN: the installed AUv3 loaded but couldn't start offline: \(error)"
        }
        let note: [UInt8] = [0x90, 60, 110]
        note.withUnsafeBufferPointer { unit.auAudioUnit.scheduleMIDIEventBlock?(AUEventSampleTimeImmediate, 0, 3, $0.baseAddress!) }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 512) else { return "PLUG-IN: no buffer" }
        var level: Float = 0
        for _ in 0..<40 {
            guard (try? engine.renderOffline(512, to: buffer)) == .success, let data = buffer.floatChannelData else { break }
            for i in 0..<Int(buffer.frameLength) { level = max(level, abs(data[0][i])) }
        }
        engine.stop()
        expect(level > 0.001, "PLUG-IN: the installed AUv3 loaded like a host loads it but a note made no sound (\(level))")
        let name = unit.auAudioUnit.audioUnitName ?? "MS26"
        let parameters = unit.auAudioUnit.parameterTree?.allParameters.count ?? 0
        let presets = unit.auAudioUnit.factoryPresets?.count ?? 0
        return String(format: "PLUG-IN: installed AUv3 \"%@\" loaded like a host loads it: a note peaks at %.3f, %d automatable parameters, %d factory presets",
                      name, level, parameters, presets)
    }
}
