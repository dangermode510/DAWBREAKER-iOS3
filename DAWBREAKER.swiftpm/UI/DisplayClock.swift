// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation
import QuartzCore
import SwiftUI
import UIKit

/// Visible hardware faces subscribe to the existing display link. There is no per-lamp timer.
final class FaceRefresh {
    static let meters = FaceRefresh()
    static let automation = FaceRefresh()
    private let subject = PassthroughSubject<Void, Never>()
    private var observers = 0
    private var last = -Double.infinity

    var frames: AnyPublisher<Void, Never> {
        subject.handleEvents(receiveSubscription: { [weak self] _ in self?.observers += 1 },
                             receiveCancel: { [weak self] in self?.observers -= 1 }).eraseToAnyPublisher()
    }

    func tick(at time: Double, interval: Double) {
        guard observers > 0, time - last >= interval - 0.001 else { return }
        last = time
        subject.send(())
    }
}

// MARK: - The one display scheduler
//
// One CADisplayLink for the whole app. Each tick it copies the engine's telemetry out
// (one short lock), applies meter ballistics with real elapsed time, and updates one small
// `ChannelMeter` per channel and one `ModuleMeter` per module. A strip's meter view watches
// only its own `ChannelMeter`, so a tick redraws meters and nothing else.
//
// The screen's own rate when the UI keeps up (120 Hz on a ProMotion iPad for scrolling and
// frame diagnostics), half of it when it does not. Playhead layers use their own 60/30 Hz cadence
// (measured by late ticks, counted as render drops, separately from audio underruns). It stops ticking when nothing is audible
// and no window wants it, and the engine keeps running regardless.

final class DisplayClock: ObservableObject {
    // The clock itself never publishes (it is an environment object almost every view holds;
    // publishing here redrew the whole app 60 times a second while playing). What changes
    // lives in three small boxes, and only the views that show it watch them:
    //   `position`  the song position, every tick while it moves (playheads, LCDs, step lights)
    //   `state`     playing / tempo / sample rate / metre, only when one of them changes
    //   `engineHealth`  DSP load, drops, buffer sizes (about once a second)
    // Read them in a view with `TransportReader`, `PlayStateReader` or `HealthReader`.
    // `transport`, `health`, `renderDrops` and `reducedRate` stay as plain reads for actions.
    let position = TransportPositionBox()
    /// The interactive Arrange hit target and Follow checks need at most 60 Hz.
    /// Layer rendering itself is batched separately (60 Hz main, 30 Hz previews).
    let playheadPosition = TransportPositionBox()
    /// The song position for readouts people read (the LCD's bar/beat and time), at most
    /// `ReadoutPace.hz` a second (Model/Timeline.swift): digits changing 120 times a second
    /// can't be read and cost a text layout per field per frame. The playhead keeps `position`.
    let readoutPosition = TransportPositionBox()
    let state = PlayStateBox()
    let engineHealth = EngineHealthBox()
    /// The immersive master's 12 meters and loudness (only while the Immersive window shows them).
    let immersiveMeter = ImmersiveMeterBox()
    /// Frames shown and dropped while each area scrolls or a window animates (Settings › General ›
    /// Smoothness), published about once a second.
    let frameWatch = FrameWatchBox()
    var transport: TransportTelemetry { engine.publishedTransport }
    var health: EngineHealth { engineHealth.health }
    var renderDrops: Int { engineHealth.renderDrops + pendingRenderDrops }
    var reducedRate: Bool { engineHealth.reducedRate }

    private let engine: AudioEngine
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var lateTicks = 0
    private var mixerScrollPressure = MixerScrollPressure()
    // Display health is diagnostic; count every late tick, publish their sum with the existing
    // one-second health cadence rather than triggering a global observable update during a stall.
    private var pendingRenderDrops = 0
    private var channelMeters = MeterObjectCache<ChannelMeter>()
    private var moduleMeters = MeterObjectCache<ModuleMeter>()
    private var meterGeneration = -1
    /// Meter pace (MeterPace): the tick count, and the next meter's turn.
    private var frame = 0
    private var nextPhase = 0
    private var healthCountdown = 0
    private var idleTicks = 0
    private var idling = false
    private var observers: [NSObjectProtocol] = []
    private(set) var isTicking = false
    /// Watchdog: when the audio device last published, and when we last tried to restart it.
    private var lastFresh: CFTimeInterval = 0
    private var lastRestartAttempt: CFTimeInterval = 0

    var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    /// The screen's top rate (120 on ProMotion, else 60).
    static let screenHz: Float = {
        let hz = Float(UIScreen.main.maximumFramesPerSecond)
        return hz >= 100 ? 120 : 60
    }()
    /// Full rate: the screen's own. Reduced: half of it (60 on ProMotion, 30 elsewhere).
    private static let fullRange = CAFrameRateRange(minimum: screenHz / 2, maximum: screenHz, preferred: screenHz)
    private static let reducedRange = CAFrameRateRange(minimum: screenHz / 2, maximum: screenHz / 2, preferred: screenHz / 2)
    private static let idleRange = CAFrameRateRange(minimum: 8, maximum: 10, preferred: 10)

