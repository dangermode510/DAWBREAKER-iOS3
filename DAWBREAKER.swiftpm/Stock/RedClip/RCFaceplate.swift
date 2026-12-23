// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from RedClip. Renamed types: see Stock/RedClip/PORT_NOTES.md.
import SwiftUI

// MARK: - Faceplate finishes

/// Face1 is the red picture; Face1_platinum is the same face in a platinum finish.
enum Faceplate: String, CaseIterable {
    case face1 = "Face1"
    case face1Platinum = "Face1_platinum"

    var title: String { self == .face1 ? "RedClip Standard" : "RedClip Platinum" }
}

/// What changes between finishes: the pictures and the colour of the printed legends.
struct PlateTheme {
    let suffix: String              // asset-name suffix, "" or "Platinum"
    let text: Color                 // values, unlit legends
    let textDim: Color              // unselected A/B letter
    let litText: Color              // legend on a lit red cell
    let textShadow: Color
    let pointer: [Color]            // knob pointer gradient

    func image(_ base: String) -> String { base + suffix }

    static let red = PlateTheme(
        suffix: "",
        text: Color(red: 0.97, green: 0.94, blue: 0.93),
        textDim: Color(white: 0.72),
        litText: Color(red: 0.32, green: 0.02, blue: 0.03),
        textShadow: .black.opacity(0.45),
        pointer: [Color(red: 1, green: 0.97, blue: 0.9), Color(red: 0.86, green: 0.82, blue: 0.75)])

    static let platinum = PlateTheme(
        suffix: "Platinum",
        text: Color(red: 0.13, green: 0.13, blue: 0.14),
        textDim: Color(white: 0.3),
        litText: Color(red: 1, green: 0.96, blue: 0.95),
        textShadow: .white.opacity(0.5),
        pointer: [Color(white: 0.12), Color(white: 0.02)])
}

// MARK: - Colours and layout helpers

enum Plate {
    static let text = Color(red: 0.97, green: 0.94, blue: 0.93)
    static let textDim = Color(white: 0.72)
    static let glow = Color(red: 1.0, green: 0.27, blue: 0.27)
    static let glowHot = Color(red: 1.0, green: 0.55, blue: 0.52)
    static let litText = Color(red: 0.32, green: 0.02, blue: 0.03)
}

extension View {
    /// Puts a view at a rectangle given in picture pixels (top-left origin).
    func place(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) -> some View {
        frame(width: w, height: h).position(x: x + w / 2, y: y + h / 2)
    }
    func place(_ r: CGRect) -> some View {
        place(x: r.minX, y: r.minY, w: r.width, h: r.height)
    }
}

// MARK: - Meters (from the RED CLIP animation pack: RMS-style LEDs with a separate peak hold)

/// Level detectors for the four LED strips: 40 ms rise / 250 ms fall smoothing of the RMS of
/// every sample since the last frame, peak markers that hold for 600 ms and then fall at 20 dB/s.
/// Fed from the audio thread's sample rings (input after the Input knob, before Drive and the
/// clipper; final output after Mix, Output and Bypass, never capped at the ceiling). Every sample
/// the engine wrote counts, however the audio blocks and display frames line up; the last level
/// is kept between blocks and decays to silence once no audio has arrived for 150 ms.
/// These are digital RMS-style level meters, not calibrated analog VU meters.
final class StereoMeterState {
    static let staleAfter: TimeInterval = 0.15
    private(set) var levels = [Double](repeating: 0, count: 4)     // inL, inR, outL, outR (linear RMS)
    private(set) var hold = [Double](repeating: -120, count: 4)    // dBFS; at or below -60 nothing is drawn
    private var timers = [Double](repeating: 0, count: 4)
    private var targetRms = [Double](repeating: 0, count: 4)
    private var last: Date?
    private var lastSnapshot = Date.distantPast
    private var lastTotal = -1

    func update(_ shared: SharedState, now: Date) {
        if let last, now.timeIntervalSince(last) < 0.008 { return }      // once per frame
        let dt = min(max(now.timeIntervalSince(last ?? now), 0), 0.1)
        last = now
        let total = shared.ringTotal.acquire()
        // Samples written since the last frame. A long stall can't read more than half the ring,
        // so the audio thread is never overwriting the stretch being read.
        let fresh = lastTotal < 0 ? 0 : min(max(total &- lastTotal, 0), SharedState.ringSize / 2)
        lastTotal = total
        if fresh > 0 { lastSnapshot = now }
        let stale = now.timeIntervalSince(lastSnapshot) > Self.staleAfter
        for n in 0..<4 {
            let ring = n == 0 ? shared.meterInL : n == 1 ? shared.meterInR : n == 2 ? shared.meterOutL : shared.meterOutR
            var sum: Double = 0, peak: Double = 0
            for k in 0..<fresh {
                let v = Double(ring[(total - 1 - k) & SharedState.ringMask])
                sum += v * v
                peak = max(peak, abs(v))
            }
            if fresh > 0 { targetRms[n] = (sum / Double(fresh)).squareRoot() }
            let rms = stale ? 0 : targetRms[n]
            if stale { peak = 0 }
            let coeff = exp(-dt / (rms > levels[n] ? 0.04 : 0.25))
            levels[n] = coeff * levels[n] + (1 - coeff) * rms
            let pdb = 20 * log10(max(peak, 1e-6))
            let holdLeft = timers[n]
            timers[n] = max(0, holdLeft - dt)
            hold[n] = max(-120, hold[n] - 20 * max(0, dt - holdLeft))   // falls only once the hold runs out
            if pdb >= hold[n] { hold[n] = pdb; timers[n] = 0.6 }
        }
    }

    /// Both strips dark and every hold marker gone (the meters' redraw may rest).
    var isResting: Bool { levels.allSatisfy { $0 < 1e-5 } && hold.allSatisfy { $0 <= -60 } }
}

// MARK: - Screen (from the RED CLIP animation pack: live input vs final output)

// Color(hex:) comes from the piano roll's RollTheme.swift (same sRGB mapping).
