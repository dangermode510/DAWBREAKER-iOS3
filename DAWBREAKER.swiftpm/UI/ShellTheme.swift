// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Shell theme (Settings › App Settings › Appearance › Theme)
//
// Two looks for the same app, picked in Settings and kept on this iPad for every project:
//
//   Classic     the console shell as it was: LCD control bar, platinum channel strips, slim
//               dock bars, the 28 pt glyph rail at the bottom.
//   Alternate   the "alternate view" mockups (2026-11-04): the // DAWBREAKER wordmark bar
//               with flat rounded transport keys and a big position readout, a titled header
//               on each window (Tracks, Mixer, Piano Roll), rounded flat strips with
//               segmented meters and arc VUs, card lists in the Browser and Projects, a
//               Settings window with an Appearance page, and cascading context menus.
//   Glass       the Alternate layout in Apple's own glass: the bars, the Library / Inspector
//               slot and Quick Track are Liquid Glass panes (`glassEffect` on iOS 26, the
//               system's thin material before that) over a soft wallpaper drawn from the
//               palette; keys are clear glass caps with a light rim (UI/Glass.swift).
//
// Both themes use the same colour palette roles (UI/Palette.swift), so Studio Black /
// Graphite / Midnight Blue recolour either one. The theme never touches the project or the
// engine: switching it is not an undo step and every window keeps its state. The plug-in
// faces (500-series, the stock plug-ins, PRISM EQ, the gear faces) are the same in both.
//
// How a view follows it: every app-owned view already carries `@PaletteWatch()`, which now
// re-evaluates on a theme change too; a view that has an alternate look branches on
// `ShellTheme.current` (or `paletteWatch`-time reads of it) in its body.

enum ShellTheme: String, CaseIterable, Identifiable, Codable {
    case classic
    case alternate
    case glass

    var id: String { rawValue }

    var name: String {
        switch self {
        case .classic: return "Classic"
        case .alternate: return "Alternate"
        case .glass: return "Glass"
        }
    }

    var summary: String {
        switch self {
        case .classic: return "The console: LCD control bar, platinum strips, slim dock bars."
        case .alternate: return "Flat rounded panels, titled windows, segmented meters and arc VUs."
        case .glass: return "The Alternate layout in Apple's glass: clear panes and keys over a soft wallpaper."
        }
    }

    /// The app-wide preference key (UserDefaults).
    static let storageKey = "DAWBREAKER.ShellTheme.v1"

    /// The theme every view reads. Written only by `PaletteStore` on the main thread.
    static var current: ShellTheme = ShellTheme.loadSaved()

    /// True while the Alternate layout is on: the Alternate theme, and Glass (which is the
    /// Alternate layout drawn in glass). The short form views use.
    static var isAlternate: Bool { current != .classic }

    /// True while the Glass theme is on (UI/Glass.swift).
    static var isGlass: Bool { current == .glass }

    /// An unknown or missing ID (a newer build's theme, a corrupted preference) is Classic.
    static func resolve(_ raw: String?) -> ShellTheme {
        guard let raw, let t = ShellTheme(rawValue: raw) else { return .classic }
        return t
    }

    static func loadSaved(_ defaults: UserDefaults = .standard) -> ShellTheme {
        resolve(defaults.string(forKey: storageKey))
    }
}

// MARK: - Settings › Appearance › Theme

/// Two named cards, each a miniature of the shell in that theme, drawn in the current palette.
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
                                   preview: ColorPalette.resolved(store.paletteID, theme: t, tone: store.altTone)) { store.selectTheme(t) }
                        .focused($focused, equals: t)
                        .paletteFocusRing(focused == t, corner: 8)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Text("Changes the look of every window at once. Your project, the plug-in faces and the colour palette stay as they are.")
                .font(.system(size: 11)).foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            AltTonePicker()
                .padding(.top, 6)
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
            Text("Works with every theme. Grey and White draw the shell with dark text. Plug-in faces and 500-series units stay as they are; meters, track colours and Record red do not change.")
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
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(selected ? palette.accent : palette.textSecondary.opacity(0.6))
                }
                .frame(height: 24)
            }
            .padding(8)
            // Fixed height (8 + 72 + 6 + 24 + 8): the outline always matches the content.
            .frame(maxWidth: .infinity)
            .frame(height: 118)
            .background(RoundedRectangle(cornerRadius: 8).fill(palette.panel))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? palette.accent : palette.divider, lineWidth: selected ? 2 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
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
    /// The colours this theme draws in (Alternate: its current tone).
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
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(selected ? palette.accent : palette.textSecondary.opacity(0.6))
                }
                .frame(height: 30)
            }
            .padding(8)
            // Fixed height (8 + 92 + 6 + 30 + 8): the outline always matches the content.
            .frame(maxWidth: .infinity)
            .frame(height: 144)
            .background(RoundedRectangle(cornerRadius: 8).fill(palette.panel))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? palette.accent : palette.divider, lineWidth: selected ? 2 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
        .accessibilityHint(theme.summary)
        .accessibilityAddTraits(selected ? AccessibilityTraits([.isSelected, .isButton]) : AccessibilityTraits.isButton)
    }
}