    init(engine: AudioEngine) {
        self.engine = engine
        // A scroll or a window animation starting wakes the clock from its idle rate, so the
        // playhead and meters move with it and its frames are counted from the first one.
        ScrollMotion.onStart = { [weak self] in self?.wake() }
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
        let phase = nextPhase
        var made = false
        let retaining = engine.telemetryIdentity.channels.contains(channelID)
        let meter = channelMeters.value(channelID, retaining: retaining) {
            made = true
            let m = ChannelMeter()
            m.phase = phase
            return m
        }
        if made { nextPhase &+= 1 }
        return meter
    }

    func meter(module instanceID: UUID) -> ModuleMeter {
        let phase = nextPhase
        var made = false
        let meter = moduleMeters.value(instanceID, retaining: false) {
            made = true
            let m = ModuleMeter()
            m.phase = phase
            return m
        }
        if made { nextPhase &+= 1 }
        return meter
    }

    func start() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = Self.fullRange
        l.add(to: .main, forMode: .common)
        link = l
        lastTick = 0
        idling = false
        isTicking = true
        FreezeWatch.shared.resume()
    }

    func stop() {
        link?.invalidate()
        link = nil
        isTicking = false
        flushRenderDrops()
        FreezeWatch.shared.pause()
    }

    /// Count every event immediately in the plain diagnostic read, but publish to the
    /// observed health box only at a health tick or clock stop.
    private func flushRenderDrops() {
        guard pendingRenderDrops > 0 else { return }
        let dropped = pendingRenderDrops
        pendingRenderDrops = 0
        engineHealth.renderDrops += dropped
    }

    /// Something visible wants fresh numbers (a meter appeared, a drawer opened).
    func wake() {
        idleTicks = 0
        if link == nil { start() }
        else if idling {
            idling = false
            lastTick = 0
            link?.preferredFrameRateRange = Self.fullRange
        }
    }

    private func pruneMeterIdentities() {
        channelMeters.prune(retaining: engine.telemetryIdentity.channels)
        moduleMeters.prune(retaining: [])
    }

    private var lastFeedbackTrips: UInt32 = 0

    @MainActor @objc private func tick(_ link: CADisplayLink) {
        let started = LagFinder.on ? CACurrentMediaTime() : 0
        var meterSeconds = 0.0
        defer {
            if LagFinder.on, started > 0 {
                LagFinder.add(.clock, seconds: CACurrentMediaTime() - started - meterSeconds)
                LagFinder.add(.meters, seconds: meterSeconds)
            }
        }
        let now = link.timestamp
        let dt = lastTick == 0 ? 1.0 / Double(Self.screenHz) : min(max(now - lastTick, 1.0 / 240.0), 0.25)
        let expected = 1.0 / Double(reducedRate ? Self.screenHz / 2 : Self.screenHz)
        // The frame time the display runs at right now: iPadOS can hold the link at 60 Hz
        // (Low Power Mode, thermal limits, a ProMotion screen settling) while the clock asks
        // for 120. Measured against 120, every on-time 60 Hz frame read as a dropped one.
        let frameTime = link.targetTimestamp - link.timestamp
        let pace = frameTime > 1.0 / 250 && frameTime < 0.2 ? frameTime : expected
        let moving = ScrollMotion.movingArea(now: ProcessInfo.processInfo.systemUptime)
        if let area = moving, !idling, lastTick != 0 {
            frameWatch.tally.add(area, gap: now - lastTick, frameSeconds: pace,
                                 kind: area == .windows ? ScrollMotion.animatingKind : "")
            mixerScrollPressure.observe(moving: area, now: now, gap: now - lastTick, frameSeconds: pace)
        }
        if !idling, lastTick != 0, now - lastTick > expected * 1.8 {
            pendingRenderDrops += 1
            lateTicks += 1
        } else if lateTicks > 0 {
            lateTicks -= 1
        }
        lastTick = now
        FreezeWatch.shared.tick(playing: position.value.playing)
        LagFinder.shared.tick(now: now, frame: pace, screenHz: Double(Self.screenHz), playing: position.value.playing,
                              dspLoad: engineHealth.health.dspLoad)

        // Drop to half rate when frames keep arriving late; back to full when they stop.
        let wantReduced = lateTicks > 10
        if wantReduced != reducedRate && !idling {
            engineHealth.reducedRate = wantReduced
            link.preferredFrameRateRange = wantReduced ? Self.reducedRange : Self.fullRange
        }

        let fresh = engine.fetchTelemetry()
        if meterGeneration != engine.telemetryIdentity.generation {
            meterGeneration = engine.telemetryIdentity.generation
            pruneMeterIdentities()
        }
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
        // Meters are shown at the meter pace (60 a second, 30 while other areas move or the
        // mixer is temporarily under real presentation pressure), each on its own turn
        // (MeterPace).
        frame &+= 1
        let clockHz = Int(reducedRate ? Self.screenHz / 2 : Self.screenHz)
        let underPressure = mixerScrollPressure.active(moving: moving, now: now)
        let every = idling ? 1 : MeterPace.every(clockHz: clockHz, scrolling: MeterPace.slows(moving, mixerUnderPressure: underPressure))
        // Lag Finder's Meters switch holds every meter still (to see whether the lag goes with them).
        if UIApplication.shared.applicationState == .active {
            FaceRefresh.automation.tick(at: now, interval: 1.0 / 15)
            if !LagFinder.metersOff {
                FaceRefresh.meters.tick(at: now, interval: Double(every) / Double(clockHz))
            }
        }
        if !LagFinder.metersOff {
            let meterStart = LagFinder.on ? CACurrentMediaTime() : 0
            for (id, t) in engine.publishedChannels {
                let m = meter(id)
                m.apply(t, dt: dt, fresh: fresh, publish: MeterPace.due(frame: frame, phase: m.phase, every: every))
                if m.isActive { anyActive = true }
            }
            // No unopened/closed plug-in's meter is created or advanced here. Only live
            // view-owned objects need ballistics; all DSP telemetry stays intact in the engine.
            let visibleModules = moduleMeters // value snapshot: callbacks may ask for a meter
            visibleModules.forEachLive { id, m in
                if let t = engine.publishedModules[id] {
                    m.apply(t, dt: dt, fresh: fresh, publish: MeterPace.due(frame: frame, phase: m.phase, every: every))
                } else if !engine.telemetryIdentity.modules.contains(id) {
                    // A face still leaving the screen can fall to silence instead of showing
                    // the removed plug-in's last reading indefinitely.
                    m.apply(ModuleTelemetry(), dt: dt, fresh: true, publish: MeterPace.due(frame: frame, phase: m.phase, every: every))
                }
            }
            if meterStart > 0 { meterSeconds = CACurrentMediaTime() - meterStart }
        }
        if immersiveMeter.watchers > 0 {
            immersiveMeter.apply(engine.immersiveBus.fetch(), dt: dt)
            if immersiveMeter.isActive { anyActive = true }
        }
        let newTransport = engine.publishedTransport
        // Input monitoring's howl detector tripped on the audio thread (monitoring is already muted).
        if newTransport.feedbackTrips != lastFeedbackTrips {
            lastFeedbackTrips = newTransport.feedbackTrips
            engine.feedbackDetected?()
        }
        // Lag Finder's Playhead switch holds the playhead, the LCD and Follow still while playing.
        if !(LagFinder.playheadOff && newTransport.playing) {
            // Render position and audible position are not the same with an output
            // buffer or plug-in compensation. Only visual boxes use the heard clock;
            // automation and the device transport below still receive raw telemetry.
            let shown = newTransport.alignedForDisplay()
            position.update(shown)
            if position.playheads.tick(shown, now: now) {
                playheadPosition.update(shown)
            }
            // The readouts: on the readout pace, and at once on play / stop or a locate while stopped.
            if ReadoutPace.due(frame: frame, clockHz: clockHz, playing: newTransport.playing)
                || newTransport.playing != readoutPosition.value.playing {
                readoutPosition.update(shown)
            }
        }
        state.update(PlayState(newTransport))
        engine.displayTick?(newTransport)

        healthCountdown -= 1
        if healthCountdown <= 0 {
            healthCountdown = Int(Self.screenHz)        // about once a second
            engine.refreshHealth()
            flushRenderDrops()
            engine.drainRetired()
            pruneMeterIdentities()
            if engine.health != engineHealth.health { engineHealth.health = engine.health }
            frameWatch.publish()
        }

        // Nothing audible, nothing moving, not playing: idle at 10 Hz instead of stopping.
        // (Stopping left the playhead and every meter frozen when Play was pressed later,
        // because nothing on the transport path woke the clock.) The first tick that sees
        // playback or signal goes straight back to full rate.
        if !anyActive && !newTransport.playing && moving == nil {
            idleTicks += 1
            if idleTicks > 3 * Int(Self.screenHz) && !idling {     // 3 s
                idling = true
                link.preferredFrameRateRange = Self.idleRange
            }
        } else {
            idleTicks = 0
            if idling {
                idling = false
                lastTick = 0
                link.preferredFrameRateRange = reducedRate ? Self.reducedRange : Self.fullRange
            }
        }
    }
}

