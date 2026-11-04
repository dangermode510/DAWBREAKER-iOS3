// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation
import QuartzCore
import SwiftUI
import UIKit

// MARK: - The one display scheduler
//
// One CADisplayLink for the whole app. Each tick it copies the engine's telemetry out
// (one short lock), applies meter ballistics with real elapsed time, and updates one small
// `ChannelMeter` per channel and one `ModuleMeter` per module. A strip's meter view watches
// only its own `ChannelMeter`, so a tick redraws meters and nothing else.
//
// 60 Hz when the UI keeps up, 30 Hz when it does not (measured by late ticks, counted as
// render drops, separately from audio underruns). It stops ticking when nothing is audible
// and no window wants it, and the engine keeps running regardless.

final class DisplayClock: ObservableObject {
    @Published private(set) var transport = TransportTelemetry()
    @Published private(set) var health = EngineHealth()
    @Published private(set) var renderDrops = 0
    @Published private(set) var reducedRate = false

    private let engine: AudioEngine
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var lateTicks = 0
    private var channelMeters: [UUID: ChannelMeter] = [:]
    private var moduleMeters: [UUID: ModuleMeter] = [:]
    /// The PROJECTS deck's tape: its counter and VU needles advance on this clock's tick.
    weak var tapeDeck: TapeDeck?
    private var healthCountdown = 0
    private var idleTicks = 0
    private var idling = false
    private var observers: [NSObjectProtocol] = []
    private(set) var isTicking = false
    /// Watchdog: when the audio device last published, and when we last tried to restart it.
    private var lastFresh: CFTimeInterval = 0
    private var lastRestartAttempt: CFTimeInterval = 0

    var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    init(engine: AudioEngine) {
        self.engine = engine
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.stop()   // the screen is gone; audio continues on its own
        })
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.engine.ensureRunning()     // another app may have taken the audio while we were away
            self?.start()
        })
    }

    func meter(_ channelID: UUID) -> ChannelMeter {
        if let m = channelMeters[channelID] { return m }
        let m = ChannelMeter()
        channelMeters[channelID] = m
        return m
    }

    func meter(module instanceID: UUID) -> ModuleMeter {
        if let m = moduleMeters[instanceID] { return m }
        let m = ModuleMeter()
        moduleMeters[instanceID] = m
        return m
    }

    func start() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        l.add(to: .main, forMode: .common)
        link = l
        lastTick = 0
        idling = false
        isTicking = true
    }

    func stop() {
        link?.invalidate()
        link = nil
        isTicking = false
    }

    /// Something visible wants fresh numbers (a meter appeared, a drawer opened).
    func wake() {
        idleTicks = 0
        if link == nil { start() }
        else if idling {
            idling = false
            lastTick = 0
            link?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastTick == 0 ? 1.0 / 60.0 : min(max(now - lastTick, 1.0 / 240.0), 0.25)
        let expected = reducedRate ? 1.0 / 30.0 : 1.0 / 60.0
        if !idling, lastTick != 0, now - lastTick > expected * 1.8 {
            renderDrops += 1
            lateTicks += 1
        } else if lateTicks > 0 {
            lateTicks -= 1
        }
        lastTick = now

        // Drop to 30 Hz when frames keep arriving late; back to 60 when they stop.
        let wantReduced = lateTicks > 10
        if wantReduced != reducedRate && !idling {
            reducedRate = wantReduced
            link.preferredFrameRateRange = wantReduced
                ? CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
                : CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }

        let fresh = engine.fetchTelemetry()
        // Watchdog: the audio thread publishes every period it renders. A full second with
        // nothing means iOS stopped the device (the playhead and every meter would sit frozen
        // and Space would do nothing), so start it again, at most every two seconds.
        if fresh || lastFresh == 0 { lastFresh = now }
        else if now - lastFresh > 1.0, now - lastRestartAttempt > 2.0,
                UIApplication.shared.applicationState == .active, !engine.isDeviceRunning {
            lastRestartAttempt = now
            engine.ensureRunning()
        }
        var anyActive = false
        for (id, t) in engine.publishedChannels {
            let m = meter(id)
            m.apply(t, dt: dt, fresh: fresh)
            if m.isActive { anyActive = true }
        }
        for (id, t) in engine.publishedModules {
            meter(module: id).apply(t, dt: dt, fresh: fresh)
        }
        if let deck = tapeDeck {
            deck.tick(dt: dt)
            if deck.playing || deck.meter.isActive { anyActive = true }
        }
        let newTransport = engine.publishedTransport
        if newTransport.playing != transport.playing || newTransport.positionFrames != transport.positionFrames
            || newTransport.tempo != transport.tempo {
            transport = newTransport
        }

        healthCountdown -= 1
        if healthCountdown <= 0 {
            healthCountdown = 60
            engine.refreshHealth()
            engine.drainRetired()
            health = engine.health
        }

        // Nothing audible, nothing moving, not playing: idle at 10 Hz instead of stopping.
        // (Stopping left the playhead and every meter frozen when Play was pressed later,
        // because nothing on the transport path woke the clock.) The first tick that sees
        // playback or signal goes straight back to full rate.
        if !anyActive && !newTransport.playing {
            idleTicks += 1
            if idleTicks > 180 && !idling {
                idling = true
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 10, preferred: 10)
            }
        } else {
            idleTicks = 0
            if idling {
                idling = false
                lastTick = 0
                link.preferredFrameRateRange = reducedRate
                    ? CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
                    : CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            }
        }
    }
}

