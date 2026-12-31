// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - App-drawn menus (the call, 2026-11-03: "Build app-drawn menus")
//
// Every menu in the app is drawn by DAWBREAKER in the current colour palette instead of by
// iOS. The look (2026-12-22, `DAWMenuLook`): one frosted glass panel (the popover colour painted
// at `SpatialLook.contextMenuOpacity`, lighter at the top, a hairline rim, 14 pt corners), 44 pt
// rows inset 6 pt from its edge, each lit by a rounded plate under the pointer or the finger,
// thin line icons, a plain checkmark on the current choice, an accent focus ring for the
// keyboard, submenus that cascade beside it (or slide in inside it with a ‹ back row). The same
// look in every theme. Spatial samples behind one shared native material; Precision uses the old painted frost. The cover is thick
// enough that a red clip behind never tints a row's text.
//
// How call sites stay the same
//   `Menu` below shadows SwiftUI's `Menu` for the whole app module, with the same three
//   initialisers the code uses (content + label, + primaryAction, and a title). The menu's
//   content is the same Buttons, Labels, Toggles, Dividers, Sections and nested Menus as
//   before; inside the panel they are styled as rows (DAWMenuRowStyle) and a nested Menu
//   becomes a submenu row.
//   `.dawContextMenu { … }` replaces `.contextMenu { … }`: a two-finger tap on the screen, a
//   secondary click (right-click, two-finger trackpad click / tap) or a Control-click opens it
//   at the pointer. One finger held on the screen never does (Model/ContextMenuTouch.swift).
//
// Where it draws
//   Every `.paletteScene()` root (the app window, each sheet, popover and full-screen cover)
//   hosts one DAWMenuPresenter and draws open menus over its own content. A menu whose
//   label sits in a different UIKit host than the nearest presenter (a sheet presented
//   without .paletteScene()) falls back to a popover holding the same panel.

/// Holds the open menu of one hosted hierarchy and the context-menu areas in it.
final class DAWMenuPresenter: ObservableObject {
    static let space = "DAWMenuHost"

    struct Page: Identifiable {
        let id = UUID()
        let title: AnyView?
        let content: AnyView
        /// Cascading submenus: the top of the row that opened this page, in
        /// the presenter's space, and that row's id (so it shows as open). Nil for the first page.
        var rowY: CGFloat? = nil
        var sourceRow: UUID? = nil
    }

    struct Area {
        /// Where it is now, in the presenter's space (read when a touch asks; nil = not on screen).
        var place: () -> CGRect?
        var frame: CGRect { place() ?? .zero }
        var build: () -> AnyView
        /// The clipping container it is drawn in (`.dawMenuClip()`): a clip scrolled out of
        /// view never answers a touch over something else.
        var clip: DAWMenuClipBox? = nil
        /// The window it is drawn in (`\.gestureShieldLayer`; nil = the workspace itself). Over a
        /// window only that window's own areas answer (UI/GestureShield.swift).
        var layer: UUID? = nil
        /// Clips sit on top of their lane and fill its height: a clip's menu (`clipPriority`)
        /// always wins over the lane under it, whatever the two sizes are.
        var priority: Int = 0
        func contains(_ p: CGPoint) -> Bool { DAWMenuPresenter.answers(frame, p, clip) }
        /// How the pick weighs it (Model/ContextMenuTouch.swift › ContextMenuPick): its priority
        /// and the part of it that can be seen.
        var candidate: ContextMenuPick.Candidate {
            ContextMenuPick.Candidate(priority: priority, frame: frame, visible: clip?.visibleFrame)
        }
    }

    /// A context-menu area or open hook answers a touch at `p` (its clip, if any, too).
    static func answers(_ frame: CGRect, _ p: CGPoint, _ clip: DAWMenuClipBox?) -> Bool {
        frame.width > 0 && frame.height > 0 && frame.contains(p) && (clip?.contains(p) ?? true)
    }

    @Published private(set) var pages: [Page] = []
    @Published private(set) var anchor: CGRect = .zero
    /// The last page change went deeper (a submenu opened) rather than back: a page that
    /// slides in over its parent comes from the right going deeper, from the left going back.
    private(set) var wentDeeper = true
    var isOpen: Bool { !pages.isEmpty }

    /// Called when the menu closes (used by the popover fallback).
    var onClose: (() -> Void)?
    /// The UIKit root view of the hierarchy this presenter draws in (set by the gesture bridge).
    weak var hostView: UIView?
    /// The gesture bridge's own view: it fills the presenter's space, so a context-menu area's
    /// frame is read in its coordinates (UI/PlaceProbe.swift).
    weak var spaceView: UIView?

    private(set) var areas: [UUID: Area] = [:]
    private var dragObserver: NSObjectProtocol?

    init() {
        // A Library drag that starts from a touch-and-hold (which opened the row's menu) must
        // not leave the menu's tap-outside catcher over the lanes and editors it is dropped on.
        // Posted on the main thread when the drag lifts; queue nil runs this at once.
        dragObserver = NotificationCenter.default.addObserver(forName: DragPayload.dragBegan, object: nil, queue: nil) { [weak self] _ in
            self?.close()
        }
        // Shift-V (the pop-up windows hide) closes an open menu too.
        clearObserver = NotificationCenter.default.addObserver(forName: PopUpWindows.hidden, object: nil, queue: nil) { [weak self] _ in
            self?.close()
        }
    }

    private var clearObserver: NSObjectProtocol?

    deinit {
        if let dragObserver { NotificationCenter.default.removeObserver(dragObserver) }
        if let clearObserver { NotificationCenter.default.removeObserver(clearObserver) }
    }

