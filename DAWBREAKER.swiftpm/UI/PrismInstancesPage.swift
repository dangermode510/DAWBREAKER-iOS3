// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import Combine

@MainActor
private struct PrismWorkspaceRow: Identifiable {
    let id: UUID
    let channel: UUID
    let index: Int
    let track: String
    let bypassed: Bool
    let rackBypassed: Bool
    let saved: PrismPatch
    let instance: PrismEQInstance?
    var title: String { "\(track) · EQ \(index + 1)" }
}

@MainActor
private final class PrismWorkspaceReference: ObservableObject {
    @Published private(set) var id: UUID?
    private var instance: PrismEQInstance?
    private var reader = PrismFaceLive()

    func choose(_ next: PrismWorkspaceRow?) {
        guard id != next?.id || instance !== next?.instance else { return }
        instance?.processor.tap.stopWatching()
        id = next?.id; instance = next?.instance; reader = PrismFaceLive()
        instance?.processor.tap.startWatching()
    }

    func mask(id: UUID, reading: PrismFaceReading) -> [Bool] {
        guard let instance, id != self.id, reading.fresh else { return [] }
        let ref = reader.reading(instance)
        guard ref.fresh else { return [] }
        return PrismCollision.mask(reading.rawPost, ref.rawPost)
    }
}

/// Uses the same native graph, gestures, parameter bindings and per-band HUD as the single EQ.
/// Only the selected graph is interactive at full size; the visible row thumbnails are real
/// per-slot readings. The collision reference alone may retain a tap when scrolled out of view.
@MainActor
struct PrismInstancesPage: View {
    @PaletteWatch() private var palette: ColorPalette
    @ObservedObject var session: Session
    let current: UUID?
    let rate: Double
    @State private var selection: UUID?
    @State private var emphasized = Set<UUID>()
    @StateObject private var reference = PrismWorkspaceReference()

    private var rows: [PrismWorkspaceRow] {
        session.project.allChannels.flatMap { channel in
            channel.rack.slots.enumerated().compactMap { index, entry in
                guard let slot = entry, slot.source.internalTypeID == PrismEQStock.descriptor.typeID else { return nil }
                return PrismWorkspaceRow(id: slot.instanceID, channel: channel.id, index: index, track: channel.name,
                                         bypassed: slot.bypassed, rackBypassed: channel.rack.bypassesSlot(at: index),
                                         saved: PrismPatch.decoded(slot.auState),
                                         instance: session.engine.stockInstance(for: slot.instanceID) as? PrismEQInstance)
            }
        }
    }

    var body: some View {
        let entries = rows
        let selected = entries.first { $0.id == selection } ?? entries.first { $0.id == current } ?? entries.first
        GeometryReader { geo in
            if geo.size.height < 320 {
                ScrollView(.vertical) { content(entries: entries, selected: selected, height: 360) }
            } else {
                content(entries: entries, selected: selected, height: geo.size.height)
            }
        }
        .foregroundStyle(FaceTone.ink.prismColor)
        .background { if palette.crayon { CrayonFacePaper() } else { FaceTone.display.prismColor } }
        .onChange(of: entries.map { "\($0.id)-\($0.bypassed)-\($0.rackBypassed)-\($0.instance.map { ObjectIdentifier($0).hashValue } ?? 0)" }) { _ in
            if let id = reference.id {
                reference.choose(entries.first { $0.id == id && !$0.bypassed && !$0.rackBypassed && $0.instance != nil })
            }
        }
        .onDisappear { reference.choose(nil) }
    }

