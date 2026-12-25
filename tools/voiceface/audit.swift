// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

var failures = 0
func require(_ condition: Bool, _ description: String) {
    print((condition ? "PASS " : "FAIL ") + description)
    if !condition { failures += 1 }
}

let rate = 48_000.0
let frames = 256
func run(_ shape: Bool, _ left: Float, _ right: Float) {
    let index = shape ? Shapeshift.ix : PitchLine.ix
    let dsp: KitEffectDSP = shape ? ShapeshiftDSP.inMode(0) : PitchLineDSP.inMode(0)
    var values = index.defaults
    if shape {
        values[Shapeshift.harmony(1)] = 1
        values[Shapeshift.pitch] = 12
        values[Shapeshift.harmonyMode] = 1
        values[Shapeshift.harmony(1)+1] = 7
    }
    let box = KitMailbox(values: values)
    let processor = KitEffectProcessor(typeID: shape ? Shapeshift.typeID : "danger.pitchline",
                                       index: index, dsp: dsp, mailbox: box)
    processor.prepare(sampleRate: rate, maximumFrames: frames)
    let rings = box.faceTap.open(), otherWindow = box.faceTap.open()
    var l = [Float](repeating: 0, count: frames), r = l
    var copied = [Float](repeating: 0, count: frames * 2)
    var mark1 = rings.input.written, mark2 = otherWindow.input.written
    for block in 0..<100 {
        for i in 0..<frames {
            let x = Float(0.2 * sin(2 * Double.pi * 220 * Double(block*frames+i) / rate))
            l[i] = left * x
            r[i] = right * x
        }
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            let audio = StereoBlock(left: lp.baseAddress!, right: rp.baseAddress!, frames: frames)
            processor.process(audio)
            processor.observeSlotOutput(audio)
        }}
    }
    let m = box.readMeters(), name = shape ? "SHAPESHIFT" : "PITCHLINE"
    let label = "\(name) L=\(left), R=\(right)"
    if left == 0 && right == 0 {
        require(m[0] == 0, label + " silent input has no detected note")
    } else {
        require(abs(m[0] - 57) < 0.5, label + " detects A3 from real DSP (\(m[0]))")
        if shape {
            require(abs(m[3] - 69) < 0.5 && abs(m[4] - 64) < 0.7 && m[5] == -1,
                    label + " lead and enabled harmony publish real shifted pitches; disabled voice stays off (\(m[3]), \(m[4]), \(m[5]))")
        } else {
            require(m[1] >= 0 && m[3] > 0, label + " target and actual input level published")
        }
    }
    let a = copied.withUnsafeMutableBufferPointer { rings.input.copyNew(since: &mark1, into: $0.baseAddress!, maxPairs: frames) }
    box.faceTap.close()
    let b = copied.withUnsafeMutableBufferPointer { otherWindow.input.copyNew(since: &mark2, into: $0.baseAddress!, maxPairs: frames) }
    require(a == frames && b == frames && rings.output.written > 0, label + " two independent windows can read the same real slot")
    box.faceTap.close()
    let isolated = KitMailbox(values: index.defaults)
    require(isolated.readMeters().allSatisfy { $0 == 0 }, label + " no meter data leaks to a separate slot")
}

for shape in [false, true] {
    for (l, r) in [(1,1), (1,0), (0,1), (1,-1), (0,0)] as [(Float, Float)] { run(shape, l, r) }
}
exit(failures == 0 ? 0 : 1)
