// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Shell theme (Settings › App Settings › Appearance › Theme)
//
// Two looks for the same app, picked in Settings and kept on this iPad for every project:
//
//   Precision   Precision Dark, the default (2026-12-08; first built 2026-11-11): the layout
//               from the 2026-11-04 mockups (one top bar with the transport in the middle, a
//               titled header on each window, rounded strips with segmented meters and arc VUs,
//               card lists in the Browser and Projects, cascading context menus) drawn as an
//               instrument display (UI/PrecisionShell.swift). Charcoal, obsidian and slate
//               surfaces (#121212 … #1E1E1E), flat vector keys with hairline edges and glowing lit
//               rings, knobs and VUs as glowing arcs, hairline grids, monospaced readouts, a
//               translucent HUD slot in the top bar for the value being changed, the master's live
//               analyser and vector scope in the top bar, and neon functional colours
//               (amber, cyan, magenta, emerald) on the matte greys.
//   Spatial     the same layout drawn as layered glass (UI/SpatialShell.swift): translucent
//               flat frosted panels over a uniform palette backdrop, fine even rims, and
//               solid accent values. No bevels, raised keys or directional lighting. The glass is painted (no live blur). One frosted veil over the
//               backdrop is shared by the Tracks area, its toolbar, the Library and the Fader
//               window, so they read as one surface (2026-12-08).
//
// Saved IDs from older builds: "alternate" (the soft look, 2026-11-04 … 2026-11-14), "glass"
// (2026-11-08 … 2026-11-09), "glassmorphism" (the vivid blurred Glass theme, 2026-12-08, removed
// the same day) and "classic" (the console shell, removed 2026-11-18) all open as
// Spatial, the theme that replaced them. Nothing saved (a new install) or an unknown ID opens in
// the default, Precision Dark.
//
// Every theme uses the same colour palette roles (UI/Palette.swift), so Studio Black /
// Graphite / Midnight Blue / Red recolour any of them (in Precision Dark they pick the
// accent; its surfaces are always its own, whatever the tone). The theme never touches the
// project or the engine: switching it is not an undo step and every window keeps its state. The
// plug-in 500-series faces (and anything inside `.pluginFace()`) are the same in every theme; the
// stock plug-in faces follow the shell (Spatial draws their plates, keys and knob caps in glass).
//
// How a view follows it: every app-owned view already carries `@PaletteWatch()`, which now
// re-evaluates on a theme change too; a view that draws differently in Precision Dark branches
// on `paletteWatch.hud` / `PrecisionHUD.isOn`, glass on `paletteWatch.spatial`.

/// The shell's text sizes, in every theme: six steps, and nothing a shell label shows is smaller
/// than `floor` (9 pt). New shell text picks a step. Plug-in faces, the 500-series, the LCD bar's
/// printed legends and the printed hardware legends (engraving on the strips and dials) keep
/// their own lettering. tools/typescale/check.sh holds the floor.
enum ShellType {
    static let floor: CGFloat = 9
    /// Captions and small labels · secondary text · body and list rows · keys and values ·
    /// window and section titles · page headings.
    static let caption: CGFloat = 9, small: CGFloat = 11, body: CGFloat = 13, control: CGFloat = 15,
               title: CGFloat = 17, heading: CGFloat = 22
    static let steps: [CGFloat] = [caption, small, body, control, title, heading]
}

enum ShellTheme: String, CaseIterable, Identifiable, Codable {
    case precision
    case spatial
    case crayon

    var id: String { rawValue }

    var name: String {
        switch self {
        case .precision: return "Precision Dark"
        case .spatial: return "Spatial"
        case .crayon: return "Crayon Session"
        }
    }

    var summary: String {
        switch self {
        case .precision: return "The default: charcoal HUD, vector rings, live analyser, neon accents."
        case .spatial: return "Flat frosted glass, refined borders, saturated accents."
        case .crayon: return "Premium paper and wax studio."
        }
    }

    /// The app-wide preference key (UserDefaults).
    static let storageKey = "DAWBREAKER.ShellTheme.v1"

