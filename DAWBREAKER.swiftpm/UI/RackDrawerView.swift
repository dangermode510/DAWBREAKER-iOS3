// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The per-track rack drawer
//
// Opens inside MIXER, under the console, for one track: "<NAME> / RACK", "n / 8 EFFECTS",
// chain preset, close. Eight slot cards (tap an empty one to browse, tap a loaded one to
// select it; drag a card's number to reorder), then the rack cavity showing up to four
// full-size module faces (bank 1-4 / 5-8). Closing the drawer changes nothing in the audio.

struct RackDrawerView: View {
    let channelID: UUID
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var browserSlot: Int? = nil
    @State private var showBrowser = false
    @State private var selectedSlot: Int? = nil
    @State private var dragFrom: Int? = nil
    @State private var dragTo: Int? = nil
    @State private var showChainMenu = false
    @State private var chainNameEntry = ""
    @State private var showChainSave = false
    @State private var fullMessage: String? = nil

    private var track: Track? { session.project.track(channelID) }

    var body: some View {
        let _ = session.structureVersion
        VStack(spacing: 8) {
            header
            slotRow
            cavity
            HStack {
                Text("Each track keeps its own chain").font(.system(size: 10)).foregroundStyle(Hardware.dim)
                Spacer()
                if let m = fullMessage {
                    Text(m).font(Hardware.label(9)).foregroundStyle(Hardware.amber)
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 10)
        .background(Hardware.surround)
        .overlay(alignment: .top) { Rectangle().fill(Hardware.seam).frame(height: 2) }
        .sheet(isPresented: $showBrowser) {
            EffectBrowserView { typeID in
                let error = session.loadEffect(typeID: typeID, channelID: channelID, into: browserSlot)
                if error == .full {
                    fullMessage = "RACK FULL — REPLACE OR REMOVE A MODULE"
                } else {
                    fullMessage = nil
                    if let i = browserSlot { selectedSlot = i; session.rackBank = i / 4 }
                }
                showBrowser = false
            }
        }
        .alert("Save chain as", isPresented: $showChainSave) {
            TextField("Name", text: $chainNameEntry)
            Button("Save") { session.saveChain(channelID: channelID, name: chainNameEntry.uppercased()) }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear { clock.wake() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
            Text("\(track?.name ?? "") / RACK")
                .font(.system(size: 18, weight: .bold, design: .monospaced))
                .foregroundStyle(Hardware.cream)
                .kerning(1.5)
            Spacer()
            Text("\(track?.rack.loadedCount ?? 0) / \(Rack.slotCount) EFFECTS")
                .font(Hardware.label(11)).foregroundStyle(Hardware.cream).kerning(1)
            Spacer()
            SquareSwitch(title: "CHAIN BYPASS", isOn: track?.rack.chainBypassed ?? false, onColor: Hardware.capAmber, width: 100) {
                session.setChainBypass(channelID: channelID, !(track?.rack.chainBypassed ?? false))
            }
            EngravedLabel(text: "CHAIN PRESET", size: 9)
            Menu {
                Button("Save chain as…") { chainNameEntry = track?.rack.chainPresetName ?? ""; showChainSave = true }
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
                    Text(track?.rack.chainPresetName ?? "DEFAULT").font(Hardware.label(10)).foregroundStyle(Hardware.cream)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.dim)
                }
                .padding(.horizontal, 10).frame(width: 200, height: 26)
                .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.glass).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Hardware.bevel)))
            }
            Button { session.closeRack() } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Hardware.cream)
                    .frame(width: 32, height: 26)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.panelLight))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close rack")
        }
        .padding(.horizontal, 14)
    }

    // MARK: Slot overview

    @State private var rowWidth: CGFloat = 0

    private var slotRow: some View {
        HStack(spacing: 6) {
            ForEach(0..<Rack.slotCount, id: \.self) { i in
                slotCard(i)
            }
        }
        .padding(.horizontal, 12)
        .coordinateSpace(name: "slotRow")
        .background(GeometryReader { geo in
            Color.clear.preference(key: RowWidthKey.self, value: geo.size.width)
        })
        .onPreferenceChange(RowWidthKey.self) { rowWidth = $0 }
    }

    private func slotCard(_ i: Int) -> some View {
        let slot = track?.rack.slots.indices.contains(i) == true ? track?.rack.slots[i] : nil
        let isSelected = selectedSlot == i
        let isDropTarget = dragTo == i && dragFrom != nil && dragFrom != i
        return VStack(spacing: 4) {
            HStack {
                Text("\(i + 1)").font(Hardware.label(10)).foregroundStyle(Hardware.cream)
                Spacer()
                if let slot, slot.bypassed {
                    EngravedLabel(text: "BYP", size: 7, color: Hardware.amber)
                }
            }
            Spacer(minLength: 0)
            if let slot {
                Text(slot.displayName).font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(slot.bypassed ? Hardware.dim : Hardware.cream)
                EngravedLabel(text: slot.descriptor?.subtitle.uppercased() ?? "", size: 7, color: Hardware.dim)
            } else {
                Image(systemName: "plus.circle").font(.system(size: 22, weight: .light)).foregroundStyle(Hardware.cream.opacity(0.8))
                EngravedLabel(text: "EMPTY", size: 8, color: Hardware.dim)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .frame(height: 96)
        .background(
            PanelBackground(fill: isSelected ? Hardware.panelLight : Hardware.panel)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(isDropTarget ? Hardware.capAmber : (isSelected ? Hardware.capAmber.opacity(0.6) : .clear), lineWidth: 1.5))
        )
        .opacity(dragFrom == i ? 0.4 : 1)
        .contentShape(Rectangle())
        .onTapGesture {
            if slot == nil {
                browserSlot = i
                showBrowser = true
            } else {
                selectedSlot = i
                session.rackBank = i / 4
            }
        }
        .gesture(reorderDrag(from: i, enabled: slot != nil))
        .contextMenu {
            if slot != nil {
                Button("Replace…") { browserSlot = i; showBrowser = true }
                Button((slot?.bypassed ?? false) ? "Enable" : "Bypass") { session.setBypass(channelID: channelID, at: i, !(slot?.bypassed ?? false)) }
                Button("Reset to defaults") { if let s = slot { session.resetModule(instance: s.instanceID) } }
                Button("A/B compare") { if let s = slot { session.toggleAB(instance: s.instanceID) } }
                Divider()
                Button("Commit through this effect") {}.disabled(true)   // Milestone 4 (docs/STATUS.md)
                Divider()
                Button("Remove", role: .destructive) { session.removeEffect(channelID: channelID, at: i) }
            } else {
                Button("Add effect…") { browserSlot = i; showBrowser = true }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Slot \(i + 1), \(slot?.displayName ?? "empty")")
    }

    /// Drag a loaded card sideways over another slot to move it there.
    private func reorderDrag(from: Int, enabled: Bool) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .named("slotRow"))
            .onChanged { g in
                guard enabled else { return }
                if dragFrom == nil { dragFrom = from }
                // Cards share the row width evenly; work out which one is under the finger.
                let usable = max(rowWidth - 24, 1)
                let cardW = usable / CGFloat(Rack.slotCount)
                let x = g.location.x - 12
                dragTo = max(0, min(Rack.slotCount - 1, Int(x / cardW)))
            }
            .onEnded { _ in
                if let f = dragFrom, let t = dragTo, f != t {
                    session.moveEffect(channelID: channelID, from: f, to: t)
                    selectedSlot = t
                    session.rackBank = t / 4
                }
                dragFrom = nil
                dragTo = nil
            }
    }

    // MARK: Cavity with module faces

    private var cavity: some View {
        let rack = track?.rack ?? Rack()
        let bankStart = session.rackBank * 4
        let visible = (bankStart..<min(bankStart + 4, Rack.slotCount)).map { ($0, rack.slots[$0]) }
        return VStack(spacing: 6) {
            HStack {
                SquareSwitch(title: "1-4", isOn: session.rackBank == 0, onColor: Hardware.capAmber, width: 44) { session.rackBank = 0 }
                SquareSwitch(title: "5-8", isOn: session.rackBank == 1, onColor: Hardware.capAmber, width: 44) { session.rackBank = 1 }
                Spacer()
                if rack.isFull {
                    EngravedLabel(text: "8 OF 8 LOADED — REPLACE OR REMOVE TO CHANGE", size: 8, color: Hardware.amber)
                } else {
                    HardwareKey(title: "ADD EFFECT", icon: "plus", width: 150) {
                        browserSlot = nil
                        showBrowser = true
                    }
                }
            }
            .padding(.horizontal, 12)

            ZStack {
                // Rack rails
                RoundedRectangle(cornerRadius: 4).fill(Hardware.rail)
                HStack { rackRail; Spacer(); rackRail }
                HStack(alignment: .top, spacing: 8) {
                    ForEach(visible, id: \.0) { pair in
                        let index = pair.0
                        if let slot = pair.1 {
                            ModuleFaceView(channelID: channelID, slotIndex: index, slot: slot,
                                           isSelected: selectedSlot == index)
                                .onTapGesture { selectedSlot = index }
                        } else {
                            EmptyBay(number: index + 1) {
                                browserSlot = index
                                showBrowser = true
                            }
                        }
                    }
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 10)
            }
            .frame(height: 280)
            .padding(.horizontal, 12)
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
    let number: Int
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Spacer()
                Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).foregroundStyle(Hardware.dim)
                EngravedLabel(text: "SLOT \(number)", size: 8, color: Hardware.dim)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Hardware.bevel, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - One module face: shared frame + the module's own controls

struct ModuleFaceView: View {
    let channelID: UUID
    let slotIndex: Int
    let slot: RackSlot
    let isSelected: Bool
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    var body: some View {
        let dryWet = session.live(instance: slot.instanceID, parameter: ParameterLive.dryWetID)
        ModuleFrame(slot: slot, slotIndex: slotIndex, isSelected: isSelected, dryWet: dryWet,
                    onBypass: { session.setBypass(channelID: channelID, at: slotIndex, !slot.bypassed) },
                    onRemove: { session.removeEffect(channelID: channelID, at: slotIndex) },
                    onReset: { session.resetModule(instance: slot.instanceID) },
                    onAB: { session.toggleAB(instance: slot.instanceID) }) {
            switch slot.processorType {
            case TrimProcessor.descriptor.typeID:
                TrimFaceView(instanceID: slot.instanceID)
            default:
                Text("NO FACE FOR \(slot.processorType)").font(Hardware.label(9)).foregroundStyle(Hardware.amber)
            }
        }
    }
}

private struct ModuleFrame<Content: View>: View {
    let slot: RackSlot
    let slotIndex: Int
    let isSelected: Bool
    @ObservedObject var dryWet: ParameterLive
    let onBypass: () -> Void
    let onRemove: () -> Void
    let onReset: () -> Void
    let onAB: () -> Void
    @ViewBuilder let content: Content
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
                Text("\(slotIndex + 1)").font(Hardware.label(9)).foregroundStyle(Hardware.dim)
                Text(slot.displayName).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(Hardware.cream)
                Spacer()
                SquareSwitch(title: "IN", isOn: !slot.bypassed, onColor: Hardware.capGreen, width: 28, height: 18, action: onBypass)
                SquareSwitch(title: slot.alternateParameters == nil ? "A" : "A/B", isOn: slot.alternateParameters != nil, onColor: Hardware.capBlue, width: 30, height: 18, action: onAB)
                Menu {
                    Button("Reset to defaults", action: onReset)
                    Button("Commit through this effect") {}.disabled(true)
                    Divider()
                    Button("Remove", role: .destructive, action: onRemove)
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)).foregroundStyle(Hardware.cream)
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
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(isSelected ? Hardware.capAmber.opacity(0.7) : .clear, lineWidth: 1.5))
        )
        .opacity(slot.bypassed ? 0.75 : 1)
    }
}

// MARK: - TRIM face

struct TrimFaceView: View {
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
    @ObservedObject var live: ParameterLive
    let spec: ParameterSpec
    let cap: Color
    let size: CGFloat
    let set: (Double) -> Void
    let begin: () -> Void
    let end: () -> Void

    var body: some View {
        HardwareKnob(value: Binding(get: { live.value }, set: set), spec: spec, cap: cap, diameter: size,
                     onBegin: begin, onEnd: end)
    }
}

struct ParameterToggle: View {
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
    @ObservedObject var meter: ModuleMeter
    var body: some View {
        VStack(spacing: 2) {
            ForEach([0.0, -3, -6, -12, -18, -24, -36, -48].indices, id: \.self) { i in
                let t = [0.0, -3, -6, -12, -18, -24, -36, -48][i]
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
