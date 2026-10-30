// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import SwiftUI
import UIKit

// MARK: - Typing keys (pure logic, checked by MS26SelfTest)

/// The iPad's typing keyboard (Magic Keyboard, Smart Keyboard, any Bluetooth keyboard) as a
/// music keyboard, laid out like GarageBand's and Logic's Musical Typing:
///
///         W E   T Y U   O P
///        A S D F G H J K L ; '      a semitone per key, A = the lowest C on the screen keys
///       Z X C V                     Z / X octave down / up, C / V softer / louder
///
/// Keys are read by where they sit on the keyboard (the HID usage), not by the letter they
/// type, so the layout is the same with any keyboard language. A plays the lowest C of the
/// on-screen keyboard, so typed notes light its keys, and Z / X move the same OCTAVE as the
/// on-screen buttons.
///
/// This holds no UIKit state, so the self-test can play it like a person typing.
struct MS26TypingKeys {
    enum Control: Equatable { case octaveDown, octaveUp, softer, louder }

    enum Action: Equatable {
        case noteOn(UInt8, velocity: UInt8)
        case noteOff(UInt8)
        /// OCTAVE moved (or is already at its end): the new lowest C.
        case octave(base: Int)
        /// The typing velocity changed (or is already at its end).
        case velocity(UInt8)
        /// One of ours, nothing to do (a key that already sounds, or the key coming back up).
        case nothing
    }

    /// The 18 note keys, in order: semitones above the lowest C.
    static let noteKeys: [(code: Int, semitone: Int)] = [
        (UIKeyboardHIDUsage.keyboardA.rawValue, 0),
        (UIKeyboardHIDUsage.keyboardW.rawValue, 1),
        (UIKeyboardHIDUsage.keyboardS.rawValue, 2),
        (UIKeyboardHIDUsage.keyboardE.rawValue, 3),
        (UIKeyboardHIDUsage.keyboardD.rawValue, 4),
        (UIKeyboardHIDUsage.keyboardF.rawValue, 5),
        (UIKeyboardHIDUsage.keyboardT.rawValue, 6),
        (UIKeyboardHIDUsage.keyboardG.rawValue, 7),
        (UIKeyboardHIDUsage.keyboardY.rawValue, 8),
        (UIKeyboardHIDUsage.keyboardH.rawValue, 9),
        (UIKeyboardHIDUsage.keyboardU.rawValue, 10),
        (UIKeyboardHIDUsage.keyboardJ.rawValue, 11),
        (UIKeyboardHIDUsage.keyboardK.rawValue, 12),
        (UIKeyboardHIDUsage.keyboardO.rawValue, 13),
        (UIKeyboardHIDUsage.keyboardL.rawValue, 14),
        (UIKeyboardHIDUsage.keyboardP.rawValue, 15),
        (UIKeyboardHIDUsage.keyboardSemicolon.rawValue, 16),
        (UIKeyboardHIDUsage.keyboardQuote.rawValue, 17)
    ]

    static let controlKeys: [(code: Int, control: Control)] = [
        (UIKeyboardHIDUsage.keyboardZ.rawValue, .octaveDown),
        (UIKeyboardHIDUsage.keyboardX.rawValue, .octaveUp),
        (UIKeyboardHIDUsage.keyboardC.rawValue, .softer),
        (UIKeyboardHIDUsage.keyboardV.rawValue, .louder)
    ]

    /// C / V step through these. Typed notes have no touch to measure, so they play at one
    /// velocity, like Musical Typing.
    static let velocities: [UInt8] = [40, 55, 70, 85, 100, 115, 127]
    static let defaultVelocity: UInt8 = 100

    private static let semitoneByCode: [Int: Int] = Dictionary(uniqueKeysWithValues: noteKeys.map { ($0.code, $0.semitone) })
    private static let controlByCode: [Int: Control] = Dictionary(uniqueKeysWithValues: controlKeys.map { ($0.code, $0.control) })

    /// Keys we took down (so their release is ours too, and nothing else gets half a press).
    private var down: Set<Int> = []
    /// The note each held key started. A key keeps its note when OCTAVE moves while it is held,
    /// so letting go always stops what it started.
    private var keyNotes: [Int: UInt8] = [:]
    /// How many keys hold each note (after an octave move two keys can share one): it sounds
    /// once and stops when the last of them comes up.
    private var holders: [UInt8: Int] = [:]

    var soundingNotes: Set<UInt8> { Set(holders.keys) }

