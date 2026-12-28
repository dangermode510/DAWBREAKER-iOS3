import Foundation

var passed = 0
func check(_ okay: Bool, _ message: String) {
    if !okay { fatalError(message) }
    passed += 1
}

func clickBlock(_ click: MetronomeClick, delay: VariableDelay, config: MetronomeConfig,
                position: Int64, frames: Int, framesPerBeat: Double,
                left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
    AudioEngine.forEachMetronomeStep(position: position, frames: frames,
                                     framesPerStep: framesPerBeat / Double(config.divisionsPerBeat)) { at, step in
        if let kind = config.event(atStep: step, beatsPerBar: 4) {
            let sound = config.sound(kind)
            click.schedule(frame: at, hz: sound.hz, level: sound.level)
        }
    }
    let active = click.isBusy
    if active { click.render(frames: frames, tone: config.tone, volume: config.volume, left: left, right: right) }
    else { left.update(repeating: 0, count: frames); right.update(repeating: 0, count: frames) }
    if delay.delay > 0 {
        _ = delay.process(left, right, silent: !active, frames: frames)
    }
}

// Real imported-clip mixer, direct-delay and master-delay lines, and click voice on the
// same grid. Exact frame at bar 1, at a fractional-frame later downbeat, and in a block
// where the downbeat is at its last sample. Different callback sizes and PDC.
for sr in [44100.0, 48000.0, 96000.0] {
    for bpm in [71.3, 93.0, 120.0, 193.0] {
        let fpb = sr * 60 / bpm
        for block in [64, 128, 256, 511, 1024] {
            for pdc in [0, 27, 2304] {
                let masterLatency = pdc / 3
                let rackLatency = pdc - masterLatency
                let plan = DelayCompensation.plan(rack: [0, rackLatency], targets: [-1, -1], order: [0, 1],
                                                  sends: [[], []], trackCount: 2, summing: [false, false],
                                                  live: [false, false], masterRack: masterLatency, sendSlots: 0)
                check(plan.output[0] == rackLatency && plan.total == pdc, "project PDC path")
                for beat in [0.0, 4.0, 12.0] {
                    let start = AudioEngine.frame(atBeat: beat, framesPerBeat: fpb)
                    let positions = beat == 0 ? [start] : [start, start - Int64(block - 1)]
                    for origin in positions {
                        let click = MetronomeClick()
                        click.prepare(sampleRate: sr)
                        let config = MetronomeConfig.make(MetronomeSettings(), beatsPerBar: 4)
                        let delay = VariableDelay()
                        delay.setDelay(plan.total)
                        let clipDelay = CompensationDelay(delay: plan.output[0])
                        let master = CompensationDelay(delay: masterLatency)
                        let sourceL = UnsafeMutablePointer<Float>.allocate(capacity: 4)
                        let sourceR = UnsafeMutablePointer<Float>.allocate(capacity: 4)
                        sourceL.initialize(repeating: 0, count: 4)
                        sourceR.initialize(repeating: 0, count: 4)
                        sourceL[0] = 1; sourceR[0] = 1
                        let buffer = ClipBuffer(frames: 4, left: sourceL, right: sourceR)
                        let region = RegionPlay(startFrames: start, endFrames: start + 4, offsetFrames: 0, looped: false,
                                                gain: 1, buffer: buffer, contentFrames: 4,
                                                startBeats: beat, offsetBeats: 0, lengthBeats: 4 / fpb)
                        let cl = SampleBuffer(capacity: block), cr = SampleBuffer(capacity: block)
                        let al = SampleBuffer(capacity: block), ar = SampleBuffer(capacity: block)
                        var frame = origin, clickAt: Int64?, audioAt: Int64?
                        repeat {
                            clickBlock(click, delay: delay, config: config, position: frame, frames: block,
                                       framesPerBeat: fpb, left: cl.pointer, right: cr.pointer)
                            al.clear(block); ar.clear(block)
                            if region.endFrames > frame && region.startFrames < frame + Int64(block) {
                                ChannelNode.mixRegion(region, buffer: buffer, from: max(region.startFrames, frame),
                                                      to: min(region.endFrames, frame + Int64(block)), blockStart: frame,
                                                      left: al.pointer, right: ar.pointer)
                            }
                            _ = clipDelay.process(al.pointer, ar.pointer, silent: false, into: al.pointer, ar.pointer, frames: block)
                            _ = master.process(al.pointer, ar.pointer, silent: false, into: al.pointer, ar.pointer, frames: block)
                            for i in 0..<block {
                                if clickAt == nil && cl.pointer[i] != 0 { clickAt = frame + Int64(i) }
                                if audioAt == nil && al.pointer[i] != 0 { audioAt = frame + Int64(i) }
                            }
                            frame += Int64(block)
                        } while frame <= start + Int64(pdc)
                        check(clickAt == start + Int64(pdc) && audioAt == clickAt,
                              "first audible click and imported impulse align exactly: sr=\(sr) bpm=\(bpm) bf=\(block) pdc=\(pdc) beat=\(beat); got \(String(describing: audioAt)), \(String(describing: clickAt))")
                    }
                }
            }
            // Count-in: first click after preroll, next downbeat immediately at take start,
            // independent of buffer boundaries. Render a complete count, not a fixed 4/4 tempo.
            let takeStart = AudioEngine.frame(atBeat: 0, framesPerBeat: fpb)
            let preroll = Int64(AudioEngine.countInPreRollSeconds * sr)
            let countOrigin = AudioEngine.takeStartFrame(recordFrom: takeStart, countInBeats: 4, framesPerBeat: fpb, preRollFrames: preroll)
            var at = countOrigin, count: [Int64] = []
            while at < takeStart + Int64(block) {
                AudioEngine.forEachCountInClick(position: at, frames: block, recordFrom: takeStart, beats: 4, framesPerBeat: fpb) { frame, _ in
                    count.append(at + Int64(frame))
                }
                at += Int64(block)
            }
            check(count.count == 4 && count.first == countOrigin + preroll && count.last == takeStart - AudioEngine.frame(atBeat: 1, framesPerBeat: fpb),
                  "count-in stays on grid through its last beat")
            // A cycle split lands back on the first frame (not a truncated/advanced frame).
            let loopFrom = AudioEngine.frame(atBeat: 4, framesPerBeat: fpb)
            let loopTo = AudioEngine.frame(atBeat: 8, framesPerBeat: fpb)
            let split = AudioEngine.framesToCycleEnd(block, position: loopTo - 3, playing: true,
                                                    cycleOn: true, cycleStart: loopFrom, cycleEnd: loopTo)
            var first: [Int64] = []
            AudioEngine.forEachMetronomeStep(position: loopFrom, frames: block - split, framesPerStep: fpb / 4) { offset, step in
                if offset == 0 { first.append(step) }
            }
            check(split == 3 && first == [16], "exact downbeat remains at cycle start after a split")
        }
    }
}

