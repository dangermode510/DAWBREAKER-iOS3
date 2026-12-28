// Copyright © 2026 Tyrone Dangerfield. All rights reserved.
import SwiftUI
import UIKit
import Combine

/// Control-thread state shared by both hardware input paths and all on-screen fingers.
final class NitrousPerformance: ObservableObject {
    @Published private(set) var activeInputs: Set<String> = []
    @Published private(set) var chordName = "—"
    @Published var inversion = 0 { didSet { if oldValue != inversion { refresh() } } }
    @Published var keyMode = true { didSet { if oldValue != keyMode { refresh() } } }
    @Published var split = false
    @Published var splitAt = 6
    @Published var sus2 = false { didSet { if oldValue != sus2 { refresh() } } }
    @Published var bassEnabled = true { didSet { if oldValue != bassEnabled { refresh() } } }
    @Published var bassVoicing = 0 { didSet { if oldValue != bassVoicing { refresh() } } }
    @Published var melodyUpper = false
    @Published var articulation: NitrousHarmony.Articulation = .chord {
        didSet {
            guard oldValue != articulation else { return }
            for i in presses.indices { presses[i].phase = 0 }
            timer?.invalidate(); timer = nil; deadline = nil
            refresh()
        }
    }

    private struct Press {
        let id: String
        let input: String
        let root: Int
        let melody: Bool
        var phase = 0
    }
    private struct Voice {
        let press: Press
        let root: Int
        let base: [Int]
        let chord: [Int]
    }
    private var held = NitrousHeldState()
    private var presses: [Press] = []
    private var suppressedUntilUp = Set<String>()
    private var timer: Timer?
    private var deadline: TimeInterval?
    private weak var session: Session?

