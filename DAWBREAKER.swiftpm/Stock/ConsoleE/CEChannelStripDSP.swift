// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from ConsoleE. Renamed types: see Stock/ConsoleE/PORT_NOTES.md.
import Foundation

/// A portable, stereo-linked British-console channel strip. This is a documented
/// digital approximation, not a measured model of any hardware circuit.
///
/// The audio/render thread owns this object, including setParameter and meters.
/// UI/host threads must deliver changes through their own queue. Processing uses
/// fixed state and does not allocate or lock. Meter peaks accumulate until reset.
///
/// Real-time design (click-free at a 128-frame buffer, minimal CPU):
/// * Controls are smoothed at control rate (every 16 samples) and gains are
///   ramped per sample between control ticks, so no per-sample pow() or loop
///   over every parameter runs on the audio path.
/// * Filter coefficients are only recalculated while a control is moving.
/// * Sections that are switched off or neutral (dynamics, audition, width,
///   detector chains) are skipped entirely, and silent input goes idle.
/// * Bypass crossfades; routing, EQ type, bell and audition switches duck the
///   output for a few milliseconds around the change, so nothing clicks.
///
/// EQ TYPE selects one of two topologies:
/// * Brown 02: gains reach ±18 dB like the knob, the mid bands use proportional Q (the
///   bell narrows as its gain rises and widens toward 0 dB), the high-pass is
///   12 dB/oct, and the filters never leave the signal path: at OUT they park
///   at the ends of their ranges and keep shaping the phase.
/// * Black 242: gains reach ±18 dB, the mid bands keep the knob's Q at any
///   gain (constant Q), the high-pass is an 18 dB/oct third-order Butterworth,
///   and a filter at OUT is skipped completely, so the path stays clean.
/// Holding the HPF knob can override the EQ type's high-pass slope with a
/// fixed 12 or 24 dB/oct.
final class ChannelStripDSP {
    private static let controlInterval = 16
    /// Where Brown's filters rest when their knobs are at OUT: the bottom of
    /// the high-pass range and the top of the low-pass range.
    static let brownParkedHighPassHz = 16.0
    static let brownParkedLowPassHz = 22_000.0
    /// How strongly Brown's mid-band Q follows the gain (k in
    /// Q = Q_knob * (1 + k * |gain| / 15)): k = 1 doubles the Q at ±15 dB.
    static let brownProportionalQ = 1.0
    /// Analog saturation drive: about 0.5% third harmonic at -6 dBFS.
    private static let drive = 0.6

    private var target = StripParameter.defaults.map(Double.init)
    private var smoothed = StripParameter.defaults.map(Double.init)
    private var sampleRate: Double = 48_000
    private var tickSmoothing = 0.0
    private var controlCountdown = 0
    private var controlsMoving = true
    private let inverseInterval = 1.0 / Double(ChannelStripDSP.controlInterval)

    // Per-sample ramps for everything that scales or mixes audio.
    private var inputGain = Ramp(1), outputGain = Ramp(1), analogMix = Ramp(0)
    private var eqBypassMix = Ramp(0), dynamicsWet = Ramp(1), soloMix = Ramp(0)
    private var widthAmount = Ramp(1), extraAmount = Ramp(0), bassProtect = Ramp(0)
    private var hpWet = Ramp(0), lpWet = Ramp(0)
    /// Brown's low-pass corner, smoothed on its own so moving between OUT
    /// (parked at the top) and a setting sweeps instead of jumping.
    private var brownLowPassHz = ChannelStripDSP.brownParkedLowPassHz
    private var compFastMix = Ramp(0), gateFastMix = Ramp(0), gateModeMix = Ramp(0)
    private var makeup = Ramp(0)

    private var mainFilters = FilterPair()
    private var detectorFilters = FilterPair()
    private var mainEQ = Equalizer()
    private var detectorEQ = Equalizer()
    private var audition = StereoBiquad()
    private var bassMid = StereoBiquad()
    private var bassSide = StereoBiquad()

    /// Detector and gain state: `dyn` for the linked pair (or the left side), `dynRight` for the
    /// right side while the dynamics are unlinked (`dynUnlink`).
    private var dyn = CEDynamicsState()
    private var dynRight = CEDynamicsState()
    /// Fixed attack times from the ATTACK knobs (0 = the program-dependent attack) and the
    /// auto-release's fast and slow recovery.
    private var fixedCompAttack = 0.0, fixedGateAttack = 0.0
    private var autoFastRelease = 0.0, sustainCoefficient = 0.0
    private var compressorReleaseCoefficient = 0.0
    private var gateReleaseCoefficient = 0.0
    private var fastCoefficient = 0.0
    private var slowAttackCoefficient = 0.0
    private var transientAttackCoefficient = 0.0
    private var envelopeReleaseCoefficient = 0.0
    private var detectorAttackCoefficient = 0.0
    private var gateAttackCoefficient = 0.0
    private var gateFastCoefficient = 0.0
    private var inverseRatio = 1.0

    // Switching: the topology in use, and the duck used to change it.
    private var active = Topology()
    private var switchGain = 1.0
    private var switchStep = 0.0
    private var switchPhase = SwitchPhase.idle
    private var switchSamples = 192

    // Bypass crossfade (0 = processing, 1 = fully bypassed).
    private var hostBypass = false
    private var bypassMix = 0.0
    private var auditionRunning = false
    private var widthRunning = false
    private var quietSamples = 0
    private var idleThreshold = 24_000

    private(set) var inputPeakLeft: Float = 0
    private(set) var inputPeakRight: Float = 0
    private(set) var outputPeakLeft: Float = 0
    private(set) var outputPeakRight: Float = 0
    private(set) var compressorReductionDB: Float = 0
    private(set) var gateReductionDB: Float = 0
    private(set) var eqHeadroom = false

    /// True once input and output have been silent long enough for every
    /// filter tail to die away and no control is moving. Hosts may skip
    /// rendering entirely while silent input keeps it idle.
    var isIdle: Bool {
        quietSamples > idleThreshold && !controlsMoving && switchPhase == .idle
            && (bypassMix == 0 || bypassMix == 1)
    }

    init(sampleRate: Double = 48_000) { prepare(sampleRate: sampleRate) }

