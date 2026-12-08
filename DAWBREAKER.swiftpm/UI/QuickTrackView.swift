// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Quick Track (B) — the Plug-ins area, 1:1
//
// One size, no drag bar. Header: Track / Channel name, the Track · Sends · Output tabs, the
// pencil (edit: ✕ on every card), Automation, ⋯. Swipe the header down to hide it.
//   Track   + MIDI FX │ instrument │ Audio FX cards … + Audio FX
//   Sends   Send 1 → Aux n cards (level knob, bus picker) … + Send n; tap a send's name to
//           show that aux (its send on the left, its Audio FX on the right) with ‹ back
//   Output  the Stereo Out channel: its Audio FX … + Audio FX, and Insta-Master (the Master track
//           only, here or with the Stereo Out track selected: Model/Session+InstaMaster.swift)
// Quick Track Audio FX are the regular audio plug-ins (AUv3 effects, any stock plug-in without a 500-series face);
// only plug-ins with a 500-series face (Console E and Red Clip included) live in the Efx Rack, opened from the Mixer or the EFX RACK key here.
// The sound runs Quick Track Audio FX first, then the Efx Rack (the Efx Rack first with Route
// Effects Rack before Audio FX on; the cards stay where they are).
// Tap a card's header (or anywhere on the card off its controls) to open the plug-in's window.
// Hold the header a moment (touch or trackpad click-and-hold, the Force Click on iPad), then
// drag sideways to move it: the section's cards fold to name tiles, the others slide over and the
// plug-in moves to that place in the chain (ChainUnitGrip, shared with the FX rack's unit bar).
// A two-finger tap or right-click opens the card's menu (held still, nothing opens). Same for MIDI FX, instrument and Audio FX cards (one QuickCard).
// Replace… in that menu opens the + menu of the card's kind; the pick takes the card's place
// (same chain position, bypass kept; Session.replaceInstrument / replaceMidiFX / replaceAudioFX).

