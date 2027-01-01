import SwiftUI
import Combine

/// Isolated controller values: changing a wheel redraws only the expression rail.
final class PlaySurfaceExpression: ObservableObject {
    @Published var pitch = 8192
    @Published var modulation = 0
}

// A native workspace window; opening P never changes the arrangement's layout.
/// Where the Play Surface window opens and how small it gets. Its frame lives in the session
/// (`Session.playSurfaceFrame`) so it moves aside for Quick Track and the side panels like
/// every other pop-up window (UI/DockClearance.swift).
enum PlaySurfaceWindowGeometry {
    static let minimumSize = CGSize(width: 340, height: 220)

    /// The first open: wide, low in the workspace, centred.
    static func defaultFrame(in bounds: CGSize) -> CGRect {
        let w = min(1040, max(minimumSize.width, bounds.width - 60))
        let h = min(380, max(minimumSize.height, bounds.height * 0.6))
        return clamp(CGRect(x: (bounds.width - w) / 2, y: bounds.height - h - 32, width: w, height: h), in: bounds)
    }

    static func clamp(_ r: CGRect, in bounds: CGSize) -> CGRect {
        WindowFrames.clamp(r, in: bounds, minimum: minimumSize)
    }
}

struct PlaySurfaceLayer: View {
    @EnvironmentObject private var session: Session
    @PaletteWatch() private var paletteWatch: ColorPalette

    var body: some View {
        GeometryReader { geo in
            if session.playSurfaceOpen && !session.popUpsHidden {
                let frame = PlaySurfaceWindowGeometry.clamp(session.playSurfaceFrame ?? PlaySurfaceWindowGeometry.defaultFrame(in: geo.size), in: geo.size)
                FloatingWindowFrame(frame: frame,
                                    handles: WindowHandles(titleHeight: 32, edge: 8, bottom: 8, grip: .mark, name: "Play Surface"),
                                    dragged: { WindowFrames.dragged($0, handle: $1, by: $2, in: geo.size, minimum: PlaySurfaceWindowGeometry.minimumSize) },
                                    ended: { session.playSurfaceFrame = $0 }) { f, mover in
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: "pianokeys")
                                Text("Play Surface").font(.system(size: 13, weight: .semibold))
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(paletteWatch.textPrimary)
                            .contentShape(Rectangle())
                            .gesture(mover.gesture(.move))
                            Button { session.playSurfaceOpen = false } label: {
                                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28)
                            }.buttonStyle(.plain).accessibilityLabel("Close Play Surface")
                        }
                        .padding(.horizontal, 10).frame(height: 32)
                        .background(DockBarFill(palette: paletteWatch))
                        PlaySurfaceView().padding(.horizontal, 8).padding(.bottom, 8)
                    }
                    .frame(width: f.width, height: f.height)
                    .windowBody(corner: 10)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Neu.rim(paletteWatch), lineWidth: 1).allowsHitTesting(false))
                    .shieldsGestures()
                    .floatingWindow(.window(.playSurface))
                    .tourSpot(.playSurfaceWindow)
                    .windowShade(corner: 10)
                }
                .transition(.floatingWindow)
            }
        }
        .motion(.window, open: session.playSurfaceOpen && !session.popUpsHidden)
    }
}

