// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import SwiftUI
import UIKit

// MARK: - MIDI LEARN
//
// The MIDI LEARN key on the bottom rail. While it is lit:
//   1. touch any knob or switch on the faceplate, or OUTPUT: it gets a red ring (nothing moves);
//   2. move a knob, fader or button on any MIDI keyboard: from now on that control turns it.
// Double-tap a control while learning to forget its MIDI control. Tap MIDI LEARN to finish.
//
// What is learned belongs to your MIDI gear, not to a sound: it is kept for the whole app (not in
// presets, which don't change) and survives restarts. A learned MIDI control takes over from the
// built-in CC layout in MIDIManager; everything not learned works as before. Notes, pitch bend,
// the sustain pedal (CC 64), bank select, data entry / (N)RPN and channel-mode messages are never
// learned.
//
// Speed: knob CCs already reach the main thread (notes never do: they go straight to the engine
// from the MIDI thread), and a learned CC is one dictionary lookup there. Nothing here runs on the
// audio thread. The rings and touch spots below exist only while MIDI LEARN is lit.

struct MS26MIDIControlMapping: Codable, Equatable {
    /// MIDI channel, 0...15.
    let channel: UInt8
    /// Controller (CC) number.
    let controller: UInt8
    /// The faceplate control it turns (`PanelKnobSpec.id`).
    let control: String
}

final class MS26MIDILearn: ObservableObject {
    /// MIDI LEARN is lit.
    @Published private(set) var isActive = false
    /// The control waiting for a MIDI knob, fader or button.
    @Published private(set) var target: String?
    /// Controls that already answer a MIDI control (they get a dim ring while learning).
    @Published private(set) var mapped: Set<String> = []

    private var mappings: [MS26MIDIControlMapping] = []
    private var byMessage: [Int: PanelKnobSpec] = [:]
    private weak var engine: AudioEngineHost?
    /// Where the mappings are kept (nil: not kept, for the self-test).
    private let storageKey: String?

    /// OUTPUT on the bottom rail (it isn't in the faceplate layout file).
    static let output = PanelKnobSpec(id: "masterVolume", parameter: MS26ParamID.masterVolume.rawValue,
                                      x: 1232, y: 47.5, radius: 24, label: "OUTPUT",
                                      minimum: 0, maximum: 1, law: "linear", defaultValue: 1, values: nil, face: 20.5)

    /// Everything that can be learned: every knob and switch on the faceplate, OUTPUT, and the
    /// 13 MOD AMOUNT knobs under the PATCH ROUTER.
    static let controls: [String: PanelKnobSpec] = {
        var all: [String: PanelKnobSpec] = [:]
        for spec in PanelLayout.shared.knobs where (spec.x >= 0 && spec.y >= 0) || spec.isModAmount { all[spec.id] = spec }
        all[output.id] = output
        return all
    }()

    init(engine: AudioEngineHost?, storageKey: String? = "MS26.MIDILearn.v1") {
        self.engine = engine
        self.storageKey = storageKey
        load()
    }

    // MARK: Learning (main thread)

    /// The MIDI LEARN key.
    func toggle() {
        isActive.toggle()
        target = nil
        engine?.showReadout(isActive ? "MIDI LEARN ON" : "MIDI LEARN OFF")
    }

    /// A control was touched while learning: it waits for the next MIDI control that moves.
    func pick(_ id: String) {
        guard isActive, Self.controls[id] != nil else { return }
        target = id
        engine?.showReadout("LEARN " + Self.name(id))
    }

    /// Double-tap while learning: that control no longer answers MIDI.
    func forget(_ id: String) {
        guard isActive else { return }
        mappings.removeAll { $0.control == id }
        if target == id { target = nil }
        rebuild()
        save()
        engine?.showReadout(Self.name(id) + " CLEAR")
    }

    // MARK: MIDI (main thread)

