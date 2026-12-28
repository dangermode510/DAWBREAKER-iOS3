// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
import SwiftUI
import UIKit
import Combine

/// Control-thread state shared by both hardware input paths and all on-screen fingers.
final class NitrousPerformance: ObservableObject {
    @Published private(set) var activeInputs: Set<String> = []
    @Published private(set) var chordName = "—"
    @Published var inversion = 0 {
        didSet { if oldValue != inversion, let session { revoice(session: session) } }
    }
    @Published var keyMode = true
    @Published var split = false
    @Published var splitAt = 6
    @Published var sus2 = false
    private var held = NitrousHeldState()
    private var bases: [String: [Int]] = [:]
    private weak var session: Session?

    func pitch(_ slot: Int, session: Session) -> Int? {
        let key = session.project.key
        return NitrousHarmony.rootPitch(slot: slot, octave: session.playSurfaceTypingOctave,
                                        tonic: key.root, degrees: key.scale.degrees, locked: key.scaleLock,
                                        split: split, splitAt: splitAt)
    }
    func down(_ input: String, id: String, session: Session) {
        guard session.playSurfaceNitrous, session.playSurfaceOpen, !session.popUpsHidden,
              !session.projectsPageShowing, session.renderJob?.background != false,
              let track = session.selectedChannelID, session.project.track(track)?.kind == .midi,
              !held.contains(id) else { return }
        self.session = session
        if NitrousHarmony.quality(input) != nil || NitrousHarmony.ext(input) != nil {
            held.modifier(id: id, input: input)
            activeInputs = held.activeInputs
            return
        }
        guard let slot = NitrousHarmony.rootKeys.firstIndex(of: input), let root = pitch(slot, session: session) else { return }
        let key = session.project.key
        let base = NitrousHarmony.chord(root: root, quality: held.quality, extensions: held.extensions,
                                         keyMode: keyMode, tonic: key.root, degrees: key.scale.degrees,
                                         inversion: 0, sus2: sus2)
        let notes = NitrousHarmony.voiced(base, inversion: inversion)
        // Exact single batch: roots mapped here, never mapped a second time by Scale Lock.
        let fresh = held.newNotes(notes)
        guard fresh.isEmpty || session.liveChordOn(fresh, velocity: session.noteVelocity) else { return }
        held.hold(id: id, input: input, notes: notes)
        bases[id] = base
        chordName = NitrousHarmony.name(root: root, pitches: notes)
        activeInputs = held.activeInputs
    }
    @discardableResult func up(_ id: String, session: Session) -> Bool {
        guard held.contains(id) else { return false }
        let off = held.release(id)
        bases[id] = nil
        if !off.isEmpty { session.liveChordOff(off) }
        activeInputs = held.activeInputs
        if held.roots.isEmpty { chordName = "—" }
        return true
    }
    private func revoice(session: Session) {
        guard !held.roots.isEmpty else { return }
        let next = held.revoiced(bases, inversion: inversion)
        let before = Set(held.pitchCounts.keys), after = Set(next.pitchCounts.keys)
        let on = after.subtracting(before).sorted()
        let off = before.subtracting(after).sorted()
        guard on.isEmpty || session.liveChordOn(on, velocity: session.noteVelocity) else { return }
        held = next
        if !off.isEmpty { session.liveChordOff(off) }
    }
    func releaseAll(session: Session) {
        let notes = held.clear()
        bases.removeAll(keepingCapacity: true)
        if !notes.isEmpty { session.liveChordOff(notes) }
        if !activeInputs.isEmpty { activeInputs = [] }
        if chordName != "—" { chordName = "—" }
    }
}

