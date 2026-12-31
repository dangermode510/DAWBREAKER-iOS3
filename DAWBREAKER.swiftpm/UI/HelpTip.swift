// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Help bubbles: the ? key and help tags
//
// Two ways in, one bubble:
//   - `HelpButton`: the round ? key on every plug-in window and tool window bar. The pointer
//     resting on it shows the bubble after a beat (`keyDelay`); a tap (finger, Pencil, click)
//     pins it until the next tap anywhere, Esc, or a second tap on the ?.
//   - `.helpTag(name)` / `AltIconKey`: a key's help shows when the pointer rests on it for
//     `tagDelay` (Settings › View › Help Tags, on by default). A press hides it. Touch never
//     shows a tag: a finger on a key presses it.
// Once one bubble has shown, the next appears at once while the pointer moves along a row of
// keys (`warmWindow`), without the fade, so reading across a toolbar never waits.
//
// Where it draws: every `.paletteScene()` root (DAWMenuHost, UI/DAWMenu.swift) owns one
// `HelpTipCenter` and draws its bubble over everything, in the menu host's space, so a bubble is
// never clipped by the window it explains. Only `HelpTipOverlay` watches the center; the keys hold
// it as a plain reference, so showing a bubble redraws nothing but the bubble.
// The words: Catalog/HelpText.swift (keys, tool windows), Model/PluginHelp.swift (plug-ins).
// VoiceOver reads the same words as each key's hint.

/// The one bubble of a hosted hierarchy and the timing that shows and hides it. Main thread only.
final class HelpTipCenter: ObservableObject {
    struct Shown: Equatable {
        let owner: String
        let tip: HelpTip
        /// What it explains, in the menu host's space (DAWMenuPresenter.space).
        let anchor: CGRect
        /// Opened by a tap: stays until the next tap anywhere.
        let pinned: Bool
    }

    /// A key's help tag: the pointer rests this long first (seconds).
    static let tagDelay: Double = 0.6
    /// The ? key: it is there to be read, so only a short beat.
    static let keyDelay: Double = 0.12
    /// After a bubble hides, the next one within this time shows at once.
    static let warmWindow: Double = 0.4

    @Published private(set) var shown: Shown?
    private var pending: DispatchWorkItem?
    private var pendingOwner: String?
    private var pendingAnchor: CGRect = .zero
    private var hiddenAt = Date.distantPast

    private var warm: Bool { shown != nil || Date().timeIntervalSince(hiddenAt) < Self.warmWindow }