struct QuickTrackArea: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var editing = false

    var body: some View {
        let _ = session.structureVersion
        // The source track after Bounce in Place is genuinely off in the engine.
        // Dim and disable its Quick Track instrument/MIDI FX/Audio FX controls too;
        // leave the header usable for navigating to another track or output.
        let sourceOff = session.quickAuxID == nil && session.pluginTab != 2
            && session.selectedChannelID.map { session.project.trackIsOff($0) } == true
        VStack(spacing: 0) {
            QuickTrackHeader(editing: $editing)
            Group {
                if let aux = session.quickAuxID, let bus = session.project.track(aux) {
                    QuickAuxView(bus: bus, editing: editing)
                } else if session.pluginTab == 2 {
                    QuickChainRow(channel: session.project.master, editing: editing)
                } else if let id = session.selectedChannelID, let t = session.project.track(id), !t.canHostPlugins {
                    // A Folder Stack's main (own words).
                    Text("Select a track which can host plug-ins.").font(.system(size: 15)).foregroundStyle(Hardware.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let id = session.selectedChannelID, let t = session.project.track(id) {
                    if session.pluginTab == 1 && (t.kind == .audio || t.kind == .midi) {
                        QuickSendsRow(track: t)
                    } else {
                        QuickChainRow(channel: t, editing: editing)
                    }
                } else {
                    Text("Select a track").font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // An off source cannot play any processor. Do not offer responsive-looking
            // knobs on a powered-down strip; its card positions and settings remain saved.
            .opacity(TrackPowerDim.of(sourceOff))
            .disabled(sourceOff)
            .transition(.opacity)
            .motion(.menu, value: session.pluginTab)
            .motion(.page, value: session.quickAuxID)
        }
        // The Library's look (UI/LibraryLook.swift): the slot's panel, soft raised
        // cards and keys.
        .background { Hardware.sidePanel }
        .onChange(of: session.selectedChannelID) { _ in session.quickAuxID = nil }
    }
}

/// A Quick Track card or tile: a soft raised plate (pressed in when
/// `lit`), washed with the card's colour.
private struct QuickPlate: ViewModifier {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var tint: Color? = nil
    var tintAmount: Double = 0.16
    var lit = false
    func body(content: Content) -> some View {
        content
            .background { if let tint { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(tintAmount)) } }
            .background(NeuSurface(style: lit ? .inset : .raised, fill: paletteWatch.panelRaised, corner: 10, depth: 2))
    }
}

private extension View {
    func quickPlate(tint: Color? = nil, amount: Double = 0.16, lit: Bool = false) -> some View {
        modifier(QuickPlate(tint: tint, tintAmount: amount, lit: lit))
    }
}

// MARK: Header

private struct QuickTrackHeader: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var editing: Bool
    @EnvironmentObject var session: Session
    @State private var pull: CGFloat = 0

    var body: some View {
        let auxMode = session.quickAuxID != nil
        let track = session.selectedChannelID.flatMap { session.project.track($0) }
        let onOutput = session.pluginTab == 2 && !auxMode
        HStack(spacing: 12) {
            if auxMode {
                Button { session.quickAuxID = nil } label: {
                    Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                        .frame(width: 34, height: 40).contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityLabel("Back to the track")
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(onOutput ? "Channel" : "Track").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                Text(onOutput ? "Stereo Out" : (track?.name ?? "—")).font(.system(size: 18, weight: .bold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
            }
            .frame(width: 170, alignment: .leading)
            Spacer()
            if !auxMode {
                HStack(spacing: 2) {
                    ForEach(Array(["Track", "Sends", "Output"].enumerated()), id: \.offset) { i, title in
                        // Soft segmented keys, as on the Library and the Mixer.
                        let on = session.pluginTab == i
                        Button { Motion.run(.menu) { session.pluginTab = i } } label: {
                            Text(title).font(.system(size: 14, weight: .medium))
                                .foregroundStyle(on ? paletteWatch.accentInk : Hardware.textPrimary)
                                .frame(width: 84, height: 32)
                                .neuKey(on: on, fill: paletteWatch.control, onFill: paletteWatch.accent, corner: AltShell.corner, depth: 2)
                                .contentShape(Rectangle())
                        }
                        .shellKeyPress()
                        .padding(.horizontal, 2)
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                    }
                }
                .padding(2)
            }
            Spacer()
            HStack(spacing: 10) {
                // Pencil: edit mode (✕ on every card to remove it).
                Button { Motion.run(.menu) { editing.toggle() } } label: {
                    Image(systemName: "pencil").font(.system(size: 15))
                        .foregroundStyle(editing ? Hardware.onAccent : Hardware.textPrimary)
                        .frame(width: 40, height: 32)
                        .background {
                            NeuSurface(style: editing ? .lit : .raised, fill: editing ? Hardware.accent : paletteWatch.control, corner: AltShell.corner, depth: 2)
                        }
                }.buttonStyle(.plain)
                .accessibilityLabel(editing ? "Done editing" : "Edit plug-ins")
                let id = onOutput ? session.project.master.id : (track?.id ?? session.project.master.id)
                let mode = session.project.track(id)?.automationMode ?? .read
                Menu {
                    ForEach(AutomationMode.allCases, id: \.self) { m in
                        Button(m.rawValue.capitalized) { session.setAutomationMode(id, m) }
                    }
                    Divider()
                    Button(session.automationView ? "Hide automation lanes" : "Show automation lanes") { session.automationView.toggle() }
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Automation").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                        HStack(spacing: 3) {
                            Text(mode.rawValue.capitalized).font(.system(size: 13, weight: .medium))
                                .foregroundStyle(mode.records ? Hardware.ledRed : (mode == .off ? Hardware.textSecondary : Hardware.ledGreen))
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 8)).foregroundStyle(Hardware.textSecondary)
                        }
                    }
                    .padding(.horizontal, 10).frame(height: 40)
                    .background { NeuSurface(style: .raised, fill: paletteWatch.control, corner: AltShell.corner, depth: 2) }
                }
                Menu {
                    Button { Motion.run(.dock) { session.pluginAreaOpen = false } } label: {
                        Label("Hide Quick Track", systemImage: "chevron.down")
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                        .frame(width: 36, height: 36)
                        .background { NeuCircle(style: .raised, fill: paletteWatch.control, depth: 2) }
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 58)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
        .overlay(alignment: .top) { Rectangle().fill(Hardware.wash(0.06)).frame(height: 1) }
        .offset(y: max(0, pull) * 0.35)
        .contentShape(Rectangle())
        // Slide the header down to hide Quick Track (it slides away behind the windows below).
        .gesture(DragGesture(minimumDistance: 8)
            .onChanged { g in guard pressGate.admit(g.startLocation) else { return }; pull = g.translation.height }
            .onEnded { g in
                guard pressGate.end(g.startLocation) else { return }
                if g.translation.height > 34 || g.predictedEndTranslation.height > 90 {
                    Motion.run(.dock) { session.pluginAreaOpen = false }
                }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { pull = 0 }
            })
        .accessibilityHint("Swipe down to hide Quick Track")
    }
}

// MARK: Track / Output: the chain row

private struct QuickChainRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channel: Track
    let editing: Bool
    @EnvironmentObject var session: Session
    /// Each section's own header drag (MIDI FX cards move among MIDI FX, Audio FX among Audio FX).
    @StateObject private var midiReorder = TrackReorderBox()
    @StateObject private var audioReorder = TrackReorderBox()

    var body: some View {
        let id = channel.id
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .center, spacing: 12) {
                if channel.supportsInstrument {
                    let recordPoint = channel.midiRack.recordPoint
                    // By instance, so a card that moves in the chain slides as itself.
                    let midiSlots = channel.midiRack.loadedIndices()
                    if !midiSlots.isEmpty {
                        foldingSection(.midiFX, box: midiReorder) {
                            ForEach(Array(channel.midiRack.loaded.enumerated()), id: \.element.instanceID) { k, m in
                                if midiSlots.indices.contains(k) { midiCard(m, position: k, slot: midiSlots[k], recordPoint: recordPoint) }
                            }
                        }
                    }
                    QuickAddTile(title: "MIDI FX", kind: .midiEffect, channelID: id)
                    QuickDivider()
                    if let inst = channel.instrument {
                        QuickCard(name: inst.displayName, tint: Hardware.capAmber, bypassed: inst.bypassed, editing: editing, dimmed: anyFolded,
                                  instance: inst.instanceID, specs: session.quickControlSpecs(inst.instanceID), caption: inst.source.companyName,
                                  onOpen: { session.openPluginWindow(inst.instanceID) },
                                  onBypass: { session.setInstrumentBypass(channelID: id, !inst.bypassed) },
                                  onRemove: { Motion.run(.folder) { session.setInstrument(nil, channelID: id) } },
                                  replaceKind: .instrument, onReplace: { session.replaceInstrument(channelID: id, with: $0) }, channelID: id)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                    } else {
                        QuickAddTile(title: "Instrument", kind: .instrument, channelID: id)
                    }
                    QuickDivider()
                } else if channel.kind == .audio && channel.stackKind == nil {
                    // An audio track holds Audio FX only: its Input comes first.
                    QuickInputCard(track: channel)
                    QuickDivider()
                }
                let audioSlots = channel.rack.loadedIndices(in: .quick)
                if !audioSlots.isEmpty {
                    foldingSection(.audioFX, box: audioReorder) {
                        ForEach(Array(channel.rack.quickLoaded.enumerated()), id: \.element.instanceID) { k, s in
                            if audioSlots.indices.contains(k) { audioCard(s, position: k, slot: audioSlots[k]) }
                        }
                    }
                }
                QuickAddTile(title: "Audio FX", kind: .audioEffect, channelID: id)
                if channel.kind == .master {
                    QuickInstaMasterTile()
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .motion(.folder, value: chainSignature)
            // A card dragged by its header: the row keeps still, and scrolls by itself near its ends.
            .stillWhileKnobsTurn()
            .mixerReorderScrollHost(midiReorder)
            .mixerReorderScrollHost(audioReorder)
        }
        .scrollHeldDuringTrackReorder(midiReorder)
        .scrollHeldDuringTrackReorder(audioReorder)
        // A plug-in Shift-dragged from elsewhere (the Efx Rack) and let go here lands on this track.
        .trackDropTarget(channel.id, in: session.trackTargets)
    }

    /// A MIDI FX card at chain position `position` (slot `i`), with the record mark after it.
    private func midiCard(_ m: MidiSlot, position k: Int, slot i: Int, recordPoint: UUID?) -> some View {
        let id = channel.id
        return HStack(spacing: CGFloat(QuickCardMetrics.spacing)) {
            QuickCard(name: m.displayName, tint: Hardware.capGreen, bypassed: m.bypassed, editing: editing,
                      folded: midiReorder.active, dimmed: audioReorder.active,
                      instance: m.instanceID, specs: session.quickControlSpecs(m.instanceID), caption: m.source.companyName,
                      onOpen: { session.openPluginWindow(m.instanceID) },
                      onBypass: { session.setMidiBypass(channelID: id, at: i, !m.bypassed) },
                      onRemove: { Motion.run(.folder) { session.removeMidiEffect(channelID: id, at: i) } },
                      onCopy: { session.copyMidiEffect(channelID: id, at: i) },
                      onPaste: { Motion.run(.folder) { _ = session.pasteMidiEffect(channelID: id, at: i) } },
                      pasteKind: .midiEffect,
                      replaceKind: .midiEffect,
                      onReplace: { source in Motion.run(.folder) { session.replaceMidiFX(channelID: id, at: i, with: source) } },
                      channelID: id,
                      grip: grip(.midiFX, at: k, box: midiReorder) { to in session.copyMidiEffect(from: id, at: i, toTrack: to) },
                      addBefore: k,
                      recordsHere: m.instanceID == recordPoint)
            // Record MIDI to Track Here: The ▼ ▲ in the gap after the card (it moves with it).
            if m.instanceID == recordPoint { MidiRecordPointMarker(height: 104) }
        }
        .trackReorderRow(m.instanceID, axis: .horizontal, box: midiReorder)
        .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity), removal: .opacity))
    }

    /// An Audio FX card at chain position `position` (slot `i` of the rack's Quick zone).
    private func audioCard(_ s: RackSlot, position k: Int, slot i: Int) -> some View {
        let id = channel.id
        return QuickCard(name: s.displayName, tint: Hardware.capBlue, bypassed: s.bypassed, editing: editing,
                         folded: audioReorder.active, dimmed: midiReorder.active,
                         instance: s.instanceID, specs: session.quickControlSpecs(s.instanceID), caption: s.source.companyName,
                         onOpen: { session.openPluginWindow(s.instanceID) },
                         onBypass: { session.setBypass(channelID: id, at: i, !s.bypassed) },
                         onRemove: { Motion.run(.folder) { session.removeEffect(channelID: id, at: i) } },
                         onCopy: { session.copyAudioEffect(channelID: id, at: i) },
                         onPaste: { Motion.run(.folder) { _ = session.pasteAudioEffect(channelID: id, at: i) } },
                         pasteKind: .audioEffect,
                         replaceKind: .audioEffect,
                         onReplace: { source in Motion.run(.folder) { session.replaceAudioFX(channelID: id, at: i, with: source) } },
                         channelID: id,
                         grip: grip(.audioFX, at: k, box: audioReorder) { to in session.copyAudioEffect(from: id, at: i, toTrack: to) },
                         addBefore: k)
            .trackReorderRow(s.instanceID, axis: .horizontal, box: audioReorder)
            .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity), removal: .opacity))
    }

    /// Drag a card's header sideways to move the plug-in in its chain (the sound follows, one undo
    /// step, saved with the song). Shift down when it is let go: over another track a copy goes
    /// there; in the row a copy goes in where it was let go and the original stays.
    private func grip(_ section: PluginSlotDrop.Section, at position: Int, box: TrackReorderBox,
                      copyToTrack: @escaping (UUID) -> Void) -> ChainUnitGrip {
        let id = channel.id
        return ChainUnitGrip(box: box, hold: QuickCardMetrics.hold, liftsOnHold: false,
                             plan: { reorderPlan(section, moving: position) },
                             shift: { fold(section, moving: position)?.shift ?? 0 },
                             onDrop: { landing in
                                 let spot = PluginSlotDrop.Spot(track: id, section: section,
                                                                position: PluginSlotDrop.insertAt(from: position, landing: landing))
                                 withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                     _ = session.dropPluginSlot(section, from: id, position: position, at: spot, copy: session.copyHeld)
                                 }
                             },
                             onTrackDrop: { point in
                                 guard session.copyHeld, let to = session.trackTargets.track(at: point, excluding: id) else { return false }
                                 copyToTrack(to)
                                 return true
                             },
                             copyKey: session.copyKey)
    }

    /// A section's plug-ins in chain order, and which carries the record mark.
    private func sectionCards(_ section: PluginSlotDrop.Section) -> (ids: [UUID], marks: [Bool]) {
        let mark = channel.midiRack.recordPoint
        let ids: [UUID] = section == .midiFX ? channel.midiRack.loaded.map(\.instanceID) : channel.rack.quickLoaded.map(\.instanceID)
        return (ids, ids.map { section == .midiFX && $0 == mark })
    }

    /// The section's cards as they are while one is dragged: folded tiles, each with its gap
    /// (the record mark riding with its MIDI FX).
    private func reorderPlan(_ section: PluginSlotDrop.Section, moving: Int) -> TrackReorderPlan? {
        let cards = sectionCards(section)
        return RackUnitReorder.plan(ids: cards.ids, widths: cards.marks.map { QuickCardMetrics.tilePitch(recordMark: $0) }, moving: moving)
    }

    /// Where the folded tiles sit while card `moving` of `section` is dragged.
    private func fold(_ section: PluginSlotDrop.Section, moving: Int) -> QuickCardMetrics.Fold? {
        let cards = sectionCards(section)
        return QuickCardMetrics.fold(controls: cards.ids.map { session.quickControlSpecs($0).count }, marks: cards.marks, moving: moving)
    }

    /// Something in the row is being dragged: the instrument and the other section dim.
    private var anyFolded: Bool { midiReorder.active || audioReorder.active }

    /// A section's cards: open, side by side; while one is dragged, folded to tiles that keep
    /// the section's open width (the row never jumps) with the dragged tile under the finger.
    @ViewBuilder
    private func foldingSection<Cards: View>(_ section: PluginSlotDrop.Section, box: TrackReorderBox,
                                             @ViewBuilder cards: () -> Cards) -> some View {
        let folding: QuickCardMetrics.Fold? = box.movingIndex.flatMap { fold(section, moving: $0) }
        let pad = CGFloat(folding?.pad ?? 0)
        let width: CGFloat? = folding.map { CGFloat($0.width) }
        HStack(spacing: CGFloat(QuickCardMetrics.spacing)) { cards() }
            .padding(.leading, pad)
            .frame(width: width, alignment: .leading)
            .animation(.spring(response: 0.3, dampingFraction: 0.86), value: box.active)
    }

    /// Changes whenever a card is added, removed or bypassed, so the row animates.
    private var chainSignature: [UUID] {
        channel.midiRack.loaded.map(\.instanceID) + [channel.instrument?.instanceID].compactMap { $0 } + channel.rack.quickLoaded.map(\.instanceID)
    }
}

