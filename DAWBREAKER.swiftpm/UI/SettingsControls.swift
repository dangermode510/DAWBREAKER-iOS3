// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVKit
import CoreAudioKit
import SwiftUI
import UIKit

private struct CompactSettingsRowsKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var compactSettingsRows: Bool {
        get { self[CompactSettingsRowsKey.self] }
        set { self[CompactSettingsRowsKey.self] = newValue }
    }
}

/// Segmented tabs (App / Project, Devices / General …) drawn in the palette.
struct SettingsSegments: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let options: [String]
    let selected: String
    var width: CGFloat? = nil
    let pick: (String) -> Void
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { o in
                Button { pick(o) } label: {
                    Text(o).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(o == selected ? Hardware.accentInk : Hardware.textPrimary)
                        .frame(maxWidth: .infinity).frame(height: 34)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(o == selected ? Hardware.accent : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(o == selected ? .isSelected : [])
            }
        }
        .padding(3)
        .frame(width: width)
        .frame(maxWidth: width == nil ? 420 : nil)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Hardware.rail))
    }
}

/// A titled group of rows with an optional footer, like the screenshots.
struct SettingsSection<Content: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var header: String? = nil
    var footer: String? = nil
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let header {
                Text(header.uppercased()).font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                    .padding(.leading, 14)
                    .helpInfo(header, text: footer)
            }
            VStack(spacing: 0) { content() }
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Hardware.control))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            if let footer {
                Text(footer).font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
            }
        }
    }
}

/// One row: title on the left, the control on the right, 44 pt high, a seam under it.
struct SettingsRow<Trailing: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    var subtitle: String? = nil
    var last = false
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.compactSettingsRows) private var compact

    var body: some View {
        VStack(spacing: 0) {
            if compact {
                ViewThatFits(in: .horizontal) {
                    // Do not accept a squeezed, truncated label as a fitting row.
                    HStack(spacing: 12) {
                        label.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 8)
                        trailing().fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        label.fixedSize(horizontal: false, vertical: true)
                        ViewThatFits(in: .horizontal) {
                            trailing().fixedSize(horizontal: true, vertical: false)
                            ScrollView(.horizontal) { trailing().fixedSize(horizontal: true, vertical: false) }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .padding(.vertical, 8)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 46)
            } else {
                HStack(spacing: 12) {
                    label
                    Spacer(minLength: 8)
                    trailing()
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 46)
            }
            if !last { Rectangle().fill(Hardware.hairline.opacity(0.6)).frame(height: 1).padding(.leading, 14) }
        }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(compact ? nil : 1).minimumScaleFactor(0.8)
            if let subtitle {
                Text(subtitle).font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                    .lineLimit(compact ? nil : 2)
            }
        }
        .helpInfo(title, text: subtitle)
    }
}

/// A switch in the palette's accent.
struct SettingsSwitch: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var isOn: Bool
    var body: some View {
        Toggle("", isOn: $isOn).labelsHidden().tint(Hardware.accent)
    }
}

/// The value of a choice and a menu of the others (an app-drawn menu).
struct SettingsChoice<T: Hashable>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let options: [T]
    let selected: T
    let label: (T) -> String
    /// Shown but not pickable (e.g. 32-bit Float with AIFF, an output pair this device lacks).
    var disabled: [T] = []
    let pick: (T) -> Void
    var body: some View {
        Menu {
            ForEach(options, id: \.self) { o in
                Button { pick(o) } label: {
                    if o == selected { MenuCheckedLabel(label(o)) } else { Text(label(o)) }
                }
                .disabled(disabled.contains(o))
            }
        } label: {
            HStack(spacing: 6) {
                Text(label(selected)).font(.system(size: 15)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(Hardware.textSecondary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
    }
}

/// − value + (tap), for the table cells (note, velocity, delay, bar position…).
struct SettingsNumber: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let value: Int
    let range: ClosedRange<Int>
    var step = 1
    var width: CGFloat = 54
    var format: NumberFormat = .plain
    let set: (Int) -> Void

    enum NumberFormat {
        case plain, padded(Int), note, midiValue
        func text(_ v: Int) -> String {
            switch self {
            case .plain: return "\(v)"
            case .padded(let n): return String(format: "%0\(n)d", v)
            case .note: return AudioAnalysis.noteName(v)
            case .midiValue: return MIDIValueDisplay.current.text(v)
            }
        }
    }
    var body: some View {
        HStack(spacing: 2) {
            button("minus") { set(max(range.lowerBound, value - step)) }.disabled(value <= range.lowerBound)
            Text(format.text(value)).font(Hardware.readout(13)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: width, height: 30)
                .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.rail))
            button("plus") { set(min(range.upperBound, value + step)) }.disabled(value >= range.upperBound)
        }
    }
    private func button(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                .frame(width: 30, height: 30).background(RoundedRectangle(cornerRadius: 6).fill(Hardware.panel))
                .frame(width: 34, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A check-marked list (Automation › Never / Always / Ask).
struct SettingsCheckList<T: Hashable>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let options: [T]
    let selected: T
    let label: (T) -> String
    let pick: (T) -> Void
    var body: some View {
        ForEach(Array(options.enumerated()), id: \.offset) { i, o in
            Button { pick(o) } label: {
                SettingsRow(title: label(o), last: i == options.count - 1) {
                    Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Hardware.accent)
                        .opacity(o == selected ? 1 : 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(o == selected ? .isSelected : [])
        }
    }
}

/// A table's column headings.
struct TableHeader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let columns: [(String, CGFloat?)]
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(Array(columns.enumerated()), id: \.offset) { _, c in
                    Text(c.0).font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(width: c.1, alignment: c.1 == nil ? .leading : .center)
                        .frame(maxWidth: c.1 == nil ? .infinity : nil, alignment: .leading)
                }
            }
            .padding(.horizontal, 14).frame(height: 34)
            Rectangle().fill(Hardware.hairline.opacity(0.6)).frame(height: 1)
        }
    }
}

/// Bindings into the two stores.
extension Session {
    func projectBinding<T: Equatable>(_ kp: WritableKeyPath<ProjectSettings, T>) -> Binding<T> {
        Binding(get: { self.project.settings[keyPath: kp] }, set: { v in self.updateSettings { $0[keyPath: kp] = v } })
    }
    func appBinding<T>(_ kp: ReferenceWritableKeyPath<AppSettings, T>, devices: Bool = false) -> Binding<T> {
        Binding(get: { AppSettings.shared[keyPath: kp] }, set: { v in
            AppSettings.shared[keyPath: kp] = v
            self.appSettingsChanged(devices: devices)
        })
    }
}
