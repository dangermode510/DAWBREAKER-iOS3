// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Atomics
import Foundation

// MARK: - The Projects deck's tape machine (playback, and DUB through J37)
//
// The tape (a 32-bit float WAV the song was rendered to, Model/TapeDeck.swift) is mapped from its
// file, never loaded into the app's memory, and played by its own small audio engine: a source
// node reads the frames at the play position and, while J37 is ON, runs them through the J37
// Tape machine (Engine/J37TapeDSP.swift). OFF plays the tape as it is.
//   • Switching is seamless: OFF reads the tape J37's latency behind the play position, which is
//     exactly where J37's own dry path sits, so ON → OFF crossfades inside J37 (its bypass; echo
//     repeats ring out) and the plain path takes over once they have; OFF → ON primes J37 with
//     the frames just before the play position and fades it in.
//   • Knob settings go to the audio thread through atomics, read once per block.
//   • The VU needles read what the engine played (peak and sum of squares per block).
// The audio thread never allocates, locks or touches a file it hasn't mapped; a utility queue
// touches the next seconds of the tape ahead of the play position so their pages are in memory.

/// A float WAV's samples, mapped read-only.
final class MappedTape {
    let frames: Int
    let channels: Int
    let sampleRate: Double
    /// Interleaved samples.
    let samples: UnsafePointer<Float>
    private let base: UnsafeMutableRawPointer
    /// The last touch's sum (kept, so the reads aren't optimised away).
    private(set) var touched: Float = 0
    private let length: Int

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Finds the 'fmt ' and 'data' chunks of a 32-bit float WAV (plain or extensible) and maps it.
    init(url: URL) throws {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw Failure(message: "could not open the tape") }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_size > 44 else { throw Failure(message: "the tape is empty") }
        length = Int(st.st_size)
        guard let m = mmap(nil, length, PROT_READ, MAP_PRIVATE, fd, 0), m != MAP_FAILED else {
            throw Failure(message: "could not map the tape")
        }
        base = m
        let bytes = UnsafeRawPointer(m)
        func tag(_ at: Int) -> String { String(bytes: (0..<4).map { bytes.load(fromByteOffset: at + $0, as: UInt8.self) }, encoding: .ascii) ?? "" }
        func u16(_ at: Int) -> Int { Int(UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: at, as: UInt16.self))) }
        func u32(_ at: Int) -> Int { Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
        guard tag(0) == "RIFF", tag(8) == "WAVE" else { munmap(m, length); throw Failure(message: "the tape is not a WAV") }
        var at = 12
        var format: (tag: Int, channels: Int, rate: Int, bits: Int)?
        var data: (offset: Int, size: Int)?
        while at + 8 <= length {
            let id = tag(at), size = u32(at + 4)
            if id == "fmt " && at + 24 <= length {
                var t = u16(at + 8)
                if t == 0xFFFE && size >= 40 { t = u16(at + 8 + 24) }      // extensible: the sub-format's tag
                format = (t, u16(at + 10), u32(at + 12), u16(at + 22))
            } else if id == "data" {
                data = (at + 8, min(size, length - at - 8))
                break
            }
            at += 8 + size + (size & 1)
        }
        guard let f = format, f.tag == 3, f.bits == 32, (1...2).contains(f.channels), f.rate > 0, let d = data, d.offset % 4 == 0 else {
            munmap(m, length)
            throw Failure(message: "the tape is not a 32-bit float WAV")
        }
        channels = f.channels
        sampleRate = Double(f.rate)
        frames = d.size / (4 * f.channels)
        samples = UnsafeRawPointer(m).advanced(by: d.offset).assumingMemoryBound(to: Float.self)
    }

    deinit { munmap(base, length) }

    /// Reads (touches) the pages of frames a ..< b, so the audio thread finds them in memory.
    func touch(from a: Int, to b: Int) {
        let lo = max(0, min(a, frames)), hi = max(lo, min(b, frames))
        guard hi > lo else { return }
        let stride = 4096 / 4
        var sum: Float = 0
        var i = lo * channels
        while i < hi * channels { sum += samples[i]; i += stride }
        touched = sum
    }
}

final class TapeMachine {
    /// The largest block the source node is asked for (bigger requests are split).
    private static let chunk = 1024
    /// Frames J37 is primed with before it fades in.
    private static let primeFrames = 128

    private let avEngine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private(set) var tape: MappedTape?
    private let j37 = J37TapeEngine()

