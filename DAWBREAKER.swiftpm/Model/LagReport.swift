// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Lag Finder: what the app spends each second on (Settings › General › Smoothness)
//
// The rules and the arithmetic, kept free of UIKit so a Linux check can prove them
// (tools/lagfinder/check.sh). UI/LagFinder.swift does the measuring on the iPad: it times the
// main thread's work through run-loop observers, times the parts the app owns (the display
// clock, the meters, the waveforms), counts how often the big views redraw and how often the
// session tells every view to look again, and reads each thread's CPU from the system. Once a
// second it hands one `LagSample` to `LagReport`, which the readout shows with a plain verdict.
//
// What it cannot see: the graphics work iPadOS does for the app in its own process (compositing
// the glass, shadows and layers). When the main thread keeps up and the screen still stutters,
// that is where the time goes; the verdict says so and names the comparison to make.

/// Main-thread work the Lag Finder times on its own.
enum LagPart: Int, CaseIterable {
    /// The display clock's tick: telemetry copy, the song position and transport boxes.
    case clock
    /// Meter ballistics and the meter layers they move (inside the tick).
    case meters
    /// Audio waveforms drawn (Tracks area clips, the audio editor).
    case waveforms
    /// Collecting exact live plug-in state for save/autosave (not audio DSP).
    case pluginState

    var title: String {
        switch self {
        case .clock: return "Display clock"
        case .meters: return "Meters"
        case .waveforms: return "Waveforms"
        case .pluginState: return "Plug-in state (save)"
        }
    }
}

/// The views whose redraws are counted (one count per body run).
enum LagView: Int, CaseIterable {
    case shell, topBar, tracksArea, trackLane, trackHeader, clip, playhead, lcd, mixer, mixerStrip, pianoRoll

    var title: String {
        switch self {
        case .shell: return "Whole screen"
        case .topBar: return "Top bar"
        case .tracksArea: return "Tracks area"
        case .trackLane: return "Track lanes"
        case .trackHeader: return "Track headers"
        case .clip: return "Clips"
        case .playhead: return "Playhead"
        case .lcd: return "LCD position"
        case .mixer: return "Mixer"
        case .mixerStrip: return "Mixer strips"
        case .pianoRoll: return "Piano roll"
        }
    }

    /// Redraws a second that are expected while playing: the playhead and the LCD follow the song
    /// at the screen's rate on purpose. Everything else should be near zero while nothing is edited.
    var followsPlayback: Bool { self == .playhead || self == .lcd }
}

/// Where a thread's CPU time is counted.
enum LagThreadGroup: Int, CaseIterable {
    case main, audio, helpers, other

    var title: String {
        switch self {
        case .main: return "Main thread (screen)"
        case .audio: return "Audio thread"
        case .helpers: return "Render helpers"
        case .other: return "Other threads"
        }
    }

    /// Sorts a thread by its name (`isMain` from the thread's own identity, never its name).
    static func of(name: String, isMain: Bool) -> LagThreadGroup {
        if isMain { return .main }
        let n = name.lowercased()
        if n.hasPrefix("dawbreaker render") || n.hasPrefix("dawbreaker ahead") { return .helpers }
        if n.contains("ioproc") || n.contains("iothread") || n.contains("remoteio") || n.contains("audio") { return .audio }
        return .other
    }
}

/// One second (or so) of measurements, as collected on the main thread.
struct LagSample: Equatable {
    var seconds: Double = 0
    /// Main thread awake (not waiting for an event), in seconds.
    var busy: Double = 0
    /// Seconds spent in each LagPart (index = rawValue).
    var parts = [Double](repeating: 0, count: LagPart.allCases.count)
    /// Body runs per LagView.
    var redraws = [Int](repeating: 0, count: LagView.allCases.count)
    /// The session told every view to look again.
    var sessionPublishes = 0
    /// Display ticks seen, the screen's rate, and ticks that came late (a frame missed).
    var ticks = 0
    var screenHz = 60.0
    var lateTicks = 0
    var longestGap = 0.0
    /// CPU per thread group as a share of one core (1.0 = one whole core), and the cores.
    var cpu = [Double](repeating: 0, count: LagThreadGroup.allCases.count)
    var cores = 1
    /// 0 nominal, 1 fair, 2 serious, 3 critical (ProcessInfo.ThermalState).
    var thermal = 0
    var lowPower = false
    var playing = false
    /// The audio thread's share of each buffer (the DSP meter).
    var dspLoad = 0.0
}

/// A finished sample, read out: the numbers per second and what most likely causes lag.
struct LagReport: Equatable {
    let sample: LagSample

