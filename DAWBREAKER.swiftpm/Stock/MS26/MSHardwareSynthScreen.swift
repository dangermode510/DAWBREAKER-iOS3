// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import SwiftUI
import UIKit

// MARK: - The main screen
//
// The synth is drawn 1536 faceplate points wide and scaled to the iPad's full width, edge to
// edge (the screen is the faceplate, no black bars). Every position in this file is in
// faceplate points: x = 0 is the left edge of the art, y = 0 its top.
//
//   y    0 …   90         top bar: ◀ preset display ▶, CPU, VOICES, ⚙, UNDO, REDO, ?, PANIC
//   y   90 …  720         faceplate (knobs, switches, patch router) — PATCH MEMORY opens over it
//   y  720 …  720 + K     keyboard: OCTAVE strip, wheels, keys (KEYBOARD on the rail hides it)
//   y  720 + K … + 94     bottom rail: A B FX ▶ SEQUENCER KEYBOARD MIDI SETTINGS OUTPUT
//
// The faceplate art keeps its size and shape; the keyboard's height K takes up whatever the
// iPad's shape leaves (MS26ScreenLayout), so every iPad is filled from top to bottom.
//
// This screen does not watch the engine. Each readout below is a small view that watches only
// what it shows, so a knob turn or a note never redraws the whole screen.

struct HardwareSynthScreen: View {
    @Environment(\.scenePhase) private var scenePhase
    let engine: AudioEngineHost
    let midi: MIDIManager
    let presets: PresetStore

    @State private var memoryOpen = false
    @State private var memoryBank: String?
    /// INSTRUMENT SETTINGS (MS26SettingsPanel.swift), floating over the synth.
    @State private var settings = false
    /// VoiceOver goes back to the ⚙ when settings close.
    @AccessibilityFocusState private var gearFocused: Bool
    @State private var expansion = false
    @State private var routerExpanded = false
    @State private var sequencerExpanded = false
    /// The ? key (MS26Help.swift). Held, not watched: only the ? key and the bubble redraw
    /// when help changes. Off each time MS26 opens.
    @State private var help = MS26Help()
    /// The PATCH ROUTER menu (tap a jack or a cord). Held, not watched: only the menu redraws.
    @State private var patchMenu = MS26PatchMenu()
    @AppStorage("MS26.ShowKeyboard.v2") private var showKeyboard = true
    @AppStorage("MS26.KeyboardBaseNote.v1") private var keyboardBaseNote = 48
    @AppStorage(MS26Faceplate.storageKey) private var faceplate = MS26Faceplate.original

    /// The plug-in shows the faceplate without the keyboard: the DAW plays it (approved).
    private var keyboardShown: Bool { showKeyboard && !engine.isPlugin }

