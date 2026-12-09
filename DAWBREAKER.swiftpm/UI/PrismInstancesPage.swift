// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - PRISM EQ on its approved face, with the Instances page
//
// The face's Instances key turns the window to a page of its own: every PRISM EQ in the song, on
// which track and slot, its curve, and Open to bring that one's window up. Back returns to the
// face, which keeps running underneath (no reload, its analyser keeps its history).

struct PrismWebFace: View {
    let instance: PrismEQInstance
    @State private var instances = false

    var body: some View {
        ZStack {
            PluginWebFace(PrismEQStock.descriptor.displayName) { [instance] in
                let s = PrismFaceSource(instance)
                s.onInstances = { instances = true }
                return s
            }
            .opacity(instances ? 0 : 1)
            .allowsHitTesting(!instances)
            .accessibilityHidden(instances)
            if instances {
                PrismInstancesPage(current: instance) { instances = false }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.92), value: instances)
    }
}

/// Every PRISM EQ in the song, in track order.
struct PrismInstancesPage: View {
    @EnvironmentObject private var session: Session
    @PaletteWatch() private var paletteWatch: ColorPalette
    let current: PrismEQInstance
    let back: () -> Void

    private struct Row: Identifiable {
        let id: UUID
        let track: String
        let place: String
        let bands: Int
        let bypassed: Bool
        let curve: [Double]
        let range: Double
        let isCurrent: Bool
    }

    private var rows: [Row] {
        let channels = session.project.allChannels
        var out: [(order: Int, slot: Int, row: Row)] = []
        for inst in PrismEQRegistry.shared.instances {
            guard let id = inst.instanceID, let where_ = session.pluginPlace(id),
                  let ci = channels.firstIndex(where: { $0.id == where_.channelID }) else { continue }
            let c = channels[ci]
            var slot = 0, place = "Audio FX", bypassed = false
            switch where_.place {
            case .audioFX(let i):
                slot = i; place = "Audio FX \(i + 1)"
                bypassed = c.rack.slot(withInstance: id)?.slot.bypassed ?? false
            case .midiFX(let i):
                slot = i; place = "MIDI FX \(i + 1)"
            case .instrument:
                place = "Instrument"
            }
            let patch = inst.model.patch
            out.append((ci, slot, Row(id: id, track: c.name, place: place, bands: patch.bands.filter { $0.used }.count,
                                      bypassed: bypassed, curve: PluginFacePrism.response(patch, count: 72),
                                      range: patch.displayRange, isCurrent: inst === current)))
        }
        return out.sorted { ($0.order, $0.slot) < ($1.order, $1.slot) }.map(\.row)
    }

    var body: some View {
        let list = rows
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: back) {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                        Text("PRISM EQ").font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Hardware.Face.accent)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(Capsule().fill(Hardware.Face.control))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to PRISM EQ")
                Text("Instances").font(.system(size: 17, weight: .semibold)).foregroundStyle(Hardware.Face.textPrimary)
                Spacer(minLength: 0)
                Text(list.count == 1 ? "1 in this song" : "\(list.count) in this song")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(Hardware.Face.textSecondary)
            }
            .padding(.horizontal, 16)
            .frame(height: 56)
            Rectangle().fill(Hardware.Face.divider).frame(height: 1)
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(list) { row in
                        rowView(row)
                    }
                }
                .padding(16)
            }
        }
        .background(Hardware.Face.panel)
    }

    private func rowView(_ row: Row) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.track).font(.system(size: 14, weight: .semibold)).foregroundStyle(Hardware.Face.textPrimary).lineLimit(1)
                Text(row.place + " · " + (row.bands == 1 ? "1 band" : "\(row.bands) bands") + (row.bypassed ? " · Bypassed" : ""))
                    .font(.system(size: 12).monospacedDigit()).foregroundStyle(Hardware.Face.textSecondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PrismInstanceCurve(curve: row.curve, range: row.range, dim: row.bypassed)
                .frame(width: 180, height: 44)
            Group {
                if row.isCurrent {
                    Text("This window").font(.system(size: 12, weight: .medium)).foregroundStyle(Hardware.Face.textSecondary)
                } else {
                    Button("Open") { session.openPluginWindow(row.id) }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Hardware.Face.accentInk)
                        .padding(.horizontal, 16)
                        .frame(height: 32)
                        .background(Capsule().fill(Hardware.Face.accent))
                        .buttonStyle(.plain)
                        .accessibilityLabel("Open PRISM EQ on \(row.track)")
                }
            }
            .frame(width: 96, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(height: 64)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(row.isCurrent ? Hardware.Face.selection : Hardware.Face.well))
    }
}

/// One instance's curve: 0 dB in the middle, ± its own display range top and bottom.
private struct PrismInstanceCurve: View {
    let curve: [Double]
    let range: Double
    let dim: Bool

    var body: some View {
        Canvas { g, size in
            let mid = size.height / 2
            var zero = Path()
            zero.move(to: CGPoint(x: CGFloat.zero, y: mid))
            zero.addLine(to: CGPoint(x: size.width, y: mid))
            g.stroke(zero, with: .color(Hardware.Face.divider), lineWidth: 1)
            guard curve.count > 1 else { return }
            let r = max(range, 1)
            var line = Path()
            for (k, db) in curve.enumerated() {
                let x = size.width * CGFloat(k) / CGFloat(curve.count - 1)
                let y = mid - CGFloat(min(max(db / r, -1), 1)) * (mid - CGFloat(2))
                if k == 0 { line.move(to: CGPoint(x: x, y: y)) } else { line.addLine(to: CGPoint(x: x, y: y)) }
            }
            g.stroke(line, with: .color(dim ? Hardware.Face.textDisabled : Hardware.Face.accent), lineWidth: 1.6)
        }
        .accessibilityHidden(true)
    }
}
