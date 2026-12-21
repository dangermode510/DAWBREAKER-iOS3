// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import UIKit

// MARK: - Session: Insta-Master (the Master track's Quick Track key)
//
// One press masters the song with the stock plug-ins it needs (Engine/InstaMasterChain.swift):
//   1. listening: the song is rendered from bar 1 to the Song End marker, faster than real time,
//      with the chain (and everything after it) left out and the master fader at 0 dB, so the
//      render is exactly what the chain receives. Cancel (or Esc) here changes nothing;
//   2. engineer mode, straight after: off the main thread each plug-in is decided from the song as
//      the one before leaves it (left out when the song doesn't need it) and run over the render;
//      each one goes on the master the moment it is decided (Model/InstaMasterRack.swift: the first
//      as the undo step "Insta-Master", master fader 0 dB, the rest joining that step; a second press
//      sets the same plug-ins again; the master's own Audio FX keep their places) and the show
//      (Model/InstaMasterShow.swift) opens its window and moves its controls to the setting while
//      the next is decided. The window (UI/InstaMasterWindow.swift) is a strip above them; SKIP sets
//      everything at once; an undo stops it all and takes the chain off;
//   3. the verdict card. Pressing again listens again with FINISHER's CHARACTER, LOUDNESS TARGET and
//      reference as now set.

extension Session {
    func instaMaster() {
        guard instaMasterShow == nil, instaMasterBuildNow == nil else { return }
        guard let seconds = songRenderSeconds() else { flash("INSTA-MASTER NEEDS A SONG — THE SONG IS EMPTY"); return }
        if waitsForExport("INSTA-MASTER") { return }
        let rack = project.master.rack

        // FINISHER's settings now steer the chain (CHARACTER, LOUDNESS TARGET, reference, pages).
        let finisherSlot = InstaMasterRack.finisherIndex(rack).flatMap { rack.slots[$0] }
        let finisherState = finisherSlot.flatMap { (engine.stockInstance(for: $0.instanceID) as? KitInstance)?.model.state }
            ?? KitState.decoded(finisherSlot?.auState)
        let finisherValues = InstaMasterChain.values(InstaMasterChain.finisher, finisherState?.values ?? [:])
        let extras = finisherState?.extras ?? KitExtras()

        // What the chain hears: the mix with the chain and every plug-in after it out, fader at 0 dB.
        let live = project
        var fed = project
        fed.master.rack = InstaMasterRack.listening(rack)
        fed.master.faderDecibels = 0
        fed.master.pan = 0

        guard beginRender("INSTA-MASTER — LISTENING TO THE SONG", cancellable: true) else { return }
        instaMasterRun.start()
        instaMasterOpen = true
        let rate = engine.sampleRate
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("instamaster-\(UUID().uuidString).wav")
        engine.bounce(to: wav, frames: Int64(seconds * rate), using: fed, restore: live,
                      progress: { [weak self] p in self?.renderProgress(p * 0.8) }) { [weak self] ok in
            guard let self else { try? FileManager.default.removeItem(at: wav); return }
            guard ok, self.renderJob?.cancelling != true else {
                try? FileManager.default.removeItem(at: wav)
                self.instaMasterStopped(cancelled: self.renderJob?.cancelling == true, why: "THE SONG DID NOT RENDER")
                return
            }
            // Listening is over: engineer mode starts now, each plug-in opening as it is decided.
            self.endRender()
            self.instaMasterBuild(wav: wav, sampleRate: rate, finisherValues: finisherValues, extras: extras, rack: rack)
        }
    }

    /// Main thread, after the render: the show starts at once while the chain is decided off the
    /// main thread, stage by stage; each stage goes on the master the moment it is decided and its
    /// window opens when the show reaches it.
    private func instaMasterBuild(wav: URL, sampleRate rate: Double, finisherValues: [Double], extras: KitExtras, rack: Rack) {
        let run = instaMasterRun
        let refSpectrum = extras.numbers["refSpectrum"], reference = Finisher.Dynamics(extras.numbers["refDynamics"])
        let build = InstaMasterBuild(rack: rack, extras: extras)
        // Where each plug-in's controls start in the show: what a reused one plays now.
        for i in InstaMasterRack.chainIndices(rack) {
            guard let slot = rack.slots[i], let t = slot.source.internalTypeID else { continue }
            build.before[t] = (engine.stockInstance(for: slot.instanceID) as? KitInstance)?.model.state ?? KitState.decoded(slot.auState)
        }
        instaMasterBuildNow = build
        run.engineerMode()
        if !UIAccessibility.isReduceMotionEnabled {
            let show = InstaMasterShow(session: self, finished: { [weak self] in self?.instaMasterShowEnded() },
                                       undone: { [weak self] in run.requestCancel(); self?.instaMasterAbandoned() })
            instaMasterShow = show
            show.start()
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let buffer = AudioClipStore.decode(wav, to: rate)
            try? FileManager.default.removeItem(at: wav)
            let result = buffer.flatMap { b in
                InstaMasterChain.master(left: b.left, right: b.right, frames: b.frames, sampleRate: rate, finisherValues: finisherValues,
                                        referenceSpectrum: refSpectrum, reference: reference,
                                        cancelled: { run.cancelRequested },
                                        progress: { stage in DispatchQueue.main.async { self?.instaMasterAdd(stage) } })
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if run.cancelRequested { if self.instaMasterBuildNow != nil { self.instaMasterAbandoned() }; return }
                guard let result else {
                    self.instaMasterShow?.stop()
                    self.instaMasterShow = nil
                    self.instaMasterBuildNow = nil
                    run.fail(buffer == nil ? "INSTA-MASTER STOPPED — THE RENDER COULD NOT BE READ"
                                           : "INSTA-MASTER STOPPED — IT HEARD NOTHING — THE SONG IS SILENT")
                    return
                }
                self.instaMasterDecided(result)
            }
        }
    }

