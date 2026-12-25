// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Native MIDI FX display. Parameter controls use the same FaceParams, NativeFaceEngine,
/// source and undo grouping as every other native face. All sounding notes and controller
/// readings come from the individual processor's MidiActivity, never generated demo data.
final class NativeMidiFace: FaceDesign {
    static let names = ["ARPEGGIATOR", "CHORD", "CONTROL", "REPEAT", "GROOVE", "VELOCITY", "REMAP"]
    let name: String
    let accent = FaceInk.rgb(18, 203, 128)
    var activity: (() -> MidiActivity?)?
    private weak var observed: MidiActivity?
    private var stamp = 0
    private var clock: Int64 = 0
    private var lastChange: Double = 0
    private var lastRead: Double = -.infinity
    private var arpStep = -1
    private var controlLast: MidiActivity.Event?
    private var events: [MidiActivity.Event] = []
    private var heldIn: [Int] = [], heldOut: [Int] = []
    private var rate = 48_000.0
    private var bypassed = false

    init(_ name: String) { self.name = name }
    var titleRoom: CGFloat { name == "ARPEGGIATOR" ? 37 : (["CHORD", "REPEAT"].contains(name) ? 20 : 46) }
    var axisRoom: CGFloat { 28 }

    /// Called by the native host only on its visible/occlusion-paced display link.
    /// No ring reads or scene invalidations in the audio callback. Rebind if playback
    /// recreated the instance. Clear stale held notes when bypassed/stopped.
    func refresh(at time: Double, enabled: Bool) -> Bool {
        let a = enabled ? activity?() : nil
        let replaced = a !== observed || bypassed == enabled
        bypassed = !enabled
        if replaced {
            observed = a; stamp = 0; clock = 0; lastChange = time
            events.removeAll(); heldIn.removeAll(); heldOut.removeAll()
            arpStep = -1; controlLast = nil
        }
        guard let a else { return replaced }
        // A 30 Hz cap is enough for MIDI monitoring; shared host still tracks touches
        // and parameter edits at display refresh speed.
        guard replaced || time - lastRead >= 1.0/30 else { return false }
        lastRead = time
        let total = a.total, now = a.now
        if now != clock || stamp != total {
            lastChange = time
            // No graph work on continuously silent processors. Age displayed events
            // only while something remains to age off the display.
            let needs = replaced || stamp != total || !events.isEmpty || !heldIn.isEmpty || !heldOut.isEmpty
            let changed = stamp != total
            stamp = total; clock = now; rate = a.sampleRate
            guard needs else { return false }
            if changed || replaced {
                events = a.recent(seconds: 4).sorted { $0.frame < $1.frame }
                heldIn = a.heldPitches(out: false); heldOut = a.heldPitches(out: true)
                if let cc = events.last(where: { $0.out && $0.kind == 0xB0 }) { controlLast = cc }
            } else {
                let oldest = now - Int64(rate * 4)
                events.removeAll { $0.frame < oldest }
            }
            arpStep = a.arpStep
            return true
        }
        if time - lastChange > 0.5 && (!heldIn.isEmpty || !heldOut.isEmpty || !events.isEmpty || controlLast != nil) {
            events.removeAll(); heldIn.removeAll(); heldOut.removeAll(); arpStep = -1; controlLast = nil
            return true
        }
        return replaced
    }

    private func num(_ p: FaceParams, _ id: String) -> Float { Float(p.value(id)) }
    private func index(_ p: FaceParams, _ id: String) -> Int { Int(p.value(id).rounded()) }
    private func slider(_ id: String, _ label: String) -> FaceCtl { FaceCtl(id, label, .slider) }
    private func ring(_ id: String, _ label: String) -> FaceCtl { FaceCtl(id, label, .ring) }

