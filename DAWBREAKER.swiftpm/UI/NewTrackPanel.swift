// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Create New Track (+ over the track headers, Alternate's + Add Track)
//
// Page one: a card per kind of track (MIDI, Audio, Sequencer) with what it starts with under its
// name, the instrument carousel (UI/NewTrackCarouselView.swift: one card per developer by app icon,
// Danger Audio first, several-app developers split into one card per app) with its Create key,
// Number of Tracks (any count, no upper limit), Patches, Loops, Samples… (the Library) and
// Stereo Out (the master track). Tapping a card makes that many tracks at once (one undo step).
// ••• on a card opens its options page (‹ Create New Track · type · Create), its choices kept
// for next time (NewTrackOptions). Rules: Model/NewTrackPlan.swift; creating:
// Model/Session+NewTracks.swift.

/// + / Add Track: opens Create New Track in a popover anchored on itself.
struct NewTrackButton<Label: View>: View {
    @EnvironmentObject var session: Session
    @State private var open = false
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button { open = true } label: { label() }
            .buttonStyle(.plain)
            .accessibilityLabel("Add Track")
            .popover(isPresented: $open, arrowEdge: .leading) {
                NewTrackPanel { open = false }
                    .sessionScene(session)
                    .paletteScene()
            }
    }
}