    func prepare(sampleRate: Double) {
        self.sampleRate = sampleRate.isFinite && sampleRate >= 8_000 && sampleRate <= 384_000 ? sampleRate : 48_000
        // A 1.5 ms time constant (DAWBREAKER's knob glide, `ControlGlide.seconds`): a turn is
        // heard at once; gains still ramp per sample between ticks, so it never clicks.
        tickSmoothing = exp(-Double(Self.controlInterval) / (0.0015 * self.sampleRate))
        fastCoefficient = timeCoefficient(0.001)
        slowAttackCoefficient = timeCoefficient(0.030)
        transientAttackCoefficient = timeCoefficient(0.008)
        envelopeReleaseCoefficient = timeCoefficient(0.010)
        // The detector follows peaks within 0.1 ms; each section's own attack
        // sets how fast it reacts. The gate opens fully (from its whole range
        // to within 1 dB) in 1.5 ms, or 0.1 ms with FAST, like the console's
        // gate, so drum hits keep their front edge.
        detectorAttackCoefficient = timeCoefficient(0.0001)
        gateAttackCoefficient = timeCoefficient(0.0015 / 4)
        gateFastCoefficient = timeCoefficient(0.0001 / 4)
        sustainCoefficient = timeCoefficient(0.5)
        switchSamples = max(32, Int(self.sampleRate * 0.004))
        idleThreshold = Int(self.sampleRate * 0.5)
        reset()
    }

    /// Clears audio history and adopts current target parameters immediately.
    func reset() {
        // Keep both preallocated arrays uniquely owned. Array assignment would
        // share storage and make the next render sample allocate on mutation.
        for index in smoothed.indices { smoothed[index] = target[index] }
        brownLowPassHz = brownLowPassGoal
        resetAudioState()
        active = desiredTopology()
        switchGain = 1; switchStep = 0; switchPhase = .idle
        bypassMix = isBypassRequested ? 1 : 0
        controlCountdown = 0
        controlsMoving = false
        updateCoefficients()
        snapRamps()
        auditionRunning = soloMix.value > 0
        widthRunning = widthNeeded
        quietSamples = 0
        resetMeters()
    }

    /// Every control lands on its target now, audio history kept (tools/knobtaper's instant
    /// reference a turned knob is timed against).
    func skipGlide() {
        for index in smoothed.indices { smoothed[index] = target[index] }
        brownLowPassHz = brownLowPassGoal
        updateCoefficients(); snapRamps()
        controlsMoving = false
    }

    func setParameter(_ parameter: StripParameter, value: Float) {
        target[parameter.rawValue] = Double(parameter.spec.clamp(value))
    }

    func value(_ parameter: StripParameter) -> Float { Float(target[parameter.rawValue]) }

    /// The host's own bypass (AUAudioUnit.shouldBypassEffect). It uses the
    /// same click-free crossfade as the faceplate BYPASS switch.
    func setHostBypass(_ bypassed: Bool) { hostBypass = bypassed }

    /// Used instead of process() for a block the host knows is silent while
    /// isIdle is true. Control changes made meanwhile are adopted at once:
    /// with no audio and drained filters there is nothing to smooth.
    func renderSilence() {
        var changed = false
        for index in smoothed.indices where smoothed[index] != target[index] {
            smoothed[index] = target[index]; changed = true
        }
        let desired = desiredTopology()
        if desired != active { active = desired; changed = true }
        if changed {
            updateCoefficients(); snapRamps()
            auditionRunning = soloMix.value > 0
            widthRunning = widthNeeded
        }
        if bypassMix >= 1 && !isBypassRequested { resetAudioState() }
        bypassMix = isBypassRequested ? 1 : 0
        controlsMoving = false
    }

    func resetMeters() {
        inputPeakLeft = 0; inputPeakRight = 0
        outputPeakLeft = 0; outputPeakRight = 0
        compressorReductionDB = 0; gateReductionDB = 0; eqHeadroom = false
    }

