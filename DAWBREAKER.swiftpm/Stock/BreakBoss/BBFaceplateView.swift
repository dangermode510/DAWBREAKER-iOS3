// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from BreakBoss. Renamed types: see Stock/BreakBoss/PORT_NOTES.md.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - The faceplate
//
// Tyrone's four Face 1 renders are the design (MODERN black, PLATINUM, VINTAGE, TEXTURE), each face
// with its own buttons, knobs and pads; pressing a mode button swaps the whole plate. The plates carry
// every label, button and pad, and this view only adds what has to move (knob pointers, the
// screen, the BPM digits, kit / preset names, lit / unlit buttons, pad flashes) and the touch
// areas. Positions come from Resources/KnockLayout.json, measured from the images.

struct BBFaceplateView: View {
    @ObservedObject var controller: KnockController
    /// Used by build-machine snapshots; normal app presentation follows the device idiom.
    var deviceOverride: FaceplateLayout.Device? = nil

    /// Build machine only: the offscreen renderer can't draw drop-down menus, so snapshots leave
    /// them out (they're invisible tap areas on the iPad anyway).
    static var snapshotMode = false

    @State private var editor: EditorTarget?
    @State private var showExport = false
    @State private var showMenu = false
    @State private var patternEditor: PatternTarget?
    @State private var namePrompt: NamePrompt?
    @State private var nameText = ""

    struct EditorTarget: Identifiable {
        let pad: Int
        let loop: Bool
        var id: Int { pad * 2 + (loop ? 1 : 0) }
    }

    struct PatternTarget: Identifiable {
        let loop: Int
        var pad: Int? = nil                     // a pad held in LOOP mode: its track opens selected
        var id: Int { loop }
    }

    enum NamePrompt: Identifiable {
        case preset, kit
        var id: Int { self == .preset ? 0 : 1 }
    }