struct NewTrackPanel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    let close: () -> Void
    /// nil = the cards; else that type's options page.
    @State private var page: NewTrackType? = nil
    @State private var countText = "1"
    @State private var options = NewTrackOptions.load()

    static let width: CGFloat = 660
    private let rowHeight: CGFloat = 46

    var body: some View {
        // Read so a device plugged in or pulled out, or a patch saved, redraws the lines.
        let _ = session.settingsVersion
        let _ = session.patchListVersion
        VStack(spacing: 0) {
            ZStack {
                if let page { optionsPage(page).transition(.pageForward) } else { cardsPage.transition(.pageBack) }
            }
        }
        .frame(width: Self.width)
        .background(Hardware.popover.ignoresSafeArea())
        .onChange(of: options) { changed in changed.save() }
    }

    private var count: Int { NewTrackCount.value(countText) }

    private func create(_ type: NewTrackType) {
        let o = options, n = count
        close()
        session.createNewTracks(type, count: n, options: o)
    }

    // MARK: Page one: the cards

    private var cardsPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Create New Track").font(.system(size: 17, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                .frame(maxWidth: .infinity)
            HStack(spacing: 10) {
                card(.midi, detail: session.newMIDISound(options))
                card(.audio, detail: session.newAudioSummary(options))
                card(.sequencer, detail: session.newSequencerKit(options)?.name ?? "No kits")
            }
            sectionTitle("INSTRUMENT")
            NewTrackInstrumentCarousel(registry: session.plugins, developers: carouselDevelopers, selected: carouselPick) { pick($0) }
            group { countRow }
            createMIDIKey
            group {
                navRow("Patches, Loops, Samples…", icon: "square.stack.3d.down.right") {
                    close()
                    session.leftPanel = .browser
                }
                divider
                navRow(session.showMasterTrack ? "Hide Stereo Out (master track)" : "Stereo Out (master track)", icon: "speaker.wave.2") {
                    close()
                    session.showMasterTrack.toggle()
                }
            }
        }
        .padding(16)
    }

    private func card(_ type: NewTrackType, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: type.icon).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Self.tint(type)))
            Spacer(minLength: 12)
            Text(type.title).font(.system(size: 18, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
            HStack(spacing: 4) {
                Text(detail).font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Button { Motion.run(.page) { page = type } } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 20)).foregroundStyle(Hardware.accent)
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(type.title) options")
            }
            .frame(height: 32)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 140, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Hardware.panel))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture { create(type) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Creates \(type.counted(count).lowercased())")
    }

    static func tint(_ type: NewTrackType) -> Color {
        switch type {
        case .midi: return Color(red: 0.30, green: 0.66, blue: 0.36)
        case .audio: return Color(red: 0.20, green: 0.45, blue: 0.85)
        case .sequencer: return Color(red: 0.90, green: 0.52, blue: 0.16)
        }
    }

    /// Number of Tracks: − field +. Digits only, 1 and up, no upper limit.
    private var countRow: some View {
        HStack(spacing: 8) {
            Text("Number of Tracks").font(.system(size: 15)).foregroundStyle(Hardware.textPrimary)
            Spacer(minLength: 8)
            stepKey("minus", -1).disabled(count <= 1)
            TextField("1", text: Binding(get: { countText }, set: { countText = NewTrackCount.sanitize($0) }))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 17, weight: .medium).monospacedDigit())
                .foregroundStyle(Hardware.textPrimary)
                .padding(.horizontal, 10)
                .frame(width: 96, height: 32)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Hardware.popover))
                .accessibilityLabel("Number of Tracks")
            stepKey("plus", 1)
        }
        .padding(.horizontal, 14)
        .frame(height: rowHeight)
    }

    private func stepKey(_ icon: String, _ delta: Int) -> some View {
        Button { countText = NewTrackCount.step(countText, by: delta) } label: {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(Hardware.accent)
                .frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Options pages

    private func optionsPage(_ type: NewTrackType) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button { Motion.run(.page) { page = nil } } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold))
                        Text("Create New Track").font(.system(size: 15))
                    }
                    .foregroundStyle(Hardware.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Text(type.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                    .frame(maxWidth: .infinity)
                Button { create(type) } label: {
                    Text("Create").font(.system(size: 16, weight: .semibold)).foregroundStyle(Hardware.accent)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(height: 44)
            .padding(.horizontal, 16)
            VStack(alignment: .leading, spacing: 14) {
                switch type {
                case .midi: midiOptions
                case .audio: audioOptions
                case .sequencer: sequencerOptions
                }
                group { countRow }
            }
            .padding(.horizontal, 16).padding(.bottom, 16).padding(.top, 4)
        }
    }

    // MARK: MIDI

    @ViewBuilder private var midiOptions: some View {
        group {
            menuRow("Patch / Instrument", value: session.newMIDISound(options)) { instrumentMenu }
        }
        group {
            NewTrackMIDIInputRow(midi: session.engine.midiInput, device: $options.midiInputDevice, height: rowHeight)
        }
        browserGroup(open: $options.midiOpenBrowser, page: $options.midiBrowserPage,
                      pages: [.internalInstruments, .internalMidiEffects, .externalInstruments, .externalMidiEffects, .yourInstrumentPatches, .pluginPresets, .midiFiles])
        group {
            toggleRow("Open Play Surface", isOn: $options.openPlaySurface)
        }
    }

    /// Default for New, your instrument patches, then every instrument in developer folders:
    /// Danger Audio first (its categories inside), then each AUv3 developer A to Z.
    @ViewBuilder private var instrumentMenu: some View {
        let standard = session.defaultPatch(for: .midi)?.name ?? Session.defaultInstrument.displayName
        Button { options.midiPatch = ""; options.instrument = nil } label: {
            checked("Default for New (\(standard))", options.midiPatch.isEmpty && options.instrument == nil)
        }
        let mine = session.savedPatches.filter(\.isInstrumentPatch)
        if !mine.isEmpty {
            Menu {
                ForEach(mine, id: \.name) { p in
                    let ref = PatchDefaults.user(p.name)
                    Button { options.midiPatch = ref; options.instrument = nil } label: { checked(p.name, options.midiPatch == ref) }
                }
            } label: { SwiftUI.Label("Your Patches", systemImage: "folder") }
        }
        Section("Instruments") {
            Menu {
                ForEach(StockCatalog.folders(.instrument, registry: session.plugins), id: \.key) { folder in
                    Menu {
                        ForEach(folder.items, id: \.id) { d in
                            Button { pick(d.source) } label: { checked(d.displayName, isPicked(d.source)); Text(d.subtitle) }
                        }
                    } label: { SwiftUI.Label(folder.title, systemImage: "folder") }
                }
            } label: { SwiftUI.Label("Danger Audio", systemImage: "folder") }
            ForEach(developerFolders) { company in
                Menu {
                    ForEach(company.plugins) { p in
                        Button { pick(.auv3(p.component)) } label: { checked(p.component.name, isPicked(.auv3(p.component))) }
                    }
                } label: { SwiftUI.Label(company.name, systemImage: "folder") }
            }
        }
    }

    // MARK: The instrument carousel

    /// Danger Audio's instruments (built in, then its apps' AUv3s), then every other AUv3
    /// developer's, as the Patch / Instrument menu lists them.
    private var carouselDevelopers: [NewTrackCarousel.Developer<CarouselApp>] {
        let own = StockCatalog.entries(.instrument, registry: session.plugins).map(CarouselApp.init(entry:))
        let others = developerFolders.map { NewTrackCarousel.Developer(name: $0.name, apps: $0.plugins.map(CarouselApp.init(plugin:))) }
        return NewTrackCarousel.developers(own: own, others: others)
    }

    /// The instrument the ring sits on: the one picked, else the default for new (MS26 unless a
    /// default patch is set); none while a patch is picked.
    private var carouselPick: PluginSource? {
        guard options.midiPatch.isEmpty else { return nil }
        if let i = options.instrument { return i }
        return session.defaultPatch(for: .midi) == nil ? Session.defaultInstrument : nil
    }

    /// Create under the carousel: Number of Tracks MIDI tracks with the picked instrument
    /// ("Create 2 MS26 Tracks"), the same as tapping the MIDI card.
    private var createMIDIKey: some View {
        let n = count
        return Button { create(.midi) } label: {
            Text("Create \(n) \(session.newMIDISound(options)) Track\(n == 1 ? "" : "s")")
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(Hardware.onAccent)
                .lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(NewTrackCarouselStyle.createKey())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Creates \(NewTrackType.midi.counted(n).lowercased())")
    }

    private func pick(_ source: PluginSource) { options.midiPatch = ""; options.instrument = source }
    private func isPicked(_ source: PluginSource) -> Bool { options.midiPatch.isEmpty && options.instrument == source }

    /// The AUv3 instruments by developer, without the ones already in the Danger Audio folder.
    private var developerFolders: [PluginCompany] {
        let stock = Set(StockCatalog.entries(.instrument, registry: session.plugins).map(\.source))
        return session.plugins.instruments
            .map { PluginCompany(name: $0.name, plugins: $0.plugins.filter { !stock.contains(.auv3($0.component)) }) }
            .filter { !$0.plugins.isEmpty }
    }

    // MARK: Audio

    @ViewBuilder private var audioOptions: some View {
        let format = session.newAudioFormat(options)
        let channels = AudioDevices.inputChannels
        let inputs = NewTrackInputs.monoInputs(deviceChannels: channels)
        sectionTitle("AUDIO INPUT")
        group {
            menuRow("Device", value: session.inputDeviceName) { deviceMenu }
            divider
            menuRow("Format", value: format.title) {
                ForEach(NewTrackFormat.allCases, id: \.self) { f in
                    Button {
                        // Mono keeps the input the patch was on (Input 2 stays Input 2).
                        let keep = session.newAudioMonoInput(options)
                        options.format = f
                        if f == .mono { options.monoInput = keep }
                    } label: { checked(f.title, format == f) }
                }
            }
            divider
            if format == .stereo {
                valueRow("Channel", value: InputChannels.stereo.title)
            } else {
                let first = session.newAudioMonoInput(options)
                menuRow("Channel", value: (inputs.contains(first) ? first : .left).title) {
                    ForEach(inputs, id: \.self) { side in
                        Button { options.format = .mono; options.monoInput = side } label: { checked(side.title, first == side) }
                    }
                }
            }
            divider
            toggleRow("Ascending", isOn: $options.ascending)
                .disabled(!NewTrackInputs.ascendingMatters(count: count, format: format, deviceChannels: channels))
        }
        group {
            menuRow("Patch", value: session.newAudioPatch(options)?.name ?? "No Patch") { audioPatchMenu }
        }
        browserGroup(open: $options.audioOpenBrowser, page: $options.audioBrowserPage,
                      pages: [.internalAudioEffects, .externalAudioEffects, .audioPatches, .pluginPresets, .samples, .sampleFolders, .loops])
    }

    /// The device every audio track hears (one for the whole app), as in a track's Input menu.
    @ViewBuilder private var deviceMenu: some View {
        let app = AppSettings.shared
        Button { session.setAutoselectInput(!app.autoselectAudioDevices) } label: { checked("Autoselect (auto-detect)", app.autoselectAudioDevices) }
        if session.engine.inputEnabled {
            let current = AudioDevices.currentInputUID
            ForEach(AudioDevices.inputs(), id: \.uid) { port in
                Button { session.pickInputDevice(port.uid) } label: { checked(port.name, port.uid == current) }
            }
        } else {
            Button { session.engine.enableInput { _ in session.appSettingsChanged(devices: true) } } label: { SwiftUI.Label("Turn On Input", systemImage: "mic") }
        }
    }

    /// Default for New, No Patch, your audio patches, then the factory folders.
    @ViewBuilder private var audioPatchMenu: some View {
        let standard = session.defaultPatch(for: .audio)?.name ?? "No Patch"
        Button { options.audioPatch = nil } label: { checked("Default for New (\(standard))", options.audioPatch == nil) }
        Button { options.audioPatch = "" } label: { checked("No Patch", options.audioPatch == "") }
        let mine = session.savedPatches.filter { !$0.isInstrumentPatch }
        if !mine.isEmpty {
            Menu {
                ForEach(mine, id: \.name) { p in
                    let ref = PatchDefaults.user(p.name)
                    Button { options.audioPatch = ref } label: { checked(p.name, options.audioPatch == ref) }
                }
            } label: { SwiftUI.Label("Your Audio Patches", systemImage: "folder") }
        }
        Section("Factory") {
            ForEach(FactoryChains.audioPatchFolders, id: \.self) { folder in
                Menu {
                    ForEach(FactoryChains.chains(in: folder)) { chain in
                        let ref = PatchDefaults.factory(chain.id)
                        Button { options.audioPatch = ref } label: { checked(chain.name, options.audioPatch == ref) }
                    }
                } label: { SwiftUI.Label(folder.capitalized, systemImage: "folder") }
            }
        }
    }

    // MARK: Sequencer

    @ViewBuilder private var sequencerOptions: some View {
        group {
            menuRow("Kit", value: session.newSequencerKit(options)?.name ?? "No kits") { kitMenu }
        }
        browserGroup(open: $options.seqOpenBrowser, page: $options.seqBrowserPage,
                      pages: [.samples, .sampleFolders, .loops, .midiFiles])
        group {
            toggleRow("Open Editor", isOn: $options.openEditor)
        }
    }

    /// The step sequencer's KIT folders: bank › tab › genre › kit.
    @ViewBuilder private var kitMenu: some View {
        let current = session.newSequencerKit(options)?.id
        ForEach(DrumKitLibrary.kitMenu) { folder in
            Menu {
                ForEach(folder.tabs) { tab in
                    Menu {
                        ForEach(tab.genres) { genre in
                            Menu {
                                ForEach(genre.kits) { kit in
                                    Button { options.kitID = kit.id } label: { checked(kit.name, kit.id == current) }
                                }
                            } label: { Text(genre.genre) }
                        }
                    } label: { Text(tab.tab) }
                }
            } label: { SwiftUI.Label(folder.bank.title.capitalized, systemImage: "folder") }
        }
    }

    // MARK: Shared rows

    /// Open Browser and, when on, the Library page it opens on.
    private func browserGroup(open: Binding<Bool>, page: Binding<String>, pages: [BrowserPanel.Page]) -> some View {
        let shown = BrowserPanel.Page(rawValue: page.wrappedValue).flatMap { pages.contains($0) ? $0 : nil } ?? pages[0]
        return group {
            toggleRow("Open Browser", isOn: open)
            divider
            menuRow("Type", value: shown.title) {
                ForEach(pages) { p in
                    Button { page.wrappedValue = p.rawValue } label: { checked(p.title, p == shown) }
                }
            }
            .disabled(!open.wrappedValue)
        }
        // A page the Library no longer has (kept from before) becomes the one shown, so Open
        // Browser opens what the row says.
        .onAppear { if shown.rawValue != page.wrappedValue { page.wrappedValue = shown.rawValue } }
    }

    private func group<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) { content() }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Hardware.panel))
    }

    private var divider: some View {
        Rectangle().fill(Hardware.hairline).frame(height: 1).padding(.leading, 14)
    }

    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(Hardware.label(11)).kerning(1).foregroundStyle(Hardware.textSecondary).padding(.leading, 14).padding(.bottom, -8)
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Text(title).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary) }
            .tint(Hardware.accent)
            .padding(.horizontal, 14)
            .frame(height: rowHeight)
    }

    private func valueRow(_ title: String, value: String) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary)
            Spacer(minLength: 8)
            Text(value).font(.system(size: 15)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(height: rowHeight)
    }

    private func menuRow<M: View>(_ title: String, value: String, @ViewBuilder menu: () -> M) -> some View {
        Menu { menu() } label: {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary)
                Spacer(minLength: 8)
                Text(value).font(.system(size: 15)).foregroundStyle(Hardware.textSecondary).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            }
            .padding(.horizontal, 14)
            .frame(height: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func navRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 15)).foregroundStyle(Hardware.textSecondary).frame(width: 22)
                Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func checked(_ title: String, _ on: Bool) -> some View {
        if on { MenuCheckedLabel(title) } else { Text(title) }
    }
}

/// MIDI Input on the MIDI options page: All, or one keyboard / controller; the list follows
/// devices as they are plugged in and out.
private struct NewTrackMIDIInputRow: View {
    @ObservedObject var midi: MIDIInput
    @Binding var device: String?
    let height: CGFloat

    var body: some View {
        let choices = MIDIInputRouting.deviceChoices(connected: midi.sourceNames, current: device)
        Menu {
            Button { device = nil } label: { if device == nil { MenuCheckedLabel("All") } else { Text("All") } }
            if !choices.isEmpty { Divider() }
            ForEach(choices) { c in
                Button { device = c.name } label: { if device == c.name { MenuCheckedLabel(c.label) } else { Text(c.label) } }
            }
        } label: {
            HStack(spacing: 6) {
                Text("MIDI Input").font(.system(size: 15)).foregroundStyle(Hardware.textPrimary)
                Spacer(minLength: 8)
                Text(MIDIInputRouting.deviceLabel(device)).font(.system(size: 15)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            }
            .padding(.horizontal, 14)
            .frame(height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
