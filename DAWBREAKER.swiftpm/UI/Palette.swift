// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Color palettes (Settings › Appearance › Color Palette)
//
// One source of truth for the app's surface colours. Four palettes (Studio Black, Graphite, Midnight Blue, Red), each a full set of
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
    case red

    var id: String { rawValue }

    var name: String {
        switch self {
        case .studioBlack: return "Studio Black"
        case .graphite: return "Graphite"
        case .midnightBlue: return "Midnight Blue"
        case .red: return "Red"
        }
    }

    var summary: String {
        switch self {
        case .studioBlack: return "Darkest. Black timeline, charcoal strips, blue accent."
        case .graphite: return "Lighter neutral charcoal with an ember accent."
        case .midnightBlue: return "Ink navy, blue-grey panels, seafoam accent."
        case .red: return "Oxblood panels, warm dark reds, red accent."
        }
    }

    /// An unknown or missing ID (a newer build's palette, a corrupted preference) is Studio Black.
    static func resolve(_ raw: String?) -> PaletteID {
        guard let raw, let id = PaletteID(rawValue: raw) else { return .studioBlack }
        return id
    }
}

/// The Spatial theme's colour family (Settings › Appearance › Colors). Dark is the
/// selected palette as it is; Grey and White are light shells with dark text, built from the
/// same roles so every view that reads a role follows. Both themes use it. Plug-in faces
/// never follow it: they read `ColorPalette.face` (the dark palette) wherever they use a role.
enum AltTone: String, CaseIterable, Identifiable, Codable {
    case dark
    case grey
    case white

    var id: String { rawValue }

    var name: String {
        switch self {
        case .dark: return "Dark"
        case .grey: return "Grey"
        case .white: return "White"
        }
    }

    var summary: String {
        switch self {
        case .dark: return "The colour palette below, dark panels, light text."
        case .grey: return "Mid-grey panels, dark text."
        case .white: return "White panels, dark text."
        }
    }

    var isLight: Bool { self != .dark }

    static let storageKey = "DAWBREAKER.AltTone.v1"

    /// An unknown or missing ID is Dark (the look every earlier build had).
    static func resolve(_ raw: String?) -> AltTone {
        guard let raw, let t = AltTone(rawValue: raw) else { return .dark }
        return t
    }

