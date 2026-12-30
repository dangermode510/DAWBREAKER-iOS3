// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(DAWNative)
import DAWNative
#endif

// MARK: - The realtime graph
//
// A `GraphSnapshot` is the audio thread's whole world for one block: the channels in order,
// their racks, the buses and the master. The main thread builds a new snapshot whenever the
// project's STRUCTURE changes (a module added, a track reordered) and hands it over; the
// audio thread adopts it at the start of a block. Parameter CHANGES do not build a snapshot;
// they go through the mailbox (AudioEngine.swift) straight to the node.
//
// Nodes (`ChannelNode`, `SlotNode`) are classes keyed by the project's UUIDs, and a new
// snapshot reuses the existing node for any UUID it already has. That is what keeps a
// reverb tail alive through a reorder and keeps two PRESS modules on one track separate.
//
// Signal path (documented tap points, see docs/SIGNAL_PATH.md):
//   source -> input trim -> Audio FX inserts (Quick Track Audio FX, then the Efx Rack; swapped by
//   Route Effects Rack before Audio FX)
//     -> [Pre-Fader sends] -> fader + mute/solo -> [Post-Fader sends] -> pan -> [Post-Pan sends]
//     -> output (Stereo Out, a bus or a Summing Stack main).
//   Every send taps the signal AFTER the inserts (Model/SendModes.swift has the three modes).
//   Auxes: what is sent / routed in -> rack -> the same strip as a track (sends, fader, pan,
//     output), so an aux can feed another aux (reverb into a delay).
//   Master: sum -> rack -> fader -> monitor level -> output.

/// Scratch memory one rendering thread uses for things a slot or a channel needs only while it
/// renders: a slot's dry copy, a channel's MIDI for the block (roll output, the MIDI FX chain's
/// ping-pong buffers, what reaches the instrument). Each snapshot has one for the thread that
/// renders it and each render worker has its own (Engine/RenderWorkers.swift), so a hundred
/// tracks with ten plug-ins each hold one set per thread instead of 32 KB per slot and 300 KB
/// per channel (memory pass, 2026-11-09).
final class RenderScratch {
    let frames: Int
    let dryL: UnsafeMutablePointer<Float>
    let dryR: UnsafeMutablePointer<Float>
    let rollEvents: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>
    let midiA: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>
    let midiB: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>
    /// Record MIDI to Track Here: the live input on its way through the MIDI FX up to the record point.
    let midiLive: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>
    let instrumentEvents: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>
    let masterPitchEvents: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>
    let midiNoteChase = MIDIActiveTable()
    static let rollEventCapacity = 4096
    static let midiScratchCapacity = 2048
    static let masterPitchCapacity = rollEventCapacity + MasterPitchMIDI.transitionCapacity
    static let instrumentEventCapacity = masterPitchCapacity + 40

    init(maximumFrames: Int = 4096) {
        frames = max(1, maximumFrames)
        dryL = .allocate(capacity: frames); dryL.initialize(repeating: 0, count: frames)
        dryR = .allocate(capacity: frames); dryR.initialize(repeating: 0, count: frames)
        func events(_ n: Int) -> UnsafeMutablePointer<AUv3Unit.MIDIEventBytes> {
            let p = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: n)
            p.initialize(repeating: AUv3Unit.MIDIEventBytes(), count: n)
            return p
        }
        rollEvents = events(RenderScratch.rollEventCapacity)
        midiA = events(RenderScratch.midiScratchCapacity)
        midiB = events(RenderScratch.midiScratchCapacity)
        midiLive = events(RenderScratch.midiScratchCapacity)
        instrumentEvents = events(RenderScratch.instrumentEventCapacity)
        masterPitchEvents = events(RenderScratch.masterPitchCapacity)
    }

    deinit {
        dryL.deallocate(); dryR.deallocate()
        rollEvents.deallocate(); midiA.deallocate(); midiB.deallocate(); midiLive.deallocate(); instrumentEvents.deallocate(); masterPitchEvents.deallocate()
    }
}

/// One loaded module in one slot.
final class SlotNode {
    let instanceID: UUID
    /// The channel whose front holds this slot (set when the graph is built): its changes go
    /// through that channel's `frontChanges`, so whoever renders the front applies them.
    unowned(unsafe) var channel: ChannelNode?
    let processor: AudioProcessor
    let correlated: Bool
    /// One delay line per channel (a shared one interleaved L and R: static on the dry path
    /// of every module with latency, at any Dry/Wet below 100 % and while bypassed).
    private let dryDelayL: SampleDelay
    private let dryDelayR: SampleDelay
    private let pitchLine: PitchLineDSP?
    let pitchLineConfiguration: PitchLineDSP.Configuration?
    private let pitchLineLatency: Int?
    /// The dry copy is only needed while the slot renders, so it lives in the rendering
    /// thread's `RenderScratch` (one per thread, not 32 KB per slot). This one is only made for
    /// callers outside the graph (self-tests, benches) that call `process(_:)` directly.
    private lazy var ownScratch = RenderScratch(maximumFrames: maximumFrames)
    private let maximumFrames: Int

    /// User Dry/Wet (0…1), smoothed.
    var dryWet = SmoothedValue(1)
    /// 1 when the module is in, 0 when bypassed; smoothed so bypass never clicks.
    var inCircuit = SmoothedValue(1)
    var isBypassed = false
    var telemetry = ModuleTelemetry()

    // Main-thread mirrors of what was last sent (see ChannelNode.Applied).
    var appliedParameters = ParameterValues()
    var appliedDryWet = 1.0
    var appliedBypass = false
    /// The delay this slot adds. A bypassed slot keeps it (its dry path stays time-aligned), and
    /// no slot is ever taken out of the sound for its delay.
    var latencySamples: Int { pitchLineLatency ?? max(0, processor.latencySamples) }

    /// Sleep (see `AudioProcessor.sleepsWhenSilent`): frames in a row with silent input and
    /// output, and how many make the module sleep (two seconds).
    private let canSleep: Bool
    /// See `AudioProcessor.staysAwakeWhilePlaying`.
    private let awakeWhilePlaying: Bool
    /// Audio thread: the transport moves (written by the engine before each render).
    static var transportPlaying = false
    private(set) var quietFrames = 0
    private var sleepAfter = 96_000
    /// Below this (−120 dB) a block counts as silent.
    static let silenceFloor: Float = 1e-6
    /// True while the module is skipped (nothing in, nothing out for two seconds).
    var isAsleep: Bool { canSleep && quietFrames >= sleepAfter }

    init(instanceID: UUID, processor: AudioProcessor, correlated: Bool, maximumFrames: Int,
         pitchLineConfiguration: PitchLineDSP.Configuration? = nil) {
        self.instanceID = instanceID
        self.processor = processor
        self.correlated = correlated
        canSleep = processor.sleepsWhenSilent
        awakeWhilePlaying = processor.staysAwakeWhilePlaying
        let pitch = (processor as? KitEffectProcessor)?.dsp as? PitchLineDSP
        let config = pitchLineConfiguration ?? pitch?.configuration
        pitchLine = pitch
        self.pitchLineConfiguration = config
        let delay = pitch.flatMap { p in config.map { p.latencySamples(for: $0) } }
        pitchLineLatency = delay
        dryDelayL = SampleDelay(delaySamples: delay ?? processor.latencySamples)
        dryDelayR = SampleDelay(delaySamples: delay ?? processor.latencySamples)
        self.maximumFrames = maximumFrames
    }

    /// True when the processor now reports a different latency, or a different silent tail,
    /// than this node was built for (an AUv3 that finished loading). The engine then builds a
    /// fresh SlotNode around the same processor; the delay line and the sleep wait are never
    /// changed under the audio thread.
    var isStale: Bool {
        dryDelayL.delay != latencySamples || (canSleep && sleepAfter != SlotNode.sleepWait(processor, sleepRate))
    }
    private var sleepRate = 48_000.0

    func configureSmoothing(sampleRate: Double) {
        dryWet.configure(smoothingSeconds: ControlGlide.seconds, sampleRate: sampleRate)
        inCircuit.configure(smoothingSeconds: 0.03, sampleRate: sampleRate)
        sleepRate = sampleRate
        sleepAfter = SlotNode.sleepWait(processor, sampleRate)
    }

    /// Frames of silence in and out before the module sleeps: two seconds plus its silent tail.
    private static func sleepWait(_ processor: AudioProcessor, _ sampleRate: Double) -> Int {
        Int(sampleRate * (2 + max(0, processor.silentTailSeconds)))
    }

    func setBypassed(_ bypassed: Bool) {
        isBypassed = bypassed
        inCircuit.set(bypassed ? 0 : 1)
    }

    /// Audio thread. Mixes dry (delayed by the module's latency) with wet according to
    /// Dry/Wet × in-circuit. While a bypassed module has finished fading out, its DSP is
    /// skipped and only the delayed dry passes, so a bypass never shifts time.
    /// The slot then meters what really leaves it (after Dry/Wet and bypass): peak per side and
    /// the sum of squares, accumulated until the engine publishes. Every plug-in face's output
    /// meter, VU and level lamp reads these, whatever the plug-in measures (or doesn't) itself.
    func process(_ block: StereoBlock) { process(block, scratch: ownScratch) }

    /// Audio thread (or a render worker): as above, with the rendering thread's scratch.
    func process(_ block: StereoBlock, scratch: RenderScratch, keyActive: Bool = false) {
        process(block, dryL: scratch.dryL, dryR: scratch.dryR, keyActive: keyActive)
    }

    /// Nested modular insert uses its own preallocated stereo scratch, not the outer dry copy.
    func process(_ block: StereoBlock, dryL: UnsafeMutablePointer<Float>, dryR: UnsafeMutablePointer<Float>, keyActive: Bool = false) {
        // The processor may be retained across graph generations. Install this slot's immutable
        // mode on its render owner so wet processing, bypass dry line and PDC agree.
        if let pitchLine, let pitchLineConfiguration {
            pitchLine.useConfiguration(pitchLineConfiguration)
        }
        if render(block, dryL: dryL, dryR: dryR, keyActive: keyActive) {
            processor.observeSlotOutput(block)
            let n = block.frames
            let pl = VectorOps.maxMagnitude(block.left, count: n), pr = VectorOps.maxMagnitude(block.right, count: n)
            if pl > telemetry.peakLeft { telemetry.peakLeft = pl }
            if pr > telemetry.peakRight { telemetry.peakRight = pr }
            if pl > 0 || pr > 0 {
                telemetry.sumSquares += VectorOps.sumOfSquares(block.left, count: n) + VectorOps.sumOfSquares(block.right, count: n)
            }
        }
        telemetry.sampleCount += 2 * block.frames
    }

    func resetNested() {
        processor.reset()
        dryDelayL.reset(); dryDelayR.reset()
        quietFrames = 0
        clearMeter()
    }

    /// Clears the output meter after the engine has published it (the Dry/Wet stays).
    @inline(__always) func clearMeter() {
        telemetry.peakLeft = 0; telemetry.peakRight = 0; telemetry.sumSquares = 0; telemetry.sampleCount = 0
    }

    /// The slot's audio. Returns false when the module is asleep (silence in, silence out: the
    /// block was not touched and there is nothing to meter).
    private func render(_ block: StereoBlock, dryL: UnsafeMutablePointer<Float>, dryR: UnsafeMutablePointer<Float>, keyActive: Bool) -> Bool {
        let n = block.frames
        // Fully wet and in circuit (almost every insert, almost always): the module alone. The
        // dry copy is only kept when the module has latency, so its delay line stays primed for
        // the moment Dry/Wet moves; with none there is nothing to keep.
        if !isBypassed && dryWet.isSettled && dryWet.current == 1 && inCircuit.isSettled && inCircuit.current == 1 {
            if dryDelayL.delay > 0 {
                dryDelayL.process(input: block.left, output: dryL, frames: n)
                dryDelayR.process(input: block.right, output: dryR, frames: n)
            }
            telemetry.effectiveWet = 1
            guard canSleep && !keyActive else { processor.process(block); return true }
            let floor = SlotNode.silenceFloor
            let quietIn = VectorOps.isSilent(block.left, block.right, count: n, floor: floor)
            // Asleep: silence in, silence out; the module is skipped until sound arrives.
            if quietIn && quietFrames >= sleepAfter && !(awakeWhilePlaying && SlotNode.transportPlaying) { return false }
            processor.process(block)
            if quietIn && VectorOps.isSilent(block.left, block.right, count: n, floor: floor) {
                quietFrames = min(quietFrames + n, Int.max / 2)
            } else {
                quietFrames = 0
            }
            return true
        }
        // Keep the dry copy, time-aligned.
        dryDelayL.process(input: block.left, output: dryL, frames: n)
        dryDelayR.process(input: block.right, output: dryR, frames: n)

        let fullyOut = isBypassed && inCircuit.isSettled
        if fullyOut {
            block.left.update(from: dryL, count: n)
            block.right.update(from: dryR, count: n)
            telemetry.effectiveWet = 0
            return true
        }

        processor.process(block)

        let l = block.left, r = block.right, dl = dryL, dr = dryR
        var lastWet: Float = 1
        // The wet share from the knob through MixLaw (heard from the first percent); worked out
        // once per block unless Dry/Wet is still gliding.
        let settled = dryWet.isSettled, fixed = MixLaw.wet(dryWet.current)
        if correlated {
            // Signals in phase with their dry input: dry + wet = 1, so the level is kept.
            for i in 0..<n {
                let x = dryWet.step()
                let w = (settled ? fixed : MixLaw.wet(x)) * inCircuit.step()
                let d = 1 - w
                l[i] = l[i] * w + dl[i] * d
                r[i] = r[i] * w + dr[i] * d
                lastWet = w
            }
        } else {
            // Equal-power law for wet signals with no dry in them (the amps, AUv3s).
            for i in 0..<n {
                let x = dryWet.step()
                let w = (settled ? fixed : MixLaw.wet(x)) * inCircuit.step()
                let theta = w * 0.5 * Float.pi
                let gw = sinf(theta), gd = cosf(theta)
                l[i] = l[i] * gw + dl[i] * gd
                r[i] = r[i] * gw + dr[i] * gd
                lastWet = w
            }
        }
        telemetry.effectiveWet = lastWet
        return true
    }
}

