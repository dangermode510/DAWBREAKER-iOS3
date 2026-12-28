import Foundation
var failures = 0
func check(_ ok: Bool, _ label: String) { print((ok ? "ok " : "FAIL ") + label); if !ok { failures += 1 } }
let clock = HostClockBox()
ModuleClock.host = clock
let rate = 48_000.0
func render(_ dsp: KitEffectDSP, _ ix: KitIndex, _ settings: [String:Double], tempo: Double, input: (Int) -> (Float,Float), sampleRate: Double = 48_000) -> [Float] {
    clock.tempo = tempo
    let block = 256, count = Int(sampleRate * 3)
    dsp.prepare(sampleRate: sampleRate, maximumFrames: block)
    let values = ix.values(from: settings)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { l.deallocate(); r.deallocate() }
    var result = [Float](repeating: 0, count: count)
    for at in stride(from: 0, to: count, by: block) {
        let n = min(block, count-at)
        for i in 0..<n { (l[i], r[i]) = input(at+i) }
        values.withUnsafeBufferPointer { dsp.process(StereoBlock(left: l, right: r, frames: n), KitValues(base: $0.baseAddress!)) }
        for i in 0..<n { result[at+i] = l[i] }
    }
    return result
}
func first(_ y: [Float]) -> Int { y.indices.dropFirst().first { abs(y[$0]) > 1e-7 } ?? y.count }
func rms(_ x: [Float], _ from: Int, _ to: Int) -> Double { sqrt(x[from..<to].reduce(0.0) { $0 + Double($1)*Double($1) } / Double(to-from)) }
let impulse: (Int) -> (Float,Float) = { $0 == 0 ? (0.5,0.5) : (0,0) }
let phrase: (Int) -> (Float,Float) = { i in
    let x: Float = i < 48000 ? 0.45 * sinf(2 * Float.pi * 310 * Float(i) / Float(rate)) : 0
    return (x,x)
}
for (name, ix, make) in [("halo", Halo.ix, { HaloDSP() as KitEffectDSP }), ("al", Afterlife.ix, { AfterlifeDSP() as KitEffectDSP })] {
    let wet = [name+".mix": 100.0]
    let sync = wet.merging([name+".sync": 8]) { _,b in b }
    let fast = render(make(), ix, sync, tempo: 120, input: impulse)
    let slow = render(make(), ix, sync, tempo: 60, input: impulse)
    check(first(fast) < fast.count && abs(first(slow)-first(fast)-12000) <= 8, "\(name) tempo-synced pre-delay delta 12000 samples, measured \(first(slow)-first(fast))")
    let half = render(make(), ix, sync, tempo: 120, input: impulse, sampleRate: 24_000)
    check(abs(first(half)*2-first(fast)) < 64, "\(name) rate-scaled timing")
    let base = render(make(), ix, wet, tempo: 120, input: phrase)
    let duck = render(make(), ix, wet.merging([name+".duck": 24, name+".duckThreshold": -36, name+".duckRelease": 100]) { _,b in b }, tempo: 120, input: phrase)
    let on = rms(duck, 24000, 48000) / max(1e-12, rms(base, 24000, 48000))
    let tail = rms(duck, 84000, 96000) / max(1e-12, rms(base, 84000, 96000))
    check(on < 0.15 && tail > 0.95, "\(name) wet ducker during input \(on), restored tail \(tail)")
    let mixZero = [name+".mix":0.0,name+".duck":24,name+".sync":8,name+".duckThreshold":-60]
    let dry = render(make(), ix, mixZero, tempo: 120, input: phrase)
    check(dry.indices.allSatisfy { dry[$0].bitPattern == phrase($0).0.bitPattern }, "\(name) 0% mix remains bit-exact dry")
    check(render(make(),ix,wet,tempo:120,input:phrase) == base, "\(name) default/instance isolation")
    let cuts = name == "halo" ? [name+".lowcut":1000.0,name+".highcut":1000.0] : [name+".wetLow":1000.0,name+".wetHigh":1000.0]
    let eq = render(make(),ix,wet.merging(cuts){_,b in b}, tempo:120,input:phrase)
    check(rms(eq,24000,48000) < rms(base,24000,48000)*0.4, "\(name) wet HP/LP attenuates 310Hz")
}

for (name,ix,make) in [("halo",Halo.ix,{ HaloDSP() as KitEffectDSP }),("al",Afterlife.ix,{ AfterlifeDSP() as KitEffectDSP })] {
    let dsp=make(), fs=44100.0, block=256
    dsp.prepare(sampleRate:fs,maximumFrames:block)
    var values=ix.values(from:[name+".sync":8,name+".mix":100])
    let l=UnsafeMutablePointer<Float>.allocate(capacity:block),r=UnsafeMutablePointer<Float>.allocate(capacity:block)
    defer { l.deallocate();r.deallocate() }
    var finite=true, peak:Float=0
    for b in 0..<360 {
        if b==80 { clock.tempo=60 }
        if b==160 { values[ix[name+".sync"]]=0 }
        if b==240 { values[ix[name+".sync"]]=3; clock.tempo=120 }
        for i in 0..<block { let x=0.2*sinf(Float(b*block+i)*0.05);l[i]=x;r[i]=x*0.6 }
        values.withUnsafeBufferPointer { dsp.process(StereoBlock(left:l,right:r,frames:block),KitValues(base:$0.baseAddress!)) }
        for i in 0..<block { finite=finite && l[i].isFinite && r[i].isFinite; peak=max(peak,abs(l[i]),abs(r[i])) }
    }
    check(finite && peak<2,"\(name) live tempo/free/new division, stereo 44.1 kHz: finite bounded output")
}
var d = ReverbDucking()
d.configure(depthDB:24,thresholdDB:-24,releaseMS:100,sampleRate:rate)
var gain:Float=1
for _ in 0..<4800 { gain = d.gain(0.5,-0.5) }
check(abs(gain - powf(10,-24/20)) < 0.0001, "stereo anti-phase input reaches 24 dB duck")
for _ in 0..<48000 { gain = d.gain(0,0) }
check(gain > 0.999, "ducker restores wet after release")

