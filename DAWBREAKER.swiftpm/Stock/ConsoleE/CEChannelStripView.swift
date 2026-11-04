// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from ConsoleE. Renamed types: see Stock/ConsoleE/PORT_NOTES.md.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The faceplate is the approved picture (Design/ConsoleE-Faceplate.png).
/// Nothing on it is redrawn: knob pointers turn over the picture's own caps,
/// buttons, lamps and meters switch between the picture's own lit and unlit
/// pixels, and the fader cap slides in its slot. Every control writes the same
/// StripModel parameter the host, presets and DSP use.
struct CEChannelStripView: View {
    @ObservedObject var model: StripModel
    /// The standalone app's audio source controls for Preset Memory's AUDIO
    /// tab. Inside an AUv3 host the track supplies audio, so it stays nil.
    var audioPanel: (() -> AnyView)? = nil
    /// Height of the iPhone's top inset beside the Dynamic Island (0 when
    /// there is none). The faceplate then fills the whole screen, and the
    /// island drawn on its top rail sits on the real one.
    var earsHeight: CGFloat = 0
    /// The standalone app's play/pause for the loaded audio, shown as a key
    /// on the top rail. Inside an AUv3 host the host's transport plays, so
    /// it stays nil.
    var playback: Playback? = nil
    @StateObject private var ui = FaceplateUIState()
    /// The panel a double tap on the plate zoomed into (iPhone only).
    @State private var zoomed: PhoneSection?
    @State private var showingMemory = false
    @State private var showingSave = false
    @State private var showingImport = false
    @State private var showingExport = false
    @State private var saveName = ""
    private let isPhone = UIDevice.current.userInterfaceIdiom == .phone
    /// iPhone uses the portrait iPhone faceplate and iPad the landscape one,
    /// each classic or Platinum (chosen in Settings). All of them drive the
    /// same model and parameters.
    private var picture: FaceplateArt {
        isPhone ? (ui.platinum ? .phonePlatinum : .phone) : (ui.platinum ? .platinum : .pad)
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in plate(geometry.size) }
                // The value box's keyboard slides over the faceplate; the
                // plate never shrinks to make room for it.
                .ignoresSafeArea(.keyboard)
                .clipped()
                .contentShape(Rectangle())
        }
        .overlay {
            if showingMemory {
                PresetMemoryView(model: model, audioPanel: audioPanel,
                                 platinumFace: $ui.platinum,
                                 close: { showingMemory = false },
                                 saveAsNew: beginSaveAsNew,
                                 importPreset: { showingImport = true },
                                 exportPreset: { showingExport = true })
                    .transition(.opacity)
                    // The faceplate runs under the island and home indicator;
                    // Preset Memory stays clear of both.
                    .padding(.top, earsHeight).padding(.bottom, earsHeight > 0 ? 34 : 0)
                    .background(Color(red: 0.035, green: 0.05, blue: 0.06))
            }
        }
        .animation(.easeOut(duration: 0.18), value: showingMemory)
        .background(Color(red: 0.035, green: 0.05, blue: 0.06))
        .preferredColorScheme(.dark)
        .fileImporter(isPresented: $showingImport, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                try model.importPreset(data: Data(contentsOf: url))
            } catch { model.notice = error.localizedDescription }
        }
        .fileExporter(isPresented: $showingExport, document: StripPresetDocument(preset: model.currentPreset),
                      contentType: .json, defaultFilename: model.presetName) { result in
            if case .failure(let error) = result { model.notice = error.localizedDescription }
        }
        .alert("Save preset", isPresented: $showingSave) {
            TextField("Preset name", text: $saveName)
            Button("Save") { model.savePreset(name: saveName) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your preset is saved on this device. Export a JSON file to move it between versions.") }
        .alert("Console E", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("OK") { model.notice = nil }
        } message: { Text(model.notice ?? "") }
    }

    /// The faceplate, scaled to fit `size`, or zoomed into one panel.
    private func plate(_ size: CGSize) -> some View {
        // Fill the height, then widen the picture's plain columns to fill
        // the width (up to 40% wider). Narrower spaces scale to fit.
        let fitHeight = size.height / picture.size.height
        let room = size.width / fitHeight - picture.size.width
        let extra = room > 0 ? min(room, picture.size.width * 0.4) : 0
        let geo = picture.stretched(by: extra)
        let shown = CGRect(origin: .zero, size: geo.size)
        let window = isPhone ? zoomed.map { $0.rect(on: geo).insetBy(dx: -6, dy: -6) } : nil
        let scale = window.map { min(size.width / $0.width, size.height / $0.height) }
            ?? min(size.width / geo.size.width, fitHeight)
        var focus = window.map { Self.focus(on: $0, within: shown, size: size, scale: scale) }
            ?? CGPoint(x: shown.midX, y: shown.midY)
        if window == nil && geo.railAroundIsland && earsHeight > 0 {
            // The plate runs up under the status bar: the island drawn on its
            // rail sits on the real Dynamic Island.
            focus.y = geo.islandMidY + (size.height / 2 - earsHeight / 2) / scale
        }
        return faceplate(geo)
            .frame(width: geo.size.width, height: geo.size.height)
            .scaleEffect(scale)
            .offset(x: (geo.size.width / 2 - focus.x) * scale, y: (geo.size.height / 2 - focus.y) * scale)
            .frame(width: size.width, height: size.height)
            .overlay {
                // The value box is drawn at screen size, not scaled with the
                // plate, so it stays readable and clear of the keyboard.
                ValueEntryLayer(model: model, ui: ui) { parameter in
                    let point = parameter == .outputGain ? geo.faderChip : geo.knobs[parameter.spec.identifier]?.center
                    return point.map { CGPoint(x: size.width / 2 + ($0.x - focus.x) * scale,
                                               y: size.height / 2 + ($0.y - focus.y) * scale) }
                }
            }
            .environment(\.faceplate, geo)
            .animation(.easeInOut(duration: 0.3), value: zoomed)
    }

    /// The picture point to centre on screen: the zoomed panel's centre, kept
    /// far enough inside the faceplate that no empty space shows beyond it.
    private static func focus(on window: CGRect, within shown: CGRect, size: CGSize, scale: CGFloat) -> CGPoint {
        func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            low > high ? (low + high) / 2 : min(high, max(low, value))
        }
        let halfWidth = size.width / scale / 2, halfHeight = size.height / scale / 2
        return CGPoint(x: clamp(window.midX, shown.minX + halfWidth, shown.maxX - halfWidth),
                       y: clamp(window.midY, shown.minY + halfHeight, shown.maxY - halfHeight))
    }

    /// iPhone: a double tap on the plate itself (not on a control) zooms into
    /// that panel so it fills the screen; another double tap zooms back out.
    private func zoomTapped(at point: CGPoint, _ geo: FaceplateArt) {
        zoomed = zoomed == nil ? PhoneSection.allCases.first(where: { $0.rect(on: geo).contains(point) }) : nil
    }

    private func faceplate(_ geo: FaceplateArt) -> some View {
        ZStack(alignment: .topLeading) {
            if FaceplateImages.base(geo) != nil {
                StretchedBase(art: geo)
            } else {
                Text("Faceplate artwork is missing from this build.")
                    .foregroundColor(.white).frame(width: geo.size.width, height: geo.size.height)
            }
            if isPhone {
                Color.clear
                    .frame(width: geo.size.width, height: geo.size.height)
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture(count: 2).onEnded { zoomTapped(at: $0.location, geo) })
                    .accessibilityHidden(true)
            }
            toolbar(geo)
            latchingButtons
            ForEach(Self.knobs, id: \.parameter) { knob in
                KnobControl(model: model, ui: ui, parameter: knob.parameter, soloBand: knob.solo)
            }
            FaderControl(model: model, ui: ui)
            MeterLayer(state: model.meterState, showInput: model.isOn(.meterInput)) {
                model.clearClip(); ui.showHelp("meters")
            }
            HelpSpots(ui: ui)
            ValueChipLayer(model: model, ui: ui)
            HelpKey(ui: ui)
            BubbleLayer(model: model, ui: ui)
            SlopeMenuLayer(model: model, ui: ui)
        }
        .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
    }

    // MARK: Knobs

    private struct KnobEntry { let parameter: StripParameter; let solo: Float? }
    private static let knobs: [KnobEntry] = [
        .init(parameter: .inputTrim, solo: nil), .init(parameter: .micGain, solo: nil),
        .init(parameter: .hpf, solo: nil), .init(parameter: .lpf, solo: nil),
        .init(parameter: .compThreshold, solo: nil), .init(parameter: .compRatio, solo: nil),
        .init(parameter: .compRelease, solo: nil), .init(parameter: .gateThreshold, solo: nil),
        .init(parameter: .gateRange, solo: nil), .init(parameter: .gateRelease, solo: nil),
        .init(parameter: .hfGain, solo: nil), .init(parameter: .hfFrequency, solo: 0),
        .init(parameter: .hmfGain, solo: nil), .init(parameter: .hmfFrequency, solo: 1),
        .init(parameter: .hmfQ, solo: 1), .init(parameter: .lmfGain, solo: nil),
        .init(parameter: .lmfFrequency, solo: 2), .init(parameter: .lmfQ, solo: 2),
        .init(parameter: .lfGain, solo: nil), .init(parameter: .lfFrequency, solo: 3),
        .init(parameter: .width, solo: nil)
    ]

    // MARK: Buttons

    @ViewBuilder private var latchingButtons: some View {
        Group {
            latch("analog", .analog, lamp: "analog")
            latch("pad", .pad, lamp: "pad")
            latch("polarity", .polarity, lamp: "polarity")
            latch("filterSplit", .filterSplit, lamp: "filterSplit")
            latch("dynBypass", .dynBypass)
            latch("dynPostEQ", .dynPostEQ)
            latch("compFast", .compFast, lamp: "compFast")
            latch("gateFast", .gateFast, lamp: "gateFast")
            latch("gateMode", .gateMode, lamp: "gateMode")
        }
        Group {
            CEFaceButton(ui: ui, id: "eqBrown", lit: !model.isOn(.eqType), label: "Brown E-series EQ",
                       value: !model.isOn(.eqType)) { model.set(.eqType, 0) }
            CEFaceButton(ui: ui, id: "eqBlack", lit: model.isOn(.eqType), label: "Black E-series EQ",
                       value: model.isOn(.eqType)) { model.set(.eqType, 1) }
            latch("eqSolo", .eqSolo)
            latch("hfBell", .hfBell, lamp: "hfBell")
            latch("lfBell", .lfBell, lamp: "lfBell")
            latch("eqBypass", .eqBypass)
            latch("eqSidechain", .eqSidechain)
        }
        Group {
            CEFaceButton(ui: ui, id: "meterIn", lit: model.isOn(.meterInput), lamp: "meterIn", label: "Meter input",
                       value: model.isOn(.meterInput)) { model.set(.meterInput, 1) }
            CEFaceButton(ui: ui, id: "meterOut", lit: !model.isOn(.meterInput), lamp: "meterOut", label: "Meter output",
                       value: !model.isOn(.meterInput)) { model.set(.meterInput, 0) }
            latch("extraWide", .extraWide, lamp: "extraWide")
            latch("widthFilter", .widthFilter, lamp: "widthFilter")
            latch("externalSidechain", .externalSidechain)
            latch("bypass", .bypass)
        }
    }

    private func latch(_ id: String, _ parameter: StripParameter, lamp: String? = nil) -> CEFaceButton {
        CEFaceButton(ui: ui, id: id, lit: model.isOn(parameter), lamp: lamp, label: parameter.spec.name,
                   value: model.isOn(parameter)) { model.toggle(parameter) }
    }

    // MARK: Toolbar

    @ViewBuilder private func toolbar(_ geo: FaceplateArt) -> some View {
        FaceKey(ui: ui, id: "undo", label: "Undo", enabled: model.canUndo) { model.undo() }
        FaceKey(ui: ui, id: "redo", label: "Redo", enabled: model.canRedo) { model.redo() }
        FaceKey(ui: ui, id: "previous", label: "Previous preset") { model.stepPreset(-1) }
        FaceKey(ui: ui, id: "next", label: "Next preset") { model.stepPreset(1) }
        compareKey
        FaceKey(ui: ui, id: "copy", label: "Copy settings to the other compare slot") { model.copyToOtherSlot() }
        presetDisplay(geo)
        FaceKey(ui: ui, id: "load", label: "Open Preset Memory") { showingMemory = true }
        saveKey
        if let playback { PlayKey(ui: ui, playback: playback) }
    }

    private var compareKey: FaceKey {
        FaceKey(ui: ui, id: "compare", label: "Compare A/B, now \(model.isB ? "B" : "A")") { model.switchAB() }
    }

    private var saveKey: FaceKey {
        FaceKey(ui: ui, id: "save", label: "Save preset") {
            if model.isUserPreset && model.isModified { model.savePreset(name: model.presetName) }
            else { beginSaveAsNew() }
        }
    }

    private func beginSaveAsNew() {
        saveName = model.presetName == "Default" || !model.isUserPreset && !model.isModified ? "My Preset" : model.presetName
        if model.allPresets.contains(where: { $0.name == saveName }) && !model.isUserPreset { saveName += " 2" }
        showingSave = true
    }

    private func presetDisplay(_ geo: FaceplateArt) -> some View {
        let rect = geo.keys["preset"] ?? .zero
        let text = geo.presetText
        return Button { showingMemory = true } label: {
            ZStack {
                Text(model.presetName)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundColor(geo.lightKeys ? Color(white: 0.17) : Color(red: 0.84, green: 0.89, blue: 0.95))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: text.width - 26, height: text.height)
                Text(model.isB ? "B" : "A")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundColor((geo.lightKeys ? Color(white: 0.17) : Color(red: 0.84, green: 0.89, blue: 0.95)).opacity(0.55))
                    .frame(width: rect.width - 14, height: rect.height, alignment: .trailing)
            }
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressShade(cornerRadius: 4))
        .accessibilityLabel("Preset, \(model.presetName), compare slot \(model.isB ? "B" : "A")")
        .accessibilityHint("Opens Preset Memory")
        .simultaneousGesture(TapGesture().onEnded { ui.showHelp("preset") })
        .helpSpot("preset", ui)
        .position(x: rect.midX, y: rect.midY)
    }
}