/// Audio thread. When a track's AUv3 instrument may skip its render. It rests once no note
/// or sustain pedal is held and its output has been silent for the wait the caller gives (two
/// seconds plus the plug-in's tail); it wakes on any MIDI event and on every play, stop,
/// locate or cycle wrap (`HostTiming.run`, `lap`), so a plug-in that plays by itself with the transport still
/// hears the start. Missed note-offs only keep it awake, never asleep.
struct InstrumentSleep {
    private(set) var quietFrames = 0
    private var held = 0
    private var pedal = false
    private var run: UInt32 = .max, lap: UInt32 = .max

    /// This block's events and transport run, before the instrument would render.
    mutating func hear(_ events: UnsafePointer<AUv3Unit.MIDIEventBytes>, count: Int, run r: UInt32, lap c: UInt32) {
        if r != run || c != lap { run = r; lap = c; quietFrames = 0 }
        if count > 0 { quietFrames = 0 }
        for i in 0..<count {
            let e = events[i]
            guard e.length >= 3 else { continue }
            switch e.b0 & 0xF0 {
            case 0x90: if e.b2 > 0 { held += 1 } else { held = max(0, held - 1) }
            case 0x80: held = max(0, held - 1)
            case 0xB0:
                if e.b1 == 64 { pedal = e.b2 >= 64 } else if e.b1 == 120 || e.b1 == 123 { held = 0; pedal = false }
            default: break
            }
        }
    }

    func isAsleep(after wait: Int) -> Bool { held == 0 && !pedal && quietFrames >= wait }

    /// After a render: silent output with nothing held counts toward the rest.
    mutating func rendered(silent: Bool, frames: Int) {
        quietFrames = silent && held == 0 && !pedal ? min(quietFrames + frames, Int.max / 2) : 0
    }
}

/// One mixer channel: a track, a bus or the master.
final class ChannelNode {
    let id: UUID
    let kind: TrackKind
    let left: SampleBuffer
    let right: SampleBuffer
    var chainBypassed = false

    /// Main-thread mirror of the values last sent to this node, so `AudioEngine.apply` can
    /// post only what changed. Never read on the audio thread.
    struct Applied: Equatable {
        var trimDecibels = 0.0
        var faderDecibels = 0.0
        var pan = 0.0
        var stereoPan = false
        var stereoWidth = 1.0
        /// Per aux (index = aux), as long as the project's aux list.
        var sends: [Double] = []
        var sendModes: [SendMode] = []
        var mute = false
        var solo = false
        var testSignal: TestSignal? = nil
        var regionGateOpen = true
        var vcaGain = 1.0
        /// A VCA lane drove the gain at the last apply: when it stops, the fader's level goes back.
        var vcaAutomated = false
    }
    var applied = Applied()

    var trim = SmoothedValue(1)
    var fader = SmoothedValue(1)
    var pan = SmoothedValue(0)
    /// Pan Options (Model/TrackRouting.swift): false = Balance (the original law), true = Stereo
    /// Pan, which places the left input at pan − width and the right at pan + width.
    var stereoPan = false
    var stereoWidth = SmoothedValue(1)
    /// Aux sends, one per aux (no limit on auxes): level `sends[k]` and mode `sendMode[k]` into
    /// aux k. Where each send taps the channel (send modes): Post Pan (after the inserts,
    /// fader and pan), Post Fader (after the inserts and fader, before pan) or Pre Fader
    /// (straight after the inserts). Every mode is after the Audio FX inserts.
    /// The bank never resizes on the audio thread: a project with more auxes than it holds gets
    /// a bigger one from the main thread (`grow`), which the snapshot hands over (`adopt`).
    private(set) var bank: SendBank
    /// Main thread only: every bank this node has had, newest last. Keeping them here means a
    /// bank the audio thread lets go of is never freed on the audio thread.
    private(set) var banks: [SendBank]
    var sends: UnsafeMutablePointer<SmoothedValue> { bank.levels }
    var sendMode: UnsafeMutablePointer<SendMode> { bank.modes }
    /// The sends the audio thread can use (the bank's size).
    var sendCapacity: Int { bank.capacity }
    /// Post-Fader sends: the post-insert signal saved just before the fader (`keepFaderTap`),
    /// and the fader × mute/solo gain the block used on it (`tapGain`, or `tapGainRamp` sample
    /// by sample while the fader moves). Audio thread scratch, sized once here.
    let tapLeft: SampleBuffer
    let tapRight: SampleBuffer
    let tapGainRamp: SampleBuffer
    var tapGain: Float = 1
    var tapGainRampUsed = false
    var faderTapNeeded = false
    var mute = false
    var solo = false
    /// Audio thread: another channel is soloed and this one is not on its path (solo
    /// mute). Like a mute, it silences the channel and every send. Set by `setSoloMuted`.
    var soloMuted = false
    /// Combined mute/solo result as a smoothed gain so toggling never clicks.
    var audible = SmoothedValue(1)
    /// The group VCA's gain on this channel (Model/MixGroups.swift), 1 with none: it scales the
    /// level after the fader (and so the post-fader sends) through `audible`'s 10 ms glide.
    /// Written by the audio thread's command queue only.
    var vcaGain: Float = 1
    /// Audio thread: this block's post-fader output is all zeros (set by `renderFaderAndPan`),
    /// so mixing it anywhere can be skipped.
    var postFaderSilent = false
    /// The master's true-peak meter (the OUTPUT dBTP window); nil on every other channel.
    var truePeakMeter: TruePeakMeter? = nil
    /// Audio thread: an immersive project places this channel in the room (Engine/ImmersiveBus.swift),
    /// so its stereo pan is not applied (the 3D panner takes its place). Set by the snapshot each block.
    var panBypassed = false

    // Labelled TEST SIGNAL (design-preview only). Never on in a saved production mix.
    var testToneEnabled = false
    var testTonePhase: Double = 0
    var testToneIncrement: Double = 0
    var testToneLevel = SmoothedValue(0)
    /// Pattern Mode closes it on every track but the sequencer lanes: the track's audio clips (and a
    /// frozen render) fade out, and back in for Song Mode (`AudioEngine.Message.regionGate`).
    var regionGate = SmoothedValue(1)

    /// Route Effects Rack before Audio FX: the rack order this node last played. Main thread
    /// (`AudioEngine.apply`): `appliedEfxRackFirst` is the order sent, `orderFlip` counts the swaps,
    /// `orderFlipUptime` is when the last one was sent. Audio thread: `heardOrderFlip` is the swap it
    /// last started, and the dip that hides it: the old order fades out (`reorderPhase` 1), the
    /// new order fades back in (2), each over `reorderFadeFrames` (5 ms). No clicks, nothing waits.
    var appliedEfxRackFirst: Bool? = nil
    var orderFlip = 0
    var orderFlipUptime = 0.0
    var heardOrderFlip = 0
    var reorderPhase = 0
    var reorderGain: Float = 1
    var reorderFadeFrames = 240

    var telemetry = ChannelTelemetry()
    /// Peak of the instrument's output since the last publish (audio thread).
    var instrumentPeak: Float = 0
    /// Audio thread: when the track's AUv3 instrument may rest (`InstrumentSleep`), and which
    /// unit that state belongs to (a new instrument starts awake).
    var instrumentSleep = InstrumentSleep()
    var sleepingUnit: ObjectIdentifier? = nil
    /// This block's MIDI after the roll (its clip + live keys), before the MIDI FX chain; the
    /// ping-pong buffers of the internal MIDI FX chain; what reaches the instrument after Tune
    /// and the articulation switch are folded in. All three are only used while the channel
    /// renders its source, so they live in the rendering thread's `RenderScratch` (about
    /// 300 KB per thread instead of per channel).
    static let rollEventCapacity = RenderScratch.rollEventCapacity
    static let midiScratchCapacity = RenderScratch.midiScratchCapacity
    static let instrumentEventCapacity = RenderScratch.instrumentEventCapacity
    /// Internal MIDI In / MIDI Out Channel (Model/InternalMIDI.swift): this block's MIDI as it
    /// leaves the track (after the MIDI FX chain, on the MIDI Out Channel), what its instrument
    /// plays and what a track taking it as Internal MIDI In reads. MIDI tracks only (1 elsewhere).
    let midiOut: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>
    let midiOutCapacity: Int
    /// Audio thread: how many of `midiOut` this block holds (0 until the track's source runs).
    var midiOutCount = 0
    /// The project's Master Pitch applies exactly once at this instrument. The ordinary
    /// MIDI out remains unshifted so recordings and internal routes are never rewritten.
    let masterPitchMIDI: MasterPitchMIDI?
    private var masterPitchTarget: ObjectIdentifier?
    /// Audio thread. Track On/Off: the buffers were cleared after the track was switched off
    /// (GraphSnapshot.renderFront), so later blocks skip it.
    var offSilenced = false

    // Settings › Project › Tuning (Tune) for instruments outside the built-in table: the bend
    // offset last sent to this track's instrument (audio thread).
    var sentBendOffset = 0
    // Settings › App › MIDI › Articulation Switches: the track's articulation key (note number,
    // −1 none). Sent to the instrument when it changes and again whenever playback starts.
    var articulationKey = -1
    var articulationPending = false
    var wasPlaying = false
    /// Main thread only: the articulation key last sent through the mailbox.
    var appliedArticulationKey = -1

    /// Built-in console channel processing (E-series style: HPF/LPF, gate, compressor, 4-band
    /// EQ), the same DSP as the DESK module. Position: after the input trim, BEFORE the eight
    /// user inserts — so the rack sees the console's output, like an insert point after the
    /// channel's own processing. Neutral (and skipped) until a console control moves.
    let console = DeskModule(descriptor: DeskModule.descriptor)
    var consoleActive = false
    private var consoleWasActive = false
    /// Main thread only: the console values last sent to this node.
    var appliedConsole = ParameterValues()

    init(id: UUID, kind: TrackKind, maximumFrames: Int, sends: Int = SendBank.minimumCapacity) {
        self.id = id
        self.kind = kind
        bank = SendBank(capacity: sends)
        banks = [bank]
        left = SampleBuffer(capacity: maximumFrames)
        right = SampleBuffer(capacity: maximumFrames)
        tapLeft = SampleBuffer(capacity: maximumFrames)
        tapRight = SampleBuffer(capacity: maximumFrames)
        tapGainRamp = SampleBuffer(capacity: maximumFrames)
        masterPitchMIDI = kind == .midi ? MasterPitchMIDI() : nil
        midiOutCapacity = kind == .midi ? ChannelNode.rollEventCapacity : 1
        midiOut = .allocate(capacity: midiOutCapacity)
        midiOut.initialize(repeating: AUv3Unit.MIDIEventBytes(), count: midiOutCapacity)
        truePeakMeter = kind == .master ? TruePeakMeter() : nil
        frontL = left.pointer
        frontR = right.pointer
    }

    // MARK: The track's front: where it renders, and the changes it takes

    /// Where the track's front (source, trim, console, plug-ins) writes: its own buffers, or
    /// while a render-ahead worker renders a chunk of it, that worker's chunk buffers
    /// (Engine/RenderAhead.swift). Only the thread rendering the front touches these.
    private(set) var frontL: UnsafeMutablePointer<Float>
    private(set) var frontR: UnsafeMutablePointer<Float>
    @inline(__always) func renderFront(into l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>) { frontL = l; frontR = r }
    @inline(__always) func renderFrontHome() { frontL = left.pointer; frontR = right.pointer }
    @inline(__always) func clearFront(_ frames: Int) {
        frontL.update(repeating: 0, count: frames)
        frontR.update(repeating: 0, count: frames)
    }

    /// Changes to the front's state (plug-in parameters, Dry/Wet, bypass, trim, console, region
    /// gate, test tone, articulation key) from the engine's mailbox. They are applied by whoever
    /// renders the front, at the start of its next render, so a render-ahead worker never has a
    /// plug-in changed under it; a live track takes them in the same block, as before.
    let frontChanges = FrontChangeQueue()

    /// The thread rendering the front: applies every change waiting for it.
    @inline(__always) func applyFrontChanges() {
        frontChanges.drain { c in
            switch c {
            case let .parameter(slot, id, value): slot.processor.setParameter(id, value: value)
            case let .midiParameter(proc, id, value): proc.setParameter(id, value: value)
            case let .dryWet(slot, value): slot.dryWet.set(value)
            case let .bypass(slot, bypassed): slot.setBypassed(bypassed)
            case let .trim(gain): trim.set(gain)
            case let .regionGate(open): regionGate.set(open ? 1 : 0)
            case let .console(id, value, active): console.setParameter(id, value: value); consoleActive = active
            case let .testTone(enabled, increment, level):
                testToneEnabled = enabled; testToneIncrement = increment; testToneLevel.set(level)
            case let .articulation(key): articulationKey = key; articulationPending = key >= 0
            }
        }
    }

    deinit { midiOut.deallocate() }

    /// Main thread: the bank for a project with `count` auxes. When the newest one is too small a
    /// bigger one is made (at least double, so this is rare), starting at the values last sent
    /// (`applied`), and kept in `banks`. The snapshot carries it to the audio thread (`adopt`).
    func sendBank(forAuxes count: Int, sampleRate: Double) -> SendBank {
        let latest = latestBank
        guard latest.capacity < count else { return latest }
        let b = SendBank(capacity: max(count, latest.capacity * 2))
        b.configure(sampleRate: sampleRate)
        for k in 0..<min(count, applied.sends.count) { b.levels[k].set(applied.sends[k]); b.levels[k].snap() }
        for k in 0..<min(count, applied.sendModes.count) { b.modes[k] = applied.sendModes[k] }
        banks.append(b)
        return b
    }

    /// Main thread: the newest bank (what the next snapshot carries; mailbox sends go here).
    var latestBank: SendBank { banks[banks.count - 1] }

    /// Audio thread, before a snapshot's first block: play through the bank it carries.
    @inline(__always) func adopt(_ b: SendBank) { if b !== bank { bank = b } }

