// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - The plug-in slots on a mixer strip (both themes; rules in Model/PluginSlotRules.swift)
//
// Logic's channel strip: a MIDI FX box (green slots, "+ MIDI FX"), the instrument slot (amber,
// or "+ Instrument"), an Audio FX box (blue slots, "+ Audio FX"). Each slot: power (bypass),
// the plug-in's name, and the up / down grabber. Tap a slot to open the plug-in's window (it is
// then the picked slot: ⌘C copies it, ⌘V pastes after it); touch and hold, then drag up or down
// to move it in its chain (the slots it passes slide over to make room, one undo step), or onto
// the same kind of box on another strip to move it there (Shift or ⌥ at release: copy it,
// UI/MixerSlotDrag.swift); two-finger tap or right-click for its menu (Open, Bypass, Replace…,
// Add Plug-in Before…, on MIDI FX Record MIDI to Track Here, Move Up / Move Down, Copy, Paste,
// Remove). The MIDI FX slot the track records from wears the amber record mark (in the row, beside
// the grabber). Every row is a fixed-height box inside its section, so nothing is drawn over
// anything else; every strip in a mixer gets the same rows
// (`PluginSlotRows`), so the controls under them line up.

enum PluginSlotTheme {
    case classic, alternate

    var metrics: PluginSlotMetrics { self == .classic ? .classic : .alternate }
    var font: Font { self == .classic ? .system(size: 9, weight: .semibold) : .system(size: 13, weight: .medium) }
    var smallFont: Font { self == .classic ? .system(size: 7, weight: .bold) : .system(size: 10, weight: .bold) }
    var corner: CGFloat { self == .classic ? 2 : 6 }
    var boxCorner: CGFloat { self == .classic ? 3 : 9 }
    var power: CGFloat { self == .classic ? 11 : 16 }
}

/// The three tints, as in Quick Track's cards.
enum PluginSlotKind {
    case midiFX, instrument, audioFX
    var tint: Color {
        switch self {
        case .midiFX: return Hardware.capGreen
        case .instrument: return Hardware.capAmber
        case .audioFX: return Hardware.capBlue
        }
    }
    var addTitle: String {
        switch self {
        case .midiFX: return "MIDI FX"
        case .instrument: return "Instrument"
        case .audioFX: return "Audio FX"
        }
    }
    var pluginKind: PluginKind {
        switch self {
        case .midiFX: return .midiEffect
        case .instrument: return .instrument
        case .audioFX: return .audioEffect
        }
    }
}

struct MixerPluginSlots: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// The strip's slots (Model/MixerModel.swift): the slots redraw when it changes, never on a session change.
    let state: MixerStripState
    let rows: PluginSlotRows
    let theme: PluginSlotTheme
    /// Content points per screen point (the Classic mixer is drawn scaled).
    var scale: CGFloat = 1

    private var m: PluginSlotMetrics { theme.metrics }

    var body: some View {
        VStack(spacing: CGFloat(m.sectionGap)) {
            if !state.canHostPlugins {
                // A Folder Stack's main hosts no plug-ins: the same space, so the strips line up.
                Text(theme == .classic ? "NO PLUG-INS" : "No Plug-ins")
                    .font(theme.smallFont).foregroundStyle(Hardware.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: CGFloat(m.totalHeight(rows)))
                    .background(RoundedRectangle(cornerRadius: theme.boxCorner).fill(Hardware.shade(0.18)))
            } else {
                if let midiRows = rows.midi {
                    if state.supportsInstrument {
                        PluginSlotSection(channelID: state.id, kind: .midiFX, rowCount: midiRows, theme: theme, scale: scale,
                                          items: state.midiFX)
                    } else {
                        // An audio track, a bus or the master: no MIDI FX, the same space kept.
                        Color.clear.frame(height: CGFloat(m.sectionHeight(rows: midiRows)))
                    }
                }
                if rows.sourceRow {
                    // Logic's Instrument / Input slot: the instrument on a software instrument
                    // track, the Input on an audio track, the same space kept on the others.
                    if state.supportsInstrument {
                        PluginInstrumentRow(channelID: state.id, instrument: state.instrument, theme: theme)
                    } else if let input = state.input {
                        PluginInputRow(channelID: state.id, input: input, theme: theme)
                    } else {
                        Color.clear.frame(height: CGFloat(m.sourceRowHeight))
                    }
                }
                PluginSlotSection(channelID: state.id, kind: .audioFX, rowCount: rows.audio, theme: theme, scale: scale,
                                  items: state.audioFX)
            }
        }
        .frame(height: CGFloat(m.totalHeight(rows)), alignment: .top)
        .clipped()
        .contentShape(Rectangle())
    }
}

