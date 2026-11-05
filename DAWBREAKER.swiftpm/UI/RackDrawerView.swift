// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - The per-track rack drawer
//
// Docks in the Plug-ins window at the bottom (RootView), above the Mixer, for one track. Two sections, like a channel strip
// read top to bottom:
//   MIDI FX   (green slots)  — MIDI processors, above the instrument
//   INSTRUMENT               — one slot, between them (software-instrument tracks only)
//   AUDIO FX  (blue slots)   — the eight audio inserts, below the instrument
// The MIDI FX key on a strip opens the drawer on the green section with the instrument bar
// under it; the AUDIO FX key opens the blue section with the instrument bar above it. Eight
// slot cards, then the rack cavity showing up to four full-size faces (bank 1-4 / 5-8).
// Closing the drawer changes nothing in the audio.

struct RackDrawerView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var browserSlot: Int? = nil
    @State private var browserKind: PluginKind = .audioEffect
    @State private var showBrowser = false
    @State private var selectedSlot: Int? = nil
    @State private var dragFrom: Int? = nil
    @State private var dragTo: Int? = nil
    @State private var chainNameEntry = ""
    @State private var showChainSave = false
    @State private var fullMessage: String? = nil
    @State private var rowWidth: CGFloat = 0
    /// Hold a loaded card for a moment: every card wiggles and can be dragged to a new position.
    @State private var reordering = false
    @State private var dragX: CGFloat = 0
    @State private var wiggle = false

    private var track: Track? { session.project.track(channelID) }
    private var section: PluginKind { session.rackSection }
    private var isMidi: Bool { section == .midiEffect }
    private var sectionColor: Color { isMidi ? Hardware.capGreen : Hardware.capBlue }

    var body: some View {
        let _ = session.structureVersion
        // The slot-card row, the instrument bar and the SIGNAL FLOW / ADD EFFECT line are gone:
        // the faces themselves fill the drawer. Empty positions (+ SLOT n) add a module, ◀ ▶
        // over a face moves it, and the instrument is on the Plug-ins pane.
        VStack(spacing: 8) {
            header
            cavity
            HStack {
                Text(isMidi ? "MIDI FX run before the instrument. Each track keeps its own chain."
                            : "AUDIO FX run after the instrument or recording. Each track keeps its own chain.")
                    .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
                Spacer()
                if let m = fullMessage {
                    Text(m).font(Hardware.label(9)).foregroundStyle(Hardware.amber)
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 10)
        .background(Hardware.surround)
        .overlay(alignment: .top) { Rectangle().fill(sectionColor.opacity(0.8)).frame(height: 2) }
        .sheet(isPresented: $showBrowser) {
            EffectBrowserView(kind: browserKind, series500Only: browserKind == .audioEffect) { source in
                load(source)
                showBrowser = false
            }
            .environmentObject(session)
            .paletteScene()
        }
        .alert("Save chain as", isPresented: $showChainSave) {
            TextField("Name", text: $chainNameEntry)
            Button("Save") { session.saveChain(channelID: channelID, name: chainNameEntry.uppercased()) }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear { clock.wake() }
        .onChange(of: session.rackSection) { _ in selectedSlot = nil; session.rackBank = 0 }
    }

    private func load(_ source: PluginSource) {
        let error: Rack.RackError?
        switch browserKind {
        case .instrument:
            session.setInstrument(source, channelID: channelID)
            error = nil
        case .midiEffect:
            error = session.loadMidiEffect(source, channelID: channelID, into: browserSlot)
        case .audioEffect:
            error = session.loadEffect(source, channelID: channelID, into: browserSlot)
        }
        if error == .full {
            fullMessage = "\(browserKind.rawValue) FULL — REPLACE OR REMOVE A MODULE"
        } else if error == .wrongZone {
            fullMessage = "AUV3 EFFECTS GO IN QUICK TRACK › AUDIO FX (B) — THE EFX RACK HOLDS 500-SERIES FACES ONLY"
        } else if error == .unknownEffect {
            fullMessage = "\(source.displayName.uppercased()) IS NOT A \(browserKind.rawValue)"
        } else {
            fullMessage = nil
            if let i = browserSlot, browserKind != .instrument { selectedSlot = i; session.rackBank = i / 4 }
        }
    }

    private func openBrowser(kind: PluginKind, slot: Int?) {
        browserKind = kind
        browserSlot = slot
        showBrowser = true
    }

    // MARK: Header

    private var loadedCount: Int { isMidi ? (track?.midiRack.loadedCount ?? 0) : (track?.rack.loadedCount ?? 0) }

    private var header: some View {
        HStack(spacing: 14) {
            Text("\(track?.name ?? "") / \(section.rawValue)")
                .font(.system(size: 18, weight: .bold, design: .monospaced))
                .foregroundStyle(Hardware.textPrimary)
                .kerning(1.5)
            if track?.supportsInstrument == true {
                HStack(spacing: 4) {
                    SquareSwitch(title: "MIDI FX", isOn: isMidi, onColor: Hardware.capGreen, width: 70) { session.rackSection = .midiEffect }
                    SquareSwitch(title: "AUDIO FX", isOn: !isMidi, onColor: Hardware.capBlue, width: 78) { session.rackSection = .audioEffect }
                }
            }
            Spacer()
            Text("\(loadedCount) / 8 \(isMidi ? "MIDI FX" : "EFFECTS")")
                .font(Hardware.label(11)).foregroundStyle(Hardware.textPrimary).kerning(1)
            Spacer()
            if !isMidi {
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
                    .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.glass).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Hardware.bevel)))
                }
            }
            Button { session.closeRack() } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .heavy)).foregroundStyle(Hardware.textPrimary)
                    .frame(width: 52, height: 34)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.panelLight))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close rack")
        }
        .padding(.horizontal, 14)
    }

    // MARK: Instrument bar

    private var instrumentBar: some View {
        let inst = track?.instrument
        let unit = inst.flatMap { session.engine.unit(for: $0.instanceID) }
        return HStack(spacing: 12) {
            EngravedLabel(text: "INSTRUMENT", size: 9, color: Hardware.amber)
            if let inst {
                Text(inst.displayName).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                EngravedLabel(text: inst.source.companyName.uppercased(), size: 8, color: Hardware.textSecondary)
                if inst.source.isExternal { PluginStateBadge(unit: unit) } else { EngravedLabel(text: "BUILT IN", size: 8, color: Hardware.ledGreen) }
                InstrumentLamp(meter: clock.meter(module: inst.instanceID))
                Spacer()
                if inst.source.isExternal || inst.source.internalTypeID.flatMap({ StockCatalog.descriptor(for: $0) }) != nil {
                    HardwareKey(title: "OPEN UI", icon: "macwindow", height: 24) { session.openPluginWindow(inst.instanceID) }
                }
                HardwareKey(title: "REPLACE", height: 24) { openBrowser(kind: .instrument, slot: nil) }
                HardwareKey(title: "REMOVE", icon: "trash", height: 24) { session.setInstrument(nil, channelID: channelID) }
            } else {
                Text("No instrument. MIDI tracks sound through the instrument loaded here; audio tracks usually leave it empty.")
                    .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
                Spacer()
                HardwareKey(title: "ADD INSTRUMENT", icon: "plus", height: 24) { openBrowser(kind: .instrument, slot: nil) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(PanelBackground(fill: Hardware.panel).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Hardware.capAmber.opacity(0.35))))
        .padding(.horizontal, 12)
    }

    // MARK: Slot overview

    private var slotRow: some View {
        VStack(spacing: 4) {
        if reordering {
            HStack {
                Text("DRAG TO REORDER — SIGNAL FLOWS 1 → 8").font(Hardware.label(8)).foregroundStyle(Hardware.amber)
                Spacer()
                HardwareKey(title: "DONE", height: 22, tint: Hardware.accent) { withAnimation { reordering = false; wiggle = false } }
            }
            .padding(.horizontal, 12)
        }
        HStack(spacing: 6) {
            ForEach(0..<Rack.slotCount, id: \.self) { i in
                slotCard(i)
                    .rotationEffect(.degrees(reordering && summary(i) != nil && dragFrom != i ? (wiggle ? 1.6 : -1.6) : 0))
                    .animation(reordering ? .easeInOut(duration: 0.12).repeatForever(autoreverses: true).delay(Double(i) * 0.02) : .default, value: wiggle)
                    .offset(x: dragFrom == i ? dragX : 0)
                    .zIndex(dragFrom == i ? 1 : 0)
                    .scaleEffect(dragFrom == i ? 1.06 : 1)
                    .shadow(color: .black.opacity(dragFrom == i ? 0.6 : 0), radius: 8, y: 4)
            }
        }
        .padding(.horizontal, 12)
        .coordinateSpace(name: "slotRow")
        .background(GeometryReader { geo in
            Color.clear.preference(key: RowWidthKey.self, value: geo.size.width)
        })
        .onPreferenceChange(RowWidthKey.self) { rowWidth = $0 }
        }
    }

    /// What one slot holds, in either section, flattened for the cards.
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
        if isMidi {
            guard t.midiRack.slots.indices.contains(i), let s = t.midiRack.slots[i] else { return nil }
            return SlotSummary(instanceID: s.instanceID, name: s.displayName, company: s.source.companyName, bypassed: s.bypassed, isExternal: s.source.isExternal)
        }
        guard t.rack.slots.indices.contains(i), let s = t.rack.slots[i] else { return nil }
        return SlotSummary(instanceID: s.instanceID, name: s.displayName, company: s.source.companyName, bypassed: s.bypassed, isExternal: s.source.isExternal, isStock: s.isStock)
    }

    private func slotCard(_ i: Int) -> some View {
        let slot = summary(i)
        let isSelected = selectedSlot == i
        let isDropTarget = dragTo == i && dragFrom != nil && dragFrom != i
        return VStack(spacing: 4) {
            HStack {
                Text("\(i + 1)").font(Hardware.label(10)).foregroundStyle(sectionColor)
                Spacer()
                if let slot, slot.bypassed {
                    EngravedLabel(text: "BYP", size: 7, color: Hardware.amber)
                }
            }
            Spacer(minLength: 0)
            if let slot {
                Text(slot.name).font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(slot.bypassed ? Hardware.textSecondary : Hardware.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                EngravedLabel(text: slot.company.uppercased(), size: 7, color: Hardware.textSecondary)
            } else {
                Image(systemName: "plus.circle").font(.system(size: 22, weight: .light)).foregroundStyle(Hardware.textPrimary.opacity(0.8))
                EngravedLabel(text: "EMPTY", size: 8, color: Hardware.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .frame(height: 96)
        .background(
            PanelBackground(fill: isSelected ? Hardware.panelLight : Hardware.panel)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(
                    isDropTarget ? Hardware.accent : (isSelected ? sectionColor.opacity(0.9) : sectionColor.opacity(0.25)), lineWidth: 1.5))
        )
        .opacity(dragFrom == i ? 0.92 : 1)
        .contentShape(Rectangle())
        .onTapGesture {
            if reordering { return }
            if let slot {
                selectedSlot = i
                // A plug-in with its own window (an AUv3, PRISM EQ, Red Clip, Console E) opens
                // it, as tapping a plug-in does in Logic.
                if slot.isExternal || slot.isStock { session.openPluginWindow(slot.instanceID) }
            } else {
                openBrowser(kind: section, slot: i)
            }
        }
        // Hold a loaded card to start reordering; then drag any card straight away.
        .onLongPressGesture(minimumDuration: 0.35) {
            guard slot != nil, !reordering else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            withAnimation { reordering = true; wiggle = true }
        }
        .highPriorityGesture(reorderDrag(from: i), including: reordering && slot != nil ? .all : .subviews)
        .overlay(alignment: .topTrailing) {
            // Empty bays show ⋯ too while a plug-in of this kind is copied (Paste).
            if (slot != nil || session.canPaste(isMidi ? .midiEffect : .audioEffect)) && !reordering {
                Menu { slotMenu(i, slot) } label: {
                    Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)).foregroundStyle(Hardware.textPrimary).frame(width: 30, height: 24)
                }
            }
        }
    }

    /// The card's menu (the ⋯ button; long-press is reserved for reordering).
    @ViewBuilder private func slotMenu(_ i: Int, _ slot: SlotSummary?) -> some View {
        Group {
            if let slot {
                Button("Copy") {
                    if isMidi { session.copyMidiEffect(channelID: channelID, at: i) }
                    else { session.copyAudioEffect(channelID: channelID, at: i) }
                }
                pasteButton(i)
                Button("Replace…") { openBrowser(kind: section, slot: i) }
                if i > 0 { Button("Move left") { move(from: i, to: neighbour(of: i, step: -1) ?? i - 1) } }
                if i < Rack.slotCount - 1 { Button("Move right") { move(from: i, to: neighbour(of: i, step: 1) ?? i + 1) } }
                Button(slot.bypassed ? "Enable" : "Bypass") {
                    if isMidi { session.setMidiBypass(channelID: channelID, at: i, !slot.bypassed) }
                    else { session.setBypass(channelID: channelID, at: i, !slot.bypassed) }
                }
                if slot.isExternal || slot.isStock {
                    Button("Open plug-in window") { session.openPluginWindow(slot.instanceID) }
                }
                if !isMidi {
                    Button("Reset to defaults") { session.resetModule(instance: slot.instanceID) }
                    Button("A/B compare") { session.toggleAB(instance: slot.instanceID) }
                    Divider()
                    Button("Commit through this effect") {}.disabled(true)   // Milestone 4 (docs/STATUS.md)
                }
                Divider()
                Button("Remove", role: .destructive) {
                    if isMidi { session.removeMidiEffect(channelID: channelID, at: i) }
                    else { session.removeEffect(channelID: channelID, at: i) }
                }
            } else {
                Button("Add…") { openBrowser(kind: section, slot: i) }
                pasteButton(i)
            }
            Divider()
            Button("Reorder…") { withAnimation { reordering = true; wiggle = true } }
        }
    }

    /// Paste a copied plug-in here: MIDI FX only into MIDI FX, Audio FX only into Audio FX.
    @ViewBuilder private func pasteButton(_ i: Int) -> some View {
        let kind: PluginKind = isMidi ? .midiEffect : .audioEffect
        Button(session.canPaste(kind) ? "Paste \(session.fxClipboard?.displayName ?? "")" : "Paste") {
            if isMidi { _ = session.pasteMidiEffect(channelID: channelID, at: i) }
            else { _ = session.pasteAudioEffect(channelID: channelID, at: i) }
        }
        .disabled(!session.canPaste(kind))
    }

    /// While reordering: drag a card over another slot and let go to move it there (⌥: copy it there).
    private func reorderDrag(from: Int) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("slotRow"))
            .onChanged { g in
                if dragFrom == nil { dragFrom = from }
                dragX = g.translation.width
                // Cards share the row width evenly; work out which one is under the finger.
                let usable = max(rowWidth - 24, 1)
                let cardW = usable / CGFloat(Rack.slotCount)
                dragTo = max(0, min(Rack.slotCount - 1, Int((g.location.x - 12) / cardW)))
            }
            .onEnded { _ in
                if let f = dragFrom, let t = dragTo, f != t { if session.optionHeld { copy(from: f, to: t) } else { move(from: f, to: t) } }
                withAnimation(.spring(response: 0.25)) { dragFrom = nil; dragTo = nil; dragX = 0 }
            }
    }

    /// Drag a bay by its bar while reordering; bays have their own widths, so the drop target
    /// is the bay whose span is under the finger.
    private func bayDrag(from: Int, height h: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("bayRow"))
            .onChanged { g in
                if dragFrom == nil { dragFrom = from }
                dragX = g.translation.width
                var x: CGFloat = 12
                var target = Rack.slotCount - 1
                for i in 0..<Rack.slotCount {
                    let w = faceWidth(at: i, height: h)
                    if g.location.x < x + w + 5 { target = i; break }
                    x += w + 10
                }
                dragTo = target
            }
            .onEnded { _ in
                if let f = dragFrom, let t = dragTo, f != t { if session.optionHeld { copy(from: f, to: t) } else { move(from: f, to: t) } }
                withAnimation(.spring(response: 0.25)) { dragFrom = nil; dragTo = nil; dragX = 0 }
            }
    }

    /// One move, from the drag, the ◀ ▶ keys over each face, or the card menu.
    private func move(from f: Int, to t: Int) {
        guard f != t, (0..<Rack.slotCount).contains(t) else { return }
        if isMidi { session.moveMidiEffect(channelID: channelID, from: f, to: t) }
        else { session.moveEffect(channelID: channelID, from: f, to: t) }
        selectedSlot = t
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// ⌥-drag: a copy of the plug-in (its settings and state) lands on slot `t`; the original stays.
    private func copy(from f: Int, to t: Int) {
        guard f != t, (0..<Rack.slotCount).contains(t) else { return }
        session.copyEffectSlot(channelID: channelID, from: f, to: t, midi: isMidi)
        selectedSlot = t
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// Next loaded slot to the left / right (empty slots are skipped over).
    private func neighbour(of i: Int, step: Int) -> Int? {
        var j = i + step
        while (0..<Rack.slotCount).contains(j) {
            if summary(j) != nil { return j }
            j += step
        }
        return nil
    }

    // MARK: Cavity with module faces

    /// Every position 1-8 side by side at full size, scrolling sideways. Faces are drawn at one
    /// fixed height and keep their own proportions: resizing the rack window or the dock never
    /// stretches or shrinks them (Tyrone, 2026-11-04: "Resizing should reveal more rack space or
    /// allow scrolling—never stretch the plug-in faces"). Wider shows more positions; shorter
    /// than a face, the bay scrolls up / down too (one way at a time).
    static let faceHeight: CGFloat = 320

    private var cavity: some View {
        GeometryReader { geo in
            let h = Self.faceHeight
            ScrollViewReader { proxy in
                ScrollView([.horizontal, .vertical], showsIndicators: true) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(0..<Rack.slotCount, id: \.self) { index in
                            VStack(spacing: 4) {
                                moveBar(index)
                                    // Hold the bar over a loaded face: every face wiggles and
                                    // can be dragged to a new place in the chain.
                                    .contentShape(Rectangle())
                                    .onLongPressGesture(minimumDuration: 0.35) {
                                        guard summary(index) != nil, !reordering else { return }
                                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                        withAnimation { reordering = true; wiggle = true }
                                    }
                                    .highPriorityGesture(bayDrag(from: index, height: h), including: reordering && summary(index) != nil ? .all : .subviews)
                                face(at: index)
                                    .environment(\.rackFaceHeight, h)
                                    .frame(width: faceWidth(at: index, height: h), height: h + 96)
                                    .allowsHitTesting(!reordering)
                            }
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Hardware.accent, lineWidth: dragTo == index && dragFrom != nil && dragFrom != index ? 2 : 0))
                            .rotationEffect(.degrees(reordering && summary(index) != nil && dragFrom != index ? (wiggle ? 0.6 : -0.6) : 0))
                            .animation(reordering ? .easeInOut(duration: 0.12).repeatForever(autoreverses: true).delay(Double(index) * 0.02) : .default, value: wiggle)
                            .offset(x: dragFrom == index ? dragX : 0)
                            .zIndex(dragFrom == index ? 1 : 0)
                            .shadow(color: .black.opacity(dragFrom == index ? 0.6 : 0), radius: 10, y: 4)
                            .id(index)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .coordinateSpace(name: "bayRow")
                    .frame(minHeight: geo.size.height, alignment: .top)
                    .scrollLockedToOneAxis()
                }
                .scrollDisabled(dragFrom != nil)
                .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.rail))
                .overlay(alignment: .topTrailing) {
                    if reordering {
                        HStack(spacing: 8) {
                            Text("DRAG A FACE BY ITS BAR — SIGNAL FLOWS LEFT → RIGHT").font(Hardware.label(8)).foregroundStyle(Hardware.amber)
                            HardwareKey(title: "DONE", height: 24, tint: Hardware.accent) { withAnimation { reordering = false; wiggle = false } }
                        }
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.75)))
                        .padding(6)
                    }
                }
                .onChange(of: selectedSlot) { s in
                    if let s { withAnimation { proxy.scrollTo(s, anchor: .leading) } }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .padding(.horizontal, 12)
    }

    /// ◀ n ▶ over each loaded face: one tap moves the module one place along the chain.
    @ViewBuilder private func moveBar(_ i: Int) -> some View {
        if summary(i) != nil {
            HStack(spacing: 6) {
                Button { if let j = neighbour(of: i, step: -1) ?? (i > 0 ? i - 1 : nil) { move(from: i, to: j) } } label: {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold)).frame(width: 30, height: 20)
                        .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.capBlack))
                }.buttonStyle(.plain).disabled(i == 0)
                Text("\(i + 1)").font(Hardware.label(10)).foregroundStyle(sectionColor)
                Button { if let j = neighbour(of: i, step: 1) ?? (i < Rack.slotCount - 1 ? i + 1 : nil) { move(from: i, to: j) } } label: {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).frame(width: 30, height: 20)
                        .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.capBlack))
                }.buttonStyle(.plain).disabled(i == Rack.slotCount - 1)
            }
            .foregroundStyle(Hardware.textPrimary)
            .frame(height: 22)
        } else {
            Color.clear.frame(height: 22)
        }
    }

    /// Natural width of the face in slot `index` at the drawer's face height.
    /// An empty slot's width. The mixer's channel strips use the same width (user's call),
    /// so a strip lines up with a slot.
    static let emptySlotWidth: CGFloat = 120

    private func faceWidth(at index: Int, height h: CGFloat) -> CGFloat {
        if isMidi {
            guard summary(index) != nil else { return Self.emptySlotWidth }
            if let t = track, t.midiRack.slots.indices.contains(index), let m = t.midiRack.slots[index], let id = m.source.internalTypeID,
               let l = ApprovedFaces.layout(for: id) { return l.size.width * h / l.size.height + 24 }
            return 380
        }
        guard let t = track, t.rack.slots.indices.contains(index), let slot = t.rack.slots[index] else { return Self.emptySlotWidth }
        switch slot.source {
        case .internalModule(let id):
            if id == TrimProcessor.descriptor.typeID && ApprovedFaces.layout(for: id) == nil { return 320 }
            // Drawn `zoom` × bigger than fitting the bay's height (they scroll up/down inside it).
            if id == RedClipStock.descriptor.typeID { return RedClipPanelFace.size.width * h / RedClipPanelFace.size.height * RedClipPanelFace.zoom + 24 }
            if id == ConsoleEStock.descriptor.typeID { return ConsoleEPanelFace.size.width * h / ConsoleEPanelFace.size.height * ConsoleEPanelFace.zoom + 24 }
            if StockCatalog.descriptor(for: id) != nil { return max(560, h * 1.35) }
            if let l = ApprovedFaces.layout(for: id) { return l.size.width * h / l.size.height + 24 }
            return 470
        case .auv3:
            return 460
        }
    }

    @ViewBuilder
    private func face(at index: Int) -> some View {
        if isMidi {
            if let t = track, t.midiRack.slots.indices.contains(index), let m = t.midiRack.slots[index] {
                MidiModuleFace(channelID: channelID, slotIndex: index, slot: m, isSelected: selectedSlot == index)
                    .onTapGesture { selectedSlot = index }
            } else {
                EmptyBay(number: index + 1, color: sectionColor) { openBrowser(kind: .midiEffect, slot: index) }
            }
        } else {
            if let t = track, t.rack.slots.indices.contains(index), let slot = t.rack.slots[index] {
                ModuleFaceView(channelID: channelID, slotIndex: index, slot: slot, isSelected: selectedSlot == index)
                    .onTapGesture { selectedSlot = index }
            } else {
                EmptyBay(number: index + 1, color: sectionColor) { openBrowser(kind: .audioEffect, slot: index) }
            }
        }
    }

    private var rackRail: some View {
        VStack {
            ForEach(0..<6, id: \.self) { _ in
                Circle().fill(Hardware.panelLight).frame(width: 7, height: 7)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                Spacer()
            }
        }
        .padding(.vertical, 10)
        .frame(width: 18)
        .background(Rectangle().fill(Hardware.panel))
    }
}

