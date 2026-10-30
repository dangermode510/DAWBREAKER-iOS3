// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import SwiftUI
import UIKit

// MARK: - Keybed geometry (pure maths, checked by MS26SelfTest)

/// Where every key is, and which key a finger is on.
///
/// 37 keys from C to C, three octaves, like the MS-20: 22 white keys of equal width, drawn
/// straight (no perspective). The black keys sit where they do on a piano: C♯ and D♯ split
/// C–E into five equal parts, F♯ G♯ A♯ split F–B into seven, so each group is symmetric and
/// every octave is the same. Positions are in white-key widths from the left edge of the keys
/// and in fractions of the key length, so they hold at any size the keyboard is drawn.
struct MS26KeybedGeometry {
    static let whiteCount = 22
    static let octaves = 3
    /// Black key width, in white-key widths.
    static let blackWidth: CGFloat = 0.58
    /// How far down the white keys the black keys reach (fraction of the key length).
    static let blackLength: CGFloat = 0.63
    /// The OCTAVE buttons step the lowest C from C1 up to C6 (top key C9; MIDI stops at G9).
    static let lowestBase = 24
    static let highestBase = 84
    /// Black key centres in one octave: (semitones above the C, white-key widths from the C).
    static let blackCenters: [(semitone: Int, center: CGFloat)] = [
        (1, 0.9), (3, 2.1), (6, 3 + 6.0 / 7.0), (8, 5.0), (10, 6 + 1.0 / 7.0)
    ]

    /// Softest and loudest velocity a touch can play (back of the key → front edge).
    static let softVelocity: CGFloat = 70
    static let loudVelocity: CGFloat = 127

    struct BlackKey: Hashable {
        let note: Int
        /// Centre, in white-key widths from the left edge of the keys.
        let center: CGFloat
    }

    /// The lowest key (always a C).
    let baseNote: Int
    let whiteNotes: [Int]
    let blackKeys: [BlackKey]

    init(baseNote: Int) {
        let base = Self.clampedBase(baseNote)
        self.baseNote = base
        let steps = [0, 2, 4, 5, 7, 9, 11]
        var whites: [Int] = []
        for index in 0..<Self.whiteCount {
            whites.append(base + 12 * (index / 7) + steps[index % 7])
        }
        var blacks: [BlackKey] = []
        for octave in 0..<Self.octaves {
            for (semitone, center) in Self.blackCenters {
                blacks.append(BlackKey(note: base + 12 * octave + semitone, center: CGFloat(octave * 7) + center))
            }
        }
        whiteNotes = whites
        blackKeys = blacks
    }

    /// Any saved value as a lowest C between C1 and C6.
    static func clampedBase(_ note: Int) -> Int {
        let c = Int((Double(note) / 12).rounded(.down)) * 12
        return min(max(c, lowestBase), highestBase)
    }

    var topNote: Int { baseNote + 12 * Self.octaves }
    var canGoDown: Bool { baseNote > Self.lowestBase }
    var canGoUp: Bool { baseNote < Self.highestBase }

    /// "C3-C6" for the OCTAVE display.
    var rangeText: String {
        "C\(baseNote / 12 - 1)-C\(topNote / 12 - 1)"
    }

    /// The key under a finger. `unit` is the touch position on the keys:
    /// x 0...1 across the 22 white keys, y 0...1 from the back of the keys to the front edge.
    /// Black keys win in the back part, like real keys. Velocity follows where the key is
    /// struck: softer near the back, louder at the front edge.
    func hit(_ unit: CGPoint) -> (note: Int, velocity: UInt8)? {
        guard unit.x >= 0, unit.x < 1 else { return nil }
        let x = unit.x * CGFloat(Self.whiteCount)
        let y = min(max(unit.y, 0), 1)
        if y <= Self.blackLength {
            for key in blackKeys where abs(x - key.center) <= Self.blackWidth / 2 {
                return (key.note, Self.velocity(depth: y / Self.blackLength))
            }
        }
        let index = Int(floor(x))
        guard whiteNotes.indices.contains(index) else { return nil }
        return (whiteNotes[index], Self.velocity(depth: y))
    }

    private static func velocity(depth: CGFloat) -> UInt8 {
        let d = min(max(depth, 0), 1)
        return UInt8(softVelocity + (loudVelocity - softVelocity) * d)
    }
}

// MARK: - The playing surface

