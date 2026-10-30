// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import SwiftUI
import UIKit

// MARK: - PATCH ROUTER menu
//
// Tap a jack or a cord on the faceplate and this panel floats over the synth (which stays
// visible behind a light dimming layer). It replaces the old system popup and Form sheet.
//
//   JACKS   the tapped jack: its name, SOURCE or DESTINATION, the cords in it (each can be
//           unplugged), and every jack it can be patched to. Picking one makes the cord
//           through AudioEngineHost.connectCable, the same call a dragged cord uses.
//   CABLES  one cord: both ends, UNPLUG CABLE, its color (saved with the cord in presets and
//           router setups), and the physical-controller patch learn (MIDIManager's
//           three-message capture).
//
// Everything is read from the engine's cord list and the MIDI manager; nothing is made up.
// The panel is drawn the same size in both finishes and follows Settings > Faceplate.
// It holds no timers and no animation, and nothing here runs on the audio thread.

/// Which jack or cord the PATCH ROUTER menu shows. One per screen (the main screen and the
/// expanded Patch Router page each have their own). Held by the screen, watched only by the
/// menu itself and by the jack and cord highlight.
final class MS26PatchMenu: ObservableObject {
    enum Tab { case jacks, cables }

    @Published private(set) var isOpen = false
    @Published var tab: Tab = .jacks
    /// The jack the JACKS tab shows. Kept while switching tabs.
    @Published var jack: MS26Jack?
    /// The cord the CABLES tab shows. Kept while switching tabs.
    @Published var cableID: UUID?

    /// A jack was tapped: show it, and pick the top cord in it for the CABLES tab.
    func open(jack: MS26Jack, cables: [PanelCable]) {
        let inJack = cables.filter { $0.input == jack || $0.output == jack }
        if !inJack.contains(where: { $0.id == cableID }) {
            cableID = inJack.last?.id
        }
        self.jack = jack
        tab = .jacks
        isOpen = true
    }

    /// A cord was tapped.
    func open(cable: PanelCable) {
        cableID = cable.id
        if jack != cable.input && jack != cable.output { jack = cable.input }
        tab = .cables
        isOpen = true
    }

    func close() { isOpen = false }

    /// New cords take the color used least on the panel, like grabbing the next cord off the hook.
    static func nextFreeColor(_ cables: [PanelCable]) -> Int {
        let counts = (0..<ms26CableColors.count).map { index in cables.filter { $0.colorIndex == index }.count }
        return counts.indices.min { counts[$0] < counts[$1] } ?? 0
    }
}

/// Put over a whole screen (outside its faceplate scaling). Draws nothing while the menu is shut.
struct MS26PatchRouterMenuHost: View {
    @ObservedObject var menu: MS26PatchMenu
    let engine: AudioEngineHost
    let midi: MIDIManager

    var body: some View {
        ZStack {
            if menu.isOpen {
                MS26PatchRouterMenu(menu: menu, engine: engine, midi: midi)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.14), value: menu.isOpen)
    }
}

// MARK: - The panel

struct MS26PatchRouterMenu: View {
    @ObservedObject var menu: MS26PatchMenu
    let engine: AudioEngineHost
    let midi: MIDIManager
    @AppStorage(MS26Faceplate.storageKey) private var faceplate = MS26Faceplate.original

    /// The menu's own copy of the cords (it does not watch the whole engine).
    @State private var cables: [PanelCable]

    /// Design size. The panel is drawn at this size and scaled down to fit small windows
    /// (the plug-in's window in a host, Split View); below that its body scrolls.
    static let width: CGFloat = 560
    private static let naturalHeight: CGFloat = 780
    private static let smallestScale: CGFloat = 0.78

    init(menu: MS26PatchMenu, engine: AudioEngineHost, midi: MIDIManager) {
        self.menu = menu
        self.engine = engine
        self.midi = midi
        _cables = State(initialValue: engine.panelCables)
    }

    private var skin: MS26RouterSkin { MS26RouterSkin(faceplate) }

