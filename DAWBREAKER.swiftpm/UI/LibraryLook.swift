// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - One look for every Library page and the Inspector
//
// Every Library page wears the Library's own look: the big title with
// ‹ back, the rounded search field, rows on the panel, and every folder or group header a
// rounded soft plate (raised, the control fill, the Alternate corner). The Inspector (the
// other page of the same slot) and Quick Track use the same plates and keys, so the slot
// looks the same whichever page is up, on the panel colour.

enum LibraryLook {
    /// The header plate's height and its gap to the list edge.
    static let headerHeight: CGFloat = 46
    static let inset: CGFloat = 12
}

/// A rounded folder / group header: a soft raised plate with an icon (or app icon), the title,
/// an optional count, and a chevron when it opens something (`open` = expanded state; `goes`
/// = it opens a page). Used by every Library page, the Inspector and the Library's root.
struct LibraryFolderHeader: View {
    @Environment(\.libraryFlat) private var flat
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
        HStack(spacing: flat ? 8 : 12) {
            if let appIcon {
                AppIconTile(image: appIcon, fallback: icon ?? "folder", tint: iconTint ?? Hardware.accent, size: flat ? 22 : 26)
            } else if let icon {
                Image(systemName: icon).font(.system(size: flat ? 14 : 16, weight: .medium))
                    .foregroundStyle(iconTint ?? paletteWatch.textPrimary).frame(width: flat ? 20 : 24)
            }
            Text(title).font(paletteWatch.crayon ? CrayonShell.lettering(flat ? 14 : 16) : .system(size: flat ? 14 : 16, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary)
                .lineLimit(flat ? nil : 1).fixedSize(horizontal: false, vertical: flat)
                .frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
                .minimumScaleFactor(flat ? 1 : 0.75)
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
        .padding(.horizontal, flat ? 8 : 14)
        .padding(.vertical, flat ? 5 : 0)
        .frame(maxWidth: .infinity)
        .frame(minHeight: flat ? 40 : height, maxHeight: flat ? nil : height)
        .background {
            if paletteWatch.crayon {
                CrayonPlate(shape: RoundedRectangle(cornerRadius: 6), fill: paletteWatch.control, strong: paletteWatch.strongEdges)
            } else if flat {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(paletteWatch.control.opacity(open == true ? 0.72 : 0.40))
            } else {
                Color.clear.neuRaised(paletteWatch.control, corner: AltShell.corner, depth: 2)
            }
        }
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
        .shellKeyPress()
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// What a Library page sits on while it slides (UI/Motion.swift): nothing, so the slot's own pane (or glass) shows through and only one pane
/// is ever drawn.
struct LibraryPageFill: View {
    var body: some View {
        Color.clear
    }
}

extension View {
    /// A Library list row: 14 pt side padding, a fixed height, `Hardware.listRow` (or
    /// `fill`) behind it and a hairline under it from the text's edge. The whole row takes touches.
    /// Spatial: the row is its own glass plate (`LibraryRowPlate`) on the see-through list, with
    /// `fill` (a selection tint) over it.
    func libraryRow(height: CGFloat, fill: Color = Hardware.listRow) -> some View {
        padding(.horizontal, 14).frame(height: height)
            .background(LibraryRowPlate(fill: fill))
            .contentShape(Rectangle())
    }

    /// A Library list row that grows with its text (lines that wrap, larger text sizes): at
    /// least `minHeight`, `vertical` padding above and below the content, otherwise as `libraryRow(height:)`.
    func libraryRow(minHeight: CGFloat, vertical: CGFloat, fill: Color = Hardware.listRow) -> some View {
        padding(.horizontal, 14).padding(.vertical, vertical).frame(minHeight: minHeight)
            .background(LibraryRowPlate(fill: fill))
            .contentShape(Rectangle())
    }
}

/// What sits behind a Library row. Spatial (2026-12-08): a rounded glass plate (the panel at
/// `SpatialLook.plateOpacity` and the glass rim; no extra light, so the text keeps its contrast) with a 2 pt gap above and below,
/// so the open folder's list is see-through between rows and its text stays readable on the thin
/// frost. Precision Dark and Reduce Transparency: `fill` and a hairline from the text's edge.
struct LibraryRowPlate: View {
    @Environment(\.libraryFlat) private var flat
    @PaletteWatch() private var paletteWatch: ColorPalette
    let fill: Color

    var body: some View {
        if paletteWatch.crayon {
            CrayonPlate(shape: RoundedRectangle(cornerRadius: 5), fill: paletteWatch.panel, rim: false, strong: paletteWatch.strongEdges)
                .overlay { RoundedRectangle(cornerRadius: 5).fill(fill.opacity(0.5)).allowsHitTesting(false) }
                .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
        } else if flat {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(fill.opacity(0.55))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Hardware.hairline.opacity(0.42)).frame(height: 1).padding(.leading, 34)
                }
        } else if paletteWatch.spatial && !paletteWatch.solidGlass {
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            shape.fill(paletteWatch.panel.opacity(SpatialLook.plateOpacity(paletteWatch)))
                .overlay { shape.fill(fill) }
                .overlay { shape.strokeBorder(SpatialLook.rim(paletteWatch), lineWidth: 1) }
                .padding(.vertical, 2).padding(.horizontal, 6)
        } else {
            fill.overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1).padding(.leading, 46) }
        }
    }
}

/// A Library item row: an icon, the name over a one-line subtitle, anything
/// `trailing` adds (a chevron, a favourite star), on a 48 pt `libraryRow`.
struct LibraryItemRow<Trailing: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let icon: String
    var tint: Color = Hardware.amberInk
    let title: String
    let subtitle: String
    /// Steps the row in under its folder (UI/LibraryAccordion.swift).
    var depth: Int = 0
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 13)).foregroundStyle(tint).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14)).foregroundStyle(Hardware.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle).font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
            trailing()
        }
        .padding(.leading, LibraryIndent.of(depth))
        .libraryRow(minHeight: 44, vertical: 5)
    }
}

extension LibraryItemRow where Trailing == EmptyView {
    init(icon: String, tint: Color = Hardware.amberInk, title: String, subtitle: String, depth: Int = 0) {
        self.init(icon: icon, tint: tint, title: title, subtitle: subtitle, depth: depth) { EmptyView() }
    }
}

/// What an empty Library page says: a big icon, a line, and how to fill it.
struct LibraryEmptyNote: View {
    @Environment(\.libraryInline) private var inline
    @PaletteWatch() private var paletteWatch: ColorPalette
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 26)).foregroundStyle(Hardware.textSecondary)
            Text(title).font(.system(size: 13)).foregroundStyle(Hardware.textPrimary)
            Text(detail).font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, inline ? 10 : 0)
        .frame(maxWidth: .infinity, maxHeight: inline ? nil : .infinity)
    }
}
