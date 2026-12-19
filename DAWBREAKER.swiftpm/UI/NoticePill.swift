// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Notice pill (every theme)
//
// The short lines the app shows after an action ("SAVED", "NOTHING TO PASTE", a tool's name,
// Learn MIDI's prompts) drop in from the top of the screen as one live pill:
//
//   arrive     the pill drops from above the screen edge on a soft spring and settles under it
//   update     a new line while the pill is up keeps the same pill: the words cross-fade and the
//              pill's width follows on the same spring, and the hold time starts again
//   leave      after `NoticePillSpec.hold` seconds it lifts back out, quicker than it came
//   export     a background export's chip keeps the top spot; the pill sits just under it
//
// The pill never takes a touch (whatever is under it stays usable), is read out by VoiceOver
// when it changes, and under Reduce Motion it only fades. Cost: one small capsule moved by
// offset and opacity on the render server while it arrives or leaves; nothing runs per frame
// while it is up and nothing at all while it is gone.

/// The pure layout and timing table (no SwiftUI), checked on Linux by tools/noticepill/check.sh.
enum NoticePillSpec {
    /// How long a line stays up after it was last shown, in seconds.
    static let hold: Double = 2.5
    /// Pill height and the gap above it, in points.
    static let height: Double = 34
    static let topGap: Double = 8
    /// The background export chip's height (ExportProgressChip) and the gap under it.
    static let exportChipHeight: Double = 44
    static let stackGap: Double = 6
    /// The pill never runs closer to the screen's sides than this; past that the words shrink
    /// to `minimumScale`, then truncate in the middle.
    static let sideMargin: Double = 96
    static let maxWidth: Double = 640
    static let minimumScale: Double = 0.75
    /// The lamp at the pill's leading end.
    static let lampSize: Double = 7

    /// Arrive and width changes: a spring that settles with a small, quick give (the pill
    /// overlaps nothing, so a touch of overshoot reads as dropping in, not as a glitch).
    static let springResponse: Double = 0.42
    static let springDamping: Double = 0.78
    /// Leaving: a short ease-in, about half the arrival.
    static let leaveDuration: Double = 0.2
    /// Reduce Motion: a plain fade this long, in and out.
    static let reducedFade: Double = 0.15

    /// The pill's top edge, from the top of the screen.
    static func top(exportChipShowing: Bool) -> Double {
        topGap + (exportChipShowing ? exportChipHeight + stackGap : 0)
    }

    /// The widest the pill may draw on a screen this wide.
    static func widest(screenWidth: Double) -> Double {
        max(0, min(maxWidth, screenWidth - 2 * sideMargin))
    }

    /// How long a spring of this response takes to come to rest (within 0.1 %), in seconds:
    /// what Settings › General › Smoothness counts as moving.
    static func settleTime(response: Double, damping: Double) -> Double {
        let omega = 2 * Double.pi / response
        return log(1000) / (damping * omega)
    }
}

/// R NOTICE (Settings › General › Self-Test, and tools/noticepill/check.sh on Linux).
enum NoticePillSelfTest {
    static func failures() -> [String] {
        var f: [String] = []
        let s = NoticePillSpec.self
        if !(s.hold >= 2 && s.hold <= 4) { f.append("Notice: a line stays up 2–4 s (is \(s.hold))") }
        if s.height < 28 { f.append("Notice: the pill is at least 28 pt tall for its 11 pt line") }
        if s.top(exportChipShowing: true) < s.topGap + s.exportChipHeight {
            f.append("Notice: the pill sits below the export chip, never over it")
        }
        if s.top(exportChipShowing: false) != s.topGap { f.append("Notice: with no export the pill sits at the top gap") }
        if s.widest(screenWidth: 1366) != s.maxWidth { f.append("Notice: a wide screen caps the pill at maxWidth") }
        if s.widest(screenWidth: 744) > 744 - 2 * s.sideMargin { f.append("Notice: a narrow screen keeps the side margins") }
        if s.widest(screenWidth: 100) != 0 { f.append("Notice: a too-narrow screen gives no negative width") }
        if !(s.springDamping >= 0.7 && s.springDamping < 1) { f.append("Notice: the arrival spring gives a little and settles (damping 0.7…1)") }
        let settle = s.settleTime(response: s.springResponse, damping: s.springDamping)
        if settle > 0.8 { f.append("Notice: the arrival settles within 0.8 s (is \(settle))") }
        if s.leaveDuration >= s.springResponse { f.append("Notice: the pill leaves quicker than it arrives") }
        if s.reducedFade > 0.2 { f.append("Notice: Reduce Motion is one short fade") }
        if !(s.minimumScale > 0.5 && s.minimumScale < 1) { f.append("Notice: long lines shrink a little before truncating") }
        return f
    }
}