    /// Audio thread. The events an instrument (AUv3 or built-in) gets this block: the Tune bend
    /// when it changed or playback starts (on all 16 channels), the articulation key when it changed or playback just
    /// started, then the block's own events with any pitch bend moved by the Tune offset.
    @inline(__always) func instrumentMIDI(_ events: UnsafePointer<AUv3Unit.MIDIEventBytes>, count: Int, frames: Int,
                                          playing: Bool, channel: UInt8 = 0, scratch: RenderScratch) -> (UnsafePointer<AUv3Unit.MIDIEventBytes>, Int) {
        let offset = Tuning.bendOffset
        let started = playing && !wasPlaying
        wasPlaying = playing
        let sendKey = articulationKey >= 0 && (articulationPending || started)
        articulationPending = false
        // A live key and a region note can share a block, and articulation prepends its own
        // release near the block end. AUv3 schedulers must receive events in sample order.
        let unordered = MIDIEventOrdering.needsOrdering(events, count: count)
        guard offset != sentBendOffset || sendKey || offset != 0 || unordered else { return (events, count) }
        let out = scratch.instrumentEvents
        var n = 0
        func add(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, at frame: Int, length: Int = 3) {
            guard n < ChannelNode.instrumentEventCapacity else { return }
            var e = AUv3Unit.MIDIEventBytes()
            e.sampleOffset = Int32(max(0, frame))
            e.length = length
            e.b0 = b0; e.b1 = b1; e.b2 = b2
            out[n] = e
            n += 1
        }
        // Sent when Tune changes, and again at every start (a plug-in loaded since then gets it too).
        if offset != sentBendOffset || (started && offset != 0) {
            let v = max(0, min(16383, 8192 + offset))
            for ch in 0..<16 { add(0xE0 | UInt8(ch), UInt8(v & 0x7F), UInt8(v >> 7), at: 0) }
            sentBendOffset = offset
        }
        if sendKey {
            let key = UInt8(min(127, articulationKey))
            // On the MIDI Out Channel, like every other note the instrument gets.
            add(InternalMIDI.rechannel(0x90, to: channel), key, 100, at: 0)
            add(InternalMIDI.rechannel(0x80, to: channel), key, 0, at: max(0, frames - 1))
        }
        for i in 0..<count {
            guard n < ChannelNode.instrumentEventCapacity else { break }
            var e = events[i]
            if e.b0 & 0xF0 == 0xE0 && offset != 0 {
                // A wheel bend rides on top of the Tune offset (its centre is the tuned pitch).
                if let u = e.ump {
                    let v = Int64(u.controller32) + (Int64(offset) << 18)
                    e.ump = u.withControllerValue(UInt32(clamping: v))
                } else {
                    let v = max(0, min(16383, (Int(e.b1) | (Int(e.b2) << 7)) + offset))
                    e.b1 = UInt8(v & 0x7F); e.b2 = UInt8(v >> 7)
                }
            }
            out[n] = e
            n += 1
        }
        MIDIEventOrdering.order(out, count: n)
        return (UnsafePointer(out), n)
    }

    func configureSmoothing(sampleRate: Double) {
        console.prepare(sampleRate: sampleRate, maximumFrames: AudioEngine.maximumFrames)
        trim.configure(smoothingSeconds: ControlGlide.seconds, sampleRate: sampleRate)
        fader.configure(smoothingSeconds: ControlGlide.seconds, sampleRate: sampleRate)
        pan.configure(smoothingSeconds: ControlGlide.seconds, sampleRate: sampleRate)
        stereoWidth.configure(smoothingSeconds: ControlGlide.seconds, sampleRate: sampleRate)
        bank.configure(sampleRate: sampleRate)
        audible.configure(smoothingSeconds: 0.01, sampleRate: sampleRate)
        testToneLevel.configure(smoothingSeconds: 0.02, sampleRate: sampleRate)
        regionGate.configure(smoothingSeconds: 0.004, sampleRate: sampleRate)
        reorderFadeFrames = max(16, Int(sampleRate * ChannelNode.reorderFadeSeconds))
    }
    static let reorderFadeSeconds = 0.005

    // MARK: Audio thread

    /// Fill this channel's buffers with its source for the block. Milestone 1.5: the
    /// instrument (an AUv3 played from MIDI input, through the track's MIDI FX chain), or
    /// the labelled test tone, or silence. Regions arrive with ARRANGE.
    @inline(__always) func renderSource(entry: ChannelEntry, frames: Int, playing: Bool, host: HostTiming, positionFrames: Int64,
                                        midi incoming: UnsafePointer<AUv3Unit.MIDIEventBytes>, midiCount incomingCount: Int, midiIsForThisTrack: Bool,
                                        inputL: UnsafePointer<Float>, inputR: UnsafePointer<Float>, monitorInput: Bool = true,
                                        midiSource: ChannelNode? = nil, scratch: RenderScratch) {
        let rollEvents = scratch.rollEvents
        let l = frontL, r = frontR
        let block = StereoBlock(left: l, right: r, frames: frames)
        midiOutCount = 0

        // MIDI tracks: the player turns the regions into MIDI for this block and folds in live
        // input (keyboards, typing, Play Surface) through Scale Lock, recording it when armed.
        // Internal MIDI In: the live input is the source track's MIDI out instead (that track
        // has already rendered this block: GraphSnapshot.midiChain).
        var midi: UnsafePointer<AUv3Unit.MIDIEventBytes> = UnsafePointer(rollEvents)
        var inCount = 0
        let liveIn = midiSource.map { UnsafePointer($0.midiOut) } ?? incoming
        let liveCount = midiSource?.midiOutCount ?? (midiIsForThisTrack ? incomingCount : 0)
        // Record MIDI to Track Here (a MIDI FX slot's menu): the live input runs through the MIDI
        // FX up to the record point and what comes out there is recorded; the regions join the
        // chain at that point (they hold that output already), then the rest of the chain runs.
        let split = entry.player != nil ? min(entry.midiRecordStages, entry.midiStages.count) : 0
        var rest = entry.midiStages[...]
        // An instrument playing notes of its own (BreaKing's LOOP mode): its notes are the take,
        // recorded after it renders; the keys that start and stop them are not recorded.
        let ownNotes = midiIsForThisTrack && entry.player != nil && entry.stockInstrument?.playsOwnNotes == true
        if let player = entry.player, split > 0 {
            let live = player.playLive(frames: frames, host: host, incoming: liveIn, incomingCount: liveCount,
                                       out: scratch.midiLive, capacity: ChannelNode.midiScratchCapacity, fromTrack: midiSource != nil, record: false)
            let (tapped, tappedCount) = runMidiStages(entry.midiStages[..<split], events: UnsafePointer(scratch.midiLive), count: live,
                                                      block: block, frames: frames, host: host, drainInto: scratch.midiLive,
                                                      drainCapacity: ChannelNode.midiScratchCapacity, scratch: scratch)
            if !ownNotes { player.captureTapped(tapped, count: tappedCount, frames: frames, host: host, fromTrack: midiSource != nil) }
            let copied = min(tappedCount, ChannelNode.rollEventCapacity)
            for i in 0..<copied { rollEvents[i] = tapped[i] }
            inCount = player.playPlan(frames: frames, host: host, plan: entry.plan ?? .empty, out: rollEvents, from: copied,
                                      capacity: ChannelNode.rollEventCapacity, sharedChase: scratch.midiNoteChase)
            MIDIEventOrdering.order(rollEvents, count: inCount)
            rest = entry.midiStages[split...]
        } else if let player = entry.player {
            inCount = player.process(frames: frames, host: host, plan: entry.plan ?? .empty,
                                     incoming: liveIn, incomingCount: liveCount,
                                     out: rollEvents, capacity: ChannelNode.rollEventCapacity, fromTrack: midiSource != nil,
                                     record: !ownNotes, sharedChase: scratch.midiNoteChase)
        } else if midiIsForThisTrack {
            midi = incoming
            inCount = incomingCount
        }

        // MIDI FX chain (what is left of it after the record point): events in, events out, in slot order.
        (midi, inCount) = runMidiStages(rest, events: midi, count: inCount, block: block, frames: frames, host: host,
                                        drainInto: rollEvents, drainCapacity: ChannelNode.rollEventCapacity, scratch: scratch)
        // MIDI tracks: the track's MIDI out, on its MIDI Out Channel, kept for this block so a
        // track taking it as Internal MIDI In can read it; the instrument plays the same events.
        if entry.player != nil && midiOutCapacity > 1 {
            let ch = entry.midiOutChannel
            let count = min(inCount, midiOutCapacity)
            for i in 0..<count {
                var e = midi[i]
                if ch != 0 && e.length > 0 { e.b0 = InternalMIDI.rechannel(e.b0, to: ch) }
                midiOut[i] = e
            }
            midiOutCount = count
            midi = UnsafePointer(midiOut); inCount = count
        }

        // Master Pitch comes after the route tap, and before the instrument's separate
        // articulation keys are inserted. Never move a Q-Sampler pad address: its immutable
        // source has already been pitch shifted by the same project setting.
        if let transposer = masterPitchMIDI {
            let target: ObjectIdentifier?
            if let synth = entry.stockInstrument { target = ObjectIdentifier(synth) }
            else if let inst = entry.instrument, inst.isReadyForAudio { target = ObjectIdentifier(inst) }
            else if let preview = entry.preview { target = ObjectIdentifier(preview) }
            else { target = nil }
            if target != masterPitchTarget { transposer.reset(); masterPitchTarget = target }
            if target != nil {
                (midi, inCount) = transposer.events(midi, count: inCount, semitones: entry.masterPitchSemitones,
                                                    frames: frames, output: scratch.masterPitchEvents, capacity: RenderScratch.masterPitchCapacity)
            }
        }

        if let synth = entry.stockInstrument {
            // Built-in instrument: the MIDI after the MIDI FX chain, or the roll's output.
            let (events, count) = instrumentMIDI(midi, count: inCount, frames: frames, playing: playing, channel: entry.midiOutChannel, scratch: scratch)
            synth.render(block, midi: events, midiCount: count)
            if ownNotes, let player = entry.player {
                synth.forEachOwnNote { frame, status, pitch, velocity in
                    player.captureOwnNote(frame: frame, status: status, pitch: pitch, velocity: velocity, host: host)
                }
                player.closeOwnNotes(frames: frames, host: host)
            }
            instrumentPeak = max(instrumentPeak, VectorOps.maxMagnitude(l, count: frames), VectorOps.maxMagnitude(r, count: frames))
            return
        }

        if let inst = entry.instrument, inst.isReadyForAudio {
            let (events, count) = instrumentMIDI(midi, count: inCount, frames: frames, playing: playing, channel: entry.midiOutChannel, scratch: scratch)
            // An AUv3 instrument with nothing to play rests, only while the song is stopped: no
            // notes held, no MIDI and silent output for two seconds plus its tail. Its render (a
            // call into the plug-in's own process) is skipped; any MIDI or play wakes it on that
            // block. While the song plays it always renders, so one that plays by itself with the
            // transport (an arpeggiator, a pattern with long rests) never misses a beat.
            let unitID = ObjectIdentifier(inst)
            if sleepingUnit != unitID { sleepingUnit = unitID; instrumentSleep = InstrumentSleep() }
            instrumentSleep.hear(events, count: count, run: host.run, lap: host.lap)
            if !playing && entry.instrumentKey == nil && instrumentSleep.isAsleep(after: Int(host.sampleRate * (2 + inst.tailSeconds))) {
                inst.skip(frames: frames)
                clearFront(frames)
                return
            }
            for i in 0..<count {
                let e = events[i]
                inst.scheduleMIDI(event: e)
            }
            entry.instrumentKey?.deliver()
            if !inst.render(block, withInput: false) {
                clearFront(frames)
            }
            entry.instrumentKey?.receiver.setSidechain(left: nil, right: nil, frames: 0)
            let peak = max(VectorOps.maxMagnitude(l, count: frames), VectorOps.maxMagnitude(r, count: frames))
            instrumentPeak = max(instrumentPeak, peak)
            instrumentSleep.rendered(silent: peak < SlotNode.silenceFloor, frames: frames)
            return
        }

        // No instrument: the preview synth sounds the track (regions and live keys, after the
        // MIDI FX chain), so a MIDI track is audible the moment it exists.
        if entry.player != nil, let preview = entry.preview {
            preview.render(frames: frames, left: l, right: r, midi: midi, midiCount: inCount)
            instrumentPeak = max(instrumentPeak, VectorOps.maxMagnitude(l, count: frames))
            return
        }

        // Audio regions: the imported samples, trimmed and looped as placed on the timeline.
        // A monitoring audio track (I on, or AUTO and armed: Model/InputMonitoring.swift) adds the
        // device input on top, through its whole channel strip. `monitorInput` false = feedback
        // protection is holding every track's monitoring.
        // The region gate (Pattern Mode, Model/PlaybackModes.swift) fades the clips in or out over
        // a few milliseconds, never the input; shut and settled, the clips are not read at all.
        let hearsInput = entry.inputMonitor && monitorInput
        let gateShut = regionGate.isSettled && regionGate.current == 0
        let regionsPlay = playing && !gateShut && entry.regions.contains(where: { $0.buffer != nil })
        if !regionsPlay && !regionGate.isSettled { regionGate.snap() }     // nothing to fade: no blip on the next Play
        if hearsInput || regionsPlay {
            clearFront(frames)
            if regionsPlay {
                let blockStart = positionFrames
                let blockEnd = positionFrames + Int64(frames)
                for region in entry.regions {
                    guard let buffer = region.buffer, region.endFrames > blockStart, region.startFrames < blockEnd else { continue }
                    ChannelNode.mixRegion(region, buffer: buffer, from: max(region.startFrames, blockStart), to: min(region.endFrames, blockEnd),
                                          blockStart: blockStart, left: l, right: r)
                }
                if !regionGate.isSettled {
                    for i in 0..<frames {
                        let g = regionGate.step()
                        l[i] *= g
                        r[i] *= g
                    }
                }
            }
            if hearsInput {
                let (inL, inR) = InputChannels.sides(entry.inputSide, left: inputL, right: inputR)
                VectorOps.add(inL, into: l, count: frames)
                VectorOps.add(inR, into: r, count: frames)
            }
            return
        }

        if testToneEnabled || !testToneLevel.isSettled {
            var phase = testTonePhase
            let inc = testToneIncrement
            for i in 0..<frames {
                let g = testToneLevel.step()
                let s = Float(sin(phase)) * g
                l[i] = s
                r[i] = s
                phase += inc
                if phase >= 2 * Double.pi { phase -= 2 * Double.pi }
            }
            testTonePhase = phase
        } else {
            clearFront(frames)
        }
    }