    /// A key went down. nil: not ours (a shortcut with ⌘, ⌃ or ⌥, or a key we don't use), pass
    /// it on to the rest of the app.
    mutating func keyDown(_ code: Int, shortcut: Bool, base: Int, velocity: UInt8) -> Action? {
        guard !shortcut else { return nil }
        if let semitone = Self.semitoneByCode[code] {
            guard !down.contains(code) else { return .nothing }
            down.insert(code)
            let note = MS26KeybedGeometry.clampedBase(base) + semitone
            guard (0...127).contains(note) else { return .nothing }
            let key = UInt8(note)
            keyNotes[code] = key
            let count = holders[key, default: 0]
            holders[key] = count + 1
            return count == 0 ? .noteOn(key, velocity: velocity) : .nothing
        }
        if let control = Self.controlByCode[code] {
            guard !down.contains(code) else { return .nothing }
            down.insert(code)
            let current = MS26KeybedGeometry.clampedBase(base)
            switch control {
            case .octaveDown: return .octave(base: MS26KeybedGeometry.clampedBase(current - 12))
            case .octaveUp: return .octave(base: MS26KeybedGeometry.clampedBase(current + 12))
            case .softer: return .velocity(Self.stepped(velocity, by: -1))
            case .louder: return .velocity(Self.stepped(velocity, by: 1))
            }
        }
        return nil
    }

    /// A key came up. nil: we never took it down, pass it on.
    mutating func keyUp(_ code: Int) -> Action? {
        guard down.remove(code) != nil else { return nil }
        guard let note = keyNotes.removeValue(forKey: code) else { return .nothing }
        let count = holders[note, default: 0]
        if count <= 1 {
            holders[note] = nil
            return count == 1 ? .noteOff(note) : .nothing
        }
        holders[note] = count - 1
        return .nothing
    }

    /// Let go of everything (the app left the screen, a text field took the keyboard, the page
    /// closed). Returns the notes to stop; the keys' later releases are no longer ours.
    mutating func releaseAll() -> [UInt8] {
        let notes = holders.keys.sorted()
        holders.removeAll()
        keyNotes.removeAll()
        down.removeAll()
        return notes
    }

    /// The next velocity up or down the C / V ladder from wherever `velocity` is now.
    static func stepped(_ velocity: UInt8, by step: Int) -> UInt8 {
        let nearest = velocities.indices.min { abs(Int(velocities[$0]) - Int(velocity)) < abs(Int(velocities[$1]) - Int(velocity)) } ?? 0
        return velocities[min(max(nearest + step, 0), velocities.count - 1)]
    }
}

// MARK: - SwiftUI

/// Puts the typing keyboard on a page. It draws nothing and takes no touches; while `active` it
/// holds the keyboard focus so key presses reach it.
struct MS26ComputerKeyboard: UIViewRepresentable {
    let engine: AudioEngineHost
    /// The shared OCTAVE (the same setting the on-screen OCTAVE buttons change).
    @Binding var baseNote: Int
    let active: Bool

    func makeUIView(context: Context) -> MS26KeyCatcherView {
        let view = MS26KeyCatcherView()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        configure(view)
        return view
    }

    func updateUIView(_ view: MS26KeyCatcherView, context: Context) {
        configure(view)
    }

    static func dismantleUIView(_ view: MS26KeyCatcherView, coordinator: ()) {
        view.shutDown()
    }

    private func configure(_ view: MS26KeyCatcherView) {
        let engine = engine
        let base = $baseNote
        view.onNoteOn = { note, velocity in engine.noteOn(note, velocity: velocity) }
        view.onNoteOff = { note in engine.noteOff(note) }
        view.onOctave = { next in if base.wrappedValue != next { base.wrappedValue = next } }
        view.onReadout = { text in engine.showReadout(text) }
        view.baseNote = baseNote
        view.active = active
    }
}

// MARK: - UIKit

/// An invisible view that takes the keyboard focus and turns key presses into notes.
///
/// It steps aside for text: while a preset name is being typed the text field has the keyboard
/// (and any held notes are released first), and the keys come back here when typing ends.
final class MS26KeyCatcherView: UIView {
    var onNoteOn: (UInt8, UInt8) -> Void = { _, _ in }
    var onNoteOff: (UInt8) -> Void = { _ in }
    var onOctave: (Int) -> Void = { _ in }
    var onReadout: (String) -> Void = { _ in }
    var baseNote = 48

    var active = false {
        didSet {
            guard active != oldValue else { return }
            if active {
                claimSoon(retry: false)
            } else {
                releaseAll()
                if isFirstResponder { _ = resignFirstResponder() }
            }
        }
    }

    private static let velocityKey = "MS26.TypingVelocity.v1"
    /// Shared by every page and kept between launches, like OCTAVE.
    private static var velocity: UInt8 {
        get {
            let saved = UserDefaults.standard.integer(forKey: velocityKey)
            return MS26TypingKeys.velocities.contains(UInt8(clamping: saved)) ? UInt8(clamping: saved) : MS26TypingKeys.defaultVelocity
        }
        set { UserDefaults.standard.set(Int(newValue), forKey: velocityKey) }
    }

