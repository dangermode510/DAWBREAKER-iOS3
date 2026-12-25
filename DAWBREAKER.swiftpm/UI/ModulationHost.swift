// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// The DSP-backed adapters for native modulation graphs. They read the actual parameters,
/// meter values passed by ModulationFace, and the same persisted curve state used by the DSP.
enum ModulationHost {
    static func maths(sampleRate: Double, instance: KitInstance? = nil) -> ModulationMaths {
        let rate = sampleRate > 0 ? sampleRate : 48_000
        func pulse(_ lane: Int, _ p: FaceParams) -> Pulse.Curve {
            let shape = Int(p.value(Pulse.laneShapeIDs[lane]).rounded())
            if shape != 0 { return Pulse.shape(shape) }
            return PulseWork.drawn(instance?.model.extras ?? KitExtras(), lane: lane)
        }
        func time(_ lane: Int, _ p: FaceParams) -> TimebombPattern {
            let slot = min(max(Int(p.value("timebomb.slot"))+1,1),Timebomb.slotCount)
            let patterns = Timebomb.patterns(slot:slot,values:p.value,extras:instance?.model.extras ?? KitExtras())
            return lane == 0 ? patterns.time : patterns.volume
        }
        return ModulationMaths(response: { name,p,hz,state in
            let gains = modMixGains(Float(p.value(name == "FLANGER" ? "flanger.mix" : "phaser.mix")))
            if name == "FLANGER" {
                return NativeModulationResponse.flanger(hz:hz,rate:rate,delayMs:state,
                    feedback:p.value("flanger.feedback")/100,cutoff:p.value("flanger.highcut"),dry:Double(gains.dry),
                    wet:Double(gains.wet)*(p.on("flanger.invert") ? -1 : 1), output:p.value("flanger.output"))
            }
            return NativeModulationResponse.phaser(hz:hz,rate:rate,
                coefficient:Double(StockPhaser.coefficient(state,sampleRate:rate)),
                stages:StockPhaser.stageCount(Int(p.value("phaser.stages"))),
                feedback:p.value("phaser.feedback")/100,dry:Double(gains.dry),wet:Double(gains.wet),output:p.value("phaser.output"))
        }, points: { name,lane,p in
            if name == "PULSE" {
                let c = pulse(lane,p)
                return (0..<c.count).map { CGPoint(x:c.x[$0],y:c.y[$0]) }
            }
            let t = time(lane,p)
            return t.nodes.map { CGPoint(x:$0.x,y:lane == 0 ? 1-$0.y : $0.y) }
        }, sampled: { name,lane,p in
            if name == "PULSE" {
                let c = pulse(lane,p)
                return (0...256).map { c.value(Double($0)/256) }
            }
            let t = time(lane,p)
            return (0...256).map { i in
                let y = t.value(at:Double(i)/256)
                return lane == 0 ? 1-y : y
            }
        }, snap: { p,x in
            let idx = min(max(Int(p.value("timebomb.snap")),0),Timebomb.snaps.count-1)
            let division = Timebomb.snaps[idx].beats
            guard division > 0 else { return x }
            let m = instance?.mailbox.readMeters()
            let length = m.flatMap { $0.indices.contains(Timebomb.Meter.lengthBeats) && $0[Timebomb.Meter.lengthBeats] > 0 ? Double($0[Timebomb.Meter.lengthBeats]) : nil }
                ?? Timebomb.lengthBeats(Int(p.value("timebomb.length")),beatsPerBar:4)
            let steps = max(length/division,1)
            return min(max((x*steps).rounded()/steps,0),1)
        }, metadata: { name,lane,p in
            if name == "PULSE" {
                let c = pulse(lane,p)
                return (0..<c.count).map { CGPoint(x:c.cx[$0],y:c.cy[$0]) }
            }
            return time(lane,p).nodes.map { CGPoint(x:Double($0.shape.rawValue),y:$0.amount) }
        })
    }

    /// Native gestures use the same conversion/undo path as the web faces. A packet contains
    /// only the edited lane, never replaces all other lanes or slots.
    static func applyCurve(_ name: String, fields f: [String:Double], instance: KitInstance) {
        let limit = name == "PULSE" ? Pulse.maxPoints : TimebombPattern.maxNodes
        guard let n = f["count"], n.isFinite, n >= 2, n <= Double(limit),
              let rawLane = f["lane"], rawLane.isFinite, rawLane >= 0, rawLane <= 3 else { return }
        let count = Int(n), lane = Int(rawLane)
        var flat:[Double] = [], nodes:[TimebombNode] = []
        for i in 0..<count {
            guard let x = f["x\(i)"], let y = f["y\(i)"], x.isFinite, y.isFinite, (0...1).contains(x),(0...1).contains(y),
                  let a = f["a\(i)"],let b = f["b\(i)"],a.isFinite,b.isFinite else { return }
            if name == "PULSE" { flat += [x,y,a,b] }
            else {
                let shape = TimebombShape(rawValue:Int(min(max(a,0),4))) ?? .line
                nodes.append(TimebombNode(x:x,y:lane == 0 ? 1-y : y,shape:shape,amount:b))
            }
        }
        let d = instance.definition
        if name == "PULSE" {
            let curve = Pulse.Curve(flat)
            let i = d.i(Pulse.laneShapeIDs[lane])
            instance.model.setMany("Curve") { values,extras in
                values[i] = 0
                extras.numbers[Pulse.curveKey(lane)] = curve.flat
                // Native Bézier controls are the source of truth. The legacy web face converts
                // the DSP's stored curve on opening; don't leave stale face-only node geometry.
                extras.numbers.removeValue(forKey:PluginFaceExtras.pulseFaceKey(lane))
            }
            return
        }
        guard name == "TIMEBOMB", lane < 2, let slot = f["slot"], slot.isFinite, slot >= 0, slot < 12 else { return }
        let s = Int(slot)+1, isTime = lane == 0
        let pattern = TimebombPattern(nodes:nodes)
        let i = d.i(isTime ? Timebomb.timeID(s) : Timebomb.volumeID(s))
        instance.model.setMany("Pattern") { values,extras in
            values[i] = 0
            extras.numbers[isTime ? Timebomb.timeKey(s) : Timebomb.volumeKey(s)] = pattern.numbers
            extras.numbers[PluginFaceExtras.timebombFaceKey(s,time:isTime)] = PluginFaceExtras.faceNodes(pattern,time:isTime)
        }
    }
}
