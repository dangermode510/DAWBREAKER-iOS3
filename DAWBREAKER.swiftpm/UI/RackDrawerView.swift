// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - The per-track rack drawer
//
// Docks in the Plug-ins window at the bottom (RootView), above the Mixer, or floats in its own
// window (UI/FloatingRackWindow.swift), for one track. The FX rack is for Audio FX only
// (2026-11-06): its eight bays hold the track's 500-series Audio FX, nothing else. MIDI
// FX and the instrument live in Quick Track (the Plug-ins window), before the Audio FX; the MIDI
// FX key on a strip opens them there (Session.showMidiFX). Closing the drawer changes nothing in
// the audio.

struct RackDrawerView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var browserSlot: Int? = nil
    /// The browser was opened from a unit's header menu (Search All Modules…): its pick
    /// swaps that unit's module in place instead of loading into an empty bay.
    @State private var browserReplaces = false
    @State private var showBrowser = false
    @State private var selectedSlot: Int? = nil
    @State private var chainNameEntry = ""
    @State private var showChainSave = false
    @State private var fullMessage: String? = nil

    private var track: Track? { session.project.track(channelID) }
    /// Always Audio FX: the rack holds nothing else.
    private let section: PluginKind = .audioEffect
    private var sectionColor: Color { Hardware.capBlue }

    var body: some View {
        let _ = session.structureVersion
        // The slot-card row, the instrument bar and the SIGNAL FLOW / ADD EFFECT line are gone:
        // the faces themselves fill the drawer. Empty positions (+ SLOT n) add a module; hold a
        // unit's bar and drag it to move it; the instrument is on the Plug-ins pane.
        VStack(spacing: 8) {
            header
            cavity
            HStack {
                Text("AUDIO FX run left to right after the instrument or recording. Hold a unit's bar and drag to move it. MIDI FX and the instrument are in Quick Track.")
                    .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
                Spacer()
                if let m = fullMessage {
                    Text(m).font(Hardware.label(9)).foregroundStyle(Hardware.amberInk)
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 10)
        .background(Hardware.workspace)
        .overlay(alignment: .top) { Rectangle().fill(sectionColor.opacity(0.8)).frame(height: 2) }
        .sheet(isPresented: $showBrowser) {
            EffectBrowserView(kind: .audioEffect, series500Only: true) { source in
                load(source)
                showBrowser = false
            }
            .sessionScene(session)
            .paletteScene()
        }
        .alert("Save chain as", isPresented: $showChainSave) {
            TextField("Name", text: $chainNameEntry)
            Button("Save") { session.saveChain(channelID: channelID, name: chainNameEntry.uppercased()) }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear { clock.wake() }
    }

    /// Loads an Audio FX into a bay. Anything that is not an Audio FX (an instrument, a MIDI
    /// FX) is refused: the FX rack is for Audio FX only.
    private func load(_ source: PluginSource) {
        if browserReplaces, let i = browserSlot {
            session.replaceModule(channelID: channelID, at: i, with: source)
            fullMessage = nil
            selectedSlot = i
            return
        }
        let error: Rack.RackError? = session.loadEffect(source, channelID: channelID, into: browserSlot)
        if error == .full {
            fullMessage = "EFX RACK FULL (8/8) — REPLACE OR REMOVE A MODULE"
        } else if error == .wrongZone {
            fullMessage = "AUV3 EFFECTS GO IN QUICK TRACK › AUDIO FX (B) — THE EFX RACK HOLDS 500-SERIES FACES ONLY"
        } else if error == .unknownEffect {
            fullMessage = "\(source.displayName.uppercased()) IS NOT AN AUDIO FX — THE FX RACK HOLDS AUDIO FX ONLY"
        } else {
            fullMessage = nil
            if let i = browserSlot { selectedSlot = i }
        }
    }

    private func openBrowser(slot: Int?, replacing: Bool = false) {
        browserSlot = slot
        browserReplaces = replacing
        showBrowser = true
    }

    // MARK: Header

    private var loadedCount: Int { track?.rack.loadedCount ?? 0 }

    private var header: some View {
        HStack(spacing: 14) {
            Text("\(track?.name ?? "") / \(section.rawValue)")
                .font(.system(size: 18, weight: .bold, design: .monospaced))
                .foregroundStyle(Hardware.textPrimary)
                .kerning(1.5)
            Spacer()
            Text("\(loadedCount) / 8 EFFECTS")
                .font(Hardware.label(11)).foregroundStyle(Hardware.textPrimary).kerning(1)
            Spacer()
            Group {
                SquareSwitch(title: "CHAIN BYPASS", isOn: track?.rack.chainBypassed ?? false, onColor: Hardware.capAmber, width: 100) {
                    session.setChainBypass(channelID: channelID, !(track?.rack.chainBypassed ?? false))
                }
                EngravedLabel(text: "CHAIN PRESET", size: 9)
                Menu {
                    Button("Save chain as…") { chainNameEntry = track?.rack.chainPresetName ?? ""; showChainSave = true }
                    Divider()
                    // Factory chains: classic studio-style chains of Danger Audio modules.
                    ForEach(FactoryChains.folders, id: \.self) { folder in
                        Menu(folder) {
                            ForEach(FactoryChains.chains(in: folder)) { chain in
                                Button(chain.name) { session.recallChain(chain.preset, channelID: channelID) }
                            }
                        }
                    }
                    let chains = session.store.listChains()
                    if !chains.isEmpty {
                        Divider()
                        ForEach(chains, id: \.name) { chain in
                            Button(chain.name) { session.recallChain(chain, channelID: channelID) }
                        }
                    }
                    Divider()
                    Button("Clear rack", role: .destructive) { session.clearRack(channelID: channelID) }
                } label: {
                    HStack {
                        Text(track?.rack.chainPresetName ?? "DEFAULT").font(Hardware.label(10)).foregroundStyle(Hardware.textPrimary)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                    }
                    .padding(.horizontal, 10).frame(width: 200, height: 26)
                    .neuInset(Hardware.glass, corner: 6, depth: 1.5)
                }
            }
            Button { session.closeRack() } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .heavy)).foregroundStyle(Hardware.textPrimary)
                    .frame(width: 52, height: 34)
                    .neuRaised(Hardware.panelLight, corner: 6, depth: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close rack")
        }
        .padding(.horizontal, 14)
    }

    // MARK: Slots

    /// What one slot holds, flattened for the faces.
    private struct SlotSummary {
        let instanceID: UUID
        let name: String
        let company: String
        let bypassed: Bool
        let isExternal: Bool
        var isStock = false
    }

    private func summary(_ i: Int) -> SlotSummary? {
        guard let t = track else { return nil }
        guard t.rack.slots.indices.contains(i), let s = t.rack.slots[i] else { return nil }
        return SlotSummary(instanceID: s.instanceID, name: s.displayName, company: s.source.companyName, bypassed: s.bypassed, isExternal: s.source.isExternal, isStock: s.isStock)
    }

    /// One move (hold-and-drag, or the Move left / right accessibility actions): one undo step.
    private func move(from f: Int, to t: Int) {
        guard f != t, (0..<Rack.slotCount).contains(t) else { return }
        session.moveEffect(channelID: channelID, from: f, to: t)
        selectedSlot = t
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// ⌥ held as the drag ends: a copy of the plug-in (its settings and state) lands on slot `t`; the original stays.
    private func copy(from f: Int, to t: Int) {
        guard f != t, (0..<Rack.slotCount).contains(t) else { return }
        session.copyEffectSlot(channelID: channelID, from: f, to: t, midi: false)
        selectedSlot = t
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // MARK: Cavity with module faces

    /// Every position 1-8 side by side, flush like units in a real rack (no gaps, no outlines),
    /// scrolling sideways. Every unit (loaded or empty) is the same size: as tall as the rack
    /// window allows, so the whole face and its Dry / Wet bar always show with nothing cut off,
    /// and one width for all of them. Each face is scaled uniformly (never stretched) to fit
    /// that bay and centred in it; faces are never restyled, only scaled.
    /// The unit's own bar (number, name, IN, A/B, ⋯) and its Dry / Wet slider, above and below the face.
    static let unitChrome: CGFloat = 64
    /// The rack's faces are about this wide for their height (Console E and Red Clip are
    /// 793 × 1983; the other faceplates are a little narrower and sit centred).
    static let faceAspect: CGFloat = 793.0 / 1983.0
    /// Narrowest a unit gets, so its bar (name, IN, A/B, ⋯) still reads.
    static let minUnitWidth: CGFloat = 210
    /// Shortest a face gets in a very small rack window.
    static let minFaceHeight: CGFloat = 200
    /// Room left under the units for the sideways scroll bar.
    static let scrollBarRoom: CGFloat = 8

    /// The one size every unit in the rack gets, from the height the rack has.
    static func unitSize(forRackHeight height: CGFloat) -> (face: CGSize, unit: CGSize) {
        let faceH = max(minFaceHeight, floor(height - unitChrome - scrollBarRoom))
        let w = max(minUnitWidth, floor(faceH * faceAspect))
        return (CGSize(width: w, height: faceH), CGSize(width: w, height: faceH + unitChrome))
    }

    /// The height a faceplate of `panel` proportions is drawn at so all of it fits `bay`.
    static func fittedHeight(panel: CGSize, in bay: CGSize) -> CGFloat {
        guard panel.width > 0, panel.height > 0 else { return bay.height }
        return min(bay.height, bay.width * panel.height / panel.width)
    }

    /// Hold a unit's bar, then drag it sideways (hold-to-reorder, as tracks do): it
    /// lifts and follows the finger, the units it passes slide over to make room, and letting
    /// go puts it there. Near the left / right edge the rack scrolls by itself.
    @StateObject private var unitReorder = TrackReorderBox()

    private var cavity: some View {
        GeometryReader { geo in
            let size = Self.unitSize(forRackHeight: geo.size.height)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(0..<Rack.slotCount, id: \.self) { index in
                            let id = bayID(index)
                            face(at: index)
                                .environment(\.rackFaceSize, size.face)
                                .frame(width: size.unit.width, height: size.unit.height)
                                .clipped()
                                .trackReorderRow(id, axis: .horizontal, box: unitReorder)
                                .accessibilityAction(named: "Move left") { if index > 0, summary(index) != nil { move(from: index, to: index - 1) } }
                                .accessibilityAction(named: "Move right") { if index < Rack.slotCount - 1, summary(index) != nil { move(from: index, to: index + 1) } }
                                .id(index)
                        }
                    }
                    .mixerReorderScrollHost(unitReorder)
                    .frame(minHeight: geo.size.height, alignment: .top)
                    .scrollLockedToOneAxis()
                }
                .scrollHeldDuringTrackReorder(unitReorder)
                .background(Rectangle().fill(Hardware.rail))
                // A unit Shift-dragged and let go inside the rack stays in the rack (no track).
                .trackDropShield(in: session.trackTargets)
                // Only a unit that is off screen scrolls into view, by the least amount: adding,
                // swapping or tapping a unit that already shows never slides the rack (2026-11-14).
                .onChange(of: selectedSlot) { s in
                    if let s { withAnimation { proxy.scrollTo(s) } }
                }
            }
            .onAppear { unitWidth = size.unit.width }
            .onChange(of: size.unit.width) { unitWidth = $0 }
        }
        .frame(maxHeight: .infinity)
    }

    /// Every unit's width on screen (all the same), for the drag plan.
    @State private var unitWidth: CGFloat = RackDrawerView.minUnitWidth

    /// The id a bay moves under while units are dragged: its plug-in, or a fixed id when empty.
    private func bayID(_ index: Int) -> UUID { summary(index)?.instanceID ?? RackUnitReorder.emptyID(index) }

    /// The drag plan for the unit in `index`, from the bays as they are on screen.
    private func reorderPlan(from index: Int) -> TrackReorderPlan? {
        RackUnitReorder.plan(ids: (0..<Rack.slotCount).map(bayID),
                             widths: Array(repeating: Double(unitWidth), count: Rack.slotCount),
                             moving: index)
    }

    /// Where a drag ended: a move, or with Shift (or ⌥) still down a copy, to the place it was dropped.
    private func finishReorder(from index: Int, to target: Int) {
        if session.copyHeld { copy(from: index, to: target) } else { move(from: index, to: target) }
    }

    /// A unit Shift-dragged out of the rack and let go over another track (its header, lane,
    /// mixer strip or Quick Track row): a copy with its settings goes onto that track. True when
    /// the drop was taken here (the rack's own order is left alone).
    private func dropOnTrack(from index: Int, at point: CGPoint) -> Bool {
        guard session.copyHeld, let to = session.trackTargets.track(at: point, excluding: channelID) else { return false }
        session.copyAudioEffect(from: channelID, at: index, toTrack: to)
        return true
    }

    /// The mixer's channel strips are this wide.
    static let emptySlotWidth: CGFloat = 120

    @ViewBuilder
    private func face(at index: Int) -> some View {
        if let t = track, t.rack.slots.indices.contains(index), let slot = t.rack.slots[index] {
            ModuleFaceView(channelID: channelID, slotIndex: index, slot: slot, isSelected: selectedSlot == index,
                           grip: ChainUnitGrip(box: unitReorder,
                                              plan: { reorderPlan(from: index) },
                                              onDrop: { target in finishReorder(from: index, to: target) },
                                              onTrackDrop: { point in dropOnTrack(from: index, at: point) },
                                              copyKey: session.copyKey),
                           onSearchModules: { openBrowser(slot: index, replacing: true) })
                .onTapGesture { selectedSlot = index }
        } else {
            EmptyBay(number: index + 1, color: sectionColor) { openBrowser(slot: index) }
        }
    }
}

