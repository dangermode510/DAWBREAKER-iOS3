// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from ConsoleE. Renamed types: see Stock/ConsoleE/PORT_NOTES.md.
import Foundation

/// How each knob on the approved faceplate turns. This is presentation only:
/// it never changes a parameter's identifier, range or meaning, so presets,
/// host automation and the DSP keep using the one shared parameter map.
///
/// `anchors` put the pointer exactly on the printed scale of the picture
/// (value -> degrees clockwise from 12 o'clock). Knobs turn continuously, like
/// a real pot: any value is reachable, at the resolution of `resolution(for:)`
/// (1 Hz on every frequency, 0.1 dB on gains). Only the output fader keeps
/// `detents`.
struct KnobScale {
    let anchors: [(value: Float, angle: Double)]
    let logarithmic: Bool
    let detents: [Float]

    init(_ anchors: [(Float, Double)], log: Bool = false, detents: [Float] = []) {
        self.anchors = anchors.map { (value: $0.0, angle: $0.1) }.sorted { $0.value < $1.value }
        logarithmic = log
        self.detents = detents
    }

    /// Pointer angle for any value, including values a host automation lane sends.
    func angle(for value: Float) -> Double {
        guard let first = anchors.first, let last = anchors.last else { return 0 }
        if anchors.count == 1 { return first.angle }
        var lower = 0
        if value <= first.value { lower = 0 }
        else if value >= last.value { lower = anchors.count - 2 }
        else { lower = (anchors.firstIndex { $0.value > value } ?? anchors.count - 1) - 1 }
        let a = anchors[lower], b = anchors[lower + 1]
        // The LPF prints OUT past its highest frequency, not beside its lowest,
        // so a value under the lowest printed one sits on that lowest mark,
        // where the engine plays it.
        if logarithmic, a.value == 0, value > 0, (last.angle - a.angle) * (last.angle - b.angle) < 0 {
            return b.angle
        }
        let t: Double
        if logarithmic && a.value > 0 && b.value > 0 && value > 0 {
            t = Double(log(value / a.value) / log(b.value / a.value))
        } else {
            t = Double((value - a.value) / (b.value - a.value))
        }
        return a.angle + (b.angle - a.angle) * t
    }

    /// The value under a pointer angle: the exact inverse of `angle(for:)`.
    /// Between OUT and a filter's lowest frequency there is no value, so that
    /// stretch of travel lands on whichever end is nearer.
    func value(forAngle angle: Double) -> Float {
        let byAngle = anchors.sorted { $0.angle < $1.angle }
        guard let first = byAngle.first, let last = byAngle.last, byAngle.count > 1 else { return anchors.first?.value ?? 0 }
        // Past the printed ends the scale carries on, as `angle(for:)` does,
        // so Black EQ's ±18 dB sits beyond the printed ±15 marks.
        _ = (first, last)
        var lower = 0
        while lower < byAngle.count - 2 && angle > byAngle[lower + 1].angle { lower += 1 }
        let a = byAngle[lower], b = byAngle[lower + 1]
        let t = Float((angle - a.angle) / (b.angle - a.angle))
        if (a.value == 0 || b.value == 0) && logarithmic {
            return t < 0.5 ? a.value : b.value
        }
        if logarithmic && a.value > 0 && b.value > 0 {
            return a.value * pow(b.value / a.value, t)
        }
        return a.value + (b.value - a.value) * t
    }

    /// The pointer's travel, optionally limited to ±limit (EQ gain ranges).
    func angleRange(limit: Float? = nil) -> ClosedRange<Double> {
        var low = anchors.map(\.angle).min() ?? -135, high = anchors.map(\.angle).max() ?? 135
        if let limit {
            let a = angle(for: -limit), b = angle(for: limit)
            low = min(a, b); high = max(a, b)
        }
        return low...high
    }

    /// The finest change a knob makes: 1 Hz on every frequency knob, 0.1 dB on
    /// gains and thresholds, 1 ms on releases, 0.01 on Q and ratio, 1% on width.
    static func resolution(for parameter: StripParameter) -> Float {
        switch parameter {
        case .hpf, .lpf, .hfFrequency, .hmfFrequency, .lmfFrequency, .lfFrequency: return 1
        case .compRelease, .gateRelease: return 0.001
        case .hmfQ, .lmfQ, .compRatio, .width: return 0.01
        default: return 0.1
        }
    }

    /// Rounds a value to the knob's resolution, keeping it inside the parameter.
    static func quantize(_ value: Float, for parameter: StripParameter) -> Float {
        let step = resolution(for: parameter)
        return parameter.spec.clamp((value / step).rounded() * step)
    }

    static func steps(_ from: Float, _ to: Float, by step: Float) -> [Float] {
        var values: [Float] = []
        var index = 0
        while true {
            let value = from + Float(index) * step
            if value > to + step * 0.01 { break }
            values.append((value * 1000).rounded() / 1000)
            index += 1
        }
        return values
    }

