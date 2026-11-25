// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - The Vintage EQ faces' artwork: where every moving part sits
//
// Resources/VintageEQ holds each face's plate (the stationary art with no knob on it) and every
// moving part as its own picture with a transparent background, cut from the approved renders.
// Coordinates are the plate's own pixels (top-left origin). A turning part rotates about `pivot`
// (inside its own picture); `pictured` is the angle its pointer shows in the picture (degrees
// clockwise from straight up), so the face turns it by (wanted angle − pictured). Shadows stay
// put (the light does not turn with the knob); glows are a lamp's light. The VU dials are drawn
// from the meter's real scale (VU −20 … +3, linear in voltage), the needle is drawn live.
// Generated from the art kit's placement data; the face code is UI/VintageEQFaces.swift.

struct VintageSprite {
    let image: String
    let rect: CGRect
}

struct VintagePart {
    let image: String
    let rect: CGRect
    let pivot: CGPoint
    let pictured: Double
    let states: [String: String]
    let shadow: VintageSprite?
    let glow: VintageSprite?
    /// The pivot on the plate.
    var center: CGPoint { CGPoint(x: rect.minX + pivot.x, y: rect.minY + pivot.y) }
    /// Half the larger side: the knob's radius on the plate.
    var radius: CGFloat { max(rect.width, rect.height) / 2 }
}

struct VintageArt {
    let plate: String
    let size: CGSize
    let parts: [String: VintagePart]
    let meters: [String: CGRect]
    subscript(_ id: String) -> VintagePart {
        guard let p = parts[id] else { preconditionFailure("vintage art part \(id) missing") }
        return p
    }
}

/// A VU dial as drawn in Resources/VintageEQ: the needle's pivot (below the dial, in the dial's
/// own pixels at 1×), the scale's radius and half-span. `angle` is the meter's law.
struct VintageDial {
    let image: String
    let pivot: CGPoint
    let radius: CGFloat
    let span: Double
    /// Needle angle (degrees from straight up) for a needle position in VU volts (1 = 0 VU):
    /// linear in voltage, −span at rest, +span at +3 VU.
    func angle(_ volts: Double) -> Double { -span + 2 * span * volts / 1.4125 }
}

enum VintageArtwork {
    static let tubeMidDial = VintageDial(image: "veq_tube_vu_mid", pivot: CGPoint(x: 123, y: 168), radius: 128, span: 46)
    static let tubeProgramDial = VintageDial(image: "veq_tube_vu_program", pivot: CGPoint(x: 126, y: 171), radius: 130, span: 46)
    static let graphicDial = VintageDial(image: "veq_graphic_vu", pivot: CGPoint(x: 164, y: 224), radius: 162, span: 46)