    /// Audio thread. Adds `region`'s samples for song frames `from..<to` into the block (which
    /// starts at song frame `blockStart`). The span is cut into runs where the clip's samples are
    /// contiguous (a looped region wraps at its selected repeat's end); each run is one vector
    /// multiply-add, except where a fade in or out actually applies, which is done per sample.
    /// Frames before the clip's start or past its end add nothing.
    @inline(__always) static func mixRegion(_ region: RegionPlay, buffer: ClipBuffer, from: Int64, to: Int64, blockStart: Int64,
                                            left l: UnsafeMutablePointer<Float>, right r: UnsafeMutablePointer<Float>) {
        let g = region.gain
        let bufferFrames = Int64(buffer.frames)
        let window = region.sourceWindow(frames: bufferFrames)
        let fadeInEnd = region.startFrames + region.fadeInFrames            // fade in: f < this
        let fadeOutStart = region.endFrames - region.fadeOutFrames          // fade out: f > this
        var f = from
        while f < to {
            let run = window.run(at: f - region.startFrames, remaining: to - f)
            let runEnd = f + run.count
            guard let source = run.source else { f = runEnd; continue }
            let count = Int(run.count)
            let i = Int(f - blockStart), si = Int(source)
            let inFade = (region.fadeInFrames > 0 && f < fadeInEnd) || (region.fadeOutFrames > 0 && runEnd - 1 > fadeOutStart)
            if inFade {
                for k in 0..<count {
                    let gf = g * region.fadeGain(at: f + Int64(k))
                    l[i + k] += buffer.left[si + k] * gf
                    r[i + k] += buffer.right[si + k] * gf
                }
            } else {
                VectorOps.addScaled(buffer.left + si, gain: g, into: l + i, count: count)
                VectorOps.addScaled(buffer.right + si, gain: g, into: r + i, count: count)
            }
            f = runEnd
        }
    }

    /// Input trim, then the rack in slot order. Empty slots pass through. Chain bypass is
    /// not a separate switch here: the engine folds it into every slot's own in-circuit
    /// fade (`effective bypass = slot bypassed OR chain bypassed`), so it is click-free and
    /// latency-aligned for free.
    /// `strip`: false when a Commit Through render already holds the trim and console.
    /// `tapAfter` (offline renders, Commit Through): the sound after the slot at that position
    /// is copied into `tapL` / `tapR`.
    @inline(__always) func renderRack(slots: [SlotNode?], keys: [SidechainFeed?] = [], frames: Int, scratch: RenderScratch,
                                      strip: Bool = true, tapAfter: Int = -1,
                                      tapL: UnsafeMutablePointer<Float>? = nil, tapR: UnsafeMutablePointer<Float>? = nil) {
        let l = frontL, r = frontR
        if strip { renderStrip(frames: frames) }
        let block = StereoBlock(left: l, right: r, frames: frames)
        let keyed = !keys.isEmpty
        for i in slots.indices {
            if let s = slots[i] {
                // A slot listening to another channel gets that channel's key first (Engine/Sidechain.swift).
                let feed = keyed && i < keys.count ? keys[i] : nil
                feed?.deliver()
                s.process(block, scratch: scratch, keyActive: feed != nil)
                // Bypassed/asleep processors may skip process; don't hold a borrowed tap.
                feed?.receiver.setSidechain(left: nil, right: nil, frames: 0)
            }
            if i == tapAfter, let tapL, let tapR {
                tapL.update(from: l, count: frames); tapR.update(from: r, count: frames)
            }
        }
    }

    /// Live playback's rack: `renderRack` in the entry's order, and when the order has just been
    /// swapped (Route Effects Rack before Audio FX) a short dip instead of a jump: the old order
    /// (`entry.fadeFromSlots`) plays on while it fades out, then the new one fades in. Same plug-ins
    /// in both, so nothing is loaded, allocated or locked; only the gain moves.
    @inline(__always) func renderRack(entry: ChannelEntry, frames: Int, scratch: RenderScratch, strip: Bool = true) {
        if entry.orderFlip != heardOrderFlip {
            heardOrderFlip = entry.orderFlip
            reorderPhase = entry.fadeFromSlots.isEmpty ? 2 : 1
            if reorderPhase == 2 { reorderGain = 0 }      // nothing of the old order left to fade: start from silence
        }
        if reorderPhase == 1 && entry.fadeFromSlots.isEmpty { reorderPhase = 2 }   // a rebuild dropped it: fade in now
        if reorderPhase == 1 {
            renderRack(slots: entry.fadeFromSlots, keys: entry.fadeFromKeys, frames: frames, scratch: scratch, strip: strip)
            reorderGain = applyReorderRamp(frames: frames, from: reorderGain, toward: 0)
            if reorderGain == 0 { reorderPhase = 2 }
            return
        }
        renderRack(slots: entry.slots, keys: entry.keyFeeds, frames: frames, scratch: scratch, strip: strip)
        if reorderPhase == 2 {
            reorderGain = applyReorderRamp(frames: frames, from: reorderGain, toward: 1)
            if reorderGain == 1 { reorderPhase = 0 }
        }
    }

    /// Multiplies the block by a straight ramp from `from` toward `target` at 1 / `reorderFadeFrames`
    /// per sample (holding once it gets there). Returns where it ended.
    @inline(__always) private func applyReorderRamp(frames: Int, from: Float, toward target: Float) -> Float {
        let l = frontL, r = frontR
        let step = (target > from ? 1 : -1) / Float(reorderFadeFrames)
        var g = from
        for i in 0..<frames {
            g = target > from ? min(target, g + step) : max(target, g + step)
            l[i] *= g
            r[i] *= g
        }
        return g
    }

    /// Input trim and the legacy DESK console, before the plug-ins.
    @inline(__always) private func renderStrip(frames: Int) {
        let l = frontL, r = frontR
        if !(trim.isSettled && trim.current == 1) {      // trim at 0 dB: nothing to do
            var g = trim.glide
            daw_strip_trim(l, r, frames, &g)         // Native/MixerStrip.cpp
            trim.glide = g
        }
        let block = StereoBlock(left: l, right: r, frames: frames)
        if consoleActive {
            // Back in (a knob left its default, or the strip's console ON key): start clean, so
            // filter and envelope state from before it went out can't click.
            if !consoleWasActive { console.reset() }
            console.process(block)
            telemetry.consoleGR = max(telemetry.consoleGR, console.gainReductionDB)
        }
        consoleWasActive = consoleActive
    }

    /// Fader, pan, mute/solo. Returns nothing; buffers now hold the post-fader signal that
    /// the master and the sends read.
    @inline(__always) func renderFaderAndPan(frames: Int, soloActive: Bool) {
        let l = left.pointer, r = right.pointer
        setSoloMuted(soloActive)
        let shouldSound = !mute && !soloMuted
        // Only a change restarts the fade (setting the same value every block would keep the
        // smoother from ever counting as settled).
        let want: Float = shouldSound ? vcaGain : 0
        if !(audible.isSettled && audible.current == want) { audible.set(Double(want)) }
        postFaderSilent = false
        let usePan = !panBypassed
        if (!stereoPan || !usePan) && (pan.isSettled || !usePan) && fader.isSettled && audible.isSettled {
            // Nothing moving (almost every channel, almost always): whole-block vector maths.
            // Same result as the per-sample loops below, a fraction of the work.
            let preL = VectorOps.maxMagnitude(l, count: frames), preR = VectorOps.maxMagnitude(r, count: frames)
            if preL > telemetry.prePeakLeft { telemetry.prePeakLeft = preL }
            if preR > telemetry.prePeakRight { telemetry.prePeakRight = preR }
            let g = fader.current * audible.current
            tapGain = g
            tapGainRampUsed = false
            let (bL, bR) = usePan ? ChannelNode.balanceGains(pan.current) : (Float(1), Float(1))
            let gL = g * bL, gR = g * bR
            if (preL == 0 && preR == 0) || (gL == 0 && gR == 0) {
                // Silence in, or muted / faded out: silence out, and nothing to mix downstream.
                if preL != 0 || preR != 0 { left.clear(frames); right.clear(frames) }
                postFaderSilent = true
            } else {
                VectorOps.scale(l, by: gL, count: frames)
                VectorOps.scale(r, by: gR, count: frames)
                let pkL = VectorOps.maxMagnitude(l, count: frames), pkR = VectorOps.maxMagnitude(r, count: frames)
                if pkL > telemetry.peakLeft { telemetry.peakLeft = pkL }
                if pkR > telemetry.peakRight { telemetry.peakRight = pkR }
                let sl = VectorOps.sumOfSquares(l, count: frames), sr = VectorOps.sumOfSquares(r, count: frames)
                telemetry.sumSquares += sl + sr
                telemetry.sumSquaresLeft += sl
                telemetry.sumSquaresRight += sr
            }
            telemetry.sampleCount += 2 * frames
            telemetry.finishBlock()
            return
        }
        // Something moves: the gain is worked out per sample, in the native core
        // (Native/MixerStrip.cpp). Post-Fader sends read the same gains (kept only when one is
        // turned up), so they follow the fader exactly.
        let keep = faderTapNeeded
        tapGainRampUsed = keep
        // Stereo Pan: each input side panned on its own (constant power) and summed, so the image
        // keeps its width and moves as a whole. Balance: the law once per block while the pan
        // rests (almost always), every sample while it glides.
        let mode: Int32 = !usePan ? Int32(DAW_PAN_NONE) : stereoPan ? Int32(DAW_PAN_STEREO)
            : pan.isSettled ? Int32(DAW_PAN_BALANCE_REST) : Int32(DAW_PAN_BALANCE_MOVING)
        var f = fader.glide, a = audible.glide, p = pan.glide, w = stereoWidth.glide
        var meter = telemetry.stripMeter
        daw_strip_fader_pan(l, r, frames, mode, &f, &a, &p, &w, keep ? tapGainRamp.pointer : nil, &meter)
        fader.glide = f; audible.glide = a; pan.glide = p; stereoWidth.glide = w
        telemetry.stripMeter = meter
        telemetry.finishBlock()
    }

    /// Balance (stereo balancer): at the centre both sides play at 0 dB; turning toward a
    /// side keeps that side at 0 dB and fades the other along the sine/cosine curve. Never a boost,
    /// so panning a stereo track never makes it louder than it is in the middle.
    @inline(__always) static func balanceGains(_ p: Float) -> (Float, Float) {
        guard p != 0 else { return (1, 1) }
        let distance = min(abs(p), 1)
        let far = sinf((1 - distance) * 0.25 * .pi) * 1.41421356
        return p < 0 ? (1, far) : (far, 1)
    }

    /// Solo: a channel sounds when nothing is soloed, when it is on a soloed path (`solo`, worked
    /// out by Project.soloedChannels) or when it is the master. Call before the Pre Fader sends.
    @inline(__always) func setSoloMuted(_ soloActive: Bool) {
        soloMuted = soloActive && !solo && kind != .master
    }

    /// Immersive master: the master's fader × mute for every sample of the block into `g` (the
    /// immersive bus applies it to all its channels; the master's stereo pan and plug-ins don't run).
    @inline(__always) func masterGains(frames: Int, into g: UnsafeMutablePointer<Float>) {
        let want: Float = mute ? 0 : 1
        if !(audible.isSettled && audible.current == want) { audible.set(Double(want)) }
        if fader.isSettled && audible.isSettled {
            g.update(repeating: fader.current * audible.current, count: frames)
            return
        }
        for i in 0..<frames { g[i] = fader.step() * audible.step() }
    }

    /// Meters only: the buffers as they are (the immersive master's outputs 1-2) into the
    /// channel's telemetry, nothing changed.
    @inline(__always) func meterOnly(frames: Int) {
        let l = left.pointer, r = right.pointer
        let pkL = VectorOps.maxMagnitude(l, count: frames), pkR = VectorOps.maxMagnitude(r, count: frames)
        if pkL > telemetry.prePeakLeft { telemetry.prePeakLeft = pkL }
        if pkR > telemetry.prePeakRight { telemetry.prePeakRight = pkR }
        if pkL > telemetry.peakLeft { telemetry.peakLeft = pkL }
        if pkR > telemetry.peakRight { telemetry.peakRight = pkR }
        let sl = VectorOps.sumOfSquares(l, count: frames), sr = VectorOps.sumOfSquares(r, count: frames)
        telemetry.sumSquares += sl + sr
        telemetry.sumSquaresLeft += sl
        telemetry.sumSquaresRight += sr
        telemetry.sampleCount += 2 * frames
        telemetry.finishBlock()
        postFaderSilent = pkL == 0 && pkR == 0
    }

    @inline(__always) func mix(into target: ChannelNode, frames: Int) {
        if postFaderSilent { return }       // silence adds nothing
        VectorOps.add(left.pointer, into: target.left.pointer, count: frames)
        VectorOps.add(right.pointer, into: target.right.pointer, count: frames)
    }

    /// `mix(into:)` through a delay-compensation line (Model/DelayCompensation.swift). The line is
    /// fed every block, silence included, so it never plays back stale sound.
    @inline(__always) func mix(into target: ChannelNode, delay: CompensationDelay, scratch: CompensationScratch, frames: Int) {
        let sl = scratch.left.pointer, sr = scratch.right.pointer
        if delay.process(left.pointer, right.pointer, silent: postFaderSilent, into: sl, sr, frames: frames) {
            VectorOps.add(sl, into: target.left.pointer, count: frames)
            VectorOps.add(sr, into: target.right.pointer, count: frames)
        }
    }

