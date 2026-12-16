import SwiftUI

// A native workspace window; opening P never changes the arrangement's layout.
struct PlaySurfaceLayer: View {
    @EnvironmentObject private var session: Session
    @PaletteWatch() private var paletteWatch: ColorPalette
    @State private var savedFrame: CGRect?
    private let minimum = CGSize(width: 340, height: 220)

    var body: some View {
        GeometryReader { geo in
            if session.playSurfaceOpen && !session.popUpsHidden {
                let w = min(1040, max(340, geo.size.width - 60))
                let h = min(380, max(220, geo.size.height * 0.6))
                let initial = CGRect(x: (geo.size.width - w) / 2, y: geo.size.height - h - 32, width: w, height: h)
                let frame = WindowFrames.clamp(savedFrame ?? initial, in: geo.size, minimum: minimum)
                FloatingWindowFrame(frame: frame,
                                    handles: WindowHandles(titleHeight: 32, edge: 8, bottom: 8, grip: .mark, name: "Play Surface"),
                                    dragged: { WindowFrames.dragged($0, handle: $1, by: $2, in: geo.size, minimum: minimum) },
                                    ended: { savedFrame = $0 }) { f, mover in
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
            }
        }
    }
}

/// Play Surfaces (P): an on-screen keyboard for the selected MIDI track. Notes go into the
/// MIDI input ring like a hardware keyboard's, so Scale Lock (with its key / scale menu and the
/// Map to Whites and Reject Out options), recording and the MIDI FX chain all apply — and the track's instrument is what sounds. While it is open, the hardware
/// keyboard is a piano too (KeyHost): its note keys and Z / X play, every other shortcut still works.
struct PlaySurfaceView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var lowestOctave = 3            // C3 at the left edge
    @State private var octaves = 2
    private var velocity: Int { session.noteVelocity }

    private var midiTrackID: UUID? {
        guard let id = session.selectedChannelID, session.project.track(id)?.kind == .midi else { return nil }
        return id
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Hardware.hairline).frame(height: 1)
            scaleLockBar
            if midiTrackID != nil {
                PlayKeyboard(session: session, lowestPitch: 12 * (lowestOctave + 1), octaves: octaves, velocity: velocity,
                             key: session.project.key)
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
    }

    private var header: some View {
        HStack(spacing: 10) {
            EngravedLabel(text: "KEYBOARD", size: 10, color: Hardware.textSecondary)
            if let id = midiTrackID {
                Text(session.live(id).name)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Hardware.textPrimary)
            }
            Spacer()
            HStack(spacing: 2) {
                stepKey("minus") { lowestOctave = max(-1, lowestOctave - 1) }
                Text("C\(lowestOctave)").font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Hardware.textPrimary).frame(width: 34)
                stepKey("plus") { lowestOctave = min(7, lowestOctave + 1) }
            }
            .padding(3).neuRaised(Hardware.control, corner: 6, depth: 2)
            HStack(spacing: 2) {
                stepKey("minus") { octaves = max(1, octaves - 1) }
                Text("\(octaves) OCT").font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Hardware.textPrimary).frame(width: 44)
                stepKey("plus") { octaves = min(4, octaves + 1) }
            }
            .padding(3).neuRaised(Hardware.control, corner: 6, depth: 2)
            HStack(spacing: 6) {
                EngravedLabel(text: "VEL", size: 9, color: Hardware.textSecondary)
                Slider(value: Binding(get: { Double(session.noteVelocity) }, set: { session.noteVelocity = Int($0) }), in: 1...127)
                    .frame(width: 110).tint(Hardware.accent)
                Text(MIDIValueDisplay.current.text(velocity)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Hardware.textPrimary).lineLimit(1).frame(width: 44)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(DockBarFill(palette: paletteWatch))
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
            optionBox("MAP TO WHITES", on: key.mapToWhites) { session.setKey(mapToWhites: !key.mapToWhites) }
            optionBox("REJECT OUT", on: key.rejectOut) { session.setKey(rejectOut: !key.rejectOut) }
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
        guard key.scaleLock else { return "Scale Lock off: every key plays its own note." }
        if key.mapToWhites { return "White keys play \(key.rootName) \(key.scale.name) in order; black keys are silent." }
        if key.rejectOut { return "Notes outside \(key.rootName) \(key.scale.name) are not played or recorded." }
        return "Notes outside \(key.rootName) \(key.scale.name) snap to the nearest note in the key."
    }

    private func stepKey(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                .frame(width: 26, height: 22)
        }
        .buttonStyle(.plain)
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
