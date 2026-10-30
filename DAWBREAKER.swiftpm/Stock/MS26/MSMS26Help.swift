// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - HELP (the ? key on the top bar)
//
// For people who have never used MS26 (or an MS-20) before. While ? is lit:
//   • touch any knob, switch, jack or button: a small bubble next to it says what it does, and
//     the control still works, so you can turn the knob you are reading about;
//   • with a trackpad or mouse on the iPad, just point at a control.
// Each bubble shows for 3.5 seconds (Settings › Help bubbles changes that). Tap ? again to turn
// HELP off. ? is off every time MS26 opens (the app, or the plug-in in Logic Pro and other hosts).
//
// Speed: HELP only watches where touches land (MS26HelpTouchWatcher); it never takes a touch from
// a control. Only the bubble redraws when it changes. Nothing touches the engine.

final class MS26Help: ObservableObject {
    /// ? is lit.
    @Published private(set) var isOn = false
    /// The bubble on screen, if any.
    @Published private(set) var shown: Shown?

    struct Shown: Equatable {
        let id: String
        /// The control's touch area, in main-screen points (1536 wide, y = 0 at the top bar).
        let frame: CGRect
        var round = false
        /// Changes with every show, so an old timer can't close a newer bubble.
        let serial: Int
    }

    /// How long each bubble stays (Settings › Help bubbles), kept for the whole app.
    static let secondsKey = "MS26.HelpSeconds.v1"
    static let defaultSeconds = 3.5
    static let secondsRange: ClosedRange<Double> = 1...10

    static var seconds: Double {
        let saved = UserDefaults.standard.object(forKey: secondsKey) as? Double ?? defaultSeconds
        return min(max(saved, secondsRange.lowerBound), secondsRange.upperBound)
    }

    private var serial = 0
    private var pointedAt: String?

    func toggle() {
        isOn.toggle()
        shown = nil
        pointedAt = nil
    }

    /// A touch landed on a control: show its bubble (again, if it was already showing) for
    /// `seconds`.
    func show(_ id: String, frame: CGRect, round: Bool = false) {
        guard isOn, MS26HelpText.tips[id] != nil else { return }
        serial += 1
        let mine = serial
        shown = Shown(id: id, frame: frame, round: round, serial: mine)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.seconds) { [weak self] in
            if self?.shown?.serial == mine { self?.shown = nil }
        }
    }

    /// The trackpad pointer moved: a bubble for each control it reaches (not again for every
    /// movement over the same one, so the bubble still goes after `seconds`).
    func point(at spot: MS26HelpSpot?) {
        guard isOn, spot?.id != pointedAt else { return }
        pointedAt = spot?.id
        if let spot { show(spot.id, frame: spot.frame, round: spot.round) }
    }
}

// MARK: - Where the touch spots are (main-screen points)

struct MS26HelpSpot: Identifiable {
    let id: String
    let frame: CGRect
    var round = false

    init(_ id: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, round: Bool = false) {
        self.id = id
        self.frame = CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)
        self.round = round
    }
}

enum MS26HelpSpots {
    /// The faceplate starts 90 points down the screen (under the top bar).
    static let faceplateY: CGFloat = 90

    /// The ? key itself (not a spot: it must keep working while help is on).
    static let helpKey = CGPoint(x: 1380, y: 46)

    /// Top bar, matching TopBarControls in HardwareSynthScreen.swift.
    static let topBar: [MS26HelpSpot] = [
        MS26HelpSpot("top.previous", x: 414, y: 47, width: 44, height: 68),
        MS26HelpSpot("top.display", x: 665, y: 47, width: 458, height: 62),
        MS26HelpSpot("top.next", x: 922, y: 47, width: 44, height: 68),
        MS26HelpSpot("top.cpu", x: 1011, y: 47, width: 100, height: 62),
        MS26HelpSpot("top.voices", x: 1110.5, y: 46, width: 77, height: 58),
        MS26HelpSpot("top.settings", x: 1188.5, y: 46, width: 58, height: 60),
        MS26HelpSpot("top.undo", x: 1252.5, y: 46, width: 61, height: 60),
        MS26HelpSpot("top.redo", x: 1316.5, y: 46, width: 61, height: 60),
        MS26HelpSpot("top.panic", x: 1462, y: 47, width: 86, height: 64)
    ]