// MARK: - iPhone panels and ears

/// The panels a double tap zooms into on iPhone, in picture points. The
/// Platinum picture has its own panel layout.
private enum PhoneSection: CaseIterable {
    case input, dynamics, filters, equalizer, output

    private var platinumPicture: CGRect {
        switch self {
        case .input: return CGRect(x: 13, y: 168, width: 404, height: 311)
        case .dynamics: return CGRect(x: 13, y: 485, width: 404, height: 971)
        case .filters: return CGRect(x: 13, y: 1461, width: 404, height: 316)
        case .equalizer: return CGRect(x: 425, y: 168, width: 414, height: 973)
        case .output: return CGRect(x: 425, y: 1147, width: 414, height: 630)
        }
    }

    private var picture: CGRect {
        switch self {
        case .input: return CGRect(x: 9, y: 136, width: 405, height: 305)
        case .dynamics: return CGRect(x: 9, y: 446, width: 405, height: 944)
        case .filters: return CGRect(x: 9, y: 1395, width: 405, height: 370)
        case .equalizer: return CGRect(x: 418, y: 136, width: 423, height: 948)
        case .output: return CGRect(x: 418, y: 1089, width: 423, height: 677)
        }
    }

    /// The panel on the faceplate as drawn, with any widened columns.
    func rect(on geo: FaceplateArt) -> CGRect {
        let picture = geo.lightKeys ? platinumPicture : self.picture
        let minX = geo.mapX(picture.minX, y: picture.midY, extra: geo.extraWidth)
        let maxX = geo.mapX(picture.maxX, y: picture.midY, extra: geo.extraWidth)
        return CGRect(x: minX, y: picture.minY, width: maxX - minX, height: picture.height)
    }
}

