// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// Real HUSH DSP, actual KitFFT. Each case compares clean intended speech with the
// rendered output after the reported sample latency. Deterministic generated fixtures.
enum HushQualityAudit {
    private struct Generator {
        var seed: UInt64 = 0
        mutating func white() -> Float {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Float(Int64(bitPattern: seed >> 11) % 2_000_000) / 1_000_000 - 1
        }
    }
    private static func power(_ x: [Float], _ a: Int, _ b: Int) -> Double {
        var sum=0.0
        guard b>a else{return 1e-30}
        for i in a..<b { let v=Double(x[i]);sum+=v*v }
        return sum/Double(b-a)
    }
    private static func db(_ x: Double)->Double {10*log10(max(1e-30,x))}
    private static func render(_ x: [Float], rate: Double, set: [String:Double], block: Int=173, anti: Bool=false)->([Float],[Float],Int) {
        let dsp=HushDSP()
        var values=Hush.ix.defaults
        for (k,v) in set {values[Hush.ix[k]]=v}
        let processor=KitEffectProcessor(typeID:Hush.typeID,index:Hush.ix,dsp:dsp,mailbox:KitMailbox(values:values))
        processor.prepare(sampleRate:rate,maximumFrames:block)
        let latency=processor.latencySamples
        let len=x.count+latency
        var left=[Float](repeating:0,count:len), right=left
        let l=UnsafeMutablePointer<Float>.allocate(capacity:block),r=UnsafeMutablePointer<Float>.allocate(capacity:block)
        defer{l.deallocate();r.deallocate()}
        var at=0
        while at<len {
            let count=min(block,len-at)
            for i in 0..<count {let sample=(at+i<x.count) ? x[at+i]:0;l[i]=sample;r[i]=anti ? -sample :sample}
            processor.process(StereoBlock(left:l,right:r,frames:count))
            for i in 0..<count{left[at+i]=l[i];right[at+i]=r[i]}
            at+=count
        }
        return (Array(left.dropFirst(latency)),Array(right.dropFirst(latency)),processor.latencySamples)
    }
    private static func vowel(rate:Double,duration:Double,hz:Double,level:Double,form:[Double]=[400,950,2300])->[Float] {
        let n=Int(rate*duration), harmonics=Int(5000/hz)
        var phase=0.0
        let weights=(1...harmonics).map { h -> Double in
            let f=hz*Double(h)
            return (0.15 + zip(form,[170.0,250.0,300.0]).reduce(0.0){a,p in a+exp(-0.5*pow((f-p.0)/p.1,2))})/pow(Double(h),0.7)
        }
        var signal=[Float](repeating:0,count:n)
        var energy=0.0
        for i in 0..<n {
            let t=Double(i)/rate
            phase += 2*Double.pi*hz*(1+0.007*sin(2*Double.pi*5.2*t))/rate
            var x=0.0
            for h in 1...harmonics {x+=weights[h-1]*sin(Double(h)*phase+0.17*Double(h))}
            signal[i]=Float(x);energy+=x*x
        }
        let scale=Float(level/sqrt(energy/Double(n)))
        return signal.map{$0*scale}
    }
    private static func filter(_ x:[Float],rate:Double,hz:Double,high:Bool)->[Float]{
        let w=2*Double.pi*hz/rate,c=cos(w),a=sin(w)/sqrt(2.0)
        let b0=(high ? 1+c:1-c)/(2*(1+a)), b1=(high ? -(1+c):1-c)/(1+a)
        let a1 = -2*c/(1+a),a2=(1-a)/(1+a)
        var z1=0.0,z2=0.0
        return x.map { v in let vv=Double(v), y=b0*vv+z1;z1=b1*vv-a1*y+z2;z2=b0*vv-a2*y;return Float(y)}
    }
    private static func snr(_ y:[Float],reference x:[Float],a:Int,b:Int)->Double {
        var e=0.0
        for i in a..<b {let d=Double(y[i]-x[i]);e+=d*d}
        return db(power(x,a,b))-db(e/Double(b-a))
    }
    private static func cut(_ x:[Float],_ y:[Float],_ a:Int,_ b:Int)->Double {db(power(x,a,b))-db(power(y,a,b))}
    static func run(_ line: (Bool,String)->Void) {
        for rate in [44100.0,48000.0,96000.0] {
            for hz in [70.0,100.0,120.0,150.0,200.0,300.0,390.0,440.0] {
                for level in [0.008,0.045] {
                    let voice=vowel(rate:rate,duration:3,hz:hz,level:level)
                    for amount in [24.0,30.0] {
                        let (out,r,lat)=render(voice,rate:rate,set:["hush.noise":amount],anti:true)
                        let a=Int(rate*2),b=out.count
                        let sustain = -cut(voice,out,a,b)
                        let onset = -cut(voice,out,0,Int(rate*0.05))
                        let antiphase=zip(out,r).allSatisfy { abs($0+$1)<1e-5 }
                        line(abs(sustain) <= 1.2 && abs(onset) <= 1.2 && antiphase && lat == Hush.frameSize(sampleRate:rate),
                             String(format:"deep/high vowel %.0f Hz at %.0f Hz rate, RMS %.3f, reduction %.0f dB: sustain %.2f / onset %.2f dB (±1.2), stereo/latency %@",
                                    hz,rate,level,amount,sustain,onset,antiphase ? "preserved":"failed"))
                    }
                }
            }
        }
        for rate in [44100.0,48000.0,96000.0] {
            let n=Int(rate*4); var rng=Generator(seed:9917)
            let raw=(0..<n).map{_ in rng.white()}
            let fan=filter(filter(raw,rate:rate,hz:250,high:true),rate:rate,hz:2500,high:false)
            let hiss=filter(filter(raw,rate:rate,hz:5000,high:true),rate:rate,hz:12000,high:false)
            var hum=[Float](repeating:0,count:n)
            for i in 0..<n {
                let t=Double(i)/rate
                var sum=0.0
                for k in 1...8 {
                    let harmonic=Double(k)
                    let phase=(2 * Double.pi * 60 * t + 0.3) * harmonic
                    sum+=sin(phase)/harmonic
                }
                hum[i]=Float(sum)
            }
            let v=vowel(rate:rate,duration:4,hz:100,level:0.045)
            for (name,source) in [("fan",fan),("hiss",hiss),("harmonicHum",hum),("pureHum",(0..<n).map{Float(sin(2*Double.pi*60*Double($0)/rate))})] {
                let scale=Float(0.012/sqrt(power(source,0,n)))
                let noise=(0..<n).map{i in
                    // A fresh noise source begins a second into the held vowel. Fan and hiss vary.
                    let t=Double(i)/rate
                    return source[i]*scale*(t<1 ? 0.01 : (name.hasSuffix("Hum") ? 1:Float(0.12+0.88*pow(sin(2*Double.pi*1.1*t),2))))
                }
                let mix=zip(v,noise).map{ $0+$1 }
                let (soloOut,_,_)=render(noise,rate:rate,set:["hush.noise":24])
                let (mixed,_,_)=render(mix,rate:rate,set:["hush.noise":24])
                let a=Int(rate*1.25),b=Int(rate*2.75)
                let cutDB=cut(noise,soloOut,a,b), outSNR=snr(mixed,reference:v,a:a,b:b)
                let cutMin=name=="fan" ? 14.0 : (name=="hiss" ? 17.0 : 19.0)
                let mixedMin=name=="fan" ? 6.0 : (name=="hiss" ? 5.0 : 10.5)
                // The error-to-clean measure includes removed voice as well as leftover noise.
                // This fixture began with a clean low voice; a noise source turns on mid-note.
                line(cutDB >= cutMin && outSNR >= mixedMin,
                     String(format:"%.0f Hz: late %@ alone down %.2f dB (≥%.1f), mixed output error SNR %.2f dB (≥%.1f; input %.2f)",
                            rate,name,cutDB,cutMin,outSNR,mixedMin,snr(mix,reference:v,a:a,b:b)))
            }
            // A clean voiced-to-unvoiced transition with a short breath/ess and a plosive onset.
            // Unvoiced speech and background bursts can share a spectrum, so here measure an
            // identical context rather than assert they are always separable.
            let long = vowel(rate:rate,duration:4,hz:150,level:0.04)
            let breath=filter(filter(raw,rate:rate,hz:2500,high:true),rate:rate,hz:8000,high:false)
            let brScale=Float(0.012/sqrt(power(breath,0,n))),pScale=Float(0.05/sqrt(power(fan,0,n)))
            let utterance=(0..<n).map{i->Float in
                let t=Double(i)/rate,phase=t.truncatingRemainder(dividingBy:0.8)
                let e=max(0,min(1,phase/0.016,(0.42-phase)/0.016))
                let be=max(0,min(1,(phase-0.40)/0.015,(0.56-phase)/0.015))
                let pe=phase>0.58 && phase<0.61 ? (1-(phase-0.58)/0.03):0
                return long[i]*Float(e)+breath[i]*brScale*Float(be)+fan[i]*pScale*Float(pe)
            }
            let (speech,_,_)=render(utterance,rate:rate,set:["hush.noise":24])
            let ranges=[("vowel",0.10,0.35),("ess",0.43,0.54),("plosive",0.58,0.61)]
            for (tag,lo,hi) in ranges {
                let a=Int(rate*(1.6+lo)), b=Int(rate*(1.6+hi))
                let change = -cut(utterance,speech,a,b)
                // These synthetic unvoiced bursts resemble real noise; ensure the new fast
                // estimate does not erase them more than the legacy processor did.
                let lossLimit = tag=="vowel" ? 1.0 : (tag=="ess" ? 19.7 : 11.5)
                line(change >= -lossLimit && change <= 0.25,
                     String(format:"%.0f Hz clean voiced/ess/plosive transition %@: %.2f dB (loss ≤ %.1f)",
                            rate,tag,change,lossLimit))
            }
        }
    }
}
