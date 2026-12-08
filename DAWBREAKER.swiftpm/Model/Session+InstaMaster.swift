// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Insta-Master (the Master track's Quick Track key)
//
// One press masters the song with FINISHER:
//   1. FINISHER goes on the master as its last Audio FX (one already there is used again, and
//      switched in if it was bypassed);
//   2. the song is rendered from bar 1 to the Song End marker, faster than real time, with that
//      FINISHER and everything after it left out and the master fader at 0 dB, so the render is
//      exactly what FINISHER receives (the progress card's Cancel or Esc stops it, nothing changes);
//   3. the render is measured (Engine/Kit/FinisherInstaMaster.swift) and the ASSIST tone, LOUDNESS
//      GAIN (and INPUT, for a mix too quiet for 24 dB of gain) and TARGET LUFS (GLUE too when
//      matching a reference) are set in one undo step;
//   4. FINISHER's window opens on the ASSIST page, its status line saying what was heard and done.
// Pressing it again listens again with the CHARACTER, LOUDNESS TARGET and reference as now set.

extension Session {
    static let finisherTypeID = "danger.finisher"

    /// The master's FINISHER (the last one in the chain when there are several): its rack index.
    var masterFinisherIndex: Int? {
        let rack = project.master.rack
        return rack.processingOrder.last { rack.slots.indices.contains($0) && rack.slots[$0]?.source.internalTypeID == Session.finisherTypeID }
    }

    func instaMaster() {
        guard let seconds = songRenderSeconds() else { flash("INSTA-MASTER NEEDS A SONG — THE SONG IS EMPTY"); return }
        if waitsForExport("INSTA-MASTER") { return }
        let masterID = project.master.id
        if masterFinisherIndex == nil {
            if let error = loadEffect(typeID: Session.finisherTypeID, channelID: masterID, into: nil) {
                flash("INSTA-MASTER — FINISHER COULD NOT BE ADDED (\(error))"); return
            }
        }
        guard let index = masterFinisherIndex, let slot = project.master.rack.slots[index] else { return }
        if slot.bypassed { setBypass(channelID: masterID, at: index, false) }
        let finisherID = slot.instanceID

        // What FINISHER hears: the mix with FINISHER and every plug-in after it out, fader at 0 dB.
        let live = project
        var fed = project
        let order = fed.master.rack.processingOrder
        if let at = order.firstIndex(of: index) {
            for i in order[at...] where fed.master.rack.slots[i] != nil { fed.master.rack.slots[i]?.bypassed = true }
        }
        fed.master.faderDecibels = 0
        fed.master.pan = 0

        guard beginRender("INSTA-MASTER — LISTENING TO THE SONG", cancellable: true) else { return }
        let rate = engine.sampleRate
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("instamaster-\(UUID().uuidString).wav")
        engine.bounce(to: wav, frames: Int64(seconds * rate), using: fed, restore: live,
                      progress: { [weak self] p in self?.renderProgress(p * 0.9) }) { [weak self] ok in
            guard let self else { try? FileManager.default.removeItem(at: wav); return }
            guard ok, self.renderJob?.cancelling != true else {
                try? FileManager.default.removeItem(at: wav)
                let cancelled = self.renderJob?.cancelling == true
                self.endRender()
                self.flash(cancelled ? "INSTA-MASTER CANCELLED · NOTHING CHANGED" : "INSTA-MASTER FAILED — THE SONG DID NOT RENDER")
                return
            }
            self.renderJob?.title = "INSTA-MASTER — WORKING OUT THE MASTER"
            self.instaMasterFinish(wav: wav, finisherID: finisherID, sampleRate: rate)
        }
    }

    /// Main thread, after the render: measures it off the main thread, then sets FINISHER.
    private func instaMasterFinish(wav: URL, finisherID: UUID, sampleRate rate: Double) {
        guard let inst = engine.stockInstance(for: finisherID) as? KitInstance else {
            try? FileManager.default.removeItem(at: wav)
            endRender(); flash("INSTA-MASTER — FINISHER IS NOT RUNNING"); return
        }
        let m = inst.model, x = m.extras, values = m.values
        let refSpectrum = x.numbers["refSpectrum"], reference = Finisher.Dynamics(x.numbers["refDynamics"])
        let refName = x.strings["referenceName"] ?? "the reference"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let buffer = AudioClipStore.decode(wav, to: rate)
            try? FileManager.default.removeItem(at: wav)
            let heard = buffer.map { Finisher.hear(left: $0.left, right: $0.right, frames: $0.frames, sampleRate: rate) }
            let result = heard.flatMap { h in buffer.flatMap { b in
                Finisher.instaMaster(h, values: values, left: b.left, right: b.right, frames: b.frames, sampleRate: rate,
                                     referenceSpectrum: refSpectrum, reference: reference)
            } }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let cancelled = self.renderJob?.cancelling == true
                self.endRender()
                if cancelled { self.flash("INSTA-MASTER CANCELLED · NOTHING CHANGED"); return }
                guard let heard, let result else {
                    self.flash(heard == nil ? "INSTA-MASTER — THE RENDER COULD NOT BE READ" : "INSTA-MASTER HEARD NOTHING — THE SONG IS SILENT")
                    return
                }
                m.setMany("Insta-Master") { v, _ in
                    for i in 0..<6 { v[Finisher.eq1 + i] = result.eq[i] }
                    v[Finisher.gain] = result.gain
                    v[FinisherSuite.input] = result.input
                    if let g = result.glue { v[Finisher.glue] = g }
                    // The MAXIMIZER rides to the same loudness (TARGET LOCK uses it).
                    v[FinisherSuite.targetLUFS] = min(max(result.aimLUFS, -24), -5)
                    v[FinisherSuite.assistOn] = 1
                    v[FinisherSuite.maxOn] = 1
                    v[Finisher.power] = 1
                }
                inst.cache[Session.finisherOpenPageKey] = "assist"
                let what = result.matched ? "matched \(refName)" : String(format: "aimed at %.0f LUFS", result.aimLUFS)
                m.status = "Insta-Master · " + String(format: "heard %.1f LUFS · ", heard.dynamics.lufs) + what
                    + String(format: " · gain %+.1f dB · lands %.1f LUFS", result.gain, result.landsLUFS)
                self.openPluginWindow(finisherID)
            }
        }
    }

    /// Set on the FINISHER instance so its face opens on that page (UI/EffectFacesFinisher.swift).
    static let finisherOpenPageKey = "openPage"
}