// MARK: - Picture parts

/// Places one piece of the picture where it belongs on the faceplate.
private struct FacePart: View {
    @Environment(\.faceplate) private var geo
    let name: String
    var offsetY: CGFloat = 0
    var body: some View {
        if let part = geo.parts[name], let image = FaceplateImages.part(name, geo) {
            image.resizable()
                .frame(width: part.frame.width, height: part.frame.height)
                .position(x: part.frame.midX, y: part.frame.midY + offsetY)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// A latching console switch: shows the picture's lit cap and lamp when on.
private struct CEFaceButton: View {
    @Environment(\.faceplate) private var geo
    @ObservedObject var ui: FaceplateUIState
    let id: String
    let lit: Bool
    var lamp: String?
    let label: String
    let value: Bool
    let action: () -> Void

    var body: some View {
        let rect = (geo.buttons[id] ?? .zero).insetBy(dx: -5, dy: -5)
        ZStack(alignment: .topLeading) {
            if lit {
                FacePart(name: "button.\(id)")
                if let lamp { FacePart(name: "lamp.\(lamp)") }
            }
            Button {
                action()
                ui.showHelp(id)
            } label: {
                Color.clear.frame(width: rect.width, height: rect.height).contentShape(Rectangle())
            }
            .buttonStyle(PressShade(cornerRadius: 4))
            .helpSpot(id, ui)
            .accessibilityLabel(label)
            .accessibilityHint(HelpCatalog.entry(id)?.text ?? "")
            .accessibilityValue(value ? "On" : "Off")
            .accessibilityAddTraits(value ? [.isSelected] : [])
            .position(x: rect.midX, y: rect.midY)
        }
    }
}

/// A momentary toolbar key from the picture.
private struct FaceKey: View {
    @Environment(\.faceplate) private var geo
    @ObservedObject var ui: FaceplateUIState
    let id: String
    let label: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        let rect = (geo.keys[id] ?? .zero).insetBy(dx: -3, dy: -4)
        Button {
            action()
            ui.showHelp(id)
        } label: {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.black.opacity(enabled ? 0 : 0.42))
                .frame(width: rect.width - 6, height: rect.height - 8)
                .frame(width: rect.width, height: rect.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressShade(cornerRadius: 4))
        .disabled(!enabled)
        .helpSpot(id, ui)
        .accessibilityLabel(label)
        .accessibilityHint(HelpCatalog.entry(id)?.text ?? "")
        .position(x: rect.midX, y: rect.midY)
    }
}

/// Pressing a cap darkens it slightly, like a real switch travelling down.
private struct PressShade: ButtonStyle {
    let cornerRadius: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.overlay(
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(Color.black.opacity(configuration.isPressed ? 0.22 : 0))
                .padding(4)
                .allowsHitTesting(false))
    }
}

// MARK: - Knobs

@MainActor private enum Detent {
    static let generator = UISelectionFeedbackGenerator()
    static func prepare() { generator.prepare() }
    static func click() { generator.selectionChanged(); generator.prepare() }
}

/// A stepped rotary control. Only the pointer turns; the cap's light and
/// shadow stay where they are in the picture.
private struct KnobControl: View {
    @Environment(\.faceplate) private var geo
    @ObservedObject var model: StripModel
    @ObservedObject var ui: FaceplateUIState
    let parameter: StripParameter
    let soloBand: Float?
    /// The pointer angle while a finger turns the knob (nil when untouched).
    @State private var dragAngle: Double?
    @State private var lastTranslation = CGSize.zero
    /// Travel still being absorbed before the knob breaks free.
    @State private var breakaway: Double = 0
    @State private var lastGrainAngle: Double = 0
    /// Circular drag (KnobTurn's Knob Drag setting): the finger's last point and the knob's
    /// centre, both in screen points.
    @State private var lastLocation: CGPoint?
    @State private var hitCenter: CGPoint = .zero