// MARK: - Meter ballistics

/// What a channel's LED meter shows. Peak with fast attack and ~1.5 s fall (-20 dB/s style),
/// peak-hold for 1.2 s, clip latch until tapped. Values are dBFS; -inf is clamped to -90.
/// Where every channel meter reads: after the fader (what you hear, default) or before it
/// (the level going into the fader — gain staging). Shared by Mixer, track headers and Fader dock.
enum MeterPoint: String { case pre = "PRE", post = "POST" }
enum MeterSettings {
    static var point: MeterPoint {
        get { MeterPoint(rawValue: UserDefaults.standard.string(forKey: "DAWBREAKER.MeterPoint") ?? "POST") ?? .post }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "DAWBREAKER.MeterPoint") }
    }
}

final class ChannelMeter: ObservableObject {
    @Published private(set) var leftDecibels: Double = -90
    @Published private(set) var rightDecibels: Double = -90
    @Published private(set) var holdLeft: Double = -90
    @Published private(set) var holdRight: Double = -90
    @Published private(set) var clipped = false
    /// The Fader dock's peak indicator: the highest peak since the clip light was last cleared.
    @Published private(set) var peakHoldDecibels: Double = -90
    @Published private(set) var vuDecibels: Double = -90    // VU-style average for the master
    @Published private(set) var vuLeftDecibels: Double = -90  // the L needle
    @Published private(set) var vuRightDecibels: Double = -90 // the R needle
    @Published private(set) var consoleGR: Double = 0       // built-in console gate/comp reduction, dB

    private var holdLeftAge = 0.0
    private var holdRightAge = 0.0
    private var vuLinear: Double = 0
    private var vuLeftLinear: Double = 0
    private var vuRightLinear: Double = 0
    /// The last measured RMS, held through display ticks that arrive between audio periods
    /// (a large buffer publishes less often than the screen draws), so the needles don't dip.
    private var lastRMS: (both: Double, left: Double, right: Double) = (0, 0, 0)
    private var staleSeconds = 0.0
    private(set) var isActive = false

    /// Release: 20 dB per second (a common digital peak-meter fall). VU: a single-pole
    /// average with a 300 ms-class response (tau chosen so a step reaches 99 % in ~300 ms).
    private let releaseDecibelsPerSecond = 20.0
    private let vuTau = 0.065

