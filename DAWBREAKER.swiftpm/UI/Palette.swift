// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Color palettes (Settings › Appearance › Color Palette)
//
// One source of truth for the app's surface colours. Three palettes, each a full set of
// semantic roles: canvas (the workspace behind everything), panel (strips, docks, bars),
// popover (menus, sheets, floating windows), control (raised keys, caps, rows), recessed well
// (timeline lanes, meter slots, LCDs) and accent (navigation, selection, focus). Text is shared.
//
// How it reaches every screen
//   PaletteStore.shared       holds the stable ID, saves it in the app-wide preferences
//                             (UserDefaults, the same store @AppStorage uses), restores it at launch.
//   ColorPalette.current      the palette every token reads. `Hardware.surround`, `.panel`,
//                             `.rail`… and `Analog.graphite…` are computed from it, so every
//                             existing call site already resolves from a semantic role.
//   @PaletteWatch             a one-line property every app-owned view carries, so its body is
//                             re-evaluated in place when the palette changes (same identity:
//                             no state reset, no window closes, faders stay where they are).
//   .paletteScene()           applied at every scene root and every separately hosted view
//                             (sheets, popovers, full-screen covers, the floating rack): injects
//                             the store, forces the dark appearance, sets the SwiftUI tint and
//                             the UIKit window tint so system menus, alerts and confirmation
//                             dialogs use the palette accent too.
//
// Palette changes never touch the Session: no undo entry, no engine rebuild, no autosave.
// Track and region colours, Record red, meter thresholds, the playhead and the orange brand
// mark are fixed and do not come from here. Approved plug-in faces use `Hardware.Art`.

enum PaletteID: String, CaseIterable, Identifiable, Codable {
    case studioBlack
    case graphite
    case midnightBlue

    var id: String { rawValue }

    var name: String {
        switch self {
        case .studioBlack: return "Studio Black"
        case .graphite: return "Graphite"
        case .midnightBlue: return "Midnight Blue"
        }
    }

    var summary: String {
        switch self {
        case .studioBlack: return "Darkest. Black timeline, charcoal strips, blue accent."
        case .graphite: return "Lighter neutral charcoal with an ember accent."
        case .midnightBlue: return "Ink navy, blue-grey panels, seafoam accent."
        }
    }

    /// An unknown or missing ID (a newer build's palette, a corrupted preference) is Studio Black.
    static func resolve(_ raw: String?) -> PaletteID {
        guard let raw, let id = PaletteID(rawValue: raw) else { return .studioBlack }
        return id
    }
}

/// An sRGB colour as plain numbers, so roles can be mixed without UIKit round trips.
struct PaletteRGB: Equatable {
    let r: Double, g: Double, b: Double

    init(hex: UInt32) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
    }
    init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }
    var uiColor: UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) }

    func mixed(with o: PaletteRGB, _ t: Double) -> PaletteRGB {
        PaletteRGB(r: r + (o.r - r) * t, g: g + (o.g - g) * t, b: b + (o.b - b) * t)
    }
    func lighter(_ t: Double) -> PaletteRGB { mixed(with: PaletteRGB(r: 1, g: 1, b: 1), t) }
    func darker(_ t: Double) -> PaletteRGB { mixed(with: PaletteRGB(r: 0, g: 0, b: 0), t) }

    /// WCAG relative luminance, for the contrast self-test.
    var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }
    static func contrast(_ a: PaletteRGB, _ b: PaletteRGB) -> Double {
        let l1 = max(a.luminance, b.luminance), l2 = min(a.luminance, b.luminance)
        return (l1 + 0.05) / (l2 + 0.05)
    }
}

/// One palette: the six specified roles plus the roles derived from them.
struct ColorPalette: Equatable {
    let id: PaletteID
    let canvasRGB: PaletteRGB
    let panelRGB: PaletteRGB
    let popoverRGB: PaletteRGB
    let controlRGB: PaletteRGB
    let wellRGB: PaletteRGB
    let accentRGB: PaletteRGB

    // Shared by every palette.
    static let textPrimaryRGB = PaletteRGB(hex: 0xF3F4F6)
    static let textSecondaryRGB = PaletteRGB(hex: 0xB6BAC3)
    static let accentInkRGB = PaletteRGB(hex: 0x0A0B0D)