    static let tube: VintageArt = VintageArt(plate: "veq_tube_plate", size: CGSize(width: 1916, height: 821), parts: [
        "mid_in": VintagePart(image: "veq_tube_mid_in", rect: CGRect(x: 29, y: 121, width: 67, height: 83), pivot: CGPoint(x: 33, y: 41), pictured: 0, states: ["alternate": "veq_tube_mid_in_alternate"], shadow: nil, glow: nil),
        "low_peak_frequency": VintagePart(image: "veq_tube_low_peak_frequency", rect: CGRect(x: 166, y: 97, width: 101, height: 122), pivot: CGPoint(x: 55, y: 68), pictured: -30, states: [:], shadow: VintageSprite(image: "veq_tube_low_peak_frequency_shadow", rect: CGRect(x: 157, y: 90, width: 125, height: 146)), glow: nil),
        "low_peak": VintagePart(image: "veq_tube_low_peak", rect: CGRect(x: 344, y: 79, width: 145, height: 145), pivot: CGPoint(x: 72, y: 72), pictured: 54, states: [:], shadow: VintageSprite(image: "veq_tube_low_peak_shadow", rect: CGRect(x: 335, y: 72, width: 169, height: 169)), glow: nil),
        "dip_frequency": VintagePart(image: "veq_tube_dip_frequency", rect: CGRect(x: 591, y: 88, width: 98, height: 124), pivot: CGPoint(x: 45, y: 69), pictured: 30, states: [:], shadow: VintageSprite(image: "veq_tube_dip_frequency_shadow", rect: CGRect(x: 582, y: 81, width: 122, height: 148)), glow: nil),
        "dip": VintagePart(image: "veq_tube_dip", rect: CGRect(x: 750, y: 80, width: 143, height: 143), pivot: CGPoint(x: 71, y: 71), pictured: -105, states: [:], shadow: VintageSprite(image: "veq_tube_dip_shadow", rect: CGRect(x: 741, y: 73, width: 167, height: 167)), glow: nil),
        "high_peak_frequency": VintagePart(image: "veq_tube_high_peak_frequency", rect: CGRect(x: 971, y: 91, width: 92, height: 125), pivot: CGPoint(x: 50, y: 70), pictured: -15, states: [:], shadow: VintageSprite(image: "veq_tube_high_peak_frequency_shadow", rect: CGRect(x: 962, y: 84, width: 116, height: 149)), glow: nil),
        "high_peak": VintagePart(image: "veq_tube_high_peak", rect: CGRect(x: 1136, y: 79, width: 143, height: 143), pivot: CGPoint(x: 71, y: 71), pictured: -27, states: [:], shadow: VintageSprite(image: "veq_tube_high_peak_shadow", rect: CGRect(x: 1127, y: 72, width: 167, height: 167)), glow: nil),
        "mid_gain": VintagePart(image: "veq_tube_mid_gain", rect: CGRect(x: 1409, y: 80, width: 139, height: 139), pivot: CGPoint(x: 69, y: 69), pictured: 0, states: [:], shadow: VintageSprite(image: "veq_tube_mid_gain_shadow", rect: CGRect(x: 1400, y: 73, width: 163, height: 163)), glow: nil),
        "mid_mains": VintagePart(image: "veq_tube_mid_mains", rect: CGRect(x: 1308, y: 229, width: 72, height: 63), pivot: CGPoint(x: 32, y: 31), pictured: 70, states: [:], shadow: VintageSprite(image: "veq_tube_mid_mains_shadow", rect: CGRect(x: 1299, y: 222, width: 96, height: 87)), glow: nil),
        "mid_power_lamp": VintagePart(image: "veq_tube_mid_power_lamp", rect: CGRect(x: 94, y: 226, width: 69, height: 69), pivot: CGPoint(x: 34, y: 34), pictured: 0, states: ["on": "veq_tube_mid_power_lamp_on", "off": "veq_tube_mid_power_lamp_off"], shadow: nil, glow: VintageSprite(image: "veq_tube_mid_power_lamp_glow", rect: CGRect(x: 25, y: 157, width: 207, height: 207))),
        "program_in": VintagePart(image: "veq_tube_program_in", rect: CGRect(x: 109, y: 627, width: 68, height: 83), pivot: CGPoint(x: 34, y: 41), pictured: 0, states: ["alternate": "veq_tube_program_in_alternate"], shadow: nil, glow: nil),
        "program_power_lamp": VintagePart(image: "veq_tube_program_power_lamp", rect: CGRect(x: 277, y: 638, width: 69, height: 69), pivot: CGPoint(x: 34, y: 34), pictured: 0, states: ["on": "veq_tube_program_power_lamp_on", "off": "veq_tube_program_power_lamp_off"], shadow: nil, glow: VintageSprite(image: "veq_tube_program_power_lamp_glow", rect: CGRect(x: 208, y: 569, width: 207, height: 207))),
        "low_boost": VintagePart(image: "veq_tube_low_boost", rect: CGRect(x: 365, y: 403, width: 149, height: 149), pivot: CGPoint(x: 74, y: 74), pictured: -135, states: [:], shadow: VintageSprite(image: "veq_tube_low_boost_shadow", rect: CGRect(x: 356, y: 396, width: 173, height: 173)), glow: nil),
        "low_attenuation": VintagePart(image: "veq_tube_low_attenuation", rect: CGRect(x: 616, y: 404, width: 147, height: 147), pivot: CGPoint(x: 73, y: 73), pictured: -135, states: [:], shadow: VintageSprite(image: "veq_tube_low_attenuation_shadow", rect: CGRect(x: 607, y: 397, width: 171, height: 171)), glow: nil),
        "high_boost": VintagePart(image: "veq_tube_high_boost", rect: CGRect(x: 876, y: 403, width: 149, height: 149), pivot: CGPoint(x: 74, y: 74), pictured: -54, states: [:], shadow: VintageSprite(image: "veq_tube_high_boost_shadow", rect: CGRect(x: 867, y: 396, width: 173, height: 173)), glow: nil),
        "high_attenuation": VintagePart(image: "veq_tube_high_attenuation", rect: CGRect(x: 1126, y: 403, width: 149, height: 149), pivot: CGPoint(x: 74, y: 74), pictured: -135, states: [:], shadow: VintageSprite(image: "veq_tube_high_attenuation_shadow", rect: CGRect(x: 1117, y: 396, width: 173, height: 173)), glow: nil),
        "attenuation_frequency": VintagePart(image: "veq_tube_attenuation_frequency", rect: CGRect(x: 1366, y: 413, width: 115, height: 107), pivot: CGPoint(x: 51, y: 59), pictured: 62, states: [:], shadow: VintageSprite(image: "veq_tube_attenuation_frequency_shadow", rect: CGRect(x: 1357, y: 406, width: 139, height: 131)), glow: nil),
        "low_frequency": VintagePart(image: "veq_tube_low_frequency", rect: CGRect(x: 479, y: 607, width: 128, height: 120), pivot: CGPoint(x: 71, y: 66), pictured: -62, states: [:], shadow: VintageSprite(image: "veq_tube_low_frequency_shadow", rect: CGRect(x: 470, y: 600, width: 152, height: 144)), glow: nil),
        "bandwidth": VintagePart(image: "veq_tube_bandwidth", rect: CGRect(x: 736, y: 589, width: 149, height: 149), pivot: CGPoint(x: 74, y: 74), pictured: 95, states: [:], shadow: VintageSprite(image: "veq_tube_bandwidth_shadow", rect: CGRect(x: 727, y: 582, width: 173, height: 173)), glow: nil),
        "high_frequency": VintagePart(image: "veq_tube_high_frequency", rect: CGRect(x: 1029, y: 611, width: 141, height: 98), pivot: CGPoint(x: 62, y: 53), pictured: 70, states: [:], shadow: VintageSprite(image: "veq_tube_high_frequency_shadow", rect: CGRect(x: 1020, y: 604, width: 165, height: 122)), glow: nil),
        "program_mains": VintagePart(image: "veq_tube_program_mains", rect: CGRect(x: 1306, y: 633, width: 70, height: 69), pivot: CGPoint(x: 31, y: 37), pictured: 55, states: [:], shadow: VintageSprite(image: "veq_tube_program_mains_shadow", rect: CGRect(x: 1297, y: 626, width: 94, height: 93)), glow: nil),
        "program_gain": VintagePart(image: "veq_tube_program_gain", rect: CGRect(x: 1598, y: 590, width: 147, height: 147), pivot: CGPoint(x: 73, y: 73), pictured: 0, states: [:], shadow: VintageSprite(image: "veq_tube_program_gain_shadow", rect: CGRect(x: 1589, y: 583, width: 171, height: 171)), glow: nil)
    ], meters: [
        "mid_vu": CGRect(x: 1616, y: 91, width: 246, height: 98),
        "program_vu": CGRect(x: 1564, y: 402, width: 252, height: 101)
    ])