// MARK: - Hold a unit's bar, drag it to a new place in the chain (2026-11-06)
//
// "have apples native hold to reorganize the way the tracks do": the same gesture and the same
// slide-to-make-room motion as the Tracks area and the mixer (UI/TrackReorderGesture.swift,
// Model/TrackReorder.swift), sideways. Every bay (empty ones too) is a unit as wide as it is on
// screen; the dragged face lands at the place it is let go, and the rest keep their order.

// The plan: RackUnitReorder (Model/TrackReorder.swift), shared with Quick Track's cards.

extension View {
    /// The unit bar's (or a Quick Track card header's) drag, when there is one.
    @ViewBuilder func chainUnitGrip(_ grip: ChainUnitGrip?) -> some View {
        if let grip { modifier(grip) } else { self }
    }
}

/// Drag a plug-in to a new place in its chain: hold still a moment (`hold`, touch
/// or trackpad click-and-hold, iPad's stand-in for Force Click), then drag. Used by the FX rack's
/// unit bar and a Quick Track card's header. Once the hold lands the row's scroll stops taking
/// the finger (TrackReorderHold), so a sideways drag moves the plug-in, never the row.
struct ChainUnitGrip: ViewModifier {
    let box: TrackReorderBox
    /// Seconds the finger must rest before the drag may start (0 = at once).
    var hold: Double = 0.3
    /// The unit lifts as soon as the hold lands (the rack). Off (Quick Track): it lifts once it
    /// moves, so a hold kept still still opens the card's menu.
    var liftsOnHold = true
    let plan: () -> TrackReorderPlan?
    /// Added to the finger's travel: how far the dragged unit's middle moves away from the
    /// finger when the drag begins (Quick Track's cards fold to tiles, QuickCardMetrics.fold).
    var shift: () -> Double = { 0 }
    /// Where it was let go: its place among the others (the chain move puts it there).
    let onDrop: (Int) -> Void
    /// Shift-drag let go outside the row, over another track: true when it was copied there.
    var onTrackDrop: ((CGPoint) -> Bool)? = nil
    /// The copy key (Shift): while it is down the other units stay put (a copy, not a move).
    let copyKey: CopyKeyLive
    @State private var active: TrackReorderPlan? = nil
    @State private var shifted = 0.0
    @State private var held = false
    @State private var lifted = false
    @State private var finger: CGPoint? = nil
    @GestureState private var pressing = false

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            LongPressGesture(minimumDuration: hold, maximumDistance: 10)
                .sequenced(before: DragGesture(minimumDistance: 4, coordinateSpace: .global))
                .updating($pressing) { _, state, _ in state = true }
                .onChanged { value in
                    guard case .second(true, let dragValue) = value else { return }
                    if !held {
                        held = true
                        TrackReorderHold.begin()          // the row's scroll lets go of the finger
                        if liftsOnHold { lift() }
                    }
                    guard let drag = dragValue else { return }
                    finger = drag.location
                    if active == nil {
                        guard let p = plan() else { return }
                        active = p
                        shifted = shift()
                        lift()
                        box.begin(p, axis: .horizontal)
                    }
                    box.copying = copyKey.held
                    box.move(travel: Double(drag.translation.width) + shifted, finger: drag.location)
                }
                .onEnded { _ in finish(commit: true) })
            .onReceive(copyKey.$held) { on in if active != nil { box.copying = on } }
            .onChange(of: pressing) { on in if !on, active != nil || held { finish(commit: false) } }
            .onDisappear { if held { finish(commit: false) } }
    }

    /// A lifted unit owns the finger: no touch-and-hold menu (here or behind the window) may
    /// open and cancel the drag.
    private func lift() {
        guard !lifted else { return }
        lifted = true
        DAWMenuHold.suppressed = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func finish(commit: Bool) {
        if held { held = false; TrackReorderHold.end() }
        if lifted { lifted = false; DAWMenuHold.suppressed = false }
        guard let p = active else { return }
        active = nil
        let at = finger
        finger = nil
        // Shift still down and let go over another track: copied there, the row left as it was.
        if commit, let at, let onTrackDrop, onTrackDrop(at) { box.cancel(); return }
        // The box knows how far the row auto-scrolled; its `before` names the unit it lands in front of.
        guard let r = box.end() else { return }
        guard commit, r.moved else { return }
        onDrop(RackUnitReorder.landing(p, before: r.before))
    }
}

