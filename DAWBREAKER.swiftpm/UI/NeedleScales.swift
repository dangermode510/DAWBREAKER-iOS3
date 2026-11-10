// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreGraphics

// MARK: - Printed needle scales
//
// Every face's meter art prints its own scale, and almost none of them follow one law: a VU
// scale's 0 sits anywhere from 60 % to 80 % of the swing, some faces print -24 or -30 at the
// low end, some are evenly spaced in dB, some are 0 … 100 %. So each needle's labelled marks
// were measured off the art (the point where each labelled tick meets the scale arc, in the
// face image's pixels) and turned into the needle angle about the face's pivot that points at
// it. FaceNeedleView interpolates between neighbouring marks, so the needle reads what is
// printed under it.
//
// Units per source (FaceNeedleView.reading): VU sources in VU (0 VU = -18 dBFS sine;
// "0 … 100 %" scales as VU, 100 % = 0 VU, 0 % = -120); gain reduction in dB; OVER's DRIVE in
// its readout dB; output-level needles in dBFS (each face's printed dB maps onto the dBFS range
// its source names, e.g. AUTO PAN / CRUSHER / PROGRAM EQ: printed 0 = -12 dBFS peak).
//
// Keys are "<face image>#<needle index in the layout>". Needles not listed (BLACK 76's OUTPUT
// on its GR-only scale, the BANDPRESS / BRICK GR meters, whose printed scales are already even
// in angle) keep the low … high sweep.