    func process(left: Float, right: Float, sidechainLeft: Float? = nil,
                 sidechainRight: Float? = nil) -> (Float, Float) {
        let dryL = left.isFinite ? left : 0
        let dryR = right.isFinite ? right : 0
        inputPeakLeft = max(inputPeakLeft, abs(dryL))
        inputPeakRight = max(inputPeakRight, abs(dryR))

        if controlCountdown <= 0 { controlTick(); controlCountdown = Self.controlInterval }
        controlCountdown -= 1
        advanceBypass()

        // Fully bypassed: bit-exact for finite inputs, and no processing cost.
        if bypassMix >= 1 {
            outputPeakLeft = max(outputPeakLeft, abs(dryL))
            outputPeakRight = max(outputPeakRight, abs(dryR))
            return (dryL, dryR)
        }
        // Idle: silent input after every tail has decayed costs nothing.
        if dryL == 0 && dryR == 0 && quietSamples > idleThreshold && !controlsMoving
            && switchPhase == .idle && bypassMix == 0 && sidechainIsSilent(sidechainLeft, sidechainRight) {
            return (0, 0)
        }

        let polarityAndGain = inputGain.advance()
        var l = Double(dryL) * polarityAndGain
        var r = Double(dryR) * polarityAndGain
        let analog = analogMix.advance()
        if analog > 0.000001 {
            // Soft saturation is deterministic, with no synthetic noise. It is
            // gentle at normal levels and only bends near full scale, like a
            // console with headroom: driving it hard used to fold the bass's
            // odd harmonics into 100-400 Hz and make everything sound boxy.
            l += (tanh(Self.drive * l) / Self.drive - l) * analog
            r += (tanh(Self.drive * r) / Self.drive - r) * analog
        }
        let external = target[StripParameter.externalSidechain.rawValue] > 0.5
            && (sidechainLeft != nil || sidechainRight != nil)
        var externalL = 0.0, externalR = 0.0
        if external {
            let scL = sidechainLeft.map { $0.isFinite ? Double($0) : 0 }
            let scR = sidechainRight.map { $0.isFinite ? Double($0) : 0 }
            externalL = scL ?? scR ?? 0
            externalR = scR ?? scL ?? 0
        }
        advanceSharedRamps()
        var auditionL = l, auditionR = r

        switch active.route {
        case 1: // Filters -> EQ -> dynamics (CH OUT).
            (l, r) = filterMain(l, r)
            auditionL = l; auditionR = r
            (l, r) = equalizeMain(l, r)
            (l, r) = dynamics(l, r, external ? externalL : l, external ? externalR : r)
        case 2: // Split: filters -> dynamics -> EQ.
            (l, r) = filterMain(l, r)
            (l, r) = dynamics(l, r, external ? externalL : l, external ? externalR : r)
            auditionL = l; auditionR = r
            (l, r) = equalizeMain(l, r)
        case 3: // Filters + EQ affect detector only; main audio -> dynamics.
            if dynamicsActive || auditionRunning {
                var dl = external ? externalL : l, dr = external ? externalR : r
                (dl, dr) = detectorFilters.process(dl, dr, hpWet: hpWet.value, lpWet: lpWet.value)
                auditionL = dl; auditionR = dr
                (dl, dr) = equalizeDetector(dl, dr)
                (l, r) = dynamics(l, r, dl, dr)
            } else { (l, r) = dynamics(l, r, l, r) }
        case 4: // Split+sidechain: filters -> main dynamics; EQ -> detector.
            (l, r) = filterMain(l, r)
            if dynamicsActive || auditionRunning {
                var dl = l, dr = r
                if external {
                    (dl, dr) = detectorFilters.process(externalL, externalR, hpWet: hpWet.value,
                                                       lpWet: lpWet.value)
                }
                auditionL = dl; auditionR = dr
                (dl, dr) = equalizeDetector(dl, dr)
                (l, r) = dynamics(l, r, dl, dr)
            } else { (l, r) = dynamics(l, r, l, r) }
        default: // Default: dynamics -> filters -> EQ.
            (l, r) = dynamics(l, r, external ? externalL : l, external ? externalR : r)
            (l, r) = filterMain(l, r)
            auditionL = l; auditionR = r
            (l, r) = equalizeMain(l, r)
        }

        if auditionRunning {
            let solo = audition.process(auditionL, auditionR)
            let mix = soloMix.value
            l += (solo.0 - l) * mix; r += (solo.1 - r) * mix
        }
        if widthRunning {
            let mid = (l + r) * 0.5, side = (l - r) * 0.5
            let protectedBass = bassProtect.value
            let width = widthAmount.value
            let extra = extraAmount.value * abs(width)
            var lowMid = 0.0, lowSide = 0.0
            if protectedBass > 0 {
                lowMid = bassMid.process(mid, mid).0
                lowSide = bassSide.process(side, side).0
            }
            // Extra Wide reduces high-frequency mid and increases side; the bass
            // option protects the center below ~200 Hz and shelves bass side down.
            let wideMid = mid - 0.25 * extra * (mid - protectedBass * lowMid)
            let wideSide = width * (side + 0.75 * extra * (side - protectedBass * lowSide)
                - 0.5 * protectedBass * lowSide)
            l = wideMid + wideSide; r = wideMid - wideSide
        }
        let out = outputGain.advance() * advanceSwitch()
        l *= out; r *= out
        if bypassMix > 0 {
            l += (Double(dryL) - l) * bypassMix
            r += (Double(dryR) - r) * bypassMix
        }
        let outL = finiteFloat(l), outR = finiteFloat(r)
        if dryL == 0 && dryR == 0 && abs(outL) < 1e-8 && abs(outR) < 1e-8 { quietSamples &+= 1 }
        else { quietSamples = 0 }
        outputPeakLeft = max(outputPeakLeft, abs(outL))
        outputPeakRight = max(outputPeakRight, abs(outR))
        return (outL, outR)
    }

    // MARK: Control rate

    private func controlTick() {
        var moving = false
        for index in smoothed.indices {
            let goal = target[index]
            var value = smoothed[index]
            if value != goal {
                value = goal + tickSmoothing * (value - goal)
                if abs(value - goal) <= 1e-6 * max(1, abs(goal)) { value = goal } else { moving = true }
                smoothed[index] = value
            }
        }
        let lowPassGoal = brownLowPassGoal
        if brownLowPassHz != lowPassGoal {
            brownLowPassHz = lowPassGoal + tickSmoothing * (brownLowPassHz - lowPassGoal)
            if abs(brownLowPassHz - lowPassGoal) <= 1e-6 * lowPassGoal { brownLowPassHz = lowPassGoal } else { moving = true }
        }
        let wasMoving = controlsMoving
        controlsMoving = moving
        let desired = desiredTopology()
        if desired != active {
            if bypassMix >= 1 || desired.onlyAuditionBandDiffers(from: active) && !auditionRunning {
                applyTopology(desired)
            } else if switchPhase == .idle {
                switchPhase = .fadingOut
                switchStep = -switchGain / Double(switchSamples)
            }
        }
        if moving || wasMoving { updateCoefficients() }
        flushDenormals()
        setRampTargets()
    }

    private func setRampTargets() {
        let polarity = 1 - 2 * p(.polarity)
        inputGain.aim(gain(p(.inputTrim) + p(.micGain) - 20 * p(.pad)) * polarity, inverseInterval)
        outputGain.aim(gain(p(.outputGain)), inverseInterval)
        analogMix.aim(p(.analog), inverseInterval)
        eqBypassMix.aim(p(.eqBypass), inverseInterval)
        dynamicsWet.aim(1 - p(.dynBypass), inverseInterval)
        compFastMix.aim(p(.compFast), inverseInterval)
        gateFastMix.aim(p(.gateFast), inverseInterval)
        gateModeMix.aim(p(.gateMode), inverseInterval)
        widthAmount.aim(p(.width), inverseInterval)
        extraAmount.aim(p(.extraWide), inverseInterval)
        bassProtect.aim(p(.widthFilter), inverseInterval)
        makeup.aim(max(0, -p(.compThreshold)) * (1 - inverseRatio) + p(.compMakeup), inverseInterval)
        hpWet.aim(approach(hpWet.goal, highPassEngaged ? 1 : 0), inverseInterval)
        lpWet.aim(approach(lpWet.goal, lowPassEngaged ? 1 : 0), inverseInterval)
        let solo = raw(.eqSolo) > 0.5
        soloMix.aim(approach(soloMix.goal, solo ? 1 : 0), inverseInterval)
        if !auditionRunning && (solo || soloMix.goal > 0) { audition.reset(); auditionRunning = true }
        else if auditionRunning && !solo && soloMix.value == 0 && soloMix.goal == 0 { auditionRunning = false }
        let needWidth = widthNeeded
        if needWidth && !widthRunning { bassMid.reset(); bassSide.reset() }
        widthRunning = needWidth || widthAmount.value != 1 || extraAmount.value != 0 || bassProtect.value != 0
    }