    var body: some View {
        GeometryReader { geo in
            let room = CGSize(width: max(1, geo.size.width - 24), height: max(1, geo.size.height - 24))
            let scale = min(1, room.width / Self.width, max(Self.smallestScale, room.height / Self.naturalHeight))
            ZStack {
                Color.black.opacity(0.36)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { menu.close() }
                    .accessibilityHidden(true)

                panel
                    .frame(width: Self.width)
                    .frame(maxHeight: room.height / scale)
                    .frame(width: Self.width, height: room.height / scale)
                    .scaleEffect(scale)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onReceive(engine.$panelCables) { newCables in
            guard newCables != cables else { return }
            cables = newCables
            if let id = menu.cableID, !newCables.contains(where: { $0.id == id }) {
                menu.cableID = nil
            }
        }
        .onDisappear { midi.cancelPatchLearn() }
    }

    // MARK: Frame

    private var panel: some View {
        VStack(spacing: 0) {
            header
            tabs
            ViewThatFits(in: .vertical) {
                page
                ScrollView(.vertical) { page }
                    .scrollIndicators(.visible)
            }
        }
        .padding(.bottom, 10)
        .background(plate)
        .overlay(alignment: .topLeading) { RouterScrew(skin: skin).padding(10) }
        .overlay(alignment: .topTrailing) { RouterScrew(skin: skin).padding(10) }
        .overlay(alignment: .bottomLeading) { RouterScrew(skin: skin).padding(10) }
        .overlay(alignment: .bottomTrailing) { RouterScrew(skin: skin).padding(10) }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(skin.bevelLight, lineWidth: 1.5).padding(1.5))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(skin.panelEdge, lineWidth: 2))
        .shadow(color: .black.opacity(0.65), radius: 22, y: 12)
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { menu.close() }
    }