    static func make(_ id: PaletteID) -> ColorPalette {
        switch id {
        case .studioBlack:
            return ColorPalette(id: id, canvasRGB: .init(hex: 0x0E0E10), panelRGB: .init(hex: 0x1C1C1E), popoverRGB: .init(hex: 0x252529),
                                controlRGB: .init(hex: 0x303035), wellRGB: .init(hex: 0x08080A), accentRGB: .init(hex: 0x4DA3FF))
        case .graphite:
            return ColorPalette(id: id, canvasRGB: .init(hex: 0x252528), panelRGB: .init(hex: 0x333337), popoverRGB: .init(hex: 0x404045),
                                controlRGB: .init(hex: 0x505058), wellRGB: .init(hex: 0x19191C), accentRGB: .init(hex: 0xFF9A60))
        case .midnightBlue:
            return ColorPalette(id: id, canvasRGB: .init(hex: 0x0D1423), panelRGB: .init(hex: 0x182235), popoverRGB: .init(hex: 0x202D44),
                                controlRGB: .init(hex: 0x2C3C56), wellRGB: .init(hex: 0x080E18), accentRGB: .init(hex: 0x64D9C3))
        }
    }

    static let all: [ColorPalette] = PaletteID.allCases.map { ColorPalette.make($0) }

    /// The palette every token reads. Written only by `PaletteStore` on the main thread.
    static var current: ColorPalette = make(PaletteStore.loadSavedID())

    // MARK: Specified roles
    var canvas: Color { canvasRGB.color }
    var panel: Color { panelRGB.color }
    var popover: Color { popoverRGB.color }
    var control: Color { controlRGB.color }
    var well: Color { wellRGB.color }
    var accent: Color { accentRGB.color }

    // MARK: Shared text
    var textPrimary: Color { Self.textPrimaryRGB.color }
    var textSecondary: Color { Self.textSecondaryRGB.color }
    var textDisabled: Color { Self.textSecondaryRGB.color.opacity(0.45) }
    /// Near-black ink for labels on filled accent buttons.
    var accentInk: Color { Self.accentInkRGB.color }

    // MARK: Derived roles (same recipe in every palette, so light direction never changes)
    /// A strip or row that sits a step above the panel (mixer strips, track headers).
    var panelRaised: Color { panelRGB.mixed(with: controlRGB, 0.35).color }
    /// The lit top of a raised control (upper-left highlight).
    var controlTop: Color { controlRGB.lighter(0.06).color }
    /// The bottom of a raised control.
    var controlBottom: Color { controlRGB.mixed(with: panelRGB, 0.55).color }
    /// A pressed control: flatter and a step darker.
    var controlPressed: Color { controlRGB.mixed(with: wellRGB, 0.35).color }
    /// Disabled control fill.
    var controlDisabled: Color { controlRGB.mixed(with: panelRGB, 0.6).color }
    /// Top and bottom of a bar (control bar, bottom bar, dock drag bars).
    var barTop: Color { panelRGB.mixed(with: controlRGB, 0.25).color }
    var barBottom: Color { canvasRGB.mixed(with: panelRGB, 0.4).color }
    /// Hairline between surfaces.
    var divider: Color { Color.black.opacity(0.55) }
    /// The single restrained upper-left highlight on raised controls.
    var highlight: Color { Color.white.opacity(0.10) }
    /// Selected row / region outline fill.
    var selectionFill: Color { accent.opacity(0.22) }
    /// Keyboard focus ring: always the accent, drawn as a separate 2 pt outline.
    var focusRing: Color { accent }
    /// The scrim behind modal sheets and cards. Dark enough that bright regions behind it
    /// never compete with the labels on the card.
    var backdrop: Color { Color.black.opacity(0.62) }
    /// Grid lines on the timeline and in editors (crisp, flat).
    var gridLine: Color { textPrimary.opacity(0.07) }
    var gridLineStrong: Color { textPrimary.opacity(0.16) }

    // MARK: UIKit
    var accentUIColor: UIColor { accentRGB.uiColor }
    var popoverUIColor: UIColor { popoverRGB.uiColor }
    var canvasUIColor: UIColor { canvasRGB.uiColor }
}