    func open(anchor: CGRect, content: AnyView) {
        self.anchor = anchor
        pages = [Page(title: nil, content: content)]
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    /// Cascading submenus: a submenu row on page `depth` opens its page to the
    /// right of that page. Any deeper pages already open (another row's submenu) are closed
    /// first; tapping the row whose submenu is open closes it again.
    func push(title: AnyView, content: AnyView, fromDepth depth: Int, rowY: CGFloat, rowID: UUID) {
        guard depth >= 0, depth < pages.count else { return }
        let wasOpen = pages.count > depth + 1 && pages[depth + 1].sourceRow == rowID
        wentDeeper = !wasOpen
        pages = Array(pages.prefix(depth + 1))
        if !wasOpen { pages.append(Page(title: title, content: content, rowY: rowY, sourceRow: rowID)) }
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    /// The row whose submenu is open on page `depth + 1`, if any.
    func openRow(atDepth depth: Int) -> UUID? {
        pages.count > depth + 1 ? pages[depth + 1].sourceRow : nil
    }

    func pop() {
        wentDeeper = false
        if pages.count > 1 { pages.removeLast() } else { close() }
    }

    func close() {
        guard isOpen else { return }
        pages = []
        onClose?()
    }

    // Context-menu areas: plain storage (no publishing); frames are read when a touch asks.
    func register(_ id: UUID, frame: @escaping () -> CGRect?, clip: DAWMenuClipBox? = nil, layer: UUID? = nil, priority: Int = 0,
                  build: @escaping () -> AnyView) {
        areas[id] = Area(place: frame, build: build, clip: clip, layer: layer, priority: priority)
    }

    /// The priority of a clip's (region's) menu over the lane it sits on.
    static let clipPriority = 1

    func updateBuild(_ id: UUID, _ build: @escaping () -> AnyView) {
        areas[id]?.build = build
    }

    func unregister(_ id: UUID) { areas[id] = nil }

    /// Views that act when a context menu opens over them (`.onDAWContextMenuOpen`):
    /// selects the region, note or point under a right-click before its menu shows.
    struct OpenHook {
        var place: () -> CGRect?
        var clip: DAWMenuClipBox?
        var layer: UUID? = nil
        var action: (CGPoint) -> Void
    }
    private(set) var openHooks: [UUID: OpenHook] = [:]
    func registerOpenHook(_ id: UUID, frame: @escaping () -> CGRect?, clip: DAWMenuClipBox?, layer: UUID? = nil, action: @escaping (CGPoint) -> Void) {
        openHooks[id] = OpenHook(place: frame, clip: clip, layer: layer, action: action)
    }
    func updateOpenHook(_ id: UUID, _ action: @escaping (CGPoint) -> Void) { openHooks[id]?.action = action }
    func unregisterOpenHook(_ id: UUID) { openHooks[id] = nil }

    /// Runs every hook under `p` with the point in that view's own space. `covering`: the windows
    /// over the point (UI/GestureShield.swift); a region behind a window is never selected.
    func runOpenHooks(at p: CGPoint, covering: Set<UUID> = []) {
        for h in openHooks.values where GestureShieldRule.answers(layer: h.layer, covering: covering) {
            let f = h.place() ?? .zero
            if DAWMenuPresenter.answers(f, p, h.clip) { h.action(CGPoint(x: p.x - f.minX, y: p.y - f.minY)) }
        }
    }

    /// The innermost area under the point: the smallest shown frame that contains it (a region
    /// inside its lane, a lane inside the arrangement), measured on what is on screen so a
    /// clip longer than the screen still wins over its lane at every zoom.
    /// `covering`: the windows over the point (UI/GestureShield.swift). Over a floating window
    /// only that window's own areas answer: a hold or right-click in the FX rack, a plug-in
    /// window or Settings never opens the arrangement's menu behind it.
    func area(at p: CGPoint, covering: Set<UUID> = []) -> Area? {
        areas.values
            .filter { $0.contains(p) && GestureShieldRule.answers(layer: $0.layer, covering: covering) }
            .min { ContextMenuPick.before($0.candidate, $1.candidate) }
    }

    @discardableResult
    func openContextMenu(at p: CGPoint, covering: Set<UUID> = []) -> Bool {
        guard let a = area(at: p, covering: covering) else { return false }
        runOpenHooks(at: p, covering: covering)
        open(anchor: CGRect(x: p.x, y: p.y, width: 1, height: 1), content: a.build())
        return true
    }
}

// MARK: - Environment

private struct DAWMenuPresenterKey: EnvironmentKey { static let defaultValue: DAWMenuPresenter? = nil }
private struct DAWMenuInPanelKey: EnvironmentKey { static let defaultValue = false }
private struct DAWMenuKeepsOpenKey: EnvironmentKey { static let defaultValue = false }
private struct DAWMenuClipKey: EnvironmentKey { static let defaultValue: DAWMenuClipBox? = nil }
private struct DAWMenuDepthKey: EnvironmentKey { static let defaultValue = 0 }

extension EnvironmentValues {
    var dawMenuPresenter: DAWMenuPresenter? {
        get { self[DAWMenuPresenterKey.self] }
        set { self[DAWMenuPresenterKey.self] = newValue }
    }
    /// True for views drawn inside an open menu panel.
    var dawMenuInPanel: Bool {
        get { self[DAWMenuInPanelKey.self] }
        set { self[DAWMenuInPanelKey.self] = newValue }
    }
    /// The nearest clipping container for context-menu areas.
    var dawMenuClip: DAWMenuClipBox? {
        get { self[DAWMenuClipKey.self] }
        set { self[DAWMenuClipKey.self] = newValue }
    }
    /// Which page of the open menu a row is drawn on (0 = the first page).
    var dawMenuDepth: Int {
        get { self[DAWMenuDepthKey.self] }
        set { self[DAWMenuDepthKey.self] = newValue }
    }
    /// A row that must not close the menu when tapped (submenu rows, the back row).
    var dawMenuKeepsOpen: Bool {
        get { self[DAWMenuKeepsOpenKey.self] }
        set { self[DAWMenuKeepsOpenKey.self] = newValue }
    }
}

enum DAWMenuContent {
    /// Menu items as panel content: row styles applied closest to the items (so they win),
    /// then the call site's whole environment (session, clock, palette…) forwarded, because
    /// the panel draws at the scene root, outside the call site's hierarchy.
    static func wrap<C: View>(_ content: C, env: EnvironmentValues, presenter: DAWMenuPresenter, depth: Int = 0) -> AnyView {
        AnyView(
            content
                .buttonStyle(DAWMenuRowStyle())
                .toggleStyle(DAWMenuToggleStyle())
                .labelStyle(DAWMenuLabelStyle())
                .font(.system(size: 15))
                .foregroundStyle(Hardware.textPrimary)
                .environment(\.dawMenuDepth, depth)
                .environment(\.dawMenuInPanel, true)
                .environment(\.dawMenuKeepsOpen, false)
                .environment(\.dawMenuPresenter, presenter)
                .environment(\.self, env)
        )
    }
}

// MARK: - Menu (shadows SwiftUI.Menu in this module)

struct Menu<MenuLabel: View, Content: View>: View {
    private let content: Content
    private let label: MenuLabel
    private let primaryAction: (() -> Void)?

    @Environment(\.dawMenuPresenter) private var presenter
    @Environment(\.dawMenuInPanel) private var inPanel
    @Environment(\.dawMenuDepth) private var depth
    @Environment(\.self) private var env
    @PaletteWatch() private var palette: ColorPalette
    @State private var box = DAWMenuAnchorBox()
    @State private var fallbackOpen = false
    @State private var fallback: DAWMenuPresenter? = nil
    @State private var rowID = UUID()

    init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> MenuLabel) {
        self.content = content()
        self.label = label()
        self.primaryAction = nil
    }

    init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> MenuLabel, primaryAction: @escaping () -> Void) {
        self.content = content()
        self.label = label()
        self.primaryAction = primaryAction
    }

