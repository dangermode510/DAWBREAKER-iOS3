// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

import Combine

// MARK: - One contextual Help mode and one bubble per presented scene
//
// The top bar's ? is the only DAWBREAKER help toggle. It starts off on every launch, ignores
// the old always-on Help Tags preference, and never changes a project. With ? on, hover a
// supported control or title for its help; tap it on a touch-only iPad to pin the same tip
// without performing the control's action. No separate badges or invisible hit targets when
// the mode is off. VoiceOver can still read the contextual hints at any time.
//
// Every paletteScene has a HelpTipCenter for local placement, but all centers follow one
// HelpMode. They do not publish pointer movement to the rest of the workspace.

/// App-shell mode only; not a persisted preference or project setting. Main thread only.
final class HelpMode: ObservableObject {
    static let shared = HelpMode()
    @Published private(set) var enabled = false

    func toggle() { enabled.toggle() }
}

/// The one bubble of a hosted hierarchy and the timing that shows and hides it. Main thread only.
final class HelpTipCenter: ObservableObject {
    struct Shown: Equatable {
        let owner: UUID
        let tip: HelpTip
        let anchor: CGRect
        let pinned: Bool
    }

    static let hoverDelay: Double = 0.24
    static let warmWindow: Double = 0.4

    @Published private(set) var shown: Shown?
    private let mode: HelpMode
    private var modeSubscription: AnyCancellable?
    private var pending: DispatchWorkItem?
    private var pendingOwner: UUID?
    private var pendingAnchor: CGRect = .zero
    private var requestSerial = 0
    private var hiddenAt = Date.distantPast

    init(mode: HelpMode = .shared) {
        self.mode = mode
        modeSubscription = mode.$enabled.removeDuplicates().sink { [weak self] on in
            if !on { self?.reset() }
        }
    }

    /// Used by diagnostics to verify that turning help off retires even an unshown request.
    var hasPendingTip: Bool { pending != nil }
    private var warm: Bool { shown != nil || Date().timeIntervalSince(hiddenAt) < Self.warmWindow }

    /// Hover is ignored while off; its words are built once for each visit.
    func hover(owner: UUID, anchor: CGRect, delay: Double = HelpTipCenter.hoverDelay, tip: () -> HelpTip?) {
        guard mode.enabled else { return }
        if shown?.owner == owner { return }
        if pendingOwner == owner { pendingAnchor = anchor; return }
        guard let tip = tip() else { return }
        cancelPending()
        if warm {
            show(Shown(owner: owner, tip: tip, anchor: anchor, pinned: false), animated: false)
            return
        }
        pendingOwner = owner
        pendingAnchor = anchor
        let serial = requestSerial
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.mode.enabled, self.requestSerial == serial,
                  self.pendingOwner == owner else { return }
            let at = self.pendingAnchor
            self.pendingOwner = nil
            self.pending = nil
            self.show(Shown(owner: owner, tip: tip, anchor: at, pinned: false), animated: true)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Leaving dismisses hovering help. Touch-pinned help stays until the same target is
    /// tapped again, another supported target is inspected, or Help mode is turned off.
    func leave(owner: UUID) {
        if pendingOwner == owner { cancelPending() }
        if let s = shown, s.owner == owner, !s.pinned { hide() }
    }

    /// A disappearing/reused target never keeps a pending or pinned tip from its old identity.
    func retire(owner: UUID) {
        if pendingOwner == owner { cancelPending() }
        if shown?.owner == owner { hide() }
    }

    func pin(owner: UUID, anchor: CGRect, tip: () -> HelpTip?) {
        guard mode.enabled, let tip = tip() else { return }
        cancelPending()
        if let s = shown, s.owner == owner {
            if s.pinned { hide() }
            else { show(Shown(owner: owner, tip: tip, anchor: s.anchor, pinned: true), animated: false) }
            return
        }
        show(Shown(owner: owner, tip: tip, anchor: anchor, pinned: true), animated: !warm)
    }

    private func reset() {
        cancelPending()
        hiddenAt = .distantPast
        if shown != nil {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { shown = nil }
        }
    }

    private func cancelPending() {
        requestSerial &+= 1
        pending?.cancel()
        pending = nil
        pendingOwner = nil
    }

    private func show(_ s: Shown, animated: Bool) {
        guard mode.enabled else { return }
        if animated {
            withAnimation(Motion.animation(.menu)) { shown = s }
        } else {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { shown = s }
        }
    }

    private func hide() {
        hiddenAt = Date()
        withAnimation(Motion.animation(.menu, closing: true)) { shown = nil }
    }
}
private struct HelpTipCenterKey: EnvironmentKey { static let defaultValue: HelpTipCenter? = nil }

extension EnvironmentValues {
    /// The help bubble's center of the nearest `.paletteScene()` root (nil outside one).
    var helpTipCenter: HelpTipCenter? {
        get { self[HelpTipCenterKey.self] }
        set { self[HelpTipCenterKey.self] = newValue }
    }
}

/// Turns the words into a bubble: a key's entry with its shortcut as it is on this iPad.
enum HelpTips {
    static func tag(named name: String) -> HelpTip? {
        guard let found = HelpText.tag(named: name) else { return nil }
        return tip(found.title, found.entry)
    }