    @ViewBuilder private func content(entries: [PrismWorkspaceRow], selected: PrismWorkspaceRow?, height: CGFloat) -> some View {
        VStack(spacing: 3) {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        Text("Instances \(entries.count)").font(.system(size: 13, weight: .semibold))
                        Menu {
                            Button("No reference") { reference.choose(nil) }
                            ForEach(entries.filter { $0.instance != nil && !$0.bypassed && !$0.rackBypassed }) { row in
                                Button { reference.choose(row) } label: {
                                    if reference.id == row.id { Label(row.title, systemImage: "checkmark") }
                                    else { Text(row.title) }
                                }
                            }
                        } label: { Label("Collision: " + (entries.first { $0.id == reference.id }?.title ?? "Off"), systemImage: "waveform.path.ecg") }
                        Text("Red = overlapping output spectra").foregroundStyle(FaceTone.ink2.prismColor)
                    }.font(.system(size: 11)).padding(.horizontal, 8)
                }.frame(height: 31)
                if let row = selected, let instance = row.instance {
                    PrismWorkspaceEditor(session: session, row: row, instance: instance, model: instance.model, reference: reference)
                        .id(ObjectIdentifier(instance))
                        .frame(maxWidth: .infinity).frame(height: max(180, height * 0.53))
                } else if selected != nil {
                    if let row = selected, session.engine.deferredPluginTracks.contains(row.channel) {
                        Button("Load " + row.title + " to edit") {
                            session.engine.deferredPluginTracks.remove(row.channel)
                            session.engine.apply(session.project)
                            session.structureVersion += 1
                        }.font(.system(size: 12)).padding(5)
                    } else {
                        Text("This EQ is not running. Enable or unfreeze its track to edit; saved response below.")
                            .font(.system(size: 11)).padding(5)
                    }
                }
                if entries.isEmpty {
                    Text("No PRISM EQ instances").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 5)], spacing: 5) {
                            ForEach(entries.sorted { a,b in
                                if emphasized.contains(a.id) != emphasized.contains(b.id) { return emphasized.contains(a.id) }
                                return entries.firstIndex { $0.id == a.id }! < entries.firstIndex { $0.id == b.id }!
                            }) { row in
                                VStack(spacing: 2) {
                                    HStack(spacing: 3) {
                                        Button { selection = row.id } label: {
                                            Text(row.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }.accessibilityLabel("Edit " + row.title)
                                        Button {
                                            if emphasized.contains(row.id) { emphasized.remove(row.id) }
                                            else { emphasized.insert(row.id) }
                                        } label: { Image(systemName: emphasized.contains(row.id) ? "star.fill" : "star") }
                                            .accessibilityLabel("Emphasize " + row.title)
                                        Button {
                                            if let c = session.project.allChannels.first(where: { $0.id == row.channel }),
                                               let slot = c.rack.slot(withInstance: row.id) {
                                                session.setBypass(channelID: row.channel, at: slot.index, !slot.slot.bypassed)
                                            }
                                        } label: { Image(systemName: "power").foregroundStyle(row.bypassed || row.rackBypassed ? FaceTone.ink3.prismColor : Color.green) }
                                        .disabled(row.rackBypassed)
                                        .accessibilityLabel("Bypass " + row.title).accessibilityValue(row.bypassed ? "Bypassed" : "On")
                                    }.frame(height: 31)
                                    if let instance = row.instance, selected?.id != row.id {
                                        PrismWorkspacePreview(instance: instance, row: row, reference: reference)
                                            .id(ObjectIdentifier(instance)).frame(height: 70)
                                            .onTapGesture { selection = row.id }
                                    } else if selected?.id == row.id, row.instance != nil {
                                        Text("Editing above").font(.system(size: 10)).frame(height: 22)
                                    } else {
                                        PrismWorkspacePlot(patch: row.saved, rate: rate, reading: nil, mask: [], bypassed: row.bypassed || row.rackBypassed)
                                            .frame(height: 70)
                                    }
                                }.padding(5)
                                    .buttonStyle(.plain)
                                    .background(FaceTone.graph.prismColor, in: RoundedRectangle(cornerRadius: 5))
                                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(selected?.id == row.id ? Color.yellow : FaceTone.barLine.prismColor) }
                            }
                        }.padding(5)
                    }.frame(height: height - max(180, height * 0.53) - 37)
                }
            }
    }
}

@MainActor
private struct PrismWorkspacePreview: View {
    let instance: PrismEQInstance
    let row: PrismWorkspaceRow
    @ObservedObject var reference: PrismWorkspaceReference
    @State private var reader = PrismFaceLive()
    @State private var watching = false
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.12)) { _ in
            let reading = reader.reading(instance)
            PrismWorkspacePlot(patch: instance.model.patch, rate: instance.processor.tap.sampleRate,
                               reading: reading, mask: reference.mask(id: row.id, reading: reading),
                               bypassed: row.bypassed || row.rackBypassed)
        }
        .onAppear { if !watching { watching = true; instance.processor.tap.startWatching() } }
        .onDisappear { if watching { watching = false; instance.processor.tap.stopWatching() } }
        .accessibilityLabel(row.title + " EQ curve, independent input and output spectrum")
    }
}

