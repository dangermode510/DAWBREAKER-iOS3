// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import UIKit

// MARK: - Session: Insta-Master (the Master track's Quick Track key)
//
// One press masters the song with a whole chain of stock plug-ins (Engine/InstaMasterChain.swift):
//   1. the song is rendered from bar 1 to the Song End marker, faster than real time, with the
//      chain (and everything after it) left out and the master fader at 0 dB, so the render is
//      exactly what the chain receives;
//   2. off the main thread each stage is decided from the song as the stage before leaves it and
//      run over the render: CONSOLE E, DEFUSE, BUS COMP, VINTAGE TUBE EQ, SCORCH, FINISHER, then
//      LUFS METER reads the finished master;
//   3. the chain goes on the master in one undo step "Insta-Master" (Model/InstaMasterRack.swift:
//      a second press sets the same plug-ins again; the master's own Audio FX keep their places),
//      with the master fader at 0 dB so the master lands where it was measured;
//   4. the show (Model/InstaMasterShow.swift): each plug-in's own window opens in chain order and its
//      knobs, switches and pages move to the settings, a control at a time, as an engineer works
//      them; the window (UI/InstaMasterWindow.swift) shrinks to a strip above them, then the verdict.
// Cancel (the window's key or Esc) stops it before step 3 and nothing changes; SKIP during the show
// jumps every plug-in to its setting. Pressing again listens again with FINISHER's CHARACTER,
// LOUDNESS TARGET and reference as now set.

extension Session {
    func instaMaster() {
        guard instaMasterShow == nil else { return }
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
            self.renderJob?.title = "INSTA-MASTER — BUILDING THE CHAIN"
            self.instaMasterRun.working()
            self.instaMasterBuild(wav: wav, sampleRate: rate, finisherValues: finisherValues, extras: extras)
        }
    }

    /// Main thread, after the render: decides and runs the chain off the main thread, then puts
    /// it on the master.
    private func instaMasterBuild(wav: URL, sampleRate rate: Double, finisherValues: [Double], extras: KitExtras) {
        let run = instaMasterRun
        let refSpectrum = extras.numbers["refSpectrum"], reference = Finisher.Dynamics(extras.numbers["refDynamics"])
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let buffer = AudioClipStore.decode(wav, to: rate)
            try? FileManager.default.removeItem(at: wav)
            var decided = 0
            let result = buffer.flatMap { b in
                InstaMasterChain.master(left: b.left, right: b.right, frames: b.frames, sampleRate: rate, finisherValues: finisherValues,
                                        referenceSpectrum: refSpectrum, reference: reference,
                                        cancelled: { run.cancelRequested },
                                        progress: { stage in
                                            decided += 1
                                            let share = Double(decided) / Double(InstaMasterChain.order.count)
                                            DispatchQueue.main.async { [weak self] in
                                                run.add(stage)
                                                self?.renderProgress(0.8 + 0.2 * share)
                                            }
                                        })
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if run.cancelRequested || self.renderJob?.cancelling == true { self.instaMasterStopped(cancelled: true, why: ""); return }
                guard let result else {
                    self.instaMasterStopped(cancelled: false,
                                            why: buffer == nil ? "THE RENDER COULD NOT BE READ" : "IT HEARD NOTHING — THE SONG IS SILENT")
                    return
                }
                self.endRender()
                self.applyInstaMaster(result, extras: extras)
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

    /// The decided chain onto the master: one undo step, master fader at 0 dB. Then the show
    /// (Model/InstaMasterShow.swift): each plug-in's window opens and its controls move to it.
    private func applyInstaMaster(_ result: InstaMasterChain.Result, extras: KitExtras) {
        let rack = project.master.rack
        var chain: [RackSlot] = []
        var acts: [InstaMasterShow.Act] = []
        var finisherID: UUID?
        for stage in result.stages {
            let isFinisher = stage.typeID == InstaMasterChain.finisher
            let values = isFinisher ? result.finisherValues : InstaMasterChain.values(stage.typeID, stage.values)
            let state = InstaMasterChain.state(stage.typeID, values, extras: isFinisher ? extras : KitExtras())
            let reused = InstaMasterRack.reusable(rack, typeID: stage.typeID)
            var slot = reused ?? RackSlot(source: .internalModule(typeID: stage.typeID), parameters: [:])
            // Where the show starts its controls: what the plug-in plays now, or its defaults if new.
            let before = reused.flatMap { (engine.stockInstance(for: $0.instanceID) as? KitInstance)?.model.state }
                ?? KitState.decoded(reused?.auState)
                ?? InstaMasterChain.state(stage.typeID, InstaMasterChain.values(stage.typeID, [:]), extras: state.extras)
            slot.auState = state.encoded()
            slot.bypassed = false
            slot.dryWet = 1
            slot.modulePresetName = InstaMasterChain.slotMark
            if isFinisher { finisherID = slot.instanceID }
            chain.append(slot)
            acts.append(InstaMasterShow.Act(instanceID: slot.instanceID, typeID: stage.typeID, target: state, saved: slot.auState,
                                            start: before, wasOpen: openPluginWindows.contains(slot.instanceID)))
        }
        edit("Insta-Master") { p in
            p.master.rack = InstaMasterRack.applied(p.master.rack, chain: chain)
            p.master.faderDecibels = 0
            p.master.pan = 0
        }
        instaMasterRun.applied(result, finisherID: finisherID)
        // FINISHER's status line says what Insta-Master did.
        if let finisherID, let inst = engine.stockInstance(for: finisherID) as? KitInstance {
            let fm = result.finisher
            let what = fm.matched ? "matched the reference" : String(format: "aimed at %.0f LUFS", fm.aimLUFS)
            inst.model.status = "Insta-Master · " + String(format: "heard %.1f LUFS · ", result.heardLUFS) + what
                + String(format: " · gain %+.1f dB · lands %.1f LUFS", fm.gain, result.verdict.lufs)
        }
        // Reduce Motion: no hands on the controls; the verdict shows at once.
        guard !UIAccessibility.isReduceMotionEnabled else { instaMasterRun.finish(); return }
        let show = InstaMasterShow(session: self, acts: acts) { [weak self] in
            self?.instaMasterShow = nil
            self?.instaMasterRun.finish()
        }
        instaMasterShow = show
        show.start()
    }

    /// The window's SKIP key (or Esc) while the plug-ins are worked: every plug-in to its setting at
    /// once, straight to the verdict. The chain is already on the master either way.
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
