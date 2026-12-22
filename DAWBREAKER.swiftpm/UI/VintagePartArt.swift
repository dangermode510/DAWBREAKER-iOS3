// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Where each vintage face's moving-part pictures sit (plate pixels)
//
// The eight vintage faces (VINTAGE TUBE / GRAPHIC / CONSOLE EQ, OPTO, FET, VCA, RED COMP, BUS COMP)
// draw each knob, selector, collar and fader cap as one picture of the whole moving assembly,
// rendered from the hardware model on true transparency, with a clear margin all round. A turning
// part's picture is centred on its pivot, so turning the picture turns the part about its own
// shaft. A shadow is the part's contact shadow on the plate (it stays put: the light does not
// turn); a part that casts none on its plate has none. Generated with the pictures; Foundation
// only (the Linux checks read it).

struct VintagePartBox {
    let picture: CGRect
    let shadow: CGRect?
}

enum VintagePartArt {
    static let boxes: [String: VintagePartBox] = [
        "vcomp_buscomp_attack": VintagePartBox(picture: CGRect(x: 132, y: 575, width: 109, height: 109), shadow: CGRect(x: 111, y: 569, width: 183, height: 177)),
        "vcomp_buscomp_makeup": VintagePartBox(picture: CGRect(x: 392, y: 383, width: 111, height: 111), shadow: CGRect(x: 373, y: 374, width: 181, height: 176)),
        "vcomp_buscomp_mix": VintagePartBox(picture: CGRect(x: 408, y: 990, width: 111, height: 111), shadow: CGRect(x: 394, y: 961, width: 173, height: 215)),
        "vcomp_buscomp_rate": VintagePartBox(picture: CGRect(x: 118, y: 1196, width: 111, height: 109), shadow: CGRect(x: 100, y: 1170, width: 144, height: 213)),
        "vcomp_buscomp_ratio": VintagePartBox(picture: CGRect(x: 132, y: 774, width: 111, height: 111), shadow: CGRect(x: 109, y: 751, width: 175, height: 207)),
        "vcomp_buscomp_release": VintagePartBox(picture: CGRect(x: 393, y: 575, width: 109, height: 109), shadow: CGRect(x: 375, y: 555, width: 183, height: 194)),
        "vcomp_buscomp_sidechain_filter": VintagePartBox(picture: CGRect(x: 112, y: 990, width: 111, height: 111), shadow: CGRect(x: 90, y: 962, width: 160, height: 216)),
        "vcomp_buscomp_threshold": VintagePartBox(picture: CGRect(x: 136, y: 383, width: 111, height: 111), shadow: CGRect(x: 116, y: 372, width: 178, height: 162)),
        "vcomp_fet_attack": VintagePartBox(picture: CGRect(x: 893, y: 87, width: 91, height: 91), shadow: CGRect(x: 864, y: 80, width: 148, height: 120)),
        "vcomp_fet_input": VintagePartBox(picture: CGRect(x: 177, y: 115, width: 203, height: 203), shadow: CGRect(x: 114, y: 110, width: 332, height: 244)),
        "vcomp_fet_output": VintagePartBox(picture: CGRect(x: 539, y: 115, width: 203, height: 203), shadow: CGRect(x: 458, y: 103, width: 352, height: 261)),
        "vcomp_fet_release": VintagePartBox(picture: CGRect(x: 893, y: 252, width: 91, height: 91), shadow: CGRect(x: 867, y: 246, width: 147, height: 125)),
        "vcomp_opto_emphasis": VintagePartBox(picture: CGRect(x: 242, y: 285, width: 69, height: 69), shadow: CGRect(x: 242, y: 287, width: 75, height: 74)),
        "vcomp_opto_gain": VintagePartBox(picture: CGRect(x: 419, y: 195, width: 145, height: 145), shadow: CGRect(x: 389, y: 199, width: 202, height: 165)),
        "vcomp_opto_meter_selector": VintagePartBox(picture: CGRect(x: 1358, y: 108, width: 64, height: 104), shadow: CGRect(x: 1348, y: 109, width: 96, height: 100)),
        "vcomp_opto_peak_reduction": VintagePartBox(picture: CGRect(x: 1091, y: 197, width: 141, height: 141), shadow: CGRect(x: 1070, y: 192, width: 196, height: 197)),
        "vcomp_redcomp_attack": VintagePartBox(picture: CGRect(x: 294, y: 310, width: 115, height: 115), shadow: CGRect(x: 250, y: 307, width: 205, height: 146)),
        "vcomp_redcomp_dry_wet": VintagePartBox(picture: CGRect(x: 1419, y: 310, width: 117, height: 115), shadow: CGRect(x: 1398, y: 300, width: 191, height: 156)),
        "vcomp_redcomp_input": VintagePartBox(picture: CGRect(x: 77, y: 310, width: 115, height: 115), shadow: CGRect(x: 44, y: 311, width: 190, height: 143)),
        "vcomp_redcomp_makeup_gain": VintagePartBox(picture: CGRect(x: 1419, y: 88, width: 117, height: 117), shadow: CGRect(x: 1396, y: 77, width: 188, height: 151)),
        "vcomp_redcomp_ratio": VintagePartBox(picture: CGRect(x: 261, y: 96, width: 115, height: 113), shadow: CGRect(x: 229, y: 93, width: 184, height: 137)),
        "vcomp_redcomp_release": VintagePartBox(picture: CGRect(x: 519, y: 310, width: 115, height: 115), shadow: CGRect(x: 479, y: 301, width: 195, height: 167)),
        "vcomp_redcomp_threshold": VintagePartBox(picture: CGRect(x: 503, y: 92, width: 113, height: 115), shadow: CGRect(x: 461, y: 85, width: 189, height: 148)),
        "vcomp_vca_compression": VintagePartBox(picture: CGRect(x: 423, y: 174, width: 143, height: 143), shadow: CGRect(x: 367, y: 157, width: 263, height: 214)),
        "vcomp_vca_output_gain": VintagePartBox(picture: CGRect(x: 680, y: 190, width: 117, height: 117), shadow: CGRect(x: 642, y: 173, width: 202, height: 189)),
        "vcomp_vca_threshold": VintagePartBox(picture: CGRect(x: 184, y: 189, width: 117, height: 117), shadow: CGRect(x: 138, y: 180, width: 218, height: 156)),
        "veq_console_channel_fader": VintagePartBox(picture: CGRect(x: 506, y: 563, width: 86, height: 130), shadow: nil),
        "veq_console_eq_gain": VintagePartBox(picture: CGRect(x: 197, y: 289, width: 144, height: 144), shadow: CGRect(x: 189, y: 284, width: 174, height: 162)),
        "veq_console_hf": VintagePartBox(picture: CGRect(x: 205, y: 478, width: 128, height: 128), shadow: CGRect(x: 200, y: 447, width: 149, height: 170)),
        "veq_console_hmf": VintagePartBox(picture: CGRect(x: 212, y: 661, width: 114, height: 112), shadow: CGRect(x: 206, y: 633, width: 133, height: 154)),
        "veq_console_hmf_collar": VintagePartBox(picture: CGRect(x: 185, y: 633, width: 168, height: 168), shadow: nil),
        "veq_console_lf": VintagePartBox(picture: CGRect(x: 202, y: 999, width: 138, height: 136), shadow: CGRect(x: 186, y: 972, width: 173, height: 192)),
        "veq_console_lmf": VintagePartBox(picture: CGRect(x: 212, y: 831, width: 114, height: 114), shadow: CGRect(x: 205, y: 809, width: 134, height: 151)),
        "veq_console_lmf_collar": VintagePartBox(picture: CGRect(x: 186, y: 805, width: 166, height: 166), shadow: nil),
        "veq_console_output": VintagePartBox(picture: CGRect(x: 499, y: 1014, width: 102, height: 102), shadow: CGRect(x: 495, y: 997, width: 116, height: 128)),
        "veq_graphic_band_125": VintagePartBox(picture: CGRect(x: 189, y: 1045, width: 70, height: 44), shadow: nil),
        "veq_graphic_band_16k": VintagePartBox(picture: CGRect(x: 278, y: 384, width: 70, height: 44), shadow: nil),
        "veq_graphic_band_1k": VintagePartBox(picture: CGRect(x: 206, y: 766, width: 70, height: 44), shadow: nil),
        "veq_graphic_band_250": VintagePartBox(picture: CGRect(x: 194, y: 952, width: 70, height: 44), shadow: nil),
        "veq_graphic_band_2k": VintagePartBox(picture: CGRect(x: 242, y: 670, width: 70, height: 44), shadow: nil),
        "veq_graphic_band_31": VintagePartBox(picture: CGRect(x: 128, y: 1234, width: 70, height: 44), shadow: nil),
        "veq_graphic_band_4k": VintagePartBox(picture: CGRect(x: 230, y: 576, width: 70, height: 44), shadow: nil),
        "veq_graphic_band_500": VintagePartBox(picture: CGRect(x: 245, y: 859, width: 70, height: 44), shadow: nil),
        "veq_graphic_band_63": VintagePartBox(picture: CGRect(x: 173, y: 1140, width: 70, height: 44), shadow: nil),
        "veq_graphic_band_8k": VintagePartBox(picture: CGRect(x: 237, y: 481, width: 70, height: 44), shadow: nil),
        "veq_graphic_output": VintagePartBox(picture: CGRect(x: 575, y: 635, width: 138, height: 154), shadow: CGRect(x: 565, y: 601, width: 175, height: 199)),
        "veq_tube_attenuation_frequency": VintagePartBox(picture: CGRect(x: 1368, y: 438, width: 98, height: 68), shadow: CGRect(x: 1378, y: 409, width: 113, height: 97)),
        "veq_tube_bandwidth": VintagePartBox(picture: CGRect(x: 733, y: 586, width: 154, height: 154), shadow: CGRect(x: 721, y: 557, width: 185, height: 206)),
        "veq_tube_dip": VintagePartBox(picture: CGRect(x: 748, y: 78, width: 146, height: 146), shadow: CGRect(x: 742, y: 75, width: 171, height: 162)),
        "veq_tube_dip_frequency": VintagePartBox(picture: CGRect(x: 604, y: 114, width: 64, height: 86), shadow: CGRect(x: 606, y: 115, width: 76, height: 81)),
        "veq_tube_high_attenuation": VintagePartBox(picture: CGRect(x: 1123, y: 400, width: 154, height: 154), shadow: CGRect(x: 1117, y: 364, width: 187, height: 209)),
        "veq_tube_high_boost": VintagePartBox(picture: CGRect(x: 873, y: 400, width: 154, height: 154), shadow: CGRect(x: 865, y: 368, width: 184, height: 206)),
        "veq_tube_high_frequency": VintagePartBox(picture: CGRect(x: 1038, y: 632, width: 106, height: 64), shadow: CGRect(x: 1048, y: 608, width: 117, height: 96)),
        "veq_tube_high_peak": VintagePartBox(picture: CGRect(x: 1135, y: 78, width: 144, height: 144), shadow: CGRect(x: 1130, y: 70, width: 177, height: 165)),
        "veq_tube_high_peak_frequency": VintagePartBox(picture: CGRect(x: 993, y: 115, width: 56, height: 92), shadow: CGRect(x: 988, y: 109, width: 74, height: 99)),
        "veq_tube_low_attenuation": VintagePartBox(picture: CGRect(x: 612, y: 400, width: 154, height: 154), shadow: CGRect(x: 603, y: 372, width: 180, height: 202)),
        "veq_tube_low_boost": VintagePartBox(picture: CGRect(x: 362, y: 400, width: 154, height: 154), shadow: CGRect(x: 351, y: 397, width: 181, height: 180)),
        "veq_tube_low_frequency": VintagePartBox(picture: CGRect(x: 496, y: 635, width: 108, height: 76), shadow: CGRect(x: 482, y: 615, width: 122, height: 111)),
        "veq_tube_low_peak": VintagePartBox(picture: CGRect(x: 341, y: 76, width: 150, height: 150), shadow: CGRect(x: 337, y: 75, width: 164, height: 162)),
        "veq_tube_low_peak_frequency": VintagePartBox(picture: CGRect(x: 187, y: 120, width: 68, height: 90), shadow: CGRect(x: 186, y: 120, width: 69, height: 85)),
        "veq_tube_mid_gain": VintagePartBox(picture: CGRect(x: 1406, y: 77, width: 144, height: 144), shadow: CGRect(x: 1402, y: 54, width: 179, height: 177)),
        "veq_tube_mid_mains": VintagePartBox(picture: CGRect(x: 1303, y: 229, width: 74, height: 62), shadow: CGRect(x: 1309, y: 204, width: 92, height: 96)),
        "veq_tube_program_gain": VintagePartBox(picture: CGRect(x: 1595, y: 587, width: 152, height: 152), shadow: CGRect(x: 1592, y: 562, width: 190, height: 197)),
        "veq_tube_program_mains": VintagePartBox(picture: CGRect(x: 1302, y: 639, width: 70, height: 62), shadow: CGRect(x: 1305, y: 619, width: 89, height: 95)),
    ]
}