    private var id: String { parameter.spec.identifier }
    private var scale: KnobScale { KnobScale.scale(for: parameter, phone: geo.isPhone) }

    /// The EQ type and bell switches change the gain range, as on the console.
    private var gainLimit: Float? {
        switch parameter {
        case .hfGain: return model.isOn(.eqType) && model.isOn(.hfBell) ? 18 : 15
        case .lfGain: return model.isOn(.eqType) && model.isOn(.lfBell) ? 18 : 15
        case .hmfGain, .lmfGain: return model.isOn(.eqType) ? 18 : 15
        default: return nil
        }
    }

    var body: some View {
        if let knob = geo.knobs[id], let part = geo.parts["pointer.\(id)"] {
            let value = model.value(parameter)
            let rotation = scale.angle(for: value) - knob.pictureAngle
            let anchor = UnitPoint(x: (knob.center.x - part.frame.minX) / part.frame.width,
                                   y: (knob.center.y - part.frame.minY) / part.frame.height)
            let hit = knob.radius * 1.42
            ZStack(alignment: .topLeading) {
                if let pointer = FaceplateImages.part("pointer.\(id)", geo) {
                    pointer.resizable()
                        .frame(width: part.frame.width, height: part.frame.height)
                        .rotationEffect(.degrees(rotation), anchor: anchor)
                        .position(x: part.frame.midX, y: part.frame.midY)
                        .allowsHitTesting(false)
                }
                Circle().fill(Color.clear)
                    .frame(width: hit * 2, height: hit * 2)
                    .background(GeometryReader { g in
                        Color.clear
                            .onAppear { hitCenter = CGPoint(x: g.frame(in: .global).midX, y: g.frame(in: .global).midY) }
                            .onChange(of: g.frame(in: .global)) { hitCenter = CGPoint(x: $0.midX, y: $0.midY) }
                    }.allowsHitTesting(false))
                    .contentShape(Circle())
                    .gesture(drag)
                    .simultaneousGesture(hasSlope ? slopeHold : nil)
                    .simultaneousGesture(valueHold)
                    .onTapGesture(count: 2) { model.reset(parameter) }
                    .onTapGesture {
                        if let soloBand { model.set(.soloBand, soloBand) }
                        ui.showHelp(id)
                        ui.beginValue(parameter); ui.endValue(parameter)
                    }
                    .helpSpot(id, ui)
                    .position(knob.center)
                    .accessibilityElement()
                    .accessibilityLabel(parameter.spec.name)
                    .accessibilityValue(parameter.spec.formatted(value))
                    .accessibilityHint((HelpCatalog.entry(id)?.text ?? "") + " Swipe up or down to adjust. Double tap to reset.")
                    .accessibilityAdjustableAction { direction in
                        step(direction == .increment ? 1 : -1)
                    }
                    .accessibilityAction(named: "Type a value") { ui.openValueEntry(parameter) }
                    .accessibilityAction(named: "Reset") { model.reset(parameter) }
                    .accessibilityAction(named: "Slope") { if hasSlope { ui.slopeMenu = parameter } }
            }
        }
    }

    private var hasSlope: Bool { parameter == .lpf || parameter == .hpf }

    /// Holding the HPF or LPF knob still opens a small window to pick its
    /// slope. Once the knob has broken free and is turning, a hold does nothing.
    private var slopeHold: some Gesture {
        LongPressGesture(minimumDuration: 0.45).onEnded { _ in
            guard dragAngle == nil || breakaway > 0 else { return }
            Friction.bump()
            ui.slopeMenu = parameter
        }
    }

    /// Holding a knob still for 2.5 seconds opens its value box to type an
    /// exact value. On HPF and LPF the slope window opens first and the box
    /// replaces it if the hold carries on. Moving the finger far enough to
    /// break the knob free cancels the hold, so turning is never interrupted.
    private var valueHold: some Gesture {
        LongPressGesture(minimumDuration: 2.5, maximumDistance: 6).onEnded { _ in
            guard dragAngle == nil || breakaway > 0 else { return }
            Friction.bump()
            if let soloBand { model.set(.soloBand, soloBand) }
            ui.openValueEntry(parameter)
        }
    }