    // Shared with the audio thread.
    private let playingFlag = ManagedAtomic<Bool>(false)
    private let loopingFlag = ManagedAtomic<Bool>(false)
    private let j37On = ManagedAtomic<Bool>(false)
    private let finishedFlag = ManagedAtomic<Bool>(false)
    private let positionFrame = ManagedAtomic<Int>(0)
    private let seekRequest = ManagedAtomic<Int>(-1)
    private let tempoBits = ManagedAtomic<UInt64>(120.0.bitPattern)
    private let dryWetBits = ManagedAtomic<UInt32>(Float(1).bitPattern)
    private let params = AtomicFloats(count: J37P.count)
    /// Meters: 0 peak L, 1 peak R, 2 squares L, 3 squares R, 4 frames.
    private let meters = AtomicFloats(count: 5)

    // Audio thread only.
    private var running = false            // J37 is processing (ON, or OFF while its tail rings out)
    private var quietFrames = 0
    private var dryWetNow: Float = 1            // MIX as last heard (glides block to block)
    private let scratchL = UnsafeMutablePointer<Float>.allocate(capacity: TapeMachine.chunk)
    private let scratchR = UnsafeMutablePointer<Float>.allocate(capacity: TapeMachine.chunk)

    private let pager = DispatchQueue(label: "dawbreaker.tape.pages", qos: .utility)
    private var pagerTimer: DispatchSourceTimer?

    init() {
        scratchL.initialize(repeating: 0, count: Self.chunk)
        scratchR.initialize(repeating: 0, count: Self.chunk)
        for i in 0..<J37P.count { params[i] = J37Params.defaults[i] }
    }

    deinit {
        stopEngine()
        scratchL.deallocate(); scratchR.deallocate()
        params.deallocate(); meters.deallocate()
    }

    // MARK: Main thread

    var isPlaying: Bool { playingFlag.load(ordering: .relaxed) }
    var sampleRate: Double { tape?.sampleRate ?? 48_000 }
    var duration: Double { tape.map { Double($0.frames) / $0.sampleRate } ?? 0 }
    /// Where the tape is, in seconds (a seek not yet taken by the audio thread counts).
    var seconds: Double {
        let s = seekRequest.load(ordering: .relaxed)
        return Double(s >= 0 ? s : positionFrame.load(ordering: .relaxed)) / sampleRate
    }
    var looping: Bool {
        get { loopingFlag.load(ordering: .relaxed) }
        set { loopingFlag.store(newValue, ordering: .relaxed) }
    }

    /// Puts a tape on (or none): the old one stops; the engine is rebuilt at the tape's rate.
    func load(_ newTape: MappedTape?) {
        stopEngine()
        tape = newTape
        playingFlag.store(false, ordering: .relaxed)
        positionFrame.store(0, ordering: .relaxed)
        seekRequest.store(-1, ordering: .relaxed)
        guard let t = newTape else { return }
        j37.prepare(sampleRate: t.sampleRate, channels: 2)
        running = false
        quietFrames = 0
        startEngine(t)
    }

    /// The J37 settings: ON and every value (picked up by the next block).
    func apply(_ s: DeckTapeSettings, tempo: Double) {
        let v = s.engineValues
        for i in 0..<J37P.count { params[i] = v[i] }
        j37On.store(s.on, ordering: .relaxed)
        dryWetBits.store(s.dryWet.bitPattern, ordering: .relaxed)
        tempoBits.store(tempo.bitPattern, ordering: .relaxed)
    }

    func play() -> Bool {
        guard let tape else { return false }
        if !avEngine.isRunning { startEngine(tape) }
        guard avEngine.isRunning else { return false }
        if seconds >= duration - 0.01 { seek(to: 0) }
        finishedFlag.store(false, ordering: .relaxed)
        playingFlag.store(true, ordering: .relaxed)
        return true
    }

    func pause() { playingFlag.store(false, ordering: .relaxed) }

    func seek(to seconds: Double) {
        guard let tape else { return }
        let f = max(0, min(tape.frames, Int(seconds * tape.sampleRate)))
        seekRequest.store(f, ordering: .relaxed)
        if !avEngine.isRunning { positionFrame.store(f, ordering: .relaxed); seekRequest.store(-1, ordering: .relaxed) }
        let t = tape
        pager.async { t.touch(from: f, to: f + Int(6 * t.sampleRate)) }
    }

    /// True once after the tape ran out (not looping); the deck stops its reels.
    func takeFinished() -> Bool { finishedFlag.exchange(false, ordering: .relaxed) }

