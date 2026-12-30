// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import SwiftUI

// MARK: - The mixer's shared parts (UI/AltMixer.swift)
//
// MixerStripScroller: the row of strips (scrolls both ways, one axis at a time), each with its
// folder rail, built ahead of time (MixerWarm), movable by its name plate, a Shift-drop target,
// and with live meters only while on screen (MixerViewportBox). A scroll redraws no strip: it
// changes only the cells of the strips coming into or leaving the screen (MixerStripCell). MixerMasterScroll: the master's
// own up / down scroll beside it. ClipTile, the strip menu and its prompts.
// Nothing here watches the session: the mixer view builds a `MixerLayout` (Model/MixerModel.swift)
// and each strip redraws only when its own state changes.

/// One strip's place in the mixer's row: whether the strip is built yet (MixerWarm) and whether
/// its meters are live (on screen). Each strip watches only its own cell, so a scroll that
/// brings a strip in or out changes that strip's cell and redraws nothing else.
final class MixerStripCell: ObservableObject {
    @Published private(set) var built: Bool
    /// What this strip's meter leaves watch (MeterGate, UI/MeterLeaves.swift).
    let meters = MeterShownFlag()
    init(built: Bool) { self.built = built }
    func build() { if !built { built = true } }
}

/// The mixer row's strips and what is on screen (Model/MixerModel.swift › MixerScrollPlan).
/// Never publishes: a scroll step changes only the cells of the strips at the screen's edges.
final class MixerViewportBox: ObservableObject {
    private var plan = MixerScrollPlan()
    private var ids: [UUID] = []
    private var cells: [UUID: MixerStripCell] = [:]
    private var eager = true
    private var lead = 0.0, pitch = 0.0
    private var pendingViewport: (minX: Double, width: Double)?
    private var viewportUpdateQueued = false

    /// The strip's cell (made the first time it is asked for: built at once in a lazy row or
    /// among the first strips on screen, else built later by `warmNext`).
    func cell(_ id: UUID, index: Int, firstBuilt: Int) -> MixerStripCell {
        if let c = cells[id] { return c }
        let c = MixerStripCell(built: !eager || index < firstBuilt)
        cells[id] = c
        return c
    }

    /// The row as drawn. Called while the row's body is built, so it changes no cell there; the
    /// cells follow on the next turn of the main loop.
    func configure(ids: [UUID], eager: Bool, lead: Double, pitch: Double) {
        guard ids != self.ids || eager != self.eager || lead != self.lead || pitch != self.pitch else { return }
        self.ids = ids
        self.eager = eager
        self.lead = lead; self.pitch = pitch
        let kept = Set(ids)
        cells = cells.filter { kept.contains($0.key) }
        DispatchQueue.main.async { [weak self] in self?.sync() }
    }

    private func sync() {
        // Every strip has its cell from here on (a lazy row makes them as strips come into sight).
        for id in ids where cells[id] == nil { cells[id] = MixerStripCell(built: !eager) }
        let built = ids.map { cells[$0]?.built ?? !eager }
        for i in plan.configure(built: built, lead: lead, pitch: pitch) { cells[ids[i]]?.build() }
        for (i, id) in ids.enumerated() { cells[id]?.meters.set(plan.isLive(i)) }
    }

    /// The scroll view's offset and width (UI/AxisLockedScroll.swift).
    func scrolled(minX: Double, width: Double) {
        // UIKit can report several offsets during one layout pass. Coalesce them before
        // publishing cell changes so a fling cannot repeatedly construct intermediate strips.
        pendingViewport = (minX, width)
        guard !viewportUpdateQueued else { return }
        viewportUpdateQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.viewportUpdateQueued = false
            guard let pending = self.pendingViewport else { return }
            self.pendingViewport = nil
            self.applyViewport(minX: pending.minX, width: pending.width)
        }
    }

    private func applyViewport(minX: Double, width: Double) {
        let c = plan.scrolled(minX: minX, width: width)
        guard !c.isEmpty else { return }
        for i in c.meterOff where i < ids.count { cells[ids[i]]?.meters.set(false) }
        for i in c.build where i < ids.count { cells[ids[i]]?.build() }
        for i in c.meterOn where i < ids.count { cells[ids[i]]?.meters.set(true) }
    }

    /// Builds the next strip ahead of time; false once every strip is built.
    func warmNext() -> Bool {
        guard eager, let i = plan.warmNext() else { return false }
        if i < ids.count { cells[ids[i]]?.build() }
        return true
    }
}

