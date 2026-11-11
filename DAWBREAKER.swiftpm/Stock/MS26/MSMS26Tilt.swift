// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Combine
import CoreMotion
import SwiftUI
import UIKit

// MARK: - Tilt (the iPad's gravity)
//
// Tilt the iPad and the patch cords swing toward the low side, and the knob shadows slide the
// way a real panel's would under a ceiling light. Leaning the screen back (the Magic Keyboard
// hinge, or closing it flat) lays the cords down on the panel and pulls their shadows in;
// standing it up lets them hang and throws the shadows long. Move or bump the iPad and the
// cords wiggle, lagging behind like real weighted cords. Off by default; Settings > Motion turns it on.
//
// Speed and battery: one motion reader for the whole app (and one for the plug-in), 30 times
// a second (15 in Low Power Mode), only while a faceplate is on screen and the app or the
// host is in front. It is smoothed, so a hand holding the iPad doesn't make anything shiver,
// and small changes are not passed on, so an iPad lying still redraws nothing.
// No permission is needed: device motion is not one of the sensors iOS asks about.

/// Where gravity points, seen on the screen.
struct MS26TiltState: Equatable {
    /// Gravity in screen directions (x right, y down), in g. (0, 1) is an iPad standing
    /// upright, (0, 0) is one lying flat. This is also what MS26 uses with tilt off.
    var gravity = CGVector(dx: 0, dy: 1)
    /// How far the light has moved from its usual place, -1 ... 1 each way: shadows move
    /// this way. Zero with tilt off, and at the usual playing angle, so the approved
    /// faceplate looks exactly as it always has until you tilt.
    var light = CGVector.zero
    /// The iPad being moved (not tilted), in screen directions, in g: cords lag behind it
    /// and wiggle. Zero while it is held still.
    var jolt = CGVector.zero

    static let rest = MS26TiltState()
}

final class MS26Tilt {
    static let shared = MS26Tilt()
    /// v2: off by default (v1 was on by default), so every iPad starts with tilt off.
    static let storageKey = "MS26.TiltMotion.v2"

    /// The setting (off unless turned on in Settings). Reduce Motion also turns it off.
    static var isEnabled: Bool {
        (UserDefaults.standard.object(forKey: storageKey) as? Bool ?? false) && !UIAccessibility.isReduceMotionEnabled
    }

    /// The latest smoothed state; `changes` sends it whenever it moves enough to see.
    private(set) var state = MS26TiltState.rest
    let changes = PassthroughSubject<MS26TiltState, Never>()

    private let motion = CMMotionManager()
    private var watchers = 0
    private var inBackground = false
    private var running = false
    private var smoothed = CGVector(dx: 0, dy: 1)
    private var sent = MS26TiltState.rest
    private var anchors = NSHashTable<UIView>.weakObjects()
    private var observers: [NSObjectProtocol] = []

    private var smoothedJolt = CGVector.zero

    /// Gravity's downward part at the usual playing angle (iPad on a stand). Shadows sit
    /// exactly where the faceplate art has them here; `hingeRange` above it they are at
    /// their longest (screen upright), and as far below it at their shortest (lying flat).
    private static let restingDown: CGFloat = 0.55
    private static let hingeRange: CGFloat = 0.45