    /// A continuous pot with friction. Nothing is stepped: every value is
    /// reachable, to 1 Hz on frequencies and 0.1 dB on gains.
    /// - It takes a few points of movement to break the knob free, like a
    ///   real pot's static friction, so a resting finger never nudges it.
    /// - Up or right turns it clockwise, down or left anticlockwise, so a
    ///   knob near the top of the screen still reaches its end: when the
    ///   finger runs out of room above, carry on to the right.
    /// - Slow movements turn it slowly for fine settings; fast movements
    ///   cover the range, with a tight, heavy feel either way.
    /// - Movement is measured in screen points, so a knob feels the same on
    ///   iPhone and iPad, zoomed in or not.
    /// - A soft haptic grain every few degrees gives it a damped, physical
    ///   feel, with a firmer bump at 0 dB on gain knobs (no snapping).
    /// - Virtual knob: with Knob Drag set to CIRCULAR the pointer follows the finger round the
    ///   knob instead (same break-away, grain and 0 dB bump; further out is finer).
    private var drag: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { gesture in
                let range = scale.angleRange(limit: gainLimit)
                if dragAngle == nil {
                    model.beginEditing()
                    let current = min(range.upperBound, max(range.lowerBound, scale.angle(for: model.value(parameter))))
                    dragAngle = current
                    lastGrainAngle = current
                    lastTranslation = .zero
                    lastLocation = gesture.startLocation
                    breakaway = 6
                    Friction.prepare()
                    if let soloBand { model.set(.soloBand, soloBand) }
                    ui.beginValue(parameter)
                    ui.showHelp(id)
                }
                guard var angle = dragAngle else { return }
                let dx = Double(gesture.translation.width - lastTranslation.width)
                let dy = Double(gesture.translation.height - lastTranslation.height)
                lastTranslation = gesture.translation
                let circular = KnobTurn.mode == .circular
                let previousLocation = lastLocation ?? gesture.startLocation
                lastLocation = gesture.location
                var travel = circular ? hypot(dx, dy) : dx - dy
                if breakaway > 0 {
                    let absorbed = min(breakaway, abs(travel))
                    breakaway -= absorbed
                    travel = travel.sign == .minus ? min(0, travel + absorbed) : max(0, travel - absorbed)
                    if breakaway > 0 { return }
                }
                if circular {
                    // The pointer follows the finger round the knob's centre.
                    let r0 = hypot(Double(previousLocation.x - hitCenter.x), Double(previousLocation.y - hitCenter.y))
                    let r1 = hypot(Double(gesture.location.x - hitCenter.x), Double(gesture.location.y - hitCenter.y))
                    guard r0 > Double(KnobTurn.circularDeadRadius), r1 > Double(KnobTurn.circularDeadRadius) else { return }
                    let turned = KnobTurn.angleDelta(from: KnobTurn.bearing(of: previousLocation, around: hitCenter),
                                                     to: KnobTurn.bearing(of: gesture.location, around: hitCenter))
                    angle = min(range.upperBound, max(range.lowerBound, angle + turned))
                } else {
                    // Speed-sensitive damping: about 0.12°/pt when creeping (0.1 dB
                    // steps stay easy), up to 0.6°/pt when moving fast (a full
                    // sweep in ~500 points, or ~350 dragging up and to the right).
                    let speed = abs(travel)
                    let blend = min(1, max(0, (speed - 0.6) / 5.4))
                    let degreesPerPoint = 0.12 + (0.6 - 0.12) * blend * blend * (3 - 2 * blend)
                    angle = min(range.upperBound, max(range.lowerBound, angle + travel * degreesPerPoint))
                }
                dragAngle = angle
                let next = KnobScale.quantize(scale.value(forAngle: angle), for: parameter)
                let previous = model.value(parameter)
                if next != previous {
                    model.set(parameter, next)
                    if crossesUnity(previous, next) { Friction.bump() }
                }
                if abs(angle - lastGrainAngle) >= 4.5 {
                    lastGrainAngle = angle
                    Friction.grain()
                }
            }
            .onEnded { _ in
                dragAngle = nil
                lastLocation = nil
                model.endEditing()
                ui.endValue(parameter)
            }
    }

    private func crossesUnity(_ a: Float, _ b: Float) -> Bool {
        guard parameter.spec.unit == "dB", parameter.spec.minValue < 0 else { return false }
        return (a < 0 && b >= 0) || (a > 0 && b <= 0) || (b == 0 && a != 0)
    }

    /// VoiceOver: each swipe turns the knob two degrees.
    private func step(_ direction: Int) {
        let range = scale.angleRange(limit: gainLimit)
        let angle = min(range.upperBound, max(range.lowerBound,
                        scale.angle(for: model.value(parameter)) + Double(direction) * 2))
        model.set(parameter, KnobScale.quantize(scale.value(forAngle: angle), for: parameter))
        if let soloBand { model.set(.soloBand, soloBand) }
    }
}

/// Haptics for the knobs' friction: a faint grain while turning and a firmer
/// bump passing 0 dB.
@MainActor private enum Friction {
    static let soft = UIImpactFeedbackGenerator(style: .soft)
    static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    static func prepare() { soft.prepare(); rigid.prepare() }
    static func grain() { soft.impactOccurred(intensity: 0.32); soft.prepare() }
    static func bump() { rigid.impactOccurred(intensity: 0.7); rigid.prepare() }
}

// MARK: - Fader

/// The output fader cap from the picture, sliding on the printed scale.
private struct FaderControl: View {
    @Environment(\.faceplate) private var geo
    @ObservedObject var model: StripModel
    @ObservedObject var ui: FaceplateUIState
    @State private var startY: Double?
    private let detents = KnobScale.scale(for: .outputGain).detents

    var body: some View {
        let value = model.value(.outputGain)
        let y = KnobScale.faderY(for: value, anchors: geo.faderAnchors)
        let offset = CGFloat(y) - geo.faderCapIndexY
        let hit = geo.faderHit
        ZStack(alignment: .topLeading) {
            FacePart(name: "faderCap", offsetY: offset)
            // The whole slot can be grabbed; movement is relative, so touching
            // never makes the cap jump.
            Rectangle().fill(Color.clear)
                .frame(width: hit.width, height: hit.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { gesture in
                        if startY == nil {
                            model.beginEditing(); startY = y; Detent.prepare()
                            ui.beginValue(.outputGain); ui.showHelp("outputGain")
                        }
                        let precision = abs(gesture.translation.width) > 90 ? 0.3 : 1.0
                        let target = KnobScale.faderValue(forY: (startY ?? y) + Double(gesture.translation.height) * precision,
                                                          anchors: geo.faderAnchors)
                        let snapped = nearest(target)
                        if snapped != model.value(.outputGain) {
                            model.set(.outputGain, snapped)
                            if snapped == 0 || snapped.truncatingRemainder(dividingBy: 6) == 0 { Detent.click() }
                        }
                    }
                    .onEnded { _ in startY = nil; model.endEditing(); ui.endValue(.outputGain) })
                // Held still for 2.5 seconds: type an exact level.
                .simultaneousGesture(LongPressGesture(minimumDuration: 2.5, maximumDistance: 6).onEnded { _ in
                    Friction.bump()
                    ui.openValueEntry(.outputGain)
                })
                .onTapGesture(count: 2) { model.reset(.outputGain) }
                .helpSpot("outputGain", ui)
                .position(x: hit.midX, y: hit.midY)
                .accessibilityElement()
                .accessibilityLabel("Output fader")
                .accessibilityValue(StripParameter.outputGain.spec.formatted(value))
                .accessibilityAdjustableAction { direction in
                    model.set(.outputGain, value + (direction == .increment ? 0.5 : -0.5))
                }
                .accessibilityAction(named: "Type a value") { ui.openValueEntry(.outputGain) }
                .accessibilityAction(named: "Reset to unity") { model.reset(.outputGain) }
        }
    }

