// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - The plug-in slots on a mixer strip (both themes; rules in Model/PluginSlotRules.swift)
//
// Logic's channel strip: a MIDI FX box (green slots, "+ MIDI FX"), the instrument slot (amber,
// or "+ Instrument"), an Audio FX box (blue slots, "+ Audio FX"). Each slot: power (bypass),
// the plug-in's name, and the up / down grabber. Tap a slot to open the plug-in's window; touch
// and hold, then drag up or down to move it in its chain (the slots it passes slide over to make
// room, one undo step); touch and hold without moving for its menu (Open, Bypass, Replace…,
// Move Up / Move Down, Copy, Paste, Remove). Every row is a fixed-height box inside its section,
// so nothing is drawn over anything else; every strip in a mixer gets the same rows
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
    let channelID: UUID
    let rows: PluginSlotRows
    let theme: PluginSlotTheme
    /// Content points per screen point (the Classic mixer is drawn scaled).
    var scale: CGFloat = 1
    @EnvironmentObject var session: Session

    private var m: PluginSlotMetrics { theme.metrics }

    var body: some View {
        let track = session.project.track(channelID)
        VStack(spacing: CGFloat(m.sectionGap)) {
            if track?.canHostPlugins == false {
                // A Folder Stack's main hosts no plug-ins: the same space, so the strips line up.
                Text(theme == .classic ? "NO PLUG-INS" : "No Plug-ins")
                    .font(theme.smallFont).foregroundStyle(Hardware.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: CGFloat(m.totalHeight(rows)))
                    .background(RoundedRectangle(cornerRadius: theme.boxCorner).fill(Hardware.shade(0.18)))
            } else if let t = track {
                if let midiRows = rows.midi {
                    if t.supportsInstrument {
                        PluginSlotSection(channelID: channelID, kind: .midiFX, rowCount: midiRows, theme: theme, scale: scale,
                                          items: t.midiRack.loaded.map { PluginSlotItem(id: $0.instanceID, name: $0.displayName, bypassed: $0.bypassed) },
                                          full: t.midiRack.isFull)
                        PluginInstrumentRow(channelID: channelID, instrument: t.instrument, theme: theme)
                    } else {
                        // A bus or the master: no MIDI FX or instrument, the same space kept.
                        Color.clear.frame(height: CGFloat(m.sectionHeight(rows: midiRows) + m.sectionGap + m.row + 2 * m.pad))
                    }
                }
                PluginSlotSection(channelID: channelID, kind: .audioFX, rowCount: rows.audio, theme: theme, scale: scale,
                                  items: t.rack.quickLoaded.map { PluginSlotItem(id: $0.instanceID, name: $0.displayName, bypassed: $0.bypassed) },
                                  full: t.rack.quickIsFull)
            }
        }
        .frame(height: CGFloat(m.totalHeight(rows)), alignment: .top)
        .clipped()
        .contentShape(Rectangle())
    }
}

struct PluginSlotItem: Equatable, Identifiable {
    let id: UUID
    let name: String
    let bypassed: Bool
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
    let full: Bool
    @EnvironmentObject var session: Session
    /// This section's own drag (the slots slide only inside their box).
    @StateObject private var reorder = TrackReorderBox()

    private var m: PluginSlotMetrics { theme.metrics }

    var body: some View {
        VStack(spacing: CGFloat(m.gap)) {
            ForEach(Array(items.enumerated()), id: \.element.id) { k, item in
                PluginSlotRow(channelID: channelID, kind: kind, item: item, position: k, count: items.count, theme: theme)
                    .pluginSlotGrip(PluginSlotGrip(box: reorder, scale: scale,
                                                   plan: { PluginSlotReorder.plan(ids: items.map(\.id), pitch: m.pitch, moving: k) },
                                                   onDrop: { to in move(from: k, to: to) }))
                    .trackReorderRow(item.id, axis: .vertical, box: reorder)
            }
            PluginAddRow(channelID: channelID, kind: kind, full: full, theme: theme)
            Spacer(minLength: 0)
        }
        .padding(CGFloat(m.pad))
        .frame(height: CGFloat(m.sectionHeight(rows: rowCount)), alignment: .top)
        .background(RoundedRectangle(cornerRadius: theme.boxCorner).fill(Hardware.shade(0.18)))
        .animation(.easeOut(duration: 0.15), value: items)
    }