    private var plate: some View {
        Image(skin.plateArt)
            .resizable(capInsets: EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14), resizingMode: .stretch)
            .overlay(skin.plateTint)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Text("PATCH ROUTER")
                .font(.custom("AvenirNextCondensed-Bold", size: 34))
                .tracking(1.6)
                .foregroundStyle(skin.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            RouterGlass(radius: 4) {
                RouterMatrix(text: headerReadout, pixel: 2.2)
                    .frame(height: 46)
            }
            .frame(width: 170)
            Button { menu.close() } label: {
                Text("DONE")
                    .font(.custom("AvenirNextCondensed-DemiBold", size: 20))
                    .tracking(0.8)
                    .foregroundStyle(skin.keyInk)
            }
            .buttonStyle(RouterKeyStyle(skin: skin))
            .frame(width: 86, height: 48)
        }
        .padding(.horizontal, 30)
        .padding(.top, 22)
        .padding(.bottom, 14)
    }

    private var headerReadout: String {
        switch menu.tab {
        case .jacks:
            guard let jack = menu.jack else { return "JACK --" }
            return "JACK " + Self.twoDigits(Self.jackNumber(jack))
        case .cables:
            guard let cable = selectedCable, let index = cables.firstIndex(where: { $0.id == cable.id }) else { return "CABLE --" }
            return "CABLE " + Self.twoDigits(index + 1)
        }
    }

    private var tabs: some View {
        HStack(spacing: 6) {
            tabKey("JACKS", .jacks)
            tabKey("CABLES", .cables)
        }
        .frame(height: 52)
        .padding(5)
        .background(RouterTray(skin: skin, radius: 6))
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    private func tabKey(_ title: String, _ tab: MS26PatchMenu.Tab) -> some View {
        let on = menu.tab == tab
        return Button {
            guard !on else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            menu.tab = tab
        } label: {
            RouterKeyLabel(title: title, lens: on ? true : nil, ink: on ? skin.alert : skin.keyInk, size: 22)
        }
        .buttonStyle(RouterKeyStyle(skin: skin, latched: on))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder
    private var page: some View {
        VStack(spacing: 0) {
            switch menu.tab {
            case .jacks: jacksPage
            case .cables: cablesPage
            }
        }
    }

    // MARK: JACKS

    @ViewBuilder
    private var jacksPage: some View {
        if let jack = menu.jack {
            let label = Self.name(jack)
            let inJack = connections(of: jack)
            RouterSection(title: "SELECTED JACK", skin: skin) {
                VStack(spacing: 8) {
                    RouterGlass {
                        HStack(spacing: 18) {
                            RouterSocket(size: 60)
                            VStack(spacing: 6) {
                                RouterMatrix(text: label, pixel: 3.2)
                                Text(jack.isInput ? "DESTINATION" : "SOURCE")
                                    .font(.custom("AvenirNextCondensed-DemiBold", size: 19))
                                    .tracking(1)
                                    .foregroundStyle(RouterGlassInk.label)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .padding(.horizontal, 30)
                        .frame(height: 104)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(label + ", " + (jack.isInput ? "destination" : "source"))
                    Text(countText(inJack.count, input: jack.isInput))
                        .font(.custom("AvenirNextCondensed-DemiBold", size: 16))
                        .tracking(0.8)
                        .foregroundStyle(skin.caption)
                }
            }

            RouterSection(title: jack.isInput ? "CONNECTED SOURCES" : "CONNECTED DESTINATIONS", skin: skin) {
                if inJack.isEmpty {
                    RouterGlass {
                        Text("NO CABLES IN THIS JACK")
                            .font(.custom("AvenirNextCondensed-DemiBold", size: 17))
                            .tracking(1)
                            .foregroundStyle(RouterGlassInk.dim)
                            .frame(height: 50)
                    }
                } else {
                    VStack(spacing: 10) {
                        ForEach(inJack) { cable in
                            connectionRow(cable)
                        }
                    }
                }
            }

            RouterSection(title: jack.isInput ? "CONNECT A SOURCE" : "CONNECT A DESTINATION", skin: skin) {
                endpointGrid(for: jack, connected: inJack)
            }
        } else {
            RouterSection(title: "SELECTED JACK", skin: skin) {
                RouterGlass {
                    RouterMatrix(text: "TAP A JACK", pixel: 3)
                        .frame(height: 80)
                }
            }
        }
    }

    private func countText(_ count: Int, input: Bool) -> String {
        let cords = count == 1 ? "1  CABLE CONNECTED" : "\(count)  CABLES CONNECTED"
        if input && count >= PanelRouting.cordsPerInput { return cords + "  ·  JACK FULL" }
        return count == 0 ? "NO CABLES CONNECTED" : cords
    }

    /// One cord in the selected jack: tap it to open it on the CABLES tab, or UNPLUG it.
    private func connectionRow(_ cable: PanelCable) -> some View {
        let picked = cable.id == menu.cableID
        let source = Self.name(cable.output)
        let destination = Self.name(cable.input)
        return HStack(spacing: 10) {
            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                menu.cableID = cable.id
                menu.tab = .cables
            } label: {
                HStack(spacing: 10) {
                    RouterPluggedSocket(colorIndex: cable.colorIndex)
                    Text(source)
                        .frame(maxWidth: .infinity)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(skin.alert)
                    Text(destination)
                        .frame(maxWidth: .infinity)
                }
                .font(.custom("AvenirNextCondensed-DemiBold", size: 21))
                .tracking(0.8)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(skin.keyInk)
                .padding(.leading, 8)
                .padding(.trailing, 12)
            }
            .buttonStyle(RouterKeyStyle(skin: skin, latched: picked))
            .accessibilityLabel(source + " to " + destination)
            .accessibilityHint("Opens this cable")

            Button {
                unplug(cable)
            } label: {
                Text("UNPLUG")
                    .font(.custom("AvenirNextCondensed-Bold", size: 19))
                    .tracking(0.8)
                    .foregroundStyle(skin.alert)
            }
            .buttonStyle(RouterKeyStyle(skin: skin))
            .frame(width: 100)
            .accessibilityLabel("Unplug " + source + " to " + destination)
        }
        .frame(height: 54)
    }

    private func endpointGrid(for jack: MS26Jack, connected: [PanelCable]) -> some View {
        let endpoints = Self.endpoints(for: jack)
        let rows = stride(from: 0, to: endpoints.count, by: 2).map { Array(endpoints[$0..<min($0 + 2, endpoints.count)]) }
        let full = jack.isInput && connected.count >= PanelRouting.cordsPerInput
        return VStack(spacing: 12) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(spacing: 14) {
                    ForEach(rows[row], id: \.self) { endpoint in
                        let lit = connected.contains { $0.output == endpoint || $0.input == endpoint }
                        Button {
                            pick(endpoint, for: jack)
                        } label: {
                            RouterKeyLabel(title: Self.name(endpoint), lens: lit, ink: skin.keyInk, size: 21)
                        }
                        .buttonStyle(RouterKeyStyle(skin: skin))
                        .frame(height: 50)
                        .accessibilityValue(lit ? "Connected" : "Not connected")
                    }
                    if rows[row].count == 1 { Color.clear.frame(height: 50) }
                }
            }
            RouterGlass(radius: 4) {
                Text(endpoints.isEmpty ? "Nothing on the faceplate can be patched here."
                     : full ? "This jack holds \(PanelRouting.cordsPerInput) cables. A new one replaces the oldest."
                     : "Only compatible \(jack.isInput ? "sources" : "destinations") are shown.")
                    .font(.system(size: 15))
                    .foregroundStyle(RouterGlassInk.label)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 11)
                    .padding(.horizontal, 12)
            }
        }
    }

    // MARK: CABLES

    @ViewBuilder
    private var cablesPage: some View {
        if let cable = selectedCable {
            RouterSection(title: "CONNECTION", skin: skin) {
                VStack(spacing: 12) {
                    RouterConnectionGlass(source: Self.name(cable.output), destination: Self.name(cable.input),
                                          colorIndex: cable.colorIndex, arrow: skin.alertOnGlass)
                    Button {
                        unplug(cable)
                    } label: {
                        RouterKeyLabel(title: "UNPLUG CABLE", lens: false, ink: skin.alert, size: 22, bold: true)
                    }
                    .buttonStyle(RouterKeyStyle(skin: skin))
                    .frame(height: 52)
                }
            }

            RouterSection(title: "CABLE COLOR", skin: skin) {
                HStack(spacing: 0) {
                    ForEach(0..<ms26CableColors.count, id: \.self) { index in
                        Button {
                            setColor(index, of: cable)
                        } label: {
                            RouterColorButton(index: index, selected: cable.colorIndex == index)
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(ms26CableColorNames[index] + " cable")
                        .accessibilityAddTraits(cable.colorIndex == index ? .isSelected : [])
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 6)
                .background(RouterTray(skin: skin, radius: 8))
            }

            RouterSection(title: "CONTROLLER PATCH LEARN", skin: skin) {
                RouterLearnPanel(midi: midi, route: PatchRoute(source: cable.output.rawValue, destination: cable.input.rawValue), skin: skin)
            }
        } else {
            RouterSection(title: "CONNECTION", skin: skin) {
                VStack(spacing: 10) {
                    RouterGlass {
                        VStack(spacing: 6) {
                            RouterMatrix(text: "NO CABLE SELECTED", pixel: 2.8)
                            Text("Tap a cord on the patch router, or pick one below.")
                                .font(.system(size: 15))
                                .foregroundStyle(RouterGlassInk.label)
                        }
                        .padding(.vertical, 16)
                    }
                    if let jack = menu.jack {
                        ForEach(connections(of: jack)) { cable in
                            connectionRow(cable)
                        }
                    }
                }
            }
        }
    }

    // MARK: Live state and actions

    private var selectedCable: PanelCable? {
        guard let id = menu.cableID else { return nil }
        return cables.first { $0.id == id }
    }

    private func connections(of jack: MS26Jack) -> [PanelCable] {
        cables.filter { $0.input == jack || $0.output == jack }
    }

    /// An endpoint on the JACKS tab: a jack already patched to this one shows that cord;
    /// any other makes the cord, through the same engine call a dragged cord uses.
    private func pick(_ endpoint: MS26Jack, for jack: MS26Jack) {
        let output = jack.isInput ? endpoint : jack
        let input = jack.isInput ? jack : endpoint
        if let existing = cables.first(where: { $0.output == output && $0.input == input }) {
            UISelectionFeedbackGenerator().selectionChanged()
            menu.cableID = existing.id
            return
        }
        guard MS26PatchRules.canConnect(output: output, input: input) else { return }
        engine.connectCable(output: output, input: input, color: MS26PatchMenu.nextFreeColor(cables))
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if let made = engine.panelCables.last(where: { $0.output == output && $0.input == input }) {
            menu.cableID = made.id
        }
        engine.showReadout(Self.name(output) + "  >  " + Self.name(input))
    }

    private func unplug(_ cable: PanelCable) {
        engine.removeCable(cable.id)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        engine.showReadout("UNPLUGGED  " + Self.name(cable.output) + "  >  " + Self.name(cable.input))
        if menu.cableID == cable.id {
            menu.cableID = nil
            // The CABLES tab has nothing left to show: go back to the jack.
            if menu.tab == .cables { menu.tab = .jacks }
        }
    }

    private func setColor(_ index: Int, of cable: PanelCable) {
        guard cable.colorIndex != index else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        engine.setCableColor(cable.id, color: index)
    }

    // MARK: Names

    static func name(_ jack: MS26Jack) -> String { PanelLayout.shared.jack(jack).label }

    /// Jacks are numbered along the faceplate: the 15 sources, then the 13 destinations.
    static func jackNumber(_ jack: MS26Jack) -> Int {
        ((MS26Jack.faceplateSources + MS26Jack.faceplateDestinations).firstIndex(of: jack) ?? -1) + 1
    }

    static func twoDigits(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }

    /// The faceplate jacks this one can be patched to, in faceplate order.
    static func endpoints(for jack: MS26Jack) -> [MS26Jack] {
        jack.isInput
            ? MS26Jack.faceplateSources.filter { MS26PatchRules.canConnect(output: $0, input: jack) }
            : MS26Jack.faceplateDestinations.filter { MS26PatchRules.canConnect(output: jack, input: $0) }
    }
}

// MARK: - Controller patch learn

/// The physical-controller patch learn for one cord (MIDIManager: the next three controller
/// messages are stored as one plug-in or unplug event). Watches the MIDI manager, which only
/// publishes while learning, so it is quiet the rest of the time.
private struct RouterLearnPanel: View {
    @ObservedObject var midi: MIDIManager
    let route: PatchRoute
    let skin: MS26RouterSkin

    private var learningThis: Bool { midi.learningRoute == route }
    private var learnsPlug: Bool { midi.learnedPatchMappings.contains { $0.route == route && $0.action == .connect } }
    private var learnsUnplug: Bool { midi.learnedPatchMappings.contains { $0.route == route && $0.action == .disconnect } }

    private var status: String {
        if learningThis { return "LEARNING  \(min(midi.learningCaptured.count, 3))/3" }
        if midi.learningRoute != nil { return "LEARNING OTHER CABLE" }
        switch (learnsPlug, learnsUnplug) {
        case (true, true): return "MAPPED  PLUG + UNPLUG"
        case (true, false): return "MAPPED  PLUG IN"
        case (false, true): return "MAPPED  UNPLUG"
        default: return "NO PHYSICAL MAPPING"
        }
    }

    private var caption: String {
        guard learningThis else { return "Capture the next 3 MIDI messages." }
        let n = min(midi.learningCaptured.count, 3)
        return (midi.learningAction == .disconnect ? "Unplug" : "Plug in") + " the cable on your controller now · \(n) of 3 captured."
    }

    var body: some View {
        VStack(spacing: 10) {
            RouterGlass(radius: 4) {
                RouterMatrix(text: status, pixel: 2.4)
                    .frame(height: 50)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(status.lowercased())

            Text(caption)
                .font(.system(size: 15))
                .foregroundStyle(skin.caption)
                .multilineTextAlignment(.center)

            Button {
                toggle(.connect)
            } label: {
                RouterKeyLabel(title: learningThis && midi.learningAction == .connect ? "CANCEL LEARN" : "START LEARN",
                               lens: learningThis && midi.learningAction == .connect,
                               ink: skin.keyInk, size: 22)
            }
            .buttonStyle(RouterKeyStyle(skin: skin))
            .frame(height: 52)
            .accessibilityHint("Learns plugging this cable in on a physical controller")

            HStack(spacing: 14) {
                Button {
                    toggle(.disconnect)
                } label: {
                    RouterKeyLabel(title: learningThis && midi.learningAction == .disconnect ? "CANCEL" : "LEARN UNPLUG",
                                   lens: learningThis && midi.learningAction == .disconnect,
                                   ink: skin.keyInk, size: 18)
                }
                .buttonStyle(RouterKeyStyle(skin: skin))

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    midi.clearPatchLearnMappings(for: route)
                } label: {
                    RouterKeyLabel(title: "FORGET MAPPING", lens: nil,
                                   ink: (learnsPlug || learnsUnplug) ? skin.alert : skin.keyInk.opacity(0.4), size: 18)
                }
                .buttonStyle(RouterKeyStyle(skin: skin))
                .disabled(!(learnsPlug || learnsUnplug))
            }
            .frame(height: 44)
        }
    }

    private func toggle(_ action: PatchLearnAction) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if learningThis && midi.learningAction == action {
            midi.cancelPatchLearn()
        } else {
            midi.beginPatchLearn(route: route, action: action)
        }
    }
}

// MARK: - Finish

/// The menu's colors for each faceplate finish. Sizes, type and positions are the same in both.
struct MS26RouterSkin {
    let plateArt: String
    /// Laid over the plate art: the Original's charcoal is darkened a touch; Platinum is left bare.
    let plateTint: Color
    let ink: Color
    let caption: Color
    let keyTop: Color
    let keyBottom: Color
    let keyInk: Color
    let keyLight: Color
    let keyEdge: Color
    let alert: Color
    let alertOnGlass: Color
    let trayTop: Color
    let trayBottom: Color
    let grooveDark: Color
    let grooveLight: Color
    let bevelLight: Color
    let panelEdge: Color
    let screwLight: Color
    let screwDark: Color

    init(_ faceplate: MS26Faceplate) {
        plateArt = faceplate.plateArt
        alertOnGlass = Color(red: 1.0, green: 0.16, blue: 0.13)
        switch faceplate {
        case .original:
            plateTint = Color.black.opacity(0.18)
            ink = MS26Palette.cream
            caption = Color(red: 0.86, green: 0.82, blue: 0.72)
            keyTop = Color(white: 0.17)
            keyBottom = Color(white: 0.065)
            keyInk = Color(red: 0.92, green: 0.88, blue: 0.79)
            keyLight = Color.white.opacity(0.20)
            keyEdge = Color.black
            alert = Color(red: 0.95, green: 0.18, blue: 0.13)
            trayTop = Color.black.opacity(0.62)
            trayBottom = Color.black.opacity(0.38)
            grooveDark = Color.black.opacity(0.75)
            grooveLight = Color.white.opacity(0.10)
            bevelLight = Color.white.opacity(0.14)
            panelEdge = Color.black
            screwLight = Color(white: 0.62)
            screwDark = Color(white: 0.16)
        case .platinum:
            plateTint = Color.clear
            ink = Color(white: 0.07)
            caption = Color(white: 0.12)
            keyTop = Color(white: 0.93)
            keyBottom = Color(white: 0.69)
            keyInk = Color(white: 0.08)
            keyLight = Color.white.opacity(0.95)
            keyEdge = Color(white: 0.34)
            alert = Color(red: 0.68, green: 0.05, blue: 0.04)
            trayTop = Color.black.opacity(0.30)
            trayBottom = Color.black.opacity(0.10)
            grooveDark = Color.black.opacity(0.38)
            grooveLight = Color.white.opacity(0.75)
            bevelLight = Color.white.opacity(0.70)
            panelEdge = Color(white: 0.30)
            screwLight = Color(white: 0.97)
            screwDark = Color(white: 0.45)
        }
    }
}

/// Lettering inside the black glass windows (black in both finishes).
enum RouterGlassInk {
    static let label = Color(red: 0.90, green: 0.87, blue: 0.80)
    static let dim = Color(red: 0.62, green: 0.59, blue: 0.53)
}

// MARK: - Parts

/// A panel section: a groove across the plate, its title between two screws, then its controls.
private struct RouterSection<Content: View>: View {
    let title: String
    let skin: MS26RouterSkin
    let content: Content

    init(title: String, skin: MS26RouterSkin, @ViewBuilder content: () -> Content) {
        self.title = title
        self.skin = skin
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                RouterScrew(skin: skin)
                Text(title)
                    .font(.custom("AvenirNextCondensed-DemiBold", size: 21))
                    .tracking(1.1)
                    .foregroundStyle(skin.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                RouterScrew(skin: skin)
            }
            .padding(.horizontal, 12)
            content
                .padding(.horizontal, 30)
        }
        .padding(.top, 12)
        .padding(.bottom, 14)
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                skin.grooveDark.frame(height: 1)
                skin.grooveLight.frame(height: 1)
            }
            .padding(.horizontal, 6)
        }
    }
}

