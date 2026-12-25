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

// Actual rack insert, default parameters, full-wet. No fictitious layering: inspect a
// single sustained tone's frequency, RMS and residual after fitting its corrected tone.
func cleanTone(hz: Double, target: Double, amplitude: Float, rightGain: Float, mode: Int) {
    let dsp = PitchLineDSP.inMode(mode)
    let values = PitchLine.ix.defaults
    let box = KitMailbox(values: values)
    let processor = KitEffectProcessor(typeID: "danger.pitchline", index: PitchLine.ix, dsp: dsp, mailbox: box)
    processor.prepare(sampleRate: rate, maximumFrames: frames)
    var left = [Float](repeating:0,count:frames), right = left
    var output: [Float] = [], outputR: [Float] = []
    for block in 0..<300 {
        for i in 0..<frames {
            let x = amplitude * Float(sin(2 * Double.pi * hz * Double(block*frames+i) / rate))
            left[i] = x; right[i] = x * rightGain
        }
        left.withUnsafeMutableBufferPointer { lp in right.withUnsafeMutableBufferPointer { rp in
            processor.process(.init(left:lp.baseAddress!,right:rp.baseAddress!,frames:frames))
        }}
        if block >= 100 { output += left; outputR += right }
    }
    let meters = box.readMeters()
    let midi = 69 + 12 * log2(hz / 440)
    require(abs(Double(meters[0])-midi) < 0.15, "default Voice tracks \(hz) Hz at level \(amplitude), mode \(mode)")
    let cycles = 80
    let count = Int(rate * Double(cycles) / target)
    let x = Array(output.suffix(count))
    var sinSum: Double = 0, cosSum: Double = 0, power: Double = 0
    for i in x.indices {
        let ph = 2 * Double.pi * target * Double(i) / rate, v = Double(x[i])
        sinSum += v * sin(ph); cosSum += v * cos(ph); power += v*v
    }
    let tone = 2 * (sinSum*sinSum+cosSum*cosSum) / Double(count)
    let rmsDB = 10 * log10(power / Double(count) / (Double(amplitude)*Double(amplitude)*0.5))
    let purity = 10 * log10(tone/max(power-tone, 1e-12))
    require(abs(rmsDB) < 1.5 && purity > 15, String(format:"clean corrected %.1f Hz to %.1f Hz mode %d stereo %.1f: level %.2f dB residual %.1f dB below tone",
                hz,target,mode,rightGain,rmsDB,purity))
    let phaseError = zip(output,outputR).map { abs($0.1-$0.0*rightGain) }.max() ?? 0
    require(phaseError < 1e-5, "stereo placement and polarity preserved without second voice")
}
for mode in [0,2] {
    cleanTone(hz:113,target:110,amplitude:0.2,rightGain:1,mode:mode)
    cleanTone(hz:113,target:110,amplitude:0.002,rightGain:1,mode:mode)
    for pan: Float in [0,-1] { cleanTone(hz:225,target:220,amplitude:0.2,rightGain:pan,mode:mode) }
}

// Dropout: while the corrector still holds a shift, reuse its last measured period;
// the periodic splice must not jump prematurely to a fixed fallback grain.
do {
    var c = PitchLineCorrector()
    c.prepare(sampleRate: rate); c.setRange(low:50,high:400); c.setSpeed(milliseconds:0)
    for i in 0..<Int(rate) { _ = c.push(0.2 * Float(sin(2*Double.pi*113*Double(i)/rate))) }
    var gapSeen = false
    for _ in 0..<Int(rate*0.2) where c.push(0) {
        if c.sung == 0 && abs(c.correction) > 0.001 {
            gapSeen = true
            require(c.period > 0, "short unpitched gap retains actual previous period while correction holds")
            break
        }
    }
    require(gapSeen, "dropout test observed a held correction")
}