    /// The knob on the iPhone faceplate (`phone`) or the iPad faceplate. Each
    /// picture prints its scales in slightly different places, so each has its
    /// own anchors; the values, ranges and tapers are the same.
    static func scale(for parameter: StripParameter, phone: Bool = false) -> KnobScale {
        if phone, let anchors = phoneAnchors[parameter] {
            return .init(anchors, log: scale(for: parameter).logarithmic)
        }
        switch parameter {
        case .inputTrim:
            return .init([(-20, -137), (-10, -80), (0, 7), (10, 80), (20, 130)])
        case .micGain:
            return .init([(0, -140), (5, -80), (10, -33), (20, 42), (30, 81), (40, 117), (50, 137)])
        case .hpf:
            return .init([(0, -93), (16, -78), (50, -45), (100, 11), (200, 56), (350, 91)], log: true)
        case .lpf:
            // OUT is fully right, past 22 kHz; turning left lowers the cutoff to 3 kHz.
            return .init([(3000, -60), (5000, -26), (8000, 17), (12000, 51), (16000, 75), (22000, 99),
                          (0, 119)], log: true)
        case .compThreshold:
            return .init([(-20, -135), (-10, -80), (0, 6), (10, 83)])
        case .compRatio:
            return .init([(1, -89), (2, -46), (4, 4), (10, 45), (20, 86)], log: true)
        case .compRelease:
            return .init([(0.1, -89), (0.5, -46), (1, 5), (2, 48), (4, 83)], log: true)
        case .gateThreshold:
            return .init([(-30, -120), (-20, -61), (-10, 2), (0, 45), (10, 79)])
        case .gateRange:
            return .init([(0, -79), (10, -40), (20, 4), (30, 46), (40, 80)])
        case .gateRelease:
            return .init([(0.1, -67), (0.2, -33), (0.5, 5), (1, 45), (4, 66)], log: true)
        case .hfGain:
            return .init([(-15, -139), (0, 3), (15, 130)])
        case .hmfGain, .lmfGain:
            return .init([(-15, -141), (0, 4), (15, 130)])
        case .lfGain:
            return .init([(-15, -139), (0, 5), (15, 130)])
        case .hfFrequency:
            return .init([(1500, -49), (2500, -12), (4000, 20), (6000, 53), (10000, 82), (16000, 114)],
                         log: true)
        case .hmfFrequency:
            return .init([(600, -96), (1000, -60), (1500, -23), (2500, 14), (4000, 45), (7000, 82)],
                         log: true)
        case .lmfFrequency:
            return .init([(200, -95), (400, -55), (700, -23), (1000, 9), (1500, 47), (2500, 83)],
                         log: true)
        case .lfFrequency:
            return .init([(30, -104), (60, -49), (100, -8), (200, 49), (450, 86)], log: true)
        case .hmfQ:
            return .init([(0.1, -104), (0.3, -53), (1, 1), (2, 53), (3.5, 102)], log: true)
        case .lmfQ:
            return .init([(0.1, -103), (0.3, -55), (1, 1), (2, 54), (3.5, 102)], log: true)
        case .width:
            // STD (full stereo, +1) is fully left, MONO at the top, REV fully right.
            return .init([(-1, 124), (0, 2), (1, -125)])
        case .outputGain:
            return .init([(-48, 0), (12, 1)],
                         detents: steps(-48, -24, by: 1) + steps(-23.5, 12, by: 0.5))
        default:
            let spec = parameter.spec
            return .init([(spec.minValue, -135), (spec.maxValue, 135)])
        }
    }

    /// Printed label positions on the iPhone faceplate (value -> degrees).
    private static let phoneAnchors: [StripParameter: [(Float, Double)]] = [
        .inputTrim: [(-20, -133), (-10, -79), (0, 7), (10, 82), (20, 127)],
        .micGain: [(0, -130), (10, -42), (20, 4), (30, 51), (40, 90), (50, 126)],
        .hpf: [(0, -110), (16, -95), (50, -62), (100, 8), (200, 64), (350, 107)],
        .lpf: [(3000, -71), (5000, -35), (8000, 7), (12000, 51), (16000, 80), (22000, 105), (0, 125)],
        .compThreshold: [(-20, -78), (0, 4), (10, 80)],
        .compRatio: [(1, -79), (2, -33), (4, 8), (10, 56), (20, 93)],
        .compRelease: [(0.1, -84), (0.5, -42), (1, 3), (2, 46), (4, 83)],
        .gateThreshold: [(-30, -60), (-10, 4), (0, 46), (10, 80)],
        .gateRange: [(0, -75), (10, -38), (20, 3), (30, 45), (40, 79)],
        .gateRelease: [(0.1, -79), (0.5, -36), (1, 1), (2, 44), (4, 79)],
        .hfGain: [(-15, -136), (0, 6), (15, 129)],
        .hfFrequency: [(1500, -44), (2500, -2), (4000, 34), (6000, 66), (10000, 93), (16000, 119)],
        .hmfGain: [(-15, -138), (0, 3), (15, 132)],
        .hmfFrequency: [(600, -91), (1000, -57), (1500, -24), (2500, 9), (4000, 39), (7000, 75)],
        .hmfQ: [(0.1, -110), (0.3, -61), (1, -1), (2, 58), (3.5, 114)],
        .lmfGain: [(-15, -137), (0, 3), (15, 130)],
        .lmfFrequency: [(200, -93), (400, -53), (700, -20), (1000, 8), (1500, 44), (2500, 83)],
        .lmfQ: [(0.1, -111), (0.3, -60), (1, 0), (2, 57), (3.5, 114)],
        .lfGain: [(-15, -136), (0, 4), (15, 130)],
        .lfFrequency: [(30, -92), (60, -41), (100, 1), (200, 43), (450, 90)],
        .width: [(-1, 115), (0, 1), (1, -118)],
    ]

