// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import SwiftUI

// MARK: - What both mixers share (Classic UI/MixerView.swift, Alternate UI/AltMixer.swift)
//
// MixerStripScroller: the row of strips (scrolls both ways, one axis at a time), each with its
// folder rail, built ahead of time (MixerWarm), movable by its name plate, a Shift-drop target,
// and with live meters only while on screen (MixerViewportBox). MixerMasterScroll: the master's
// own up / down scroll beside it. ClipTile, the strip menu and its prompts.
// Nothing here watches the session: the mixer view builds a `MixerLayout` (Model/MixerModel.swift)
// and each strip redraws only when its own state changes.

/// Which strips are on screen (Model/MixerModel.swift › MixerViewport), published only when
/// that set changes, never per scroll step.
final class MixerViewportBox: ObservableObject {
    @Published private(set) var shown: ClosedRange<Int>? = nil
    private var lead = 0.0, pitch = 1.0, count = 0
    private var last: (minX: Double, width: Double)? = nil

    func configure(lead: Double, pitch: Double, count: Int) {
        guard lead != self.lead || pitch != self.pitch || count != self.count else { return }
        self.lead = lead; self.pitch = pitch; self.count = count
        if let l = last { update(minX: l.minX, width: l.width) }
    }

    /// The scroll view's offset and width (UI/AxisLockedScroll.swift).
    func scrolled(minX: Double, width: Double) {
        last = (minX, width)
        update(minX: minX, width: width)
    }

    private func update(minX: Double, width: Double) {
        let r = MixerViewport.visible(minX: minX, width: width, lead: lead, pitch: pitch, count: count)
        if r != shown { shown = r }
    }

    /// Before the first scroll report every strip counts as shown.
    func shows(_ i: Int) -> Bool { shown?.contains(i) ?? true }
}

extension ChannelMeter {
    /// A meter that never moves: what an off-screen strip's meters watch.
    static let resting = ChannelMeter()
}

/// Hands a strip its live meter while it is on screen and the resting one when it is not, so
/// strips scrolled away cost nothing per frame.
private struct MixerMeterGate<Content: View>: View {
    @ObservedObject var viewport: MixerViewportBox
    let index: Int
    let meter: ChannelMeter
    let content: (ChannelMeter) -> Content
    var body: some View { content(viewport.shows(index) ? meter : ChannelMeter.resting) }
}

/// The folder rail's sizes in one theme.
struct MixerRailStyle {
    /// One band's height and the gap under it.
    let level: CGFloat
    let gap: CGFloat
    /// How far a band reaches across the gap to the next strip; how far a folder's ends sit in.
    var bridge: CGFloat = 0
    var inset: CGFloat = 0
    func height(depth: Int) -> CGFloat { MixerFolderRail.height(depth: depth, level: level, gap: gap) }
}

/// Space around the mixer's row and the master column.
enum MixerSpacing {
    static let edge: CGFloat = 6
}

struct MixerStripScroller<Strip: View, Empty: View>: View {
    let layout: MixerLayout
    /// A strip's width on screen and the space between strips.
    let stripWidth: CGFloat
    let spacing: CGFloat
    let alignment: VerticalAlignment
    let rail: MixerRailStyle
    /// Screen points per content point (the Classic strips are drawn scaled).
    let scale: CGFloat
    /// A strip not built yet (MixerWarm) holds its place this tall.
    let placeholderHeight: CGFloat
    /// The Classic row's divider before the returns and NEW TRACK after the last strip.
    let edges: (Int) -> MixerRowEdges
    let strip: (MixerStripState, ChannelMeter) -> Strip
    let empty: () -> Empty
    @EnvironmentObject private var clock: DisplayClock      // never publishes (meters only)
    @SessionRef private var session: Session
    /// Strips built so far (MixerWarm: every strip exists before it is scrolled to).
    @State private var built = 0
    @StateObject private var viewport = MixerViewportBox()

    init(layout: MixerLayout, stripWidth: CGFloat, spacing: CGFloat, alignment: VerticalAlignment, rail: MixerRailStyle,
         scale: CGFloat = 1, placeholderHeight: CGFloat = 1, edges: @escaping (Int) -> MixerRowEdges = { _ in .none },
         @ViewBuilder strip: @escaping (MixerStripState, ChannelMeter) -> Strip, @ViewBuilder empty: @escaping () -> Empty) {
        self.layout = layout
        self.stripWidth = stripWidth
        self.spacing = spacing
        self.alignment = alignment
        self.rail = rail
        self.scale = scale
        self.placeholderHeight = placeholderHeight
        self.edges = edges
        self.strip = strip
        self.empty = empty
    }