    /// Share of the second the main thread was busy (0…1).
    var mainBusy: Double { sample.seconds > 0 ? min(1, sample.busy / sample.seconds) : 0 }
    /// Frames shown a second (ticks that arrived).
    var fps: Double { sample.seconds > 0 ? Double(sample.ticks) / sample.seconds : 0 }
    /// Milliseconds a second spent in a part.
    func ms(_ p: LagPart) -> Double { perSecond(sample.parts[p.rawValue]) * 1000 }
    /// Redraws a second of a view.
    func redraws(_ v: LagView) -> Double { perSecond(Double(sample.redraws[v.rawValue])) }
    var sessionPublishes: Double { perSecond(Double(sample.sessionPublishes)) }
    /// Main-thread milliseconds a second not in a timed part: SwiftUI working out and laying out
    /// views, UIKit, touches and the pointer, timers.
    var viewsMs: Double { max(0, perSecond(sample.busy) * 1000 - LagPart.allCases.reduce(0) { $0 + ms($1) }) }
    /// The whole app's CPU, as a share of one core.
    var totalCPU: Double { sample.cpu.reduce(0, +) }

    private func perSecond(_ v: Double) -> Double { sample.seconds > 0 ? v / sample.seconds : 0 }

    /// The views redrawing more than they should, worst first ((view, per second)). The playhead
    /// and LCD are left out while playing: they follow the song on purpose.
    var redrawOffenders: [(LagView, Double)] {
        LagView.allCases
            .filter { !(sample.playing && $0.followsPlayback) && $0 != .shell }
            .map { ($0, redraws($0)) }
            .filter { $0.1 >= LagReport.redrawLimit }
            .sorted { $0.1 > $1.1 }
    }

    /// A view redrawing this often a second while nothing is edited is a cost worth naming.
    static let redrawLimit = 5.0
    /// The main thread is short of time above this share (a frame needs time left for drawing).
    static let busyLimit = 0.6

    /// One line, plainest cause first.
    var verdict: String {
        let s = sample
        if s.thermal >= 2 {
            return "The iPad is \(s.thermal >= 3 ? "very hot" : "hot"): iPadOS slows the processor and graphics down. Let it cool, then measure again."
        }
        let cores = Double(max(1, s.cores))
        if totalCPU > cores * 0.85 {
            return String(format: "Every core is full (%.0f %% of %d cores): %@ uses the most.", totalCPU / cores * 100, s.cores,
                          heaviestGroup.title.lowercased())
        }
        if mainBusy >= LagReport.busyLimit {
            let parts = LagPart.allCases.map { ($0.title, ms($0)) } + [("Drawing views", viewsMs)]
            let top = parts.max { $0.1 < $1.1 }!
            var line = String(format: "Main thread busy %.0f %% of the time. Most of it: %@ (%.0f ms a second)", mainBusy * 100, top.0, top.1)
            if top.0 == "Drawing views" {
                if let worst = redrawOffenders.first {
                    line += String(format: "; %@ redraw %.0f times a second", worst.0.title.lowercased(), worst.1)
                } else if sessionPublishes >= LagReport.redrawLimit {
                    line += String(format: "; the whole screen is told to look again %.0f times a second", sessionPublishes)
                }
            }
            return line + "."
        }
        if s.lowPower { return "Low Power Mode is on: iPadOS holds the screen at a lower rate. Turn it off and measure again." }
        let missed = s.ticks + s.lateTicks > 0 ? Double(s.lateTicks) / Double(s.ticks + s.lateTicks) : 0
        if missed > 0.05 {
            return String(format: "Main thread has time (%.0f %% busy) but %.0f %% of frames came late: something holds it in bursts (longest %.0f ms).",
                          mainBusy * 100, missed * 100, s.longestGap * 1000)
        }
        return String(format: "Main thread keeps up (%.0f %% busy, %.0f frames a second). If the screen still stutters, the graphics are behind: switch Theme to Precision Dark and compare.",
                      mainBusy * 100, fps)
    }

    /// The thread group using the most CPU.
    var heaviestGroup: LagThreadGroup {
        LagThreadGroup.allCases.max { cpu($0) < cpu($1) } ?? .main
    }
    /// A thread group's CPU, as a share of one core.
    func cpu(_ g: LagThreadGroup) -> Double { sample.cpu[g.rawValue] }
}

/// Collects one sample at a time on the main thread (no locks: main thread only).
struct LagTally {
    private(set) var current = LagSample()

    mutating func add(_ p: LagPart, seconds: Double) { current.parts[p.rawValue] += seconds }
    mutating func busy(_ seconds: Double) { current.busy += max(0, seconds) }
    mutating func redraw(_ v: LagView) { current.redraws[v.rawValue] += 1 }
    mutating func sessionPublished() { current.sessionPublishes += 1 }

    /// A display tick: `gap` since the last one, `frame` the screen's frame time now.
    mutating func tick(gap: Double, frame: Double) {
        current.ticks += 1
        if gap > frame * 1.8 { current.lateTicks += Int((gap / frame).rounded()) - 1 }
        current.longestGap = max(current.longestGap, gap)
    }

    /// Ends the sample `seconds` long and starts the next one.
    mutating func finish(seconds: Double) -> LagSample {
        var s = current
        s.seconds = seconds
        current = LagSample()
        return s
    }
}