    func titles(_ p: FaceParams) -> (String, String) {
        if bypassed { return ("", "Bypassed") }
        switch name {
        case "ARPEGGIATOR": return ("", arpStep >= 0 && !heldOut.isEmpty ? "Step \(arpStep + 1)" : "")
        case "CHORD", "REPEAT": return ("", "")
        case "CONTROL":
            let cc = index(p, "control.cc")
            let current = controlLast.flatMap { Int($0.data1) == cc ? $0 : nil }
            return ("CC \(cc) · LFO", current.map { "Sent \($0.data2)" } ?? p.text("control.shape"))
        case "GROOVE": return ("", "")
        case "VELOCITY": return ("Response", "Velocity")
        case "REMAP": return ("Source", "Destination")
        default: return ("", "")
        }
    }

    func hud(_ node: Int, _ p: FaceParams) -> FaceHUD {
        switch name {
        case "ARPEGGIATOR":
            return FaceHUD(title: "Arpeggiator", chip: "arp.rate", controls: [ring("arp.gate", "Gate")],
                           foot: [.menu("arp.octaves"), .toggle("arp.latch", "Latch"), .menu("arp.mode")])
        case "CHORD":
            return FaceHUD(title: "Chord", chip: "chord.type", foot: [.menu("chord.voicing"), .toggle("chord.scale", "In key")])
        case "CONTROL":
            return FaceHUD(title: "Controller", chip: "control.shape", controls: [slider("control.cc", "CC"), slider("control.rate", "Rate"),
                          slider("control.depth", "Depth"), slider("control.offset", "Center")])
        case "REPEAT":
            return FaceHUD(title: "Repeat", chip: "repeat.rate", controls: [ring("repeat.count", "Repeats"), ring("repeat.decay", "Decay")])
        case "GROOVE":
            return FaceHUD(title: "Groove", controls: [slider("groove.timing", "Timing"), slider("groove.velocity", "Velocity"),
                          slider("groove.chance", "Chance"), slider("groove.pitch", "Pitch")])
        case "VELOCITY":
            return FaceHUD(title: "Velocity", controls: [slider("velocity.scale", "Scale"), slider("velocity.offset", "Offset"),
                          slider("velocity.curve", "Curve")], more: [slider("velocity.min", "Min"), slider("velocity.max", "Max")])
        default:
            return FaceHUD(title: "CC mapping", chip: "remap.source", controls: [slider("remap.in", "In CC"), slider("remap.out", "Out CC"),
                          slider("remap.add", "Add"), slider("remap.scale", "Scale")], foot: [.toggle("remap.thru", "Thru")])
        }
    }

    private func point(_ u: CGFloat, _ v: CGFloat, _ g: CGRect) -> CGPoint {
        CGPoint(x: g.minX + u * g.width, y: g.maxY - v * g.height)
    }
    private func labelEmpty(_ s: inout FaceScene, _ g: CGRect, _ k: CGFloat, _ text: String) {
        s.text(text, CGPoint(x: g.midX, y: g.midY), 14 * k, .medium, FaceTone.ink3, .center)
    }
    private func plot(_ s: inout FaceScene, _ g: CGRect, k: CGFloat, seconds: Bool) -> CGRect {
        let r = CGRect(x: g.minX + 28*k, y: g.minY, width: max(1, g.width - 32*k), height: g.height)
        FaceGrid.draw(&s, r, columns: 16, rows: 8, k: k)
        for i in 0...4 {
            let v = CGFloat(i)/4, midi = Int((v*127).rounded())
            s.text("\(midi)", CGPoint(x: r.minX-6*k, y: r.maxY-v*r.height+4*k), 11*k, .regular, FaceTone.ink3, .right)
            s.text(seconds ? String(format: "%.2g s", Double(v)) : "\(midi)",
                   CGPoint(x: r.minX+v*r.width, y: r.maxY+17*k), 11*k, .regular, FaceTone.ink3, .center)
        }
        return r
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        s.fill(g, FaceTone.graph)
        switch name {
        case "ARPEGGIATOR", "CHORD", "REPEAT": pianoRoll(&s, g, k: k); return []
        case "CONTROL": return control(&s, g, k: k, p: p)
        case "GROOVE": groove(&s, g, k: k); return []
        case "VELOCITY": return velocity(&s, g, k: k, p: p)
        case "REMAP": return remap(&s, g, k: k, p: p)
        default: return []
        }
    }