    /// Every knob, switch and jack on the faceplate, plus the PATCH ROUTER title and the INPUT
    /// LEVEL lamps. Controls added to the layout file later get a spot automatically.
    static let faceplate: [MS26HelpSpot] = {
        let layout = PanelLayout.shared
        var spots: [MS26HelpSpot] = []
        for spec in layout.knobs where spec.x >= 0 && spec.y >= 0 {
            let area = spec.touchArea
            spots.append(MS26HelpSpot(spec.id, x: spec.x, y: spec.y + faceplateY,
                                      width: area.width, height: area.height, round: !spec.isSwitch))
        }
        for spec in layout.jacks where spec.x >= 0 {
            spots.append(MS26HelpSpot("jack." + spec.id, x: spec.x, y: spec.y + faceplateY,
                                      width: 40, height: 40, round: true))
        }
        spots.append(MS26HelpSpot("router.title", x: 480, y: 557, width: 190, height: 34))
        spots.append(MS26HelpSpot("inputLevel", x: 1437, y: 170, width: 128, height: 56))
        return spots
    }()

    /// Bottom rail, matching BottomRailControls in HardwareSynthScreen.swift. `y` is where the rail
    /// starts on screen.
    static func rail(y: CGFloat, plugin: Bool) -> [MS26HelpSpot] {
        var spots = [
            MS26HelpSpot("rail.bankA", x: 68, y: y + 48, width: 58, height: 62),
            MS26HelpSpot("rail.bankB", x: 128, y: y + 48, width: 58, height: 62),
            MS26HelpSpot("rail.fx", x: 188, y: y + 48, width: 58, height: 62),
            MS26HelpSpot("rail.run", x: 276, y: y + 48, width: 82, height: 62),
            MS26HelpSpot("rail.sequencer", x: 416, y: y + 48, width: 196, height: 62),
            MS26HelpSpot("rail.midiLearn", x: 799, y: y + 48, width: 168, height: 62),
            MS26HelpSpot("rail.audition", x: 1102, y: y + 48, width: 50, height: 50, round: true),
            MS26HelpSpot("masterVolume", x: 1232, y: y + 47.5, width: 58, height: 58, round: true)
        ]
        if plugin {
            spots.append(MS26HelpSpot("rail.hostSync", x: 983, y: y + 48, width: 168, height: 62))
        } else {
            spots.append(MS26HelpSpot("rail.keyboard", x: 615, y: y + 48, width: 168, height: 62))
        }
        return spots
    }
}

// MARK: - What each control does (short: one or two sentences for someone brand new)

enum MS26HelpText {
    struct Tip {
        let title: String
        let text: String
    }

