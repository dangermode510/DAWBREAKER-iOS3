// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - PRISM EQ's face, direct settings and instance overview

/// The graph remains the same native face. A separate, fixed footer keeps the settings and
/// Instances tab off its hit map, and the overview never changes a band's logical HUD anchor.
@MainActor
struct NativePrismFace: View {
    @EnvironmentObject private var session: Session
    @Environment(\.windowMover) private var mover
    let instance: PrismEQInstance
    @State private var selectedHUD: Int?
    @State private var showInstances = false

    private var slotID: UUID? { instance.instanceID ?? session.engine.stockInstanceID(of: instance) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                NativeFaceRepresentable(make: { [instance] in PrismFaceSource(instance) },
                                        session: session, mover: mover,
                                        onHUDChange: { selectedHUD = $0 }, suspended: showInstances)
                    .accessibilityHidden(showInstances)
                    .allowsHitTesting(!showInstances)
                if showInstances {
                    PrismInstancesPage(session: session, current: slotID, rate: instance.faceTap.sampleRate) { id in
                        if id == slotID { toggleInstances() }
                        else {
                            // Close locally before the host focuses the other channel's window.
                            showInstances = false
                            session.openPluginWindow(id)
                        }
                    }
                    .transition(.panel(from: .bottom))
                    .zIndex(1)
                }
            }
            .clipped()
            .motion(.page, open: showInstances)
            PrismSettingsFooter(model: instance.model, instance: instance, slotID: slotID,
                                selectedHUD: selectedHUD, showInstances: showInstances,
                                toggleInstances: toggleInstances)
        }
        .background(FaceTone.base.prismColor)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PrismEQStock.descriptor.displayName)
    }

    private func toggleInstances() { showInstances.toggle() }
}

private extension FaceInk {
    var prismColor: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
}

/// Each setting opens its own flat set of choices, instead of a submenu in the icon's
/// Options menu. At narrow sizes the groups scroll separately; the tab stays centered.
@MainActor
private struct PrismSettingsFooter: View {
    @EnvironmentObject private var session: Session
    @ObservedObject var model: PrismEQModel
    let instance: PrismEQInstance
    let slotID: UUID?
    let selectedHUD: Int?
    let showInstances: Bool
    let toggleInstances: () -> Void

    private static let specs = Dictionary(uniqueKeysWithValues: PrismFaceSpecs.all.map { ($0.id.rawValue, $0) })
    private static let height: CGFloat = 48

    private var bandIDs: [String] {
        guard let band = selectedHUD, model.patch.bands.indices.contains(band), model.patch.bands[band].used else { return [] }
        return PrismFace.bandSettings(band, shape: model.patch.bands[band].shape.rawValue)
    }

