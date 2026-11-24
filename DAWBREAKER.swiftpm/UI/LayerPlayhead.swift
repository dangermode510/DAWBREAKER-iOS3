// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import Combine

// MARK: - A playhead line on a Core Animation layer
//
// An editor's playhead (piano roll grid, velocity lane, audio editor) moves every display frame
// while the song plays. Drawn in SwiftUI, each frame re-ran a view body and its layout; here the
// line is a CALayer that the song position moves directly (the position box's publisher, on the
// main thread, inside a CATransaction with actions off). SwiftUI only updates the view when the
// scroll, the zoom or the colour changes. Takes no touches.
//
// The Tracks area's own playhead (UI/TracksRuler.swift PlayheadView) stays in SwiftUI: it is the
// one you grab and scrub, and its drag area has to move with it.

struct LayerPlayhead: UIViewRepresentable {
    /// The display clock's song position (`clock.position`); read here, never observed.
    let position: TransportPositionBox
    /// The beat at the view's left edge, and the zoom.
    let scrollBeats: Double
    let pointsPerBeat: Double
    var lineWidth: CGFloat = 1.5
    /// Where the line sits relative to the beat's x (−1 centres a 2 pt line on it).
    var xShift: CGFloat = 0
    /// true = a count-in's negative position is drawn at beat 0.
    var clampAtZero = false
    var color: Color
    /// A small down-pointing head over the line (the audio editor's ruler): its colour and the
    /// y of its top edge. nil = a plain line.
    var head: (color: Color, top: CGFloat)? = nil
    /// When set, position the line using the view's actual width divided by the
    /// clip's song-beat length. This lets tiny mixer clip tiles share the same
    /// transport-backed CALayer as the editor, without a per-strip GeometryReader
    /// or a per-frame SwiftUI update. Nil retains editor scroll/zoom behavior.
    var clipLengthBeats: Double? = nil

    func makeUIView(context: Context) -> PlayheadLineView { PlayheadLineView() }

    func updateUIView(_ view: PlayheadLineView, context: Context) {
        view.configure(PlayheadLineView.Look(scrollBeats: scrollBeats, pointsPerBeat: pointsPerBeat, lineWidth: lineWidth,
                                             xShift: xShift, clampAtZero: clampAtZero, color: UIColor(color),
                                             headColor: head.map { UIColor($0.color) }, headTop: head?.top ?? 0,
                                             clipLengthBeats: clipLengthBeats),
                       position: position)
    }
}

final class PlayheadLineView: UIView {
    struct Look {
        var scrollBeats = 0.0
        var pointsPerBeat = 1.0
        var lineWidth: CGFloat = 1.5
        var xShift: CGFloat = 0
        var clampAtZero = false
        var color = UIColor.white
        var headColor: UIColor? = nil
        var headTop: CGFloat = 0
        var clipLengthBeats: Double? = nil
    }

    /// The audio editor's head: 10 pt wide, 9 pt tall, its tip on the line.
    static let headSize = CGSize(width: 10, height: 9)

    private let line = CALayer()
    private let head = CAShapeLayer()
    private var look = Look()
    private weak var box: TransportPositionBox?
    private var watch: AnyCancellable?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = true
        layer.addSublayer(line)
        let s = Self.headSize
        let tip = CGMutablePath()
        tip.move(to: .zero)
        tip.addLine(to: CGPoint(x: s.width, y: 0))
        tip.addLine(to: CGPoint(x: s.width / 2, y: s.height))
        tip.closeSubpath()
        head.path = tip
        head.bounds = CGRect(origin: .zero, size: s)
        head.isHidden = true
        layer.addSublayer(head)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(_ look: Look, position: TransportPositionBox) {
        self.look = look
        if box !== position {
            box = position
            follow()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        line.backgroundColor = look.color.cgColor
        head.fillColor = look.headColor?.cgColor
        CATransaction.commit()
        place(position.value)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        follow()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let box { place(box.value) }
    }

    /// Follows the song position only while on screen.
    private func follow() {
        guard window != nil, let box else { watch = nil; return }
        watch = box.$value.sink { [weak self] t in self?.place(t) }
    }

    private func place(_ t: TransportTelemetry) {
        let beat = look.clampAtZero ? max(0, t.positionBeats) : t.positionBeats
        // Mixer previews are always exactly one clip wide; editors still use the
        // ordinary zoom in points/beat. Use the current layer bounds so resizing
        // the mixer strip stays sample-position accurate without SwiftUI churn.
        let scale = look.clipLengthBeats.flatMap { $0 > 0 ? Double(bounds.width) / $0 : nil } ?? look.pointsPerBeat
        let x = CGFloat((beat - look.scrollBeats) * scale)
        let w = bounds.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let _ = look.headColor {
            // Audio editor: shown from just left of the edge, so the head eases in.
            let shown = x >= -6
            line.isHidden = !shown
            head.isHidden = !shown
            line.frame = CGRect(x: x, y: 0, width: look.lineWidth, height: bounds.height)
            head.position = CGPoint(x: x + look.lineWidth / 2, y: look.headTop + Self.headSize.height / 2)
        } else {
            line.isHidden = !(x >= 0 && x <= w)
            head.isHidden = true
            line.frame = CGRect(x: x + look.xShift, y: 0, width: look.lineWidth, height: bounds.height)
        }
        CATransaction.commit()
    }
}