    var body: some View {
        GeometryReader { proxy in
            // Hiding the keyboard removes its strip, and the bottom rail moves up.
            let layout = MS26ScreenLayout(size: proxy.size, showKeyboard: keyboardShown)
            let designHeight = layout.designHeight
            let scale = layout.scale
            let bottomY = layout.railY

            ZStack(alignment: .topLeading) {
                artwork(bottomY: bottomY)

                // The keyboard sits under the faceplate layer, so hanging patch cords drape over
                // the top of it exactly as they did over the old keyboard art. (The cords don't
                // take touches, so the keys and OCTAVE buttons still play through them.)
                if keyboardShown {
                    MS26Keybed(engine: engine, notes: engine.notes, baseNote: $keyboardBaseNote, height: layout.keyboardHeight)
                        .offset(y: 720)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }

                PatchHardwarePanel(engine: engine, midi: midi, menu: patchMenu, cableSagLimit: keyboardShown ? 660 : 628)
                    .frame(width: 1536, height: 650)
                    .offset(y: 90)

                // The PATCH ROUTER title opens the expanded router.
                ReferenceHotspotButton(accessibilityLabel: "Open expanded patch router") {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    routerExpanded = true
                }
                .frame(width: 190, height: 34)
                .position(x: 480, y: 557)

                if memoryOpen {
                    PatchMemoryPanel(store: presets, history: engine.history, initialBank: memoryBank) {
                        memoryOpen = false
                    }
                    .frame(width: 1536, height: 630)
                    .offset(y: 90)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .zIndex(10)
                }

                TopBarControls(
                    engine: engine,
                    presets: presets,
                    help: help,
                    onToggleMemory: toggleMemory,
                    onSettings: { settings = true },
                    onHelp: toggleHelp,
                    gearFocus: $gearFocused
                )
                .frame(width: 1536, height: 90)
                .zIndex(11)

                // Settings > Text size above 100%: the touched control's name and value in big
                // letters over the preset display. Takes no touches.
                MS26ControlCaption(readout: engine.readout)
                    .frame(width: 720, height: 86)
                    .position(x: 665, y: 46)
                    .zIndex(11.5)

                BottomRailControls(
                    engine: engine,
                    midi: midi,
                    presets: presets,
                    showKeyboard: $showKeyboard,
                    fxOpen: expansion,
                    onFX: { expansion = true },
                    onSequencer: {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        sequencerExpanded = true
                    }
                )
                .frame(width: 1536, height: 94)
                .offset(y: bottomY)

                // HELP (the ? key): the bubble for the control just touched (or pointed at).
                MS26HelpBubble(help: help, canvas: CGSize(width: 1536, height: designHeight))
                    .zIndex(13)
            }
            .frame(width: 1536, height: designHeight, alignment: .topLeading)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: 1536 * scale, height: designHeight * scale, alignment: .topLeading)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            // HELP sees where each touch lands, without taking it: the control still works.
            .overlay(alignment: .topLeading) {
                if !MS26Keybed.drawingOffscreen {
                    let origin = CGPoint(x: (proxy.size.width - 1536 * scale) / 2,
                                         y: (proxy.size.height - designHeight * scale) / 2)
                    let spots = helpSpots(railY: bottomY)
                    MS26HelpTouchWatcher { point, event in
                        helpEvent(point, event, origin: origin, scale: scale, spots: spots)
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .allowsHitTesting(false)
                }
            }
        }
        // While settings are open nothing behind them takes a touch or is read by VoiceOver.
        .allowsHitTesting(!settings)
        .accessibilityHidden(settings)
        // The PATCH ROUTER menu floats over the whole window at its own size (not the
        // faceplate's scale), so it always fits, even in a small plug-in window.
        .overlay { MS26PatchRouterMenuHost(menu: patchMenu, engine: engine, midi: midi) }
        // Edge to edge: the synth covers the whole display, under the rounded corners and the
        // home indicator, like a hardware faceplate. (This also keeps the on-screen typing
        // keyboard from shrinking the synth while you type a preset name.)
        .ignoresSafeArea()
        // INSTRUMENT SETTINGS (the ⚙) float over the whole window at their own size, inside the
        // safe area (in a host, inside the plug-in's window only).
        .overlay { MS26SettingsPanelHost(isPresented: $settings, engine: engine, midi: midi) }
        // The iPad's typing keyboard plays the synth (MS26ComputerKeyboard.swift). It draws
        // nothing and takes no touches. Settings, FX and the expanded pages cover this screen,
        // so it plays here only while this screen is in front. (Not in the plug-in: there the
        // DAW owns the typing keyboard.)
        #if !MS26_PLUGIN
        .background {
            if !MS26Keybed.drawingOffscreen && !engine.isPlugin {
                MS26ComputerKeyboard(
                    engine: engine,
                    baseNote: $keyboardBaseNote,
                    active: !settings && !expansion && !routerExpanded && !sequencerExpanded
                )
                .frame(width: 0, height: 0)
            }
        }
        #endif
        .background(Color(red: 0.012, green: 0.012, blue: 0.011).ignoresSafeArea())
        .sheet(isPresented: $expansion) { ExpansionRackView(engine: engine, initialPage: 0) }
        .fullScreenCover(isPresented: $routerExpanded) {
            ExpandedPatchRouterView(engine: engine, midi: midi, history: engine.history)
        }
        .fullScreenCover(isPresented: $sequencerExpanded) { ExpandedSequencerView(engine: engine) }
        // A .ms26preset / .ms26bank file opened from Files, Mail or AirDrop lands here.
        .onOpenURL { url in
            if let bank = presets.importFile(at: url) {
                memoryBank = bank
                withAnimation(.easeOut(duration: 0.16)) { memoryOpen = true }
            }
        }
        .onAppear {
            engine.activateAudioIfNeeded()
            #if DEBUG && !MS26_PLUGIN
            openPageForBuildMachineScreenshot()
            #endif
        }
        // In the plug-in, closing its window or switching apps must not stop the notes: the DAW
        // is still playing MS26.
        .onChange(of: scenePhase) { phase in
            guard !engine.isPlugin else { return }
            if phase == .active { engine.activateAudioIfNeeded() }
            if phase == .background { engine.panic() }
        }
        .onDisappear { if !engine.isPlugin { engine.allNotesOff() } }
        .onChange(of: settings) { open in
            guard !open else { return }
            // Once the screen is back in VoiceOver's view (after the panel fades).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { gearFocused = true }
        }
        .animation(.easeInOut(duration: 0.18), value: showKeyboard)
    }