    private func nearest(_ value: Float) -> Float {
        // Unity has a wider notch, like a centre-detented fader.
        if abs(value) < 0.75 { return 0 }
        var best = detents[0]
        for detent in detents where abs(detent - value) < abs(best - value) { best = detent }
        return best
    }
}

// MARK: - Meters

/// Everything driven by the audio meters. It observes only the meter state,
/// so 30 Hz updates never redraw knobs or buttons.
private struct MeterLayer: View {
    @Environment(\.faceplate) private var geo
    @ObservedObject var state: StripMeterState
    let showInput: Bool
    let clearClip: () -> Void

    var body: some View {
        let m = state.meters
        ZStack(alignment: .topLeading) {
            column("meterL", level: showInput ? m.inputL : m.outputL)
            column("meterR", level: showInput ? m.inputR : m.outputR)
            // Lamps stay in place and only change opacity, so a lamp lighting
            // at 30 Hz never adds or removes a layer.
            ForEach(0..<KnobScale.gainReductionSteps.count, id: \.self) { index in
                FacePart(name: "lamp.gate\(index)").opacity(m.gate >= KnobScale.gainReductionSteps[index] ? 1 : 0)
                FacePart(name: "lamp.comp\(index)").opacity(m.compressor >= KnobScale.gainReductionSteps[index] ? 1 : 0)
            }
            FacePart(name: "lamp.headroom").opacity(m.headroom ? 1 : 0)
            FacePart(name: "lamp.clipL").opacity(m.clipL ? 1 : 0)
            FacePart(name: "lamp.clipR").opacity(m.clipR ? 1 : 0)
            readout("peakL", m.holdL)
            readout("peakR", m.holdR)
            // Touching the meters clears the clip warnings.
            Button(action: clearClip) {
                Color.clear.frame(width: geo.metersHit.width, height: geo.metersHit.height).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Output meters")
            .accessibilityValue(String(format: "Left %.1f, right %.1f dBFS%@",
                                       showInput ? m.inputL : m.outputL, showInput ? m.inputR : m.outputR,
                                       m.clipL || m.clipR ? ", clipped" : ""))
            .accessibilityHint("Double tap to clear the clip lights")
            .position(x: geo.metersHit.midX, y: geo.metersHit.midY)
        }
    }

    @ViewBuilder private func column(_ name: String, level: Float) -> some View {
        if let part = geo.parts[name], let image = FaceplateImages.part(name, geo) {
            let segments = geo.meterSegments
            // Light every segment whose printed level is reached.
            let lit = segments.filter { Float(KnobScale.meterDB(atY: Double($0) + 0.5, labels: geo.meterLabels)) <= level }
            if let top = lit.min() {
                let cut = max(part.frame.minY, top + 0.5 - geo.meterSegmentHalf)
                image.resizable()
                    .frame(width: part.frame.width, height: part.frame.height)
                    .mask(alignment: .bottom) {
                        Rectangle().frame(height: max(0, part.frame.maxY - cut))
                    }
                    .position(x: part.frame.midX, y: part.frame.midY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func readout(_ name: String, _ level: Float) -> some View {
        let rect = geo.readouts[name] ?? .zero
        return Text(level > -89 ? String(format: "%.1f", level) : "-- .-")
            .font(.custom("DBLCDTempBlack", size: 24))
            .foregroundColor(Color(red: 1, green: 0.13, blue: 0.2))
            .shadow(color: Color(red: 1, green: 0.05, blue: 0.1).opacity(0.7), radius: 3)
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: rect.width - 8, height: rect.height, alignment: .trailing)
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - Faceplate in use

private struct FaceplateKey: EnvironmentKey {
    static let defaultValue = FaceplateArt.pad
}

extension EnvironmentValues {
    /// The faceplate picture being shown (iPad or iPhone).
    var faceplate: FaceplateArt {
        get { self[FaceplateKey.self] }
        set { self[FaceplateKey.self] = newValue }
    }
}

// MARK: - Values and help

extension View {
    /// Hovering with a trackpad, mouse or Apple Pencil shows this control's
    /// help bubble while help is switched on.
    func helpSpot(_ id: String, _ ui: FaceplateUIState) -> some View {
        onHover { inside in
            if inside { ui.showHelp(id) } else { ui.hoverEnded(id) }
        }
    }
}

/// Where each control's help bubble points.
private enum HelpLayout {
    static func target(_ id: String, _ geo: FaceplateArt) -> CGRect? {
        if let knob = geo.knobs[id] {
            let r = knob.radius * 1.3
            return CGRect(x: knob.center.x - r, y: knob.center.y - r, width: r * 2, height: r * 2)
        }
        if let button = geo.buttons[id] { return button }
        if let key = geo.keys[id] { return key }
        if id == "play" { return geo.playKey }
        return geo.helpAreas[id]
    }

    /// Beside the control (right if there is room, else left); under it for
    /// the toolbar. Always kept on the faceplate.
    static func bubbleCenter(for rect: CGRect, width: CGFloat, height: CGFloat, top: CGFloat = 0,
                             _ geo: FaceplateArt) -> CGPoint {
        let size = geo.size
        if rect.maxY < (geo.railAroundIsland ? 150 : geo.isPhone ? 130 : 90) {
            let x = min(size.width - width / 2 - 8, max(width / 2 + 8, rect.midX))
            return CGPoint(x: x, y: max(top, rect.maxY) + 12 + height / 2)
        }
        var x = rect.maxX + 12 + width / 2
        if x + width / 2 > size.width - 8 { x = rect.minX - 12 - width / 2 }
        let y = min(size.height - height / 2 - 8, max(height / 2 + 8, rect.midY))
        return CGPoint(x: x, y: y)
    }

    static func estimatedHeight(_ text: String, width: CGFloat) -> CGFloat {
        let perLine = max(1, Int((width - 22) / 6.9))
        let lines = (text.count + perLine - 1) / perLine
        return 36 + CGFloat(lines) * 16
    }
}

/// Help areas for things that are not controls: the gain-reduction meters
/// and the headroom light. They only listen while help is on.
private struct HelpSpots: View {
    @Environment(\.faceplate) private var geo
    @ObservedObject var ui: FaceplateUIState
    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(["grMeters", "headroom"], id: \.self) { id in
                if let rect = HelpLayout.target(id, geo) {
                    Color.clear.frame(width: rect.width, height: rect.height)
                        .contentShape(Rectangle())
                        .onTapGesture { ui.showHelp(id) }
                        .helpSpot(id, ui)
                        .position(x: rect.midX, y: rect.midY)
                        .accessibilityHidden(true)
                }
            }
        }
        .allowsHitTesting(ui.helpEnabled)
    }
}

/// The always-on readouts under every knob and the fader.
private struct ValueChipLayer: View {
    @Environment(\.faceplate) private var geo
    @ObservedObject var model: StripModel
    @ObservedObject var ui: FaceplateUIState
    private var knobs: [StripParameter] { StripParameter.allCases.filter { geo.valueChips[$0.spec.identifier] != nil } }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(knobs, id: \.self) { parameter in
                if let centre = geo.valueChips[parameter.spec.identifier] {
                    ValueChip(text: ValueText.short(parameter, model.value(parameter)),
                              active: ui.activeValue == parameter, printed: geo.printedValueWindows)
                        .position(centre)
                }
            }
            ValueChip(text: ValueText.short(.outputGain, model.value(.outputGain)),
                      active: ui.activeValue == .outputGain, printed: geo.printedValueWindows)
                .position(geo.faderChip)
        }
        .allowsHitTesting(false)
    }
}

/// The "?" key: the picture's own key, lit amber while help is on.
private struct HelpKey: View {
    @Environment(\.faceplate) private var geo
    @ObservedObject var ui: FaceplateUIState
    var body: some View {
        let rect = geo.keys["help"] ?? .zero
        ZStack(alignment: .topLeading) {
            FacePart(name: ui.helpEnabled ? "key.help.lit" : "key.help")
            Text("?")
                .font(.system(size: 23, weight: .bold, design: .rounded))
                .foregroundColor(ui.helpEnabled ? Color(red: 0.42, green: 0.11, blue: 0.04)
                                 : geo.lightKeys ? Color(white: 0.17) : Color(white: 0.9))
                .shadow(color: .black.opacity(ui.helpEnabled || geo.lightKeys ? 0 : 0.6), radius: 1, x: 0, y: 1)
                .position(x: rect.midX, y: rect.midY + 1)
                .allowsHitTesting(false)
            Button {
                ui.helpEnabled.toggle()
                if ui.helpEnabled { ui.showHelp("help") }
            } label: {
                Color.clear.frame(width: rect.width + 6, height: rect.height + 8).contentShape(Rectangle())
            }
            .buttonStyle(PressShade(cornerRadius: 4))
            .helpSpot("help", ui)
            .accessibilityLabel("Help bubbles")
            .accessibilityValue(ui.helpEnabled ? "On" : "Off")
            .accessibilityHint(HelpCatalog.entry("help")?.text ?? "")
            .position(x: rect.midX, y: rect.midY)
        }
    }
}

/// The standalone app's play/pause for its loaded audio.
struct Playback {
    var isPlaying: Bool
    var toggle: () -> Void
}

/// Play/pause on the top rail: the picture's blank "?" key cap with a play or
/// pause symbol, lit amber while audio plays.
private struct PlayKey: View {
    @Environment(\.faceplate) private var geo
    @ObservedObject var ui: FaceplateUIState
    let playback: Playback

    var body: some View {
        let rect = geo.playKey
        let lit = playback.isPlaying
        ZStack(alignment: .topLeading) {
            if let cap = FaceplateImages.part(lit ? "key.help.lit" : "key.help", geo) {
                cap.resizable()
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .allowsHitTesting(false)
            }
            Image(systemName: lit ? "pause.fill" : "play.fill")
                .font(.system(size: 19, weight: .bold))
                .foregroundColor(lit ? Color(red: 0.42, green: 0.11, blue: 0.04)
                                 : geo.lightKeys ? Color(white: 0.17) : Color(white: 0.9))
                .shadow(color: .black.opacity(lit || geo.lightKeys ? 0 : 0.6), radius: 1, x: 0, y: 1)
                .position(x: rect.midX, y: rect.midY + 1)
                .allowsHitTesting(false)
            Button {
                playback.toggle()
                ui.showHelp("play")
            } label: {
                Color.clear.frame(width: rect.width + 6, height: rect.height + 8).contentShape(Rectangle())
            }
            .buttonStyle(PressShade(cornerRadius: 4))
            .helpSpot("play", ui)
            .accessibilityLabel(lit ? "Pause" : "Play")
            .accessibilityHint(HelpCatalog.entry("play")?.text ?? "")
            .position(x: rect.midX, y: rect.midY)
        }
    }
}

/// The help bubble (only while the "?" key is on).
private struct BubbleLayer: View {
    @Environment(\.faceplate) private var geo
    @ObservedObject var model: StripModel
    @ObservedObject var ui: FaceplateUIState
    /// The top of the faceplate that is showing (below the rail when its keys
    /// are in the iPhone's ears).
    var top: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let id = ui.helpTarget, let entry = HelpCatalog.entry(id), let rect = HelpLayout.target(id, geo) {
                let width: CGFloat = 236
                let height = HelpLayout.estimatedHeight(entry.text, width: width)
                FaceplateBubble(title: entry.title, text: entry.text, width: width)
                    .position(HelpLayout.bubbleCenter(for: rect, width: width, height: height, top: top, geo))
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: ui.helpTarget)
        .allowsHitTesting(false)
    }
}

/// The small window held open from the HPF or LPF knob: 12 or 24 dB/oct.
/// The HPF's window also offers going back to the EQ type's own slope.
private struct SlopeMenuLayer: View {
    @Environment(\.faceplate) private var geo
    @ObservedObject var model: StripModel
    @ObservedObject var ui: FaceplateUIState

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let parameter = ui.slopeMenu, let knob = geo.knobs[parameter.spec.identifier] {
                // Any touch outside the window closes it.
                Color.black.opacity(0.001)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .contentShape(Rectangle())
                    .onTapGesture { ui.slopeMenu = nil }
                    .accessibilityHidden(true)
                let width: CGFloat = 156, height: CGFloat = parameter == .hpf ? 150 : 112
                let x = min(geo.size.width - width / 2 - 8, knob.center.x + knob.radius + 14 + width / 2)
                let y = min(geo.size.height - height / 2 - 8, max(height / 2 + 8, knob.center.y))
                window(for: parameter)
                    .frame(width: width, height: height)
                    .position(x: x, y: y)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: ui.slopeMenu)
    }