private struct PrismWorkspacePlot: View {
    @PaletteWatch() private var palette: ColorPalette
    let patch: PrismPatch
    let rate: Double
    let reading: PrismFaceReading?
    let mask: [Bool]
    let bypassed: Bool

    var body: some View {
        Canvas { context, size in
            let hz = PrismFace.grid
            let zero = size.height / 2
            let range = max(patch.displayRange, 3)
            func x(_ i: Int) -> CGFloat { size.width * CGFloat(i) / CGFloat(hz.count - 1) }
            func y(_ db: Double) -> CGFloat { zero - CGFloat(min(max(db / range, -1), 1)) * (zero - 2) }
            func line(_ values: [Double], mapY: (Double) -> CGFloat) -> Path {
                var path = Path()
                for i in values.indices { let pt = CGPoint(x: x(i), y: mapY(values[i].isFinite ? values[i] : 0)); if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) } }
                return path
            }
            for f in [50.0, 100, 200, 500, 1000, 2000, 5000, 10000] {
                let xx = size.width * CGFloat(log(f / 20) / log(1000))
                var p = Path(); p.move(to: CGPoint(x: xx, y: 0)); p.addLine(to: CGPoint(x: xx, y: size.height))
                context.stroke(p, with: .color(FaceTone.grid.prismColor), lineWidth: 0.5)
            }
            if let r = reading, r.fresh, !bypassed {
                let floor = PrismPatch.analyzerBottoms[min(max(patch.analyzerRange, 0), PrismPatch.analyzerBottoms.count - 1)]
                let ay: (Double) -> CGFloat = { db in size.height * CGFloat(1 - min(max((db - floor) / -floor, 0), 1)) }
                if palette.crayon {
                    if patch.analyzer == 3 {
                        context.stroke(line(r.pre.map(Double.init), mapY: ay), with: .color(CrayonFaceArt.ink.opacity(0.52)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
                    }
                    if patch.analyzer > 0 {
                        let bins = patch.analyzer == 1 ? r.pre : r.post
                        for band in CrayonFaceInk.rainbow.indices {
                            let first = bins.count * band / CrayonFaceInk.rainbow.count
                            let end = min(bins.count, bins.count * (band + 1) / CrayonFaceInk.rainbow.count + 1)
                            guard end > first else { continue }
                            var trace = Path(), wax = Path()
                            for i in first..<end {
                                let point = CGPoint(x: x(i), y: ay(Double(bins[i])))
                                if i == first { trace.move(to: point) } else { trace.addLine(to: point) }
                                wax.move(to: point); wax.addLine(to: CGPoint(x: point.x, y: size.height))
                            }
                            let ink = CrayonFaceInk.rainbow[band]
                            let hue = Color(.sRGB, red: ink.r, green: ink.g, blue: ink.b)
                            context.stroke(wax, with: .color(hue.opacity(0.48)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                            context.stroke(trace, with: .color(hue), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
                        }
                    }
                } else if ShellTheme.isSpatial {
                    let plot = CGRect(origin: .zero, size: size)
                    if patch.analyzer == 3 {
                        context.stroke(line(r.pre.map(Double.init), mapY: ay), with: SpatialSpectrumPaint.shading(in: plot, opacity: 0.38), lineWidth: 0.8)
                    }
                    if patch.analyzer > 0 {
                        let bins = patch.analyzer == 1 ? r.pre : r.post
                        if bins.count == hz.count {
                            let trace = line(bins.map(Double.init), mapY: ay)
                            var body = trace
                            body.addLine(to: CGPoint(x: size.width, y: size.height))
                            body.addLine(to: CGPoint(x: 0, y: size.height))
                            body.closeSubpath()
                            context.fill(body, with: SpatialSpectrumPaint.shading(in: plot, opacity: 0.20))
                            context.stroke(trace, with: SpatialSpectrumPaint.shading(in: plot, opacity: 0.82), lineWidth: 0.9)
                        }
                    }
                } else {
                    if patch.analyzer == 1 || patch.analyzer == 3 { context.stroke(line(r.pre.map(Double.init), mapY: ay), with: .color(.gray), lineWidth: 0.8) }
                    if patch.analyzer >= 2 { context.stroke(line(r.post.map(Double.init), mapY: ay), with: .color(.white.opacity(0.65)), lineWidth: 0.8) }
                }
                if mask.count == hz.count {
                    for i in mask.indices where mask[i] {
                        context.fill(Path(CGRect(x: x(i), y: 0, width: size.width / CGFloat(hz.count - 1), height: size.height)), with: .color(.red.opacity(0.3)))
                    }
                }
            }
            context.stroke(line(Array(repeating: 0, count: hz.count), mapY: y), with: .color(FaceTone.grid.prismColor), lineWidth: 0.5)
            var total = Array(repeating: bypassed ? 0 : patch.outputGain, count: hz.count)
            for (i, b) in patch.bands.enumerated() where b.used {
                let curve = PrismEQMath.curve(b, gainDB: PrismEQMath.staticGain(b, scale: patch.gainScale), frequencies: hz, sampleRate: max(rate, 1), options: patch.designOptions)
                let color = PrismFace.ink(i).prismColor.opacity(b.enabled && !bypassed ? 1 : 0.35)
                if b.enabled && !bypassed {
                    let move = b.dynamic && !b.spectral && reading?.moves.indices.contains(i) == true ? reading!.moves[i] : 0
                    let actual = abs(move) > 0.05 && b.shape.hasGain
                        ? PrismEQMath.curve(b, gainDB: PrismEQMath.staticGain(b, scale: patch.gainScale) + move, frequencies: hz, sampleRate: max(rate, 1), options: patch.designOptions)
                        : curve
                    total = zip(total, actual).map { $0 + $1 }
                }
                var area = line(curve, mapY: y); area.addLine(to: CGPoint(x: size.width, y: zero)); area.addLine(to: CGPoint(x: 0, y: zero)); area.closeSubpath()
                context.fill(area, with: .color(color.opacity(0.18)))
                context.stroke(line(curve, mapY: y), with: .color(color), lineWidth: 0.7)
                let px = size.width * CGFloat(min(max(log(b.frequency / 20) / log(1000), 0), 1))
                let py = y(b.gain)
                context.fill(Path(ellipseIn: CGRect(x: px - 2.5, y: py - 2.5, width: 5, height: 5)), with: .color(color))
            }
            if !bypassed, let movement = reading?.spectralMove, movement.count == total.count {
                total = zip(total, movement).map { $0 + $1 }
            }
            context.stroke(line(total, mapY: y), with: .color(bypassed ? .gray : .yellow), lineWidth: 1.2)
        }
    }
}

@MainActor
private struct PrismWorkspaceEditor: View {
    let session: Session
    let row: PrismWorkspaceRow
    let instance: PrismEQInstance
    @ObservedObject var model: PrismEQModel
    @ObservedObject var reference: PrismWorkspaceReference
    @State private var reader = PrismFaceLive()
    @State private var hud: Int?
    @State private var sketch = false
    @State private var sketchGate = PressGate()
    @GestureState private var sketchDragging = false
    @State private var points: [CGPoint] = []
    @State private var pending: [PrismFitBand]?
    @State private var patchAtFit: PrismPatch?
    @State private var request = UUID()
    @State private var active = false
    @State private var status = ""
    @State private var fileReference: [Float]?
    @State private var learner = PrismMatchLearner(frequencies: PrismFace.grid)
    @State private var lastRevision: UInt64 = 0
    @State private var learning = false
    @State private var busy = false

    private let clock = Timer.publish(every: 0.12, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 2) {
            ScrollView(.horizontal) {
                HStack(spacing: 9) {
                    Text(row.title).font(.system(size: 12, weight: .semibold))
                    Button("Add band") { if !model.inGesture { _ = model.addBand(frequency: 1000, gain: 0) } }
                    if let b = hud, instance.model.patch.bands.indices.contains(b), instance.model.patch.bands[b].used {
                        Menu("Shape") {
                            ForEach(PrismShape.allCases, id: \.rawValue) { shape in
                                Button { if !model.inGesture && model.patch.bands[b].used { model.setBand(b, "Shape") { $0.shape = shape } } } label: {
                                    HStack(spacing: 5) {
                                        Canvas { c, size in
                                            let pts = PrismFace.shapeGlyph(shape.rawValue, in: CGRect(origin: .zero, size: size))
                                            var p = Path(); p.addLines(pts); c.stroke(p, with: .color(.primary), lineWidth: 1.4)
                                        }.frame(width: 24, height: 13)
                                        Text(shape.label)
                                    }
                                }
                            }
                        }
                    }
                    Menu("Analyzer") {
                        ForEach(Array(["Off", "Pre", "Post", "Pre + Post"].enumerated()), id: \.offset) { index, label in
                            Button(label) { if !model.inGesture { model.update(label: "Analyzer") { $0.analyzer = index } } }
                        }
                    }
                    // Output gain and the other output parameters already have the native meter's HUD.
                    // Reuse that sole gesture owner: a second SwiftUI slider could start an overlapping undo.
                    Text("Output: tap meter").foregroundStyle(FaceTone.ink2.prismColor)
                    Button(sketch ? "Cancel Sketch" : "EQ Sketch") {
                        guard !model.inGesture else { return }; learning = false; points.removeAll(); sketch.toggle()
                    }.disabled(pending != nil || busy)
                    if sketch { Button("Fit sketch") { finishSketch() }.disabled(points.count < 2 || busy) }
                    if let _ = fileReference {
                        Button(learning ? "Finish Match" : "Learn Match") {
                            guard !model.inGesture else { return }
                            if learning { finishMatch() }
                            else { learner.reset(); lastRevision = 0; learning = true; status = "Play this track while learning" }
                        }.disabled(busy || sketch || pending != nil)
                    }
                    if pending != nil {
                        Button("Apply bands") { applyFit() }
                        Button("Discard") { pending = nil; patchAtFit = nil; status = "" }
                    }
                    Menu("Presets") {
                        ForEach(session.stockFactoryPresets(for: row.id)) { p in
                            Button(p.name) { if !model.inGesture { session.loadStockFactoryPreset(p, instance: row.id) } }
                        }
                        ForEach(session.pluginPresets(for: row.id)) { p in
                            Button(p.name) { if !model.inGesture { session.loadPluginPreset(p, instance: row.id) } }
                        }
                    }
                    Text("Select EQ, then drop preset or audio here").font(.system(size: 10)).foregroundStyle(FaceTone.ink2.prismColor)
                }.font(.system(size: 11)).padding(.horizontal, 6)
            }.frame(height: 33)
            if !status.isEmpty {
                Text(status).font(.system(size: 10)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
            }
            ZStack {
                NativeFaceRepresentable(make: {
                    PrismFaceSource(instance, live: reader, collisions: {
                        if let channel = session.project.allChannels.first(where: { $0.id == row.channel }),
                           let slot = channel.rack.slot(withInstance: row.id), !slot.slot.bypassed, !channel.rack.bypassesSlot(at: slot.index) {
                            return reference.mask(id: row.id, reading: reader.reading(instance))
                        }
                        return []
                    })
                }, session: session, mover: nil, onHUDChange: { hud = $0 }, suspended: sketch || pending != nil)
                if let pending, let original = patchAtFit {
                    PrismWorkspacePlot(patch: fitPatch(pending, original), rate: instance.processor.tap.sampleRate, reading: nil, mask: [], bypassed: false)
                        .background(FaceTone.graph.prismColor)
                        .accessibilityLabel("Preview of proposed EQ response")
                } else if sketch {
                    Canvas { c, size in
                        c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(FaceTone.graph.prismColor))
                        let zero = size.height / 2
                        for f in [50.0, 100, 200, 500, 1000, 2000, 5000, 10000] {
                            let x = size.width * CGFloat(log(f / 20) / log(1000))
                            var g = Path(); g.move(to: CGPoint(x: x, y: 0)); g.addLine(to: CGPoint(x: x, y: size.height))
                            c.stroke(g, with: .color(FaceTone.grid.prismColor), lineWidth: 1)
                        }
                        var g = Path(); g.move(to: CGPoint(x: 0, y: zero)); g.addLine(to: CGPoint(x: size.width, y: zero))
                        c.stroke(g, with: .color(FaceTone.ink2.prismColor), lineWidth: 1)
                        var p = Path()
                        for (i, pt) in points.enumerated() {
                            let xy = CGPoint(x: pt.x * size.width, y: pt.y * size.height)
                            if i == 0 { p.move(to: xy) } else { p.addLine(to: xy) }
                        }
                        c.stroke(p, with: .color(.yellow), lineWidth: 2)
                    }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .updating($sketchDragging) { _, active, _ in active = true }
                        .onChanged { value in
                            guard sketchGate.admit(value.startLocation) else { return }
                            // Use normalized coordinates from the overlay's measured bounds.
                            if sketchSize.width > 0, sketchSize.height > 0, points.count < 4096 {
                                points.append(CGPoint(x: min(max(value.location.x / sketchSize.width, 0), 1),
                                                      y: min(max(value.location.y / sketchSize.height, 0), 1)))
                            }
                        }.onEnded { value in _ = sketchGate.end(value.startLocation) })
                    .onChange(of: sketchDragging) { if !$0 { sketchGate.reset() } }
                    .onDisappear { sketchGate.reset() }
                    .background(GeometryReader { g in Color.clear.onAppear { sketchSize = g.size }.onChange(of: g.size) { sketchSize = $0 } })
                    .accessibilityLabel("Draw EQ response from bass to treble")
                }
            }.clipped()
        }
        .onAppear { active = true }
        .onDisappear { active = false; request = UUID(); learning = false }
        .onReceive(clock) { _ in
            guard learning, let fileReference else { return }
            let frame = reader.reading(instance)
            guard frame.fresh, frame.revision != lastRevision else { return }
            lastRevision = frame.revision
            learner.add(reference: fileReference, current: frame.rawPre)
            status = "Match: \(learner.frames) input frames learned"
            if learner.frames >= 40 { finishMatch() }
        }
        .onDrop(of: FileDrop.types, isTargeted: nil, perform: drop)
    }
    @State private var sketchSize = CGSize.zero

    private func finishSketch() {
        guard !model.inGesture else { return }
        let range = instance.model.patch.displayRange
        let target = PrismSketch.target(points.map { (frequency: 20 * pow(1000, Double($0.x)), gain: (1 - 2 * Double($0.y)) * range) })
        sketch = false; points = []
        fit(target, label: "Sketch")
    }

    private func finishMatch() {
        learning = false
        guard learner.frames >= 3, let target = learner.target(smoothing: 0.33, amount: 1, limit: 12) else {
            status = "Not enough live input. Play your track and learn again."; return
        }
        fit(target, label: "Match")
    }

    private func fit(_ target: [Double], label: String) {
        let key = UUID(); request = key; busy = true; pending = nil
        patchAtFit = instance.model.patch; status = "Fitting \(label)…"
        DispatchQueue.global(qos: .userInitiated).async {
            let bands = PrismFit.fit(target, maxBands: 12)
            DispatchQueue.main.async {
                guard active, request == key else { return }
                busy = false; pending = bands; status = "Review: \(bands.count) bands. Apply replaces existing bands in one undo step."
            }
        }
    }

    private func applyFit() {
        guard let pending, let patchAtFit, instance.model.patch == patchAtFit,
              session.engine.stockInstance(for: row.id) === instance, !instance.model.inGesture else {
            status = "EQ changed; fit again before applying."; self.pending = nil; return
        }
        guard patchAtFit.gainScale > 0 else { status = "Set Gain Scale above zero before fitting"; return }
        instance.model.load(fitPatch(pending, patchAtFit), label: "Apply EQ curve")
        self.pending = nil; self.patchAtFit = nil; status = "Applied"
    }

    private func fitPatch(_ bands: [PrismFitBand], _ base: PrismPatch) -> PrismPatch {
        var patch = base
        patch.bands = bands.map(\.band) + Array(repeating: PrismBand(), count: PrismPatch.bandCount - bands.count)
        // Fit is measured at unity scale; keep the existing global gain scale.
        for i in 0..<bands.count {
            if patch.gainScale > 0.0001 { patch.bands[i].gain *= 100 / patch.gainScale }
        }
        patch.sanitize()
        return patch
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard !model.inGesture, active else { return false }
        let files = FileDrop.holdsFiles(providers)
        let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) })
        guard files || provider != nil else { return false }
        let key = UUID()
        request = key; busy = true; learning = false; pending = nil; patchAtFit = nil; sketch = false
        status = "Receiving drop for " + row.title
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) {
            if accepts(key), busy { request = UUID(); busy = false; status = "Drop timed out; try again" }
        }
        if files {
            FileDrop.load(providers) { urls in
                guard accepts(key) else { return }
                if let url = urls.first { analyze(url, payload: nil, key: key) }
                else { busy = false; status = "No usable audio file was dropped" }
            }
            return true
        }
        _ = provider?.loadObject(ofClass: NSString.self) { object, _ in
            let string = object as? String
            DispatchQueue.main.async {
                guard accepts(key) else { return }
                guard let string else { busy = false; status = "Drop could not be read"; return }
                if string.hasPrefix(PrismWorkspacePreset.prefix) {
                    busy = false
                    guard !model.inGesture else { status = "Finish your current EQ edit first"; return }
                    let id = String(string.dropFirst(PrismWorkspacePreset.prefix.count))
                    if let p = session.pluginPresets(for: row.id).first(where: { $0.id == id }) {
                        session.loadPluginPreset(p, instance: row.id); status = "Preset loaded"
                    } else if let p = session.stockFactoryPresets(for: row.id).first(where: { $0.id == id }) {
                        session.loadStockFactoryPreset(p, instance: row.id); status = "Preset loaded"
                    } else { status = "Preset not available for this EQ" }
                } else if let payload = DragPayload.decode(string), payload.kind == .sample {
                    payload.readied { ready in
                        guard accepts(key) else { return }
                        if let url = ready.fileURL { analyze(url, payload: ready, key: key) }
                        else { busy = false; status = "No usable reference audio" }
                    }
                } else { busy = false; status = "Drop a PRISM preset or an audio file" }
            }
        }
        return true
    }

    private func accepts(_ key: UUID) -> Bool {
        active && key == request && session.engine.stockInstance(for: row.id) === instance
    }

    private func analyze(_ url: URL, payload: DragPayload?, key: UUID) {
        guard accepts(key) else { return }
        fileReference = nil; status = "Reading reference audio…"
        DispatchQueue.global(qos: .userInitiated).async {
            let result: [Float]?
            if let payload { result = payload.withScope { PrismWorkspaceFile.spectrum(url) } }
            else { result = PrismWorkspaceFile.spectrum(url) }
            DispatchQueue.main.async {
                guard accepts(key) else { return }
                busy = false; fileReference = result
                status = result == nil ? "No usable reference audio" : "Reference ready. Play the track and choose Learn Match."
            }
        }
    }

}

