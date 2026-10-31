// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - AUv3 folders (Browser → AUDIO UNITS ON THIS IPAD)
//
// Like Logic Pro for iPad's AUv3 section: one folder per manufacturer, the Audio Units inside.
// Instruments: tap = a new track playing it (or load onto the selected MIDI track with the
// track menu); effects: tap = into the selected track's next empty slot. Every row also drags
// onto a lane. The list comes from the system's Audio Unit registry and refreshes when apps
// are installed or removed.

struct AUv3FolderView: View {
    let kind: PluginKind
    @ObservedObject var registry: PluginRegistry
    @EnvironmentObject var session: Session
    @State private var openCompany: String? = nil
    @State private var query = ""

    var body: some View {
        let companies = registry.companies(for: kind)
        VStack(spacing: 0) {
            SearchField(query: $query).padding(10)
            if companies.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "puzzlepiece.extension").font(.system(size: 28)).foregroundStyle(Hardware.dim)
                    Text("No \(kindName) Audio Units found").font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.cream)
                    Text("Install AUv3 apps from the App Store (for example FabFilter, AudioKit, Moog, Korg), open each app once, then tap RESCAN.")
                        .font(.system(size: 11)).foregroundStyle(Hardware.dim).multilineTextAlignment(.center).padding(.horizontal, 18)
                    HardwareKey(title: "RESCAN", icon: "arrow.clockwise", height: 30) { registry.rescan() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
                        ForEach(companies) { company in
                            let plugins = company.plugins.filter { needle.isEmpty || $0.component.name.lowercased().contains(needle) || company.name.lowercased().contains(needle) }
                            if !plugins.isEmpty {
                                Button { withAnimation(.easeOut(duration: 0.15)) { openCompany = openCompany == company.name ? nil : company.name } } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: openCompany == company.name || !needle.isEmpty ? "folder.fill" : "folder").foregroundStyle(Hardware.amber).frame(width: 22)
                                        Text(company.name).font(.system(size: 14)).foregroundStyle(Hardware.cream).lineLimit(1)
                                        Spacer()
                                        Text("\(plugins.count)").font(.system(size: 11, design: .monospaced)).foregroundStyle(Hardware.dim)
                                        Image(systemName: openCompany == company.name ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Hardware.dim)
                                    }
                                    .padding(.horizontal, 14).frame(height: 40).background(Hardware.panel)
                                    .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1) }
                                }.buttonStyle(.plain)
                                if openCompany == company.name || !needle.isEmpty {
                                    ForEach(plugins) { plugin in pluginRow(plugin) }
                                }
                            }
                        }
                        Text("\(registry.totalCount) Audio Units on this iPad").font(.system(size: 9)).foregroundStyle(Hardware.dim).padding(12)
                    }
                }
            }
        }
    }

    private var kindName: String { kind == .instrument ? "instrument" : (kind == .midiEffect ? "MIDI effect" : "audio effect") }

    private func pluginRow(_ plugin: InstalledPlugin) -> some View {
        let source = PluginSource.auv3(plugin.component)
        return Button { pick(source) } label: {
            HStack(spacing: 10) {
                Image(systemName: kind == .instrument ? "pianokeys" : "dial.medium").font(.system(size: 12)).foregroundStyle(Hardware.capBlue).frame(width: 22)
                Text(plugin.component.name).font(.system(size: 13)).foregroundStyle(Hardware.cream).lineLimit(1)
                Spacer()
                Text("AUv3").font(Hardware.label(7)).foregroundStyle(Hardware.dim)
            }
            .padding(.leading, 34).padding(.trailing, 14).frame(height: 36).background(Hardware.surround)
            .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1).padding(.leading, 34) }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if kind == .instrument {
                Button("New track with \(plugin.component.name)") { session.addInstrumentTrack(source) }
                Button("Load on selected track") { session.flash(session.addToSelectedTrack(source, kind: kind)) }
            } else {
                Button("Add to selected track") { session.flash(session.addToSelectedTrack(source, kind: kind)) }
            }
        }
        .onDrag { DragPayload(kind: .plugin, source: source, pluginKind: kind).itemProvider }
    }

    private func pick(_ source: PluginSource) {
        if kind == .instrument {
            // Logic's behaviour: choosing an instrument with a MIDI track selected loads it there;
            // otherwise it makes a new instrument track.
            if let id = session.selectedChannelID, session.project.track(id)?.kind == .midi {
                session.flash(session.addToSelectedTrack(source, kind: .instrument))
            } else {
                session.addInstrumentTrack(source)
                session.flash("\(source.displayName) → NEW TRACK")
            }
        } else {
            session.flash(session.addToSelectedTrack(source, kind: kind))
        }
    }
}