    private init() {
        let center = NotificationCenter.default
        // The app's own notifications by name (the plug-in can't name UIApplication), plus
        // the host's: a plug-in sees the host app go to the background through these.
        let away: [Notification.Name] = [Notification.Name("UIApplicationDidEnterBackgroundNotification"),
                                         .NSExtensionHostDidEnterBackground]
        let back: [Notification.Name] = [Notification.Name("UIApplicationWillEnterForegroundNotification"),
                                         .NSExtensionHostWillEnterForeground]
        for name in away {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.inBackground = true
                self?.refresh()
            })
        }
        for name in back {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.inBackground = false
                self?.refresh()
            })
        }
        let settings: [Notification.Name] = [UIAccessibility.reduceMotionStatusDidChangeNotification,
                                             .NSProcessInfoPowerStateDidChange]
        for name in settings {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            })
        }
    }

    // MARK: on screen / off screen

    /// A faceplate came on screen. `view` is in its window, so MS26 can tell which way
    /// up the screen is.
    fileprivate func attach(_ view: UIView) {
        anchors.add(view)
        watchers += 1
        refresh()
    }

    fileprivate func detach(_ view: UIView) {
        anchors.remove(view)
        watchers = max(0, watchers - 1)
        refresh()
    }

    /// Starts or stops the motion reader to match the setting, the screen and the app state.
    func refresh() {
        let want = watchers > 0 && !inBackground && Self.isEnabled
        if want {
            start()
        } else {
            stop()
        }
    }

    private func start() {
        let interval = ProcessInfo.processInfo.isLowPowerModeEnabled ? 1.0 / 15.0 : 1.0 / 30.0
        motion.deviceMotionUpdateInterval = interval
        motion.accelerometerUpdateInterval = interval
        guard !running else { return }
        if motion.isDeviceMotionAvailable {
            running = true
            motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
                guard let data else { return }
                self?.take(x: data.gravity.x, y: data.gravity.y,
                           moveX: data.userAcceleration.x, moveY: data.userAcceleration.y)
            }
        } else if motion.isAccelerometerAvailable {
            // No gyroscope: the accelerometer, smoothed below, is gravity plus a little shake.
            running = true
            motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
                guard let a = data?.acceleration else { return }
                self?.take(x: a.x, y: a.y)
            }
        }
        // No motion sensor at all (the simulator): everything stays at rest.
    }

    private func stop() {
        if running {
            motion.stopDeviceMotionUpdates()
            motion.stopAccelerometerUpdates()
            running = false
        }
        smoothed = MS26TiltState.rest.gravity
        smoothedJolt = .zero
        if sent != .rest { publish(.rest) }
    }

    // MARK: readings

    /// One reading, in the device's own axes (x toward its right edge, y toward its top,
    /// held in portrait).
    private func take(x: Double, y: Double, moveX: Double = 0, moveY: Double = 0) {
        let g = screenGravity(x: CGFloat(x), y: CGFloat(y))
        // About a tenth of a second of smoothing: no shiver from a hand, but the cords and
        // shadows move with the iPad, not after it.
        smoothed.dx += (g.dx - smoothed.dx) * 0.3
        smoothed.dy += (g.dy - smoothed.dy) * 0.3
        // Movement: a hand holding the iPad shakes by about 0.01 g, so less than that is
        // ignored, and the rest is lightly smoothed.
        let m = screenGravity(x: CGFloat(moveX), y: CGFloat(moveY))
        let shake = hypot(m.dx, m.dy)
        let kept = shake > 0.015 ? (shake - 0.015) / shake : 0
        smoothedJolt.dx += (m.dx * kept - smoothedJolt.dx) * 0.5
        smoothedJolt.dy += (m.dy * kept - smoothedJolt.dy) * 0.5
        if abs(smoothedJolt.dx) + abs(smoothedJolt.dy) < 0.004 { smoothedJolt = .zero }
        let next = MS26TiltState(
            gravity: smoothed,
            light: CGVector(dx: clamp(smoothed.dx * 1.4),
                            dy: clamp((smoothed.dy - Self.restingDown) / Self.hingeRange)),
            jolt: smoothedJolt)
        // Pass on only what you could see: an iPad lying still costs no redraws.
        let turned = abs(next.gravity.dx - sent.gravity.dx) + abs(next.gravity.dy - sent.gravity.dy)
        let moved = abs(next.jolt.dx - sent.jolt.dx) + abs(next.jolt.dy - sent.jolt.dy)
        if turned > 0.004 || moved > 0.006 || (next.jolt == .zero && sent.jolt != .zero) {
            publish(next)
        }
    }

    private func publish(_ next: MS26TiltState) {
        state = next
        sent = next
        changes.send(next)
    }

    /// Device axes to screen axes for the way the screen is turned.
    private func screenGravity(x: CGFloat, y: CGFloat) -> CGVector {
        let anchor = anchors.allObjects.first { $0.window != nil }
        switch anchor?.window?.windowScene?.interfaceOrientation ?? .landscapeRight {
        case .portrait: return CGVector(dx: x, dy: -y)
        case .portraitUpsideDown: return CGVector(dx: -x, dy: y)
        case .landscapeLeft: return CGVector(dx: y, dy: x)
        default: return CGVector(dx: -y, dy: -x)          // landscapeRight
        }
    }

    private func clamp(_ v: CGFloat) -> CGFloat { min(max(v, -1), 1) }
}