    /// Brown has no filter bypass: OUT parks a filter but leaves it in series.
    /// Black skips a filter at OUT entirely.
    private var highPassEngaged: Bool { active.black < 0.5 || raw(.hpf) > 0 }
    private var lowPassEngaged: Bool { active.black < 0.5 || raw(.lpf) > 0 }
    private var brownLowPassGoal: Double { raw(.lpf) > 0 ? raw(.lpf) : Self.brownParkedLowPassHz }

    /// One control-rate smoothing step that lands exactly on its end point, so
    /// a switched-off section reaches a true zero and can be skipped.
    private func approach(_ current: Double, _ end: Double) -> Double {
        let next = current + (1 - tickSmoothing) * (end - current)
        return abs(next - end) < 1e-5 ? end : next
    }

    private var widthNeeded: Bool {
        raw(.width) != 1 || raw(.extraWide) > 0 || raw(.widthFilter) > 0
            || p(.width) != 1 || p(.extraWide) != 0 || p(.widthFilter) != 0
    }

    private func snapRamps() {
        let polarity = 1 - 2 * p(.polarity)
        inputGain.snap(gain(p(.inputTrim) + p(.micGain) - 20 * p(.pad)) * polarity)
        outputGain.snap(gain(p(.outputGain)))
        analogMix.snap(p(.analog)); eqBypassMix.snap(p(.eqBypass)); dynamicsWet.snap(1 - p(.dynBypass))
        compFastMix.snap(p(.compFast)); gateFastMix.snap(p(.gateFast)); gateModeMix.snap(p(.gateMode))
        widthAmount.snap(p(.width)); extraAmount.snap(p(.extraWide)); bassProtect.snap(p(.widthFilter))
        makeup.snap(max(0, -p(.compThreshold)) * (1 - inverseRatio) + p(.compMakeup))
        hpWet.snap(highPassEngaged ? 1 : 0); lpWet.snap(lowPassEngaged ? 1 : 0)
        soloMix.snap(raw(.eqSolo) > 0.5 ? 1 : 0)
    }

    private func advanceSharedRamps() {
        eqBypassMix.step(); dynamicsWet.step(); compFastMix.step(); gateFastMix.step()
        gateModeMix.step(); widthAmount.step(); extraAmount.step(); bassProtect.step()
        makeup.step(); hpWet.step(); lpWet.step(); soloMix.step()
    }

    // MARK: Switching and bypass

    private var isBypassRequested: Bool { raw(.bypass) > 0.5 || hostBypass }

    private func advanceBypass() {
        let goal = isBypassRequested ? 1.0 : 0.0
        if bypassMix == goal { return }
        if bypassMix >= 1 {
            // Resume from a clean state: the filter memory is from before the
            // bypass. The 8 ms crossfade from dry hides the restart.
            resetAudioState()
            active = desiredTopology()
            switchPhase = .idle; switchGain = 1
            updateCoefficients(); snapRamps()
            auditionRunning = soloMix.value > 0
            widthRunning = widthNeeded
            quietSamples = 0
        }
        let step = 1 / Double(switchSamples * 2)
        bypassMix = goal > bypassMix ? min(1, bypassMix + step) : max(0, bypassMix - step)
    }

    private func advanceSwitch() -> Double {
        switch switchPhase {
        case .idle: return 1
        case .fadingOut:
            switchGain += switchStep
            if switchGain <= 0 {
                switchGain = 0
                applyTopology(desiredTopology())
                switchPhase = .fadingIn
                switchStep = 1 / Double(switchSamples)
            }
        case .fadingIn:
            switchGain += switchStep
            if switchGain >= 1 { switchGain = 1; switchStep = 0; switchPhase = .idle }
        }
        // Raised-cosine shape: no corner at either end of the duck.
        return 0.5 - 0.5 * cos(Double.pi * switchGain)
    }

    private func applyTopology(_ next: Topology) {
        let previous = active
        active = next
        // A chain that was idle in the old routing holds stale memory.
        if !previous.usesDetectorChain && next.usesDetectorChain { detectorFilters.reset(); detectorEQ.reset() }
        if !previous.usesMainChain && next.usesMainChain { mainFilters.reset(); mainEQ.reset() }
        // Black adds a first-order stage to the high-pass, and the HPF slope
        // can add a second section; start a reshaped high-pass clean.
        if previous.black != next.black || previous.hpOrder != next.hpOrder {
            mainFilters.reset(); detectorFilters.reset()
        }
        // So does the low-pass's second section when the slope changes.
        if previous.lpSteep != next.lpSteep { mainFilters.reset(); detectorFilters.reset() }
        if previous.soloBand != next.soloBand { audition.reset() }
        updateCoefficients()
    }

    private func desiredTopology() -> Topology {
        var t = Topology()
        if raw(.eqSidechain) > 0.5 { t.route = raw(.filterSplit) > 0.5 ? 4 : 3 }
        else if raw(.dynPostEQ) > 0.5 { t.route = 1 }
        else { t.route = raw(.filterSplit) > 0.5 ? 2 : 0 }
        t.black = raw(.eqType) > 0.5 ? 1 : 0
        t.lpSteep = raw(.lpfSlope) > 0.5
        switch raw(.hpfSlope) {
        case 1.5...: t.hpOrder = 4
        case 0.5...: t.hpOrder = 2
        default: t.hpOrder = t.black > 0.5 ? 3 : 2
        }
        t.hfBell = raw(.hfBell) > 0.5
        t.lfBell = raw(.lfBell) > 0.5
        t.soloBand = Int(raw(.soloBand))
        return t
    }

    private func resetAudioState() {
        mainFilters.reset(); detectorFilters.reset()
        mainEQ.reset(); detectorEQ.reset(); audition.reset()
        bassMid.reset(); bassSide.reset()
        dyn = CEDynamicsState(); dynRight = CEDynamicsState()
    }

    private func flushDenormals() {
        mainFilters.flush(); detectorFilters.flush(); mainEQ.flush(); detectorEQ.flush()
        audition.flush(); bassMid.flush(); bassSide.flush()
        dyn.flush(); dynRight.flush()
    }

    // MARK: Sections

    private func raw(_ parameter: StripParameter) -> Double { target[parameter.rawValue] }
    private func p(_ parameter: StripParameter) -> Double { smoothed[parameter.rawValue] }

    private func filterMain(_ l: Double, _ r: Double) -> (Double, Double) {
        if hpWet.value == 0 && lpWet.value == 0 { return (l, r) }
        return mainFilters.process(l, r, hpWet: hpWet.value, lpWet: lpWet.value)
    }

