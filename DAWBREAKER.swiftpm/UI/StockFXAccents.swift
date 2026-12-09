// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import Combine

// MARK: - Pieces left from the stock effects' earlier faces
//
// The stock Audio FX are drawn by their approved faces (UI/PluginWebFace.swift). What stays:
// PITCHLINE's crimson (its NOTES page) and the meter row the vintage compressor faces use.

extension FaceAccent {
    static let pitchLine = FaceAccent(light: Color(red: 0.78, green: 0.07, blue: 0.16), dark: Color(red: 1.0, green: 0.28, blue: 0.34))
}

/// A plug-in's meters as numbers, polled 60 times a second (publishes only on change).
final class FaceMeterRow: ObservableObject {
    @Published private(set) var values: [Float]
    private weak var instance: KitInstance?
    private var subscription: AnyCancellable?
    private let range: Range<Int>
    private let step: Float

    init(_ instance: KitInstance, _ range: Range<Int>, step: Float) {
        self.instance = instance
        self.range = range
        self.step = step
        values = [Float](repeating: 0, count: range.count)
        subscription = FaceRefresh.meters.frames.sink { [weak self] in self?.tick() }
    }

    private func tick() {
        guard let m = instance?.mailbox.meters else { return }
        guard range.enumerated().contains(where: { offset, slot in (m[slot] / step).rounded() * step != values[offset] }) else { return }
        let v = range.map { (m[$0] / step).rounded() * step }
        values = v
    }
}
