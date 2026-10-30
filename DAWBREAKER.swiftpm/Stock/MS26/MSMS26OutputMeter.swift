// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Combine
import Foundation
import QuartzCore

/// Live OUTPUT meter and INPUT LEVEL feed.
///
/// The audio thread only writes peak values into four plain floats (no locks, no allocation).
/// A 30 fps display link on the main thread reads and clears them, applies analog-style
/// ballistics (instant rise, smooth fall) and publishes the result. Only the meter views
/// observe this object, so the rest of the synth UI does not redraw at meter rate.
///
/// Idle: after 1.5 s of silence the display link pauses, so a silent synth uses no CPU for
/// the meters. The engine calls `wake()` whenever something could make sound again.
final class MS26OutputMeter: ObservableObject {
    /// Displayed levels in dBFS, already smoothed. -60 means silent.
    @Published private(set) var leftDB: Double = -60
    @Published private(set) var rightDB: Double = -60
    @Published private(set) var inputDB: Double = -60
    @Published private(set) var clipping = false
    /// FOLLOW envelope, 0...1.
    @Published private(set) var follow: Double = 0

    private let raw: UnsafeMutablePointer<Float>
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var clipUntil: CFTimeInterval = 0
    private var silentTicks = 0

    init() {
        raw = .allocate(capacity: 4)
        raw.initialize(repeating: 0, count: 4)
    }

    deinit {
        link?.invalidate()
        raw.deallocate()
    }

    // MARK: audio thread

    @inline(__always)
    func write(left: Float, right: Float) {
        if left > raw[0] { raw[0] = left }
        if right > raw[1] { raw[1] = right }
    }

    @inline(__always)
    func writeFollow(_ level: Float) {
        if level > raw[3] { raw[3] = level }
    }

    @inline(__always)
    func writeInput(_ peak: Float) {
        if peak > raw[2] { raw[2] = peak }
    }

    // MARK: main thread

    func start() {
        guard link == nil else { return }
        let proxy = MS26MeterLinkProxy(meter: self)
        let displayLink = CADisplayLink(target: proxy, selector: #selector(MS26MeterLinkProxy.tick(_:)))
        displayLink.preferredFramesPerSecond = 30
        displayLink.add(to: .main, forMode: .common)
        link = displayLink
    }

    /// Resume the meter display (it pauses itself when everything is silent). Main thread.
    func wake() {
        silentTicks = 0
        guard let link, link.isPaused else { return }
        lastTimestamp = 0
        link.isPaused = false
    }

    fileprivate func tick(_ timestamp: CFTimeInterval) {
        let dt = lastTimestamp > 0 ? min(0.1, max(0.001, timestamp - lastTimestamp)) : 1.0 / 30.0
        lastTimestamp = timestamp

        let peakL = Double(raw[0]), peakR = Double(raw[1]), peakIn = Double(raw[2]), followNow = Double(raw[3])
        raw[0] = 0; raw[1] = 0; raw[2] = 0; raw[3] = 0
        let newFollow = followNow >= follow ? followNow : max(followNow, follow - 1.6 * dt)
        if abs(newFollow - follow) > 0.004 { follow = newFollow }

        if max(peakL, peakR) >= 0.985 { clipUntil = timestamp + 0.6 }
        let clip = timestamp < clipUntil
        if clip != clipping { clipping = clip }

        let fall = 26.0 * dt   // dB per frame, roughly a VU-style release
        let newL = Self.ballistic(current: leftDB, peak: peakL, fall: fall)
        let newR = Self.ballistic(current: rightDB, peak: peakR, fall: fall)
        let newIn = Self.ballistic(current: inputDB, peak: peakIn, fall: fall)
        if abs(newL - leftDB) > 0.05 { leftDB = newL }
        if abs(newR - rightDB) > 0.05 { rightDB = newR }
        if abs(newIn - inputDB) > 0.05 { inputDB = newIn }

        // Nothing coming in and every lamp already dark: count towards pausing.
        let silent = peakL == 0 && peakR == 0 && peakIn == 0 && followNow == 0
            && leftDB <= -60 && rightDB <= -60 && inputDB <= -60 && follow < 0.004 && !clipping
        silentTicks = silent ? silentTicks + 1 : 0
        if silentTicks > 45 { link?.isPaused = true }
    }

    private static func ballistic(current: Double, peak: Double, fall: Double) -> Double {
        let db = peak > 0.000_001 ? max(-60, 20 * log10(peak)) : -60
        return db >= current ? db : max(db, current - fall)
    }
}

/// CADisplayLink keeps a strong reference to its target; this proxy breaks the cycle.
private final class MS26MeterLinkProxy: NSObject {
    weak var meter: MS26OutputMeter?
    init(meter: MS26OutputMeter) { self.meter = meter }
    @objc func tick(_ link: CADisplayLink) {
        guard let meter else { link.invalidate(); return }
        meter.tick(link.timestamp)
    }
}
