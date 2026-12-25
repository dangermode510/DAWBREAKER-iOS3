// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Frozen-time, small-signal response of the running modulation DSP. The nonlinear feedback
/// soft clip has unity slope at zero; the graph is not a measurement of saturated audio.
enum NativeModulationResponse {
    private struct C {
        var r: Double
        var i: Double = 0
        static func + (a: C,b: C) -> C { C(r:a.r+b.r,i:a.i+b.i) }
        static func - (a: C,b: C) -> C { C(r:a.r-b.r,i:a.i-b.i) }
        static func * (a: C,b: C) -> C { C(r:a.r*b.r-a.i*b.i,i:a.r*b.i+a.i*b.r) }
        static func * (a: C,b: Double) -> C { C(r:a.r*b,i:a.i*b) }
        static func / (a: C,b: C) -> C {
            let d = max(b.r*b.r+b.i*b.i,1e-20)
            return C(r:(a.r*b.r+a.i*b.i)/d,i:(a.i*b.r-a.r*b.i)/d)
        }
        static func z(_ phase: Double) -> C { C(r:cos(phase),i:sin(phase)) }
        var db: Double { 20*log10(max(hypot(r,i),1e-6)) }
    }
    static func flanger(hz:Double,rate:Double,delayMs:Double,feedback:Double,cutoff:Double,dry:Double,wet:Double,output:Double) -> Double {
        let w = -2 * Double.pi * min(hz,rate/2)/rate
        let d = delayMs * rate / 1000, integral = floor(d), part = d-integral
        let z = C.z(w)
        let delay = C.z(w*integral)*(1-part)+C.z(w*(integral+1))*part
        // Same one-pole low-pass and one-sample feedback state as StockFlangerDSP.
        let a = 1-exp(-2*Double.pi*cutoff/rate)
        let lowpass = C(r:a)/(C(r:1)-z*(1-a))
        let path = delay*lowpass
        let h = path/(C(r:1)-path*z*feedback)
        return (C(r:dry)+h*wet).db+output
    }
    static func phaser(hz:Double,rate:Double,coefficient a:Double,stages:Int,feedback:Double,dry:Double,wet:Double,output:Double) -> Double {
        let z = C.z(-2*Double.pi*min(hz,rate/2)/rate)
        let allpass = (C(r:a)+z)/(C(r:1)+z*a)
        var path = C(r:1)
        for _ in 0..<min(max(stages,2),12) { path = path * allpass }
        let h = path/(C(r:1)-path*z*feedback)
        return (C(r:dry)+h*wet).db+output
    }
}