    var body: some View {
        if inPanel { submenuRow } else { trigger }
    }

    /// Inside a panel: a row with a chevron that slides the submenu in.
    /// On a wide enough screen the submenu cascades out beside this page instead
    /// (DAWMenuOverlay draws the pages side by side), and the row shows as open.
    private var submenuRow: some View {
        let open = presenter?.openRow(atDepth: depth) == rowID
        return Button {
            guard let presenter else { return }
            let page = DAWMenuContent.wrap(content, env: env, presenter: presenter, depth: depth + 1)
            presenter.push(title: AnyView(label), content: page, fromDepth: depth, rowY: box.frame.minY, rowID: rowID)
        } label: {
            HStack(spacing: 8) {
                label
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .medium)).foregroundStyle(palette.textSecondary)
            }
        }
        .environment(\.dawMenuKeepsOpen, true)
        .background(
            // The open row stays lit while its submenu shows (the row's own background, not on top).
            RoundedRectangle(cornerRadius: DAWMenuLook.rowCorner, style: .continuous).fill(open ? DAWMenuLook.lit(palette) : Color.clear)
        )
        .background(GeometryReader { g in
            let f = g.frame(in: .named(DAWMenuPresenter.space))
            Color.clear
                .onAppear { box.frame = f }
                .onChange(of: f) { box.frame = $0 }
        })
        .accessibilityHint("Opens a submenu")
        .accessibilityAddTraits(open ? .isSelected : [])
    }

    /// Outside a panel: the label; tap opens. With a primaryAction a tap runs it and the menu
    /// opens like every context menu (two-finger tap, right-click, Control-click), never on a
    /// one-finger hold.
    @ViewBuilder private var trigger: some View {
        if primaryAction != nil { triggerButton.dawContextMenu { content } } else { triggerButton }
    }

    private var triggerButton: some View {
        Button { if let primaryAction { primaryAction() } else { open() } } label: { label }
            .buttonStyle(DAWMenuTriggerStyle())
            // The label's place and UIKit host, read when it opens (never measured as it scrolls).
            .background(PlaceProbe(key: "menu") { [box] probe in box.place(probe) }.allowsHitTesting(false).accessibilityHidden(true))
            .popover(isPresented: $fallbackOpen) {
                if let fallback {
                    DAWMenuPanel(presenter: fallback)
                        .frame(width: DAWMenuLook.width)
                        .paletteScene(background: false)
                }
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Show menu") { open() }
    }

    private func open() {
        if let presenter, presenter.hostView == nil || box.hostView == nil || presenter.hostView === box.hostView {
            presenter.open(anchor: box.anchor(in: presenter.spaceView), content: DAWMenuContent.wrap(content, env: env, presenter: presenter))
            return
        }
        // No presenter in this hosted hierarchy: the same panel in a popover.
        let local = DAWMenuPresenter()
        local.onClose = { fallbackOpen = false }
        local.open(anchor: .zero, content: DAWMenuContent.wrap(content, env: env, presenter: local))
        fallback = local
        fallbackOpen = true
    }
}

extension Menu where MenuLabel == Text {
    init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) {
        self.init(content: content, label: { Text(title) })
    }
}

/// A reference box: the label's frame and UIKit host, kept without re-rendering. A trigger reads
/// its frame from its probe when it opens; a submenu row (in a still panel) keeps `frame`.
final class DAWMenuAnchorBox {
    var frame: CGRect = .zero
    weak var hostView: UIView?
    private weak var probe: PlaceProbeView?

    func place(_ p: PlaceProbeView?) {
        probe = p
        hostView = p.flatMap(dawHostingRoot(of:))
    }

    func anchor(in space: UIView?) -> CGRect { probe?.shownFrame(in: space) ?? frame }
}

/// The trigger keeps the label's own look (like `.plain`), dimmed while pressed.
struct DAWMenuTriggerStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).opacity(configuration.isPressed ? 0.7 : 1)
    }
}

// MARK: - Rows

/// Every Button inside a panel: a 44 pt row; tap runs the action, then closes the menu.
struct DAWMenuRowStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { DAWMenuRow(configuration: configuration) }
}

private struct DAWMenuRow: View {
    let configuration: PrimitiveButtonStyleConfiguration
    @Environment(\.dawMenuPresenter) private var presenter
    @Environment(\.dawMenuKeepsOpen) private var keepsOpen
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @PaletteWatch() private var palette: ColorPalette
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 15
    @State private var hovered = false

    var body: some View {
        let destructive = configuration.role == .destructive
        Button {
            configuration.trigger()
            if !keepsOpen { presenter?.close() }
        } label: {
            configuration.label
                .font(.system(size: textSize))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .foregroundStyle(!isEnabled ? palette.textDisabled : (destructive ? DAWMenuRow.destructive : palette.textPrimary))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, DAWMenuLook.rowInset)
                .contentShape(Rectangle())
        }
        .buttonStyle(DAWMenuPressStyle(hovered: hovered && isEnabled))
        // The pointer lights the row it is over (the plate a press shows too).
        .onHover { hovered = $0 }
        .overlay(
            RoundedRectangle(cornerRadius: DAWMenuLook.rowCorner, style: .continuous).strokeBorder(palette.focusRing, lineWidth: 2)
                .opacity(isFocused ? 1 : 0).allowsHitTesting(false)
        )
    }

    /// Record-family red, lifted so it reads on the popover role in every palette.
    static let destructive = Color(red: 1.0, green: 0.45, blue: 0.40)
}

/// A row under the pointer or the finger sits on a rounded plate (no animation: it follows the
/// pointer at once, like a system menu).
private struct DAWMenuPressStyle: ButtonStyle {
    let hovered: Bool
    @PaletteWatch() private var palette: ColorPalette
    init(hovered: Bool = false) { self.hovered = hovered }
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(
            RoundedRectangle(cornerRadius: DAWMenuLook.rowCorner, style: .continuous)
                .fill(configuration.isPressed ? DAWMenuLook.pressed(palette) : (hovered ? DAWMenuLook.lit(palette) : DAWMenuLook.rest(palette)))
        )
    }
}

