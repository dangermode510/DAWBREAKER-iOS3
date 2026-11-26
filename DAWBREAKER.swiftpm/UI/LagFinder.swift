// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import QuartzCore
import SwiftUI
import UIKit

// MARK: - Lag Finder (Settings › General › Smoothness, off by default)
//
// A small card over the screen that says, once a second, where the time goes while the app runs:
//   • how busy the main thread is (two run-loop observers: awake → asleep), split into the parts
//     the app times itself (display clock, meters, waveforms) and the rest (SwiftUI working out
//     and laying out views, UIKit, touches, timers);
//   • frames a second and frames that came late;
//   • how often each big view redraws (`LagFinder.hit` in its body) and how often the session
//     tells every view to look again;
//   • each thread's CPU from the system (main, audio, render helpers, the rest), the DSP meter,
//     the iPad's heat and Low Power Mode;
//   • a verdict (Model/LagReport.swift › LagReport.verdict).
// Two switches on the card take a suspect out while playing, to see the lag go with it: Meters
// (stop moving every meter) and Playhead (hold the playhead, the LCD and Follow still).
// Off, every probe is one read of a static Bool; nothing is observed and nothing is timed.

final class LagFinder: ObservableObject {
    static let shared = LagFinder()

    /// Main thread only. Read by every probe, so an off probe costs one load.
    private(set) static var on = false
    /// The A/B switches (only honoured while the finder is on).
    private(set) static var metersOff = false
    private(set) static var playheadOff = false

    @Published private(set) var report: LagReport? = nil
    @Published private(set) var metersPaused = false
    @Published private(set) var playheadHeld = false

    private var tally = LagTally()
    private var observers: [CFRunLoopObserver] = []
    private var wokeAt: CFTimeInterval = 0
    private var sampleStart: CFTimeInterval = 0
    private var lastTick: CFTimeInterval = 0
    private var sessionSink: AnyCancellable?
    #if canImport(Darwin)
    private var mainPort: mach_port_t = 0
    #endif

    private init() {}

    /// Turns the finder on or off (Settings, and once at launch from the saved setting).
    func set(_ wantOn: Bool, session: Session?) {
        guard wantOn != LagFinder.on else { return }
        LagFinder.on = wantOn
        if wantOn {
            #if canImport(Darwin)
            mainPort = pthread_mach_thread_np(pthread_self())
            #endif
            tally = LagTally()
            sampleStart = CACurrentMediaTime()
            lastTick = 0
            installObservers()
            sessionSink = session?.objectWillChange.sink { _ in
                if LagFinder.on { LagFinder.shared.tally.sessionPublished() }
            }
        } else {
            for o in observers { CFRunLoopRemoveObserver(CFRunLoopGetMain(), o, .commonModes) }
            observers.removeAll()
            sessionSink = nil
            report = nil
            setMetersPaused(false)
            setPlayheadHeld(false)
        }
    }

    func setMetersPaused(_ v: Bool) { metersPaused = v; LagFinder.metersOff = v && LagFinder.on }
    func setPlayheadHeld(_ v: Bool) { playheadHeld = v; LagFinder.playheadOff = v && LagFinder.on }

    /// Awake → asleep is the main thread's busy time. The first observer to run after a wake and
    /// the last one before sleeping, so everything the run loop does in between is inside.
    private func installObservers() {
        let woke = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.afterWaiting.rawValue, true, CFIndex.min) { _, _ in
            LagFinder.shared.wokeAt = CACurrentMediaTime()
        }
        let sleeps = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { _, _ in
            let f = LagFinder.shared
            guard f.wokeAt > 0 else { return }
            f.tally.busy(CACurrentMediaTime() - f.wokeAt)
            f.wokeAt = 0
        }
        for o in [woke, sleeps].compactMap({ $0 }) {
            CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
            observers.append(o)
        }
        wokeAt = CACurrentMediaTime()
    }

    // MARK: Probes (main thread)

    /// A view's body ran.
    @inline(__always) static func hit(_ v: LagView) {
        if on { shared.tally.redraw(v) }
    }

    /// Times `body` as part `p`.
    @inline(__always) static func time<T>(_ p: LagPart, _ body: () -> T) -> T {
        guard on else { return body() }
        let t0 = CACurrentMediaTime()
        let r = body()
        shared.tally.add(p, seconds: CACurrentMediaTime() - t0)
        return r
    }

    /// Adds time measured elsewhere (the display clock times its own tick).
    static func add(_ p: LagPart, seconds: Double) {
        if on { shared.tally.add(p, seconds: seconds) }
    }

    /// Every display tick (DisplayClock): counts the frame and, once a second, ends the sample.
    func tick(now: CFTimeInterval, frame: Double, screenHz: Double, playing: Bool, dspLoad: Double) {
        guard LagFinder.on else { return }
        if lastTick > 0 { tally.tick(gap: now - lastTick, frame: frame) }
        lastTick = now
        let elapsed = now - sampleStart
        guard elapsed >= 1 else { return }
        // The time awake so far counts in this sample; the rest of this wake goes in the next.
        let t = CACurrentMediaTime()
        if wokeAt > 0 { tally.busy(t - wokeAt); wokeAt = t }
        var s = tally.finish(seconds: elapsed)
        sampleStart = now
        s.screenHz = screenHz
        s.playing = playing
        s.dspLoad = dspLoad
        s.cores = ProcessInfo.processInfo.activeProcessorCount
        s.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: s.thermal = 0
        case .fair: s.thermal = 1
        case .serious: s.thermal = 2
        case .critical: s.thermal = 3
        @unknown default: s.thermal = 0
        }
        s.cpu = readThreads()
        report = LagReport(sample: s)
    }

    /// Each thread's CPU (share of one core), added up per group.
    private func readThreads() -> [Double] {
        var cpu = [Double](repeating: 0, count: LagThreadGroup.allCases.count)
        #if canImport(Darwin)
        var list: thread_act_array_t? = nil
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let threads = list else { return cpu }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: threads)),
                          vm_size_t(Int(count) * MemoryLayout<thread_act_t>.stride))
        }
        for i in 0..<Int(count) {
            let th = threads[i]
            var info = thread_extended_info_data_t()
            var n = mach_msg_type_number_t(MemoryLayout<thread_extended_info_data_t>.size / MemoryLayout<integer_t>.size)
            let kr = withUnsafeMutablePointer(to: &info) { p in
                p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { q in
                    thread_info(th, thread_flavor_t(THREAD_EXTENDED_INFO), q, &n)
                }
            }
            if kr == KERN_SUCCESS {
                let name: String = withUnsafeBytes(of: info.pth_name) { raw in
                    String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
                }
                let share = Double(info.pth_cpu_usage) / Double(TH_USAGE_SCALE)
                let group = LagThreadGroup.of(name: name, isMain: th == mainPort)
                cpu[group.rawValue] += share
            }
            mach_port_deallocate(mach_task_self_, th)
        }
        #endif
        return cpu
    }
}