    /// A control change from any MIDI keyboard. Returns true when MIDI LEARN used it: it learned
    /// it, or it turned the control it was learned for. Otherwise the built-in layout gets it.
    func receive(channel: UInt8, controller: UInt8, value: UInt8) -> Bool {
        guard Self.isLearnable(controller: controller) else { return false }
        if isActive, let id = target {
            mappings.removeAll { $0.control == id || ($0.channel == channel && $0.controller == controller) }
            mappings.append(MS26MIDIControlMapping(channel: channel, controller: controller, control: id))
            target = nil
            rebuild()
            save()
            engine?.showReadout(Self.name(id) + " CC\(controller)")
            return true
        }
        guard let spec = byMessage[Self.key(channel, controller)], let engine else { return false }
        engine.cancelGlide(spec.parameterID)
        engine.setParameterValue(spec.parameterID, spec.actual(Double(value) / 127))
        let now = Double(engine.knobs[spec.parameterID].value)
        let synced = spec.id == "modRate" && engine.knobs[.lfoSync].value > 0.5
        engine.showReadout(spec.label + "  " + MS26ValueText.text(for: spec, value: now, lfoSynced: synced))
        return true
    }

    /// The control a MIDI control turns, if it was learned.
    func control(channel: UInt8, controller: UInt8) -> String? {
        byMessage[Self.key(channel, controller)]?.id
    }

    /// Bank select, data entry, (N)RPN, the sustain pedal and channel-mode messages are never learned.
    static func isLearnable(controller: UInt8) -> Bool {
        controller < 120 && ![0, 6, 32, 38, 64, 96, 97, 98, 99, 100, 101].contains(controller)
    }

    // MARK: Names on the red display (18 characters fit: "LEARN " + name, name + " CC127",
    //       name + " CLEAR", so names are 12 characters at most; the self-test checks)

    static func name(_ id: String) -> String {
        names[id] ?? controls[id]?.label ?? id.uppercased()
    }

    private static let names: [String: String] = [
        "oscAWave": "OSC A WAVE", "oscAOct": "OSC A OCT", "masterTune": "OSC A TUNE", "oscAPW": "OSC A PW",
        "oscAPWMAmt": "OSC A PWM", "oscAPWMSrc": "A PWM SOURCE",
        "oscBWave": "OSC B WAVE", "oscBOct": "OSC B OCT", "oscBDetune": "OSC B TUNE", "oscBPW": "OSC B PW",
        "oscBPWMAmt": "OSC B PWM", "oscBPWMSrc": "B PWM SOURCE",
        "oscALevel": "MIX OSC A", "oscBLevel": "MIX OSC B", "noiseLevel": "NOISE", "extInLevel": "EXT IN",
        "hpfCutoff": "HP CUTOFF", "hpfPeak": "HP RES", "lpfCutoff": "LP CUTOFF", "lpfPeak": "LP RES",
        "keyTrack": "KEY TRACK", "envAmount": "ENV AMT", "modAmount": "MOD AMT", "filterDrive": "DRIVE",
        "modRate": "LFO RATE", "lfoFade": "LFO FADE", "lfoShape": "LFO SHAPE", "lfoRetrig": "LFO RETRIG",
        "lfoSync": "LFO SYNC",
        "glide": "GLIDE", "drone": "DRONE",
        "env1Attack": "ENV1 ATTACK", "env1Decay": "ENV1 DECAY", "env1Sustain": "ENV1 SUSTAIN",
        "env1SustainTime": "ENV1 SUSTIME", "env1Release": "ENV1 RELEASE",
        "env2Attack": "ENV2 ATTACK", "env2Decay": "ENV2 DECAY", "env2Sustain": "ENV2 SUSTAIN",
        "env2SustainTime": "ENV2 SUSTIME", "env2Release": "ENV2 RELEASE",
        "followGain": "INPUT GAIN", "followSensitivity": "SENSITIVITY", "followAttack": "FOLLOW",
        "followRelease": "FOLLOW REL", "followGate": "THRESHOLD", "followOutput": "ENV OUT",
        "followGateSwitch": "GATE", "masterVolume": "OUTPUT",
        "modAmtPitchA": "AMT A PITCH", "modAmtPitchB": "AMT B PITCH", "modAmtPWMA": "AMT PWM A",
        "modAmtPWMB": "AMT PWM B", "modAmtHPF": "AMT HP CUT", "modAmtLPF": "AMT LP CUT",
        "modAmtHPRes": "AMT HP RES", "modAmtLPRes": "AMT LP RES", "modAmtDrive": "AMT DRIVE",
        "modAmtAmp": "AMT AMP", "modAmtPan": "AMT PAN", "modAmtEnv1Trig": "AMT ENV1 TRG",
        "modAmtEnv2Trig": "AMT ENV2 TRG"
    ]