    /// The faceplate and bottom rail art, in the finish picked in Settings. They change only when
    /// that setting does, so they never redraw otherwise. (The keyboard is drawn by MS26Keybed.)
    @ViewBuilder
    private func artwork(bottomY: CGFloat) -> some View {
        MS26FaceplateArt()

        Image(faceplate.railArt)
            .resizable()
            .interpolation(.high)
            .frame(width: 1536, height: 94)
            .offset(y: bottomY)
            .allowsHitTesting(false)
    }

    #if DEBUG && !MS26_PLUGIN
    /// Build machine only (debug builds, never TestFlight / App Store): the GitHub workflow sets
    /// MS26_LANDSCAPE / MS26_SCREEN to photograph a page in the iPad simulator, so layout
    /// changes can be checked by eye without an iPad. Normal launches don't set them.
    private func openPageForBuildMachineScreenshot() {
        let environment = ProcessInfo.processInfo.environment
        if environment["MS26_LANDSCAPE"] == "1",
           let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
        }
        if environment["MS26_SCREEN"] == "router" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { routerExpanded = true }
        }
        if environment["MS26_LAYOUT_SNAPSHOTS"] == "1" && !Self.snapshotsTaken {
            Self.snapshotsTaken = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                writeLayoutSnapshots()
            }
        }
    }

    private static var snapshotsTaken = false

    /// The simulator only photographs portrait, so the build machine also asks for pictures of
    /// the main screen and the Patch Router page drawn offscreen at real iPad landscape sizes.
    /// They go to Library/Caches, where the workflow picks them up.
    @MainActor
    private func writeLayoutSnapshots() {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        MS26Keybed.drawingOffscreen = true
        defer { MS26Keybed.drawingOffscreen = false }
        let sizes: [(String, CGSize)] = [("ipad-11-landscape", CGSize(width: 1180, height: 820)),
                                         ("ipad-pro-13-landscape", CGSize(width: 1376, height: 1032)),
                                         ("ipad-mini-landscape", CGSize(width: 1133, height: 744))]
        for (name, size) in sizes {
            let page = HardwareSynthScreen(engine: engine, midi: midi, presets: presets)
                .frame(width: size.width, height: size.height)
            let renderer = ImageRenderer(content: page)
            renderer.scale = 1.5
            if let data = renderer.uiImage?.pngData() {
                try? data.write(to: caches.appendingPathComponent("layout-\(name).png"))
            }
        }
        let router = ExpandedPatchRouterView(engine: engine, midi: midi, history: engine.history)
            .frame(width: 1180, height: 820)
        let renderer = ImageRenderer(content: router)
        renderer.scale = 1.5
        if let data = renderer.uiImage?.pngData() {
            try? data.write(to: caches.appendingPathComponent("layout-router-ipad-11-landscape.png"))
        }
        // The plug-in's window (no keyboard, HOST SYNC on the rail), drawn from a second engine in
        // plug-in mode, which never makes a sound.
        let pluginEngine = AudioEngineHost(hosting: .plugin)
        let pluginMIDI = MIDIManager(engine: pluginEngine, listensToHardware: false)
        let pluginPresets = PresetStore(engine: pluginEngine)
        let pluginPage = HardwareSynthScreen(engine: pluginEngine, midi: pluginMIDI, presets: pluginPresets)
            .frame(width: 1180, height: 700)
        let pluginRenderer = ImageRenderer(content: pluginPage)
        pluginRenderer.scale = 1.5
        if let data = pluginRenderer.uiImage?.pngData() {
            try? data.write(to: caches.appendingPathComponent("layout-plugin-window.png"))
        }
        // The Platinum faceplate (Settings), so its art can be checked by eye too.
        let defaults = UserDefaults.standard
        let savedFaceplate = defaults.string(forKey: MS26Faceplate.storageKey)
        defaults.set(MS26Faceplate.platinum.rawValue, forKey: MS26Faceplate.storageKey)
        defer { defaults.set(savedFaceplate, forKey: MS26Faceplate.storageKey) }
        let platinumPage = HardwareSynthScreen(engine: engine, midi: midi, presets: presets)
            .frame(width: 1180, height: 820)
        let platinumRenderer = ImageRenderer(content: platinumPage)
        platinumRenderer.scale = 1.5
        if let data = platinumRenderer.uiImage?.pngData() {
            try? data.write(to: caches.appendingPathComponent("layout-platinum-ipad-11-landscape.png"))
        }
        // Settings > Text size: 150% (with a knob's caption showing) on both plates, and 75%,
        // so the faceplate's own lettering can be checked by eye at each size.
        let savedTextSize = defaults.object(forKey: MS26TextSize.storageKey)
        engine.showReadout("CUTOFF  2.4 kHz")
        for (plate, size, name) in [(MS26Faceplate.original, 1.5, "text-150"),
                                    (MS26Faceplate.platinum, 1.5, "text-150-platinum"),
                                    (MS26Faceplate.original, 0.75, "text-75")] {
            defaults.set(plate.rawValue, forKey: MS26Faceplate.storageKey)
            defaults.set(size, forKey: MS26TextSize.storageKey)
            let page = HardwareSynthScreen(engine: engine, midi: midi, presets: presets)
                .frame(width: 1180, height: 820)
            let renderer = ImageRenderer(content: page)
            renderer.scale = 1.5
            if let data = renderer.uiImage?.pngData() {
                try? data.write(to: caches.appendingPathComponent("layout-\(name)-ipad-11-landscape.png"))
            }
        }
        defaults.set(MS26Faceplate.original.rawValue, forKey: MS26Faceplate.storageKey)
        defaults.set(savedTextSize, forKey: MS26TextSize.storageKey)
        writeAppStoreScreenshots(to: caches)
    }

    /// The App Store's 13-inch iPad screenshots: 1376 x 1032 points at 2x is exactly the
    /// 2752 x 2064 pixels Apple asks for. Original, Platinum and the Patch Router page.
    @MainActor
    private func writeAppStoreScreenshots(to caches: URL) {
        let size = CGSize(width: 1376, height: 1032)
        @MainActor func write<Page: View>(_ page: Page, _ name: String) {
            let renderer = ImageRenderer(content: page.frame(width: size.width, height: size.height))
            renderer.scale = 2
            if let data = renderer.uiImage?.pngData() {
                try? data.write(to: caches.appendingPathComponent("layout-appstore-\(name).png"))
            }
        }
        let defaults = UserDefaults.standard
        let savedFaceplate = defaults.string(forKey: MS26Faceplate.storageKey)
        defer { defaults.set(savedFaceplate, forKey: MS26Faceplate.storageKey) }
        defaults.set(MS26Faceplate.original.rawValue, forKey: MS26Faceplate.storageKey)
        write(HardwareSynthScreen(engine: engine, midi: midi, presets: presets), "1-original")
        defaults.set(MS26Faceplate.platinum.rawValue, forKey: MS26Faceplate.storageKey)
        write(HardwareSynthScreen(engine: engine, midi: midi, presets: presets), "2-platinum")
        defaults.set(MS26Faceplate.original.rawValue, forKey: MS26Faceplate.storageKey)
        write(ExpandedPatchRouterView(engine: engine, midi: midi, history: engine.history), "3-router")
    }
    #endif

    private func toggleHelp() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        help.toggle()
        engine.showReadout(help.isOn ? "HELP ON" : "HELP OFF")
    }

    /// A touch or the trackpad pointer, in screen points: the bubble for the control under it.
    /// Only while this screen is in front (not under Settings, FX or the expanded pages).
    private func helpEvent(_ point: CGPoint, _ event: MS26HelpTouchWatcher.Event,
                           origin: CGPoint, scale: CGFloat, spots: [MS26HelpSpot]) {
        guard help.isOn, !settings, !patchMenu.isOpen, !expansion, !routerExpanded, !sequencerExpanded, scale > 0 else { return }
        let design = CGPoint(x: (point.x - origin.x) / scale, y: (point.y - origin.y) / scale)
        let spot = MS26HelpSpots.spot(at: design, in: spots)
        switch event {
        case .touch: if let spot { help.show(spot.id, frame: spot.frame, round: spot.round) }
        case .pointer: help.point(at: spot)
        case .pointerGone: help.point(at: nil)
        }
    }

    /// The controls HELP can explain. The faceplate's are left out while PATCH MEMORY covers it.
    private func helpSpots(railY: CGFloat) -> [MS26HelpSpot] {
        MS26HelpSpots.topBar
            + (memoryOpen ? [] : MS26HelpSpots.faceplate)
            + MS26HelpSpots.rail(y: railY, plugin: engine.isPlugin)
    }

    private func toggleMemory() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        memoryBank = nil
        withAnimation(.easeOut(duration: 0.16)) { memoryOpen.toggle() }
    }
}

