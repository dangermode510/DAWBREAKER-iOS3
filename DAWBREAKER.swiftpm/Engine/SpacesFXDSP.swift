// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// The insert and the control-room monitor use the same filter and crossfade implementation.
/// A finished plan crosses the kit mailbox; coefficient design never runs in render.
enum SpacesFX {
    static let typeID = SpacesRoom.effectTypeID
    static let roomNames = SpacesRoom.allCases.map(\.title)
    static let params: [KitParam] = [
        .steps("spaces.room", "SPACE", roomNames, 0),
        .knob("spaces.brightness", "BRIGHTNESS", -6, 6, 0, .decibels),
        .toggle("spaces.enabled", "MONITOR", on: true),
        .toggle("spaces.autoBypass", "EXPORT BYPASS", on: true)
    ]
    static let ix = KitIndex(params)
    static let room = ix["spaces.room"], brightness = ix["spaces.brightness"]
    static let enabled = ix["spaces.enabled"], autoBypass = ix["spaces.autoBypass"]

    final class PreparedPlan {
        let plan: SpacesPlan
        init(_ plan: SpacesPlan) { self.plan = plan }
    }
}

final class SpacesFXDSP: KitEffectDSP {
    private let monitor = SpacesMonitor()
    private var sampleRate = 48_000.0
    var latencySamples: Int { 0 }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = sampleRate
    }

    /// The monitoring filter continues through transport changes; clearing its IIR memory
    /// while an output is audible would create a step at the next render block.
    func reset() {}

    func take(_ object: AnyObject) {
        guard let prepared = object as? SpacesFX.PreparedPlan else { return }
        monitor.set(prepared.plan, sampleRate: sampleRate)
    }

    func process(_ block: StereoBlock, _ values: KitValues) {
        guard !(RenderContext.offline && values.on(SpacesFX.autoBypass)) else { return }
        monitor.render(block.left, block.right, frames: block.frames, sampleRate: sampleRate)
    }
}
