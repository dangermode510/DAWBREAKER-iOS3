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
    @PaletteWatch() private var paletteWatch: ColorPalette
    let kind: PluginKind
    @ObservedObject var registry: PluginRegistry
    /// Its own name filter (off in the Library, whose search field covers every page).
    var showsSearch = true
    @EnvironmentObject var session: Session
    @State private var openCompany: String? = nil
    @State private var query = ""

    var body: some View {
        let companies = registry.companies(for: kind)
        VStack(spacing: 0) {
            if showsSearch { SearchField(query: $query).padding(10) }
            if companies.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "puzzlepiece.extension").font(.system(size: 28)).foregroundStyle(Hardware.textSecondary)
                    Text("No \(kindName) Audio Units found").font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                    Text("Install AUv3 apps from the App Store (for example FabFilter, AudioKit, Moog, Korg), open each app once, then tap RESCAN.")
                        .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary).multilineTextAlignment(.center).padding(.horizontal, 18)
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
                                // A company folder: its plug-ins drop down from under the header and
                                // slide back up into it (UI/Motion.swift).
                                Button { Motion.run(.folder) { openCompany = openCompany == company.name ? nil : company.name } } label: {
                                    if alt {
                                        // The Library's rounded folder header (UI/LibraryLook.swift).
                                        LibraryFolderHeader(title: company.name, icon: "folder", appIcon: registry.icon(for: company), iconTint: Hardware.amber,
                                                            count: plugins.count, open: openCompany == company.name || !needle.isEmpty)
                                            .padding(.top, 8)
                                    } else {
                                    HStack(spacing: 10) {
                                        AppIconTile(image: registry.icon(for: company), fallback: openCompany == company.name || !needle.isEmpty ? "folder.fill" : "folder",
                                                    tint: Hardware.amber, size: 28)
                                        Text(company.name).font(.system(size: 14)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                                        Spacer()
                                        Text("\(plugins.count)").font(.system(size: 11, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                                        FolderChevron(open: openCompany == company.name || !needle.isEmpty, size: 10)
                                    }
                                    .padding(.horizontal, 14).frame(height: 40).background(Hardware.panel)
                                    .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
                                    }
                                }.buttonStyle(.plain)
                                .zIndex(1)
                                DropDown(open: openCompany == company.name || !needle.isEmpty, alignment: .leading) {
                                    ForEach(plugins) { plugin in pluginRow(plugin) }
                                }
                            }
                        }
                        Text("\(registry.totalCount) Audio Units on this iPad").font(.system(size: alt ? 11 : 9)).foregroundStyle(Hardware.textSecondary).padding(12)
                    }
                    .reportsScrollMotion(.library)
                    .padding(.horizontal, alt ? LibraryLook.inset : 0)
                }
            }
        }
    }

    private var alt: Bool { ShellTheme.isAlternate }

    private var kindName: String { kind == .instrument ? "instrument" : (kind == .midiEffect ? "MIDI effect" : "audio effect") }

    private func pluginRow(_ plugin: InstalledPlugin) -> some View {
        let source = PluginSource.auv3(plugin.component)
        return Button { pick(source) } label: {
            HStack(spacing: 10) {
                AppIconTile(image: registry.icon(for: plugin), fallback: kind == .instrument ? "pianokeys" : "dial.medium",
                            tint: Hardware.capBlue, size: 24)
                Text(plugin.component.name).font(.system(size: 13)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Spacer()
                Text("AUv3").font(Hardware.label(7)).foregroundStyle(Hardware.textSecondary)
            }
            .padding(.leading, alt ? 18 : 34).padding(.trailing, 14).frame(height: alt ? 44 : 36).background(alt ? Color.clear : Hardware.surround)
            .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1).padding(.leading, alt ? 18 : 34) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dawContextMenu {
            if kind == .instrument {
                Button("New track with \(plugin.component.name)") { session.addInstrumentTrack(source) }
                Button("Load on selected track") { session.flash(session.addToSelectedTrack(source, kind: kind)) }
            } else {
                Button("Add to selected track") { session.flash(session.addToSelectedTrack(source, kind: kind)) }
            }
            FavoriteMenuButton(id: LibraryFavorites.pluginID(source, kind: kind))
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

/// An Audio Unit's app icon in the iOS rounded-square shape, or a symbol when the app has none.
struct AppIconTile: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let image: UIImage?
    let fallback: String
    let tint: Color
    let size: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).stroke(Hardware.wash(0.12), lineWidth: 0.5))
            } else {
                Image(systemName: fallback).font(.system(size: size * 0.6)).foregroundStyle(tint)
            }
        }
        .frame(width: size, height: size)
    }
}