/// A tile (+, Insta-Master, Efx Rack) is a soft raised plate.
private struct QuickTileLook: ViewModifier {
    var lit = false
    func body(content: Content) -> some View {
        content.quickPlate(lit: lit)
    }
}

/// The Master track's Insta-Master key: masters the song with FINISHER (Model/Session+InstaMaster.swift).
/// While it listens the key shows the render's progress and does nothing more.
private struct QuickInstaMasterTile: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    var body: some View {
        let listening = session.renderJob?.title.hasPrefix("INSTA-MASTER") == true
        Button { session.instaMaster() } label: {
            VStack(spacing: 8) {
                Image(systemName: "wand.and.stars").font(.system(size: 22, weight: .light))
                    .foregroundStyle(listening ? Hardware.capAmber : Hardware.textPrimary)
                Text("Insta-Master").font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(width: 96, height: 104)
            .modifier(QuickTileLook(lit: listening))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(listening)
        .accessibilityLabel("Insta-Master")
        .accessibilityHint("Listens to the whole song and sets FINISHER on the master")
    }
}

/// An audio track's Input card: the device in use and the track's Input 1-2 / 1 / 2, and the
/// Input Monitoring state. Tap for the Input panel (UI/AudioTrackInputMenu.swift).
private struct QuickInputCard: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    @EnvironmentObject var session: Session
    @State private var open = false