// MARK: - Screen layout (pure maths, checked by MS26SelfTest)

/// How the synth fills the screen. The faceplate (720 points) and bottom rail (94) are art of a
/// fixed shape, drawn at the screen's full width; the keyboard between them takes the height
/// that is left, so every iPad shape is filled edge to edge. On a 4:3 iPad that is a taller
/// keyboard, on an iPad mini a slightly shorter one. Only where the keyboard would get too
/// short or too tall (a narrow Split View window, portrait) does the synth stop filling the
/// height, and then it is centred.
struct MS26ScreenLayout {
    static let width: CGFloat = 1536
    static let fixedHeight: CGFloat = 720 + 94
    static let keyboardMinimum: CGFloat = 180
    static let keyboardMaximum: CGFloat = 360

    let scale: CGFloat
    /// 0 when the keyboard is hidden.
    let keyboardHeight: CGFloat
    var designHeight: CGFloat { Self.fixedHeight + keyboardHeight }
    var railY: CGFloat { 720 + keyboardHeight }

    init(size: CGSize, showKeyboard: Bool) {
        let width = max(size.width, 1)
        let height = max(size.height, 1)
        let fullWidth = width / Self.width
        guard showKeyboard else {
            keyboardHeight = 0
            scale = min(fullWidth, height / Self.fixedHeight)
            return
        }
        let room = height / fullWidth - Self.fixedHeight
        if room >= Self.keyboardMinimum {
            keyboardHeight = min(room, Self.keyboardMaximum)
            scale = fullWidth
        } else {
            keyboardHeight = Self.keyboardMinimum
            scale = min(fullWidth, height / (Self.fixedHeight + Self.keyboardMinimum))
        }
    }