    private func equalizeMain(_ l: Double, _ r: Double) -> (Double, Double) {
        let bypass = eqBypassMix.value
        if bypass >= 1 { return (l, r) }
        let result = mainEQ.process(l, r)
        recordHeadroom(result)
        return (result.0 + (l - result.0) * bypass, result.1 + (r - result.1) * bypass)
    }

    private func equalizeDetector(_ l: Double, _ r: Double) -> (Double, Double) {
        let bypass = eqBypassMix.value
        if bypass >= 1 { return (l, r) }
        let result = detectorEQ.process(l, r)
        recordHeadroom(result)
        return (result.0 + (l - result.0) * bypass, result.1 + (r - result.1) * bypass)
    }

    private func recordHeadroom(_ signal: (Double, Double)) {
        if max(abs(signal.0), abs(signal.1)) >= 0.707945784 { eqHeadroom = true }
    }

    /// Compression or expansion can change the signal (or is still releasing).
    private var dynamicsActive: Bool {
        dynamicsWet.value > 0.000001 && (inverseRatio < 1 || p(.gateRange) > 0
            || raw(.compMakeup) != 0 || dyn.reducing || dynRight.reducing)
    }

    private func dynamics(_ l: Double, _ r: Double, _ dl: Double, _ dr: Double) -> (Double, Double) {
        let wet = dynamicsWet.value
        guard dynamicsActive else {
            dyn = CEDynamicsState(); dynRight = CEDynamicsState()
            return (l, r)
        }
        if raw(.dynUnlink) > 0.5 {
            // Unlinked: each side has its own detector and gain.
            let left = gain(detect(&dyn, abs(dl), wet) + makeup.value)
            let right = gain(detect(&dynRight, abs(dr), wet) + makeup.value)
            return (l * (1 + (left - 1) * wet), r * (1 + (right - 1) * wet))
        }
        if dynRight.reducing || dynRight.envelope != 0 { dynRight = CEDynamicsState() }
        let dynamicsGain = gain(detect(&dyn, max(abs(dl), abs(dr)), wet) + makeup.value)
        let applied = 1 + (dynamicsGain - 1) * wet
        return (l * applied, r * applied)
    }

    /// One detector: follows `level`, moves the compressor's and gate's gains, records the
    /// reduction for the meters, and returns the two gains together (dB).
    private func detect(_ d: inout CEDynamicsState, _ level: Double, _ wet: Double) -> Double {
        // A fast peak follower feeds the detector. Compressor attack adapts between 8 and
        // 30 ms (Fast is 1 ms) unless the ATTACK knob fixes it; the gate opens in 1.5 ms
        // (Fast 0.1 ms) unless its ATTACK knob fixes it. Release follows each section's knob.
        d.envelope = smooth(d.envelope, level,
            level > d.envelope ? detectorAttackCoefficient : envelopeReleaseCoefficient)
        let levelDB = 20 * log10(max(d.envelope, 1e-12))

        if inverseRatio < 1 || d.compDB < -0.0001 {
            let threshold = p(.compThreshold) - 18 // 0 VU = -18 dBFS.
            let over = levelDB - threshold
            let knee = 6.0
            let desiredCompDB: Double
            if over <= -knee * 0.5 { desiredCompDB = 0 }
            else if over < knee * 0.5 {
                desiredCompDB = -(1 - inverseRatio) * (over + knee * 0.5) * (over + knee * 0.5) / (2 * knee)
            } else { desiredCompDB = -(1 - inverseRatio) * over }
            let compAttack: Double
            if fixedCompAttack > 0 { compAttack = fixedCompAttack }
            else {
                let transient = min(1, max(0, over / 24))
                let programAttack = slowAttackCoefficient + (transientAttackCoefficient - slowAttackCoefficient) * transient
                compAttack = programAttack + (fastCoefficient - programAttack) * compFastMix.value
            }
            var release = compressorReleaseCoefficient
            if raw(.compAutoRelease) > 0.5 {
                // AUTO: a short burst recovers at a quarter of the RELEASE time; reduction held
                // for a while recovers at the full time (sustain follows ~0.5 s of reduction).
                d.sustain = smooth(d.sustain, d.compDB < -1 ? 1 : 0, sustainCoefficient)
                release = autoFastRelease + (compressorReleaseCoefficient - autoFastRelease) * d.sustain
            }
            d.compDB = smooth(d.compDB, desiredCompDB, desiredCompDB < d.compDB ? compAttack : release)
        }

        let range = p(.gateRange)
        if range > 0 || d.gateDB < -0.0001 {
            let gateThreshold = p(.gateThreshold) - 18
            // GATE: the threshold has variable hysteresis, so a signal may decay
            // below its opening level before the gate shuts.
            let hysteresis = 3 + 3 * min(1, p(.gateRelease) / 4)
            if d.gateOpen && levelDB < gateThreshold - hysteresis { d.gateOpen = false }
            else if !d.gateOpen && levelDB >= gateThreshold { d.gateOpen = true }
            let gateDepth = d.gateOpen ? 0 : range
            // EXPAND (default): a continuous 1:2 downward expander below the
            // threshold, limited by Range. It needs no hysteresis.
            let expansion = min(range, max(0, gateThreshold - levelDB))
            let desiredGateDB = -(expansion + (gateDepth - expansion) * gateModeMix.value)
            let gateAttack = fixedGateAttack > 0 ? fixedGateAttack
                : gateAttackCoefficient + (gateFastCoefficient - gateAttackCoefficient) * gateFastMix.value
            d.gateDB = smooth(d.gateDB, desiredGateDB, desiredGateDB > d.gateDB ? gateAttack : gateReleaseCoefficient)
        }
        compressorReductionDB = max(compressorReductionDB, Float(-d.compDB * wet))
        gateReductionDB = max(gateReductionDB, Float(-d.gateDB * wet))
        return d.compDB + d.gateDB
    }