    /// The output fader's printed scale: dB -> faceplate y (points).
    static let faderAnchors: [(Float, Double)] = [(12, 303.5), (6, 358.5), (0, 412), (-6, 466.5),
        (-12, 518.5), (-18, 573), (-24, 626), (-36, 681.5), (-48, 735)]

    static let phoneFaderAnchors: [(Float, Double)] = [(12, 1263), (6, 1303), (0, 1344.5), (-6, 1386.5),
        (-12, 1426.5), (-18, 1465), (-24, 1504.5), (-36, 1541.5), (-48, 1577.5)]

    /// The Platinum iPhone picture's fader scale.
    static let phonePlatinumFaderAnchors: [(Float, Double)] = [(12, 1314.5), (6, 1349.5), (0, 1388),
        (-6, 1426.5), (-12, 1464), (-18, 1495), (-24, 1526), (-36, 1556.5), (-48, 1585.5)]

    static func faderY(for value: Float, phone: Bool = false) -> Double {
        faderY(for: value, anchors: phone ? phoneFaderAnchors : faderAnchors)
    }

    static func faderY(for value: Float, anchors a: [(Float, Double)]) -> Double {
        if value >= a[0].0 { return a[0].1 }
        if value <= a[a.count - 1].0 { return a[a.count - 1].1 }
        for i in 0..<(a.count - 1) where value <= a[i].0 && value >= a[i + 1].0 {
            let t = Double((a[i].0 - value) / (a[i].0 - a[i + 1].0))
            return a[i].1 + (a[i + 1].1 - a[i].1) * t
        }
        return a[2].1
    }

    static func faderValue(forY y: Double, phone: Bool = false) -> Float {
        faderValue(forY: y, anchors: phone ? phoneFaderAnchors : faderAnchors)
    }

    static func faderValue(forY y: Double, anchors a: [(Float, Double)]) -> Float {
        if y <= a[0].1 { return a[0].0 }
        if y >= a[a.count - 1].1 { return a[a.count - 1].0 }
        for i in 0..<(a.count - 1) where y >= a[i].1 && y <= a[i + 1].1 {
            let t = Float((y - a[i].1) / (a[i + 1].1 - a[i].1))
            return a[i].0 + (a[i + 1].0 - a[i].0) * t
        }
        return 0
    }

    /// Output meter: printed dB scale against segment centres (points).
    static let meterLabels: [(y: Double, db: Float)] = [(335.5, 6), (377.5, 0), (424, -6), (466.5, -12),
        (510, -18), (555, -24), (600, -30), (644, -36), (688, -42), (734, -48)]

    static let phoneMeterLabels: [(y: Double, db: Float)] = [(1285.5, 6), (1315, 0), (1347, -6),
        (1376.5, -12), (1406.5, -18), (1435.5, -24), (1464.5, -30), (1493.5, -36), (1522, -42), (1551.5, -48)]

    /// The Platinum iPhone picture's meter scale.
    static let phonePlatinumMeterLabels: [(y: Double, db: Float)] = [(1335, 6), (1361, 0), (1387, -6),
        (1413.5, -12), (1440, -18), (1467, -24), (1494.5, -30), (1521, -36), (1547, -42), (1572.5, -48)]

    static func meterDB(atY y: Double, phone: Bool = false) -> Float {
        meterDB(atY: y, labels: phone ? phoneMeterLabels : meterLabels)
    }

    static func meterDB(atY y: Double, labels a: [(y: Double, db: Float)]) -> Float {
        let i: Int
        if y <= a[0].y { i = 0 } else if y >= a[a.count - 1].y { i = a.count - 2 }
        else { i = (a.firstIndex { $0.y > y } ?? a.count - 1) - 1 }
        let t = Float((y - a[i].y) / (a[i + 1].y - a[i].y))
        return a[i].db + (a[i + 1].db - a[i].db) * t
    }

    /// Gain-reduction LEDs, top to bottom, placed against the printed 3-20 dB scale.
    static let gainReductionSteps: [Float] = [2, 4, 6, 9, 12, 15, 20]
}
