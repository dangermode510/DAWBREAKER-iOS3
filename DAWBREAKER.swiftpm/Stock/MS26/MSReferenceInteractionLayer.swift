// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import SwiftUI
import UIKit

/// Invisible/near-invisible hit region that sits directly over the approved reference art.
/// It keeps the reference image visually intact while giving every pictured hardware button
/// a reliable SwiftUI control with clear press feedback.
struct ReferenceHotspotButton: View {
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Rectangle()
                .fill(Color.white.opacity(0.001))
                .contentShape(Rectangle())
        }
        .buttonStyle(ReferenceHotspotButtonStyle())
        .accessibilityLabel(accessibilityLabel)
    }
}

struct ReferenceHotspotButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(configuration.isPressed ? MS26Palette.memoryRed.opacity(0.90) : Color.clear, lineWidth: 1.5)
            )
            .background(configuration.isPressed ? Color.white.opacity(0.06) : Color.clear)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
    }
}

/// The synth's keyboard: OCTAVE buttons on a key slip, PITCH and MOD wheels, and 37 straight
/// keys from C to C (MS26KeybedGeometry). Drawn, not a picture, so the keys are exactly where
/// the touch surface plays them at any size. The keyboard is 1536 points wide (the faceplate's
/// width) and `height` points tall: the main screen gives it whatever height fills the iPad.
///
/// It does not watch the engine. Only the keys (MS26KeysFace) watch the sounding notes, so a
/// note redraws one Canvas and nothing else; the case, wheels and OCTAVE strip never redraw for
/// notes. One multi-touch surface plays the keys (MS26KeybedTouchSurface): slide for runs,
/// several fingers for chords, strike nearer the front edge to play louder.
struct MS26Keybed: View {
    let engine: AudioEngineHost
    let notes: MS26ActiveNotes
    /// The lowest key, shared by every keyboard on screen (main screen and Patch Router page).
    @Binding var baseNote: Int
    let height: CGFloat
    var enabled = true

    /// The key slip along the top, holding the OCTAVE buttons.
    static let slipHeight: CGFloat = 44
    /// The height that gives the keys the same length as the 0.7.8 keyboard art.
    static let standardHeight: CGFloat = 254
    static let keysX: CGFloat = 160
    static let keysWidth: CGFloat = 1368
    static let wheelCenters: [CGFloat] = [56, 108]
    static let wheelWidth: CGFloat = 36
    /// Debug pictures only: offscreen drawing can't show a UIKit view, so leave the touch
    /// surface out (it is invisible anyway).
    static var drawingOffscreen = false

    var body: some View {
        let geometry = MS26KeybedGeometry(baseNote: baseNote)
        let keysTop = Self.slipHeight + 2
        let keysHeight = max(60, height - keysTop - 8)
        let wheelTop = Self.slipHeight + 20
        let wheelHeight = max(40, height - wheelTop - 44)
        ZStack(alignment: .topLeading) {
            MS26KeybedCase(height: height, wheelTop: wheelTop, wheelHeight: wheelHeight)
                .allowsHitTesting(false)

            MS26OctaveStrip(baseNote: $baseNote)
                .frame(height: Self.slipHeight)
                .offset(x: 14)

            ReferenceWheelHitZone(engine: engine, pitch: true)
                .frame(width: Self.wheelWidth + 8, height: wheelHeight)
                .offset(x: Self.wheelCenters[0] - Self.wheelWidth / 2 - 4, y: wheelTop)
            ReferenceWheelHitZone(engine: engine, pitch: false)
                .frame(width: Self.wheelWidth + 8, height: wheelHeight)
                .offset(x: Self.wheelCenters[1] - Self.wheelWidth / 2 - 4, y: wheelTop)

            MS26KeysFace(notes: notes, geometry: geometry)
                .frame(width: Self.keysWidth, height: keysHeight)
                .offset(x: Self.keysX, y: keysTop)
                .allowsHitTesting(false)

            // One playing surface over all the keys.
            if !Self.drawingOffscreen {
            MS26KeybedTouchSurface(
                geometry: geometry,
                enabled: enabled,
                noteOn: { note, velocity in engine.noteOn(note, velocity: velocity) },
                noteOff: { note in engine.noteOff(note) }
            )
            .frame(width: Self.keysWidth, height: keysHeight)
            .offset(x: Self.keysX, y: keysTop)
            .accessibilityElement()
            .accessibilityLabel("Keyboard, \(geometry.rangeText)")
            .accessibilityHint("Touch to play. Slide across the keys to play a run.")
            }

            if !enabled {
                Rectangle()
                    .fill(Color.black.opacity(0.32))
                    .frame(width: Self.keysWidth, height: keysHeight)
                    .offset(x: Self.keysX, y: keysTop)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: 1536, height: height, alignment: .topLeading)
        .clipped()
    }
}

/// OCTAVE ◀ C3-C6 ▶ on the key slip. Each press moves the whole keyboard one octave, from
/// C1-C4 at the bottom to C6-C9 at the top.
private struct MS26OctaveStrip: View {
    @Binding var baseNote: Int
    @AppStorage(MS26Faceplate.storageKey) private var faceplate = MS26Faceplate.original

