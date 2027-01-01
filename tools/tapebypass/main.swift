import Foundation
// Actual descriptor -> ModuleBase -> FXModule -> TapeCassetteModule. No mocked DSP.

func tapebypassAudit() {
    var checks=0, failed=0
    func check(_ ok: Bool, _ message: String) {
        checks += 1
        if !ok { failed += 1; if failed < 20 { print("FAIL",message) } }
    }
    let params: [String:Double] = ["tc.saturation":6,"tc.wow":0,"tc.flutter":0,"tc.noise":0]
    func make(_ sr: Double, _ bypass: Bool, modulation: Bool = false) -> AudioProcessor {
        AudioRandom.fixedSeed=0xDA0610
        let d=EffectCatalog.descriptor(for:"danger.tapecassette")!
        let p=d.make()
        p.prepare(sampleRate:sr,maximumFrames:1024)
        var values=params
        if modulation { values["tc.wow"]=2; values["tc.flutter"]=2; values["tc.noise"]=2 }
        for spec in d.parameters {p.setParameter(spec.id,value:spec.clamped(values[spec.id.rawValue] ?? spec.defaultValue))}
        p.setParameter(ParameterID("tc.bypass"),value:bypass ? 1:0);p.reset()
        return p
    }
    let patterns=[[1],[7],[31],[127],[256],[1024],[1,31,97,256,17,64,511,1024]]
    func source(_ sr: Double, _ n: Int) -> ([Float],[Float]) {
        let l=(0..<n).map { i -> Float in
            let t=Double(i)/sr
            return Float(0.21*sin(2*Double.pi*220*t)+0.09*sin(2*Double.pi*997*t))
        }
        let r=l.map{-0.63*$0}
        return (l,r)
    }
    func render(_ p:AudioProcessor, _ l0:[Float], _ r0:[Float], _ sizes:[Int], _ events:[(Int,Double)]) -> ([Float],[Float]) {
        var l=l0,r=r0
        var i=0, b=0, e=0
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            while i<l0.count {
                while e<events.count && events[e].0==i {
                    p.setParameter(ParameterID("tc.bypass"),value:events[e].1);e+=1
                }
                let next=e<events.count ? events[e].0 : l0.count
                let m=min(sizes[b%sizes.count],l0.count-i,next-i)
                precondition(m>0)
                p.process(StereoBlock(left:lp.baseAddress!+i,right:rp.baseAddress!+i,frames:m))
                i+=m;b+=1
            }
        }}
        return (l,r)
    }
    func exactDelay(_ x:[Float],_ y:[Float],_ d:Int,_ range:Range<Int>) -> Bool {
        range.allSatisfy{ i in y[i] == (i<d ? 0:x[i-d]) }
    }
    for sr in [44_100.0,48_000,96_000,192_000] {
        let n=Int(sr*0.5), (l,r)=source(sr,n), d=make(sr,true).latencySamples
        check(d==35,"reported latency at \(sr)")
        for pattern in patterns {
            let p=make(sr,true)
            let dry=render(p,l,r,pattern,[])
            check(exactDelay(l,dry.0,d,0..<n) && exactDelay(r,dry.1,d,0..<n),"saved bypass exact \(sr) \(pattern)")
            p.reset()
            let again=render(p,l,r,pattern,[])
            check(again.0==dry.0 && again.1==dry.1,"reset dry \(sr) \(pattern)")
        }
        let on=Int(sr*0.06), off=Int(sr*0.25), end=Int(sr*0.45), fade=Int(sr*0.025)+2
        let events=[(on,1.0),(off,0.0),(end,1.0)]
        let a=render(make(sr,false),l,r,[1],events)
        check(exactDelay(l,a.0,d,(on+fade)..<off) && exactDelay(r,a.1,d,(on+fade)..<off),"dynamic bypass held exact \(sr)")
        check(exactDelay(l,a.0,d,off..<(off+d)) && exactDelay(r,a.1,d,off..<(off+d)),"resume warms exact dry for reported latency \(sr)")
        check(exactDelay(l,a.0,d,(end+fade)..<n) && exactDelay(r,a.1,d,(end+fade)..<n),"return to bypass exact \(sr)")
        let wetRange=(off+d+fade)..<end
        check(wetRange.contains { abs(a.0[$0]-l[$0-d]) > 0.01 },"resume restores wet \(sr)")
        check(a.0.allSatisfy{$0.isFinite} && a.1.allSatisfy{$0.isFinite},"finite changes \(sr)")
        let maxStep=zip(a.0.dropFirst(),a.0).map{abs($0-$1)}.max() ?? 9
        check(maxStep<0.2,"no click / transition step \(sr) max \(maxStep)")
        for pat in patterns.dropFirst() {
            let b=render(make(sr,false),l,r,pat,events)
            check(a.0==b.0 && a.1==b.1,"partition parity \(sr) \(pat)")
        }
        // WOW, FLUTTER and NOISE must pause at exactly the same fade endpoint regardless
        // of buffer size; otherwise a hidden bypass tail changes their phase on resume.
        if sr == 48_000 || sr == 96_000 {
            let mod=render(make(sr,false,modulation:true),l,r,[1],events)
            for pat in patterns.dropFirst() {
                let b=render(make(sr,false,modulation:true),l,r,pat,events)
                check(mod.0==b.0 && mod.1==b.1,"modulated partition parity \(sr) \(pat)")
            }
            let lr=Array(l.reversed()), rr=Array(r.reversed())
            let ref=render(make(sr,false,modulation:true),lr,rr,[1],events)
            for pat in patterns.dropFirst() {
                let z=render(make(sr,false,modulation:true),lr,rr,pat,events)
                check(ref.0==z.0 && ref.1==z.1,"reverse modulation partition parity \(sr) \(pat)")
            }
        }
    }
    print("TAPE panel bypass: \(checks-failed)/\(checks) checks passed (\(failed) failures)")
    exit(failed==0 ? 0:1)
}