/// A hardware key. `latched`: the lit tab (pushed in a little and kept there).
struct RouterKeyStyle: ButtonStyle {
    let skin: MS26RouterSkin
    var latched = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed || latched
        let shape = RoundedRectangle(cornerRadius: 5)
        return configuration.label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(shape.fill(LinearGradient(colors: down ? [skin.keyBottom, skin.keyTop] : [skin.keyTop, skin.keyBottom],
                                                  startPoint: .top, endPoint: .bottom)))
            .overlay(shape.inset(by: 1.6)
                .stroke(LinearGradient(colors: [skin.keyLight, skin.keyLight.opacity(0)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 1)
                .opacity(down ? 0.35 : 1))
            .overlay(shape.stroke(skin.keyEdge, lineWidth: 1.2))
            .shadow(color: .black.opacity(down ? 0.25 : 0.55), radius: down ? 1 : 2.5, y: down ? 0.5 : 2)
            .offset(y: configuration.isPressed ? 1 : 0)
            .opacity(isEnabled ? 1 : 0.7)
            .contentShape(shape)
    }
}

/// A key's lettering, with its indicator lens at the left (`lens`: nil = no lens, false = dark, true = lit).
struct RouterKeyLabel: View {
    let title: String
    let lens: Bool?
    let ink: Color
    var size: CGFloat = 21
    var bold = false

