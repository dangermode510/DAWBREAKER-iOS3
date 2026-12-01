// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - A modulated control's ring and its Modulate menu (Model/ModulationRules.swift)
//
// Round a modulated knob: a faint arc over the span its routes can reach and a dot where the
// value is this block, read from the engine 30 times a second, only on knobs with routes. The
// knob's own menu (two-finger tap, right-click) lists the track's modulators to connect, a new
// LFO, the routes to take off, and the Modulation window.

struct ModulationRing: View {
    let session: Session
    let channel: UUID
    let target: AutomationTarget
    let diameter: CGFloat
    let tint: Color

    var body: some View {
        let routes = session.modRoutes(channel, to: target)
        if !routes.isEmpty, let r = session.modulationRange(channel, target) {
            let base = ModulationRingMath.share(r.base, minimum: r.minimum, maximum: r.maximum)
            let reach = ModulationRingMath.reach(base: base, routes: routes.map { ($0.depth, $0.bipolar, $0.invert) })
            let size = VirtualKnobDial.frame(diameter) + 4
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                let now = session.modulatedValue(channel, target).map { ModulationRingMath.share($0, minimum: r.minimum, maximum: r.maximum) }
                ZStack {
                    KnobArc(from: reach.lowerBound, to: reach.upperBound)
                        .stroke(tint.opacity(0.4), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    if let now {
                        Circle().fill(tint)
                            .frame(width: 5, height: 5)
                            .offset(y: -size / 2)
                            .rotationEffect(.degrees(KnobTurn.angle(now)))
                    }
                }
                .frame(width: size, height: size)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// The knob's Modulate items: connect a modulator of its track, a new LFO, take routes off.
struct ModulateMenuItems: View {
    let session: Session
    let channel: UUID
    let target: AutomationTarget

    var body: some View {
        if let track = session.project.track(channel), session.project.master.id != channel,
           session.modulationRange(channel, target) != nil {
            let routes = session.modRoutes(channel, to: target)
            let free = track.modulation.sources.filter { s in
                !routes.contains { $0.source == s.id } && track.modulation.allows(source: s.id, target: target, instrumentInstance: track.instrument?.instanceID)
            }
            Menu {
                ForEach(free) { s in
                    Button(s.name) { _ = session.connectModulation(channel, source: s.id, to: target) }
                }
                if !free.isEmpty { Divider() }
                Button { session.modulateWithNewSource(channel, .lfo, target: target) } label: { Label("New LFO", systemImage: "plus") }
                    .disabled(track.modulation.sources.count >= ModRack.maxSources)
                Button { session.openModulationWindow(for: channel) } label: { Label("Modulation Window…", systemImage: "waveform.path") }
            } label: { Label("Modulate", systemImage: "waveform.path") }
            ForEach(routes) { r in
                Button(role: .destructive) { session.removeModRoute(channel, r.id) } label: {
                    Label("Remove \(track.modulation.source(r.source)?.name ?? "Modulation")", systemImage: "minus.circle")
                }
            }
        }
    }
}