    var body: some View {
        GeometryReader { geo in
            let mode = controller.mode
            let device = deviceOverride ?? .tablet          // iPad only for now
            if let layout = FaceplateLayout.forFace(controller.faceKey, device: device) ?? FaceplateLayout.forMode(mode, device: device) {
                let s = min(geo.size.width / layout.width, geo.size.height / layout.height)
                plate(layout, mode: mode, s: s)
                    .frame(width: layout.width * s, height: layout.height * s)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
            } else {
                Text("The faceplate artwork is missing from the app.")
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // the instrument stays underneath the menu, out of VoiceOver while it's open
        .accessibilityHidden(showMenu)
        .bbMenuHost()
        // the BreaKing menu: a window over the faceplate, not a sheet (Tyrone's popup kit, Oct 26)
        .overlay { if showMenu { MenuView(controller: controller, close: { showMenu = false }) } }
        .background(Color.black.ignoresSafeArea())
        .background(spaceBar)
        .sheet(item: $editor) { target in
            if target.loop {
                LoopEditorView(controller: controller, loop: target.pad)
            } else {
                PadEditorView(controller: controller, pad: target.pad)
            }
        }
        .sheet(isPresented: $showExport) { ExportView(controller: controller) }
        .fullScreenCover(item: $patternEditor) { target in SequencerView(controller: controller, loop: target.loop, selectPad: target.pad) }
        .onAppear {
            // Build-machine UI check only: open straight on the sequencer.
            if ProcessInfo.processInfo.environment["BREAKBOSS_OPEN_SEQUENCER"] == "1" && patternEditor == nil {
                patternEditor = PatternTarget(loop: 0)
            }
        }
        // the tutorial walks across both faces: its Face 2 steps open the sequencer, its Face 1 steps close it
        .onReceive(TutorialGuide.shared.$index) { i in
            guard let i, TutorialStep.all.indices.contains(i) else { return }
            if TutorialStep.all[i].surface == .face2 {
                if patternEditor == nil { openFace2() }
            } else if patternEditor != nil {
                patternEditor = nil
            }
        }
        .alert(namePrompt == .kit ? "Save Kit" : "Save Preset", isPresented: Binding(
            get: { namePrompt != nil }, set: { if !$0 { namePrompt = nil } })) {
            TextField("Name", text: $nameText)
            Button("Save") {
                if namePrompt == .kit { controller.saveKit(as: nameText) } else { controller.savePreset(as: nameText) }
                namePrompt = nil
            }
            Button("Cancel", role: .cancel) { namePrompt = nil }
        } message: {
            Text(namePrompt == .kit ? "Saves the 12 pads (your samples and pad settings) as a kit."
                                    : "Saves the whole faceplate: mode, knobs, kit and loops.")
        }
    }

    /// Face 2 opens on the loop that's playing, otherwise the one PLAY starts.
    private func openFace2(selecting pad: Int? = nil) {
        let current = Int(controller.meters.status[1])
        patternEditor = PatternTarget(loop: (0..<Pad.count).contains(current) ? current : controller.screenPattern, pad: pad)
    }

    /// Space bar (hardware keyboard) = PLAY / STOP in the standalone app. In a DAW the space
    /// bar belongs to the DAW, so the plug-in leaves it alone.
    @ViewBuilder private var spaceBar: some View {
        if !controller.isPlugin && patternEditor == nil && !showMenu {
            Button("") { controller.playPressed() }
                .keyboardShortcut(.space, modifiers: [])
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }

    // MARK: Layout

    @ViewBuilder
    private func plate(_ L: FaceplateLayout, mode: SoundMode, s: CGFloat) -> some View {
        let sfx = controller.faceKey
        ZStack(alignment: .topLeading) {
            Image(L.plateImageName(face: sfx))
                .resizable()
                .interpolation(.high)
                .frame(width: L.width * s, height: L.height * s)
            // Shadow tilt (Tyrone, Oct 31, from MS26): the knob and pad shadows follow the iPad's tilt,
            // on the plate under the pointers and pad lights; empty at the usual angle (TiltShadows.swift)
            if !BBFaceplateView.snapshotMode {
                TiltShadows(layout: L, scale: s, active: patternEditor == nil)
                    .frame(width: L.width * s, height: L.height * s)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            // The BreaKing logo is in the picture; this only names it for VoiceOver and the UI tests.
            Color.white.opacity(0.001)
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel(BrandLogo.name)
                .accessibilityIdentifier("brandLogo")
                .place(L.logoRect ?? [600, 1004, 850, 1042], s)
            // each part erased to a plain view so Face 1's type can't nest deep enough to overflow the
            // stack in the TestFlight app (the SAMPLER window's b120 crash)
            ZStack(alignment: .topLeading) { topLeft(L, sfx: sfx, s: s) }.erased()
            ZStack(alignment: .topLeading) { knobs(L, sfx: sfx, s: s) }.erased()
            ZStack(alignment: .topLeading) { transport(L, sfx: sfx, s: s) }.erased()
            ZStack(alignment: .topLeading) { windows(L, s: s) }.erased()
            ZStack(alignment: .topLeading) { pads(L, s: s) }.erased()
            // the slider and power button on top of every other part, so nothing can sit over them
            ZStack(alignment: .topLeading) { faceKeys(L, sfx: sfx, s: s) }.erased()
            // the tutorial's lit part and card, over the face's own art (Tyrone, Oct 20)
            TutorialOverlay(surface: .face1, art: CGSize(width: L.width, height: L.height), scale: s, finish: sfx) { $0.face1(L) }
        }
        // the value of the knob being turned, lit over it (Tyrone, Oct 29); nothing shows at rest,
        // so the plate looks exactly like its picture
        .overlayPreferenceValue(KnobHUDKey.self) { entries in
            GeometryReader { g in
                ForEach(entries.indices, id: \.self) { i in
                    let r = g[entries[i].anchor]
                    KnobHUDView(hud: entries[i].hud, accent: FaceLight.of(sfx).glow, scale: s * 1.25)
                        .position(x: min(max(r.midX, 90 * s), g.size.width - 90 * s), y: max(r.minY - 18 * s, 30 * s))
                }
            }
            .environment(\.seqFinish, sfx)
            .allowsHitTesting(false)
        }
    }

    /// Screen, ONE-SHOT / LOOP and the three mode buttons (each mode is its own faceplate).
    @ViewBuilder
    private func topLeft(_ L: FaceplateLayout, sfx: String, s: CGFloat) -> some View {
        ScopeView(controller: controller, scale: s)
            .place(L.scope, s)
        if controller.playMode == .oneShot {
            Image(L.overlayName("oneshot_on", sfx)).resizable().place(L.oneShotButton, s)
            Image(L.overlayName("loop_off", sfx)).resizable().place(L.loopButton, s)
        }
        hit(L.oneShotButton, s) { controller.selectPlayMode(.oneShot) }
        hit(L.loopButton, s) { controller.selectPlayMode(.loop) }
        ForEach(SoundMode.allCases, id: \.rawValue) { m in
            if let r = L.modeButtons[m.assetSuffix] {
                if m == .modern && !BBFaceplateView.snapshotMode {
                    // hold MODERN to pick its face, Default or Platinum, without going into MENU (Tyrone, Oct 24)
                    PressGlow().bbHoldMenu(title: "Faces", finish: sfx, id: "modeModern", tap: { controller.selectMode(m) }) {
                        FacePickerPanel(controller: controller)
                    }
                    .place(r, s)
                } else {
                    hit(r, s) { controller.selectMode(m) }
                }
            }
        }
    }

    /// The 14 knobs and the CLIPPER button.
    @ViewBuilder
    private func knobs(_ L: FaceplateLayout, sfx: String, s: CGFloat) -> some View {
        // the bottom row is the mode's FX section: Vintage and Texture print their own knobs there
        let mode = controller.mode
        ForEach(BBKnobControl.order, id: \.rawValue) { p in
            if let k = L.knobs[p.id] {
                BBKnobControl(controller: controller, param: TrackFX.face1(p, mode), knob: k, scale: s)
                    .id("\(p.id).\(mode.rawValue)")
            }
        }
        if controller.value(.clipper) < 0.5 {
            Image(L.overlayName("clipper_off", sfx)).resizable().place(L.clipperRect, s)
        }
        hit(L.clipperRect, s) { controller.toggle(.clipper) }
        hit(L.exportRect, s) { showExport = true }
        if let r = L.editorRect {
            hit(r, s) { openFace2() }
        }
        hit(L.menuRect, s) { showMenu = true }
        // RECORD (left of the piano-roll button): a 1- or 2-bar count-in, then the pads record
        if let r = L.recordRect {
            RecordButtonView(controller: controller, face: sfx, scale: s).place(r, s)
        }
    }

    /// Face 2's key on Face 1 (Tyrone, Oct 20) and the power button beside it (Oct 21), bottom left.
    /// Nov 2 (Tyrone: "the slider needs to slide back LIKE IT WAS BEFORE", and power must work):
    /// where the plate prints them, they are the plate's own knob and cap cut from his picture
    /// (tools/faceplate_art/face1/slider_parts.py). At rest nothing is drawn over the plate; under a
    /// finger the knob slides along its slot and springs home, and the power cap presses in.
    @ViewBuilder
    private func faceKeys(_ L: FaceplateLayout, sfx: String, s: CGFloat) -> some View {
        if !BBFaceplateView.snapshotMode {
            if L.sliderRect != nil {
                PlateFaceSlider(face: sfx, scale: s, glow: FaceLight.of(sfx).glow) { openFace2() }
            } else {
                BBFaceSlider(scale: s, color: FaceLight.of(sfx).glow, id: "faceSlider1", label: "Slide right to open Face 2") { openFace2() }
                    .environment(\.seqFinish, sfx)
                    .place([125, 1004, 235, 1040], s)
            }
            if L.powerRect != nil {
                PlatePowerButton(face: sfx, scale: s, on: controller.powerOn) { controller.togglePower() }
            } else {
                BBPowerButton(on: controller.powerOn, scale: s, color: FaceLight.of(sfx).glow, id: "powerButton1", flush: true) { controller.togglePower() }
                    .environment(\.seqFinish, sfx)
                    .place([245, 1004, 281, 1040], s)
            }
        }
    }

    /// PLAY, BPM, TEMPO SYNC, FOLLOW DAW, dice.
    @ViewBuilder
    private func transport(_ L: FaceplateLayout, sfx: String, s: CGFloat) -> some View {
        PlayButtonView(controller: controller, image: L.overlayName("play_on", sfx), rect: L.playRect, scale: s)
        BPMDisplay(controller: controller, layout: L, scale: s)
        if controller.value(.tempoSync) < 0.5 { Image(L.overlayName("led_off", sfx)).resizable().place(L.leds.tempoSyncRect, s) }
        if controller.value(.followDAW) < 0.5 { Image(L.overlayName("led_off", sfx)).resizable().place(L.leds.followDAWRect, s) }
        hit(ledHitRect(L, L.leds.tempoSyncRect), s, grow: 0) { controller.toggle(.tempoSync) }
        hit(ledHitRect(L, L.leds.followDAWRect), s, grow: 0) { controller.toggle(.followDAW) }
        hit(L.diceRect, s) { controller.dice() }
    }

    /// KITS and PRESETS windows, and SAVE.
    @ViewBuilder
    private func windows(_ L: FaceplateLayout, s: CGFloat) -> some View {
        NameWindow(text: controller.loadingKit ? "LOADING..." : controller.kitDisplayName,
                   textRect: L.kitText, color: L.textColor, scale: s)
        if !BBFaceplateView.snapshotMode { kitsMenu(L, s: s) }
        NameWindow(text: controller.state.presetName,
                   textRect: L.presetText,
                   color: L.textColor, scale: s)
        if !BBFaceplateView.snapshotMode { presetsMenu(L, s: s) }
        hit(L.saveRect, s) {
            nameText = controller.state.presetName == "INIT" ? "" : controller.state.presetName.capitalized
            namePrompt = .preset
        }
    }

    /// The 12 pads.
    private func pads(_ L: FaceplateLayout, s: CGFloat) -> some View {
        ForEach(0..<L.pads.count, id: \.self) { i in
            PadView(controller: controller, pad: L.padIndex(forLayoutPosition: i), rect: L.pads[i], scale: s) { loopMode in
                // LOOP mode: hold opens the Drum Sequencer on this pad's track; ONE-SHOT: the pad sound panel
                if loopMode { openFace2(selecting: L.padIndex(forLayoutPosition: i)) }
                else { editor = EditorTarget(pad: L.padIndex(forLayoutPosition: i), loop: false) }
            }
            // (a sound or MIDI file dropped on a pad loads there: PadView's own drop target)
        }
    }

    /// LED plus its printed label (the overlay rect plus label is about 5 overlay-widths).
    private func ledHitRect(_ L: FaceplateLayout, _ r: [Double]) -> [Double] {
        let w = r[2] - r[0]
        return [r[0], r[1], r[0] + w * 5, r[3]]
    }

    /// `grow`: art pixels past the printed button on every side, so a fingertip landing on its edge
    /// still presses it (the plate's buttons sit at least 7 px apart; the two lamps only 5, so they don't grow).
    private func hit(_ r: [Double], _ s: CGFloat, grow: Double = 3, action: @escaping () -> Void) -> some View {
        PressableArea(action: action).place([r[0] - grow, r[1] - grow, r[2] + grow, r[3] + grow], s)
    }

    // MARK: Menus

    /// KITS and PATTERNS (Tyrone, Oct 21): the hardware panels, the same as Face 2's, opening from the
    /// name windows in this face's metal and light. Face 1 keeps what its browsers had: picking a kit
    /// plays its kick, INIT tops the patterns, and your own kits and presets can be saved and deleted.
    private func kitsMenu(_ L: FaceplateLayout, s: CGFloat) -> some View {
        PressGlow().bbHardwarePlaced(L.kitBox, s, title: "Kits", finish: controller.faceKey) {
            KitBrowserPanel(controller: controller, audition: true,
                            saveAs: { nameText = controller.state.userKit ?? ""; namePrompt = .kit }, allowDelete: true)
        }
    }

    private func presetsMenu(_ L: FaceplateLayout, s: CGFloat) -> some View {
        PressGlow().bbHardwarePlaced(L.presetBox, s, title: "Patterns", finish: controller.faceKey) {
            PatternBrowserPanel(controller: controller, showInit: true, allowDelete: true)
        }
    }
}

// MARK: - Dropping sound files on pads (faceplate pads and drum roll channels)

extension KnockController {
    /// Loads a dropped audio file onto a pad (WAV, AIFF, CAF, MP3, M4A, FLAC…).
    func importDropped(_ providers: [NSItemProvider], toPad pad: Int) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                if let url { DispatchQueue.main.async { self?.importSample(url, toPad: pad) } }
            }
            return true
        }
        guard provider.hasItemConformingToTypeIdentifier(UTType.audio.identifier) else { return false }
        provider.loadFileRepresentation(forTypeIdentifier: UTType.audio.identifier) { [weak self] url, _ in
            guard let url else { return }
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: copy)
            try? FileManager.default.copyItem(at: url, to: copy)
            DispatchQueue.main.async { self?.importSample(copy, toPad: pad) }
        }
        return true
    }
}