/// An empty position in the cavity.
private struct EmptyBay: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let number: Int
    let color: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Spacer()
                Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                EngravedLabel(text: "SLOT \(number)", size: 8, color: Hardware.textSecondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // No outline: an empty position is a blank panel between its neighbours.
            .background(Rectangle().fill(Hardware.shade(0.35)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - One audio module face: shared frame + the module's own controls

struct ModuleFaceView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let slotIndex: Int
    let slot: RackSlot
    let isSelected: Bool
    /// Hold-and-drag on the unit's bar (nil: the face isn't in the rack's row).
    var grip: ChainUnitGrip? = nil
    /// Search All Modules… in the header's module menu: the rack's browser, swapping this unit.
    var onSearchModules: (() -> Void)? = nil
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    @Environment(\.rackFaceSize) private var rackFaceSize

    /// Height for a faceplate drawn from approved art, so all of it fits the rack's bay.
    private func approvedHeight(_ typeID: String) -> CGFloat {
        guard let l = ApprovedFaces.layout(for: typeID) else { return rackFaceSize.height }
        return RackDrawerView.fittedHeight(panel: l.size, in: rackFaceSize)
    }

    /// The size a `panel`-shaped faceplate is drawn at so all of it fits the bay (centred).
    private func panelFit(_ panel: CGSize) -> CGSize {
        let h = RackDrawerView.fittedHeight(panel: panel, in: rackFaceSize)
        return CGSize(width: panel.height > 0 ? panel.width * h / panel.height : rackFaceSize.width, height: h)
    }

    var body: some View {
        let dryWet = session.live(instance: slot.instanceID, parameter: ParameterLive.dryWetID)
        ModuleFrame(slot: slot, slotIndex: slotIndex, isSelected: isSelected, dryWet: dryWet, grip: grip,
                    onBypass: { session.setBypass(channelID: channelID, at: slotIndex, !slot.bypassed) },
                    onRemove: { session.removeEffect(channelID: channelID, at: slotIndex) },
                    onReset: { session.resetModule(instance: slot.instanceID) },
                    onAB: { session.toggleAB(instance: slot.instanceID) },
                    onPickModule: { session.replaceModule(channelID: channelID, at: slotIndex, with: $0) },
                    onSearchModules: onSearchModules) {
            switch slot.source {
            case .internalModule(let typeID) where typeID == TrimProcessor.descriptor.typeID && ApprovedFaces.layout(for: typeID) == nil:
                TrimFaceView(instanceID: slot.instanceID)
            case .internalModule(let typeID) where typeID == ConsoleEStock.descriptor.typeID:
                // Console E's panel sits in the rack like the 500-series faces.
                if let ce = session.engine.stockInstance(for: slot.instanceID) as? ConsoleEInstance {
                    ConsoleEPanelFace(model: ce.model, meters: ce.processor.meters, panelZoom: 1)
                        .frame(width: panelFit(ConsoleEPanelFace.size).width, height: panelFit(ConsoleEPanelFace.size).height)
                } else {
                    StockFace(instanceID: slot.instanceID, descriptor: ConsoleEStock.descriptor)
                }
            case .internalModule(let typeID) where typeID == RedClipStock.descriptor.typeID:
                // Red Clip's panel sits in the rack like the 500-series faces.
                if let rc = session.engine.stockInstance(for: slot.instanceID) as? RedClipInstance {
                    RedClipPanelFace(face: rc.face, params: rc.face.params, panelZoom: 1)
                        .frame(width: panelFit(RedClipPanelFace.size).width, height: panelFit(RedClipPanelFace.size).height)
                } else {
                    StockFace(instanceID: slot.instanceID, descriptor: RedClipStock.descriptor)
                }
            case .internalModule(let typeID) where StockCatalog.descriptor(for: typeID) != nil:
                StockFace(instanceID: slot.instanceID, descriptor: StockCatalog.descriptor(for: typeID)!)
            case .internalModule(let typeID) where EffectCatalog.descriptor(for: typeID) != nil:
                ModuleFace500(instanceID: slot.instanceID, descriptor: EffectCatalog.descriptor(for: typeID)!, approvedHeight: approvedHeight(typeID))
            case .internalModule(let typeID):
                Text("NO FACE FOR \(typeID)").font(Hardware.label(9)).foregroundStyle(Hardware.amber)
            case .auv3(let component):
                AUv3Face(instanceID: slot.instanceID, component: component, kind: .audioEffect)
            }
        }
    }
}

private struct ModuleFrame<Content: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let slot: RackSlot
    let slotIndex: Int
    let isSelected: Bool
    @ObservedObject var dryWet: ParameterLive
    let grip: ChainUnitGrip?
    let onBypass: () -> Void
    let onRemove: () -> Void
    let onReset: () -> Void
    let onAB: () -> Void
    let onPickModule: (PluginSource) -> Void
    let onSearchModules: (() -> Void)?
    let content: Content
    @EnvironmentObject var session: Session

    init(slot: RackSlot, slotIndex: Int, isSelected: Bool, dryWet: ParameterLive, grip: ChainUnitGrip?,
         onBypass: @escaping () -> Void, onRemove: @escaping () -> Void, onReset: @escaping () -> Void,
         onAB: @escaping () -> Void, onPickModule: @escaping (PluginSource) -> Void, onSearchModules: (() -> Void)?,
         @ViewBuilder content: () -> Content) {
        self.slot = slot
        self.slotIndex = slotIndex
        self.isSelected = isSelected
        self.dryWet = dryWet
        self.grip = grip
        self.onBypass = onBypass
        self.onRemove = onRemove
        self.onReset = onReset
        self.onAB = onAB
        self.onPickModule = onPickModule
        self.onSearchModules = onSearchModules
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 4) {
            // The unit's bar: hold it, then drag sideways, to move the unit along the chain.
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal").font(.system(size: 10, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
                Text("\(slotIndex + 1)").font(Hardware.label(9)).foregroundStyle(paletteWatch.accent)
                moduleMenu
                Spacer()
                SquareSwitch(title: "IN", isOn: !slot.bypassed, onColor: Hardware.capGreen, width: 28, height: 18, action: onBypass)
                if !slot.source.isExternal {
                    SquareSwitch(title: slot.alternateParameters == nil ? "A" : "A/B", isOn: slot.alternateParameters != nil, onColor: Hardware.capBlue, width: 30, height: 18, action: onAB)
                }
                PluginPresetKey(instanceID: slot.instanceID) {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 10, weight: .bold)).foregroundStyle(paletteWatch.textPrimary)
                        .frame(width: 22, height: 18)
                        .neuRaised(paletteWatch.control, corner: 4, depth: 1.5)
                }
                .accessibilityLabel("Presets for \(slot.displayName)")
                Menu {
                    if !slot.source.isExternal { Button("Reset to defaults", action: onReset) }
                    // Freeze the track through this plug-in; the ones after it stay live (Model/TrackFreeze.swift).
                    if let channel = session.pluginPlace(slot.instanceID)?.channelID, session.project.track(channel)?.kind.isTrack == true {
                        Button("Commit Through This Effect") { session.commitThrough(channelID: channel, instance: slot.instanceID) }
                    }
                    Divider()
                    Button("Remove", role: .destructive, action: onRemove)
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)).foregroundStyle(paletteWatch.textPrimary)
                        .frame(width: 22, height: 18)
                        .neuRaised(paletteWatch.control, corner: 4, depth: 1.5)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(NeuBar(fill: paletteWatch.panel))
            .contentShape(Rectangle())
            .chainUnitGrip(grip)
            // The face itself, as big as the bay, edge to edge (no padding, no outline). Only
            // the face is a plug-in face: the bar, its switches and Dry/Wet are shell controls.
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Rectangle().fill(Hardware.Face.strip))
                .pluginFace()
            DryWetSlider(
                value: Binding(get: { dryWet.value }, set: { session.setDryWet(instance: slot.instanceID, $0) }),
                onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Dry/Wet") }
            )
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Flush with its neighbours like rack units: a plain panel, no border, no selection outline.
        .background(Rectangle().fill(paletteWatch.panel))
        .opacity(slot.bypassed ? 0.75 : 1)
    }

    /// The module's name with ⌄: a tap opens the module menu (as on the standalone 500 RACK):
    /// Search All Modules…, then DANGER AUDIO and the category folders. A pick swaps this unit's
    /// module in place (Session.replaceModule): the other units stay put, IN and Dry / Wet stay.
    private var moduleMenu: some View {
        let current: String? = slot.source.internalTypeID
        return Menu {
            if let onSearchModules {
                Button(action: onSearchModules) { Label("Search All Modules…", systemImage: "magnifyingglass") }
                Divider()
            }
            ForEach(Series500Entry.menuFolders, id: \.key) { folder in
                Menu {
                    ForEach(folder.items, id: \.typeID) { entry in
                        if entry.typeID == current {
                            Button {} label: { Label(entry.displayName, systemImage: "checkmark") }
                        } else {
                            Button(entry.displayName) { onPickModule(.internalModule(typeID: entry.typeID)) }
                        }
                    }
                } label: { Label(folder.key, systemImage: "folder") }
            }
        } label: {
            HStack(spacing: 3) {
                Text(slot.displayName).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(paletteWatch.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Replace \(slot.displayName)")
    }
}

// MARK: - The generic face for an AUv3 (its own UI opens in a window)

struct AUv3Face: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let instanceID: UUID
    let component: AUv3Component
    let kind: PluginKind
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    var body: some View {
        let unit = session.engine.unit(for: instanceID)
        VStack(spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    EngravedLabel(text: component.manufacturerName.uppercased(), size: 8, color: Hardware.Face.textSecondary)
                    EngravedLabel(text: "AUv3 · \(component.fourCharCodes)", size: 7, color: Hardware.Face.textSecondary)
                    if kind == .audioEffect, let unit, unit.state == .ready {
                        EngravedLabel(text: "LATENCY \(unit.latencySamples) SAMPLES (COMPENSATED)", size: 7, color: Hardware.Face.textSecondary)
                    }
                }
                Spacer()
                PluginStateBadge(unit: unit)
            }
            if kind != .midiEffect {
                ModuleLevelLamp(meter: clock.meter(module: instanceID))
            }
            Spacer(minLength: 0)
            HardwareKey(title: "OPEN PLUG-IN UI", icon: "macwindow", height: 26) { session.openPluginWindow(instanceID) }
                .disabled(unit?.state != .ready)
                .opacity(unit?.state == .ready ? 1 : 0.5)
        }
    }
}

