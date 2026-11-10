// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Get Started: the card and the ring
//
// The card docks under the workspace, above the bottom bar, in the same column as the other
// windows: it takes its own height (the Tracks area and the docks above give way), so it never
// covers a control. The ring is the one drawn decoration: an outline around the part of the
// screen the step talks about, on top of everything but taking no touches
// (`allowsHitTesting(false)`), listed in docs/STATUS.md as an intentional overlay.
//
// Views mark their part with `.tourSpot(_:)`. Only the ringed spot reports its frame (an
// anchor preference read by the ring), so the marks cost nothing while the tour is closed.
// Rules and steps: Model/GetStarted.swift; state: Model/Session+GetStarted.swift.

private struct TourSpotShownKey: EnvironmentKey { static let defaultValue: TourSpot? = nil }

extension EnvironmentValues {
    /// The spot the tour rings right now (nil while it is closed).
    var tourSpotShown: TourSpot? {
        get { self[TourSpotShownKey.self] }
        set { self[TourSpotShownKey.self] = newValue }
    }
}

/// The ringed spot's frame, reported by the one view marked with it.
struct TourSpotAnchors: PreferenceKey {
    static var defaultValue: [TourSpot: Anchor<CGRect>] = [:]
    static func reduce(value: inout [TourSpot: Anchor<CGRect>], nextValue: () -> [TourSpot: Anchor<CGRect>]) {
        value.merge(nextValue()) { first, _ in first }
    }
}

private struct TourSpotMark: ViewModifier {
    let spot: TourSpot
    @Environment(\.tourSpotShown) private var shown

    func body(content: Content) -> some View {
        content.anchorPreference(key: TourSpotAnchors.self, value: .bounds) { [spot, shown] a in
            shown == spot ? [spot: a] : [:]
        }
    }
}

extension View {
    /// Marks this view as a part of the screen the Get Started tour can ring.
    func tourSpot(_ spot: TourSpot) -> some View { modifier(TourSpotMark(spot: spot)) }
}

/// Wraps the workspace: tells the marks which spot is ringed and draws the ring over it.
/// `covered`: a modal card (Settings, Projects, Export) is up, so the ring stays hidden.
/// `onStart`: the tour just opened (the Settings window that started it closes).
struct GetStartedScope<Content: View>: View {
    @ObservedObject var guide: GetStartedGuide
    var covered = false
    var onStart: () -> Void = {}
    @ViewBuilder let content: () -> Content

    var body: some View {
        let spot = covered ? nil : guide.spot
        content()
            .environment(\.tourSpotShown, spot)
            .overlayPreferenceValue(TourSpotAnchors.self) { anchors in
                GetStartedRingLayer(anchor: spot.flatMap { anchors[$0] })
                    .motion(.window, value: spot)
            }
            .onChange(of: guide.isRunning) { running in if running { onStart() } }
    }
}

/// The ring: an accent outline with a soft halo, both strokes (no fill, no shadow modifier).
private struct GetStartedRingLayer: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let anchor: Anchor<CGRect>?

    var body: some View {
        GeometryReader { g in
            if let anchor, let r = GetStartedRing.frame(around: g[anchor], in: g.size) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(paletteWatch.accent.opacity(0.28), lineWidth: 8)
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(paletteWatch.accent, lineWidth: 2.5)
                }
                .frame(width: r.width, height: r.height)
                .position(x: r.midX, y: r.midY)
                .transition(.opacity)
            }
        }
        .allowsHitTesting(false)          // a drawn outline: every control under it still works
        .accessibilityHidden(true)
    }
}

/// The card's place in the workspace column: empty (no height) while the tour is closed.
struct GetStartedDock: View {
    @ObservedObject var guide: GetStartedGuide

    var body: some View {
        VStack(spacing: 0) {
            if let step = guide.current, let index = guide.index {
                GetStartedCard(step: step, index: index, steps: guide.steps)
                    .transition(.dockWindow)
            }
        }
        .motion(.dock, value: guide.isRunning)
    }
}