/// Play Surfaces (P): an on-screen keyboard for the selected MIDI track. Notes go into the
/// MIDI input ring like a hardware keyboard's, so Scale Lock (with its key / scale menu and the
/// Map to Whites and Reject Out options), recording and the MIDI FX chain all apply — and the track's instrument is what sounds. While it is open, the hardware
/// keyboard is a piano too (KeyHost): its note keys and Z / X play, every other shortcut still works.
struct PlaySurfaceView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    private var lowestOctave: Int { session.playSurfaceTypingOctave }
    @State private var octaves = 2
    @State private var rangeGate = PressGate()
    @GestureState private var rangeDragging = false
    private var velocity: Int { session.noteVelocity }

    private var midiTrackID: UUID? {
        guard let id = session.selectedChannelID, session.project.track(id)?.kind == .midi else { return nil }
        return id
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) { header.fixedSize(horizontal: true, vertical: false) }
            Rectangle().fill(Hardware.hairline).frame(height: 1)
            ScrollView(.horizontal, showsIndicators: false) { scaleLockBar.fixedSize(horizontal: true, vertical: false) }
            if midiTrackID != nil {
                GeometryReader { geo in
                    HStack(spacing: 6) {
                        PlaySurfaceExpressionRail(session: session, expression: session.playSurfaceExpression)
                            .frame(width: 42)
                        if session.playSurfaceNitrous {
                            NitrousSurface(performance: session.nitrousPerformance)
                        } else {
                            VStack(spacing: 4) {
                                PlayChordSurface(octave: lowestOctave)
                                    .frame(height: max(0, geo.size.height * 0.57))
                                PlayKeyboard(session: session, lowestPitch: 12 * (lowestOctave + 1),
                                             octaves: min(octaves, 9 - lowestOctave), velocity: velocity,
                                             key: session.project.key)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                    }
                }
                .padding(8)
            } else {
                VStack(spacing: 8) {
                    EngravedLabel(text: "PLAY SURFACE", size: 11, color: Hardware.textSecondary)
                    Text("Select a MIDI track to play its instrument.")
                        .font(.system(size: 13)).foregroundStyle(Hardware.textPrimary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Hardware.sidePanel)
        .overlay(alignment: .top) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
        .onChange(of: session.selectedChannelID) { _ in session.resetPlaySurfaceExpression() }
        .onDisappear { session.resetPlaySurfaceExpression() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { session.playSurfaceNitrous.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "bolt.fill")
                    Text("Nitrous").font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(session.playSurfaceNitrous ? Hardware.onAccent : Hardware.textPrimary)
                .padding(.horizontal, 10).frame(height: 30)
                .neuKey(on: session.playSurfaceNitrous, fill: Hardware.control, onFill: Hardware.accent, corner: 5, depth: 2)
            }.buttonStyle(.plain).accessibilityLabel("Nitrous mode")
                .accessibilityValue(session.playSurfaceNitrous ? "On" : "Off")
                .helpTip("Nitrous mode")
            EngravedLabel(text: session.playSurfaceNitrous ? "CHORD PERFORMANCE" : "KEYBOARD", size: 10, color: Hardware.textSecondary)
            if let id = midiTrackID {
                Text(session.live(id).name)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Hardware.textPrimary)
            }
            Spacer()
            HStack(spacing: 2) {
                stepKey("minus", name: "Lower keyboard octave") { session.playSurfaceTypingOctave = max(-1, lowestOctave - 1) }
                Text("C\(lowestOctave)").font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Hardware.textPrimary).frame(width: 34)
                stepKey("plus", name: "Raise keyboard octave") { session.playSurfaceTypingOctave = min(7, lowestOctave + 1) }
            }
            .padding(3).neuRaised(Hardware.control, corner: 6, depth: 2)
            if !session.playSurfaceNitrous {
                keyboardRange
                HStack(spacing: 2) {
                    stepKey("minus", name: "Show fewer octaves") { octaves = max(1, octaves - 1) }
                    Text("\(octaves) OCT").font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Hardware.textPrimary).frame(width: 44)
                    stepKey("plus", name: "Show more octaves") { octaves = min(4, octaves + 1) }
                }
                .padding(3).neuRaised(Hardware.control, corner: 6, depth: 2)
            }
            HStack(spacing: 6) {
                EngravedLabel(text: "VEL", size: 9, color: Hardware.textSecondary)
                Slider(value: Binding(get: { Double(session.noteVelocity) }, set: { session.noteVelocity = Int($0) }), in: 1...127)
                    .frame(width: 110).tint(Hardware.accent)
                    .helpTip("Play velocity")
                Text(MIDIValueDisplay.current.text(velocity)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Hardware.textPrimary).lineLimit(1).frame(width: 44)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(DockBarFill(palette: paletteWatch))
    }

    private var keyboardRange: some View {
        HStack(spacing: 4) {
            stepKey("chevron.left", name: "Keyboard range left") { session.playSurfaceTypingOctave = max(-1, lowestOctave - 1) }
            GeometryReader { geo in
                let unit = geo.size.width / 10
                let span = min(octaves, 9 - lowestOctave)
                Canvas { ctx, size in
                    let w = size.width / 70
                    for i in 0..<70 {
                        let rect = CGRect(x: CGFloat(i) * w, y: 0, width: max(0, w - 0.5), height: size.height)
                        ctx.fill(Path(rect), with: .color(.white.opacity(0.85)))
                        if [0, 1, 3, 4, 5].contains(i % 7) {
                            ctx.fill(Path(CGRect(x: CGFloat(i + 1) * w - w * 0.3, y: 0, width: w * 0.6, height: size.height * 0.6)), with: .color(.black))
                        }
                    }
                    ctx.fill(Path(CGRect(x: CGFloat(lowestOctave + 1) * unit, y: 0, width: CGFloat(span) * unit, height: size.height)), with: .color(Hardware.accent.opacity(0.55)))
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($rangeDragging) { _, active, _ in active = true }
                    .onChanged { g in
                    guard rangeGate.admit(g.startLocation) else { return }
                    let target = Int((g.location.x / max(1, unit) - CGFloat(span) / 2).rounded()) - 1
                    session.playSurfaceTypingOctave = max(-1, min(7, target))
                }.onEnded { g in _ = rangeGate.end(g.startLocation) })
                .onChange(of: rangeDragging) { if !$0 { rangeGate.reset() } }
                .onDisappear { rangeGate.reset() }
            }.frame(width: 180, height: 20)
            stepKey("chevron.right", name: "Keyboard range right") { session.playSurfaceTypingOctave = min(7, lowestOctave + 1) }
        }
        .accessibilityLabel("Keyboard range")
    }

    /// Scale Lock's own row (2026-11-05): the lock, the key / scale drop-down, and the
    /// two option boxes. Its own row so the header never runs out of width on a narrow iPad.
    private var scaleLockBar: some View {
        let key = session.project.key
        return HStack(spacing: 10) {
            Button { session.setKey(scaleLock: !key.scaleLock) } label: {
                Text("SCALE LOCK").font(Hardware.label(9)).kerning(1)
                    .foregroundStyle(key.scaleLock ? Hardware.onAccent : Hardware.textPrimary)
                    .padding(.horizontal, 8).frame(height: 26)
                    .neuKey(on: key.scaleLock, fill: Hardware.control, onFill: Hardware.accent, corner: 4, depth: 2)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(key.scaleLock ? "On" : "Off")
            keyScaleMenu(key)
            if !session.playSurfaceNitrous {
                optionBox("MAP TO WHITES", on: key.mapToWhites) { session.setKey(mapToWhites: !key.mapToWhites) }
                optionBox("REJECT OUT", on: key.rejectOut) { session.setKey(rejectOut: !key.rejectOut) }
            }
            Spacer(minLength: 0)
            Text(scaleLockHint(key)).font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                .lineLimit(1).truncationMode(.tail)
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(DockBarFill(palette: paletteWatch))
    }

    /// The key and scale drop-down: Key › and Scale › pages, then the lock and its options.
    private func keyScaleMenu(_ key: MusicalKey) -> some View {
        Menu {
            Menu("Key · \(key.rootName)") {
                ForEach(0..<12, id: \.self) { root in
                    Button { session.setKey(root: root) } label: {
                        if key.root == root { MenuCheckedLabel(MusicalKey.noteNames[root]) } else { Text(MusicalKey.noteNames[root]) }
                    }
                }
            }
            Menu("Scale · \(key.scale.name)") {
                ForEach(MusicScale.all) { sc in
                    Button { session.setKey(scaleID: sc.id) } label: {
                        if key.scale.id == sc.id { MenuCheckedLabel(sc.name) } else { Text(sc.name) }
                    }
                }
            }
            Divider()
            DAWMenuChecklist(watching: session) {
                Toggle("Scale Lock", isOn: Binding(get: { session.project.key.scaleLock }, set: { session.setKey(scaleLock: $0) }))
                Toggle("Map to Whites", isOn: Binding(get: { session.project.key.mapToWhites }, set: { session.setKey(mapToWhites: $0) }))
                Toggle("Reject Out", isOn: Binding(get: { session.project.key.rejectOut }, set: { session.setKey(rejectOut: $0) }))
            }
        } label: {
            HStack(spacing: 6) {
                Text("\(key.rootName) \(key.scale.name.uppercased())").font(Hardware.label(9)).kerning(1)
                    .foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.textSecondary)
            }
            .padding(.horizontal, 8).frame(width: 170, height: 26, alignment: .leading)
            .neuRaised(Hardware.control, corner: 4, depth: 2)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Key and scale")
    }

    /// A tick box: square outline, filled with a tick when on.
    private func optionBox(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(on ? Hardware.accent : Hardware.textSecondary)
                Text(title).font(Hardware.label(9)).kerning(1).foregroundStyle(Hardware.textPrimary).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 6).frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(on ? "On" : "Off")
    }

    /// One line on what the keys do right now.
    private func scaleLockHint(_ key: MusicalKey) -> String {
        if session.playSurfaceNitrous {
            return key.scaleLock ? "Roots follow \(key.rootName) \(key.scale.name); held types and extensions are exact." : "Chromatic roots · QWER types · ASDF extensions."
        }
        if session.playSurfaceChordTyping { return "Chord strips play exact voicings; Scale Lock applies to piano keys." }
        guard key.scaleLock else { return "Scale Lock off: every key plays its own note." }
        if key.mapToWhites { return "White keys play \(key.rootName) \(key.scale.name) in order; black keys are silent." }
        if key.rejectOut { return "Notes outside \(key.rootName) \(key.scale.name) are not played or recorded." }
        return "Notes outside \(key.rootName) \(key.scale.name) snap to the nearest note in the key."
    }

    private func stepKey(_ icon: String, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                // Keep the original icon but give it the full available row height and
                // a nonoverlapping 44 pt hit width within the horizontal scroll lane.
                .frame(width: 44, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}

/// Multi-touch keyboard. Each finger is tracked by its UITouch so chords, glides between keys
/// and lifting fingers in any order all do the right thing; every note on gets exactly one note off.
private struct PlayKeyboard: UIViewRepresentable {
    let session: Session
    let lowestPitch: Int
    let octaves: Int
    let velocity: Int
    let key: MusicalKey

    func makeUIView(context: Context) -> KeyboardUIView {
        let v = KeyboardUIView()
        v.isMultipleTouchEnabled = true
        v.backgroundColor = .clear
        return v
    }

    func updateUIView(_ v: KeyboardUIView, context: Context) {
        v.session = session
        v.lowestPitch = lowestPitch
        v.octaves = octaves
        v.velocity = velocity
        v.key = key
        v.setNeedsDisplay()
    }

    final class KeyboardUIView: UIView {
        weak var session: Session? {
            didSet { if session !== oldValue { listenToHeldKeys() } }
        }
        var lowestPitch = 48
        var octaves = 2
        var velocity = 100
        /// Scale Lock as the keys show it: silent keys are dimmed, and under Map to Whites
        /// each white key is labelled with the note it plays.
        var key = MusicalKey()
        private var held: [UITouch: Int] = [:]
        private var downCount: [Int: Int] = [:]

        private static let blackOffsets: Set<Int> = [1, 3, 6, 8, 10]
        private var whiteCount: Int { octaves * 7 }

        private func pitch(at point: CGPoint) -> Int? {
            let w = bounds.width / CGFloat(whiteCount)
            let blackH = bounds.height * 0.6
            if point.y < blackH {
                for p in lowestPitch..<(lowestPitch + octaves * 12) where Self.blackOffsets.contains(p % 12) {
                    let x = blackX(for: p, whiteWidth: w)
                    if point.x >= x && point.x < x + w * 0.62 { return p }
                }
            }
            var whiteIndex = Int(point.x / max(w, 1))
            whiteIndex = max(0, min(whiteCount - 1, whiteIndex))
            let octave = whiteIndex / 7
            let whiteSemis = [0, 2, 4, 5, 7, 9, 11]
            return lowestPitch + octave * 12 + whiteSemis[whiteIndex % 7]
        }

        private func blackX(for pitch: Int, whiteWidth w: CGFloat) -> CGFloat {
            let rel = pitch - lowestPitch
            let octave = rel / 12
            let whitesBefore: Int
            switch rel % 12 {
            case 1: whitesBefore = 1
            case 3: whitesBefore = 2
            case 6: whitesBefore = 4
            case 8: whitesBefore = 5
            default: whitesBefore = 6
            }
            return CGFloat(octave * 7 + whitesBefore) * w - w * 0.31
        }

        private var heldObserver: NSObjectProtocol?
        deinit { if let heldObserver { NotificationCenter.default.removeObserver(heldObserver) } }

        /// Keys pressed anywhere else (typing keyboard, MIDI keyboards) light here too: the
        /// MIDI input's held-keys box posts when a key goes down or up.
        private func listenToHeldKeys() {
            if let heldObserver { NotificationCenter.default.removeObserver(heldObserver) }
            heldObserver = nil
            guard let box = session?.engine.midiInput.heldKeys else { return }
            heldObserver = NotificationCenter.default.addObserver(forName: HeldKeys.changed, object: nil, queue: .main) { [weak self, weak box] note in
                guard let box, (note.object as AnyObject?) === box else { return }
                self?.setNeedsDisplay()
            }
        }

        /// The note a key plays under Scale Lock, nil = silent.
        private func sounding(_ p: Int) -> Int? {
            guard key.scaleLock else { return p }
            return MusicScale.liveNote(p, mask: key.mask, root: key.root, mapToWhites: key.mapToWhites, rejectOut: key.rejectOut)
        }

        private static func noteName(_ p: Int) -> String { "\(MusicalKey.noteNames[p % 12])\(p / 12 - 1)" }

        override func draw(_ rect: CGRect) {
            guard let ctx = UIGraphicsGetCurrentContext() else { return }
            let w = bounds.width / CGFloat(whiteCount)
            let whiteSemis = [0, 2, 4, 5, 7, 9, 11]
            let mapped = key.scaleLock && key.mapToWhites
            let font = UIFont.monospacedSystemFont(ofSize: 10, weight: .medium)
            // Down = touched here, or held on the typing keyboard / a MIDI keyboard. A key down
            // that Scale Lock silences lights faintly, so the press shows but reads as silent.
            let elsewhere = Set(session?.engine.midiInput.heldKeys.held() ?? [])
            func lit(_ p: Int, plays: Int?) -> UIColor? {
                guard (downCount[p] ?? 0) > 0 || elsewhere.contains(p) else { return nil }
                return UIColor(Hardware.capAmber).withAlphaComponent(plays == nil ? 0.45 : 1)
            }
            for i in 0..<whiteCount {
                let p = lowestPitch + (i / 7) * 12 + whiteSemis[i % 7]
                let r = CGRect(x: CGFloat(i) * w, y: 0, width: w, height: bounds.height).insetBy(dx: 1, dy: 1)
                let plays = sounding(p)
                let fill = lit(p, plays: plays) ?? UIColor(Hardware.ivory).withAlphaComponent(plays == nil ? 0.3 : 1)
                ctx.setFillColor(fill.cgColor)
                ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: 4).cgPath); ctx.fillPath()
                // Map to Whites: every white key names the note it plays (the root in the accent).
                // Otherwise the Cs carry their octave, as before.
                let label: String? = mapped ? plays.map(Self.noteName) : (p % 12 == 0 ? Self.noteName(p) : nil)
                if let label {
                    let isRoot = mapped && plays.map { $0 % 12 == key.root } == true
                    let colour = isRoot ? UIColor(Hardware.accent) : UIColor.black.withAlphaComponent(0.55)
                    let text = label as NSString
                    let size = text.size(withAttributes: [.font: font])
                    let x = mapped ? r.midX - size.width / 2 : r.minX + 5
                    text.draw(at: CGPoint(x: x, y: r.maxY - 18), withAttributes: [.font: font, .foregroundColor: colour])
                }
            }
            let blackH = bounds.height * 0.6
            for p in lowestPitch..<(lowestPitch + octaves * 12) where Self.blackOffsets.contains(p % 12) {
                let r = CGRect(x: blackX(for: p, whiteWidth: w), y: 0, width: w * 0.62, height: blackH)
                let plays = sounding(p)
                let fill = lit(p, plays: plays) ?? UIColor(Hardware.capBlack).withAlphaComponent(plays == nil ? 0.3 : 1)
                ctx.setFillColor(fill.cgColor)
                ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: 3).cgPath); ctx.fillPath()
            }
        }

        override func layoutSubviews() { super.layoutSubviews(); setNeedsDisplay() }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            for t in touches { if let p = pitch(at: t.location(in: self)) { press(p, touch: t) } }
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            for t in touches {
                guard let p = pitch(at: t.location(in: self)) else { continue }
                if let old = held[t], old != p { release(touch: t); press(p, touch: t) }
            }
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { for t in touches { release(touch: t) } }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { for t in touches { release(touch: t) } }

        private func press(_ p: Int, touch: UITouch) {
            held[touch] = p
            downCount[p, default: 0] += 1
            if downCount[p] == 1 { session?.liveNoteOn(p, velocity: velocity) }
            setNeedsDisplay()
        }
        private func release(touch: UITouch) {
            guard let p = held.removeValue(forKey: touch) else { return }
            downCount[p, default: 1] -= 1
            if downCount[p]! <= 0 { downCount[p] = nil; session?.liveNoteOff(p) }
            setNeedsDisplay()
        }
        private func releaseAll() {
            for (p, _) in downCount { session?.liveNoteOff(p) }
            held.removeAll(); downCount.removeAll(); setNeedsDisplay()
        }
    }
}


