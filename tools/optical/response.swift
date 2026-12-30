// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

var failures = 0, checked = 0
func check(_ ok: Bool, _ title: String) {
    checked += 1
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL") \(title)")
}
func db(_ v: Double) -> Double { 20 * log10(max(1e-15, v)) }
func rms(_ data: ArraySlice<Float>) -> Double {
    sqrt(data.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, data.count)))
}
func fmt(_ x: Double) -> String { String(format: "%.3f", x) }
struct Model {
    let name: String, index: KitIndex, make: () -> KitEffectDSP, settings: [String:Double]
}
let opto = Model(name:"OPTO", index:CompOpto.ix, make:{CompOptoDSP()}, settings:["opto.peak":85, "opto.gain":50])
let optical = Model(name:"OPTICAL", index:Optical.ix, make:{OpticalDSP()}, settings:["optical.threshold":-35,"optical.ratio":8,"optical.timing":2,"optical.attack":10,"optical.release":10000,"optical.gain":0])
final class Rig {
    let dsp: KitEffectDSP, p: KitEffectProcessor, slot: SlotNode
    let fs: Double, block: Int
    let l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>, kl: UnsafeMutablePointer<Float>, kr: UnsafeMutablePointer<Float>
    let m: UnsafeMutablePointer<Float>
    var phase = 0
    private var values: [Double]
    private let index: KitIndex
    init(_ model: Model, fs: Double = 48000, block: Int = 256, extra:[String:Double] = [:]) {
        self.fs = fs; self.block = block
        dsp = model.make()
        index = model.index; values = model.index.defaults
        for (key, value) in model.settings.merging(extra, uniquingKeysWith: { _,b in b }) { values[index[key]]=value }
        p = KitEffectProcessor(typeID:"danger."+model.name.lowercased(), index:model.index, dsp:dsp, mailbox:KitMailbox(values:values))
        p.prepare(sampleRate:fs, maximumFrames:block); p.reset()
        slot = SlotNode(instanceID:UUID(), processor:p, correlated:true, maximumFrames:block)
        slot.configureSmoothing(sampleRate:fs)
        l = .allocate(capacity:block); r = .allocate(capacity:block)
        kl = .allocate(capacity:block); kr = .allocate(capacity:block)
        m = .allocate(capacity:64); m.initialize(repeating:0,count:64)
    }
    deinit { l.deallocate(); r.deallocate(); kl.deallocate(); kr.deallocate(); m.deallocate() }
    // Same publication path as face knob/switch edits. The host automation path
    // needs its lane mask enabled instead and must not be mistaken for a face edit.
    func set(_ id:String,_ value:Double) {
        values[index[id]] = value
        p.mailbox.publish(values)
    }
    func automate(_ id:String,_ value:Double) {
        var enabled = [Bool](repeating:false,count:index.count)
        enabled[index[id]]=true
        p.mailbox.setAutomated(enabled)
        // Consume the new mask before posting a lane value.
        _=run(0.01,amplitude:0.1,direct:true)
        p.setParameter(ParameterID(id),value:value)
    }
    func run(_ seconds:Double, amplitude:Double, hz:Double=1000, key:Double?=nil, rightGain:Float=1, direct:Bool=false,
             mutate:((Int,Float)->Float)?=nil, control:((Int)->Void)?=nil) -> [Float] {
        var output = [Float](); let frames = Int(fs*seconds); output.reserveCapacity(frames)
        var off = 0
        while off < frames {
            let n = min(block,frames-off)
            control?(off)
            for i in 0..<n {
                let x = Float(amplitude * sin(2 * .pi * hz * Double(phase+i)/fs))
                l[i] = mutate?(off+i,x) ?? x; r[i]=l[i]*rightGain
                kl[i] = Float((key ?? 0)*sin(2 * .pi * 110 * Double(phase+i)/fs)); kr[i] = -kl[i]
            }
            if key != nil { p.setSidechain(left:UnsafePointer(kl),right:UnsafePointer(kr),frames:n) }
            let b = StereoBlock(left:l,right:r,frames:n)
            if direct { p.process(b) } else { slot.process(b) }
            output.append(contentsOf:UnsafeBufferPointer(start:l,count:n))
            phase += n; off += n
        }
        dsp.meter(m)
        return output
    }
    /// Optional privately provided stereo test material. No file or samples are ever written.
    func vocal(_ input: [Float]) -> ([Float], Float, Float) {
        let frames = input.count / 2
        var output = [Float](); output.reserveCapacity(input.count)
        var peakGR: Float = 0, sumGR: Double = 0
        for off in stride(from: 0, to: frames, by: block) {
            let n = min(block, frames - off)
            for i in 0..<n { l[i] = input[2 * (off+i)]; r[i] = input[2 * (off+i)+1] }
            slot.process(StereoBlock(left:l,right:r,frames:n))
            let gr = reduction
            peakGR = max(peakGR, gr); sumGR += Double(gr) * Double(n)
            for i in 0..<n { output.append(l[i]); output.append(r[i]) }
        }
        return (output, peakGR, Float(sumGR / Double(max(1, frames))))
    }
    var reduction:Float { -dsp.gainReductionDB }
}
for model in [opto,optical] {
    for fs in [44100.0,48000,96000] {
        // Compression is audible and ignores stereo polarity; key never leaks into program.
        let a = Rig(model,fs:fs), b = Rig(model,fs:fs), c = Rig(model,fs:fs)
        let steady = a.run(1.5,amplitude:0.3)
        let anti = b.run(1.5,amplitude:0.3,rightGain:-1)
        check(steady.allSatisfy{$0.isFinite} && anti.allSatisfy{$0.isFinite} && abs(db(rms(steady.suffix(Int(fs/4))))-db(rms(anti.suffix(Int(fs/4)))))<0.01 && a.reduction>3, "\(model.name) \(Int(fs)) stereo peak linkage: \(fmt(Double(a.reduction))) dB GR")
        let noKey = c.run(2,amplitude:0.03,key:0,direct:true)
        let keyed = c.run(2,amplitude:0.03,key:0.75,direct:true)
        let leak = c.run(1,amplitude:0,key:0.75,direct:true)
        check(db(rms(keyed.suffix(Int(fs/4))))<db(rms(noKey.suffix(Int(fs/4))))-3 && rms(leak.suffix(Int(fs/4)))<1e-5,
            "\(model.name) \(Int(fs)) external key reduction \(fmt(db(rms(noKey.suffix(Int(fs/4))))-db(rms(keyed.suffix(Int(fs/4)))))) dB, no key leakage")
        // Long optical recovery must run while silent even in the real sleeping insert.
        let host = Rig(model,fs:fs), reference = Rig(model,fs:fs)
        _ = host.run(8,amplitude:0.8); _ = reference.run(8,amplitude:0.8,direct:true)
        _ = host.run(12,amplitude:0); _ = reference.run(12,amplitude:0,direct:true)
        // Weak input is below the compression threshold of this heavily charged program.
        let after = host.run(0.25,amplitude:0.002), expected = reference.run(0.25,amplitude:0.002,direct:true)
        let difference = db(rms(after.suffix(Int(fs/10))))-db(rms(expected.suffix(Int(fs/10))))
        check(abs(difference)<0.2, "\(model.name) \(Int(fs)) recovery after silence: rack vs continuous \(fmt(difference)) dB")
        let poison = Rig(model,fs:fs,extra:model.name=="OPTO" ? ["opto.peak":0]:["optical.threshold":21])
        let bad = poison.run(0.25,amplitude:0.2,mutate:{ i,x in i==10 ? .nan : i==20 ? .infinity : i==30 ? -.infinity : x })
        let recovered = poison.run(0.5,amplitude:0.2)
        check(bad.allSatisfy{$0.isFinite} && recovered.allSatisfy{$0.isFinite} && abs(db(rms(recovered.suffix(Int(fs/4))))-db(0.2/sqrt(2)))<0.8, "\(model.name) \(Int(fs)) non-finite payload recovery: \(fmt(db(rms(recovered.suffix(Int(fs/4)))))) dBFS")
    }
}
// The long tails are finite, not an always-awake workaround. Compare a charged
// but sleeping insert with the continuously clocked reference after its full
// sleep horizon, even at the slowest release setting.
for model in [opto,optical] {
    let rig=Rig(model), reference=Rig(model)
    _=rig.run(20,amplitude:0.8); _=reference.run(20,amplitude:0.8,direct:true)
    let silence=rig.dsp.silentTailSeconds+4
    _=rig.run(silence,amplitude:0); _=reference.run(silence,amplitude:0,direct:true)
    let asleep = rig.slot.isAsleep
    let f=rig.run(0.25,amplitude:0.002), g=reference.run(0.25,amplitude:0.002,direct:true)
    let remaining=abs(db(rms(f.suffix(4800)))-db(rms(g.suffix(4800))))
    check(asleep && remaining<0.15, "\(model.name) eventually sleeps; after \(fmt(silence))s silence wake residual \(fmt(remaining)) dB")
}
// Internal OPTO IN/POWER are independent of the rack's bypass.
for control in ["opto.in","opto.power"] {
    let rig = Rig(opto), ref = Rig(opto)
    _ = rig.run(8,amplitude:0.8)
    // IN leaves the powered circuit alive. POWER comes back cold, as OPTICAL
    // does; comparing with a still-charged reference would reject correct behavior.
    if control == "opto.in" { _ = ref.run(8,amplitude:0.8,direct:true) }
    rig.set(control,0)
    _ = rig.run(12,amplitude:0,direct:true); _ = ref.run(12,amplitude:0,direct:true)
    rig.set(control,1)
    let out = rig.run(0.25,amplitude:0.002,direct:true), ideal = ref.run(0.25,amplitude:0.002,direct:true)
    let diff = db(rms(out.suffix(4800)))-db(rms(ideal.suffix(4800)))
    check(abs(diff)<0.3, "OPTO \(control) after 12s silent bypass vs correct recovered/cold ref \(fmt(diff)) dB")
}
// Real automation mask and parameter update, swept on a continuous signal.
for model in [opto,optical] {
    let isOpto = model.name == "OPTO"
    let start:[String:Double] = isOpto ? ["opto.peak":0] : ["optical.threshold":21]
    let rig=Rig(model,extra:start)
    let dry=rig.run(1,amplitude:0.2)
    rig.automate(isOpto ? "opto.peak" : "optical.threshold", isOpto ? 55 : -15)
    let wet=rig.run(2,amplitude:0.2)
    let before=rig.reduction
    rig.set(isOpto ? "opto.gain" : "optical.gain", isOpto ? 65 : 6)
    let makeup=rig.run(2,amplitude:0.2)
    check(db(rms(wet.suffix(4800))) < db(rms(dry.suffix(4800)))-2 &&
          db(rms(makeup.suffix(4800))) > db(rms(wet.suffix(4800)))+2 && abs(rig.reduction-before)<0.6,
          "\(model.name) automation responds; makeup changes level but not detector (\(fmt(Double(before))) / \(fmt(Double(rig.reduction))) dB GR)")
}
// The output amplifier must not invert a waveform when the gain pot is turned up.
do {
    let rig = Rig(opto,extra:["opto.gain":100,"opto.peak":0])
    let x = rig.run(1,amplitude:0.95)
    let end = Array(x.suffix(4800))
    var fundamental = 0.0, positive = 0.0, negative = 0.0
    for i in end.indices {
        let ref=sin(2 * .pi * 1000 * Double(i)/48000)
        fundamental += Double(end[i])*ref
        if ref > 0.90 { positive += Double(end[i]) }
        if ref < -0.90 { negative += Double(end[i]) }
    }
    check(positive>0 && negative<0 && fundamental>0, "OPTO hot makeup amplifier polarity: positive crest \(fmt(positive)), negative crest \(fmt(negative)), fundamental \(fmt(fundamental))")
}
// Test the switch at the least favorable instant, at a loud held waveform crest.
do {
    for id in ["opto.in","opto.power"] {
        let rig = Rig(opto,block:1)
        _ = rig.run(1,amplitude:0.5,hz:200)
        let out = rig.run(0.08,amplitude:0.5,hz:200, control:{ off in
            if off == 60 { rig.set(id,0) }
            if off == 1980 { rig.set(id,1) }
        })
        let worst = zip(out.dropFirst(), out).map { abs($0-$1) }.max() ?? 1
        // The input's largest ordinary step is 0.0131; allow a small color contribution.
        let dryMiddle = rms(out[1000..<1750]), wetEnd = rms(out[2800..<3840])
        check(worst < 0.04 && abs(db(dryMiddle)-db(0.5/sqrt(2)))<0.4 && wetEnd < 0.8*dryMiddle,
            "OPTO \(id) switch step \(fmt(Double(worst))), settled dry/wet RMS \(fmt(db(dryMiddle)))/\(fmt(db(wetEnd))) dBFS")
    }
}
// Optional private source (float32 WAV, 48 kHz stereo); no audio is stored or transmitted.
// This makes the same real DSP testable against user-provided vocals without adding recordings
// to source control or requiring private material in CI.
if let path = ProcessInfo.processInfo.environment["OPTICAL_PRIVATE_VOCAL_WAV"] {
    let data = try Data(contentsOf: URL(fileURLWithPath:path))
    func u16(_ off:Int)->Int { Int(data[off]) | Int(data[off+1]) << 8 }
    func u32(_ off:Int)->UInt32 { UInt32(data[off]) | UInt32(data[off+1]) << 8 | UInt32(data[off+2]) << 16 | UInt32(data[off+3]) << 24 }
    guard data.count > 44, String(data:data[0..<4],encoding:.ascii) == "RIFF",
          String(data:data[8..<12],encoding:.ascii) == "WAVE" else { fatalError("Expected private RIFF/WAVE") }
    var offset=12, valid=false, samples:[Float]=[]
    while offset + 8 <= data.count {
        let size=Int(u32(offset+4)), begin=offset+8
        guard size<=data.count-begin else { fatalError("Incomplete private WAV") }
        switch String(data:data[offset..<offset+4],encoding:.ascii) {
        case "fmt ":
            valid=size>=16 && u16(begin)==3 && u16(begin+2)==2 && u32(begin+4)==48000 && u16(begin+14)==32
        case "data":
            if valid && size%8==0 {
                samples.reserveCapacity(size/4)
                for i in stride(from:begin,to:begin+size,by:4) { samples.append(Float(bitPattern:u32(i))) }
            }
        default: break
        }
        offset=begin+size+size%2
    }
    guard valid,!samples.isEmpty,samples.allSatisfy({$0.isFinite}) else { fatalError("Expected finite 48k stereo float WAV") }
    let inputDB=db(rms(samples[...]))
    print("Private vocal aggregate: \(samples.count/2) frames, RMS \(fmt(inputDB)) dBFS; peak \(fmt(db(Double(samples.map(abs).max() ?? 0)))) dBFS")
    let presets:[(Model,[String:Double],String)] = [
        (opto,["opto.peak":55,"opto.mode":0],"compress 55"),
        (opto,["opto.peak":55,"opto.mode":1],"limit 55"),
        (optical,["optical.threshold":0,"optical.ratio":4,"optical.timing":1,"optical.attack":4,"optical.release":180],"rap preset, gain 0"),
        (optical,["optical.threshold":-4,"optical.ratio":6,"optical.timing":2,"optical.attack":10,"optical.release":600],"manual 10/600 ms")
    ]
    for (model, settings, desc) in presets {
        let rig=Rig(model,extra:settings)
        let (out,peakGR,meanGR)=rig.vocal(samples)
        let outDB=db(rms(out[...]))
        let p=db(Double(out.map(abs).max() ?? 0))
        let tail=rig.run(4,amplitude:0)
        check(out.allSatisfy{$0.isFinite} && outDB<inputDB && outDB>inputDB-35 && peakGR>1 && rms(tail.suffix(4800))<1e-5,
            "Private vocal \(model.name) \(desc): RMS \(fmt(outDB)) dBFS, peak \(fmt(p)) dBFS, max/mean-block GR \(fmt(Double(peakGR)))/\(fmt(Double(meanGR))) dB, recovery GR \(fmt(Double(rig.reduction))) dB")
    }
}
print("Optical response: \(checked-failures)/\(checked) passed")
exit(failures == 0 ? 0 : 1)