    /// The theme every view reads. Written only by `PaletteStore` on the main thread.
    static var current: ShellTheme = ShellTheme.loadSaved()

    /// True while the layout is drawn with the glass kit (UI/SpatialShell.swift).
    static var isSpatial: Bool { current == .spatial }

    /// True while Precision Dark draws the Alternate layout (UI/PrecisionShell.swift).
    static var isPrecision: Bool { current == .precision }

    static var isCrayon: Bool { current == .crayon }

    /// The theme a new install starts in (2026-12-08: Precision Dark).
    static let standard: ShellTheme = .precision

    /// The soft "alternate" look was replaced by Spatial (2026-11-14), both Glass themes were
    /// the same layout in glass and Classic was removed (2026-11-18): all four saved IDs open as
    /// Spatial. A missing ID (nothing picked yet) or an unknown one (a corrupted preference) is
    /// the default, Precision Dark. A theme someone picked stays picked.
    static let legacySpatialIDs: Set<String> = ["alternate", "glass", "glassmorphism", "classic"]

    static func resolve(_ raw: String?) -> ShellTheme {
        guard let raw else { return standard }
        if let t = ShellTheme(rawValue: raw) { return t }
        return legacySpatialIDs.contains(raw) ? .spatial : standard
    }

    static func loadSaved(_ defaults: UserDefaults = .standard) -> ShellTheme {
        let desired = resolve(defaults.string(forKey: storageKey))
        return allowed(desired, canUseCrayon: CrayonThemeAccess.shared.canUseCrayon)
    }

    /// A saved selection is only intent, not a purchase receipt.
    static func allowed(_ desired: ShellTheme, canUseCrayon: Bool) -> ShellTheme {
        desired == .crayon && !canUseCrayon ? standard : desired
    }
}

// MARK: - Settings › Appearance › Theme

/// Three named cards, each a miniature of the shell in that theme, drawn in the current palette.
struct ShellThemePicker: View {
    @ObservedObject private var store = PaletteStore.shared
    @FocusState private var focused: ShellTheme?
    @Environment(\.compactSettingsRows) private var compact
    @ObservedObject private var crayonAccess = CrayonThemeAccess.shared
    @State private var showCrayonPaywall = false

    var body: some View {
        let p = store.palette
        VStack(alignment: .leading, spacing: 8) {
            Text("Theme").font(.system(size: 15, weight: .semibold)).foregroundStyle(p.textPrimary)
            if compact {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 10)], spacing: 10) { cards(p) }
            } else {
                HStack(alignment: .top, spacing: 10) { cards(p) }
                    .fixedSize(horizontal: false, vertical: true)
            }
            if crayonAccess.isPreview || !crayonAccess.isEntitled {
                Button { showCrayonPaywall = true } label: {
                    Label("Crayon Session Purchases", systemImage: "lock.open")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.accent)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Text("Changes the look of every window. Crayon Session also redraws stock plug-ins except MS26. Your project and the colour palette stay as they are.")
                .font(.system(size: 11)).foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            // Precision Dark always draws its own surfaces: no tone to pick.
            switch store.theme {
            case .precision:
                Text("Precision Dark always draws charcoal, obsidian and slate (#121212 to #1E1E1E). The Color Palette below picks its neon accent.")
                    .font(.system(size: 11)).foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            case .spatial:
                AltTonePicker()
                    .padding(.top, 6)
            case .crayon:
                Text("Crayon Session uses warm paper and saturated wax pigments. The Color Palette below picks the accent.")
                    .font(.system(size: 11)).foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Theme")
        .sheet(isPresented: $showCrayonPaywall) {
            CrayonThemePaywall(onUnlock: {
                store.selectTheme(.crayon)
                showCrayonPaywall = false
            })
        }
    }

    private func cards(_ p: ColorPalette) -> some View {
        ForEach(ShellTheme.allCases) { t in
            let locked = t == .crayon && !crayonAccess.canUseCrayon
            ShellThemeCard(theme: t, selected: store.theme == t, palette: p,
                           preview: ColorPalette.shell(store.paletteID, tone: store.altTone, theme: t),
                           locked: locked) {
                if locked { showCrayonPaywall = true }
                else { store.selectTheme(t) }
            }
            .focused($focused, equals: t)
            .paletteFocusRing(focused == t, corner: 8)
        }
    }
}

