// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Combine
import SwiftUI
import UIKit

// MARK: - The faceplate controls
//
// PatchHardwarePanel lays the live controls over the faceplate picture:
//   • a pointer for every knob (PanelKnob) and a lever for every switch (ReferenceSkinSwitch),
//   • the patch-cord drawing (MS26CableRackCanvas, in CablePhysics.swift),
//   • an invisible touch target on every jack, for plugging cords in,
//   • taps: a jack or a cord opens the PATCH ROUTER menu (PatchRouterMenu.swift).
//
// Speed: this view does NOT watch the whole engine. Each knob watches only its own value box
// (engine.knobs[...]), and the panel keeps its own copy of the cord list. So turning a knob
// redraws one knob, and a note playing redraws none of this.

private let patchAccent = MS26Palette.teal

struct PatchHardwarePanel: View {
    let engine: AudioEngineHost
    let midi: MIDIManager
    /// How far down a hanging cord may sag (the bottom edge of the router area).
    let cableSagLimit: CGFloat
    /// The expanded Patch Router shows only the router: no knobs or switches.
    let routerOnly: Bool
    /// The PATCH ROUTER menu a tapped jack or cord opens (drawn by the screen, over everything).
    let menu: MS26PatchMenu

    private let layout = PanelLayout.shared

    init(engine: AudioEngineHost, midi: MIDIManager, menu: MS26PatchMenu, cableSagLimit: CGFloat = 610, routerOnly: Bool = false) {
        self.engine = engine
        self.midi = midi
        self.menu = menu
        self.cableSagLimit = cableSagLimit
        self.routerOnly = routerOnly
    }

    @StateObject private var rack = MS26CableRack()

    /// This panel's copy of the engine's cords, kept in sync by `.onReceive` below.
    @State private var cables: [PanelCable] = []
    /// The jack and cord the open PATCH ROUTER menu shows (highlighted behind it).
    @State private var selectedJack: MS26Jack?
    @State private var selectedCableID: UUID?
    @State private var dragJack: MS26Jack?
    @State private var dragPosition: CGPoint?
    @State private var rewireInput: MS26Jack?
    @State private var colorIndex = 0
    @State private var notice = "Touch a jack or a cord to open the patch router menu, or drag jack-to-jack."
    @State private var dragCableID: UUID?
    @State private var dragColor = 0
    @State private var hoverTarget: MS26Jack?

    // Built once: the knobs and switches that sit on the faceplate.
    private static let faceplateKnobs = PanelLayout.shared.knobs.filter { $0.x >= 0 && !$0.isSwitch }
    private static let tiltShadowKnobs = faceplateKnobs.map { (center: CGPoint(x: $0.x, y: $0.y), radius: CGFloat($0.radius)) }
    private static let faceplateSwitches = PanelLayout.shared.knobs.filter { $0.isSwitch }
    private static let faceplateJacks = PanelLayout.shared.jacks.filter { $0.x >= 0 }
    private static let learnableControls = PanelLayout.shared.knobs.filter { $0.x >= 0 && $0.y >= 0 }
    /// The patch router's jack field and cord bed, in panel coordinates (the faceplate's
    /// x 376 ... 1536, y 532 ... 720). A tap here that isn't on a jack looks for a cord.
    private static let routerArea = CGRect(x: 376, y: 442, width: 1160, height: 188)

    var body: some View {
        panel
            .onReceive(menu.$isOpen.combineLatest(menu.$jack, menu.$cableID)) { open, jack, cableID in
                selectedJack = open ? jack : nil
                selectedCableID = open ? cableID : nil
            }
            .onReceive(engine.$panelCables) { newCables in
                guard newCables != cables else { return }
                cables = newCables
                if let id = selectedCableID, !newCables.contains(where: { $0.id == id }) {
                    selectedCableID = nil
                }
                rack.sync(newCables, selected: selectedCableID)
            }
            .onChange(of: selectedCableID) { id in
                rack.sync(cables, selected: id)
            }
            .onAppear {
                rack.jackPoint = { jack in
                    let spec = PanelLayout.shared.jack(jack)
                    return CGPoint(x: spec.x, y: spec.y)
                }
                rack.floorY = cableSagLimit - 4
                rack.tilt = MS26Tilt.shared.state
                cables = engine.panelCables
                rack.sync(cables, selected: selectedCableID)
            }
            .onReceive(MS26Tilt.shared.changes) { rack.tilt = $0 }
            .onChange(of: cableSagLimit) { limit in
                rack.floorY = limit - 4
                rack.wakeAll()
            }
    }