    var body: some View {
        let _ = session.settingsVersion       // a device plugged in or pulled out
        let input = session.inputSummary(track)
        Button { open = true } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "mic").font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.capBlue)
                    Text("Input").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                }
                Text(input.device).font(.system(size: 14, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                    .lineLimit(2).minimumScaleFactor(0.7)
                Text(input.channels).font(.system(size: 12, design: .monospaced)).foregroundStyle(Hardware.capBlue)
                Spacer(minLength: 0)
                Text("Monitoring: \(track.monitor.rawValue)").font(.system(size: 10, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            }
            .padding(10)
            .frame(width: 140, height: 104, alignment: .topLeading)
            .modifier(QuickTileLook(lit: open))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Input, \(input.device), \(input.channels)")
        .audioTrackInputPopover($open, trackID: track.id, session: session)
    }
}

private struct QuickDivider: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var body: some View { Rectangle().fill(Hardware.hairline).frame(width: 1, height: 96) }
}

// MARK: Add tile (+) and its plug-in menu

/// The + tile's face (plug-in and send tiles): lit while its menu is open.
private struct QuickPlusFace: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    let lit: Bool

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "plus").font(.system(size: 24, weight: .light)).foregroundStyle(Hardware.textPrimary)
                .frame(width: 44, height: 44)
            Text(title).font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
        }
        .frame(width: 96, height: 104)
        .modifier(QuickTileLook(lit: lit))
        .contentShape(Rectangle())
    }
}

private struct QuickAddTile: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    let kind: PluginKind
    let channelID: UUID
    @EnvironmentObject var session: Session
    @State private var open = false

    var body: some View {
        Button { open = true } label: { QuickPlusFace(title: title, lit: open) }
        .buttonStyle(.plain)
        .accessibilityLabel("Add \(title)")
        .dawContextMenu {
            // Hold + to paste a copied plug-in of this kind at the end of the chain.
            if kind != .instrument {
                Button {
                    Motion.run(.folder) {
                        if kind == .midiEffect { _ = session.pasteMidiEffect(channelID: channelID, at: nil) }
                        else { _ = session.pasteAudioEffect(channelID: channelID, at: nil) }
                    }
                } label: { Label(session.canPaste(kind) ? "Paste \(session.fxClipboard?.displayName ?? "")" : "Paste", systemImage: "doc.on.clipboard") }
                .disabled(!session.canPaste(kind))
            }
            Button { open = true } label: { Label("Add \(title)…", systemImage: "plus") }
        }
        .popover(isPresented: $open, arrowEdge: .bottom) {
            QuickPluginMenu(kind: kind) { source in
                session.quickAdd(source, kind: kind, channelID: channelID)
                open = false
            }
            .sessionScene(session)
            .paletteScene()
        }
    }
}