// MARK: - Placement helpers

extension View {
    /// Sizes and places a view over a rectangle given in faceplate pixels.
    func place(_ r: [Double], _ s: CGFloat) -> some View {
        let rect = FaceplateLayout.rect(r)
        return self
            .frame(width: rect.width * s, height: rect.height * s)
            .position(x: rect.midX * s, y: rect.midY * s)
    }
}

/// RECORD on the faceplate: the face's own button with its dot (in the plate). Tap: count-in
/// (1 or 2 bars of clicks), then the pattern plays and every pad you hit lands in it. The count-in
/// beats show on the button; it glows in the face's light while recording. Tap again to stop.
struct RecordButtonView: View {
    @ObservedObject var controller: KnockController
    let face: String
    let scale: CGFloat

    var body: some View {
        let light = FaceLight.of(face).glow
        let counting = controller.countingIn
        Button {
            controller.toggleRecordPads()
        } label: {
            ZStack {
                Color.white.opacity(0.001)
                if counting {
                    Image("rec_blank_\(face)").resizable()
                    Text("\(controller.countInBeatsLeft)").font(.system(size: 17 * scale, weight: .bold, design: .rounded)).foregroundColor(light)
                }
                if controller.recording {
                    RoundedRectangle(cornerRadius: 6 * scale).stroke(light, lineWidth: 2.5 * scale)
                        .shadow(color: light.opacity(0.8), radius: 6 * scale)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(SeqPress())
        .accessibilityLabel("Record")
    }
}

/// Each face's light, taken off its picture (the scope trace and lamps): red on Modern Black and
/// Platinum, blue on Texture, amber on Vintage.
struct FaceLight {
    let core: Color
    let glow: Color
    /// The two colours as 0...1 RGB, for blending between them.
    let coreRGB: SIMD3<Double>
    let glowRGB: SIMD3<Double>

    init(core: SIMD3<Double>, glow: SIMD3<Double>) {
        coreRGB = core / 255; glowRGB = glow / 255
        self.core = Color(red: coreRGB.x, green: coreRGB.y, blue: coreRGB.z)
        self.glow = Color(red: glowRGB.x, green: glowRGB.y, blue: glowRGB.z)
    }

    static func of(_ face: String) -> FaceLight {
        switch face {
        case "texture": return FaceLight(core: [189, 236, 254], glow: [24, 100, 220])
        case "vintage": return FaceLight(core: [255, 250, 185], glow: [236, 186, 72])
        case "platinum": return FaceLight(core: [253, 159, 90], glow: [214, 50, 22])
        default: return FaceLight(core: [255, 198, 142], glow: [232, 52, 24])
        }
    }

    /// Between the face's two colours: 0 = its deep glow, 1 = its bright core.
    func blend(_ t: Double) -> Color {
        let c = glowRGB + (coreRGB - glowRGB) * min(1, max(0, t))
        return Color(red: c.x, green: c.y, blue: c.z)
    }
}

/// Face 1's slider where the plate prints it (Nov 2): the plate's own knob (cut from his picture)
/// slides along the slot under the finger, the slot lighting up in the face's colour as it goes;
/// past halfway (or a tap on the slot's right half) it runs to the end and Face 2 opens, otherwise
/// it springs home. At rest nothing is drawn, so the plate is exactly his picture.
/// Art px (Plate_*.png, 1450 x 1085): see slider_parts.py.
struct PlateFaceSlider: View {
    let face: String
    let scale: CGFloat
    let glow: Color
    let open: () -> Void
    @State private var travel: CGFloat = 0          // art px the knob has moved right
    @State private var leaving = false
    /// The knob is drawn over the plate only while it's away from home (moving or springing back).
    @State private var shown = false
    @State private var homeToken = 0

    static let touch: [Double] = [183, 950, 361, 1017]     // the slot, +3 px all round
    static let slot: [Double] = [186, 953, 358, 1011]
    static let slotPatch: [Double] = [184, 950, 248, 1016]
    static let knob: [Double] = [188, 956, 241, 1009]
    static let maxTravel: CGFloat = 112                     // knob centre 214.5 -> 326.5, the slot's right end

    var body: some View {
        let t = travel / Self.maxTravel
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if shown {
                    Image("slider_slot_\(face)").resizable().interpolation(.high).place(Self.slotPatch, scale)
                    // the slot lights in the face's colour behind the knob as it travels
                    Capsule().fill(glow.opacity(0.28 * Double(t)))
                        .place([Self.slot[0] + 3, Self.slot[1] + 3, Self.slot[2] - 3, Self.slot[3] - 3], scale)
                    Image("slider_knob_\(face)").resizable().interpolation(.high)
                        .shadow(color: .black.opacity(0.55), radius: 3 * scale, x: 1.5 * scale, y: 2 * scale)
                        .place(Self.knob, scale)
                        .offset(x: travel * scale)
                }
            }
            .allowsHitTesting(false)
            Color.white.opacity(0.001)
                .contentShape(Rectangle())
                .highPriorityGesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard !leaving else { return }
                        if !shown { shown = true }
                        homeToken += 1
                        // the knob follows the finger 1:1 (in art px)
                        travel = min(Self.maxTravel, max(0, g.translation.width / scale))
                    }
                    .onEnded { g in
                        guard !leaving else { return }
                        let w = (Self.touch[2] - Self.touch[0]) * Double(scale)
                        let tapRight = abs(g.translation.width) < 4 && Double(g.location.x) > w / 2
                        if travel > Self.maxTravel * 0.5 || tapRight {
                            leaving = true
                            withAnimation(.easeOut(duration: 0.15)) { travel = Self.maxTravel }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) {
                                open()
                                // Face 1 stays under Face 2: the knob is home when it's seen again
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                    var tx = Transaction(); tx.disablesAnimations = true
                                    withTransaction(tx) { travel = 0; shown = false; leaving = false }
                                }
                            }
                        } else {
                            // springs home with a little bounce (damped enough not to pass its stop)
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) { travel = 0 }
                            // the plate's own knob takes over once the spring has settled
                            let token = homeToken
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                                if homeToken == token && travel == 0 { shown = false }
                            }
                        }
                    })
                .accessibilityElement()
                .accessibilityIdentifier("faceSlider1")
                .accessibilityLabel("Slide right to open Face 2")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { open() }
                .place(Self.touch, scale)
        }
    }
}