    var body: some View {
        ZStack {
            Text(title)
                .font(.custom(bold ? "AvenirNextCondensed-Bold" : "AvenirNextCondensed-DemiBold", size: size))
                .tracking(0.9)
                .foregroundStyle(ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, lens == nil ? 10 : 40)
            if let lens {
                HStack {
                    RouterLens(lit: lens)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 16)
            }
        }
    }
}

/// A round indicator lens set into the plate: dark red when off, glowing when lit.
struct RouterLens: View {
    let lit: Bool
    var size: CGFloat = 15

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color.black.opacity(0.85), Color.white.opacity(0.25)], startPoint: .top, endPoint: .bottom))
                .frame(width: size + 5, height: size + 5)
            Circle()
                .fill(RadialGradient(
                    colors: lit
                        ? [Color(red: 1.0, green: 0.62, blue: 0.52), Color(red: 0.96, green: 0.10, blue: 0.07), Color(red: 0.48, green: 0.02, blue: 0.02)]
                        : [Color(red: 0.44, green: 0.09, blue: 0.08), Color(red: 0.24, green: 0.03, blue: 0.03), Color(red: 0.09, green: 0.01, blue: 0.01)],
                    center: UnitPoint(x: 0.38, y: 0.34), startRadius: 0.5, endRadius: size * 0.62))
                .frame(width: size, height: size)
                .overlay(Ellipse()
                    .fill(LinearGradient(colors: [Color.white.opacity(lit ? 0.55 : 0.22), .clear], startPoint: .top, endPoint: .bottom))
                    .frame(width: size * 0.6, height: size * 0.36)
                    .offset(y: -size * 0.2))
                .shadow(color: lit ? Color(red: 1, green: 0.1, blue: 0.05).opacity(0.75) : .clear, radius: lit ? 4 : 0)
        }
        .accessibilityHidden(true)
    }
}