    /// True when the synth covers the whole screen (no bars at any edge).
    func fills(_ size: CGSize) -> Bool {
        abs(Self.width * scale - size.width) < 0.5 && abs(designHeight * scale - size.height) < 0.5
    }
}

// MARK: - Top bar

/// Everything on the top bar. Positions match the buttons painted in MS26ReferenceTop.
private struct TopBarControls: View {
    let engine: AudioEngineHost
    let presets: PresetStore
    let help: MS26Help
    let onToggleMemory: () -> Void
    let onSettings: () -> Void
    let onHelp: () -> Void
    let gearFocus: AccessibilityFocusState<Bool>.Binding

    var body: some View {
        ZStack(alignment: .topLeading) {
            ReferenceHotspotButton(accessibilityLabel: "Previous preset") { presets.loadPrevious() }
                .frame(width: 52, height: 68)
                .position(x: 414, y: 47)

            // The preset display is the MEMORY button: tap it to open or close PATCH MEMORY.
            Button(action: onToggleMemory) {
                PresetDisplay(readout: engine.readout, presets: presets, history: engine.history)
            }
            .buttonStyle(.plain)
            .frame(width: 458, height: 62)
            .contentShape(Rectangle())
            .position(x: 665, y: 47)
            .accessibilityLabel("Patch memory")
            .accessibilityHint("Opens the preset browser")

            ReferenceHotspotButton(accessibilityLabel: "Next preset") { presets.loadNext() }
                .frame(width: 52, height: 68)
                .position(x: 922, y: 47)

            // CPU, VOICES, the gear, UNDO / REDO and PANIC moved left (and CPU, VOICES and PANIC got
            // a little narrower) to make room for ? (tools/add_help_button.py).
            CPUReadout(engine: engine)
                .frame(width: 100, height: 62)
                .position(x: 1011, y: 47)
                .allowsHitTesting(false)

            VoicesButton(engine: engine)
                .frame(width: 77, height: 58)
                .position(x: 1110.5, y: 46)

            ReferenceHotspotButton(accessibilityLabel: "Settings", action: onSettings)
                .accessibilityFocused(gearFocus)
                .frame(width: 58, height: 60)
                .position(x: 1188.5, y: 46)

            // UNDO and REDO sit in the two button wells right of the gear.
            UndoRedoButtons(engine: engine, history: engine.history)
                .frame(width: 125, height: 60)
                .position(x: 1284.5, y: 46)

            // ? (HELP) sits in the well between REDO and PANIC.
            MSHelpKey(help: help, action: onHelp)
                .frame(width: 58, height: 60)
                .position(MS26HelpSpots.helpKey)

            ReferenceHotspotButton(accessibilityLabel: "Panic: stop the sequencer and all notes") { engine.panic() }
                .frame(width: 86, height: 64)
                .position(x: 1462, y: 47)
        }
        .frame(width: 1536, height: 90, alignment: .topLeading)
    }
}