/// Face 1's power button where the plate prints it (Nov 2): the plate's own cap (cut from his
/// picture) presses in under the finger and springs back; off, its light goes out. Toggles on
/// touch-up inside, like a real button.
struct PlatePowerButton: View {
    let face: String
    let scale: CGFloat
    let on: Bool
    let toggle: () -> Void
    @State private var down = false

    static let touch: [Double] = [107, 946, 178, 1017]     // the cap, +3 px all round
    static let cap: [Double] = [110, 949, 175, 1014]

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
            if down {
                // the cut round the cap shows as it goes in
                Circle().fill(Color.black.opacity(0.85)).place(Self.cap, scale)
                Image("power_cap_\(face)").resizable().interpolation(.high)
                    .brightness(-0.08)
                    .scaleEffect(0.93)
                    .place(Self.cap, scale)
            }
            // off: the plate's lit button goes dark
            Circle().fill(Color.black.opacity(on ? 0 : 0.62))
                .place([Self.cap[0] + 2, Self.cap[1] + 2, Self.cap[2] - 2, Self.cap[3] - 2], scale)
            }
            .animation(.easeOut(duration: 0.08), value: down)
            .animation(.easeOut(duration: 0.18), value: on)
            .allowsHitTesting(false)
            Color.white.opacity(0.001)
                .contentShape(Circle())
                .highPriorityGesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !down { down = true } }
                    .onEnded { g in
                        down = false
                        let size = (Self.touch[2] - Self.touch[0]) * Double(scale)
                        let inside = g.location.x >= 0 && g.location.y >= 0 && Double(g.location.x) <= size && Double(g.location.y) <= size
                        if inside { toggle() }
                    })
                .accessibilityElement()
                .accessibilityIdentifier("powerButton1")
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(on ? "Power on: tap to turn the sequencer and pads off" : "Power off: tap to turn the sequencer and pads on")
                .accessibilityAction { toggle() }
                .place(Self.touch, scale)
        }
    }
}

