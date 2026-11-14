// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Foundation

// Swift Playgrounds does not always synthesize SwiftPM's generated resource accessor.
// for .iOSApplication packages. Resolve resources without depending on it.
enum MS26Resources {
    private static func locate(_ name: String, _ ext: String) -> URL? {
        let filename = "\(name).\(ext)"
        let bundles = [Bundle.main] + Bundle.allBundles + Bundle.allFrameworks

        for bundle in bundles {
            if let url = bundle.url(forResource: name, withExtension: ext) {
                return url
            }
        }

        // Playgrounds may place processed resources directly in the app bundle,
        // in a Resources folder, or inside a generated .bundle. Search all three.
        if let root = Bundle.main.resourceURL {
            let direct = root.appendingPathComponent(filename)
            if FileManager.default.fileExists(atPath: direct.path) { return direct }

            let resources = root.appendingPathComponent("Resources").appendingPathComponent(filename)
            if FileManager.default.fileExists(atPath: resources.path) { return resources }

            if let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) {
                for case let url as URL in enumerator where url.lastPathComponent == filename {
                    return url
                }
            }
        }

        return nil
    }

    static let layoutURL = locate("MS26Layout", "json")
    static let plateLetteringURL = locate("MS26PlateLettering", "json")
}


// Stable jack numbers are also used by the three-message controller learn system.
// New jacks are only ever appended so saved presets and MIDI learn routes keep working.
enum MS26Jack: Int, CaseIterable, Codable {
    case total, frequency, externalSignal, hpf, lpf, initialGain
    case mgTriangle, mgPulse, eg1Reverse, eg2Reverse
    case shClock, eg1Out, vcaControl, eg1Trigger
    case vco2CV, vco12CV, keyboardCV, trigger, keyboardTrigger
    case shIn, shOut, vcaIn, vcaOut, pinkNoise, whiteNoise, wheel, `switch`
    case signalOut, phones, espIn, espAmp, espBand, espCV, espEnvelope, espTrigger, pwmA, pwmB
    // 0.5.17: every jack printed on the Patch Router faceplate has a real signal behind it.
    case oscAOut, oscBOut, eg2Out, seqCV, velocityOut, aftertouchOut, randomOut
    case pitchA, pitchB, hpRes, lpRes, driveIn, panIn

    static let keys = ["total", "frequency", "externalSignal", "hpf", "lpf", "initialGain",
        "mgTriangle", "mgPulse", "eg1Reverse", "eg2Reverse", "shClock", "eg1Out", "vcaControl", "eg1Trigger",
        "vco2CV", "vco12CV", "keyboardCV", "trigger", "keyboardTrigger", "shIn", "shOut", "vcaIn", "vcaOut",
        "pinkNoise", "whiteNoise", "wheel", "switch", "signalOut", "phones", "espIn", "espAmp", "espBand",
        "espCV", "espEnvelope", "espTrigger", "pwmA", "pwmB",
        "oscAOut", "oscBOut", "eg2Out", "seqCV", "velocity", "aftertouch", "random",
        "pitchA", "pitchB", "hpRes", "lpRes", "drive", "pan"]
    var key: String { Self.keys[rawValue] }
    init?(key: String) {
        guard let index = Self.keys.firstIndex(of: key) else { return nil }
        self.init(rawValue: index)
    }
    var isInput: Bool {
        switch self {
        case .total, .frequency, .externalSignal, .hpf, .lpf, .initialGain, .shClock,
             .vcaControl, .eg1Trigger, .vco2CV, .vco12CV, .trigger, .shIn, .vcaIn, .espIn, .pwmA, .pwmB,
             .pitchA, .pitchB, .hpRes, .lpRes, .driveIn, .panIn: return true
        default: return false
        }
    }

    var patchSignalKind: PatchSignalKind {
        switch self {
        case .externalSignal, .vcaIn, .espIn, .signalOut, .phones, .vcaOut, .pinkNoise, .whiteNoise, .espAmp, .espBand,
             .oscAOut, .oscBOut:
            return .audio
        case .shClock, .eg1Trigger, .trigger, .keyboardTrigger, .mgPulse, .switch, .espTrigger:
            return .gate
        default:
            return .cv
        }
    }