    private var activePatchAnchor: MS26Jack? {
        dragJack ?? selectedJack
    }

    private func isValidTarget(_ jack: MS26Jack, from anchor: MS26Jack?) -> Bool {
        guard let anchor, anchor != jack else { return false }
        return MS26PatchRules.canConnect(anchor, jack)
    }

    private var panel: some View {
        ZStack(alignment: .topLeading) {
            // Runs the tilt sensor while this faceplate is on screen (MS26Tilt.swift).
            MS26TiltAnchor()
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)

            if !routerOnly {
                // Knob shadows that slide with the tilt, under the pointers.
                MS26TiltKnobShadows(knobs: Self.tiltShadowKnobs)
                    .frame(width: layout.width, height: layout.height)

                ForEach(Self.faceplateKnobs) { spec in
                    PanelKnob(engine: engine, spec: spec)
                        .position(x: spec.x, y: spec.y)
                }

                ForEach(Self.faceplateSwitches) { spec in
                    ReferenceSkinSwitch(engine: engine, spec: spec)
                        .position(x: spec.x, y: spec.y)
                }

                // INPUT LEVEL lamps (live): what FOLLOW hears of the synth.
                ReferenceInputLevelMeter(meter: engine.meter, threshold: engine.knobs[.espThreshold])
                    .frame(width: 128, height: 56)
                    .position(x: 1437, y: 170 - 90)
            }

            // Physical patch cords: weighted rubber with gravity, drawn in one canvas.
            MS26CableRackCanvas(rack: rack)
                .frame(width: layout.width, height: max(layout.height, cableSagLimit + 40), alignment: .topLeading)

            // Tapping a cord on the router opens it in the PATCH ROUTER menu. Under the jacks, so
            // a tap on a jack is still the jack's; only the router area, so knobs and keys are not
            // covered. (The cords themselves take no touches.)
            Color.clear
                .frame(width: Self.routerArea.width, height: Self.routerArea.height)
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture(coordinateSpace: .named("ms26Panel")).onEnded { tap in
                    tappedCord(at: tap.location)
                })
                .offset(x: Self.routerArea.minX, y: Self.routerArea.minY)
                .accessibilityHidden(true)