var eq = ReverbWetEQ()
eq.configure(low:20,high:20_000,rate:24_000)
var neutral = true
for i in 0..<480 {
    let x = sinf(Float(i)*0.2)
    let (a,b) = eq.wet(x,-x)
    neutral = neutral && a.bitPattern == x.bitPattern && b.bitPattern == (-x).bitPattern
}
check(neutral,"neutral wet EQ bit exact at 24 kHz, both channels")
eq.configure(low:1000,high:1000,rate:24_000)
var last: Float = 0, maxJump: Float = 0
for _ in 0..<480 {
    let (a,b) = eq.wet(0.1, -0.1)
    maxJump = max(maxJump,abs(a-last)); last = a
    if !a.isFinite || !b.isFinite { failures += 1 }
}
eq.configure(low:20,high:20_000,rate:24_000)
for _ in 0..<480 { let (a,b)=eq.wet(0.1,-0.1); maxJump=max(maxJump,abs(a-last));last=a; if !a.isFinite || !b.isFinite { failures+=1 } }
check(last == 0.1 && maxJump < 0.2, "live EQ enable/disable returns to exact neutral, max jump \(maxJump)")

// The real host SlotNode must survive the maximum synced delay when the input is a single hit.
clock.tempo = 20
for (name,ix,dsp) in [("halo",Halo.ix,HaloDSP() as KitEffectDSP),("al",Afterlife.ix,AfterlifeDSP() as KitEffectDSP)] {
    let values=ix.values(from:[name+".sync":9,name+".mix":100])
    let proc=KitEffectProcessor(typeID:name == "halo" ? "danger.halo" : "danger.afterlife",index:ix,dsp:dsp,mailbox:KitMailbox(values:values))
    let block=256
    proc.prepare(sampleRate:rate,maximumFrames:block)
    let slot=SlotNode(instanceID:UUID(),processor:proc,correlated:true,maximumFrames:block)
    slot.configureSmoothing(sampleRate:rate)
    let l=UnsafeMutablePointer<Float>.allocate(capacity:block),r=UnsafeMutablePointer<Float>.allocate(capacity:block)
    defer { l.deallocate();r.deallocate() }
    var late:Float=0
    let began=Date()
    for b in 0..<700 {
        l.update(repeating:0,count:block);r.update(repeating:0,count:block)
        if b==0 { l[0]=0.5;r[0]=0.5 }
        slot.process(StereoBlock(left:l,right:r,frames:block))
        if b*block > Int(rate*2.2) { for i in 0..<block { late=max(late,abs(l[i]),abs(r[i])) } }
    }
    let cpu=Date().timeIntervalSince(began)/(Double(700*block)/rate)*100
    check(late > 1e-6,"\(name): actual SlotNode preserved late synchronized tail; CPU \(String(format:"%.3f",cpu))% Linux core")
    slot.setBypassed(true)
    for _ in 0..<128 {
        l.update(repeating:0,count:block);r.update(repeating:0,count:block)
        slot.process(StereoBlock(left:l,right:r,frames:block))
    }
    l.update(repeating:0.125,count:block);r.update(repeating:-0.25,count:block)
    slot.process(StereoBlock(left:l,right:r,frames:block))
    check(slot.inCircuit.isSettled && (0..<block).allSatisfy { l[$0]==0.125 && r[$0]==(-0.25) },"\(name): rack bypass exact stereo dry")
}
clock.tempo=120
AudioRandom.fixedSeed=0x5_70C
for (name,ix,make) in [("HALO",Halo.ix,{ HaloDSP() as KitEffectDSP }),("AFTERLIFE",Afterlife.ix,{ AfterlifeDSP() as KitEffectDSP })] {
    for setting in SoundLock.settings {
        let extras:Set<String> = ["sync","duck","duckThreshold","duckRelease","wetLow","wetHigh"]
        let values = ix.params.map { spec in extras.contains(String(spec.spec.id.rawValue.split(separator:".").last!)) ? spec.spec.defaultValue : SoundLock.value(spec.spec,setting.travel) }
        let entries = SoundLock.signals.map { sig -> String in
            let dsp=make()
            let proc=KitEffectProcessor(typeID:"soundlock",index:ix,dsp:dsp,mailbox:KitMailbox(values:values))
            proc.prepare(sampleRate:SoundLock.rate,maximumFrames:SoundLock.maxBlock)
            return SoundLock.effect(sig) { l,r,n in proc.process(StereoBlock(left:l,right:r,frames:n)) }
        }
        SoundLock.line("kit/\(name)",setting.name,entries)
    }
}
exit(failures == 0 ? 0 : 1)