    /// Last four seconds of actual emitted notes, with held notes highlighted.
    /// Events are paired by channel/pitch; unmatched held notes extend to now.
    private struct Note {
        var pitch: Int; var start: Int64; var end: Int64; var velocity: UInt8
    }
    private func notes() -> [Note] {
        var active: [Int: MidiActivity.Event] = [:], result: [Note] = []
        for e in events where e.out {
            let key = Int(e.status & 15)*128 + Int(e.data1)
            if e.isNoteOn {
                if let prev = active[key] { result.append(Note(pitch: Int(prev.data1), start: prev.frame, end: e.frame, velocity: prev.data2)) }
                active[key] = e
            } else if e.isNoteOff, let prev = active.removeValue(forKey: key) {
                result.append(Note(pitch: Int(prev.data1), start: prev.frame, end: e.frame, velocity: prev.data2))
            }
        }
        for e in active.values where heldOut.contains(Int(e.data1)) {
            result.append(Note(pitch: Int(e.data1), start: e.frame, end: clock, velocity: e.data2))
        }
        let start = clock - Int64(4*rate)
        for pitch in heldOut where !result.contains(where: { $0.pitch == pitch && $0.end == clock }) {
            result.append(Note(pitch: pitch, start: start, end: clock, velocity: 0))
        }
        return result.sorted { $0.start < $1.start }
    }
    private static let pitchNames = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
    private func pitchLabel(_ pitch: Int) -> String { "\(Self.pitchNames[pitch % 12])\(pitch/12-1)" }

    private func pianoRoll(_ s: inout FaceScene, _ g: CGRect, k: CGFloat) {
        let ns = notes()
        let pitch = heldIn + heldOut + ns.map(\.pitch)
        let low = max(0, min(pitch.min() ?? 48, 115)-2)
        let high = min(127, max(pitch.max() ?? 60, low+12)+2)
        let minPitch = min(low, high-12)
        let count = high-minPitch+1
        let r = CGRect(x: g.minX+34*k, y: g.minY, width: max(1,g.width-34*k), height: g.height)
        let row = r.height/CGFloat(count)
        let y: (Int) -> CGFloat = { r.maxY - CGFloat($0-minPitch+1)*row }
        for note in minPitch...high {
            let rect = CGRect(x:r.minX,y:y(note),width:r.width,height:row)
            if [1,3,6,8,10].contains(note % 12) { s.fill(rect, FaceTone.base) }
            if heldOut.contains(note) { s.fill(rect, accent.alpha(0.12)) }
            let stride = max(1, count/14)
            if (note-minPitch) % stride == 0 {
                s.text(pitchLabel(note), CGPoint(x:r.minX-5*k,y:rect.midY+3*k), 10*k,.regular,heldIn.contains(note) ? accent : FaceTone.ink3,.right)
            }
        }
        FaceGrid.draw(&s, r, columns: 16, rows: count, k: k)
        for i in 0...4 {
            s.text(i == 4 ? "Now" : "−\(4-i)s", CGPoint(x:r.minX+r.width*CGFloat(i)/4,y:r.maxY+17*k), 11*k,.regular,FaceTone.ink3,.center)
        }
        let start = clock-Int64(4*rate)
        let xp: (Int64)->CGFloat = { f in r.minX+r.width*CGFloat(max(0,min(1,Double(f-start)/(4*self.rate)))) }
        for note in ns.suffix(256) {
            let left=xp(note.start), right=xp(note.end)
            let w=max(1,min(r.maxX-left,max(2*k,right-left)))
            let rect=CGRect(x:left,y:y(note.pitch)+min(1*k,row/5),width:w,height:max(1,row-2*k))
            let active = note.end == clock && heldOut.contains(note.pitch)
            s.round(rect,min(4*k,row/4),accent.alpha(active ? 1 : 0.75))
            if active { s.roundEdge(rect,min(4*k,row/4),1*k,FaceTone.ink) }
            if name == "CHORD", w > 44*k, row > 12*k {
                s.text(pitchLabel(note.pitch),CGPoint(x:left+4*k,y:rect.midY+3*k),10*k,.medium,FaceTone.base)
            }
            if name == "REPEAT", note.velocity > 0 {
                let bar = r.height * 0.22 * CGFloat(note.velocity)/127
                s.fill(CGRect(x:left,y:r.maxY-bar,width:w,height:bar),accent.alpha(0.28))
            }
        }
        if ns.isEmpty { labelEmpty(&s,r,k,bypassed ? "Bypassed" : "Play notes to see MIDI output") }
    }