// MARK: - Chord performance surface
// One gesture owns the entire grid, so sliding between strips releases the previous
// voicing and triggers the next. No transport polling or audio-thread UI work.
struct SurfaceChord: Codable, Equatable, Hashable {
    var root: Int
    var shapeID: String
    var inversion: Int = 0
    var scaleTones: [Int]? = nil
    var shape: ChordShape? { ChordShape.all.first { $0.id == shapeID } }
    var label: String { MusicalKey.noteNames[(root % 12 + 12) % 12] + (scaleTones != nil ? " [" + scaleTones!.map(String.init).joined(separator: ",") + "]" : (shape?.symbol ?? "")) }

    func pitches(octave: Int, bass: Int) -> [Int] {
        guard let tones = scaleTones ?? shape?.tones else { return [] }
        let base = 12 * (octave + 1) + root
        var notes = tones.map { base + $0 }.sorted()
        guard !notes.isEmpty else { return [] }
        for _ in 0..<max(0, min(2, inversion)) { notes.append(notes.removeFirst() + 12); notes.sort() }
        for _ in 0..<max(0, min(2, -inversion)) { notes.insert(notes.removeLast() - 12, at: 0); notes.sort() }
        if bass != 0 { notes.append(base + bass) }
        return Array(Set(notes.filter { (0...127).contains($0) })).sorted()
    }
}