    var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 4) {
                    ForEach(PrismFace.leadingSettings, id: \.self) { setting($0) }
                }
                .padding(.horizontal, 4)
            }
            .frame(minWidth: 0, maxWidth: .infinity)
            .disabled(showInstances)
            Button(action: toggleInstances) {
                VStack(spacing: 3) {
                    HStack(spacing: 5) {
                        Image(systemName: "square.stack").font(.system(size: 11, weight: .medium))
                        Text("Instances").font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(showInstances ? FaceInk.rgb(255, 214, 10).prismColor : FaceTone.ink.prismColor)
                    Capsule().fill(showInstances ? FaceInk.rgb(255, 214, 10).prismColor : FaceTone.barLine.prismColor)
                        .frame(width: 44, height: 2)
                }
                .frame(width: 94, height: 44)
                .background(FaceTone.strip.prismColor, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showInstances ? "Selected" : "Closed")
            .accessibilityAddTraits(showInstances ? .isSelected : [])
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 4) {
                    ForEach(bandIDs, id: \.self) { setting($0) }
                    if let slotID { sidechain(slotID) }
                    ForEach(PrismFace.trailingSettings, id: \.self) { setting($0) }
                }
                .padding(.horizontal, 4)
            }
            .frame(minWidth: 0, maxWidth: .infinity)
            .disabled(showInstances)
        }
        .frame(height: Self.height)
        .background(FaceTone.bar.prismColor)
        .overlay(alignment: .top) {
            Rectangle().fill(FaceTone.barLine.prismColor).frame(height: 1).allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func setting(_ id: String) -> some View {
        if let spec = Self.specs[id] {
            let current = PrismFaceSpecs.value(id, model.patch, solo: model.soloBand) ?? spec.defaultValue
            let options = PluginFaceBinding.choiceNames(spec)
            let index = Int((current - spec.minimum).rounded())
            let title = PrismFaceSpecs.bandField(id).map { "Band \($0.band + 1) · " + spec.label } ?? spec.label
            Menu {
                ForEach(Array(options.enumerated()), id: \.offset) { i, name in
                    Button {
                        // Same source and undo gesture as the graph's existing choice keys.
                        guard !model.inGesture else { return }
                        if let field = PrismFaceSpecs.bandField(id) {
                            guard model.patch.bands.indices.contains(field.band), model.patch.bands[field.band].used else { return }
                        }
                        let source = PrismFaceSource(instance)
                        source.faceBegin()
                        source.faceSet(spec, spec.clamped(spec.minimum + Double(i)))
                        source.faceEnd()
                    } label: { option(name, picked: i == index) }
                }
            } label: {
                dropdown(title, value: options.indices.contains(index) ? options[index] : spec.formatted(current))
            }
            .accessibilityLabel(title)
            .accessibilityValue(options.indices.contains(index) ? options[index] : spec.formatted(current))
        }
    }

    private func sidechain(_ slot: UUID) -> some View {
        let input = session.sidechainInput(instance: slot)
        let source = session.sidechainSource(instance: slot)
        let tracks = session.sidechainChoices(instance: slot)
        let title = input?.title ?? tracks.first { $0.id == source }?.name ?? "None"
        return Menu {
            Button { session.setSidechainSource(instance: slot, nil) } label: {
                option("None", picked: input == nil && source == nil)
            }
            ForEach(InputChannels.allCases, id: \.self) { channel in
                Button { session.setSidechainInput(instance: slot, channel) } label: {
                    option(channel.title, picked: channel == input)
                }
            }
            ForEach(tracks, id: \.id) { track in
                Button { session.setSidechainSource(instance: slot, track.id) } label: {
                    option(track.name, picked: track.id == source)
                }
            }
        } label: { dropdown("Side Chain", value: title) }
        .accessibilityLabel("Side Chain")
        .accessibilityValue(title)
    }

    @ViewBuilder
    private func option(_ title: String, picked: Bool) -> some View {
        if picked { Label(title, systemImage: "checkmark") }
        else { Text(title) }
    }

    private func dropdown(_ title: String, value: String) -> some View {
        let width: CGFloat = title.count > 23 ? 152 : (title.count > 15 ? 128 : 104)
        return VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(FaceTone.ink2.prismColor)
                .lineLimit(2).minimumScaleFactor(0.85)
            HStack(spacing: 3) {
                Text(value).font(.system(size: 12, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 2)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(FaceTone.ink.prismColor)
        }
        .padding(.horizontal, 8)
        .frame(width: width, height: 44, alignment: .leading)
        .background(FaceTone.strip.prismColor, in: RoundedRectangle(cornerRadius: 5))
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(FaceTone.hudEdge.prismColor, lineWidth: 0.7) }
        .contentShape(Rectangle())
    }
}

/// The overview uses actual rack slots, not just the processors which happen to have loaded.
/// Duplicate instances on a track remain distinct, and opening a deferred slot uses the
/// session's normal load/focus path. Miniatures are the real static EQ settings, not fake meters.
@MainActor
private struct PrismInstancesPage: View {
    @ObservedObject var session: Session
    let current: UUID?
    let rate: Double
    let open: (UUID) -> Void

    private struct Row: Identifiable {
        let id: UUID
        let track: String
        let position: String
        let bypassed: Bool
        let patch: PrismPatch
    }

