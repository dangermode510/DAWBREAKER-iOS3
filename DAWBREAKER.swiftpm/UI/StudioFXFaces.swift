// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// Every effect has an independent full-window face with its OWN real controls.
// The layout grammar is Danger Audio's InstrumentFaceRoot, FaceHeader, FacePlate,
// FaceScreen and original virtual knobs: no copied host UI or 500-series artwork.
//
// DSP readouts come from KitMailbox; there are no animated decorative meters.

enum StudioFXFace {
    static func accent(for category: EffectCategory) -> FaceAccent {
        switch category {
        case .metering: return FaceAccent(light: Color(red: 0.07, green: 0.60, blue: 0.43),
                                          dark: Color(red: 0.32, green: 0.97, blue: 0.72))
        case .imaging: return FaceAccent(light: Color(red: 0.19, green: 0.46, blue: 0.82),
                                         dark: Color(red: 0.40, green: 0.79, blue: 1.0))
        case .utility: return FaceAccent(light: Color(red: 0.47, green: 0.40, blue: 0.12),
                                         dark: Color(red: 0.99, green: 0.79, blue: 0.30))
        case .eq: return FaceAccent(light: Color(red: 0.47, green: 0.27, blue: 0.77),
                                    dark: Color(red: 0.77, green: 0.56, blue: 1.0))
        case .dynamics: return FaceAccent(light: Color(red: 0.09, green: 0.45, blue: 0.73),
                                          dark: Color(red: 0.38, green: 0.77, blue: 1.0))
        case .distortion: return FaceAccent(light: Color(red: 0.67, green: 0.28, blue: 0.16),
                                            dark: Color(red: 1.0, green: 0.54, blue: 0.38))
        case .delay: return FaceAccent(light: Color(red: 0.18, green: 0.48, blue: 0.63),
                                       dark: Color(red: 0.33, green: 0.87, blue: 0.96))
        default: return FaceAccent(light: Color(red: 0.48, green: 0.31, blue: 0.69),
                                    dark: Color(red: 0.72, green: 0.58, blue: 0.94))
        }
    }

    @MainActor static func present(_ instance: KitInstance, category: EffectCategory) -> AnyView {
        AnyView(InstrumentFaceRoot(instance: instance, accent: accent(for: category)) {
            StudioFXPanel(instance: instance, category: category)
        })
    }
}

private struct StudioFXPanel: View {
    @EnvironmentObject private var face: FaceState
    @Environment(\.faceAccent) private var accent
    let instance: KitInstance
    let category: EffectCategory
    @StateObject private var data: FaceMeterRow
    /// STEREO SPREAD's lamp: whether sound passes, checked 15 times a second and published only
    /// when it changes. Its field draws itself, so the face reads no meter row (a row that moves
    /// every frame would rebuild this whole face every frame).
    @StateObject private var sounding: KitPoll<Bool>

    init(instance: KitInstance, category: EffectCategory) {
        self.instance = instance
        self.category = category
        let field = instance.definition.stereoField
        _data = StateObject(wrappedValue: FaceMeterRow(instance, field ? 0..<0 : 0..<7, step: 0.01))
        _sounding = StateObject(wrappedValue: KitPoll(false, every: field ? 1.0 / 15.0 : 3600) { [weak instance] in
            guard field, let m = instance?.mailbox.meters else { return false }
            return max(abs(m[0]), abs(m[1])) > 0.0005
        })
    }

    private var isIO: Bool { instance.definition.typeID == "danger.studioio" }
    private var isTempo: Bool { instance.definition.typeID == "danger.studiobpmcounter" }
    private var isCorrelation: Bool { instance.definition.typeID == "danger.studiocorrelation" }
    private var isTuner: Bool { instance.definition.typeID == "danger.studiotuner" }
    private var isDesigner: Bool { instance.definition.typeID == "danger.studiodelaydesigner" }
    /// STEREO SPREAD: its output's stereo field (UI/StereoFieldScope.swift), on its own layers.
    private var stereoField: StereoFieldRing? { instance.processor?.stereoField }

