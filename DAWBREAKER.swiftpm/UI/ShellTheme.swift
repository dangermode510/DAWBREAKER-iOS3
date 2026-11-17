// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Shell theme (Settings › App Settings › Appearance › Theme)
//
// Three looks for the same app, picked in Settings and kept on this iPad for every project:
//
//   Classic     the console shell as it was: LCD control bar, platinum channel strips, slim
//               dock bars, the 28 pt glyph rail at the bottom.
//   Spatial     the default (2026-11-14, replacing the soft "Alternate" look): the layout
//               from the 2026-11-04 mockups (one top bar with the transport in the middle, a
//               titled header on each window, rounded strips with segmented meters and arc VUs,
//               card lists in the Browser and Projects, cascading context menus) drawn as
//               layered glass (UI/SpatialShell.swift): translucent frosted panels and keys
//               floating over a softly lit backdrop, wide soft shadows, thin light rims, lit
//               keys that lift and glow, knobs with glowing value arcs.
//   Precision   Precision Dark (2026-11-11): the same layout drawn as an instrument
//               display (UI/PrecisionShell.swift). Charcoal, obsidian and slate surfaces
//               (#121212 … #1E1E1E), flat vector keys with hairline edges and glowing lit
//               rings, knobs and VUs as glowing arcs, hairline grids, monospaced readouts, a
//               translucent HUD slot in the top bar for the value being changed, the master's live
//               analyser and vector scope in the top bar, and neon functional colours
//               (amber, cyan, magenta, emerald) on the matte greys.
//
// Saved IDs from older builds: "alternate" (the soft look, 2026-11-04 … 2026-11-14) and
// "glass" (2026-11-08 … 2026-11-09) both open as Spatial.
//
// Every theme uses the same colour palette roles (UI/Palette.swift), so Studio Black /
// Graphite / Midnight Blue recolour any of them (in Precision Dark they pick the neon accent:
// cyan, amber or emerald; its surfaces are always its own charcoal, whatever the tone). The theme never touches the project or the
// engine: switching it is not an undo step and every window keeps its state. The plug-in
// 500-series faces (and anything inside `.pluginFace()`) are the same in every theme; the stock
// plug-in faces follow the shell (Spatial draws their plates, keys and knob caps in glass).
//
// How a view follows it: every app-owned view already carries `@PaletteWatch()`, which now
// re-evaluates on a theme change too; a view that has an alternate look branches on
// `ShellTheme.current` (or `paletteWatch`-time reads of it) in its body.

/// The shell's text sizes, in every theme: six steps, and nothing a shell label shows is smaller
/// than `floor` (9 pt). New shell text picks a step. Plug-in faces, the 500-series, the LCD bar's
/// printed legends and Classic's printed hardware legends (engraving on the strips and dials)
/// keep their own lettering. tools/typescale/check.sh holds the floor.
enum ShellType {
    static let floor: CGFloat = 9
    /// Captions and small labels · secondary text · body and list rows · keys and values ·
    /// window and section titles · page headings.
    static let caption: CGFloat = 9, small: CGFloat = 11, body: CGFloat = 13, control: CGFloat = 15,
               title: CGFloat = 17, heading: CGFloat = 22
    static let steps: [CGFloat] = [caption, small, body, control, title, heading]
}

enum ShellTheme: String, CaseIterable, Identifiable, Codable {
    case classic
    case spatial
    case precision

    var id: String { rawValue }

    var name: String {
        switch self {
        case .classic: return "Classic"
        case .spatial: return "Spatial"
        case .precision: return "Precision Dark"
        }
    }

    var summary: String {
        switch self {
        case .classic: return "The console: LCD control bar, platinum strips, slim dock bars."
        case .spatial: return "The default: floating glass panels, glowing keys, a backlit LCD control bar."
        case .precision: return "Charcoal HUD, vector rings, live analyser, neon accents."
        }
    }

    /// The app-wide preference key (UserDefaults).
    static let storageKey = "DAWBREAKER.ShellTheme.v1"

    /// The theme every view reads. Written only by `PaletteStore` on the main thread.
    static var current: ShellTheme = ShellTheme.loadSaved()

    /// True while the Alternate layout is on (Spatial and Precision Dark share it: one top bar,
    /// titled windows, the shared Library / Inspector slot). The short form views use.
    static var isAlternate: Bool { current != .classic }

    /// True while Spatial draws the Alternate layout in glass (UI/SpatialShell.swift).
    static var isSpatial: Bool { current == .spatial }