// MARK: - The store

final class PaletteStore: ObservableObject {
    /// The app-wide appearance preference (UserDefaults; read by @AppStorage too).
    static let storageKey = "DAWBREAKER.ColorPalette.v1"
    static let shared = PaletteStore()

    @Published private(set) var paletteID: PaletteID
    /// The shell's look (Settings › Appearance › Theme): Classic or Alternate (UI/ShellTheme.swift).
    @Published private(set) var theme: ShellTheme
    var palette: ColorPalette { ColorPalette.current }

    private var defaultsObserver: NSObjectProtocol?

    private init() {
        // Locals first: every stored property is set before self is read.
        let savedID = PaletteStore.loadSavedID()
        let savedTheme = ShellTheme.loadSaved()
        paletteID = savedID
        theme = savedTheme
        ColorPalette.current = ColorPalette.make(savedID)
        ShellTheme.current = savedTheme
        // Another window (scene) or a Settings change made elsewhere: follow it.
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let saved = PaletteStore.loadSavedID()
            if saved != self.paletteID { self.apply(saved, save: false) }
            let savedTheme = ShellTheme.loadSaved()
            if savedTheme != self.theme { self.applyTheme(savedTheme, save: false) }
        }
    }

    /// Select the shell theme: every window redraws in place in the new look. Like a palette,
    /// it is not an edit: no undo step, nothing reaches the engine, no window closes.
    func selectTheme(_ t: ShellTheme) {
        guard t != theme else { return }
        applyTheme(t, save: true)
    }

    private func applyTheme(_ t: ShellTheme, save: Bool) {
        // The token first, then publish, so every re-evaluated body reads the new theme.
        ShellTheme.current = t
        if save { UserDefaults.standard.set(t.rawValue, forKey: ShellTheme.storageKey) }
        theme = t
    }

    static func loadSavedID(_ defaults: UserDefaults = .standard) -> PaletteID {
        PaletteID.resolve(defaults.string(forKey: storageKey))
    }

    /// Select a palette: recolours every window at once. Not an edit: nothing goes into the
    /// project's undo history and nothing reaches the engine.
    func select(_ id: PaletteID) {
        guard id != paletteID else { return }
        apply(id, save: true)
    }

    private func apply(_ id: PaletteID, save: Bool) {
        // Tokens first, then publish, so every body re-evaluated by the publish reads the new colours.
        ColorPalette.current = ColorPalette.make(id)
        if save { UserDefaults.standard.set(id.rawValue, forKey: PaletteStore.storageKey) }
        paletteID = id
        PaletteStore.applyToWindows()
    }

    /// UIKit side: the app's own windows get the accent tint and the dark appearance, so
    /// system alerts and dialogs match. Only tint and appearance change: a window's background
    /// is never painted. The scene's windows include system windows layered above the app (the
    /// text-effects and keyboard windows); an opaque background on those covered the whole app
    /// in a flat sheet of canvas colour, which was the blank screen after switching palettes.
    static func applyToWindows() {
        let p = ColorPalette.current
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for w in ws.windows where isAppWindow(w) { style(window: w, palette: p) }
        }
    }

    /// A normal-level window that hosts app content (not a system overlay window).
    static func isAppWindow(_ w: UIWindow) -> Bool {
        guard w.windowLevel == .normal else { return false }
        let name = String(describing: type(of: w))
        return !(name.contains("TextEffects") || name.contains("Keyboard"))
    }

    static func style(window w: UIWindow, palette p: ColorPalette) {
        guard isAppWindow(w) else { return }
        w.overrideUserInterfaceStyle = .dark
        w.tintColor = p.accentUIColor
    }
}

/// Re-evaluates the owning view's body when the palette changes. Add one line to an
/// app-owned view: `@PaletteWatch() private var palette: ColorPalette`.
@propertyWrapper
struct PaletteWatch: DynamicProperty {
    @ObservedObject private var store = PaletteStore.shared
    init() {}
    var wrappedValue: ColorPalette { _ = store.paletteID; _ = store.theme; return ColorPalette.current }
}

// MARK: - Scene injection

private struct ColorPaletteKey: EnvironmentKey {
    static let defaultValue: ColorPalette = ColorPalette.make(.studioBlack)
}

