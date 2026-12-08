// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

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
    /// The knob's travel for a value in the target's units, when it is not straight (the Volume
    /// knob turns on the fader law); nil = the value's share of the range.
    var position: ((Double) -> Double)? = nil
    @State private var motion = ModulationMotion()

    var body: some View {
        let routes = session.modRoutes(channel, to: target)
        if !routes.isEmpty, let r = session.modulationRange(channel, target) {
            let base = ModulationRingMath.share(r.base, minimum: r.minimum, maximum: r.maximum)
            let reach = ModulationRingMath.reach(base: base, routes: routes.map { ($0.depth, $0.bipolar, $0.invert) })
            let travel = { (share: Double) -> Double in
                guard let position else { return share }
                return min(1, max(0, position(r.minimum + share * (r.maximum - r.minimum))))
            }
            let size = VirtualKnobDial.frame(diameter) + 4
            // Redraws while the value moves; rests on the last picture when it holds still.
            let (s, c, t, m) = (session, channel, target, motion)
            RestingTimeline(minimumInterval: 1.0 / 30, moving: { m.moved(s.modulatedValue(c, t)) }) { _ in
                let now = session.modulatedValue(channel, target).map { travel(ModulationRingMath.share($0, minimum: r.minimum, maximum: r.maximum)) }
                ZStack {
                    KnobArc(from: travel(reach.lowerBound), to: travel(reach.upperBound))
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
        if let track = session.project.track(channel), session.modulationRange(channel, target) != nil {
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

extension View {
    /// A knob that takes a modulator dragged from the Modulation window (UI/ModulationWindow.swift):
    /// dropped here, it connects to this knob's target (refused from another channel).
    func modulationDrop(session: Session, channel: UUID, target: AutomationTarget) -> some View {
        onDrop(of: [UTType.text], isTargeted: nil) { providers in
            guard let p = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
            _ = p.loadObject(ofClass: NSString.self) { object, _ in
                guard let text = object as? String, let drag = ModulationDrag.parse(text) else { return }
                DispatchQueue.main.async {
                    guard drag.channel == channel else { session.flash("DROP A MODULATOR ON A CONTROL OF ITS OWN CHANNEL"); return }
                    _ = session.connectModulation(channel, source: drag.source, to: target)
                }
            }
            return true
        }
    }
}

extension View {
    /// A face whose one layer takes every touch (the vintage hardware faces): a modulator
    /// dropped on it connects to the control under the drop point (`target`, nil = blank plate).
    func modulationDrop(session: Session, channel: UUID, at target: @escaping (CGPoint) -> AutomationTarget?) -> some View {
        onDrop(of: [UTType.text], isTargeted: nil) { providers, location in
            guard let t = target(location), let p = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
            _ = p.loadObject(ofClass: NSString.self) { object, _ in
                guard let text = object as? String, let drag = ModulationDrag.parse(text) else { return }
                DispatchQueue.main.async {
                    guard drag.channel == channel else { session.flash("DROP A MODULATOR ON A CONTROL OF ITS OWN CHANNEL"); return }
                    _ = session.connectModulation(channel, source: drag.source, to: t)
                }
            }
            return true
        }
    }
}

extension Session {
    /// A plug-in face's control: its ring, Modulate menu and drops, when the plug-in sits on a
    /// channel (a slot, an instrument, or a module inside a 500 RACK); nil otherwise.
    func faceModulation(instance: UUID?, parameter: ParameterID) -> FaceModulation? {
        guard let instance, let channel = channelHolding(instance: instance) else { return nil }
        return FaceModulation(session: self, channel: channel, target: .parameter(instance: instance, id: parameter))
    }
}

/// A channel knob's Modulate menu and dropped modulators (track header, mixer pan, sends),
/// when it has a target to modulate.
struct KnobModulation: ViewModifier {
    let modulation: FaceModulation?
    func body(content: Content) -> some View {
        if let m = modulation {
            content
                .dawContextMenu { ModulateMenuItems(session: m.session, channel: m.channel, target: m.target) }
                .modulationDrop(session: m.session, channel: m.channel, target: m.target)
        } else {
            content
        }
    }
}

/// Whether a modulated value moved since the last look, so a ring or meter whose modulator holds
/// still (a stopped song, a MACRO left alone) rests instead of redrawing 30 times a second.
final class ModulationMotion {
    private var last = Double.nan

    func moved(_ value: Double?) -> Bool {
        let v = value ?? -1
        defer { last = v }
        return !(abs(v - last) < 1e-6)
    }
}