    /// `send(into:index:)` through a delay-compensation line: the send's contribution is made in
    /// the scratch, delayed, then added to the aux.
    @inline(__always) func send(into target: ChannelNode, index k: Int, delay: CompensationDelay, scratch: CompensationScratch, frames: Int) {
        let sl = scratch.left.pointer, sr = scratch.right.pointer
        sl.update(repeating: 0, count: frames); sr.update(repeating: 0, count: frames)
        let active = sendIsActive(k)
        if active { send(intoLeft: sl, intoRight: sr, index: k, frames: frames) }
        if delay.process(sl, sr, silent: !active, into: sl, sr, frames: frames) {
            VectorOps.add(sl, into: target.left.pointer, count: frames)
            VectorOps.add(sr, into: target.right.pointer, count: frames)
        }
    }

    /// True when send `k` adds anything this block (turned up, or still fading).
    @inline(__always) func sendIsActive(_ k: Int) -> Bool { !(sends[k].isSettled && sends[k].current == 0) }

    /// Audio thread, after the inserts and before `renderFaderAndPan`: when a Post-Fader send is
    /// turned up, keep the post-insert signal so it can be sent at the fader's level, unpanned.
    @inline(__always) func keepFaderTap(frames: Int, sends list: [Int]) {
        var needed = false
        for k in list where sendMode[k] == .postFader && sendIsActive(k) { needed = true; break }
        faderTapNeeded = needed
        guard needed else { return }
        tapLeft.pointer.update(from: left.pointer, count: frames)
        tapRight.pointer.update(from: right.pointer, count: frames)
    }

    /// Adds send `k` into `target` from the point its mode taps. Pre Fader: call it after the
    /// inserts, before `renderFaderAndPan` (the buffers hold the post-insert signal). Post Fader
    /// and Post Pan: call it after `renderFaderAndPan` (Post Fader reads the kept tap times the
    /// fader gain; Post Pan reads the buffers, which are now faded and panned).
    @inline(__always) func send(into target: ChannelNode, index k: Int, frames: Int) {
        if !sendIsActive(k) { return }
        send(intoLeft: target.left.pointer, intoRight: target.right.pointer, index: k, frames: frames)
    }

    @inline(__always) private func send(intoLeft tl: UnsafeMutablePointer<Float>, intoRight tr: UnsafeMutablePointer<Float>, index k: Int, frames: Int) {
        switch sendMode[k] {
        case .preFader:
            addSend(intoLeft: tl, intoRight: tr, index: k, left: left.pointer, right: right.pointer, ramp: nil, scale: 1, frames: frames)
        case .postFader:
            guard faderTapNeeded else { return }
            addSend(intoLeft: tl, intoRight: tr, index: k, left: tapLeft.pointer, right: tapRight.pointer,
                    ramp: tapGainRampUsed ? UnsafePointer(tapGainRamp.pointer) : nil, scale: tapGain, frames: frames)
        case .postPan:
            if postFaderSilent && sends[k].isSettled { return }     // silence adds nothing
            addSend(intoLeft: tl, intoRight: tr, index: k, left: left.pointer, right: right.pointer, ramp: nil, scale: 1, frames: frames)
        }
    }

    @inline(__always) private func addSend(intoLeft tl: UnsafeMutablePointer<Float>, intoRight tr: UnsafeMutablePointer<Float>, index k: Int,
                                           left l: UnsafePointer<Float>, right r: UnsafePointer<Float>,
                                           ramp: UnsafePointer<Float>?, scale: Float, frames: Int) {
        // A muted channel sends nothing, in every mode, and neither does one
        // silenced by another channel's solo.
        let open: Float = mute || soloMuted ? 0 : 1
        if sends[k].isSettled && ramp == nil {
            // A send at rest: one vector multiply-add per side.
            let g = sends[k].current * open * scale
            if g == 0 { return }
            VectorOps.addScaled(l, gain: g, into: tl, count: frames)
            VectorOps.addScaled(r, gain: g, into: tr, count: frames)
            return
        }
        // Gliding, or following a moving fader: per sample in the native core.
        var level = sends[k].glide
        daw_send_add(l, r, tl, tr, frames, &level, open, ramp, scale)
        sends[k].glide = level
    }
}

/// A channel's aux sends: a level (smoothed) and a mode per aux, in memory the audio thread never
/// resizes or frees (ChannelNode.sendBank(forAuxes:) makes a bigger one when the auxes outgrow it).
final class SendBank {
    /// What a new channel starts with; any number of auxes beyond it grows the bank.
    static let minimumCapacity = 8
    let capacity: Int
    let levels: UnsafeMutablePointer<SmoothedValue>
    let modes: UnsafeMutablePointer<SendMode>

    init(capacity: Int) {
        self.capacity = max(1, capacity)
        levels = .allocate(capacity: self.capacity)
        levels.initialize(repeating: SmoothedValue(0), count: self.capacity)
        modes = .allocate(capacity: self.capacity)
        modes.initialize(repeating: .postPan, count: self.capacity)
    }

    deinit {
        levels.deinitialize(count: capacity); levels.deallocate()
        modes.deinitialize(count: capacity); modes.deallocate()
    }

    func configure(sampleRate: Double) {
        for k in 0..<capacity { levels[k].configure(smoothingSeconds: ControlGlide.seconds, sampleRate: sampleRate) }
    }
}

/// One connection's delay-compensation line (Model/DelayCompensation.swift): a fixed delay per
/// side, made on the main thread with the snapshot and reused by connection while its length holds.
final class CompensationDelay {
    let delay: Int
    private let l: SampleDelay
    private let r: SampleDelay
    /// Silent samples fed since the last sound: once the whole line is silent, silence costs nothing.
    private var quiet = Int.max / 2
    /// An undelayed MIDI take/audition can leave a previous mix in this fixed ring.
    /// The first delay frames after re-enabling it are invalid until overwritten.
    private var invalidFrames = 0

    init(delay: Int) {
        self.delay = max(0, delay)
        l = SampleDelay(delaySamples: self.delay)
        r = SampleDelay(delaySamples: self.delay)
    }

    /// Audio thread. Invalidate the delay when the live path bypasses it. On return to
    /// playback, writing delay frames replaces the old history; no clearing a large ring.
    @inline(__always) func discard() {
        quiet = Int.max / 2
        invalidFrames = delay
    }

    /// Audio thread. Delays (left, right) into (outL, outR) (they may be the same buffers).
    /// Returns false when the output is silence (nothing to add).
    @inline(__always) func process(_ inL: UnsafeMutablePointer<Float>, _ inR: UnsafeMutablePointer<Float>, silent: Bool,
                                   into outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, frames: Int) -> Bool {
        if silent {
            if quiet >= delay { return false }
            inL.update(repeating: 0, count: frames)       // only scratch or post-fader silence is ever passed as silent
            inR.update(repeating: 0, count: frames)
            quiet += frames
        } else {
            quiet = 0
        }
        l.process(input: inL, output: outL, frames: frames)
        r.process(input: inR, output: outR, frames: frames)
        if invalidFrames > 0 {
            let n = min(invalidFrames, frames)
            outL.update(repeating: 0, count: n)
            outR.update(repeating: 0, count: n)
            invalidFrames -= n
        }
        return true
    }
}

/// The snapshot's scratch for delayed connections (the mix stage runs on one thread).
final class CompensationScratch {
    let left: SampleBuffer
    let right: SampleBuffer
    init(maximumFrames: Int) {
        left = SampleBuffer(capacity: maximumFrames)
        right = SampleBuffer(capacity: maximumFrames)
    }
}

/// One channel and the rack it had when the snapshot was built. The node is shared between
/// snapshots (so its smoothers and meters carry on); the slot array belongs to the snapshot
/// (so a reorder on the main thread never changes an array the audio thread is reading).
/// The shape of an automation segment (the bend called a curve), shared by the lane
/// drawing, `AutomationLane.value(atBeat:)` and playback, so what you see is what plays.
///
/// Each segment is a quadratic bezier from its first point to the next. Its control point sits
/// on the diagonal through the segment's box: `curve` 0 puts it in the middle (a straight
/// line), +1 at the top-left corner (the value moves early, then settles: convex), -1 at the
/// bottom-right (it holds, then moves late: concave). Pure maths, no allocation (audio thread).
enum AutomationCurve {
    /// The control point, as fractions of the segment's time (x) and of its change in value (y).
    @inline(__always) static func control(_ curve: Double) -> (x: Double, y: Double) {
        let k = min(1, max(-1, curve.isFinite ? curve : 0))
        return (0.5 - 0.5 * k, 0.5 + 0.5 * k)
    }

    /// How far (0 … 1) the value has moved at `x` (0 … 1) of the way through the segment.
    @inline(__always) static func shaped(_ x: Double, _ curve: Double) -> Double {
        let x = min(1, max(0, x))
        let c = control(curve)
        // x(t) = 2(1 - t)t·cx + t²  →  (1 - 2cx)t² + 2cx·t - x = 0, the root in 0 … 1.
        let a = 1 - 2 * c.x
        let t: Double
        if abs(a) < 1e-9 { t = x } else { t = (-c.x + max(0, c.x * c.x + a * x).squareRoot()) / a }
        let u = min(1, max(0, t))
        return 2 * (1 - u) * u * c.y + u * u
    }

    /// The value between two points at `x` (0 … 1) of the way through the segment. `curve` is a
    /// bend (−1 … 1) or an S segment's code (`sCode`).
    @inline(__always) static func value(from a: Double, to b: Double, at x: Double, curve: Double) -> Double {
        a + (b - a) * (isS(curve) ? sShaped(x, curve - 2) : shaped(x, curve))
    }

    /// An S segment (eases out of its first point and into the next, steepest halfway): kept in
    /// the plan's one number per segment as 2 + its strength (0 … 1), never a bend's −1 … 1.
    @inline(__always) static func sCode(_ strength: Double) -> Double { 2 + min(1, abs(strength.isFinite ? strength : 0)) }
    @inline(__always) static func isS(_ curve: Double) -> Bool { curve >= 1.5 }

    /// How far (0 … 1) an S segment of `strength` (0 straight … 1 steepest) has moved at `x`:
    /// its first half bends away from the first point, its second half into the next, mirrored.
    @inline(__always) static func sShaped(_ x: Double, _ strength: Double) -> Double {
        let x = min(1, max(0, x)), a = min(1, abs(strength))
        return x < 0.5 ? 0.5 * shaped(2 * x, -a) : 0.5 + 0.5 * shaped(2 * x - 1, a)
    }

    /// The segment's handle: the curve's point halfway along the bezier (t = 0.5), as fractions
    /// of the segment's time and change. A straight segment's handle is its middle, an S
    /// segment's too (it passes through it).
    static func handle(_ curve: Double) -> (x: Double, y: Double) {
        if isS(curve) { return (0.5, 0.5) }
        let c = control(curve)
        return (0.25 + 0.5 * c.x, 0.25 + 0.5 * c.y)
    }

    /// A handle drag: the curve after the pointer moved `up` (in fractions of the lane's height,
    /// up positive) from where the drag started at `start`. Up bends the line upward on a
    /// rising or a falling segment alike; the result stays in -1 … 1.
    static func bent(start: Double, up: Double, rising: Bool) -> Double {
        min(1, max(-1, start + 2 * up * (rising ? 1 : -1)))
    }
}

/// A track's automation as the audio thread reads it: sorted beats, values and segment curves
/// per lane, with the node or slot to drive. Built on the main thread; `last` is audio-thread scratch.
final class AutomationPlan {
    enum Target { case fader, pan, send(Int), slot(SlotNode, ParameterID), dryWet(SlotNode), instrument(StockAutomatedInstrument, String)
        /// A hosted AUv3's parameter (instrument, Audio FX or MIDI FX) by address.
        case unit(AUv3Unit, UInt64)
        /// The 3D panner (immersive projects): the channel's `ImmersivePanNode`.
        case immersive(ImmersivePanNode, ImmersiveAxis)
        /// The channel's mixer-group VCA (dB; off at `floor` and below, or while the VCA is muted).
        case vca(floor: Double, muted: Bool) }

    /// A VCA lane's dB as the strip's VCA gain (the same law as the VCA fader, Model/MixGroups.swift).
    @inline(__always) static func vcaGain(_ decibels: Double, floor: Double, muted: Bool) -> Float {
        muted || decibels <= floor ? 0 : Float(Gain.linear(fromDecibels: decibels))
    }
    struct Lane {
        let target: Target
        let beats: [Double]
        let values: [Double]
        /// Each point's curve: the bend of the segment from it to the next (AutomationCurve).
        var curves: [Double] = []
        var last: Double = .nan
    }
    let lanes: [Lane]
    /// Each lane's last applied value. Front lanes (plug-ins, instruments) are applied by the
    /// thread rendering the track's front, which can be a render-ahead worker; fader, pan, send
    /// and 3D lanes by the audio thread with the strip. Kept outside `lanes` so the two never
    /// write the same storage.
    private let lastValues: UnsafeMutablePointer<Double>
    init(lanes: [Lane]) {
        self.lanes = lanes
        lastValues = .allocate(capacity: max(1, lanes.count))
        for i in lanes.indices { (lastValues + i).initialize(to: lanes[i].last) }
    }
    deinit { lastValues.deallocate() }

    /// Lane `i`'s value at `b` (NaN for a lane with no points): the base a modulated target
    /// rides on (Engine/ModulationPlan.swift). Reads only the lane's arrays.
    @inline(__always) func value(lane i: Int, at b: Double) -> Double {
        guard i >= 0 && i < lanes.count else { return .nan }
        return value(lanes[i], at: b)
    }

    @inline(__always) private func value(_ lane: Lane, at b: Double) -> Double {
        let beats = lane.beats, values = lane.values
        guard let first = beats.first else { return .nan }
        if b <= first { return values[0] }
        if b >= beats[beats.count - 1] { return values[values.count - 1] }
        var lo = 0, hi = beats.count - 1
        while hi - lo > 1 { let mid = (lo + hi) / 2; if beats[mid] <= b { lo = mid } else { hi = mid } }
        let t = (b - beats[lo]) / max(beats[hi] - beats[lo], 1e-9)
        let curve = lo < lane.curves.count ? lane.curves[lo] : 0
        return curve == 0 ? values[lo] + (values[hi] - values[lo]) * t
                          : AutomationCurve.value(from: values[lo], to: values[hi], at: t, curve: curve)
    }