/// The red matrix display: bank and preset, or the value of the control you are turning.
private struct PresetDisplay: View {
    @ObservedObject var readout: MS26Readout
    @ObservedObject var presets: PresetStore
    @ObservedObject var history: MS26UndoHistory
    @AppStorage(MS26TextSize.storageKey) private var textSize = MS26TextSize.standard

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 3)
                .fill(Color(red: 0.018, green: 0.017, blue: 0.015).opacity(0.985))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text(readout.text == nil ? bankLine : "EDIT  >  " + presets.currentPresetName)
                    if history.isEdited {
                        Text("● EDITED")
                    }
                }
                .font(.system(size: 12 * MS26TextSize.scale(textSize), weight: .black, design: .monospaced))
                .foregroundStyle(MS26Palette.memoryRed.opacity(0.96))
                .lineLimit(1)
                .minimumScaleFactor(0.5)

                MatrixDisplayText(
                    text: readout.text ?? ("PRST  " + presets.currentSlotText + "   " + presets.currentPresetName),
                    pixelSize: 2.8,
                    spacing: 0.9
                )
            }
            .padding(.horizontal, 18)
        }
    }

    private var bankLine: String {
        guard let preset = presets.currentPreset else { return "BANK  —  >  INIT" }
        return "BANK  " + preset.bankName + "  >  " + preset.category
    }
}

private struct CPUReadout: View {
    @ObservedObject var engine: AudioEngineHost
    @AppStorage(MS26TextSize.storageKey) private var textSize = MS26TextSize.standard

    var body: some View {
        let fraction = CGFloat(min(max(engine.cpuPercent / 100, 0), 1))
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 3).fill(Color(red: 0.025, green: 0.023, blue: 0.020).opacity(0.98))
            VStack(alignment: .leading, spacing: 5) {
                Text("CPU " + AudioEngineHost.cpuText(engine.cpuPercent))
                    .font(.system(size: 12 * MS26TextSize.scale(textSize), weight: .black, design: .monospaced))
                    .foregroundStyle(MS26Palette.cream)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.08))
                    Rectangle().fill(engine.cpuPercent > 80 ? Color.red : Color.green)
                        .frame(width: 78 * fraction)
                }
                .frame(width: 78, height: 5)
            }
            .padding(.horizontal, 11)
        }
    }
}

private struct VoicesButton: View {
    @ObservedObject var engine: AudioEngineHost
    @AppStorage(MS26TextSize.storageKey) private var textSize = MS26TextSize.standard

    var body: some View {
        Button { engine.cycleVoiceMode() } label: {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(Color(red: 0.025, green: 0.023, blue: 0.020).opacity(0.985))
                VStack(alignment: .leading, spacing: 2) {
                    Text("VOICES")
                        .font(.system(size: 11 * MS26TextSize.scale(textSize), weight: .black, design: .monospaced))
                    Text(engine.voiceModeLabel)
                        .font(.system(size: 19 * MS26TextSize.scale(textSize), weight: .black, design: .monospaced))
                }
                .foregroundStyle(MS26Palette.cream)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, 10)
            }
        }
        .buttonStyle(TopBarPressStyle())
        .accessibilityLabel("Voice mode \(engine.voiceModeLabel). Tap to change.")
    }
}

/// ↶ UNDO and ↷ REDO, drawn into the two wells painted right of the gear.
private struct UndoRedoButtons: View {
    let engine: AudioEngineHost
    @ObservedObject var history: MS26UndoHistory
    @AppStorage(MS26Faceplate.storageKey) private var faceplate = MS26Faceplate.original

    var body: some View {
        HStack(spacing: 3) {
            button(icon: "arrow.uturn.backward", label: "Undo", enabled: history.canUndo) { engine.undo() }
            button(icon: "arrow.uturn.forward", label: "Redo", enabled: history.canRedo) { engine.redo() }
        }
    }