/// A strip, or the empty place it holds until it is built (MixerWarm). Its meters are live
/// only while it is on screen (the cell's MeterShownFlag, read by every MeterGate inside).
private struct MixerStripSlot<Strip: View>: View {
    @ObservedObject var cell: MixerStripCell
    let width: CGFloat
    let placeholderHeight: CGFloat
    let strip: () -> Strip
    var body: some View {
        if cell.built {
            strip().environment(\.meterShown, cell.meters)
        } else {
            Color.clear.frame(width: width, height: placeholderHeight)
        }
    }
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
    /// Screen points per content point (1: the strips are drawn at their own size).
    let scale: CGFloat
    /// A strip not built yet (MixerWarm) holds its place this tall.
    let placeholderHeight: CGFloat
    let strip: (MixerStripState, ChannelMeter) -> Strip
    let empty: () -> Empty
    @EnvironmentObject private var clock: DisplayClock      // never publishes (meters only)
    @SessionRef private var session: Session
    /// Each strip's cell (built yet, meters live), changed by the scroll and MixerWarm; never publishes.
    @StateObject private var viewport = MixerViewportBox()
    /// The always-shown scroll bars' boxes (UI/ShownScrollBar.swift): only the bars watch them,
    /// so a scroll step redraws the two thumbs and no strip.
    @State private var barX = ScrollSpanBox()
    @State private var barY = ScrollSpanBox()

    init(layout: MixerLayout, stripWidth: CGFloat, spacing: CGFloat, alignment: VerticalAlignment, rail: MixerRailStyle,
         scale: CGFloat = 1, placeholderHeight: CGFloat = 1,
         @ViewBuilder strip: @escaping (MixerStripState, ChannelMeter) -> Strip, @ViewBuilder empty: @escaping () -> Empty) {
        self.layout = layout
        self.stripWidth = stripWidth
        self.spacing = spacing
        self.alignment = alignment
        self.rail = rail
        self.scale = scale
        self.placeholderHeight = placeholderHeight
        self.strip = strip
        self.empty = empty
    }

    var body: some View {
        // Keep the horizontal bar above the strips, away from the system home indicator.
        // Its own row keeps it clear of folder bands, controls and the vertical bar.
        // The outer vertical insets replace the content's old vertical padding.
        VStack(spacing: 0) {
            ShownScrollBar(box: barX, axis: .horizontal)
                .padding(.leading, MixerSpacing.edge + 4)
                .padding(.trailing, ShownScrollBar.room)
                .padding(.top, MixerSpacing.edge)
            HStack(spacing: 0) {
                strips
                ShownScrollBar(box: barY, axis: .vertical)
            }
            .padding(.bottom, MixerSpacing.edge)
        }
    }

