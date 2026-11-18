// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Q-Sampler playheads on Core Animation layers
//
// Every time a note plays the sample, a thin light line runs through the waveform at the
// voice's own speed (pitch, Follow Tempo, Reverse), from where the note starts to where it
// stops: one line per sounding voice, the newest brightest, each fading with its release.
//
// The lines are CALayers moved straight from the engine's playheads (`QSPlayheads`, written by
// the audio thread at the end of each block) by this view's own display link, inside a
// CATransaction with actions off. No SwiftUI body runs per frame. While a voice sounds the
// link runs at the screen's rate; when every line has gone it drops to a quiet look 30 times a
// second (two numbers read, nothing drawn), so a new note shows within a frame or two. Off
// screen the link stops. Takes no touches.

struct QSPlayheadLayer: UIViewRepresentable {
    let heads: QSPlayheads
    /// The part of the sample the waveform shows.
    let window: QSWaveWindow
    var color: Color

    func makeUIView(context: Context) -> QSPlayheadLinesView { QSPlayheadLinesView() }

    func updateUIView(_ view: QSPlayheadLinesView, context: Context) {
        view.configure(heads: heads, lo: window.lo, hi: window.hi, color: UIColor(color))
    }
}

final class QSPlayheadLinesView: UIView {
    /// Line width in points (a hairline on the waveform).
    static let lineWidth: CGFloat = 1
    /// While resting: how often to look for a new note.
    private static let restRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
    private static var runRange: CAFrameRateRange {
        CAFrameRateRange(minimum: DisplayClock.screenHz / 2, maximum: DisplayClock.screenHz, preferred: DisplayClock.screenHz)
    }

    /// Calls the view without the display link keeping it alive.
    private final class Proxy {
        weak var view: QSPlayheadLinesView?
        init(_ view: QSPlayheadLinesView) { self.view = view }
        @objc func tick(_ link: CADisplayLink) { view?.step(link) }
    }

    private var lines: [CALayer] = []
    private var shown = 0
    private weak var heads: QSPlayheads?
    private var lo = 0.0
    private var hi = 1.0
    private var color = UIColor.white
    private var link: CADisplayLink?
    private var running = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = true
        for _ in 0..<QSPlayheads.slots {
            let l = CALayer()
            l.actions = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "hidden": NSNull(),
                         "opacity": NSNull(), "backgroundColor": NSNull()]
            l.isHidden = true
            l.backgroundColor = color.cgColor
            layer.addSublayer(l)
            lines.append(l)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { link?.invalidate() }

    func configure(heads: QSPlayheads, lo: Double, hi: Double, color: UIColor) {
        self.heads = heads
        self.lo = lo
        self.hi = hi
        if color != self.color {
            self.color = color
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for l in lines { l.backgroundColor = color.cgColor }
            CATransaction.commit()
        }
        place(now: QSPlayheads.now())
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let link = CADisplayLink(target: Proxy(self), selector: #selector(Proxy.tick(_:)))
        link.preferredFrameRateRange = Self.restRange
        running = false
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        place(now: QSPlayheads.now())
    }

    fileprivate func step(_ link: CADisplayLink) {
        let live = place(now: QSPlayheads.now())
        if live != running {
            running = live
            link.preferredFrameRateRange = live ? Self.runRange : Self.restRange
        }
    }

    /// Moves the lines to where the voices are now; returns whether any is live.
    @discardableResult
    private func place(now: Double) -> Bool {
        guard let heads, QSPlayheadLines.live(count: heads.count, stamp: heads.stamp, now: now) else {
            hideFrom(0)
            return false
        }
        let w = bounds.width, h = bounds.height
        let plan = QSPlayheadLines.lines(heads.read(), age: now - heads.stamp, limit: heads.blockSeconds * 2,
                                         lo: lo, hi: hi, width: Double(w))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, line) in plan.enumerated() {
            let l = lines[i]
            l.frame = CGRect(x: CGFloat(line.x) - Self.lineWidth / 2, y: 0, width: Self.lineWidth, height: h)
            l.opacity = Float(line.alpha)
            l.isHidden = false
        }
        CATransaction.commit()
        hideFrom(plan.count)
        return true
    }

    private func hideFrom(_ n: Int) {
        guard n < shown else { shown = n; return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in n..<lines.count where !lines[i].isHidden { lines[i].isHidden = true }
        CATransaction.commit()
        shown = n
    }
}