// MARK: - Settings › Appearance › Colors

/// Dark, Grey or White for the shell in Spatial: three cards, each the current theme's
/// miniature in that tone (with the selected palette's accent). Picking one keeps the theme.
struct AltTonePicker: View {
    @ObservedObject private var store = PaletteStore.shared
    @FocusState private var focused: AltTone?

    var body: some View {
        let p = store.palette
        VStack(alignment: .leading, spacing: 8) {
            Text("Colors").font(.system(size: 15, weight: .semibold)).foregroundStyle(p.textPrimary)
            HStack(alignment: .top, spacing: 10) {
                ForEach(AltTone.allCases) { t in
                    AltToneCard(tone: t, theme: store.theme, selected: store.altTone == t,
                                preview: ColorPalette.make(store.paletteID, tone: t), palette: p) {
                        store.selectTone(t)
                    }
                    .focused($focused, equals: t)
                    .paletteFocusRing(focused == t, corner: 8)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Text("Grey and White draw the shell with dark text. Plug-in faces and 500-series units stay as they are; meters, track colours and Record red do not change.")
                .font(.system(size: 11)).foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Colors")
    }
}

private struct AltToneCard: View {
    let tone: AltTone
    /// The theme the miniature is drawn in (the one in use).
    let theme: ShellTheme
    let selected: Bool
    /// The tone itself, drawn in the miniature.
    let preview: ColorPalette
    /// The palette the card is drawn in (the active one).
    let palette: ColorPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                ShellThemeMiniature(theme: theme, palette: preview)
                    .frame(maxWidth: .infinity)
                    .frame(height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(palette.divider, lineWidth: 1))
                HStack(spacing: 6) {
                    Text(tone.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.textPrimary).lineLimit(1)
                    Spacer(minLength: 0)
                    PickerCardCheck(selected: selected, palette: palette)
                }
                .frame(height: 24)
            }
            // Fixed height (8 + 72 + 6 + 24 + 8): the outline always matches the content.
            .pickerCard(selected: selected, palette: palette, height: 118)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(tone.name) colors")
        .accessibilityHint(tone.summary)
        .accessibilityAddTraits(selected ? AccessibilityTraits([.isSelected, .isButton]) : AccessibilityTraits.isButton)
    }
}

private struct ShellThemeCard: View {
    let theme: ShellTheme
    let selected: Bool
    let palette: ColorPalette
    /// The colours this theme draws in (Spatial: the current tone).
    let preview: ColorPalette
    let locked: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                ShellThemeMiniature(theme: theme, palette: preview)
                    .frame(maxWidth: .infinity)
                    .frame(height: 92)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(theme.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.textPrimary).lineLimit(1)
                        Text(theme.summary).font(.system(size: 10)).foregroundStyle(palette.textSecondary).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 0)
                    if locked {
                        Image(systemName: "lock.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.textPrimary)
                    } else { PickerCardCheck(selected: selected, palette: palette) }
                }
                .frame(height: 30)
            }
            // Fixed height (8 + 92 + 6 + 30 + 8): the outline always matches the content.
            .pickerCard(selected: selected, palette: palette, height: 144)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
        .accessibilityHint(locked ? "Premium theme. Opens purchase options." : theme.summary)
        .accessibilityAddTraits(selected ? AccessibilityTraits([.isSelected, .isButton]) : AccessibilityTraits.isButton)
    }
}

/// The tick in a Theme / Colors card's corner.
private struct PickerCardCheck: View {
    let selected: Bool
    let palette: ColorPalette
    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(selected ? palette.accent : palette.textSecondary.opacity(0.6))
    }
}

