// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - J37 Tape: the one parameter map
//
// The J37 Tape machine (Danger Audio's tape app, its engine built into DAWBREAKER for the
// Projects deck: Engine/J37TapeDSP.swift). Addresses, keys, ranges, defaults and value names are
// the app's own table, unchanged, so a value means the same thing in both. Foundation only (the
// Linux check compiles it: tools/j37deck/check.sh).

enum J37Unit { case generic, decibels, percent, hertz, milliseconds, boolean, indexed }

struct J37Param {
    let address: Int
    let key: String
    let name: String
    let minValue: Float
    let maxValue: Float
    let defaultValue: Float
    let unit: J37Unit
    /// Names of an indexed parameter's values, in index order; nil for continuous ones.
    let valueNames: [String]?
}

/// Addresses (never renumbered).
enum J37P {
    static let input = 0, drive = 1, driveCompensation = 2, saturation = 3, bias = 4, tapeSpeed = 5
    static let formula = 6, tracks = 7, tapeColor = 8, modernMode = 9, stereoOffset = 10
    static let wowRate = 11, wowDepth = 12, wowSync = 13, flutterRate = 14, flutterDepth = 15, flutterSync = 16
    static let noiseLevel = 17, noiseOn = 18, transport = 19, tapeStopTime = 20, tapeStopSync = 21, tapeStopDivision = 22
    static let preEQLow = 23, preEQHigh = 24, postEQLow = 25, postEQHigh = 26
    static let delayOn = 27, delayMode = 28, delayTimeL = 29, delayTimeR = 30, delayLink = 31, delaySync = 32
    static let delayFeedback = 33, delayLevel = 34, delayHighPass = 35, delayLowPass = 36, delayModDepth = 37, delayModRate = 38
    static let output = 39, mix = 40, oversampling = 41, vuCalibration = 42, meterMode = 43, thdRange = 44
    static let delayRouting = 45, delayDivisionL = 46, delayDivisionR = 47, recordArm = 48, levelLink = 49
    static let wowDivision = 50, flutterDivision = 51
    static let count = 52
}

/// Index values of the switches.
enum J37Switch {
    static let speed7_5 = 0, speed15 = 1, speed30 = 2
    static let formulaHot = 0, formulaWarm = 1, formulaClean = 2
    static let tracks2 = 0, tracks2Plus3 = 1, tracks3 = 2
    static let delaySlap = 0, delayPingPong = 1, delayLoop = 2, delayFeedback = 3
    static let routingInsert = 0, routingSendReturn = 1
    static let oversamplingOff = 0, oversampling2x = 1, oversampling4x = 2
}

enum J37Params {
    private static let notes = ["1/64T", "1/64", "1/32T", "1/32", "1/16T", "1/16", "1/8T", "1/8", "1/4T", "1/4", "1/2T", "1/2", "1/1"]