/// A cross-head panel screw.
struct RouterScrew: View {
    let skin: MS26RouterSkin

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [skin.screwLight, skin.screwDark], center: UnitPoint(x: 0.35, y: 0.3),
                                     startRadius: 0.5, endRadius: 9))
            Capsule().fill(Color.black.opacity(0.7)).frame(width: 8, height: 1.8).rotationEffect(.degrees(40))
            Capsule().fill(Color.black.opacity(0.7)).frame(width: 8, height: 1.8).rotationEffect(.degrees(130))
            Circle().stroke(Color.black.opacity(0.6), lineWidth: 0.8)
        }
        .frame(width: 14, height: 14)
        .shadow(color: .black.opacity(0.45), radius: 0.8, y: 0.8)
        .accessibilityHidden(true)
    }
}

/// A recessed tray in the plate (behind the tabs and the color buttons).
struct RouterTray: View {
    let skin: MS26RouterSkin
    let radius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        shape.fill(LinearGradient(colors: [skin.trayTop, skin.trayBottom], startPoint: .top, endPoint: .bottom))
            .overlay(shape.stroke(Color.black.opacity(0.85), lineWidth: 4).blur(radius: 3).offset(y: 1.5).mask(shape))
            .overlay(shape.stroke(LinearGradient(colors: [Color.black.opacity(0.5), skin.grooveLight], startPoint: .top, endPoint: .bottom),
                                  lineWidth: 1))
    }
}