struct NitrousSurface: View {
    @EnvironmentObject private var session: Session
    @ObservedObject var performance: NitrousPerformance
    @PaletteWatch() private var palette: ColorPalette
    var body: some View {
        VStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Text(performance.chordName).font(.system(size: 22, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.accent).lineLimit(1).frame(minWidth: 90)
                        .accessibilityLabel("Playing chord \(performance.chordName)")
                    Button { performance.keyMode.toggle() } label: {
                        Text(performance.keyMode ? "KEY" : "NOTE").font(Hardware.label(10))
                            .padding(.horizontal, 8).frame(height: 32)
                            .neuKey(on: performance.keyMode, fill: Hardware.control, onFill: Hardware.accent, corner: 5, depth: 2)
                    }.buttonStyle(.plain).accessibilityLabel("Key mode")
                    Button { performance.inversion = max(-12, performance.inversion - 1) } label: {
                        Image(systemName: "minus").frame(width: 36, height: 32)
                    }.buttonStyle(.plain).accessibilityLabel("Lower chord voicing")
                    NitrousVoicingDial(performance: performance)
                    Button { performance.inversion = min(12, performance.inversion + 1) } label: {
                        Image(systemName: "plus").frame(width: 36, height: 32)
                    }.buttonStyle(.plain).accessibilityLabel("Raise chord voicing")
                    if performance.split {
                        Menu {
                            ForEach(1..<12, id: \.self) { n in
                                Button(NitrousHarmony.rootKeys[n].uppercased()) { performance.splitAt = n }
                            }
                        } label: {
                            Text("Split · \(NitrousHarmony.rootKeys[performance.splitAt].uppercased())")
                                .font(Hardware.label(10)).padding(.horizontal, 5).frame(height: 32)
                        }.accessibilityLabel("Choose split key")
                    }
                    Button { performance.sus2.toggle() } label: {
                        Text(performance.sus2 ? "SUS2" : "SUS4").font(Hardware.label(10)).padding(.horizontal, 6).frame(height: 32)
                    }.buttonStyle(.plain).accessibilityLabel("Suspended chord variation")
                }
                .foregroundStyle(Hardware.textPrimary)
                .fixedSize(horizontal: true, vertical: false)
            }.frame(height: 36)
            NitrousBoard(session: session, performance: performance, accent: palette.accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onDisappear { performance.releaseAll(session: session) }
    }
}

/// Tap swaps the split/octave root layout; drag rotates one actual chord note per step.
private struct NitrousVoicingDial: View {
    @ObservedObject var performance: NitrousPerformance
    @State private var origin: Int?
    @State private var gate = PressGate()
    @GestureState private var dragging = false
    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                Circle().fill(Hardware.control)
                Circle().strokeBorder(Hardware.hairline, lineWidth: 1)
                Capsule().fill(Hardware.accent).frame(width: 2, height: 9)
                    .offset(y: -9).rotationEffect(.degrees(Double(performance.inversion) * 11.25))
            }.frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text("VOICING \(performance.inversion)").font(Hardware.label(9))
                Text(performance.split ? "SPLIT" : "OCTAVE").font(Hardware.label(9)).foregroundStyle(Hardware.textSecondary)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 5)
            .updating($dragging) { _, live, _ in live = true }
            .onChanged { g in
            guard gate.admit(g.startLocation) else { return }
            if origin == nil { origin = performance.inversion }
            performance.inversion = min(12, max(-12, (origin ?? 0) - Int((g.translation.height / 12).rounded())))
        }.onEnded { g in _ = gate.end(g.startLocation); origin = nil })
        .onChange(of: dragging) { if !$0 { gate.reset(); origin = nil } }
        .onDisappear { gate.reset(); origin = nil }
        .onTapGesture { performance.split.toggle() }
        .accessibilityLabel("Chord voicing")
        .accessibilityValue("\(performance.inversion), \(performance.split ? "Split" : "Octave")")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: performance.inversion = min(12, performance.inversion + 1)
            case .decrement: performance.inversion = max(-12, performance.inversion - 1)
            @unknown default: break
            }
        }
        .accessibilityAction(named: Text("Switch split or octave")) { performance.split.toggle() }
    }
}

/// Single multitouch canvas: pads on the left, playable piano keys on the right. The
/// displayed note names are the exact scale-mapped roots, even when the physical keys are black.
private struct NitrousBoard: UIViewRepresentable {
    let session: Session
    @ObservedObject var performance: NitrousPerformance
    let accent: Color
    func makeUIView(context: Context) -> Board {
        let view = Board()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        return view
    }
    func updateUIView(_ view: Board, context: Context) {
        view.session = session
        view.performance = performance
        view.accent = UIColor(accent)
        view.setNeedsDisplay()
    }
    static func dismantleUIView(_ view: Board, coordinator: ()) { view.flush() }