    private var keys = MS26TypingKeys()
    private var observers: [NSObjectProtocol] = []
    private var shuttingDown = false
    /// If something else keeps taking the keyboard focus, take it back a few times only, then
    /// wait for the next clear moment (app back on screen, typing finished, page shown).
    private var retryTimes: [TimeInterval] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        let center = NotificationCenter.default
        let reclaim: (Notification) -> Void = { [weak self] _ in self?.claimSoon(retry: false) }
        observers = [
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.releaseAll()
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main, using: reclaim),
            center.addObserver(forName: UITextField.textDidEndEditingNotification, object: nil, queue: .main, using: reclaim),
            center.addObserver(forName: UITextView.textDidEndEditingNotification, object: nil, queue: .main, using: reclaim)
        ]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    // Never takes a touch: the faceplate and keys underneath work exactly as before.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }

    override var canBecomeFirstResponder: Bool { active && !shuttingDown && window != nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { releaseAll() } else { claimSoon(retry: false) }
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            releaseAll()
            // Something else took the keyboard. Take it back unless it's a text field (typing a
            // name) or this page is going away.
            claimSoon(retry: true)
        }
        return resigned
    }

    /// The page closed.
    func shutDown() {
        shuttingDown = true
        releaseAll()
        if isFirstResponder { _ = resignFirstResponder() }
    }

    // MARK: presses

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var notOurs = Set<UIPress>()
        for press in presses {
            guard active, let key = press.key else { notOurs.insert(press); continue }
            let shortcut = !key.modifierFlags.intersection([.command, .control, .alternate]).isEmpty
            let velocity = Self.velocity
            guard let action = keys.keyDown(key.keyCode.rawValue, shortcut: shortcut, base: baseNote, velocity: velocity) else {
                notOurs.insert(press)
                continue
            }
            perform(action)
        }
        if !notOurs.isEmpty { super.pressesBegan(notOurs, with: event) }
    }

    override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        super.pressesChanged(presses, with: event)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        lift(presses, event: event, cancelled: false)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        lift(presses, event: event, cancelled: true)
    }

    private func lift(_ presses: Set<UIPress>, event: UIPressesEvent?, cancelled: Bool) {
        var notOurs = Set<UIPress>()
        for press in presses {
            guard let key = press.key, let action = keys.keyUp(key.keyCode.rawValue) else {
                notOurs.insert(press)
                continue
            }
            perform(action)
        }
        guard !notOurs.isEmpty else { return }
        if cancelled { super.pressesCancelled(notOurs, with: event) } else { super.pressesEnded(notOurs, with: event) }
    }

    private func perform(_ action: MS26TypingKeys.Action) {
        switch action {
        case let .noteOn(note, velocity):
            onNoteOn(note, velocity)
        case let .noteOff(note):
            onNoteOff(note)
        case let .octave(base):
            baseNote = base
            onOctave(base)
            onReadout("OCTAVE  " + MS26KeybedGeometry(baseNote: base).rangeText)
        case let .velocity(value):
            Self.velocity = value
            onReadout("VELOCITY  \(value)")
        case .nothing:
            break
        }
    }

    private func releaseAll() {
        for note in keys.releaseAll() { onNoteOff(note) }
    }

    // MARK: keyboard focus

    private func claimSoon(retry: Bool) {
        if retry {
            let now = ProcessInfo.processInfo.systemUptime
            retryTimes = retryTimes.filter { now - $0 < 3 }
            guard retryTimes.count < 3 else { return }
            retryTimes.append(now)
        } else {
            retryTimes.removeAll()
        }
        // Next turn of the main loop (a little later for a retry), so whoever just took the
        // focus has settled and SwiftUI has finished laying the page out.
        DispatchQueue.main.asyncAfter(deadline: .now() + (retry ? 0.3 : 0.05)) { [weak self] in
            self?.claim()
        }
    }

    private func claim() {
        guard canBecomeFirstResponder, !isFirstResponder,
              UIApplication.shared.applicationState == .active else { return }
        if let current = UIResponder.ms26CurrentFirstResponder {
            // The other page's typing keys have it, or someone is typing a name.
            if current is MS26KeyCatcherView || current is UIKeyInput { return }
        }
        _ = becomeFirstResponder()
    }
}

private extension UIResponder {
    private static weak var ms26Found: UIResponder?

    /// Whoever has the keyboard focus right now (nil if nobody).
    static var ms26CurrentFirstResponder: UIResponder? {
        ms26Found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.ms26ReportFirstResponder), to: nil, from: nil, for: nil)
        return ms26Found
    }

    @objc func ms26ReportFirstResponder() {
        UIResponder.ms26Found = self
    }
}