/// One box: the loaded slots in chain order, then the + row, then blank rows to the mixer's count.
private struct PluginSlotSection: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let kind: PluginSlotKind
    let rowCount: Int
    let theme: PluginSlotTheme
    let scale: CGFloat
    let items: [PluginSlotItem]
    /// This section's own drag (the slots slide only inside their box).
    @StateObject private var reorder = TrackReorderBox()
    /// A slot dragged across strips: this box opens a gap for it, or lets its own slot sit still.
    @ObservedObject private var cross = MixerSlotDrag.shared

    private var m: PluginSlotMetrics { theme.metrics }
    private var section: PluginSlotDrop.Section { kind == .midiFX ? .midiFX : .audioFX }

    var body: some View {
        let rowsHeight = m.sectionHeight(rows: rowCount)
        VStack(spacing: CGFloat(m.gap)) {
            ForEach(Array(items.enumerated()), id: \.element.id) { k, item in
                PluginSlotRow(channelID: channelID, kind: kind, item: item, position: k, count: items.count, theme: theme)
                    .pluginSlotGrip(PluginSlotGrip(box: reorder, scale: scale,
                                                   source: MixerSlotDrag.Source(track: channelID, section: section, position: k),
                                                   plan: { PluginSlotReorder.plan(ids: items.map(\.id), pitch: m.pitch, moving: k) }))
                    .trackReorderRow(item.id, axis: .vertical, box: reorder)
                    .opacity(isCarriedAway(k) ? 0.45 : 1)
                    .offset(y: gap(at: k))
            }
            PluginAddRow(channelID: channelID, kind: kind, theme: theme)
                .offset(y: gap(at: items.count))
            Spacer(minLength: 0)
        }
        .padding(CGFloat(m.pad))
        .frame(height: CGFloat(rowsHeight), alignment: .top)
        .background(box)
        .mixerSlotDropBox(track: channelID, section: section, contentHeight: rowsHeight, metrics: m)
        .animation(.easeOut(duration: 0.15), value: items)
        .animation(.easeOut(duration: 0.12), value: cross.target)
    }

    /// The box, edged green while a slot from another strip would land here, red when it can't.
    private var box: some View {
        let shape = RoundedRectangle(cornerRadius: theme.boxCorner)
        let edge: Color? = isTarget ? (cross.verdict == .accepts ? Hardware.capGreen : Hardware.capRed) : nil
        return ZStack {
            shape.fill(Hardware.shade(0.18))
            if let edge { shape.strokeBorder(edge, lineWidth: theme == .classic ? 1.5 : 2) }
        }
    }

    private var isTarget: Bool { cross.target?.track == channelID && cross.target?.section == section }

    /// How far row `k` slides down to open the gap a slot from another strip would land in.
    private func gap(at k: Int) -> CGFloat {
        CGFloat(cross.offset(track: channelID, section: section, index: k, pitch: m.pitch))
    }

    /// This box's slot `k` is being carried over another strip.
    private func isCarriedAway(_ k: Int) -> Bool {
        cross.overOtherStrip && cross.source == MixerSlotDrag.Source(track: channelID, section: section, position: k)
    }
}