    func pitch(_ slot: Int, session: Session) -> Int? {
        let key = session.project.key
        return NitrousHarmony.rootPitch(slot: slot, octave: session.playSurfaceTypingOctave,
                                        tonic: key.root, degrees: key.scale.degrees, locked: keyMode || key.scaleLock,
                                        split: split, splitAt: splitAt)
    }
    private func available(_ session: Session) -> Bool {
        session.playSurfaceNitrous && session.playSurfaceOpen && !session.popUpsHidden
            && !session.projectsPageShowing && session.renderJob?.background != false
            && session.selectedChannelID.flatMap { session.project.track($0)?.kind } == .midi
    }
    func down(_ input: String, id: String, session: Session) {
        guard available(session), !suppressedUntilUp.contains(id), !held.contains(id), !presses.contains(where: { $0.id == id }) else { return }
        self.session = session
        if NitrousHarmony.quality(input) != nil || NitrousHarmony.ext(input) != nil {
            held.modifier(id: id, input: input)
        } else {
            guard let slot = NitrousHarmony.rootKeys.firstIndex(of: input), let root = pitch(slot, session: session) else { return }
            // Optional upper keyboard remains melodic while the lower keys hold chords.
            presses.append(Press(id: id, input: input, root: root, melody: melodyUpper && slot >= splitAt))
        }
        refresh()
    }
    @discardableResult func up(_ id: String, session: Session) -> Bool {
        if suppressedUntilUp.remove(id) != nil { return true }
        guard held.contains(id) || presses.contains(where: { $0.id == id }) else { return false }
        // Physical release remains unconditional even if new note-ons are rejected.
        presses.removeAll { $0.id == id }
        held.modifiers.removeAll { $0.id == id }
        if let owner = self.session, available(owner) { refresh() }
        else { releaseAll(session: session) }
        return true
    }
    private func voices(session: Session) -> [Voice] {
        let key = session.project.key
        return presses.map { press in
            let root = keyMode ? NitrousHarmony.scalePitch(press.root, tonic: key.root, degrees: key.scale.degrees) : press.root
            let base = press.melody ? NitrousHarmony.voiced([root], inversion: 0) :
                NitrousHarmony.chord(root: root, quality: held.quality, extensions: held.extensions,
                                     keyMode: keyMode, tonic: key.root, degrees: key.scale.degrees,
                                     inversion: 0, sus2: sus2)
            return Voice(press: press, root: root, base: base,
                         chord: NitrousHarmony.voiced(base, inversion: inversion))
        }
    }
    private func refresh() {
        guard let session else { return }
        guard available(session) else { releaseAll(session: session); return }
        let voices = voices(session: session)
        let bassVoice = bassEnabled ? voices.last(where: { $0.base.count > 1 }) : nil
        var next = NitrousHeldState()
        next.modifiers = held.modifiers
        for voice in voices {
            var notes = articulation.notes(voice.chord, phase: voice.press.phase)
            if bassVoice?.press.id == voice.press.id {
                notes.append(NitrousHarmony.bass(root: voice.root, chord: voice.base, voicing: bassVoicing))
            }
            next.hold(id: voice.press.id, input: voice.press.input, notes: notes)
        }
        let before = Set(held.pitchCounts.keys), after = Set(next.pitchCounts.keys)
        let on = after.subtracting(before).sorted(), off = before.subtracting(after).sorted()
        if on.isEmpty || session.liveChordOn(on, velocity: session.noteVelocity) {
            held = next
        } else {
            // Claim only notes MIDI accepted; still release all obsolete voices.
            var retained = NitrousHeldState()
            retained.modifiers = next.modifiers
            for (id, press) in next.roots {
                retained.hold(id: id, input: press.input, notes: press.notes.filter { before.contains($0) })
            }
            held = retained
        }
        if !off.isEmpty { session.liveChordOff(off) }
        let active = held.activeInputs
        if activeInputs != active { activeInputs = active }
        var display = "—"
        if let voice = voices.last(where: { $0.base.count > 1 }) ?? voices.last {
            let label = NitrousHarmony.name(root: voice.root, pitches: voice.chord)
            if let bassVoice, bassVoice.press.id == voice.press.id {
                let bass = NitrousHarmony.bass(root: voice.root, chord: voice.base, voicing: bassVoicing)
                display = label + ((bass % 12 == (voice.root % 12 + 12) % 12) ? "" :
                    "/" + NitrousHarmony.name(root: bass, pitches: [bass]))
            } else { display = label }
        }
        if chordName != display { chordName = display }
        scheduleIfNeeded(voices: voices, session: session)
    }
    private func scheduleIfNeeded(voices: [Voice], session: Session) {
        let moving = voices.filter { articulation.needsTick(phase: $0.press.phase, count: $0.chord.count) }
        guard let phase = moving.first?.press.phase else {
            timer?.invalidate(); timer = nil; deadline = nil
            return
        }
        guard timer == nil else { return }
        let interval = articulation.interval(tempo: session.project.tempo, phase: phase)
        let now = ProcessInfo.processInfo.systemUptime
        // Absolute repeating deadline prevents ordinary run-loop jitter accumulating.
        // Missed deadlines skip time instead of emitting a burst of late notes.
        let repeating = articulation == .arp || articulation == .harp || articulation == .pattern
        var target = (repeating ? deadline ?? now : now) + interval
        if target <= now { target += (floor((now - target) / interval) + 1) * interval }
        deadline = target
        let next = Timer(timeInterval: max(0.001, target - now), repeats: false) { [weak self] fired in
            guard let self, self.timer === fired else { return }
            self.timer = nil
            self.advance()
        }
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }
    /// The one control-thread clock emits actual input/record/MIDI FX notes, not preview
    /// audio. It stops as soon as the last articulated chord releases.
    func advance() {
        guard let session, available(session) else {
            if let session { releaseAll(session: session) }
            return
        }
        for i in presses.indices { presses[i].phase += 1 }
        refresh()
    }
    /// Stop cancels generated events; keyboard repeat cannot restart a held key until up.
    func cancelForStop(session: Session) {
        let suppressed = suppressedUntilUp.union(presses.map(\.id)).union(held.modifiers.map { $0.id })
        releaseAll(session: session)
        suppressedUntilUp = suppressed
    }