    /// The thread rendering the track's front. Plug-in, Dry/Wet and instrument lanes at `beat`.
    @inline(__always) func applyFront(beat: Double) {
        for i in lanes.indices {
            switch lanes[i].target {
            case .slot(let s, let id): if let v = changed(i, beat) { s.processor.setParameter(id, value: v) }
            case .instrument(let inst, let id): if let v = changed(i, beat) { inst.setAutomatedValue(id, v) }
            case .unit(let u, let address): if let v = changed(i, beat) { u.setAutomatedParameter(address, v) }
            case .dryWet(let s): if let v = changed(i, beat) { s.dryWet.set(v) }
            case .fader, .pan, .send, .immersive, .vca: break
            }
        }
    }

    /// Audio thread, before the channel strip. Fader, pan, send and 3D lanes at `beat`.
    @inline(__always) func applyStrip(node: ChannelNode, beat: Double) {
        for i in lanes.indices {
            switch lanes[i].target {
            case .fader: if let v = changed(i, beat) { node.fader.set(Gain.linear(fromDecibels: v)) }
            case .pan: if let v = changed(i, beat) { node.pan.set(v) }
            case .send(let k): if let v = changed(i, beat), k >= 0 && k < node.sendCapacity { node.sends[k].set(v) }
            case .immersive(let pan, let axis): if let v = changed(i, beat) { pan.target.set(axis, v) }
            case .vca(let floor, let muted): if let v = changed(i, beat) { node.vcaGain = AutomationPlan.vcaGain(v, floor: floor, muted: muted) }
            case .slot, .instrument, .unit, .dryWet: break
            }
        }
    }

    /// Lane `i`'s value at `beat` when it moved since it was last applied.
    @inline(__always) private func changed(_ i: Int, _ beat: Double) -> Double? {
        let v = value(lanes[i], at: beat)
        guard !v.isNaN, v != lastValues[i] else { return nil }
        lastValues[i] = v
        return v
    }
}

extension ChannelNode {
    /// Audio thread. `events` through `stages` in slot order; returns the chain's output. AUv3
    /// stages keep their output in the unit until the next stage drains it; internal stages work
    /// on the scratch buffers (A / B in turn). What the last AUv3 stage left is drained into
    /// `drainInto` (the chain has consumed `events` by then, so it may be the same buffer). A unit
    /// that is not ready is skipped (events pass straight through it).
    @inline(__always) func runMidiStages(_ stages: ArraySlice<MidiStage>, events: UnsafePointer<AUv3Unit.MIDIEventBytes>, count: Int,
                                         block: StereoBlock, frames: Int, host: HostTiming,
                                         drainInto: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, drainCapacity: Int,
                                         scratch: RenderScratch) -> (UnsafePointer<AUv3Unit.MIDIEventBytes>, Int) {
        var midi = events, inCount = count
        var lastStage: AUv3Unit? = nil
        var usingA = false
        for stage in stages {
            switch stage {
            case .au(let unit):
                guard unit.isReadyForAudio else { continue }
                // Materialise the previous stage first, so a failed downstream AUv3
                // can pass the MIDI on instead of silently swallowing every note.
                var input = midi
                var inputCount = inCount
                if let previous = lastStage {
                    let dest = usingA ? scratch.midiB : scratch.midiA
                    var n = 0
                    previous.drainMIDIOutput { e in if n < ChannelNode.midiScratchCapacity { dest[n] = e; n += 1 } }
                    input = UnsafePointer(dest); inputCount = n
                    usingA.toggle()
                    lastStage = nil
                }
                unit.beginMIDIBlock()
                for i in 0..<inputCount {
                    let e = input[i]
                    unit.scheduleMIDI(event: e)
                }
                if unit.render(block, withInput: false) {
                    lastStage = unit
                    inCount = 0
                } else {
                    midi = input
                    inCount = inputCount
                }
            case .internal(let proc):
                let cap = ChannelNode.midiScratchCapacity
                var inPtr = midi, inN = inCount
                if let previous = lastStage {
                    // Materialise the unit's output so the processor can read it.
                    let dest = usingA ? scratch.midiB : scratch.midiA
                    var n = 0
                    previous.drainMIDIOutput { e in if n < cap { dest[n] = e; n += 1 } }
                    inPtr = UnsafePointer(dest); inN = n
                    usingA.toggle()
                    lastStage = nil
                }
                let out = usingA ? scratch.midiB : scratch.midiA
                let n = proc.process(frames: frames, host: host, input: inPtr, inputCount: inN, output: out, capacity: cap)
                midi = UnsafePointer(out); inCount = n
                usingA.toggle()
            }
        }
        if let previous = lastStage {
            var n = 0
            previous.drainMIDIOutput { e in if n < drainCapacity { drainInto[n] = e; n += 1 } }
            midi = UnsafePointer(drainInto); inCount = n
        }
        return (midi, inCount)
    }
}

/// One green slot as the audio thread sees it.
enum MidiStage {
    case au(AUv3Unit)
    case `internal`(MidiProcessor)
}

/// Plug-in delay compensation (Model/DelayCompensation.swift): a channel's own latency.
extension ChannelEntry {
    /// Main thread: the instrument's latency (an AUv3 or built-in one); 0 without one, and on a
    /// frozen or switched-off track (it has none loaded).
    var sourceLatency: Int { max(0, instrument?.latencySamples ?? stockInstrument?.latencySamples ?? 0) }
    /// Main thread: the latency of the slots in front of position `end` (processing order).
    func slotLatency(before end: Int) -> Int {
        slots.prefix(max(0, end)).reduce(0) { $0 + ($1?.latencySamples ?? 0) }
    }
    /// Main thread: instrument and every plug-in, as the snapshot plays them.
    var latency: Int { sourceLatency + slotLatency(before: slots.count) }
}

struct ChannelEntry {
    let node: ChannelNode
    /// Blue slots (audio inserts).
    let slots: [SlotNode?]
    /// Green slots (MIDI processors) in order, bypassed ones left out.
    let midiStages: [MidiStage]
    /// Record MIDI to Track Here: how many of `midiStages` come before the record point (0 = the
    /// track records at its input, before every MIDI FX).
    var midiRecordStages = 0
    /// The instrument, when the track has an AUv3 one.
    let instrument: AUv3Unit?
    /// The instrument, when the track has a built-in one (MS26, Q-Sampler).
    let stockInstrument: StockInstrument?
    /// The MIDI player (MIDI tracks): plays the track's regions in time with the DAW,
    /// remaps live keys through Scale Lock and records them.
    /// Audio tracks: monitoring (I on, or AUTO and armed), so the device input plays through
    /// this track (Model/InputMonitoring.swift).
    let inputMonitor: Bool
    /// Its Input (`InputChannels.rawValue`): Input 1-2, or Input 1 / Input 2 heard in both sides.
    var inputSide = 0
    /// READ / LATCH automation for this track (nil when OFF or there are no lanes).
    let automation: AutomationPlan?
    /// The track's modulation routes (Engine/ModulationPlan.swift); nil when it has none.
    var modulation: ModulationPlan? = nil
    let player: MidiTrackPlayer?
    /// This snapshot's events for the player (immutable; built on the main thread).
    let plan: MidiPlan?
    /// Sounds the track when it has no instrument loaded (labelled PREVIEW SYNTH).
    let preview: PreviewSynth?
    /// The track's regions on the timeline, sorted by start, in frames at the snapshot's tempo.
    /// Empty on a MIDI track means "the roll plays from the song start" (no regions placed yet).
    let regions: [RegionPlay]
    /// Freeze: `regions` holds the track's render (already through its trim, console and
    /// plug-ins), so the rack stage is skipped. Fader, pan, sends and automation still run.
    var frozen = false
    /// Commit Through This Effect: `regions` is a render that already holds the trim, the
    /// console and the Audio FX up to the commit point (`slots` keeps only the later ones), so
    /// the trim and console are skipped.
    var stripInRender = false
    /// Track On/Off (Model/TrackPower.swift): the track is switched off. Nothing of it runs: its
    /// buffers are cleared, and its fader, sends and output are skipped (the meter falls to rest).
    var off = false
    /// Internal MIDI In (Model/InternalMIDI.swift): the index in `tracks` of the track whose MIDI
    /// out this one plays (−1 = the keyboards).
    var midiSource = -1
    /// MIDI Out Channel: 1–16, 0 = All (each message keeps its channel).
    var midiOutChannel: UInt8 = 0
    /// Non-sampler pitched instruments: the final MIDI interval, not a recording edit.
    var masterPitchSemitones = 0
    /// Tracks that take their MIDI from this one, directly or down a chain: keys played while one
    /// of them is the MIDI input target come in here, at the start of the chain.
    var keyboardAliases: [UUID] = []
    /// Sidechain (Engine/Sidechain.swift): where this channel keeps its post-insert signal for the
    /// slots that key from it (nil = nobody does), and each slot's key, parallel to `slots`
    /// (empty = no slot here takes one).
    var keyTap: SidechainTap? = nil
    var keyFeeds: [SidechainFeed?] = []
    /// The separately routed audio input of an AUv3 instrument, before the FX rack.
    var instrumentKey: SidechainFeed? = nil
    /// Modulation's SIDECHAIN keys: the channels (tracks then auxes, as `SidechainFeed.sourceIndex`)
    /// this channel's modulators hear, so it renders after them.
    var modKeySources: [Int] = []
    /// Hosted AUv3 music effects among `slots` (audio effects that also take MIDI: gates, vocoders,
    /// synced choppers). They get the track's MIDI for the block, as its instrument does.
    var musicEffects: [AUv3Unit] = []
    /// Stock plug-ins among `slots` that listen to the track's notes (PULSE's MIDI trigger).
    var noteEffects: [NoteListeningProcessor] = []
    /// An OPTICAL sits among `slots`: it shares control with its SIDECHAIN BUS peers block by block
    /// (Engine/Kit/OpticalLink.swift), so the track always renders live, never ahead.
    var linksControl = false
    /// Plug-in delay compensation (Model/DelayCompensation.swift): the delay on this channel's
    /// output, and on each send (empty = none delayed).
    var compOutput: CompensationDelay? = nil
    var compSends: [CompensationDelay?] = []
    /// The node's send bank for this snapshot (nil = the one it has). Adopted before the first block.
    var sendBank: SendBank? = nil
    /// The auxes this channel sends to (turned up, given a send slot or automated); nil = every
    /// aux (a hand-built graph). Sends that are off cost nothing, however many auxes there are.
    var sendBuses: [Int]? = nil
    /// A live track: excluded from render-ahead, with the original capture behavior for
    /// internal sources. External keys use their heard-mix clock even on ordinary tracks.
    var liveShift = false
    /// Prebuilt MIDI compensation lines may be bypassed during a take/key audition, but
    /// written playback when Space is pressed must remain aligned even on the selected track.
    var midiLiveTiming = false
    var hasWrittenPlayback = false
    /// A built-in instrument's extra outputs (OUT 2 …): after the track's strip
    /// each routed output is added into its aux (a multi-output instrument: those sounds skip the
    /// track's plug-ins, fader and pan, and play through the aux's own).
    struct AuxOut: Equatable {
        let output: Int
        let bus: Int
    }
    var multiOut: StockMultiOutput? = nil
    /// Render-ahead (Engine/RenderAhead.swift): the track's ahead buffer, when the engine lets it
    /// render ahead (nil for a monitored or record-armed track).
    var ahead: AheadTrack? = nil
    var multiOutBuses: [AuxOut] = []
    /// Route Effects Rack before Audio FX: bumped each time this channel's rack order is swapped.
    /// With it, the order the node played until now (`fadeFromSlots`, `fadeFromKeys`; same
    /// SlotNodes as `slots`), which plays on while it fades out (ChannelNode.renderRack(entry:)).
    var orderFlip = 0
    var fadeFromSlots: [SlotNode?] = []
    var fadeFromKeys: [SidechainFeed?] = []

    var loadedSlots: [SlotNode] { slots.compactMap { $0 } }
}

/// Everything the audio thread needs for one block. Immutable structure; mutable node state.
final class GraphSnapshot {
    let generation: Int
    let tracks: [ChannelEntry]
    let buses: [ChannelEntry]       // the auxes (up to eight): send k plays into aux k
    let master: ChannelEntry
    /// The Audio FX insert replaces the legacy post-master monitor stage when both are enabled.
    let masterHasSpaces: Bool
    let maximumFrames: Int
    /// Routing (Model/TrackRouting.swift, Model/TrackStacks.swift), one entry per channel over
    /// tracks then buses (index i < tracks.count is a track, else bus i − tracks.count): where
    /// its output goes (a channel index, -1 = the master, -2 = nowhere), the render order
    /// (everything before what it feeds), and which channels are stack mains (no source: their
    /// input is the sum of what plays into them). `position[i]` is i's place in the order; a
    /// send only reaches a bus that renders later.
    let trackTargets: [Int]
    let renderOrder: [Int]
    let stackMains: [Bool]
    let position: [Int]
    /// Tracks, buses, then the master. Built once here: the audio thread walks it every block
    /// (telemetry) and must never allocate an array to do it.
    let allEntries: [ChannelEntry]
    /// Some track monitors its input (the engine then runs the monitoring gate and the feedback
    /// detector; otherwise neither costs anything).
    let anyInputMonitor: Bool
    /// The device input's key tap, when some slot keys from the input (the engine fills it
    /// before every block; nil = nobody listens, nothing is copied).
    let inputKey: SidechainTap?
    /// Main thread lookups (the engine reuses nodes by ID when it builds the next snapshot; faces
    /// find their module). Dictionaries, so building a 100-track graph isn't 100 × 100 searches.
    private let channelsByID: [UUID: ChannelNode]
    private let slotsByID: [UUID: SlotNode]
    /// Multi-core rendering (Engine/RenderWorkers.swift): the tracks whose front (automation,
    /// source, plug-ins) can run on any core, one task each. Every track but a stack main (its
    /// input is what its subtracks mix into it). Likely-heaviest first, so a big instrument or
    /// a full rack starts early and the block doesn't end waiting on it.
    let parallelTracks: [Int]
    /// Immersive projects (Engine/ImmersiveBus.swift): the channels placed in the room and the
    /// immersive master. nil = a stereo mix.
    let immersive: ImmersiveGraph?
    /// Internal MIDI In (Model/InternalMIDI.swift): the tracks that play another track's MIDI,
    /// every source before its receivers. Their fronts run after every other track's (a receiver
    /// reads its source's `midiOut` from the same block, so there is no extra latency).
    let midiChain: [Int]
    /// Per track: the checked Internal MIDI In source (−1 = none).
    let midiSources: [Int]
    /// The tracks whose fronts run after every other track's, sources first: Internal MIDI In
    /// receivers and tracks with a slot keyed by another track (Engine/Sidechain.swift).
    let lateTracks: [Int]
    /// Per channel (tracks then auxes): the auxes its sends play into (valid indexes only).
    let sendLists: [[Int]]
    /// Audio thread: the channels' send banks were taken over (before the first block).
    private var banksAdopted = false
    /// Scratch for the delay-compensated connections.
    let compScratch: CompensationScratch
    /// Scratch for the thread that calls `render` (render workers bring their own).
    let scratch: RenderScratch
    /// Render-ahead (Engine/RenderAhead.swift): its workers, and the tracks they may render ahead
    /// (every track with an ahead buffer except a stack main, an Internal MIDI or sidechain
    /// source or receiver, and a multi-output instrument: those must render in the block).
    unowned(unsafe) let renderAhead: AheadRenderer?
    let aheadTracks: [Int]
    /// The same, per track index.
    let aheadFlags: [Bool]

