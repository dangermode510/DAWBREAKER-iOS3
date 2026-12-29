// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - In-app notification banner (every theme)
//
// The original compact capsule with one accent lamp and a single-line message. It
// occupies only a passive overlay below the transport and any background-export controls:
// no layout child, system notification, dismiss key, or intercepted track gesture. A new
// message replaces the old one in the same pill; Session owns the existing hold time and
// serial. MIDI Learn retains its persistent status and priority. VoiceOver hears each new
// message in full; Reduce Motion fades instead of sliding. No per-frame work or live blur.

/// Pure layout, message priority and timing: tools/noticepill/check.sh uses this exact table.
enum NoticePillSpec {
    static let hold: Double = 2.5
    static let topGap: Double = 8
    /// ExportProgressChip has its own 8 pt top padding and 44 pt frame in RootView.
    static let exportChipTop: Double = 8
    static let exportChipHeight: Double = 44
    static let stackGap: Double = 6
    static let minSideMargin: Double = 12
    static let maxSideMargin: Double = 24
    static let bottomGap: Double = 12
    static let maxWidth: Double = 640
    static let height: Double = 34
    static let minWidth: Double = 144
    static let lampSize: Double = 7
    static let minimumScale: Double = 0.75
    static let slideDistance: Double = 24

    static let springResponse: Double = 0.36
    static let springDamping: Double = 0.90
    static let leaveDuration: Double = 0.20
    static let reducedFade: Double = 0.15

    struct Placement: Equatable {
        let centerX: Double
        let top: Double
        let width: Double
        /// Available height, capped at the original pill height.
        let height: Double
        var canPresent: Bool { width >= NoticePillSpec.minWidth && height >= NoticePillSpec.height }
    }

    /// Learn owns the same single banner while it is listening. No new message queue.
    static func visibleMessage(transient: String?, learning: Bool, learnStatus: String) -> String? {
        learning ? (learnStatus.isEmpty ? nil : learnStatus) : transient
    }

    static func top(transportHeight: Double, exportChipShowing: Bool) -> Double {
        let transportBottom = max(0, transportHeight) + topGap
        let exportBottom = exportChipShowing ? exportChipTop + exportChipHeight + stackGap : 0
        return max(transportBottom, exportBottom)
    }

    static func placement(width: Double, height: Double, safeLeading: Double = 0,
                          safeTrailing: Double = 0, safeTop: Double = 0, safeBottom: Double = 0,
                          transportHeight: Double, exportChipShowing: Bool) -> Placement {
        // A normal safe-area overlay reports zero additional insets. If a window extends into
        // them (external display, split window, notch), pay only the reported remaining inset.
        let w = max(0, width), h = max(0, height)
        let leading = min(w, max(0, safeLeading))
        let trailing = min(w - leading, max(0, safeTrailing))
        let usable = max(0, w - leading - trailing)
        let margin = min(maxSideMargin, max(minSideMargin, usable * 0.04))
        let cardWidth = min(maxWidth, max(0, usable - margin * 2))
        let y = max(0, safeTop) + top(transportHeight: transportHeight, exportChipShowing: exportChipShowing)
        let available = max(0, h - y - max(0, safeBottom) - bottomGap)
        return Placement(centerX: leading + usable / 2, top: y, width: cardWidth, height: min(NoticePillSpec.height, available))
    }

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
        func check(_ ok: Bool, _ message: String) { if !ok { f.append("Notice: " + message) } }
        check(s.hold == 2.5, "existing 2.5 s hold is unchanged")
        check(s.height == 34 && s.lampSize == 7 && s.maxWidth == 640 && s.minimumScale == 0.75,
              "original compact capsule geometry and text scaling")
        check(s.top(transportHeight: 56, exportChipShowing: false) >= 56 + s.topGap,
              "banner clears the transport/LCD")
        check(s.top(transportHeight: 20, exportChipShowing: true) >= s.exportChipTop + s.exportChipHeight + s.stackGap,
              "banner clears a background export")
        check(s.visibleMessage(transient: "SAVED", learning: false, learnStatus: "") == "SAVED",
              "ordinary flash is shown")
        check(s.visibleMessage(transient: "SAVED", learning: true, learnStatus: "LISTENING") == "LISTENING",
              "MIDI Learn retains priority")
        check(s.visibleMessage(transient: "SAVED", learning: true, learnStatus: "") == nil,
              "empty MIDI Learn status does not reveal a flash")
        let large = s.placement(width: 1366, height: 1024, transportHeight: 56, exportChipShowing: false)
        check(large.width == s.maxWidth && large.height == s.height && large.centerX == 683 && large.canPresent, "wide iPad caps and centres the pill")
        let narrow = s.placement(width: 300, height: 320, safeLeading: 44, safeTrailing: 10, safeTop: 24,
                                 safeBottom: 21, transportHeight: 56, exportChipShowing: true)
        check(narrow.canPresent && narrow.centerX == 167 && narrow.top == 24 + 64,
              "narrow window fits and centres in its asymmetric safe area")
        let tiny = s.placement(width: 100, height: 80, transportHeight: 56, exportChipShowing: true)
        check(!tiny.canPresent && tiny.width >= 0 && tiny.height >= 0, "tiny window does not clip a banner into controls")
        check(s.springDamping >= 0.85 && s.springDamping <= 1, "arrival is a gentle, largely damped spring")
        check(s.settleTime(response: s.springResponse, damping: s.springDamping) < 0.8, "arrival settles quickly")
        check(s.leaveDuration < s.springResponse && s.reducedFade <= 0.2, "exit is short and Reduce Motion is a fade")
        // Every substantial viewport, including landscape phones, split and Stage Manager.
        for w in stride(from: 120.0, through: 1500, by: 19) {
            for h in stride(from: 80.0, through: 1100, by: 23) {
                for export in [false, true] {
                    let p = s.placement(width: w, height: h, safeLeading: 12, safeTrailing: 8,
                                        safeTop: 14, safeBottom: 16, transportHeight: 56, exportChipShowing: export)
                    if p.canPresent {
                        check(p.centerX - p.width / 2 >= 12 && p.centerX + p.width / 2 <= w - 8 &&
                              p.top >= 14 + 56 && p.top + p.height <= h - 16 - s.bottomGap + 1e-8,
                              "card outside viewport \(w)×\(h)")
                    }
                }
            }
        }
        return f
    }
}