    private func updateCoefficients() {
        let black = active.black > 0.5
        // The high-pass follows EQ TYPE unless its slope is picked by hand.
        // 12 dB/oct (Brown): one Butterworth section (Q 0.707). 18 dB/oct
        // (Black): a third-order Butterworth built as a first-order stage
        // cascaded with a Q 1 section at the same corner. 24 dB/oct: a
        // fourth-order Butterworth in two sections, like the low-pass.
        let hpOrder = active.hpOrder
        let hp = max(Self.brownParkedHighPassHz, p(.hpf))
        let lp = max(3_000, black ? p(.lpf) : brownLowPassHz)
        let hpQ = hpOrder == 4 ? 0.541_196_1 : hpOrder == 3 ? 1 : sqrt(0.5)
        let hpCoefficients = BiquadCoefficients.make(.highpass, frequency: hp, q: hpQ, sampleRate: sampleRate)
        let hpSecond = BiquadCoefficients.make(.highpass, frequency: hp, q: 1.306_563, sampleRate: sampleRate)
        // 12 dB/oct is one Butterworth section; 24 dB/oct is a fourth-order
        // Butterworth split into two sections (Q 0.54 and 1.31).
        let steep = active.lpSteep
        let lpCoefficients = BiquadCoefficients.make(.lowpass, frequency: lp,
            q: steep ? 0.541_196_1 : sqrt(0.5), sampleRate: sampleRate)
        let lpSecond = BiquadCoefficients.make(.lowpass, frequency: lp,
            q: 1.306_563, sampleRate: sampleRate)
        // Prewarped like the biquads, so both stages share the exact corner.
        let warped = tan(Double.pi * min(hp, sampleRate * 0.45) / sampleRate)
        let firstOrder = (1 - warped) / (1 + warped)
        mainFilters.configure(hpCoefficients, hpSecond, hpOrder: hpOrder, lpCoefficients, lpSecond,
                              firstOrder, steep: steep)
        detectorFilters.configure(hpCoefficients, hpSecond, hpOrder: hpOrder, lpCoefficients, lpSecond,
                                  firstOrder, steep: steep)
        // Both types reach the knob's full ±18 dB.
        let maximum = 18.0
        func bandGain(_ parameter: StripParameter) -> Double {
            min(maximum, max(-maximum, p(parameter)))
        }
        let hfBell = active.hfBell, lfBell = active.lfBell
        let hfGain = bandGain(.hfGain)
        let lfGain = bandGain(.lfGain)
        // Brown's proportional Q: the processed Q grows with the gain, so a
        // small boost is broad and a big one is focused. Black's constant Q
        // passes the knob straight through at every gain.
        func midQ(_ knob: Double, _ gain: Double) -> Double {
            black ? knob : knob * (1 + Self.brownProportionalQ * abs(gain) / 15)
        }
        let hmfKnobGain = bandGain(.hmfGain), lmfKnobGain = bandGain(.lmfGain)
        let hmfQ = midQ(p(.hmfQ), hmfKnobGain), lmfQ = midQ(p(.lmfQ), lmfKnobGain)
        // Original component curves are unavailable. Broad mid-band settings
        // intentionally have less gain, as specified by the supplied manual.
        let hmfGain = hmfKnobGain * (0.65 + 0.35 * (p(.hmfQ) - 0.1) / 3.4)
        let lmfGain = lmfKnobGain * (0.65 + 0.35 * (p(.lmfQ) - 0.1) / 3.4)
        // The HF shelf's frequency is where it reaches its full gain (less
        // 3 dB), so a bigger boost or cut reaches further down instead of
        // piling up above the audible top: every dB of the knob stays
        // audible on the 4-16 kHz settings.
        let hfFrequency = hfBell ? p(.hfFrequency) : p(.hfFrequency) / pow(10, abs(hfGain) / 80)
        let hf = BiquadCoefficients.make(hfBell ? .peak : .highshelf,
            frequency: hfFrequency, q: 1.7 * (1 + 0.025 * abs(hfGain)), db: hfGain, sampleRate: sampleRate)
        let hmf = BiquadCoefficients.make(.peak, frequency: p(.hmfFrequency), q: hmfQ, db: hmfGain, sampleRate: sampleRate)
        let lmf = BiquadCoefficients.make(.peak, frequency: p(.lmfFrequency), q: lmfQ, db: lmfGain, sampleRate: sampleRate)
        let lf = BiquadCoefficients.make(lfBell ? .peak : .lowshelf,
            frequency: p(.lfFrequency), q: 1 * (1 + 0.025 * abs(lfGain)), db: lfGain, sampleRate: sampleRate)
        // A band at exactly 0 dB is an identity filter whose memory stays at
        // zero, so skipping it is sample-identical and saves its work.
        let used = (hfGain != 0, hmfGain != 0, lmfGain != 0, lfGain != 0)
        mainEQ.configure(hf, hmf, lmf, lf, used: used); detectorEQ.configure(hf, hmf, lmf, lf, used: used)
        let frequency: Double, q: Double
        switch active.soloBand {
        case 1: frequency = p(.hmfFrequency); q = hmfQ
        case 2: frequency = p(.lmfFrequency); q = lmfQ
        case 3: frequency = p(.lfFrequency); q = 1
        default: frequency = p(.hfFrequency); q = 1.7
        }
        audition.coefficients = BiquadCoefficients.make(.bandpass, frequency: frequency, q: q, sampleRate: sampleRate)
        let bass = BiquadCoefficients.make(.lowpass, frequency: 200, q: sqrt(0.5), sampleRate: sampleRate)
        bassMid.coefficients = bass; bassSide.coefficients = bass
        let ratio = p(.compRatio)
        inverseRatio = ratio >= 19.9 ? 0 : 1 / max(1, ratio)
        if ratio <= 1.0000001 { inverseRatio = 1 }
        compressorReleaseCoefficient = timeCoefficient(p(.compRelease))
        autoFastRelease = timeCoefficient(p(.compRelease) / 4)
        // The ATTACK knobs: the time to reach about 63 % of the change (0 = program-dependent).
        fixedCompAttack = p(.compAttack) > 0 ? timeCoefficient(p(.compAttack) / 1000) : 0
        fixedGateAttack = p(.gateAttack) > 0 ? timeCoefficient(p(.gateAttack) / 1000 / 4) : 0
        // The release knob is the time the gate takes to close fully (to
        // within 2% of its range), not one time constant.
        gateReleaseCoefficient = timeCoefficient(p(.gateRelease) / 4)
    }

    private func sidechainIsSilent(_ l: Float?, _ r: Float?) -> Bool { (l ?? 0) == 0 && (r ?? 0) == 0 }
    private func timeCoefficient(_ seconds: Double) -> Double { exp(-1 / (max(0.00001, seconds) * sampleRate)) }
    private func gain(_ db: Double) -> Double { pow(10, db / 20) }
    private func smooth(_ old: Double, _ new: Double, _ coefficient: Double) -> Double { new + coefficient * (old - new) }
    private func finiteFloat(_ value: Double) -> Float {
        guard value.isFinite else { return 0 }
        let limit = Double(Float.greatestFiniteMagnitude)
        return Float(min(limit, max(-limit, value)))
    }
}

