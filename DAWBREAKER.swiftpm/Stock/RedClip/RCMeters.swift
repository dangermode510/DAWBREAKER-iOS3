// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from RedClip. Renamed types: see Stock/RedClip/PORT_NOTES.md.
import SwiftUI

/// Pulls meter values from the audio thread at display rate and applies ballistics.
/// The audio thread only ever writes "max since last read"; the UI reads and clears.
final class MeterReader {
    let shared: SharedState
    private(set) var inL: Float = 0, inR: Float = 0, outL: Float = 0, outR: Float = 0
    private(set) var inHold: Float = 0, outHold: Float = 0
    private(set) var inLUFS: Float = -70, outLUFS: Float = -70
    private(set) var reduction: Float = 0
    private(set) var clipLit = false
    private var clipUntil = Date.distantPast
    private var holdUntilIn = Date.distantPast, holdUntilOut = Date.distantPast
    private var last = Date.distantPast
    let stereo = StereoMeterState()
    let scope = ScopeReader()

    init(shared: SharedState) { self.shared = shared }

    /// Safe to call from several views in the same frame; only the first call per frame reads.
    func update(_ now: Date) {
        guard now.timeIntervalSince(last) > 0.008 else { return }
        let dt = Float(min(now.timeIntervalSince(last), 0.1))
        last = now
        let m = shared.meters
        func take(_ i: Meter) -> Float { m.exchange(i.rawValue, 0) }   // read and clear in one atomic step

        let fall = pow(10, -24 * dt / 20)   // 24 dB/s release
        inL = max(take(.inPeakL), inL * fall); inR = max(take(.inPeakR), inR * fall)
        outL = max(take(.outPeakL), outL * fall); outR = max(take(.outPeakR), outR * fall)

        // peak-hold markers: sit for 1.5 s, then glide down at 12 dB/s
        let holdFall = pow(10, -12 * dt / 20)
        let ip = max(inL, inR), op = max(outL, outR)
        if ip >= inHold { inHold = ip; holdUntilIn = now.addingTimeInterval(1.5) }
        else if now > holdUntilIn { inHold = max(ip, inHold * holdFall) }
        if op >= outHold { outHold = op; holdUntilOut = now.addingTimeInterval(1.5) }
        else if now > holdUntilOut { outHold = max(op, outHold * holdFall) }

        if take(.clip) > 0 { clipUntil = now.addingTimeInterval(0.4) }
        clipLit = now < clipUntil

        let r = take(.reductionDB)
        reduction = max(r, reduction - 12 * dt)

        inLUFS = m[Meter.inLUFS.rawValue]
        outLUFS = m[Meter.outLUFS.rawValue]
    }

    /// Nothing left to draw: every meter, hold marker, the clip light and the CLIP number are
    /// at rest (a face's display-rate redraw pauses, see RestingTimeline).
    var isResting: Bool {
        max(max(inL, inR), max(outL, outR)) < 1e-4 && max(inHold, outHold) < 1e-4 && !clipLit && reduction < 0.05
    }
}