private struct PlayChordSurface: View {
    @EnvironmentObject private var session: Session
    @PaletteWatch() private var paletteWatch: ColorPalette
    let octave: Int
    @AppStorage("DAWBREAKER.ChordSurface.custom") private var stored = Data()
    @AppStorage("DAWBREAKER.ChordSurface.layout") private var layout = SurfaceChordLayout.scaleDegree
    @AppStorage("DAWBREAKER.ChordSurface.root") private var fixedRoot = -1
    @AppStorage("DAWBREAKER.ChordSurface.bass") private var bass = 0
    @AppStorage(SurfaceChordTyping.picksKey) private var storedPicks = ""
    @AppStorage(SurfaceChordTyping.oldestKey) private var oldestPick = 0
    @AppStorage(SurfaceChordTyping.fourRowsKey) private var fourRows = false
    @State private var learning = false
    @State private var chordTrackInput = false
    @State private var lastCustom: SurfaceChord?
    @State private var active: SurfaceChord?
    @State private var sounding: [Int] = []
    @GestureState private var touching = false
    @State private var chordGate = PressGate()

    private var custom: [SurfaceChord] {
        (try? JSONDecoder().decode([SurfaceChord].self, from: stored)) ?? []
    }
    private func save(_ chords: [SurfaceChord]) {
        if let data = try? JSONEncoder().encode(Array(chords.prefix(12))) { stored = data }
    }
    private func learn(_ chord: SurfaceChord) {
        var list = custom
        if !list.contains(chord), list.count < 12 { list.append(chord); save(list) }
        lastCustom = chord
    }
    private var picks: [SurfaceChordTyping.Row] { SurfaceChordTyping.picks(storedPicks) }
    private var rowTypes: [SurfaceChordTyping.Row] { SurfaceChordTyping.rows(picks: picks, fourRows: fourRows) }
    private var grid: [[SurfaceChord]] {
        let key = session.project.key
        return SurfaceChordTyping.grid(tonic: layout == .circleOfFifths && fixedRoot >= 0 ? fixedRoot : key.root,
                                       keyRoot: key.root, layout: layout, rows: rowTypes, custom: custom, scale: key.scale)
    }

