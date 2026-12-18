// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The host's own controls of a plug-in (Model/Session+PluginControls.swift)
//
// One control (a knob, a switch or a choice menu) works the same on a Quick Track card and in
// a plug-in's generic window: it reads the plug-in's value and moves it as its own face would,
// one undo step per touch.

/// One control of a plug-in: a value menu for choices, a switch, or a knob.
struct PluginControlCell: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    let instance: UUID
    let spec: ParameterSpec
    let tint: Color
    var diameter: CGFloat = 30
    var width: CGFloat = 50
    /// The value under the control (the generic window); cards show it in the control bar.
    var showsValue = false

    var body: some View {
        PluginControlBody(live: session.controlLive(instance, spec.id), instance: instance, spec: spec, tint: tint,
                          diameter: diameter, width: width, showsValue: showsValue)
    }
}

/// Native controls retain their individual value observation and gesture transactions.
struct PluginHUDControls: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    let instanceID: UUID
    @State private var query = ""

    var body: some View {
        let specs = session.pluginControlSpecs(instanceID)
        let shown = specs.filter { query.isEmpty || $0.label.localizedCaseInsensitiveContains(query) }
        let tint = session.pluginWindowKind(instanceID)?.tint ?? Hardware.capBlue
        VStack(spacing: 12) {
            TextField("Search controls", text: $query)
                .textFieldStyle(.plain)
                .foregroundStyle(Hardware.textPrimary)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .padding(14).background(NewTrackCarouselStyle.parameterHUD())
                .accessibilityLabel("Search plugin controls")
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 156), spacing: 16)], spacing: 16) {
                    ForEach(shown, id: \.id) { spec in
                        PluginControlCell(instance: instanceID, spec: spec, tint: tint,
                                          diameter: 48, width: 120, showsValue: true)
                            .padding(.vertical, 18).frame(maxWidth: .infinity)
                            .background {
                                NewTrackCarouselStyle.parameterHUD()
                                    .shadow(color: Hardware.shade(0.18), radius: 6, x: 0, y: 4)
                            }
                    }
                }
                if shown.isEmpty {
                    Text(query.isEmpty ? "Use Editor for this plug-in's controls." : "No matching controls")
                        .foregroundStyle(Hardware.textSecondary).padding()
                }
            }
            .stillWhileKnobsTurn()
        }
        .padding(16)
    }
}

private struct PluginControlBody: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject var live: ParameterLive
    let instance: UUID
    let spec: ParameterSpec
    let tint: Color
    let diameter: CGFloat
    let width: CGFloat
    let showsValue: Bool

    private func set(_ v: Double) { session.setPluginControl(instance, spec.id, v) }
    private func begin() { session.beginGesture() }
    private func end() { session.endGesture(label: PluginControls.title(spec.label)) }
    private func text(_ v: Double) -> String { session.pluginControlText(instance, spec, v) }

    var body: some View {
        VStack(spacing: 4) {
            Text(PluginControls.title(spec.label)).font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                .lineLimit(showsValue ? 2 : 1).multilineTextAlignment(.center).frame(width: width)
            if spec.unit == .steps {
                Menu {
                    ForEach(Array(spec.stepNames.enumerated()), id: \.offset) { i, n in
                        if !n.isEmpty { Button(n) { begin(); set(Double(i)); end() } }
                    }
                } label: {
                    HStack(spacing: 2) {
                        let i = Int(live.value.rounded())
                        Text(spec.stepNames.indices.contains(i) && !spec.stepNames[i].isEmpty ? spec.stepNames[i] : "—")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 7)).foregroundStyle(Hardware.textSecondary)
                    }
                    .frame(width: width, height: showsValue ? 44 : 30)
                }
                .accessibilityLabel(PluginControls.title(spec.label))
            } else if spec.unit == .toggle {
                let on = live.value >= 0.5
                Button { begin(); set(on ? spec.minimum : spec.maximum); end() } label: {
                    Text(on ? "On" : "Off").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(on ? Color.black.opacity(0.85) : Hardware.textPrimary)
                        .frame(width: showsValue ? 60 : 40, height: showsValue ? 44 : 24)
                        .background {
                            NeuSurface(style: on ? .lit : .raised, fill: on ? tint : paletteWatch.control, corner: 6, depth: 1.5)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(PluginControls.title(spec.label))
                .accessibilityValue(on ? "On" : "Off")
            } else {
                let channel = session.channelHolding(instance: instance)
                let target = AutomationTarget.parameter(instance: instance, id: spec.id)
                HardwareKnob(value: Binding(get: { live.value }, set: set), spec: spec, cap: tint, diameter: diameter, showLabel: false,
                             onBegin: begin, onEnd: end, text: text)
                    // Modulation (UI/ModulationRing.swift): the reach and the moving value, and the knob's Modulate menu.
                    .overlay { if let channel { ModulationRing(session: session, channel: channel, target: target, diameter: diameter, tint: tint) } }
                    .dawContextMenu { if let channel { ModulateMenuItems(session: session, channel: channel, target: target) } }
                    .modifier(PluginKnobModulationDrop(session: session, channel: channel, target: target))
            }
            if showsValue {
                Text(text(live.value)).font(.system(size: 10, weight: .medium)).monospacedDigit()
                    .foregroundStyle(Hardware.textPrimary).lineLimit(1).frame(width: width)
            }
        }
    }
}

/// Every control of a plug-in, grouped as the plug-in groups them, with a search: the window
/// of an AUv3 that has no view of its own (or its Controls view, the View › Controls).
struct GenericPluginControlsView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    let instanceID: UUID
    var tint: Color = Hardware.capBlue
    @State private var query = ""

    var body: some View {
        let unit = session.auv3Unit(instanceID)
        let params = session.auv3Parameters(instanceID)
        let specs = Dictionary(session.pluginControlSpecs(instanceID).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let shown = PluginControls.matching(params, query)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                TextField("Search \(params.count) parameters", text: $query)
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Hardware.textPrimary)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Hardware.textSecondary) }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12).frame(height: 36)
            .background(Hardware.panel)
            if params.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Text(unit == nil ? "The plug-in is loading." : "This plug-in has no parameters to show.")
                        .font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(PluginControls.sections(shown, untitled: unit?.component.name ?? "Parameters")) { section in
                            Text(section.title.uppercased()).font(Hardware.label(10)).kerning(1).foregroundStyle(Hardware.textSecondary)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84, maximum: 110), spacing: 10)], alignment: .leading, spacing: 12) {
                                ForEach(section.params, id: \.address) { p in
                                    if let spec = specs[AUv3Parameter.id(p.address)] {
                                        PluginControlCell(instance: instanceID, spec: spec, tint: tint, diameter: 40, width: 84, showsValue: true)
                                    }
                                }
                            }
                        }
                    }
                    .padding(14)
                }
                .stillWhileKnobsTurn()
            }
        }
        .background(Hardware.surround)
    }
}

/// A dragged modulator dropped on a plug-in knob on a channel (UI/ModulationRing.swift).
private struct PluginKnobModulationDrop: ViewModifier {
    let session: Session
    let channel: UUID?
    let target: AutomationTarget
    func body(content: Content) -> some View {
        if let channel { content.modulationDrop(session: session, channel: channel, target: target) } else { content }
    }
}