    var body: some View {
        let count = layout.strips.count
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView([.horizontal, .vertical], showsIndicators: true) {
                    // A 2-D ScrollView centres content smaller than itself; the min frame pins the
                    // first strip to the left edge (and the strips to the top) instead.
                    row
                        .padding(MixerSpacing.edge)
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
                        .modifier(MixerWarmup(count: count, viewportWidth: geo.size.width, stripWidth: stripWidth + spacing, built: $built))
                        // Up / down or left / right, never diagonal; reports what is on screen.
                        .scrollLockedToOneAxis(viewport: viewport)
                        // Dragging a strip to the mixer's left / right edge scrolls it.
                        .mixerReorderScrollHost(session.trackReorder, scale: scale)
                }
                .scrollHeldDuringTrackReorder(session.trackReorder)
                // A new, searched or picked track: its strip scrolls into view (Model/TrackFocus.swift).
                // Read with onReceive, so asking never redraws the row; scrolled on the next turn
                // of the main loop, after a new track's strip is in the row.
                .onReceive(session.trackReveal.$serial.dropFirst()) { _ in reveal(session.trackReveal.id, proxy, animated: true) }
                // The mixer opens on the focused track's strip.
                .onAppear { reveal(session.selectedChannelID, proxy, animated: false) }
            }
        }
        .onAppear { configureViewport() }
        .onChange(of: count) { _ in configureViewport() }
    }

    private func reveal(_ id: UUID?, _ proxy: ScrollViewProxy, animated: Bool) {
        guard let id else { return }
        DispatchQueue.main.async {
            if animated { Motion.run(.panel) { proxy.scrollTo(id) } } else { proxy.scrollTo(id) }
        }
    }

    private var row: some View {
        let eager = MixerWarm.eager(count: layout.strips.count)
        var colors: [UUID: TrackColor] = [:]
        for s in layout.strips { colors[s.id] = s.color }
        return MixerStripRow(eager: eager, alignment: alignment, spacing: spacing) {
            ForEach(Array(layout.strips.enumerated()), id: \.element.id) { i, s in
                VStack(spacing: 0) {
                    // The folder bands over the strip (every strip the same height).
                    MixerFolderRail(bands: layout.bands[s.id] ?? [], depth: layout.depth, width: stripWidth,
                                    level: rail.level, gap: rail.gap, bridge: rail.bridge, inset: rail.inset, colors: colors)
                    if !eager || i < built {
                        MixerMeterGate(viewport: viewport, index: i, meter: clock.meter(s.id)) { m in strip(s, m) }
                    } else {
                        // Built in a moment (MixerWarm); holds the strip's place until then.
                        Color.clear.frame(width: stripWidth, height: placeholderHeight)
                    }
                }
                // Hold a track's name plate, then drag sideways: it moves (Logic). Returns aren't
                // in the track order.
                .modifier(MixerStripReorder(id: s.id, on: !s.isReturn, box: session.trackReorder, scale: scale))
                // A Shift-dragged plug-in or channel strip let go here lands on it.
                .trackDropTarget(s.id, in: session.trackTargets)
                .modifier(edges(i))
            }
            if layout.strips.isEmpty { empty() }
        }
    }

    private func configureViewport() {
        viewport.configure(lead: Double(MixerSpacing.edge), pitch: Double(stripWidth + spacing), count: layout.strips.count)
    }
}

/// A track strip slides while a track is dragged sideways; aux returns don't.
private struct MixerStripReorder: ViewModifier {
    let id: UUID
    let on: Bool
    let box: TrackReorderBox
    let scale: CGFloat
    func body(content: Content) -> some View {
        if on { content.trackReorderRow(id, axis: .horizontal, box: box, scale: scale) } else { content }
    }
}

/// The master's own up / down scroll, its top level with the strips under their folder rail.
struct MixerMasterScroll<Master: View>: View {
    let railHeight: CGFloat
    @ViewBuilder let master: () -> Master

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 0) {
                Color.clear.frame(height: railHeight)
                master()
            }
            .padding(MixerSpacing.edge)
            .stillWhileKnobsTurn()
            .reportsScrollMotion()
        }
    }
}

// MARK: - Clip tile