    /// Deterministic configured LFO response plus recent measured controller messages.
    /// RANDOM is not drawn as a fictional curve: only its actual sent values.
    private func control(_ s: inout FaceScene, _ g: CGRect, k: CGFloat, p: FaceParams) -> [FaceNode] {
        let r = plot(&s,g,k:k,seconds:true)
        let shape = index(p,"control.shape"), hz = p.value("control.rate")
        let center = num(p,"control.offset"), depth = num(p,"control.depth")
        if shape != 4 {
            let pts = (0...256).map { i -> CGPoint in
                let u=CGFloat(i)/256, phase=Float(Double(u)*hz).truncatingRemainder(dividingBy:1)
                let v: Float
                switch shape {
                case 1: v=phase<0.5 ? 4*phase-1 : 3-4*phase
                case 2: v=phase<0.5 ? 1 : -1
                case 3: v=2*phase-1
                default: v=sinf(2 * .pi * phase)
                }
                return point(u, CGFloat(ControlModule.value(v,center:center,depth:depth))/127,r)
            }
            s.band(pts.map { DrawStripPoint(x:$0.x,top:$0.y,bottom:r.maxY) },accent.alpha(0.12),clip:r)
            s.line(pts,1.8*k,accent.alpha(0.85),clip:r)
            s.text("LFO response",CGPoint(x:r.minX+4*k,y:r.minY+15*k),11*k,.regular,accent)
        }
        let matching=events.filter { $0.out && $0.kind == 0xB0 && Int($0.data1) == index(p,"control.cc") && $0.frame >= clock-Int64(rate) }
        let live=matching.map { e in point(CGFloat(Double(e.frame-clock)/rate+1),CGFloat(e.data2)/127,r) }
        if live.count > 1 { s.line(live,1.2*k,FaceTone.ink.alpha(0.7),clip:r) }
        if !live.isEmpty { s.text("Last second · output",CGPoint(x:r.maxX-4*k,y:r.minY+15*k),11*k,.regular,FaceTone.ink2,.right) }
        if let last=live.last { s.dot(last,4*k,FaceTone.ink) }
        if shape == 4 && live.isEmpty { labelEmpty(&s,r,k,"Random · awaiting CC output") }
        let at=point(0.5,CGFloat(center)/127,r)
        return [FaceNode(at:at,hud:0,dragY:"control.offset")]
    }

    private func groove(_ s: inout FaceScene, _ g: CGRect, k: CGFloat) {
        FaceGrid.draw(&s,g,columns:16,rows:2,k:k)
        for lane in 0...1 {
            let rect=CGRect(x:g.minX,y:g.minY+CGFloat(lane)*g.height/2,width:g.width,height:g.height/2)
            s.text(lane==0 ? "Straight · Input" : "Groove · Output",CGPoint(x:rect.minX+5*k,y:rect.minY+16*k),12*k,.medium,FaceTone.ink)
            let list=events.filter { $0.isNoteOn && $0.out == (lane==1) }
            let ink=lane==0 ? FaceTone.ink2 : accent
            for e in list.suffix(128) {
                let u=max(0,min(1,Double(e.frame-clock)/(4*rate)+1))
                let x=rect.minX+CGFloat(u)*rect.width, h=CGFloat(e.data2)/127*(rect.height-26*k)
                let w=max(1,min(rect.width/32,rect.maxX-x))
                s.round(CGRect(x:x,y:rect.maxY-h,width:w,height:max(1,h)),2*k,ink.alpha(0.82))
            }
            if list.isEmpty { labelEmpty(&s,rect,k,lane==0 ? "No input notes" : "No output notes") }
        }
    }