// MARK: - The card

/// Top right, over everything. Only built while the setting is on.
struct LagFinderLayer: View {
    @ObservedObject private var app = AppSettings.shared
    var body: some View {
        if app.lagFinder { LagFinderCard() }
    }
}

private struct LagFinderCard: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject private var finder = LagFinder.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let r = finder.report {
                Text(header(r)).fontWeight(.bold)
                Text(r.verdict).fontWeight(.semibold).foregroundStyle(Hardware.amberInk)
                    .fixedSize(horizontal: false, vertical: true)
                Text(String(format: "Main thread %.0f %% busy · %.0f fps · %d late · longest %.0f ms",
                            r.mainBusy * 100, r.fps, r.sample.lateTicks, r.sample.longestGap * 1000))
                ForEach(LagPart.allCases, id: \.rawValue) { p in Text(row(p.title, String(format: "%.0f ms/s", r.ms(p)))) }
                Text(row("Drawing views + UI", String(format: "%.0f ms/s", r.viewsMs)))
                Text(redrawLine(r)).fixedSize(horizontal: false, vertical: true)
                Text(cpuLine(r)).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("LAG FINDER · measuring…").fontWeight(.bold)
            }
            HStack(spacing: 8) {
                key(finder.metersPaused ? "Meters: paused" : "Meters: on", lit: finder.metersPaused) {
                    finder.setMetersPaused(!finder.metersPaused)
                }
                key(finder.playheadHeld ? "Playhead: held" : "Playhead: on", lit: finder.playheadHeld) {
                    finder.setPlayheadHeld(!finder.playheadHeld)
                }
            }
            .padding(.top, 4)
        }
        .font(.system(size: 11, design: .monospaced))
        .foregroundStyle(Hardware.textPrimary)
        .frame(width: 380, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Hardware.popover))
        .padding(.top, 60).padding(.trailing, 8)
    }

    private func header(_ r: LagReport) -> String {
        let thermal = ["cool", "warm", "hot", "very hot"][min(3, max(0, r.sample.thermal))]
        return String(format: "LAG FINDER · %@ · %.0f Hz screen · DSP %.0f %% · %@",
                      r.sample.playing ? "playing" : "stopped", r.sample.screenHz, r.sample.dspLoad * 100, thermal)
    }

    private func row(_ title: String, _ value: String) -> String {
        "  " + title.padding(toLength: 22, withPad: " ", startingAt: 0) + value
    }

    private func redrawLine(_ r: LagReport) -> String {
        var parts = LagView.allCases.compactMap { v -> String? in
            let n = r.redraws(v)
            return n >= 0.5 ? String(format: "%@ %.0f", v.title, n) : nil
        }
        parts.append(String(format: "session %.0f", r.sessionPublishes))
        return "Redraws a second: " + parts.joined(separator: " · ")
    }

    private func cpuLine(_ r: LagReport) -> String {
        let groups = LagThreadGroup.allCases.map { String(format: "%@ %.0f", $0.title.lowercased(), r.cpu($0) * 100) }
        return "CPU (100 = one core): " + groups.joined(separator: " · ")
            + String(format: " · total %.0f of %d cores", r.totalCPU * 100, r.sample.cores)
    }

    private func key(_ title: String, lit: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).fontWeight(.semibold)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(lit ? Hardware.amber.opacity(0.35) : Hardware.control))
        }
        .buttonStyle(.plain)
    }
}
