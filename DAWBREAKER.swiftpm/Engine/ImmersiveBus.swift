// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The immersive master (audio thread)
//
// In an immersive project every channel that plays into the master is placed in the room instead
// of being summed in stereo (Model/Immersive.swift has the rules):
//   channel post-fader L / R → its `ImmersivePanNode` (smoothed position, size, spread, LFE send)
//     → Bed: the 7.1.2 bed panner, heard on 7.1.4 (and kept as the bed for an ADM export)
//     → Object: the 7.1.4 point panner (and kept as two objects with their positions for ADM)
//   → `ImmersiveBus`: the 7.1.4 render × the master fader → loudness and channel meters
//     → monitoring: binaural (headphones, head tracking), a stereo downmix, or 7.1.4 / 5.1.4 /
//       7.1 / 5.1 on the interface's outputs; or, in an export, whatever the export writes.
// The master's plug-ins are stereo, so they don't run on an immersive mix (its fader does).
// Nothing here allocates or locks after `init`; telemetry is published with a try-lock.

/// One placed channel's 3D panner. Shared between snapshots by channel ID, like `ChannelNode`.
final class ImmersivePanNode {
    let id: UUID
    /// Where the controls (mailbox) and automation say it is. Audio thread.
    var target = ImmersivePlacement()
    /// Where it is now (glides toward `target`, 20 ms).
    private(set) var current = ImmersivePlacement()
    /// Main thread only: the placement last sent through the mailbox.
    var applied = ImmersivePlacement()
    /// Gains used last block (left source 0..<12, right source 12..<24; bed: 24..<34, 34..<44),
    /// and this block's.
    private let previous: UnsafeMutablePointer<Float>
    private let next: UnsafeMutablePointer<Float>
    private var first = true
    // LFE send: smoothed gain and a 120 Hz low pass (Butterworth biquad).
    private var lfeGain: Float = 0
    private var lb0: Float = 0, lb1: Float = 0, lb2: Float = 0, la1: Float = 0, la2: Float = 0
    private var lz1: Float = 0, lz2: Float = 0
    private var sampleRate: Double = 0

    static let slots = 44

    init(id: UUID, placement: ImmersivePlacement) {
        self.id = id
        target = placement
        current = placement
        applied = placement
        previous = .allocate(capacity: ImmersivePanNode.slots)
        previous.initialize(repeating: 0, count: ImmersivePanNode.slots)
        next = .allocate(capacity: ImmersivePanNode.slots)
        next.initialize(repeating: 0, count: ImmersivePanNode.slots)
    }

    deinit { previous.deallocate(); next.deallocate() }

    private func prepareLFE(_ rate: Double) {
        sampleRate = rate
        let k = tan(Double.pi * 120 / rate), q = 0.70710678
        let a0 = 1 + k / q + k * k
        lb0 = Float(k * k / a0); lb1 = 2 * lb0; lb2 = lb0
        la1 = Float(2 * (k * k - 1) / a0); la2 = Float((1 - k / q + k * k) / a0)
        lz1 = 0; lz2 = 0
    }

    /// Audio thread. Glide toward the target and work out this block's gains into `next`.
    /// `bedForExport`: also the 7.1.2 bed gains (an ADM export keeps the bed as its own channels).
    fileprivate func advance(frames: Int, sampleRate rate: Double, object: Bool) {
        if rate != sampleRate { prepareLFE(rate) }
        let k = first ? 1 : 1 - exp(-Double(frames) / (0.02 * rate))
        current.role = target.role
        current.x += (target.x - current.x) * k
        current.y += (target.y - current.y) * k
        current.z += (target.z - current.z) * k
        current.size += (target.size - current.size) * k
        current.spread += (target.spread - current.spread) * k
        current.lfeDecibels = target.lfeDecibels
        let p = current
        if object {
            ImmersivePanner.monitorPoint(x: p.leftX, y: p.y, z: p.z, into: next)
            ImmersivePanner.applySize(p.size, x: p.leftX, y: p.y, z: p.z, bed: false, gains: next, count: 12)
            ImmersivePanner.monitorPoint(x: p.rightX, y: p.y, z: p.z, into: next + 12)
            ImmersivePanner.applySize(p.size, x: p.rightX, y: p.y, z: p.z, bed: false, gains: next + 12, count: 12)
        } else {
            let bed = next + 24
            ImmersivePanner.bedPoint(x: p.leftX, y: p.y, z: p.z, into: bed)
            ImmersivePanner.applySize(p.size, x: p.leftX, y: p.y, z: p.z, bed: true, gains: bed, count: 10)
            ImmersivePanner.bedPoint(x: p.rightX, y: p.y, z: p.z, into: bed + 10)
            ImmersivePanner.applySize(p.size, x: p.rightX, y: p.y, z: p.z, bed: true, gains: bed + 10, count: 10)
            ImmersivePanner.bedToMonitor(bed, into: next)
            ImmersivePanner.bedToMonitor(bed + 10, into: next + 12)
        }
        if first {
            previous.update(from: next, count: ImmersivePanNode.slots)
            first = false
        }
    }