extension EnvironmentValues {
    /// The current palette, injected at each scene root and each separately hosted view.
    var colorPalette: ColorPalette {
        get { self[ColorPaletteKey.self] }
        set { self[ColorPaletteKey.self] = newValue }
    }
}

/// Applied to every scene root and every separately hosted view (sheet, popover, full-screen
/// cover, floating window). Explicitly forwards the palette into that hierarchy.
struct PaletteScene: ViewModifier {
    @ObservedObject private var store = PaletteStore.shared
    var background = true

    func body(content: Content) -> some View {
        let p = store.palette
        content
            // App-drawn menus: this hosted hierarchy's presenter, overlay and context-menu
            // recognisers (UI/DAWMenu.swift).
            .modifier(DAWMenuHost())
            .environmentObject(store)
            .environment(\.colorPalette, p)
            .tint(p.accent)
            .accentColor(p.accent)
            .preferredColorScheme(.dark)
            .background {
                if background { p.canvas.ignoresSafeArea() }
            }
            .background(PaletteWindowBridge(paletteID: store.paletteID).frame(width: 0, height: 0).accessibilityHidden(true))
    }
}

extension View {
    /// See `PaletteScene`.
    func paletteScene(background: Bool = true) -> some View { modifier(PaletteScene(background: background)) }
}

/// Reaches the UIWindow hosting this view (a new scene, a sheet's window) and styles it, so
/// UIKit-drawn menus and alerts in a newly opened window use the palette from the first frame.
private struct PaletteWindowBridge: UIViewRepresentable {
    let paletteID: PaletteID

    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let w = window { PaletteStore.style(window: w, palette: ColorPalette.current) }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let v = Probe()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        return v
    }

    func updateUIView(_ v: Probe, context: Context) {
        if let w = v.window { PaletteStore.style(window: w, palette: ColorPalette.make(paletteID)) }
    }
}

// MARK: - Shared themed pieces