enum PrismWorkspacePreset {
    static let prefix = "dawbreaker.prismPreset:"
    static func provider(_ id: String) -> NSItemProvider {
        NotificationCenter.default.post(name: DragPayload.dragBegan, object: nil)
        return NSItemProvider(object: (prefix + id) as NSString)
    }
}

private enum PrismWorkspaceFile {
    static func spectrum(_ url: URL) -> [Float]? {
        guard ImportLimits.refusal(url, kind: .audio) == nil,
              let file = try? AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false),
              file.length > 0 else { return nil }
        let n = 4096
        let rate = file.processingFormat.sampleRate
        let channels = Int(file.processingFormat.channelCount)
        guard rate > 0, channels > 0, channels <= 32,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(n)) else { return nil }
        let fft = KitFFT(size: n)
        let hann = (0..<n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n - 1))) }
        let windows = min(96, max(1, Int(file.length / Int64(n))))
        var sums = Array(repeating: 0.0, count: PrismFace.points)
        var used = 0
        for i in 0..<windows {
            file.framePosition = max(0, file.length - Int64(n)) * Int64(i) / Int64(max(windows - 1, 1))
            guard (try? file.read(into: buffer, frameCount: AVAudioFrameCount(n))) != nil,
                  let data = buffer.floatChannelData else { continue }
            let count = Int(buffer.frameLength)
            guard count > 0 else { continue }
            var powers = Array(repeating: 0.0, count: PrismFace.points)
            for ch in 0..<channels {
                var samples = Array(repeating: Float(0), count: n)
                for j in 0..<count { samples[j] = data[ch][j] }
                let spectrum = PrismFaceLive.calibratedSpectrum(samples, hann: hann, fft: fft, rate: rate, tilt: 0, frequencies: PrismFace.grid)
                for k in spectrum.indices { powers[k] += pow(10, Double(spectrum[k]) / 10) / Double(channels) }
            }
            guard (powers.max() ?? 0) > 1e-8 else { continue }
            for k in sums.indices { sums[k] += powers[k] }
            used += 1
        }
        guard used > 0 else { return nil }
        return sums.map { Float(10 * log10(max($0 / Double(used), 1e-12))) }
    }
}

struct PrismPresetDragModifier: ViewModifier {
    let id: String?
    @ViewBuilder func body(content: Content) -> some View {
        if let id { content.onDrag { PrismWorkspacePreset.provider(id) } }
        else { content }
    }
}