private enum SwitchPhase { case idle, fadingOut, fadingIn }

/// One dynamics detector's state (ChannelStripDSP.detect).
private struct CEDynamicsState {
    var envelope = 0.0
    var compDB = 0.0
    var gateDB = 0.0
    var gateOpen = true
    /// Auto release: how long the compressor has been holding reduction (0…1).
    var sustain = 0.0
    var reducing: Bool { compDB < -0.0001 || gateDB < -0.0001 }
    mutating func flush() {
        if abs(envelope) < 1e-20 { envelope = 0 }
        if abs(sustain) < 1e-20 { sustain = 0 }
    }
}

/// Settings that change which circuits are in the signal path or a filter's
/// shape. Changing any of them ducks the output briefly instead of clicking.
private struct Topology: Equatable {
    var route = 0
    var black = 0.0
    var lpSteep = false
    /// The high-pass's order: 2 (12 dB/oct), 3 (18) or 4 (24).
    var hpOrder = 2
    var hfBell = false
    var lfBell = false
    var soloBand = 0

    var usesMainChain: Bool { route != 3 }
    var usesDetectorChain: Bool { route == 3 || route == 4 }

    func onlyAuditionBandDiffers(from other: Topology) -> Bool {
        var copy = self
        copy.soloBand = other.soloBand
        return copy == other
    }
}

/// A value that moves linearly to its control-rate goal across one block.
private struct Ramp {
    private(set) var value: Double
    private(set) var goal: Double
    private var increment = 0.0
    private var remaining = 0

    init(_ value: Double) { self.value = value; goal = value }

    mutating func aim(_ next: Double, _ inverseInterval: Double) {
        goal = next
        if next == value { increment = 0; remaining = 0; return }
        increment = (next - value) * inverseInterval
        remaining = Int((1 / inverseInterval).rounded())
    }
    mutating func snap(_ next: Double) { value = next; goal = next; increment = 0; remaining = 0 }
    @inline(__always) mutating func step() {
        guard remaining > 0 else { return }
        remaining -= 1
        value = remaining == 0 ? goal : value + increment
    }
    @inline(__always) mutating func advance() -> Double { step(); return value }
}