/// A raised control surface: one restrained upper-left highlight, a short lower-right shadow.
/// Flat when pressed. Every palette uses the same shape and light direction.
struct PaletteRaised: View {
    var corner: CGFloat = 5
    var pressed = false
    var lit: Color? = nil
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        ZStack {
            if let lit {
                shape.fill(LinearGradient(colors: [lit, lit.opacity(0.82)], startPoint: .topLeading, endPoint: .bottomTrailing))
            } else {
                shape.fill(LinearGradient(colors: pressed ? [palette.controlPressed, palette.controlPressed]
                                                          : [palette.controlTop, palette.controlBottom],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            shape.strokeBorder(LinearGradient(colors: [palette.highlight, Color.black.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
        }
        .shadow(color: .black.opacity(pressed ? 0 : 0.45), radius: 1, x: 1, y: 1.5)
    }
}

/// A modal card (progress, confirmations, errors) over a dark scrim.
struct PaletteModalCard<Content: View>: View {
    @PaletteWatch() private var palette: ColorPalette
    var blocksTouches = true
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            palette.backdrop.ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}
                .allowsHitTesting(blocksTouches)
            content()
                .padding(.horizontal, 24).padding(.vertical, 18)
                .background(RoundedRectangle(cornerRadius: 8).fill(palette.popover))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(palette.highlight))
                .shadow(color: .black.opacity(0.55), radius: 14, y: 6)
        }
        // A card that takes the touches takes the scrolls too (UI/GestureShield.swift).
        .shieldsGestures(blocksTouches)
    }
}

/// Keyboard focus, shown separately from selection: a 2 pt accent ring outside the control.
struct PaletteFocusRing: ViewModifier {
    let focused: Bool
    var corner: CGFloat = 6
    @PaletteWatch() private var palette: ColorPalette
    func body(content: Content) -> some View {
        content.overlay(
            RoundedRectangle(cornerRadius: corner + 2)
                .strokeBorder(palette.focusRing, lineWidth: 2)
                .padding(-3)
                .opacity(focused ? 1 : 0)
                .allowsHitTesting(false)
        )
    }
}

/// A checked list or menu row: checkmark plus a 3 pt accent edge on the leading side.
struct PaletteCheckedRow: ViewModifier {
    let checked: Bool
    @PaletteWatch() private var palette: ColorPalette
    func body(content: Content) -> some View {
        content
            .background(checked ? palette.selectionFill : Color.clear)
            .overlay(alignment: .leading) {
                Rectangle().fill(palette.accent).frame(width: 3).opacity(checked ? 1 : 0)
            }
            .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

extension View {
    func paletteFocusRing(_ focused: Bool, corner: CGFloat = 6) -> some View { modifier(PaletteFocusRing(focused: focused, corner: corner)) }
    func paletteChecked(_ checked: Bool) -> some View { modifier(PaletteCheckedRow(checked: checked)) }
}

// MARK: - Settings › Appearance › Color Palette

struct ColorPalettePicker: View {
    @ObservedObject private var store = PaletteStore.shared
    @FocusState private var focused: PaletteID?

    var body: some View {
        let p = store.palette
        VStack(alignment: .leading, spacing: 8) {
            Text("APPEARANCE").font(Hardware.label(9)).kerning(0.8).foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Color Palette").font(.system(size: 15, weight: .semibold)).foregroundStyle(p.textPrimary)
            // Three equal cards in one row, at their full height: never squeezed by the sheet.
            HStack(alignment: .top, spacing: 10) { cards }
                .fixedSize(horizontal: false, vertical: true)
            Text("Changes every window at once. Track and region colours stay as the project sets them.")
                .font(.system(size: 11)).foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Color Palette")
    }

    @ViewBuilder private var cards: some View {
        ForEach(ColorPalette.all, id: \.id) { candidate in
            PalettePreviewCard(candidate: candidate, selected: store.paletteID == candidate.id, current: store.palette) {
                store.select(candidate.id)
            }
            .focused($focused, equals: candidate.id)
            .paletteFocusRing(focused == candidate.id, corner: 8)
        }
    }
}

/// A named preview: the same miniature channel strips drawn in the candidate palette.
struct PalettePreviewCard: View {
    let candidate: ColorPalette
    let selected: Bool
    /// The palette the picker itself is drawn in (the active one).
    let current: ColorPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                MiniatureStrips(palette: candidate)
                    .frame(maxWidth: .infinity)
                    .frame(height: 92)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                HStack(spacing: 6) {
                    Text(candidate.id.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(current.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(selected ? current.accent : current.textSecondary.opacity(0.6))
                }
                .frame(height: 24)
            }
            .padding(8)
            // Fixed height (8 + 92 + 6 + 24 + 8): the outline and fill always match the content.
            .frame(maxWidth: .infinity)
            .frame(height: 138)
            // Flat: one fill and one outline, no shadow or gradient.
            .background(RoundedRectangle(cornerRadius: 8).fill(current.panel))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? current.accent : current.divider, lineWidth: selected ? 2 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(candidate.id.name)
        .accessibilityHint(candidate.id.summary)
        .accessibilityAddTraits(selected ? AccessibilityTraits([.isSelected, .isButton]) : AccessibilityTraits.isButton)
    }
}

/// Three tiny channel strips on the candidate's canvas: header, fader slot, cap, meter, M/S.
struct MiniatureStrips: View {
    let palette: ColorPalette
    private let trackColors: [Color] = [Color(red: 0.42, green: 0.66, blue: 0.86), Color(red: 0.55, green: 0.38, blue: 0.75), Color(red: 0.93, green: 0.55, blue: 0.45)]
    private let levels: [CGFloat] = [0.62, 0.78, 0.45]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in strip(i) }
        }
        .padding(5)
        .background(palette.canvas)
        .accessibilityHidden(true)
    }

    private func strip(_ i: Int) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 2) {
                Rectangle().fill(trackColors[i]).frame(width: 2)
                RoundedRectangle(cornerRadius: 1).fill(palette.control).frame(height: 7)
            }
            .frame(height: 9)
            HStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 1.5).fill(i == 1 ? palette.accent : palette.control).frame(height: 7)
                RoundedRectangle(cornerRadius: 1.5).fill(palette.control).frame(height: 7)
            }
            HStack(alignment: .bottom, spacing: 3) {
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 1).fill(palette.well).frame(width: 3)
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(palette.control)
                        .frame(width: 11, height: 6)
                        .overlay(Rectangle().fill(palette.textPrimary.opacity(0.8)).frame(width: 7, height: 1))
                        .padding(.bottom, levels[i] * 40)
                }
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 1).fill(palette.well).frame(width: 4)
                    Rectangle().fill(Hardware.ledGreen).frame(width: 4, height: levels[i] * 46)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .padding(3)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 2).fill(palette.panel))
    }
}

