// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import Combine

// DAWBREAKER's standalone STOCK Red Clip window. This is deliberately NOT
// Stock/RedClipPanelFace.swift, which remains the approved 500-series panel,
// and not the Red Clip standalone app/AUv3 faceplate.
// Parameters, meter data, presets, automation and ClipDSP are the same objects
// as before. Only the built-in stock plug-in window receives this UI.
struct RedClipStockHybridFace: View {
    @PaletteWatch() private var palette: ColorPalette
    @ObservedObject var face: FaceModel
    @ObservedObject var params: RCParamStore
    private let sync = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    var body: some View {
        FaceCanvas(design: CGSize(width: 1020, height: 880)) {
            VStack(spacing: KitFaceLayout.gap) {
                header
                HStack(spacing: 9) {
                    FaceScreen(glow: 0) {
                        PlateWaveScreen(shared: face.shared, ceilingDB: params[.ceilingDB],
                                        zoom: face.meterZoom,
                                        bypassed: params[.bypass] > 0.5 || !face.isPowered,
                                        isPlugin: true, onZoom: { face.stepMeterZoom() },
                                        layers: face.waveLayers, onToggle: { face.toggleLayer($0) },
                                        compact: true)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    meters
                        .frame(width: 220)
                }
                .frame(height: 275)

                HStack(spacing: KitFaceLayout.gap) {
                    FacePlate("LEVEL & CEILING", titleSize: 15) {
                        HStack {
                            RedClipHybridKnob(params: params, parameter: .inputDB, title: "INPUT")
                            RedClipHybridKnob(params: params, parameter: .driveDB, title: "DRIVE")
                            RedClipHybridKnob(params: params, parameter: .ceilingDB, title: "CEILING")
                            RedClipHybridKnob(params: params, parameter: .outputDB, title: "OUTPUT")
                        }
                    }
                    FacePlate("CHARACTER & MIX", titleSize: 15) {
                        HStack {
                            RedClipHybridKnob(params: params, parameter: .gold, title: "COLOR")
                            RedClipHybridKnob(params: params, parameter: .broil, title: "BROIL")
                            RedClipHybridKnob(params: params, parameter: .mix, title: "MIX")
                        }
                    }
                }
                .frame(height: 192)

                HStack(spacing: KitFaceLayout.gap) {
                    FacePlate("CLIP STYLE", padding: 9, fit: false) {
                        segments(.clipMode, ["HARD", "CLASSIC", "MODERN"])
                    }
                    FacePlate("OVERSAMPLING", padding: 9, fit: false) {
                        segments(.oversampling, ["1×", "2×", "4×"])
                    }
                    FacePlate("OPTIONS", padding: 9, fit: false) {
                        HStack(spacing: 8) {
                            toggle("LINK", .link)
                            toggle("DELTA", .delta)
                            toggle("UNLINK MIX", .mixUnlink)
                        }
                    }
                }
                .frame(height: 100)

                // Keep the complete Red Clip feature set accessible. The
                // approved hardware-style rack panel is separate and unchanged.
                HStack(spacing: KitFaceLayout.gap) {
                    FacePlate("COLOR & HARMONICS", titleSize: 14) {
                        HStack(spacing: 14) {
                            RedClipHybridKnob(params: params, parameter: .alchemy, title: "ALCHEMY")
                            VStack(spacing: 5) {
                                Text("COLOR MODE").font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(palette.textSecondary)
                                segments(.goldMode, ["MODERN", "CLASSIC"])
                            }
                            .frame(maxWidth: .infinity)
                            VStack(spacing: 5) {
                                Text("BOX TONE").font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(palette.textSecondary)
                                segments(.boxTone, ["FLAT", "MODERN", "CLASSIC"])
                            }
                            .frame(maxWidth: .infinity)
                            toggle("UNITY", .unity)
                        }
                    }
                    FacePlate("DRY / WET", titleSize: 14) {
                        if params.mixUnlinked {
                            HStack(spacing: 12) {
                                RedClipHybridKnob(params: params, parameter: .dry, title: "DRY")
                                RedClipHybridKnob(params: params, parameter: .wet, title: "WET")
                            }
                        } else {
                            HStack {
                                Image(systemName: "link")
                                    .foregroundStyle(SpatialFXTint.red.color)
                                Text("LINKED MIX. TURN ON UNLINK MIX FOR SEPARATE DRY / WET CONTROLS.")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(palette.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer()
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(width: 306)
                }
                .frame(height: 168)
            }
            .padding(KitFaceLayout.gap)
        }
        .background(StockHybridBackdrop(accent: SpatialFXTint.red.color))
        .environment(\.pluginFace, false)
        .environment(\.faceAccent, SpatialFXTint.red.color)
        .environment(\.spatialFX, true)
        .environment(\.colorScheme, .dark)
        .onReceive(sync) { _ in params.syncFromShared() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { face.setPowered(!face.isPowered) } label: {
                Image(systemName: "power")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(face.isPowered ? SpatialFXTint.red.color : palette.textDisabled)
                    .frame(width: 50, height: 44)
                    .stockHybridKey(on: face.isPowered, accent: SpatialFXTint.red.color, fill: palette.control)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                Text("RED CLIP").font(.system(size: 27, weight: .semibold)).foregroundStyle(palette.textPrimary)
                Text("STOCK CLIPPER  ·  DANGER AUDIO")
                    .font(.system(size: 11, weight: .medium))
                    .kerning(1.4).foregroundStyle(palette.textSecondary)
            }
            Spacer(minLength: 10)
            Button { params.stepPreset(-1) } label: {
                Image(systemName: "chevron.left").frame(width: 40, height: 40)
            }
            Text(params.presetName)
                .lineLimit(1)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 148)
            Button { params.stepPreset(1) } label: {
                Image(systemName: "chevron.right").frame(width: 40, height: 40)
            }
            Button { params.selectSlot(b: false) } label: { Text("A").frame(width: 34, height: 38) }
                .stockHybridKey(on: !params.onB, accent: SpatialFXTint.red.color, fill: palette.control)
            Button { params.selectSlot(b: true) } label: { Text("B").frame(width: 34, height: 38) }
                .stockHybridKey(on: params.onB, accent: SpatialFXTint.red.color, fill: palette.control)
        }
        .foregroundStyle(palette.textPrimary)
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .frame(height: 72)
        .stockHybridPlate(palette.panel)
    }

    private var meters: some View {
        FacePlate("LIVE LEVELS", titleSize: 14, padding: 12, fit: false) {
            RestingTimeline(minimumInterval: 1.0 / 30,
                            moving: { face.meters.update(Date()); return !face.meters.isResting }) { date in
                let _ = face.meters.update(date)
                VStack(alignment: .leading, spacing: 16) {
                    reading("INPUT", face.meters.inL, face.meters.inR)
                    reading("OUTPUT", face.meters.outL, face.meters.outR)
                    HStack {
                        Text("CLIP REDUCTION")
                        Spacer()
                        Text(String(format: "%.1f dB", face.meters.reduction))
                            .foregroundStyle(face.meters.clipLit ? Hardware.ledRed : palette.textPrimary)
                    }
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func reading(_ title: String, _ left: Float, _ right: Float) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 10, weight: .bold)).kerning(1.4)
                .foregroundStyle(palette.textSecondary)
            HStack(spacing: 5) {
                bar(left)
                bar(right)
            }
            Text(String(format: "L %.1f   R %.1f dBFS",
                        LevelMeter.db(max(0, left)), LevelMeter.db(max(0, right))))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(palette.textPrimary)
        }
    }

    private func bar(_ level: Float) -> some View {
        GeometryReader { g in
            Capsule().fill(palette.well)
                .overlay(alignment: .leading) {
                    Capsule().fill(level >= 1 ? Hardware.ledRed : SpatialFXTint.red.color)
                        .frame(width: g.size.width * CGFloat(min(1, max(0, level))))
                }
        }
        .frame(height: 10)
    }

    private func segments(_ param: Param, _ options: [String]) -> some View {
        HStack(spacing: 5) {
            ForEach(options.indices, id: \.self) { i in
                Button { params[param] = Float(i) } label: {
                    Text(options[i])
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .stockHybridKey(on: Int(params[param].rounded()) == i,
                                        accent: SpatialFXTint.red.color, fill: palette.control)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func toggle(_ label: String, _ param: Param) -> some View {
        let enabled = params[param] > 0.5
        return Button { params[param] = enabled ? 0 : 1 } label: {
            Text(label).font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 36)
                .stockHybridKey(on: enabled, accent: SpatialFXTint.red.color, fill: palette.control)
        }
        .buttonStyle(.plain)
    }
}

private struct RedClipHybridKnob: View {
    @PaletteWatch() private var palette: ColorPalette
    @ObservedObject var params: RCParamStore
    let parameter: Param
    let title: String
    @State private var turning = false

    var body: some View {
        let v = params[parameter]
        let range = parameter.range
        let span = max(0.001, range.upperBound - range.lowerBound)
        let normalized = Double((v - range.lowerBound) / span)
        VStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(palette.textSecondary)
            FaceDial(normalized: normalized, origin: 0, size: 80,
                     value: RedClipStock.text(parameter, v),
                     unit: nil, accent: SpatialFXTint.red.color, turning: turning)
                .frame(minWidth: 92, minHeight: 92)
                .contentShape(Rectangle())
                .knobTurn(value: normalized,
                          onBegin: { turning = true },
                          onChange: { params[parameter] = range.lowerBound + Float($0) * span },
                          onEnd: { turning = false },
                          onDoubleTap: { params[parameter] = parameter.defaultValue })
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(RedClipStock.text(parameter, v))
    }
}
