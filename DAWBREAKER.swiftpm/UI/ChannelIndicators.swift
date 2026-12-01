// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import SwiftUI

// MARK: - Mute and solo indication shared by every M / S key
//
// Explicit and implicit states stay apart:
//   • M lit solid: the channel is muted (Track.mute).
//   • M flashing: the channel is silent only because something else is soloed
//     (Project.implicitlyMutedChannels, ChannelLive.implicitMute). Its own mute is untouched.
//   • S lit solid: the channel is soloed (Track.solo).
//   • S with a slash: Solo Safe (Track.soloSafe), it keeps sounding through other solos.
// Every flashing key reads one IndicationPhase, so the track headers, mixer, Fader window and
// sequencer lanes blink together. The phase only ticks while at least one key flashes; with
// Reduce Motion on, an implicit mute is a steady half-lit key instead of a blink.

/// The one blink every flashing control follows. A single main-run-loop timer, started by the
/// first flashing key and stopped when the last one leaves, so nothing ticks when nothing blinks.
/// Main thread only (views join and leave; the timer runs on the main run loop).
final class IndicationPhase: ObservableObject {
    static let shared = IndicationPhase()
    /// Half a blink: lit for this long, dark for this long.
    static let halfPeriod: TimeInterval = 0.4
    @Published private(set) var lit = true
    private var users = 0
    private var timer: Timer?

    func join() {
        users += 1
        guard timer == nil else { return }
        // The phase comes from the clock, so a key that starts flashing joins the others in step.
        lit = Self.phase(at: Date())
        let t = Timer(timeInterval: Self.halfPeriod / 2, repeats: true) { _ in
            let now = IndicationPhase.phase(at: Date())
            if IndicationPhase.shared.lit != now { IndicationPhase.shared.lit = now }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func leave() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        timer?.invalidate()
        timer = nil
    }

    static func phase(at date: Date) -> Bool {
        Int(floor(date.timeIntervalSinceReferenceDate / halfPeriod)) % 2 == 0
    }
}

/// The flashing fill of an implicitly muted M key: the mute colour over the key, on the shared
/// phase. Only exists while the key is implicitly muted, so idle keys watch nothing.
private struct ImplicitMuteFlash: View {
    let color: Color
    let corner: CGFloat
    @ObservedObject private var phase = IndicationPhase.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(color)
            .opacity(reduceMotion ? 0.35 : (phase.lit ? 0.6 : 0.08))
            .allowsHitTesting(false)
            .onAppear { if !reduceMotion { phase.join() } }
            .onDisappear { if !reduceMotion { phase.leave() } }
            .onChange(of: reduceMotion) { steady in steady ? phase.leave() : phase.join() }
    }
}

/// Solo Safe's mark: a slash corner to corner across the S key.
private struct SoloSafeSlash: View {
    let color: Color
    var body: some View {
        GeometryReader { g in
            Path { p in
                let inset = min(g.size.width, g.size.height) * 0.2
                p.move(to: CGPoint(x: inset, y: g.size.height - inset))
                p.addLine(to: CGPoint(x: g.size.width - inset, y: inset))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        .allowsHitTesting(false)
    }
}

extension View {
    /// An M key silenced by another channel's solo: flashes in `color` on the shared phase.
    @ViewBuilder func implicitMute(_ on: Bool, color: Color, corner: CGFloat) -> some View {
        if on {
            overlay(ImplicitMuteFlash(color: color, corner: corner))
                .accessibilityValue("Silenced by solo")
        } else {
            self
        }
    }

    /// An S key on a Solo Safe channel: a slash across it.
    @ViewBuilder func soloSafeMark(_ on: Bool, color: Color) -> some View {
        if on {
            overlay(SoloSafeSlash(color: color)).accessibilityHint("Solo Safe")
        } else {
            self
        }
    }
}