    private func button(icon: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 25, weight: .bold))
                .foregroundStyle(faceplate.keyLegend.opacity(enabled ? 1 : 0.28))
                .shadow(color: faceplate.keyLegendShadow, radius: 0.5, y: 1)
                .frame(width: 61, height: 60)
                .contentShape(Rectangle())
        }
        .buttonStyle(TopBarPressStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// ?: lit while HELP is on, the same red glow as the lit keys on the bottom rail.
private struct MSHelpKey: View {
    @ObservedObject var help: MS26Help
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            RailButtonFace(title: "?", lit: help.isOn, size: 34)
                .frame(width: 54, height: 54)
                .frame(width: 58, height: 60)
                .contentShape(Rectangle())
        }
        .buttonStyle(TopBarPressStyle())
        .accessibilityLabel("Help")
        .accessibilityValue(help.isOn ? "On" : "Off")
        .accessibilityHint("While on, touch any control to learn what it does.")
    }
}

private struct TopBarPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(configuration.isPressed ? MS26Palette.memoryRed : Color.clear, lineWidth: 1.5))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

// MARK: - Bottom rail

private struct BottomRailControls: View {
    let engine: AudioEngineHost
    let midi: MIDIManager
    @ObservedObject var presets: PresetStore
    @Binding var showKeyboard: Bool
    let fxOpen: Bool
    let onFX: () -> Void
    let onSequencer: () -> Void

    var body: some View {
        let bank = presets.currentPreset?.bankName
        ZStack(alignment: .topLeading) {
            ReferenceRailStatusLayer(
                engine: engine,
                meter: engine.meter,
                bankA: bank == MS26Banks.analog,
                bankB: bank == MS26Banks.westCoast,
                fxOpen: fxOpen,
                keyboardOn: showKeyboard,
                learn: midi.learn
            )

            ReferenceHotspotButton(accessibilityLabel: "Load Analog bank") { presets.loadFirst(inBank: MS26Banks.analog) }
                .frame(width: 62, height: 62).position(x: 68, y: 48)
            ReferenceHotspotButton(accessibilityLabel: "Load West Coast bank") { presets.loadFirst(inBank: MS26Banks.westCoast) }
                .frame(width: 62, height: 62).position(x: 128, y: 48)
            ReferenceHotspotButton(accessibilityLabel: "Open expansion rack", action: onFX)
                .frame(width: 62, height: 62).position(x: 188, y: 48)

            SequencerRunButton(engine: engine)
                .frame(width: 82, height: 62).position(x: 276, y: 48)

            ReferenceHotspotButton(accessibilityLabel: "Open analog sequencer", action: onSequencer)
                .frame(width: 196, height: 62).position(x: 416, y: 48)

            if !engine.isPlugin {
                ReferenceHotspotButton(accessibilityLabel: showKeyboard ? "Hide keyboard" : "Show keyboard") { showKeyboard.toggle() }
                    .frame(width: 168, height: 62).position(x: 615, y: 48)
            }
            // MIDI LEARN (MS26MIDILearn.swift). Settings are on the gear at the top.
            ReferenceHotspotButton(accessibilityLabel: "MIDI learn") {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                midi.learn.toggle()
            }
                .frame(width: 168, height: 62).position(x: 799, y: 48)
            // HOST SYNC (plug-in only), where SETTINGS used to be.
            if engine.isPlugin {
                ReferenceHotspotButton(accessibilityLabel: "Host sync") {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    engine.setHostSync(!engine.hostSync)
                }
                .frame(width: 168, height: 62).position(x: 983, y: 48)
            }

            // The small OUTPUT lamp doubles as a direct audio audition/recovery control.
            ReferenceHotspotButton(accessibilityLabel: "Audition audio output") { engine.auditionTestNote() }
                .frame(width: 50, height: 50).position(x: 1102, y: 48)

            OutputKnob(engine: engine, box: engine.knobs[.masterVolume])
                .position(x: 1232, y: 47.5)

            // While MIDI LEARN is lit, OUTPUT can be picked too.
            MS26MIDILearnLayer(learn: midi.learn, controls: [MS26MIDILearn.output])
                .frame(width: 1536, height: 94, alignment: .topLeading)
        }
        .frame(width: 1536, height: 94, alignment: .topLeading)
    }
}

private struct SequencerRunButton: View {
    @ObservedObject var engine: AudioEngineHost

    var body: some View {
        ReferenceHotspotButton(accessibilityLabel: engine.sequencerRunning ? "Stop sequencer" : "Start sequencer") {
            engine.setSequencerRunning(!engine.sequencerRunning)
        }
    }
}

/// OUTPUT: the synth's output level (saved with each preset).
private struct OutputKnob: View {
    let engine: AudioEngineHost
    @ObservedObject var box: MS26ParameterBox