    static let graphic: VintageArt = VintageArt(plate: "veq_graphic_plate", size: CGSize(width: 877, height: 1468), parts: [
        "band_16k": VintagePart(image: "veq_graphic_band_16k", rect: CGRect(x: 281, y: 388, width: 65, height: 37), pivot: CGPoint(x: 32, y: 18), pictured: 0, states: [:], shadow: nil, glow: nil),
        "band_8k": VintagePart(image: "veq_graphic_band_8k", rect: CGRect(x: 240, y: 485, width: 65, height: 37), pivot: CGPoint(x: 32, y: 18), pictured: 0, states: [:], shadow: nil, glow: nil),
        "band_4k": VintagePart(image: "veq_graphic_band_4k", rect: CGRect(x: 233, y: 580, width: 65, height: 37), pivot: CGPoint(x: 32, y: 18), pictured: 0, states: [:], shadow: nil, glow: nil),
        "band_2k": VintagePart(image: "veq_graphic_band_2k", rect: CGRect(x: 245, y: 674, width: 65, height: 37), pivot: CGPoint(x: 32, y: 18), pictured: 0, states: [:], shadow: nil, glow: nil),
        "band_1k": VintagePart(image: "veq_graphic_band_1k", rect: CGRect(x: 209, y: 770, width: 65, height: 37), pivot: CGPoint(x: 32, y: 18), pictured: 0, states: [:], shadow: nil, glow: nil),
        "band_500": VintagePart(image: "veq_graphic_band_500", rect: CGRect(x: 248, y: 863, width: 65, height: 37), pivot: CGPoint(x: 32, y: 18), pictured: 0, states: [:], shadow: nil, glow: nil),
        "band_250": VintagePart(image: "veq_graphic_band_250", rect: CGRect(x: 197, y: 956, width: 65, height: 37), pivot: CGPoint(x: 32, y: 18), pictured: 0, states: [:], shadow: nil, glow: nil),
        "band_125": VintagePart(image: "veq_graphic_band_125", rect: CGRect(x: 192, y: 1049, width: 65, height: 37), pivot: CGPoint(x: 32, y: 18), pictured: 0, states: [:], shadow: nil, glow: nil),
        "band_63": VintagePart(image: "veq_graphic_band_63", rect: CGRect(x: 176, y: 1144, width: 65, height: 37), pivot: CGPoint(x: 32, y: 18), pictured: 0, states: [:], shadow: nil, glow: nil),
        "band_31": VintagePart(image: "veq_graphic_band_31", rect: CGRect(x: 131, y: 1238, width: 65, height: 37), pivot: CGPoint(x: 32, y: 18), pictured: 0, states: [:], shadow: nil, glow: nil),
        "polarity": VintagePart(image: "veq_graphic_polarity", rect: CGRect(x: 519, y: 409, width: 87, height: 87), pivot: CGPoint(x: 43, y: 43), pictured: 0, states: ["on": "veq_graphic_polarity_on", "off": "veq_graphic_polarity_off"], shadow: nil, glow: nil),
        "analog": VintagePart(image: "veq_graphic_analog", rect: CGRect(x: 692, y: 388, width: 87, height: 111), pivot: CGPoint(x: 43, y: 55), pictured: 0, states: ["alternate": "veq_graphic_analog_alternate"], shadow: nil, glow: nil),
        "output": VintagePart(image: "veq_graphic_output", rect: CGRect(x: 565, y: 594, width: 159, height: 208), pivot: CGPoint(x: 79, y: 118), pictured: 0, states: [:], shadow: VintageSprite(image: "veq_graphic_output_shadow", rect: CGRect(x: 556, y: 587, width: 183, height: 232)), glow: nil),
        "meter_lamp": VintagePart(image: "veq_graphic_meter_lamp", rect: CGRect(x: 420, y: 134, width: 37, height: 37), pivot: CGPoint(x: 18, y: 18), pictured: 0, states: ["on": "veq_graphic_meter_lamp_on", "off": "veq_graphic_meter_lamp_off"], shadow: nil, glow: VintageSprite(image: "veq_graphic_meter_lamp_glow", rect: CGRect(x: 383, y: 97, width: 111, height: 111))),
        "eq_in": VintagePart(image: "veq_graphic_eq_in", rect: CGRect(x: 165, y: 1324, width: 89, height: 89), pivot: CGPoint(x: 44, y: 44), pictured: 0, states: ["on": "veq_graphic_eq_in_on", "off": "veq_graphic_eq_in_off"], shadow: nil, glow: nil),
        "in_lamp": VintagePart(image: "veq_graphic_in_lamp", rect: CGRect(x: 268, y: 1347, width: 41, height: 41), pivot: CGPoint(x: 20, y: 20), pictured: 0, states: ["on": "veq_graphic_in_lamp_on", "off": "veq_graphic_in_lamp_off"], shadow: nil, glow: VintageSprite(image: "veq_graphic_in_lamp_glow", rect: CGRect(x: 227, y: 1306, width: 123, height: 123)))
    ], meters: [
        "left_vu": CGRect(x: 67, y: 68, width: 324, height: 143),
        "right_vu": CGRect(x: 485, y: 68, width: 328, height: 144)
    ])