    /// The 15 SOURCES printed on the faceplate, left to right.
    static let faceplateSources: [MS26Jack] = [
        .oscAOut, .oscBOut, .whiteNoise, .espAmp, .mgTriangle, .eg1Out, .eg2Out, .espEnvelope,
        .keyboardTrigger, .seqCV, .velocityOut, .keyboardCV, .wheel, .aftertouchOut, .randomOut
    ]

    /// The 13 DESTINATIONS printed on the faceplate, left to right.
    static let faceplateDestinations: [MS26Jack] = [
        .pitchA, .pitchB, .pwmA, .pwmB, .hpf, .lpf, .hpRes, .lpRes, .driveIn, .initialGain, .panIn,
        .eg1Trigger, .trigger
    ]

    var isOnFaceplate: Bool {
        Self.faceplateSources.contains(self) || Self.faceplateDestinations.contains(self)
    }

    /// Older builds had 37 hidden jacks that are not printed on the faceplate. Cables saved
    /// on those jacks are moved to the printed jack that does the same job, so nothing in a
    /// saved patch is ever invisible. The Float is a multiplier for the cable amount.
    var faceplateEquivalent: (MS26Jack, Float)? {
        if isOnFaceplate { return (self, 1) }
        switch self {
        case .signalOut, .phones, .vcaOut: return (.oscAOut, 1)
        case .mgPulse: return (.mgTriangle, 1)
        case .eg1Reverse: return (.eg1Out, -1)
        case .eg2Reverse: return (.eg2Out, -1)
        case .pinkNoise: return (.whiteNoise, 1)
        case .switch, .espTrigger: return (.keyboardTrigger, 1)
        case .espBand: return (.espAmp, 1)
        case .espCV: return (.keyboardCV, 1)
        case .shOut: return (.randomOut, 1)
        case .total: return (.lpf, 0.5)
        case .frequency, .vco12CV: return (.pitchA, 0.5)
        case .vco2CV: return (.pitchB, 0.5)
        case .vcaControl: return (.initialGain, 1)
        default: return nil
        }
    }
}

enum PatchSignalKind {
    case audio
    case cv
    case gate
}

/// Practical patch-routing guidance used by the touch UI. Semi-modular patching is
/// intentionally flexible, so audio-rate sources may modulate CV inputs and gate
/// signals may drive control inputs. What we block are combinations that do not
/// make sense as destinations in this app (for example a CV source into an audio
/// input, or an audio source directly into a trigger input).
enum MS26PatchRules {
    static func canConnect(output: MS26Jack, input: MS26Jack) -> Bool {
        guard !output.isInput, input.isInput else { return false }

        switch output.patchSignalKind {
        case .audio:
            return input.patchSignalKind == .audio || input.patchSignalKind == .cv
        case .cv:
            return input.patchSignalKind == .cv || input.patchSignalKind == .gate
        case .gate:
            return input.patchSignalKind == .gate || input.patchSignalKind == .cv
        }
    }

    static func canConnect(_ a: MS26Jack, _ b: MS26Jack) -> Bool {
        guard a.isInput != b.isInput else { return false }
        return a.isInput ? canConnect(output: b, input: a) : canConnect(output: a, input: b)
    }

    static func validTargets(for jack: MS26Jack) -> Set<MS26Jack> {
        Set(MS26Jack.allCases.filter { $0 != jack && canConnect(jack, $0) })
    }
}

struct PanelCable: Codable, Equatable, Identifiable {
    var id = UUID()
    let output: MS26Jack
    let input: MS26Jack
    var colorIndex: Int
    var amount: Float = 1

    static let colorCount = 7

    enum CodingKeys: String, CodingKey {
        case id, output, input, colorIndex, amount
    }