    private var strips: some View {
        let count = layout.strips.count
        return GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView([.horizontal, .vertical], showsIndicators: false) {
                    // A 2-D ScrollView centres content smaller than itself; the min frame pins the
                    // first strip to the left edge (and the strips to the top) instead.
                    row(viewportWidth: geo.size.width)
                        .padding(.horizontal, MixerSpacing.edge)
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
                        .modifier(MixerWarmup(count: count, viewport: viewport))
                        // Up / down or left / right, never diagonal; reports what is on screen.
                        .scrollLockedToOneAxis(viewport: viewport)
                        // Strips slide under a still trackpad pointer: no hover effects on them.
                        .noPointerHover()
                        // Dragging a strip to the mixer's left / right edge scrolls it.
                        .mixerReorderScrollHost(session.trackReorder, scale: scale)
                        .feedsScrollBars(x: barX, y: barY)
                }
                .scrollHeldDuringTrackReorder(session.trackReorder)
                .modifier(HoldMixerScrollDuringSwitchSwipe(box: session.switchSwipe))
                .bouncesOnlyWhereItScrolls()
                // A new, searched or picked track: its strip scrolls into view (Model/TrackFocus.swift).
                // Read with onReceive, so asking never redraws the row; scrolled on the next turn
                // of the main loop, after a new track's strip is in the row.
                .onReceive(session.trackReveal.$serial.dropFirst()) { _ in reveal(session.trackReveal.id, proxy, animated: true) }
                // The mixer opens on the focused track's strip.
                .onAppear { reveal(session.selectedChannelID, proxy, animated: false) }
            }
        }
    }

    private func reveal(_ id: UUID?, _ proxy: ScrollViewProxy, animated: Bool) {
        guard let id else { return }
        DispatchQueue.main.async {
            if animated { Motion.run(.panel) { proxy.scrollTo(id) } } else { proxy.scrollTo(id) }
        }
    }

    private func row(viewportWidth: CGFloat) -> some View {
        let eager = MixerWarm.eager(count: layout.strips.count)
        let first = MixerWarm.firstBuilt(viewportWidth: Double(viewportWidth), stripWidth: Double(stripWidth + spacing), count: layout.strips.count)
        viewport.configure(ids: layout.strips.map(\.id), eager: eager, lead: Double(MixerSpacing.edge), pitch: Double(stripWidth + spacing))
        var colors: [UUID: TrackColor] = [:]
        for s in layout.strips { colors[s.id] = s.color }
        return MixerStripRow(eager: eager, alignment: alignment, spacing: spacing) {
            ForEach(Array(layout.strips.enumerated()), id: \.element.id) { i, s in
                VStack(spacing: 0) {
                    // The folder bands over the strip (every strip the same height).
                    MixerFolderRail(bands: layout.bands[s.id] ?? [], depth: layout.depth, width: stripWidth,
                                    level: rail.level, gap: rail.gap, bridge: rail.bridge, inset: rail.inset, colors: colors)
                    // Built ahead of time (MixerWarm), or holding its place until then.
                    MixerStripSlot(cell: viewport.cell(s.id, index: i, firstBuilt: first), width: stripWidth,
                                   placeholderHeight: placeholderHeight) { strip(s, clock.meter(s.id)) }
                }
                // Hold a track's name plate, then drag sideways: it moves. Returns aren't
                // in the track order.
                .modifier(MixerStripReorder(id: s.id, on: !s.isReturn, box: session.trackReorder, scale: scale))
                // A Shift-dragged plug-in or channel strip let go here lands on it.
                .trackDropTarget(s.id, in: session.trackTargets)
            }
            if layout.strips.isEmpty { empty() }
        }
        .coordinateSpace(name: SwitchSwipeSpace.mixer)
    }
}

/// Only this wrapper watches swipe start/end. Individual keys and meters do not redraw for
/// every crossed channel, and the scroll view resumes as soon as the swipe ends.
private struct HoldMixerScrollDuringSwitchSwipe: ViewModifier {
    @ObservedObject var box: SwitchSwipeBox
    func body(content: Content) -> some View { content.scrollDisabled(box.active) }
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
    /// Its always-shown up / down bar (UI/ShownScrollBar.swift), level with the strips' one.
    @State private var barY = ScrollSpanBox()

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: railHeight)
                    master()
                }
                .padding(.horizontal, MixerSpacing.edge)
                .stillWhileKnobsTurn()
                .reportsScrollMotion()
                .noPointerHover()
                .feedsScrollBars(x: nil, y: barY)
            }
            .bouncesOnlyWhereItScrolls()
            ShownScrollBar(box: barY, axis: .vertical)
        }
        // Match the strip viewport below the relocated horizontal bar.
        .padding(.top, ShownScrollBar.room + MixerSpacing.edge)
        .padding(.bottom, MixerSpacing.edge)
    }
}

// MARK: - Clip tile