private struct BiquadCoefficients {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    enum Kind { case lowpass, highpass, peak, lowshelf, highshelf, bandpass }
    static func make(_ kind: Kind, frequency: Double, q: Double, db: Double = 0, sampleRate: Double) -> Self {
        let frequency = min(sampleRate * 0.45, max(5, frequency))
        let omega = 2 * Double.pi * frequency / sampleRate
        let c = cos(omega), s = sin(omega)
        let alpha = s / (2 * max(0.1, q))
        let a = pow(10, db / 40)
        var b0: Double, b1: Double, b2: Double, a0: Double, a1: Double, a2: Double
        switch kind {
        case .lowpass:
            b0 = (1 - c) / 2; b1 = 1 - c; b2 = b0
            a0 = 1 + alpha; a1 = -2 * c; a2 = 1 - alpha
        case .highpass:
            b0 = (1 + c) / 2; b1 = -(1 + c); b2 = b0
            a0 = 1 + alpha; a1 = -2 * c; a2 = 1 - alpha
        case .bandpass:
            b0 = alpha; b1 = 0; b2 = -alpha
            a0 = 1 + alpha; a1 = -2 * c; a2 = 1 - alpha
        case .peak:
            b0 = 1 + alpha * a; b1 = -2 * c; b2 = 1 - alpha * a
            a0 = 1 + alpha / a; a1 = -2 * c; a2 = 1 - alpha / a
        case .lowshelf:
            let shelfAlpha = s / 2 * sqrt(2) // RBJ S=1, monotonic shelf.
            let beta = 2 * sqrt(a) * shelfAlpha
            b0 = a * ((a + 1) - (a - 1) * c + beta)
            b1 = 2 * a * ((a - 1) - (a + 1) * c)
            b2 = a * ((a + 1) - (a - 1) * c - beta)
            a0 = (a + 1) + (a - 1) * c + beta
            a1 = -2 * ((a - 1) + (a + 1) * c)
            a2 = (a + 1) + (a - 1) * c - beta
        case .highshelf:
            let shelfAlpha = s / 2 * sqrt(2)
            let beta = 2 * sqrt(a) * shelfAlpha
            b0 = a * ((a + 1) + (a - 1) * c + beta)
            b1 = -2 * a * ((a - 1) + (a + 1) * c)
            b2 = a * ((a + 1) + (a - 1) * c - beta)
            a0 = (a + 1) - (a - 1) * c + beta
            a1 = 2 * ((a - 1) - (a + 1) * c)
            a2 = (a + 1) - (a - 1) * c - beta
        }
        return .init(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }
}

/// Direct Form I: the filter's memory is its own past input and output, so a coefficient that
/// glides every 16 samples (a turned frequency, gain or Q) never makes the output jump.
private struct StereoBiquad {
    var coefficients = BiquadCoefficients()
    private var lx1 = 0.0, lx2 = 0.0, ly1 = 0.0, ly2 = 0.0
    private var rx1 = 0.0, rx2 = 0.0, ry1 = 0.0, ry2 = 0.0
    mutating func reset() { lx1 = 0; lx2 = 0; ly1 = 0; ly2 = 0; rx1 = 0; rx2 = 0; ry1 = 0; ry2 = 0 }
    /// True when the output has been the input (an identity filter at rest): skipping it then is
    /// sample-identical.
    var isQuiet: Bool {
        abs(ly1 - lx1) < 1e-12 && abs(ly2 - lx2) < 1e-12 && abs(ry1 - rx1) < 1e-12 && abs(ry2 - rx2) < 1e-12
    }
    /// Called at control rate: clears denormal residue so silence never
    /// triggers the slow floating-point path.
    mutating func flush() {
        if abs(lx1) < 1e-24 { lx1 = 0 }; if abs(lx2) < 1e-24 { lx2 = 0 }; if abs(ly1) < 1e-24 { ly1 = 0 }; if abs(ly2) < 1e-24 { ly2 = 0 }
        if abs(rx1) < 1e-24 { rx1 = 0 }; if abs(rx2) < 1e-24 { rx2 = 0 }; if abs(ry1) < 1e-24 { ry1 = 0 }; if abs(ry2) < 1e-24 { ry2 = 0 }
        if !ly1.isFinite || !ly2.isFinite || !ry1.isFinite || !ry2.isFinite { reset() }
    }
    @inline(__always) mutating func process(_ l: Double, _ r: Double) -> (Double, Double) {
        let c = coefficients
        let ol = c.b0 * l + c.b1 * lx1 + c.b2 * lx2 - c.a1 * ly1 - c.a2 * ly2
        let or = c.b0 * r + c.b1 * rx1 + c.b2 * rx2 - c.a1 * ry1 - c.a2 * ry2
        lx2 = lx1; lx1 = l; ly2 = ly1; ly1 = ol
        rx2 = rx1; rx1 = r; ry2 = ry1; ry1 = or
        return (ol, or)
    }
    /// A skipped band (an identity at 0 dB): its memory follows the signal as if it had passed it,
    /// so turning the band up again starts from where the audio is, not from silence.
    @inline(__always) mutating func follow(_ l: Double, _ r: Double) {
        lx2 = lx1; lx1 = l; ly2 = ly1; ly1 = l
        rx2 = rx1; rx1 = r; ry2 = ry1; ry1 = r
    }
}

private struct FilterPair {
    private var hp = StereoBiquad(), hp2 = StereoBiquad(), lp = StereoBiquad(), lp2 = StereoBiquad()
    private var hpFirstPole = 0.0
    private var hpOrder = 2
    private var lpSteep = false
    private var hpPreviousL = 0.0, hpPreviousR = 0.0
    private var hpStateL = 0.0, hpStateR = 0.0
    private var hpRunning = false, lpRunning = false
    mutating func configure(_ high: BiquadCoefficients, _ highSecond: BiquadCoefficients, hpOrder order: Int,
                            _ low: BiquadCoefficients, _ lowSecond: BiquadCoefficients,
                            _ firstPole: Double, steep: Bool) {
        hp.coefficients = high; hp2.coefficients = highSecond; lp.coefficients = low; lp2.coefficients = lowSecond
        hpFirstPole = firstPole; hpOrder = order; lpSteep = steep
    }
    mutating func reset() {
        hp.reset(); hp2.reset(); lp.reset(); lp2.reset(); hpPreviousL = 0; hpPreviousR = 0; hpStateL = 0; hpStateR = 0
        hpRunning = false; lpRunning = false
    }
    mutating func flush() {
        hp.flush(); hp2.flush(); lp.flush(); lp2.flush()
        if abs(hpStateL) < 1e-24 { hpStateL = 0 }; if abs(hpStateR) < 1e-24 { hpStateR = 0 }
        if abs(hpPreviousL) < 1e-24 { hpPreviousL = 0 }; if abs(hpPreviousR) < 1e-24 { hpPreviousR = 0 }
        if !hpStateL.isFinite || !hpStateR.isFinite { reset() }
    }
    @inline(__always)
    mutating func process(_ l: Double, _ r: Double, hpWet: Double, lpWet: Double) -> (Double, Double) {
        var filteredL = l, filteredR = r
        if hpWet > 0 {
            if !hpRunning {
                // Switching in from OUT: start from empty memory, not old audio.
                hp.reset(); hp2.reset(); hpPreviousL = 0; hpPreviousR = 0; hpStateL = 0; hpStateR = 0
                hpRunning = true
            }
            let high = hp.process(l, r)
            var hl = high.0, hr = high.1
            if hpOrder == 4 {
                (hl, hr) = hp2.process(hl, hr)
            } else if hpOrder == 3 {
                // Bilinear first-order HP cascaded with the Q=1 second-order HP:
                // together a third-order Butterworth, 18 dB/octave.
                let alpha = (1 + hpFirstPole) * 0.5
                hpStateL = alpha * (high.0 - hpPreviousL) + hpFirstPole * hpStateL
                hpStateR = alpha * (high.1 - hpPreviousR) + hpFirstPole * hpStateR
                hpPreviousL = high.0; hpPreviousR = high.1
                hl = hpStateL; hr = hpStateR
            }
            filteredL = l + hpWet * (hl - l); filteredR = r + hpWet * (hr - r)
        } else { hpRunning = false }
        guard lpWet > 0 else { lpRunning = false; return (filteredL, filteredR) }
        if !lpRunning { lp.reset(); lp2.reset(); lpRunning = true }
        var low = lp.process(filteredL, filteredR)
        if lpSteep { low = lp2.process(low.0, low.1) }
        return (filteredL + lpWet * (low.0 - filteredL), filteredR + lpWet * (low.1 - filteredR))
    }
}

private struct Equalizer {
    private var hf = StereoBiquad(), hmf = StereoBiquad(), lmf = StereoBiquad(), lf = StereoBiquad()
    private var useHF = false, useHMF = false, useLMF = false, useLF = false
    mutating func configure(_ high: BiquadCoefficients, _ highMid: BiquadCoefficients,
                            _ lowMid: BiquadCoefficients, _ low: BiquadCoefficients,
                            used: (Bool, Bool, Bool, Bool)) {
        hf.coefficients = high; hmf.coefficients = highMid; lmf.coefficients = lowMid; lf.coefficients = low
        // A band returning to 0 dB is skipped only once its output has settled on its input;
        // until then it keeps running so its tail never cuts off.
        useHF = used.0 || !hf.isQuiet; useHMF = used.1 || !hmf.isQuiet
        useLMF = used.2 || !lmf.isQuiet; useLF = used.3 || !lf.isQuiet
    }
    mutating func reset() { hf.reset(); hmf.reset(); lmf.reset(); lf.reset() }
    mutating func flush() { hf.flush(); hmf.flush(); lmf.flush(); lf.flush() }
    @inline(__always) mutating func process(_ l: Double, _ r: Double) -> (Double, Double) {
        var x = (l, r)
        if useHF { x = hf.process(x.0, x.1) } else { hf.follow(x.0, x.1) }
        if useHMF { x = hmf.process(x.0, x.1) } else { hmf.follow(x.0, x.1) }
        if useLMF { x = lmf.process(x.0, x.1) } else { lmf.follow(x.0, x.1) }
        if useLF { x = lf.process(x.0, x.1) } else { lf.follow(x.0, x.1) }
        return x
    }
}
