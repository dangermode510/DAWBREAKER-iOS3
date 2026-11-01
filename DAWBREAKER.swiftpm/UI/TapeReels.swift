// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Adapted from the DAWBREAKER Reel Animation package (Native/DATapeReels.swift).
import QuartzCore
import SwiftUI
import UIKit

// MARK: - The two loaded reels on the Projects deck
//
// A transparent Core Animation overlay laid exactly over the deck faceplate art
// (TapeDeckPlate, 890 × 580, cropped from the approved 1448 × 1086 mockup at x 516, y 88).
// Only the reel faces, their NAB adapters and the left reel's paper label turn; the spindle
// caps, rims, deck, tape path and meters stay put. Motion follows the transport state (never
// audio level or BPM): both reels turn the same way at speeds set by their tape-pack radii,
// with an exponential run-up and coast integrated over elapsed time, so the phase never jumps.
// The display link runs only while the reels are moving, the deck is visible, the scene is
// active and Reduce Motion is off; it is invalidated when the view goes away.

enum DATapeTransport: Equatable { case stopped, playing, rewinding, fastForwarding }

enum TapeArt {
    /// Asset catalog first; then any bundle (Swift Playgrounds builds) as a fallback.
    static func image(_ name: String) -> UIImage? {
        if let i = UIImage(named: name) { return i }
        for b in Bundle.allBundles + Bundle.allFrameworks {
            if let i = UIImage(named: name, in: b, with: nil) { return i }
        }
        return nil
    }
}

struct DATapeReels: UIViewRepresentable {
    var transport: DATapeTransport
    var progress: Double = 0.35
    var tapeSpeedIPS: Double = 7.5
    var isVisible: Bool = true
    var label: String

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIView(context: Context) -> DATapeReelsUIView { DATapeReelsUIView(frame: .zero) }

    func updateUIView(_ view: DATapeReelsUIView, context: Context) {
        view.configure(transport: transport, progress: progress, tapeSpeedIPS: tapeSpeedIPS,
                       enabled: isVisible && scenePhase == .active && !reduceMotion, label: label)
    }

    static func dismantleUIView(_ view: DATapeReelsUIView, coordinator: ()) { view.shutdown() }
}

private struct DAReelRotor {
    var angle: Double = 0
    var velocity: Double = 0

    mutating func advance(target: Double, dt: Double, timeConstant: Double) {
        guard dt > 0, dt.isFinite else { return }
        let decay = exp(-dt / timeConstant)
        angle += target * dt + (velocity - target) * timeConstant * (1 - decay)
        angle.formTruncatingRemainder(dividingBy: 2 * .pi)
        if angle < 0 { angle += 2 * .pi }
        velocity = target + (velocity - target) * decay
        if target == 0 && abs(velocity) < 0.002 { velocity = 0 }
    }
}

/// Weak display-link target: no view ↔ display-link retain cycle.
private final class DAReelDisplayTarget: NSObject {
    weak var owner: DATapeReelsUIView?
    init(owner: DATapeReelsUIView) { self.owner = owner }
    @objc func frame(_ link: CADisplayLink) {
        guard let owner else { link.invalidate(); return }
        owner.advance(link)
    }
}

final class DATapeReelsUIView: UIView {
    // Deck-plate coordinates (the 1448 × 1086 design shifted by the crop origin 516, 88).
    static let artSize = CGSize(width: 890, height: 580)
    private let artSize = DATapeReelsUIView.artSize
    private let leftCenter = CGPoint(x: 731 - 516, y: 308 - 88)
    private let rightCenter = CGPoint(x: 1183 - 516, y: 308 - 88)
    private let reelSide: CGFloat = 428
    private let visibleRadius: CGFloat = 203
    private let artRoot = CALayer()
    private let leftRotor = CALayer()
    private let rightRotor = CALayer()
    private let labelText = CATextLayer()

