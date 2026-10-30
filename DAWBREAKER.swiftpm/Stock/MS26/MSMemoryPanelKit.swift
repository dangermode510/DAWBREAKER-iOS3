// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import SwiftUI
import UIKit

// MARK: - The memory panel kit
//
// PATCH MEMORY (presets) and ROUTER MEMORY (patch-cord setups) are built from these same pieces,
// so they look and behave like one system: the same red display with ◀ ▶, the same header,
// the same left list, the same cells, the same buttons. Change a piece here and both update.
//
// Sizes are in faceplate design points (both panels are 1536 × 630 and scale with the screen).

/// Fixed sizes shared by both panels.
enum MemoryPanelMetrics {
    static let designSize = CGSize(width: 1536, height: 630)
    static let sideWidth: CGFloat = 250
    static let detailWidth: CGFloat = 380
    static let headerHeight: CGFloat = 56
    static let gridColumns = [GridItem(.adaptive(minimum: 196, maximum: 260), spacing: 8)]
    static let background = Color(red: 0.035, green: 0.032, blue: 0.029)
}

/// "PATCH MEMORY   LOADED · 2 CORDS   ● EDITED            [ X CLOSE ]"
struct MemoryPanelHeader: View {
    let title: String
    let status: String
    var warning: String?
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 18) {
            Text(title)
                .font(.system(size: 22, weight: .black, design: .monospaced))
                .foregroundStyle(MS26Palette.memoryRed)
            Text(status)
                .font(.system(size: 15, weight: .bold, design: .monospaced))
                .foregroundStyle(MS26Palette.dim)
                .lineLimit(1)
            if let warning {
                Text(warning)
                    .font(.system(size: 15, weight: .black, design: .monospaced))
                    .foregroundStyle(MS26Palette.amber)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            MSMemoryButton(title: "CLOSE", systemImage: "xmark", action: onClose)
                .frame(width: 130)
        }
        .padding(.horizontal, 18)
        .frame(height: MemoryPanelMetrics.headerHeight)
        .background(Color.black.opacity(0.6))
    }
}

/// Small grey heading in the left list ("FACTORY", "YOUR BANKS", "GROUPS").
struct MemorySectionLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .black, design: .monospaced))
            .foregroundStyle(MS26Palette.dim)
            .padding(.top, 8)
            .padding(.leading, 4)
    }
}

/// One row in the left list: icon, name, count. Red when selected.
struct MemorySideRow: View {
    let title: String
    let count: Int
    let icon: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 17, weight: .black, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                Text("\(count)")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(active ? Color.black.opacity(0.7) : MS26Palette.dim)
            }
            .foregroundStyle(active ? Color.black : MS26Palette.text)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(active ? MS26Palette.memoryRed : MS26Palette.panelRaised)
            .overlay(Rectangle().stroke(active ? MS26Palette.memoryRed : MS26Palette.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// One slot in the grid: number, tag, name, a detail line, optional ★. Tap loads it.
struct MemorySlotCell: View {
    let slot: Int
    let title: String
    let tag: String
    var detail: String?
    var secondary: String?
    let isCurrent: Bool
    let isSelected: Bool
    /// nil hides the star.
    var isFavorite: Bool?
    let onLoad: () -> Void
    var onFavorite: () -> Void = {}

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(String(format: "%03d", slot))
                        .font(.system(size: 13, weight: .black, design: .monospaced))
                        .foregroundStyle(isCurrent ? Color.black : MS26Palette.memoryRed)
                        .padding(.horizontal, 6)
                        .frame(height: 22)
                        .background(isCurrent ? MS26Palette.memoryRed : Color.black.opacity(0.55))
                    Text(tag)
                        .font(.system(size: 12, weight: .black, design: .monospaced))
                        .foregroundStyle(MS26Palette.dim)
                        .lineLimit(1)
                    Spacer(minLength: 30)
                }

                Text(title.uppercased())
                    .font(.system(size: 17, weight: .black, design: .monospaced))
                    .foregroundStyle(MS26Palette.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)

                HStack(spacing: 8) {
                    if let detail {
                        Text(detail).foregroundStyle(MS26Palette.teal)
                    }
                    if let secondary {
                        Text(secondary.uppercased())
                            .foregroundStyle(MS26Palette.dim)
                            .lineLimit(1)
                    }
                }
                .font(.system(size: 11, weight: .bold, design: .monospaced))
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
            .background(isCurrent ? MS26Palette.panelRaised : MS26Palette.panel)
            .overlay(Rectangle().stroke(isCurrent ? MS26Palette.memoryRed : (isSelected ? MS26Palette.cream.opacity(0.7) : MS26Palette.line),
                                        lineWidth: isCurrent ? 2 : 1))
            .contentShape(Rectangle())
            .onTapGesture(perform: onLoad)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title), \(tag)")
            .accessibilityHint("Loads immediately")
            .accessibilityAddTraits(isCurrent ? [.isSelected, .isButton] : [.isButton])

            if let isFavorite {
                Button(action: onFavorite) {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(isFavorite ? MS26Palette.memoryRed : MS26Palette.dim)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFavorite ? "Remove favorite" : "Add favorite")
            }
        }
    }
}

/// The square-cornered hardware button used everywhere in both panels.
struct MSMemoryButton: View {
    let title: String
    var systemImage: String?
    var enabled = true
    var highlighted = false
    var destructive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 14, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 15, weight: .black, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(highlighted ? MS26Palette.memoryRed.opacity(0.18) : MS26Palette.panelRaised)
            .overlay(Rectangle().stroke(highlighted ? MS26Palette.memoryRed : MS26Palette.line, lineWidth: highlighted ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.38)
    }

    private var foreground: Color {
        if destructive { return MS26Palette.memoryRed }
        return highlighted ? MS26Palette.memoryRed : MS26Palette.text
    }
}

/// ◀ [ red matrix display ] ▶ — the same control as the preset display on the top bar.
/// ◀ ▶ step through the list; tapping the display opens or closes the memory panel.
struct MemoryDisplayStrip: View {
    /// Small red line on top, for example "ROUTER  >  FILTER".
    let topLine: String
    /// The big dot-matrix line, for example "RTR 01   FILTER SWEEP".
    let matrixText: String
    var isOpen = false
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onTap: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            arrow("chevron.left", label: "Previous", action: onPrevious)

            Button(action: onTap) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(red: 0.018, green: 0.017, blue: 0.015))
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(isOpen ? MS26Palette.memoryRed.opacity(0.8) : Color(white: 0.28).opacity(0.6), lineWidth: isOpen ? 1.5 : 1)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(topLine)
                            .font(.system(size: 11, weight: .black, design: .monospaced))
                            .foregroundStyle(MS26Palette.memoryRed.opacity(0.96))
                            .lineLimit(1)
                        MatrixDisplayText(text: matrixText, pixelSize: 1.9, spacing: 0.75)
                    }
                    .padding(.horizontal, 14)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: 440, height: 50)
            .accessibilityLabel(matrixText)
            .accessibilityHint(isOpen ? "Closes the list" : "Opens the list")

            arrow("chevron.right", label: "Next", action: onNext)
        }
    }

    private func arrow(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .black))
                .foregroundStyle(Color(red: 0.86, green: 0.81, blue: 0.70))
                .frame(width: 38, height: 50)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(LinearGradient(colors: [Color(white: 0.13), Color(white: 0.06)], startPoint: .top, endPoint: .bottom))
                )
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.black, lineWidth: 1.2))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