/// An invisible button that darkens a little while pressed (like a real button going in).
struct PressableArea: View {
    /// Held for half a second (optional): this instead of `action`.
    var longAction: (() -> Void)? = nil
    let action: () -> Void
    @State private var down = false
    @State private var downAt = Date()

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Color.black.opacity(down ? 0.3 : 0.001))
            .scaleEffect(down ? 0.96 : 1)
            .animation(.easeOut(duration: 0.08), value: down)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !down { down = true; downAt = Date() } }
                    .onEnded { g in
                        down = false
                        guard abs(g.translation.width) < 40 && abs(g.translation.height) < 40 else { return }
                        if let longAction, Date().timeIntervalSince(downAt) > 0.5 { longAction() } else { action() }
                    }
            )
    }
}

// MARK: - Knobs

/// How heavy the knobs turn (Tyrone, Oct 28: "they feel AI"): a long throw like a real pot, and
/// the first few points of a drag only take up the slack, so a touch never nudges the value.
enum KnobFeel {
    /// Points of drag for the whole travel: Face 1's big knobs, and the smaller ones elsewhere.
    static let face1: CGFloat = 560
    static let small: CGFloat = 400
    static let slack: CGFloat = 5

    static func delta(_ t: CGSize, travel: CGFloat) -> Float {
        let raw = -t.height + t.width * 0.6
        let moved = raw > 0 ? max(0, raw - slack) : min(0, raw + slack)
        return Float(moved / travel)
    }
}

