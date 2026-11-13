// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - A display-rate redraw that rests when nothing moves
//
// A meter, scope or playhead layer that redraws every display frame costs a frame's work even
// when it shows silence, for as long as its window is open (and a window left open while you
// scroll the Tracks area takes frames from the scroll). `RestingTimeline` is the
// `TimelineView(.animation)` those layers use instead: it redraws every frame while `moving`
// says something is changing, keeps going for `settle` seconds after it stops (meters fall,
// holds glide down, the last trace flattens), then pauses on that last, resting picture. While
// it rests it asks `moving` a few times a second (`RestingPace.wakeEvery`) and goes back to
// full rate the moment there is something to show again. A layer that has to catch one short
// event (the Quick Sampler's trigger flash) passes a quicker `wakeEvery`, at most 30 a second.
//
// `moving` reads the layer's values for the moment it is asked (the redraw asks after it has
// read them for the frame, so it sees the same numbers the picture does; while resting it is
// the only reader). It must be cheap and must not allocate.

/// The rest rules (pure, R RESTING TIMELINE).
enum RestingPace {
    /// Seconds a layer keeps redrawing after its last movement.
    static let settle: Double = 1
    /// While resting, how often the layer checks for movement (5 times a second: a meter
    /// lights within a fifth of a second of a sound).
    static let wakeEvery: Double = 0.2

    /// Whether a layer that last moved at `lastMove` may rest at `now`.
    static func mayRest(now: Double, lastMove: Double, settle: Double = settle) -> Bool {
        now - lastMove >= settle
    }

    /// A layer that must answer a single short event at once (a sampler's trigger flash) may
    /// look more often, but never more than 30 times a second nor less than `wakeEvery`.
    static func probe(_ every: Double) -> Double {
        every.isFinite ? min(max(every, 1.0 / 30), wakeEvery) : wakeEvery
    }
}

/// When the layer last saw movement (a reference: the redraw writes it without changing view
/// state, so it never causes a redraw of its own).
final class RestingClock {
    var lastMove = -Double.infinity
}

struct RestingTimeline<Content: View>: View {
    let minimumInterval: Double?
    let settle: Double
    let wakeEvery: Double
    let moving: () -> Bool
    let content: (Date) -> Content
    @State private var resting = false
    @State private var clock = RestingClock()

    init(minimumInterval: Double? = nil, settle: Double = RestingPace.settle, wakeEvery: Double = RestingPace.wakeEvery,
         moving: @escaping () -> Bool, @ViewBuilder content: @escaping (Date) -> Content) {
        self.minimumInterval = minimumInterval
        self.settle = settle
        self.wakeEvery = RestingPace.probe(wakeEvery)
        self.moving = moving
        self.content = content
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: minimumInterval, paused: resting)) { tl in
            let now = tl.date.timeIntervalSinceReferenceDate
            content(tl.date)
                .onChange(of: settled(now)) { quiet in if quiet && !resting { resting = true } }
        }
        .overlay {
            if resting {
                // Resting: a slow look for movement, nothing drawn.
                TimelineView(.periodic(from: .now, by: wakeEvery)) { tl in
                    Color.clear
                        .allowsHitTesting(false)
                        .onChange(of: tl.date) { d in
                            if moving() { clock.lastMove = d.timeIntervalSinceReferenceDate; resting = false }
                        }
                }
            }
        }
    }

    /// Reads `moving` for this frame (after `content` read its values) and whether the layer has
    /// been still long enough to rest.
    private func settled(_ now: Double) -> Bool {
        // The first frame counts as movement, so a layer that opens on silence still draws for
        // `settle` seconds and its rest is a change the view sees.
        if moving() || clock.lastMove == -.infinity { clock.lastMove = now }
        return RestingPace.mayRest(now: now, lastMove: clock.lastMove, settle: settle)
    }
}
