import SwiftUI

/// Play Surfaces (P): an on-screen keyboard for the selected MIDI track. Notes go into the
/// MIDI input ring like a hardware keyboard's, so Scale Lock, recording and the MIDI FX chain
/// all apply — and the track's instrument is what sounds. While it is open, the hardware
/// keyboard is a piano too (KeyHost) and every shortcut stands aside.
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
            if midiTrackID != nil {
                PlayKeyboard(session: session, lowestPitch: 12 * (lowestOctave + 1), octaves: octaves, velocity: velocity)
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
        .background(Hardware.panel)
        .overlay(alignment: .top) { Rectangle().fill(Hardware.seam).frame(height: 1) }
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
            .padding(3).background(RoundedRectangle(cornerRadius: 6).fill(Hardware.rail))
            HStack(spacing: 2) {
                stepKey("minus") { octaves = max(1, octaves - 1) }
                Text("\(octaves) OCT").font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Hardware.textPrimary).frame(width: 44)
                stepKey("plus") { octaves = min(4, octaves + 1) }
            }
            .padding(3).background(RoundedRectangle(cornerRadius: 6).fill(Hardware.rail))
            Button { session.setKey(scaleLock: !session.project.key.scaleLock) } label: {
                Text("SCALE LOCK · \(session.project.key.rootName) \(session.project.key.scale.name.uppercased())").font(Hardware.label(9)).kerning(1)
                    .foregroundStyle(session.project.key.scaleLock ? Color.black.opacity(0.85) : Hardware.textPrimary)
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 4).fill(session.project.key.scaleLock ? Hardware.accent : Hardware.rail))
            }.buttonStyle(.plain)
            HStack(spacing: 6) {
                EngravedLabel(text: "VEL", size: 9, color: Hardware.textSecondary)
                Slider(value: Binding(get: { Double(session.noteVelocity) }, set: { session.noteVelocity = Int($0) }), in: 1...127)
                    .frame(width: 110).tint(Hardware.accent)
                Text(MIDIValueDisplay.current.text(velocity)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Hardware.textPrimary).lineLimit(1).frame(width: 44)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(Hardware.surround)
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
        v.setNeedsDisplay()
    }

    final class KeyboardUIView: UIView {
        weak var session: Session?
        var lowestPitch = 48
        var octaves = 2
        var velocity = 100
        private var held: [UITouch: Int] = [:]
        private var downCount: [Int: Int] = [:]
        private var scaleMaskCache: UInt16 = 0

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

        override func draw(_ rect: CGRect) {
            guard let ctx = UIGraphicsGetCurrentContext() else { return }
            let w = bounds.width / CGFloat(whiteCount)
            let whiteSemis = [0, 2, 4, 5, 7, 9, 11]
            for i in 0..<whiteCount {
                let p = lowestPitch + (i / 7) * 12 + whiteSemis[i % 7]
                let r = CGRect(x: CGFloat(i) * w, y: 0, width: w, height: bounds.height).insetBy(dx: 1, dy: 1)
                let down = (downCount[p] ?? 0) > 0
                ctx.setFillColor(down ? UIColor(Hardware.capAmber).cgColor : UIColor(Hardware.ivory).cgColor)
                ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: 4).cgPath); ctx.fillPath()
                if p % 12 == 0 {
                    let label = "C\(p / 12 - 1)" as NSString
                    label.draw(at: CGPoint(x: r.minX + 5, y: r.maxY - 18),
                               withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 10, weight: .medium),
                                                .foregroundColor: UIColor.black.withAlphaComponent(0.55)])
                }
            }
            let blackH = bounds.height * 0.6
            for p in lowestPitch..<(lowestPitch + octaves * 12) where Self.blackOffsets.contains(p % 12) {
                let r = CGRect(x: blackX(for: p, whiteWidth: w), y: 0, width: w * 0.62, height: blackH)
                let down = (downCount[p] ?? 0) > 0
                ctx.setFillColor(down ? UIColor(Hardware.capAmber).cgColor : UIColor(Hardware.capBlack).cgColor)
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
