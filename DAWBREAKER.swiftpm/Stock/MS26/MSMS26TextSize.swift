// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import SwiftUI

// MARK: - Text size (Settings > Text size)
//
// The setting makes the synth's lettering bigger or smaller:
//
//   The faceplate's names  the section names (OSCILLATOR A, MIXER, FILTER ...) and the names of
//                          the knobs, switches and jacks. At 100% the approved art is shown just
//                          as it is. At any other size the art is shown with only those names
//                          painted out (tools/plate_lettering.py) and the app letters them
//                          (MS26FaceplateArt), each where it is printed, in the plate's own ink.
//                          A name grows only into free plate: it never runs into the next name.
//                          Dial numbers, switch positions and every control stay as printed.
//   The keys and displays  A B FX, KEYBOARD, MIDI LEARN, HOST SYNC, ?, the top bar's small lines
//                          (BANK, CPU, VOICES) and the HELP cards, each inside its own key or
//                          well: a legend that would outgrow its key shrinks back to fit.
//
// Above 100%, touching a control also shows its name and value in big letters over the top bar
// (MS26ControlCaption).

enum MS26TextSize {
    static let storageKey = "MS26.TextSize.v1"
    static let standard = 1.0
    static let range: ClosedRange<Double> = 0.75...1.75
    static let step = 0.05

    /// The setting as a font multiplier, kept in range (an old or hand-edited value can't break
    /// the lettering).
    static func scale(_ stored: Double) -> CGFloat {
        CGFloat(min(max(stored, range.lowerBound), range.upperBound))
    }

    static func percentText(_ stored: Double) -> String {
        "\(Int((scale(stored) * 100).rounded()))%"
    }

    /// At exactly 100% the faceplate is the approved art, untouched.
    static func isStandard(_ stored: Double) -> Bool {
        abs(scale(stored) - 1) < 0.001
    }

    /// Big control captions come on above 100%.
    static func showsCaptions(_ stored: Double) -> Bool {
        scale(stored) > 1.001
    }
}

/// The name and value of the control being touched, in big letters over the top bar's preset
/// display (which shows the same thing in its small matrix letters). Only above 100%. It takes
/// no touches and goes when the display goes back to the preset name.
struct MS26ControlCaption: View {
    @ObservedObject var readout: MS26Readout
    @AppStorage(MS26TextSize.storageKey) private var textSize = MS26TextSize.standard

    var body: some View {
        ZStack {
            if MS26TextSize.showsCaptions(textSize), let text = readout.text {
                MS26CaptionPlate(text: text, scale: MS26TextSize.scale(textSize))
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: readout.text == nil)
        .allowsHitTesting(false)
        .accessibilityHidden(true)   // VoiceOver already reads each control's name and value
    }
}

/// The caption's plate: cream letters on the dark plate with the HELP card's brass edge.
struct MS26CaptionPlate: View {
    let text: String
    let scale: CGFloat

    var body: some View {
        Text(text)
            .font(.custom("AvenirNextCondensed-DemiBold", size: 26 * scale))
            .tracking(1)
            .foregroundStyle(MS26Palette.cream)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(red: 0.030, green: 0.028, blue: 0.025).opacity(0.97)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(MS26Palette.panelEdge, lineWidth: 1.4))
            .shadow(color: .black.opacity(0.7), radius: 8, y: 3)
    }
}

// MARK: - The faceplate's names

/// The faceplate art, 1536 x 720, in the finish picked in Settings: the approved art at 100%, or
/// the art with its names painted out and lettered by the app at the chosen size.
struct MS26FaceplateArt: View {
    @AppStorage(MS26Faceplate.storageKey) private var faceplate = MS26Faceplate.original
    @AppStorage(MS26TextSize.storageKey) private var textSize = MS26TextSize.standard

    var body: some View {
        if MS26TextSize.isStandard(textSize) {
            art(faceplate.topArt)
        } else {
            ZStack(alignment: .topLeading) {
                art(faceplate.unletteredTopArt)
                MS26PlateLetteringLayer(ink: faceplate.legend, scale: MS26TextSize.scale(textSize))
            }
            .frame(width: 1536, height: 720, alignment: .topLeading)
        }
    }