    func releaseAll(session: Session) {
        suppressedUntilUp.removeAll(keepingCapacity: true)
        timer?.invalidate(); timer = nil; deadline = nil
        let notes = held.clear()
        presses.removeAll(keepingCapacity: true)
        if !notes.isEmpty { session.liveChordOff(notes) }
        if !activeInputs.isEmpty { activeInputs = [] }
        if chordName != "—" { chordName = "—" }
        self.session = nil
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
                    Button { performance.bassEnabled.toggle() } label: {
                        Text("BASS").font(Hardware.label(10)).padding(.horizontal, 8).frame(height: 32)
                            .neuKey(on: performance.bassEnabled, fill: Hardware.control, onFill: Hardware.accent, corner: 5, depth: 2)
                    }.buttonStyle(.plain).accessibilityLabel("Independent bass voice")
                    if performance.bassEnabled {
                        NitrousBassDial(performance: performance)
                    }
                    Menu {
                        ForEach(NitrousHarmony.Articulation.allCases, id: \.self) { mode in
                            Button {
                                performance.articulation = mode
                            } label: {
                                if mode == performance.articulation { Label(mode.rawValue, systemImage: "checkmark") }
                                else { Text(mode.rawValue) }
                            }
                        }
                    } label: {
                        Text(performance.articulation.rawValue.uppercased()).font(Hardware.label(10)).padding(.horizontal, 8).frame(height: 32)
                    }.accessibilityLabel("Performance articulation")
                    Button { performance.melodyUpper.toggle() } label: {
                        Text("MELODY").font(Hardware.label(10)).padding(.horizontal, 8).frame(height: 32)
                            .neuKey(on: performance.melodyUpper, fill: Hardware.control, onFill: Hardware.accent, corner: 5, depth: 2)
                    }.buttonStyle(.plain).accessibilityLabel("Play melody on upper keys")
                    if performance.split || performance.melodyUpper {
                        Menu {
                            ForEach(1..<12, id: \.self) { n in
                                Button(NitrousHarmony.rootKeys[n].uppercased()) { performance.splitAt = n }
                            }
                        } label: {
                            Text("\(performance.split ? "Split" : "Melody") · \(NitrousHarmony.rootKeys[performance.splitAt].uppercased())")
                                .font(Hardware.label(10)).padding(.horizontal, 5).frame(height: 32)
                        }.accessibilityLabel("Choose split or melody boundary")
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

/// Bass has its own register dial; double-tap returns to root one octave below.
private struct NitrousBassDial: View {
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
                    .offset(y: -9).rotationEffect(.degrees(Double(performance.bassVoicing) * 11.25))
            }.frame(width: 32, height: 32)
            Text("VOICE \(performance.bassVoicing)").font(Hardware.label(9))
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 5)
            .updating($dragging) { _, live, _ in live = true }
            .onChanged { g in
                guard gate.admit(g.startLocation) else { return }
                if origin == nil { origin = performance.bassVoicing }
                performance.bassVoicing = min(12, max(-12, (origin ?? 0) - Int((g.translation.height / 12).rounded())))
            }.onEnded { g in _ = gate.end(g.startLocation); origin = nil })
        .onChange(of: dragging) { if !$0 { gate.reset(); origin = nil } }
        .onDisappear { gate.reset(); origin = nil }
        .onTapGesture(count: 2) { performance.bassVoicing = 0 }
        .accessibilityLabel("Bass voicing")
        .accessibilityValue(String(performance.bassVoicing))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: performance.bassVoicing = min(12, performance.bassVoicing + 1)
            case .decrement: performance.bassVoicing = max(-12, performance.bassVoicing - 1)
            @unknown default: break
            }
        }
        .accessibilityAction(named: Text("Reset bass voicing")) { performance.bassVoicing = 0 }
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
                let melody = !cell.modifier && performance?.melodyUpper == true && (NitrousHarmony.rootKeys.firstIndex(of: cell.input) ?? 0) >= (performance?.splitAt ?? 6)
                let labels = [cell.title, cell.input.uppercased() + (melody ? " ♪" : "")]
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