extension View {
    /// A mouse wheel or a two-finger trackpad scroll over a knob turns it (iPad with a mouse or a
    /// Magic Keyboard): scrolling up or right turns it up, the same way and weight as a drag.
    /// Fingers on the glass never start it, so touch keeps the knob's own drag. `turned` gets how far
    /// the scroll has gone since it began, and true once it ends.
    @ViewBuilder func scrollTurn(_ turned: @escaping (CGSize, Bool) -> Void) -> some View {
        if #available(iOS 18.0, *) {
            gesture(ScrollTurnRecognizer(turned: turned))
        } else {
            self
        }
    }
}

@available(iOS 18.0, *)
private struct ScrollTurnRecognizer: UIGestureRecognizerRepresentable {
    let turned: (CGSize, Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.allowedScrollTypesMask = .all
        g.maximumNumberOfTouches = 0   // scroll events only, no fingers
        g.delegate = context.coordinator
        return g
    }

    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let t = g.translation(in: nil)
        let size = CGSize(width: t.x, height: t.y)
        switch g.state {
        case .began, .changed: turned(size, false)
        case .ended, .cancelled, .failed: turned(size, true)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// Over a knob in a scrolling rack, the scroll turns the knob instead of moving the rack.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }
    }
}

struct BBKnobControl: View {
    @ObservedObject var controller: KnockController
    let param: KParam
    let knob: FaceplateLayout.Knob
    let scale: CGFloat
    @State private var start: Float?
    @State private var showHUD = false
    @State private var hudRelease = 0
    @State private var lastTap: Date?

    static let order: [KParam] = [.pitch, .tune, .bounce, .velocity, .filter, .clipDrive, .output,
                                  .boost, .punch, .analogEQ, .grit, .shine, .tighten, .noise]

    /// Pointer travel: 135° either side of straight up, like the printed scale.
    static func angle(_ v: Float) -> Double { -135 + 270 * Double(v) }