/// The + menu: search, RECENT, Danger Audio by category folder (500-series as its own Efx Rack
/// group in Audio FX), then Audio Units by developer (drill in).
struct QuickPluginMenu: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let kind: PluginKind
    let onPick: (PluginSource) -> Void
    @EnvironmentObject var session: Session
    @State private var query = ""

    private var title: String {
        switch kind { case .midiEffect: return "MIDI FX"; case .instrument: return "Instrument"; case .audioEffect: return "Audio FX" }
    }

    var body: some View {
        Group {
            if kind == .audioEffect {
                AudioFXCarouselPicker(registry: session.plugins, recents: session.recentPlugins[kind] ?? [], pick: onPick)
            } else {
                legacyMenu
            }
        }
    }

    private var legacyMenu: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    let recents = (session.recentPlugins[kind] ?? []).filter { kind != .audioEffect || Rack.zone(for: $0) == .quick }
                    if !recents.isEmpty {
                        Section("Recent") {
                            ForEach(recents, id: \.self) { s in row(s.displayName, detail: s.companyName, blurb: blurb(s)) { onPick(s) } }
                        }
                    }
                    if kind == .midiEffect {
                        Section("Danger Audio") {
                            ForEach(dangerItems, id: \.name) { item in row(item.name, detail: item.detail, blurb: item.blurb) { onPick(item.source) } }
                        }
                    } else {
                        // Danger Audio by category (Synthesizer, Drums … / EQ, Dynamics …), each
                        // a folder to drill into like a developer below; Audio FX ends with the
                        // 500-series modules as their own Efx Rack group.
                        Section(kind == .instrument ? "Danger Audio Instruments" : "Danger Audio Effects") {
                            ForEach(stockFolders, id: \.key) { folder in
                                NavigationLink {
                                    folderPage(folder.title, items: folder.items.map(stockItem))
                                } label: { folderLabel(folder.title, count: folder.items.count) }
                            }
                        }
                    }
                    Section("Audio Units") {
                        if companies.isEmpty { Text("None found on this iPad").foregroundStyle(.secondary) }
                        ForEach(companies) { company in
                            NavigationLink {
                                List {
                                    ForEach(company.plugins) { p in row(p.component.name, detail: nil, blurb: PluginBlurb.tags(p.tags)) { onPick(.auv3(p.component)) } }
                                }
                                .navigationTitle(company.name)
                                .navigationBarTitleDisplayMode(.inline)
                            } label: { Text(company.name) }
                        }
                    }
                } else {
                    Section("Results") {
                        let hits = searchHits
                        if hits.isEmpty { Text("No matches").foregroundStyle(.secondary) }
                        ForEach(hits, id: \.id) { h in row(h.name, detail: h.detail, blurb: h.blurb) { onPick(h.source) } }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
        .frame(width: 340, height: 540)
        .background(Hardware.popover.ignoresSafeArea())   // menus and popovers: the popover role
    }

    private struct Item {
        let name: String; let detail: String?; let source: PluginSource
        /// The words search also matches (the catalog's tags and subtitle).
        var tags: [String] = []
        /// What it does, under the name (Catalog/PluginBlurbs.swift).
        var blurb: String? = nil
        var id: String { source.internalTypeID ?? "\(name)|\(detail ?? "")" }
        func matches(_ q: String) -> Bool {
            name.lowercased().contains(q) || (detail ?? "").lowercased().contains(q) || (blurb ?? "").lowercased().contains(q)
                || tags.contains { $0.lowercased().contains(q) }
        }
    }

    /// Stock instruments, or stock Audio FX that are not 500-series, by category folder.
    private var stockFolders: [PluginFolder<StockEntry>] {
        StockCatalog.folders(kind, registry: session.plugins) { kind != .audioEffect || Rack.zone(for: $0.source) == .quick }
    }

    private func stockItem(_ d: StockEntry) -> Item {
        Item(name: d.displayName, detail: nil, source: d.source, tags: d.searchTags + [d.subtitle],
             blurb: PluginBlurb.text(d.source.internalTypeID) ?? d.subtitle)
    }

    /// One category's plug-ins: name with what it is underneath.
    private func folderPage(_ title: String, items: [Item]) -> some View {
        List {
            ForEach(items, id: \.id) { item in row(item.name, detail: item.detail, blurb: item.blurb) { onPick(item.source) } }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func folderLabel(_ title: String, count: Int) -> some View {
        HStack {
            Image(systemName: "folder").foregroundStyle(.secondary)
            Text(title)
            Spacer()
            Text("\(count)").font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
        }
    }

    /// Danger Audio's own: MIDI FX by their full names (ARP = Arpeggiator …), stock instruments.
    /// Audio FX: stock plug-ins that are not 500-series (PRISM EQ); picking one loads it into
    /// this track's Audio FX and opens it. The 500-series modules stay in the Efx Rack.
    private var dangerItems: [Item] {
        switch kind {
        case .midiEffect:
            // Every one is a stock MIDI FX with its own face; the detail gives its name on the face.
            return MidiEffectCatalog.all.map {
                Item(name: QuickPluginMenu.standardName($0.category), detail: $0.displayName + " · STOCK",
                     source: .internalModule(typeID: $0.typeID), tags: $0.searchTags + [$0.subtitle],
                     blurb: PluginBlurb.text($0.typeID) ?? $0.subtitle)
            }
        case .instrument, .audioEffect:
            // Search results show the category folder each one lives in.
            return stockFolders.flatMap { f in f.items.map {
                Item(name: $0.displayName, detail: f.title, source: $0.source, tags: $0.searchTags + [$0.subtitle, f.title],
                     blurb: PluginBlurb.text($0.source.internalTypeID) ?? $0.subtitle)
            } }
        }
    }

    static func standardName(_ c: MidiEffectCategory) -> String {
        c.rawValue.lowercased().split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    private var companies: [PluginCompany] {
        switch kind {
        case .midiEffect: return session.plugins.midiEffects
        case .instrument: return session.plugins.instruments
        case .audioEffect: return session.plugins.audioEffects
        }
    }

    /// Danger Audio first (names that start with the search, then any other match), then the
    /// Audio Units.
    private var searchHits: [Item] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        let danger = dangerItems.filter { $0.matches(q) }
        var out = danger.filter { $0.name.lowercased().hasPrefix(q) } + danger.filter { !$0.name.lowercased().hasPrefix(q) }
        let listed = Set(danger.map(\.source))   // a Danger Audio app's AUv3 is already in its folder
        for c in companies {
            for p in c.plugins where !listed.contains(.auv3(p.component))
                && (p.component.name.lowercased().contains(q) || c.name.lowercased().contains(q)) {
                out.append(Item(name: p.component.name, detail: c.name, source: .auv3(p.component), blurb: PluginBlurb.tags(p.tags)))
            }
        }
        return out
    }

    /// A plug-in row: its name with what it does underneath (up to two lines), and where it
    /// comes from on the right.
    private func row(_ name: String, detail: String?, blurb: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).foregroundStyle(.primary).lineLimit(1)
                    if let blurb, !blurb.isEmpty {
                        Text(blurb).font(.system(size: 12)).foregroundStyle(.secondary)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
                if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).layoutPriority(-1) }
            }
            .contentShape(Rectangle())
        }
    }

    /// A recent pick's line: a Danger Audio plug-in's description; nothing for an Audio Unit.
    private func blurb(_ s: PluginSource) -> String? {
        if let typeID = s.internalTypeID {
            return PluginBlurb.text(typeID) ?? MidiEffectCatalog.byType[typeID]?.subtitle ?? StockCatalog.descriptor(for: typeID)?.subtitle
        }
        return nil
    }
}