    /// The cords as the faceplate can hold them. One output can feed many inputs (a mult), and
    /// one input takes up to `PanelRouting.cordsPerInput` cords, which add together there.
    /// A second cord between the same two jacks replaces the first, and a full input lets go of
    /// its oldest cord. A cord moved here from an old hidden jack still replaces whatever is in
    /// its input, as it always did, so presets from those builds sound the same.
    static func sanitized(_ cables: [PanelCable]) -> [PanelCable] {
        var result: [PanelCable] = []
        var remapped: Set<UUID> = []
        for original in cables where original.amount.isFinite {
            guard let outMap = original.output.faceplateEquivalent,
                  let inMap = original.input.faceplateEquivalent,
                  MS26PatchRules.canConnect(output: outMap.0, input: inMap.0) else { continue }
            var safe = PanelCable(
                id: original.id,
                output: outMap.0,
                input: inMap.0,
                colorIndex: original.colorIndex,
                amount: original.amount * outMap.1 * inMap.1
            )
            let isRemapped = outMap.0 != original.output || inMap.0 != original.input
            result.removeAll { cord in
                cord.input == safe.input && (isRemapped || remapped.contains(cord.id) || cord.output == safe.output)
            }
            if result.filter({ $0.input == safe.input }).count >= PanelRouting.cordsPerInput,
               let oldest = result.firstIndex(where: { $0.input == safe.input }) {
                result.remove(at: oldest)
            }
            if isRemapped { remapped.insert(safe.id) }
            safe.amount = min(max(safe.amount, -1), 1)
            safe.colorIndex = ((safe.colorIndex % colorCount) + colorCount) % colorCount
            result.append(safe)
        }
        return result
    }
}

extension PanelCable {
    /// Lenient reading for preset files: only `output` and `input` are required.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID(),
            output: try c.decode(MS26Jack.self, forKey: .output),
            input: try c.decode(MS26Jack.self, forKey: .input),
            colorIndex: (try? c.decodeIfPresent(Int.self, forKey: .colorIndex)) ?? 0,
            amount: (try? c.decodeIfPresent(Float.self, forKey: .amount)) ?? 1
        )
    }
}

/// MOD AMOUNT, the utility under the PATCH ROUTER: one knob per DESTINATION (parameters
/// 78...90, faceplate order) sets how much of the cord in that jack gets through, -1 ... +1
/// (0 = nothing, below 0 = upside down). The knob is where the depth lives: the cord in that jack
/// always plays at the knob's value, so the host can automate it and MIDI LEARN can turn it like
/// any other knob. `PanelCable.amount` keeps a copy so preset files and Patch Router setups keep
/// their format, and a loaded cord sets its knob. With no cord in, the knob stays where it was
/// and the next cord plugged in plays at it (like an attenuator on a modular).
enum MS26ModAmount {
    static let firstParameter = MS26ParamID.modAmountPitchA.rawValue
    static let count = MS26Jack.faceplateDestinations.count
    /// Where a knob starts (half depth, so a first patch is musical, not extreme).
    static let defaultAmount: Float = 0.5
    /// Jack number of each knob's destination, in parameter order. Read on the audio thread.
    static let jackNumbers: [Int] = MS26Jack.faceplateDestinations.map(\.rawValue)

    static func parameter(for jack: MS26Jack) -> Int? {
        MS26Jack.faceplateDestinations.firstIndex(of: jack).map { firstParameter + $0 }
    }

    static func destination(ofParameter index: Int) -> MS26Jack? {
        let position = index - firstParameter
        guard position >= 0, position < count else { return nil }
        return MS26Jack.faceplateDestinations[position]
    }

    /// The cords that own a knob: the first cord in each jack. More cords in the same jack keep
    /// their own depth in `PanelCable.amount` (their knobs stack under it on the Patch Router page).
    static func knobCords(_ cables: [PanelCable]) -> [PanelCable] {
        var seen: Set<MS26Jack> = []
        return cables.filter { seen.insert($0.input).inserted }
    }

    /// True if this cord is the first one in its jack (the one its MOD AMOUNT knob turns).
    static func ownsKnob(_ cable: PanelCable, in cables: [PanelCable]) -> Bool {
        cables.first { $0.input == cable.input }?.id == cable.id
    }

    /// Each knob cord's amount onto its destination's knob.
    static func copyCableAmounts(_ cables: [PanelCable], into values: inout [Float]) {
        for cable in knobCords(cables) {
            if let index = parameter(for: cable.input), values.indices.contains(index) { values[index] = cable.amount }
        }
    }

    /// Each knob's value onto the first cord in its jack.
    static func cables(_ cables: [PanelCable], amountsFrom values: [Float]) -> [PanelCable] {
        let owners = Set(knobCords(cables).map(\.id))
        return cables.map { cable in
            guard owners.contains(cable.id),
                  let index = parameter(for: cable.input), values.indices.contains(index), values[index].isFinite else { return cable }
            var copy = cable
            copy.amount = min(max(values[index], -1), 1)
            return copy
        }
    }
}