/// The selected / last region's preview; tap opens it in the matching editor. Hold, then drag
/// it onto another strip's tile to copy the clip to that track (UI/MixerClipDrag.swift).
struct ClipTile: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @AppStorage(MIDIPreviewColors.mixerKey) private var multibandMIDI = true
    @AppStorage(MIDIPreviewColors.mixerAudioKey) private var multibandAudio = true
    let trackID: UUID
    let kind: TrackKind
    let color: TrackColor
    let clip: MixerClipPreview?
    /// An armed audio track: while a take records, the tile shows it coming in (UI/LiveTakeViews.swift).
    var armedAudio = false
    var midiPlaybackSpans: [MixerClipSpan] = []
    var midiPlaybackEnabled = true
    @Environment(\.meterShown) private var viewport
    @State private var playingClip: MixerClipPreview? = nil
    @SessionRef private var session: Session
    // DisplayClock itself does not publish; its TransportPositionBox updates the
    // Core Animation line only, never the whole mixer strip or clip preview.
    @EnvironmentObject private var clock: DisplayClock

    var body: some View {
        // Only this tile's own look (MixerClipDrag.watch): a clip drag redraws the held tile and
        // the one under the finger, never every strip.
        let look = MixerClipDrag.shared.watch(track: trackID, kind: kind)
        Watching(look) { tile(look.state, clip: playingClip ?? clip) }
            .onReceive(clock.playheadPosition.$value) { updatePlayingClip($0) }
            .onChange(of: midiPlaybackSpans) { _ in updatePlayingClip(clock.position.value, force: true) }
            .onChange(of: midiPlaybackEnabled) { _ in updatePlayingClip(clock.position.value, force: true) }
            .onReceive(viewport.$on) { on in
                if on { updatePlayingClip(clock.position.value, force: true, visible: true) }
                else if playingClip != nil { playingClip = nil }
            }
            .onChange(of: clip) { _ in updatePlayingClip(clock.position.value, force: true) }
    }

    /// Only region changes publish view state; the existing CA clock moves the white line.
    /// A muted/solo-suppressed track or a gap has no moving preview.
    private func updatePlayingClip(_ t: TransportTelemetry, force: Bool = false, visible: Bool? = nil) {
        guard visible ?? viewport.on, kind == .midi, midiPlaybackEnabled, t.playing else {
            if playingClip != nil { playingClip = nil }
            return
        }
        let beat = t.positionBeats
        let id = MixerClipSpan.active(at: beat, in: midiPlaybackSpans)?.regionID
        guard force || id != playingClip?.regionID else { return }
        let next = id.flatMap { session.project.track(trackID)?.region($0) }.map { session.mixerClipPreview($0) }
        if next != playingClip { playingClip = next }
    }

    private func tile(_ state: MixerClipTileState, clip: MixerClipPreview?) -> some View {
        Button {
            guard !MixerClipDrag.shared.tapBlocked, let c = clip else { return }
            session.openClipInEditor(trackID: trackID, regionID: c.regionID)
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Hardware.rail.opacity(0.76))
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Hardware.hairline, lineWidth: 1))
                // A clip drag: the held tile and the tile under the finger show it on their own edge.
                switch state {
                case .idle: EmptyView()
                case .lifted: RoundedRectangle(cornerRadius: 2).strokeBorder(Hardware.accent, lineWidth: 2)
                case .accepts: RoundedRectangle(cornerRadius: 2).strokeBorder(Analog.midiGreen, lineWidth: 2)
                case .refuses: RoundedRectangle(cornerRadius: 2).strokeBorder(Analog.recordRed, lineWidth: 2)
                }
                if case .refuses(let why) = state {
                    Text(why).font(.system(size: ShellType.floor, weight: .bold)).foregroundStyle(Analog.recordRed)
                } else if state == .accepts && clip == nil {
                    Text("COPY HERE").font(.system(size: ShellType.floor, weight: .bold)).foregroundStyle(Analog.midiGreen)
                } else if let c = clip {
                    picture(c)
                        .overlay {
                            if c.isMIDI && midiPlaybackEnabled && playingClip?.regionID == c.regionID {
                                // Independent channel, current playing region; no selection dependency.
                                // The notes remain static; only the line travels through the region.
                                LayerPlayhead(position: clock.position,
                                              scrollBeats: c.startBeats,
                                              pointsPerBeat: 1,
                                              lineWidth: 1,
                                              color: .white,
                                              clipLengthBeats: max(c.lengthBeats, 0.25))
                                    .allowsHitTesting(false)
                            }
                        }
                        .padding(3)
                } else {
                    Text("NO CLIP").font(.system(size: ShellType.floor, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                }
                if armedAudio && state == .idle { LiveTakeTile(trackID: trackID, tint: color.color) }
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
        return SpectralWaveHost(buffer: buffer, sampleRate: session.engine.sampleRate,
                                mode: multibandAudio ? .multiband : .classic) { _, spectrum in
        Canvas { ctx, size in
            if c.isMIDI {
                let lo = c.notes.map(\.pitch).min() ?? 48, hi = max((c.notes.map(\.pitch).max() ?? 72) + 1, lo + 8)
                let len = max(c.lengthBeats, 0.25)
                var paths = [Path](repeating: Path(), count: multibandMIDI ? MIDIPreviewBands.count : 1)
                for n in c.notes {
                    let x = CGFloat(n.start / len) * size.width
                    let y = size.height - CGFloat(n.pitch - lo + 1) / CGFloat(hi - lo + 1) * size.height
                    let band = multibandMIDI ? MIDIPreviewBands.band(n.pitch) : 0
                    paths[band].addRect(CGRect(x: x, y: y, width: max(3, CGFloat(n.length / len) * size.width), height: 2))
                }
                for i in paths.indices where !paths[i].isEmpty {
                    ctx.fill(paths[i], with: .color(multibandMIDI ? MIDIPreviewColors.palette[i] : tint))
                }
            } else if let buf = buffer, buf.frames > 0 {
                let cols = max(1, Int(size.width))
                var paths = [Path](repeating: Path(), count: 4)
                for x in 0..<cols {
                    let a = min(buf.frames - 1, x * buf.frames / cols)
                    let b = min(buf.frames, max(a + 1, (x + 1) * buf.frames / cols))
                    let span = buf.span(channel: 0, from: a, to: b)
                    guard !span.isEmpty else { continue }
                    let pk = CGFloat(min(1, max(abs(span.lo), abs(span.hi))))
                    let h = pk * size.height * 0.48
                    let rect = CGRect(x: CGFloat(x), y: size.height / 2 - h, width: 1, height: h * 2)
                    PreviewAudioBands.add(rect, mix: spectrum?.mix(from: a, to: b), to: &paths)
                }
                PreviewAudioBands.fill(ctx, paths: paths, fallback: tint)
            }
        }
        }
    }
}

