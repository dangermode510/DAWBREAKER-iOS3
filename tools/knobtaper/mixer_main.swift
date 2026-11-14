import Foundation
// The mixer strip: FADER, PAN, SPREAD (Pan Options › Stereo Pan), INPUT TRIM and an aux SEND,
// each audited by Taper (READOUT, TRAVEL, EVEN, RESPONSE) on the channel strip's own code
// (ChannelNode's fader, pan and send loops lifted from Engine/AudioGraph.swift, with its glide
// settings), 256-frame blocks, the program material in. Each control is judged on its own
// travel and readout as the mixer draws it: the fader on LongFader's console curve read with
// StripLevel, pan and spread on their knobs, trim on the inspector's spec, the send on its knob
// read in dB (SendLevel). INPUT TRIM runs ChannelNode.renderStrip's trim loop (one gain step a
// sample, the same SmoothedValue); the strip's console is left out.
// KT_ONLY=FADER|PAN|SPREAD|INPUT TRIM|SEND for one, KT_SKIP=travel|response.
let env = ProcessInfo.processInfo.environment
let only = env["KT_ONLY"], skipPart = env["KT_SKIP"] ?? ""

/// One strip control: its travel (0 … 1 of the knob or fader) as the UI turns it into the value
/// the strip gets, the UI's readout, and how the value reaches the node.
struct Control {
    let spec: ParameterSpec
    let text: (Double) -> String
    let apply: (ChannelNode, Double) -> Void
}

let travel = { (id: ParameterID, label: String, d: Double) in ParameterSpec(id: id, label: label, minimum: 0, maximum: 1, defaultValue: d, unit: .none) }
let trimSpec = ParameterSpec(id: "track.trim", label: "INPUT TRIM", minimum: -24, maximum: 24, defaultValue: 0, unit: .decibels)   // UI/MixerView.swift
let sendSpec = ParameterSpec(id: SendLevel.parameterID, label: "SEND", minimum: 0, maximum: 1, defaultValue: 0, unit: .none)       // UI/SendsView.swift
let controls: [Control] = [
    Control(spec: travel("mixer.fader", "FADER", LongFader.position(forDecibels: 0)),
            text: { StripLevel.text(LongFader.decibels(forPosition: $0)) + " dB" },
            apply: { n, u in n.fader.set(Gain.linear(fromDecibels: LongFader.decibels(forPosition: u))) }),
    Control(spec: travel("mixer.pan", "PAN", 0.5), text: { PanReadout.text($0 * 2 - 1) }, apply: { n, u in n.pan.set(u * 2 - 1) }),
    Control(spec: travel("mixer.spread", "SPREAD", 1), text: { "\(Int(($0 * 100).rounded()))%" },
            apply: { n, u in n.stereoPan = true; n.stereoWidth.set(u) }),
    Control(spec: trimSpec, text: { trimSpec.formatted($0) }, apply: { n, v in n.trim.set(Gain.linear(fromDecibels: v)) }),
    Control(spec: sendSpec, text: { SendLevel.text($0) }, apply: { n, v in n.sends[0].set(v); n.sendMode[0] = .postPan }),
]

/// The strip's output (or the send's, for SEND) with the control at `start`, jumping to `jump`
/// at `Taper.jumpFrame`; `instant`: every smoothed value lands at once (the reference).
func render(_ c: Control, _ start: Double, jump: Double? = nil, instant: Bool = false, _ input: ([Float], [Float])) -> ([Float], [Float]) {
    let n = ChannelNode(kind: .audio, maximumFrames: Taper.frames), bus = ChannelNode(kind: .bus, maximumFrames: Taper.frames)
    n.configureSmoothing(sampleRate: Taper.rate)
    let isSend = c.spec.id == sendSpec.id
    if isSend { n.sends[0].set(0); n.sendMode[0] = .postPan }
    c.apply(n, start)
    n.trim.snap(); n.fader.snap(); n.pan.snap(); n.stereoWidth.snap(); n.sends[0].snap()
    var l = input.0, r = input.1
    var i = 0
    while i < l.count {
        if let jump, i == Taper.jumpFrame {
            c.apply(n, jump)
            if instant { n.trim.snap(); n.fader.snap(); n.pan.snap(); n.stereoWidth.snap(); n.sends[0].snap() }
        }
        let m = min(Taper.frames, l.count - i)
        let pl = n.left.pointer, pr = n.right.pointer
        for k in 0..<m { pl[k] = l[i + k]; pr[k] = r[i + k] }
        if !(n.trim.isSettled && n.trim.current == 1) { for k in 0..<m { let g = n.trim.step(); pl[k] *= g; pr[k] *= g } }   // renderStrip's trim loop
        n.renderFaderAndPan(frames: m, soloActive: false)
        if isSend {
            bus.left.clear(m); bus.right.clear(m)
            n.send(into: bus, index: 0, frames: m)
            for k in 0..<m { l[i + k] = bus.left.pointer[k]; r[i + k] = bus.right.pointer[k] }
        } else {
            for k in 0..<m { l[i + k] = pl[k]; r[i + k] = pr[k] }
        }
        i += m
    }
    return (l, r)
}

var failed: [String] = []
var audited = 0, notesCount = 0
print("== MIXER")
for c in controls where only == nil || only == c.spec.label {
    let s = c.spec
    audited += 1
    Taper.face = { _, v, _ in c.text(v) }
    var problems = Taper.readout(s)
    var line = "  reads " + [0.0, 0.5, 1.0].map { Taper.text(s, s.denormalized($0), context: nil) }.joined(separator: " | ")
    let even = KnobClass.isAmount(s)
    if !skipPart.contains("travel") {
        let sw = Taper.sweep(even: even) { u in render(c, s.denormalized(u), Taper.music) }
        if sw.silent { line += "  travel n/a" } else {
            line += "  moved " + sw.line
            for q in sw.problems {
                if let why = KnobClass.travelExcuse(q, s, even: even, context: nil, renderSeconds: Double(Taper.count) / Taper.rate) { line += " (\(q): \(why))"; notesCount += 1; continue }
                if !even, let why = KnobClass.quietByDesign[s.id], q.hasPrefix("flat") || q.hasPrefix("1 %") { line += " (\(q): \(why))"; notesCount += 1; continue }
                problems.append(q)
            }
        }
    }
    if !skipPart.contains("response") {
        let rs = Taper.response { a, b, instant, input in render(c, s.denormalized(a), jump: b.map { s.denormalized($0) }, instant: instant, input) }
        line += rs.ms.map { String(format: "  response %.1f ms", $0) } ?? "  response n/a (keeps memory)"
        if rs.clickDB > -100 { line += String(format: " click %+.0f dB", rs.clickDB) }
        problems += rs.problems
    }
    print("  \(problems.isEmpty ? "ok  " : "FAIL") \(s.label) [\(s.id.rawValue)]\(line)")
    for q in problems { print("         \(q)") }
    if !problems.isEmpty { failed.append("MIXER \(s.label)") }
}
print("R KNOB TAPER (MIXER): \(audited) controls, \(failed.count) failing, \(notesCount) notes\(failed.isEmpty ? ": pass" : "")")
if !failed.isEmpty { exit(1) }