    /// The position the left (side 0) or right (side 1) object has now, for the ADM metadata.
    var objectPosition: (left: (Double, Double, Double), right: (Double, Double, Double), size: Double) {
        let p = current
        return ((p.leftX, p.y, p.z), (p.rightX, p.y, p.z), p.size)
    }

    /// Audio thread. Adds `src` × gains gliding from last block's to this block's.
    @inline(__always) fileprivate static func mix(_ src: UnsafePointer<Float>, from g0: UnsafePointer<Float>, to g1: UnsafePointer<Float>,
                                                  channels: UnsafePointer<UnsafeMutablePointer<Float>>, count: Int, frames: Int) {
        let inv = 1 / Float(max(frames, 1))
        for c in 0..<count {
            let a = g0[c], b = g1[c]
            if a == 0 && b == 0 { continue }
            VectorOps.addRamped(src, start: a, step: (b - a) * inv, into: channels[c], count: frames)
        }
    }

    /// Audio thread: the LFE send of (L + R) / 2, low-passed, into `lfe` (added).
    /// Returns false when the send is off and quiet (nothing was written).
    @inline(__always) fileprivate func sendLFE(left: UnsafePointer<Float>, right: UnsafePointer<Float>,
                                               into lfe: UnsafeMutablePointer<Float>, frames: Int, silent: Bool) -> Bool {
        let want: Float = current.lfeDecibels <= -119 ? 0 : Float(pow(10, current.lfeDecibels / 20))
        if want == 0 && lfeGain == 0 && lz1 == 0 && lz2 == 0 { return false }
        let step = (want - lfeGain) / Float(max(frames, 1))
        var g = lfeGain, z1 = lz1, z2 = lz2
        for i in 0..<frames {
            let x = silent ? 0 : (left[i] + right[i]) * 0.5 * g
            let y = lb0 * x + z1
            z1 = lb1 * x - la1 * y + z2
            z2 = lb2 * x - la2 * y
            lfe[i] += y
            g += step
        }
        if abs(z1) < 1e-20 { z1 = 0 }; if abs(z2) < 1e-20 { z2 = 0 }
        lfeGain = want; lz1 = z1; lz2 = z2
        return true
    }

    fileprivate var gainsBefore: UnsafePointer<Float> { UnsafePointer(previous) }
    fileprivate var gainsNow: UnsafePointer<Float> { UnsafePointer(next) }
    fileprivate func keepGains() { previous.update(from: next, count: ImmersivePanNode.slots) }
}

/// What an offline render does with the immersive master (Engine/ImmersiveExport.swift).
enum ImmersiveRenderMode: Equatable {
    /// Live: the monitoring choice (Settings › Audio › Immersive Monitoring).
    case monitor
    /// Bounce, Export Mix, the deck's tape: the stereo downmix.
    case stereo
    /// Binaural export (no head tracking).
    case binaural
    /// Speaker export: the 7.1.4 render folded to a layout.
    case speakers(SpeakerLayout)
    /// ADM BWF export: the 7.1.2 bed and every object as their own channels.
    case adm
}

/// An export's writer: gets every finished block (render queue only).
protocol ImmersiveSink: AnyObject {
    func consume(_ bus: ImmersiveBus, frames: Int)
}

