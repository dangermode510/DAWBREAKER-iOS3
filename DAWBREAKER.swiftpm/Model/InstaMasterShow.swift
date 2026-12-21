// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import QuartzCore

// MARK: - Insta-Master's engineer mode: the plug-ins worked one by one, on screen
//
// Starts the moment Insta-Master has listened to the song (Model/Session+InstaMaster.swift). The
// chain is decided off the main thread a plug-in at a time; each one goes on the master as it is
// decided (all of them one undo step) and joins the show here (`add`). Plug-in by plug-in, in
// chain order:
//   1. its real window opens (the face the user plays, HUD or hardware plate) and comes to the front;
//   2. after `lead` (the window lands and its face binds), its controls move from where they were
//      to where Insta-Master set them, one after another (Model/InstaMasterPerformance.swift). The
//      face shows the control the hand is on (`KitModel.hand`: page, section, ring), and the sound
//      follows the controls as they move, so a song playing is heard being mastered;
//   3. it holds for `settle`, the plug-in is set to exactly the song's state, and its window closes
//      (one the user had open before stays open).
// When the show catches up with the deciding it waits for the next plug-in. A plug-in waiting its
// turn plays where it started (`add` puts its controls there), so nothing is heard before it is
// shown. The moves are shown, not made: no undo steps, nothing saved (`KitModel.perform`); the song
// holds each finished plug-in the whole time. Anything that changes the chain meanwhile (an undo)
// ends the show at once and every plug-in goes back to the song's state (`undone`). SKIP sets every
// plug-in to its setting now and the ones still to come as they arrive.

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
    private var acts: [Act] = []
    private var index = 0
    private var playing = false
    private var plan: InstaMasterPerformance?
    private var paramIDs: [String] = []
    private var actStart: CFTimeInterval = 0
    private var timer: Timer?
    private var allIn = false
    private var skipped = false
    private var ended = false
    private let finished: () -> Void
    private let undone: () -> Void

    init(session: Session, finished: @escaping () -> Void, undone: @escaping () -> Void) {
        self.session = session
        self.finished = finished
        self.undone = undone
    }

    func start() {
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// A plug-in decided and on the master: it waits its turn where it started.
    func add(_ act: Act) {
        acts.append(act)
        if skipped { land(act); return }
        if let inst = session?.engine.stockInstance(for: act.instanceID) as? KitInstance {
            inst.model.perform(inst.definition.values(from: act.start))
        }
    }

    /// Every plug-in has been added: the show ends after the last.
    func allAdded() {
        allIn = true
        if skipped { end() }
    }

    /// SKIP: every plug-in to the song's state now, the show's windows closed; the rest land as
    /// they arrive.
    func stop() {
        guard !skipped, !ended else { return }
        skipped = true
        timer?.invalidate()
        timer = nil
        for k in index..<acts.count { land(acts[k]) }
        index = acts.count
        session?.instaMasterRun.showing(max(acts.count - 1, 0))
        if allIn { end() }
    }

    private func end() {
        guard !ended else { return }
        ended = true
        timer?.invalidate()
        timer = nil
        finished()
    }

    private func begin(_ k: Int) {
        index = k
        playing = true
        plan = nil
        actStart = CACurrentMediaTime()
        guard let session else { return }
        session.instaMasterRun.showing(k)
        session.openPluginWindow(acts[k].instanceID)
    }

    private func tick() {
        guard let session, !ended else { return }
        // The song changed the chain (an undo): the show is over.
        if acts.contains(where: { !holds($0, session) }) {
            timer?.invalidate()
            timer = nil
            ended = true
            for k in index..<acts.count { land(acts[k]) }
            undone()
            return
        }
        if !playing {
            if index < acts.count { begin(index) } else if allIn { end() }
            return
        }
        let act = acts[index]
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

    private func holds(_ act: Act, _ session: Session) -> Bool {
        session.project.master.rack.slot(withInstance: act.instanceID)?.slot.auState == act.saved
    }

    private func makePlan(_ act: Act, _ inst: KitInstance) -> InstaMasterPerformance {
        let d = inst.definition
        let p = InstaMasterPerformance(specs: d.params.map(\.spec), from: d.values(from: act.start), to: d.values(from: act.target))
        paramIDs = d.params.map(\.spec.id.rawValue)
        plan = p
        return p
    }

    /// The plug-in on screen is set: the next one plays when it is there.
    private func next() {
        land(acts[index])
        index += 1
        playing = false
    }

    /// One plug-in to exactly the song's state, its hand off, its window closed if the show opened it.
    private func land(_ act: Act) {
        guard let session else { return }
        if let inst = session.engine.stockInstance(for: act.instanceID) as? KitInstance {
            inst.model.hand.send(nil)
            // Only if the song still holds what the show played towards; else the song's own state
            // (an undo) has already been put back on the plug-in.
            if holds(act, session) { inst.model.replace(act.target) }
        }
        if !act.wasOpen { session.closePluginWindow(act.instanceID) }
    }
}