    var body: some View {
        let r = knob.r * scale
        let v = controller.value(param)
        let width = knob.pointerWidth ?? 0.13
        ZStack {
            Circle().fill(Color.white.opacity(0.001))
            KnobPointer(angle: BBKnobControl.angle(v), inner: knob.pointerInner, outer: knob.pointerOuter, width: width)
                .fill(Color(white: 0.04))
                .frame(width: r * 2, height: r * 2)
            KnobPointer(angle: BBKnobControl.angle(v), inner: knob.pointerInner, outer: knob.pointerOuter, width: width)
                .stroke(Color.white.opacity(0.18), lineWidth: max(0.5, 0.7 * scale))
                .frame(width: r * 2, height: r * 2)
        }
        // the knob's name and value in a lit readout over it while it turns (Tyrone, Oct 29), the
        // same as Face 2's; it goes a moment after the finger lifts, leaving the plate as drawn
        .anchorPreference(key: KnobHUDKey.self, value: .bounds) { a in
            guard showHUD else { return [] }
            return [KnobHUDEntry(hud: KnobHUD(title: SequencerView.fxLabel(param), value: param.text(v)), anchor: a)]
        }
        // a fingertip-sized grip round the cap (it reaches most of the way to the next knob)
        .frame(width: r * 3.2, height: r * 3.2)
        .contentShape(Circle())
        // takes the touch the moment a finger lands (no dead zone before it grabs), and counts the
        // double tap itself: a separate tap gesture made SwiftUI wait to tell a drag from a tap
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if start == nil { start = v }
                    if !showHUD { showHUD = true }
                    hudRelease += 1
                    // Up or right turns it up, with a real pot's weight (KnobFeel)
                    let delta = KnobFeel.delta(g.translation, travel: KnobFeel.face1)
                    controller.set(param, (start ?? v) + delta)
                }
                .onEnded { g in
                    let isTap = abs(g.translation.width) < 6 && abs(g.translation.height) < 6
                    if isTap, let t = lastTap, Date().timeIntervalSince(t) < 0.35 {
                        controller.resetKnob(param)
                        lastTap = nil
                    } else {
                        lastTap = isTap ? Date() : nil
                    }
                    start = nil
                    releaseHUD()
                }
        )
        // mouse wheel / trackpad scroll turns it too, with the same weight and readout
        .scrollTurn { t, ended in
            if start == nil { start = v }
            if !showHUD { showHUD = true }
            hudRelease += 1
            controller.set(param, (start ?? v) + KnobFeel.delta(t, travel: KnobFeel.face1))
            if ended {
                start = nil
                releaseHUD()
            }
        }
        .position(x: knob.x * scale, y: knob.y * scale)
        .accessibilityLabel(param.name)
        .accessibilityValue(param.text(v))
    }
}

extension BBKnobControl {
    /// The readout goes a moment after the knob is let go.
    fileprivate func releaseHUD() {
        hudRelease += 1
        let token = hudRelease
        DispatchQueue.main.asyncAfter(deadline: .now() + KnobHUD.linger) {
            if hudRelease == token { withAnimation(.easeOut(duration: 0.2)) { showHUD = false } }
        }
    }
}

/// The black notch on the knob cap.
struct KnobPointer: Shape {
    let angle: Double
    let inner: Double
    let outer: Double
    let width: Double

    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) / 2
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let notch = CGRect(x: -r * width / 2, y: -r * outer, width: r * width, height: r * (outer - inner))
        // fully rounded: the new caps print a round dot (a line's ends come out round too)
        var p = Path(roundedRect: notch, cornerRadius: r * min(width, outer - inner) / 2)
        let t = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: angle * .pi / 180)
        p = p.applying(t)
        return p
    }
}

// MARK: - Name windows (KITS / PRESETS)

struct NameWindow: View {
    let text: String
    let textRect: [Double]
    let color: [Double]
    let scale: CGFloat

    var body: some View {
        let h = (textRect[3] - textRect[1])
        Text(text.uppercased())
            .font(.system(size: h * 1.32 * scale, weight: .regular, design: .monospaced))
            .tracking(0.6 * scale)
            .foregroundColor(Color(red: color[0] / 255, green: color[1] / 255, blue: color[2] / 255))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(width: (textRect[2] - textRect[0]) * scale, height: h * 1.8 * scale, alignment: .center)
            .position(x: (textRect[0] + textRect[2]) / 2 * scale, y: (textRect[1] + textRect[3]) / 2 * scale)
            .allowsHitTesting(false)
    }
}

// MARK: - BPM (seven-segment digits next to the printed "BPM")

struct BPMDisplay: View {
    @ObservedObject var controller: KnockController
    let layout: FaceplateLayout
    let scale: CGFloat
    @State private var startBPM: Double?