    static func window(_ title: String) -> HelpTip? {
        HelpText.window(title).map { tip(title, $0) }
    }

    static func tip(_ title: String, _ entry: HelpText.Entry) -> HelpTip {
        HelpTip(title: title, text: entry.text, keys: entry.shortcut.flatMap(keys))
    }

    /// A shortcut row's keys on this iPad (Settings › Keyboard Shortcuts changes included).
    static func keys(_ shortcut: String) -> String? {
        ShortcutTable.all.first { $0.name == shortcut }?.keyLabel
    }
}

// MARK: - The bubble

/// Draws the tip over the hosted hierarchy without creating any full-screen catch layer.
/// A touch-pinned tip is replaced/dismissed by its target or the global ? key.
struct HelpTipOverlay: View {
    @ObservedObject var center: HelpTipCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if let s = center.shown {
                    let size = geo.size
                    HelpBubble(tip: s.tip, maxWidth: min(HelpBubble.width, size.width - 2 * HelpTipPlace.margin))
                        .alignmentGuide(.leading) { d in -HelpTipPlace.x(anchor: s.anchor, width: d.width, in: size) }
                        .alignmentGuide(.top) { d in -HelpTipPlace.y(anchor: s.anchor, height: d.height, in: size) }
                        .transition(transition(s, in: size))
                        .id(s.owner)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .allowsHitTesting(false)
    }

    /// Fades in growing a touch from the side that faces what it explains; Reduce Motion: a fade.
    private func transition(_ s: HelpTipCenter.Shown, in size: CGSize) -> AnyTransition {
        if reduceMotion { return .opacity }
        let down = s.anchor.maxY + HelpTipPlace.gap + 80 <= size.height - HelpTipPlace.margin
        return .opacity.combined(with: .scale(scale: 0.96, anchor: down ? .top : .bottom))
    }
}

/// The bubble: the title (and its keys), the bold plain line, then the text, wrapped at one
/// width (the menus' width) so every bubble reads the same. Frosted glass like the app's menus,
/// in every theme.
struct HelpBubble: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    static let width: CGFloat = DAWMenuLook.width
    static let corner: CGFloat = 10
    static let inset: CGFloat = 12
    let tip: HelpTip
    var maxWidth: CGFloat = HelpBubble.width

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
        words
            .fixedSize(horizontal: false, vertical: true)
            .spatialInkPlate(paletteWatch)
            .frame(width: maxWidth - 2 * Self.inset, alignment: .leading)
            .padding(.horizontal, Self.inset).padding(.vertical, 9)
        .background {
            if paletteWatch.spatial {
                SmokedGlassSurface(shape: shape, palette: paletteWatch, cover: SpatialLook.contextMenuOpacity(paletteWatch))
            } else { shape.fill(DAWMenuLook.frost(paletteWatch)) }
        }
        .overlay(shape.strokeBorder(SpatialLook.rim(paletteWatch), lineWidth: 1))
        .clipShape(shape)
        // A small static plate: its shade costs one pass when it appears, nothing after.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(tip.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary)
                if let keys = tip.keys {
                    Text(keys)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(paletteWatch.textSecondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(paletteWatch.control))
                        .accessibilityLabel("Keys: \(keys)")
                }
            }
            if let summary = tip.summary {
                Text(summary).font(.system(size: 12, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary)
            }
            Text(tip.text).font(.system(size: 12)).foregroundStyle(paletteWatch.textSecondary)
        }
        .lineSpacing(1)
    }
}