    func apply(_ t: ChannelTelemetry, dt: Double, fresh: Bool) {
        let pre = MeterSettings.point == .pre
        let peakL = fresh ? Gain.decibels(fromLinear: Double(pre ? t.prePeakLeft : t.peakLeft)) : -90
        let peakR = fresh ? Gain.decibels(fromLinear: Double(pre ? t.prePeakRight : t.peakRight)) : -90

        func fall(_ current: Double, _ incoming: Double) -> Double {
            if incoming >= current { return incoming }
            return max(current - releaseDecibelsPerSecond * dt, max(incoming, -90))
        }
        let nl = max(fall(leftDecibels, peakL), -90)
        let nr = max(fall(rightDecibels, peakR), -90)
        if abs(nl - leftDecibels) > 0.05 { leftDecibels = nl }
        if abs(nr - rightDecibels) > 0.05 { rightDecibels = nr }

        holdLeftAge += dt
        holdRightAge += dt
        if peakL >= holdLeft || holdLeftAge > 1.2 { if holdLeft != peakL { holdLeft = peakL }; holdLeftAge = 0 }
        if peakR >= holdRight || holdRightAge > 1.2 { if holdRight != peakR { holdRight = peakR }; holdRightAge = 0 }

        if fresh, t.clipped, !clipped { clipped = true }
        let loudest = max(peakL, peakR)
        if fresh, loudest > peakHoldDecibels + 0.05 { peakHoldDecibels = loudest }
        let gr = fresh ? Double(t.consoleGR) : max(0, consoleGR - 30 * dt)
        if abs(gr - consoleGR) > 0.2 { consoleGR = gr }

        // VU: average of the period's RMS, smoothed. Between audio periods the last reading
        // is held (up to 0.15 s); after that the needles fall as if the signal stopped.
        if fresh {
            lastRMS = (Double(t.rms), Double(t.rmsLeft), Double(t.rmsRight))
            staleSeconds = 0
        } else {
            staleSeconds += dt
            if staleSeconds > 0.15 { lastRMS = (0, 0, 0) }
        }
        let a = exp(-dt / vuTau)
        vuLinear = lastRMS.both + a * (vuLinear - lastRMS.both)
        vuLeftLinear = lastRMS.left + a * (vuLeftLinear - lastRMS.left)
        vuRightLinear = lastRMS.right + a * (vuRightLinear - lastRMS.right)
        let vu = max(Gain.decibels(fromLinear: vuLinear), -90)
        let vuL = max(Gain.decibels(fromLinear: vuLeftLinear), -90)
        let vuR = max(Gain.decibels(fromLinear: vuRightLinear), -90)
        if abs(vu - vuDecibels) > 0.1 { vuDecibels = vu }
        if abs(vuL - vuLeftDecibels) > 0.1 { vuLeftDecibels = vuL }
        if abs(vuR - vuRightDecibels) > 0.1 { vuRightDecibels = vuR }

        isActive = nl > -89 || nr > -89 || (fresh && t.active)
    }

    /// Clears the clip mark and the held peak (the Fader dock's clip light, a meter's red cap).
    func resetClip() { clipped = false; peakHoldDecibels = -90 }
}

/// What a module face shows.
final class ModuleMeter: ObservableObject {
    @Published private(set) var outputDecibels: Double = -90
    @Published private(set) var gainReductionDecibels: Double = 0
    @Published private(set) var effectiveWet: Double = 1
    @Published private(set) var detectedHz: Double = 0
    @Published private(set) var referenceHz: Double = 440
    @Published private(set) var readout: Double = 0

    func apply(_ t: ModuleTelemetry, dt: Double, fresh: Bool) {
        if fresh {
            if abs(Double(t.detectedHz) - detectedHz) > 0.5 { detectedHz = Double(t.detectedHz) }
            if abs(Double(t.referenceHz) - referenceHz) > 0.01 { referenceHz = Double(t.referenceHz) }
            if abs(Double(t.readout) - readout) > 0.005 { readout = Double(t.readout) }
        }
        let peak = fresh ? Gain.decibels(fromLinear: Double(max(t.peakLeft, t.peakRight))) : -90
        let next = peak >= outputDecibels ? peak : max(outputDecibels - 20 * dt, max(peak, -90))
        if abs(next - outputDecibels) > 0.05 { outputDecibels = max(next, -90) }
        if fresh {
            let gr = Double(t.gainReductionDecibels)
            if abs(gr - gainReductionDecibels) > 0.05 { gainReductionDecibels = gr }
            let w = Double(t.effectiveWet)
            if abs(w - effectiveWet) > 0.01 { effectiveWet = w }
        }
    }
}