    final class Board: UIView {
        weak var session: Session?
        weak var performance: NitrousPerformance?
        var accent = UIColor.systemBlue
        private var contacts: [UITouch: (id: String, input: String)] = [:]
        private struct Cell { let input: String; let rect: CGRect; let dark: Bool; let modifier: Bool; let title: String }
        private var cells: [Cell] {
            let width = max(1, bounds.width), height = max(1, bounds.height)
            let modifierWidth = min(240, max(width * 0.37, min(160, width * 0.47)))
            let keyboardWidth = max(1, width - modifierWidth - 6)
            let start = modifierWidth + 6
            let padWidth = modifierWidth / 4
            let half = height / 2
            var result: [Cell] = []
            for row in 0..<2 { for column in 0..<4 {
                let label = row == 0 ? NitrousHarmony.Quality.allCases[column].rawValue : NitrousHarmony.Extension.allCases[column].rawValue
                let input = row == 0 ? NitrousHarmony.typeKeys[column] : NitrousHarmony.extensionKeys[column]
                let rect = CGRect(x: CGFloat(column) * padWidth, y: CGFloat(row) * half, width: padWidth, height: half).insetBy(dx: 2, dy: 2)
                result.append(Cell(input: input, rect: rect, dark: true, modifier: true, title: label))
            }}
            let whites = [0, 2, 4, 5, 7, 9, 11]
            let blacks = [(1, 1), (3, 2), (6, 4), (8, 5), (10, 6)]
            let w = keyboardWidth / 7
            func label(_ n: Int) -> String {
                guard let session, let p = performance?.pitch(n, session: session) else { return "—" }
                return "\(MusicalKey.noteNames[p % 12])\(p / 12 - 1)"
            }
            for (i, n) in whites.enumerated() {
                let rect = CGRect(x: start + CGFloat(i) * w, y: 0, width: w, height: height).insetBy(dx: 1, dy: 1)
                result.append(Cell(input: NitrousHarmony.rootKeys[n], rect: rect, dark: false, modifier: false, title: label(n)))
            }
            for (n, position) in blacks {
                let rect = CGRect(x: start + CGFloat(position) * w - w * 0.31, y: 1, width: w * 0.62, height: height * 0.58)
                result.append(Cell(input: NitrousHarmony.rootKeys[n], rect: rect, dark: true, modifier: false, title: label(n)))
            }
            return result
        }
        override func draw(_ rect: CGRect) {
            let held = performance?.activeInputs ?? []
            for cell in cells where cell.rect.width > 0 && cell.rect.height > 0 {
                let on = held.contains(cell.input)
                let path = UIBezierPath(roundedRect: cell.rect, cornerRadius: cell.modifier ? 6 : 3)
                let fill = on ? accent : cell.dark ? UIColor(Hardware.control) : UIColor(Hardware.ivory)
                fill.setFill(); path.fill()
                UIColor(Hardware.hairline).setStroke(); path.lineWidth = 1; path.stroke()
                let ink: UIColor = on ? UIColor(Hardware.onAccent) : cell.dark ? UIColor(Hardware.textPrimary) : .black
                let font = UIFont.monospacedSystemFont(ofSize: min(12, max(7, cell.rect.width / 3.8)), weight: .semibold)
                let labels = [cell.title, cell.input.uppercased()]
                for (i, label) in labels.enumerated() {
                    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
                    let text = label as NSString, size = text.size(withAttributes: attributes)
                    let y = cell.modifier ? cell.rect.midY - CGFloat(1 - i) * size.height : cell.rect.maxY - CGFloat(2 - i) * size.height - 3
                    text.draw(at: CGPoint(x: cell.rect.midX - size.width / 2, y: y), withAttributes: attributes)
                }
            }
        }
        private func cell(at touch: UITouch) -> Cell? {
            let p = touch.location(in: self)
            return cells.reversed().first { $0.rect.contains(p) }
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            // If both hands land in one UIKit event, install modifier pads before the roots.
            let hits = touches.compactMap { touch in cell(at: touch).map { (touch, $0) } }
            for (touch, cell) in hits.sorted(by: { $0.1.modifier && !$1.1.modifier }) { down(touch, cell: cell) }
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            for touch in touches {
                let next = cell(at: touch)
                if contacts[touch]?.input == next?.input { continue }
                up(touch)
                if let next { down(touch, cell: next) }
            }
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { touches.forEach(up) }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touches.forEach(up) }
        override func willMove(toWindow newWindow: UIWindow?) { if newWindow == nil { flush() }; super.willMove(toWindow: newWindow) }
        private func down(_ touch: UITouch, cell: Cell) {
            guard let session, let performance else { return }
            let id = "touch:" + UUID().uuidString
            contacts[touch] = (id, cell.input)
            performance.down(cell.input, id: id, session: session)
            setNeedsDisplay()
        }
        private func up(_ touch: UITouch) {
            guard let owner = contacts.removeValue(forKey: touch), let session else { return }
            performance?.up(owner.id, session: session)
            setNeedsDisplay()
        }
        func flush() { Array(contacts.keys).forEach(up) }
    }
}