    var body: some View {
        let d = layout.bpmDigits
        let box = layout.bpmBox
        let color = Color(red: layout.textColor[0] / 255, green: layout.textColor[1] / 255, blue: layout.textColor[2] / 255)
        ZStack(alignment: .topLeading) {
            // redrawn when the tempo moves (controller.shownBPM), not on a clock of its own
            Group {
                let bpm = Int(controller.liveTempo.rounded())
                // Right-aligned up to just before the printed "BPM".
                let right = layout.bpmLabelX - 7
                let left = box[0] + 12
                SevenSegment(number: bpm, digits: 3, color: color)
                    .frame(width: (right - left) * scale, height: (d[3] - d[1]) * scale)
                    .position(x: (left + right) / 2 * scale, y: (d[1] + d[3]) / 2 * scale)
            }
            .allowsHitTesting(false)
            Rectangle()
                .fill(Color.white.opacity(0.001))
                .contentShape(Rectangle())
                .place(box, scale)
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { g in
                            guard !controller.tempoIsExternal else { return }
                            if startBPM == nil { startBPM = controller.state.bpm }
                            controller.setBPM((startBPM ?? 120) - Double(g.translation.height) / 5)
                            controller.readout = Readout(title: "TEMPO", value: "\(Int(controller.state.bpm.rounded())) BPM", time: Date())
                        }
                        .onEnded { _ in startBPM = nil }
                )
                .onTapGesture(count: 2) {
                    guard !controller.tempoIsExternal else { return }
                    controller.setBPM(controller.kitDefinition.tempo)
                    controller.readout = Readout(title: "TEMPO", value: "KIT TEMPO \(Int(controller.kitDefinition.tempo)) BPM", time: Date())
                }
        }
    }
}

/// Thin seven-segment digits, right-aligned, blank leading zeros.
struct SevenSegment: View {
    let number: Int
    let digits: Int
    let color: Color

    // Segments a b c d e f g for 0-9
    static let map: [[Bool]] = [
        [true, true, true, true, true, true, false], [false, true, true, false, false, false, false],
        [true, true, false, true, true, false, true], [true, true, true, true, false, false, true],
        [false, true, true, false, false, true, true], [true, false, true, true, false, true, true],
        [true, false, true, true, true, true, true], [true, true, true, false, false, false, false],
        [true, true, true, true, true, true, true], [true, true, true, true, false, true, true]
    ]

    var body: some View {
        Canvas { ctx, size in
            let n = max(0, min(number, Int(pow(10, Double(digits))) - 1))
            let chars = Array(String(n))
            let h = size.height
            let cell = min(size.width / CGFloat(digits), h * 0.58)
            let w = cell * 0.78
            let t = max(1.2, h * 0.11)
            let origin = size.width - cell * CGFloat(digits)
            for (i, ch) in chars.enumerated() {
                guard let value = ch.wholeNumberValue else { continue }
                let x0 = origin + CGFloat(digits - chars.count + i) * cell + (cell - w) / 2
                let segs = SevenSegment.map[value]
                func bar(_ rect: CGRect) { ctx.fill(Path(roundedRect: rect, cornerRadius: t / 2), with: .color(color)) }
                let mid = h / 2
                if segs[0] { bar(CGRect(x: x0 + t * 0.6, y: 0, width: w - t * 1.2, height: t)) }
                if segs[1] { bar(CGRect(x: x0 + w - t, y: t * 0.6, width: t, height: mid - t * 0.9)) }
                if segs[2] { bar(CGRect(x: x0 + w - t, y: mid + t * 0.3, width: t, height: mid - t * 0.9)) }
                if segs[3] { bar(CGRect(x: x0 + t * 0.6, y: h - t, width: w - t * 1.2, height: t)) }
                if segs[4] { bar(CGRect(x: x0, y: mid + t * 0.3, width: t, height: mid - t * 0.9)) }
                if segs[5] { bar(CGRect(x: x0, y: t * 0.6, width: t, height: mid - t * 0.9)) }
                if segs[6] { bar(CGRect(x: x0 + t * 0.6, y: mid - t / 2, width: w - t * 1.2, height: t)) }
            }
        }
    }
}

// MARK: - Play button

struct PlayButtonView: View {
    @ObservedObject var controller: KnockController
    let image: String
    let rect: [Double]
    let scale: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            // lit the moment the transport moves (controller.playLight), with no clock of its own
            Group {
                if controller.playLight {
                    Image(image).resizable().place(rect, scale)
                }
            }
            .allowsHitTesting(false)
            // RECORD armed: a red ring round PLAY (hold PLAY to arm / disarm, MPC style)
            if controller.recording {
                RoundedRectangle(cornerRadius: 6 * scale).stroke(Color(red: 1, green: 0.16, blue: 0.12), lineWidth: 3 * scale)
                    .shadow(color: Color.red.opacity(0.8), radius: 6 * scale)
                    .place(rect, scale).allowsHitTesting(false)
            }
            PressableArea(longAction: { controller.toggleRecordPads() }) { controller.playPressed() }.place(rect, scale)
        }
    }
}