private struct RowWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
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
            .background(
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(color.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            )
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
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    @Environment(\.rackFaceHeight) private var rackFaceHeight

    var body: some View {
        let dryWet = session.live(instance: slot.instanceID, parameter: ParameterLive.dryWetID)
        ModuleFrame(slot: slot, slotIndex: slotIndex, isSelected: isSelected, dryWet: dryWet,
                    onBypass: { session.setBypass(channelID: channelID, at: slotIndex, !slot.bypassed) },
                    onRemove: { session.removeEffect(channelID: channelID, at: slotIndex) },
                    onReset: { session.resetModule(instance: slot.instanceID) },
                    onAB: { session.toggleAB(instance: slot.instanceID) }) {
            switch slot.source {
            case .internalModule(let typeID) where typeID == TrimProcessor.descriptor.typeID && ApprovedFaces.layout(for: typeID) == nil:
                TrimFaceView(instanceID: slot.instanceID)
            case .internalModule(let typeID) where typeID == ConsoleEStock.descriptor.typeID:
                // Console E's panel sits in the rack like the 500-series faces.
                if let ce = session.engine.stockInstance(for: slot.instanceID) as? ConsoleEInstance {
                    ConsoleEPanelFace(model: ce.model, meters: ce.processor.meters)
                } else {
                    StockFace(instanceID: slot.instanceID, descriptor: ConsoleEStock.descriptor)
                }
            case .internalModule(let typeID) where typeID == RedClipStock.descriptor.typeID:
                // Red Clip's panel sits in the rack like the 500-series faces.
                if let rc = session.engine.stockInstance(for: slot.instanceID) as? RedClipInstance {
                    RedClipPanelFace(face: rc.face, params: rc.face.params)
                } else {
                    StockFace(instanceID: slot.instanceID, descriptor: RedClipStock.descriptor)
                }
            case .internalModule(let typeID) where StockCatalog.descriptor(for: typeID) != nil:
                StockFace(instanceID: slot.instanceID, descriptor: StockCatalog.descriptor(for: typeID)!)
            case .internalModule(let typeID) where EffectCatalog.descriptor(for: typeID) != nil:
                ModuleFace500(instanceID: slot.instanceID, descriptor: EffectCatalog.descriptor(for: typeID)!, approvedHeight: rackFaceHeight)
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
    let onBypass: () -> Void
    let onRemove: () -> Void
    let onReset: () -> Void
    let onAB: () -> Void
    let content: Content
    @EnvironmentObject var session: Session

    init(slot: RackSlot, slotIndex: Int, isSelected: Bool, dryWet: ParameterLive,
         onBypass: @escaping () -> Void, onRemove: @escaping () -> Void, onReset: @escaping () -> Void,
         onAB: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.slot = slot
        self.slotIndex = slotIndex
        self.isSelected = isSelected
        self.dryWet = dryWet
        self.onBypass = onBypass
        self.onRemove = onRemove
        self.onReset = onReset
        self.onAB = onAB
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text("\(slotIndex + 1)").font(Hardware.label(9)).foregroundStyle(Hardware.capBlue)
                Text(slot.displayName).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Spacer()
                SquareSwitch(title: "IN", isOn: !slot.bypassed, onColor: Hardware.capGreen, width: 28, height: 18, action: onBypass)
                if !slot.source.isExternal {
                    SquareSwitch(title: slot.alternateParameters == nil ? "A" : "A/B", isOn: slot.alternateParameters != nil, onColor: Hardware.capBlue, width: 30, height: 18, action: onAB)
                }
                Menu {
                    if !slot.source.isExternal { Button("Reset to defaults", action: onReset) }
                    Button("Commit through this effect") {}.disabled(true)
                    Divider()
                    Button("Remove", role: .destructive, action: onRemove)
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                        .frame(width: 22, height: 18)
                        .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.capBlack))
                }
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            DryWetSlider(
                value: Binding(get: { dryWet.value }, set: { session.setDryWet(instance: slot.instanceID, $0) }),
                onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Dry/Wet") }
            )
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            PanelBackground(fill: Hardware.strip)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(isSelected ? Hardware.capBlue.opacity(0.8) : .clear, lineWidth: 1.5))
        )
        .opacity(slot.bypassed ? 0.75 : 1)
    }
}

