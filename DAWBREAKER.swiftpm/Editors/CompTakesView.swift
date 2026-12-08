// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Comp Takes… (an audio take folder's menu; rules in Model/SwipeComp.swift)
//
// Every take of the folder is a row, drawn over the whole folder. The stretches of each row that
// play are lit; the rest is dimmed. Swipe across a row and that stretch plays that take (snapped
// to the grid, one undo step); tap a row and the piece under the finger plays that take. The rows
// redraw from the project, so ⌘Z / a three-finger tap shows at once.

struct CompTakesView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    let request: Session.CompTakesRequest

    /// The row being swiped and the swipe's two ends (song beats), drawn while the finger is down.
    @State private var swipe: (take: Int, from: Double, to: Double)?
    @State private var pressGate = PressGate()

    static let rowHeight: CGFloat = 64

    private struct Folder {
        let pieces: [Region]
        let start: Double
        let end: Double
        var takes: [AudioTake] { pieces[0].takes }
        var length: Double { max(end - start, 1e-9) }
    }

    private var folder: Folder? {
        guard let t = session.project.track(request.trackID) else { return nil }
        let pieces = SwipeComp.family(of: request.regionID, in: t)
        guard let first = pieces.first, let last = pieces.last else { return nil }
        return Folder(pieces: pieces, start: first.startBeats, end: last.endBeats)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let f = folder {
                GeometryReader { g in
                    ScrollView(.vertical) {
                        VStack(spacing: 6) {
                            ForEach(Array(f.takes.enumerated()), id: \.element.id) { k, take in
                                row(f, k, take, width: g.size.width)
                            }
                        }
                    }
                    .scrollIndicators(.visible)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            } else {
                Spacer()
                Text("THE TAKE FOLDER IS GONE").font(Hardware.label(12)).foregroundStyle(Hardware.textSecondary)
                Spacer()
            }
        }
        .background(Hardware.popover.ignoresSafeArea())
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("COMP TAKES").font(Hardware.label(12)).kerning(1.5).foregroundStyle(Hardware.textPrimary)
                Text(folder?.pieces.first?.name ?? "").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            }
            Spacer()
            // A fixed slot, so nothing moves while a swipe is drawn.
            Text(readout).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                .frame(width: 320, alignment: .trailing).lineLimit(1)
            key("UNDO", enabled: session.history.canUndo) { session.undo() }
            key("DONE", enabled: true, filled: true) { session.compTakesRequest = nil }
        }
        .padding(.horizontal, 14)
        .frame(height: 56)
    }

    private var readout: String {
        guard let s = swipe, let f = folder else { return "SWIPE A TAKE TO PLAY IT THERE" }
        let lo = session.snapBeat(min(s.from, s.to)), hi = session.snapBeat(max(s.from, s.to))
        return "\(f.takes[safe: s.take]?.name ?? "") · \(barLabel(lo))–\(barLabel(hi))"
    }

    private func barLabel(_ beat: Double) -> String {
        let bpb = max(Double(session.project.timeSignature.beatsPerBar), 1)
        let bar = Int((beat / bpb).rounded(.down)) + 1
        let b = beat - Double(bar - 1) * bpb
        return String(format: "%d.%.2f", bar, b + 1)
    }

    private func key(_ title: String, enabled: Bool, filled: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Hardware.label(11)).kerning(1.2)
                .foregroundStyle(filled ? Hardware.accentInk : (enabled ? Hardware.textPrimary : Hardware.textDisabled))
                .padding(.horizontal, 14).frame(minWidth: 72, minHeight: 36)
                .background(RoundedRectangle(cornerRadius: 6).fill(filled ? Hardware.accent : Hardware.control))
                .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .shellKeyPress()
        .disabled(!enabled)
    }

    // MARK: A take's row

    private func row(_ f: Folder, _ k: Int, _ take: AudioTake, width: CGFloat) -> some View {
        let name = 120.0 as CGFloat
        let lane = max(width - name - 6, 40)
        return HStack(spacing: 6) {
            Text(take.name).font(Hardware.label(10)).kerning(0.8).foregroundStyle(Hardware.textPrimary)
                .lineLimit(2).frame(width: name, alignment: .leading)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6).fill(Hardware.rail)
                waveform(f, k, take)
                playsLayer(f, k, lane)
                if let s = swipe, s.take == k { swipeLayer(f, s, lane) }
            }
            .frame(width: lane, height: Self.rowHeight)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .gesture(drag(f, k, lane))
        }
    }

    /// The take drawn over the whole folder: the first piece switched to take k, stretched to the
    /// folder's span (every piece of a family keeps every take lined up, so this is exact).
    @ViewBuilder
    private func waveform(_ f: Folder, _ k: Int, _ take: AudioTake) -> some View {
        if let clipID = take.audioClipID, let buffer = session.engine.clips.buffer(for: clipID) {
            let whole: Region = {
                var r = f.pieces[0]
                r.activate(take: k)
                r.lengthBeats = f.end - f.start
                r.fadeInBeats = 0
                r.fadeOutBeats = 0
                return r
            }()
            RegionWaveformView(buffer: buffer, region: whole, tempo: session.project.tempo,
                               sampleRate: session.engine.sampleRate, color: Hardware.textPrimary)
                .allowsHitTesting(false)
        } else {
            Text("OFFLINE").font(Hardware.label(10)).foregroundStyle(Hardware.textDisabled)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Lit where this take plays, dimmed where another one does.
    private func playsLayer(_ f: Folder, _ k: Int, _ lane: CGFloat) -> some View {
        Canvas { ctx, s in
            for p in f.pieces {
                let x0 = x(p.startBeats, f, lane), x1 = x(p.endBeats, f, lane)
                let r = CGRect(x: x0, y: 0, width: max(1, x1 - x0), height: s.height)
                if p.activeTake == k {
                    ctx.fill(Path(r), with: .color(Hardware.accent.opacity(0.28)))
                    ctx.stroke(Path(r.insetBy(dx: 0.75, dy: 0.75)), with: .color(Hardware.accent), lineWidth: 1.5)
                } else {
                    ctx.fill(Path(r), with: .color(Hardware.popover.opacity(0.55)))
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func swipeLayer(_ f: Folder, _ s: (take: Int, from: Double, to: Double), _ lane: CGFloat) -> some View {
        let lo = max(session.snapBeat(min(s.from, s.to)), f.start), hi = min(session.snapBeat(max(s.from, s.to)), f.end)
        let x0 = x(lo, f, lane), x1 = x(hi, f, lane)
        return Rectangle().fill(Hardware.accent.opacity(0.45))
            .frame(width: max(2, x1 - x0), height: Self.rowHeight)
            .offset(x: x0)
            .allowsHitTesting(false)
    }

    private func x(_ beat: Double, _ f: Folder, _ lane: CGFloat) -> CGFloat {
        CGFloat((beat - f.start) / f.length) * lane
    }

    private func beat(_ x: CGFloat, _ f: Folder, _ lane: CGFloat) -> Double {
        f.start + Double(max(0, min(lane, x)) / max(lane, 1)) * f.length
    }

    /// A swipe follows the finger 1:1; a tap (no move) gives the piece under it to this take.
    private func drag(_ f: Folder, _ k: Int, _ lane: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                swipe = (k, beat(g.startLocation.x, f, lane), beat(g.location.x, f, lane))
            }
            .onEnded { g in
                defer { swipe = nil }
                guard pressGate.end(g.startLocation) else { return }
                let a = beat(g.startLocation.x, f, lane)
                if abs(g.translation.width) < 4 {
                    guard let p = f.pieces.first(where: { $0.startBeats <= a && $0.endBeats > a }), p.activeTake != k else { return }
                    session.swipeComp(trackID: request.trackID, regionID: p.id, take: k, from: p.startBeats, to: p.endBeats, snap: false)
                } else {
                    session.swipeComp(trackID: request.trackID, regionID: request.regionID, take: k, from: a, to: beat(g.location.x, f, lane))
                }
            }
    }
}

/// The Comp Takes window over the screen (`Session.compTakesRequest`). Attached once, at the root.
struct CompTakesSheet: ViewModifier {
    @EnvironmentObject var session: Session

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { session.compTakesRequest != nil },
                                           set: { if !$0 { session.compTakesRequest = nil } })) {
            if let q = session.compTakesRequest {
                CompTakesView(request: q)
                    .sessionScene(session)
                    .paletteScene()
            }
        }
    }
}