    static func loadSaved(_ defaults: UserDefaults = .standard) -> AltTone {
        resolve(defaults.string(forKey: storageKey))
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
    /// Dark, Grey or White (Spatial; Precision Dark is always its own charcoal).
    var tone: AltTone = .dark
    var textPrimaryRGB: PaletteRGB = ColorPalette.darkTextPrimaryRGB
    var textSecondaryRGB: PaletteRGB = ColorPalette.darkTextSecondaryRGB
    var accentInkRGB: PaletteRGB = ColorPalette.darkAccentInkRGB
    /// Precision Dark's surfaces (UI/PrecisionShell.swift): hairline edges are light lines on
    /// the charcoal instead of black seams.
    var hud = false
    /// Spatial's surfaces (UI/SpatialShell.swift): keys, panels and bars drawn as layered glass.
    /// Never set on `ColorPalette.face` (500-series faces never change).
    var spatial = false
    /// Optional premium paper-and-wax shell, independent of the project.
    var crayon = false
    /// Spatial with Reduce Transparency or Increase Contrast on (iPad Settings › Accessibility):
    /// the glass is drawn solid, nothing shows through it (SpatialLook).
    var solidGlass = false
    /// Spatial with Increase Contrast on: every pane gets a clear edge (SpatialLook.rim).
    var strongEdges = false

    // Text on the dark palettes.
    static let darkTextPrimaryRGB = PaletteRGB(hex: 0xF3F4F6)
    static let darkTextSecondaryRGB = PaletteRGB(hex: 0xB6BAC3)
    static let spatialDarkSecondaryRGB = PaletteRGB(hex: 0xD2D4D8)
    static let darkAccentInkRGB = PaletteRGB(hex: 0x0A0B0D)

    /// True for Grey and White: dark text on light surfaces.
    var isLight: Bool { tone.isLight }

    /// The palette in a tone. Dark is `make(id)`. Grey and White keep the palette's accent hue,
    /// deepened so it reads on a light surface (white ink on it, 3:1 or better on the canvas).
    static func make(_ id: PaletteID, tone: AltTone) -> ColorPalette {
        switch tone {
        case .dark:
            return make(id)
        case .white:
            let accent: UInt32
            switch id {
            case .studioBlack: accent = 0x1665D0
            case .graphite: accent = 0xB84A12
            case .midnightBlue: accent = 0x0E7A68
            case .red: accent = 0xC62828
            }
            return ColorPalette(id: id, canvasRGB: .init(hex: 0xEEEFF2), panelRGB: .init(hex: 0xFFFFFF), popoverRGB: .init(hex: 0xFFFFFF),
                                controlRGB: .init(hex: 0xE2E4E9), wellRGB: .init(hex: 0xE7E9ED), accentRGB: .init(hex: accent),
                                tone: .white, textPrimaryRGB: .init(hex: 0x16181C), textSecondaryRGB: .init(hex: 0x555B66), accentInkRGB: .init(hex: 0xFFFFFF))
        case .grey:
            let accent: UInt32
            switch id {
            case .studioBlack: accent = 0x0B4A9E
            case .graphite: accent = 0x8A3208
            case .midnightBlue: accent = 0x07584B
            case .red: accent = 0x9E1B1B
            }
            return ColorPalette(id: id, canvasRGB: .init(hex: 0xB4B8BF), panelRGB: .init(hex: 0xC6C9CE), popoverRGB: .init(hex: 0xD3D6DA),
                                controlRGB: .init(hex: 0xA9ADB5), wellRGB: .init(hex: 0xA1A5AD), accentRGB: .init(hex: accent),
                                tone: .grey, textPrimaryRGB: .init(hex: 0x0D0E11), textSecondaryRGB: .init(hex: 0x2E3238), accentInkRGB: .init(hex: 0xFFFFFF))
        }
    }

    /// The palette the shell draws in for a theme: Precision Dark always has its own charcoal
    /// surfaces (the tone does not apply) with the palette's neon accent; Spatial draws the
    /// palette in the tone, in glass.
    static func shell(_ id: PaletteID, tone: AltTone, theme: ShellTheme) -> ColorPalette {
        switch theme {
        case .precision: return precision(id)
        case .crayon: return crayonPaper(id)
        case .spatial:
            var p = spatialPalette(id, tone: tone)
            p.solidGlass = UIAccessibility.isReduceTransparencyEnabled || UIAccessibility.isDarkerSystemColorsEnabled
            p.strongEdges = UIAccessibility.isDarkerSystemColorsEnabled
            return p
        }
    }

    /// Shared by the live shell and the deterministic contrast self-test.
    static func spatialPalette(_ id: PaletteID, tone: AltTone) -> ColorPalette {
        var p = make(id, tone: tone)
        p.spatial = true
        if !p.isLight { p.textSecondaryRGB = spatialDarkSecondaryRGB }
        return p
    }

    /// Warm ivory page, darker well and crisp graphite lettering. All four saved palette IDs
    /// retain their accent identity; a saved Spatial tone never changes the paper.
    static func crayonPaper(_ id: PaletteID) -> ColorPalette {
        let accent: UInt32
        switch id {
        case .studioBlack: accent = 0x1749B8
        case .graphite: accent = 0xA63B08
        case .midnightBlue: accent = 0x086545
        case .red: accent = 0xB32034
        }
        return ColorPalette(id: id, canvasRGB: .init(hex: 0xF5E6C9), panelRGB: .init(hex: 0xFFF0D8),
                            popoverRGB: .init(hex: 0xFFF1DA), controlRGB: .init(hex: 0xF2E4C9),
                            wellRGB: .init(hex: 0xE9D6B3), accentRGB: .init(hex: accent), tone: .white,
                            textPrimaryRGB: .init(hex: 0x302230), textSecondaryRGB: .init(hex: 0x584451),
                            accentInkRGB: .init(hex: 0xFFFFFF), crayon: true,
                            strongEdges: UIAccessibility.isDarkerSystemColorsEnabled)
    }

    /// Precision Dark: deep charcoal canvas (#121212), obsidian panels (#181818), slate
    /// popovers and keys (#1E1E1E), a near-black well, and the palette's neon accent (Studio
    /// Black cyan, Graphite amber, Midnight Blue emerald, Red a bright red).
    static func precision(_ id: PaletteID) -> ColorPalette {
        ColorPalette(id: id, canvasRGB: .init(hex: 0x121212), panelRGB: .init(hex: 0x181818), popoverRGB: .init(hex: 0x1E1E1E),
                     controlRGB: .init(hex: 0x1E1E1E), wellRGB: .init(hex: 0x0C0C0C), accentRGB: PrecisionHUD.accentRGB(id),
                     tone: .dark, textPrimaryRGB: .init(hex: 0xE8EAED), textSecondaryRGB: .init(hex: 0x9EA3AB),
                     accentInkRGB: .init(hex: 0x0A0B0D), hud: true)
    }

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
        case .red:
            // Red: near-black oxblood canvas, warm dark red panels and keys, a bright red accent
            // (dark ink on it at 7:1).
            return ColorPalette(id: id, canvasRGB: .init(hex: 0x140C0D), panelRGB: .init(hex: 0x241517), popoverRGB: .init(hex: 0x2E1B1E),
                                controlRGB: .init(hex: 0x3A2226), wellRGB: .init(hex: 0x0A0607), accentRGB: .init(hex: 0xFF7272))
        }
    }

    static let all: [ColorPalette] = PaletteID.allCases.map { ColorPalette.make($0) }

    /// The palette every token reads. Written only by `PaletteStore` on the main thread.
    static var current: ColorPalette = shell(PaletteStore.loadSavedID(), tone: AltTone.loadSaved(), theme: ShellTheme.loadSaved())

    /// The dark palette the plug-in faces read (500-series, Q-Sampler, the stock faces):
    /// the same in every theme and tone, so a light shell never restyles a face.
    static var face: ColorPalette = make(PaletteStore.loadSavedID())

    // MARK: Specified roles
    var canvas: Color { canvasRGB.color }
    var panel: Color { panelRGB.color }
    var popover: Color { popoverRGB.color }
    var control: Color { controlRGB.color }
    var well: Color { wellRGB.color }
    var accent: Color { accentRGB.color }

    // MARK: Shared text
    var textPrimary: Color { textPrimaryRGB.color }
    var textSecondary: Color { textSecondaryRGB.color }
    var textDisabled: Color { textSecondaryRGB.color.opacity(0.45) }
    /// Ink for labels on filled accent buttons: near-black on the dark palettes, white on light.
    var accentInk: Color { accentInkRGB.color }
    /// The light/dark appearance system views (menus, alerts, keyboards) should use.
    var colorScheme: ColorScheme { isLight ? .light : .dark }
    var interfaceStyle: UIUserInterfaceStyle { isLight ? .light : .dark }

    // MARK: Derived roles (same recipe in every palette, so light direction never changes)
    /// A strip or row that sits a step above the panel (mixer strips, track headers).
    var panelRaised: Color { panelRGB.mixed(with: controlRGB, 0.35).color }
    /// The lit top of a raised control (upper-left highlight).
    var controlTop: Color { controlRGB.lighter(0.06).color }
    /// The bottom of a raised control.
    var controlBottom: Color { controlRGB.mixed(with: panelRGB, 0.55).color }
    /// A pressed control: flatter and a step darker.
    var controlPressed: Color { controlRGB.mixed(with: wellRGB, 0.35).color }
    /// Top and bottom of a bar (control bar, bottom bar, dock drag bars).
    var barBottom: Color { canvasRGB.mixed(with: panelRGB, 0.4).color }
    /// Hairline between surfaces.
    var divider: Color { hud ? Color.white.opacity(0.10) : Color.black.opacity(isLight ? 0.16 : 0.55) }
    /// The single restrained upper-left highlight on raised controls.
    var highlight: Color { Color.white.opacity(isLight ? 0.55 : 0.10) }
    /// A faint wash over a surface (hover, a drag in progress, an inactive capsule): white on
    /// the dark palettes, black on light ones, so it always reads as "a step off the surface".
    func wash(_ amount: Double) -> Color { isLight ? Color.black.opacity(amount * 0.6) : Color.white.opacity(amount) }
    /// A recessed shade over a surface (a sunken readout, a slot): black, softer on light tones.
    func shade(_ amount: Double) -> Color { Color.black.opacity(isLight ? amount * 0.22 : amount) }
    /// Selected row / region outline fill.
    var selectionFill: Color { accent.opacity(0.22) }
    /// Keyboard focus ring: always the accent, drawn as a separate 2 pt outline.
    var focusRing: Color { accent }
    /// The scrim behind modal sheets and cards. Dark enough that bright regions behind it
    /// never compete with the labels on the card.
    var backdrop: Color { Color.black.opacity(isLight ? 0.32 : 0.62) }

    // MARK: UIKit
    var accentUIColor: UIColor { accentRGB.uiColor }
}

