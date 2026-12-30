// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - PRISM EQ's face, direct settings and instance overview

/// The graph remains the same native face. A separate, fixed footer keeps the settings and
/// Instances tab off its hit map, and the overview never changes a band's logical HUD anchor.
@MainActor
struct NativePrismFace: View {
    @PaletteWatch() private var palette: ColorPalette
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
                    PrismInstancesPage(session: session, current: slotID, rate: instance.faceTap.sampleRate)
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
        .background { if palette.crayon { CrayonFacePaper() } else { FaceTone.base.prismColor } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PrismEQStock.descriptor.displayName)
    }

    private func toggleInstances() { showInstances.toggle() }
}

extension FaceInk {
    var prismColor: Color {
        let line = self == FaceTone.grid || self == FaceTone.barLine
        let c = ShellTheme.isCrayon ? CrayonFaceInk.paint(self, stroke: line) : self
        return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a)
    }
}

/// Each setting opens its own flat set of choices, instead of a submenu in the icon's
/// Options menu. At narrow sizes the groups scroll separately; the tab stays centered.
@MainActor
private struct PrismSettingsFooter: View {
    @PaletteWatch() private var palette: ColorPalette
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
        .background { if palette.crayon { CrayonFacePaper() } else { FaceTone.bar.prismColor } }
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