    var body: some View {
        let geometry = MS26KeybedGeometry(baseNote: baseNote)
        HStack(spacing: 8) {
            Text("OCTAVE")
                .font(.custom("AvenirNextCondensed-DemiBold", size: 17))
                .tracking(1.1)
                .foregroundColor(faceplate.legend.opacity(0.82))
                .padding(.trailing, 4)
            arrow("chevron.left", label: "Octave down", enabled: geometry.canGoDown) { step(-12) }
            ZStack {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(red: 0.018, green: 0.017, blue: 0.015))
                RoundedRectangle(cornerRadius: 3)
                    .stroke(Color(white: 0.28).opacity(0.6), lineWidth: 1)
                MatrixDisplayText(text: geometry.rangeText, pixelSize: 2.4, spacing: 0.9)
                    .frame(width: 102)
            }
            .frame(width: 124, height: 34)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Keyboard range")
            .accessibilityValue(geometry.rangeText)
            arrow("chevron.right", label: "Octave up", enabled: geometry.canGoUp) { step(12) }
        }
        .frame(maxHeight: .infinity)
    }

    private func step(_ semitones: Int) {
        let next = MS26KeybedGeometry.clampedBase(MS26KeybedGeometry.clampedBase(baseNote) + semitones)
        guard next != MS26KeybedGeometry.clampedBase(baseNote) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        baseNote = next
    }

    private func arrow(_ icon: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .black))
                .foregroundStyle(faceplate.keyLegend.opacity(enabled ? 1 : 0.3))
                .frame(width: 52, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(LinearGradient(colors: faceplate == .platinum
                                                ? [Color(white: 0.93), Color(white: 0.72)]   // Platinum's silver keys
                                                : [Color(white: 0.15), Color(white: 0.06)],
                                             startPoint: .top, endPoint: .bottom))
                )
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(faceplate == .platinum ? Color(white: 0.35) : Color.black, lineWidth: 1.2))
                .contentShape(Rectangle())
        }
        .buttonStyle(ReferenceHotspotButtonStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// The keyboard's case, key slip and the two wheels, in the faceplate's own textures (the
/// wheels are the original wheel art, chrome on Platinum). Nothing in it changes, so it never redraws.
private struct MS26KeybedCase: View {
    let height: CGFloat
    let wheelTop: CGFloat
    let wheelHeight: CGFloat
    @AppStorage(MS26Faceplate.storageKey) private var faceplate = MS26Faceplate.original

    var body: some View {
        let slip = MS26Keybed.slipHeight
        let legend = faceplate.legend
        let wheelArt = faceplate.wheelArt
        ZStack(alignment: .topLeading) {
            Color(red: 0.045, green: 0.043, blue: 0.040)
            // Key slip and wheel plate: the same worn metal as the faceplate's panels.
            Image(faceplate.plateArt)
                .resizable(capInsets: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12), resizingMode: .stretch)
                .frame(width: 1536, height: slip)
            Image(faceplate.plateArt)
                .resizable(capInsets: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12), resizingMode: .stretch)
                .frame(width: 150, height: height - slip - 10)
                .offset(x: 5, y: slip + 5)
            Canvas { context, size in
                // The bed the keys sit in.
                context.fill(Path(CGRect(x: MS26Keybed.keysX - 2, y: slip, width: MS26Keybed.keysWidth + 4, height: size.height - slip - 4)),
                             with: .color(Color(red: 0.02, green: 0.019, blue: 0.017)))
                context.fill(Path(CGRect(x: 0, y: slip - 1, width: size.width, height: 2)), with: .color(.black.opacity(0.9)))
                let wheel = context.resolve(Image(wheelArt))
                for (index, center) in MS26Keybed.wheelCenters.enumerated() {
                    let w = MS26Keybed.wheelWidth + 12
                    context.draw(wheel, in: CGRect(x: center - w / 2, y: wheelTop - 4, width: w, height: wheelHeight + 8))
                    let label = Text(index == 0 ? "PITCH" : "MOD")
                        .font(.custom("AvenirNextCondensed-DemiBold", size: 15))
                        .foregroundColor(legend.opacity(0.88))
                    context.draw(label, at: CGPoint(x: center, y: wheelTop + wheelHeight + 20))
                }
            }
        }
        .frame(width: 1536, height: height)
        .accessibilityHidden(true)
    }
}

