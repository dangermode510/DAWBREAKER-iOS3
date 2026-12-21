// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - MIC CHECK: the microphone models
//
// 74 microphones in eight collections: 38 large-diaphragm (vocals, voice-over, anything up front)
// and 36 small-diaphragm, dynamic and ribbon instrument and drum microphones. Every model is
// written as what it does to a flat recording made at about 15 cm, on axis:
//   • its capsule curve: up to six filters (roll-offs, shelves, peaks), from the shape of the
//     microphone type's published on-axis response;
//   • its pattern (omni, cardioid, super / hypercardioid, figure 8), which sets how much bass
//     it gains up close (proximity), and whether its pattern can be switched;
//   • its body: how its electronics bend when pushed (tube, FET with or without a transformer,
//     moving coil, ribbon, crystal), how much low end the iron adds to that, and how fast the
//     top falls away off axis (large capsules lose more, and lower, than small ones).
// The names are Danger Audio's own; `sound` says what each one does. MicCheckDSP.swift plays them.

enum MicBody: Int {
    /// Tube condenser: the halves of the wave bend differently (even harmonics), warm when pushed.
    case tube
    /// FET condenser with an output transformer: a little even colour, iron thickens the lows.
    case fetIron
    /// Transformerless condenser: clean, barely bends.
    case clean
    /// Moving-coil dynamic: tight, a little iron in the lows.
    case dynamic
    /// Ribbon: soft top, the most iron in the lows.
    case ribbon
    /// Crystal (piezo): narrow, honky and quick to break up.
    case crystal

    var title: String {
        switch self {
        case .tube: return "Tube condenser"
        case .fetIron: return "FET condenser"
        case .clean: return "Transformerless condenser"
        case .dynamic: return "Dynamic"
        case .ribbon: return "Ribbon"
        case .crystal: return "Crystal"
        }
    }
    /// Bias into the curve (0 = symmetric, odd harmonics only).
    var bias: Float {
        switch self {
        case .tube: return 0.28
        case .fetIron: return 0.12
        case .clean: return 0.05
        case .dynamic: return 0.04
        case .ribbon: return 0.02
        case .crystal: return 0.32
        }
    }
    /// How hot the body runs at the same DRIVE (dB into the curve).
    var heatDB: Float {
        switch self {
        case .tube: return 3
        case .fetIron: return 0
        case .clean: return -4
        case .dynamic: return -2
        case .ribbon: return 0
        case .crystal: return 7
        }
    }
    /// How much the lows (under ~120 Hz) are pushed into the curve on top of the rest: the iron.
    var iron: Float {
        switch self {
        case .tube: return 0.35
        case .fetIron: return 0.6
        case .clean: return 0
        case .dynamic: return 0.4
        case .ribbon: return 1.0
        case .crystal: return 0
        }
    }
}

enum MicPattern: Int {
    case omni, cardioid, supercardioid, hypercardioid, figure8

    var title: String {
        switch self {
        case .omni: return "Omni"
        case .cardioid: return "Cardioid"
        case .supercardioid: return "Supercardioid"
        case .hypercardioid: return "Hypercardioid"
        case .figure8: return "Figure 8"
        }
    }
    /// The pressure-gradient share: 0 = pressure only (no proximity), 1 = all gradient.
    var gradient: Double {
        switch self {
        case .omni: return 0
        case .cardioid: return 0.5
        case .supercardioid: return 0.63
        case .hypercardioid: return 0.75
        case .figure8: return 1
        }
    }
}

/// One filter of a capsule curve. `kind`: 0 high-pass (roll-off), 1 low-pass, 2 low shelf,
/// 3 high shelf, 4 peak.
struct MicStage: Equatable {
    var kind: Int32
    var hz: Float
    var q: Float
    var db: Float

    static func hp(_ hz: Float, q: Float = 0.6) -> MicStage { MicStage(kind: 0, hz: hz, q: q, db: 0) }
    static func lp(_ hz: Float, q: Float = 0.6) -> MicStage { MicStage(kind: 1, hz: hz, q: q, db: 0) }
    static func ls(_ hz: Float, _ db: Float) -> MicStage { MicStage(kind: 2, hz: hz, q: 0.6, db: db) }
    static func hs(_ hz: Float, _ db: Float) -> MicStage { MicStage(kind: 3, hz: hz, q: 0.6, db: db) }
    static func pk(_ hz: Float, _ db: Float, _ q: Float = 1) -> MicStage { MicStage(kind: 4, hz: hz, q: q, db: db) }
    static let none = MicStage(kind: -1, hz: 1000, q: 1, db: 0)
}