    private func art(_ name: String) -> some View {
        Image(name)
            .resizable()
            .interpolation(.high)
            .frame(width: 1536, height: 720)
            .allowsHitTesting(false)
    }
}

/// Where the faceplate prints each name (MS26PlateLettering.json, made by
/// tools/plate_lettering.py from the Original's art): its center and printed width in art
/// points, and its role, which sets the letter size.
struct MS26PlateLettering: Decodable {
    struct Label: Decodable {
        let text: String
        let role: String
        let x: CGFloat
        let y: CGFloat
        let width: CGFloat
    }

    let sizes: [String: CGFloat]
    let labels: [Label]

    static let shared: MS26PlateLettering = {
        guard let url = MS26Resources.plateLetteringURL,
              let data = try? Data(contentsOf: url),
              let table = try? JSONDecoder().decode(MS26PlateLettering.self, from: data) else {
            return MS26PlateLettering(sizes: [:], labels: [])
        }
        return table
    }()

    /// The section names start where they are printed and grow to the right, up to the end of
    /// their panel's title line (in art points from the name's left edge).
    static let sectionRoom: [String: CGFloat] = [
        "OSCILLATOR A": 300, "OSCILLATOR B": 300, "MIXER": 340, "FILTER": 340,
        "MODULATION": 140, "ENV 1  (AMP)": 175, "ENV 2  (MOD)": 175,
        "FOLLOW / INPUT": 140, "PATCH ROUTER": 380,
    ]

    /// How wide a name may get without running into the next name on its row: each takes at most
    /// half the distance to its neighbour on either side, so two neighbours growing together
    /// still keep a little plate between them.
    func room(for index: Int) -> CGFloat {
        let label = labels[index]
        if label.role == "section" {
            return Self.sectionRoom[label.text] ?? label.width * 2
        }
        var room = label.width * 2
        for (other, neighbour) in labels.enumerated() where other != index {
            guard abs(neighbour.y - label.y) < 14 else { continue }
            room = min(room, abs(neighbour.x - label.x) - 6)
        }
        return max(label.width, room)
    }
}

/// The faceplate's names, lettered by the app in the plate's ink at `scale` times their printed
/// size. Drawn once into one Canvas: it changes only with the text size or the faceplate.
struct MS26PlateLetteringLayer: View {
    let ink: Color
    let scale: CGFloat

    var body: some View {
        let table = MS26PlateLettering.shared
        Canvas { context, _ in
            for (index, label) in table.labels.enumerated() {
                // A two-line name (the patch router's HP / CUTOFF ...) is drawn line by line,
                // each centered, at the size that lets its longest line fit.
                let lines = label.text.components(separatedBy: "\n")
                let room = table.room(for: index)
                var size = (table.sizes[label.role] ?? 14) * scale
                var widest: CGFloat = 0
                for line in lines {
                    let measured = context.resolve(lettering(line, size: size)).measure(in: CGSize(width: 2000, height: 200))
                    widest = max(widest, measured.width)
                }
                if widest > room {
                    // Bigger than the plate has room for: as big as fits.
                    size *= room / widest
                }
                let lineHeight = size * 0.95
                for (row, line) in lines.enumerated() {
                    let resolved = context.resolve(lettering(line, size: size))
                    let y = label.y + (CGFloat(row) - CGFloat(lines.count - 1) / 2) * lineHeight
                    if label.role == "section" {
                        // Section names keep their printed left edge.
                        context.draw(resolved, at: CGPoint(x: label.x - label.width / 2, y: y), anchor: .leading)
                    } else {
                        context.draw(resolved, at: CGPoint(x: label.x, y: y), anchor: .center)
                    }
                }
            }
        }
        .frame(width: 1536, height: 720)
        .allowsHitTesting(false)
        .accessibilityHidden(true)   // each control already reads its own name
    }

    /// The printed style: Avenir Next Condensed capitals, lightly spaced. A name's (AMP) / (MOD)
    /// is printed smaller, as on the plate.
    private func lettering(_ line: String, size: CGFloat) -> Text {
        let font = Font.custom("AvenirNextCondensed-DemiBold", size: size)
        var main = line
        var aside = ""
        if let open = line.firstIndex(of: "(") {
            main = String(line[..<open])
            aside = String(line[open...])
        }
        var text = Text(main).font(font).tracking(size * 0.06)
        if !aside.isEmpty {
            text = text + Text(aside).font(.custom("AvenirNextCondensed-Medium", size: size * 0.8)).tracking(size * 0.05)
        }
        return text.foregroundColor(ink)
    }
}