/// The rack-slot face of a built-in stock plug-in: its full face opens in the plug-in window.
struct StockFace: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let instanceID: UUID
    let descriptor: StockDescriptor
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    EngravedLabel(text: "DANGER AUDIO · BUILT IN", size: 8, color: Hardware.amber)
                    EngravedLabel(text: descriptor.subtitle.uppercased(), size: 7, color: Hardware.Face.textSecondary)
                }
                Spacer()
            }
            ModuleLevelLamp(meter: clock.meter(module: instanceID))
            Spacer(minLength: 0)
            HardwareKey(title: "OPEN \(descriptor.displayName)", icon: "macwindow", height: 26) { session.openPluginWindow(instanceID) }
        }
        // The whole card opens the plug-in's window, not only the key.
        .contentShape(Rectangle())
        .onTapGesture { session.openPluginWindow(instanceID) }
    }
}

/// LOADING / READY / MISSING / FAILED, from the unit's real state.
struct PluginStateBadge: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let unit: AUv3Unit?
    var body: some View {
        let label = unit?.state.label ?? "—"
        let color: Color = {
            switch unit?.state {
            case .ready: return Hardware.ledGreen
            case .loading, .none: return Hardware.amber
            case .missing, .failed: return Hardware.ledRed
            }
        }()
        Text(label).font(Hardware.label(8)).kerning(1)
            .foregroundStyle(color)
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.Face.glass).overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(color.opacity(0.5))))
    }
}