/// The immersive master. One per engine, made once; every snapshot's `ImmersiveGraph` uses it.
final class ImmersiveBus {
    let maximumFrames: Int
    /// The 7.1.4 render.
    private let monitorBuffers: [SampleBuffer]
    let monitor: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    /// ADM export: the 7.1.2 bed and the objects (two per Object channel), post master fader.
    private let bedBuffers: [SampleBuffer]
    let bed: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    private let objectBuffers: [SampleBuffer]
    let objects: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    /// Each object's position this block (x, y, z, size); `objectActive` marks the ones in use.
    let objectPositions: UnsafeMutablePointer<(Double, Double, Double, Double)>
    /// The monitoring / export output, in the output's order (2 for binaural and stereo).
    private let outBuffers: [SampleBuffer]
    let out: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    private(set) var outCount = 2
    private let lfeScratch: SampleBuffer

    let binaural = BinauralRenderer()
    let loudness = ImmersiveLoudnessMeter()
    private(set) var sampleRate: Double = 48000

    // Audio thread state (set through the engine's mailbox, or directly by an offline render).
    var monitorChoice: ImmersiveMonitor = .binaural
    var mode: ImmersiveRenderMode = .monitor
    weak var sink: ImmersiveSink?
    /// Live: the device's output buffers past 1-2 (the engine fills them each callback), and
    /// where in them this sub-block starts.
    let deviceOut: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>
    var deviceOutCount = 0
    var deviceOffset = 0
    private var wasPlaying = false

    // Telemetry: peaks per 7.1.4 channel since the last publish, and the loudness readings.
    private let peaks: UnsafeMutablePointer<Float>
    private let lock = RealtimeLock()
    private let stagedPeaks: UnsafeMutablePointer<Float>
    private var stagedLoudness: (Float, Float, Float, Float) = (-120, -120, -120, -120)
    private var stagedFresh = false
    private var resetRequested = false