// MARK: - Settings section

extension MS26TextSize {
    /// What Settings > Text size does, shown under its fader.
    static let helpText = "Makes the synth's lettering bigger or smaller: the section names and the names of the knobs, switches and jacks on the faceplate, the key legends, the top bar and the HELP cards. Every control stays where it is, and a name only grows into free plate. At 100% the faceplate is exactly the approved art. Above 100%, touching a knob, switch or key also shows its name and value in big letters over the top bar."
}

/// Settings > Text size's preview of the lettering at that size on the chosen faceplate's own
/// plate and keys (MS26SettingsPanel draws the fader above it). Drawings only (the keys are
/// RailButtonFace, not buttons): nothing in it plays a note, opens FX or starts MIDI learn.
struct MS26TextSizePreview: View {
    @AppStorage(MS26TextSize.storageKey) private var textSize = MS26TextSize.standard
    @AppStorage(MS26Faceplate.storageKey) private var faceplate = MS26Faceplate.original

    var body: some View {
        preview
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Preview of the synth's lettering at \(MS26TextSize.percentText(textSize))")
    }

    /// The preview: the keys at their real sizes, a HELP card line and the touch caption, drawn
    /// on the faceplate's plate.
    private var preview: some View {
        let scale = MS26TextSize.scale(textSize)
        return VStack(alignment: .leading, spacing: 12) {
            // A section name and a knob name, as the faceplate letters them.
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                Text("OSCILLATOR A")
                    .font(.custom("AvenirNextCondensed-DemiBold", size: 20.5 * scale))
                    .tracking(20.5 * scale * 0.06)
                Text("PWM AMOUNT")
                    .font(.custom("AvenirNextCondensed-DemiBold", size: 14 * scale))
                    .tracking(14 * scale * 0.06)
            }
            .foregroundColor(faceplate.legend)
            .lineLimit(1)
            .minimumScaleFactor(0.5)

            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                previewKey("FX", size: 21, width: 64, height: 53)
                previewKey("KEYBOARD", size: 17.5, width: 160, height: 47)
                previewKey("MIDI LEARN", size: 17.5, width: 160, height: 47, lit: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("VOICES")
                        .font(.system(size: 11 * scale, weight: .black, design: .monospaced))
                    Text("POLY")
                        .font(.system(size: 19 * scale, weight: .black, design: .monospaced))
                }
                .foregroundStyle(MS26Palette.cream)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, 10)
                .frame(width: 77, height: 58, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color(red: 0.025, green: 0.023, blue: 0.020)))
            }
            }

            Text("Touch any knob, switch, jack or button to see what it does.")
                .font(.custom("AvenirNextCondensed-Medium", size: 18 * scale))
                .foregroundStyle(MS26Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(red: 0.030, green: 0.028, blue: 0.025).opacity(0.97)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(MS26Palette.panelEdge, lineWidth: 1.4))

            if MS26TextSize.showsCaptions(textSize) {
                MS26CaptionPlate(text: "CUTOFF  2.4 kHz", scale: scale)
            } else {
                Text("Touch captions come on above 100%.")
                    .font(.caption)
                    .foregroundStyle(faceplate.legend.opacity(0.8))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Image(faceplate.plateArt)
                .resizable(capInsets: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12), resizingMode: .stretch)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .animation(.easeOut(duration: 0.12), value: textSize)
    }

    /// A key as on the rail: the faceplate's key face behind the app's legend.
    private func previewKey(_ title: String, size: CGFloat, width: CGFloat, height: CGFloat, lit: Bool = false) -> some View {
        RailButtonFace(title: title, lit: lit, size: size)
            .frame(width: width, height: height)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: faceplate == .platinum
                                            ? [Color(white: 0.93), Color(white: 0.72)]
                                            : [Color(white: 0.15), Color(white: 0.06)],
                                         startPoint: .top, endPoint: .bottom))
            )
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(faceplate == .platinum ? Color(white: 0.35) : Color.black, lineWidth: 1.2))
    }
}