/// Which outputs feed each input, as two flat tables. Every input jack has a row of
/// `cordsPerInput` slots starting at `jack * cordsPerInput`: slot 0 is the first cord plugged in
/// (the one its MOD AMOUNT knob turns), and the cords in a row are packed from slot 0, so the
/// first -1 ends the row. What reaches the input is the sum of every cord in its row.
/// The audio thread reads these every sample, so there are no dictionaries or closures here.
struct PanelRouting {
    /// How many cords one input jack can take (stacked plugs). Their signals add up.
    static let cordsPerInput = 4

    var sources = Array(repeating: -1, count: MS26Jack.allCases.count * PanelRouting.cordsPerInput)
    var amounts = Array(repeating: 1.0, count: MS26Jack.allCases.count * PanelRouting.cordsPerInput)

    init(_ cables: [PanelCable] = []) {
        for cable in PanelCable.sanitized(cables) {
            let row = cable.input.rawValue * Self.cordsPerInput
            var slot = 0
            while slot < Self.cordsPerInput && sources[row + slot] >= 0 { slot += 1 }
            guard slot < Self.cordsPerInput else { continue }
            sources[row + slot] = cable.output.rawValue
            amounts[row + slot] = Double(cable.amount)
        }
    }

    func isPatched(_ input: MS26Jack) -> Bool { sources[input.rawValue * Self.cordsPerInput] >= 0 }

    /// The table position of a cord: its input's row plus its slot.
    static func slotIndex(input: MS26Jack, slot: Int) -> Int { input.rawValue * cordsPerInput + slot }

    /// Copies another routing into this one number by number.
    ///
    /// Why not just `a = b`? Swift arrays share memory until one side changes. If the audio
    /// thread did `a = b`, the old arrays could be freed on the audio thread, and freeing memory
    /// there can cause a click. Copying element by element into arrays this side already owns
    /// never allocates and never frees.
    mutating func copyValues(from other: PanelRouting) {
        let count = min(sources.count, other.sources.count)
        for index in 0..<count {
            sources[index] = other.sources[index]
            amounts[index] = other.amounts[index]
        }
    }

    /// Puts the MOD AMOUNT knobs' values on the first cord in each of the 13 destinations.
    /// True if any changed. Audio thread safe: reads and writes numbers only.
    mutating func applyModAmounts(_ parameters: [Float]) -> Bool {
        let jacks = MS26ModAmount.jackNumbers
        let first = MS26ModAmount.firstParameter
        guard parameters.count >= first + jacks.count else { return false }
        var changed = false
        var position = 0
        while position < jacks.count {
            let jack = jacks[position]
            let raw = Double(parameters[first + position])
            let value = raw.isFinite ? (raw < -1 ? -1 : (raw > 1 ? 1 : raw)) : 0
            let first = jack * Self.cordsPerInput
            if first < amounts.count && amounts[first] != value {
                amounts[first] = value
                changed = true
            }
            position += 1
        }
        return changed
    }
}

/// Facts about a routing that the audio thread needs once per block.
/// Worked out on the main thread whenever the cables change, never on the audio thread.
struct PanelRoutingFlags {
    var hasPatches = false
    var panPatched = false
    var espPatched = false
    var whiteNoise = false
    var pinkNoise = false
    var oscBUsedByCord = false
    /// A cord that can make sound with no key held (a trigger into an envelope, or AMP).
    /// When this is false and no key is down, a silent mono voice can skip rendering.
    var canSoundWithoutKeys = false

    init() {}

    init(_ routing: PanelRouting) {
        let espOutputs: Set<Int> = [MS26Jack.espAmp.rawValue, MS26Jack.espBand.rawValue, MS26Jack.espCV.rawValue,
                                    MS26Jack.espEnvelope.rawValue, MS26Jack.espTrigger.rawValue]
        for source in routing.sources where source >= 0 {
            hasPatches = true
            if espOutputs.contains(source) { espPatched = true }
            if source == MS26Jack.whiteNoise.rawValue { whiteNoise = true }
            if source == MS26Jack.pinkNoise.rawValue { pinkNoise = true }
            if source == MS26Jack.oscBOut.rawValue { oscBUsedByCord = true }
        }
        panPatched = routing.isPatched(.panIn)
        if routing.isPatched(.espIn) { espPatched = true }
        // (ENV 2 TRIG is not here: ENV 2 alone can't open the amplifier. FOLLOW isn't either: it
        // only hears notes that are playing.)
        canSoundWithoutKeys = routing.isPatched(.eg1Trigger)
            || routing.isPatched(.initialGain) || routing.isPatched(.vcaControl)
    }
}