/// The keys, in the original keyboard art's own ivory (white on Platinum) and black keys, laid out straight and
/// even. Watches only the sounding notes: every sounding note (touch, an external MIDI
/// keyboard, the sequencer, the sustain pedal) pushes its key down.
private struct MS26KeysFace: View {
    @ObservedObject var notes: MS26ActiveNotes
    let geometry: MS26KeybedGeometry
    @AppStorage(MS26Faceplate.storageKey) private var faceplate = MS26Faceplate.original

    var body: some View {
        let sounding = notes.sounding
        let keys = geometry
        let whiteKeyArt = faceplate.whiteKeyArt
        Canvas { context, size in
            let white = size.width / CGFloat(MS26KeybedGeometry.whiteCount)
            let length = size.height
            func down(_ note: Int) -> Bool { note >= 0 && note <= 127 && sounding.contains(UInt8(note)) }
            let whiteKey = context.resolve(Image(whiteKeyArt))
            let blackKey = context.resolve(Image("MS26KeyBlack"))

            for (index, note) in keys.whiteNotes.enumerated() {
                let rect = CGRect(x: CGFloat(index) * white + 0.5, y: 0, width: white - 1, height: length)
                context.draw(whiteKey, in: rect)
                if down(note) {
                    // A pressed key dips: darker towards the back, a shadow at the front edge.
                    context.fill(Path(rect),
                                 with: .linearGradient(Gradient(colors: [.black.opacity(0.34), .black.opacity(0.08)]),
                                                       startPoint: .zero, endPoint: CGPoint(x: 0, y: length)))
                    context.fill(Path(CGRect(x: rect.minX, y: rect.maxY - 8, width: rect.width, height: 8)), with: .color(.black.opacity(0.25)))
                }
            }

            // The key slip's shadow on the backs of the keys.
            context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: 8)),
                         with: .linearGradient(Gradient(colors: [.black.opacity(0.45), .clear]),
                                               startPoint: .zero, endPoint: CGPoint(x: 0, y: 8)))

            let blackWidth = white * MS26KeybedGeometry.blackWidth
            let blackLength = length * MS26KeybedGeometry.blackLength
            for key in keys.blackKeys {
                let rect = CGRect(x: key.center * white - blackWidth / 2, y: 0, width: blackWidth, height: blackLength)
                context.fill(Path(roundedRect: rect.offsetBy(dx: 2, dy: 3), cornerRadius: 3), with: .color(.black.opacity(0.30)))
                context.draw(blackKey, in: rect)
                if down(key.note) {
                    context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(.black.opacity(0.38)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// "C4", "F♯2" … for a MIDI note number.
func noteName(_ note: UInt8) -> String {
    let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
    let value = Int(note)
    return "\(names[value % 12])\(value / 12 - 1)"
}

struct ReferenceWheelHitZone: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    let engine: AudioEngineHost
    let pitch: Bool
    @State private var value: Double = 0.5

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                Color.white.opacity(0.001)
                Capsule()
                    .fill(MS26Palette.amber.opacity(0.75))
                    .frame(width: 3, height: 18)
                    .offset(y: -(proxy.size.height - 18) * CGFloat(value))
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard pressGate.admit(drag.startLocation) else { return }
                        value = min(max(1 - Double(drag.location.y / max(proxy.size.height, 1)), 0), 1)
                        if pitch {
                            engine.setPitchBend(normalized: (value - 0.5) * 2)
                        } else {
                            engine.setModWheel(value)
                        }
                    }
                    .onEnded { pressStep in
                        guard pressGate.end(pressStep.startLocation) else { return }
                        if pitch {
                            withAnimation(.interpolatingSpring(stiffness: 260, damping: 24)) { value = 0.5 }
                            engine.setPitchBend(normalized: 0)
                        }
                    }
            )
        }
    }
}