private extension View {
    /// A Theme / Colors card: fixed height (so the outline always matches the content), the
    /// panel, an accent outline when picked.
    func pickerCard(selected: Bool, palette: ColorPalette, height: CGFloat) -> some View {
        padding(8)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 8).fill(palette.panel))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? palette.accent : palette.divider, lineWidth: selected ? 2 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// A tiny shell: the top bar, a window header and three strips, in that theme's shapes.
private struct ShellThemeMiniature: View {
    let theme: ShellTheme
    let palette: ColorPalette

    var body: some View {
        let hud = theme == .precision
        let glass = theme == .spatial
        VStack(spacing: 3) {
            // Top bar
            HStack(spacing: 3) {
                Text("//").font(.system(size: 7, weight: .black)).foregroundStyle(AltShell.brandOrange)
                RoundedRectangle(cornerRadius: 1).fill(palette.textPrimary.opacity(0.85)).frame(width: 26, height: 4)
                Spacer(minLength: 2)
                ForEach(0..<3, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2).fill(i == 1 ? AltShell.playGreen : palette.control).frame(width: 9, height: 7)
                }
                RoundedRectangle(cornerRadius: 1).fill(palette.textPrimary).frame(width: 18, height: 5)
                if hud { ShellThemeTrace(color: PrecisionHUD.cyan).frame(width: 26, height: 7) }
                Spacer(minLength: 2)
            }
            .padding(.horizontal, 4)
            .frame(height: 11)
            .background(glass ? palette.panel.opacity(SpatialLook.paneOpacity(palette)) : palette.panel)
            .overlay(alignment: .bottom) { if glass { Rectangle().fill(palette.divider).frame(height: 0.5) } }
            // Window header
            HStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 1).fill(palette.textPrimary).frame(width: 16, height: 4)
                RoundedRectangle(cornerRadius: 2).fill(palette.accent).frame(width: 14, height: 6)
                RoundedRectangle(cornerRadius: 2).fill(palette.control).frame(width: 14, height: 6)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .frame(height: 9)
            // Strips
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { i in strip(i, hud: hud, glass: glass) }
            }
            .padding(.horizontal, 4)
            .frame(maxHeight: .infinity)
        }
        .padding(.bottom, 3)
        .background(backdrop(glass: glass))
        .accessibilityHidden(true)
    }

    /// Each theme's miniature sits on its own backdrop: Spatial's navy to light blue, Precision
    /// Dark's plain canvas.
    @ViewBuilder private func backdrop(glass: Bool) -> some View {
        if theme == .crayon {
            CrayonPlate(shape: Rectangle(), fill: palette.canvas, rim: false)
        } else if glass {
            SpatialLook.backdrop(palette)
        } else {
            palette.canvas
        }
    }

    private func strip(_ i: Int, hud: Bool, glass: Bool) -> some View {
        let levels: [CGFloat] = [0.6, 0.8, 0.45]
        let colors: [Color] = [Color(red: 0.05, green: 0.51, blue: 0.95), Color(red: 0.57, green: 0.22, blue: 0.93), Color(red: 0.95, green: 0.29, blue: 0.13)]
        return VStack(spacing: 2) {
            HStack(spacing: 2) {
                Rectangle().fill(colors[i]).frame(width: 2)
                RoundedRectangle(cornerRadius: 1).fill(palette.control).frame(height: 5)
            }
            .frame(height: 6)
            HStack(alignment: .bottom, spacing: 3) {
                ZStack(alignment: .bottom) {
                    Capsule().fill(palette.well).frame(width: 2)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(palette.control)
                        .frame(width: 9, height: 5)
                        .padding(.bottom, levels[i] * 30)
                }
                // A segmented meter.
                VStack(spacing: 1) {
                    ForEach(0..<8, id: \.self) { s in
                        Rectangle().fill(ShellThemeMiniature.segment(7 - s, hud: hud).opacity(CGFloat(7 - s) / 8 < levels[i] ? 1 : 0.15)).frame(width: 3, height: 2)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .padding(3)
        .frame(maxWidth: .infinity)
        .background(stripFill(glass: glass))
        .overlay(RoundedRectangle(cornerRadius: glass ? 5 : 4).strokeBorder(stripEdge(i, hud: hud, glass: glass), lineWidth: 1))
    }

    /// A strip's plate: Spatial a floating glass pane with a soft shade, Precision Dark a flat panel.
    @ViewBuilder private func stripFill(glass: Bool) -> some View {
        if glass {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(palette.panel.opacity(SpatialLook.paneOpacity(palette)))
        } else {
            RoundedRectangle(cornerRadius: 4).fill(palette.panel)
        }
    }

    private func stripEdge(_ i: Int, hud: Bool, glass: Bool) -> AnyShapeStyle {
        if i == 1 { return AnyShapeStyle(palette.accent) }
        if glass { return AnyShapeStyle(SpatialLook.rim(palette)) }
        return AnyShapeStyle(hud ? palette.divider : Color.clear)
    }

    /// A meter segment's colour in the miniature's own theme (not the one in use).
    static func segment(_ i: Int, hud: Bool) -> Color {
        let t = Double(i + 1) / 8
        if hud { return PrecisionHUD.meter(t > 0.92 ? .over : t > 0.72 ? .high : .low) }
        return AltShell.meterColor(segment: i, of: 8)
    }
}

/// The miniature's analyser trace (Precision Dark's top bar telemetry).
private struct ShellThemeTrace: View {
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            let ys: [CGFloat] = [0.7, 0.35, 0.5, 0.2, 0.45, 0.6, 0.4, 0.75, 0.85]
            var p = Path()
            for (k, y) in ys.enumerated() {
                let pt = CGPoint(x: size.width * CGFloat(k) / CGFloat(ys.count - 1), y: size.height * y)
                if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            PrecisionHUD.glow(ctx, p, color, width: 0.8)
        }
    }
}

// MARK: - Self-test

enum ShellThemeSelfTest {
    @MainActor static func failures() -> [String] {
        var f: [String] = []
        if ShellTheme.resolve(nil) != .precision || ShellTheme.resolve("vaporwave") != .precision { f.append("Theme: a new install (or an unknown ID) starts in Precision Dark, the default") }
        if ShellTheme.resolve("spatial") != .spatial { f.append("Theme: stable IDs must round-trip") }
        if ShellTheme.resolve("classic") != .spatial { f.append("Theme: a saved Classic theme (removed) must open as Spatial") }
        if ShellTheme.resolve("alternate") != .spatial { f.append("Theme: a saved Alternate (soft) theme must open as Spatial") }
        if ShellTheme.resolve("glass") != .spatial { f.append("Theme: a saved Glass theme from 2026-11 must open as Spatial") }
        if ShellTheme.allCases != [.precision, .spatial, .crayon] { f.append("Theme: picker lists Precision Dark, Spatial, Crayon Session") }
        if ShellTheme.allowed(.crayon, canUseCrayon: false) != .standard || ShellTheme.allowed(.crayon, canUseCrayon: true) != .crayon { f.append("Theme: saved Crayon needs verified access") }
        if ShellTheme.resolve("crayon") != .crayon { f.append("Theme: Crayon's ID must round-trip") }
        if ShellTheme.resolve("precision") != .precision { f.append("Theme: Precision Dark's ID must round-trip") }
        if ShellTheme.resolve("glassmorphism") != .spatial { f.append("Theme: a saved Glass theme (removed 2026-12-08) must open as Spatial") }
        // Selecting a theme saves it, publishes it and moves the token every view reads;
        // selecting it back restores everything. It never touches the palette.
        let store = PaletteStore.shared
        let before = store.theme, palette = store.paletteID
        let originalPreference = UserDefaults.standard.object(forKey: ShellTheme.storageKey)
        defer {
            // Running diagnostics must not erase a temporarily locked Crayon preference or
            // turn an absent preference into a purchase/selection.
            UserDefaults.standard.set(originalPreference, forKey: ShellTheme.storageKey)
            store.refreshCrayonAccess()
        }
        let other: ShellTheme = before == .precision ? .spatial : .precision
        store.selectTheme(other)
        if ShellTheme.current != other || store.theme != other || ShellTheme.loadSaved() != other { f.append("Theme: selecting a theme must save it and move ShellTheme.current") }
        if store.paletteID != palette { f.append("Theme: switching the theme must leave the colour palette alone") }
        store.selectTheme(before)
        if ShellTheme.current != before || ShellTheme.loadSaved() != before { f.append("Theme: selecting the old theme must restore it") }
        store.selectTheme(.spatial)
        if !ShellTheme.isSpatial || ShellTheme.isPrecision { f.append("Theme: selecting Spatial must move ShellTheme.current") }
        if !ColorPalette.current.spatial || ColorPalette.current.hud { f.append("Theme: Spatial must draw glass (and no HUD)") }
        if ColorPalette.face.spatial { f.append("Theme: plug-in faces read the plain dark palette, never glass") }
        store.selectTheme(.precision)
        if !ShellTheme.isPrecision || ShellTheme.isSpatial { f.append("Theme: selecting Precision Dark must move ShellTheme.current") }
        if ColorPalette.current.spatial { f.append("Theme: Precision Dark draws no glass") }
        if !ColorPalette.current.hud || ColorPalette.current.isLight { f.append("Theme: Precision Dark must draw its own charcoal") }
        store.selectTheme(before)
        let beforeCrayon = store.theme
        store.selectTheme(.crayon)
        if CrayonThemeAccess.shared.canUseCrayon {
            if !ColorPalette.current.crayon || !ColorPalette.current.isLight || ColorPalette.face.crayon || ShellTheme.current != .crayon { f.append("Theme: Crayon must draw paper without changing the normal face palette") }
        } else if store.theme != beforeCrayon { f.append("Theme: unentitled Crayon must remain locked") }
        store.selectTheme(before)
        // The tones: selecting one saves it and recolours the Spatial shell.
        let tone = store.altTone
        let otherTone: AltTone = tone == .white ? .grey : .white
        store.selectTheme(.spatial)
        store.selectTone(otherTone)
        if AltTone.loadSaved() != otherTone || !ColorPalette.current.isLight || ColorPalette.current.tone != otherTone { f.append("Theme: selecting Spatial \(otherTone.name) must save it and draw the light shell") }
        if ColorPalette.face.isLight { f.append("Theme: plug-in faces must stay dark in Spatial \(otherTone.name)") }
        store.selectTone(tone)
        store.selectTheme(before)
        if store.altTone != tone || ShellTheme.current != before { f.append("Theme: selecting the old tone must restore it") }
        // The Alternate bar's LCD and fit (UI/AltLCDModel.swift).
        f += AltBarFitSelfTest.failures()
        var fMinor = MusicalKey(); fMinor.root = 5; fMinor.minor = true
        if AltShell.keyName(fMinor) != "F Minor" { f.append("Theme: the key reads \"F Minor\" (got \(AltShell.keyName(fMinor)))") }
        var dDorian = MusicalKey(); dDorian.root = 2; dDorian.scaleID = "dorian"
        if AltShell.keyName(dDorian) != "D Dorian" { f.append("Theme: modes read by name (D Dorian)") }
        // Segmented meter scale: evenly spaced labels, top +6, bottom -60, monotonic.
        let marks = AltMeterScale.marks
        if AltMeterScale.fraction(6) != 1 || AltMeterScale.fraction(-60) != 0 || AltMeterScale.fraction(-120) != 0 { f.append("Theme: the meter scale must run -60 … +6") }
        for (a, b) in zip(marks, marks.dropFirst()) where !(AltMeterScale.fraction(a) > AltMeterScale.fraction(b)) {
            f.append("Theme: the meter scale must rise with level (\(a) vs \(b))")
        }
        let step = 1.0 / Double(marks.count - 1)
        if abs(AltMeterScale.fraction(0) - (1 - 2 * step)) > 1e-9 { f.append("Theme: the meter labels must be evenly spaced (0 dB is the third mark)") }
        return f
    }
}