    var body: some View {
        ReferenceArtKnobControl(
            value: Double(box.value),
            faceRadius: 20.5,
            label: "Output level",
            onChange: { n in
                engine.setParameterValue(.masterVolume, Float(n))
                engine.showReadout("OUTPUT  " + String(format: "%.1f", n * 10))
            },
            onReset: { engine.glideParameterToPresetInitial(.masterVolume) },
            onBegin: {
                engine.cancelGlide(.masterVolume)
                engine.recordUndoPoint()
            }
        )
    }
}

// MARK: - Faceplate finish

/// The faceplate finish, picked in Settings. Platinum is a free add-on (no purchase). Both use
/// the same layout: only the art changes, so every control stays exactly where it is.
/// Platinum's art is made from the Original by tools/make_platinum_faceplate.py.
enum MS26Faceplate: String, CaseIterable, Identifiable {
    case original
    case platinum

    /// v2 (0.9.2): everyone starts on the Original again; Platinum stays one tap away in Settings.
    static let storageKey = "MS26.Faceplate.v2"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return "Original Faceplate"
        case .platinum: return "Platinum"
        }
    }

    /// The faceplate art: top bar and panel, 1536 x 720.
    var topArt: String {
        switch self {
        case .original: return "MS26ReferenceTop"
        case .platinum: return "MS26PlatinumTop"
        }
    }

    /// The faceplate art with its section, knob, switch and jack names painted out, for any text
    /// size but 100% (the app letters them: MS26FaceplateArt). Made by tools/plate_lettering.py.
    var unletteredTopArt: String {
        switch self {
        case .original: return "MS26ReferenceTopUnlettered"
        case .platinum: return "MS26PlatinumTopUnlettered"
        }
    }

    /// The bottom rail art, 1536 x 94.
    var railArt: String {
        switch self {
        case .original: return "MS26ReferenceBottom"
        case .platinum: return "MS26PlatinumBottom"
        }
    }

    /// The plate the keyboard's key slip and wheel plate are cut from.
    var plateArt: String {
        switch self {
        case .original: return "MS26BlankPlate"
        case .platinum: return "MS26PlatinumBlankPlate"
        }
    }

    /// The white keys: ivory on the Original, white on Platinum.
    var whiteKeyArt: String {
        switch self {
        case .original: return "MS26KeyWhite"
        case .platinum: return "MS26PlatinumKeyWhite"
        }
    }

    /// The plug-in's HOST SYNC key well on the rail: the Original's dark well, Platinum's silver key.
    var railKeyWellArt: String {
        switch self {
        case .original: return "MS26RailButtonWell"
        case .platinum: return "MS26PlatinumRailButtonWell"
        }
    }

    /// The PITCH and MOD wheels: the original wheel, chrome in a dark slot on Platinum.
    var wheelArt: String {
        switch self {
        case .original: return "MS26Wheel"
        case .platinum: return "MS26PlatinumWheel"
        }
    }

    /// Lettering printed on the plate itself (OCTAVE, PITCH, MOD): cream on the Original,
    /// dark ink on Platinum, like the faceplate legends.
    var legend: Color {
        switch self {
        case .original: return MS26Palette.cream
        case .platinum: return Color(white: 0.12)
        }
    }

    /// Lettering on the keys the app letters (A B FX, KEYBOARD, MIDI LEARN, ?, UNDO, REDO,
    /// the OCTAVE arrows) when unlit: cream on the Original's black keys, dark on Platinum's silver.
    var keyLegend: Color {
        switch self {
        case .original: return Color(red: 0.90, green: 0.86, blue: 0.77)
        case .platinum: return Color(white: 0.13)
        }
    }

    /// The lettering's shadow: dark under cream, a light edge under dark ink on silver.
    var keyLegendShadow: Color {
        switch self {
        case .original: return .black.opacity(0.7)
        case .platinum: return .white.opacity(0.55)
        }
    }

    /// The knob pointer's insert: ivory on the Original's black knobs, black on Platinum's chrome.
    var pointerInsert: Color {
        switch self {
        case .original: return Color(red: 0.86, green: 0.81, blue: 0.70)
        case .platinum: return Color(white: 0.08)
        }
    }

    var pointerEdge: Color {
        switch self {
        case .original: return Color(red: 1.0, green: 0.97, blue: 0.90).opacity(0.85)
        case .platinum: return Color.white.opacity(0.22)
        }
    }
}
