// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
import SwiftUI
import UniformTypeIdentifiers

/// The same approved module faces, with a separate state and signal chain per rack.
struct Series500InsertFace: View {
    @ObservedObject var instance: Series500InsertInstance
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var pick: Int?
    @State private var showBrowser = false

    private var parent: (channel: UUID, index: Int, slot: RackSlot)? {
        guard let id = instance.ownerID else { return nil }
        for t in session.project.allChannels {
            if let f = t.rack.slot(withInstance: id) { return (t.id, f.index, f.slot) }
        }
        return nil
    }

    var body: some View {
        let _ = instance.revision
        let _ = session.structureVersion
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Text("500 RACK").font(Hardware.label(15)).foregroundStyle(Hardware.textPrimary)
                Spacer(minLength: 4)
                Text("\(instance.state.bays.compactMap { $0 }.count) / 8").font(Hardware.label(10))
                if let parent {
                    SquareSwitch(title: "RACK ON", isOn: !parent.slot.bypassed, onColor: Hardware.capAmber, width: 90) {
                        session.setBypass(channelID: parent.channel, at: parent.index, !parent.slot.bypassed)
                    }
                }
                chainMenu
                if let id = instance.ownerID {
                    PluginPresetKey(instanceID: id) {
                        Image(systemName: "slider.horizontal.3").foregroundStyle(Hardware.textPrimary)
                    }
                }
            }.padding(.horizontal, 12).frame(height: 42)
            GeometryReader { g in
                let h = max(180, g.size.height - 65)
                let w = max(118, h * 0.385)
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(0..<Series500InsertState.bayCount, id: \.self) { i in
                            bay(i, height: h, width: w).frame(width: w, height: h + 56)
                        }
                    }.padding(.horizontal, 8)
                }
            }
        }
        .padding(.vertical, 6)
        .background(Hardware.workspace)
        .sheet(isPresented: $showBrowser) {
            EffectBrowserView(kind: .audioEffect, series500Only: true) { source in
                if let i = pick { modify("Load \(source.displayName)") { $0.load(source, at: i) } }
                showBrowser = false
            }
            .sessionScene(session)
            .paletteScene()
        }
        .onAppear { clock.wake() }
    }

    private func modify(_ label: String, _ body: (inout Series500InsertState) -> Void) {
        guard let p = parent, !session.frozenRefuses(instance: p.slot.instanceID) else { return }
        session.edit(label) { project in
            project.update(p.channel) { t in
                guard let i = t.rack.slot(withInstance: p.slot.instanceID)?.index else { return }
                var next = instance.state
                body(&next)
                t.rack.slots[i]?.auState = next.encoded()
            }
        }
    }

    private var chainMenu: some View {
        Menu {
            ForEach(FactoryChains.folders.filter { $0 != "VOCALS" }, id: \.self) { folder in
                Menu(folder) {
                    ForEach(FactoryChains.chains(in: folder).filter { $0.id != "voice.over" }) { chain in
                        Button(chain.name) { recall(chain.preset) }
                    }
                }
            }
            ForEach(session.store.listChains(), id: \.name) { chain in
                Button(chain.name) { recall(chain) }
            }
            Divider()
            Button("Clear rack", role: .destructive) { modify("Clear 500 RACK") { $0 = Series500InsertState() } }
        } label: {
            HStack(spacing: 4) {
                Text(instance.state.name).font(Hardware.label(10)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9))
            }.foregroundStyle(Hardware.textPrimary)
        }
    }

    private func recall(_ chain: ChainPreset) {
        modify("Recall \(chain.name)") { state in
            var next = Series500InsertState()
            next.name = chain.name
            for (i, old) in chain.slots.prefix(8).enumerated() {
                if var s = old { s.instanceID = UUID(); next.bays[i] = s }
            }
            state = next
        }
    }

    private func browse(_ index: Int) { pick = index; showBrowser = true }
    private func runtimeSlot(_ s: RackSlot, id: UUID) -> RackSlot {
        var copy = s; copy.instanceID = id; return copy
    }

    @ViewBuilder private func bay(_ i: Int, height: CGFloat, width: CGFloat) -> some View {
        if let s = instance.state.bays[i], let runtimeID = instance.runtimeID(for: s.instanceID),
           let live = instance.live(runtimeID, ParameterLive.dryWetID) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal").font(.system(size: 11, weight: .semibold))
                        .onDrag { NSItemProvider(object: runtimeID.uuidString as NSString) }
                    Spacer()
                    Button { move(i, -1) } label: { Image(systemName: "chevron.left") }.disabled(i == 0)
                    Button { move(i, 1) } label: { Image(systemName: "chevron.right") }.disabled(i == 7)
                }.font(.system(size: 10)).padding(.horizontal, 8).frame(height: 20)
                ModuleFrame(slot: runtimeSlot(s, id: runtimeID), slotIndex: i, isSelected: false, dryWet: live, grip: nil,
                    onBypass: { modify("Module power") { $0.bays[i]?.bypassed.toggle() } },
                    onRemove: { modify("Remove module") { $0.bays[i] = nil } },
                    onReset: { modify("Reset module") { state in
                        guard let old = state.bays[i], var reset = Series500InsertState.newModule(old.source) else { return }
                        reset.instanceID = old.instanceID; reset.bypassed = old.bypassed; reset.dryWet = old.dryWet
                        state.bays[i] = reset
                    } },
                    onAB: { modify("Compare A/B") { state in
                        guard var slot = state.bays[i], slot.descriptor != nil else { return }
                        let a = slot.parameters
                        slot.parameters = slot.alternateParameters ?? a
                        slot.alternateParameters = a
                        state.bays[i] = slot
                    } },
                    onPickModule: { source in modify("Replace module") { $0.load(source, at: i) } },
                    onSearchModules: { browse(i) }, showsPresetKey: false) {
                        if let d = s.descriptor {
                            let h = ApprovedFaces.layout(for: d.typeID).map { RackDrawerView.fittedHeight(panel: $0.size, in: CGSize(width: width, height: height)) } ?? height
                            ModuleFace500(instanceID: runtimeID, descriptor: d, approvedHeight: h)
                        } else if let rc = instance.child(runtimeID)?.stock {
                            let h = RackDrawerView.fittedHeight(panel: RedClipPanelFace.size, in: CGSize(width: width, height: height))
                            Series500RedClipFace(instance: instance, id: runtimeID, face: rc.face, params: rc.face.params)
                                .frame(width: RedClipPanelFace.size.width * h / RedClipPanelFace.size.height, height: h)
                        }
                    }
            }
            .id(runtimeID)
            .onDrop(of: [UTType.text], isTargeted: nil) { providers in acceptDrop(providers, at: i) }
        } else {
            Button { browse(i) } label: {
                VStack(spacing: 8) {
                    Image(systemName: "plus").font(.system(size: 20))
                    Text("SLOT \(i + 1)").font(Hardware.label(9))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .foregroundStyle(Hardware.textSecondary).background(Hardware.shade(0.35))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
            .onDrop(of: [UTType.text], isTargeted: nil) { providers in acceptDrop(providers, at: i) }
        }
    }

    private func move(_ i: Int, _ by: Int) {
        let j = i + by
        guard (0..<8).contains(j) else { return }
        modify("Move module") { $0.bays.swapAt(i, j) }
    }

    private func acceptDrop(_ providers: [NSItemProvider], at i: Int) -> Bool {
        guard let provider = providers.first, provider.canLoadObject(ofClass: NSString.self) else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { value, _ in
            guard let value = value as? NSString, let id = UUID(uuidString: value as String) else { return }
            DispatchQueue.main.async {
                guard let from = instance.index(for: id), from != i else { return }
                modify("Move module") { $0.bays.swapAt(from, i) }
            }
        }
        return true
    }
}

private struct Series500RedClipFace: View {
    let instance: Series500InsertInstance
    let id: UUID
    @ObservedObject var face: FaceModel
    @ObservedObject var params: RCParamStore
    var body: some View {
        RedClipPanelFace(face: face, params: params, panelZoom: 1)
            .onChange(of: face.isPowered) { _ in instance.captureRedClip(id) }
    }
}