struct PanelLayout: Decodable {
    let width: Double
    let height: Double
    let knobs: [PanelKnobSpec]
    let jacks: [PanelJackSpec]
    static let shared: PanelLayout = {
        guard let url = MS26Resources.layoutURL,
              let data = try? Data(contentsOf: url),
              let layout = try? JSONDecoder().decode(PanelLayout.self, from: data) else {
            // A packaging error must not silently present an empty patch bay.
            fatalError("MS26Layout.json is missing. Open the complete .swiftpm package.")
        }
        return layout
    }()
    /// Knob spec for a parameter number, or nil if that parameter has no knob on the faceplate.
    /// Looked up in a table built once, instead of searching all knobs on every knob move.
    func knob(for parameter: MS26ParamID) -> PanelKnobSpec? {
        PanelLayout.knobByParameter[parameter.rawValue]
    }

    private static let knobByParameter: [Int: PanelKnobSpec] = {
        var table: [Int: PanelKnobSpec] = [:]
        for spec in PanelLayout.shared.knobs where table[spec.parameter] == nil { table[spec.parameter] = spec }
        return table
    }()

    private static let jackByKey: [String: PanelJackSpec] = {
        var table: [String: PanelJackSpec] = [:]
        for spec in PanelLayout.shared.jacks where table[spec.id] == nil { table[spec.id] = spec }
        return table
    }()

    func jack(_ jack: MS26Jack) -> PanelJackSpec {
        if let spec = PanelLayout.jackByKey[jack.key] { return spec }
        // Jacks that are not printed on the faceplate never get a cable (see sanitized),
        // but MIDI-learn text can still ask for their name. Never crash for that.
        return PanelJackSpec(id: jack.key, x: -100, y: -100, label: jack.key.uppercased(),
                             direction: jack.isInput ? "input" : "output", signal: "cv")
    }
}

struct PanelKnobSpec: Decodable, Identifiable {
    let id: String
    let parameter: Int
    let x: Double
    let y: Double
    let radius: Double
    let label: String
    let minimum: Double
    let maximum: Double
    let law: String
    let defaultValue: Double
    let values: [Double]?
    /// Radius of the knob's top face in the faceplate art (where the pointer is painted).
    let face: Double?
    /// GLIDE and DRONE (0.9.1) came to the faceplate long after the presets were made, with
    /// values in between the knob's 101 steps. Presets, undo and saved projects keep those exact
    /// values (so no preset changes); turning the knob, MIDI and automation still use the steps.
    var exactInPresets: Bool? = nil
    var parameterID: MS26ParamID { MS26ParamID(rawValue: parameter)! }
    var faceRadius: Double { face ?? radius * 0.82 }

    /// One of the MOD AMOUNT knobs under the PATCH ROUTER (not on the faceplate art).
    var isModAmount: Bool { MS26ModAmount.destination(ofParameter: parameter) != nil }

    /// The same control drawn somewhere else (the MOD AMOUNT strip places its knobs itself).
    func placed(x: Double, y: Double) -> PanelKnobSpec {
        var copy = PanelKnobSpec(id: id, parameter: parameter, x: x, y: y, radius: radius, label: label,
                                 minimum: minimum, maximum: maximum, law: law, defaultValue: defaultValue,
                                 values: values, face: face)
        copy.exactInPresets = exactInPresets
        return copy
    }