/// One UIKit multi-touch view laid over every key of the keybed.
///
/// The keybed used to be a row of separate SwiftUI buttons. Each key grabbed the finger that
/// landed on it and kept it, so sliding across the keys held one note instead of playing a run.
/// This works the way Logic's and Zenology's keyboards do:
/// - every finger is tracked on its own (chords, two-hand play)
/// - sliding plays every key the finger crosses (glissando), releasing the one it leaves
/// - a key held by two fingers only stops when both lift
/// - where you strike the key sets the velocity (see MS26KeybedGeometry)
/// - touches go straight from UIKit to the engine, with no gesture-recognizer delay
struct MS26KeybedTouchSurface: UIViewRepresentable {
    let geometry: MS26KeybedGeometry
    let enabled: Bool
    let noteOn: (UInt8, UInt8) -> Void
    let noteOff: (UInt8) -> Void

    func makeUIView(context: Context) -> MS26KeybedTouchView {
        let view = MS26KeybedTouchView()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isMultipleTouchEnabled = true
        view.isExclusiveTouch = false
        configure(view)
        return view
    }

    func updateUIView(_ view: MS26KeybedTouchView, context: Context) {
        configure(view)
    }

    static func dismantleUIView(_ view: MS26KeybedTouchView, coordinator: ()) {
        view.releaseAll()
    }

    private func configure(_ view: MS26KeybedTouchView) {
        view.geometry = geometry
        view.onNoteOn = noteOn
        view.onNoteOff = noteOff
        if view.isUserInteractionEnabled != enabled {
            if !enabled { view.releaseAll() }
            view.isUserInteractionEnabled = enabled
        }
    }
}

final class MS26KeybedTouchView: UIView {
    var geometry = MS26KeybedGeometry(baseNote: 48)
    var onNoteOn: (UInt8, UInt8) -> Void = { _, _ in }
    var onNoteOff: (UInt8) -> Void = { _ in }

    /// The note each finger is holding. A note keeps its finger's note even if OCTAVE moves the
    /// keyboard while the key is held, so lifting the finger always stops what it started.
    private var fingers: [ObjectIdentifier: UInt8] = [:]
    /// How many fingers hold each note: it sounds once and stops when the last finger lifts.
    private var holders: [UInt8: Int] = [:]
    private let strike = UIImpactFeedbackGenerator(style: .light)

    // MARK: touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        strike.prepare()
        var struck = false
        for touch in touches {
            guard let hit = note(for: touch) else { continue }
            fingers[ObjectIdentifier(touch)] = hit.note
            press(hit.note, velocity: hit.velocity)
            struck = true
        }
        if struck { strike.impactOccurred(intensity: 0.55) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            let hit = note(for: touch)
            let held = fingers[id]
            guard hit?.note != held else { continue }
            // The finger crossed onto another key: let go of the old one, strike the new one.
            if let held { release(held) }
            if let hit {
                fingers[id] = hit.note
                press(hit.note, velocity: hit.velocity)
            } else {
                fingers[id] = nil
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        lift(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        lift(touches)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { releaseAll() }
    }

    /// Lets go of every key (keyboard hidden, app left the screen, surface disabled).
    func releaseAll() {
        let sounding = Array(holders.keys)
        holders.removeAll()
        fingers.removeAll()
        for note in sounding { onNoteOff(note) }
    }

    // MARK: helpers

    private func lift(_ touches: Set<UITouch>) {
        for touch in touches {
            if let held = fingers.removeValue(forKey: ObjectIdentifier(touch)) { release(held) }
        }
    }

    private func note(for touch: UITouch) -> (note: UInt8, velocity: UInt8)? {
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return nil }
        let p = touch.location(in: self)
        // Normalised, so the mapping is right however SwiftUI scales the faceplate.
        guard let hit = geometry.hit(CGPoint(x: p.x / size.width, y: p.y / size.height)),
              (0...127).contains(hit.note) else { return nil }
        return (UInt8(hit.note), hit.velocity)
    }

    private func press(_ note: UInt8, velocity: UInt8) {
        let count = holders[note, default: 0]
        holders[note] = count + 1
        if count == 0 { onNoteOn(note, velocity) }
    }

    private func release(_ note: UInt8) {
        let count = holders[note, default: 0]
        if count <= 1 {
            holders[note] = nil
            if count == 1 { onNoteOff(note) }
        } else {
            holders[note] = count - 1
        }
    }
}