// MARK: - What the clock publishes (small boxes, watched only by the views that show them)

/// The song position. Changes every tick while the transport moves (or a locate lands).
final class TransportPositionBox: ObservableObject {
    @MainActor lazy var playheads = PlayheadRenderCoordinator()
    @Published private(set) var value = TransportTelemetry()
    func update(_ t: TransportTelemetry) {
        if t.playing != value.playing || t.positionFrames != value.positionFrames || t.tempo != value.tempo
            || t.recordingAudio != value.recordingAudio || t.beatsPerBar != value.beatsPerBar || t.sampleRate != value.sampleRate {
            value = t
        }
    }
}

/// What a play key, a reel or a tempo-synced readout needs: changes only on play / stop, a tempo
/// or metre change, or a new sample rate, never with the position.
struct PlayState: Equatable {
    var playing = false
    var tempo = 120.0
    var sampleRate = 48000.0
    var beatsPerBar = 4
    init() {}
    init(_ t: TransportTelemetry) { playing = t.playing; tempo = t.tempo; sampleRate = t.sampleRate; beatsPerBar = t.beatsPerBar }
}

final class PlayStateBox: ObservableObject {
    @Published private(set) var value = PlayState()
    func update(_ s: PlayState) { if s != value { value = s } }
}

/// Each area's frames while it moves (Model/Timeline.swift › FrameTally). The clock adds to
/// `tally` every tick without publishing; `shown` follows it about once a second.
final class FrameWatchBox: ObservableObject {
    /// The app's one box (the display clock's), for the self-test's live R MIXER STALL line.
    private(set) static weak var current: FrameWatchBox?
    init() { FrameWatchBox.current = self }
    var tally = FrameTally()
    @Published private(set) var shown = FrameTally()
    func publish() { if shown != tally { shown = tally } }
    func reset() { tally = FrameTally(); shown = tally; FreezeWatch.forget() }
}