// MARK: Audio FX — shared app-owned developer browser
// Used for Add, Replace and Insert Before from both mixer and Quick Track.
// The original onPick callback still performs the exact edit at the original slot.
private struct AudioFXCarouselPicker: View {
    @PaletteWatch() private var palette: ColorPalette
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var registry: PluginRegistry
    let recents: [PluginSource]
    let pick: (PluginSource) -> Void
    @State private var category: EffectCategory? = nil

    private var stock: [StockEntry] {
        StockCatalog.entries(.audioEffect, registry: registry).filter { Rack.zone(for: $0.source) == .quick }
    }

    private var developers: [NewTrackCarousel.Developer<CarouselApp>] {
        let entries = stock
        let owned = Set(entries.map(\.source))
        let own = entries.filter { category == nil || $0.category == category }.map(CarouselApp.init(entry:))
        let others: [NewTrackCarousel.Developer<CarouselApp>] = category == nil
            ? registry.audioEffects.map { company in
                NewTrackCarousel.Developer(name: company.name, apps: company.plugins.filter { !owned.contains(.auv3($0.component)) }.map(CarouselApp.init(plugin:)))
            } : []
        return NewTrackCarousel.developers(own: own, others: others)
    }

    private var availableCategories: [EffectCategory] {
        let present = Set(stock.compactMap(\.category))
        return EffectCategory.allCases.filter { present.contains($0) }
    }

    private var recentEffects: [PluginSource] {
        let available = Set(stock.map(\.source) + registry.audioEffects.flatMap { $0.plugins.map { PluginSource.auv3($0.component) } })
        return Array(recents.filter { Rack.zone(for: $0) == .quick && available.contains($0) }.prefix(8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Audio FX").font(.system(size: 19, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                    Text("Stock & installed Audio Units").font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Hardware.textPrimary).frame(width: 36, height: 36)
                        .background(NewTrackCarouselStyle.key())
                }.buttonStyle(.plain).accessibilityLabel("Close Audio FX")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    categoryKey("All", value: nil)
                    ForEach(availableCategories, id: \.self) { c in
                        categoryKey(c.rawValue.capitalized, value: c)
                    }
                }
            }
            NewTrackInstrumentCarousel(registry: registry, developers: developers, selected: nil, kind: .audioEffect) { source in
                pick(source)
            }
            .id(category)
            if category == nil && !recentEffects.isEmpty {
                Text("RECENT").font(Hardware.label(11)).foregroundStyle(Hardware.textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(recentEffects, id: \.self) { source in
                            Button { pick(source) } label: {
                                Text(source.displayName).font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Hardware.textPrimary)
                                    .padding(.horizontal, 12).frame(height: 36)
                                    .background(NewTrackCarouselStyle.key())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            Text(category == nil ? "Choose a developer or search for an effect." : "Stock effects · choose All to browse Audio Units.")
                .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
        }
        .padding(16)
        .frame(width: sizeClass == .compact ? 340 : 660)
        .background(Hardware.popover)
    }

    private func categoryKey(_ title: String, value: EffectCategory?) -> some View {
        Button { category = value } label: {
            HStack(spacing: 5) {
                if let value {
                    Circle().fill(CarouselApp.effectColor(value)).frame(width: 9, height: 9)
                }
                Text(title).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(category == value ? Hardware.accent : Hardware.textPrimary)
            }
                .padding(.horizontal, 12).frame(height: 34)
                .background(NewTrackCarouselStyle.card(selected: category == value))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(category == value ? .isSelected : [])
    }
}

// MARK: A plug-in card (compact card: power, name, a few controls)

private struct QuickCard: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let name: String
    let tint: Color
    let bypassed: Bool
    let editing: Bool
    /// Its section is being reordered: folded to a name tile (hold-and-drag).
    var folded = false
    /// Another section is being reordered: it stands back.
    var dimmed = false
    let instance: UUID
    let specs: [ParameterSpec]
    let caption: String
    let onOpen: () -> Void
    let onBypass: (() -> Void)?
    let onRemove: () -> Void
    /// Copy / Paste (Audio FX and MIDI FX cards): Paste replaces this card with the copy.
    var onCopy: (() -> Void)? = nil
    var onPaste: (() -> Void)? = nil
    var pasteKind: PluginKind? = nil
    /// Replace… (every card): the + menu of this kind; the pick swaps in, in this card's place.
    var replaceKind: PluginKind? = nil
    var onReplace: ((PluginSource) -> Void)? = nil
    var channelID: UUID? = nil
    /// Drag the header to move the card in its chain (Shift: copy, here or onto another track).
    var grip: ChainUnitGrip? = nil
    /// Add Plug-in Before… (Audio FX and MIDI FX cards): this card's chain position; nil = not offered (full).
    var addBefore: Int? = nil
    /// MIDI FX cards: Record MIDI to Track Here is on this card (nil = not a MIDI FX card).
    var recordsHere: Bool? = nil
    @EnvironmentObject var session: Session
    /// The plug-in menu the card's menu opened: Replace… or Add Plug-in Before… (one popover).
    @State private var pick: PluginPick? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button { onBypass?() } label: {
                    Image(systemName: "power").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.black.opacity(bypassed ? 0.5 : 0.85))
                        .frame(width: 18, height: 18)
                        .background {
                            // A soft round key, pressed in and lit while the plug-in runs.
                            NeuCircle(style: bypassed ? .raised : .inset, fill: bypassed ? paletteWatch.control : tint, depth: 1.5)
                        }
                }
                .buttonStyle(.plain)
                .disabled(onBypass == nil)
                .accessibilityLabel(bypassed ? "Turn \(name) on" : "Bypass \(name)")
                Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Spacer(minLength: 0)
            }
            // The header (power, name, the space after it): tap it to open the plug-in, drag it
            // sideways to move the card. The tap sits on the header itself because the drag's
            // touch-down grip claims the touch before the card's own tap below can see it.
            .contentShape(Rectangle())
            .onTapGesture { onOpen() }
            .chainUnitGrip(grip)
            if folded {
                // Folded: the header alone (it keeps the finger's drag, so it never leaves).
                EmptyView()
            } else if specs.isEmpty {
                // Nothing to turn yet (an AUv3 still loading, or a plug-in with no parameters).
                Text(caption).font(.system(size: 11)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
                Text("Tap to open").font(.system(size: 10)).foregroundStyle(Hardware.textSecondary.opacity(0.8))
            } else {
                // The plug-in card: a few of the plug-in's controls, live (the name opens it).
                HStack(alignment: .top, spacing: 12) {
                    ForEach(specs, id: \.id) { spec in
                        PluginControlCell(instance: instance, spec: spec, tint: tint)
                    }
                }
            }
        }
        .padding(10)
        .frame(width: CGFloat(folded ? QuickCardMetrics.tileWidth : QuickCardMetrics.width(controls: specs.count)), height: 96, alignment: .topLeading)
        .modifier(QuickCardLook(tint: tint, bypassed: bypassed))
        .opacity((bypassed ? 0.65 : 1) * (dimmed ? 0.4 : 1))
        .overlay(alignment: .topTrailing) {
            if editing {
                Button(action: onRemove) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(Hardware.textPrimary)
                        .frame(width: 22, height: 22).background(Circle().fill(Hardware.ledRed))
                }
                .buttonStyle(.plain)
                .offset(x: 7, y: -7)
                .transition(.scale.combined(with: .opacity))
                .accessibilityLabel("Remove \(name)")
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture { onOpen() }
        .dawContextMenu {
            // The row across the top: Copy · Paste · Remove.
            ControlGroup {
                if let onCopy { Button { onCopy() } label: { Label("Copy", systemImage: "doc.on.doc") } }
                if let onPaste, let pasteKind {
                    Button { onPaste() } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                        .disabled(!session.canPaste(pasteKind))
                }
                Button(role: .destructive) { onRemove() } label: { Label("Remove", systemImage: "minus.circle") }
            }
            // Show Details opens the plug-in; Show Presets lists its presets.
            Button { onOpen() } label: { Label(recordsHere != nil ? "Show Details" : "Open", systemImage: "macwindow") }
            ShowPresetsMenu(instanceID: instance)
            if let onBypass { Button { onBypass() } label: { Label(bypassed ? "Turn On" : "Bypass", systemImage: "power") } }
            if !specs.isEmpty { QuickControlsMenu(instance: instance, showing: specs) }
            if replaceKind != nil, onReplace != nil { Button { pick = .replace } label: { Label("Replace…", systemImage: "arrow.triangle.2.circlepath") } }
            if addBefore != nil { Button { pick = .addBefore } label: { Label("Add Plug-in Before…", systemImage: "plus.square.on.square") } }
            if let recordsHere, let channelID {
                MidiRecordPointButton(on: recordsHere) { session.toggleMidiRecordPoint(channelID: channelID, at: instance) }
            }
            if pasteKind == .audioEffect, let channelID, session.project.track(channelID)?.kind.isTrack == true {
                // Freeze the track through this plug-in; the ones after it stay live (Model/TrackFreeze.swift).
                Button { session.commitThrough(channelID: channelID, instance: instance) } label: {
                    Label("Commit Through This Effect", systemImage: "snowflake")
                }
            }
        }
        .popover(item: $pick) { mode in
            if let channelID, let kind = mode == .replace ? replaceKind : pasteKind {
                QuickPluginMenu(kind: kind) { source in
                    if mode == .replace { onReplace?(source) }
                    else if let addBefore { session.addPlugin(source, kind: kind, channelID: channelID, before: addBefore) }
                    pick = nil
                }
                .sessionScene(session)
                .paletteScene()
            }
        }
    }
}