            ForEach(Self.faceplateJacks) { spec in
                let cable = connectedCable(to: spec.jack)
                let anchor = activePatchAnchor
                let validTarget = isValidTarget(spec.jack, from: anchor) && (dragJack == nil || hoverTarget == spec.jack)
                let dimmed = anchor != nil && spec.jack != anchor && !validTarget
                PanelSocket(
                    color: nil,
                    selected: selectedJack == spec.jack,
                    armed: false,
                    isInput: spec.jack.isInput,
                    validTarget: validTarget,
                    dimmed: dimmed
                )
                .frame(width: 34, height: 34)
                // The socket art is in the faceplate picture; this ring only shows while patching.
                .opacity(!validTarget && selectedJack != spec.jack ? 0.001 : 1)
                .contentShape(Circle().inset(by: -7))
                .position(x: spec.x, y: spec.y)
                .gesture(socketGesture(spec.jack))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spec.label)
                .accessibilityValue(cable == nil ? "Unpatched" : "Patched")
                .accessibilityHint("Opens the patch router menu for this jack")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { tapped(spec.jack) }
            }

            // MIDI LEARN (lit on the bottom rail): touch a knob or switch to pick it. Nothing
            // here shows or takes a touch while MIDI LEARN is off.
            if !routerOnly {
                MS26MIDILearnLayer(learn: midi.learn, controls: Self.learnableControls)
                    .frame(width: layout.width, height: layout.height, alignment: .topLeading)
            }
        }
        .frame(width: layout.width, height: layout.height, alignment: .topLeading)
        .coordinateSpace(name: "ms26Panel")
    }

    private func connectedCable(to jack: MS26Jack) -> PanelCable? {
        if jack.isInput {
            return cables.last { $0.input == jack }
        }
        return cables.last { $0.output == jack }
    }

    private func point(_ jack: MS26Jack) -> CGPoint {
        let spec = layout.jack(jack)
        return CGPoint(x: spec.x, y: spec.y)
    }

    private func nearest(_ position: CGPoint, from anchor: MS26Jack) -> MS26Jack? {
        let candidates = layout.jacks.compactMap { spec -> (MS26Jack, Double)? in
            guard MS26PatchRules.canConnect(anchor, spec.jack) else { return nil }
            return (spec.jack, hypot(position.x - spec.x, position.y - spec.y))
        }
        guard let best = candidates.min(by: { $0.1 < $1.1 }), best.1 <= 28 else { return nil }
        return best.0
    }

    private func socketGesture(_ jack: MS26Jack) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("ms26Panel"))
            .onChanged { value in
                // Preserve the hardware-like tap method until a real drag begins.
                guard hypot(value.translation.width, value.translation.height) > 5 else { return }

                if dragJack == nil {

                    // Pulling an occupied input lifts that end of the top cable (the last one
                    // plugged in). Drop on another compatible input to move it, or off-panel to
                    // unplug. To stack another cord on an input, drag from the output instead.
                    if jack.isInput, let cable = cables.last(where: { $0.input == jack }) {
                        dragJack = cable.output
                        rewireInput = jack
                        dragCableID = cable.id
                        dragColor = cable.colorIndex
                    } else {
                        dragJack = jack
                        rewireInput = nil
                        dragCableID = nil
                        dragColor = nextFreeColor()
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                dragPosition = value.location
                if let anchor = dragJack {
                    rack.drag(from: anchor, to: value.location, colorIndex: dragColor, lifting: dragCableID)
                    let target = nearest(value.location, from: anchor)
                    if hoverTarget != target {
                        hoverTarget = target
                        if target != nil { UISelectionFeedbackGenerator().selectionChanged() }
                    }
                }
            }
            .onEnded { value in
                defer { cancelDrag() }

                guard let anchor = dragJack else {
                    tapped(jack)
                    return
                }

                if let target = nearest(value.location, from: anchor), target != jack || rewireInput != nil {
                    let output = anchor.isInput ? target : anchor
                    let input = anchor.isInput ? anchor : target
                    rack.endDrag(connectedOutput: output, input: input)
                    colorIndex = dragColor
                    connect(anchor, target, moving: dragCableID)
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    return
                }

                rack.endDrag(connectedOutput: nil, input: nil)
                if rewireInput != nil, let id = dragCableID {
                    engine.removeCable(id)
                    resetSelection(message: "Cable unplugged.")
                } else {
                    resetSelection(message: "Patch cancelled — release on a compatible jack to connect.")
                }
            }
    }

    // MARK: - Touch patching

    /// A tap on a jack opens the PATCH ROUTER menu on it (JACKS): its cords, and every jack it
    /// can be patched to. Dragging from a jack still patches by hand.
    private func tapped(_ jack: MS26Jack) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        menu.open(jack: jack, cables: cables)
    }

    /// A tap on the router area: the cord under the finger, if any, opens on the CABLES tab.
    private func tappedCord(at point: CGPoint) {
        guard dragJack == nil,
              let id = rack.cable(near: point, tolerance: 16),
              let cable = cables.first(where: { $0.id == id }) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        menu.open(cable: cable)
    }

    private func connect(_ a: MS26Jack, _ b: MS26Jack, moving: UUID?) {
        guard MS26PatchRules.canConnect(a, b) else {
            notice = "That destination is muted for this signal type. Choose a highlighted jack."
            return
        }

        guard a.isInput != b.isInput else {
            // Hardware patching cannot connect input-to-input or output-to-output.
            notice = "Patch rule: connect an OUTPUT to an INPUT."
            return
        }

        let output = a.isInput ? b : a
        let input = a.isInput ? a : b

        // AudioEngineHost enforces the physical rules: one output can feed many inputs (a mult),
        // and an input takes up to four cords, which add together.
        let alreadyIn = cables.filter { $0.input == input && $0.id != moving }.count
        engine.connectCable(output: output, input: input, color: colorIndex, moving: moving)

        notice = layout.jack(output).label + "  →  " + layout.jack(input).label
        if alreadyIn > 0 { notice += " · \(min(alreadyIn + 1, PanelRouting.cordsPerInput)) cords mixed here" }
        if input == .total { notice += " · MG normal path replaced." }
        if input == .frequency { notice += " · EG1 normal path replaced." }
        if input == .hpf || input == .lpf { notice += " · EG2 normal path replaced." }
        if input == .vco12CV { notice += " · keyboard CV normal path replaced." }
        if input == .trigger { notice += " · keyboard trigger normal path replaced." }
        if input == .eg1Trigger { notice += " · EG1 trigger normal path replaced." }
        if input == .vcaControl { notice += " · EG1 VCA-control normal path replaced." }
    }

    private func cancelDrag() {
        dragJack = nil
        dragPosition = nil
        rewireInput = nil
        dragCableID = nil
        hoverTarget = nil
    }

    /// New cords take the color used least on the panel, like grabbing the next cord off the hook.
    private func nextFreeColor() -> Int {
        MS26PatchMenu.nextFreeColor(cables)
    }

    private func resetSelection(message: String? = nil) {
        notice = message ?? "Touch a jack or a cord to open the patch router menu, or drag jack-to-jack."
    }
}