/// Engine health for the DSP lamp and Settings › General › Engine.
final class EngineHealthBox: ObservableObject {
    @Published var health = EngineHealth()
    @Published var renderDrops = 0
    @Published var reducedRate = false
}

/// Redraws its content whenever `object` changes (for a view that gets its object from the
/// environment and so can't declare it `@ObservedObject` itself).
struct Watching<Object: ObservableObject, Content: View>: View {
    @ObservedObject var object: Object
    let content: () -> Content
    init(_ object: Object, @ViewBuilder content: @escaping () -> Content) {
        self.object = object
        self.content = content
    }
    var body: some View { content() }
}

/// Redraws only its content when the song position moves.
struct TransportReader<Content: View>: View {
    @ObservedObject var box: TransportPositionBox
    let content: (TransportTelemetry) -> Content
    init(_ box: TransportPositionBox, @ViewBuilder content: @escaping (TransportTelemetry) -> Content) {
        self.box = box
        self.content = content
    }
    var body: some View { content(box.value) }
}

/// Redraws only its content on play / stop, tempo, metre or sample-rate changes.
struct PlayStateReader<Content: View>: View {
    @ObservedObject var box: PlayStateBox
    let content: (PlayState) -> Content
    init(_ box: PlayStateBox, @ViewBuilder content: @escaping (PlayState) -> Content) {
        self.box = box
        self.content = content
    }
    var body: some View { content(box.value) }
}

/// Redraws only its content when the engine's health numbers change.
struct HealthReader<Content: View>: View {
    @ObservedObject var box: EngineHealthBox
    let content: (EngineHealth) -> Content
    init(_ box: EngineHealthBox, @ViewBuilder content: @escaping (EngineHealth) -> Content) {
        self.box = box
        self.content = content
    }
    var body: some View { content(box.health) }
}

// MARK: - Meter ballistics