/// A plug-in card's face: a soft raised plate washed with the card's colour (no outline).
private struct QuickCardLook: ViewModifier {
    let tint: Color
    let bypassed: Bool
    func body(content: Content) -> some View {
        content.quickPlate(tint: tint, amount: bypassed ? 0.06 : 0.18)
    }
}

/// A card's menu › Controls: which of the plug-in's controls each knob on the card is, or back
/// to the plug-in's own choice. Saved with the song (Model/PluginControls.swift).
private struct QuickControlsMenu: View {
    @EnvironmentObject var session: Session
    let instance: UUID
    let showing: [ParameterSpec]

    var body: some View {
        let all = session.pluginControlSpecs(instance)
        Menu {
            ForEach(0..<PluginControls.cardCount, id: \.self) { position in
                let here = showing.indices.contains(position) ? showing[position] : nil
                Menu("Control \(position + 1): \(here.map { PluginControls.title($0.label) } ?? "None")") {
                    ForEach(all, id: \.id) { spec in
                        Button { session.pickQuickControl(instance, spec.id, at: position) } label: {
                            MenuCheckedRowLabel(checked: spec.id == here?.id) { Text(PluginControls.title(spec.label)) }
                        }
                    }
                }
            }
            if session.project.quickControls.byInstance[instance] != nil {
                Divider()
                Button { session.resetQuickControls(instance) } label: { Label("Plug-in's Own Choice", systemImage: "arrow.uturn.backward") }
            }
        } label: {
            Label("Controls", systemImage: "dial.medium")
        }
    }
}

// MARK: Sends

private struct QuickSendsRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    @EnvironmentObject var session: Session

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .center, spacing: 12) {
                ForEach(Array(track.sendSlots.enumerated()), id: \.offset) { slot, bus in
                    if session.project.buses.indices.contains(bus) {
                        QuickSendCard(track: track, slot: slot, bus: bus, openAux: true)
                            .transition(.scale(scale: 0.85).combined(with: .opacity))
                    }
                }
                QuickSendAddTile(track: track, slot: nil, title: "Send \(track.sendSlots.count + 1)")
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .motion(.folder, value: track.sendSlots)
        }
    }
}