    /// A 26-tap designer must not instantiate 165 knobs at once. Show the
    /// common controls and the six real parameters of the selected tap.
    private var visibleParams: [KitParam] {
        let params = instance.definition.params
        if isDesigner {
            let chosen = min(max(1, face.index("tapgrid.selected")), TapGrid.maxTaps)
            let names: Set<String> = Set(["time", "level", "pan", "cutoff", "pitch", "mute"].map {
                "tapgrid." + $0 + String(chosen)
            })
            return Array(params.prefix(9)) + params.filter { names.contains($0.spec.id.rawValue) }
        }
        // These pairs share a mature DSP engine but have different jobs, so
        // their distinctive controls lead instead of opening identical layouts.
        let first: [String]
        switch instance.definition.typeID {
        case "danger.studiodirectionmixer":
            first = ["im.balance", "im.output", "im.monocheck", "im.phase"]
        case "danger.studiostereospread":
            first = ["im.width", "im.bassmono", "im.bassfreq", "im.delay"]
        case "danger.studioexpander":
            first = ["sil.range", "sil.threshold", "sil.release", "sil.attack"]
        case "danger.studionoisegate":
            first = ["sil.threshold", "sil.hold", "sil.attack", "sil.release"]
        default:
            return params
        }
        return params.enumerated().sorted { lhs, rhs in
            let a = first.firstIndex(of: lhs.element.spec.id.rawValue) ?? (first.count + lhs.offset)
            let b = first.firstIndex(of: rhs.element.spec.id.rawValue) ?? (first.count + rhs.offset)
            return a < b
        }.map(\.element)
    }