    init(generation: Int, tracks: [ChannelEntry], buses: [ChannelEntry], master: ChannelEntry, maximumFrames: Int,
         trackTargets: [Int] = [], renderOrder: [Int] = [], stackMains: [Bool] = [], immersive: ImmersiveGraph? = nil,
         renderAhead: AheadRenderer? = nil) {
        self.generation = generation
        self.renderAhead = renderAhead
        self.tracks = tracks
        self.buses = buses
        self.master = master
        self.maximumFrames = maximumFrames
        compScratch = CompensationScratch(maximumFrames: maximumFrames)
        scratch = RenderScratch(maximumFrames: maximumFrames)
        // Anything that doesn't match the channel list (or would play into something already
        // rendered) falls back to "every track, then every bus, to the master", so a bad table
        // can never index out of range or loop on the audio thread.
        let nt = tracks.count
        let n = nt + buses.count
        var valid = trackTargets.count == n && stackMains.count == n && renderOrder.count == n
            && Set(renderOrder) == Set(0..<n) && trackTargets.allSatisfy { $0 >= -2 && $0 < n }
            && trackTargets.indices.allSatisfy { trackTargets[$0] < 0 || trackTargets[$0] >= nt || stackMains[trackTargets[$0]] }
            && stackMains.indices.allSatisfy { $0 < nt || !stackMains[$0] }
        var pos = Array(0..<n)
        if valid {
            for (k, i) in renderOrder.enumerated() { pos[i] = k }
            valid = trackTargets.indices.allSatisfy { trackTargets[$0] < 0 || pos[trackTargets[$0]] > pos[$0] }
        }
        self.trackTargets = valid ? trackTargets : Array(repeating: -1, count: n)
        self.renderOrder = valid ? renderOrder : Array(0..<n)
        self.stackMains = valid ? stackMains : (0..<n).map { _ in false }
        self.position = valid ? pos : Array(0..<n)
        // The immersive wiring must match the channel list, or the snapshot plays in stereo.
        if let immersive, immersive.pans.count == n, immersive.objectIndex.count == n {
            self.immersive = immersive
        } else {
            self.immersive = nil
        }
        let all = tracks + buses + [master]
        allEntries = all
        masterHasSpaces = master.slots.contains {
            $0?.processor.typeID == SpacesRoom.effectTypeID
        }
        let auxCount = buses.count
        sendLists = (tracks + buses).map { e in
            let room = min(auxCount, e.sendBank?.capacity ?? e.node.sendCapacity)
            return (e.sendBuses ?? Array(0..<room)).filter { $0 >= 0 && $0 < room }
        }
        anyInputMonitor = tracks.contains { $0.inputMonitor }
        var inputKey: SidechainTap? = nil
        for e in all {
            for case let f? in e.keyFeeds where f.inputSide >= 0 { inputKey = f.tap }
            if let f = e.instrumentKey, f.inputSide >= 0 { inputKey = f.tap }
        }
        self.inputKey = inputKey
        var channels: [UUID: ChannelNode] = [master.node.id: master.node]
        var slots: [UUID: SlotNode] = [:]
        for e in all {
            if channels[e.node.id] == nil { channels[e.node.id] = e.node }
            for s in e.slots { if let s, slots[s.instanceID] == nil { slots[s.instanceID] = s } }
        }
        channelsByID = channels
        slotsByID = slots
        let mains = self.stackMains
        func cost(_ e: ChannelEntry) -> Int {
            if e.off { return 0 }
            return (e.frozen ? 0 : e.slots.reduce(0) { $0 + ($1 == nil ? 0 : 2) })
                + (e.instrument != nil || e.stockInstrument != nil ? 4 : 0) + (e.midiStages.isEmpty ? 0 : 1) + 1
        }
        let costs = tracks.map(cost)
        // A bad source (out of range, a stack main, a loop) plays from the keyboards instead.
        var src = tracks.indices.map { i -> Int in
            let s = tracks[i].midiSource
            return s >= 0 && s < nt && s != i && !mains[s] && !mains[i] && tracks[s].player != nil && tracks[i].player != nil ? s : -1
        }
        for i in src.indices where src[i] >= 0 && InternalMIDI.reaches(from: src[i], to: i, src) { src[i] = -1 }
        midiSources = src
        midiChain = InternalMIDI.chainOrder(src)
        // Late tracks: MIDI receivers and sidechain receivers keyed by tracks, every source first.
        var deps = src.map { $0 >= 0 ? [$0] : [] }
        for i in tracks.indices {
            for case let feed? in tracks[i].keyFeeds where feed.sourceIndex >= 0 && feed.sourceIndex < nt && feed.sourceIndex != i {
                deps[i].append(feed.sourceIndex)
            }
            if let f = tracks[i].instrumentKey, f.sourceIndex >= 0, f.sourceIndex < nt, f.sourceIndex != i {
                deps[i].append(f.sourceIndex)
            }
            for k in tracks[i].modKeySources where k >= 0 && k < nt && k != i { deps[i].append(k) }
        }
        lateTracks = SidechainOrder.lateTracks(deps: deps, excluded: mains)
        let chained = Set(lateTracks)
        parallelTracks = tracks.indices.filter { !mains[$0] && !chained.contains($0) }.sorted { costs[$0] != costs[$1] ? costs[$0] > costs[$1] : $0 < $1 }
        let sources = Set(src.filter { $0 >= 0 })
        aheadTracks = parallelTracks.filter { i in
            let t = tracks[i]
            return t.ahead != nil && !sources.contains(i) && t.keyTap == nil && t.multiOut == nil && !t.inputMonitor && !t.liveShift
                && t.keyFeeds.allSatisfy { $0 == nil } && t.instrumentKey == nil && t.modKeySources.isEmpty && !t.linksControl
        }
        var flags = [Bool](repeating: false, count: nt)
        for i in aheadTracks { flags[i] = true }
        aheadFlags = flags
    }

    func channel(_ id: UUID) -> ChannelNode? { channelsByID[id] }

    /// Any core (RenderWorkers). Task `task` of a block: one track's front.
    /// `scratch`: the worker's own (nil = the snapshot's, for the thread that calls `render`).
    @inline(__always) func renderTrackFront(task: Int, _ a: TrackBlockArgs, scratch: RenderScratch? = nil) {
        renderFront(parallelTracks[task], a, scratch: scratch ?? self.scratch)
    }

    /// One track's front for the block: served from its render-ahead buffer when it has one
    /// ready (Engine/RenderAhead.swift), otherwise rendered here, then offered to the ahead
    /// workers when it may render ahead.
    @inline(__always) private func renderFront(_ ti: Int, _ a: TrackBlockArgs, scratch: RenderScratch) {
        let started = DSPClock.now()
        let t = tracks[ti]
        let n = t.node
        defer { n.telemetry.addDSP(DSPClock.now() &- started) }
        if t.off {
            // Switched off: no MIDI out for tracks that take this one's, and its buffers are
            // cleared once (nothing mixes them on; a sidechain key from it hears silence). After
            // that a block costs nothing.
            n.midiOutCount = 0
            if !n.offSilenced {
                n.left.clear(n.left.capacity); n.right.clear(n.right.capacity)
                n.masterPitchMIDI?.reset()
                n.offSilenced = true
            }
            if let tap = t.keyTap { tap.capture(n.left.pointer, n.right.pointer, frames: a.frames) }
            t.ahead?.release()
            n.applyFrontChanges()       // kept current (and the queue empty) while it is off
            return
        }
        n.offSilenced = false
        guard let ahead = t.ahead, aheadFlags[ti] else {
            _ = n.frontChanges.takeLiveRequest()   // live anyway: nothing to take back
            t.ahead?.release()
            renderFrontBody(ti, a, scratch: scratch)
            return
        }
        let target = a.midiTarget.map { $0 == n.id || t.keyboardAliases.contains($0) } ?? false
        let wanted = a.aheadOn && a.playing && !target
        // A knob, switch or trim on this track moved: heard in this block, never late.
        let control = n.frontChanges.takeLiveRequest()
        if control { ahead.holdLive(frames: Int(a.host.sampleRate * AheadTrack.liveHoldSeconds)) }
        let served = ahead.serve(into: n.left.pointer, n.right.pointer, args: a, wanted: wanted,
                                 liveNotes: target && a.midiCount > 0, control: control)
        n.telemetry.dspTicks &+= ahead.takeWorkerTicks()
        if served < a.frames {
            // The rest of the block (all of it, unless the ahead buffer ran short part way) here:
            // first the source frames already made ahead (after a control change), then live.
            var at = served
            while at < a.frames {
                let rest = a.advanced(by: at)
                n.renderFront(into: n.left.pointer + at, n.right.pointer + at)
                let replayed = ahead.replaySource(into: n.left.pointer + at, n.right.pointer + at, args: rest)
                if replayed > 0 {
                    var part = rest
                    part.frames = replayed
                    renderFrontBody(ti, part, scratch: scratch, replayed: true)
                    at += replayed
                } else {
                    renderFrontBody(ti, rest, scratch: scratch)
                    at = a.frames
                }
            }
            n.renderFrontHome()
            if served == 0 { ahead.blendHandBack(n.left.pointer, n.right.pointer, frames: a.frames) }
        }
        if wanted, let r = renderAhead { ahead.offerHandoff(after: a, renderer: r) }
    }

    /// A render-ahead worker: `frames` of track `ti`'s front from `a`, into its chunk buffers
    /// (already set with `ChannelNode.renderFront(into:)`), and its source before the plug-ins
    /// into `sourceL` / `sourceR` (replayed after a control change: Engine/RenderAhead.swift).
    func renderFrontAhead(_ ti: Int, _ a: TrackBlockArgs, scratch: RenderScratch,
                          sourceL: UnsafeMutablePointer<Float>, sourceR: UnsafeMutablePointer<Float>) {
        renderFrontBody(ti, a, scratch: scratch, sourceTap: (sourceL, sourceR))
    }