/// A send: "Send 1 · Aux 2", the bus picker, the level knob (dB while turning).
private struct QuickSendCard: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let slot: Int
    let bus: Int
    let openAux: Bool
    @EnvironmentObject var session: Session
    @State private var picking = false

    var body: some View {
        let busTrack = session.project.buses[bus]
        let mode = track.sendMode(bus)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    // The send's mode: green ring Post Pan, blue ring Post Fader, blue ring with
                    // a line Pre Fader. Tap it to change the mode.
                    SendModeButton(channelID: track.id, bus: bus, mode: mode, size: 13, hit: 22)
                    Button { if openAux { session.quickAuxID = busTrack.id } } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Send \(slot + 1) · \(mode.title)").font(.system(size: 10)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
                            Text(busTrack.name.capitalized).font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show \(busTrack.name)")
                }
                Spacer(minLength: 0)
                Button { picking = true } label: {
                    HStack(spacing: 3) {
                        Text("Bus \(bus + 1)").font(.system(size: 12, weight: .medium)).foregroundStyle(Hardware.capBlue)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 8)).foregroundStyle(Hardware.capBlue)
                    }
                }
                .buttonStyle(.plain)
                .popover(isPresented: $picking) {
                    QuickSendsMenu(track: track, slot: slot) { picking = false }.sessionScene(session).paletteScene()
                }
            }
            QuickSendLevel(live: session.live(track.id), channelID: track.id, bus: bus)
        }
        .padding(10)
        .frame(width: 200, height: 96)
        .modifier(QuickSendCardLook(color: SendModeColors.color(mode)))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .dawContextMenu {
            // Copy the send (aux, level, mode) and paste it onto another track's send.
            ControlGroup {
                Button { session.copySend(channelID: track.id, slot: slot) } label: { Label("Copy", systemImage: "doc.on.doc") }
                Button { _ = session.pasteSend(channelID: track.id, slot: slot) } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                    .disabled(!session.canPasteSend)
                Button(role: .destructive) { session.removeSend(track.id, slot: slot) } label: { Label("Remove", systemImage: "minus.circle") }
            }
            Section("Send mode") { SendModeMenuItems(channelID: track.id, bus: bus, current: mode) }
        }
    }
}

/// A send card's face: a soft raised plate washed with its send mode's colour.
private struct QuickSendCardLook: ViewModifier {
    let color: Color
    func body(content: Content) -> some View {
        content.quickPlate(tint: color, amount: 0.12)
    }
}

private struct QuickSendLevel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var live: ChannelLive
    let channelID: UUID
    let bus: Int
    @EnvironmentObject var session: Session
    @State private var turning = false

    var body: some View {
        let v = live.sends.count > bus ? live.sends[bus] : 0
        // The send level in dB, always shown in its own slot above the knob (amber while it
        // turns); the knob draws no second tag over it. Slow drag for fine moves, double-tap for
        // -∞ (the knob's own rules).
        VStack(spacing: 2) {
            Text(SendLevel.text(v))
                .font(.system(size: 9, design: .monospaced)).foregroundStyle(turning ? Hardware.amber : Hardware.textPrimary)
                .lineLimit(1).fixedSize()
            HardwareKnob(value: Binding(get: { v }, set: { session.setSend(channelID, index: bus, level: $0) }),
                         spec: SendsView.sendSpec, cap: Hardware.capBlue, diameter: 40, showLabel: false,
                         onBegin: { turning = true; session.beginGesture() },
                         onEnd: { session.endGesture(label: "Send"); turning = false },
                         turningTag: false)
        }
    }
}

private struct QuickSendAddTile: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let slot: Int?
    let title: String
    @EnvironmentObject var session: Session
    @State private var open = false

    var body: some View {
        Button { open = true } label: { QuickPlusFace(title: title, lit: open) }
        .buttonStyle(.plain)
        .dawContextMenu {
            Button { Motion.run(.folder) { _ = session.pasteSend(channelID: track.id, slot: slot) } } label: {
                Label("Paste Send", systemImage: "doc.on.clipboard")
            }
            .disabled(!session.canPasteSend)
            Button { open = true } label: { Label("Add \(title)…", systemImage: "plus") }
        }
        .popover(isPresented: $open) {
            QuickSendsMenu(track: track, slot: slot) { open = false }.sessionScene(session).paletteScene()
        }
    }
}

/// The Sends menu: search, every bus (Bus n · Aux name), Create New Bus, the send's mode
/// (Post Pan · Post Fader · Pre Fader, with their rings), Remove Send.
private struct QuickSendsMenu: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let slot: Int?
    let done: () -> Void
    @EnvironmentObject var session: Session
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(session.project.buses.enumerated()), id: \.element.id) { i, b in
                        if query.isEmpty || b.name.lowercased().contains(query.lowercased()) {
                            Button { session.assignSend(track.id, slot: slot, toBus: i); done() } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Bus \(i + 1)").font(.system(size: 11)).foregroundStyle(.secondary)
                                    Text(b.name.capitalized).foregroundStyle(.primary)
                                }
                            }
                        }
                    }
                }
                Section {
                    Button { session.sendToNewBus(track.id, slot: slot); done() } label: { Text("Create New Bus").foregroundStyle(Hardware.capBlue) }
                }
                if let slot, track.sendSlots.indices.contains(slot) {
                    // Where this send taps the channel strip (after the Audio FX in every mode).
                    let bus = track.sendSlots[slot]
                    let mode = session.project.track(track.id)?.sendMode(bus) ?? .postPan
                    Section("Send Mode") {
                        ForEach(SendMode.menuOrder, id: \.self) { m in
                            Button { session.setSendMode(track.id, index: bus, m) } label: {
                                HStack(spacing: 10) {
                                    SendModeRing(mode: m, size: 14)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(m.title).foregroundStyle(.primary)
                                        Text(m.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if m == mode { Image(systemName: "checkmark").foregroundStyle(Hardware.capBlue) }
                                }
                            }
                        }
                    }
                    Section {
                        Button(role: .destructive) { session.removeSend(track.id, slot: slot); done() } label: { Text("Remove Send") }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle("Sends")
            .navigationBarTitleDisplayMode(.inline)
        }
        .frame(width: 320, height: slot == nil ? 360 : 580)
        .background(Hardware.popover.ignoresSafeArea())
    }
}

// MARK: An aux, from a send (‹ back to the track)

private struct QuickAuxView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let bus: Track
    let editing: Bool
    @EnvironmentObject var session: Session

    var body: some View {
        let busIndex = session.project.buses.firstIndex(where: { $0.id == bus.id })
        let track = session.selectedChannelID.flatMap { session.project.track($0) }
        HStack(spacing: 0) {
            if let track, let busIndex, let slot = track.sendSlots.firstIndex(of: busIndex) {
                QuickSendCard(track: track, slot: slot, bus: busIndex, openAux: false)
                    .padding(.leading, 16)
                QuickDivider().padding(.horizontal, 12)
            }
            QuickChainRow(channel: bus, editing: editing)
        }
        .transition(.move(edge: .trailing).combined(with: .opacity))
    }
}
