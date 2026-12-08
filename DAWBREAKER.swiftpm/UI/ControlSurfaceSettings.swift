// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Settings › MIDI › Control Surfaces
//
// Add a surface from the list of models (Model/ControlSurfaces.swift), pick the MIDI port it
// sends on and the one its lights and motors go to, switch it off and on, remove it. A learned
// surface lists every control it can have with LEARN / CLEAR; a Recording Light picks the
// message it sends. The session side is Model/Session+ControlSurfaces.swift.

struct ControlSurfacesPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var midi: MIDIInput
    @ObservedObject private var hub: ControlSurfaceHub

    init(session: Session) {
        _midi = ObservedObject(wrappedValue: session.engine.midiInput)
        _hub = ObservedObject(wrappedValue: session.surfaceHub)
    }

    var body: some View {
        let _ = session.settingsVersion
        let destinations = session.surfaceDestinations
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(footer: "A control surface runs the mixer and the transport: its faders, knobs, buttons, jog wheel and displays follow the song, and its motor faders move with automation. Banks of 8 tracks follow the mixer's order; each extender or console unit takes the next 8. Surfaces that connect over Ethernet through their maker's desktop software can't connect to an iPad.") {
                SettingsRow(title: "Add Surface", last: true) {
                    Menu {
                        ForEach(SurfaceCatalog.models) { m in
                            Button(m.name) { session.addSurface(m.id) }
                        }
                    } label: {
                        HardwareKeyLabel(title: "ADD", icon: "plus", height: 28)
                    }
                }
            }
            ForEach(hub.configs) { c in
                if let model = c.model { surface(c, model, destinations: destinations) }
            }
        }
        .onDisappear { if let l = hub.learning { session.learnSurfaceControl(l.surface, nil) } }
    }

    @ViewBuilder
    private func surface(_ c: SurfaceConfig, _ model: SurfaceModel, destinations: [String]) -> some View {
        let online = hub.online.contains(c.id)
        let status = !c.enabled ? "Off" : (online ? "Connected" : (c.input.isEmpty && model.proto != .recordLight ? "Pick its MIDI port" : "Waiting for the unit"))
        SettingsSection(header: model.name, footer: model.setup.isEmpty ? model.detail : model.detail + ". " + model.setup) {
            SettingsRow(title: "On", subtitle: status) {
                SettingsSwitch(isOn: Binding(get: { c.enabled }, set: { v in session.updateSurface(c.id) { $0.enabled = v } }))
            }
            if model.proto != .recordLight {
                SettingsRow(title: "MIDI In") {
                    SettingsChoice(options: [""] + midi.sourceNames, selected: c.input, label: { $0.isEmpty ? "None" : $0 }) { v in
                        session.updateSurface(c.id) { $0.input = v }
                    }
                }
            }
            SettingsRow(title: "MIDI Out", subtitle: model.proto == .recordLight ? nil : "Lights, motor faders and displays") {
                SettingsChoice(options: [""] + destinations, selected: c.output,
                               label: { $0.isEmpty ? (model.proto == .recordLight ? "None" : "Same as MIDI In") : $0 }) { v in
                    session.updateSurface(c.id) { $0.output = v }
                }
            }
            if model.proto == .recordLight { recordLight(c) }
            if model.proto == .learned { learned(c, model) }
            SettingsRow(title: "Remove Surface", last: true) {
                HardwareKey(title: "REMOVE", height: 28) { session.removeSurface(c.id) }
            }
        }
    }

    @ViewBuilder
    private func recordLight(_ c: SurfaceConfig) -> some View {
        SettingsRow(title: "Message") {
            SettingsChoice(options: [UInt8(0x90), UInt8(0xB0)], selected: c.lightKind, label: { $0 == 0x90 ? "Note" : "Controller" }) { v in
                session.updateSurface(c.id) { $0.lightKind = v }
            }
        }
        SettingsRow(title: "Channel") {
            SettingsNumber(value: Int(c.lightChannel) + 1, range: 1...16) { v in session.updateSurface(c.id) { $0.lightChannel = UInt8(v - 1) } }
        }
        SettingsRow(title: c.lightKind == 0x90 ? "Note" : "Controller Number") {
            SettingsNumber(value: Int(c.lightNumber), range: 0...127) { v in session.updateSurface(c.id) { $0.lightNumber = UInt8(v) } }
        }
    }

    @ViewBuilder
    private func learned(_ c: SurfaceConfig, _ model: SurfaceModel) -> some View {
        ForEach(LearnedControl.all(strips: model.strips), id: \.self) { control in
            let binding = c.bindings.first { $0.control == control }
            let listening = hub.learning?.surface == c.id && hub.learning?.control == control
            let subtitle = listening ? "MOVE OR PRESS IT ON THE UNIT…"
                : (binding.map { $0.key.label + ($0.relative ? " · RELATIVE" : "") } ?? "Not learned")
            SettingsRow(title: control.label, subtitle: subtitle) {
                HStack(spacing: 8) {
                    HardwareKey(title: "LEARN", highlighted: listening, height: 28) { session.learnSurfaceControl(c.id, control) }
                    HardwareKey(title: "CLEAR", height: 28) { session.clearSurfaceControl(c.id, control) }
                        .disabled(binding == nil)
                }
            }
        }
    }
}