    private func velocity(_ s: inout FaceScene, _ g: CGRect, k: CGFloat, p: FaceParams) -> [FaceNode] {
        let r=plot(&s,g,k:k,seconds:false)
        let pts=(0...127).map { v -> CGPoint in
            let out=VelocityModule.mapped(v,scale:num(p,"velocity.scale"),offset:num(p,"velocity.offset"),
                    curve:num(p,"velocity.curve"),min:index(p,"velocity.min"),max:index(p,"velocity.max"))
            return point(CGFloat(v)/127,CGFloat(out)/127,r)
        }
        s.line([point(0,0,r),point(1,1,r)],1*k,FaceTone.ink3.alpha(0.6))
        s.band(pts.map { DrawStripPoint(x:$0.x,top:$0.y,bottom:r.maxY) },accent.alpha(0.16),clip:r)
        s.line(pts,2*k,accent,clip:r)
        if let input=events.last(where:{ !$0.out && $0.isNoteOn }),
           let output=events.last(where:{ $0.out && $0.isNoteOn && $0.frame==input.frame && $0.data1==input.data1 }) {
            let pos=point(CGFloat(input.data2)/127,CGFloat(output.data2)/127,r)
            s.dot(pos,6*k,FaceTone.ink)
            s.text("\(input.data2) → \(output.data2)",CGPoint(x:r.maxX-4*k,y:r.minY+16*k),12*k,.medium,FaceTone.ink,.right)
        }
        return [FaceNode(at:pts[20],hud:0,dragY:"velocity.min"),
                FaceNode(at:pts[64],hud:0,dragY:"velocity.curve"),
                FaceNode(at:pts[108],hud:0,dragY:"velocity.max")]
    }

    private func remap(_ s: inout FaceScene, _ g: CGRect, k: CGFloat, p: FaceParams) -> [FaceNode] {
        let source=index(p,"remap.source"), input=index(p,"remap.in"), output=index(p,"remap.out")
        let left=CGPoint(x:g.minX+g.width*0.14,y:g.minY+g.height*0.25)
        let right=CGPoint(x:g.maxX-g.width*0.14,y:g.minY+g.height*0.75)
        let a = source==0 ? "CC \(input)" : (source==1 ? "Aftertouch" : "Pitch bend")
        let b = "CC \(output)"
        s.text(a,CGPoint(x:left.x,y:left.y-18*k),14*k,.medium,FaceTone.ink,.center)
        s.text(b,CGPoint(x:right.x,y:right.y-18*k),14*k,.medium,FaceTone.ink,.center)
        let path=(0...64).map { i -> CGPoint in
            let t=CGFloat(i)/64, v=t*t*(3-2*t)
            return CGPoint(x:left.x+t*(right.x-left.x),y:left.y+v*(right.y-left.y))
        }
        s.line(path,2.3*k,accent,clip:g)
        s.dot(left,4*k,accent); s.dot(right,4*k,accent)
        let matched = events.last { e in
            guard !e.out else { return false }
            return source==0 ? e.kind==0xB0 && Int(e.data1)==input : (source==1 ? e.kind==0xD0 : e.kind==0xE0)
        }
        if let e=matched, let sent=events.last(where:{ $0.out && $0.kind==0xB0 && Int($0.data1)==output && $0.frame==e.frame && $0.status & 15 == e.status & 15 }) {
            let v=(source==1 ? e.data1 : e.data2)
            s.text("\(v) → \(sent.data2)",CGPoint(x:g.midX,y:g.maxY-14*k),13*k,.medium,accent,.center)
        } else { s.text("Awaiting controller input",CGPoint(x:g.midX,y:g.maxY-14*k),12*k,.regular,FaceTone.ink3,.center) }
        return [FaceNode(at:path[32],hud:0)]
    }
}
