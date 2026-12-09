// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Track routing menu (the sliders button at the top of the Fader window)
//
// The channel strip Options › Output page, for the selected channel:
//
//   [Search]
//   ✓ Output        Stereo Output ›     (‹ Output: ✓ Stereo Output)
//     Bus                         ›     (‹ Output: Bus 1 Aux 1, Bus 2 Aux 2, Bus 3 Sum 3 …,
//                                        Create New Bus)
//   Pan Options          Balance ⌃⌄     (Stereo Pan / ✓ Balance)
//   Record MIDI          Input     ›     (MIDI tracks: ✓ Input, After ARP … — Record MIDI to Track Here)
//     No Sub Master Fader
//   ✓ Sub 1  (SUB 1)
//   Remove Output Assignment            (red)
//
// Typing in Search lists every matching item from every page in one list. All the rules
// and the edits are in Model/TrackRouting.swift; this view only shows them.

struct TrackRoutingMenu: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let done: () -> Void
    @EnvironmentObject var session: Session
    @State private var query = ""
    @AppStorage(MIDIPreviewColors.faderKey) private var multibandMIDI = true
    @AppStorage(MIDIPreviewColors.faderAudioKey) private var multibandAudio = true

    var body: some View {
        // Read so every edit (structureVersion) redraws the checkmarks.
        let _ = session.structureVersion
        NavigationStack {
            Group {
                if let track = session.project.track(channelID) {
                    List {
                        Group {
                            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                                Section("Fader Display") {
                                    Toggle("Multiband MIDI Previews", isOn: $multibandMIDI)
                                    Toggle("Multiband Audio Previews", isOn: $multibandAudio)
                                }
                                mainPage(track)
                            } else {
                                searchResults(track)
                            }
                        }
                        .menuRows()
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                } else {
                    Text("Select a track").foregroundStyle(Hardware.textSecondary)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle("Output")
            .navigationBarTitleDisplayMode(.inline)
        }
        .frame(width: 340, height: 480)
        .menuGlass()
    }

    // MARK: State

    private var isMaster: Bool { channelID == session.project.master.id }
    private var isTrack: Bool { session.project.tracks.contains { $0.id == channelID } }
    private var destination: OutputDestination { session.project.outputDestination(of: channelID) }

    /// Stereo Output: straight out, or through a sub master fader (a Folder Stack's main).
    private var playsToStereo: Bool {
        switch destination {
        case .stereo: return true
        case .none: return false
        case .channel(let id): return !session.project.isBusTarget(id)
        }
    }

    private var currentBus: RoutingBus? {
        guard case .channel(let id) = destination else { return nil }
        return session.project.routingBuses.first { $0.channelID == id }
    }

    // MARK: Pages

    @ViewBuilder private func mainPage(_ track: Track) -> some View {
        Section {
            NavigationLink {
                outputPage
            } label: {
                checkRow(checked: playsToStereo) {
                    HStack {
                        Text("Output")
                        Spacer()
                        Text(destination == .none ? "No Output" : "Stereo Output").foregroundStyle(Hardware.textSecondary)
                    }
                }
            }
            if !isMaster {
                NavigationLink {
                    busPage
                } label: {
                    checkRow(checked: currentBus != nil) {
                        HStack {
                            Text("Bus")
                            Spacer()
                            if let b = currentBus {
                                Text("Bus \(b.number) · \(display(b.name))").foregroundStyle(Hardware.textSecondary).lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
        Section { panOptionsRow(track) }
        if track.kind == .midi && track.supportsInstrument {
            // Record MIDI to Track Here (Model/Session+MidiRecordPoint.swift), as on the slots' menus.
            Section {
                NavigationLink { recordMidiPage(track) } label: {
                    HStack {
                        Text("Record MIDI")
                        Spacer()
                        Text(track.midiRack.recordPointTitle).foregroundStyle(Hardware.textSecondary).lineLimit(1)
                    }
                }
            }
        }
        if isTrack { Section { subMasterRows } }
        if !isMaster { Section { removeRow } }
    }

    private var outputPage: some View {
        List {
            Section { stereoRow }.menuRows()
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .navigationTitle("Output")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Where the track records MIDI: its input, or after one of its MIDI FX (chain order).
    private func recordMidiPage(_ track: Track) -> some View {
        let point = track.midiRack.recordPoint
        return List {
            Section {
                ForEach(Array(track.midiRack.recordChoices.enumerated()), id: \.offset) { _, c in
                    Button { session.setMidiRecordPoint(channelID: track.id, after: c.id) } label: {
                        checkRow(checked: point == c.id) { Text(c.title).foregroundStyle(Hardware.textPrimary) }
                    }
                    .buttonStyle(.plain)
                }
            } footer: {
                Text("After a MIDI FX, the take is what that plug-in plays (an arpeggio, a chord). The regions play into the chain after it.")
            }
            .menuRows()
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .navigationTitle("Record MIDI")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var busPage: some View {
        List {
            Group {
                Section {
                    ForEach(session.project.routingBuses) { bus in busRow(bus) }
                    if session.project.routingBuses.isEmpty {
                        Text("No buses yet").foregroundStyle(Hardware.textSecondary)
                    }
                }
                Section { newBusRow }
            }
            .menuRows()
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .navigationTitle("Bus")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Search: every item from every page whose words match.
    @ViewBuilder private func searchResults(_ track: Track) -> some View {
        let buses = session.project.routingBuses.filter { matches("Bus \($0.number) \($0.name)") }
        let subs = isTrack ? session.project.availableSubMasters(for: channelID).filter { matches("Sub \($0.number) \($0.name) sub master fader") } : []
        let panModes = PanMode.allCases.filter { matches("Pan Options \($0.title)") }
        let showStereo = matches("Output Stereo Output")
        let showNewBus = !isMaster && matches("Create New Bus Aux")
        let showNoSub = isTrack && matches("No Sub Master Fader")
        let showRemove = !isMaster && matches("Remove Output Assignment")
        if showStereo { Section("Output") { stereoRow } }
        if !isMaster && (!buses.isEmpty || showNewBus) {
            Section("Bus") {
                ForEach(buses) { bus in busRow(bus) }
                if showNewBus { newBusRow }
            }
        }
        if !panModes.isEmpty {
            Section("Pan Options") {
                ForEach(panModes, id: \.self) { mode in
                    Button { session.setPanMode(channelID, mode) } label: {
                        checkRow(checked: track.panMode == mode) { Text(mode.title).foregroundStyle(Hardware.textPrimary) }
                    }
                }
            }
        }
        if showNoSub || !subs.isEmpty {
            Section("Sub Master Fader") {
                if showNoSub { noSubRow }
                ForEach(subs) { sub in subRow(sub) }
            }
        }
        if showRemove { Section { removeRow } }
        if !showStereo && buses.isEmpty && !showNewBus && panModes.isEmpty && !showNoSub && subs.isEmpty && !showRemove {
            Text("No results for “\(query)”").foregroundStyle(Hardware.textSecondary)
        }
    }

    // MARK: Rows

    private var stereoRow: some View {
        Button { session.setOutputStereo(channelID) } label: {
            checkRow(checked: playsToStereo) { Text("Stereo Output").foregroundStyle(Hardware.textPrimary) }
        }
    }

    private func busRow(_ bus: RoutingBus) -> some View {
        let allowed = session.project.availableBuses(for: channelID).contains { $0.channelID == bus.channelID }
        return Button { session.setOutputBus(channelID, to: bus.channelID) } label: {
            checkRow(checked: currentBus?.channelID == bus.channelID) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Bus \(bus.number)").font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                    Text(display(bus.name)).foregroundStyle(allowed ? Hardware.textPrimary : Hardware.textSecondary)
                    if !allowed {
                        Text(bus.channelID == channelID ? "This channel" : "Would feed itself").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                    }
                }
            }
        }
        .disabled(!allowed)
    }

    private var newBusRow: some View {
        Button { session.setOutputNewAux(channelID) } label: {
            checkRow(checked: false) {
                Text("Create New Bus").foregroundStyle(Hardware.capBlue)
            }
        }
    }

    private func panOptionsRow(_ track: Track) -> some View {
        Menu {
            ForEach(PanMode.allCases, id: \.self) { mode in
                Button { session.setPanMode(channelID, mode) } label: {
                    if track.panMode == mode { MenuCheckedLabel(mode.title) } else { Text(mode.title) }
                }
            }
        } label: {
            HStack {
                Text("Pan Options").foregroundStyle(Hardware.textPrimary)
                Spacer()
                Text(track.panMode.title).foregroundStyle(Hardware.textSecondary)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 28)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Pan Options, \(track.panMode.title)")
    }

    @ViewBuilder private var subMasterRows: some View {
        noSubRow
        ForEach(session.project.availableSubMasters(for: channelID)) { sub in subRow(sub) }
    }

    private var noSubRow: some View {
        Button { session.setSubMaster(channelID, to: nil) } label: {
            checkRow(checked: session.project.subMaster(of: channelID) == nil) { Text("No Sub Master Fader").foregroundStyle(Hardware.textPrimary) }
        }
    }

    private func subRow(_ sub: SubMasterFader) -> some View {
        Button { session.setSubMaster(channelID, to: sub.channelID) } label: {
            checkRow(checked: session.project.subMaster(of: channelID) == sub.channelID) {
                Text("Sub \(sub.number)  (\(display(sub.name)))").foregroundStyle(Hardware.textPrimary)
            }
        }
    }

    private var removeRow: some View {
        Button(role: .destructive) { session.removeOutputAssignment(channelID); done() } label: {
            Text("Remove Output Assignment").foregroundStyle(Color(red: 0.95, green: 0.33, blue: 0.30))
        }
    }

    // MARK: Helpers

    /// A row with the leading checkmark column (empty when unchecked, so titles line up).
    private func checkRow<Title: View>(checked: Bool, @ViewBuilder title: () -> Title) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Hardware.capBlue)
                .opacity(checked ? 1 : 0)
                .frame(width: 18)
            title()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityAddTraits(checked ? .isSelected : [])
    }

    /// Channel names are stored in capitals (SUM 3, AUX 1); the menu shows them (Sum 3).
    private func display(_ name: String) -> String { name.capitalized }

    private func matches(_ text: String) -> Bool {
        let words = query.lowercased().split(separator: " ")
        let hay = text.lowercased()
        return words.allSatisfy { hay.contains($0) }
    }
}