    /// The table, ordered by address (all[i].address == i).
    static let all: [J37Param] = [
        J37Param(address: 0, key: "input", name: "Input", minValue: -18, maxValue: 18, defaultValue: -9, unit: .decibels, valueNames: nil),
        J37Param(address: 1, key: "drive", name: "Drive", minValue: -12, maxValue: 18, defaultValue: 0, unit: .decibels, valueNames: nil),
        J37Param(address: 2, key: "driveCompensation", name: "Drive Compensation", minValue: 0, maxValue: 1, defaultValue: 1, unit: .boolean, valueNames: nil),
        J37Param(address: 3, key: "saturation", name: "Saturation", minValue: 0, maxValue: 30, defaultValue: 0, unit: .generic, valueNames: nil),
        J37Param(address: 4, key: "bias", name: "Bias", minValue: 0, maxValue: 2, defaultValue: 0, unit: .indexed, valueNames: ["NOM", "+3 dB", "+5 dB"]),
        J37Param(address: 5, key: "tapeSpeed", name: "Tape Speed", minValue: 0, maxValue: 2, defaultValue: 1, unit: .indexed, valueNames: ["7.5 ips", "15 ips", "30 ips"]),
        J37Param(address: 6, key: "formula", name: "Tape Formula", minValue: 0, maxValue: 2, defaultValue: 2, unit: .indexed, valueNames: ["Hot", "Warm", "Clean"]),
        J37Param(address: 7, key: "tracks", name: "Modeled Tracks", minValue: 0, maxValue: 2, defaultValue: 1, unit: .indexed, valueNames: ["Track 2", "Track 2 + 3", "Track 3"]),
        J37Param(address: 8, key: "tapeColor", name: "Color", minValue: 0, maxValue: 3, defaultValue: 0, unit: .indexed, valueNames: ["Color 1", "Color 2", "Color 3", "Color 4"]),
        J37Param(address: 9, key: "modernMode", name: "Modern Mode", minValue: 0, maxValue: 1, defaultValue: 0, unit: .boolean, valueNames: nil),
        J37Param(address: 10, key: "stereoOffset", name: "ST Offset", minValue: 0, maxValue: 100, defaultValue: 0, unit: .percent, valueNames: nil),
        J37Param(address: 11, key: "wowRate", name: "Wow Rate", minValue: -50, maxValue: 50, defaultValue: 0, unit: .generic, valueNames: nil),
        J37Param(address: 12, key: "wowDepth", name: "Wow Depth", minValue: 0, maxValue: 100, defaultValue: 8, unit: .percent, valueNames: nil),
        J37Param(address: 13, key: "wowSync", name: "Wow Sync", minValue: 0, maxValue: 1, defaultValue: 0, unit: .boolean, valueNames: nil),
        J37Param(address: 14, key: "flutterRate", name: "Flutter Rate", minValue: -50, maxValue: 50, defaultValue: 0, unit: .generic, valueNames: nil),
        J37Param(address: 15, key: "flutterDepth", name: "Flutter Depth", minValue: 0, maxValue: 100, defaultValue: 10, unit: .percent, valueNames: nil),
        J37Param(address: 16, key: "flutterSync", name: "Flutter Sync", minValue: 0, maxValue: 1, defaultValue: 0, unit: .boolean, valueNames: nil),
        J37Param(address: 17, key: "noiseLevel", name: "Noise Level", minValue: -24, maxValue: 24, defaultValue: 0, unit: .decibels, valueNames: nil),
        J37Param(address: 18, key: "noiseOn", name: "Noise", minValue: 0, maxValue: 1, defaultValue: 0, unit: .boolean, valueNames: nil),
        J37Param(address: 19, key: "transport", name: "Transport", minValue: 0, maxValue: 3, defaultValue: 1, unit: .indexed, valueNames: ["Stop", "Play", "Rewind", "Fast Fwd"]),
        J37Param(address: 20, key: "tapeStopTime", name: "Tape Stop Time", minValue: 50, maxValue: 5000, defaultValue: 800, unit: .milliseconds, valueNames: nil),
        J37Param(address: 21, key: "tapeStopSync", name: "Tape Stop Sync", minValue: 0, maxValue: 1, defaultValue: 0, unit: .boolean, valueNames: nil),
        J37Param(address: 22, key: "tapeStopDivision", name: "Tape Stop Length", minValue: 0, maxValue: 6, defaultValue: 2, unit: .indexed, valueNames: ["1/16", "1/8", "1/4", "1/2", "1 bar", "2 bars", "4 bars"]),
        J37Param(address: 23, key: "preEQLow", name: "Pre EQ Low", minValue: -12, maxValue: 12, defaultValue: 0, unit: .decibels, valueNames: nil),
        J37Param(address: 24, key: "preEQHigh", name: "Pre EQ High", minValue: -12, maxValue: 12, defaultValue: 0, unit: .decibels, valueNames: nil),
        J37Param(address: 25, key: "postEQLow", name: "Post EQ Low", minValue: -12, maxValue: 12, defaultValue: 0, unit: .decibels, valueNames: nil),
        J37Param(address: 26, key: "postEQHigh", name: "Post EQ High", minValue: -12, maxValue: 12, defaultValue: 0, unit: .decibels, valueNames: nil),
        J37Param(address: 27, key: "delayOn", name: "Delay", minValue: 0, maxValue: 1, defaultValue: 0, unit: .boolean, valueNames: nil),
        J37Param(address: 28, key: "delayMode", name: "Delay Mode", minValue: 0, maxValue: 3, defaultValue: 0, unit: .indexed, valueNames: ["Slap", "Ping Pong", "Loop", "Feedback"]),
        J37Param(address: 29, key: "delayTimeL", name: "Delay Time L", minValue: 1, maxValue: 2000, defaultValue: 184, unit: .milliseconds, valueNames: nil),
        J37Param(address: 30, key: "delayTimeR", name: "Delay Time R", minValue: 1, maxValue: 2000, defaultValue: 184, unit: .milliseconds, valueNames: nil),
        J37Param(address: 31, key: "delayLink", name: "Delay Link", minValue: 0, maxValue: 1, defaultValue: 1, unit: .boolean, valueNames: nil),
        J37Param(address: 32, key: "delaySync", name: "Delay Sync", minValue: 0, maxValue: 1, defaultValue: 0, unit: .boolean, valueNames: nil),
        J37Param(address: 33, key: "delayFeedback", name: "Delay Feedback", minValue: 0, maxValue: 100, defaultValue: 30, unit: .percent, valueNames: nil),
        J37Param(address: 34, key: "delayLevel", name: "Delay Level", minValue: -60, maxValue: 0, defaultValue: -60, unit: .decibels, valueNames: nil),
        J37Param(address: 35, key: "delayHighPass", name: "Delay High Pass", minValue: 16, maxValue: 21357, defaultValue: 16, unit: .hertz, valueNames: nil),
        J37Param(address: 36, key: "delayLowPass", name: "Delay Low Pass", minValue: 16, maxValue: 21357, defaultValue: 21357, unit: .hertz, valueNames: nil),
        J37Param(address: 37, key: "delayModDepth", name: "Delay Mod Depth", minValue: 0, maxValue: 100, defaultValue: 0, unit: .percent, valueNames: nil),
        J37Param(address: 38, key: "delayModRate", name: "Delay Mod Rate", minValue: 0.05, maxValue: 5, defaultValue: 0.3, unit: .hertz, valueNames: nil),
        J37Param(address: 39, key: "output", name: "Output", minValue: -18, maxValue: 18, defaultValue: 9, unit: .decibels, valueNames: nil),
        J37Param(address: 40, key: "mix", name: "Mix", minValue: 0, maxValue: 100, defaultValue: 100, unit: .percent, valueNames: nil),
        J37Param(address: 41, key: "oversampling", name: "Oversampling", minValue: 0, maxValue: 2, defaultValue: 1, unit: .indexed, valueNames: ["Off", "2x", "4x"]),
        J37Param(address: 42, key: "vuCalibration", name: "VU Calibration", minValue: -24, maxValue: -8, defaultValue: -18, unit: .decibels, valueNames: nil),
        J37Param(address: 43, key: "meterMode", name: "Meter Mode", minValue: 0, maxValue: 1, defaultValue: 0, unit: .indexed, valueNames: ["Level", "THD"]),
        J37Param(address: 44, key: "thdRange", name: "THD Range", minValue: 0, maxValue: 2, defaultValue: 1, unit: .indexed, valueNames: ["1 %", "3 %", "10 %"]),
        J37Param(address: 45, key: "delayRouting", name: "Delay Routing", minValue: 0, maxValue: 1, defaultValue: 0, unit: .indexed, valueNames: ["Insert", "Send/Return"]),
        J37Param(address: 46, key: "delayDivisionL", name: "Delay Note L", minValue: 0, maxValue: 12, defaultValue: 7, unit: .indexed, valueNames: notes),
        J37Param(address: 47, key: "delayDivisionR", name: "Delay Note R", minValue: 0, maxValue: 12, defaultValue: 7, unit: .indexed, valueNames: notes),
        J37Param(address: 48, key: "recordArm", name: "Record", minValue: 0, maxValue: 1, defaultValue: 1, unit: .boolean, valueNames: nil),
        J37Param(address: 49, key: "levelLink", name: "Level Link", minValue: 0, maxValue: 1, defaultValue: 1, unit: .boolean, valueNames: nil),
        J37Param(address: 50, key: "wowDivision", name: "Wow Note", minValue: 0, maxValue: 6, defaultValue: 4, unit: .indexed, valueNames: ["1/16", "1/8", "1/4", "1/2", "1 bar", "2 bars", "4 bars"]),
        J37Param(address: 51, key: "flutterDivision", name: "Flutter Note", minValue: 0, maxValue: 6, defaultValue: 4, unit: .indexed, valueNames: ["1/64", "1/32T", "1/32", "1/16T", "1/16", "1/8T", "1/8"]),
    ]

    static let defaults: [Float] = all.map(\.defaultValue)

    /// Address of a key, nil for an unknown one.
    static let addressByKey: [String: Int] = Dictionary(uniqueKeysWithValues: all.map { ($0.key, $0.address) })

    /// Clamps a value into the parameter's range, rounding switches; a NaN or infinity is the default.
    static func clamp(_ address: Int, _ value: Float) -> Float {
        guard address >= 0, address < J37P.count else { return value }
        let p = all[address]
        guard value.isFinite else { return p.defaultValue }
        var v = min(max(value, p.minValue), p.maxValue)
        if p.unit == .indexed || p.unit == .boolean { v = v.rounded() }
        return v
    }
}