    static let switchIDs: Set<String> = ["oscAPWMSrc", "oscBPWMSrc", "lfoShape", "lfoRetrig", "lfoSync", "followGateSwitch"]
    var isSwitch: Bool { Self.switchIDs.contains(id) }
    /// The control's touch area on the faceplate (MIDI LEARN and HELP use the same one).
    var touchArea: CGSize {
        if isModAmount { return CGSize(width: 40, height: 64) }    // knobs sit 42 points apart
        guard isSwitch else {
            let d = max(58, radius * 2.15)
            return CGSize(width: d, height: d)
        }
        switch id {
        case "oscAPWMSrc", "oscBPWMSrc": return CGSize(width: 45, height: 74)
        case "lfoShape": return CGSize(width: 49, height: 72)
        default: return CGSize(width: 47, height: 57)
        }
    }
    func normalized(_ actual: Double) -> Double {
        if let values {
            let index = values.indices.min { abs(values[$0] - actual) < abs(values[$1] - actual) } ?? 0
            return Double(index) / Double(values.count - 1)
        }
        let safe = min(max(actual, minimum), maximum)
        if law == "log" { return log(safe / minimum) / log(maximum / minimum) }
        let linear = (safe - minimum) / (maximum - minimum)
        return law == "time" ? pow(linear, 1.0 / 3.0) : linear
    }
    /// The nearest value this knob can actually be set to: one of the printed positions for a
    /// selector, one of 101 fine steps for a pot. Every way a value arrives (touch, MIDI, preset,
    /// undo) goes through this, so the same knob position always means the same sound.
    func snapped(_ value: Double) -> Float {
        if values != nil { return actual(normalized(value)) }
        return actual((normalized(value) * 100.0).rounded() / 100.0)
    }

    func actual(_ normalized: Double) -> Float {
        let n = min(max(normalized, 0), 1)
        if let values { return Float(values[Int((n * Double(values.count - 1)).rounded())]) }
        if law == "log" { return Float(minimum * pow(maximum / minimum, n)) }
        return Float(minimum + (maximum - minimum) * (law == "time" ? n * n * n : n))
    }
}

struct PanelJackSpec: Decodable, Identifiable {
    let id: String
    let x: Double
    let y: Double
    let label: String
    let direction: String
    let signal: String
    var jack: MS26Jack { MS26Jack(key: id)! }
}

enum PanelPresetMigration {
    /// Brings a preset's values up to the current format and sound-engine rules.
    /// `cables` are the preset's own cords: whether a cord sits in LP / HP CUTOFF decides how
    /// the filter envelope is converted (see `upgradeFilterEnvelope`).
    static func values(_ old: [Float], cables: [PanelCable]) -> [Float] {
        var result = Array(repeating: Float(0), count: MS26ParamID.totalParameterCount)
        for i in 0..<min(old.count, result.count) { result[i] = old[i].isFinite ? old[i] : 0 }

        // Add defaults only for fields that did not exist in the source preset.
        // This preserves every value from 0.5.2's 62-parameter format.
        if old.count <= 44 {
            result[44] = 0.5
            result[53] = 1
            result[54] = 50
            result[55] = 5000
            result[57] = 0.15
        }
        if old.count <= 58 {
            result[58] = 0.0
            result[59] = 1.0
            result[60] = 0.0
            result[61] = 1.0
        }
        if old.count <= 62 {
            result[62] = 0.006
            result[63] = 0.18
        }
        // 0.5.17 added the faceplate controls (64...74). Only presets older than that get
        // their defaults; a 75-value preset (0.5.17 to 0.7.6) already has all of them.
        if old.count <= MS26ParamID.extLevel.rawValue {
            MS26ParamDefaults.applyFaceplateDefaults(to: &result)
            // Up to 0.5.16 the amplifier followed ENV 2 while the ENV 1 (AMP) knobs only
            // shaped pitch. The faceplate says ENV 1 is the amp, so older patches move their
            // amp contour onto ENV 1 and keep sounding the same.
            MS26ParamDefaults.copyEnv2ContourToEnv1(&result)
        }
        let revision = MS26ParamID.soundEngineRevision.rawValue
        let savedRevision = result[revision]
        if !(savedRevision >= 1) {
            upgradeFilterEnvelope(&result, cables: cables)
            // Patches started from INIT before 0.7.7 had the LFO TRIANGLE skew at 0, which made
            // TRIANGLE a falling ramp (the same as SAW). There is no knob for it, so 0 always
            // means that INIT bug: make it the real triangle the switch is labelled with.
            if result[MS26ParamID.mgShape.rawValue] <= 0.001 { result[MS26ParamID.mgShape.rawValue] = 0.5 }
        }
        if !(savedRevision >= 2) {
            // Before 0.7.9, EXT IN only mixed in the microphone, which was off unless switched on,
            // so every older preset heard nothing from it (most had it at 0.8 by default). EXT IN
            // now feeds the synth's own sound back into the filter: 0 keeps those presets
            // sounding exactly as they did, and the knob now shows what you hear.
            result[MS26ParamID.extLevel.rawValue] = 0
        }
        if !(savedRevision >= MS26ParamDefaults.currentSoundEngineRevision) {
            result[revision] = MS26ParamDefaults.currentSoundEngineRevision
        }
        // 0.8.2: PW shapes every wave. A preset saved before then (it has no value for this)
        // gets it wherever that leaves its sound exactly as it was, and keeps the old rule
        // (PW only on the square and triangle) where its saw or wavetable PW would move.
        if old.count <= MS26ParamID.pwShapesAllWaves.rawValue {
            result[MS26ParamID.pwShapesAllWaves.rawValue] = pwShapesEveryWaveIsSafe(result, cables: cables) ? 1 : 0
        }
        // 0.9.2: LFO SYNC. Every older preset runs its LFO free, at the speed it always had.
        if old.count <= MS26ParamID.lfoSync.rawValue {
            result[MS26ParamID.lfoSync.rawValue] = 0
        }
        // MOD AMOUNT knobs. Older presets start them at half depth; every cord (old or new)
        // then puts its own amount on its knob, so each cord sounds exactly as it did.
        if old.count <= MS26ModAmount.firstParameter {
            for index in MS26ModAmount.firstParameter..<(MS26ModAmount.firstParameter + MS26ModAmount.count) {
                result[index] = MS26ModAmount.defaultAmount
            }
        }
        MS26ModAmount.copyCableAmounts(cables, into: &result)
        return result
    }

