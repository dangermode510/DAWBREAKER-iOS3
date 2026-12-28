import Foundation
let rate = 48_000.0, frames = 256
let clock = HostClockBox()
clock.tempo = 20
ModuleClock.host = clock
var failures = 0
func verify(_ ok: Bool, _ msg: String) {
    print((ok ? "ok " : "FAIL ") + msg)
    if !ok { failures += 1 }
}
func exercise(_ name: String, _ p: AudioProcessor, sync: ParameterID) {
    p.prepare(sampleRate: rate, maximumFrames: frames)
    p.setParameter(sync,value:9)
    p.reset()
    let slot = SlotNode(instanceID: UUID(), processor:p, correlated:true,maximumFrames:frames)
    slot.configureSmoothing(sampleRate:rate)
    let l=UnsafeMutablePointer<Float>.allocate(capacity:frames),r=UnsafeMutablePointer<Float>.allocate(capacity:frames)
    defer { l.deallocate();r.deallocate() }
    var late: Float=0, first:Float=0
    let begin=Date()
    for block in 0..<700 {
        l.update(repeating:0,count:frames);r.update(repeating:0,count:frames)
        if name=="GATED REVERB" && block<5 {
            for i in 0..<frames { let x=0.5*cosf(Float(block*frames+i)*0.05);l[i]=x;r[i]=x }
        } else if block==0 { l[0]=0.5;r[0]=0.5 }
        slot.process(StereoBlock(left:l,right:r,frames:frames))
        if block==0 { first=l[0] }
        if block*frames > Int(rate*2.2) { for i in 0..<frames { late=max(late,abs(l[i]),abs(r[i])) } }
    }
    let cpu=Date().timeIntervalSince(begin)/(Double(700*frames)/rate)*100
    verify(first.isFinite && late > 1e-6,"\(name): actual SlotNode retained 2.25s delayed wet output \(late); CPU \(String(format:"%.3f",cpu))% Linux core")
    slot.setBypassed(true)
    // The rack uses a 30 ms exponential time constant, not the total settle duration.
    // At 1e-6 this needs about 0.415 s; render 0.68 s, then require bit-exact dry.
    for _ in 0..<128 {
        l.update(repeating:0,count:frames);r.update(repeating:0,count:frames)
        slot.process(StereoBlock(left:l,right:r,frames:frames))
    }
    l.update(repeating:0.125,count:frames);r.update(repeating:-0.25,count:frames)
    slot.process(StereoBlock(left:l,right:r,frames:frames))
    verify(slot.inCircuit.isSettled && (0..<frames).allSatisfy { l[$0]==0.125 && r[$0] == -0.25 },"\(name): bypass dry exact, both channels")
}
for d in EffectCatalog.all where d.category == .reverb {
    let id=d.parameters.first { $0.id.rawValue.hasSuffix(".reverbSync") }!.id
    exercise(d.displayName,d.make(),sync:id)
}
exit(failures==0 ? 0:1)