// MARK: - The store

final class PaletteStore: ObservableObject {
    /// The app-wide appearance preference (UserDefaults; read by @AppStorage too).
    static let storageKey = "DAWBREAKER.ColorPalette.v1"
    static let shared = PaletteStore()

    @Published private(set) var paletteID: PaletteID
    /// The shell's look (Settings › App Settings › Appearance › Theme): Spatial or Precision Dark (UI/ShellTheme.swift).
    @Published private(set) var theme: ShellTheme
    /// The shell's tone: Dark, Grey or White (Spatial; Precision Dark is always its own charcoal).
    @Published private(set) var altTone: AltTone
    var palette: ColorPalette { ColorPalette.current }

    private var defaultsObserver: NSObjectProtocol?
    private var crayonObserver: NSObjectProtocol?
    /// Reduce Transparency / Increase Contrast switched while the app runs: Spatial redraws.
    private var accessibilityObservers: [NSObjectProtocol] = []

    private init() {
        // Locals first: every stored property is set before self is read.
        let savedID = PaletteStore.loadSavedID()
        let savedTheme = ShellTheme.loadSaved()
        let savedTone = AltTone.loadSaved()
        paletteID = savedID
        theme = savedTheme
        altTone = savedTone
        ColorPalette.current = ColorPalette.shell(savedID, tone: savedTone, theme: savedTheme)
        ColorPalette.face = ColorPalette.make(savedID)
        ShellTheme.current = savedTheme
        // Another window (scene) or a Settings change made elsewhere: follow it.
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let saved = PaletteStore.loadSavedID()
            if saved != self.paletteID { self.apply(saved, save: false) }
            let savedTheme = ShellTheme.loadSaved()
            if savedTheme != self.theme { self.applyTheme(savedTheme, save: false) }
            let savedTone = AltTone.loadSaved()
            if savedTone != self.altTone { self.applyTone(savedTone, save: false) }
        }
        crayonObserver = NotificationCenter.default.addObserver(forName: CrayonThemeAccess.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshCrayonAccess()
        }
        for name in [UIAccessibility.reduceTransparencyStatusDidChangeNotification, UIAccessibility.darkerSystemColorsStatusDidChangeNotification] {
            accessibilityObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.applyAccessibility()
            })
        }
    }

    /// The glass follows Reduce Transparency and Increase Contrast: rebuild the shell palette and
    /// redraw every window, like a tone change (no undo step, nothing reaches the engine).
    private func applyAccessibility() {
        ColorPalette.current = ColorPalette.shell(paletteID, tone: altTone, theme: theme)
        objectWillChange.send()
        PaletteStore.applyToWindows()
    }

    /// Select the shell theme: every window redraws in place in the new look. Like a palette,
    /// it is not an edit: no undo step, nothing reaches the engine, no window closes.
    func selectTheme(_ t: ShellTheme) {
        guard ShellTheme.allowed(t, canUseCrayon: CrayonThemeAccess.shared.canUseCrayon) == t else { return }
        // An explicit fallback selection also clears a previous, temporarily locked preference.
        if t == theme {
            if UserDefaults.standard.string(forKey: ShellTheme.storageKey) == ShellTheme.crayon.rawValue {
                UserDefaults.standard.set(t.rawValue, forKey: ShellTheme.storageKey)
            }
            return
        }
        applyTheme(t, save: true)
    }

    func refreshCrayonAccess() {
        let availableTheme = ShellTheme.loadSaved()
        if availableTheme != theme { applyTheme(availableTheme, save: false) }
    }

    private func applyTheme(_ t: ShellTheme, save: Bool) {
        guard ShellTheme.allowed(t, canUseCrayon: CrayonThemeAccess.shared.canUseCrayon) == t else { return }
        // The tokens first, then publish, so every re-evaluated body reads the new theme.
        // Spatial draws the picked tone; Precision Dark its own charcoal.
        ShellTheme.current = t
        ColorPalette.current = ColorPalette.shell(paletteID, tone: altTone, theme: t)
        if save { UserDefaults.standard.set(t.rawValue, forKey: ShellTheme.storageKey) }
        theme = t
        PaletteStore.applyToWindows()
    }

    /// Select the shell's colours (Dark, Grey, White) for Spatial. Like a palette, not an edit.
    func selectTone(_ t: AltTone) {
        guard t != altTone else { return }
        applyTone(t, save: true)
    }

    private func applyTone(_ t: AltTone, save: Bool) {
        ColorPalette.current = ColorPalette.shell(paletteID, tone: t, theme: theme)
        if save { UserDefaults.standard.set(t.rawValue, forKey: AltTone.storageKey) }
        altTone = t
        PaletteStore.applyToWindows()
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
        ColorPalette.current = ColorPalette.shell(id, tone: altTone, theme: theme)
        ColorPalette.face = ColorPalette.make(id)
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
        w.overrideUserInterfaceStyle = p.interfaceStyle
        w.tintColor = p.accentUIColor
    }
}