    /// What played since the last read, for the VU needles.
    func takeMeters() -> ChannelTelemetry {
        var t = ChannelTelemetry()
        let n = Int(meters.exchange(4, 0))
        guard n > 0 else { return t }
        t.peakLeft = meters.exchange(0, 0)
        t.peakRight = meters.exchange(1, 0)
        t.sumSquaresLeft = meters.exchange(2, 0)
        t.sumSquaresRight = meters.exchange(3, 0)
        t.sumSquares = t.sumSquaresLeft + t.sumSquaresRight
        t.sampleCount = n * 2
        t.prePeakLeft = t.peakLeft
        t.prePeakRight = t.peakRight
        t.finishBlock()
        return t
    }

    /// Leaving the Projects page: the engine stops (it starts again on play).
    func sleep() {
        playingFlag.store(false, ordering: .relaxed)
        stopEngine()
    }

    private func startEngine(_ t: MappedTape) {
        guard source == nil, let format = AVAudioFormat(standardFormatWithSampleRate: t.sampleRate, channels: 2) else { return }
        let node = AVAudioSourceNode(format: format) { [unowned self] _, _, frameCount, bufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(bufferList)
            guard abl.count >= 2, let l = abl[0].mData?.assumingMemoryBound(to: Float.self),
                  let r = abl[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            self.render(l, r, Int(frameCount))
            return noErr
        }
        source = node
        avEngine.attach(node)
        avEngine.connect(node, to: avEngine.mainMixerNode, format: format)
        do { try avEngine.start() } catch { stopEngine(); return }
        let timer = DispatchSource.makeTimerSource(queue: pager)
        timer.schedule(deadline: .now(), repeating: 0.5)
        let position = positionFrame
        timer.setEventHandler {
            let at = position.load(ordering: .relaxed)
            t.touch(from: at, to: at + Int(6 * t.sampleRate))
        }
        timer.resume()
        pagerTimer = timer
    }

    private func stopEngine() {
        pagerTimer?.cancel()
        pagerTimer = nil
        if avEngine.isRunning { avEngine.stop() }
        if let source { avEngine.detach(source) }
        source = nil
    }

    // MARK: Audio thread

    private func render(_ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, _ total: Int) {
        DenormalGuard.flushToZero()
        guard let tape else { outL.update(repeating: 0, count: total); outR.update(repeating: 0, count: total); return }
        let wanted = seekRequest.exchange(-1, ordering: .relaxed)
        var position = wanted >= 0 ? wanted : positionFrame.load(ordering: .relaxed)
        if wanted >= 0 { j37.reset(); running = false; positionFrame.store(wanted, ordering: .relaxed) }
        let playing = playingFlag.load(ordering: .relaxed)
        let on = j37On.load(ordering: .relaxed)
        let looping = loopingFlag.load(ordering: .relaxed)
        for i in 0..<J37P.count { j37.targets[i] = params[i] }
        j37.tempoBPM = Double(bitPattern: tempoBits.load(ordering: .relaxed))
        j37.bypassed = !on
        let latency = j37.latencySamples

        if !playing {
            outL.update(repeating: 0, count: total); outR.update(repeating: 0, count: total)
            if running { j37.reset(); running = false }
            return
        }

        var done = 0
        var peakL: Float = 0, peakR: Float = 0, sqL: Float = 0, sqR: Float = 0
        while done < total {
            var n = min(Self.chunk, total - done)
            if position >= tape.frames {
                if looping && tape.frames > 0 { position = 0; j37.reset(); running = false } else { break }
            }
            n = min(n, tape.frames - position)
            let l = outL + done, r = outR + done
            if on && !running {
                // OFF → ON: J37 hears the frames just before the play position, then fades in.
                j37.bypassed = true
                j37.reset()
                var primed = 0
                while primed < Self.primeFrames {
                    let m = min(Self.chunk, Self.primeFrames - primed)
                    Self.read(tape, from: position - Self.primeFrames + primed, scratchL, scratchR, m)
                    j37.process(inL: scratchL, inR: scratchR, outL: scratchL, outR: scratchR, frames: m)
                    primed += m
                }
                j37.bypassed = false
                running = true
                quietFrames = 0
            }
            if running {
                Self.read(tape, from: position, l, r, n)
                j37.process(inL: l, inR: r, outL: l, outR: r, frames: n)
                // MIX: the plain tape (J37's latency behind, where its own dry path sits) against the machine.
                let wanted = Float(bitPattern: dryWetBits.load(ordering: .relaxed))
                if wanted < 1 || dryWetNow < 1 {
                    Self.read(tape, from: position - latency, scratchL, scratchR, n)
                    Self.blend(l, r, dryL: scratchL, dryR: scratchR, from: dryWetNow, to: wanted, n)
                }
                dryWetNow = wanted
                if !on {
                    // OFF: J37's bypass plays the dry tape; once its echo has rung out the plain path takes over.
                    quietFrames += n
                    if Double(quietFrames) > (j37.tailSeconds + 0.05) * tape.sampleRate { running = false }
                }
            } else {
                Self.read(tape, from: position - latency, l, r, n)
            }
            for i in 0..<n {
                let a = l[i], b = r[i]
                peakL = max(peakL, abs(a)); peakR = max(peakR, abs(b))
                sqL += a * a; sqR += b * b
            }
            position += n
            done += n
        }
        if done < total {
            (outL + done).update(repeating: 0, count: total - done)
            (outR + done).update(repeating: 0, count: total - done)
            playingFlag.store(false, ordering: .relaxed)
            finishedFlag.store(true, ordering: .relaxed)
            if running { j37.reset(); running = false }
        }
        positionFrame.store(position, ordering: .relaxed)
        meters.storeMax(0, peakL); meters.storeMax(1, peakR)
        meters[2] = meters[2] + sqL; meters[3] = meters[3] + sqR
        meters[4] = meters[4] + Float(done)
    }

    // MARK: DUB through J37 (off the main thread)

    /// The tape through J37 with `settings`, into a 32-bit float WAV at `url`: lined up with the
    /// tape (J37's latency taken off the front) and followed by the echo's tail while it sounds.
    static func renderThroughJ37(tape: MappedTape, settings: DeckTapeSettings, tempo: Double, to url: URL,
                                 progress: (Double) -> Void) -> Bool {
        let engine = J37TapeEngine()
        let v = settings.engineValues
        for i in 0..<J37P.count { engine.set(i, v[i]) }
        engine.tempoBPM = tempo
        engine.prepare(sampleRate: tape.sampleRate, channels: 2)
        let wet = settings.dryWet
        let dryL = UnsafeMutablePointer<Float>.allocate(capacity: 4096), dryR = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
        defer { dryL.deallocate(); dryR.deallocate() }
        guard let writer = RecordingWriter(url: url, sampleRate: tape.sampleRate, startFrame: 0, channels: 2, bitDepth: 32, isFloat: true) else { return false }
        let latency = engine.latencySamples
        let tail = Int(engine.tailSeconds * tape.sampleRate)
        let end = tape.frames + latency + tail
        let block = 4096
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        var at = 0, quiet = 0
        var lastPercent = -1
        while at < end {
            let n = min(block, end - at)
            read(tape, from: at, l, r, n)
            engine.process(inL: l, inR: r, outL: l, outR: r, frames: n)
            if wet < 1 {
                read(tape, from: at - latency, dryL, dryR, n)
                blend(l, r, dryL: dryL, dryR: dryR, from: wet, to: wet, n)
            }
            // Lined up: the first `latency` frames out are J37's delay, not the song.
            let skip = max(0, min(n, latency - at))
            if n > skip { writer.append(l + skip, r + skip, count: n - skip) }
            at += n
            if at > tape.frames + latency {
                // The echo's tail: stop once a second has passed below −96 dBFS.
                var loud = false
                for i in 0..<n where abs(l[i]) > 1.6e-5 || abs(r[i]) > 1.6e-5 { loud = true; break }
                quiet = loud ? 0 : quiet + n
                if Double(quiet) > tape.sampleRate { break }
            }
            let percent = Int(100 * Double(at) / Double(end))
            if percent != lastPercent { lastPercent = percent; progress(Double(at) / Double(end)) }
        }
        writer.finish()
        return true
    }

    /// out = dry + wet × (out − dry), the wet share gliding from `a` to `b` over the block.
    @inline(__always) private static func blend(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>,
                                                dryL: UnsafePointer<Float>, dryR: UnsafePointer<Float>, from a: Float, to b: Float, _ n: Int) {
        let step = n > 0 ? (b - a) / Float(n) : 0
        for i in 0..<n {
            let w = a + step * Float(i + 1)
            l[i] = dryL[i] + w * (l[i] - dryL[i])
            r[i] = dryR[i] + w * (r[i] - dryR[i])
        }
    }

    /// Copies `count` frames of the tape from `frame` (before the start and past the end: silence).
    @inline(__always) private static func read(_ tape: MappedTape, from frame: Int, _ l: UnsafeMutablePointer<Float>,
                                   _ r: UnsafeMutablePointer<Float>, _ count: Int) {
        let s = tape.samples, ch = tape.channels
        for i in 0..<count {
            let f = frame + i
            if f < 0 || f >= tape.frames { l[i] = 0; r[i] = 0; continue }
            l[i] = s[f * ch]
            r[i] = ch == 2 ? s[f * ch + 1] : s[f * ch]
        }
    }
}
