// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - LOCKSMITH: the pop-up window (Shift-G, or the Tracks area's generator key)
//
//   ┌ ≡ LOCKSMITH   D MIN · project key ─────────────────────────── ✕ ┐
//   │  ·  A  E♭ ·  C    ·              TYPE        [ Neo Soul        ⌄ ]      │
//   │ G  ·  B♭  D  · F♯  ·             PROGRESSION ‹  12 / 248  ›  GENERATE  │
//   │  ·  sphere of note names  ·      COLOUR      Triads 7ths 9ths Full     │
//   │   E♭maj9 · Cm11 · Fm9 · B♭13     RHYTHM      [ Held ⌄ ]                 │
//   │   Drag the sphere onto a track   VOICING     Close Open Spread         │
//   │                                  LENGTH  4 · 8   OCTAVE −1 0 +1        │
//   │                                  BASS ●  HUMANIZE ●                     │
//   │                                  [ ▶ PREVIEW ]  [ PLACE AT PLAYHEAD ]   │
//   └────────────────────────────────────────────────────────────────────────┘
//
// The sphere spins slowly; its notes are the progression's chord tones spelled the way the
// chords are written (A♯ in a sharp key, B♭ in a flat one). A new progression (GENERATE, ‹ ›,
// TYPE, LENGTH) reshuffles the notes across the sphere; the other controls change the clip but
// keep the sphere's notes. While PREVIEW plays, the sounding chord's notes light up. Drag the
// sphere onto the tracks: the clip lands where it is dropped (Model/Session+ChordGenerator.swift).
// Narrow, the controls go under the sphere; short, they scroll.

enum ChordGeneratorGeometry {
    static let titleHeight: CGFloat = 44
    static let edge: CGFloat = 14
    static let gap: CGFloat = 12
    static let minimumSize = CGSize(width: 340, height: 300)
    /// The controls column's narrowest; below sphere + this the layout stacks.
    static let controlsWidth: CGFloat = 340
    static let sphereMinimum: CGFloat = 220

    static func sideBySide(_ width: CGFloat) -> Bool { width >= controlsWidth + sphereMinimum + gap }

    static func defaultFrame(in bounds: CGSize) -> CGRect {
        let w = min(780, bounds.width), h = min(470, bounds.height)
        return clamp(CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h), in: bounds)
    }

    static func clamp(_ r: CGRect, in bounds: CGSize) -> CGRect {
        WindowFrames.clamp(r, in: bounds, minimum: minimumSize)
    }

    static func dragged(_ r: CGRect, handle: WindowFrames.Handle, by d: CGSize, in bounds: CGSize) -> CGRect {
        WindowFrames.dragged(r, handle: handle, by: d, in: bounds, minimum: minimumSize)
    }
}

struct ChordGeneratorLayer: View {
    @EnvironmentObject var session: Session

    var body: some View {
        GeometryReader { geo in
            if session.chordGeneratorOpen && !session.popUpsHidden {
                ChordGeneratorWindow(session: session, generator: session.chordGenerator, key: session.project.key,
                                     frame: ChordGeneratorGeometry.clamp(session.chordGeneratorFrame ?? ChordGeneratorGeometry.defaultFrame(in: geo.size), in: geo.size),
                                     bounds: geo.size)
                    .transition(.popUpWindow(edge: .trailing))
            }
        }
        .motion(.window, open: session.chordGeneratorOpen)
        .motion(.window, open: !session.popUpsHidden)
    }
}