// Original synthetic sung phrases, never a recording or a melody taken from a work.
// Different vowels, dynamics, smooth joins, brief noisy consonants and true silence.
// Exercise full-wet rack processor, hard retune in LIVE and mixing quality, and inspect
// its actual amplitude, pitch and periodic-waveform stability after latency compensation.
struct VoiceSegment {
    let time: Double
    let midi: Double?
    let cents: Double
    let level: Double
    let vowel: Int
}
func phrase(_ deep: Bool, mode: Int) {
    let notes: [VoiceSegment] = [
        .init(time:0.43,midi:deep ? 45:57,cents:35,level:0.22,vowel:0),
        .init(time:0.36,midi:deep ? 48:60,cents:-30,level:0.07,vowel:1),
        .init(time:0.07,midi:nil,cents:0,level:0.025,vowel:0),
        .init(time:0.48,midi:deep ? 43:55,cents:42,level:0.33,vowel:2),
        .init(time:0.13,midi:nil,cents:0,level:0,vowel:0),
        .init(time:0.38,midi:deep ? 47:59,cents:-37,level:0.018,vowel:1),
        .init(time:0.42,midi:deep ? 50:62,cents:28,level:0.16,vowel:0),
        .init(time:0.18,midi:nil,cents:0,level:0,vowel:0)
    ]
    let formants: [[(Double,Double,Double)]] = [
        [(750,110,1),(1200,160,0.5),(2500,250,0.4)],
        [(300,90,1),(2300,150,0.65),(3000,240,0.3)],
        [(400,130,1),(800,180,0.7),(2600,220,0.25)]
    ]
    var x: [Float] = [], ranges: [Range<Int>] = [], phase = 0.0
    var seed: UInt64 = 0x4d529
    for s in notes {
        let n = Int(s.time * rate)
        let start = x.count
        if let midi = s.midi {
            let hz = 440 * pow(2,(midi+s.cents/100-69)/12)
            let count = min(80,Int(6500/hz))
            let weights = (1...count).map { k -> Double in
                let f = Double(k)*hz
                var envelope = 0.025
                for (fc,bw,g) in formants[s.vowel] {
                    let d = (f-fc)/bw
                    envelope += g/(1+d*d)
                }
                return envelope / Double(k)
            }
            let norm = max(0.0001, weights.reduce(0){ $0 + abs($1) })
            for i in 0..<n {
                let t = Double(i)/rate
                phase += 2*Double.pi*hz*(1+0.0015*sin(2*Double.pi*5.2*t))/rate
                var v = 0.0
                for (k,w) in weights.enumerated() { v += w*sin(Double(k+1)*phase) }
                // Fast but physically plausible vocal onsets and releases, including legato.
                let attack = min(1,t/0.008), release = min(1,Double(n-i)/rate/0.008)
                let env = min(attack,release)
                x.append(Float(v/norm * s.level * env))
            }
        } else {
            for _ in 0..<n {
                seed = seed &* 6364136223846793005 &+ 1
                let v = Double(Int32(truncatingIfNeeded:seed >> 32))/Double(Int32.max)
                x.append(Float(v*s.level))
            }
        }
        ranges.append(start..<x.count)
    }

    let dsp = PitchLineDSP.inMode(mode)
    var values = PitchLine.ix.defaults
    values[PitchLine.speed] = 0
    // Use the default selected voice, but fixed chromatic key to measure exact note targets.
    values[PitchLine.songKey] = 0
    values[PitchLine.scale] = Double(MusicScale.all.firstIndex { $0.id == "chromatic" }!)
    let box = KitMailbox(values:values)
    let proc = KitEffectProcessor(typeID:"danger.pitchline", index:PitchLine.ix, dsp:dsp, mailbox:box)
    proc.prepare(sampleRate:rate,maximumFrames:frames)
    var out: [Float] = []
    let latency = proc.latencySamples
    let padded = x + Array(repeating:Float(0),count:latency+frames)
    for start in stride(from:0,to:padded.count,by:frames) {
        var l = Array(padded[start..<min(start+frames,padded.count)]), r = l
        let n = l.count
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            proc.process(.init(left:lp.baseAddress!,right:rp.baseAddress!,frames:n))
        }}
        out += l
    }
    let y = Array(out[latency..<latency+x.count])
    func rms(_ data:[Float],_ q:Range<Int>) -> Double {
        sqrt(q.reduce(0.0){$0+Double(data[$1])*Double(data[$1])}/Double(max(1,q.count)))
    }
    func gainDB(_ q: Range<Int>) -> Double { 20*log10(max(1e-9,rms(y,q))/max(1e-9,rms(x,q))) }
    func correlation(_ sig:[Float], _ q:Range<Int>, _ d:Int) -> Double {
        var xx = 0.0, yy = 0.0, xy = 0.0
        for i in q.lowerBound..<(q.upperBound-d) {
            let a=Double(sig[i]), b=Double(sig[i+d]); xx+=a*a; yy+=b*b; xy+=a*b
        }
        return xy/max(1e-12,sqrt(xx*yy))
    }
    let name = "\(deep ? "deep": "mid") mode \(mode)"
    var worstGain = 0.0, worstCents = 0.0, minHNR = 100.0, worstDrop = 0.0, worstBoost = 0.0, maxRelease = 0.0
    var dropAt = "none", breathLevel = 0.0
    for (s,q) in zip(notes,ranges) {
        if let midi=s.midi {
            let hz=440*pow(2,(midi-69)/12)
            // Late sustain: no onset/tracker-delay ambiguity.
            let steady=(q.lowerBound+Int(rate*0.18))..<(q.upperBound-Int(rate*0.055))
            let g=gainDB(steady)
            let p=rate/hz
            let low=Int(p*0.94), high=Int(p*1.06)+1
            var best=low, bestC = -1.0
            for i in low...high {
                let c=correlation(y,steady,i)
                if c>bestC { bestC=c;best=i }
            }
            let a=correlation(y,steady,best-1), b=bestC, c=correlation(y,steady,best+1)
            let den=a-2*b+c
            let frac=abs(den)>1e-9 ? min(0.5,max(-0.5,0.5*(a-c)/den)):0
            let cents=1200*log2(p/(Double(best)+frac))
            let clamped=min(0.999999,max(0.000001,bestC))
            let hnr=10*log10(clamped/(1-clamped))
            worstGain=max(worstGain,abs(g)); worstCents=max(worstCents,abs(cents)); minHNR=min(minHNR,hnr)
            print(String(format:"PHRASE %@ note %.0f steady level %.2f dB, pitch %.2f cents, periodicity %.1f dB",name,midi,g,cents,hnr))
            // Integrate 25 ms windows around each transition. Allow actual pitch-head
            // latency and natural dynamics, but not sustained holes or a gain surge.
            let w=Int(rate*0.025), d=Int(rate*0.01)
            for at in stride(from:q.lowerBound+Int(rate*0.01),to:q.upperBound-w-Int(rate*0.01),by:d) {
                let r=at..<(at+w), g=gainDB(r)
                if g < worstDrop {
                    worstDrop = g
                    dropAt = String(format:"note %.0f at %.0f ms",midi,1000*Double(at-q.lowerBound)/rate)
                }
                worstBoost=max(worstBoost,g)
            }
        } else if s.level==0 {
            let tail=(q.lowerBound+Int(rate*0.08))..<q.upperBound
            maxRelease=max(maxRelease,rms(y,tail))
        } else {
            let breath=(q.lowerBound+Int(rate*0.015))..<(q.upperBound-Int(rate*0.015))
            breathLevel = max(breathLevel,abs(gainDB(breath)))
        }
    }
    let label=String(format:"%@ sustain |level| %.2f dB, pitch %.1f c, HNR %.1f dB; transitions %.2f / +%.2f dB, breath |level| %.2f dB, silence residual %.6f",
        name,worstGain,worstCents,minHNR,worstDrop,worstBoost,breathLevel,maxRelease)
    print("Deepest transition drop at " + dropAt)
    require(worstGain<1.0 && worstCents<10 && minHNR>20,label)
    require(worstDrop > -3 && worstBoost < 3 && breathLevel < 4 && maxRelease < 0.0002, "phrase dynamics and quiet release: "+label)
    require(y.allSatisfy(\.isFinite), "phrase never yields non-finite output")
}
for mode in [0,2] { phrase(true,mode:mode); phrase(false,mode:mode) }


// Source-window splice: first head reads silence, the quieter alternate head reads a real
// attack. The peak guard must consider both, or it cuts the entire attack out of the mix.
do {
    let f = FormantLPC()
    f.prepare(sampleRate:rate)
    for i in 0..<220 {
        let sample: Float = i == 200 ? 1 : 0
        f.analyse(sample,left:sample,right:sample)
    }
    f.colourDelay = 40        // before the impulse: a genuinely silent dominant source
    f.alternateDelay = 19     // the real attack in the other head
    f.alternateWeight = 0.25
    let (left,right) = f.color(0.25,0.25)
    require(left.isFinite && right.isFinite && abs(left) > 0.1 && abs(left) < 0.6 && left == right,
            "quiet dominant read head cannot erase the non-silent alternate attack")
}

exit(failures == 0 ? 0 : 1)