    var body: some View {
        VStack(spacing: 3) {
            controls
            GeometryReader { geo in
                let vertical = geo.size.width < 500
                let chords = grid
                let predefined = rowTypes.count
                let columns = vertical ? chords.count : 12
                let lines = vertical ? 12 : chords.count
                let cellW = geo.size.width / CGFloat(max(1, columns))
                let cellH = geo.size.height / CGFloat(max(1, lines))
                Canvas { ctx, _ in
                    for row in chords.indices {
                        for col in chords[row].indices {
                            let chord = chords[row][col]
                            let x = CGFloat(vertical ? row : col) * cellW
                            let y = CGFloat(vertical ? col : row) * cellH
                            let rect = CGRect(x: x + 1, y: y + 1, width: max(0, cellW - 2), height: max(0, cellH - 2))
                            let black = RollGeometry.isBlackKey(chord.root)
                            let lit = active?.root == chord.root && active?.shapeID == chord.shapeID
                            let keyRow = session.playSurfaceTypingBank == 2
                                ? (row == predefined ? 0 : -1)
                                : (row < predefined ? row : -1)
                            let typingKey = session.playSurfaceChordTyping ? SurfaceChordTyping.key(row: keyRow, column: col) : ""
                            let hardwareHeld = !typingKey.isEmpty && session.playSurfaceHeldChordInputs.contains(typingKey)
                            let padLit = lit || hardwareHeld
                            let fill = padLit ? paletteWatch.accent : (black ? Color(white: 0.24) : Color(white: 0.76))
                            let ink: Color = padLit ? Hardware.onAccent : (black ? .white : .black)
                            ctx.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(fill))
                            let key = typingKey.uppercased()
                            let label = key.isEmpty ? chord.label : "\(key) · \(chord.label)"
                            ctx.draw(Text(label).font(.system(size: max(7, min(12, cellH * 0.48)), weight: .medium)).foregroundColor(ink),
                                     at: CGPoint(x: rect.midX, y: rect.midY))
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($touching) { _, state, _ in state = true }
                    .onChanged { value in
                        guard chordGate.admit(value.startLocation) else { return }
                        let point = value.location
                        guard cellW > 0, cellH > 0, point.x >= 0, point.y >= 0,
                              point.x < geo.size.width, point.y < geo.size.height else { release(); return }
                        let x = Int(point.x / cellW), y = Int(point.y / cellH)
                        let row = vertical ? x : y, col = vertical ? y : x
                        guard chords.indices.contains(row), chords[row].indices.contains(col) else { release(); return }
                        var chord = chords[row][col]
                        let part = vertical ? 1 - (point.y / cellH - CGFloat(y)) : point.x / cellW - CGFloat(x)
                        chord.inversion += part < 0.28 ? -1 : part > 0.72 ? 1 : 0
                        press(chord, customRow: row >= predefined)
                    }
                    .onEnded { value in
                        guard chordGate.end(value.startLocation) else { return }
                        release()
                    })
            }
        }
        .onChange(of: touching) { if !$0 { chordGate.reset(); release() } }
        .onChange(of: session.selectedChannelID) { _ in release() }
        .onDisappear { chordGate.reset(); release() }
    }

    private var controls: some View {
        HStack(spacing: 5) {
            Button { session.playSurfaceChordTyping.toggle() } label: {
                Text(session.playSurfaceChordTyping ? "CHORDS" : "KEYS")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 6).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 4).fill(session.playSurfaceChordTyping ? paletteWatch.accent : Hardware.control))
                    .foregroundStyle(session.playSurfaceChordTyping ? Hardware.onAccent : Hardware.textPrimary)
            }.buttonStyle(.plain).accessibilityLabel("Typing keyboard chord mode")
            ForEach(SurfaceChordTyping.Row.optional, id: \.self) { type in
                let slot = rowTypes.firstIndex(of: type)
                Button {
                    release()
                    let next = SurfaceChordTyping.toggle(type, picks: picks, oldest: oldestPick, fourRows: fourRows)
                    storedPicks = SurfaceChordTyping.store(next.picks)
                    oldestPick = next.oldest
                } label: {
                    HStack(spacing: 3) {
                        Text(type.title).font(.system(size: 11, weight: .semibold))
                        // With two optional rows, a lit type names the row it fills.
                        if fourRows, let slot {
                            Text("\(slot + 1)").font(.system(size: 9, weight: .bold, design: .monospaced)).opacity(0.75)
                        }
                    }
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 4).fill(slot != nil ? paletteWatch.accent : Hardware.control))
                    .foregroundStyle(slot != nil ? Hardware.onAccent : Hardware.textPrimary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(type.title) chord row")
                .accessibilityValue(slot.map { "Row \($0 + 1)" } ?? "Off")
            }
            Button {
                release()
                fourRows.toggle()
                storedPicks = SurfaceChordTyping.store(SurfaceChordTyping.setFourRows(fourRows, picks: picks))
                oldestPick = 0
            } label: {
                Text("4 Rows").font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 4).fill(fourRows ? paletteWatch.accent : Hardware.control))
                    .foregroundStyle(fourRows ? Hardware.onAccent : Hardware.textPrimary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Second optional chord row")
            .accessibilityValue(fourRows ? "On" : "Off")
            Spacer(minLength: 0)
            Button { chordTrackInput.toggle() } label: {
                HStack(spacing: 3) {
                    Image(systemName: "music.note.list")
                    Text("Chord Track").font(.system(size: 10, weight: .medium)).lineLimit(1)
                }
                .foregroundStyle(chordTrackInput ? paletteWatch.accent : Hardware.textPrimary)
            }.buttonStyle(.plain)
                .accessibilityLabel("Chord Track Input")
                .accessibilityValue(chordTrackInput ? "On" : "Off")
                .accessibilityHint("When on, playing a strip writes its chord to the Chord Track at the playhead")
            Menu {
                Menu("Typing Rows") {
                    Button("Chord Rows") { session.playSurfaceTypingBank = 0 }
                    Button("Custom Chords") { session.playSurfaceTypingBank = 2 }
                }
                Menu("Bass") {
                    Button("Off") { bass = 0 }
                    Button("-12") { bass = -12 }
                    Button("-24") { bass = -24 }
                }
                Menu("Layout") {
                    Picker("Layout", selection: $layout) {
                        ForEach(SurfaceChordLayout.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                }
                Menu("Root") {
                    Button("Auto") { fixedRoot = -1 }
                    ForEach(0..<12, id: \.self) { n in Button(ChordSpelling.flats[n]) { fixedRoot = n } }
                }
                .disabled(layout != .circleOfFifths)
                Button(learning ? "Stop Learning" : "Learn Chords") { learning.toggle() }
                Button("Define Chords from Chord Track") {
                    var list: [SurfaceChord] = []
                    for event in session.project.chordTrack {
                        let chord = SurfaceChord(root: event.root, shapeID: event.shapeID)
                        if !list.contains(chord) { list.append(chord) }
                    }
                    save(list)
                }
                Button("Define Chords from Key") {
                    let key = session.project.key
                    let mask = key.mask
                    let roots = (0..<12).map { (key.root + $0 * 7) % 12 }
                    var list: [SurfaceChord] = []
                    for root in roots where (mask & (UInt16(1) << UInt16(root))) != 0 {
                        if let shape = [ChordShape.major, .minor, .diminished, .augmented].first(where: { shape in
                            shape.classes.allSatisfy { (mask & (UInt16(1) << UInt16((root + $0) % 12))) != 0 }
                        }) { list.append(SurfaceChord(root: root, shapeID: shape.id)) }
                    }
                    save(list)
                }
                Button("Delete Last Pressed Custom Chord", role: .destructive) {
                    if let lastCustom { save(custom.filter { $0 != lastCustom }) }
                }
                Button("Delete All Custom Chords", role: .destructive) { save([]); lastCustom = nil }
            } label: {
                Image(systemName: learning ? "plus.circle.fill" : "ellipsis").font(.system(size: 15, weight: .bold))
                    .frame(width: 32, height: 24)
            }.accessibilityLabel("Chord Strip Options")
        }
    }

    private func press(_ chord: SurfaceChord, customRow: Bool) {
        guard active != chord else { return }
        release()
        active = chord
        if customRow { lastCustom = chord }
        if learning || session.optionHeld { learn(chord) }
        if chordTrackInput {
            session.setChord(at: session.playheadBeats, root: chord.root, shapeID: chord.shapeID)
        }
        let pitches = chord.pitches(octave: octave, bass: bass)
        if session.liveChordOn(pitches, velocity: session.noteVelocity) {
            sounding = pitches
        } else {
            active = nil
        }
    }

    private func release() {
        session.liveChordOff(sounding)
        sounding.removeAll(keepingCapacity: true)
        active = nil
    }
}