// MARK: - TRIM face

struct TrimFaceView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let instanceID: UUID
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    var body: some View {
        let d = TrimProcessor.descriptor
        let meter = clock.meter(module: instanceID)
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                ModuleLevelLamp(meter: meter)
                VStack(spacing: 6) {
                    HStack(spacing: 14) {
                        knob(d, TrimProcessor.P.input, cap: Hardware.capBlack, size: 40)
                        knob(d, TrimProcessor.P.output, cap: Hardware.capBlack, size: 40)
                    }
                    knob(d, TrimProcessor.P.pan, cap: Hardware.capRed, size: 30)
                }
            }
            HStack(spacing: 4) {
                toggle(d, TrimProcessor.P.mono, title: "MONO")
                toggle(d, TrimProcessor.P.swap, title: "SWAP")
                toggle(d, TrimProcessor.P.phaseL, title: "Ø L")
                toggle(d, TrimProcessor.P.phaseR, title: "Ø R")
            }
        }
    }

    private func knob(_ d: ProcessorDescriptor, _ id: ParameterID, cap: Color, size: CGFloat) -> some View {
        let spec = d.spec(id)!
        let live = session.live(instance: instanceID, parameter: id)
        return ParameterKnob(live: live, spec: spec, cap: cap, size: size,
                             set: { session.setParameter(instance: instanceID, id, value: $0) },
                             begin: { session.beginGesture() }, end: { session.endGesture(label: spec.label) })
    }

    private func toggle(_ d: ProcessorDescriptor, _ id: ParameterID, title: String) -> some View {
        let live = session.live(instance: instanceID, parameter: id)
        return ParameterToggle(live: live, title: title) { on in
            session.beginGesture()
            session.setParameter(instance: instanceID, id, value: on ? 1 : 0)
            session.endGesture(label: title)
        }
    }
}