// MARK: - Screen presence

/// An invisible view that turns the motion reader on while it is in a window. Put one in
/// each faceplate: when no faceplate is on screen, the reader is off.
struct MS26TiltAnchor: UIViewRepresentable {
    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) {}

    final class AnchorView: UIView {
        private var attached = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil && !attached {
                attached = true
                MS26Tilt.shared.attach(self)
            } else if window == nil && attached {
                attached = false
                MS26Tilt.shared.detach(self)
            }
        }
    }
}

// MARK: - Knob shadows

/// A soft shadow under each faceplate knob that slides with the light as the iPad tilts.
/// The knob bodies and their own shadows are part of the faceplate picture; this layer only
/// adds the moving part around them, never on top of a knob, and is empty at rest, so the
/// Original and Platinum art are untouched.
struct MS26TiltKnobShadows: View {
    /// Knob centers and body radii, in panel coordinates.
    let knobs: [(center: CGPoint, radius: CGFloat)]
    @State private var light = CGVector.zero

    var body: some View {
        Canvas { context, size in
            let strength = min(1, hypot(light.dx, light.dy) * 2)
            guard strength > 0.02 else { return }
            // Never darken a knob body: everything here is clipped to outside the knobs.
            var outside = Path(CGRect(origin: .zero, size: size))
            for knob in knobs {
                outside.addEllipse(in: CGRect(x: knob.center.x - knob.radius, y: knob.center.y - knob.radius,
                                              width: knob.radius * 2, height: knob.radius * 2))
            }
            context.clip(to: outside, style: FillStyle(eoFill: true))
            for knob in knobs {
                let r = knob.radius
                // A soft disc the size of the knob, slid toward the light: outside the knob it
                // shows as a crescent on the low side, about 15 points at full tilt on a big
                // knob, and softer the further it is thrown.
                let reach = r * 0.5
                let c = CGPoint(x: knob.center.x + light.dx * reach, y: knob.center.y + light.dy * reach)
                let outer = r * (1.06 + 0.12 * strength)
                context.fill(
                    Path(ellipseIn: CGRect(x: c.x - outer, y: c.y - outer, width: outer * 2, height: outer * 2)),
                    with: .radialGradient(
                        Gradient(stops: [
                            .init(color: .black.opacity(0.46 * strength), location: 0.78),
                            .init(color: .black.opacity(0.18 * strength), location: 0.91),
                            .init(color: .clear, location: 1)
                        ]),
                        center: c, startRadius: 0, endRadius: outer))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { light = MS26Tilt.shared.state.light }
        .onReceive(MS26Tilt.shared.changes) { light = $0.light }
    }
}

/// The drop shadow of a control that isn't part of the faceplate picture (sequencer and
/// expanded router knob caps, the switch levers): its usual shadow, moved by the tilt by up
/// to `reach` points. Moves in small steps, so a page of these redraws only when the change
/// is visible.
struct MS26TiltCapShadow: ViewModifier {
    let opacity: Double
    let radius: CGFloat
    let x: CGFloat
    let y: CGFloat
    let reach: CGFloat
    @State private var step = CGVector.zero

    /// The defaults are the knob caps' shadow.
    init(opacity: Double = 0.8, radius: CGFloat = 3, x: CGFloat = 1, y: CGFloat = 3, reach: CGFloat = 6) {
        self.opacity = opacity
        self.radius = radius
        self.x = x
        self.y = y
        self.reach = reach
    }

    func body(content: Content) -> some View {
        content
            .shadow(color: .black.opacity(opacity), radius: radius,
                    x: x + step.dx * reach, y: max(0, y + step.dy * reach))
            .onAppear { step = Self.quantized(MS26Tilt.shared.state.light) }
            .onReceive(MS26Tilt.shared.changes) { state in
                let next = Self.quantized(state.light)
                if next != step { step = next }
            }
    }

    private static func quantized(_ v: CGVector) -> CGVector {
        CGVector(dx: (v.dx * 20).rounded() / 20, dy: (v.dy * 20).rounded() / 20)
    }
}