/// The pill layer: put over the whole screen with `.overlay(alignment: .top)`. Takes plain
/// values, so the rest of the screen is not redrawn when a line comes or goes.
struct NoticePillLayer: View, Equatable {
    /// The line to show, or nil when nothing is up.
    let message: String?
    /// A background export's chip holds the top spot (UI/RootView.swift, ExportProgressChip).
    let exportChipShowing: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                if let message {
                    NoticePill(message: message, widest: NoticePillSpec.widest(screenWidth: geo.size.width))
                        .padding(.top, NoticePillSpec.top(exportChipShowing: exportChipShowing))
                        .transition(Self.transition)
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .animation(message == nil ? Self.leave : Self.arrive, value: message == nil)
        .animation(Self.arrive, value: exportChipShowing)
        .onChange(of: message) { m in
            guard let m else { return }
            ScrollMotion.animated(seconds: Self.arrivalSeconds, kind: "notices")
            UIAccessibility.post(notification: .announcement, argument: m.capitalized)
        }
        .allowsHitTesting(false)      // a notice never eats a tap on what is under it
    }

    private static var reduced: Bool { UIAccessibility.isReduceMotionEnabled }

    private static var transition: AnyTransition {
        reduced ? .opacity : .move(edge: .top).combined(with: .opacity)
    }

    static var arrive: Animation {
        reduced ? .easeInOut(duration: NoticePillSpec.reducedFade)
                : .spring(response: NoticePillSpec.springResponse, dampingFraction: NoticePillSpec.springDamping)
    }

    private static var leave: Animation {
        .easeIn(duration: reduced ? NoticePillSpec.reducedFade : NoticePillSpec.leaveDuration)
    }

    private static var arrivalSeconds: Double {
        reduced ? NoticePillSpec.reducedFade
                : NoticePillSpec.settleTime(response: NoticePillSpec.springResponse, damping: NoticePillSpec.springDamping)
    }
}

/// One pill: a lamp and the line, on the popover role with a light rim, like the export chip.
struct NoticePill: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let message: String
    let widest: Double

    var body: some View {
        HStack(spacing: 9) {
            Circle().fill(Hardware.accent)
                .frame(width: NoticePillSpec.lampSize, height: NoticePillSpec.lampSize)
                .shadow(color: Hardware.accent.opacity(0.6), radius: 3)
            Text(message)
                .font(Hardware.label(11)).kerning(1.1)
                .foregroundStyle(Hardware.textPrimary)
                .lineLimit(1).minimumScaleFactor(NoticePillSpec.minimumScale).truncationMode(.middle)
                .contentTransition(.opacity)
        }
        .padding(.leading, 14).padding(.trailing, 18)
        .frame(height: NoticePillSpec.height)
        .background(Capsule().fill(Hardware.popover))
        .overlay(Capsule().strokeBorder(Hardware.textSecondary.opacity(0.18)))
        .shadow(color: .black.opacity(0.28), radius: 14, y: 5)
        .frame(maxWidth: widest)
        .fixedSize(horizontal: false, vertical: true)
        // A new line while the pill is up: the words cross-fade and the width follows.
        .animation(NoticePillLayer.arrive, value: message)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}