/// Scale Degree is tonic-relative chromatic order (all twelve pitch classes),
/// not a seven-note diatonic scale. Existing installations default to this mode
/// too: the old Boolean preference is intentionally not read.
enum SurfaceChordLayout: String, CaseIterable {
    case scaleDegree, circleOfFifths, chromatic

    var title: String {
        switch self {
        case .scaleDegree: return "Scale Degree"
        case .circleOfFifths: return "Circle of Fifths"
        case .chromatic: return "Chromatic"
        }
    }

    func roots(tonic: Int) -> [Int] {
        let root = ((tonic % 12) + 12) % 12
        switch self {
        case .scaleDegree: return (0..<12).map { (root + $0) % 12 }
        case .circleOfFifths: return (0..<12).map { (root + ($0 - 6) * 7 + 84) % 12 }
        case .chromatic: return Array(0..<12)
        }
    }
}

/// One layout shared by the visible strips and both hardware keyboard input paths.
/// Rows, top to bottom: triads in the song's key and scale, sevenths, then up to two optional
/// rows (Sus, Dim, Alt), never the same type twice; learned custom chords come last.
enum SurfaceChordTyping {
    /// What a row of strips plays.
    enum Row: String, CaseIterable {
        case triad, seventh, sus, dim, alt

        /// The types an optional row can hold, in key order.
        static let optional: [Row] = [.sus, .dim, .alt]

