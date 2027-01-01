// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - New Tape (the Projects page's NEW TAPE key)
//
// A pop-up in the Projects page's own look (DeckLook): the project's name (blank, typing at
// once; blank takes the first free Untitled name), START FROM (an empty project or any
// template, the default one picked), TEMPO, KEY and SCALE, TIME SIGNATURE (beats per bar over
// a quarter note), the TRACKS to add (audio, or MIDI with its instrument picked from the same
// folders as Create New Track) and CREATE PROJECT. The rules are in Model/NewProjectPlan.swift;
// the project is made by `Session.createProject`. A refused name shows its reason under the
// field and the pop-up stays.

struct NewTapeWindow: View {
    @PaletteWatch() private var deckPalette: ColorPalette
    @EnvironmentObject var session: Session
    @Binding var isPresented: Bool
    /// CREATE PROJECT: makes the project; returns why the name was refused, or nil.
    let create: (NewProjectPlan) -> String?

    @State private var plan = NewProjectPlan()
    @State private var tempoText = "120"
    @State private var problem: String? = nil
    @State private var templateNames: [String] = []
    @State private var defaultTemplate: String? = nil
    /// Tracks the picked template already holds (shown, not edited here).
    @State private var templateTracks = 0
    @FocusState private var focus: Field?

    private enum Field { case name, tempo }
    private static let labelWidth: CGFloat = 132

    var body: some View {
        GeometryReader { geometry in
            let bounds = ModalCardBounds(available: geometry.modalSafeRect,
                                         preferredWidth: 680, preferredHeight: 700)
            ZStack {
                // The app's modal scrim and card motion (UI/Motion.swift: `.transition(.modalCard)`).
                DeckLook.modalScrim.ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { focus = nil }
                    .accessibilityHidden(true)
                    .modalScrimFade()
                card(bounds: bounds).modalCardLift()
                    .position(bounds.center)
            }
        }
        .shieldsGestures(true)
        .onAppear(perform: start)
    }