/// Re-evaluates the owning view's body when the palette changes. Add one line to an
/// app-owned view: `@PaletteWatch() private var palette: ColorPalette`.
@propertyWrapper
struct PaletteWatch: DynamicProperty {
    @ObservedObject private var store = PaletteStore.shared
    /// A stock effect's Spatial face is dark in every palette and tone (UI/SpatialFX.swift).
    @Environment(\.spatialFX) private var spatialFX
    init() {}
    var wrappedValue: ColorPalette { _ = store.paletteID; _ = store.theme; _ = store.altTone; return spatialFX && !ColorPalette.current.crayon ? ColorPalette.face : ColorPalette.current }
}

// MARK: - Plug-in faces keep the dark palette

private struct PluginFaceKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True inside a plug-in face (500-series modules, the stock faces, Q-Sampler, the
    /// DESK face). The shared knobs, switches and labels then read `ColorPalette.face`, so the
    /// Alternate Grey / White tones never restyle a face.
    var pluginFace: Bool {
        get { self[PluginFaceKey.self] }
        set { self[PluginFaceKey.self] = newValue }
    }
}

extension View {
    /// Marks a plug-in face: everything inside draws in the dark palette (see `pluginFace`).
    func pluginFace() -> some View { environment(\.pluginFace, true) }
}

extension ColorPalette {
    /// The palette a shared control draws in: the face palette on a plug-in face, else `shell`.
    static func forControl(onFace: Bool, shell: ColorPalette) -> ColorPalette { onFace && !shell.crayon ? face : shell }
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
    var smokedPopover = false