    static let console: VintageArt = VintageArt(plate: "veq_console_plate", size: CGSize(width: 785, height: 1455), parts: [
        "line_mic": VintagePart(image: "veq_console_line_mic", rect: CGRect(x: 513, y: 103, width: 71, height: 51), pivot: CGPoint(x: 35, y: 25), pictured: 0, states: ["alternate": "veq_console_line_mic_alternate"], shadow: nil, glow: nil),
        "pad": VintagePart(image: "veq_console_pad", rect: CGRect(x: 516, y: 187, width: 67, height: 47), pivot: CGPoint(x: 33, y: 23), pictured: 0, states: ["alternate": "veq_console_pad_alternate"], shadow: nil, glow: nil),
        "eq_gain": VintagePart(image: "veq_console_eq_gain", rect: CGRect(x: 199, y: 291, width: 141, height: 141), pivot: CGPoint(x: 70, y: 70), pictured: 60, states: [:], shadow: VintageSprite(image: "veq_console_eq_gain_shadow", rect: CGRect(x: 190, y: 284, width: 165, height: 165)), glow: nil),
        "hf": VintagePart(image: "veq_console_hf", rect: CGRect(x: 207, y: 480, width: 125, height: 125), pivot: CGPoint(x: 62, y: 62), pictured: 30, states: [:], shadow: VintageSprite(image: "veq_console_hf_shadow", rect: CGRect(x: 198, y: 473, width: 149, height: 149)), glow: nil),
        "hmf": VintagePart(image: "veq_console_hmf", rect: CGRect(x: 205, y: 653, width: 129, height: 129), pivot: CGPoint(x: 64, y: 64), pictured: 30, states: [:], shadow: VintageSprite(image: "veq_console_hmf_shadow", rect: CGRect(x: 196, y: 646, width: 153, height: 153)), glow: nil),
        "lmf": VintagePart(image: "veq_console_lmf", rect: CGRect(x: 206, y: 825, width: 127, height: 127), pivot: CGPoint(x: 63, y: 63), pictured: 35, states: [:], shadow: VintageSprite(image: "veq_console_lmf_shadow", rect: CGRect(x: 197, y: 818, width: 151, height: 151)), glow: nil),
        "lf": VintagePart(image: "veq_console_lf", rect: CGRect(x: 204, y: 1000, width: 135, height: 135), pivot: CGPoint(x: 67, y: 67), pictured: -148, states: [:], shadow: VintageSprite(image: "veq_console_lf_shadow", rect: CGRect(x: 195, y: 993, width: 159, height: 159)), glow: nil),
        "channel_fader": VintagePart(image: "veq_console_channel_fader", rect: CGRect(x: 506, y: 564, width: 87, height: 129), pivot: CGPoint(x: 43, y: 64), pictured: 0, states: [:], shadow: nil, glow: nil),
        "output": VintagePart(image: "veq_console_output", rect: CGRect(x: 499, y: 1014, width: 103, height: 103), pivot: CGPoint(x: 51, y: 51), pictured: 25, states: [:], shadow: VintageSprite(image: "veq_console_output_shadow", rect: CGRect(x: 490, y: 1007, width: 127, height: 127)), glow: nil),
        "eq": VintagePart(image: "veq_console_eq", rect: CGRect(x: 130, y: 1187, width: 125, height: 65), pivot: CGPoint(x: 62, y: 32), pictured: 0, states: ["on": "veq_console_eq_on", "off": "veq_console_eq_off"], shadow: nil, glow: nil),
        "phase": VintagePart(image: "veq_console_phase", rect: CGRect(x: 262, y: 1189, width: 117, height: 61), pivot: CGPoint(x: 58, y: 30), pictured: 0, states: ["on": "veq_console_phase_on", "off": "veq_console_phase_off"], shadow: nil, glow: nil),
        "power": VintagePart(image: "veq_console_power", rect: CGRect(x: 518, y: 1177, width: 65, height: 49), pivot: CGPoint(x: 32, y: 24), pictured: 0, states: ["alternate": "veq_console_power_alternate"], shadow: nil, glow: nil),
        "power_lamp": VintagePart(image: "veq_console_power_lamp", rect: CGRect(x: 234, y: 1290, width: 45, height: 45), pivot: CGPoint(x: 22, y: 22), pictured: 0, states: ["on": "veq_console_power_lamp_on", "off": "veq_console_power_lamp_off"], shadow: nil, glow: VintageSprite(image: "veq_console_power_lamp_glow", rect: CGRect(x: 189, y: 1245, width: 135, height: 135)))
    ], meters: [:])
}

/// Loads the artwork once (from the bundle root or a VintageEQ folder, whichever the build used).
enum VintageImages {
    @MainActor private static var cache: [String: UIImage] = [:]
    @MainActor static func image(_ name: String) -> UIImage? {
        if let hit = cache[name] { return hit }
        var found = UIImage(named: name)
        if found == nil {
            for bundle in [Bundle.main] + Bundle.allBundles {
                for ext in ["png", "jpg"] {
                    if let url = bundle.url(forResource: name, withExtension: ext) ?? bundle.url(forResource: name, withExtension: ext, subdirectory: "VintageEQ"),
                       let img = UIImage(contentsOfFile: url.path) { found = img; break }
                }
                if found != nil { break }
            }
        }
        if let found { cache[name] = found }
        return found
    }
}