/// Labels in a panel: a thin line icon on the left, title after it.
struct DAWMenuLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.icon.frame(width: 20).font(.system(size: 16, weight: .regular)).symbolVariant(.none)
            configuration.title
        }
    }
}

/// The menus' shared measures and fills (the look in the file header).
enum DAWMenuLook {
    static let width: CGFloat = 280
    static let panelCorner: CGFloat = 14
    /// The gap between the panel's edge and its rows' plates.
    static let panelInset: CGFloat = 6
    static let rowCorner: CGFloat = 8
    /// Text and icons inside a row's plate.
    static let rowInset: CGFloat = 10

    /// The plate under the pointer, and under an open submenu's row.
    static func lit(_ p: ColorPalette) -> Color { p.control.opacity(litCover(p)) }
    static func litCover(_ p: ColorPalette) -> Double { p.spatial ? 1 : (p.isLight ? 0.70 : 0.85) }
    static func rest(_ p: ColorPalette) -> Color {
        p.spatial && !p.solidGlass ? p.panel.opacity(SpatialLook.plateOpacity(p)) : .clear
    }
    /// The plate under a press.
    static func pressed(_ p: ColorPalette) -> Color { p.control }

    /// The panel's frost: the popover colour at the context-menu cover, a touch lighter at the top.
    static func frost(_ p: ColorPalette) -> LinearGradient {
        SpatialLook.frost(p.popover, opacity: SpatialLook.contextMenuOpacity(p))
    }
}

/// Toggles in a panel: a row with a checkmark when on.
struct DAWMenuToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            MenuCheckedRowLabel(checked: configuration.isOn) { configuration.label }
        }
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

/// A checked menu item: a checkmark and the selected trait.
/// Use in menus wherever an item shows the current choice.
struct MenuCheckedLabel: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        MenuCheckedRowLabel(checked: true) { Text(title) }
    }
}

struct MenuCheckedRowLabel<Title: View>: View {
    let checked: Bool
    @ViewBuilder let title: () -> Title
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark").font(.system(size: 14, weight: .medium))
                .foregroundStyle(palette.textPrimary)
                .frame(width: 20)
                .opacity(checked ? 1 : 0)
            title()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

// MARK: - Multi-pick menus (2026-11-12)
//
// A menu where several items are ticked in one go (the piano roll's Ghost track list, Configure
// Track Header, the key menus' scale switches, the audio editor's view switches): its rows carry
// `.dawMenuStaysOpen()` so a tap ticks or unticks without closing, each item is a checkbox
// (DAWMenuCheckboxToggleStyle), and a Done row (DAWMenuDoneRow) closes it. DAWMenuChecklist
// wraps a group of switches that way. Tap outside and Esc still close the menu too.

extension View {
    /// Rows inside stay open when tapped, so several items can be ticked before Done.
    func dawMenuStaysOpen() -> some View { environment(\.dawMenuKeepsOpen, true) }
}

/// A toggle drawn as a checkbox row: a filled accent box with a tick when on, an empty box when off.
struct DAWMenuCheckboxToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            DAWMenuCheckboxLabel(checked: configuration.isOn) { configuration.label }
        }
        .accessibilityValue(configuration.isOn ? "Checked" : "Unchecked")
    }
}

struct DAWMenuCheckboxLabel<Title: View>: View {
    let checked: Bool
    @ViewBuilder let title: () -> Title
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: checked ? "checkmark.square.fill" : "square")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(checked ? palette.accent : palette.textSecondary)
                .frame(width: 20)
            title()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

/// A group of switches in a menu as checkboxes that stay open when ticked, with Done under them.
/// Other rows in the same menu (one-shot actions, picks, submenus) keep closing it as before.
/// `watching` is the object the switches read: an open panel is a snapshot drawn at the scene
/// root, so the boxes redraw only because this view observes it.
struct DAWMenuChecklist<Watched: ObservableObject, Items: View>: View {
    @ObservedObject var watching: Watched
    @ViewBuilder let items: () -> Items

    var body: some View {
        Group { items() }
            .toggleStyle(DAWMenuCheckboxToggleStyle())
            .dawMenuStaysOpen()
        DAWMenuDoneRow()
    }
}

/// Done: the row that closes a multi-pick menu, centred in the accent.
struct DAWMenuDoneRow: View {
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        Button {} label: {
            Text("Done")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.accent)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .environment(\.dawMenuKeepsOpen, false)
        .accessibilityHint("Closes the menu")
    }
}

// MARK: - The panel

struct DAWMenuPanel: View {
    @ObservedObject var presenter: DAWMenuPresenter
    /// Cascading: the one page this panel shows, with no back row. Nil: the last page, sliding
    /// in over its parent with a ‹ back row (narrow screens).
    var depth: Int? = nil
    @PaletteWatch() private var palette: ColorPalette

    /// One panel: a page deeper in slides in from the right, ‹ back from the left (the page left
    /// fades under it). Cascading panels each hold one page and never slide inside.
    private var pageTransition: AnyTransition {
        guard depth == nil else { return .identity }
        return .asymmetric(insertion: presenter.wentDeeper ? .pageForward : .pageBack, removal: .opacity)
    }