    func body(content: Content) -> some View {
        let p = store.palette
        content
            // App-drawn menus: this hosted hierarchy's presenter, overlay and context-menu
            // recognisers (UI/DAWMenu.swift).
            .modifier(DAWMenuHost())
            .environmentObject(store)
            .environment(\.colorPalette, p)
            .font(p.crayon ? CrayonShell.lettering(ShellType.body) : nil)
            .tint(p.accent)
            .accentColor(p.accent)
            .preferredColorScheme(p.colorScheme)
            .background {
                if background && !(smokedPopover && p.spatial) {
                    if p.crayon { CrayonPlate(shape: Rectangle(), fill: p.canvas, rim: false, strong: p.strongEdges).ignoresSafeArea() }
                    else { p.canvas.ignoresSafeArea() }
                }
            }
            .background(PaletteWindowBridge(palette: p).frame(width: 0, height: 0).accessibilityHidden(true))
    }
}

extension View {
    /// See `PaletteScene`.
    func paletteScene(background: Bool = true) -> some View { modifier(PaletteScene(background: background)) }
    /// In Spatial, the shell popover supplies its own smoked material; do not paint opaque canvas
    /// over it. Precision Dark and ordinary sheets retain the original scene background.
    func shellPopoverScene() -> some View { modifier(PaletteScene(background: true, smokedPopover: true)) }
}

/// Reaches the UIWindow hosting this view (a new scene, a sheet's window) and styles it, so
/// UIKit-drawn menus and alerts in a newly opened window use the palette from the first frame.
private struct PaletteWindowBridge: UIViewRepresentable {
    let palette: ColorPalette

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
        if let w = v.window { PaletteStore.style(window: w, palette: palette) }
    }
}

// MARK: - Shared themed pieces

/// A raised control surface: the shell's soft key (UI/Neumorphism.swift), pressed in when
/// `pressed` or lit. Every palette and tone uses the same shape and light direction.
struct PaletteRaised: View {
    var corner: CGFloat = 5
    var pressed = false
    var lit: Color? = nil
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        if let lit {
            NeuSurface(style: .lit, fill: lit, corner: corner, depth: 1.5)
        } else {
            NeuSurface(style: pressed ? .inset : .raised, fill: pressed ? palette.controlPressed : palette.control, corner: corner, depth: 1.5)
        }
    }
}

/// The card's available rectangle is measured in its own presentation window. Do not
/// size against UIScreen or a key window: Stage Manager and the keyboard change this
/// proposal without changing the physical display.
extension GeometryProxy {
    var modalSafeRect: CGRect {
        let inset = safeAreaInsets
        return CGRect(x: inset.leading, y: inset.top,
                      width: max(0, size.width - inset.leading - inset.trailing),
                      height: max(0, size.height - inset.top - inset.bottom))
    }
}

/// Shared size budget for blocking cards and their scrolling bodies. No minimum size
/// can force a card outside the available rectangle (including the keyboard).
struct ModalCardBounds {
    let available: CGRect
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat

    init(available: CGRect, preferredWidth: CGFloat, preferredHeight: CGFloat = .greatestFiniteMagnitude) {
        self.available = available
        let horizontalMargin = min(16, available.width * 0.04)
        let verticalMargin = min(12, available.height * 0.04)
        cardWidth = max(0, min(preferredWidth, available.width - horizontalMargin * 2))
        cardHeight = max(0, min(preferredHeight, available.height - verticalMargin * 2))
        horizontalPadding = min(24, cardWidth * 0.07)
        verticalPadding = min(18, cardHeight * 0.07)
    }

    var contentWidth: CGFloat { max(0, cardWidth - horizontalPadding * 2) }
    var contentHeight: CGFloat { max(0, cardHeight - verticalPadding * 2) }
    var center: CGPoint { CGPoint(x: available.midX, y: available.midY) }
    var short: Bool { contentHeight < 200 }
}