    private func move(from: Int, to: Int) {
        if kind == .midiFX { session.moveMidiFX(channelID: channelID, from: from, to: to) }
        else { session.moveAudioFX(channelID: channelID, from: from, to: to) }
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
    @EnvironmentObject var session: Session
    @State private var replacing = false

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
            // The grabber: hold the slot, then drag up or down.
            Image(systemName: "chevron.up.chevron.down").font(.system(size: theme.power * 0.6, weight: .bold))
                .foregroundStyle(item.bypassed ? Hardware.textSecondary : Color.white.opacity(0.85))
                .frame(width: theme.power)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, theme == .classic ? 2 : 4)
        .frame(height: CGFloat(m.row))
        .background(RoundedRectangle(cornerRadius: theme.corner).fill(item.bypassed ? Hardware.shade(0.3) : kind.tint))
        .clipShape(RoundedRectangle(cornerRadius: theme.corner))
        .contentShape(Rectangle())
        .onTapGesture { session.openPluginWindow(item.id) }
        .dawContextMenu {
            ControlGroup {
                Button { copy() } label: { Label("Copy", systemImage: "doc.on.doc") }
                Button { paste() } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                    .disabled(!session.canPaste(kind.pluginKind))
                Button(role: .destructive) { remove() } label: { Label("Remove", systemImage: "minus.circle") }
            }
            Button { session.openPluginWindow(item.id) } label: { Label("Open", systemImage: "macwindow") }
            Button { toggleBypass() } label: { Label(item.bypassed ? "Turn On" : "Bypass", systemImage: "power") }
            Button { session.select(channelID); replacing = true } label: { Label("Replace…", systemImage: "arrow.triangle.2.circlepath") }
            Divider()
            Button { move(by: -1) } label: { Label("Move Up", systemImage: "chevron.up") }
                .disabled(position == 0)
            Button { move(by: 1) } label: { Label("Move Down", systemImage: "chevron.down") }
                .disabled(position >= count - 1)
        }
        .popover(isPresented: $replacing) {
            QuickPluginMenu(kind: kind.pluginKind) { source in
                if let i = slotIndex {
                    if kind == .midiFX { session.replaceMidiFX(channelID: channelID, at: i, with: source) }
                    else { session.replaceAudioFX(channelID: channelID, at: i, with: source) }
                }
                replacing = false
            }
            .environmentObject(session)
            .paletteScene()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(kind.addTitle) \(position + 1), \(item.name)\(item.bypassed ? ", bypassed" : "")")
        .accessibilityHint("Opens the plug-in. Touch and hold, then drag up or down to move it in the chain.")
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
/// end of the chain. A full chain says so instead.
private struct PluginAddRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let kind: PluginSlotKind
    let full: Bool
    let theme: PluginSlotTheme
    @EnvironmentObject var session: Session
    @State private var open = false

    var body: some View {
        let m = theme.metrics
        Button {
            session.select(channelID)
            open = true
        } label: {
            HStack(spacing: theme == .classic ? 3 : 6) {
                if !full { Image(systemName: "plus").font(.system(size: theme.power * 0.75, weight: .semibold)) }
                Text(full ? "\(kind.addTitle) FULL" : kind.addTitle).font(theme.font).lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundStyle(full ? Hardware.textSecondary : Hardware.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: CGFloat(m.row))
            .background(RoundedRectangle(cornerRadius: theme.corner).fill(Hardware.shade(0.12)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(full)
        .accessibilityLabel(full ? "\(kind.addTitle) is full" : "Add \(kind.addTitle)")
        .dawContextMenu {
            if kind != .instrument {
                Button {
                    if kind == .midiFX { _ = session.pasteMidiEffect(channelID: channelID, at: nil) }
                    else { _ = session.pasteAudioEffect(channelID: channelID, at: nil) }
                } label: { Label(session.canPaste(kind.pluginKind) ? "Paste \(session.fxClipboard?.displayName ?? "")" : "Paste", systemImage: "doc.on.clipboard") }
                .disabled(!session.canPaste(kind.pluginKind) || full)
            }
            Button { session.select(channelID); open = true } label: { Label("Add \(kind.addTitle)…", systemImage: "plus") }
                .disabled(full)
        }
        .popover(isPresented: $open) {
            QuickPluginMenu(kind: kind.pluginKind) { source in
                session.quickAdd(source, kind: kind.pluginKind, channelID: channelID)
                open = false
            }
            .environmentObject(session)
            .paletteScene()
        }
    }
}

/// The instrument: one amber slot (tap: its window; hold: Open, Replace…, Remove), or "+ Instrument".
private struct PluginInstrumentRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let instrument: InstrumentSlot?
    let theme: PluginSlotTheme
    @EnvironmentObject var session: Session
    @State private var replacing = false

    var body: some View {
        let m = theme.metrics
        Group {
            if let inst = instrument {
                HStack(spacing: theme == .classic ? 3 : 6) {
                    Image(systemName: "pianokeys").font(.system(size: theme.power * 0.7, weight: .semibold))
                        .frame(width: theme.power + 4)
                    Text(inst.displayName).font(theme.font).lineLimit(1).minimumScaleFactor(0.6)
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
                .onTapGesture { session.openPluginWindow(inst.instanceID) }
                .dawContextMenu {
                    Button { session.openPluginWindow(inst.instanceID) } label: { Label("Open", systemImage: "macwindow") }
                    Button { session.setInstrumentBypass(channelID: channelID, !inst.bypassed) } label: { Label(inst.bypassed ? "Turn On" : "Turn Off", systemImage: "power") }
                    Button { session.select(channelID); replacing = true } label: { Label("Replace…", systemImage: "arrow.triangle.2.circlepath") }
                    Button(role: .destructive) { session.setInstrument(nil, channelID: channelID) } label: { Label("Remove", systemImage: "minus.circle") }
                }
                .popover(isPresented: $replacing) {
                    QuickPluginMenu(kind: .instrument) { source in
                        session.quickAdd(source, kind: .instrument, channelID: channelID)
                        replacing = false
                    }
                    .environmentObject(session)
                    .paletteScene()
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Instrument, \(inst.displayName)")
            } else {
                PluginAddRow(channelID: channelID, kind: .instrument, full: false, theme: theme)
            }
        }
        .padding(CGFloat(m.pad))
        .frame(height: CGFloat(m.row + 2 * m.pad))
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

    /// The chain position a finished drag lands at (`before`: the slot it goes in front of).
    static func landing(_ plan: TrackReorderPlan, before: UUID?) -> Int {
        let others = plan.units.map(\.head).filter { $0 != plan.moving }
        return before.flatMap { others.firstIndex(of: $0) } ?? others.count
    }
}

extension View {
    func pluginSlotGrip(_ grip: PluginSlotGrip) -> some View { modifier(grip) }
}

/// Touch and hold a slot (0.3 s), then drag: it lifts and follows the finger up or down, the
/// slots it passes slide over, and letting go puts it there. The mixer's scroll lets go of the
/// finger once the hold lands (TrackReorderHold), as for a strip's name plate.
struct PluginSlotGrip: ViewModifier {
    let box: TrackReorderBox
    let scale: CGFloat
    let plan: () -> TrackReorderPlan?
    let onDrop: (Int) -> Void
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
                    if active == nil {
                        guard let p = plan() else { return }
                        active = p
                        DAWMenuHold.suppressed = true          // no slot menu while dragging
                        box.begin(p, axis: .vertical, scale: scale)
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    }
                    box.move(travel: Double(drag.translation.height / max(scale, 0.0001)), finger: drag.location)
                }
                .onEnded { _ in finish(commit: true) })
            .onChange(of: pressing) { on in if !on, active != nil || held { finish(commit: false) } }
            .onDisappear { if held { held = false; TrackReorderHold.end() } }
    }

    private func finish(commit: Bool) {
        if held { held = false; TrackReorderHold.end() }
        guard let p = active else { return }
        active = nil
        DAWMenuHold.suppressed = false
        guard let r = box.end() else { return }
        guard commit, r.moved else { return }
        onDrop(PluginSlotReorder.landing(p, before: r.before))
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