    init(maximumFrames: Int) {
        self.maximumFrames = maximumFrames
        func make(_ n: Int) -> ([SampleBuffer], UnsafeMutablePointer<UnsafeMutablePointer<Float>>) {
            let b = (0..<n).map { _ in SampleBuffer(capacity: maximumFrames) }
            let p = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: n)
            for i in 0..<n { (p + i).initialize(to: b[i].pointer) }
            return (b, p)
        }
        (monitorBuffers, monitor) = make(ImmersiveChannels.monitorCount)
        (bedBuffers, bed) = make(ImmersiveChannels.bedCount)
        (objectBuffers, objects) = make(ImmersiveChannels.maxObjects)
        (outBuffers, out) = make(ImmersiveChannels.monitorCount)
        objectPositions = .allocate(capacity: ImmersiveChannels.maxObjects)
        objectPositions.initialize(repeating: (0, 1, 0, 0), count: ImmersiveChannels.maxObjects)
        lfeScratch = SampleBuffer(capacity: maximumFrames)
        deviceOut = .allocate(capacity: 32)
        deviceOut.initialize(repeating: nil, count: 32)
        peaks = .allocate(capacity: ImmersiveChannels.monitorCount)
        peaks.initialize(repeating: 0, count: ImmersiveChannels.monitorCount)
        stagedPeaks = .allocate(capacity: ImmersiveChannels.monitorCount)
        stagedPeaks.initialize(repeating: 0, count: ImmersiveChannels.monitorCount)
    }

    deinit {
        monitor.deallocate(); bed.deallocate(); objects.deallocate(); out.deallocate()
        objectPositions.deallocate(); deviceOut.deallocate(); peaks.deallocate(); stagedPeaks.deallocate()
    }

    private var keepsStems: Bool { mode == .adm }

    /// Audio thread. The start of a block: everything silent, the rate checked.
    func begin(frames: Int, sampleRate rate: Double, playing: Bool) {
        if rate != sampleRate {
            sampleRate = rate
            binaural.prepare(sampleRate: rate)
            loudness.prepare(sampleRate: rate)
        }
        // Integrated loudness measures one pass: it starts again whenever playback starts.
        if (playing && !wasPlaying) || resetRequested { loudness.reset(); resetRequested = false }
        wasPlaying = playing
        for c in 0..<ImmersiveChannels.monitorCount { monitor[c].update(repeating: 0, count: frames) }
        if keepsStems {
            for c in 0..<ImmersiveChannels.bedCount { bed[c].update(repeating: 0, count: frames) }
            for c in 0..<ImmersiveChannels.maxObjects { objects[c].update(repeating: 0, count: frames) }
        }
    }

    /// Audio thread. One channel's post-fader stereo placed in the room. `objectIndex` ≥ 0: an
    /// Object (its objects are 2k and 2k + 1); −1: Bed. `silent`: the channel made nothing.
    func place(_ node: ImmersivePanNode, objectIndex: Int, left: UnsafePointer<Float>, right: UnsafePointer<Float>,
               frames: Int, silent: Bool) {
        let isObject = objectIndex >= 0
        node.advance(frames: frames, sampleRate: sampleRate, object: isObject)
        let before = node.gainsBefore, now = node.gainsNow
        if !silent {
            ImmersivePanNode.mix(left, from: before, to: now, channels: UnsafePointer(monitor), count: 12, frames: frames)
            ImmersivePanNode.mix(right, from: before + 12, to: now + 12, channels: UnsafePointer(monitor), count: 12, frames: frames)
        }
        // The LFE send, once, then into the render (and the bed's LFE in an ADM export: objects
        // carry no LFE, so it lands there whatever the role).
        let lfe = lfeScratch.pointer
        lfe.update(repeating: 0, count: frames)
        if node.sendLFE(left: left, right: right, into: lfe, frames: frames, silent: silent) {
            VectorOps.add(lfe, into: monitor[ImmersiveChannels.lfe], count: frames)
            if keepsStems { VectorOps.add(lfe, into: bed[ImmersiveChannels.lfe], count: frames) }
        }
        if keepsStems {
            if isObject {
                let k = objectIndex * 2
                if k + 1 < ImmersiveChannels.maxObjects {
                    if !silent {
                        objects[k].update(from: left, count: frames)
                        objects[k + 1].update(from: right, count: frames)
                    }
                    let pos = node.objectPosition
                    objectPositions[k] = (pos.left.0, pos.left.1, pos.left.2, pos.size)
                    objectPositions[k + 1] = (pos.right.0, pos.right.1, pos.right.2, pos.size)
                }
            } else if !silent {
                ImmersivePanNode.mix(left, from: before + 24, to: now + 24, channels: UnsafePointer(bed), count: 10, frames: frames)
                ImmersivePanNode.mix(right, from: before + 34, to: now + 34, channels: UnsafePointer(bed), count: 10, frames: frames)
            }
        }
        node.keepGains()
    }

    /// Audio thread. The master fader (`masterGains`: the master's fader × mute, sample by sample),
    /// the meters, then the output. Live (`mode == .monitor`): writes outputs 1-2 (`outL` / `outR`,
    /// times the monitor level, MONO check on two-channel monitoring) and any further speaker
    /// outputs. Offline: hands the block to the export's sink. Afterwards `out[0]` / `out[1]` hold
    /// outputs 1-2 before the monitor level (the master strip's meter reads them).
    func finish(frames: Int, masterGains g: UnsafePointer<Float>, monitorLevel: inout SmoothedValue, monoMonitor: Bool,
                outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>) {
        for c in 0..<ImmersiveChannels.monitorCount { VectorOps.multiply(monitor[c], by: g, count: frames) }
        if keepsStems {
            for c in 0..<ImmersiveChannels.bedCount { VectorOps.multiply(bed[c], by: g, count: frames) }
            for c in 0..<ImmersiveChannels.maxObjects { VectorOps.multiply(objects[c], by: g, count: frames) }
        }
        // Meters: the 7.1.4 render, whatever is listened on.
        loudness.measure(UnsafePointer(monitor), frames: frames)
        for c in 0..<ImmersiveChannels.monitorCount {
            let p = VectorOps.maxMagnitude(monitor[c], count: frames)
            if p > peaks[c] { peaks[c] = p }
        }

        let output: ImmersiveRenderMode
        if mode == .monitor {
            switch monitorChoice {
            case .binaural: output = .binaural
            case .stereo: output = .stereo
            default: output = monitorChoice.layout.map { .speakers($0) } ?? .stereo
            }
        } else {
            output = mode
        }
        switch output {
        case .binaural:
            binaural.process(inputs: UnsafePointer(monitor), frames: frames, left: out[0], right: out[1])
            outCount = 2
        case .speakers(let layout):
            let fold = layout.fold
            for (o, sources) in fold.enumerated() {
                let dst = out[o]
                dst.update(repeating: 0, count: frames)
                for (c, gain) in sources { VectorOps.addScaled(monitor[c], gain: gain, into: dst, count: frames) }
            }
            outCount = fold.count
        case .stereo, .monitor, .adm:
            out[0].update(repeating: 0, count: frames)
            out[1].update(repeating: 0, count: frames)
            for (c, gain) in ImmersiveDownmix.left { VectorOps.addScaled(monitor[c], gain: gain, into: out[0], count: frames) }
            for (c, gain) in ImmersiveDownmix.right { VectorOps.addScaled(monitor[c], gain: gain, into: out[1], count: frames) }
            outCount = 2
        }

        if mode != .monitor {
            // Offline: the export's writer takes the block; outputs 1-2 get the stereo it heard.
            sink?.consume(self, frames: frames)
            for i in 0..<frames {
                let a = out[0][i], b = out[1][i]
                outL[i] = a.isFinite ? a : 0
                outR[i] = b.isFinite ? b : 0
            }
            return
        }
        let twoChannel = outCount == 2
        for i in 0..<frames {
            let m = monitorLevel.step()
            var a = out[0][i] * m, b = out[1][i] * m
            if monoMonitor && twoChannel { let s = (a + b) * 0.5; a = s; b = s }
            outL[i] = a.isFinite ? a : 0
            outR[i] = b.isFinite ? b : 0
        }
        if !twoChannel {
            // Speakers past 1-2 on the interface (as many as it has), at the monitor level.
            let level = monitorLevel.current
            let n = min(outCount, deviceOutCount)
            if n > 2 {
                for o in 2..<n {
                    guard let dst = deviceOut[o] else { continue }
                    let d = dst + deviceOffset
                    let src = out[o]
                    for i in 0..<frames { let v = src[i] * level; d[i] = v.isFinite ? v : 0 }
                }
            }
        }
    }

    // MARK: Telemetry

    /// Audio thread, once per callback: hands the peaks and loudness to the screen if it isn't reading.
    func publish() {
        guard lock.tryLock() else { return }
        for c in 0..<ImmersiveChannels.monitorCount {
            stagedPeaks[c] = max(stagedPeaks[c], peaks[c])
            peaks[c] = 0
        }
        stagedLoudness = (loudness.momentary, loudness.shortTerm, loudness.integrated, loudness.truePeakDecibels)
        stagedFresh = true
        lock.unlock()
    }

    /// Main thread: the peaks since the last read (12, linear) and momentary / short-term /
    /// integrated LUFS and true peak dBTP. Nil when nothing new arrived.
    func fetch() -> (peaks: [Float], momentary: Float, shortTerm: Float, integrated: Float, truePeak: Float)? {
        lock.lock()
        defer { lock.unlock() }
        guard stagedFresh else { return nil }
        stagedFresh = false
        var p = [Float](repeating: 0, count: ImmersiveChannels.monitorCount)
        for c in 0..<ImmersiveChannels.monitorCount { p[c] = stagedPeaks[c]; stagedPeaks[c] = 0 }
        return (p, stagedLoudness.0, stagedLoudness.1, stagedLoudness.2, stagedLoudness.3)
    }

    /// Main thread: start the loudness measurement again (the meter's RESET).
    func requestLoudnessReset() { lock.withLock { resetRequested = true } }
}

/// One snapshot's immersive wiring: which channels are placed (and how), over tracks then buses.
final class ImmersiveGraph {
    let bus: ImmersiveBus
    /// Per channel index (tracks, then buses): its panner when it plays into the master.
    let pans: [ImmersivePanNode?]
    /// Per channel index: its object number (−1 = Bed or not placed).
    let objectIndex: [Int]

    init(bus: ImmersiveBus, pans: [ImmersivePanNode?], objectIndex: [Int]) {
        self.bus = bus
        self.pans = pans
        self.objectIndex = objectIndex
    }
}