        var title: String {
            switch self {
            case .triad: return "Triads"
            case .seventh: return "7ths"
            case .sus: return "Sus"
            case .dim: return "Dim"
            case .alt: return "Alt"
            }
        }

        /// Shapes tried in order for an optional row (the first that suits the column wins).
        var candidates: [ChordShape] {
            switch self {
            case .triad, .seventh: return []
            case .sus: return [.sus4, .sus2, .sevenSus4]
            case .dim: return [.diminished, .halfDiminished7, .diminished7]
            case .alt: return [.altered, .augmented, .flat9, .sharp9]
            }
        }
    }

    static let picksKey = "DAWBREAKER.ChordSurface.optionalRows"
    static let oldestKey = "DAWBREAKER.ChordSurface.optionalOldest"
    static let fourRowsKey = "DAWBREAKER.ChordSurface.fourRows"

    // P stays the global Play Surface toggle; backslash replaces its chord slot. Rows run in
    // the order the strips are stacked: number row = triads, QWERTY = sevenths, home row = first
    // optional row, Z to / = second optional row. The home row has 11 keys and the bottom row 10;
    // the strips past them play by touch.
    static let keys: [[String]] = [
        Array("1234567890-=").map(String.init),
        Array("qwertyuio\\[]").map(String.init),
        Array("asdfghjkl;'").map(String.init),
        Array("zxcvbnm,./").map(String.init)
    ]
    /// Keys chord typing always owns (the first three rows).
    static let inputs = Set(keys.prefix(3).flatMap { $0 })

    /// The typing key printed on a strip, "" when it has none.
    static func key(row: Int, column: Int) -> String {
        guard keys.indices.contains(row), keys[row].indices.contains(column) else { return "" }
        return keys[row][column]
    }

    /// Does chord typing take this key? The Z to / row only while a fourth strip row shows;
    /// otherwise Z / X stay the octave keys and the rest keep their shortcuts.
    static func takes(_ input: String, defaults: UserDefaults = .standard) -> Bool {
        if inputs.contains(input) { return true }
        guard keys[3].contains(input) else { return false }
        return rows(picks: picks(defaults.string(forKey: picksKey) ?? ""), fourRows: defaults.bool(forKey: fourRowsKey)).count == 4
    }

    /// Saved optional picks, in row order ("Sus,Dim" = row 3 Sus, row 4 Dim). Unknown names and
    /// repeats are dropped, so a type never shows twice.
    static func picks(_ stored: String) -> [Row] {
        var out: [Row] = []
        for name in stored.split(separator: ",") {
            if let row = Row(rawValue: String(name)), Row.optional.contains(row), !out.contains(row) { out.append(row) }
        }
        return Array(out.prefix(2))
    }
    static func store(_ picks: [Row]) -> String { picks.map(\.rawValue).joined(separator: ",") }

    /// Every row on the surface: triads, sevenths, then one optional row (two with the
    /// fourth row on).
    static func rows(picks: [Row], fourRows: Bool) -> [Row] {
        [.triad, .seventh] + picks.prefix(fourRows ? 2 : 1)
    }

    /// A Sus / Dim / Alt key was tapped. A lit type goes off. An unlit type fills a free optional
    /// row, or takes over the row picked longest ago; the other row stays where it is.
    static func toggle(_ type: Row, picks: [Row], oldest: Int, fourRows: Bool) -> (picks: [Row], oldest: Int) {
        var list = Array(picks.prefix(fourRows ? 2 : 1))
        if let index = list.firstIndex(of: type) {
            list.remove(at: index)
            return (list, 0)
        }
        if list.count < (fourRows ? 2 : 1) {
            list.append(type)
            return (list, 0)
        }
        let slot = fourRows ? min(1, max(0, oldest)) : 0
        list[slot] = type
        return (list, fourRows ? 1 - slot : 0)
    }

    /// The fourth-row key: on fills the second optional row (and the first, if empty) with
    /// types not already showing; off keeps row 3 and drops row 4.
    static func setFourRows(_ on: Bool, picks: [Row]) -> [Row] {
        guard on else { return Array(picks.prefix(1)) }
        var list = Array(picks.prefix(2))
        for type in Row.optional where list.count < 2 && !list.contains(type) { list.append(type) }
        return list
    }

    /// The chord a strip plays: `offset` semitones above the key's root (12 and up = next
    /// octave), built from the scale where the root is in it.
    static func chord(offset: Int, keyRoot: Int, row: Row, degrees: [Int]) -> SurfaceChord {
        let pc = ((offset % 12) + 12) % 12
        let triad: [Int], seventh: [Int]
        if let degree = degrees.firstIndex(of: pc) {
            func interval(_ step: Int) -> Int {
                let index = degree + step
                return degrees[index % degrees.count] + 12 * (index / degrees.count) - degrees[degree]
            }
            triad = [0, interval(2), interval(4)]
            seventh = triad + [interval(6)]
        } else {
            triad = ChordShape.major.tones
            seventh = ChordShape.dominant7.tones
        }
        var tones: [Int]
        switch row {
        case .triad: tones = triad
        case .seventh: tones = seventh
        case .sus, .dim, .alt:
            // Never the same chord as the triad or seventh above it: first a shape that stays
            // in the scale, then any shape of the type.
            let taken = [Set(triad.map { $0 % 12 }), Set(seventh.map { $0 % 12 })]
            let fresh = row.candidates.filter { !taken.contains(Set($0.classes)) }
            let inScale = fresh.first { shape in shape.tones.allSatisfy { degrees.contains((pc + $0) % 12) } }
            tones = (inScale ?? fresh.first ?? row.candidates[0]).tones
        }
        let root = keyRoot + offset
        if let shape = ChordShape.all.first(where: { $0.tones.sorted() == tones.sorted() }) {
            return SurfaceChord(root: root, shapeID: shape.id)
        }
        return SurfaceChord(root: root, shapeID: "", scaleTones: tones)
    }