struct ChordGeneratorWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let session: Session
    @ObservedObject var generator: ChordGeneratorLive
    let key: MusicalKey
    let frame: CGRect
    let bounds: CGSize

    private typealias G = ChordGeneratorGeometry

    var body: some View {
        FloatingWindowFrame(frame: frame,
                            handles: WindowHandles(titleHeight: G.titleHeight, edge: G.edge, bottom: G.edge, grip: .soft, name: "LOCKSMITH"),
                            dragged: { G.dragged($0, handle: $1, by: $2, in: bounds) },
                            ended: { session.chordGeneratorFrame = $0 }) { f, mover in
            window(f, mover)
        }
        .onAppear { generator.follow(key) }
        .onChange(of: key) { generator.follow($0) }
        // Hidden by Shift-V the preview stops; the window comes back as it was.
        .onDisappear { generator.stopPreview() }
        .onChange(of: bounds) { _ in
            if let r = session.chordGeneratorFrame {
                let c = G.clamp(r, in: bounds)
                if c != r { session.chordGeneratorFrame = c }
            }
        }
    }

    private func window(_ f: CGRect, _ mover: WindowMover) -> some View {
        let corner: CGFloat = ShellTheme.isAlternate ? 12 : 8
        let width = f.width - 2 * G.edge
        let height = f.height - G.titleHeight - G.edge
        return VStack(spacing: 0) {
            titleBar(mover)
            Group {
                if G.sideBySide(width) {
                    let controlsW = max(G.controlsWidth, min(420, width * 0.48))
                    HStack(alignment: .top, spacing: G.gap) {
                        sphereColumn(size: min(width - controlsW - G.gap, height - 62))
                            .frame(maxWidth: .infinity)
                        ScrollView(.vertical) { controls }
                            .frame(width: controlsW)
                    }
                } else {
                    ScrollView(.vertical) {
                        VStack(spacing: G.gap) {
                            sphereColumn(size: min(width, 320))
                            controls
                        }
                    }
                }
            }
            .padding(.top, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped().dawMenuClip().contentShape(Rectangle())
            .padding(.horizontal, G.edge)
            .padding(.bottom, G.edge)
        }
        .frame(width: f.width, height: f.height)
        .windowBody(corner: corner)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Neu.rim(paletteWatch), lineWidth: 1).allowsHitTesting(false))
        .shieldsGestures()
        .floatingWindow(.window(.locksmith))
        .windowShade(corner: corner, opacity: 0.5, radius: 18, y: 8)
    }

    // MARK: Title

    private func titleBar(_ mover: WindowMover) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
            Text("LOCKSMITH").font(.system(size: 15, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1).accessibilityAddTraits(.isHeader)
            Text("\(key.label) · project key").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            Spacer(minLength: 4)
            Button { session.closeChordGenerator() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(paletteWatch.textPrimary)
                    .frame(width: 44, height: 28)
                    .neuRaised(paletteWatch.control, corner: 6, depth: 1.5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close LOCKSMITH")
        }
        .padding(.horizontal, 12)
        .frame(height: G.titleHeight)
        .background(NeuBar(fill: paletteWatch.panel))
        .contentShape(Rectangle())
        .gesture(mover.gesture(.move))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("LOCKSMITH window. Drag to move")
    }

    // MARK: Sphere

    private func sphereColumn(size: CGFloat) -> some View {
        let p = generator.progression
        let lit: Set<String> = {
            guard let i = generator.playingSpan, let spans = p?.spans, i < spans.count else { return [] }
            return Set(spans[i].noteNames.map(NoteSphere.display))
        }()
        return VStack(spacing: 6) {
            NoteSphere(names: (p?.allNoteNames ?? []).map(NoteSphere.display), shuffle: generator.shuffle, lit: lit,
                       ink: paletteWatch.textPrimary, accent: paletteWatch.accent)
                .frame(width: max(120, size), height: max(120, size))
                .contentShape(Circle())
                .onDrag {
                    guard let clip = generator.clip else { return NSItemProvider() }
                    return DragPayload(kind: .chords, chordClip: clip).itemProvider
                } preview: {
                    Label(generator.clip?.name ?? "Chords", systemImage: "pianokeys")
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Capsule().fill(paletteWatch.accent))
                        .foregroundStyle(Color.white)
                }
                .accessibilityLabel("Chord sphere: \(p?.chordLine ?? "no chords"). Drag onto a track to place the chords")
            chordLine
            Text(p == nil ? "No \(generator.settings.genre) progressions in this scale yet" : "Drag the sphere onto a track")
                .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
        }
    }

    /// The chords in a row (once round, when a short progression repeats to fill the clip), the
    /// one PREVIEW is playing lit.
    private var chordLine: some View {
        let p = generator.progression
        let once = (p?.spans ?? []).filter { $0.startBeats < (p?.cycleBeats ?? 0) - 1e-9 }
        let playing: Int? = generator.playingSpan.flatMap { i in
            guard let p, i < p.spans.count else { return nil }
            let at = p.spans[i].startBeats.truncatingRemainder(dividingBy: max(1, p.cycleBeats))
            return once.lastIndex { $0.startBeats <= at + 1e-9 }
        }
        return HStack(spacing: 6) {
            ForEach(Array(once.enumerated()), id: \.offset) { i, s in
                let on = playing == i
                Text(NoteSphere.display(s.chord.symbol))
                    .font(.system(size: 13, weight: on ? .bold : .medium).monospacedDigit())
                    .foregroundStyle(on ? paletteWatch.accent : Hardware.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Controls

    private var controls: some View {
        let s = generator.settings
        return VStack(alignment: .leading, spacing: 10) {
            row("TYPE") {
                Menu {
                    ForEach(generator.genres, id: \.self) { g in
                        Button { generator.set { $0.genre = g } } label: {
                            if g == s.genre { Label(g, systemImage: "checkmark") } else { Text(g) }
                        }
                    }
                } label: { dropdown(s.genre) }
                .accessibilityLabel("Type, \(s.genre)")
            }
            row("PROGRESSION") {
                HStack(spacing: 6) {
                    arrowKey(systemImage: "chevron.left", name: "Previous progression") { generator.step(-1) }
                    Text(generator.position).font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(Hardware.textSecondary).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(minWidth: 54)
                    arrowKey(systemImage: "chevron.right", name: "Next progression") { generator.step(1) }
                    Button { generator.generate() } label: {
                        Label("Generate", systemImage: "dice")
                            .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            .foregroundStyle(paletteWatch.hud ? paletteWatch.accentInk : Color.white)
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .neuKey(on: true, fill: paletteWatch.control, onFill: paletteWatch.accent, corner: 6)
                            .contentShape(Rectangle())
                    }
                    .shellKeyPress()
                    .accessibilityHint("Another progression of this type, in the project's key")
                }
            }
            row("COLOUR") {
                segments(ChordGenColour.allCases.map(\.rawValue), selected: s.colour.rawValue) { v in
                    generator.set { $0.colour = ChordGenColour(rawValue: v) ?? .full }
                }
            }
            row("RHYTHM") {
                Menu {
                    ForEach(ChordGenRhythm.allCases) { r in
                        Button { generator.set { $0.rhythm = r } } label: {
                            if r == s.rhythm { Label(r.rawValue, systemImage: "checkmark") } else { Text(r.rawValue) }
                        }
                    }
                } label: { dropdown(s.rhythm.rawValue) }
                .accessibilityLabel("Rhythm, \(s.rhythm.rawValue)")
            }
            row("VOICING") {
                segments(ChordGenVoicing.allCases.map(\.rawValue), selected: s.voicing.rawValue) { v in
                    generator.set { $0.voicing = ChordGenVoicing(rawValue: v) ?? .close }
                }
            }
            row("LENGTH") {
                segments(ChordGeneratorSettings.barChoices.map { "\($0) bars" }, selected: "\(s.bars) bars") { v in
                    generator.set { $0.bars = Int(v.prefix { $0.isNumber }) ?? 4 }
                }
            }
            row("OCTAVE") {
                segments(["−1", "0", "+1"], selected: ["−1", "0", "+1"][s.octave + 1]) { v in
                    generator.set { $0.octave = v == "−1" ? -1 : v == "+1" ? 1 : 0 }
                }
            }
            HStack(spacing: 16) {
                toggle("Bass", on: s.bass) { generator.set { $0.bass.toggle() } }
                toggle("Humanize", on: s.humanize) { generator.set { $0.humanize.toggle() } }
            }
            HStack(spacing: 8) {
                Button { session.toggleChordPreview() } label: {
                    Label(generator.isPreviewing ? "Stop" : "Preview", systemImage: generator.isPreviewing ? "stop.fill" : "play.fill")
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(Hardware.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .neuKey(on: generator.isPreviewing, fill: paletteWatch.control, onFill: paletteWatch.accent.opacity(0.35), corner: 8)
                        .contentShape(Rectangle())
                }
                .shellKeyPress()
                .accessibilityHint("Plays the chords on the selected MIDI track")
                Button { session.placeChordsAtPlayhead() } label: {
                    Label("Place at Playhead", systemImage: "arrow.down.to.line")
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(Hardware.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .neuRaised(paletteWatch.control, corner: 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Puts the chords on the selected MIDI track at the playhead, or on a new track")
            }
        }
        .padding(.bottom, 4)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10, weight: .semibold)).kerning(1.4).foregroundStyle(Hardware.textSecondary)
                .accessibilityHidden(true)
            content()
        }
    }

    private func dropdown(_ text: String) -> some View {
        HStack(spacing: 8) {
            Text(text).font(.system(size: 14, weight: .medium)).foregroundStyle(paletteWatch.textPrimary).lineLimit(1)
            Spacer(minLength: 4)
            Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 34)
        .neuRaised(paletteWatch.control, corner: 6)
        .contentShape(Rectangle())
    }

    private func segments(_ options: [String], selected: String, pick: @escaping (String) -> Void) -> some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { o in
                let on = o == selected
                Button { pick(o) } label: {
                    Text(o).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(on ? (paletteWatch.hud ? paletteWatch.accentInk : Color.white) : paletteWatch.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .neuKey(on: on, fill: paletteWatch.control, onFill: paletteWatch.accent, corner: 6)
                        .contentShape(Rectangle())
                }
                .shellKeyPress()
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
    }

    private func arrowKey(systemImage: String, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage).font(.system(size: 13, weight: .bold)).foregroundStyle(paletteWatch.textPrimary)
                .frame(width: 36, height: 32)
                .neuRaised(paletteWatch.control, corner: 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }

    private func toggle(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 13)).foregroundStyle(Hardware.textPrimary)
                Capsule()
                    .fill(on ? paletteWatch.accent : paletteWatch.well)
                    .overlay(Capsule().strokeBorder(paletteWatch.divider, lineWidth: 1))
                    .frame(width: 36, height: 20)
                    .overlay(alignment: on ? .trailing : .leading) {
                        Circle().fill(paletteWatch.control).frame(width: 16, height: 16).padding(2)
                    }
            }
            .frame(minHeight: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
    }
}

// MARK: - The sphere of note names

/// Note names on a sphere: the glyphs sit on its surface (narrow at the edges, mirrored and
/// faint round the back), nearer ones larger and brighter. A new `shuffle` scatters a new set of
/// names across it with a ripple; `lit` names glow in the accent. The sphere turns only while
/// the chords preview or the names ripple, and rests where it stopped otherwise (no frames at
/// rest); Reduce Motion keeps it still and swaps the names at once.
struct NoteSphere: View {
    let names: [String]
    let shuffle: Int
    let lit: Set<String>
    let ink: Color
    let accent: Color

    /// Points spread evenly over the sphere (a golden-angle spiral).
    static let points: [SIMD3<Double>] = {
        let n = 300
        let golden = Double.pi * (3 - 5.0.squareRoot())
        return (0..<n).map { i in
            let y = 1 - 2 * (Double(i) + 0.5) / Double(n)
            let r = (1 - y * y).squareRoot()
            let a = golden * Double(i)
            return SIMD3(cos(a) * r, y, sin(a) * r)
        }
    }()

    /// "Bb" → "B♭", "F#" → "F♯", "Ebmaj9" → "E♭maj9" (only the note's own accidental).
    static func display(_ name: String) -> String {
        guard name.count > 1 else { return name }
        var out = String(name.prefix(1))
        var rest = name.dropFirst()
        while let c = rest.first, c == "#" || c == "b" {
            out.append(c == "#" ? "♯" : "♭")
            rest = rest.dropFirst()
        }
        if let slash = rest.firstIndex(of: "/") {
            return out + rest[..<slash] + "/" + display(String(rest[rest.index(after: slash)...]))
        }
        return out + rest
    }

    /// Which name each point shows for a shuffle: every name of the progression spread over the
    /// sphere as often as it plays, in an order set by the shuffle.
    static func layout(_ names: [String], shuffle: Int) -> [String] {
        guard !names.isEmpty else { return Array(repeating: "", count: points.count) }
        var rng = ChordGenRandom(seed: UInt64(truncatingIfNeeded: shuffle) &* 0x9E37_79B9 &+ UInt64(names.count))
        var order = Array(0..<points.count)
        order.shuffle(using: &rng)
        var out = Array(repeating: "", count: points.count)
        for (k, i) in order.enumerated() { out[i] = names[k % names.count] }
        return out
    }

    @State private var glyphs: [String] = []
    @State private var previous: [String] = []
    @State private var changed = Date.distantPast
    @State private var key = ""
    /// The names are still swapping (the ripple, `rippleSeconds` after a new shuffle).
    @State private var rippling = false
    /// Turning time banked by earlier runs, and the start of the current run: the sphere picks
    /// up from the angle it rested at.
    @State private var spunBefore: TimeInterval = 0
    @State private var spinSince: Date?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How long a new shuffle's ripple runs: the last point's delay plus its fade (see `draw`).
    static let rippleSeconds = 0.45 + 0.3

    private var turning: Bool { !reduceMotion && (rippling || !lit.isEmpty) }

    var body: some View {
        let on = turning
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !on || scenePhase != .active)) { tl in
            // At rest the timeline is paused and its date is stale: draw the present.
            let now = on ? tl.date : Date()
            Canvas { ctx, size in
                draw(&ctx, size: size, time: now, spin: spin(at: now))
            }
        }
        .onAppear { refresh(force: true); setTurning(turning) }
        .onChange(of: shuffle) { _ in refresh(force: false) }
        .onChange(of: names) { _ in refresh(force: false) }
        .onChange(of: on) { setTurning($0) }
        .task(id: changed) {
            guard rippling else { return }
            try? await Task.sleep(nanoseconds: UInt64(Self.rippleSeconds * 1_000_000_000) + 50_000_000)
            if !Task.isCancelled { rippling = false }
        }
    }

    private func refresh(force: Bool) {
        let k = "\(shuffle)|" + names.joined(separator: ",")
        guard force || k != key else { return }
        key = k
        previous = glyphs.isEmpty ? Self.layout(names, shuffle: shuffle) : glyphs
        glyphs = Self.layout(names, shuffle: shuffle)
        let ripple = !force && !reduceMotion
        changed = ripple ? Date() : .distantPast
        rippling = ripple
    }

    private func setTurning(_ on: Bool) {
        let now = Date()
        if on {
            if spinSince == nil { spinSince = now }
        } else if let since = spinSince {
            spunBefore += now.timeIntervalSince(since)
            spinSince = nil
        }
    }

    /// Seconds the sphere has turned for, up to `now`.
    private func spin(at now: Date) -> TimeInterval {
        spunBefore + (spinSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, time: Date, spin: TimeInterval) {
        let t = spin
        let yaw = t.truncatingRemainder(dividingBy: 2 * .pi / 0.32) * 0.32
        let tilt = 0.32 + 0.08 * sin(t * 0.21)
        let radius = min(size.width, size.height) * 0.44
        // The names scale with the sphere: small and many, like a cloud of letters.
        let fontSize = max(8, radius * 0.072)
        let centre = CGPoint(x: size.width / 2, y: size.height / 2)
        let since = time.timeIntervalSince(changed)
        let cy = cos(yaw), sy = sin(yaw), ct = cos(tilt), st = sin(tilt)
        // Depth-sorted: the back first.
        var placed: [(z: Double, i: Int, x: Double, y: Double, sx: Double)] = []
        placed.reserveCapacity(Self.points.count)
        for (i, p) in Self.points.enumerated() {
            // Turn round the vertical, then lean towards the viewer.
            let x1 = p.x * cy + p.z * sy, z1 = -p.x * sy + p.z * cy
            let y2 = p.y * ct - z1 * st, z2 = p.y * st + z1 * ct
            // A glyph on the surface narrows towards the edge (mirrored round the back).
            let sx = z2 / max(0.05, (x1 * x1 + z2 * z2).squareRoot())
            placed.append((z2, i, x1, y2, sx))
        }
        placed.sort { $0.z < $1.z }
        // Each name is laid out once a frame, then drawn at every point that shows it.
        let base = ctx
        var resolved: [String: GraphicsContext.ResolvedText] = [:]
        func text(_ name: String, _ on: Bool) -> GraphicsContext.ResolvedText {
            let k = (on ? "1" : "0") + name
            if let r = resolved[k] { return r }
            let r = base.resolve(Text(name).font(.system(size: fontSize, weight: on ? .bold : .medium, design: .rounded))
                .foregroundColor(on ? accent : ink))
            resolved[k] = r
            return r
        }
        for g in placed {
            let perspective = 3.2 / (3.2 - g.z)
            let px = centre.x + g.x * radius * perspective, py = centre.y - g.y * radius * perspective
            let front = (g.z + 1) / 2                          // 0 back … 1 front
            let scale = (0.45 + 0.75 * front) * perspective
            // The ripple: each point swaps its name a moment after the one above it.
            let delay = Double(g.i) / Double(Self.points.count) * 0.45
            let fade = min(1, max(0, (since - delay) / 0.3))
            let alpha = g.z >= 0 ? 0.45 + 0.55 * front : 0.1 + 0.25 * front
            let draws: [(String, Double)] = fade >= 1 || previous.isEmpty
                ? [(glyphs.indices.contains(g.i) ? glyphs[g.i] : "", 1)]
                : [(previous.indices.contains(g.i) ? previous[g.i] : "", 1 - fade), (glyphs.indices.contains(g.i) ? glyphs[g.i] : "", fade)]
            for (name, a) in draws where !name.isEmpty && a > 0.01 {
                let on = lit.contains(name)
                var c = ctx
                c.opacity = alpha * a * (on ? 1 : 0.92)
                c.translateBy(x: px, y: py)
                let pop = on ? 1.25 : 1.0
                c.scaleBy(x: CGFloat(g.sx * scale * pop), y: CGFloat(scale * pop))
                c.draw(text(name, on), at: .zero, anchor: .center)
            }
        }
    }
}