    static let tips: [String: Tip] = {
        var all: [String: Tip] = [:]
        func add(_ id: String, _ title: String, _ text: String) { all[id] = Tip(title: title, text: text) }

        // Top bar
        add("top.previous", "PREVIOUS PRESET", "Loads the sound before this one.")
        add("top.display", "PATCH MEMORY", "Shows the bank and sound you are on, or the value of the control you turn. Tap it to browse, save and favorite sounds.")
        add("top.next", "NEXT PRESET", "Loads the next sound.")
        add("top.cpu", "CPU", "How hard the iPad is working to make the sound. Under 80% is safe.")
        add("top.voices", "VOICES", "Tap to switch between MONO (one note at a time, for basses and leads) and POLY (six notes, for chords).")
        add("top.settings", "SETTINGS", "Voice mode, audio buffer, MIDI and tips on patching.")
        add("top.undo", "UNDO", "Steps back through your knob, switch, cord and preset changes.")
        add("top.redo", "REDO", "Puts back a change you undid.")
        add("top.panic", "PANIC", "Stops every note and the sequencer at once. Use it if a note gets stuck.")

        // OSCILLATOR A and B
        for (osc, name) in [("A", "oscA"), ("B", "oscB")] {
            add(name + "Wave", "OSC \(osc) WAVE", "Picks the oscillator's basic tone: SAW (bright, buzzy), SQUARE (hollow), TRI (soft), or the ARC and EDGE wavetables.")
            add(name + "Oct", "OSC \(osc) OCTAVE", "Moves this oscillator up or down by whole octaves, from -3 to +3.")
            add(name + "PW", "OSC \(osc) PW", "Pulse width: changes the shape of the wave, from thin and nasal to full and round.")
            add(name + "PWMAmt", "OSC \(osc) PWM AMOUNT", "How much the PWM SOURCE moves the pulse width. Turn it up for a moving, chorus-like tone.")
            add(name + "PWMSrc", "OSC \(osc) PWM SOURCE", "What moves the pulse width: MANUAL (only the PW knob), the LFO, or ENV 2.")
        }
        add("masterTune", "OSC A TUNE", "Fine-tunes oscillator A up or down, in semitones.")
        add("oscBDetune", "OSC B TUNE", "Fine-tunes oscillator B against A. A small offset makes the two beat for a fatter sound.")

        // MIXER
        add("oscALevel", "MIX · OSC A", "How loud oscillator A is in the mix.")
        add("oscBLevel", "MIX · OSC B", "How loud oscillator B is in the mix.")
        add("noiseLevel", "MIX · NOISE", "Adds white noise: hiss for breath, wind, snares and hats.")
        add("extInLevel", "MIX · EXT IN", "Feeds the voice's own sound back into the filter, through FOLLOW / INPUT, for grit and growl.")

        // FILTER
        add("hpfCutoff", "HIGH PASS CUTOFF", "Removes the lows below this point. Turn it up to thin the sound out.")
        add("hpfPeak", "HIGH PASS RESONANCE", "Boosts the sound right at the high-pass cutoff for a sharper edge.")
        add("lpfCutoff", "LOW PASS CUTOFF", "Removes the highs above this point. Turn it down for a darker, warmer sound. The main tone knob.")
        add("lpfPeak", "LOW PASS RESONANCE", "Boosts the sound at the low-pass cutoff. High settings squeal and whistle.")
        add("keyTrack", "KEY TRACK", "Makes the filter follow the keys, so higher notes come out brighter.")
        add("envAmount", "ENV AMT", "How far ENV 2 opens the low-pass filter on each note. Turn CUTOFF down first to hear it.")
        add("modAmount", "MOD AMT", "How much the LFO sweeps the low-pass cutoff, for wah and wobble.")
        add("filterDrive", "DRIVE", "Pushes the filter harder for warmth and distortion.")

        // MODULATION
        add("modRate", "LFO RATE", "How fast the LFO (a slow wave that moves other controls) runs. With SYNC on, it steps through note lengths.")
        add("lfoShape", "LFO SHAPE", "The shape of the LFO's movement: SINE, TRIANGLE, SQUARE or SAW.")
        add("lfoFade", "LFO FADE", "Fades the LFO in over this time after each note, like a player adding vibrato.")
        add("lfoRetrig", "LFO RETRIG", "ON: the LFO starts from the top with every new note. OFF: it runs freely.")
        add("lfoSync", "LFO SYNC", "ON: the LFO follows the song's tempo, and RATE steps through note values from 4 bars to 1/32, dotted and triplet too.")
        add("glide", "GLIDE", "Slides the pitch from one note to the next. Turn it up for longer slides.")
        add("drone", "DRONE", "Holds the sound open so MS26 plays without a key. Great for pads and testing knobs.")

        // ENV 1 (AMP) and ENV 2 (MOD)
        for (number, what) in [("1", "the volume"), ("2", "the filter (through ENV AMT), PWM or a cord")] {
            add("env\(number)Attack", "ENV \(number) ATTACK", "How long \(what) takes to rise when a key goes down.")
            add("env\(number)Decay", "ENV \(number) DECAY", "How long it takes to fall from the peak to the SUSTAIN level.")
            add("env\(number)Sustain", "ENV \(number) SUSTAIN", "The level it holds while the key stays down.")
            add("env\(number)SustainTime", "ENV \(number) SUS TIME", "How long the sustain lasts. At HOLD it holds until you let go; lower, it fades out over that time.")
            add("env\(number)Release", "ENV \(number) RELEASE", "How long it takes to fade out after you let go of the key.")
        }
        all["env1Attack"] = Tip(title: "ENV 1 ATTACK", text: "How long the volume takes to rise when a key goes down. Short for plucks, long for swells.")

        // FOLLOW / INPUT
        add("followGain", "INPUT GAIN", "How loud the voice's own sound reaches FOLLOW / INPUT.")
        add("followSensitivity", "SENSITIVITY", "How strongly the follower reacts to the sound.")
        add("followAttack", "FOLLOW", "How fast the follower rises when the sound gets louder.")
        add("followRelease", "FOLLOW RELEASE", "How fast the follower falls when the sound gets quieter.")
        add("followGate", "THRESHOLD", "How loud the sound must get before GATE restarts the envelopes.")
        add("followOutput", "ENV OUT", "How strong the FOLLOW jack's signal is.")
        add("followGateSwitch", "GATE", "ON: the envelopes restart each time the sound swells past THRESHOLD while a key is held.")
        add("inputLevel", "INPUT LEVEL", "Shows how loud the sound reaching FOLLOW / INPUT is.")

        // PATCH ROUTER
        add("router.title", "PATCH ROUTER", "Connect a SOURCE to a DESTINATION with a cord: drag from one jack to the other, or tap a jack or a cord to open the patch router menu. A source can feed many destinations, and a destination mixes up to four sources. Tap this title for the big router, with a depth knob for every cord.")
        let source = " Tap it to pick a DESTINATION, or drag a cord from it."
        add("jack.oscAOut", "SOURCE · OSC A", "Oscillator A's sound." + source)
        add("jack.oscBOut", "SOURCE · OSC B", "Oscillator B's sound." + source)
        add("jack.whiteNoise", "SOURCE · NOISE", "White noise." + source)
        add("jack.espAmp", "SOURCE · EXT IN", "The voice's own sound through INPUT GAIN." + source)
        add("jack.mgTriangle", "SOURCE · LFO", "The LFO's slow wave, set by RATE and SHAPE." + source)
        add("jack.eg1Out", "SOURCE · ENV 1", "Envelope 1's shape on every note." + source)
        add("jack.eg2Out", "SOURCE · ENV 2", "Envelope 2's shape on every note." + source)
        add("jack.espEnvelope", "SOURCE · FOLLOW", "Rises and falls with how loud the sound is." + source)
        add("jack.keyboardTrigger", "SOURCE · GATE", "On while a key is held, off when you let go." + source)
        add("jack.seqCV", "SOURCE · SEQ CV", "The sequencer's step values." + source)
        add("jack.velocity", "SOURCE · VEL", "How hard you play each note." + source)
        add("jack.keyboardCV", "SOURCE · KB", "Higher for higher notes on the keyboard." + source)
        add("jack.wheel", "SOURCE · MW", "The mod wheel." + source)
        add("jack.aftertouch", "SOURCE · AT", "Aftertouch: how hard you press a key after it is down." + source)
        add("jack.random", "SOURCE · RND", "A new random value on every note and LFO cycle." + source)
        let destination = " Patch a SOURCE here to move it."
        add("jack.pitchA", "DESTINATION · A PITCH", "Oscillator A's pitch." + destination)
        add("jack.pitchB", "DESTINATION · B PITCH", "Oscillator B's pitch." + destination)
        add("jack.pwmA", "DESTINATION · PWM A", "Oscillator A's pulse width." + destination)
        add("jack.pwmB", "DESTINATION · PWM B", "Oscillator B's pulse width." + destination)
        add("jack.hpf", "DESTINATION · HP CUTOFF", "The high-pass cutoff." + destination)
        add("jack.lpf", "DESTINATION · LP CUTOFF", "The low-pass cutoff." + destination)
        add("jack.hpRes", "DESTINATION · HP RES", "The high-pass resonance." + destination)
        add("jack.lpRes", "DESTINATION · LP RES", "The low-pass resonance." + destination)
        add("jack.drive", "DESTINATION · FILTER DRIVE", "How hard the filter is driven." + destination)
        add("jack.initialGain", "DESTINATION · AMP", "The volume." + destination)
        add("jack.pan", "DESTINATION · PAN", "Left / right position." + destination)
        add("jack.eg1Trigger", "DESTINATION · ENV 1 TRIG", "Restarts envelope 1 each time a gate arrives here.")
        add("jack.trigger", "DESTINATION · ENV 2 TRIG", "Restarts envelope 2 each time a gate arrives here.")

        // Bottom rail
        add("rail.bankA", "BANK A", "Jumps to the first ANALOG sound.")
        add("rail.bankB", "BANK B", "Jumps to the first WEST COAST sound.")
        add("rail.fx", "FX", "Opens the expansion rack: MOD / FOLLOW, the sequencer and tuning.")
        add("rail.run", "PLAY", "Starts and stops the step sequencer.")
        add("rail.sequencer", "SEQUENCER", "The 12 step lamps. Tap to open the analog sequencer and set its steps.")
        add("rail.keyboard", "KEYBOARD", "Shows or hides the on-screen keyboard.")
        add("rail.midiLearn", "MIDI LEARN", "Tap, touch a knob, then move a knob on your MIDI controller: now it turns that knob.")
        add("rail.hostSync", "HOST SYNC", "ON: the sequencer follows the song's tempo and play / stop.")
        add("rail.audition", "OUTPUT LAMP", "Lights with the sound. Tap it to play a test note.")
        add("masterVolume", "OUTPUT", "This sound's level. It is saved with the preset.")
        return all
    }()
}

