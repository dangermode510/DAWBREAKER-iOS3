// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreMotion)
import CoreMotion
#endif

// MARK: - Head tracking (AirPods and other headphones with motion sensors)
//
// Settings › Audio › Immersive › Head Tracking, with binaural monitoring: the headphones'
// attitude turns the binaural render (Engine/BinauralRenderer.swift) the other way, so the mix
// stays in the room while the head moves. RECENTER makes where you face now the front. The
// readings arrive on the main queue and go to the engine through its mailbox.

final class HeadTracker {
    /// yaw (+ = turned left), pitch (+ = looking up), roll (+ = right ear down), radians.
    var onChange: ((Double, Double, Double) -> Void)?
    /// The headphones are sending motion right now.
    private(set) var receiving = false
    private(set) var running = false
    private var zeroYaw = 0.0
    private var lastYaw = 0.0
    #if canImport(CoreMotion)
    private let manager = CMHeadphoneMotionManager()
    #endif

    /// Headphones with motion (and the app may read it).
    var isAvailable: Bool {
        #if canImport(CoreMotion)
        return manager.isDeviceMotionAvailable
        #else
        return false
        #endif
    }

    func start() {
        guard !running else { return }
        #if canImport(CoreMotion)
        guard manager.isDeviceMotionAvailable else { return }
        running = true
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let m = motion else { return }
            self.receiving = true
            self.lastYaw = m.attitude.yaw
            var yaw = m.attitude.yaw - self.zeroYaw
            if yaw > Double.pi { yaw -= 2 * Double.pi } else if yaw < -Double.pi { yaw += 2 * Double.pi }
            self.onChange?(yaw, m.attitude.pitch, m.attitude.roll)
        }
        #endif
    }

    func stop() {
        guard running else { return }
        #if canImport(CoreMotion)
        manager.stopDeviceMotionUpdates()
        #endif
        running = false
        receiving = false
        onChange?(0, 0, 0)
    }

    /// Where the head faces now becomes the front.
    func recenter() { zeroYaw = lastYaw }
}