/// A knob that watches one `ParameterLive`.
struct ParameterKnob: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var live: ParameterLive
    let spec: ParameterSpec
    let cap: Color
    let size: CGFloat
    let set: (Double) -> Void
    let begin: () -> Void
    let end: () -> Void
    /// True on a plug-in face (the rack's TRIM face, the 500-series module face): the machined
    /// knob, look unchanged. False in the app's own panels: the flat virtual knob.
    var machined = true

    var body: some View {
        if machined {
            MachinedKnob(value: Binding(get: { live.value }, set: set), spec: spec, cap: cap, diameter: size,
                         onBegin: begin, onEnd: end)
        } else {
            HardwareKnob(value: Binding(get: { live.value }, set: set), spec: spec, cap: cap, diameter: size,
                         onBegin: begin, onEnd: end)
        }
    }
}

struct ParameterToggle: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var live: ParameterLive
    let title: String
    let set: (Bool) -> Void
    var body: some View {
        SquareSwitch(title: title, isOn: live.value >= 0.5, onColor: Hardware.capAmber, width: 42, height: 20) {
            set(!(live.value >= 0.5))
        }
    }
}

/// Small output-level lamp column on a module face, driven by its `ModuleMeter`.
struct ModuleLevelLamp: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var meter: ModuleMeter
    private static let steps: [Double] = [0, -3, -6, -12, -18, -24, -36, -48]
    var body: some View {
        VStack(spacing: 2) {
            ForEach(ModuleLevelLamp.steps, id: \.self) { t in
                Rectangle()
                    .fill((t >= -3 ? Hardware.ledRed : (t >= -12 ? Hardware.ledYellow : Hardware.ledGreen)).opacity(meter.outputDecibels >= t ? 1 : 0.14))
                    .frame(width: 8, height: 7)
            }
            EngravedLabel(text: "OUT", size: 7)
        }
        .accessibilityElement()
        .accessibilityLabel("Module output")
        .accessibilityValue(String(format: "%.0f dB", meter.outputDecibels))
    }
}

// MARK: - Face size inside the rack drawer

private struct RackFaceSizeKey: EnvironmentKey { static let defaultValue = CGSize(width: 240, height: 600) }
extension EnvironmentValues {
    /// The bay every module face gets in the rack drawer (RackDrawerView.unitSize): the same
    /// for every unit, from the height of the dock or the floating window.
    var rackFaceSize: CGSize {
        get { self[RackFaceSizeKey.self] }
        set { self[RackFaceSizeKey.self] = newValue }
    }
}