    private func window(for parameter: StripParameter) -> some View {
        let high = parameter == .hpf
        let slope: StripParameter = high ? .hpfSlope : .lpfSlope
        return VStack(spacing: 6) {
            Text(high ? "HPF SLOPE" : "LPF SLOPE")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(Color(red: 0.93, green: 0.88, blue: 0.76))
            option("−12 dB/oct", slope, value: high ? 1 : 0)
            option("−24 dB/oct", slope, value: high ? 2 : 1)
            if high {
                // Brown 02's own high-pass is 12 dB/oct, Black 242's is 18.
                option(model.value(.eqType) > 0.5 ? "EQ TYPE −18" : "EQ TYPE −12", slope, value: 0)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.9)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.18), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 6, x: 0, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(high ? "High-pass slope" : "Low-pass slope")
    }

    private func option(_ title: String, _ slope: StripParameter, value: Float) -> some View {
        let selected = model.value(slope).rounded() == value
        return Button {
            model.set(slope, value)
            ui.slopeMenu = nil
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundColor(selected ? Color(red: 0.42, green: 0.11, blue: 0.04) : Color(white: 0.9))
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(RoundedRectangle(cornerRadius: 4)
                    .fill(selected ? Color(red: 1, green: 0.7, blue: 0.3) : Color.white.opacity(0.08)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The value box a 2.5 second hold opens over a knob or the fader: type an exact
/// value in the control's own units ("-6", "120 Hz", "2.5k", "400 ms",
/// "50%"). CEParameterSpec reads it, so it lands exactly as the knob, presets,
/// MIDI and the engine see it, clamped to the control's range. Enter applies;
/// Esc or a touch outside cancels; DEFAULT resets the control, as a double
/// tap does.
private struct ValueEntryLayer: View {
    @ObservedObject var model: StripModel
    @ObservedObject var ui: FaceplateUIState
    /// Where a control sits in this layer, in screen points.
    let anchor: (StripParameter) -> CGPoint?
    @State private var text = ""
    @State private var rejected = false
    /// The keyboard's frame in global points (nil when hidden).
    @State private var keyboard: CGRect?
    @FocusState private var focused: Bool

    private static let width: CGFloat = 168, height: CGFloat = 112
    private static let cream = Color(red: 0.93, green: 0.88, blue: 0.76)
    private static let amber = Color(red: 1, green: 0.7, blue: 0.3)

    var body: some View {
        GeometryReader { proxy in
            if let parameter = ui.valueEntry, let point = anchor(parameter) {
                ZStack(alignment: .topLeading) {
                    // Any touch outside the box cancels it.
                    Color.black.opacity(0.001)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .contentShape(Rectangle())
                        .onTapGesture { close() }
                        .accessibilityHidden(true)
                    box(parameter)
                        .frame(width: Self.width, height: Self.height)
                        .position(place(point, in: proxy))
                        .transition(.opacity)
                }
            }
        }
        .animation(.easeOut(duration: 0.15), value: ui.valueEntry)
        .onChange(of: ui.valueEntry) { parameter in
            text = ""
            rejected = false
            if parameter != nil { DispatchQueue.main.async { focused = true } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            keyboard = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboard = nil
        }
    }

    /// Over the control, kept on screen and above the keyboard.
    private func place(_ point: CGPoint, in proxy: GeometryProxy) -> CGPoint {
        let w = Self.width, h = Self.height, size = proxy.size, frame = proxy.frame(in: .global)
        var bottom = size.height
        // Only a docked keyboard across the screen moves it; a floating iPad
        // keyboard leaves the box where it is.
        if let keyboard, keyboard.height > 0, keyboard.width >= frame.width * 0.9, keyboard.minY > frame.minY {
            bottom = min(bottom, keyboard.minY - frame.minY)
        }
        bottom -= 8
        let x = min(size.width - w / 2 - 8, max(w / 2 + 8, point.x))
        let y = max(h / 2 + 8, min(bottom - h / 2, point.y))
        return CGPoint(x: x, y: y)
    }

    private func box(_ parameter: StripParameter) -> some View {
        VStack(spacing: 6) {
            Text(parameter.spec.name.uppercased())
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(Self.cream)
                .lineLimit(1).minimumScaleFactor(0.7)
            TextField("", text: $text,
                      prompt: Text(ValueText.short(parameter, model.value(parameter))).foregroundColor(Color(white: 0.5)))
                .font(.system(size: 17, weight: .semibold, design: .monospaced))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .keyboardType(.numbersAndPunctuation)
                .submitLabel(.done)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($focused)
                .onSubmit { apply(parameter) }
                .onChange(of: text) { _ in rejected = false }
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 4)
                    .stroke(rejected ? Self.amber : Color.white.opacity(0.18), lineWidth: 1))
                .accessibilityLabel("\(parameter.spec.name) value")
                .accessibilityValue(ValueText.long(parameter, model.value(parameter)))
            HStack(spacing: 6) {
                key("DEFAULT", lit: false) {
                    model.reset(parameter)
                    close()
                }
                key("ENTER", lit: true) { apply(parameter) }
            }
            // Esc on a hardware keyboard.
            Button("Cancel") { close() }
                .keyboardShortcut(.cancelAction)
                .frame(width: 0, height: 0).opacity(0)
                .accessibilityHidden(true)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.9)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.18), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 6, x: 0, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Type a value")
    }

    private func key(_ title: String, lit: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundColor(lit ? Color(red: 0.42, green: 0.11, blue: 0.04) : Color(white: 0.9))
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(RoundedRectangle(cornerRadius: 4).fill(lit ? Self.amber : Color.white.opacity(0.08)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// An empty box applies nothing; text with no number in it stays open
    /// with the field outlined so it can be corrected.
    private func apply(_ parameter: StripParameter) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty { close(); return }
        guard let value = parameter.spec.parsed(typed) else {
            rejected = true
            focused = true
            return
        }
        model.set(parameter, KnobScale.quantize(value, for: parameter))
        close()
    }

    private func close() {
        focused = false
        if let parameter = ui.valueEntry { ui.endValue(parameter) }
        ui.valueEntry = nil
    }
}

// MARK: - Preset files

private struct StripPresetDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var preset: StripPreset
    init(preset: StripPreset) { self.preset = preset }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        preset = try JSONDecoder().decode(StripPreset.self, from: data)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return FileWrapper(regularFileWithContents: try encoder.encode(preset))
    }
}