/// A loaded plug-in: power · name · up / down grabber.
private struct PluginSlotRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let kind: PluginSlotKind
    let item: PluginSlotItem
    let position: Int
    let count: Int
    let theme: PluginSlotTheme
    @SessionRef private var session: Session
    /// The plug-in menu the slot's menu opened: Replace… or Add Plug-in Before… (one popover).
    @State private var pick: PluginPick? = nil

    private var m: PluginSlotMetrics { theme.metrics }

    /// This slot's index in the track's rack (the slots list loaded plug-ins only).
    private var slotIndex: Int? {
        guard let t = session.project.track(channelID) else { return nil }
        let ids = kind == .midiFX ? t.midiRack.loadedIndices() : t.rack.loadedIndices(in: .quick)
        return ids.indices.contains(position) ? ids[position] : nil
    }

    var body: some View {
        HStack(spacing: theme == .classic ? 3 : 6) {
            Button { toggleBypass() } label: {
                Image(systemName: "power").font(.system(size: theme.power * 0.6, weight: .bold))
                    .foregroundStyle(item.bypassed ? Hardware.textSecondary : Color.white)
                    .frame(width: theme.power, height: theme.power)
                    .background(Circle().fill(item.bypassed ? Hardware.shade(0.35) : Color.white.opacity(0.22)))
                    .frame(width: theme.power + 4, height: CGFloat(m.row))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.bypassed ? "Turn \(item.name) on" : "Bypass \(item.name)")
            Text(item.name).font(theme.font)
                .foregroundStyle(item.bypassed ? Hardware.textSecondary : Color.white)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
            if item.recordsHere {
                // Record MIDI to Track Here: the take is what this slot puts out (amber, as in Logic).
                MidiRecordPointGlyph(size: theme.power * 0.7)
            }
            // The grabber: hold the slot, then drag up or down.
            Image(systemName: "chevron.up.chevron.down").font(.system(size: theme.power * 0.6, weight: .bold))
                .foregroundStyle(item.bypassed ? Hardware.textSecondary : Color.white.opacity(0.85))
                .frame(width: theme.power)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, theme == .classic ? 2 : 4)
        .frame(height: CGFloat(m.row))
        // Everything sits inside the padding, so the rounded fill needs no clip layer (one per
        // slot on every strip, composited again each frame the mixer scrolls).
        .background(RoundedRectangle(cornerRadius: theme.corner).fill(item.bypassed ? Hardware.shade(0.3) : kind.tint))
        .contentShape(Rectangle())
        .onTapGesture {
            session.focusPluginSlot(item.id, channelID: channelID)
            session.openPluginWindow(item.id)
        }
        .dawContextMenu {
            ControlGroup {
                Button { copy() } label: { Label("Copy", systemImage: "doc.on.doc") }
                Button { paste() } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                    .disabled(!session.canPaste(kind.pluginKind))
                Button(role: .destructive) { remove() } label: { Label("Remove", systemImage: "minus.circle") }
            }
            // Show Details opens the plug-in (Logic's wording on MIDI FX); Show Presets lists its presets.
            Button { session.openPluginWindow(item.id) } label: { Label(kind == .midiFX ? "Show Details" : "Open", systemImage: "macwindow") }
            ShowPresetsMenu(instanceID: item.id)
            Button { toggleBypass() } label: { Label(item.bypassed ? "Turn On" : "Bypass", systemImage: "power") }
            Button { session.select(channelID); pick = .replace } label: { Label("Replace…", systemImage: "arrow.triangle.2.circlepath") }
            Button { session.select(channelID); pick = .addBefore } label: { Label("Add Plug-in Before…", systemImage: "plus.square.on.square") }
            if kind == .midiFX {
                MidiRecordPointButton(on: item.recordsHere) { session.toggleMidiRecordPoint(channelID: channelID, at: item.id) }
            }
            if kind == .audioFX, session.project.track(channelID)?.kind.isTrack == true {
                // Freeze the track through this plug-in; the ones after it stay live (Model/TrackFreeze.swift).
                Button { session.commitThrough(channelID: channelID, instance: item.id) } label: {
                    Label("Commit Through This Effect", systemImage: "snowflake")
                }
            }
            Divider()
            Button { move(by: -1) } label: { Label("Move Up", systemImage: "chevron.up") }
                .disabled(position == 0)
            Button { move(by: 1) } label: { Label("Move Down", systemImage: "chevron.down") }
                .disabled(position >= count - 1)
        }
        .popover(item: $pick) { mode in
            QuickPluginMenu(kind: kind.pluginKind) { source in
                switch mode {
                case .replace:
                    if let i = slotIndex {
                        if kind == .midiFX { session.replaceMidiFX(channelID: channelID, at: i, with: source) }
                        else { session.replaceAudioFX(channelID: channelID, at: i, with: source) }
                    }
                case .addBefore:
                    session.addPlugin(source, kind: kind.pluginKind, channelID: channelID, before: position)
                }
                pick = nil
            }
            .sessionScene(session)
            .paletteScene()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(kind.addTitle) \(position + 1), \(item.name)\(item.bypassed ? ", bypassed" : "")\(item.recordsHere ? ", MIDI recorded here" : "")")
        .accessibilityHint("Opens the plug-in. Touch and hold, then drag up or down to move it in the chain, or onto another strip to move it there. Hold Shift to copy instead.")
        .accessibilityAction(named: "Move up") { move(by: -1) }
        .accessibilityAction(named: "Move down") { move(by: 1) }
    }

    private func move(by d: Int) {
        let to = position + d
        guard to >= 0, to < count else { return }
        if kind == .midiFX { session.moveMidiFX(channelID: channelID, from: position, to: to) }
        else { session.moveAudioFX(channelID: channelID, from: position, to: to) }
    }

    private func toggleBypass() {
        guard let i = slotIndex else { return }
        if kind == .midiFX { session.setMidiBypass(channelID: channelID, at: i, !item.bypassed) }
        else { session.setBypass(channelID: channelID, at: i, !item.bypassed) }
    }

    private func remove() {
        guard let i = slotIndex else { return }
        if kind == .midiFX { session.removeMidiEffect(channelID: channelID, at: i) }
        else { session.removeEffect(channelID: channelID, at: i) }
    }

    private func copy() {
        guard let i = slotIndex else { return }
        session.focusPluginSlot(item.id, channelID: channelID)
        if kind == .midiFX { session.copyMidiEffect(channelID: channelID, at: i) }
        else { session.copyAudioEffect(channelID: channelID, at: i) }
    }

    private func paste() {
        guard let i = slotIndex else { return }
        if kind == .midiFX { _ = session.pasteMidiEffect(channelID: channelID, at: i) }
        else { _ = session.pasteAudioEffect(channelID: channelID, at: i) }
    }
}

