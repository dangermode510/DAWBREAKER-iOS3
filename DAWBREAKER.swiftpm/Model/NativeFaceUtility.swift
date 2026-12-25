// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Main-thread-only sample history, allocated only for visible utility faces. Retains real stereo
/// samples at their original resolution (FaceHistory deliberately compresses them to mono peaks).
final class UtilitySamples {
    private let capacity = 32768
    private var inL = [Float](repeating: 0, count: 32768), inR = [Float](repeating: 0, count: 32768)
    private var outL = [Float](repeating: 0, count: 32768), outR = [Float](repeating: 0, count: 32768)
    private var inputHead = 0, outputHead = 0, inputCount = 0, outputCount = 0
    var rate = 48000.0
    var key: [Float] = [], track: [Float] = []
    var keyName = "None"
    var correlation: [Float] = []
    func recordCorrelation(_ value: Float?) {
        guard let value else { correlation.removeAll(keepingCapacity: true); return }
        correlation.append(value); if correlation.count > 160 { correlation.removeFirst() }
    }
    @discardableResult
    func push(input: UnsafePointer<Float>, inputPairs: Int, output: UnsafePointer<Float>, outputPairs: Int) -> Bool {
        for i in max(0, inputPairs - capacity)..<inputPairs {
            inL[inputHead] = input[2*i]; inR[inputHead] = input[2*i+1]
            inputHead = (inputHead + 1) % capacity; inputCount = min(capacity, inputCount + 1)
        }
        for i in max(0, outputPairs - capacity)..<outputPairs {
            outL[outputHead] = output[2*i]; outR[outputHead] = output[2*i+1]
            outputHead = (outputHead + 1) % capacity; outputCount = min(capacity, outputCount + 1)
        }
        return inputPairs > 0 || outputPairs > 0
    }
    func samples(output: Bool, right: Bool, count: Int) -> [Float] {
        let n = min(max(0,count), output ? outputCount : inputCount)
        let data = output ? (right ? outR : outL) : (right ? inR : inL)
        let head = output ? outputHead : inputHead
        return (0..<n).map { data[(head + capacity - n + $0) % capacity] }
    }
}

/// Non-parameter keys, using the same event bridge as the other native faces.
protocol UtilityFaceActions: AnyObject {
    func action(_ code: Int) -> String?
    func menu(_ code: Int) -> String?
}
extension UtilityFaceActions {
    func action(_ code: Int) -> String? { nil }
    func menu(_ code: Int) -> String? { nil }
}