// MARK: - Knob

/// One faceplate knob. The knob body is part of the faceplate picture; this draws the pointer
/// and handles the touch. It watches only its own parameter box, so it redraws alone.
struct PanelKnob: View {
    let engine: AudioEngineHost
    let spec: PanelKnobSpec
    @ObservedObject private var box: MS26ParameterBox

    /// One shared, ready-to-fire generator: a new one per step can arrive late or be dropped.
    private static let detentClick = UISelectionFeedbackGenerator()

    @State private var detentOrigin: Int?
    @State private var lastDetent: Int?
    @State private var turning = false
    @State private var lastTap = Date.distantPast

    init(engine: AudioEngineHost, spec: PanelKnobSpec) {
        self.engine = engine
        self.spec = spec
        _box = ObservedObject(wrappedValue: engine.knobs[spec.parameterID])
    }

    private var value: Double { Double(box.value) }

    /// LFO RATE with SYNC on: one click per note length (read when touched, so not watched).
    private var stepsThroughNoteLengths: Bool {
        spec.id == "modRate" && engine.knobs[.lfoSync].value > 0.5
    }

    // Selectors use their printed positions; ordinary pots have 41 notched steps (2.5% each),
    // each with a click, like a stepped pot. (Up to 0.8.1 they had 101 fine steps.)
    private var detentCount: Int {
        if let values = spec.values, !values.isEmpty { return values.count }
        if stepsThroughNoteLengths { return MS26LFOSync.count }
        return 41
    }

    private var detentIndex: Int {
        if let values = spec.values, !values.isEmpty {
            return values.indices.min(by: { abs(values[$0] - value) < abs(values[$1] - value) }) ?? 0
        }
        if stepsThroughNoteLengths { return MS26LFOSync.index(knobHz: value) }
        let n = spec.normalized(value)
        return min(max(Int((n * Double(detentCount - 1)).rounded()), 0), detentCount - 1)
    }

    /// Pointer angle in degrees, 0 = straight up.
    private var pointerAngle: Double {
        // OCTAVE: -2 ... +2 are printed across the top half (9 o'clock to 3 o'clock, 45° apart);
        // -3 and +3 sit on the next marks down, at 7:30 and 4:30.
        if let values = spec.values, spec.id.hasSuffix("Oct") {
            return values[detentIndex] * 45
        }
        // WAVE is a five-position selector printed across the top half of the knob:
        // 9 o'clock, 10:30, 12, 1:30 and 3 o'clock.
        if spec.values != nil && spec.id.hasSuffix("Wave") {
            guard detentCount > 1 else { return 0 }
            return -90 + Double(detentIndex) / Double(detentCount - 1) * 180
        }
        if spec.values != nil {
            guard detentCount > 1 else { return 0 }
            return -135 + Double(detentIndex) / Double(detentCount - 1) * 270
        }
        // Pots show the exact value, so a preset glide moves smoothly.
        return -135 + min(max(spec.normalized(value), 0), 1) * 270
    }

    private var displayValue: String {
        MS26ValueText.text(for: spec, value: value, lfoSynced: stepsThroughNoteLengths)
    }