// MARK: - Strip menu (Model/ChannelStripActions.swift)

/// The text prompts the strip menu opens (Rename, Save Patch, confirm Delete).
enum MixerStripPrompt: Identifiable, Equatable {
    case rename, savePatch, saveAudioDefault, delete
    var id: Self { self }
}

/// Right-click / two-finger tap on a mixer strip's name plate or level window. Built only when
/// the menu opens, so it may read the session.
/// Group ›: New Group (with the selected tracks when this strip is one of them), each group to
/// join (ticked: this channel's), No Group (Model/Session+MixGroups.swift).
struct MixerGroupMenu: View {
    let channelID: UUID
    @SessionRef private var session: Session

    var body: some View {
        let groups = session.project.mixGroups
        let current = session.project.mixGroup(of: channelID)?.id
        let targets = session.groupTargets(channelID)
        Menu {
            Button { session.newMixGroup(targets) } label: {
                Label(targets.count > 1 ? "New Group with \(targets.count) Channels" : "New Group", systemImage: "plus")
            }
            if !groups.isEmpty {
                Divider()
                ForEach(groups) { g in
                    Button { session.setMixGroup(targets, g.id) } label: {
                        if current == g.id { MenuCheckedLabel(g.name) } else { Text(g.name) }
                    }
                }
            }
            Divider()
            Button { session.setMixGroup(targets, nil) } label: { Text("No Group") }
                .disabled(!targets.contains { session.project.mixGroup(of: $0) != nil })
        } label: {
            Label("Group", systemImage: "square.stack.3d.up")
        }
    }
}

struct MixerStripMenu: View {
    let channelID: UUID
    @Binding var prompt: MixerStripPrompt?
    @SessionRef private var session: Session

