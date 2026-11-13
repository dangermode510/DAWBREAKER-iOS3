// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import UIKit

// MARK: - Freeze watch: the screen stopped (main thread blocked for seconds)
//
// The display clock ticks on the main thread at least ten times a second while the app is in
// front. A watchdog on its own thread looks every half second; when the ticks have stopped for
// `FreezeRule.seconds` (Model/Timeline.swift) it writes down how long the screen has been stuck
// and what was moving or opening just before, and keeps the time up to date until the screen
// moves again. The record is kept on this iPad, so it is there after the app is closed and
// opened again: Settings › General › Smoothness › Last Freeze. Nothing runs on the audio thread.

final class FreezeWatch {
    static let shared = FreezeWatch()
    private static let key = "DAWBREAKER.LastFreeze.v1"

    private let lock = NSLock()
    /// Guarded by `lock`: the main thread's last tick (uptime), what last moved, playing.
    private var beat: Double = 0
    private var area: FrameArea? = nil
    private var kind = ""
    private var marked: Double = -1_000
    private var playing = false
    private var active = false
    private var timer: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        // Control Center, a call, the app switcher: the display link may stop; that is no freeze.
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.pause()
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.resume()
        })
        // ScrollMotion tells it what started moving (a scroll, a window), at the moment it starts.
        ScrollMotion.onMark = { [weak self] area, kind in self?.mark(area, kind: kind) }
    }

    /// Main thread: the display clock started (app in front).
    func resume() {
        lock.lock(); beat = ProcessInfo.processInfo.systemUptime; active = true; lock.unlock()
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        t.schedule(deadline: .now() + 0.5, repeating: 0.5)
        t.setEventHandler { [weak self] in self?.look() }
        t.resume()
        timer = t
    }

    /// Main thread: the display clock stopped (app in the background) or the app went inactive.
    func pause() {
        lock.lock(); active = false; lock.unlock()
    }

    /// Main thread, every display clock tick.
    func tick(playing: Bool) {
        lock.lock(); beat = ProcessInfo.processInfo.systemUptime; self.playing = playing; lock.unlock()
    }

    /// Main thread: a scroll or a window move started.
    private func mark(_ area: FrameArea, kind: String) {
        let name = MotionSpec.Kind(rawValue: kind)?.smoothnessName ?? kind
        lock.lock(); self.area = area; self.kind = name; marked = ProcessInfo.processInfo.systemUptime; lock.unlock()
    }

    /// The watchdog's look (its own thread).
    private func look() {
        lock.lock()
        let now = ProcessInfo.processInfo.systemUptime
        let stuck = active && beat > 0 ? now - beat : 0
        let doing = FreezeRule.doing(area: area, kind: kind, sinceMove: max(0, beat - marked))
        let playing = self.playing
        lock.unlock()
        guard stuck >= FreezeRule.seconds else { return }
        let record = FreezeRecord(seconds: stuck, doing: doing, playing: playing, at: Date(timeIntervalSinceNow: -stuck))
        if let data = try? JSONEncoder().encode(record) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    /// The last freeze on this iPad, if any.
    static var last: FreezeRecord? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(FreezeRecord.self, from: $0) }
    }

    static func forget() { UserDefaults.standard.removeObject(forKey: key) }
}