struct MicModel {
    let name: String
    let collection: String
    let large: Bool
    let body: MicBody
    let pattern: MicPattern
    /// Its pattern can be switched (PATTERN applies); fixed-pattern microphones ignore PATTERN.
    let multi: Bool
    let sound: String
    let curve: [MicStage]

    /// The picture's file (Resources/MicCheck/mic_<art>.jpg).
    var art: String {
        name.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
    }
    /// "Tube condenser · cardioid" (or "· multi-pattern").
    var kindLine: String { body.title + " · " + (multi ? "multi-pattern" : pattern.title.lowercased()) }
    /// Most bass it gains right up on the capsule (dB at 100 Hz over the 15 cm curve).
    var proximityMax: Double {
        switch body {
        case .ribbon: return 18
        case .dynamic: return 16
        case .crystal: return 6
        default: return large ? 14 : 11
        }
    }
    /// Off axis: the top falls from this frequency by up to this much at 90°.
    var offAxisHz: Double {
        switch body {
        case .dynamic: return 4_500
        case .ribbon: return 3_000
        case .crystal: return 2_500
        default: return large ? 3_200 : 7_000
        }
    }
    var offAxisDB: Double {
        switch body {
        case .dynamic: return 7
        case .ribbon: return 5
        case .crystal: return 6
        default: return large ? 9 : 4
        }
    }
}

enum MicCheck {
    static let typeID = "danger.miccheck"
    /// Capsule filters per model (the table is padded to this).
    static let curveSlots = 6
    /// Every filter a plan can hold: source correction 3, capsule 6, pattern tilt 1, proximity 1,
    /// off-axis 1, LOW CUT 2.
    static let planSlots = 14
    /// The distance the capsule curves describe.
    static let referenceCM = 15.0

    static let largeCollections = ["TUBE CLASSICS", "BROADCAST HOUSE", "STUDIO ROW", "FET STANDARDS", "CITY ROOM"]
    static let smallCollections = ["INSTRUMENT CLASSICS", "BROADCAST INSTRUMENTS", "DRUM PACK"]
    static var collections: [String] { largeCollections + smallCollections }

    static let sources = ["FLAT MIC", "STAGE DYNAMIC", "BUILT-IN MIC"]
    static let sourceNotes = ["A flat recording mic: nothing to undo",
                              "Undoes a handheld stage dynamic: its presence peak and thin lows",
                              "Undoes a phone or tablet's own mic: thin lows, edgy mids"]
    static let patterns = ["MIC'S OWN", "CARDIOID", "OMNI", "FIGURE 8"]
    static let lowCuts = ["OFF", "75 Hz", "150 Hz"]

    // MARK: The models

    private static func m(_ name: String, _ collection: String, _ large: Bool, _ body: MicBody, _ pattern: MicPattern,
                          multi: Bool = false, _ sound: String, _ curve: [MicStage]) -> MicModel {
        precondition(curve.count <= curveSlots, "\(name): too many curve filters")
        return MicModel(name: name, collection: collection, large: large, body: body, pattern: pattern, multi: multi,
                        sound: sound, curve: curve)
    }

