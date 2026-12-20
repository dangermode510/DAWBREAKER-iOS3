// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import QuartzCore

// MARK: - Insta-Master's show: the plug-ins worked one by one, on screen
//
// The chain is already on the master, set and saved in one undo step (Model/Session+InstaMaster.swift),
// when the show starts. Then, plug-in by plug-in in chain order:
//   1. its real window opens (the face the user plays, HUD or hardware plate) and comes to the front;
//   2. after `lead` (the window lands and its face binds), its controls move from where they were
//      to where Insta-Master set them, one after another (Model/InstaMasterPerformance.swift). The
//      face shows the control the hand is on (`KitModel.hand`: page, section, ring), and the sound
//      follows the controls as they move, so a song playing is heard being mastered;
//   3. it holds for `settle`, the plug-in is set to exactly the song's state, and its window closes
//      (one the user had open before stays open).
// The moves are shown, not made: no undo steps, nothing saved (`KitModel.perform`); the song holds
// the finished chain the whole time. Anything that changes the chain meanwhile (an undo) ends the
// show at once and every plug-in goes back to the song's state. Skip does the same on purpose.

final class InstaMasterShow {
    struct Act {
        let instanceID: UUID
        let typeID: String
        /// The state the song holds for this plug-in (where the show ends), and as saved.
        let target: KitState
        let saved: Data?
        /// Where its controls start: what the plug-in held before, or its defaults when it is new.
        let start: KitState
        /// Its window was open before the show: it stays open after.
        let wasOpen: Bool
    }

    /// The window lands and its face binds; the plug-in holds once set; a plug-in with nothing to
    /// turn (LUFS METER) is shown this long; how long a plug-in that never loads is waited for.
    static let lead = 0.6
    static let settle = 0.55
    static let look = 1.2
    static let patience = 1.5

    private weak var session: Session?
    private let acts: [Act]
    private var index = 0
    private var plan: InstaMasterPerformance?
    private var paramIDs: [String] = []
    private var actStart: CFTimeInterval = 0
    private var timer: Timer?
    private let finished: () -> Void

    init(session: Session, acts: [Act], finished: @escaping () -> Void) {
        self.session = session
        self.acts = acts
        self.finished = finished
    }

    func start() {
        guard let session else { return }
        // Every plug-in starts where it was: what plays before its turn is what played before.
        for act in acts {
            guard let inst = session.engine.stockInstance(for: act.instanceID) as? KitInstance else { continue }
            inst.model.perform(inst.definition.values(from: act.start))
        }
        begin(0)
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Skip, or the chain changed under the show: every plug-in to the song's state, the show's
    /// windows closed.
    func stop() {
        guard timer != nil else { return }
        timer?.invalidate()
        timer = nil
        for k in index..<acts.count { land(acts[k]) }
        index = acts.count
        finished()
    }

    private func begin(_ k: Int) {
        index = k
        plan = nil
        actStart = CACurrentMediaTime()
        guard k < acts.count, let session else { return }
        session.instaMasterRun.showing(k)
        session.openPluginWindow(acts[k].instanceID)
    }

    private func tick() {
        guard let session, index < acts.count else { stop(); return }
        let act = acts[index]
        // The song changed the chain (an undo): the show is over.
        guard let slot = session.project.master.rack.slot(withInstance: act.instanceID), slot.slot.auState == act.saved else { stop(); return }
        let elapsed = CACurrentMediaTime() - actStart
        guard let inst = session.engine.stockInstance(for: act.instanceID) as? KitInstance else {
            if elapsed > Self.patience { next() }
            return
        }
        let plan = self.plan ?? makePlan(act, inst)
        let t = elapsed - Self.lead
        guard t >= 0 else { return }
        inst.model.perform(plan.values(at: t))
        let hand = plan.touching(at: t).map { paramIDs[$0] }
        if inst.model.hand.value != hand { inst.model.hand.send(hand) }
        if t >= (plan.turns.isEmpty ? Self.look : plan.length + Self.settle) { next() }
    }

    private func makePlan(_ act: Act, _ inst: KitInstance) -> InstaMasterPerformance {
        let d = inst.definition
        let p = InstaMasterPerformance(specs: d.params.map(\.spec), from: d.values(from: act.start), to: d.values(from: act.target))
        paramIDs = d.params.map(\.spec.id.rawValue)
        plan = p
        return p
    }

    private func next() {
        land(acts[index])
        if index + 1 < acts.count {
            begin(index + 1)
        } else {
            index = acts.count
            timer?.invalidate()
            timer = nil
            finished()
        }
    }

    /// One plug-in to exactly the song's state, its hand off, its window closed if the show opened it.
    private func land(_ act: Act) {
        guard let session else { return }
        if let inst = session.engine.stockInstance(for: act.instanceID) as? KitInstance {
            inst.model.hand.send(nil)
            // Only if the song still holds what the show played towards; else the song's own state
            // (an undo) has already been put back on the plug-in.
            if session.project.master.rack.slot(withInstance: act.instanceID)?.slot.auState == act.saved {
                inst.model.replace(act.target)
            }
        }
        if !act.wasOpen { session.closePluginWindow(act.instanceID) }
    }
}