    /// The track's own part of a block, everything before it meets another channel: its
    /// waiting front changes, automation of its plug-ins, its source (a stack main's input is
    /// already mixed in), the capture taps and its plug-ins. Touches only this track's node,
    /// entry and slots, and writes where the node's front points. `replayed`: the front already
    /// holds the source (made ahead), so the instrument or regions don't run again over these
    /// frames. `sourceTap`: the source is copied there before the plug-ins (render-ahead).
    @inline(__always) private func renderFrontBody(_ ti: Int, _ a: TrackBlockArgs, scratch: RenderScratch, replayed: Bool = false,
                                                   sourceTap: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>)? = nil) {
        let t = tracks[ti]
        let n = t.node
        let frames = a.frames
        n.applyFrontChanges()
        if a.playing, let auto = t.automation { auto.applyFront(beat: a.host.beat) }
        if replayed {
            n.midiOutCount = 0          // its notes were played when the source ran ahead
        } else if !stackMains[ti] {
            let source = midiSources[ti]
            var forThis = false
            if let target = a.midiTarget, source < 0 {
                forThis = target == n.id || t.keyboardAliases.contains(target)
            }
            // The selected/armed keyboard target can use normal compensated audio
            // playback. It still records against the mix the performer hears.
            let host = a.host.captureTiming(livePath: t.liveShift, externalInput: forThis)
            n.renderSource(entry: t, frames: frames, playing: a.playing, host: host, positionFrames: a.positionFrames,
                           midi: a.midi, midiCount: a.midiCount, midiIsForThisTrack: forThis,
                           inputL: a.inputL, inputR: a.inputR, monitorInput: a.monitorInput,
                           midiSource: source >= 0 ? tracks[source].node : nil, scratch: scratch)
        }
        if let (sl, sr) = sourceTap {
            sl.update(from: n.frontL, count: frames)
            sr.update(from: n.frontR, count: frames)
        }
        // Modulation: after the source (its notes and level are known), before the plug-ins.
        if let mod = t.modulation {
            mod.runFront(node: n, frames: frames, host: a.host, playing: a.playing, automation: a.playing ? t.automation : nil)
        }
        // Music effects hear the same MIDI the instrument played this block (MIDI tracks).
        if !t.musicEffects.isEmpty && !t.frozen && n.midiOutCount > 0 {
            for u in t.musicEffects {
                for i in 0..<n.midiOutCount {
                    let e = n.midiOut[i]
                    u.scheduleMIDI(event: e)
                }
            }
        }
        if !t.noteEffects.isEmpty && !t.frozen && n.midiOutCount > 0 {
            for p in t.noteEffects {
                for i in 0..<n.midiOutCount {
                    let e = n.midiOut[i]
                    if e.b0 & 0xF0 == 0x90 && e.b2 > 0 { p.noteOn(sampleOffset: Int(e.sampleOffset), note: e.b1, velocity: e.b2) }
                }
            }
        }
        if let c = a.capture, c.channelID == n.id, c.preRack, !c.postFader {
            c.left.update(from: n.left.pointer, count: frames); c.right.update(from: n.right.pointer, count: frames)
        }
        if let c = a.capture, c.channelID == n.id, c.throughSlot >= 0 {
            // Commit Through: the render stops after the commit point's plug-in.
            n.renderRack(slots: t.slots, keys: t.keyFeeds, frames: frames, scratch: scratch, tapAfter: c.throughSlot, tapL: c.left, tapR: c.right)
        } else if !t.frozen {
            n.renderRack(entry: t, frames: frames, scratch: scratch, strip: !t.stripInRender)
        }
        // Sidechain: the post-insert signal, for the slots that key from this track.
        if let tap = t.keyTap { tap.capture(n.left.pointer, n.right.pointer, frames: frames) }
        if let c = a.capture, c.channelID == n.id, !c.preRack, !c.postFader, c.throughSlot < 0 {
            c.left.update(from: n.left.pointer, count: frames); c.right.update(from: n.right.pointer, count: frames)
        }
    }

    func slot(_ instanceID: UUID) -> SlotNode? { slotsByID[instanceID] }

    /// Main thread: how late a channel's captured sound comes out, as this snapshot plays it:
    /// its instrument, then (unless `preRack`) its plug-ins. `through` ≥ 0 (Commit Through):
    /// only the plug-ins up to that position.
    func captureLatency(of channelID: UUID, preRack: Bool, through: Int = -1) -> Int {
        guard let e = allEntries.first(where: { $0.node.id == channelID }) else { return 0 }
        if preRack { return e.sourceLatency }
        return e.sourceLatency + e.slotLatency(before: through >= 0 ? through + 1 : e.slots.count)
    }

    /// Send `k` of channel entry `t` (a track or an aux), through its compensation delay when it has one.
    @inline(__always) private func sendOut(_ t: ChannelEntry, _ k: Int, _ frames: Int, bypassCompensation: Bool) {
        if !bypassCompensation, k < t.compSends.count, let d = t.compSends[k] {
            t.node.send(into: buses[k].node, index: k, delay: d, scratch: compScratch, frames: frames)
        } else {
            t.node.send(into: buses[k].node, index: k, frames: frames)
        }
    }

    /// The channel's post-fader signal as it should reach the room (immersive placement): delayed
    /// into the scratch when the channel is compensated, its own buffers otherwise.
    @inline(__always) private func compensated(_ e: ChannelEntry, frames: Int, bypassCompensation: Bool) -> (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>) {
        guard !bypassCompensation, let d = e.compOutput else { return (e.node.left.pointer, e.node.right.pointer) }
        let sl = compScratch.left.pointer, sr = compScratch.right.pointer
        if !d.process(e.node.left.pointer, e.node.right.pointer, silent: e.node.postFaderSilent, into: sl, sr, frames: frames) {
            sl.update(repeating: 0, count: frames); sr.update(repeating: 0, count: frames)
        }
        return (sl, sr)
    }

    /// The channel strip after the inserts, the same for a track and an aux: Pre
    /// Fader sends, fader + mute/solo, Post Fader tap, pan, the output (or the room, immersive),
    /// then Post Fader and Post Pan sends. A send only reaches an aux that renders later.
    @inline(__always) private func renderStripTail(_ e: ChannelEntry, at ci: Int, frames: Int, soloActive: Bool, master m: ChannelNode,
                                                   bypassCompensation: Bool = false) {
        // The live path must not leave old samples in the prebuilt playback delay.
        // Invalidation is O(1) and the lines prime with silence on ordinary playback.
        if bypassCompensation {
            e.compOutput?.discard()
            for d in e.compSends { d?.discard() }
        }
        let n = e.node
        let nt = tracks.count
        let target = trackTargets[ci]
        let list = sendLists[ci]
        let here = position[ci]
        n.setSoloMuted(soloActive)
        for k in list where n.sendMode[k] == .preFader && position[nt + k] > here { sendOut(e, k, frames, bypassCompensation: bypassCompensation) }
        n.keepFaderTap(frames: frames, sends: list)
        // Immersive: a channel that plays into the master is placed in the room instead.
        let placed = target == -1 ? immersive?.pans[ci] : nil
        n.panBypassed = placed != nil
        n.renderFaderAndPan(frames: frames, soloActive: soloActive)
        if let placed, let imm = immersive {
            let (pl, pr) = compensated(e, frames: frames, bypassCompensation: bypassCompensation)
            imm.bus.place(placed, objectIndex: imm.objectIndex[ci], left: pl, right: pr,
                          frames: frames, silent: n.postFaderSilent && (bypassCompensation || e.compOutput == nil))
        } else if target != -2 {
            let into = target == -1 ? m : (target < nt ? tracks[target].node : buses[target - nt].node)
            if !bypassCompensation, let d = e.compOutput { n.mix(into: into, delay: d, scratch: compScratch, frames: frames) } else { n.mix(into: into, frames: frames) }
        }
        for k in list where n.sendMode[k] != .preFader && position[nt + k] > here { sendOut(e, k, frames, bypassCompensation: bypassCompensation) }
    }

    /// Audio thread. One block, end to end. `midi` holds this block's incoming MIDI events,
    /// routed to the track whose ID is `midiTarget`. `capture` (offline renders only: Freeze,
    /// Bounce in Place, Join) copies one track's sound out, before or after its plug-ins.
    func render(frames: Int, playing: Bool, host: HostTiming, positionFrames: Int64, monitorLevel: inout SmoothedValue,
                midi: UnsafePointer<AUv3Unit.MIDIEventBytes>, midiCount: Int, midiTarget: UUID?,
                inputL: UnsafePointer<Float>, inputR: UnsafePointer<Float>,
                outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>, capture: CaptureTap? = nil,
                monoMonitor: Bool = false, monitorInput: Bool = true, workers: RenderWorkers? = nil, aheadOn: Bool = false) {
        if !banksAdopted {
            // A project that outgrew a channel's send bank brings a bigger one (ChannelNode.sendBank).
            for e in allEntries { if let b = e.sendBank { e.node.adopt(b) } }
            banksAdopted = true
        }
        let args = TrackBlockArgs(frames: frames, playing: playing, host: host, positionFrames: positionFrames,
                                  midi: midi, midiCount: midiCount, midiTarget: midiTarget, inputL: inputL, inputR: inputR,
                                  capture: capture, monitorInput: monitorInput,
                                  aheadOn: aheadOn && capture == nil && renderAhead != nil)
        // Render-ahead: the workers top up every track rendering ahead while this block renders.
        if args.aheadOn && playing && !aheadTracks.isEmpty, let r = renderAhead { r.beginBlock(tracks: aheadTracks.count) }
        // Every track's front on all cores at once (or none: then each runs in the loop below).
        var frontsDone = workers?.run(self, args, count: parallelTracks.count) ?? false
        // Internal MIDI In and sidechain receivers: after everything else, sources first. Without
        // workers the other fronts run here first too (a front only touches its own track, so
        // running it early changes nothing), so every source has its MIDI out / key ready.
        if !lateTracks.isEmpty {
            if !frontsDone { for ti in parallelTracks { renderFront(ti, args, scratch: scratch) } }
            frontsDone = true
            for ti in lateTracks { renderFront(ti, args, scratch: scratch) }
        }
        var soloActive = false
        for t in tracks where t.node.solo { soloActive = true; break }
        for b in buses where b.node.solo { soloActive = true; break }

        let m = master.node
        m.left.clear(frames)
        m.right.clear(frames)
        let imm = immersive
        imm?.bus.begin(frames: frames, sampleRate: host.sampleRate, playing: playing)
        for b in buses {
            b.node.left.clear(frames)
            b.node.right.clear(frames)
        }
        // Stack mains sum their subtracks, which render first and mix in.
        for i in tracks.indices where stackMains[i] {
            tracks[i].node.left.clear(frames)
            tracks[i].node.right.clear(frames)
        }

        let nt = tracks.count
        for ci in renderOrder {
            if ci >= nt {
                // An aux: what was sent / routed to it, its rack, then the same strip as a track.
                // Its automation and modulation run as a track's do: plug-ins before the rack
                // (the modulation's FOLLOWER hears what arrived), volume, pan and sends after.
                let b = buses[ci - nt]
                let busStarted = DSPClock.now()
                b.node.applyFrontChanges()
                if playing, let auto = b.automation { auto.applyFront(beat: host.beat) }
                if let mod = b.modulation { mod.runFront(node: b.node, frames: frames, host: host, playing: playing, automation: playing ? b.automation : nil) }
                b.node.renderRack(entry: b, frames: frames, scratch: scratch)
                if let tap = b.keyTap { tap.capture(b.node.left.pointer, b.node.right.pointer, frames: frames) }
                if playing, let auto = b.automation { auto.applyStrip(node: b.node, beat: host.beat) }
                if let mod = b.modulation { mod.applyStrip(node: b.node) }
                renderStripTail(b, at: ci, frames: frames, soloActive: soloActive, master: m)
                b.node.telemetry.addDSP(DSPClock.now() &- busStarted)
                continue
            }
            let t = tracks[ci]
            if !(frontsDone && !stackMains[ci]) { renderFront(ci, args, scratch: scratch) }
            // Switched off: no fader, sends or output (its meter reads nothing, so it rests at
            // the floor). A switched-off stack's subtracks are all off, so its main has nothing in it.
            if t.off { continue }
            if playing, let auto = t.automation { auto.applyStrip(node: t.node, beat: host.beat) }
            if let mod = t.modulation { mod.applyStrip(node: t.node) }
            // The channel strip's order: Audio FX inserts (above), then the strip.
            let directMIDI = MIDILiveTiming.bypassCompensation(livePath: t.midiLiveTiming, playing: playing,
                                                               recording: host.recording, hasWrittenPlayback: t.hasWrittenPlayback)
            renderStripTail(t, at: ci, frames: frames, soloActive: soloActive, master: m, bypassCompensation: directMIDI)
            if let c = capture, c.postFader, c.channelID == t.node.id {
                // Bounce in Place with volume / pan: what the strip sends on, faded and panned.
                if t.node.postFaderSilent {
                    c.left.update(repeating: 0, count: frames); c.right.update(repeating: 0, count: frames)
                } else {
                    c.left.update(from: t.node.left.pointer, count: frames); c.right.update(from: t.node.right.pointer, count: frames)
                }
            }
            if let mo = t.multiOut {
                // Extra outputs into their auxes (only auxes that render later: no loops).
                let here = position[ci]
                for route in t.multiOutBuses where route.bus < buses.count && position[nt + route.bus] > here {
                    let o = mo.auxOutput(route.output)
                    let b = buses[route.bus].node
                    VectorOps.add(o.left, into: b.left.pointer, count: frames)
                    VectorOps.add(o.right, into: b.right.pointer, count: frames)
                }
            }
        }

        m.applyFrontChanges()       // the master's plug-in changes (always on this thread)
        // The master's automation and modulation: plug-ins before its rack (the FOLLOWER hears the
        // mix arriving), its volume after, as on a track.
        if playing, let auto = master.automation { auto.applyFront(beat: host.beat) }
        if let mod = master.modulation { mod.runFront(node: m, frames: frames, host: host, playing: playing, automation: playing ? master.automation : nil) }
        if playing, let auto = master.automation { auto.applyStrip(node: m, beat: host.beat) }
        if let mod = master.modulation { mod.applyStrip(node: m) }
        if let imm {
            // The immersive master: its fader on every channel, the meters, the monitoring (or the
            // export's writer). The master's plug-ins are stereo and don't run here.
            let g = m.tapGainRamp.pointer
            m.masterGains(frames: frames, into: g)
            imm.bus.finish(frames: frames, masterGains: UnsafePointer(g), monitorLevel: &monitorLevel, monoMonitor: monoMonitor,
                           outL: outL, outR: outR)
            m.left.pointer.update(from: imm.bus.out[0], count: frames)
            m.right.pointer.update(from: imm.bus.out[1], count: frames)
            m.meterOnly(frames: frames)
            if capture == nil { MasterScope.shared.write(m.left.pointer, m.right.pointer, frames: frames) }
            return
        }

        let masterStarted = DSPClock.now()
        m.renderRack(entry: master, frames: frames, scratch: scratch)
        m.renderFaderAndPan(frames: frames, soloActive: false)
        if let tp = m.truePeakMeter {
            let ml = m.left.pointer, mr = m.right.pointer
            let sample = m.postFaderSilent ? 0 : max(VectorOps.maxMagnitude(ml, count: frames), VectorOps.maxMagnitude(mr, count: frames))
            let peak = tp.process(ml, mr, frames: frames, samplePeak: sample)
            if peak > m.telemetry.truePeak { m.telemetry.truePeak = peak }
        }
        m.telemetry.addDSP(DSPClock.now() &- masterStarted)
        // The Precision Dark telemetry (top bar): what the master sends out, post fader. Live
        // playback only; a bounce or freeze (capture) never shows there. Nothing while unwatched.
        if capture == nil { MasterScope.shared.write(m.left.pointer, m.right.pointer, frames: frames) }

        // A plug-in that blows up (NaN / infinity) must not reach the speakers as noise or
        // stick the device: anything non-finite leaves as silence.
        let ml = m.left.pointer, mr = m.right.pointer
        for i in 0..<frames {
            let g = monitorLevel.step()
            var a = ml[i] * g, b = mr[i] * g
            // MONO check on the master: what you hear is (L + R) / 2 on both sides. Monitoring
            // only; bounces and the meters are unchanged.
            if monoMonitor { let s = (a + b) * 0.5; a = s; b = s }
            outL[i] = a.isFinite ? a : 0
            outR[i] = b.isFinite ? b : 0
        }
    }
}


/// Offline renders only: where one track's sound is copied out of the graph.
struct CaptureTap {
    let channelID: UUID
    /// true = the track's source alone (regions / instrument), false = after its plug-ins
    /// (before the fader, pan and sends).
    let preRack: Bool
    /// Commit Through This Effect: ≥ 0 = after the Audio FX at this position (processing
    /// order), the later ones left out; -1 = as `preRack` says.
    var throughSlot: Int = -1
    /// Bounce in Place with volume / pan: after the fader and pan (their automation included),
    /// before the sends' and output's own levels. Overrides `preRack` and `throughSlot`.
    var postFader = false
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>
}