/// A tiny shell: the top bar, a window header and three strips, in that theme's shapes.
private struct ShellThemeMiniature: View {
    let theme: ShellTheme
    let palette: ColorPalette

    var body: some View {
        let alt = theme != .classic
        let glass = theme == .glass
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
            .background(glass ? palette.panel.opacity(0.35) : palette.panel)
            // Window header (Alternate) or dock bar (Classic)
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
                ForEach(0..<3, id: \.self) { i in strip(i, alt: alt) }
            }
            .padding(.horizontal, 4)
            .frame(maxHeight: .infinity)
        }
        .padding(.bottom, 3)
        .background { if glass { GlassWallpaper(palette: palette) } else { palette.canvas } }
        .accessibilityHidden(true)
    }

    private func strip(_ i: Int, alt: Bool) -> some View {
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
                            Rectangle().fill(AltShell.meterColor(segment: 7 - s, of: 8).opacity(CGFloat(7 - s) / 8 < levels[i] ? 1 : 0.15)).frame(width: 3, height: 2)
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
        .background(RoundedRectangle(cornerRadius: alt ? 4 : 1).fill(theme == .glass ? palette.panel.opacity(0.35) : alt ? palette.panel : Color(red: 0.72, green: 0.73, blue: 0.75).opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: alt ? 4 : 1).strokeBorder(alt && i == 1 ? palette.accent : (theme == .glass ? Color.white.opacity(0.35) : Color.clear), lineWidth: 1))
    }
}

// MARK: - Self-test

enum ShellThemeSelfTest {
    @MainActor static func failures() -> [String] {
        var f: [String] = []
        if ShellTheme.resolve(nil) != .classic || ShellTheme.resolve("vaporwave") != .classic { f.append("Theme: an unknown or missing ID must fall back to Classic") }
        if ShellTheme.resolve("alternate") != .alternate || ShellTheme.resolve("classic") != .classic || ShellTheme.resolve("glass") != .glass { f.append("Theme: stable IDs must round-trip") }
        if ShellTheme.allCases != [.classic, .alternate, .glass] { f.append("Theme: the picker lists Classic, Alternate and Glass, in that order") }
        // Selecting a theme saves it, publishes it and moves the token every view reads;
        // selecting it back restores everything. It never touches the palette.
        let store = PaletteStore.shared
        let before = store.theme, palette = store.paletteID
        let other: ShellTheme = before == .classic ? .alternate : .classic
        store.selectTheme(other)
        if ShellTheme.current != other || store.theme != other || ShellTheme.loadSaved() != other { f.append("Theme: selecting a theme must save it and move ShellTheme.current") }
        if store.paletteID != palette { f.append("Theme: switching the theme must leave the colour palette alone") }
        store.selectTheme(before)
        if ShellTheme.current != before || ShellTheme.loadSaved() != before { f.append("Theme: selecting the old theme must restore it") }
        // Glass is the Alternate layout drawn in glass: every Alternate view branch follows it.
        store.selectTheme(.glass)
        if !ShellTheme.isGlass || !ShellTheme.isAlternate || ShellTheme.loadSaved() != .glass { f.append("Theme: Glass must save and use the Alternate layout") }
        if ColorPalette.face.isLight || store.paletteID != palette { f.append("Theme: Glass must leave the palette and plug-in faces alone") }
        store.selectTheme(.alternate)
        if ShellTheme.isGlass || !ShellTheme.isAlternate { f.append("Theme: Alternate is not Glass") }
        store.selectTheme(.classic)
        if ShellTheme.isGlass || ShellTheme.isAlternate { f.append("Theme: Classic is neither Alternate nor Glass") }
        store.selectTheme(before)
        // The tones: selecting one saves it and recolours the shell in both themes.
        let tone = store.altTone
        let otherTone: AltTone = tone == .white ? .grey : .white
        store.selectTheme(.alternate)
        store.selectTone(otherTone)
        if AltTone.loadSaved() != otherTone || !ColorPalette.current.isLight || ColorPalette.current.tone != otherTone { f.append("Theme: selecting Alternate \(otherTone.name) must save it and draw the light shell") }
        if ColorPalette.face.isLight { f.append("Theme: plug-in faces must stay dark in Alternate \(otherTone.name)") }
        store.selectTheme(.classic)
        if !ColorPalette.current.isLight || ColorPalette.current.tone != otherTone { f.append("Theme: Classic must draw the picked tone (\(otherTone.name)) too") }
        if ColorPalette.face.isLight { f.append("Theme: plug-in faces must stay dark in Classic \(otherTone.name)") }
        store.selectTone(tone)
        store.selectTheme(before)
        if store.altTone != tone || ShellTheme.current != before { f.append("Theme: selecting the old tone must restore it") }
        // The Alternate bar's readouts.
        if ShellTopBarLCD.altPosition(beats: 16, beatsPerBar: 4) != "005.1.1" { f.append("Theme: the Alternate position must read 005.1.1 at bar 5") }
        if ShellTopBarLCD.altPosition(beats: 17.75, beatsPerBar: 4) != "005.2.4" { f.append("Theme: the Alternate position must count sixteenths (005.2.4)") }
        if ShellTopBarLCD.altPosition(beats: -1, beatsPerBar: 4) != "001.1.1" { f.append("Theme: the Alternate position must never go below 001.1.1") }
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