    /// True while Precision Dark draws the Alternate layout (UI/PrecisionShell.swift).
    static var isPrecision: Bool { current == .precision }

    /// The theme a new install starts in (2026-11-14: Spatial; the app is designed around it).
    static let standard: ShellTheme = .spatial

    /// The soft "alternate" look was replaced by Spatial (2026-11-14) and the old Glass theme was
    /// the same layout in glass: both saved IDs open as Spatial. A missing ID (nothing picked
    /// yet) or an unknown one (a corrupted preference) is the default, Spatial. A theme someone
    /// picked stays picked.
    static func resolve(_ raw: String?) -> ShellTheme {
        if raw == "glass" || raw == "alternate" { return .spatial }
        guard let raw, let t = ShellTheme(rawValue: raw) else { return standard }
        return t
    }

    static func loadSaved(_ defaults: UserDefaults = .standard) -> ShellTheme {
        resolve(defaults.string(forKey: storageKey))
    }
}

// MARK: - Settings › Appearance › Theme

/// Three named cards, each a miniature of the shell in that theme, drawn in the current palette.
struct ShellThemePicker: View {
    @ObservedObject private var store = PaletteStore.shared
    @FocusState private var focused: ShellTheme?

    var body: some View {
        let p = store.palette
        VStack(alignment: .leading, spacing: 8) {
            Text("Theme").font(.system(size: 15, weight: .semibold)).foregroundStyle(p.textPrimary)
            HStack(alignment: .top, spacing: 10) {
                ForEach(ShellTheme.allCases) { t in
                    ShellThemeCard(theme: t, selected: store.theme == t, palette: p,
                                   preview: ColorPalette.shell(store.paletteID, tone: store.altTone, theme: t)) { store.selectTheme(t) }
                        .focused($focused, equals: t)
                        .paletteFocusRing(focused == t, corner: 8)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Text("Changes the look of every window at once. Your project, the plug-in faces and the colour palette stay as they are.")
                .font(.system(size: 11)).foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            // Precision Dark is always its own charcoal: no tone to pick.
            if store.theme == .precision {
                Text("Precision Dark always draws charcoal, obsidian and slate (#121212 to #1E1E1E). The Color Palette below picks its neon accent.")
                    .font(.system(size: 11)).foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            } else {
                AltTonePicker()
                    .padding(.top, 6)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Theme")
    }
}

// MARK: - Settings › Appearance › Colors

/// Dark, Grey or White for the shell, in either theme: three cards, each the current theme's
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
            Text("Works with Classic and Spatial. Grey and White draw the shell with dark text. Plug-in faces and 500-series units stay as they are; meters, track colours and Record red do not change.")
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
    /// The colours this theme draws in (Classic and Spatial: the current tone).
    let preview: ColorPalette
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
                    PickerCardCheck(selected: selected, palette: palette)
                }
                .frame(height: 30)
            }
            // Fixed height (8 + 92 + 6 + 30 + 8): the outline always matches the content.
            .pickerCard(selected: selected, palette: palette, height: 144)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
        .accessibilityHint(theme.summary)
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
        let alt = theme != .classic
        let hud = theme == .precision
        let glass = theme == .spatial
        VStack(spacing: 3) {
            // Top bar
            HStack(spacing: 3) {
                if alt {
                    Text("//").font(.system(size: 7, weight: .black)).foregroundStyle(AltShell.brandOrange)
                    RoundedRectangle(cornerRadius: 1).fill(palette.textPrimary.opacity(0.85)).frame(width: 26, height: 4)
                    Spacer(minLength: 2)
                    ForEach(0..<3, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 2).fill(i == 1 ? AltShell.playGreen : palette.control).frame(width: 9, height: 7)
                    }
                    RoundedRectangle(cornerRadius: 1).fill(palette.textPrimary).frame(width: 18, height: 5)
                    if hud { ShellThemeTrace(color: PrecisionHUD.cyan).frame(width: 26, height: 7) }
                    Spacer(minLength: 2)
                } else {
                    RoundedRectangle(cornerRadius: 1).fill(palette.control).frame(width: 22, height: 8)
                    ForEach(0..<3, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 1).fill(i == 1 ? Analog.playGreen : palette.control).frame(width: 7, height: 8)
                    }
                    RoundedRectangle(cornerRadius: 1).fill(Analog.navyGlass).frame(width: 30, height: 8)
                        .overlay(RoundedRectangle(cornerRadius: 1).fill(Analog.lcdCyan.opacity(0.8)).frame(width: 18, height: 2))
                    Spacer(minLength: 2)
                }
            }
            .padding(.horizontal, 4)
            .frame(height: 11)
            .background(glass ? palette.panel.opacity(SpatialLook.paneOpacity(palette)) : palette.panel)
            .overlay(alignment: .top) { if glass { Rectangle().fill(Color.white.opacity(palette.isLight ? 0.85 : 0.18)).frame(height: 0.5) } }
            // Window header (Spatial, Precision Dark) or dock bar (Classic)
            HStack(spacing: 3) {
                if alt {
                    RoundedRectangle(cornerRadius: 1).fill(palette.textPrimary).frame(width: 16, height: 4)
                    RoundedRectangle(cornerRadius: 2).fill(palette.accent).frame(width: 14, height: 6)
                    RoundedRectangle(cornerRadius: 2).fill(palette.control).frame(width: 14, height: 6)
                } else {
                    RoundedRectangle(cornerRadius: 0.5).fill(palette.textSecondary).frame(width: 14, height: 2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .frame(height: alt ? 9 : 5)
            .background(alt ? Color.clear : palette.control.opacity(0.6))
            // Strips
            HStack(spacing: alt ? 3 : 2) {
                ForEach(0..<3, id: \.self) { i in strip(i, alt: alt, hud: hud, glass: glass) }
            }
            .padding(.horizontal, 4)
            .frame(maxHeight: .infinity)
        }
        .padding(.bottom, 3)
        .background(backdrop(glass: glass))
        .accessibilityHidden(true)
    }

    /// Spatial's miniature sits on its softly lit backdrop; the others on the plain canvas.
    @ViewBuilder private func backdrop(glass: Bool) -> some View {
        if glass {
            ZStack {
                palette.canvas
                RadialGradient(colors: [palette.accent.opacity(palette.isLight ? 0.22 : 0.30), palette.accent.opacity(0)],
                               center: UnitPoint(x: 0.1, y: 0), startRadius: 0, endRadius: 110)
                RadialGradient(colors: [Color.white.opacity(palette.isLight ? 0.6 : 0.08), Color.white.opacity(0)],
                               center: UnitPoint(x: 0.95, y: 1), startRadius: 0, endRadius: 90)
            }
        } else {
            palette.canvas
        }
    }

    private func strip(_ i: Int, alt: Bool, hud: Bool, glass: Bool) -> some View {
        let levels: [CGFloat] = [0.6, 0.8, 0.45]
        let colors: [Color] = [Color(red: 0.42, green: 0.66, blue: 0.86), Color(red: 0.70, green: 0.55, blue: 0.95), Color(red: 0.95, green: 0.60, blue: 0.50)]
        return VStack(spacing: 2) {
            HStack(spacing: 2) {
                Rectangle().fill(colors[i]).frame(width: 2)
                RoundedRectangle(cornerRadius: 1).fill(alt ? palette.control : palette.textSecondary.opacity(0.5)).frame(height: 5)
            }
            .frame(height: 6)
            HStack(alignment: .bottom, spacing: 3) {
                ZStack(alignment: .bottom) {
                    Capsule().fill(palette.well).frame(width: 2)
                    RoundedRectangle(cornerRadius: alt ? 2 : 0.5)
                        .fill(alt ? palette.control : Hardware.ivory)
                        .frame(width: 9, height: 5)
                        .padding(.bottom, levels[i] * 30)
                }
                // Alternate: a segmented meter; Classic: one solid bar.
                VStack(spacing: alt ? 1 : 0) {
                    if alt {
                        ForEach(0..<8, id: \.self) { s in
                            Rectangle().fill(ShellThemeMiniature.segment(7 - s, hud: hud).opacity(CGFloat(7 - s) / 8 < levels[i] ? 1 : 0.15)).frame(width: 3, height: 2)
                        }
                    } else {
                        Spacer(minLength: 0)
                        Rectangle().fill(Hardware.ledGreen).frame(width: 3, height: levels[i] * 34)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .padding(3)
        .frame(maxWidth: .infinity)
        .background(stripFill(alt: alt, glass: glass))
        .overlay(RoundedRectangle(cornerRadius: glass ? 5 : (alt ? 4 : 1)).strokeBorder(stripEdge(i, alt: alt, hud: hud, glass: glass), lineWidth: 1))
    }

    /// A strip's plate: Spatial a floating glass pane with a soft shade, Precision Dark and the
    /// old layout a flat panel, Classic the platinum strip.
    @ViewBuilder private func stripFill(alt: Bool, glass: Bool) -> some View {
        if glass {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(palette.panel.opacity(SpatialLook.paneOpacity(palette))
                    .shadow(.drop(color: SpatialLook.shade(palette), radius: 4, x: 0, y: 2)))
        } else {
            RoundedRectangle(cornerRadius: alt ? 4 : 1).fill(alt ? palette.panel : Color(red: 0.72, green: 0.73, blue: 0.75).opacity(0.35))
        }
    }

    private func stripEdge(_ i: Int, alt: Bool, hud: Bool, glass: Bool) -> AnyShapeStyle {
        if alt && i == 1 { return AnyShapeStyle(palette.accent) }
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
        if ShellTheme.resolve(nil) != .spatial || ShellTheme.resolve("vaporwave") != .spatial { f.append("Theme: a new install (or an unknown ID) starts in Spatial, the default") }
        if ShellTheme.resolve("spatial") != .spatial || ShellTheme.resolve("classic") != .classic { f.append("Theme: stable IDs must round-trip") }
        if ShellTheme.resolve("alternate") != .spatial { f.append("Theme: a saved Alternate (soft) theme must open as Spatial") }
        if ShellTheme.resolve("glass") != .spatial { f.append("Theme: a saved Glass theme must open as Spatial") }
        if ShellTheme.allCases != [.classic, .spatial, .precision] { f.append("Theme: the picker lists Classic, Spatial and Precision Dark, in that order") }
        if ShellTheme.resolve("precision") != .precision { f.append("Theme: Precision Dark's ID must round-trip") }
        // Selecting a theme saves it, publishes it and moves the token every view reads;
        // selecting it back restores everything. It never touches the palette.
        let store = PaletteStore.shared
        let before = store.theme, palette = store.paletteID
        let other: ShellTheme = before == .classic ? .spatial : .classic
        store.selectTheme(other)
        if ShellTheme.current != other || store.theme != other || ShellTheme.loadSaved() != other { f.append("Theme: selecting a theme must save it and move ShellTheme.current") }
        if store.paletteID != palette { f.append("Theme: switching the theme must leave the colour palette alone") }
        store.selectTheme(before)
        if ShellTheme.current != before || ShellTheme.loadSaved() != before { f.append("Theme: selecting the old theme must restore it") }
        store.selectTheme(.spatial)
        if !ShellTheme.isAlternate || !ShellTheme.isSpatial { f.append("Theme: Spatial uses the Alternate layout") }
        if !ColorPalette.current.spatial || ColorPalette.current.hud { f.append("Theme: Spatial must draw glass (and no HUD)") }
        if ColorPalette.face.spatial { f.append("Theme: plug-in faces read the plain dark palette, never glass") }
        store.selectTheme(.classic)
        if ShellTheme.isAlternate || ShellTheme.isSpatial { f.append("Theme: Classic is not the Alternate layout") }
        if ColorPalette.current.spatial { f.append("Theme: Classic keeps its own soft look (no glass)") }
        store.selectTheme(.precision)
        if !ShellTheme.isAlternate || !ShellTheme.isPrecision || ShellTheme.isSpatial { f.append("Theme: Precision Dark draws the Alternate layout") }
        if ColorPalette.current.spatial { f.append("Theme: Precision Dark draws no glass") }
        if !ColorPalette.current.hud || ColorPalette.current.isLight { f.append("Theme: Precision Dark must draw its own charcoal") }
        store.selectTheme(before)
        // The tones: selecting one saves it and recolours the shell in both themes.
        let tone = store.altTone
        let otherTone: AltTone = tone == .white ? .grey : .white
        store.selectTheme(.spatial)
        store.selectTone(otherTone)
        if AltTone.loadSaved() != otherTone || !ColorPalette.current.isLight || ColorPalette.current.tone != otherTone { f.append("Theme: selecting Spatial \(otherTone.name) must save it and draw the light shell") }
        if ColorPalette.face.isLight { f.append("Theme: plug-in faces must stay dark in Spatial \(otherTone.name)") }
        store.selectTheme(.classic)
        if !ColorPalette.current.isLight || ColorPalette.current.tone != otherTone { f.append("Theme: Classic must draw the picked tone (\(otherTone.name)) too") }
        if ColorPalette.face.isLight { f.append("Theme: plug-in faces must stay dark in Classic \(otherTone.name)") }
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