// MARK: - A MIDI FX face (green)

struct MidiModuleFace: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let slotIndex: Int
    let slot: MidiSlot
    let isSelected: Bool
    @EnvironmentObject var session: Session

    @Environment(\.rackFaceHeight) private var rackFaceHeight

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text("\(slotIndex + 1)").font(Hardware.label(9)).foregroundStyle(Hardware.capGreen)
                Text(slot.displayName).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Spacer()
                SquareSwitch(title: "IN", isOn: !slot.bypassed, onColor: Hardware.capGreen, width: 28, height: 18) {
                    session.setMidiBypass(channelID: channelID, at: slotIndex, !slot.bypassed)
                }
                Menu {
                    Button("Remove", role: .destructive) { session.removeMidiEffect(channelID: channelID, at: slotIndex) }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                        .frame(width: 22, height: 18)
                        .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.capBlack))
                }
            }
            if let component = slot.source.auv3Component {
                AUv3Face(instanceID: slot.instanceID, component: component, kind: .midiEffect)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if slot.source.internalTypeID == StepSequencerModule.typeID {
                // The Step Sequencer has no knobs: its face is the step grid, in the Editor pane.
                VStack(spacing: 8) {
                    Text("Steps are notes in this track's clip.").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                        .multilineTextAlignment(.center)
                    Button { session.openStepSequencer(channelID) } label: {
                        Text("OPEN STEP SEQUENCER").font(Hardware.label(10)).foregroundStyle(Hardware.accentInk)
                            .padding(.horizontal, 12).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.accent))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let d = slot.midiDescriptor {
                ModuleFace500(instanceID: slot.instanceID, midi: d, approvedHeight: rackFaceHeight)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("NO FACE FOR THIS MIDI FX").font(Hardware.label(9)).foregroundStyle(Hardware.amber)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            PanelBackground(fill: Hardware.strip)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(isSelected ? Hardware.capGreen.opacity(0.8) : .clear, lineWidth: 1.5))
        )
        .opacity(slot.bypassed ? 0.75 : 1)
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
                    EngravedLabel(text: component.manufacturerName.uppercased(), size: 8, color: Hardware.textSecondary)
                    EngravedLabel(text: "AUv3 · \(component.fourCharCodes)", size: 7, color: Hardware.textSecondary)
                    if kind == .audioEffect, let unit, unit.state == .ready {
                        EngravedLabel(text: "LATENCY \(unit.latencySamples) SAMPLES (COMPENSATED)", size: 7, color: Hardware.textSecondary)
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
                    EngravedLabel(text: descriptor.subtitle.uppercased(), size: 7, color: Hardware.textSecondary)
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
            .background(RoundedRectangle(cornerRadius: 2).fill(Hardware.glass).overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(color.opacity(0.5))))
    }
}

/// A small activity lamp for the instrument, driven by its measured output peak.
struct InstrumentLamp: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var meter: ModuleMeter
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(meter.outputDecibels > -60 ? Hardware.ledGreen : Hardware.ledGreen.opacity(0.15)).frame(width: 8, height: 8)
            EngravedLabel(text: meter.outputDecibels > -89 ? String(format: "%.0f dB", meter.outputDecibels) : "SILENT", size: 7, color: Hardware.textSecondary)
        }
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

// MARK: - Face height inside the rack drawer

private struct RackFaceHeightKey: EnvironmentKey { static let defaultValue: CGFloat = 420 }
extension EnvironmentValues {
    /// How tall a module face is drawn in the rack drawer: one fixed height
    /// (RackDrawerView.faceHeight), whatever size the dock or the floating window is.
    var rackFaceHeight: CGFloat {
        get { self[RackFaceHeightKey.self] }
        set { self[RackFaceHeightKey.self] = newValue }
    }
}