/// "+ MIDI FX" / "+ Audio FX" / "+ Instrument": the plug-in menu (Quick Track's), added at the
/// end of the chain (no limit on how many).
private struct PluginAddRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let kind: PluginSlotKind
    let theme: PluginSlotTheme
    @SessionRef private var session: Session
    @State private var open = false

    var body: some View {
        let m = theme.metrics
        Button {
            session.select(channelID)
            open = true
        } label: {
            HStack(spacing: theme == .classic ? 3 : 6) {
                Image(systemName: "plus").font(.system(size: theme.power * 0.75, weight: .semibold))
                Text(kind.addTitle).font(theme.font).lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundStyle(Hardware.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: CGFloat(m.row))
            .background(RoundedRectangle(cornerRadius: theme.corner).fill(Hardware.shade(0.12)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add \(kind.addTitle)")
        .dawContextMenu {
            if kind != .instrument {
                Button {
                    if kind == .midiFX { _ = session.pasteMidiEffect(channelID: channelID, at: nil) }
                    else { _ = session.pasteAudioEffect(channelID: channelID, at: nil) }
                } label: { Label(session.canPaste(kind.pluginKind) ? "Paste \(session.fxClipboard?.displayName ?? "")" : "Paste", systemImage: "doc.on.clipboard") }
                .disabled(!session.canPaste(kind.pluginKind))
            }
            Button { session.select(channelID); open = true } label: { Label("Add \(kind.addTitle)…", systemImage: "plus") }
        }
        .popover(isPresented: $open) {
            QuickPluginMenu(kind: kind.pluginKind) { source in
                session.quickAdd(source, kind: kind.pluginKind, channelID: channelID)
                open = false
            }
            .sessionScene(session)
            .paletteScene()
        }
    }
}

/// The instrument: one amber slot (tap: its window; hold: Open, Replace…, Remove), or "+ Instrument".
private struct PluginInstrumentRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let instrument: PluginSlotItem?
    let theme: PluginSlotTheme
    @SessionRef private var session: Session
    @State private var replacing = false

    var body: some View {
        let m = theme.metrics
        Group {
            if let inst = instrument {
                HStack(spacing: theme == .classic ? 3 : 6) {
                    Image(systemName: "pianokeys").font(.system(size: theme.power * 0.7, weight: .semibold))
                        .frame(width: theme.power + 4)
                    Text(inst.name).font(theme.font).lineLimit(1).minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity)
                    // Same inset as a slot's grabber, so the names line up (one instrument: nothing to drag).
                    Color.clear.frame(width: theme.power)
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, theme == .classic ? 2 : 4)
                .frame(height: CGFloat(m.row))
                .background(RoundedRectangle(cornerRadius: theme.corner).fill(inst.bypassed ? Hardware.shade(0.3) : PluginSlotKind.instrument.tint.darker(0.25)))
                .opacity(inst.bypassed ? 0.6 : 1)
                .contentShape(Rectangle())
                .onTapGesture { session.openPluginWindow(inst.id) }
                .dawContextMenu {
                    Button { session.openPluginWindow(inst.id) } label: { Label("Open", systemImage: "macwindow") }
                    ShowPresetsMenu(instanceID: inst.id)
                    Button { session.setInstrumentBypass(channelID: channelID, !inst.bypassed) } label: { Label(inst.bypassed ? "Turn On" : "Turn Off", systemImage: "power") }
                    Button { session.select(channelID); replacing = true } label: { Label("Replace…", systemImage: "arrow.triangle.2.circlepath") }
                    Button(role: .destructive) { session.setInstrument(nil, channelID: channelID) } label: { Label("Remove", systemImage: "minus.circle") }
                }
                .popover(isPresented: $replacing) {
                    QuickPluginMenu(kind: .instrument) { source in
                        session.quickAdd(source, kind: .instrument, channelID: channelID)
                        replacing = false
                    }
                    .sessionScene(session)
                    .paletteScene()
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Instrument, \(inst.name)")
            } else {
                PluginAddRow(channelID: channelID, kind: .instrument, theme: theme)
            }
        }
        .padding(CGFloat(m.pad))
        .frame(height: CGFloat(m.sourceRowHeight))
        .background(RoundedRectangle(cornerRadius: theme.boxCorner).fill(Hardware.shade(0.18)))
    }
}

/// An audio strip's Input slot: the track's Input (Input 1-2 / 1 / 2); tap for the Input panel
/// (device, Autoselect, Input Monitoring: UI/AudioTrackInputMenu.swift).
private struct PluginInputRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let input: InputChannels
    let theme: PluginSlotTheme
    @SessionRef private var session: Session
    @State private var open = false

    var body: some View {
        let m = theme.metrics
        HStack(spacing: theme == .classic ? 3 : 6) {
            Image(systemName: "mic").font(.system(size: theme.power * 0.7, weight: .semibold))
                .frame(width: theme.power + 4)
            Text(input.title).font(theme.font).lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
            Color.clear.frame(width: theme.power)
        }
        .foregroundStyle(Hardware.textPrimary)
        .padding(.horizontal, theme == .classic ? 2 : 4)
        .frame(height: CGFloat(m.row))
        .background(RoundedRectangle(cornerRadius: theme.corner).fill(Hardware.shade(0.32)))
        .contentShape(Rectangle())
        .onTapGesture { open = true }
        .audioTrackInputPopover($open, trackID: channelID, session: session)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Input, \(input.title)")
        .accessibilityAddTraits(.isButton)
        .padding(CGFloat(m.pad))
        .frame(height: CGFloat(m.sourceRowHeight))
        .background(RoundedRectangle(cornerRadius: theme.boxCorner).fill(Hardware.shade(0.18)))
    }
}

// MARK: - Hold a slot, drag it up or down

enum PluginSlotReorder {
    /// The plan for dragging slot `moving` among `ids` (every slot `pitch` tall with its gap).
    static func plan(ids: [UUID], pitch: Double, moving: Int) -> TrackReorderPlan? {
        guard ids.indices.contains(moving) else { return nil }
        let rows = ids.map { TrackReorderPlan.Row(id: $0, parent: nil, length: pitch) }
        return TrackReorderPlan(rows: rows, moving: ids[moving])
    }

    /// The place a finished drag goes in, counted with the dragged slot still in its chain
    /// (`before`: the slot it goes in front of; nil = after the last). PluginSlotDrop.movedPosition
    /// turns it into a move's chain position.
    static func insertion(_ plan: TrackReorderPlan, before: UUID?) -> Int {
        let ids = plan.units.map(\.head)
        return before.flatMap { ids.firstIndex(of: $0) } ?? ids.count
    }
}

extension View {
    func pluginSlotGrip(_ grip: PluginSlotGrip) -> some View { modifier(grip) }
}

/// Touch and hold a slot (0.3 s), then drag: it lifts and follows the finger up or down, the
/// slots it passes slide over, and letting go puts it there. Carried over another strip's box of
/// the same kind, it sits still at home while that box opens a gap; letting go moves it there.
/// Shift or ⌥ held at release copies instead, in its own box or another. The mixer's scroll lets
/// go of the finger once the hold lands (TrackReorderHold), as for a strip's name plate.
struct PluginSlotGrip: ViewModifier {
    let box: TrackReorderBox
    let scale: CGFloat
    let source: MixerSlotDrag.Source
    let plan: () -> TrackReorderPlan?
    @SessionRef private var session: Session
    @State private var active: TrackReorderPlan? = nil
    @State private var held = false
    @GestureState private var pressing = false

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            LongPressGesture(minimumDuration: 0.3, maximumDistance: 10)
                .sequenced(before: DragGesture(minimumDistance: 4, coordinateSpace: .global))
                .updating($pressing) { _, state, _ in state = true }
                .onChanged { value in
                    guard case .second(true, let dragValue) = value else { return }
                    if !held {
                        held = true
                        TrackReorderHold.begin()
                    }
                    guard let drag = dragValue else { return }
                    let cross = MixerSlotDrag.shared
                    if active == nil {
                        guard let p = plan() else { return }
                        active = p
                        DAWMenuHold.suppressed = true          // no slot menu while dragging
                        box.begin(p, axis: .vertical, scale: scale)
                        cross.begin(source, session: session)
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    }
                    cross.move(to: drag.location)
                    // Copy key down: the other slots stay put (the original stays too).
                    box.copying = session.copyHeld
                    // Over another strip the slot waits at home; that strip shows where it goes.
                    let travel = cross.overOtherStrip ? 0 : Double(drag.translation.height / max(scale, 0.0001))
                    box.move(travel: travel, finger: drag.location)
                }
                .onEnded { _ in finish(commit: true) })
            .onChange(of: pressing) { on in if !on, active != nil || held { finish(commit: false) } }
            .onDisappear { if held { finish(commit: false) } }
    }

    private func finish(commit: Bool) {
        if held { held = false; TrackReorderHold.end() }
        let cross = MixerSlotDrag.shared.end()
        guard let p = active else { return }
        active = nil
        DAWMenuHold.suppressed = false
        guard let r = box.end(), commit else { return }
        let copy = session.copyHeld
        let spot: PluginSlotDrop.Spot
        if let other = cross?.spot {
            spot = other
        } else {
            guard r.moved else { return }
            spot = PluginSlotDrop.Spot(track: source.track, section: source.section,
                                       position: PluginSlotReorder.insertion(p, before: r.before))
        }
        if session.dropPluginSlot(source.section, from: source.track, position: source.position, at: spot, copy: copy) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }
}