    private func instaMasterStopped(cancelled: Bool, why: String) {
        endRender()
        if cancelled {
            instaMasterOpen = false
            flash("INSTA-MASTER CANCELLED · NOTHING CHANGED")
        } else {
            instaMasterRun.fail("INSTA-MASTER STOPPED — \(why)")
        }
    }

    /// One stage decided: onto the master at once (the first as the undo step "Insta-Master", the
    /// rest joining that same step, so one undo takes the whole chain off), then into the show.
    private func instaMasterAdd(_ stage: InstaMasterChain.Stage) {
        guard let build = instaMasterBuildNow, !instaMasterRun.cancelRequested else { return }
        // An undo since the last stage took the chain off: stop deciding.
        guard build.intact(project.master.rack) else { instaMasterRun.requestCancel(); instaMasterAbandoned(); return }
        let isFinisher = stage.typeID == InstaMasterChain.finisher
        let state = InstaMasterChain.state(stage.typeID, stage.full, extras: isFinisher ? build.extras : KitExtras())
        let reused = InstaMasterRack.reusable(build.rack, typeID: stage.typeID)
        var slot = reused ?? RackSlot(source: .internalModule(typeID: stage.typeID), parameters: [:])
        slot.auState = state.encoded()
        slot.bypassed = false
        slot.dryWet = 1
        slot.modulePresetName = InstaMasterChain.slotMark
        let wasOpen = openPluginWindows.contains(slot.instanceID)
        build.chain.append(slot)
        let rackNow = InstaMasterRack.applied(build.rack, chain: build.chain)
        if build.chain.count == 1 {
            edit("Insta-Master") { p in
                p.master.rack = rackNow
                p.master.faderDecibels = 0
                p.master.pan = 0
            }
        } else {
            var p = project
            p.master.rack = rackNow
            commit(p)
        }
        instaMasterRun.add(stage)
        let start = build.before[stage.typeID]
            ?? InstaMasterChain.state(stage.typeID, InstaMasterChain.values(stage.typeID, [:]), extras: state.extras)
        instaMasterShow?.add(InstaMasterShow.Act(instanceID: slot.instanceID, typeID: stage.typeID, target: state, saved: slot.auState,
                                                 start: start, wasOpen: wasOpen))
    }

    /// The whole chain decided: the verdict waits for the show to reach the end.
    private func instaMasterDecided(_ result: InstaMasterChain.Result) {
        guard let build = instaMasterBuildNow else { return }
        let finisherID = build.chain.first { $0.source.internalTypeID == InstaMasterChain.finisher }?.instanceID
        instaMasterRun.decided(result, finisherID: finisherID)
        // FINISHER's status line says what Insta-Master did.
        if let finisherID, let inst = engine.stockInstance(for: finisherID) as? KitInstance {
            let fm = result.finisher
            let what = fm.matched ? "matched the reference" : String(format: "aimed at %.0f LUFS", fm.aimLUFS)
            inst.model.status = "Insta-Master · " + String(format: "heard %.1f LUFS · ", result.heardLUFS) + what
                + String(format: " · gain %+.1f dB · lands %.1f LUFS", fm.gain, result.verdict.lufs)
        }
        if let show = instaMasterShow { show.allAdded() } else { instaMasterShowEnded() }
    }

    /// The show played every plug-in (or was skipped): the verdict, once the chain is all decided.
    private func instaMasterShowEnded() {
        instaMasterShow = nil
        if instaMasterRun.verdict != nil {
            instaMasterBuildNow = nil
            instaMasterRun.finish()
        }
    }

    /// Stopped by an undo while it worked: the undo has already taken the chain off.
    private func instaMasterAbandoned() {
        instaMasterShow?.stop()
        instaMasterShow = nil
        instaMasterBuildNow = nil
        instaMasterOpen = false
        flash("INSTA-MASTER STOPPED · UNDONE")
    }

    /// The strip's SKIP key (or Esc) during engineer mode: every plug-in on the master to its
    /// setting at once; the rest of the chain goes on as it is decided, then the verdict.
    func skipInstaMasterShow() {
        instaMasterShow?.stop()
    }

    /// The window's OPEN FINISHER key.
    func openInstaMasterFinisher() {
        instaMasterOpen = false
        if let id = instaMasterRun.finisherID { openPluginWindow(id) }
    }

    /// The window's EXPORT MASTER key: Export Mix, as the master now plays.
    func exportInstaMaster() {
        instaMasterOpen = false
        bounceMix()
    }
}

/// One Insta-Master press while its chain is decided (main thread): the master's rack before it,
/// FINISHER's extras, where the reused plug-ins start, and the chain so far.
final class InstaMasterBuild {
    let rack: Rack
    let extras: KitExtras
    var before: [String: KitState] = [:]
    var chain: [RackSlot] = []

    init(rack: Rack, extras: KitExtras) {
        self.rack = rack
        self.extras = extras
    }

    /// The chain so far still on the master as put there (no undo since).
    func intact(_ master: Rack) -> Bool {
        chain.allSatisfy { slot in master.slot(withInstance: slot.instanceID)?.slot.auState == slot.auState }
    }
}