/// One step: the chapter menu and progress, the title and words, the modules of a 500-series
/// folder, and the keys (Try it, Back, Next, End).
struct GetStartedCard: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    let step: TourStep
    let index: Int
    let steps: [TourStep]

    static let height: CGFloat = 188
    static let keyColumn: CGFloat = 236

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            words
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            keys
                .frame(width: Self.keyColumn)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .background(NeuBar(fill: paletteWatch.panel))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Get Started")
    }

    // MARK: Words

    private var words: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            Text(step.title)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(paletteWatch.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.8)
            ScrollView(.vertical, showsIndicators: true) {
                Text(step.text)
                    .font(.system(size: 13))
                    .foregroundStyle(paletteWatch.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            if !step.modules.isEmpty { modules }
        }
    }

    private var header: some View {
        let place = GetStartedPosition.place(index, in: steps)
        return HStack(spacing: 12) {
            Menu {
                ForEach(TourChapter.allCases, id: \.self) { c in
                    Button { session.getStartedJump(c) } label: {
                        if c == step.chapter { MenuCheckedLabel(c.rawValue) } else { Text(c.rawValue) }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text("GET STARTED · \(step.chapter.rawValue.uppercased())").font(Hardware.label(10)).kerning(1)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(paletteWatch.textPrimary)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(NeuSurface(style: .raised, fill: paletteWatch.control, corner: 6, depth: 2))
            }
            .accessibilityLabel("Chapters")
            Text("\(place.number) of \(place.of)")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(paletteWatch.textSecondary)
            if let keys = step.keys {
                Text(keys)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(paletteWatch.textPrimary)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(NeuSurface(style: .inset, fill: paletteWatch.well, corner: 6, depth: 1.5))
                    .accessibilityLabel("Keys: \(keys)")
            }
            Spacer(minLength: 0)
            GetStartedProgress(fraction: GetStartedPosition.progress(index, count: steps.count))
                .frame(width: 140, height: 8)
        }
    }

    /// A 500-series folder: every module, each one a key that loads it into the selected track's rack.
    private var modules: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(step.modules, id: \.typeID) { m in
                    Button { session.getStartedLoad(m.typeID, .rack500) } label: { GetStartedModuleChip(module: m) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(m.name), \(m.subtitle). Put it in the Efx Rack")
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 5)
        }
        .frame(height: 50)
    }

    // MARK: Keys

    private var keys: some View {
        let last = index == steps.count - 1
        return VStack(spacing: 10) {
            if let t = step.tryIt {
                GetStartedKey(title: t.title, icon: "hand.tap", tint: true) { session.getStartedTry(t) }
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                GetStartedKey(title: "Back", icon: "chevron.left", enabled: index > 0) { session.getStartedBack() }
                GetStartedKey(title: last ? "Done" : "Next", icon: last ? "checkmark" : "chevron.right", primary: true) { session.getStartedNext() }
            }
            GetStartedKey(title: last ? "Close" : "End the tour", icon: "xmark") { session.endGetStarted(finished: last) }
        }
    }
}

/// The tour's progress: a soft groove filled with the accent.
private struct GetStartedProgress: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let fraction: Double

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                NeuCapsule(style: .inset, fill: paletteWatch.well)
                Capsule().fill(paletteWatch.accent)
                    .frame(width: max(g.size.height, g.size.width * CGFloat(fraction)))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
    }
}

/// One module of a 500-series folder: its name over what it is.
private struct GetStartedModuleChip: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let module: TourPlugin

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(module.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary).lineLimit(1)
            Text(module.subtitle).font(.system(size: 10)).foregroundStyle(paletteWatch.textSecondary).lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(minWidth: 96, maxWidth: 230, minHeight: 38, maxHeight: 38, alignment: .leading)
        .background(NeuSurface(style: .raised, fill: paletteWatch.control, corner: 7))
        .contentShape(Rectangle())
    }
}

/// The card's soft keys. `primary` is filled with the accent (Next); `tint` puts the accent on
/// the ink (Try it).
private struct GetStartedKey: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    var icon: String? = nil
    var primary = false
    var tint = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 12, weight: .semibold)) }
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(NeuSurface(style: .raised, fill: primary ? paletteWatch.accent : paletteWatch.control, corner: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }

    private var ink: Color {
        if primary { return paletteWatch.accentInk }
        return tint ? paletteWatch.accent : paletteWatch.textPrimary
    }
}