/// Which plug-in menu a slot's or card's menu opened (one popover for both).
enum PluginPick: Identifiable {
    case replace, addBefore
    var id: Self { self }
}

// MARK: - Record MIDI to Track Here (Model/Session+MidiRecordPoint.swift)

/// The amber mark on the MIDI FX the track records from (mixer slots).
struct MidiRecordPointGlyph: View {
    var size: CGFloat
    var body: some View {
        Image(systemName: "arrowtriangle.down.fill").font(.system(size: size, weight: .bold))
            .foregroundStyle(Hardware.capAmber)
            .accessibilityHidden(true)
    }
}

/// Logic's record point between two plug-in cards (Quick Track): a ▼ above and a ▲ below the gap
/// after the MIDI FX the track records from. Its own narrow column in the row, never over a card.
struct MidiRecordPointMarker: View {
    var height: CGFloat
    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "arrowtriangle.down.fill")
            Spacer(minLength: 0)
            Image(systemName: "arrowtriangle.up.fill")
        }
        .font(.system(size: 9, weight: .bold))
        .foregroundStyle(Hardware.capAmber)
        .frame(width: 10, height: height)
        .accessibilityElement()
        .accessibilityLabel("MIDI is recorded here")
    }
}

/// The slot menu item: Record MIDI to Track Here (✓ when it is on; picked again, back to the input).
struct MidiRecordPointButton: View {
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) { Label("Record MIDI to Track Here", systemImage: on ? "checkmark" : "record.circle") }
    }
}