    private var page: DAWMenuPresenter.Page? {
        if let depth { return presenter.pages.indices.contains(depth) ? presenter.pages[depth] : nil }
        return presenter.pages.last
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let page {
                if depth == nil, presenter.pages.count > 1 {
                    Button { presenter.pop() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.left").font(.system(size: 14, weight: .bold)).foregroundStyle(palette.accent)
                            (page.title ?? AnyView(Text("Back"))).font(.system(size: 15, weight: .semibold))
                        }
                    }
                    .buttonStyle(DAWMenuRowStyle())
                    .environment(\.dawMenuPresenter, presenter)
                    .environment(\.dawMenuKeepsOpen, true)
                    .padding([.horizontal, .top], DAWMenuLook.panelInset)
                    .accessibilityLabel("Back")
                    Rectangle().fill(palette.divider).frame(height: 1).padding(.horizontal, DAWMenuLook.panelInset + DAWMenuLook.rowInset)
                }
                ViewThatFits(in: .vertical) {
                    list(page)
                    ScrollView { list(page) }
                }
                .id(page.id)
                // One panel (narrow screens): a submenu slides in over its parent from
                // the right, ‹ back slides the parent in from the left (UI/Motion.swift).
                .transition(pageTransition)
            }
        }
        // Frosted glass, the same in every theme: the frost, its sheen, a hairline rim.
        .background {
            let shape = RoundedRectangle(cornerRadius: DAWMenuLook.panelCorner, style: .continuous)
            if palette.spatial {
                SmokedGlassSurface(shape: shape, palette: palette, cover: SpatialLook.contextMenuOpacity(palette))
            } else {
                shape.fill(DAWMenuLook.frost(palette))
            }
        }
        .overlay(RoundedRectangle(cornerRadius: DAWMenuLook.panelCorner, style: .continuous).strokeBorder(SpatialLook.rim(palette), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: DAWMenuLook.panelCorner, style: .continuous))
        .background {
            // Esc closes (hardware keyboard). One per menu: only the first (or only) panel.
            if (depth ?? 0) == 0 {
                Button("") { presenter.close() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { presenter.close() }
    }

    private func list(_ page: DAWMenuPresenter.Page) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            page.content
        }
        .padding(DAWMenuLook.panelInset)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Draws the open menu over its scene's content, next to its anchor, inside the safe area.
struct DAWMenuOverlay: View {
    @ObservedObject var presenter: DAWMenuPresenter
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { geo in
            if presenter.isOpen {
                let size = geo.size
                let width = min(typeSize.isAccessibilitySize ? 380 : DAWMenuLook.width, size.width - 16)
                let a = presenter.anchor
                let below = size.height - a.maxY - 12
                let above = a.minY - 12
                let placeBelow = below >= 260 || below >= above
                let room = max(120, placeBelow ? below : above)
                let x = min(max(a.minX, 8), max(8, size.width - width - 8))
                ZStack(alignment: .topLeading) {
                    // Tap outside closes; touches never reach what is behind while open.
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { presenter.close() }
                        .accessibilityHidden(true)
                    let cascade = DAWMenuOverlay.cascade(first: x, width: width, rowTops: presenter.pages.dropFirst().map { $0.rowY ?? 0 }, in: size)
                    if let cascade {
                        // The first page where it always opens, each submenu beside
                        // its parent, its top level with the row that opened it. Side by side, never
                        // on top of each other (cascade() returns nil when they would not fit).
                        // The first page is the same panel whether or not a submenu is open, so
                        // opening one never redraws (or re-animates) it.
                        DAWMenuPanel(presenter: presenter, depth: 0)
                            .frame(width: width)
                            .frame(width: width, height: room, alignment: placeBelow ? .top : .bottom)
                            .offset(x: x, y: placeBelow ? a.maxY + 4 : a.minY - 4 - room)
                            .transition(.menuDrop(below: placeBelow))
                        ForEach(Array(cascade.enumerated()), id: \.offset) { i, spot in
                            DAWMenuPanel(presenter: presenter, depth: i + 1)
                                .frame(width: width)
                                .frame(width: width, height: spot.height, alignment: .top)
                                .offset(x: spot.minX, y: spot.minY)
                                .id(presenter.pages.indices.contains(i + 1) ? presenter.pages[i + 1].id : UUID())
                                // Slides out of its parent's side (UI/Motion.swift).
                                .transition(.submenu(fromLeft: spot.minX < (i == 0 ? x : cascade[i - 1].minX)))
                        }
                    } else {
                    DAWMenuPanel(presenter: presenter)
                        .frame(width: width)
                        .frame(width: width, height: room, alignment: placeBelow ? .top : .bottom)
                        .offset(x: x, y: placeBelow ? a.maxY + 4 : a.minY - 4 - room)
                        // Drops down from its anchor, or rises when it opens upwards (UI/Motion.swift).
                        .transition(.menuDrop(below: placeBelow))
                    }
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
            }
        }
        .motion(.menu, open: presenter.isOpen)
        .motion(.submenu, value: presenter.pages.count)
        .allowsHitTesting(presenter.isOpen)
        // While a menu is open its catch layer takes the touches, scrolls too (UI/GestureShield.swift).
        .shieldsGestures(presenter.isOpen)
    }

    /// Where each submenu panel goes when they cascade: to the right of its parent (or to the
    /// left when the right is out of room), its top 6 pt above the row that opened it, kept on
    /// screen. Nil when a panel would have to sit over its parent (narrow screen): then the
    /// menu slides its pages in one panel instead.
    static func cascade(first x0: CGFloat, width: CGFloat, rowTops: [CGFloat], in size: CGSize) -> [CGRect]? {
        guard !rowTops.isEmpty else { return [] }
        let gap: CGFloat = 4, margin: CGFloat = 8, minHeight: CGFloat = 160
        var out: [CGRect] = []
        var parentX = x0
        var taken: [CGFloat] = [x0]       // every panel's left edge so far (they are all `width` wide)
        func free(_ x: CGFloat) -> Bool {
            x >= margin && x + width <= size.width - margin && taken.allSatisfy { abs($0 - x) >= width + gap - 0.5 }
        }
        for top in rowTops {
            let right = parentX + width + gap
            let left = parentX - width - gap
            let x: CGFloat
            if free(right) { x = right }
            else if free(left) { x = left }
            else { return nil }
            taken.append(x)
            let y = min(max(margin, top - 6), max(margin, size.height - margin - minHeight))
            out.append(CGRect(x: x, y: y, width: width, height: max(minHeight, size.height - margin - y)))
            parentX = x
        }
        return out
    }
}

/// Installed by `.paletteScene()`: one presenter per hosted hierarchy, its overlay, the
/// two-finger-tap / secondary-click recognisers for context menus, and the help bubble.
struct DAWMenuHost: ViewModifier {
    @StateObject private var presenter = DAWMenuPresenter()
    /// The help bubble (UI/HelpTip.swift) draws in the same space, under an open menu.
    @StateObject private var helpTips = HelpTipCenter()

    func body(content: Content) -> some View {
        content
            .environment(\.dawMenuPresenter, presenter)
            .environment(\.helpTipCenter, helpTips)
            .coordinateSpace(name: DAWMenuPresenter.space)
            .background(DAWMenuGestureBridge(presenter: presenter).accessibilityHidden(true))
            .overlay { HelpTipOverlay(center: helpTips) }
            .overlay { DAWMenuOverlay(presenter: presenter) }
    }
}

// MARK: - Context menus

extension View {
    /// The app-drawn context menu: a two-finger tap on the screen, a secondary click
    /// (right-click, two-finger trackpad click / tap) or a Control-click opens it at the pointer.
    func dawContextMenu<Items: View>(@ViewBuilder _ items: @escaping () -> Items) -> some View {
        modifier(DAWContextMenu(items: items))
    }

    /// A clip's (region's) menu: wins over the lane under it at every zoom
    /// (`DAWMenuPresenter.clipPriority`).
    func dawClipContextMenu<Items: View>(@ViewBuilder _ items: @escaping () -> Items) -> some View {
        modifier(DAWContextMenu(items: items, priority: DAWMenuPresenter.clipPriority))
    }

    /// Runs `action` (with the point in this view's space) just before a context menu opens over
    /// this view, so the item under the pointer can be selected first.
    func onDAWContextMenuOpen(_ action: @escaping (CGPoint) -> Void) -> some View {
        modifier(DAWContextMenuOpenHook(action: action))
    }
}

struct DAWContextMenuOpenHook: ViewModifier {
    let action: (CGPoint) -> Void
    @Environment(\.dawMenuClip) private var clip
    @Environment(\.dawMenuPresenter) private var presenter
    @Environment(\.gestureShieldLayer) private var layer
    @State private var id = UUID()

    func body(content: Content) -> some View {
        if let presenter {
            let _ = presenter.updateOpenHook(id, action)
            content.background(PlaceProbe(key: id) { [id, clip, layer, action, weak presenter] probe in
                guard let presenter else { return }
                guard let probe else { presenter.unregisterOpenHook(id); return }
                presenter.registerOpenHook(id, frame: { [weak probe, weak presenter] in probe?.shownFrame(in: presenter?.spaceView) },
                                           clip: clip, layer: layer, action: action)
            }.allowsHitTesting(false))
        } else {
            content
        }
    }
}

/// The visible frame of a clipping container (scrolled lanes, a dock), chained to its parent.
final class DAWMenuClipBox {
    var frame: CGRect = .infinite
    var parent: DAWMenuClipBox?
    func contains(_ p: CGPoint) -> Bool { frame.contains(p) && (parent?.contains(p) ?? true) }
    /// What of it is on screen: its frame cut to every container around it (nil = no limit).
    var visibleFrame: CGRect? {
        let mine: CGRect? = frame.isInfinite ? nil : frame
        guard let outer = parent?.visibleFrame else { return mine }
        return mine.map { $0.intersection(outer) } ?? outer
    }
}

extension View {
    /// Marks a clipping container: context menus inside only answer within its visible frame.
    func dawMenuClip() -> some View { modifier(DAWMenuClip()) }
}

struct DAWMenuClip: ViewModifier {
    @Environment(\.dawMenuClip) private var parent
    @State private var box = DAWMenuClipBox()
    func body(content: Content) -> some View {
        let _ = { box.parent = parent }()
        content
            .environment(\.dawMenuClip, box)
            .background(GeometryReader { g in
                let f = g.frame(in: .named(DAWMenuPresenter.space))
                Color.clear
                    .onAppear { box.frame = f }
                    .onChange(of: f) { box.frame = $0 }
            })
    }
}

struct DAWContextMenu<Items: View>: ViewModifier {
    let items: () -> Items
    var priority = 0
    @Environment(\.dawMenuClip) private var clip
    @Environment(\.dawMenuPresenter) private var presenter
    @Environment(\.gestureShieldLayer) private var layer
    @Environment(\.self) private var env
    @State private var id = UUID()

    func body(content: Content) -> some View {
        if let presenter {
            let build: () -> AnyView = { [env, items] in DAWMenuContent.wrap(items(), env: env, presenter: presenter) }
            let _ = presenter.updateBuild(id, build)
            // The area's frame is read when a touch asks (UI/PlaceProbe.swift), never measured
            // as the content scrolls.
            content
                .background(PlaceProbe(key: id) { [id, clip, layer, priority, build, weak presenter] probe in
                    guard let presenter else { return }
                    guard let probe else { presenter.unregister(id); return }
                    presenter.register(id, frame: { [weak probe, weak presenter] in probe?.shownFrame(in: presenter?.spaceView) },
                                       clip: clip, layer: layer, priority: priority, build: build)
                }.allowsHitTesting(false))
                .accessibilityAction(named: "Show menu") {
                    if let a = presenter.areas[id] { presenter.open(anchor: CGRect(x: a.frame.midX, y: a.frame.midY, width: 1, height: 1), content: a.build()) }
                }
        } else {
            // Outside any palette scene: the system menu with the same items.
            content.contextMenu(menuItems: items)
        }
    }
}

// MARK: - UIKit bridges

/// The root view of the hosted hierarchy a view lives in: the view of the OUTERMOST view
/// controller on its responder chain before the window (the app's root controller, or a
/// presented sheet / full-screen cover). The nearest controller is not enough: SwiftUI can
/// wrap a representable in its own small container controller, and recognisers attached to
/// that container never saw a touch on the rest of the screen (context menus never opened).
func dawHostingRoot(of view: UIView) -> UIView? {
    var r: UIResponder? = view
    var outermost: UIViewController?
    while let x = r, !(x is UIWindow) {
        if let vc = x as? UIViewController { outermost = vc }
        r = x.next
    }
    return outermost?.viewIfLoaded
}

/// Context menus stand aside while something else owns the finger (a track being dragged to a
/// new place, UI/TrackReorderGesture.swift). Main thread only.
enum DAWMenuHold {
    static var suppressed = false
}

/// Two-finger tap (screen), secondary click and Control-click (trackpad / mouse) on the hosting
/// root view. They only begin over a registered context-menu area and never block other gestures.
/// One finger held still opens nothing (Model/ContextMenuTouch.swift).
private struct DAWMenuGestureBridge: UIViewRepresentable {
    let presenter: DAWMenuPresenter

    final class Probe: UIView, UIGestureRecognizerDelegate {
        weak var presenter: DAWMenuPresenter?
        private weak var attachedTo: UIView?
        private weak var scopeRoot: UIView?
        private var recognizers: [UIGestureRecognizer] = []
        private weak var rightClick: UIGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        // SwiftUI can put the probe in the window before its controller chain is complete;
        // attaching again on layout means the recognisers are never left out.
        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            attach()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if attachedTo == nil || attachedTo !== window { attach() }
        }

        /// The recognisers go on the WINDOW (every touch in it passes there, whatever view
        /// SwiftUI hit-tests); `owns(_:)` keeps each presenter to touches on its own hierarchy.
        private func attach() {
            guard let window else {
                if let old = attachedTo { for r in recognizers { old.removeGestureRecognizer(r) } }
                recognizers.removeAll(); attachedTo = nil
                return
            }
            scopeRoot = dawHostingRoot(of: self)
            presenter?.hostView = scopeRoot
            presenter?.spaceView = self
            if attachedTo === window, !recognizers.isEmpty { return }
            if let old = attachedTo { for r in recognizers { old.removeGestureRecognizer(r) } }
            recognizers.removeAll()
            let root: UIView = window
            let tap = TwoFingerTapRecognizer(target: self, action: #selector(clicked(_:)))
            tap.delegate = self
            let click = Trackpad.secondaryClick(target: self, action: #selector(clicked(_:)))
            click.cancelsTouchesInView = true
            click.delegate = self
            // Control-click with the trackpad / mouse: the same menu as a secondary click.
            let ctrlClick = ControlClickRecognizer(target: self, action: #selector(clicked(_:)))
            ctrlClick.delegate = self
            root.addGestureRecognizer(tap)
            root.addGestureRecognizer(click)
            root.addGestureRecognizer(ctrlClick)
            recognizers = [tap, click, ctrlClick]
            rightClick = click
            attachedTo = root
        }

        @objc func clicked(_ g: UIGestureRecognizer) {
            // A two-finger tap and a secondary click open on release; a Control-click as the button goes down.
            guard g is ControlClickRecognizer ? g.state == .began : g.state == .ended else { return }
            presenter?.openContextMenu(at: g.location(in: self), covering: covering(g))
        }

        /// The floating windows over the touch (UI/GestureShield.swift): over one, only its own
        /// menus answer and the arrangement behind it keeps still.
        private func covering(_ g: UIGestureRecognizer) -> Set<UUID> {
            guard let window else { return [] }
            return GestureShields.covering(g.location(in: window))
        }

        override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard g.view === attachedTo, !DAWMenuHold.suppressed, let presenter, !presenter.isOpen, owns(g) else { return false }
            // Settings › View › Mouse: a right-click held as a tool, or one that opened the tool
            // pie, opens no menu (Control-click still does).
            if g === rightClick, !PressDown.rightPressOpensMenu { return false }
            return presenter.area(at: g.location(in: self), covering: covering(g)) != nil
        }

        /// The touch is inside this presenter's content and on its hierarchy (not on a sheet,
        /// cover or another window's content drawn over it).
        private func owns(_ g: UIGestureRecognizer) -> Bool {
            guard bounds.contains(g.location(in: self)), let window else { return false }
            guard let scopeRoot = scopeRoot ?? dawHostingRoot(of: self) else { return true }
            guard let hit = window.hitTest(g.location(in: window), with: nil) else { return true }
            return hit === scopeRoot || hit.isDescendant(of: scopeRoot)
        }

        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool { true }
    }

    func makeUIView(context: Context) -> Probe {
        let p = Probe()
        p.isUserInteractionEnabled = false
        p.backgroundColor = .clear
        p.presenter = presenter
        return p
    }
    func updateUIView(_ p: Probe, context: Context) { p.presenter = presenter }
}

/// A two-finger tap on the screen (fingers only; the trackpad's two-finger tap arrives as a
/// secondary click). Discrete: recognised when the last finger lifts, read by `TwoFingerTap`.
/// Never cancels or delays the touches, so a two-finger scroll or pinch that starts the same way
/// goes on untouched.
private final class TwoFingerTapRecognizer: UIGestureRecognizer {
    private var tap = TwoFingerTap()
    private var landedAt: [ObjectIdentifier: CGPoint] = [:]
    /// Where the fingers were (window points) when the last one lifted: the menu opens there.
    private var tappedAt: CGPoint? = nil

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func reset() {
        super.reset()
        tap = TwoFingerTap()
        landedAt = [:]
        tappedAt = nil
    }

    override func location(in view: UIView?) -> CGPoint {
        guard let p = tappedAt else { return super.location(in: view) }
        return view?.convert(p, from: nil) ?? p
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        for t in touches { landedAt[ObjectIdentifier(t)] = t.location(in: nil) }
        tap.landed(touches.count, at: event.timestamp)
        if tap.verdict == .failed { state = .failed }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        for t in touches {
            guard let a = landedAt[ObjectIdentifier(t)] else { continue }
            let p = t.location(in: nil)
            tap.moved(Double(hypot(p.x - a.x, p.y - a.y)), at: event.timestamp)
        }
        if tap.verdict == .failed { state = .failed }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if tappedAt == nil { tappedAt = super.location(in: nil) }
        switch tap.lifted(touches.count, at: event.timestamp) {
        case .tapped: state = .ended
        case .failed: state = .failed
        case .pending: break
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        tap.cancel()
        state = .failed
    }
}

// MARK: - Self-test

enum DAWMenuSelfTest {
    static func failures() -> [String] {
        var f: [String] = []
        let p = DAWMenuPresenter()
        var closed = 0
        p.onClose = { closed += 1 }
        p.open(anchor: CGRect(x: 10, y: 10, width: 40, height: 20), content: AnyView(Text("A")))
        if !p.isOpen || p.pages.count != 1 { f.append("MENUS: open must show one page") }
        p.push(title: AnyView(Text("Sub")), content: AnyView(Text("B")), fromDepth: 0, rowY: 40, rowID: UUID())
        if p.pages.count != 2 { f.append("MENUS: a submenu must open as a second page") }
        p.pop()
        if p.pages.count != 1 || !p.isOpen { f.append("MENUS: back must return to the parent page, menu still open") }
        // Cascading: a second row on the first page replaces the open submenu; the
        // same row again closes it; a row on page 1 opens page 2 beside it.
        let rowA = UUID(), rowB = UUID(), rowC = UUID()
        p.push(title: AnyView(Text("A")), content: AnyView(Text("a")), fromDepth: 0, rowY: 40, rowID: rowA)
        p.push(title: AnyView(Text("C")), content: AnyView(Text("c")), fromDepth: 1, rowY: 80, rowID: rowC)
        if p.pages.count != 3 || p.openRow(atDepth: 0) != rowA || p.openRow(atDepth: 1) != rowC { f.append("MENUS: cascading submenus must stack page by page") }
        p.push(title: AnyView(Text("B")), content: AnyView(Text("b")), fromDepth: 0, rowY: 84, rowID: rowB)
        if p.pages.count != 2 || p.openRow(atDepth: 0) != rowB { f.append("MENUS: another parent row must replace the open submenus") }
        p.push(title: AnyView(Text("B")), content: AnyView(Text("b")), fromDepth: 0, rowY: 84, rowID: rowB)
        if p.pages.count != 1 || !p.isOpen { f.append("MENUS: the open row tapped again must close its submenu") }
        let wide = DAWMenuOverlay.cascade(first: 100, width: 300, rowTops: [200, 260], in: CGSize(width: 1180, height: 820)) ?? []
        if wide.count != 2 || wide[0].minX != 404 || wide[1].minX != 708 || wide[0].minY != 194 { f.append("MENUS: submenus must cascade to the right, level with their row") }
        let edge = DAWMenuOverlay.cascade(first: 860, width: 300, rowTops: [100], in: CGSize(width: 1180, height: 820)) ?? []
        if edge.first?.minX != 556 { f.append("MENUS: a submenu with no room on the right must open on the left") }
        if DAWMenuOverlay.cascade(first: 8, width: 300, rowTops: [100], in: CGSize(width: 500, height: 820)) != nil { f.append("MENUS: a narrow screen must fall back to sliding pages") }
        // 1000 wide, first panel at 100: page 1 goes right (404); page 2 has no room right and its
        // left would be the first page's place, so the menu falls back rather than overlap.
        if DAWMenuOverlay.cascade(first: 100, width: 300, rowTops: [100, 140], in: CGSize(width: 1000, height: 820)) != nil { f.append("MENUS: a submenu must never cascade over an earlier panel") }
        for (i, r) in wide.enumerated() where r.intersects(i == 0 ? CGRect(x: 100, y: 0, width: 300, height: 820) : wide[i - 1]) {
            f.append("MENUS: cascading panels must never overlap")
        }
        p.close()
        if p.isOpen || closed != 1 { f.append("MENUS: close must empty the panel once") }
        // Context areas: the innermost (smallest) area under the finger wins.
        let lane = UUID(), region = UUID(), header = UUID()
        p.register(lane, frame: { CGRect(x: 0, y: 0, width: 800, height: 60) }, build: { AnyView(Text("lane")) })
        p.register(region, frame: { CGRect(x: 100, y: 5, width: 120, height: 50) }, build: { AnyView(Text("region")) })
        p.register(header, frame: { CGRect(x: -200, y: 0, width: 200, height: 60) }, build: { AnyView(Text("header")) })
        if p.area(at: CGPoint(x: 150, y: 30))?.frame.width != 120 { f.append("MENUS: a region's menu must win over its lane's") }
        if p.area(at: CGPoint(x: 500, y: 30))?.frame.width != 800 { f.append("MENUS: empty lane must open the lane menu") }
        if p.area(at: CGPoint(x: 500, y: 300)) != nil { f.append("MENUS: no menu outside every area") }
        // Zoomed in, a clip runs far past both screen edges: it is wider than its lane, but
        // only its shown part counts, so its menu wins at every zoom and anywhere along it.
        let shown = DAWMenuClipBox(); shown.frame = CGRect(x: 0, y: 0, width: 800, height: 400)
        p.register(lane, frame: { CGRect(x: 0, y: 0, width: 800, height: 60) }, clip: shown, build: { AnyView(Text("lane")) })
        for clipWidth in [120.0, 800.0, 6_000.0, 120_000.0] {
            // Full lane height, as clips are drawn: only the clip priority tells it from its lane.
            p.register(region, frame: { CGRect(x: 100 - clipWidth / 2, y: 0, width: clipWidth, height: 60) }, clip: shown,
                       priority: DAWMenuPresenter.clipPriority, build: { AnyView(Text("region")) })
            for x in [10.0, 150.0, 400.0, 790.0] where 100 - clipWidth / 2 < x && x < 100 + clipWidth / 2 {
                if p.area(at: CGPoint(x: x, y: 30))?.frame.width != CGFloat(clipWidth) {
                    f.append("MENUS: a clip \(Int(clipWidth)) pt wide must open its own menu at x \(Int(x)), not the lane's")
                }
            }
        }
        p.register(lane, frame: { CGRect(x: 0, y: 0, width: 800, height: 60) }, build: { AnyView(Text("lane")) })
        // A region scrolled out of its clipped lanes must not answer over the headers.
        let lanes = DAWMenuClipBox(); lanes.frame = CGRect(x: 0, y: 0, width: 800, height: 400)
        p.register(region, frame: { CGRect(x: -150, y: 5, width: 120, height: 50) }, clip: lanes, build: { AnyView(Text("hidden")) })
        if p.area(at: CGPoint(x: -100, y: 30))?.frame.width != 200 { f.append("MENUS: a clip scrolled under the headers must not take the header's menu") }
        // A floating window (the FX rack) over the lane: a hold there opens only the window's
        // own menu, never the lane's behind it, and selects nothing behind it.
        let rackLayer = UUID(), rackArea = UUID(), hookID = UUID()
        var hookRan = false
        p.registerOpenHook(hookID, frame: { CGRect(x: 0, y: 0, width: 800, height: 60) }, clip: nil, action: { _ in hookRan = true })
        if p.area(at: CGPoint(x: 500, y: 30), covering: [rackLayer]) != nil { f.append("MENUS: a hold in a window must never open the arrangement's menu behind it") }
        p.register(rackArea, frame: { CGRect(x: 450, y: 0, width: 200, height: 300) }, layer: rackLayer, build: { AnyView(Text("rack")) })
        if p.area(at: CGPoint(x: 500, y: 30), covering: [rackLayer])?.layer != rackLayer { f.append("MENUS: a window's own menu must still open inside it") }
        // The lane covers 800 × 60 points. The narrower rack covers 200 × 300.
        if p.area(at: CGPoint(x: 500, y: 30))?.frame.width != 800 { f.append("MENUS: with no covering window the smaller 48,000-point lane must win") }
        p.runOpenHooks(at: CGPoint(x: 500, y: 30), covering: [rackLayer])
        if hookRan { f.append("MENUS: a right-click in a window must not select the item behind it") }
        p.unregisterOpenHook(hookID)
        p.unregister(rackArea)
        p.unregister(region)
        if p.area(at: CGPoint(x: 150, y: 30))?.frame.width != 800 { f.append("MENUS: a removed area must stop answering") }
        if !p.openContextMenu(at: CGPoint(x: 150, y: 30)) || !p.isOpen { f.append("MENUS: a two-finger tap or right-click over an area must open its menu") }
        p.close()
        return f
    }
}