    // MARK: Storage

    private static func key(_ channel: UInt8, _ controller: UInt8) -> Int { Int(channel) * 128 + Int(controller) }

    private func rebuild() {
        var table: [Int: PanelKnobSpec] = [:]
        for mapping in mappings {
            if let spec = Self.controls[mapping.control] { table[Self.key(mapping.channel, mapping.controller)] = spec }
        }
        byMessage = table
        let ids = Set(mappings.map(\.control))
        if mapped != ids { mapped = ids }
    }

    private func load() {
        if let storageKey, let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode([MS26MIDIControlMapping].self, from: data) {
            mappings = saved.filter { Self.controls[$0.control] != nil && $0.channel < 16 && Self.isLearnable(controller: $0.controller) }
        }
        rebuild()
    }

    private func save() {
        guard let storageKey, let data = try? JSONEncoder().encode(mappings) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}

// MARK: - While MIDI LEARN is lit: a ring and a touch spot on every learnable control

/// Laid over the faceplate (or the rail, for OUTPUT) in the same coordinates as the controls.
/// Shows nothing and takes no touches unless MIDI LEARN is lit, so normal playing is untouched.
struct MS26MIDILearnLayer: View {
    @ObservedObject var learn: MS26MIDILearn
    let controls: [PanelKnobSpec]

    var body: some View {
        ZStack(alignment: .topLeading) {
            if learn.isActive {
                ForEach(controls) { spec in
                    MS26MIDILearnSpot(learn: learn, spec: spec,
                                      picked: learn.target == spec.id,
                                      mapped: learn.mapped.contains(spec.id))
                        .position(x: spec.x, y: spec.y)
                }
            }
        }
    }
}

private struct MS26MIDILearnSpot: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    let learn: MS26MIDILearn
    let spec: PanelKnobSpec
    let picked: Bool
    let mapped: Bool
    @State private var touching = false
    @State private var lastTap = Date.distantPast

    private static let red = Color(red: 1.0, green: 0.30, blue: 0.18)

    private var area: CGSize { spec.touchArea }

    var body: some View {
        ZStack {
            if picked || mapped {
                ring
                    .stroke(Self.red.opacity(picked ? 1 : 0.55), lineWidth: picked ? 2.4 : 1.4)
                    .shadow(color: Self.red.opacity(picked ? 0.9 : 0), radius: 6)
            }
        }
        .frame(width: area.width, height: area.height)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { pressStep in
                    guard pressGate.admit(pressStep.startLocation) else { return }
                    guard !touching else { return }
                    touching = true
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    learn.pick(spec.id)
                }
                .onEnded { pressStep in
                    guard pressGate.end(pressStep.startLocation) else { return }
                    touching = false
                    let now = Date()
                    if now.timeIntervalSince(lastTap) < 0.34 {
                        lastTap = .distantPast
                        learn.forget(spec.id)
                    } else {
                        lastTap = now
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("MIDI learn " + MS26MIDILearn.name(spec.id))
        .accessibilityHint("Then move a control on your MIDI keyboard. Double tap to forget it.")
        .accessibilityAddTraits(.isButton)
    }

    private var ring: some Shape {
        if spec.isSwitch {
            return AnyShape(RoundedRectangle(cornerRadius: 14).inset(by: 6))
        }
        return AnyShape(Circle().inset(by: max(0, area.width / 2 - CGFloat(spec.radius) - 4)))
    }
}