final class UtilityFace: FaceDesign, FaceFed, UtilityFaceActions {
    enum Kind { case gain, offset, lockstep, direction, oscillator, route }
    let name: String
    let kind: Kind
    let accent: FaceInk
    var feed: FaceFeed?
    let samples = UtilitySamples()
    var tapCloses: Bool { true }
    var titleRoom: CGFloat { kind == .route || kind == .direction || kind == .gain || kind == .offset || kind == .lockstep ? 14 : 46 }
    init(_ name: String, _ kind: Kind, _ accent: FaceInk) {
        self.name = name; self.kind = kind; self.accent = accent
    }
    func titles(_ p: FaceParams) -> (String,String) {
        switch kind {
        case .gain: return ("", "")
        case .offset: return ("", "")
        case .lockstep: return ("", "")
        case .direction: return ("", "")
        case .oscillator: return (p.text("test.shape"), p.text("test.frequency") + "  ·  " + p.text("test.level"))
        case .route: return ("", "")
        }
    }
    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        switch kind {
        case .gain:
            return FaceHUD(title: index == 0 ? "Input" : "Output", controls: [FaceCtl(index == 0 ? "trim.input" : "trim.output","Gain",.slider),FaceCtl("trim.pan","Pan",.slider)], foot: [.toggle("trim.phaseL","Ø Left"),.toggle("trim.phaseR","Ø Right"),.toggle("trim.swap","Swap"),.toggle("trim.mono","Mono")])
        case .offset:
            return FaceHUD(title: index == 0 ? "Left" : "Right", controls: [FaceCtl("offset.left","Left",.slider),FaceCtl("offset.right","Right",.slider),FaceCtl("offset.output","Output",.slider)], foot: [.toggle("offset.flipL","Ø L"),.toggle("offset.flipR","Ø R"),.toggle("offset.link","Link"),.toggle("offset.swap","Swap")])
        case .lockstep: return FaceHUD(title: "Alignment", controls: [FaceCtl("ls.delay","Delay",.slider), FaceCtl("ls.rotate","Rotate",.ring)], foot: [.toggle("ls.invert","Invert")])
        case .direction: return FaceHUD(title: "Direction", controls: [FaceCtl("im.width","Width",.slider), FaceCtl("im.balance","Balance",.slider),FaceCtl("im.bassfreq","Bass freq",.slider)], more: [FaceCtl("im.delay","Delay",.ring),FaceCtl("im.output","Output",.ring)], foot: [.toggle("im.bassmono","Bass mono"),.toggle("im.monocheck","Mono"),.toggle("im.phase","Phase"),.toggle("im.bypass","Bypass")])
        case .oscillator: return FaceHUD(title: "Signal", chip: "test.shape", controls: [FaceCtl("test.frequency","Frequency",.ring),FaceCtl("test.level","Level",.slider)], foot: [.toggle("test.replace","Replace")])
        case .route: return FaceHUD(title: index == 0 ? "Send" : "Return", chip: index == 0 ? "outpost.send" : "outpost.return", controls: [FaceCtl("outpost.latency","Latency",.slider),FaceCtl("outpost.mix","Mix",.slider)], more: [FaceCtl("outpost.sendlevel","Send level",.slider),FaceCtl("outpost.returnlevel","Return level",.slider)],foot: [.toggle("outpost.invert","Invert"), .menu(index == 0 ? "outpost.return" : "outpost.send")])
        }
    }
    func action(_ code: Int) -> String? { code == 1 && kind == .lockstep ? "ANALYZE" : code == 2 && kind == .route ? "PING" : nil }
    func menu(_ code: Int) -> String? { code == 3 && kind == .lockstep ? "utility:key" : nil }
    func tapHUD(at pt: CGPoint, graph g: CGRect, p: FaceParams) -> Int? {
        switch kind {
        case .gain, .offset: return pt.y < g.midY ? 0 : 1
        case .route: return pt.x < g.midX ? 0 : 1
        default: return nil // pick the marked node; background dismisses the HUD
        }
    }
    private func wave(_ s: inout FaceScene, _ values: [Float], _ r: CGRect, k: CGFloat, ink: FaceInk, scale: Double = 1) {
        guard !values.isEmpty, r.width > 1, r.height > 1 else { return }
        let n = max(2, min(values.count, Int(r.width / max(1, k))))
        var lines: [[CGPoint]] = [], line: [CGPoint] = []
        for c in 0..<n {
            let a = c * values.count / n, b = max(a+1,(c+1)*values.count/n)
            var lo = Float.infinity, hi = -Float.infinity
            for i in a..<b { let v = values[i].isFinite ? values[i] : 0; lo = min(v,lo); hi = max(v,hi) }
            let x = r.minX + r.width * CGFloat(c) / CGFloat(n-1)
            func y(_ v: Float) -> CGFloat { r.midY - CGFloat(min(1,max(-1, Double(v)*scale))) * r.height * 0.47 }
            lines.append([CGPoint(x:x,y:y(lo)),CGPoint(x:x,y:y(hi))])
            line.append(CGPoint(x:x,y:y((hi+lo)*0.5)))
        }
        s.lines(lines, max(0.8,k), ink, clip:r)
        s.line(line,max(0.8,k),ink,clip:r)
    }
    private func button(_ s: inout FaceScene, _ text: String, _ r: CGRect, _ code: Int, _ k: CGFloat) {
        s.round(r,5*k,FaceTone.bar); s.roundEdge(r,5*k,1,FaceTone.barLine)
        s.text(text,CGPoint(x:r.midX,y:r.midY+4*k),12*k,.medium,FaceTone.ink,.center)
        s.localKeys.append((r,code))
    }
    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        s.fill(g,FaceTone.graph)
        FaceGrid.draw(&s,g,columns:12,rows:4,k:k)
        switch kind {
        case .gain, .offset:
            var nodes: [FaceNode] = []
            let count = kind == .gain ? max(2,Int(0.35*samples.rate)) : max(4800,Int(ceil((max(p.value("offset.left"),p.value("offset.right"))+2400)/2400))*2400)
            for i in 0..<2 {
                let r = CGRect(x:g.minX,y:g.minY+CGFloat(i)*g.height/2,width:g.width,height:g.height/2)
                let label = kind == .gain ? (i == 0 ? "INPUT" : "OUTPUT") : (i == 0 ? "LEFT" : "RIGHT")
                let ink = i == 0 ? FaceTone.ink2 : accent
                let id = kind == .gain ? (i == 0 ? "trim.input" : "trim.output") : (i == 0 ? "offset.left" : "offset.right")
                s.text(label + "  " + p.text(id), CGPoint(x:r.minX+9*k,y:r.minY+18*k),12*k,.semibold)
                if kind == .offset { s.text("\(count) samples",CGPoint(x:r.maxX-8*k,y:r.minY+18*k),11*k,.regular,FaceTone.ink2,.right) }
                if kind == .gain {
                    wave(&s,samples.samples(output:i==1,right:false,count:count),r,k:k,ink:ink)
                    wave(&s,samples.samples(output:i==1,right:true,count:count),r,k:k,ink:ink.alpha(0.55))
                } else {
                    let right = i == 1
                    wave(&s,samples.samples(output:false,right:right != p.on("offset.swap"),count:count),r,k:k,ink:FaceTone.ink3.alpha(0.5))
                    wave(&s,samples.samples(output:true,right:right,count:count),r,k:k,ink:ink)
                }
                let x = kind == .gain ? r.minX+r.width*(i == 0 ? 0.25 : 0.62) : r.minX + r.width*(0.25+CGFloat(p.value(id)/Double(count))*0.70)
                let y = kind == .gain ? r.midY-r.height*CGFloat((p.norm(id)-0.5)*0.75) : r.midY
                nodes.append(FaceNode(at:CGPoint(x:x,y:y),hud:i,dragX:kind == .offset ? id : nil, dragY:kind == .gain ? id : nil,spanX:kind == .offset ? r.width/k*CGFloat(p.range(id).upperBound/Double(count))*0.70 : 0,ink:ink))
            }
            return nodes
        case .lockstep:
            let h = (g.height-40*k)/2
            let a = CGRect(x:g.minX,y:g.minY+40*k,width:g.width,height:h), b = CGRect(x:g.minX,y:a.maxY,width:g.width,height:h)
            button(&s,"Key: " + String(samples.keyName.prefix(25)),CGRect(x:g.minX+8*k,y:g.minY+3*k,width:min(230*k,g.width/2),height:32*k),3,k)
            button(&s,"Analyze",CGRect(x:g.maxX-108*k,y:g.minY+3*k,width:100*k,height:32*k),1,k)
            let n = min(samples.key.count,samples.track.count)
            let shift = Int((p.value("ls.delay")*samples.rate/1000).rounded())
            let sign: Float = p.on("ls.invert") ? -1 : 1
            let aligned = (0..<n).map { i -> Float in let j = i-shift; return j>=0 && j<n ? samples.track[j]*sign : 0 }
            wave(&s,samples.key,a,k:k,ink:FaceTone.ink2); wave(&s,aligned,b,k:k,ink:accent)
            s.text("KEY",CGPoint(x:a.minX+8*k,y:a.minY+15*k),12*k,.medium)
            s.text("THIS TRACK · delay / polarity preview",CGPoint(x:b.minX+8*k,y:b.minY+15*k),12*k,.medium)
            let live = (feed?.meters.count ?? 0)>1 && (feed?.meters[1] ?? 0)>0
            let corr = live ? String(format:"%+.2f",feed?.meters[0] ?? 0) : "—"
            s.text("Sum correlation " + corr,CGPoint(x:b.maxX-8*k,y:b.maxY-7*k),12*k,.medium,FaceTone.ink2,.right)
            return [FaceNode(at:CGPoint(x:b.midX+b.width*CGFloat(p.value("ls.delay")/20),y:b.midY),hud:0,dragX:"ls.delay",ink:accent)]
        case .direction:
            let field = CGRect(x:g.minX,y:g.minY,width:g.width*0.68,height:g.height-38*k)
            SuiteScope.grid(&s,field,mode:StereoScopeMode.sample.rawValue,k:k)
            s.scope = field; s.scopeMode = StereoScopeMode.sample.rawValue; s.scopeTint = accent
            let side = CGRect(x:field.maxX+12*k,y:g.minY,width:g.maxX-field.maxX-12*k,height:g.height-38*k)
            let corr = feed?.output.correlation
            let top = CGRect(x:side.minX,y:side.minY+25*k,width:side.width,height:side.height*0.38)
            s.text("Correlation",CGPoint(x:side.minX,y:side.minY+15*k),12*k,.medium)
            s.text(corr.map { String(format:"%+.2f",$0) } ?? "—",CGPoint(x:side.maxX,y:side.minY+15*k),12*k,.semibold,accent,.right)
            wave(&s,samples.correlation,top,k:k,ink:accent)
            let balY=side.minY+side.height*0.61
            s.text("Balance",CGPoint(x:side.minX,y:balY-9*k),12*k,.medium)
            SuiteDraw.balance(&s,midX:side.midX,y:balY+12*k,width:side.width*0.85,feed?.output.balance,k:k)
            s.text("Width",CGPoint(x:side.minX,y:side.minY+side.height*0.82),12*k,.medium)
            let l = samples.samples(output:true,right:false,count:4800), r=samples.samples(output:true,right:true,count:4800)
            let diff=zip(l,r).map { ($0.0-$0.1)*0.5 }
            wave(&s,diff,CGRect(x:side.minX,y:side.minY+side.height*0.83,width:side.width,height:side.height*0.17),k:k,ink:accent)
            let barY=g.maxY-12*k, barX=g.minX+22*k, barW=g.width-44*k
            for i in 0..<32 {
                let t=Double(i)/31, ink=FaceInk.rgb(255,40,45).mix(.rgb(255,195,0),min(1,t*2)).mix(.rgb(0,220,140),max(0,t*2-1))
                s.fill(CGRect(x:barX+barW*CGFloat(i)/32,y:barY,width:barW/32+0.5,height:2*k),ink)
            }
            if let corr { let x=barX+barW*CGFloat((corr+1)*0.5); s.line([CGPoint(x:x,y:barY-5*k),CGPoint(x:x,y:barY+7*k)],2*k,FaceTone.ink) }
            s.text("−1",CGPoint(x:g.minX,y:barY+5*k),11*k,.medium,FaceTone.ink2)
            s.text("+1",CGPoint(x:g.maxX,y:barY+5*k),11*k,.medium,FaceTone.ink2,.right)
            let c = CGPoint(x:field.midX+field.width*CGFloat(p.norm("im.balance")-0.5)*0.7,y:field.midY)
            let radius = field.width*0.18*CGFloat(p.norm("im.width"))
            s.line([CGPoint(x:c.x-radius,y:c.y),CGPoint(x:c.x+radius,y:c.y)],2*k,accent,clip:field)
            return [FaceNode(at:c,hud:0,dragX:"im.balance",dragY:"im.width",ink:accent)]
        case .oscillator:
            let freq = max(20,p.value("test.frequency")), shape = Int(p.value("test.shape")), level = pow(10,p.value("test.level")/20)
            let n = max(128,min(8192,Int(samples.rate*4/freq)))
            let live = samples.samples(output:true,right:false,count:n)
            if !live.isEmpty && (shape >= 2 || p.on("test.replace")) { wave(&s,live,g,k:k,ink:accent) }
            else if shape < 2 {
                let v = (0..<512).map { i -> Float in let phase = Double(i)*4/511; return Float(level*(shape == 1 ? (phase.truncatingRemainder(dividingBy:1)<0.5 ? 1 : -1) : sin(2*Double.pi*phase))) }
                wave(&s,v,g,k:k,ink:accent)
                s.text("Signal preview",CGPoint(x:g.minX+8*k,y:g.minY+18*k),12*k,.medium,FaceTone.ink2)
            } else { s.text("Play to view noise output",CGPoint(x:g.midX,y:g.midY),15*k,.medium,FaceTone.ink2,.center) }
            return [FaceNode(at:CGPoint(x:g.midX,y:g.midY),hud:0,dragX:"test.frequency",dragY:"test.level",ink:accent)]
        case .route:
            let x0=g.minX+g.width*0.15, x1=g.maxX-g.width*0.15, c=g.midX
            let sends = p.choices("outpost.send") ?? [], returns = p.choices("outpost.return") ?? []
            let count = max(2,max(sends.count,returns.count))
            let top = g.minY+32*k, bottom = g.maxY-54*k, height=max(1,bottom-top)
            func y(_ i: Int) -> CGFloat { top+height*CGFloat(i)/CGFloat(count-1) }
            let a = min(max(0,Int(p.value("outpost.send"))),count-1), b = min(max(0,Int(p.value("outpost.return"))),count-1)
            s.text("Send",CGPoint(x:g.minX+8*k,y:g.minY+14*k),12*k,.semibold)
            s.text("Return",CGPoint(x:g.maxX-8*k,y:g.minY+14*k),12*k,.semibold,FaceTone.ink,.right)
            for i in 0..<count {
                let yy=y(i)
                if i<sends.count { s.dot(CGPoint(x:x0,y:yy),3*k,i==a ? accent : FaceTone.track); s.text(sends[i],CGPoint(x:x0-8*k,y:yy+4*k),11*k,.medium,FaceTone.ink2,.right) }
                if i<returns.count { s.dot(CGPoint(x:x1,y:yy),3*k,i==b ? accent : FaceTone.track); s.text(returns[i],CGPoint(x:x1+8*k,y:yy+4*k),11*k,.medium,FaceTone.ink2) }
            }
            let line=FaceGeometry.smooth([CGPoint(x:x0,y:y(a)),CGPoint(x:x0+(x1-x0)*0.32,y:y(a)+4*k),CGPoint(x:x0+(x1-x0)*0.68,y:y(b)-4*k),CGPoint(x:x1,y:y(b))])
            s.line(line,2*k,accent,clip:g)
            let nodes=[FaceNode(at:CGPoint(x:x0,y:y(a)),hud:0,dragY:"outpost.send",spanY:height/k*CGFloat(max(1,sends.count-1))/CGFloat(count-1),invertY:true,ink:accent),FaceNode(at:CGPoint(x:x1,y:y(b)),hud:1,dragY:"outpost.return",spanY:height/k*CGFloat(max(1,returns.count-1))/CGFloat(count-1),invertY:true,ink:accent)]
            let ping = (feed?.meters.count ?? 0)>2 ? feed?.meters[2] ?? 0 : 0
            let label = ping == 1 ? "Listening…" : ping == 2 ? "Ping again" : ping == 3 ? "No return · retry" : "Ping"
            button(&s,label,CGRect(x:c-85*k,y:g.maxY-40*k,width:170*k,height:34*k),2,k)
            return nodes
        }
    }
}

enum UtilityFaces {
    static let names = ["GAIN","OFFSET","LOCKSTEP","DIRECTION MIXER","TEST OSCILLATOR","I/O","OUTPOST"]
    static func make(_ name: String) -> UtilityFace? {
        let kind: UtilityFace.Kind
        switch name {
        case "GAIN": kind = .gain
        case "OFFSET": kind = .offset
        case "LOCKSTEP": kind = .lockstep
        case "DIRECTION MIXER": kind = .direction
        case "TEST OSCILLATOR": kind = .oscillator
        case "I/O","OUTPOST": kind = .route
        default: return nil
        }
        let accent: FaceInk = kind == .offset ? .rgb(242,125,35) : kind == .lockstep ? .rgb(15,220,132) : name == "OUTPOST" ? .rgb(255,195,0) : .rgb(0,210,235)
        return UtilityFace(name,kind,accent)
    }
}