/// The selected / last region's preview; tap opens it in the matching editor. Hold, then drag
/// it onto another strip's tile to copy the clip to that track (UI/MixerClipDrag.swift).
struct ClipTile: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let trackID: UUID
    let kind: TrackKind
    let color: TrackColor
    let clip: MixerClipPreview?
    @SessionRef private var session: Session
    @ObservedObject private var drag = MixerClipDrag.shared

    var body: some View {
        let state = MixerClipTileState.of(track: trackID, kind: kind, source: drag.sourceTrack,
                                          sourceKind: drag.sourceKind, target: drag.targetTrack)
        Button {
            guard !MixerClipDrag.shared.tapBlocked, let c = clip else { return }
            session.select(trackID); session.selectedRegionID = c.regionID
            session.showEditor()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 2).fill(Hardware.shade(0.88))
                // A clip drag: the held tile and the tile under the finger show it on their own edge.
                switch state {
                case .idle: EmptyView()
                case .lifted: RoundedRectangle(cornerRadius: 2).strokeBorder(Hardware.accent, lineWidth: 2)
                case .accepts: RoundedRectangle(cornerRadius: 2).strokeBorder(Analog.midiGreen, lineWidth: 2)
                case .refuses: RoundedRectangle(cornerRadius: 2).strokeBorder(Analog.recordRed, lineWidth: 2)
                }
                if case .refuses(let why) = state {
                    Text(why).font(.system(size: 7, weight: .bold)).foregroundStyle(Analog.recordRed)
                } else if state == .accepts && clip == nil {
                    Text("COPY HERE").font(.system(size: 7, weight: .bold)).foregroundStyle(Analog.midiGreen)
                } else if let c = clip {
                    picture(c).padding(3)
                } else {
                    Text("NO CLIP").font(.system(size: 7, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                }
            }
        }
        .buttonStyle(.plain)
        .opacity(state == .lifted ? 0.7 : 1)
        .mixerClipDrag(track: trackID, kind: kind, region: clip?.regionID)
        .accessibilityLabel(clip.map { "Open \($0.name) in its editor" } ?? "No clip on this track")
        .accessibilityHint(clip == nil ? "" : "Touch and hold, then drag onto another track's clip to copy it there")
    }

    /// MIDI: the notes; audio: the clip's peaks per column (its WavePeaks, never the raw samples).
    private func picture(_ c: MixerClipPreview) -> some View {
        let tint = color.color
        let buffer: ClipBuffer? = c.isMIDI ? nil : session.project.track(trackID)?.region(c.regionID).flatMap { session.engine.playBuffer(for: $0) }
        return Canvas { ctx, size in
            if c.isMIDI {
                let lo = c.notes.map(\.pitch).min() ?? 48, hi = max((c.notes.map(\.pitch).max() ?? 72) + 1, lo + 8)
                let len = max(c.lengthBeats, 0.25)
                var path = Path()
                for n in c.notes {
                    let x = CGFloat(n.start / len) * size.width
                    let y = size.height - CGFloat(n.pitch - lo + 1) / CGFloat(hi - lo + 1) * size.height
                    path.addRect(CGRect(x: x, y: y, width: max(3, CGFloat(n.length / len) * size.width), height: 2))
                }
                ctx.fill(path, with: .color(tint))
            } else if let buf = buffer, buf.frames > 0 {
                let cols = max(1, Int(size.width))
                let step = max(1, buf.frames / cols)
                var path = Path()
                for x in 0..<cols {
                    let span = buf.span(channel: 0, from: x * step, to: min(buf.frames, (x + 1) * step))
                    guard !span.isEmpty else { continue }
                    let pk = CGFloat(min(1, max(abs(span.lo), abs(span.hi))))
                    let h = pk * size.height * 0.48
                    path.addRect(CGRect(x: CGFloat(x), y: size.height / 2 - h, width: 1, height: h * 2))
                }
                ctx.fill(path, with: .color(tint))
            }
        }
    }
}

// MARK: - Strip menu (Model/ChannelStripActions.swift)

/// The text prompts the strip menu opens (Rename, Save Patch, confirm Delete).
enum MixerStripPrompt: Identifiable, Equatable {
    case rename, savePatch, delete
    var id: Self { self }
}

/// Right-click / touch-and-hold on a mixer strip's name plate or level window. Built only when
/// the menu opens, so it may read the session.
struct MixerStripMenu: View {
    let channelID: UUID
    @Binding var prompt: MixerStripPrompt?
    @SessionRef private var session: Session