// New run while the old click is still pending in a long delay: no ghost click before
// the new run's aligned downbeat. O(1) invalidation is also used when PDC length changes.
for d in [1, 127, 2304, VariableDelay.capacity - 1] {
    let click = MetronomeClick(); click.prepare(sampleRate: 48000)
    let line = VariableDelay(); line.setDelay(d)
    let cl = SampleBuffer(capacity: 256), cr = SampleBuffer(capacity: 256)
    click.schedule(frame: 0, hz: 784, level: 1)
    click.render(frames: 1, tone: 0.33, volume: 1, left: cl.pointer, right: cr.pointer)
    _ = line.process(cl.pointer, cr.pointer, silent: false, frames: 1)
    click.schedule(frame: 0, hz: 400, level: 1) // an old queued click too
    click.reset(); line.reset()
    check(!click.isBusy && !line.isBusy && line.delay == d, "new run invalidates old click and delay")
    // An impulse into the actual line must not read any stale samples.
    var at = 0, detected: [Int] = []
    while at <= d {
        cl.clear(256); cr.clear(256)
        if at == 0 { cl.pointer[0] = 1; cr.pointer[0] = 2 }
        _ = line.process(cl.pointer, cr.pointer, silent: at > 0, frames: 256)
        for i in 0..<256 where cl.pointer[i] != 0 || cr.pointer[i] != 0 {
            detected.append(at + i)
            check(cl.pointer[i] == 1 && cr.pointer[i] == 2, "only new stereo impulse survives")
        }
        at += 256
    }
    check(detected == [d], "delay after transport reset starts exactly at its new arrival")
    line.setDelay(d == 1 ? 3 : 1)
    check(!line.isBusy, "delay length change invalidates old history")
}

print("transport timing: \(passed) passed")