    var body: some View {
        ZStack {
            // The knob body is the faceplate art; only its pointer turns, at the knob's true center.
            ReferenceKnobPointer(angle: pointerAngle, diameter: CGFloat(spec.faceRadius * 2), onFaceplate: true)
                .scaleEffect(turning ? 1.015 : 1)
                .animation(.interpolatingSpring(stiffness: 340, damping: 26), value: pointerAngle)
                .animation(.easeOut(duration: 0.12), value: turning)
                .allowsHitTesting(false)
        }
        .frame(width: max(58, spec.radius * 2.15), height: max(58, spec.radius * 2.15))
        .contentShape(Circle())
        .gesture(
            // One gesture handles both turning and double-tap reset. A separate
            // onTapGesture(count: 2) never fires underneath a minimumDistance-0 drag.
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let moved = abs(drag.translation.width) + abs(drag.translation.height)
                    if !turning {
                        guard moved > 2.5 else { return }
                        turning = true
                        PanelKnob.detentClick.prepare()
                        engine.cancelGlide(spec.parameterID)
                        engine.recordUndoPoint()          // the whole drag is one undo step
                        detentOrigin = detentIndex
                        lastDetent = detentIndex
                    }

                    let movement = Double(-drag.translation.height + drag.translation.width * 0.70)
                    // Selectors need a deliberate movement per click. A full turn of a pot takes the
                    // same finger travel as before (about 225 points), now in 40 notches.
                    let pointsPerStep = detentCount <= 8 ? 18.0 : 5.6
                    let stepOffset = Int((movement / pointsPerStep).rounded(.toNearestOrAwayFromZero))
                    let index = min(max((detentOrigin ?? detentIndex) + stepOffset, 0), detentCount - 1)

                    guard lastDetent != index else { return }
                    // A click on every step, like a stepped pot (it used to be every 5th).
                    PanelKnob.detentClick.selectionChanged()
                    PanelKnob.detentClick.prepare()
                    lastDetent = index
                    setDetent(index)
                    engine.showReadout(spec.label + "  " + displayValue)
                }
                .onEnded { _ in
                    let wasTurning = turning
                    detentOrigin = nil
                    lastDetent = nil
                    turning = false
                    guard !wasTurning else { return }
                    let now = Date()
                    if now.timeIntervalSince(lastTap) < 0.34 {
                        lastTap = .distantPast
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        engine.glideParameterToPresetInitial(spec.parameterID)
                        engine.showReadout(spec.label + "  PRESET")
                    } else {
                        lastTap = now
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spec.label)
        .accessibilityValue(displayValue)
        .accessibilityHint("Swipe up or right to turn up, down or left to turn down. Double tap returns it to the preset position.")
        .accessibilityAdjustableAction { direction in
            let next = min(max(detentIndex + (direction == .increment ? 1 : -1), 0), detentCount - 1)
            engine.recordUndoPoint()
            setDetent(next)
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    private func setDetent(_ index: Int) {
        if let values = spec.values, !values.isEmpty {
            engine.setParameterValue(spec.parameterID, Float(values[index]))
        } else {
            let n = Double(index) / Double(max(1, detentCount - 1))
            engine.setParameterValue(spec.parameterID, spec.actual(n))
        }
    }
}

/// Readable values for the red matrix display and VoiceOver.
enum MS26ValueText {
    /// `lfoSynced`: SYNC is on, so LFO RATE reads as a note length.
    static func text(for spec: PanelKnobSpec, value: Double, lfoSynced: Bool = false) -> String {
        switch spec.id {
        case "modRate" where lfoSynced:
            return MS26LFOSync.name(knobHz: value)
        case "oscAOct", "oscBOct":
            let v = Int(value.rounded())
            return "OCT " + (v > 0 ? "+\(v)" : "\(v)")
        case "oscAWave", "oscBWave":
            return [6: "ARC WT", 0: "SAW", 1: "SQUARE", 2: "TRI", 7: "EDGE WT"][Int(value)] ?? "SAW"
        case "oscAPWMSrc", "oscBPWMSrc":
            return ["MANUAL", "LFO", "ENV 2"][min(max(Int(value.rounded()), 0), 2)]
        case "lfoShape":
            return ["SINE", "TRIANGLE", "SQUARE", "SAW"][min(max(Int(value.rounded()), 0), 3)]
        case "lfoRetrig", "lfoSync", "followGateSwitch":
            return value > 0.5 ? "ON" : "OFF"
        case "masterTune", "oscBDetune":
            return String(format: "%+.2f ST", value)
        case "env1SustainTime", "env2SustainTime":
            return value >= 29.5 ? "HOLD" : seconds(value)
        default:
            break
        }
        if spec.law == "time" { return seconds(value) }
        if spec.law == "log" {
            return value >= 1000 ? String(format: "%.2f kHz", value / 1000) : String(format: "%.0f Hz", value)
        }
        if spec.id == "followGain" { return String(format: "×%.1f", value) }
        if spec.isModAmount { return String(format: "%+.0f%%", value * 100) }
        if spec.maximum <= 1.0001 && spec.minimum >= 0 && spec.id != "oscAPW" && spec.id != "oscBPW" {
            return String(format: "%.1f", value * 10)
        }
        if spec.id == "oscAPW" || spec.id == "oscBPW" {
            return String(format: "%.0f%%", value * 100)
        }
        return String(format: "%.2f", value)
    }

    private static func seconds(_ v: Double) -> String {
        v < 1 ? String(format: "%.0f ms", v * 1000) : String(format: "%.2f s", v)
    }
}

/// The ivory pointer line painted on the MS26 knobs: it runs from the rim of the knob's top
/// face toward its center, with a dark seat and a lit edge, like the faceplate art. On knobs
/// that are part of the faceplate art (`onFaceplate`), Platinum's chrome knobs get a black one.
struct ReferenceKnobPointer: View {
    let angle: Double
    let diameter: CGFloat
    var onFaceplate = false
    @AppStorage(MS26Faceplate.storageKey) private var faceplate = MS26Faceplate.original

    var body: some View {
        let finish = onFaceplate ? faceplate : .original
        let insert = finish.pointerInsert
        let edge = finish.pointerEdge
        return Canvas { context, size in
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            let radians = angle * Double.pi / 180.0
            let ux = CGFloat(sin(radians))
            let uy = CGFloat(-cos(radians))
            let radius = min(size.width, size.height) * 0.5
            let outer = radius * 0.94
            let inner = radius * 0.42
            let width = max(2.8, radius * 0.17)
            var line = Path()
            line.move(to: CGPoint(x: center.x + ux * inner, y: center.y + uy * inner))
            line.addLine(to: CGPoint(x: center.x + ux * outer, y: center.y + uy * outer))
            // Recessed groove, then the ivory insert, then a thin lit edge from the top-left light.
            context.stroke(line, with: .color(Color.black.opacity(0.78)),
                           style: StrokeStyle(lineWidth: width + 2.2, lineCap: .round))
            context.stroke(line, with: .color(insert),
                           style: StrokeStyle(lineWidth: width, lineCap: .round))
            var lit = Path()
            lit.move(to: CGPoint(x: center.x + ux * inner - 0.5, y: center.y + uy * inner - 0.6))
            lit.addLine(to: CGPoint(x: center.x + ux * outer - 0.5, y: center.y + uy * outer - 0.6))
            context.stroke(lit, with: .color(edge),
                           style: StrokeStyle(lineWidth: max(1, width * 0.38), lineCap: .round))
        }
        .frame(width: diameter, height: diameter)
    }
}

/// The faceplate toggle switches: PWM SOURCE (3 positions), LFO SHAPE (4), RETRIG, SYNC and
/// GATE (2). SYNC lies on its side (off left, ON right); the others move up and down.
/// Tap to move to the next position, slide to pick one, double-tap to return to the preset.
struct ReferenceSkinSwitch: View {
    let engine: AudioEngineHost
    let spec: PanelKnobSpec
    @ObservedObject private var box: MS26ParameterBox
    @State private var lastTap = Date.distantPast
    @State private var sliding = false

    init(engine: AudioEngineHost, spec: PanelKnobSpec) {
        self.engine = engine
        self.spec = spec
        _box = ObservedObject(wrappedValue: engine.knobs[spec.parameterID])
    }

    private var values: [Double] { spec.values ?? [0, 1] }

    private var index: Int {
        let actual = Double(box.value)
        return values.indices.min(by: { abs(values[$0] - actual) < abs(values[$1] - actual) }) ?? 0
    }

    private var slot: CGSize {
        switch spec.id {
        case "oscAPWMSrc", "oscBPWMSrc": return CGSize(width: 21, height: 58)
        case "lfoShape": return CGSize(width: 25, height: 56)
        default: return CGSize(width: 23, height: 41)
        }
    }

    private var horizontal: Bool { spec.id == "lfoSync" }

    var body: some View {
        let s = slot
        let n = max(2, values.count)
        let lever = s.width - 6
        let travel = s.height - lever - 6
        let offset = -travel / 2 + travel * CGFloat(index) / CGFloat(n - 1)
        // `s` is the slot standing up; a lying switch swaps its sides.
        let frame = horizontal ? CGSize(width: s.height, height: s.width) : s
        ZStack {
            RoundedRectangle(cornerRadius: s.width / 2)
                .fill(LinearGradient(colors: [Color.black, Color(white: 0.08)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: s.width / 2)
                    .stroke(Color(red: 0.45, green: 0.39, blue: 0.29).opacity(0.9), lineWidth: 1.2))
                .overlay(RoundedRectangle(cornerRadius: s.width / 2 - 2)
                    .stroke(Color.black.opacity(0.9), lineWidth: 1)
                    .padding(2))
                .frame(width: frame.width, height: frame.height)
                .modifier(MS26TiltCapShadow(opacity: 0.6, radius: 1.5, x: 0, y: 1, reach: 2.5))

            Circle()
                .fill(RadialGradient(
                    colors: [Color(white: 0.97), Color(red: 0.76, green: 0.72, blue: 0.64), Color(red: 0.30, green: 0.27, blue: 0.22)],
                    center: UnitPoint(x: 0.36, y: 0.30),
                    startRadius: 0.5,
                    endRadius: lever * 0.72))
                .frame(width: lever, height: lever)
                .overlay(Circle().stroke(Color.black.opacity(0.55), lineWidth: 0.8))
                .modifier(MS26TiltCapShadow(opacity: 0.85, radius: 2, x: 0, y: 2, reach: 5))
                .offset(x: horizontal ? offset : 0, y: horizontal ? 0 : offset)
                .animation(.interpolatingSpring(stiffness: 520, damping: 21), value: index)
        }
        .frame(width: frame.width + 24, height: frame.height + 16)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let along = horizontal ? g.translation.width : g.translation.height
                    guard sliding || abs(along) > 4 else { return }
                    if !sliding {
                        sliding = true
                        engine.recordUndoPoint()
                    }
                    let start = (horizontal ? 12 : 8) + 3 + lever / 2
                    let f = min(max(((horizontal ? g.location.x : g.location.y) - start) / max(1, travel), 0), 1)
                    select(Int((f * CGFloat(n - 1)).rounded()))
                }
                .onEnded { _ in
                    defer { sliding = false }
                    guard !sliding else { return }
                    let now = Date()
                    if now.timeIntervalSince(lastTap) < 0.34 {
                        lastTap = .distantPast
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        engine.glideParameterToPresetInitial(spec.parameterID)
                        engine.showReadout(spec.label + "  PRESET")
                    } else {
                        lastTap = now
                        engine.recordUndoPoint()
                        select((index + 1) % n)
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spec.label)
        .accessibilityValue(MS26ValueText.text(for: spec, value: Double(box.value)))
        .accessibilityAdjustableAction { direction in
            engine.recordUndoPoint()
            select(min(max(index + (direction == .increment ? 1 : -1), 0), n - 1))
        }
    }

    private func select(_ i: Int) {
        let safe = min(max(i, 0), values.count - 1)
        guard safe != index else { return }
        engine.setParameterValue(spec.parameterID, Float(values[safe]))
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.7)
        var readout = spec.label + "  " + MS26ValueText.text(for: spec, value: values[safe])
        // SYNC on: show the note length LFO RATE now points at.
        if spec.id == "lfoSync" && values[safe] > 0.5 {
            readout += "  " + MS26LFOSync.name(knobHz: Double(engine.knobs[.lfoRate].value))
        }
        engine.showReadout(readout)
    }
}

/// INPUT LEVEL lamps in FOLLOW / INPUT. FOLLOW listens to the synth itself (the notes you play),
/// so these light up while something uses FOLLOW (a cord from EXT IN or FOLLOW, the GATE switch,
/// or EXT IN turned up). Bottom row: what FOLLOW hears. Middle row: the follower envelope.
/// Left corner lamp: hearing a note. Right corner lamp: above THRESHOLD.
struct ReferenceInputLevelMeter: View {
    @ObservedObject var meter: MS26OutputMeter
    @ObservedObject var threshold: MS26ParameterBox

    // Lamp centers measured on the faceplate, relative to this view's origin (1373, 142).
    private let xs: [CGFloat] = [12, 29, 46, 63, 81, 98, 115]
    private let inputRow: CGFloat = 46
    private let followRow: CGFloat = 29
    private let inputThresholds: [Double] = [-42, -33, -26, -20, -14, -8, -3]
    private let inputColors: [Color] = [
        Color(red: 0.42, green: 0.92, blue: 0.20), Color(red: 0.42, green: 0.92, blue: 0.20),
        Color(red: 0.55, green: 0.94, blue: 0.20), Color(red: 0.86, green: 0.94, blue: 0.20),
        Color(red: 1.00, green: 0.80, blue: 0.16), Color(red: 1.00, green: 0.55, blue: 0.12),
        Color(red: 1.00, green: 0.22, blue: 0.14)
    ]

    var body: some View {
        let hearing = meter.inputDB > inputThresholds[0]
        let gateLevel = Double(threshold.value)
        ZStack(alignment: .topLeading) {
            ForEach(0..<7, id: \.self) { i in
                MS26Lamp(color: inputColors[i], lit: meter.inputDB > inputThresholds[i], width: 8, height: 10)
                    .position(x: xs[i], y: inputRow)
                MS26Lamp(color: i >= 5 ? Color(red: 0.95, green: 0.16, blue: 0.10) : Color(red: 0.98, green: 0.66, blue: 0.14),
                         lit: meter.follow > Double(i + 1) * 0.12, width: 8, height: 10)
                    .position(x: xs[i], y: followRow)
            }
            MS26Lamp(color: Color(red: 0.40, green: 0.95, blue: 0.25), lit: hearing, width: 8, height: 8, round: true)
                .position(x: 11, y: 10)
            MS26Lamp(color: Color(red: 1.0, green: 0.20, blue: 0.12), lit: meter.follow > gateLevel, width: 8, height: 8, round: true)
                .position(x: 116, y: 10)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Follow input level")
        .accessibilityValue(hearing ? "Hearing the synth" : "Quiet")
    }
}

/// One panel lamp: an opaque dark lens that glows when lit. Opaque so it fully replaces
/// the lamps painted in the faceplate art.
struct MS26Lamp: View {
    let color: Color
    let lit: Bool
    var width: CGFloat = 8
    var height: CGFloat = 10
    var round: Bool = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: round ? width / 2 : 2)
        ZStack {
            shape.fill(Color(red: 0.035, green: 0.03, blue: 0.028))
                .frame(width: width + 3, height: height + 3)
            shape.fill(lit ? color : color.opacity(0.16))
                .frame(width: width, height: height)
                .overlay(shape.fill(LinearGradient(colors: [Color.white.opacity(lit ? 0.45 : 0.08), .clear],
                                                   startPoint: .top, endPoint: .center)))
                .shadow(color: lit ? color.opacity(0.85) : .clear, radius: lit ? 4 : 0)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - MS26 patch-cord visual language

struct PanelSocket: View {
    let color: Color?
    let selected: Bool
    let armed: Bool
    let isInput: Bool
    let validTarget: Bool
    let dimmed: Bool

    private var socketColor: Color { isInput ? MS26Palette.teal : MS26Palette.amber }

    var body: some View {
        ZStack {
            if validTarget {
                Circle()
                    .stroke(patchAccent, lineWidth: 1.8)
                    .frame(width: 30, height: 30)
            }

            Circle()
                .fill(MS26Palette.brass.opacity(0.46))
                .frame(width: 25, height: 25)
                .overlay(Circle().stroke(Color.black.opacity(0.88), lineWidth: 1.2))

            Circle()
                .fill(Color.black.opacity(0.94))
                .frame(width: 20, height: 20)
                .overlay(Circle().stroke(socketColor.opacity(0.72), lineWidth: 1.0))

            Circle()
                .fill(Color.black)
                .frame(width: 7, height: 7)

            if let color {
                PatchPlug(color: color)
            }

            Circle()
                .stroke(patchAccent, lineWidth: armed ? 2.4 : 1.6)
                .frame(width: 29, height: 29)
                .opacity((selected || armed) ? 1 : 0)
        }
        .opacity(dimmed ? 0.24 : 1)
        .accessibilityHint(Text(validTarget ? "Valid patch destination" : (isInput ? "Input jack" : "Output jack")))
    }
}

private struct PatchPlug: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 17, height: 17)
            .overlay(Circle().stroke(Color.black.opacity(0.75), lineWidth: 2))
            .overlay(Circle().fill(Color.black.opacity(0.55)).frame(width: 5, height: 5))
    }
}
