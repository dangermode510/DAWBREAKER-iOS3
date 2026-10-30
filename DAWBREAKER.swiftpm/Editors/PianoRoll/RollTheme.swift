// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import SwiftUI

// MARK: - The CPTP face: colours, type and the buttons, menus, switches and sliders it is built from
//
// Everything is drawn in the design's own coordinates (1448 × 1086) and scaled to the screen,
// so the layout stays exactly the approved one on every iPad and in every host window.

enum Face {
    static let width: CGFloat = 1448
    static let height: CGFloat = 1086

    static let background = Color(hex: 0x161E23)
    static let surface = Color(hex: 0x1E262C)
    static let surfaceAlt = Color(hex: 0x1A2228)
    static let rowLight = Color(hex: 0x232B31)
    static let bottom = Color(hex: 0x101A1F)
    static let ruler = Color(hex: 0x151C23)
    static let button = Color(hex: 0x252E34)
    static let buttonEdge = Color(hex: 0x33414A)
    static let well = Color(hex: 0x12181C)
    static let valueBox = Color(hex: 0x0B0E13)
    static let red = Color(hex: 0xFD323D)
    static let redDeep = Color(hex: 0x5C141A)
    static let redDark = Color(hex: 0x3A1217)
    static let redMuted = Color(hex: 0x70353E)
    static let ghost = Color(hex: 0x2C343B)
    static let beatLine = Color(hex: 0x262E35)
    static let barLine = Color(hex: 0x384148)
    static let fineLine = Color(hex: 0x20282E)
    static let playhead = Color(hex: 0xDFE4E5)
    static let keyWhite = Color(hex: 0xDCE3EB)
    static let keyBlack = Color(hex: 0x1C2328)
    static let text = Color(hex: 0xE8ECF0)
    static let textDim = Color(hex: 0x9599A1)
    static let divider = Color(hex: 0x0A0F13)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .default)
    }
    static func label(_ size: CGFloat = 13) -> Font { font(size, .semibold) }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
}

/// Places a view at a rectangle in the face's coordinates.
struct Place: ViewModifier {
    let x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat
    func body(content: Content) -> some View {
        content.frame(width: w, height: h).position(x: x + w / 2, y: y + h / 2)
    }
}

extension View {
    func at(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> some View {
        modifier(Place(x: x, y: y, w: w, h: h))
    }
}

/// Buttons press down a little, like real switches.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .brightness(configuration.isPressed ? 0.08 : 0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

enum FaceButtonStyle { case plain, outlined, filled, redOutline, dark }

struct FaceButton: View {
    var title: String
    var icon: String? = nil
    var style: FaceButtonStyle = .plain
    var active = false
    var size: CGFloat = 15
    var weight: Font.Weight = .semibold
    var iconSize: CGFloat? = nil
    var enabled = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).font(.system(size: iconSize ?? size, weight: .semibold)) }
                if !title.isEmpty { Text(title).font(Face.font(size, weight)).lineLimit(1).minimumScaleFactor(0.7) }
            }
            .foregroundColor(foreground)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 6).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(edge, lineWidth: active || style == .redOutline ? 2 : 1))
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled)
    }

    private var fill: Color {
        if active { return Face.redDeep }
        switch style {
        case .filled: return Face.red
        case .redOutline: return Face.redDark
        case .dark: return Face.well
        default: return Face.button
        }
    }
    private var edge: Color {
        if active || style == .redOutline { return Face.red }
        return style == .dark ? Face.buttonEdge.opacity(0.6) : Face.buttonEdge
    }
    private var foreground: Color { style == .filled ? .white : Face.text }
}

/// A "value ⌄" box that opens a menu.
struct DropMenu<Label: View>: View {
    var value: String
    var size: CGFloat = 15
    @ViewBuilder var items: () -> Label

    var body: some View {
        Menu {
            items()
        } label: {
            HStack(spacing: 6) {
                Text(value).font(Face.font(size)).foregroundColor(Face.text).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: size - 3, weight: .semibold)).foregroundColor(Face.textDim)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 6).fill(Face.well))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Face.buttonEdge.opacity(0.7), lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
    }
}

/// The red capsule switch.
struct FaceToggle: View {
    @Binding var isOn: Bool
    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.12)) { isOn.toggle() }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? Face.red : Face.buttonEdge)
                Circle().fill(.white).padding(3).shadow(color: .black.opacity(0.4), radius: 1, y: 1)
            }
            .frame(width: 44, height: 26)
        }
        .buttonStyle(PressStyle())
    }
}

/// A label, red slider and value box, like the EXPRESSION rows.
struct FaceSlider: View {
    var title: String
    @Binding var value: Float
    var range: ClosedRange<Float>
    var unit: String
    var onBegin: () -> Void = {}
    var onCommit: () -> Void = {}
    @State private var dragging = false

    var body: some View {
        HStack(spacing: 0) {
            Text(title).font(Face.font(15)).foregroundColor(Face.text).frame(width: 78, alignment: .leading)
            GeometryReader { g in
                let w = g.size.width
                let f = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
                ZStack(alignment: .leading) {
                    Capsule().fill(Face.buttonEdge).frame(height: 4)
                    Capsule().fill(Face.red).frame(width: max(0, f * w), height: 4)
                    Circle().fill(Face.red).frame(width: 18, height: 18)
                        .shadow(color: Face.red.opacity(0.5), radius: 3)
                        .offset(x: max(0, min(w - 18, f * w - 9)))
                }
                .frame(height: 24)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { d in
                        if !dragging { dragging = true; onBegin() }
                        let p = max(0, min(1, (d.location.x - 9) / max(1, w - 18)))
                        value = range.lowerBound + Float(p) * (range.upperBound - range.lowerBound)
                    }
                    .onEnded { _ in dragging = false; onCommit() })
            }
            .frame(height: 24)
            Text(valueText).font(Face.font(14)).foregroundColor(Face.text).lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 70, height: 38)
                .background(RoundedRectangle(cornerRadius: 6).fill(Face.valueBox))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Face.buttonEdge.opacity(0.6), lineWidth: 1))
                .padding(.leading, 10)
        }
    }

    private var valueText: String { "\(Int(value.rounded())) \(unit)" }
}

/// A number with up / down arrows (Seed, Tempo, time signature).
struct FaceStepper: View {
    var text: String
    var width: CGFloat = 80
    var size: CGFloat = 15
    var up: () -> Void
    var down: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Text(text).font(Face.font(size)).foregroundColor(Face.text).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
            VStack(spacing: 2) {
                Button(action: up) { Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold)).frame(width: 22, height: 14) }
                Button(action: down) { Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).frame(width: 22, height: 14) }
            }
            .foregroundColor(Face.textDim)
            .buttonStyle(PressStyle())
            .padding(.trailing, 4)
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 6).fill(Face.well))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Face.buttonEdge.opacity(0.7), lineWidth: 1))
    }
}

/// Small − / + pair (Transpose, Octave, zoom).
struct MinusPlus: View {
    var minus: () -> Void
    var plus: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            FaceButton(title: "", icon: "minus", size: 14, action: minus)
            FaceButton(title: "", icon: "plus", size: 14, action: plus)
        }
    }
}

struct SectionTitle: View {
    var text: String
    var body: some View {
        Text(text).font(Face.font(14, .bold)).tracking(1.2).foregroundColor(Face.textDim)
    }
}

/// A section divider line in the right panel.
struct Rule: View {
    var body: some View { Rectangle().fill(Face.divider).frame(height: 2) }
}