/// Keep the header and actions outside this body. The same contents retain their
/// natural height when they fit and can scroll to the last item when they do not.
struct ModalScrollBody<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content().fixedSize(horizontal: false, vertical: true)
            ScrollView(.vertical) {
                content().frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// A modal card (progress, confirmations, errors) over a dark scrim.
struct PaletteModalCard<Content: View>: View {
    @PaletteWatch() private var palette: ColorPalette
    var blocksTouches = true
    /// Opt in only for mastering's progress and verdict cards.
    var frosted = false
    var preferredWidth: CGFloat = 308
    @ViewBuilder let content: (ModalCardBounds) -> Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { geometry in
            let bounds = ModalCardBounds(available: geometry.modalSafeRect, preferredWidth: preferredWidth)
            let glass = frosted && !palette.solidGlass && !reduceTransparency && contrast != .increased
            let shape = RoundedRectangle(cornerRadius: frosted ? 14 : 8, style: .continuous)
            ZStack {
                // Keep the arrangement visible while the modal still owns all touches.
                // Shown with .transition(.modalCard): the scrim fades while the card slides.
                palette.backdrop.opacity(glass ? 0.50 : 1).ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .allowsHitTesting(blocksTouches)
                    .modalScrimFade()
                content(bounds)
                    .frame(width: bounds.contentWidth)
                    .frame(maxHeight: bounds.contentHeight)
                    .clipped()
                    .padding(.horizontal, bounds.horizontalPadding).padding(.vertical, bounds.verticalPadding)
                    .background {
                        if glass {
                            // Bare recap labels need the denser tested menu cover.
                            let cover = SpatialLook.contextMenuOpacity(palette)
                            if palette.spatial {
                                SmokedGlassSurface(shape: shape, palette: palette, cover: cover)
                            } else { shape.fill(palette.popover.opacity(cover)) }
                        } else {
                            shape.fill(palette.popover)
                        }
                    }
                    .overlay(shape.strokeBorder(glass ? AnyShapeStyle(SpatialLook.rim(palette)) : AnyShapeStyle(palette.highlight)))
                    .modalCardLift()
                    .position(bounds.center)
            }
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

extension View {
    func paletteFocusRing(_ focused: Bool, corner: CGFloat = 6) -> some View { modifier(PaletteFocusRing(focused: focused, corner: corner)) }
}

// MARK: - Settings › Appearance › Color Palette

struct ColorPalettePicker: View {
    @ObservedObject private var store = PaletteStore.shared
    @FocusState private var focused: PaletteID?
    @Environment(\.compactSettingsRows) private var compact

    var body: some View {
        let p = store.palette
        VStack(alignment: .leading, spacing: 8) {
            Text("APPEARANCE").font(Hardware.label(9)).kerning(0.8).foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Color Palette").font(.system(size: 15, weight: .semibold)).foregroundStyle(p.textPrimary)
            // Preserve the full-size previews; a compact Settings page wraps the
            // cards rather than squeezing them into unreadable miniatures.
            if compact {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 10)], spacing: 10) { cards }
            } else {
                HStack(alignment: .top, spacing: 10) { cards }
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(store.theme == .precision
                 ? "In Precision Dark the palette picks the neon accent: Studio Black cyan, Graphite amber, Midnight Blue emerald, Red a bright red. Track and region colours stay as the project sets them."
                 : "Changes every window at once. Track and region colours stay as the project sets them.")
                .font(.system(size: 11)).foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Color Palette")
    }

    @ViewBuilder private var cards: some View {
        // Precision Dark: the same three, drawn as that theme shows them (the palette picks its neon accent).
        let candidates: [ColorPalette] = store.theme == .precision ? PaletteID.allCases.map { ColorPalette.precision($0) }
            : store.theme == .crayon ? PaletteID.allCases.map { ColorPalette.crayonPaper($0) } : ColorPalette.all
        ForEach(candidates, id: \.id) { candidate in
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
        let rd = ColorPalette.make(.red)
        if rd.canvasRGB != PaletteRGB(hex: 0x140C0D) || rd.accentRGB != PaletteRGB(hex: 0xFF7272) { f.append("Palette: Red tokens differ from the spec") }
        if PaletteID.resolve("red") != .red || PaletteID.allCases.last != .red { f.append("Palette: Red must be a choice (last in the picker) and round-trip") }
        if PaletteID.resolve(nil) != .studioBlack || PaletteID.resolve("sepia") != .studioBlack { f.append("Palette: an unknown or missing ID must fall back to Studio Black") }
        if PaletteID.resolve("graphite") != .graphite { f.append("Palette: stable IDs must round-trip") }
        for p in ColorPalette.all {
            for (name, s) in [("canvas", p.canvasRGB), ("panel", p.panelRGB), ("popover", p.popoverRGB), ("control", p.controlRGB), ("well", p.wellRGB)] {
                if PaletteRGB.contrast(p.textPrimaryRGB, s) < 7 { f.append("Palette \(p.id.name): primary text below 7:1 on \(name)") }
                // Secondary text is for surfaces, not key caps: 4.5:1 there, 3:1 on controls.
                let minimum = name == "control" ? 3.0 : 4.5
                if PaletteRGB.contrast(p.textSecondaryRGB, s) < minimum { f.append("Palette \(p.id.name): secondary text below \(minimum):1 on \(name)") }
            }
            if PaletteRGB.contrast(p.accentInkRGB, p.accentRGB) < 7 { f.append("Palette \(p.id.name): accent ink below 7:1 on accent") }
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
        // The Spatial tones: Grey and White are light shells with dark text that passes the
        // same contrast rules; Dark is the palette itself.
        if AltTone.resolve(nil) != .dark || AltTone.resolve("sepia") != .dark || AltTone.resolve("white") != .white { f.append("Palette: an unknown tone must fall back to Dark") }
        for id in PaletteID.allCases {
            if ColorPalette.make(id, tone: .dark) != ColorPalette.make(id) { f.append("Palette: the Dark tone must be the palette itself") }
            if !ColorPalette.make(id, tone: .white).isLight || !ColorPalette.make(id, tone: .grey).isLight { f.append("Palette: White and Grey must be light") }
            if ColorPalette.make(id, tone: .dark).isLight { f.append("Palette: Dark must be dark") }
            for tone in [AltTone.grey, .white] {
                let p = ColorPalette.make(id, tone: tone)
                let label = "\(id.name) \(tone.name)"
                for (name, s) in [("canvas", p.canvasRGB), ("panel", p.panelRGB), ("popover", p.popoverRGB), ("control", p.controlRGB), ("well", p.wellRGB)] {
                    if PaletteRGB.contrast(p.textPrimaryRGB, s) < 7 { f.append("Palette \(label): primary text below 7:1 on \(name)") }
                    if PaletteRGB.contrast(p.textSecondaryRGB, s) < 4.5 { f.append("Palette \(label): secondary text below 4.5:1 on \(name)") }
                }
                if PaletteRGB.contrast(p.accentInkRGB, p.accentRGB) < 4.5 { f.append("Palette \(label): accent ink below 4.5:1 on accent") }
                if PaletteRGB.contrast(p.accentRGB, p.canvasRGB) < 3 { f.append("Palette \(label): accent below 3:1 on canvas (focus ring)") }
                if !(p.textPrimaryRGB.luminance < p.canvasRGB.luminance) { f.append("Palette \(label): text must be darker than the canvas") }
            }
        }
        if !(ColorPalette.make(.studioBlack, tone: .grey).canvasRGB.luminance < ColorPalette.make(.studioBlack, tone: .white).canvasRGB.luminance) { f.append("Palette: Grey must be darker than White") }
        // Spatial glass over the worst thing behind it (pure white, pure black; nothing blurs):
        // a floating window's body, then the pane (bar, plate) or key drawn on it. Text sits on
        // panes and keys, never on the bare window, so these are the stacks to hold readable.
        for id in PaletteID.allCases {
            for tone in AltTone.allCases {
                let p = ColorPalette.spatialPalette(id, tone: tone)
                let label = "\(id.name) \(tone.name) Spatial"
                for behind in [PaletteRGB(r: 1, g: 1, b: 1), PaletteRGB(r: 0, g: 0, b: 0)] {
                    let window = behind.mixed(with: SpatialLook.smokeRGB(p), SpatialLook.windowOpacity(p))
                    let pane = window.mixed(with: p.panelRGB, SpatialLook.paneOpacity(p))
                    let key = window.mixed(with: p.controlRGB, SpatialLook.paneOpacity(p))
                    if PaletteRGB.contrast(p.textSecondaryRGB, pane) < 4.5 { f.append("Palette \(label): secondary text below 4.5:1 on a pane over a window") }
                    if PaletteRGB.contrast(p.textPrimaryRGB, pane) < 7 { f.append("Palette \(label): primary text below 7:1 on a pane over a window") }
                    if PaletteRGB.contrast(p.textPrimaryRGB, key) < 4.5 { f.append("Palette \(label): primary text below 4.5:1 on a key over a window") }
                }
            }
        }
        // Menus and context menus (2026-12-22, UI/DAWMenu.swift): frosted glass in every theme, row
        // text straight on the frost, a lit plate under the pointer. Over pure white, pure black and
        // a red clip, nothing blurring: primary text 7:1, secondary 4.5:1, text on the lit plate 4.5:1.
        for id in PaletteID.allCases {
            var shells: [(String, ColorPalette)] = [("\(id.name) Precision Dark", ColorPalette.precision(id))]
            for tone in AltTone.allCases {
                let glass = ColorPalette.spatialPalette(id, tone: tone)
                shells.append(("\(id.name) \(tone.name) Spatial", glass))
            }
            for (label, p) in shells {
                for behind in [PaletteRGB(r: 1, g: 1, b: 1), PaletteRGB(r: 0, g: 0, b: 0), PaletteRGB(hex: 0xE0302A)] {
                    let menu = behind.mixed(with: SpatialLook.smokeRGB(p), SpatialLook.contextMenuOpacity(p))
                    let row = p.spatial ? menu.mixed(with: p.panelRGB, SpatialLook.plateOpacity(p)) : menu
                    let lit = menu.mixed(with: p.controlRGB, DAWMenuLook.litCover(p))
                    if PaletteRGB.contrast(p.textPrimaryRGB, row) < 7 { f.append("Palette \(label): primary text below 7:1 on a menu row") }
                    if PaletteRGB.contrast(p.textSecondaryRGB, row) < 4.5 { f.append("Palette \(label): secondary text below 4.5:1 on a menu row") }
                    if PaletteRGB.contrast(p.textPrimaryRGB, lit) < 4.5 { f.append("Palette \(label): primary text below 4.5:1 on a lit menu row") }
                }
            }
        }
        // Mastering modal: its lighter scrim and painted frost still keep recap text readable.
        for p in [ColorPalette.precision(.studioBlack), ColorPalette.make(.studioBlack),
                  ColorPalette.make(.graphite), ColorPalette.make(.midnightBlue), ColorPalette.make(.red),
                  ColorPalette.make(.studioBlack, tone: .grey), ColorPalette.make(.studioBlack, tone: .white)] {
            let black = PaletteRGB(hex: 0x000000), white = PaletteRGB(hex: 0xFFFFFF)
            let cover = SpatialLook.contextMenuOpacity(p)
            for behind in [white, black, PaletteRGB(hex: 0xE0302A), PaletteRGB(hex: 0x00FF00),
                           PaletteRGB(hex: 0xFFFF00), PaletteRGB(hex: 0x0000FF)] {
                let dimmed = behind.mixed(with: black, p.isLight ? 0.16 : 0.31)
                let body = dimmed.mixed(with: p.popoverRGB, cover)
                let pane = p.spatial ? body.mixed(with: p.panelRGB, SpatialLook.plateOpacity(p)) : body
                if PaletteRGB.contrast(p.textPrimaryRGB, pane) < 7
                    || PaletteRGB.contrast(p.textSecondaryRGB, pane) < 4.5 {
                    f.append("Palette \(p.id.name): mastery card text contrast")
                }
            }
        }
        // The flat workspace's panel alpha, over the uniform backdrop. Each label sits
        // on its own glass plate; evaluate actual uniform colors rather than sampling a gradient.
        for id in PaletteID.allCases {
            for tone in AltTone.allCases {
                let p = ColorPalette.spatialPalette(id, tone: tone)
                let label = "\(id.name) \(tone.name) Spatial"
                let behind = SpatialLook.backdropRGB(p).mixed(with: p.canvasRGB, SpatialLook.veilOpacity(p))
                let plate = behind.mixed(with: p.panelRGB, SpatialLook.plateOpacity(p))
                if PaletteRGB.contrast(p.textPrimaryRGB, plate) < 7 { f.append("Palette \(label): primary text below 7:1 on a Library row") }
                if PaletteRGB.contrast(p.textSecondaryRGB, plate) < 4.5 { f.append("Palette \(label): secondary text below 4.5:1 on a Library row") }
            }
        }
        // Faces never follow the tone: `face` is always the dark palette.
        if ColorPalette.face.isLight { f.append("Palette: plug-in faces must always read the dark palette") }
        // Precision Dark: its own charcoal in every tone, surfaces #121212 … #1E1E1E, a neon
        // accent per palette, readable text, light hairlines.
        for id in PaletteID.allCases {
            let p = ColorPalette.precision(id)
            for tone in AltTone.allCases where ColorPalette.shell(id, tone: tone, theme: .precision) != p {
                f.append("Palette: Precision Dark must ignore the \(tone.name) tone")
            }
            var glass = ColorPalette.make(id, tone: .white); glass.spatial = true
            if ColorPalette.shell(id, tone: .white, theme: .spatial) != glass { f.append("Palette: Spatial must keep the tone and draw glass") }
            if p.isLight || !p.hud { f.append("Palette: Precision Dark \(id.name) must be dark with hairline edges") }
            for (name, s) in [("canvas", p.canvasRGB), ("panel", p.panelRGB), ("popover", p.popoverRGB), ("control", p.controlRGB)] {
                if s.luminance < PaletteRGB(hex: 0x121212).luminance - 1e-9 || s.luminance > PaletteRGB(hex: 0x1E1E1E).luminance + 1e-9 {
                    f.append("Palette: Precision Dark \(name) must sit between #121212 and #1E1E1E")
                }
            }
            for (name, s) in [("canvas", p.canvasRGB), ("panel", p.panelRGB), ("popover", p.popoverRGB), ("control", p.controlRGB), ("well", p.wellRGB)] {
                if PaletteRGB.contrast(p.textPrimaryRGB, s) < 7 { f.append("Palette: Precision Dark primary text below 7:1 on \(name)") }
                if PaletteRGB.contrast(p.textSecondaryRGB, s) < 4.5 { f.append("Palette: Precision Dark secondary text below 4.5:1 on \(name)") }
            }
            if PaletteRGB.contrast(p.accentInkRGB, p.accentRGB) < 7 { f.append("Palette: Precision Dark \(id.name) accent ink below 7:1") }
            if PaletteRGB.contrast(p.accentRGB, p.canvasRGB) < 7 { f.append("Palette: Precision Dark \(id.name) accent must pop (7:1 on the canvas)") }
        }
        // Crayon remains a paper tone regardless of the previous Spatial colour, and the
        // texture's bounded pigment is safe behind the semantic graphite ink.
        for id in PaletteID.allCases {
            let paper = ColorPalette.crayonPaper(id)
            if !paper.crayon || !paper.isLight || paper.spatial || paper.hud {
                f.append("Palette: Crayon must be its own light paper scheme")
            }
            for tone in AltTone.allCases where ColorPalette.shell(id, tone: tone, theme: .crayon) != paper {
                f.append("Palette: Crayon must ignore Spatial's \(tone.name) tone")
            }
            let brown = PaletteRGB(hex: 0xA52A2A)
            for base in [paper.canvasRGB, paper.panelRGB, paper.popoverRGB, paper.controlRGB, paper.wellRGB] {
                let darkestTooth = base.mixed(with: brown, 0.16)
                if PaletteRGB.contrast(paper.textPrimaryRGB, darkestTooth) < 4.5 || PaletteRGB.contrast(paper.textSecondaryRGB, darkestTooth) < 4.5 {
                    f.append("Palette: Crayon graphite text must remain readable over grain")
                }
            }
            if PaletteRGB.contrast(paper.accentInkRGB, paper.accentRGB) < 4.5 {
                f.append("Palette: Crayon accent labels must remain readable")
            }
        }
        return f
    }
}