    static let models: [MicModel] = {
        let tc = "TUBE CLASSICS", bh = "BROADCAST HOUSE", sr = "STUDIO ROW", fs = "FET STANDARDS", cr = "CITY ROOM"
        let ic = "INSTRUMENT CLASSICS", bi = "BROADCAST INSTRUMENTS", dp = "DRUM PACK"
        return [
            // TUBE CLASSICS (13)
            m("BIG BOTTLE", tc, true, .tube, .cardioid, multi: true,
              "Thick low mids, a silky lift around 7 kHz and a soft top: the big vintage tube vocal sound",
              [.pk(120, 1.5, 0.7), .pk(350, 1, 0.8), .pk(2_500, -1, 1), .pk(7_000, 3, 1.2), .hs(12_000, -2), .lp(17_000)]),
            m("BIG BOTTLE II", tc, true, .tube, .cardioid, multi: true,
              "A darker, rounder unit of the big bottle: more chest, less sparkle",
              [.pk(200, 2, 0.8), .pk(6_000, 2, 1), .hs(10_000, -3), .lp(15_000)]),
            m("SILK TUBE", tc, true, .tube, .cardioid, multi: true,
              "Open and airy with less mid push: breathy vocals sit forward without bite",
              [.pk(100, 1, 0.8), .pk(3_000, -0.5, 1), .pk(10_000, 3, 0.9), .hs(14_000, 1)]),
            m("HEAT SINK", tc, true, .tube, .cardioid, multi: true,
              "Bright, glossy and forward at 10–12 kHz: the modern rap and pop vocal sheen",
              [.pk(150, -1, 0.8), .pk(4_000, 2, 1), .pk(11_000, 5, 1), .hs(15_000, 2)]),
            m("HEAT SINK MELLOW", tc, true, .tube, .cardioid, multi: true,
              "The bright modern tube, older and gentler: the gloss without the edge",
              [.pk(250, 1, 0.8), .pk(4_000, 1, 1), .pk(11_000, 3, 1)]),
            m("VELVET TUBE", tc, true, .tube, .cardioid, multi: true,
              "Balanced and smooth: warm lows, gentle presence, a top that never stings",
              [.pk(100, 1, 0.8), .pk(600, 0.5, 0.8), .pk(9_000, 2, 1), .hs(13_000, -1.5)]),
            m("VELVET TUBE II", tc, true, .tube, .cardioid, multi: true,
              "The smooth tube with a touch more air on top",
              [.pk(100, 1, 0.8), .pk(9_000, 3, 1), .hs(13_000, -0.5)]),
            m("GLASS TUBE", tc, true, .tube, .cardioid, multi: true,
              "Detailed and sparkly: lifted upper mids and a crisp top that cuts through a mix",
              [.ls(100, -1), .pk(3_000, 1.5, 1), .pk(9_000, 3, 1.5), .pk(12_500, 2, 2)]),
            m("ROUND TUBE", tc, true, .tube, .cardioid, multi: true,
              "Round and mid-forward with a rolled top: vintage, intimate, dense",
              [.pk(250, 1.5, 0.8), .pk(1_500, 1, 0.8), .pk(8_000, 1.5, 1), .hs(12_000, -2.5)]),
            m("GRAND TUBE", tc, true, .tube, .cardioid, multi: true,
              "Huge, dark low end and a smooth, falling top: deep voices and ballads",
              [.ls(120, 2), .pk(4_000, -1, 1), .pk(9_000, 1.5, 1), .hs(11_000, -3)]),
            m("WARM HALO", tc, true, .tube, .cardioid,
              "Soft and warm with a gently rolled top: old records, soul and jazz",
              [.pk(150, 1, 0.8), .pk(3_000, 1, 1), .hs(8_000, -4), .lp(13_000)]),
            m("VELVET RIBBON", tc, true, .ribbon, .figure8,
              "A ribbon through a tube stage: dark, thick and smooth, big proximity",
              [.ls(150, 2), .pk(300, 1, 0.8), .hs(6_000, -6), .lp(11_000)]),
            m("BROADCAST TUBE", tc, true, .tube, .cardioid,
              "A broadcast dynamic into a vintage tube stage: thick, controlled, rich",
              [.hp(60), .pk(200, 1, 0.8), .pk(3_500, 3, 0.8), .hs(9_000, -4), .lp(13_000)]),

            // BROADCAST HOUSE (12)
            m("RIBBON SPEECH", bh, true, .ribbon, .figure8,
              "A broadcast ribbon voiced for speech: lean lows, clear mids, soft top",
              [.hp(100), .pk(2_500, 2, 1), .hs(8_000, -4), .lp(12_000)]),
            m("RIBBON MUSIC", bh, true, .ribbon, .figure8,
              "The broadcast ribbon voiced for music: full bass and a velvet top",
              [.ls(120, 2), .pk(1_000, 0.5, 0.8), .hs(8_000, -4), .lp(12_000)]),
            m("HANDHELD HYPER", bh, true, .dynamic, .hypercardioid,
              "A tight hypercardioid handheld: punchy lows, clear presence, strong rejection",
              [.hp(40), .pk(100, 2, 0.8), .pk(5_000, 2, 1), .hs(10_000, -2), .lp(16_000)]),
            m("NEWSROOM", bh, true, .dynamic, .omni,
              "A slim omni dynamic from the news desk: natural, no proximity boom",
              [.hp(50), .pk(4_000, 2, 1), .hs(10_000, -4), .lp(14_000)]),
            m("MODERN TUBE", bh, true, .tube, .cardioid, multi: true,
              "A modern tube condenser: wide, deep and airy, a clear upper middle with tube warmth underneath",
              [.ls(80, 1.5), .pk(2_500, 1, 1), .pk(11_000, 2.5, 0.8)]),
            m("STUDIO DYNAMIC", bh, true, .dynamic, .cardioid,
              "A European studio dynamic: solid lows and a forward 3 kHz presence",
              [.pk(150, 1, 0.8), .pk(3_000, 2.5, 1), .hs(9_000, -3), .lp(14_000)]),
            m("STUDIO DYNAMIC FOAM", bh, true, .dynamic, .cardioid,
              "The studio dynamic behind its foam windscreen: softer, darker top",
              [.pk(150, 1, 0.8), .pk(3_000, 1.5, 1), .hs(6_000, -5), .lp(12_000)]),
            m("VIOLET", bh, true, .clean, .cardioid,
              "A clean modern condenser: smooth bright top, open and fast, no hype in the lows",
              [.pk(6_000, 2, 1), .pk(12_000, 2.5, 1)]),
            m("GOLD DISC", bh, true, .clean, .cardioid,
              "A side-address disc condenser: open, detailed and quick on transients",
              [.pk(3_000, 1, 1), .pk(10_000, 2.5, 1), .hs(14_000, 1)]),
            m("RADIO DYNAMIC", bh, true, .dynamic, .cardioid,
              "The classic radio and rap dynamic: smooth, thick, a gentle presence and no harsh top",
              [.hp(70), .pk(4_500, 2, 0.9), .hs(9_000, -5), .lp(14_000)]),
            m("TALK DYNAMIC", bh, true, .dynamic, .cardioid,
              "A flat broadcast dynamic built to show little proximity: even and natural",
              [.pk(150, 0.5, 0.8), .hs(10_000, -3), .lp(15_000)]),
            m("COBALT", bh, true, .tube, .cardioid,
              "A tube bottle with a mid-forward capsule: chesty and present, rock and soul vocals",
              [.pk(200, 1.5, 0.8), .pk(5_000, 2, 1), .hs(9_000, -2)]),

            // STUDIO ROW (5): famous units from one room
            m("ROW BOTTLE", sr, true, .tube, .cardioid, multi: true,
              "A prized big tube bottle: even fuller low mids and a smoother top than most",
              [.pk(150, 2, 0.8), .pk(400, 1, 0.8), .pk(6_000, 2.5, 1), .hs(12_000, -2.5)]),
            m("ROW SILK", sr, true, .tube, .cardioid, multi: true,
              "A famous airy tube unit: silk on top and a wide, open middle",
              [.pk(120, 1, 0.8), .pk(9_000, 3.5, 0.8)]),
            m("ROW VELVET", sr, true, .tube, .cardioid, multi: true,
              "A favourite smooth tube unit: warm, balanced, flattering on any voice",
              [.pk(120, 1.5, 0.8), .pk(8_000, 2.5, 1), .hs(13_000, -1)]),
            m("ROW GLASS", sr, true, .tube, .cardioid, multi: true,
              "A treasured detailed tube unit: shimmering upper mids and air",
              [.pk(3_500, 2, 1), .pk(10_000, 3.5, 1), .hs(14_000, 0.5)]),
            m("ROW GRAND", sr, true, .tube, .cardioid, multi: true,
              "A rare giant tube unit: deep, dark and huge",
              [.ls(120, 2.5), .pk(3_000, -1, 1), .pk(8_000, 1, 1), .hs(11_000, -3.5)]),

            // FET STANDARDS (3)
            m("FET STANDARD EARLY", fs, true, .fetIron, .cardioid, multi: true,
              "The early studio-standard FET: mellow presence, iron in the lows",
              [.pk(100, 0.5, 0.8), .pk(8_000, 2.5, 1.2), .hs(12_000, -1)]),
            m("FET STANDARD", fs, true, .fetIron, .cardioid, multi: true,
              "The studio-standard FET: neutral body, a clear lift near 10 kHz",
              [.ls(80, -1), .pk(10_000, 3, 1), .hs(14_000, -1)]),
            m("FET STANDARD MODERN", fs, true, .fetIron, .cardioid, multi: true,
              "Today's studio-standard FET: hotter, brighter and more present",
              [.pk(5_000, 1, 1), .pk(10_000, 3.5, 1)]),

            // CITY ROOM (5)
            m("SQUARE FET VINTAGE", cr, true, .fetIron, .cardioid, multi: true,
              "A vintage square-head FET: warm, a soft presence, at home on anything",
              [.pk(200, 0.5, 0.8), .pk(6_000, 1.5, 1), .pk(12_000, 2, 1)]),
            m("SQUARE FET BRIGHT", cr, true, .clean, .cardioid, multi: true,
              "The newer square-head FET: even and crisp, a gentle top lift",
              [.pk(4_000, 1, 1), .pk(12_000, 1.5, 1), .hs(15_000, 1)]),
            m("TWIN RIBBON", cr, true, .ribbon, .figure8,
              "A broadcast-born twin ribbon: smooth, natural top, deep warm lows",
              [.ls(100, 1), .hs(9_000, -5), .lp(15_000)]),
            m("FET BOTTLE", cr, true, .fetIron, .cardioid,
              "A FET take on the big bottle: weighty lows, punchy mids, rounded top",
              [.ls(100, 1.5), .pk(300, 1, 0.8), .pk(5_000, 2, 1), .hs(12_000, -2)]),
            m("GLASS TUBE NEW", cr, true, .tube, .cardioid, multi: true,
              "A modern build of the detailed tube: sparkly, open, a little smoother",
              [.pk(3_000, 1, 1), .pk(9_000, 3, 1), .hs(14_000, 0.5)]),

            // INSTRUMENT CLASSICS (19)
            m("PUNCH FET", ic, false, .fetIron, .cardioid,
              "A FET bottle aimed at kick and bass cabs: big low end, scooped boxiness",
              [.ls(60, 2), .pk(300, -1.5, 0.8), .pk(4_000, 2, 1), .hs(12_000, -2)]),
            m("VELVET SMALL", ic, false, .tube, .cardioid, multi: true,
              "The smooth tube on instruments: warm guitars, pianos and horns, a little more bite",
              [.hp(40), .pk(150, 1, 0.8), .pk(5_000, 1, 1), .pk(9_000, 2, 1), .hs(13_000, -1.5)]),
            m("SHIMMER PENCIL", ic, false, .clean, .cardioid,
              "A bright pencil condenser: cutting hats, overheads and strummed acoustics",
              [.hp(50), .pk(5_000, 1, 1), .pk(10_000, 3.5, 1), .hs(15_000, 1)]),
            m("SMOOTH PENCIL", ic, false, .fetIron, .cardioid,
              "A classic small FET with a transformer: natural, a little warmth, never harsh",
              [.hp(40), .pk(9_000, 1, 1), .hs(15_000, -1)]),
            m("TRUE PENCIL", ic, false, .clean, .cardioid,
              "A very flat small condenser: what the instrument sounds like, nothing added",
              [.pk(12_000, 1, 1)]),
            m("SQUARE FET INSTRUMENT", ic, false, .clean, .cardioid, multi: true,
              "The gold square-head FET on instruments: lean lows and a crisp 12 kHz edge",
              [.ls(120, -1.5), .pk(12_000, 3.5, 1.2)]),
            m("WORKHORSE VINTAGE", ic, false, .dynamic, .cardioid,
              "An old workhorse dynamic: rolled lows, a big 5 kHz bite, darker top",
              [.hp(150, q: 0.7), .pk(2_000, 1, 1), .pk(5_500, 5, 1.2), .hs(10_000, -4), .lp(13_000)]),
            m("WORKHORSE", ic, false, .dynamic, .cardioid,
              "The workhorse dynamic: snare and guitar amp crack, a strong presence peak",
              [.hp(120, q: 0.7), .pk(3_000, 1, 1), .pk(6_000, 5, 1.2), .hs(12_000, -2), .lp(15_000)]),
            m("SMOOTH DYNAMIC", ic, false, .dynamic, .cardioid,
              "The radio dynamic on instruments: smooth guitar cabs and bass",
              [.hp(60), .pk(4_500, 1.5, 0.9), .hs(9_000, -5), .lp(14_000)]),
            m("FLAT DYNAMIC", ic, false, .dynamic, .cardioid,
              "The flat broadcast dynamic on kick, bass or brass: a firmer low end, an even top",
              [.pk(80, 1.5, 0.9), .hs(9_500, -3.5), .lp(15_000)]),
            m("TOM DYNAMIC", ic, false, .dynamic, .cardioid,
              "The classic tom and guitar dynamic: round body and a forward attack",
              [.hp(70), .pk(250, 1, 0.8), .pk(4_500, 4, 0.9), .hs(12_000, -2)]),
            m("EGG KICK", ic, false, .dynamic, .cardioid,
              "The egg-shaped kick dynamic: low thump and a big click at 4 kHz",
              [.pk(100, 4, 1), .pk(600, -3, 0.7), .pk(4_000, 9, 1), .hs(9_000, -6), .lp(12_000)]),
            m("EGG KICK DARK", ic, false, .dynamic, .cardioid,
              "A darker egg kick: more boom, less click",
              [.pk(90, 5, 1), .pk(500, -4, 0.7), .pk(3_000, 5, 1), .hs(8_000, -6)]),
            m("SCOOP KICK", ic, false, .dynamic, .supercardioid,
              "The pre-scooped kick dynamic: deep lows, hollowed mids, sharp beater",
              [.pk(70, 6, 0.8), .pk(450, -8, 0.9), .pk(4_500, 6, 1), .hs(11_000, -3)]),
            m("BOOM KICK", ic, false, .dynamic, .supercardioid,
              "The big-head kick dynamic: weighty lows and a bright attack",
              [.pk(80, 4, 0.8), .pk(1_000, -2, 0.8), .pk(4_000, 6, 1.4), .hs(9_000, -5)]),
            m("STEEL RIBBON", ic, false, .ribbon, .figure8,
              "A modern ribbon for guitar cabs: smooth top, full lows, no fizz",
              [.pk(150, 1, 0.8), .pk(3_000, -1, 1), .hs(8_000, -5), .lp(13_000)]),
            m("CRACK SNARE", ic, false, .dynamic, .cardioid,
              "Built for snare: body at 200 Hz, a hollowed box and a loud crack",
              [.hp(80), .pk(200, 2, 1), .pk(1_000, -1.5, 1), .pk(5_000, 4, 1), .pk(10_000, 2, 1)]),
            m("THUD TOM", ic, false, .dynamic, .cardioid,
              "Built for toms: low thud, cleared mud, clear stick attack",
              [.hp(50), .pk(100, 3, 0.9), .pk(500, -3, 0.8), .pk(4_000, 3, 1), .hs(10_000, -3)]),
            m("SLAM KICK", ic, false, .dynamic, .cardioid,
              "Built for kick: sub weight, a deep scoop and a slap on top",
              [.pk(60, 5, 0.9), .pk(300, -4, 0.8), .pk(2_500, 3, 1), .pk(6_000, 4, 1), .hs(10_000, -3)]),

            // BROADCAST INSTRUMENTS (8)
            m("PENCIL CLASSIC", bi, false, .fetIron, .cardioid,
              "A classic small FET: natural and silky, tidy lows, a little iron warmth",
              [.hp(45), .pk(3_500, 0.8, 1), .pk(9_000, 1.5, 1), .hs(15_000, -1.5)]),
            m("PENCIL HYPER", bi, false, .clean, .supercardioid,
              "A tight small condenser: focused, a lean low end and very quiet off axis",
              [.ls(100, -1.5), .pk(10_000, 1.5, 1)]),
            m("COBALT SMALL", bi, false, .tube, .cardioid,
              "The tube bottle with a small capsule: bright, quick and present",
              [.pk(6_000, 2.5, 1), .hs(12_000, 1)]),
            m("FLAT FACE", bi, false, .dynamic, .supercardioid,
              "A flat-faced dynamic for guitar amps: tight lows and a solid midrange push",
              [.hp(80), .pk(3_000, 3, 1), .hs(9_000, -4), .lp(14_000)]),
            m("SLOT DYNAMIC", bi, false, .dynamic, .hypercardioid,
              "A slotted hypercardioid dynamic: clean lows, crisp presence, good isolation",
              [.hp(60), .pk(4_000, 2.5, 1), .pk(10_000, 2, 1), .hs(12_000, -3)]),
            m("CRYSTAL", bi, false, .crystal, .omni,
              "A vintage crystal mic: honky, narrow and lo-fi, breaks up early",
              [.hp(200, q: 0.7), .pk(1_500, 4, 1), .pk(3_500, 3, 2), .lp(6_000, q: 0.7)]),
            m("MINI PENCIL", bi, false, .clean, .cardioid,
              "A tiny modern condenser: open and bright for its size, light in the lows",
              [.hp(50), .pk(7_000, 2, 1), .hs(13_000, 2)]),
            m("FLAT FACE SILVER", bi, false, .dynamic, .supercardioid,
              "A silver flat-faced amp dynamic: thick and forward for heavy guitars",
              [.hp(90), .pk(4_000, 4, 1), .hs(10_000, -4)]),

            // DRUM PACK (9)
            m("LONG DYNAMIC", dp, false, .dynamic, .supercardioid,
              "A long-body studio dynamic: smooth, detailed, almost condenser-like on toms and snare",
              [.hp(50), .pk(4_000, 2, 1), .pk(9_000, 2, 1), .hs(14_000, -2)]),
            m("SNARE BROADCAST", dp, false, .dynamic, .omni,
              "A modern omni broadcast dynamic on snare: natural ring, crisp top",
              [.hp(100), .pk(4_000, 3, 1), .hs(11_000, -3)]),
            m("BOOM KICK II", dp, false, .dynamic, .supercardioid,
              "Another big-head kick dynamic: more attack, less mud",
              [.pk(90, 4, 0.8), .pk(1_200, -2.5, 0.8), .pk(3_800, 7, 1.5), .hs(9_000, -5)]),
            m("CLIP TOM", dp, false, .dynamic, .cardioid,
              "A clip-on drum dynamic: compact punch for toms and percussion",
              [.hp(70), .pk(200, 2, 0.9), .pk(5_000, 4, 1), .hs(12_000, -3)]),
            m("COBALT TOM", dp, false, .dynamic, .hypercardioid,
              "A blue-grille tom dynamic: low punch and cleared mids",
              [.hp(50), .pk(120, 2, 0.9), .pk(500, -2, 0.8), .pk(5_000, 3, 1), .hs(12_000, -2)]),
            m("COBALT SNARE", dp, false, .dynamic, .hypercardioid,
              "A blue-grille floor tom and snare dynamic: thump and stick",
              [.pk(90, 3, 0.9), .pk(600, -2.5, 0.8), .pk(4_000, 3, 1), .hs(12_000, -2)]),
            m("SNARE STICK", dp, false, .dynamic, .cardioid,
              "A small snare dynamic: a lifted 6 kHz crack, tight body",
              [.hp(70), .pk(200, 1, 0.9), .pk(6_000, 4, 1), .hs(12_000, -3)]),
            m("SCOOP KICK II", dp, false, .dynamic, .supercardioid,
              "The pre-scooped kick again, another unit: slightly less hollow",
              [.pk(75, 6, 0.8), .pk(400, -7, 0.9), .pk(5_000, 5, 1)]),
            m("OVERHEAD PENCIL", dp, false, .clean, .cardioid,
              "A small overhead condenser: clean cymbals and a clear kit picture",
              [.ls(150, -1), .pk(5_000, 1, 1), .pk(10_000, 2.5, 1), .hs(15_000, 1)]),
        ]
    }()

    static var names: [String] { models.map(\.name) }
    static func model(_ i: Int) -> MicModel { models[min(max(i, 0), models.count - 1)] }
    /// The models of one collection, as indices into `models`.
    static func members(_ collection: String) -> [Int] { models.indices.filter { models[$0].collection == collection } }
}