    static let majorDegrees = [0, 2, 4, 5, 7, 9, 11]

    /// The strips, one array per row. `tonic` picks the layout's roots (Circle of Fifths may fix
    /// it); `keyRoot` and `scale` decide each chord's quality.
    static func grid(tonic: Int, keyRoot: Int? = nil, layout: SurfaceChordLayout = .scaleDegree, rows: [Row],
                     custom: [SurfaceChord], scale: MusicScale? = nil) -> [[SurfaceChord]] {
        let key = ((keyRoot ?? tonic) % 12 + 12) % 12
        let degrees = scale?.degrees ?? majorDegrees
        let offsets: [Int]
        if layout == .scaleDegree {
            offsets = (0..<12).map { degrees[$0 % degrees.count] + 12 * ($0 / degrees.count) }
        } else {
            offsets = layout.roots(tonic: tonic).map { ($0 - key + 12) % 12 }
        }
        let predefined = rows.map { row in offsets.map { chord(offset: $0, keyRoot: key, row: row, degrees: degrees) } }
        return custom.isEmpty ? predefined : predefined + [Array(custom.prefix(12))]
    }

    static func chord(input: String, bank: Int, projectRoot: Int, defaults: UserDefaults = .standard, scale: MusicScale? = nil) -> SurfaceChord? {
        guard let row = keys.firstIndex(where: { $0.contains(input) }),
              let col = keys[row].firstIndex(of: input) else { return nil }
        let fixedRoot = defaults.object(forKey: "DAWBREAKER.ChordSurface.root") as? Int ?? -1
        let layout = defaults.string(forKey: "DAWBREAKER.ChordSurface.layout")
            .flatMap(SurfaceChordLayout.init(rawValue:)) ?? .scaleDegree
        let rows = self.rows(picks: picks(defaults.string(forKey: picksKey) ?? ""),
                             fourRows: defaults.bool(forKey: fourRowsKey))
        let custom = defaults.data(forKey: "DAWBREAKER.ChordSurface.custom")
            .flatMap { try? JSONDecoder().decode([SurfaceChord].self, from: $0) } ?? []
        let chords = grid(tonic: layout == .circleOfFifths && fixedRoot >= 0 ? fixedRoot : projectRoot,
                          keyRoot: projectRoot, layout: layout, rows: rows, custom: custom, scale: scale)
        // Custom bank: learned chords on the number row. Otherwise each key row plays its own
        // strip row; the home row is silent until an optional row is picked.
        if bank == 2 && (custom.isEmpty || row != 0) { return nil }
        let index = bank == 2 ? rows.count : row
        guard bank == 2 || index < rows.count,
              chords.indices.contains(index), chords[index].indices.contains(col) else { return nil }
        return chords[index][col]
    }
}

// The pitch wheel is spring-loaded; the modulation wheel retains its position.
// Both are actual MIDI controllers, not visual-only controls.
private struct PlaySurfaceExpressionRail: View {
    let session: Session
    @ObservedObject var expression: PlaySurfaceExpression

    var body: some View {
        VStack(spacing: 5) {
            PlaySurfaceExpressionWheel(name: "MOD", value: Double(expression.modulation) / 127, color: Hardware.capAmber,
                  changed: { session.setPlaySurfaceModulation(Int(($0 * 127).rounded())) }, ended: {})
            PlaySurfaceExpressionWheel(name: "PITCH", value: Double(expression.pitch) / 16383, color: Hardware.accent,
                  changed: { session.setPlaySurfacePitch(Int(($0 * 16383).rounded())) },
                  ended: { session.setPlaySurfacePitch(8192) })
        }
    }

}

// Each wheel owns its own press state; scrolling over it must not send MIDI CC or pitch.
private struct PlaySurfaceExpressionWheel: View {
    let name: String
    let value: Double
    let color: Color
    let changed: (Double) -> Void
    let ended: () -> Void
    @State private var wheelGate = PressGate()
    @GestureState private var pressing = false
    @State private var active = false

    var body: some View {
        VStack(spacing: 2) {
            Text(name).font(.system(size: 9, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            GeometryReader { geo in
                let travel = max(1, geo.size.height - 8)
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.82))
                    Capsule().fill(color).frame(width: 22, height: 3)
                        .offset(y: 3 + CGFloat(1 - value) * travel)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .updating($pressing) { _, state, _ in state = true }
                    .onChanged { g in
                        guard wheelGate.admit(g.startLocation) else { return }
                        active = true
                        changed(min(1, max(0, 1 - Double((g.location.y - 4) / travel))))
                    }
                    .onEnded { g in
                        _ = wheelGate.end(g.startLocation)
                        finish()
                    })
            }
        }
        .onChange(of: pressing) { if !$0 { wheelGate.reset(); finish() } }
        .onDisappear { wheelGate.reset(); finish() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name == "MOD" ? "Modulation wheel" : "Pitch bend wheel")
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            changed(min(1, max(0, value + (direction == .increment ? 0.0625 : -0.0625))))
        }
    }
    private func finish() {
        guard active else { return }
        active = false
        ended()
    }
}