/// What a channel's LED meter shows. Sample peak with instant attack and a 20 dB/s fall, a
/// peak-hold mark that stays 1.2 s and then falls at the same rate, clip latch until tapped.
/// Values are dBFS; -inf is clamped to -90.
/// Where every channel meter reads: after the fader (what you hear, default) or before it
/// (the level going into the fader — gain staging). Shared by Mixer, track headers and Fader dock.
enum MeterPoint: String { case pre = "PRE", post = "POST" }
enum MeterSettings {
    private static let key = "DAWBREAKER.MeterPoint"
    /// Read by every meter on every display tick, so it is kept in memory (it was a
    /// UserDefaults read per channel per tick: 6,000 a second with 100 tracks).
    private static var cached: MeterPoint = MeterPoint(rawValue: UserDefaults.standard.string(forKey: key) ?? "POST") ?? .post
    static var point: MeterPoint {
        get { cached }
        set { cached = newValue; UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}

/// One channel's meter. Each tick computes every reading first and then tells its views ONCE
/// (one `objectWillChange` for the whole meter, and none at all when nothing moved), instead of
/// one publish per reading; a meter at rest on a silent channel costs nothing.
/// The immersive master's meters: 12 speaker peaks (7.1.4 order, with the channel meters' 20 dB/s
/// fall and a 1.5 s hold) and BS.1770 loudness. Publishes only on ticks where something moved.
final class ImmersiveMeterBox: ObservableObject {
    @Published private(set) var decibels = [Double](repeating: -90, count: ImmersiveChannels.monitorCount)
    @Published private(set) var holds = [Double](repeating: -90, count: ImmersiveChannels.monitorCount)
    @Published private(set) var momentary: Float = -120
    @Published private(set) var shortTerm: Float = -120
    @Published private(set) var integrated: Float = -120
    @Published private(set) var truePeak: Float = -120
    /// How many views show it (the clock reads the bus only while one does).
    var watchers = 0
    private(set) var isActive = false
    private var holdAges = [Double](repeating: 0, count: ImmersiveChannels.monitorCount)
    private static let release = 20.0, holdSeconds = 1.5

    /// One tick: `reading` is the bus's fetch (nil when the audio thread published nothing new).
    func apply(_ reading: (peaks: [Float], momentary: Float, shortTerm: Float, integrated: Float, truePeak: Float)?, dt: Double) {
        var d = decibels, h = holds
        var moved = false
        for c in 0..<d.count {
            let incoming = reading.map { Gain.decibels(fromLinear: Double($0.peaks[c])) } ?? -90
            let next = incoming >= d[c] ? incoming : max(d[c] - ImmersiveMeterBox.release * dt, max(incoming, -90))
            if next != d[c] { d[c] = next; moved = true }
            if next >= h[c] { h[c] = next; holdAges[c] = 0 }
            else {
                holdAges[c] += dt
                if holdAges[c] > ImmersiveMeterBox.holdSeconds, h[c] > -90 { h[c] = max(-90, h[c] - ImmersiveMeterBox.release * dt); moved = true }
            }
        }
        if moved { decibels = d; holds = h }
        if let r = reading {
            if r.momentary != momentary { momentary = r.momentary }
            if r.shortTerm != shortTerm { shortTerm = r.shortTerm }
            if r.integrated != integrated { integrated = r.integrated }
            if r.truePeak != truePeak { truePeak = r.truePeak }
        }
        isActive = moved || d.contains { $0 > -90 }
    }
}

/// A VU needle's movement (IEC 60268-17): a damped second-order system on the level (linear,
/// like the meter's coil and needle) that reaches 99 % of a step in 300 ms and overshoots it by
/// about 1.25 %, then settles, and falls back the same way. Worked in 1 ms steps whatever the
/// screen's rate, so the needle moves the same at 120, 60 or 30 Hz. Pure, checked by the self-test.
struct VUBallistics {
    /// Damping and natural frequency (rad/s) for 99 % at 300 ms with 1.25 % overshoot.
    static let damping = 0.8127
    static let omega = 13.517
    static let step = 0.001
    /// AES17 RMS: a sine's RMS × √2 is its peak, so a sine reads the same on a VU as on a peak meter.
    static let aes17 = 2.0.squareRoot()
    private(set) var level = 0.0
    private var velocity = 0.0

    var atRest: Bool { level == 0 && velocity == 0 }
    var decibels: Double { max(Gain.decibels(fromLinear: level), -90) }

    mutating func step(toward target: Double, dt: Double) {
        guard !(atRest && target == 0) else { return }
        var remaining = min(max(dt, 0), 0.25)
        let w = VUBallistics.omega, z = VUBallistics.damping
        while remaining > 1e-9 {
            let h = min(VUBallistics.step, remaining)
            velocity += (w * w * (target - level) - 2 * z * w * velocity) * h
            level += velocity * h
            // The needle rests on its pin: never below zero.
            if level < 0 { level = 0; velocity = max(velocity, 0) }
            remaining -= h
        }
        // A silent needle that has come back to the pin is at rest.
        if target == 0 && level < 1e-6 && abs(velocity) < 1e-4 { level = 0; velocity = 0 }
    }
}

/// Where a VU needle points. Deflection is proportional to level, like a real VU's coil: +3 VU
/// at the +42° stop, 0 VU at 70.8 % of the swing (+17.5°), -20 VU just off the rest pin (-36°),
/// silence on the pin (-42°). Pure, checked by the self-test.
enum VUScale {
    /// 0 (rest pin) … 1 (+3 VU stop): the level as a fraction of +3 VU, linear in voltage.
    static func deflection(forVU vu: Double) -> Double {
        guard vu.isFinite else { return 0 }
        return min(max(pow(10, (min(vu, 3) - 3) / 20), 0), 1)
    }
    /// Degrees from straight up, −42 … +42.
    static func angle(forVU vu: Double) -> Double { -42 + 84 * deflection(forVU: vu) }
}

/// A channel's clip light on its own: publishes only when the light comes on or is cleared.
final class ClipLightBox: ObservableObject {
    private(set) var on = false
    func set(_ v: Bool) {
        guard v != on else { return }
        objectWillChange.send()
        on = v
    }
}

/// A view a ChannelMeter moves itself on each publish, outside SwiftUI (UI/LayerMeters.swift).
protocol MeterLayerTarget: AnyObject {
    func meterMoved()
}

/// A weak hold on a layer-drawn meter view (a meter never keeps its views alive).
struct LayerMeterRef {
    weak var view: (any MeterLayerTarget)?
}

final class ChannelMeter: ObservableObject {
    private(set) var leftDecibels: Double = -90
    private(set) var rightDecibels: Double = -90
    private(set) var holdLeft: Double = -90
    private(set) var holdRight: Double = -90
    private(set) var clipped = false
    /// The Fader dock's peak indicator: the highest peak since the clip light was last cleared.
    private(set) var peakHoldDecibels: Double = -90
    /// The VU needles' level in dBFS, AES17 calibrated (an RMS reading +3.01 dB, so a sine reads
    /// its peak level: a 0 dBFS sine reads 0, the same as the peak meter beside it), moved by
    /// `VUBallistics`. Both sides together, the L needle, the R needle.
    private(set) var vuDecibels: Double = -90
    private(set) var vuLeftDecibels: Double = -90
    private(set) var vuRightDecibels: Double = -90
    /// The master's highest true peak (dBTP) since the clip light was last cleared.
    private(set) var truePeakHoldDecibels: Double = -90
    private(set) var consoleGR: Double = 0       // built-in console gate/comp reduction, dB

    private var holdLeftAge = 0.0
    private var holdRightAge = 0.0
    private var vuBoth = VUBallistics()
    private var vuLeft = VUBallistics()
    private var vuRight = VUBallistics()
    /// The last measured RMS, held through display ticks that arrive between audio periods
    /// (a large buffer publishes less often than the screen draws), so the needles don't dip.
    private var lastRMS: (both: Double, left: Double, right: Double) = (0, 0, 0)
    private var staleSeconds = 0.0
    private(set) var isActive = false
    /// Which clock frames this meter redraws on (MeterPace: meters take turns).
    var phase = 0
    /// The readings moved on a tick that wasn't this meter's turn to redraw.
    private var unshown = false
    /// The layer-drawn views showing this meter (UI/LayerMeters.swift): moved on each publish
    /// without SwiftUI.
    var layerViews: [LayerMeterRef] = []
    /// The clip light alone, for a SwiftUI lamp that must not redraw with every reading.
    let clipLight = ClipLightBox()

    /// Moves every layer view showing this meter (each publish, and `resetClip`).
    func moveLayerViews() {
        var gone = false
        for ref in layerViews {
            if let v = ref.view { v.meterMoved() } else { gone = true }
        }
        if gone { layerViews.removeAll { $0.view == nil } }
    }

    func addLayerView(_ v: any MeterLayerTarget) {
        guard !layerViews.contains(where: { $0.view === v }) else { return }
        layerViews.append(LayerMeterRef(view: v))
    }

    func removeLayerView(_ v: any MeterLayerTarget) {
        layerViews.removeAll { $0.view === v || $0.view == nil }
    }

    /// Tells the views: SwiftUI watchers (objectWillChange) and the layer views.
    private func show() {
        objectWillChange.send()
        clipLight.set(clipped)
        if !layerViews.isEmpty { moveLayerViews() }
    }

    /// Release: 20 dB per second (a common digital peak-meter fall); the hold mark waits
    /// `holdSeconds` before it falls the same way.
    static let releaseDecibelsPerSecond = 20.0
    static let holdSeconds = 1.2
    private var releaseDecibelsPerSecond: Double { ChannelMeter.releaseDecibelsPerSecond }
    /// GR meters fall back this fast when the reduction lets go (the compressor's own release
    /// is already in the figure; this only smooths between audio periods).
    static let grReleaseDecibelsPerSecond = 30.0

    /// One GR meter's next reading: a deeper reduction shows at once, a lighter one falls back
    /// at the release rate; below 0.05 dB it rests at 0. Pure, checked by the self-test.
    static func grBallistics(current: Double, incoming: Double?, dt: Double) -> Double {
        let fallen = max(0, current - grReleaseDecibelsPerSecond * dt)
        let next = max(incoming ?? 0, fallen)
        return next < 0.05 ? 0 : next
    }

    /// Everything on the floor and nothing new: the tick has nothing to do.
    private var atRest: Bool {
        leftDecibels <= -90 && rightDecibels <= -90 && holdLeft <= -90 && holdRight <= -90
            && vuBoth.atRest && vuLeft.atRest && vuRight.atRest && consoleGR == 0
            && lastRMS.both == 0 && lastRMS.left == 0 && lastRMS.right == 0
    }

    /// True when a silent period (all zeros) would leave this meter exactly as it is.
    static func isSilent(_ t: ChannelTelemetry) -> Bool {
        t.peakLeft == 0 && t.peakRight == 0 && t.prePeakLeft == 0 && t.prePeakRight == 0
            && t.sumSquares == 0 && t.consoleGR == 0 && !t.clipped
            && t.truePeak == 0 && !t.preClipped
    }

    /// One clock tick. The ballistics run every tick; `publish` false keeps a change unshown
    /// until the meter's next turn (MeterPace), so its views redraw at the meter pace.
    func apply(_ t: ChannelTelemetry, dt: Double, fresh: Bool, publish: Bool = true) {
        if atRest && (!fresh || ChannelMeter.isSilent(t)) {
            isActive = false
            if unshown && publish { unshown = false; show() }
            return
        }
        let pre = MeterSettings.point == .pre
        let peakL = fresh ? Gain.decibels(fromLinear: Double(pre ? t.prePeakLeft : t.peakLeft)) : -90
        let peakR = fresh ? Gain.decibels(fromLinear: Double(pre ? t.prePeakRight : t.peakRight)) : -90

        func fall(_ current: Double, _ incoming: Double) -> Double {
            if incoming >= current { return incoming }
            return max(current - releaseDecibelsPerSecond * dt, max(incoming, -90))
        }
        var left = leftDecibels, right = rightDecibels, hL = holdLeft, hR = holdRight
        var clip = clipped, peakHold = peakHoldDecibels, gr = consoleGR, tpHold = truePeakHoldDecibels
        var vu = vuDecibels, vuL = vuLeftDecibels, vuR = vuRightDecibels

        let nl = max(fall(leftDecibels, peakL), -90)
        let nr = max(fall(rightDecibels, peakR), -90)
        if abs(nl - left) > 0.05 { left = nl }
        if abs(nr - right) > 0.05 { right = nr }

        // Hold marks: a new high takes the mark at once; after `holdSeconds` it falls at the
        // release rate (never below the bar), instead of jumping to whatever the latest block was.
        holdLeftAge += dt
        holdRightAge += dt
        if peakL >= hL { hL = peakL; holdLeftAge = 0 }
        else if holdLeftAge > ChannelMeter.holdSeconds { hL = max(nl, hL - releaseDecibelsPerSecond * dt) }
        if peakR >= hR { hR = peakR; holdRightAge = 0 }
        else if holdRightAge > ChannelMeter.holdSeconds { hR = max(nr, hR - releaseDecibelsPerSecond * dt) }
        if abs(hL - holdLeft) <= 0.05 && hL > -90 { hL = holdLeft }
        if abs(hR - holdRight) <= 0.05 && hR > -90 { hR = holdRight }

        // The clip light follows the meter point: PRE lights on a pre-fader over.
        if fresh, pre ? t.preClipped : t.clipped { clip = true }
        let loudest = max(peakL, peakR)
        if fresh, loudest > peakHold + 0.05 { peakHold = loudest }
        if fresh, t.truePeak > 0 {
            let tp = Gain.decibels(fromLinear: Double(t.truePeak))
            if tp > tpHold + 0.05 { tpHold = tp }
        }
        let newGR = fresh ? Double(t.consoleGR) : max(0, consoleGR - 30 * dt)
        if abs(newGR - gr) > 0.2 || (newGR == 0 && gr != 0 && gr <= 0.2) { gr = newGR }
        // VU: the period's RMS (AES17: ×√2, so a sine reads its peak level) drives each needle's
        // IEC 60268-17 movement. Between audio periods the last reading is held (up to 0.15 s);
        // after that the needles fall as if the signal stopped.
        if fresh {
            let k = VUBallistics.aes17
            lastRMS = (Double(t.rms) * k, Double(t.rmsLeft) * k, Double(t.rmsRight) * k)
            staleSeconds = 0
        } else {
            staleSeconds += dt
            if staleSeconds > 0.15 { lastRMS = (0, 0, 0) }
        }
        vuBoth.step(toward: lastRMS.both, dt: dt)
        vuLeft.step(toward: lastRMS.left, dt: dt)
        vuRight.step(toward: lastRMS.right, dt: dt)
        let nvu = vuBoth.decibels, nvuL = vuLeft.decibels, nvuR = vuRight.decibels
        if abs(nvu - vu) > 0.1 || (nvu <= -90 && vu > -90) { vu = nvu }
        if abs(nvuL - vuL) > 0.1 || (nvuL <= -90 && vuL > -90) { vuL = nvuL }
        if abs(nvuR - vuR) > 0.1 || (nvuR <= -90 && vuR > -90) { vuR = nvuR }

        isActive = nl > -89 || nr > -89 || (fresh && t.active)

        let changed = left != leftDecibels || right != rightDecibels || hL != holdLeft || hR != holdRight
            || clip != clipped || peakHold != peakHoldDecibels || gr != consoleGR
            || tpHold != truePeakHoldDecibels
            || vu != vuDecibels || vuL != vuLeftDecibels || vuR != vuRightDecibels
        guard changed else {
            if unshown && publish { unshown = false; show() }
            return
        }
        if publish { objectWillChange.send() }
        unshown = !publish
        leftDecibels = left; rightDecibels = right; holdLeft = hL; holdRight = hR
        clipped = clip; peakHoldDecibels = peakHold; consoleGR = gr
        truePeakHoldDecibels = tpHold
        vuDecibels = vu; vuLeftDecibels = vuL; vuRightDecibels = vuR
        // The layer views read the new values, so they move after them.
        if publish {
            clipLight.set(clipped)
            if !layerViews.isEmpty { moveLayerViews() }
        }
    }

    /// Clears the clip mark and the held peak (the Fader dock's clip light, a meter's red cap).
    func resetClip() {
        objectWillChange.send()
        clipped = false; peakHoldDecibels = -90; truePeakHoldDecibels = -90
        clipLight.set(false)
        if !layerViews.isEmpty { moveLayerViews() }
    }
}

/// What a module face shows. Like `ChannelMeter`, one publish per tick at most.
/// Output level is the slot's own meter (after Dry/Wet): sample peak with a 20 dB/s fall, and
/// a VU reading (AES17 RMS with `VUBallistics`) for needles. Gain reduction shows a deeper
/// reduction at once and falls back at 30 dB/s (`ChannelMeter.grBallistics`). A pitch tracker's
/// frequency is passed on to a hundredth of a cent.
final class ModuleMeter: ObservableObject {
    private(set) var outputDecibels: Double = -90
    private(set) var vuDecibels: Double = -90
    private(set) var gainReductionDecibels: Double = 0
    private(set) var effectiveWet: Double = 1
    private(set) var detectedHz: Double = 0
    private(set) var referenceHz: Double = 440
    private(set) var readout: Double = 0
    /// Each channel's output peak with the same fall as `outputDecibels` (AUTO PAN's two meters).
    private(set) var leftDecibels: Double = -90
    private(set) var rightDecibels: Double = -90
    /// What the faces' needles read, each through a VU movement (`VUBallistics`): the gain
    /// reduction in dB, the readout taken as dB (OVER's DRIVE) and the readout taken as a
    /// linear peak, in VU (PRE AMP's INPUT VU).
    private(set) var grNeedle: Double = 0
    private(set) var readoutDBNeedle: Double = -90
    private(set) var readoutPeakVU: Double = -90
    /// The output in VU (0 VU = -18 dBFS sine): `vuDecibels` on the VU scale.
    var vu: Double { vuDecibels <= -90 ? -90 : vuDecibels + 18 }
    /// Which clock frames this meter redraws on (MeterPace), and a change still unshown.
    var phase = 0
    private var unshown = false
    private var vuMovement = VUBallistics()
    /// The reduction needle moves as 1 - (gain), so it rests on its pin (0) like the others.
    private var grMovement = VUBallistics(), readoutDBMovement = VUBallistics(), readoutPeakMovement = VUBallistics()
    private var lastRMS = 0.0, lastGR = 0.0
    private var staleSeconds = 0.0

    /// True when the tracker's new reading differs from the shown one by more than 0.01 cent
    /// (a fixed step in Hz was 10 cents wide on a low E string). Pure, checked by the self-test.
    static func pitchMoved(from old: Double, to new: Double) -> Bool {
        if (old > 0) != (new > 0) { return true }
        guard old > 0, new > 0 else { return false }
        return abs(1200 * log2(new / old)) > 0.01
    }

    /// A peak reading with the meters' fall, moved only when it changed visibly.
    private static func fall(_ shown: Double, _ peak: Float, fresh: Bool, dt: Double) -> Double {
        let pk = fresh ? Gain.decibels(fromLinear: Double(peak)) : -90
        let next = pk >= shown ? pk : max(shown - ChannelMeter.releaseDecibelsPerSecond * dt, max(pk, -90))
        return abs(next - shown) > 0.05 || (next <= -90 && shown > -90) ? max(next, -90) : shown
    }

    func apply(_ t: ModuleTelemetry, dt: Double, fresh: Bool, publish: Bool = true) {
        var hz = detectedHz, ref = referenceHz, ro = readout
        var gr = gainReductionDecibels, wet = effectiveWet, v = vuDecibels
        var grN = grNeedle, roN = readoutDBNeedle, rpN = readoutPeakVU
        if fresh {
            if ModuleMeter.pitchMoved(from: hz, to: Double(t.detectedHz)) { hz = Double(t.detectedHz) }
            if abs(Double(t.referenceHz) - ref) > 0.001 { ref = Double(t.referenceHz) }
            if abs(Double(t.readout) - ro) > 0.005 { ro = Double(t.readout) }
        }
        let out = ModuleMeter.fall(outputDecibels, max(t.peakLeft, t.peakRight), fresh: fresh, dt: dt)
        let lc = ModuleMeter.fall(leftDecibels, t.peakLeft, fresh: fresh, dt: dt)
        let rc = ModuleMeter.fall(rightDecibels, t.peakRight, fresh: fresh, dt: dt)
        // VU: the period's RMS held between audio periods (up to 0.15 s), like the channel VUs;
        // the reduction is held the same way for its needle.
        if fresh && t.sampleCount > 0 {
            lastRMS = Double((t.sumSquares / Float(t.sampleCount)).squareRoot()) * VUBallistics.aes17
            lastGR = Double(max(0, t.gainReductionDecibels))
            staleSeconds = 0
        } else {
            staleSeconds += dt
            if staleSeconds > 0.15 { lastRMS = 0; lastGR = 0 }
        }
        vuMovement.step(toward: lastRMS, dt: dt)
        let nv = vuMovement.decibels
        if abs(nv - v) > 0.1 || (nv <= -90 && v > -90) { v = nv }
        let ng = ChannelMeter.grBallistics(current: gainReductionDecibels, incoming: fresh ? Double(t.gainReductionDecibels) : nil, dt: dt)
        if abs(ng - gr) >= 0.05 || (ng == 0 && gr != 0) { gr = ng }
        // The needles.
        grMovement.step(toward: 1 - Gain.linear(fromDecibels: -lastGR), dt: dt)
        let ngN = -Gain.decibels(fromLinear: max(1 - min(grMovement.level, 0.999_999), 1e-6))
        if abs(ngN - grN) > 0.03 || (ngN < 0.03 && grN != 0) { grN = ngN < 0.03 ? 0 : ngN }
        readoutDBMovement.step(toward: Gain.linear(fromDecibels: min(ro, 40)), dt: dt)
        let nro = readoutDBMovement.decibels
        if abs(nro - roN) > 0.05 || (nro <= -90 && roN > -90) { roN = nro }
        readoutPeakMovement.step(toward: max(0, ro), dt: dt)
        let nrp = readoutPeakMovement.level <= 0 ? -90 : Gain.decibels(fromLinear: readoutPeakMovement.level) + 18
        if abs(nrp - rpN) > 0.05 || (nrp <= -90 && rpN > -90) { rpN = max(nrp, -90) }
        if fresh {
            let w = Double(t.effectiveWet)
            if abs(w - wet) > 0.01 { wet = w }
        }
        guard hz != detectedHz || ref != referenceHz || ro != readout || out != outputDecibels
                || gr != gainReductionDecibels || wet != effectiveWet || v != vuDecibels
                || lc != leftDecibels || rc != rightDecibels || grN != grNeedle || roN != readoutDBNeedle || rpN != readoutPeakVU else {
            if unshown && publish { unshown = false; objectWillChange.send() }
            return
        }
        if publish { objectWillChange.send() }
        unshown = !publish
        detectedHz = hz; referenceHz = ref; readout = ro
        outputDecibels = out; gainReductionDecibels = gr; effectiveWet = wet; vuDecibels = v
        leftDecibels = lc; rightDecibels = rc; grNeedle = grN; readoutDBNeedle = roN; readoutPeakVU = rpN
    }
}