    private func rows() -> [Row] {
        let live = Dictionary(PrismEQRegistry.shared.instances.compactMap { instance -> (UUID, PrismPatch)? in
            guard let id = instance.instanceID else { return nil }
            return (id, instance.model.patch)
        }, uniquingKeysWith: { _, newer in newer })
        return session.project.allChannels.flatMap { channel in
            channel.rack.slots.enumerated().compactMap { index, entry in
                guard let slot = entry, slot.source.internalTypeID == PrismEQStock.descriptor.typeID else { return nil }
                let position = index < Rack.slotCount ? "Rack \(index + 1)" : "Audio FX \(index - Rack.slotCount + 1)"
                var patch = live[slot.instanceID] ?? PrismPatch.decoded(slot.auState)
                patch.sanitize()
                return Row(id: slot.instanceID, track: channel.name, position: position,
                           bypassed: slot.bypassed || channel.rack.bypassesSlot(at: index), patch: patch)
            }
        }
    }

    var body: some View {
        let entries = rows()
        VStack(spacing: 0) {
            HStack {
                Text("Instances").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text("\(entries.count)").font(.system(size: 12, weight: .medium)).foregroundStyle(FaceTone.ink2.prismColor)
                Spacer()
                Text("EQ response").font(.system(size: 11)).foregroundStyle(FaceTone.ink2.prismColor)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            if entries.isEmpty {
                Text("No PRISM EQ instances").font(.system(size: 13))
                    .foregroundStyle(FaceTone.ink2.prismColor).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 8)], spacing: 8) {
                        ForEach(entries) { row in
                            Button { open(row.id) } label: { tile(row) }
                                .buttonStyle(.plain)
                                .accessibilityLabel(row.track + ", " + row.position + ", PRISM EQ")
                                .accessibilityValue(row.id == current ? "Current instance" : (row.bypassed ? "Bypassed" : "Enabled"))
                                .accessibilityAddTraits(row.id == current ? .isSelected : [])
                        }
                    }
                    .padding(8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(FaceTone.ink.prismColor)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FaceTone.display.prismColor)
        .accessibilityElement(children: .contain)
    }

    private func tile(_ row: Row) -> some View {
        let selected = row.id == current
        let accent = FaceInk.rgb(255, 214, 10).prismColor
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.track).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(row.position + (row.bypassed ? " · Bypassed" : ""))
                        .font(.system(size: 11)).foregroundStyle(FaceTone.ink2.prismColor).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: selected ? "checkmark.circle.fill" : "chevron.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? accent : FaceTone.ink2.prismColor)
            }
            PrismInstanceResponse(patch: row.patch, rate: rate, bypassed: row.bypassed)
                .frame(height: 46)
                .accessibilityHidden(true)
        }
        .padding(8)
        .background(FaceTone.graph.prismColor, in: RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? accent : FaceTone.barLine.prismColor, lineWidth: 1) }
        .contentShape(Rectangle())
    }
}

private struct PrismInstanceResponse: View {
    let patch: PrismPatch
    let rate: Double
    let bypassed: Bool

    var body: some View {
        // Compute a small static preview only for a visible card. This is the same response
        // math as the full graph. No tap, FFT, polling, or separate live clock per instance.
        let hz = (0..<64).map { 20 * pow(1000, Double($0) / 63) }
        let response = bypassed ? Array(repeating: 0.0, count: hz.count) :
            patch.bands.filter { $0.used && $0.enabled }.reduce(Array(repeating: patch.outputGain, count: hz.count)) { sum, band in
                let curve = PrismEQMath.curve(band, gainDB: PrismEQMath.staticGain(band, scale: patch.gainScale),
                                              frequencies: hz, sampleRate: rate > 0 ? rate : 48_000, options: patch.designOptions)
                return zip(sum, curve).map { $0 + $1 }
            }
        Canvas { context, size in
            let zero = size.height * 0.5
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: zero))
            baseline.addLine(to: CGPoint(x: size.width, y: zero))
            context.stroke(baseline, with: .color(FaceTone.grid.prismColor), lineWidth: 1)
            var line = Path()
            for (index, value) in response.enumerated() {
                let db = value.isFinite ? min(max(value, -18), 18) : 0
                let point = CGPoint(x: CGFloat(index) * size.width / CGFloat(response.count - 1),
                                    y: zero - CGFloat(db / 18) * (zero - 2))
                if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
            }
            context.stroke(line, with: .color(bypassed ? FaceTone.ink3.prismColor : FaceInk.rgb(255, 214, 10).prismColor),
                           style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }
}