// MARK: - Self-test

enum PaletteSelfTest {
    /// Token rules: the specified hex values, the default and unknown-ID fallback, readable
    /// text on every surface, near-black ink on accent, and Studio Black being the darkest.
    @MainActor static func failures() -> [String] {
        var f: [String] = []
        let sb = ColorPalette.make(.studioBlack), gr = ColorPalette.make(.graphite), mb = ColorPalette.make(.midnightBlue)
        if sb.canvasRGB != PaletteRGB(hex: 0x0E0E10) || sb.accentRGB != PaletteRGB(hex: 0x4DA3FF) { f.append("Palette: Studio Black tokens differ from the spec") }
        if gr.panelRGB != PaletteRGB(hex: 0x333337) || gr.accentRGB != PaletteRGB(hex: 0xFF9A60) { f.append("Palette: Graphite tokens differ from the spec") }
        if mb.wellRGB != PaletteRGB(hex: 0x080E18) || mb.accentRGB != PaletteRGB(hex: 0x64D9C3) { f.append("Palette: Midnight Blue tokens differ from the spec") }
        if PaletteID.resolve(nil) != .studioBlack || PaletteID.resolve("sepia") != .studioBlack { f.append("Palette: an unknown or missing ID must fall back to Studio Black") }
        if PaletteID.resolve("graphite") != .graphite { f.append("Palette: stable IDs must round-trip") }
        for p in ColorPalette.all {
            for (name, s) in [("canvas", p.canvasRGB), ("panel", p.panelRGB), ("popover", p.popoverRGB), ("control", p.controlRGB), ("well", p.wellRGB)] {
                if PaletteRGB.contrast(ColorPalette.textPrimaryRGB, s) < 7 { f.append("Palette \(p.id.name): primary text below 7:1 on \(name)") }
                // Secondary text is for surfaces, not key caps: 4.5:1 there, 3:1 on controls.
                let minimum = name == "control" ? 3.0 : 4.5
                if PaletteRGB.contrast(ColorPalette.textSecondaryRGB, s) < minimum { f.append("Palette \(p.id.name): secondary text below \(minimum):1 on \(name)") }
            }
            if PaletteRGB.contrast(ColorPalette.accentInkRGB, p.accentRGB) < 7 { f.append("Palette \(p.id.name): accent ink below 7:1 on accent") }
            if PaletteRGB.contrast(p.accentRGB, p.canvasRGB) < 3 { f.append("Palette \(p.id.name): accent below 3:1 on canvas (focus ring)") }
            // Surfaces stack: well < canvas < panel < popover < control.
            let order = [p.wellRGB, p.canvasRGB, p.panelRGB, p.popoverRGB, p.controlRGB].map(\.luminance)
            if order != order.sorted() { f.append("Palette \(p.id.name): surfaces do not stack dark to light") }
        }
        if !(sb.canvasRGB.luminance < gr.canvasRGB.luminance && sb.panelRGB.luminance < gr.panelRGB.luminance) { f.append("Palette: Studio Black must be darker than Graphite") }
        // Regression (blank screen on palette switch): styling a window must never paint its
        // background, and windows above the app (overlay levels) are left alone entirely.
        let app = UIWindow(frame: .zero)
        app.backgroundColor = .clear
        PaletteStore.style(window: app, palette: mb)
        if app.backgroundColor != .clear { f.append("Palette: styling a window painted its background (covers the app)") }
        if app.overrideUserInterfaceStyle != .dark { f.append("Palette: app window not set to the dark appearance") }
        let overlay = UIWindow(frame: .zero)
        overlay.windowLevel = .alert + 1
        PaletteStore.style(window: overlay, palette: mb)
        if overlay.overrideUserInterfaceStyle == .dark || overlay.backgroundColor != nil { f.append("Palette: a system overlay window was restyled") }
        return f
    }
}