    /// The pointer came onto (or moves over) `owner`. The tip is built only once per visit.
    func hover(owner: String, anchor: CGRect, delay: Double, tip: () -> HelpTip?) {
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
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pendingOwner == owner else { return }
            let at = self.pendingAnchor
            self.pendingOwner = nil
            self.pending = nil
            self.show(Shown(owner: owner, tip: tip, anchor: at, pinned: false), animated: true)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// A key's help tag (`HelpText.tag(named:)`) at the pointer, when Help Tags is on.
    func hoverTag(name: String, at point: CGPoint) {
        guard AppSettings.shared.helpTags else { return }
        // The tag hangs under the pointer's tip, clear of the arrow (a pointer is ~20 pt tall).
        let anchor = CGRect(x: point.x - 1, y: point.y - 2, width: 2, height: 22)
        hover(owner: "tag:" + name, anchor: anchor, delay: Self.tagDelay) { HelpTips.tag(named: name) }
    }

    /// The pointer left `owner`: a hover bubble goes, a pinned one stays.
    func leave(owner: String) {
        if pendingOwner == owner { cancelPending() }
        if let s = shown, s.owner == owner, !s.pinned { hide() }
    }

    /// A tap on a ? key: pins its bubble (the one the pointer already opened stays where it is),
    /// or takes it away when it is already pinned.
    func toggle(owner: String, anchor: CGRect, tip: HelpTip) {
        cancelPending()
        if let s = shown, s.owner == owner {
            if s.pinned { hide() } else { show(Shown(owner: owner, tip: s.tip, anchor: s.anchor, pinned: true), animated: false) }
            return
        }
        show(Shown(owner: owner, tip: tip, anchor: anchor, pinned: true), animated: !warm)
    }

    /// A press on a key with a tag, a tap outside a pinned bubble, Esc.
    func dismiss() {
        cancelPending()
        if shown != nil { hide() }
    }

    private func cancelPending() {
        pending?.cancel()
        pending = nil
        pendingOwner = nil
    }

    private func show(_ s: Shown, animated: Bool) {
        if animated {
            // The menu move (UI/Motion.swift): quick, eased out, a fade under Reduce Motion.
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

/// Draws the shown bubble over the hosted hierarchy. Takes touches only while one is pinned
/// (then the next tap anywhere closes it and goes no further, like an open menu).
struct HelpTipOverlay: View {
    @ObservedObject var center: HelpTipCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if let s = center.shown {
                    if s.pinned {
                        Color.black.opacity(0.001)
                            .contentShape(Rectangle())
                            .onTapGesture { center.dismiss() }
                            .accessibilityHidden(true)
                        // Esc closes a pinned bubble (hardware keyboard).
                        Button("") { center.dismiss() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
                    }
                    let size = geo.size
                    HelpBubble(tip: s.tip, maxWidth: min(HelpBubble.width, size.width - 2 * HelpTipPlace.margin))
                        .alignmentGuide(.leading) { d in -HelpTipPlace.x(anchor: s.anchor, width: d.width, in: size) }
                        .alignmentGuide(.top) { d in -HelpTipPlace.y(anchor: s.anchor, height: d.height, in: size) }
                        .onTapGesture { center.dismiss() }
                        .transition(transition(s, in: size))
                        .id(s.owner)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .allowsHitTesting(center.shown?.pinned == true)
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

// MARK: - The ? key

/// The round ? key: hover shows `tip`, a tap pins it. `name` is what VoiceOver calls it.
struct HelpButton: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.helpTipCenter) private var center
    @State private var hovered = false
    let name: String
    var size: CGFloat = 24
    /// The words: read when the bubble opens and for VoiceOver's hint.
    let tip: () -> HelpTip

    /// A tool window's ? (Catalog/HelpText.swift › windows).
    init(window title: String, size: CGFloat = 24) {
        self.name = title
        self.size = size
        self.tip = { HelpTips.window(title) ?? HelpTip(title: title, text: "") }
    }

    init(name: String, size: CGFloat = 24, tip: @escaping () -> HelpTip) {
        self.name = name
        self.size = size
        self.tip = tip
    }

    var body: some View {
        GeometryReader { g in
            let owner = "help:" + name
            let anchor = { g.frame(in: .named(DAWMenuPresenter.space)) }
            Button {
                // A drag on a window's bar that started here moved the window: no tap.
                guard !WindowMoveLatch.justMoved else { return }
                center?.toggle(owner: owner, anchor: anchor(), tip: tip())
            } label: {
                Image(systemName: "questionmark")
                    .font(.system(size: size * 0.46, weight: .bold))
                    .foregroundStyle(hovered ? paletteWatch.accent : paletteWatch.textSecondary)
                    .frame(width: size, height: size)
                    .background(PaletteRaised(corner: size / 2))
                    .contentShape(Circle().inset(by: -4))
            }
            .shellKeyPress()
            .onHover { inside in
                hovered = inside
                if inside { center?.hover(owner: owner, anchor: anchor(), delay: HelpTipCenter.keyDelay) { tip() } }
                else { center?.leave(owner: owner) }
            }
        }
        .frame(width: size, height: size)
        .fixedSize()
        .accessibilityLabel("Help: \(name)")
        .accessibilityHint(tip().text)
    }
}

// MARK: - Help tags on keys

extension View {
    /// The pointer resting on this key shows its help tag (`HelpText.tag(named:)`); VoiceOver
    /// reads the same words as its hint. A press hides it.
    func helpTag(_ name: String) -> some View { modifier(HelpTagModifier(name: name)) }
}

struct HelpTagModifier: ViewModifier {
    @Environment(\.helpTipCenter) private var center
    let name: String

    func body(content: Content) -> some View {
        content
            .onContinuousHover(coordinateSpace: .named(DAWMenuPresenter.space)) { phase in
                guard let center else { return }
                switch phase {
                case .active(let p): center.hoverTag(name: name, at: p)
                case .ended: center.leave(owner: "tag:" + name)
                }
            }
            .simultaneousGesture(TapGesture().onEnded { center?.dismiss() })
            .accessibilityHint(HelpText.tag(named: name)?.entry.text ?? "")
    }
}