// MARK: - The single top-bar ? key

/// Deliberately not an AltIconKey (those are contextual targets; this toggle must always work).
struct GlobalHelpKey: View {
    @ObservedObject private var mode = HelpMode.shared
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        Button { mode.toggle() } label: {
            AltKeyFace(lit: mode.enabled, width: width, height: height) {
                Image(systemName: "questionmark")
                    .font(.system(size: 16, weight: .bold))
            }
        }
        .shellKeyPress()
        .accessibilityLabel("Contextual Help")
        .accessibilityValue(mode.enabled ? "On" : "Off")
        .accessibilityAddTraits(mode.enabled ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Turn on, then hover or tap supported controls and window titles for tips. Turn off to edit normally.")
    }
}

// MARK: - Contextual targets on existing controls and titles

extension View {
    /// Use the control's existing name; no visible decoration is added.
    func helpTip(_ name: String) -> some View {
        let entry = HelpText.tag(named: name)?.entry
        return modifier(HelpTargetModifier(label: name, available: entry != nil,
                                           hint: entry?.text ?? "", tip: { HelpTips.tag(named: name) }))
    }

    /// Replaces the old per-window ? with help on the title or section selector itself.
    func helpWindow(_ title: String) -> some View {
        let entry = HelpText.window(title)
        return modifier(HelpTargetModifier(label: title, available: entry != nil,
                                           hint: entry?.text ?? "", tip: { HelpTips.window(title) }))
    }

    /// Plug-in titles still use the stock/third-party catalog and its real maker and how-to.
    func helpPlugin(name: String, tip: @escaping () -> HelpTip) -> some View {
        modifier(HelpTargetModifier(label: name, available: true, hint: tip().text, tip: { tip() }))
    }

    /// Some Settings sections already have contextual explanations; reuse those words on the
    /// heading without obscuring neighboring setting rows or adding another question mark.
    func helpInfo(_ title: String, text: String?) -> some View {
        modifier(HelpTargetModifier(label: title, available: text?.isEmpty == false,
                                           hint: text ?? "", tip: { text.map { HelpTip(title: title, text: $0) } }))
    }
}

private struct HelpTargetModifier: ViewModifier {
    @Environment(\.helpTipCenter) private var center
    @ObservedObject private var mode = HelpMode.shared
    // A stable, per-view identity, even if two windows have the same name.
    @State private var owner = UUID()
    let label: String
    let available: Bool
    let hint: String
    let tip: () -> HelpTip?

    func body(content: Content) -> some View {
        content
            .overlay {
                // Off: no overlay, hover callback, gesture recognizer or hit target. On: the
                // transparent inspection target deliberately consumes a tap instead of playing/
                // editing the control. The underlying view and its layout are never replaced.
                if mode.enabled && available, let center {
                    GeometryReader { g in
                        Color.clear.contentShape(Rectangle())
                            .onContinuousHover(coordinateSpace: .named(DAWMenuPresenter.space)) { phase in
                                switch phase {
                                case .active(let p):
                                    let anchor = CGRect(x: p.x - 1, y: p.y - 2, width: 2, height: 22)
                                    center.hover(owner: owner, anchor: anchor, tip: tip)
                                case .ended: center.leave(owner: owner)
                                }
                            }
                            .onTapGesture {
                                guard !WindowMoveLatch.justMoved else { return }
                                center.pin(owner: owner, anchor: g.frame(in: .named(DAWMenuPresenter.space)), tip: tip)
                            }
                            .onDisappear { center.retire(owner: owner) }
                            .accessibilityHidden(true)
                    }
                }
            }
            .onChange(of: label) { _ in center?.retire(owner: owner) }
            .accessibilityHint(hint)
    }
}