    private func card(bounds: ModalCardBounds) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let compact = bounds.cardWidth < 570
        let inset = compact ? min(16, bounds.horizontalPadding) : 22
        return VStack(alignment: .leading, spacing: 0) {
            if !bounds.short {
                HStack(spacing: 10) {
                    AltReelGlyph(color: DeckLook.accent).frame(width: 26, height: 26)
                    Text("New Tape").font(.system(size: compact ? 20 : 23, weight: .semibold))
                        .foregroundStyle(DeckLook.text).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Button { isPresented = false } label: {
                        DeckKeyFace(width: 44, height: 44) {
                            Image(systemName: "xmark").font(.system(size: 15, weight: .semibold))
                        }
                    }.buttonStyle(.plain).accessibilityLabel("Close New Tape")
                }
                .padding(.horizontal, inset).padding(.vertical, compact ? 8 : 14)
                Rectangle().fill(DeckLook.separator).frame(height: 1)
            }
            ViewThatFits(in: .vertical) {
                formBody(compact: compact, inset: inset)
                    .fixedSize(horizontal: false, vertical: true)
                ScrollView(.vertical, showsIndicators: true) {
                    formBody(compact: compact, inset: inset)
                }
            }
            Rectangle().fill(DeckLook.separator).frame(height: 1)
            footer
                .padding(.horizontal, inset).padding(.vertical, bounds.short ? 4 : (compact ? 8 : 16))
                .layoutPriority(1)
        }
        .frame(width: bounds.cardWidth)
        .frame(maxHeight: bounds.cardHeight)
        .background {
            if deckPalette.spatial {
                SmokedGlassSurface(shape: shape, palette: deckPalette, cover: SpatialLook.contextMenuOpacity(deckPalette))
            } else { shape.fill(DeckLook.panel) }
        }
        .overlay(shape.strokeBorder(DeckLook.separator, lineWidth: 1).allowsHitTesting(false))
        .clipShape(shape)
    }

    private func formBody(compact: Bool, inset: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 16) {
            nameRow(compact: compact)
            row("Start From", compact: compact) { templateMenu }
            row("Tempo", compact: compact) { tempoControl }
            row("Key", compact: compact) { keyControl }
            row("Time Signature", compact: compact) { metreControl }
            tracksSection(compact: compact)
        }
        .padding(.horizontal, inset).padding(.vertical, compact ? 10 : 18)
    }

    // MARK: Rows

    private func row<Content: View>(_ title: String, compact: Bool, @ViewBuilder content: () -> Content) -> some View {
        let titleView = Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(DeckLook.textDim)
        return Group {
            if compact {
                VStack(alignment: .leading, spacing: 6) {
                    titleView
                    content().frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack(alignment: .center, spacing: 14) {
                    titleView.frame(width: Self.labelWidth, alignment: .leading)
                    content().frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(minHeight: 44)
    }

    private var untitled: String { ProjectRename.firstFree(takenStems: session.store.projectStems()) }

    private func nameRow(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            row("Project Name", compact: compact) {
                TextField("", text: $plan.name, prompt: Text(untitled).foregroundColor(DeckLook.textDim))
                    .font(.system(size: 19, weight: .semibold)).foregroundStyle(DeckLook.text)
                    .tint(DeckLook.accent)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focus, equals: .name)
                    .onSubmit { focus = .tempo }
                    .onChange(of: plan.name) { _ in problem = nil }
                    .padding(.horizontal, 12).frame(height: 44)
                    .background(field(highlight: problem != nil))
                    .accessibilityLabel("Project name")
            }
            if let problem {
                Text(problem).font(.system(size: 14, weight: .semibold)).foregroundStyle(Analog.recordRed)
                    .padding(.leading, compact ? 0 : Self.labelWidth + 14)
                    .accessibilityLabel("Project creation failed: \(problem)")
            }
        }
    }

    private func field(highlight: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous)
        return shape.fill(DeckLook.field)
            .overlay(shape.strokeBorder(highlight ? Analog.recordRed : DeckLook.separator, lineWidth: highlight ? 2 : 1))
    }

    private var templateMenu: some View {
        Menu {
            Button { pickTemplate(nil) } label: { MenuCheckedRowLabel(checked: plan.template == nil) { Text("Empty Project") } }
            if !templateNames.isEmpty {
                Section("Templates") {
                    ForEach(templateNames, id: \.self) { name in
                        Button { pickTemplate(name) } label: {
                            MenuCheckedRowLabel(checked: plan.template == name) { Text(name == defaultTemplate ? "\(name) (Default)" : name) }
                        }
                    }
                }
            }
        } label: {
            DeckDropdownFace(text: plan.template ?? "Empty Project", width: nil, height: 44)
        }
        .accessibilityLabel("Start from \(plan.template ?? "an empty project")")
    }

    private var tempoControl: some View {
        HStack(spacing: 10) {
            DeckIconKey(icon: "minus", width: 44, height: 44, name: "Tempo down") { stepTempo(-1) }
            TextField("", text: $tempoText)
                .font(.system(size: 19, weight: .semibold, design: .monospaced)).foregroundStyle(DeckLook.text)
                .multilineTextAlignment(.center)
                .keyboardType(.decimalPad)
                .focused($focus, equals: .tempo)
                .onSubmit(commitTempo)
                .onChange(of: focus) { f in if f != .tempo { commitTempo() } }
                .frame(minWidth: 60, idealWidth: 96, maxWidth: 96).frame(height: 44)
                .background(field())
                .accessibilityLabel("Tempo, beats per minute")
            DeckIconKey(icon: "plus", width: 44, height: 44, name: "Tempo up") { stepTempo(1) }
            Text("BPM").font(.system(size: 15, weight: .semibold)).foregroundStyle(DeckLook.textDim)
        }
    }

    private var keyControl: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(0..<12, id: \.self) { r in
                    Button { plan.keyRoot = r } label: { MenuCheckedRowLabel(checked: plan.keyRoot == r) { Text(MusicalKey.noteNames[r]) } }
                }
            } label: { DeckDropdownFace(text: MusicalKey.noteNames[max(0, min(11, plan.keyRoot))], width: 76, height: 44) }
            .accessibilityLabel("Key \(MusicalKey.noteNames[max(0, min(11, plan.keyRoot))])")
            Menu {
                ForEach(MusicScale.all) { scale in
                    Button { plan.scaleID = scale.id } label: { MenuCheckedRowLabel(checked: plan.scaleID == scale.id) { Text(scale.name) } }
                }
            } label: { DeckDropdownFace(text: MusicScale.named(plan.scaleID).name, width: nil, height: 44) }
            .accessibilityLabel("Scale \(MusicScale.named(plan.scaleID).name)")
        }
    }

    private var metreControl: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                HStack(spacing: 8) { metrePresets }
                Rectangle().fill(DeckLook.separator).frame(width: 1, height: 26).padding(.horizontal, 2)
                metreSteppers
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 6) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 50, maximum: 50), spacing: 8)], alignment: .leading, spacing: 8) {
                    metrePresets
                }
                metreSteppers
            }
        }
    }

    @ViewBuilder private var metrePresets: some View {
        ForEach(NewProjectPlan.commonBeats, id: \.self) { b in
            Button { plan.beatsPerBar = b } label: {
                DeckKeyFace(lit: plan.beatsPerBar == b, width: 50, height: 44) {
                    Text("\(b)/4").font(.system(size: 16, weight: .semibold))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(b) four")
            .accessibilityAddTraits(plan.beatsPerBar == b ? [.isButton, .isSelected] : .isButton)
        }
    }

    private var metreSteppers: some View {
        HStack(spacing: 8) {
            DeckIconKey(icon: "minus", width: 44, height: 44, iconSize: 14, name: "Fewer beats per bar") {
                plan.beatsPerBar = NewProjectPlan.clampedBeats(plan.beatsPerBar - 1)
            }
            Text("\(plan.beatsPerBar)/4").font(.system(size: 16, weight: .semibold, design: .monospaced)).foregroundStyle(DeckLook.text)
                .frame(width: 46)
                .accessibilityLabel("\(plan.beatsPerBar) beats per bar")
            DeckIconKey(icon: "plus", width: 44, height: 44, iconSize: 14, name: "More beats per bar") {
                plan.beatsPerBar = NewProjectPlan.clampedBeats(plan.beatsPerBar + 1)
            }
        }
    }

    // MARK: Tracks

    private func tracksSection(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            row("Tracks", compact: compact) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        addAudioKey.fixedSize(horizontal: true, vertical: false)
                        addMIDIKey.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        addAudioKey
                        addMIDIKey
                    }
                }
            }
            if templateTracks > 0, let t = plan.template {
                Text(templateTracks == 1 ? "Plus the track in \(t)." : "Plus the \(templateTracks) tracks in \(t).")
                    .font(.system(size: 14)).foregroundStyle(DeckLook.textDim)
                    .padding(.leading, compact ? 0 : Self.labelWidth + 14)
            } else if plan.tracks.isEmpty {
                Text("No tracks yet: add them here or later with +.")
                    .font(.system(size: 14)).foregroundStyle(DeckLook.textDim)
                    .padding(.leading, compact ? 0 : Self.labelWidth + 14)
            }
            ForEach(Array(plan.tracks.enumerated()), id: \.element.id) { i, t in
                trackRow(t, number: i + 1, compact: compact)
                    .padding(.leading, compact ? 0 : Self.labelWidth + 14)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: plan.tracks)
    }

    private var addAudioKey: some View {
        Button { add(.audio) } label: {
            DeckKeyFace(height: 44) {
                HStack(spacing: 8) { Image(systemName: "waveform"); Text("Add Audio Track") }
                    .font(.system(size: 15, weight: .medium))
            }
        }.buttonStyle(.plain)
    }

    private var addMIDIKey: some View {
        Button { add(.midi) } label: {
            DeckKeyFace(height: 44) {
                HStack(spacing: 8) { Image(systemName: "pianokeys"); Text("Add MIDI Track") }
                    .font(.system(size: 15, weight: .medium))
            }
        }.buttonStyle(.plain)
    }

    private func trackRow(_ t: NewProjectTrack, number: Int, compact: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous)
        return Group {
            if compact {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        trackLabel(t, number: number)
                        Spacer(minLength: 4)
                        removeTrack(t, number: number)
                    }
                    trackSource(t, number: number)
                }
                .padding(.vertical, 6)
            } else {
                HStack(spacing: 12) {
                    trackLabel(t, number: number)
                    trackSource(t, number: number)
                    Spacer(minLength: 4)
                    removeTrack(t, number: number)
                }
                .frame(minHeight: 52)
            }
        }
        .padding(.horizontal, 10)
        .background(shape.fill(DeckLook.raised))
        .overlay(shape.strokeBorder(DeckLook.divider, lineWidth: 1).allowsHitTesting(false))
    }

    private func trackLabel(_ t: NewProjectTrack, number: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: t.kind == .midi ? "pianokeys" : "waveform")
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(DeckLook.text).frame(width: 24)
            Text(t.kind == .midi ? "MIDI \(number)" : "Audio \(number)")
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(DeckLook.text)
                .frame(width: 82, alignment: .leading)
        }
    }

    @ViewBuilder private func trackSource(_ t: NewProjectTrack, number: Int) -> some View {
        if t.kind == .midi {
            Menu { instrumentMenu(for: t.id) } label: {
                DeckDropdownFace(text: instrumentName(t.instrument), width: nil, height: 44)
            }
            .accessibilityLabel("Instrument for MIDI \(number): \(instrumentName(t.instrument))")
        } else {
            Text("Input: \(session.inputDeviceName)").font(.system(size: 14)).foregroundStyle(DeckLook.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func removeTrack(_ t: NewProjectTrack, number: Int) -> some View {
        Button { plan.tracks.removeAll { $0.id == t.id } } label: {
            Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(DeckLook.textDim)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove \(t.kind == .midi ? "MIDI" : "Audio") \(number)")
    }

    private func instrumentName(_ source: PluginSource?) -> String {
        if let source { return source.displayName }
        let standard = session.defaultPatch(for: .midi)?.name ?? Session.defaultInstrument.displayName
        return "Default (\(standard))"
    }

    /// Default for New, then every instrument in developer folders: Danger Audio first (its
    /// categories inside), then each AUv3 developer A to Z, as Create New Track lists them.
    @ViewBuilder private func instrumentMenu(for id: UUID) -> some View {
        let current = plan.tracks.first { $0.id == id }?.instrument
        Button { setInstrument(nil, on: id) } label: {
            MenuCheckedRowLabel(checked: current == nil) { Text(instrumentName(nil)) }
        }
        Section("Instruments") {
            Menu {
                ForEach(StockCatalog.folders(.instrument, registry: session.plugins), id: \.key) { folder in
                    Menu {
                        ForEach(folder.items, id: \.id) { d in
                            Button { setInstrument(d.source, on: id) } label: {
                                MenuCheckedRowLabel(checked: current == d.source) { Text(d.displayName) }
                            }
                        }
                    } label: { SwiftUI.Label(folder.title, systemImage: "folder") }
                }
            } label: { SwiftUI.Label("Danger Audio", systemImage: "folder") }
            ForEach(developerFolders) { company in
                Menu {
                    ForEach(company.plugins) { p in
                        Button { setInstrument(.auv3(p.component), on: id) } label: {
                            MenuCheckedRowLabel(checked: current == .auv3(p.component)) { Text(p.component.name) }
                        }
                    }
                } label: { SwiftUI.Label(company.name, systemImage: "folder") }
            }
        }
    }

    /// Other developers' instruments (Danger Audio's own are in its folder above).
    private var developerFolders: [PluginCompany] { session.otherInstrumentDevelopers }

    // MARK: Footer

    private var footer: some View {
        let shape = RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous)
        return HStack(spacing: 8) {
            Button { isPresented = false } label: {
                DeckKeyFace(height: 44) {
                    Text("Cancel").font(.system(size: 15, weight: .medium)).fixedSize()
                }
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            Button(action: createProject) {
                Text("CREATE PROJECT").font(.system(size: 16, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .foregroundStyle(DeckLook.accentInk)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(shape.fill(DeckLook.accent))
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
            .accessibilityLabel("Create project")
        }
    }

    // MARK: Actions

    /// Opens on the default template (its tempo, key and metre) with the name blank and typing.
    private func start() {
        templateNames = session.templates.names()
        defaultTemplate = session.templates.defaultName
        plan = NewProjectPlan()
        problem = nil
        pickTemplate(defaultTemplate)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { focus = .name }
    }

    /// A template's tempo, key and metre fill the fields (they stay editable); empty = a new song's.
    private func pickTemplate(_ name: String?) {
        let song = name.flatMap { try? session.templates.load($0) }?.project ?? Project.new()
        let keep = (plan.name, plan.tracks)
        plan = NewProjectPlan.starting(template: name, song: (song.tempo, song.key, song.timeSignature))
        (plan.name, plan.tracks) = keep
        templateTracks = name == nil ? 0 : song.tracks.count
        tempoText = NewProjectPlan.tempoText(plan.tempo)
    }

    private func stepTempo(_ by: Double) {
        commitTempo()
        plan.tempo = NewProjectPlan.clampedTempo(plan.tempo.rounded() + by)
        tempoText = NewProjectPlan.tempoText(plan.tempo)
    }

    /// A typed tempo is taken inside 20…400; anything else puts the last good one back.
    private func commitTempo() {
        if let t = NewProjectPlan.tempo(from: tempoText) { plan.tempo = t }
        tempoText = NewProjectPlan.tempoText(plan.tempo)
    }

    private func add(_ kind: NewProjectTrack.Kind) {
        plan.tracks.append(NewProjectTrack(kind: kind))
    }

    private func setInstrument(_ source: PluginSource?, on id: UUID) {
        guard let i = plan.tracks.firstIndex(where: { $0.id == id }) else { return }
        plan.tracks[i].instrument = source
    }

    private func createProject() {
        commitTempo()
        if let refused = create(plan) {
            problem = refused
            focus = .name
            return
        }
        isPresented = false
    }
}