    var body: some View {
        let t = session.project.track(channelID)
        let isMaster = session.project.master.id == channelID
        Button { prompt = .rename } label: { Label("Rename", systemImage: "pencil") }
            .disabled(isMaster)
        // Solo Safe: the channel keeps sounding while others are soloed (the master always does).
        if !isMaster, let t {
            // The narrow strip has four individual hit cells, not four 44pt-wide buttons.
            // These standard menu rows provide a larger, fully labelled way to act on it.
            Menu("Channel switches") {
                Button {
                    if let current = session.project.track(channelID) { session.setMute(channelID, !current.mute) }
                } label: { Label(t.mute ? "Unmute" : "Mute", systemImage: t.mute ? "speaker.wave.2" : "speaker.slash") }
                Button { session.pressSolo(channelID) } label: {
                    Label(t.solo ? "Unsolo" : "Solo", systemImage: "headphones")
                }
                if t.kind == .audio && t.stackKind == nil {
                    Button { session.toggleInputMonitoring(channelID) } label: {
                        Label("Input monitoring: \(MonitorKeyLook.accessibilityValue(session.monitorKeyState(t), hold: session.monitorHold))",
                              systemImage: "mic")
                    }
                }
                if t.kind.isTrack {
                    let armed = t.kind == .audio ? t.recordArmed : (session.recordArmed && session.selectedChannelID == channelID)
                    Button { session.select(channelID); session.toggleRecord() } label: {
                        Label(armed ? "Disarm Recording" : "Arm Recording", systemImage: "record.circle")
                    }
                }
            }
            Button { session.setSoloSafe([channelID], !t.soloSafe) } label: {
                Label(t.soloSafe ? "Solo Safe Off" : "Solo Safe", systemImage: t.soloSafe ? "checkmark.shield" : "shield")
            }
            Button { session.exclusiveSolo(channelID) } label: {
                Label(session.isExclusivelySoloed(channelID) ? "Unsolo" : "Exclusive Solo", systemImage: "speaker.wave.2")
            }
        }
        // Every channel can hold modulators: tracks, auxes and the master.
        if t != nil {
            Button { session.openModulationWindow(for: channelID) } label: { Label("Modulation…", systemImage: "waveform.path") }
        }
        if !isMaster, t != nil { MixerGroupMenu(channelID: channelID) }
        Divider()
        Button { session.copyChannelStrip(channelID) } label: { Label("Copy Channel Strip Setting", systemImage: "doc.on.doc") }
        Button { session.pasteChannelStrip(channelID) } label: { Label("Paste Channel Strip Setting", systemImage: "doc.on.clipboard") }
            .disabled(!session.canPasteChannelStrip)
        Button { prompt = .savePatch } label: { Label("Save Patch", systemImage: "square.and.arrow.down") }
        if t?.kind == .audio {
            Button { prompt = .saveAudioDefault } label: { Label("Save as Default…", systemImage: "star.square") }
        }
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
            .alert("Save as Default", isPresented: Binding(get: { prompt == .saveAudioDefault }, set: { if !$0 { prompt = nil } })) {
                TextField("Patch name", text: $text)
                Button("Save") { session.saveAudioPatchAsDefault(channelID, name: text); prompt = nil }
                Button("Cancel", role: .cancel) { prompt = nil }
            } message: {
                Text("Save this audio strip's effects, console, input and monitoring as the default for new audio tracks.")
            }
            .alert("Delete \(name)?", isPresented: Binding(get: { prompt == .delete }, set: { if !$0 { prompt = nil } })) {
                Button("Delete", role: .destructive) { session.deleteChannel(channelID); prompt = nil }
                Button("Cancel", role: .cancel) { prompt = nil }
            } message: { Text("Undo brings it back.") }
            .onChange(of: prompt) { p in if p == .rename || p == .savePatch || p == .saveAudioDefault { text = name } }
    }
}

extension View {
    func mixerStripPrompts(_ prompt: Binding<MixerStripPrompt?>, state: MixerStripState) -> some View {
        modifier(MixerStripPrompts(prompt: prompt, channelID: state.id, name: state.name, isStackMain: state.isStackMain))
    }
}

/// The level readout under a fader: "-∞" at the bottom.
enum StripLevel {
    static func text(_ dB: Double, signed: Bool = false) -> String {
        dB <= -119 ? "-∞" : String(format: signed ? "%+.1f" : "%.1f", dB)
    }
}
