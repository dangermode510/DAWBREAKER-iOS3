// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
import SwiftUI
import UniformTypeIdentifiers

/// Flat, graph-first offline tuner. The result stays on-screen until the next successful
/// analysis, and the after needle is measured from the rendered PCM, not the requested note.
struct BassTunerFace: View {
    @EnvironmentObject private var session: Session
    @ObservedObject var instance: BassTunerInstance
    @State private var importing = false
    @State private var dropping = false
    @State private var dropGeneration = UUID()
    @StateObject private var preview = SamplePreview()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("808 TUNER").font(.system(size: 20, weight: .heavy, design: .monospaced))
                    Spacer()
                    Text("PROJECT  \(session.project.key.label)").font(Hardware.label(11))
                        .foregroundStyle(Hardware.Face.accent)
                }
                VStack(spacing: 8) {
                    Image(systemName: "waveform").font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Hardware.Face.accent)
                    Text(instance.record?.sourceName ?? "DROP AUDIO HERE")
                        .font(.system(size: 15, weight: .semibold)).lineLimit(2)
                    if !instance.peaks.isEmpty {
                        Canvas { ctx, size in
                            let dx = size.width / CGFloat(instance.peaks.count)
                            var path = Path()
                            for (i, p) in instance.peaks.enumerated() {
                                let x = dx * (CGFloat(i) + 0.5)
                                let h = min(1, CGFloat(p)) * size.height * 0.5
                                path.move(to: CGPoint(x: x, y: size.height/2-h))
                                path.addLine(to: CGPoint(x: x, y: size.height/2+h))
                            }
                            ctx.stroke(path, with: .color(Hardware.Face.accent), lineWidth: max(1, dx*0.65))
                        }.frame(height: 38).accessibilityHidden(true)
                    }
                    Button("BROWSE FILES") { dropGeneration = UUID(); importing = true }
                        .font(Hardware.label(11)).buttonStyle(.plain)
                        .foregroundStyle(Hardware.Face.accent).padding(8)
                }
                .frame(maxWidth: .infinity).padding(12)
                .background(Hardware.Face.well, in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).stroke(dropping ? Hardware.Face.accent : Hardware.Face.divider, lineWidth: 1) }
                .onDrop(of: FileDrop.types, isTargeted: $dropping) { providers in
                    guard providers.count == 1 else { return false }
                    let request = UUID(); dropGeneration = request
                    return FileDrop.take(providers, payload: { payload in
                        guard request == dropGeneration, payload.kind == .sample,
                              payload.sounds.count == 1, let url = payload.fileURL else { return }
                        preview.unload(); instance.load(url, bookmark: payload.scopeBookmark)
                    }, files: { urls in
                        guard request == dropGeneration, urls.count == 1, let url = urls.first else { return }
                        preview.unload(); instance.load(url)
                    })
                }

                HStack {
                    if instance.busy { ProgressView().tint(Hardware.Face.accent) }
                    Text(instance.status).font(Hardware.label(11)).foregroundStyle(Hardware.Face.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if instance.busy { Button("CANCEL") { instance.cancel() }.font(Hardware.label(11)).buttonStyle(.plain) }
                }
                if let progress = instance.progress, instance.busy {
                    ProgressView(value: progress).tint(Hardware.Face.accent)
                }
                if let live = instance.liveReading, instance.busy {
                    reading(live, label: "READING • PROVISIONAL", tuned: false)
                }
                if let record = instance.record {
                    reading(record.before, label: "ORIGINAL • FINAL", tuned: false)
                    let target = record.before.target(root: session.project.key.root)
                    HStack {
                        Text("TARGET  \(AudioAnalysis.noteName(target))").font(Hardware.label(13))
                        Spacer()
                        Text(String(format: "%+.1f ct", (Double(target)-record.before.exactMIDI)*100))
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Hardware.Face.accent)
                    }
                    if let after = record.after, let printedTarget = record.target {
                        reading(after, label: "TUNED TO \(AudioAnalysis.noteName(printedTarget)) • VERIFIED", tuned: true)
                    }
                    Button {
                        preview.unload(); instance.tune(root: session.project.key.root)
                    } label: {
                        Text("TUNE").font(.system(size: 15, weight: .heavy))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(Hardware.Face.accentInk)
                            .background(Hardware.Face.accent, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain).disabled(!instance.canTune || instance.busy)
                    .opacity(!instance.canTune || instance.busy ? 0.5 : 1)
                    if let url = instance.outputURL {
                        HStack {
                            Button { if preview.isPlaying { preview.stop() } else { preview.select(url, scope: nil) } } label: {
                                Image(systemName: preview.isPlaying ? "stop.fill" : "play.fill").frame(width: 38, height: 38)
                            }.buttonStyle(.plain).accessibilityLabel("Audition tuned sample")
                            VStack(alignment: .leading, spacing: 3) {
                                Text("TUNED WAV • LIBRARY / SAMPLES").font(Hardware.label(10)).foregroundStyle(Hardware.capGreen)
                                Text(url.deletingPathExtension().lastPathComponent).font(.system(size: 12)).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right").font(.system(size: 14))
                        }
                        .padding(8).background(Hardware.Face.strip, in: RoundedRectangle(cornerRadius: 6))
                        .onDrag { DragPayload(kind: .sample, fileURL: url).itemProvider }
                        .accessibilityHint("Drag the tuned sample into a sampler or the arrangement.")
                    }
                    Text("Tune prints a new WAV at the original length. Your source stays untouched.")
                        .font(.system(size: 11)).foregroundStyle(Hardware.Face.textSecondary)
                } else {
                    Text("Load a tonal one-shot (up to 30 seconds) to measure its final note and cents. Tune moves it to the nearest octave of the project tonic.")
                        .font(.system(size: 13)).foregroundStyle(Hardware.Face.textSecondary)
                }
            }
            .padding(18)
        }
        .foregroundStyle(Hardware.Face.textPrimary)
        .background(Hardware.Face.panel)
        .fileImporter(isPresented: $importing, allowedContentTypes: AudioFormats.pickerTypes, allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                preview.unload(); instance.load(url)
            }
        }
        .onDisappear { preview.unload(); dropGeneration = UUID() }
    }

    private func reading(_ pitch: BassTunerReading, label: String, tuned: Bool) -> some View {
        let ink = abs(pitch.cents) <= 5 ? Color.green : Hardware.capAmber
        return VStack(spacing: 8) {
            HStack {
                Text(label).font(Hardware.label(11)).foregroundStyle(Hardware.Face.textSecondary)
                Spacer()
                Text(String(format: "%.2f Hz", pitch.hz)).font(Hardware.label(11))
            }
            HStack(alignment: .firstTextBaseline) {
                Text(pitch.note).font(.system(size: 36, weight: .heavy, design: .monospaced))
                Text(String(format: "%+.1f ct", pitch.cents)).font(.system(size: 19, weight: .medium, design: .monospaced))
                    .foregroundStyle(ink)
            }
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Hardware.Face.divider).frame(height: 3)
                    ForEach(0..<11) { tick in
                        Rectangle().fill(tick == 5 ? Color.green : Hardware.Face.textSecondary)
                            .frame(width: tick == 5 ? 2 : 1, height: tick == 5 ? 16 : 7)
                            .position(x: w*CGFloat(tick)/10, y: 12)
                    }
                    Circle().fill(ink).frame(width: 12, height: 12)
                        .position(x: 6 + (w-12)*CGFloat((max(-50,min(50,pitch.cents))+50)/100), y: 12)
                }
            }.frame(height: 24).accessibilityHidden(true)
            HStack {
                Text("−50").frame(maxWidth: .infinity, alignment: .leading)
                Text("0").frame(maxWidth: .infinity)
                Text("+50").frame(maxWidth: .infinity, alignment: .trailing)
            }.font(Hardware.label(10)).foregroundStyle(Hardware.Face.textSecondary)
        }
        .padding(12)
        .background(Hardware.Face.well, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}
