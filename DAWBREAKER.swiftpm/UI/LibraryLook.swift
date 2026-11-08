// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - One look for every Library page and the Inspector (Alternate and Glass themes)
//
// In the Alternate layout every Library page wears the Library's own look: the big title with
// ‹ back, the rounded search field, rows on the panel, and every folder or group header a
// rounded soft plate (raised, the control fill, the Alternate corner). The Inspector (the
// other page of the same slot) and Quick Track use the same plates and keys, so the slot
// looks the same whichever page is up. In Glass the plates are clear glass caps and the
// slot's background is a glass pane (UI/Glass.swift). Classic keeps its own flat look.

enum LibraryLook {
    /// The header plate's height and its gap to the list edge.
    static let headerHeight: CGFloat = 46
    static let inset: CGFloat = 12
}

/// The Library / Inspector slot's background in the Alternate layout: the panel, or a glass
/// pane in the Glass theme.
struct LibraryPaneBackground: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var body: some View {
        if ShellTheme.isGlass { GlassPane() } else { paletteWatch.panel }
    }
}

/// A rounded folder / group header: a soft raised plate with an icon (or app icon), the title,
/// an optional count, and a chevron when it opens something (`open` = expanded state; `goes`
/// = it opens a page). Used by every Library page, the Inspector and the Library's root.
struct LibraryFolderHeader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    var icon: String? = nil
    var appIcon: UIImage? = nil
    var iconTint: Color? = nil
    var count: Int? = nil
    /// Expandable: the chevron turns down when open, right when closed.
    var open: Bool? = nil
    /// Opens a folder / page: a chevron right.
    var goes = false
    var height: CGFloat = LibraryLook.headerHeight

    var body: some View {
        HStack(spacing: 12) {
            if let appIcon {
                AppIconTile(image: appIcon, fallback: icon ?? "folder", tint: iconTint ?? Hardware.accent, size: 26)
            } else if let icon {
                Image(systemName: icon).font(.system(size: 16, weight: .medium))
                    .foregroundStyle(iconTint ?? paletteWatch.textPrimary).frame(width: 24)
            }
            Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 4)
            if let count {
                Text("\(count)").font(.system(size: 13, design: .monospaced)).foregroundStyle(paletteWatch.textSecondary)
            }
            if let open {
                // Turns with the folder as it drops down / slides up (UI/Motion.swift).
                FolderChevron(open: open, color: paletteWatch.textPrimary).frame(width: 16)
            } else if goes {
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(paletteWatch.textPrimary).frame(width: 16)
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .neuRaised(paletteWatch.control, corner: AltShell.corner, depth: 2)
        .contentShape(RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(open.map { $0 ? "Expanded" : "Collapsed" } ?? "")
    }
}

/// A filter chip (ALL, a category, a bank) as a soft key: raised, pressed in and lit when picked.
struct LibraryChip: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                .foregroundStyle(selected ? paletteWatch.accentInk : paletteWatch.textPrimary)
                .padding(.horizontal, 12).frame(height: 32)
                .neuKey(on: selected, fill: paletteWatch.control, onFill: paletteWatch.accent, corner: AltShell.corner, depth: 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// What a Library page sits on while it slides (UI/Motion.swift): the rail in Classic; in the
/// Alternate layout nothing, so the slot's own pane (or glass) shows through and only one pane
/// is ever drawn.
struct LibraryPageFill: View {
    var body: some View {
        if ShellTheme.isAlternate { Color.clear } else { Hardware.rail }
    }
}