enum NeedleScales {
    static let marks: [String: [(value: Double, degrees: Double)]] = [
        "fxface_fast#0": [(0, -53.5), (4, -41.3), (8, -29.3), (12, -14.3), (16, 2.7), (20, 21.8)],   // danger.fast .gainReduction(maxDB: 20)
        "fxface_glow#0": [(0, -51.6), (4, -38.4), (8, -25.5), (12, -10.6), (16, 5.4), (20, 23.8)],   // danger.glow .gainReduction(maxDB: 20)
        "fxface_glue#0": [(0, -53.6), (4, -41.2), (8, -28.7), (12, -14.4), (16, 1.8), (20, 21.1)],   // danger.glue .gainReduction(maxDB: 20)
        "fxface_n_ambience#0": [(-24, -55.1), (-18, -32.6), (-12, -3.2), (-6, 30.6), (0, 54.6)],   // danger.ambience .outputLevel(minDB: -24, maxDB: 0)
        "fxface_n_autopan#0": [(-32, -42.3), (-22, -20.3), (-12, 0.9), (-2, 21.5), (8, 43.1)],   // danger.autopan .channel(right: false, minDB: -32, maxDB: 8)
        "fxface_n_autopan#1": [(-32, -42.3), (-22, -20.3), (-12, 0.9), (-2, 21.5), (8, 43.1)],   // danger.autopan .channel(right: true, minDB: -32, maxDB: 8)
        "fxface_n_black76#0": [(0, 52.3), (1, 38.1), (3, 18.9), (5, 0), (7, -18.7), (10, -32.7), (20, -51.7)],   // danger.black76 .gainReductionVU
        "fxface_n_britishtube#0": [(-120, -61.2), (-13.98, -40.4), (-7.96, -14), (-4.44, 12.6), (-1.94, 40.7), (0, 61.2)],   // danger.britishlead .vu(top: 0)
        "fxface_n_chorus#0": [(-20, -59.9), (-10, -37.3), (-5, -14.1), (0, 11.6), (5, 37.8), (10, 60.4)],   // danger.chorus .vu(top: 10)
        "fxface_n_chorus1#0": [(-20, -54.4), (-10, -37.3), (-5, -13), (0, 15.6), (3, 42.5)],   // danger.chorus1 .vu(top: 3)
        "fxface_n_converoom#0": [(-30, -59), (-20, -42.1), (-10, -14.2), (-6, 2.9), (-3, 22), (0, 47.7)],   // danger.converoom .outputLevel(minDB: -30, maxDB: 0)
        "fxface_n_crusher#0": [(-32, -63.6), (-22, -46), (-17, -25.1), (-12, -1.2), (-7, 23.7), (-2, 45.4), (8, 63)],   // danger.crusher .outputLevel(minDB: -32, maxDB: 8)
        "fxface_n_digidelay#0": [(-36, -53.4), (-24, -32.4), (-18, -8.4), (-12, 15.8), (-6, 37.9), (0, 54.5)],   // danger.digidelay .outputLevel(minDB: -36, maxDB: 0)
        "fxface_n_digireverb#0": [(-30, -60), (-20, -39), (-10, -10.9), (-6, 14.2), (-3, 36.3), (0, 52.1), (3, 65.5)],   // danger.digireverb .vu(top: 3)
        "fxface_n_digitaldist#0": [(-20, -53.5), (-10, -37.8), (-6, -20.3), (-3, -0.2), (0, 19.1), (3, 36.9), (6, 52.2)],   // danger.digitaldist .vu(top: 6)
        "fxface_n_direct#0": [(-24, -61.9), (-12, -35.5), (-6, -13.8), (-3, 9.2), (0, 31), (3, 48.8), (6, 63.5)],   // danger.direct .vu(top: 6)
        "fxface_n_distortion#0": [(-20, -55), (-10, -38.3), (-7, -24.2), (-5, -9.4), (-3, 7.8), (-1, 23.6), (0, 37.6), (3, 53.8)],   // danger.distortion .vu(top: 3)
        "fxface_n_ensemble#0": [(-120, -68.6), (-13.98, -50.9), (-7.96, -26), (-4.44, 9.2), (-1.94, 42), (0, 65.7)],   // danger.stringensemble .vu(top: 0)
        "fxface_n_eqcomp#0": [(0, 23.7), (1, 13.3), (2, 2.6), (3, -7), (5, -20), (7, -32.1), (10, -42.6), (20, -54.9)],   // danger.eqcomp .gainReductionVU
        "fxface_n_filterc#0": [(-24, -50), (-12, -28.3), (-6, -8), (-3, 11.6), (0, 31.5), (3, 48.5)],   // danger.filterc .vu(top: 3)
        "fxface_n_flexiamp#0": [(-20, -57.2), (-10, -39.5), (-7, -22.2), (-5, -1.6), (-3, 21.5), (0, 42.3), (3, 58.6)],   // danger.flexiamp .vu(top: 3)
        "fxface_n_formant#0": [(-20, -55.5), (-10, -40), (-7, -24.3), (-5, -10.4), (-3, 7.6), (-1, 25.5), (0, 36), (1, 46.6), (3, 59.9)],   // danger.formant .vu(top: 3)
        "fxface_n_gatedreverb#0": [(-60, -56), (-50, -40.4), (-40, -20.3), (-30, 1.5), (-20, 24.2), (-10, 44.8), (0, 59.3)],   // danger.gatedreverb .outputLevel(minDB: -60, maxDB: 0)
        "fxface_n_hallreverb#0": [(-60, -64), (-40, -46.5), (-20, -23.5), (-10, 5.5), (-6, 31), (-3, 50.6), (0, 66.4)],   // danger.hallreverb .outputLevel(minDB: -60, maxDB: 0)
        "fxface_n_inverse#0": [(-24, -59.4), (-12, -42.6), (-6, -27.4), (-3, -9.1), (0, 10.5), (3, 32), (6, 51.5)],   // danger.inverse .vu(top: 6)
        "fxface_n_jazzamp#0": [(-20, -57.2), (-10, -31.4), (-5, -9.6), (0, 11.6), (3, 36.1), (6, 56.2)],   // danger.jazzamp .vu(top: 6)
        "fxface_n_lofi#0": [(-20, -55.4), (-10, -34.9), (-7, -17.9), (-5, 0.6), (-3, 19.7), (0, 42), (3, 61.3)],   // danger.lofi .vu(top: 3)
        "fxface_n_moderntube#0": [(-20, -65.6), (-10, -50.2), (-7, -36.2), (-5, -19.8), (-3, -0.5), (-1, 20), (0, 36.3), (1, 50), (3, 64.8)],   // danger.modernlead .vu(top: 3)
        "fxface_n_multichorus#0": [(-20, -46), (-10, -17.5), (-6, 0.6), (-3, 17.5), (0, 33.6), (3, 54.9)],   // danger.multichorus .vu(top: 3)
        "fxface_n_optotrem#0": [(-20, -49.3), (-10, -28.3), (-6, -10.1), (-3, 8.5), (0, 28), (3, 48.4)],   // danger.optotremolo .vu(top: 3)
        "fxface_n_overscream#0": [(-20, -56.6), (-10, -44), (-7, -30.5), (-5, -16.2), (-3, 0.4), (-1, 17.9), (0, 30.4), (1, 41.7), (3, 55)],   // danger.overscream .vu(top: 3)
        "fxface_n_phonograph#0": [(-20, -67.3), (-10, -49.9), (-7, -34.6), (-5, -15.8), (-3, 6.2), (-1, 30.8), (0, 41.7), (1, 53.7), (3, 67.4)],   // danger.phonograph .vu(top: 3)
        "fxface_n_preamp#0": [(-20, -59.5), (-10, -43.2), (-7, -28), (-5, -10.5), (-3, 8.6), (-1, 27.1), (0, 39), (3, 58.4)],   // danger.preamp .readoutPeakVU(top: 3)
        "fxface_n_programeq#0": [(-32, -52.4), (-22, -35.1), (-17, -17.3), (-12, 0), (-7, 17.5), (-2, 34.8), (8, 51.9)],   // danger.programeq .outputLevel(minDB: -32, maxDB: 8)
        "fxface_n_rotary#0": [(-30, -55.5), (-24, -32.9), (-18, -10.5), (-12, 11.8), (-6, 33.4), (0, 55.7)],   // danger.rotary .outputLevel(minDB: -30, maxDB: 0)
        "fxface_n_satx#0": [(-20, -59.3), (-10, -38.9), (-7, -26.1), (-5, -13.2), (-3, 3.1), (-1, 18.8), (0, 32.4), (1, 45.1), (3, 58.6)],   // danger.satx .vu(top: 3)
        "fxface_n_slicer#0": [(-40, -65.6), (-32, -47.6), (-24, -21.2), (-16, 12), (-8, 40.3), (0, 64.5)],   // danger.slicer .outputLevel(minDB: -40, maxDB: 0)
        "fxface_n_soundimproved#0": [(-20, -56.7), (-10, -38.1), (-5, -17), (0, 7.5), (5, 32.6), (10, 55.1)],   // danger.soundimproved .vu(top: 10)
        "fxface_n_studio#0": [(-20, -69.3), (-10, -54.6), (-7, -41.8), (-5, -27.1), (-3, -6.7), (-1, 16.9), (0, 33.3), (1, 46.2), (2, 58.8), (3, 71)],   // danger.studio .vu(top: 3)
        "fxface_n_svt#0": [(-20, -54.7), (-10, -40.3), (-7, -28.7), (-5, -15.7), (-3, 1.2), (-1, 19.4), (0, 31.7), (1, 43.8), (3, 56.1)],   // danger.svt .vu(top: 3)
        "fxface_n_tapecassette#0": [(-20, -72.4), (-10, -58), (-7, -39.4), (-5, -15), (-3, 16), (-1, 44), (0, 57.1), (3, 71.5)],   // danger.tapecassette .vu(top: 3)
        "fxface_n_tapeecho#0": [(-24, -45.5), (-12, -20.9), (-6, 3.4), (0, 25.3), (6, 49)],   // danger.tapeechounit .vu(top: 6)
        "fxface_over#0": [(-20, -60.3), (-10, -47.2), (-7, -35.7), (-5, -24.5), (-3, -9.5), (0, 8.8), (3, 31)],   // danger.over .readoutVU
        "fxface_p_buscomp#0": [(0, 56.6), (1, 43.2), (3, 24), (5, 1.7), (7, -17.1), (10, -34.8), (20, -54.9)],   // danger.glue .gainReductionVU
        "fxface_p_white2a#0": [(-20, -54.4), (-10, -40.5), (-7, -29.4), (-5, -16.4), (-3, -2.9), (-2, 8), (-1, 18.4), (0, 28.8), (1, 37.9), (2, 47.5), (3, 56.7)],   // danger.glow .gainReductionOnVU(top: 3)
        "fxface_p_white2a#1": [(-20, -54.4), (-10, -40.5), (-7, -29.4), (-5, -16.4), (-3, -2.9), (-2, 8), (-1, 18.4), (0, 28.8), (1, 37.9), (2, 47.5), (3, 56.7)],   // danger.glow .vu(top: 3)
        "fxface_press#0": [(0, 16.4), (1, 4), (2, -5.2), (3, -15.3), (5, -28.8), (7, -39.1), (10, -48.3), (20, -59)],   // danger.press .gainReductionVU
    ]

    /// The layout's needles with their measured scales attached.
    static func calibrated(_ needles: [FaceNeedle], face: String) -> [FaceNeedle] {
        needles.enumerated().map { i, n in
            guard n.marks.isEmpty, let m = marks["\(face)#\(i)"] else { return n }
            var c = n
            c.marks = m
            return c
        }
    }
}