/// Pure input values, so transport and the rest of the workspace are not redrawn by the
/// banner's own animation. Environment accessibility changes still apply to this view.
struct NoticePillLayer: View, Equatable {
    let message: String?
    let exportChipShowing: Bool
    let learning: Bool
    let transportHeight: Double
    let homeBottomInset: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.message == rhs.message && lhs.exportChipShowing == rhs.exportChipShowing &&
            lhs.learning == rhs.learning && lhs.transportHeight == rhs.transportHeight &&
            lhs.homeBottomInset == rhs.homeBottomInset
    }

    var body: some View {
        GeometryReader { geo in
            let p = NoticePillSpec.placement(width: Double(geo.size.width), height: Double(geo.size.height),
                safeLeading: Double(geo.safeAreaInsets.leading), safeTrailing: Double(geo.safeAreaInsets.trailing),
                safeTop: Double(geo.safeAreaInsets.top), safeBottom: max(homeBottomInset, Double(geo.safeAreaInsets.bottom)),
                transportHeight: transportHeight, exportChipShowing: exportChipShowing)
            ZStack(alignment: .top) {
                if p.canPresent {
                    ZStack(alignment: .top) {
                        if let message {
                            NoticePill(message: message, learning: learning, widest: p.width)
                                .transition(reduceMotion ? .opacity : .directionalReveal(.top, distance: NoticePillSpec.slideDistance))
                        }
                    }
                    .frame(width: CGFloat(p.width), height: CGFloat(p.height), alignment: .top)
                    // The sliding pill is clipped to this reserved safe slot, not at the
                    // screen edge: it cannot paint over the LCD even mid-transition.
                    .clipped()
                    .position(x: CGFloat(p.centerX), y: CGFloat(p.top + p.height / 2))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .animation(message == nil ? leave : arrive, value: message == nil)
        .animation(arrive, value: exportChipShowing)
        .onChange(of: message) { m in
            guard let m else { return }
            ScrollMotion.animated(seconds: reduceMotion ? NoticePillSpec.reducedFade :
                NoticePillSpec.settleTime(response: NoticePillSpec.springResponse, damping: NoticePillSpec.springDamping),
                kind: "notices")
            UIAccessibility.post(notification: .announcement, argument: m)
        }
        .allowsHitTesting(false)    // including the entire safe-area overlay, even while moving
    }

    private var arrive: Animation { Self.arrive(reduced: reduceMotion) }
    static func arrive(reduced: Bool) -> Animation {
        reduced ? .easeInOut(duration: NoticePillSpec.reducedFade)
                : .spring(response: NoticePillSpec.springResponse, dampingFraction: NoticePillSpec.springDamping)
    }
    private var leave: Animation {
        .easeIn(duration: reduceMotion ? NoticePillSpec.reducedFade : NoticePillSpec.leaveDuration)
    }
}

/// Restore the original message-only capsule while keeping the newer passive safe-area layer.
struct NoticePill: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    let message: String
    let learning: Bool
    let widest: Double

    var body: some View {
        HStack(spacing: 9) {
            Circle().fill(paletteWatch.accent)
                .frame(width: NoticePillSpec.lampSize, height: NoticePillSpec.lampSize)
                .accessibilityHidden(true)
            Text(message)
                .font(Hardware.label(11)).kerning(1.1)
                .foregroundStyle(paletteWatch.textPrimary)
                .lineLimit(1).minimumScaleFactor(NoticePillSpec.minimumScale).truncationMode(.middle)
                .contentTransition(.opacity)
        }
        .padding(.leading, 14).padding(.trailing, 18)
        .frame(height: NoticePillSpec.height)
        .background(Capsule().fill(paletteWatch.popover))
        .overlay(Capsule().strokeBorder(paletteWatch.textSecondary.opacity(contrast == .increased ? 0.65 : 0.18)))
        .frame(maxWidth: widest)
        .fixedSize(horizontal: false, vertical: true)
        .animation(NoticePillLayer.arrive(reduced: reduceMotion), value: message)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(learning ? "MIDI LEARN, " + message : message))
        .accessibilityAddTraits(.updatesFrequently)
    }
}