    /// True when letting PW shape the saw and wavetables leaves this preset's sound unchanged:
    /// on every oscillator playing a saw or wavetable, PW sits at 50% and nothing moves it
    /// (no PWM from the LFO or ENV 2, no cord into PWM A / PWM B).
    static func pwShapesEveryWaveIsSafe(_ values: [Float], cables: [PanelCable]) -> Bool {
        guard values.count >= MS26ParamID.totalParameterCount else { return false }
        let shapedByEveryWave: Set<Int> = [OscWave.saw.rawValue, OscWave.arcTable.rawValue, OscWave.edgeTable.rawValue]
        func safe(wave: MS26ParamID, pw: MS26ParamID, amount: MS26ParamID, source: MS26ParamID, jack: MS26Jack) -> Bool {
            let waveValue = values[wave.rawValue]
            guard waveValue.isFinite, shapedByEveryWave.contains(Int(waveValue.rounded())) else { return true }
            if values[pw.rawValue] != 0.5 { return false }
            if values[amount.rawValue] != 0 && Int(values[source.rawValue].rounded()) != 0 { return false }
            return !cables.contains { $0.input == jack }
        }
        return safe(wave: .vco1Wave, pw: .vco1PulseWidth, amount: .vco1PWMAmount, source: .vco1PWMSource, jack: .pwmA)
            && safe(wave: .vco2Wave, pw: .vco2PulseWidth, amount: .vco2PWMAmount, source: .vco2PWMSource, jack: .pwmB)
    }