    var body: some View {
        let t = session.project.track(channelID)
        let isMaster = session.project.master.id == channelID
        Button { prompt = .rename } label: { Label("Rename", systemImage: "pencil") }
            .disabled(isMaster)
        Divider()
        Button { session.copyChannelStrip(channelID) } label: { Label("Copy Channel Strip Setting", systemImage: "doc.on.doc") }
        Button { session.pasteChannelStrip(channelID) } label: { Label("Paste Channel Strip Setting", systemImage: "doc.on.clipboard") }
            .disabled(!session.canPasteChannelStrip)
        Button { prompt = .savePatch } label: { Label("Save Patch", systemImage: "square.and.arrow.down") }
        let patches = session.savedPatches
        Menu("Load Patch") {
            if patches.isEmpty {
                Text("No saved patches")
            } else {
                ForEach(patches, id: \.name) { patch in
                    Button(patch.name) { session.loadChannelPatch(patch, onto: channelID) }
                }
                Divider()
                Menu("Delete Patch") {
                    ForEach(patches, id: \.name) { patch in
                        Button(patch.name, role: .destructive) { session.deleteChannelPatch(patch) }
                    }
                }
            }
            // Whole stacks (Model/TrackStackPatches.swift) come in as a new stack below this strip.
            let stacks = session.savedStackPatches
            if !stacks.isEmpty {
                Divider()
                Menu("Track Stacks") {
                    ForEach(stacks, id: \.name) { patch in
                        Button(patch.name) { session.loadStackPatch(patch, below: channelID) }
                    }
                    Divider()
                    Menu("Delete Track Stack Patch") {
                        ForEach(stacks, id: \.name) { patch in
                            Button(patch.name, role: .destructive) { session.deleteStackPatch(patch) }
                        }
                    }
                }
            }
        }
        Divider()
        if t?.hasActiveEffectPlugins == false && (t?.effectPluginCount ?? 0) > 0 {
            Button { session.setAllEffectPlugins(channelID, on: true) } label: { Label("Switch On All Effect Plug-ins", systemImage: "power") }
        } else {
            Button { session.setAllEffectPlugins(channelID, on: false) } label: { Label("Switch Off All Effect Plug-ins", systemImage: "power") }
                .disabled((t?.effectPluginCount ?? 0) == 0)
        }
        Button { session.removeInactivePlugins(channelID) } label: { Label("Remove Inactive Plug-ins", systemImage: "minus.circle") }
            .disabled(t?.hasInactiveEffectPlugins != true)
        Button { session.removeAllEffectPlugins(channelID) } label: { Label("Remove All Effect Plug-ins", systemImage: "xmark.circle") }
            .disabled((t?.effectPluginCount ?? 0) == 0)
        Button { session.removeAllSends(channelID) } label: { Label("Remove All Sends", systemImage: "arrow.uturn.right.circle") }
            .disabled(t?.hasSends != true)
        Divider()
        Button(role: .destructive) { session.resetChannelStrip(channelID) } label: { Label("Reset Channel Strip", systemImage: "arrow.counterclockwise") }
        Button(role: .destructive) { prompt = .delete } label: { Label("Delete", systemImage: "trash") }
            .disabled(!session.canDeleteChannel(channelID))
    }
}

private struct MixerStripPrompts: ViewModifier {
    @Binding var prompt: MixerStripPrompt?
    let channelID: UUID
    let name: String
    let isStackMain: Bool
    @SessionRef private var session: Session
    @State private var text = ""

    func body(content: Content) -> some View {
        content
            .alert("Rename channel", isPresented: Binding(get: { prompt == .rename }, set: { if !$0 { prompt = nil } })) {
                TextField("Name", text: $text)
                Button("Rename") { session.rename(channelID, text); prompt = nil }
                Button("Cancel", role: .cancel) { prompt = nil }
            }
            .alert("Save patch", isPresented: Binding(get: { prompt == .savePatch }, set: { if !$0 { prompt = nil } })) {
                TextField("Patch name", text: $text)
                Button("Save") { session.savePatch(channelID, name: text); prompt = nil }
                Button("Cancel", role: .cancel) { prompt = nil }
            } message: {
                Text(isStackMain
                     ? "Saves the whole stack as one track stack patch: the main and every subtrack with their instruments, MIDI FX, Audio FX, Efx Rack, console, sends, auxes and routing."
                     : "Saves this strip's instrument, MIDI FX, Audio FX and console settings.")
            }
            .alert("Delete \(name)?", isPresented: Binding(get: { prompt == .delete }, set: { if !$0 { prompt = nil } })) {
                Button("Delete", role: .destructive) { session.deleteChannel(channelID); prompt = nil }
                Button("Cancel", role: .cancel) { prompt = nil }
            } message: { Text("Undo brings it back.") }
            .onChange(of: prompt) { p in if p == .rename || p == .savePatch { text = name } }
    }
}

extension View {
    func mixerStripPrompts(_ prompt: Binding<MixerStripPrompt?>, state: MixerStripState) -> some View {
        modifier(MixerStripPrompts(prompt: prompt, channelID: state.id, name: state.name, isStackMain: state.isStackMain))
    }
}