    private var transport: DATapeTransport = .stopped
    private var progress: Double = 0.35
    private var tapeSpeedIPS: Double = 7.5
    private var enabled = true
    private var hasArtwork = false
    private var left = DAReelRotor()
    private var right = DAReelRotor()
    private var displayLink: CADisplayLink?
    private var previousTimestamp: CFTimeInterval?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        clipsToBounds = true
        layer.addSublayer(artRoot)
        buildArtwork()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private func withoutAnimations(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    private func buildArtwork() {
        guard let reel = TapeArt.image("TapeReelFace")?.cgImage,
              let plate = TapeArt.image("TapeDeckPlate")?.cgImage else { return }
        hasArtwork = true
        withoutAnimations {
            artRoot.bounds = CGRect(origin: .zero, size: artSize)
            buildReel(leftRotor, center: leftCenter, phase: 70 * .pi / 180, reel: reel, plate: plate, hasLabel: true)
            buildReel(rightRotor, center: rightCenter, phase: 0, reel: reel, plate: plate, hasLabel: false)
        }
    }

    private func buildReel(_ rotor: CALayer, center: CGPoint, phase: CGFloat, reel: CGImage, plate: CGImage, hasLabel: Bool) {
        let half = reelSide / 2
        rotor.bounds = CGRect(x: 0, y: 0, width: reelSide, height: reelSide)
        rotor.position = center
        let circularMask = CAShapeLayer()
        circularMask.frame = rotor.bounds
        circularMask.path = UIBezierPath(ovalIn: CGRect(x: half - visibleRadius, y: half - visibleRadius,
                                                         width: 2 * visibleRadius, height: 2 * visibleRadius)).cgPath
        rotor.mask = circularMask

        let face = CALayer()
        face.bounds = CGRect(x: 0, y: 0, width: CGFloat(reel.width), height: CGFloat(reel.height))
        // Measured axle pivot (622, 621): not the PNG's canvas centre.
        face.anchorPoint = CGPoint(x: 622 / CGFloat(reel.width), y: 621 / CGFloat(reel.height))
        face.position = CGPoint(x: half, y: half)
        face.contents = reel
        face.contentsGravity = .resize
        face.minificationFilter = .trilinear
        face.magnificationFilter = .linear
        let scale: CGFloat = 212 / 580
        face.transform = CATransform3DScale(CATransform3DMakeRotation(phase, 0, 0, 1), scale, scale, 1)
        rotor.addSublayer(face)

        if hasLabel {
            // The selected project's paper label, stuck to the left reel so it turns with it.
            // Same place, size and slant as the approved label (621, 126 · 183 × 101 · ≈ −12.8°).
            let paper = CAGradientLayer()
            paper.bounds = CGRect(x: 0, y: 0, width: 170, height: 58)
            paper.position = CGPoint(x: 621 + 92 - (center.x + 516) + half, y: 126 + 47 - (center.y + 88) + half)
            paper.colors = [UIColor(red: 0.93, green: 0.87, blue: 0.72, alpha: 1).cgColor,
                            UIColor(red: 0.86, green: 0.78, blue: 0.60, alpha: 1).cgColor]
            paper.startPoint = CGPoint(x: 0, y: 0); paper.endPoint = CGPoint(x: 1, y: 1)
            paper.borderColor = UIColor(red: 0.62, green: 0.52, blue: 0.36, alpha: 0.5).cgColor
            paper.borderWidth = 1
            paper.shadowColor = UIColor.black.cgColor
            paper.shadowOpacity = 0.35
            paper.shadowRadius = 2
            paper.shadowOffset = CGSize(width: 1, height: 2)
            paper.transform = CATransform3DMakeRotation(-12.8 * .pi / 180, 0, 0, 1)
            labelText.frame = paper.bounds.insetBy(dx: 8, dy: 6)
            labelText.font = UIFont(name: "Noteworthy-Bold", size: 18) ?? UIFont.boldSystemFont(ofSize: 18)
            labelText.fontSize = 18
            labelText.foregroundColor = UIColor(red: 0.13, green: 0.11, blue: 0.09, alpha: 1).cgColor
            labelText.alignmentMode = .center
            labelText.isWrapped = true
            labelText.truncationMode = .end
            labelText.contentsScale = UIScreen.main.scale * 2
            paper.addSublayer(labelText)
            rotor.addSublayer(paper)
        }
        artRoot.addSublayer(rotor)

        // Studio-light reflection stays still while the face turns under it.
        let reflection = CAGradientLayer()
        reflection.frame = CGRect(x: center.x - visibleRadius, y: center.y - visibleRadius, width: 2 * visibleRadius, height: 2 * visibleRadius)
        reflection.colors = [UIColor.white.withAlphaComponent(0.045).cgColor, UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.045).cgColor]
        reflection.locations = [0, 0.5, 1]
        reflection.startPoint = CGPoint(x: 0, y: 0)
        reflection.endPoint = CGPoint(x: 1, y: 1)
        reflection.cornerRadius = visibleRadius
        reflection.masksToBounds = true
        artRoot.addSublayer(reflection)

        // The spindle cap is fixed (cropped from the deck art); the adapter behind it turns.
        let capRadius: CGFloat = 18
        let cap = CALayer()
        cap.frame = CGRect(x: center.x - capRadius, y: center.y - capRadius, width: 2 * capRadius, height: 2 * capRadius)
        cap.contents = plate
        cap.contentsGravity = .resize
        cap.contentsRect = CGRect(x: (center.x - capRadius) / artSize.width, y: (center.y - capRadius) / artSize.height,
                                  width: 2 * capRadius / artSize.width, height: 2 * capRadius / artSize.height)
        cap.cornerRadius = capRadius
        cap.masksToBounds = true
        artRoot.addSublayer(cap)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = min(bounds.width / artSize.width, bounds.height / artSize.height)
        withoutAnimations {
            artRoot.position = CGPoint(x: bounds.midX, y: bounds.midY)
            artRoot.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        synchronizeClock()
    }

    func configure(transport: DATapeTransport, progress: Double, tapeSpeedIPS: Double, enabled: Bool, label: String) {
        self.transport = transport
        self.progress = progress.isFinite ? min(1, max(0, progress)) : 0.35
        self.tapeSpeedIPS = tapeSpeedIPS.isFinite ? max(0, tapeSpeedIPS) : 7.5
        self.enabled = enabled
        let text = label.uppercased()
        if (labelText.string as? String) != text {
            withoutAnimations { labelText.string = text }
        }
        synchronizeClock()
    }

    private var settled: Bool { left.velocity == 0 && right.velocity == 0 }

    private func synchronizeClock() {
        guard window != nil, hasArtwork else { shutdown(); return }
        guard enabled else {
            left.velocity = 0; right.velocity = 0
            displayLink?.isPaused = true
            previousTimestamp = nil
            return
        }
        if (transport == .stopped || tapeSpeedIPS == 0) && settled {
            displayLink?.isPaused = true
            previousTimestamp = nil
            return
        }
        if displayLink == nil {
            let target = DAReelDisplayTarget(owner: self)
            let link = CADisplayLink(target: target, selector: #selector(DAReelDisplayTarget.frame(_:)))
            link.preferredFramesPerSecond = 60
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        if displayLink?.isPaused == true { previousTimestamp = nil }
        displayLink?.isPaused = false
    }

    fileprivate func advance(_ link: CADisplayLink) {
        guard enabled, window != nil else { synchronizeClock(); return }
        let now = link.targetTimestamp
        guard let previous = previousTimestamp else { previousTimestamp = now; return }
        previousTimestamp = now
        let dt = now - previous
        guard dt > 0, dt.isFinite else { return }
        // Tape-pack radii (inches): hub² = 4, full pack 4.5 in. ω = v / r.
        let innerSquared = 4.0
        let windingArea = 4.5 * 4.5 - innerSquared
        let leftRadius = sqrt(innerSquared + windingArea * (1 - progress))
        let rightRadius = sqrt(innerSquared + windingArea * progress)
        let speed: Double
        switch transport {
        case .stopped: speed = 0
        case .playing: speed = -tapeSpeedIPS
        case .rewinding: speed = tapeSpeedIPS * 6
        case .fastForwarding: speed = -tapeSpeedIPS * 6
        }
        let tc = transport == .stopped ? 0.28 : 0.18
        left.advance(target: speed / leftRadius, dt: dt, timeConstant: tc)
        right.advance(target: speed / rightRadius, dt: dt, timeConstant: tc)
        withoutAnimations {
            leftRotor.transform = CATransform3DMakeRotation(CGFloat(left.angle), 0, 0, 1)
            rightRotor.transform = CATransform3DMakeRotation(CGFloat(right.angle), 0, 0, 1)
        }
        if (transport == .stopped || tapeSpeedIPS == 0) && settled { synchronizeClock() }
    }

    func shutdown() {
        displayLink?.invalidate()
        displayLink = nil
        previousTimestamp = nil
        left.velocity = 0
        right.velocity = 0
    }
}