/// A recessed black glass window: inset shadow, a faint glare, and a lit lower lip.
struct RouterGlass<Content: View>: View {
    var radius: CGFloat = 6
    let content: Content

    init(radius: CGFloat = 6, @ViewBuilder content: () -> Content) {
        self.radius = radius
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        content
            .frame(maxWidth: .infinity)
            .background(shape.fill(LinearGradient(colors: [Color(white: 0.012), Color(white: 0.055)], startPoint: .top, endPoint: .bottom)))
            .overlay(shape
                .fill(LinearGradient(colors: [Color.white.opacity(0.09), Color.white.opacity(0.02), .clear],
                                     startPoint: .topLeading, endPoint: UnitPoint(x: 0.55, y: 0.75)))
                .allowsHitTesting(false))
            .overlay(shape.stroke(Color.black, lineWidth: 6).blur(radius: 3.5).offset(y: 2).mask(shape).allowsHitTesting(false))
            .clipShape(shape)
            .overlay(shape.stroke(Color.black.opacity(0.9), lineWidth: 1.2))
            .padding(2.5)
            .background(RoundedRectangle(cornerRadius: radius + 2)
                .fill(LinearGradient(colors: [Color.black.opacity(0.55), Color.white.opacity(0.22)], startPoint: .top, endPoint: .bottom)))
    }
}

/// Red dot-matrix lettering, centered (MatrixDisplayText draws from its left edge).
struct RouterMatrix: View {
    let text: String
    var pixel: CGFloat = 3

    var body: some View {
        let spacing = pixel * 0.4
        let count = CGFloat(min(text.count, 24))
        let width = max(1, count * (pixel * 5 + spacing * 4 + pixel * 1.8) - pixel * 1.8)
        MatrixDisplayText(text: text, pixelSize: pixel, spacing: spacing)
            .frame(width: width)
            .shadow(color: MS26Palette.memoryRed.opacity(0.45), radius: 3)
    }
}

/// A patch socket: chrome nut, dark ring, black hole.
private struct RouterSocket: View {
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.black.opacity(0.8))
                .frame(width: size, height: size)
            Circle()
                .fill(AngularGradient(colors: [Color(white: 0.95), Color(white: 0.42), Color(white: 0.86), Color(white: 0.30), Color(white: 0.95)],
                                      center: .center))
                .frame(width: size * 0.88, height: size * 0.88)
            Circle()
                .fill(Color(white: 0.10))
                .frame(width: size * 0.58, height: size * 0.58)
                .overlay(Circle().stroke(Color.black, lineWidth: 2))
            Circle()
                .fill(Color.black)
                .frame(width: size * 0.36, height: size * 0.36)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A socket with a cord plugged in, the cord leaving down to the left (connection rows).
private struct RouterPluggedSocket: View {
    let colorIndex: Int

    var body: some View {
        ZStack {
            Capsule()
                .fill(RouterCableShade.base(colorIndex))
                .overlay(Capsule().stroke(Color.black.opacity(0.6), lineWidth: 1))
                .frame(width: 36, height: 8)
                .rotationEffect(.degrees(-28))
                .offset(x: -16, y: 9)
            RouterSocket(size: 36)
            Circle()
                .fill(RouterCableShade.base(colorIndex))
                .frame(width: 11, height: 11)
                .overlay(Circle().stroke(Color.black.opacity(0.7), lineWidth: 1.5))
        }
        .frame(width: 44, height: 44)
        .accessibilityHidden(true)
    }
}