    /// Converts a preset made before 0.7.7 to the new ENV 2 → filter rule so it sounds the same.
    ///
    /// Before: cutoff = CUTOFF × 2^((ENV2 − SUSTAIN) × ENV AMT × 4 octaves), and a cord in the
    /// CUTOFF jack switched ENV AMT off. Now: cutoff = CUTOFF × 2^(ENV2 × ENV AMT × 6 octaves),
    /// plus any cord. Moving CUTOFF down by SUSTAIN × ENV AMT × 4 octaves and scaling ENV AMT by
    /// 4/6 gives exactly the same cutoff at every moment of every note. Where a cord was in the
    /// jack, ENV AMT did nothing, so it becomes 0 (it now adds to the cord when you turn it up).
    static func upgradeFilterEnvelope(_ values: inout [Float], cables: [PanelCable]) {
        guard values.count >= MS26ParamID.totalParameterCount else { return }
        let sustain = Double(min(max(values[MS26ParamID.eg2Sustain.rawValue], 0), 1))
        func convert(cutoff: MS26ParamID, amount: MS26ParamID, jack: MS26Jack) {
            let depth = Double(values[amount.rawValue])
            guard depth.isFinite else { return }
            if cables.contains(where: { $0.input == jack }) {
                values[amount.rawValue] = 0
                return
            }
            guard depth != 0 else { return }
            let oldOctaves = MS26Voice.maxFilterModOctaves
            let newCutoff = Double(values[cutoff.rawValue]) * pow(2, -sustain * depth * oldOctaves)
            if newCutoff.isFinite { values[cutoff.rawValue] = Float(newCutoff) }
            values[amount.rawValue] = Float(depth * oldOctaves / MS26Voice.envelopeFilterOctaves)
        }
        convert(cutoff: .lpfCutoff, amount: .lpfEG, jack: .lpf)
        convert(cutoff: .hpfCutoff, amount: .hpfEG, jack: .hpf)
    }

    /// Keeps every parameter inside a sane range, whatever the source (a preset file someone sent
    /// you could contain anything). Knobs are snapped to their own range; the parameters with no
    /// faceplate knob get the limits below.
    static func clampedToSafeRanges(_ input: [Float]) -> [Float] {
        var values = input
        for index in values.indices {
            if !values[index].isFinite { values[index] = 0 }
            if let id = MS26ParamID(rawValue: index), let spec = PanelLayout.shared.knob(for: id) {
                if spec.exactInPresets == true {
                    values[index] = min(max(values[index], Float(spec.minimum)), Float(spec.maximum))
                } else {
                    values[index] = spec.snapped(Double(values[index]))
                }
                continue
            }
            let range: ClosedRange<Float>
            switch index {
            case MS26ParamID.masterVolume.rawValue, MS26ParamID.initialGain.rawValue,
                 MS26ParamID.vco1PulseWidth.rawValue, MS26ParamID.vco2PulseWidth.rawValue,
                 MS26ParamID.mgShape.rawValue:
                range = 0...1
            case MS26ParamID.portamento.rawValue:
                range = 0...10
            case 28..<44:                                   // legacy modulation matrix
                range = -1...1
            case MS26ParamID.espAttack.rawValue:
                range = 0.001...5
            case MS26ParamID.espRelease.rawValue:
                range = 0.005...10
            case MS26ParamID.pwShapesAllWaves.rawValue:
                range = 0...1
            default:
                range = -100...20_000
            }
            values[index] = min(max(values[index], range.lowerBound), range.upperBound)
        }
        return values
    }

    // v2's arbitrary 4x4 matrix has no exact physical equivalent. Keep the
    // original matrix for those presets; show its routes in the preset detail
    // sheet. New physical cables are independent and never silently invented.
    static func hasLegacyModulation(_ values: [Float]) -> Bool {
        values.count >= 44 && values[28..<44].contains { abs($0) > 0.0001 }
    }
}

/// Readable values for the red matrix display, VoiceOver, the control bar and the host's plug-in
/// controls: one formatter for every MS26 readout, each with its unit.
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
            return String(format: "%+.2f st", value)
        case "env1SustainTime", "env2SustainTime":
            return value >= 29.5 ? "HOLD" : seconds(value)
        default:
            break
        }
        if spec.law == "time" { return seconds(value) }
        if spec.law == "log" {
            if value >= 1000 { return String(format: "%.2f kHz", value / 1000) }
            return String(format: value >= 100 ? "%.0f Hz" : value >= 10 ? "%.1f Hz" : "%.2f Hz", value)
        }
        if spec.id == "followGain" { return String(format: "×%.1f", value) }
        if spec.isModAmount { return String(format: "%+.0f %%", value * 100) }
        // Levels, resonance, amounts, sustain: the share of the knob's full effect (the DSP
        // scales by the value itself), as is PW (the duty cycle).
        if spec.maximum <= 1.0001 && spec.minimum >= 0 { return String(format: "%.0f %%", value * 100) }
        return String(format: "%.2f", value)
    }

    private static func seconds(_ v: Double) -> String {
        v < 1 ? String(format: "%.0f ms", v * 1000) : String(format: "%.2f s", v)
    }
}