// MARK: - Which control a touch landed on

extension MS26HelpSpots {
    /// The spot under a point (main-screen points): the nearest centre when two touch areas meet.
    static func spot(at point: CGPoint, in spots: [MS26HelpSpot]) -> MS26HelpSpot? {
        spots.filter { $0.frame.contains(point) }
            .min { hypot($0.frame.midX - point.x, $0.frame.midY - point.y) < hypot($1.frame.midX - point.x, $1.frame.midY - point.y) }
    }
}

/// Reports where touches land and where the trackpad pointer is, without taking either from the
/// controls underneath: it watches the window with gesture recognizers that never recognize.
/// Points are in this view's own coordinates (lay it over the whole screen).
struct MS26HelpTouchWatcher: UIViewRepresentable {
    enum Event { case touch, pointer, pointerGone }
    let onEvent: (CGPoint, Event) -> Void

    func makeUIView(context: Context) -> MS26HelpWatchView {
        let view = MS26HelpWatchView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.onEvent = onEvent
        return view
    }

    func updateUIView(_ view: MS26HelpWatchView, context: Context) {
        view.onEvent = onEvent
    }

    static func dismantleUIView(_ view: MS26HelpWatchView, coordinator: ()) {
        view.stopWatching()
    }
}

final class MS26HelpWatchView: UIView, UIGestureRecognizerDelegate {
    var onEvent: ((CGPoint, MS26HelpTouchWatcher.Event) -> Void)?
    private let touches: MS26TouchSpy = {
        let spy = MS26TouchSpy(target: nil, action: nil)
        spy.cancelsTouchesInView = false
        spy.delaysTouchesBegan = false
        spy.delaysTouchesEnded = false
        return spy
    }()
    private lazy var hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:)))
    private weak var watched: UIWindow?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window !== watched else { return }
        stopWatching()
        guard let window else { return }
        touches.delegate = self
        hover.delegate = self
        touches.onBegan = { [weak self] touch in
            guard let self else { return }
            self.onEvent?(touch.location(in: self), .touch)
        }
        window.addGestureRecognizer(touches)
        window.addGestureRecognizer(hover)
        watched = window
    }

    func stopWatching() {
        watched?.removeGestureRecognizer(touches)
        watched?.removeGestureRecognizer(hover)
        watched = nil
    }

    @objc private func hovered(_ recognizer: UIHoverGestureRecognizer) {
        switch recognizer.state {
        case .began, .changed: onEvent?(recognizer.location(in: self), .pointer)
        default: onEvent?(recognizer.location(in: self), .pointerGone)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// Sees every touch begin and never recognizes, so every control still gets its touches.
final class MS26TouchSpy: UIGestureRecognizer {
    var onBegan: ((UITouch) -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        touches.forEach { onBegan?($0) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finishIfDone(event) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finishIfDone(event) }

    /// Once every finger is up, fail (which resets it for the next touch).
    private func finishIfDone(_ event: UIEvent) {
        let down = event.allTouches?.contains { $0.phase != .ended && $0.phase != .cancelled } ?? false
        if !down { state = .failed }
    }
}

// MARK: - The bubble

/// The small plate next to the control: its name in the red display lettering, then what it
/// does. It takes no touches, so the controls under it still work.
struct MS26HelpBubble: View {
    @ObservedObject var help: MS26Help
    /// The main screen's size in its own points.
    let canvas: CGSize

    @State private var size = CGSize(width: Self.width, height: 90)
    @AppStorage(MS26TextSize.storageKey) private var textSize = MS26TextSize.standard

    static let width: CGFloat = 300
    /// The card widens with Settings > Text size, so bigger letters still get a few words a line.
    private var width: CGFloat { Self.width * max(1, MS26TextSize.scale(textSize)) }
    private static let gap: CGFloat = 12
    private static let margin: CGFloat = 8

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let shown = help.shown, let tip = MS26HelpText.tips[shown.id] {
                let place = placement(for: shown.frame)
                ring(shown)
                plate(tip)
                    .background(alignment: .topLeading) {
                        pointer.position(place.pointer)
                    }
                    .background(GeometryReader { proxy in
                        Color.clear
                            .onAppear { size = proxy.size }
                            .onChange(of: proxy.size) { size = $0 }
                    })
                    .offset(x: place.origin.x, y: place.origin.y)
                    .transition(.opacity)
                    .id(shown.serial)
            }
        }
        .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
        .animation(.easeOut(duration: 0.12), value: help.shown)
        .allowsHitTesting(false)
    }

    private func plate(_ tip: MS26HelpText.Tip) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tip.title)
                .font(.system(size: 13 * MS26TextSize.scale(textSize), weight: .black, design: .monospaced))
                .foregroundStyle(MS26Palette.memoryRed.opacity(0.96))
                .shadow(color: MS26Palette.memoryRed.opacity(0.45), radius: 3)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(tip.text)
                .font(.custom("AvenirNextCondensed-Medium", size: 18 * MS26TextSize.scale(textSize)))
                .foregroundStyle(MS26Palette.cream)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(width: width, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(red: 0.030, green: 0.028, blue: 0.025).opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(MS26Palette.panelEdge, lineWidth: 1.4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .inset(by: 3)
                .stroke(MS26Palette.line, lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.7), radius: 8, y: 3)
    }

    /// An amber ring around the control the bubble is about.
    private func ring(_ shown: MS26Help.Shown) -> some View {
        let shape = shown.round ? AnyShape(Circle().inset(by: 3)) : AnyShape(RoundedRectangle(cornerRadius: 6).inset(by: 2))
        let amber = Color(red: 1.0, green: 0.72, blue: 0.30)
        return shape
            .stroke(amber.opacity(0.95), lineWidth: 2)
            .shadow(color: amber.opacity(0.8), radius: 5)
            .frame(width: shown.frame.width, height: shown.frame.height)
            .offset(x: shown.frame.minX, y: shown.frame.minY)
            .transition(.opacity)
            .id(-shown.serial)
    }

    /// A little diamond behind the plate: the plate covers its inner half, so only the tip
    /// pointing at the control shows.
    private var pointer: some View {
        Rectangle()
            .fill(Color(red: 0.030, green: 0.028, blue: 0.025))
            .overlay(Rectangle().stroke(MS26Palette.panelEdge, lineWidth: 1.4))
            .frame(width: 12, height: 12)
            .rotationEffect(.degrees(45))
    }

    private struct Placement {
        let origin: CGPoint
        /// Centre of the pointer diamond, on the plate edge facing the control (plate points).
        let pointer: CGPoint
    }

    /// Beside the control on the faceplate (right of it, or left near the right edge); under the
    /// top bar buttons; above the bottom rail buttons. Always kept on screen.
    private func placement(for frame: CGRect) -> Placement {
        let w = size.width, h = size.height
        let maxX = canvas.width - w - Self.margin, maxY = canvas.height - h - Self.margin
        func clampX(_ x: CGFloat) -> CGFloat { min(max(x, Self.margin), maxX) }
        func clampY(_ y: CGFloat) -> CGFloat { min(max(y, Self.margin), maxY) }

        if frame.maxY <= MS26HelpSpots.faceplateY + 4 {
            let origin = CGPoint(x: clampX(frame.midX - w / 2), y: frame.maxY + Self.gap)
            return Placement(origin: origin,
                             pointer: CGPoint(x: min(max(frame.midX - origin.x, 16), w - 16), y: 0))
        }
        if frame.minY >= canvas.height - 100 {
            let origin = CGPoint(x: clampX(frame.midX - w / 2), y: frame.minY - Self.gap - h)
            return Placement(origin: origin,
                             pointer: CGPoint(x: min(max(frame.midX - origin.x, 16), w - 16), y: h))
        }
        let right = frame.maxX + Self.gap
        let onRight = right + w <= canvas.width - Self.margin
        let origin = CGPoint(x: onRight ? right : frame.minX - Self.gap - w, y: clampY(frame.midY - h / 2))
        return Placement(origin: origin,
                         pointer: CGPoint(x: onRight ? 0 : w, y: min(max(frame.midY - origin.y, 14), h - 14)))
    }
}