private enum RouterCableShade {
    static func rgb(_ index: Int) -> (Double, Double, Double) {
        ms26CableRGB[((index % ms26CableRGB.count) + ms26CableRGB.count) % ms26CableRGB.count]
    }
    static func base(_ index: Int) -> Color {
        let c = rgb(index)
        return Color(red: c.0, green: c.1, blue: c.2)
    }
    static func light(_ index: Int) -> Color {
        let c = rgb(index)
        return Color(red: min(1, c.0 + 0.28), green: min(1, c.1 + 0.28), blue: min(1, c.2 + 0.28))
    }
    static func dark(_ index: Int) -> Color {
        let c = rgb(index)
        return Color(red: c.0 * 0.5, green: c.1 * 0.5, blue: c.2 * 0.5)
    }
}

/// CABLES › CONNECTION: both jacks with the cord between them, in the cord's color.
private struct RouterConnectionGlass: View {
    let source: String
    let destination: String
    let colorIndex: Int
    let arrow: Color

    private static let column: CGFloat = 150
    private static let socket: CGFloat = 46
    private static let captionHeight: CGFloat = 20
    private static let gap: CGFloat = 8

    var body: some View {
        RouterGlass {
            ZStack(alignment: .top) {
                // The cord runs from socket center to socket center, sagging a little.
                Canvas { context, size in
                    Self.drawCord(in: context, size: size, colorIndex: colorIndex)
                }
                .frame(height: Self.socket / 2 + 40)
                .padding(.horizontal, Self.column / 2)
                .padding(.top, Self.captionHeight + Self.gap)

                Image(systemName: "arrow.right")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(arrow)
                    .padding(.top, Self.captionHeight + 2)

                HStack(spacing: 0) {
                    end("SOURCE", source)
                    Spacer(minLength: 0)
                    end("DESTINATION", destination)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
    }

    // Built in typed steps: one long `+` chain inside `body` timed out Xcode 26's type-checker.
    private var spokenLabel: String {
        let colorName: String = ms26CableColorNames[colorIndex % ms26CableColorNames.count]
        let ends: String = "Source " + source + ", destination " + destination
        return ends + ", " + colorName + " cable"
    }

    private static func drawCord(in context: GraphicsContext, size: CGSize, colorIndex: Int) {
        let y: CGFloat = socket / 2
        let a = CGPoint(x: 0, y: y)
        let b = CGPoint(x: size.width, y: y)
        var cord = Path()
        cord.move(to: a)
        cord.addQuadCurve(to: b, control: CGPoint(x: size.width / 2, y: y + 46))
        let base: Color = RouterCableShade.base(colorIndex)
        let dark: Color = RouterCableShade.dark(colorIndex)
        let light: Color = RouterCableShade.light(colorIndex).opacity(0.75)
        context.stroke(cord, with: .color(Color.black.opacity(0.75)), style: StrokeStyle(lineWidth: 12, lineCap: .round))
        context.stroke(cord, with: .color(dark), style: StrokeStyle(lineWidth: 9, lineCap: .round))
        context.stroke(cord.offsetBy(dx: 0, dy: -1), with: .color(base), style: StrokeStyle(lineWidth: 6.5, lineCap: .round))
        context.stroke(cord.offsetBy(dx: 0, dy: -2.4), with: .color(light), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
    }

    private func end(_ caption: String, _ name: String) -> some View {
        VStack(spacing: Self.gap) {
            Text(caption)
                .font(.custom("AvenirNextCondensed-DemiBold", size: 17))
                .tracking(0.9)
                .foregroundStyle(RouterGlassInk.label)
                .frame(height: Self.captionHeight)
            RouterSocket(size: Self.socket)
            Text(name)
                .font(.custom("AvenirNextCondensed-DemiBold", size: 21))
                .tracking(0.9)
                .foregroundStyle(RouterGlassInk.label)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(width: Self.column)
    }
}

/// One cord-color button: a colored cap in a dark bezel; the cord's color gets a bright ring.
private struct RouterColorButton: View {
    let index: Int
    let selected: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color.black.opacity(0.9), Color(white: 0.35)], startPoint: .top, endPoint: .bottom))
                .frame(width: 52, height: 52)
            Circle()
                .fill(RadialGradient(colors: [RouterCableShade.light(index), RouterCableShade.base(index), RouterCableShade.dark(index)],
                                     center: UnitPoint(x: 0.38, y: 0.32), startRadius: 1, endRadius: 26))
                .frame(width: 42, height: 42)
                .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1))
            if selected {
                Circle()
                    .stroke(LinearGradient(colors: [Color.white, Color(white: 0.7)], startPoint: .top, endPoint: .bottom), lineWidth: 3.5)
                    .frame(width: 47, height: 47)
                    .shadow(color: .black.opacity(0.6), radius: 1.5, y: 1)
            }
        }
        .frame(width: 54, height: 54)
        .contentShape(Circle())
    }
}