    var body: some View {
        let m = data.values
        VStack(spacing: KitFaceLayout.gap) {
            FaceHeader(instance.definition.name, instance.definition.subtitle,
                       status: status(m), lamp: activity(m)) {
                if isIO {
                    FaceActionKey(title: "PING", symbol: "waveform.path", width: 100) {
                        instance.hand(Outpost.Ping())
                    }
                }
            }
            FaceScreen(glow: activity(m) ? 0.30 : 0) {
                VStack(spacing: stereoField == nil ? 12 : 4) {
                    FaceScreenCaption(left: header, right: "DANGER AUDIO · STOCK FX")
                        // The shared caption expands vertically unless constrained. Reserve
                        // only its text row so the scope receives all remaining screen space.
                        .frame(height: stereoField == nil ? nil : 26)
                    if isTempo {
                        tempoView(m)
                    } else if isCorrelation {
                        correlationView(m)
                    } else if isTuner {
                        tunerView(m)
                    } else if isDesigner {
                        tapDesignerView()
                    } else if let stereoField {
                        // Fills the whole screen under the caption (a UIKit view otherwise takes
                        // only the small size it asks for and sits at the bottom).
                        GeometryReader { geometry in
                            StereoFieldScope(ring: stereoField, accent: accent)
                                .frame(width: geometry.size.width, height: geometry.size.height)
                        }
                    } else {
                        generalView(m)
                    }
                    if stereoField == nil { Spacer(minLength: 0) }
                }
                .padding(stereoField == nil ? 20 : 8)
            }
            // The stereo field needs the height of its half-circle; the controls scroll below.
            .frame(height: stereoField == nil ? 244 : 430)
            .layoutPriority(stereoField == nil ? 0 : 1)

            FacePlate("CONTROLS", titleSize: 16, padding: stereoField == nil ? 12 : 8, fit: false) {
                ScrollView(.vertical) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4),
                              alignment: .center, spacing: 20) {
                        ForEach(visibleParams, id: \.spec.id.rawValue) { param in
                            paramControl(param.spec)
                        }
                    }
                    .padding(stereoField == nil ? 12 : 8)
                }
                .scrollIndicators(.visible)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func paramControl(_ spec: ParameterSpec) -> some View {
        let id = spec.id.rawValue
        return VStack(spacing: 5) {
            if spec.unit == .toggle {
                FaceLatch(id, title: spec.label, width: 175, height: 34)
                    .frame(maxWidth: .infinity)
            } else if !spec.stepNames.isEmpty {
                Text(spec.label).font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(accent)
                // A discrete mode stays a visible button, never a continuous dial.
                FaceKeys(id, height: 30, fontSize: 9, look: .solid)
            } else {
                KitFaceKnob(id, size: 75, top: true, labelSize: 10)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(minHeight: 90)
    }

    private var header: String {
        if isTempo { return "TEMPO DETECTION" }
        if isCorrelation { return "PHASE / MONO COMPATIBILITY" }
        if isTuner { return "CHROMATIC TUNER" }
        if isDesigner { return "26-TAP RHYTHM DESIGNER" }
        switch category {
        case .imaging: return "STEREO IMAGE"
        case .dynamics: return "DYNAMIC RESPONSE"
        case .distortion: return "SIGNAL COLOR"
        case .delay: return "DELAY / REPEAT MONITOR"
        case .eq: return "TONAL RESPONSE"
        case .utility: return isIO ? "EXTERNAL AUDIO I/O" : "SIGNAL UTILITY"
        default: return "LIVE TELEMETRY"
        }
    }

    private func value(_ m: [Float], _ index: Int) -> Float {
        m.indices.contains(index) ? m[index] : 0
    }

    private func activity(_ m: [Float]) -> Bool {
        if stereoField != nil { return sounding.value }
        if isCorrelation { return value(m, 1) > 0.0005 }
        if isTempo { return value(m, 2) > 0.0005 }
        if isTuner { return value(m, 3) > 0 }
        return max(abs(value(m, 0)), abs(value(m, 1))) > 0.0005
    }

    private func status(_ m: [Float]) -> String {
        if isTempo {
            return value(m, 0) > 0 ? String(format: "ESTIMATED %.0f BPM", value(m, 0)) : "LISTENING FOR TRANSIENTS"
        }
        if isCorrelation {
            return value(m, 0) < -0.25 ? "PHASE CANCELLATION RISK" : "STEREO CORRELATION"
        }
        if isTuner {
            return value(m, 3) > 0 ? "PITCH DETECTED" : "WAITING FOR A NOTE"
        }
        if isIO { return "HARDWARE INSERT" }
        return activity(m) ? "PROCESSING" : "READY"
    }

    private func tempoView(_ m: [Float]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(value(m, 0) > 0 ? String(format: "%.1f", value(m, 0)) : "—")
                .font(.system(size: 74, weight: .bold, design: .monospaced))
                .foregroundStyle(accent)
            Text("BPM").font(.system(size: 21, weight: .bold))
                .foregroundStyle(FaceGlass.ink.opacity(0.8))
            Spacer(minLength: 12)
            VStack(alignment: .leading) {
                Text("CONFIDENCE")
                Text(String(format: "%.0f%%", value(m, 1) * 100))
                    .font(.system(size: 25, weight: .bold, design: .monospaced))
            }
            .foregroundStyle(FaceGlass.ink)
        }
        .frame(maxHeight: .infinity)
    }

    private func correlationView(_ m: [Float]) -> some View {
        VStack(spacing: 18) {
            Text(String(format: "%+.2f", value(m, 0)))
                .font(.system(size: 54, weight: .bold, design: .monospaced))
                .foregroundStyle(value(m, 0) < -0.25 ? Hardware.ledRed : accent)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.10)).frame(height: 13)
                    Rectangle().fill(Color.white.opacity(0.65)).frame(width: 1, height: 28)
                        .offset(x: g.size.width / 2)
                    Circle().fill(value(m, 0) < -0.25 ? Hardware.ledRed : accent)
                        .frame(width: 19, height: 19)
                        .offset(x: CGFloat((value(m, 0) + 1) * 0.5) * max(g.size.width - 19, 0))
                }
            }
            .frame(height: 30)
            HStack {
                Text("−1  OUT OF PHASE")
                Spacer()
                Text("0  UNRELATED")
                Spacer()
                Text("+1  IN PHASE")
            }
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(FaceGlass.ink.opacity(0.72))
        }
    }

    private func tunerView(_ m: [Float]) -> some View {
        let hz = Double(value(m, 3))
        let reference = Double(max(400, value(m, 4)))
        let semitone = hz > 0 ? 69 + 12 * log2(hz / reference) : 0
        let nearest = Int(semitone.rounded())
        let cents = hz > 0 ? (semitone - Double(nearest)) * 100 : 0
        return HStack(alignment: .center, spacing: 34) {
            Text(hz > 0 ? NoteName.of(nearest) : "—")
                .font(.system(size: 80, weight: .bold))
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 8) {
                Text(hz > 0 ? String(format: "%.2f Hz", hz) : "NO PITCH")
                    .font(.system(size: 24, weight: .bold, design: .monospaced))
                Text(hz > 0 ? String(format: "%+.1f cents", cents) : "PLAY A NOTE")
                    .font(.system(size: 17, weight: .medium, design: .monospaced))
            }
            .foregroundStyle(FaceGlass.ink)
        }
        .frame(maxHeight: .infinity)
    }

    private func tapDesignerView() -> some View {
        let current = min(max(1, face.index("tapgrid.selected")), TapGrid.maxTaps)
        return VStack(alignment: .leading, spacing: 16) {
            Text("SELECT A TAP TO EDIT ITS TIME, LEVEL, PAN, TONE AND PITCH")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(FaceGlass.ink.opacity(0.65))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 13),
                      spacing: 12) {
                ForEach(1...TapGrid.maxTaps, id: \.self) { tap in
                    let selected = current == tap
                    let muted = face.on("tapgrid.mute" + String(tap))
                    Button { face.tap("tapgrid.selected", Double(tap)) } label: {
                        VStack(spacing: 3) {
                            Text(String(tap))
                                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                            Capsule().fill(muted ? Color.white.opacity(0.15) : accent)
                                .frame(height: 4)
                        }
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .foregroundStyle(selected ? Color.black : FaceGlass.ink)
                        .background(RoundedRectangle(cornerRadius: 5)
                                        .fill(selected ? accent : Color.white.opacity(0.075)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Select delay tap " + String(tap))
                }
            }
            Text("TAP " + String(current) + "  ·  " +
                 String(format: "%.0f ms", face.value("tapgrid.time" + String(current))))
                .font(.system(size: 16, weight: .bold, design: .monospaced))
                .foregroundStyle(accent)
        }
    }

    private func generalView(_ m: [Float]) -> some View {
        let peakL = value(m, 0), peakR = value(m, 1)
        let dbL = LevelMeter.db(abs(peakL)), dbR = LevelMeter.db(abs(peakR))
        return VStack(spacing: 22) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading) {
                    Text("LEFT").font(.system(size: 12, weight: .heavy))
                    Text(dbText(dbL)).font(.system(size: 35, weight: .bold, design: .monospaced))
                }
                Spacer()
                if category == .dynamics {
                    VStack(alignment: .center) {
                        Text("GAIN REDUCTION").font(.system(size: 11, weight: .heavy))
                        Text(String(format: "%.1f dB", value(m, 2)))
                            .font(.system(size: 23, weight: .bold, design: .monospaced))
                            .foregroundStyle(accent)
                    }
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text("RIGHT").font(.system(size: 12, weight: .heavy))
                    Text(dbText(dbR)).font(.system(size: 35, weight: .bold, design: .monospaced))
                }
            }
            .foregroundStyle(FaceGlass.ink)
            signalBar("L", level: peakL)
            signalBar("R", level: peakR)
        }
        .frame(maxHeight: .infinity)
    }

    private func dbText(_ x: Float) -> String {
        x <= -119 ? "−∞" : String(format: "%.1f dB", x).replacingOccurrences(of: "-", with: "−")
    }

    private func signalBar(_ label: String, level: Float) -> some View {
        HStack(spacing: 12) {
            Text(label).font(.system(size: 12, weight: .heavy))
                .foregroundStyle(FaceGlass.ink)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule().fill(accent).frame(width: g.size.width * CGFloat(min(1, max(0, abs(level)))))
                }
            }
            .frame(height: 14)
        }
    }
}
