// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: immersive mixing
//
// Mix › Immersive turns the project into an immersive mix (one undo step). Every channel that
// plays into the master then has a place in the room (Model/Immersive.swift): Bed or Object,
// left / right, front / back, height, size, spread and LFE send. A move works like a knob: one
// undo step per gesture (`beginGesture` / `endGesture`), sent straight to the engine, written
// to LATCH automation while playing. Objects are budgeted: 118 per master, two per channel.
// Monitoring (binaural, stereo downmix, speakers) and head tracking are this iPad's settings.

extension Session {
    // MARK: The project's switch

    func setImmersive(_ on: Bool) {
        guard project.immersive.enabled != on else { return }
        edit(on ? "Immersive Mix On" : "Immersive Mix Off") { $0.immersive.enabled = on }
        flash(on ? "IMMERSIVE MIX — 7.1.2 BED + OBJECTS" : "STEREO MIX")
        if !on { immersiveWindowOpen = false }
    }

    /// Opens the Immersive window on `channelID` (or the selected channel, or the first placed one).
    func openImmersive(_ channelID: UUID? = nil) {
        guard project.immersive.enabled else { flash("TURN ON MIX › IMMERSIVE FIRST"); return }
        let wanted = channelID ?? selectedChannelID
        if let wanted, project.isImmersivePlaced(wanted) {
            immersiveChannelID = wanted
        } else if immersiveChannelID == nil || !project.isImmersivePlaced(immersiveChannelID!) {
            let feeds = project.immersiveMasterFeeds()
            immersiveChannelID = (project.tracks + project.buses).enumerated().first { $0.offset < feeds.count && feeds[$0.offset] }?.element.id
        }
        immersiveWindowOpen = true
    }

    // MARK: One channel's place

    /// Bed or Object. An Object needs room in the 118-object budget.
    func setImmersiveRole(_ channelID: UUID, _ role: ImmersiveRole) {
        guard let t = project.track(channelID), t.immersive.role != role else { return }
        if role == .object && !ImmersiveBudget.canMakeObject(project, channelID) {
            flash("NO ROOM — \(ImmersiveChannels.maxObjects) OBJECTS IS THE MOST A MASTER HOLDS")
            return
        }
        edit(role == .object ? "Make Object" : "Make Bed") { $0.update(channelID) { $0.immersive.role = role } }
        showReadout(channelID, "3D", role.label)
    }

    /// One value of the placement, live (a gesture around it makes the undo step).
    func setImmersive(_ channelID: UUID, _ axis: ImmersiveAxis, _ value: Double) {
        guard project.track(channelID) != nil else { return }
        learnTouched(.immersive(axis), channel: channelID)
        var placement = project.track(channelID)?.immersive ?? ImmersivePlacement()
        placement.set(axis, value)
        applyPlacement(channelID, placement)
        showReadout(channelID, axis.label, axis.text(placement.value(axis)))
        latch(channelID, .immersive(axis), placement.value(axis))
    }

    /// The room view's puck: left / right and front / back together.
    func setImmersivePosition(_ channelID: UUID, x: Double, y: Double) {
        guard var placement = project.track(channelID)?.immersive else { return }
        placement.set(.x, x)
        placement.set(.y, y)
        applyPlacement(channelID, placement)
        showReadout(channelID, "3D", "\(ImmersiveAxis.x.text(placement.x)) · \(ImmersiveAxis.y.text(placement.y))")
        latch(channelID, .immersive(.x), placement.x)
        latch(channelID, .immersive(.y), placement.y)
    }

    /// Back to the front L / R pair (one undo step).
    func resetImmersivePlacement(_ channelID: UUID) {
        edit("Reset 3D Position") { p in
            p.update(channelID) { t in
                let role = t.immersive.role
                t.immersive = ImmersivePlacement()
                t.immersive.role = role
            }
        }
    }

    /// Every placed channel back to Bed at the front (the panel's menu).
    func resetAllImmersive() {
        edit("Reset All 3D Positions") { p in
            for id in (p.tracks + p.buses).map(\.id) { p.update(id) { $0.immersive = ImmersivePlacement() } }
        }
    }

    private func applyPlacement(_ channelID: UUID, _ placement: ImmersivePlacement) {
        project.update(channelID) { $0.immersive = placement }
        let l = live(channelID)
        if l.immersive != placement { l.immersive = placement }
        // Straight to the channel's panner (the snapshot's next build sees the same value).
        engine.postImmersivePlacement(channelID, placement)
    }

    // MARK: Monitoring and head tracking

    /// After every commit and settings change: the engine's monitoring choice and outputs, and
    /// head tracking on only while it can be heard (immersive, binaural, switched on).
    func syncImmersive() {
        let app = AppSettings.shared
        let on = project.immersive.enabled
        engine.setImmersiveMonitoring(app.immersiveMonitor, active: on)
        let track = on && app.immersiveMonitor == .binaural && app.immersiveHeadTracking
        if track && !headTracker.running {
            headTracker.onChange = { [weak self] yaw, pitch, roll in self?.engine.setListenerHead(yaw: yaw, pitch: pitch, roll: roll) }
            headTracker.start()
        } else if !track && headTracker.running {
            headTracker.stop()
        }
    }

    func setImmersiveMonitor(_ choice: ImmersiveMonitor) {
        AppSettings.shared.immersiveMonitor = choice
        syncImmersive()
        flash("IMMERSIVE MONITORING — \(choice.shortLabel)")
    }

    func setHeadTracking(_ on: Bool) {
        AppSettings.shared.immersiveHeadTracking = on
        syncImmersive()
        if on && !headTracker.isAvailable { flash("HEAD TRACKING — CONNECT AIRPODS WITH MOTION") }
    }

    func recenterHead() {
        headTracker.recenter()
        flash("HEAD TRACKING — FRONT RESET")
    }

    func resetLoudness() { engine.immersiveBus.requestLoudnessReset() }

    // MARK: Export (Export Mix › Immersive)

    /// Renders the song through the immersive master and writes `options`' file into
    /// Documents/Bounces, then opens the share sheet.
    func exportImmersive(_ options: ImmersiveExportOptions, completion: @escaping (URL?) -> Void = { _ in }) {
        guard project.immersive.enabled else { flash("TURN ON MIX › IMMERSIVE FIRST"); completion(nil); return }
        guard let seconds = songRenderSeconds() else { flash("NOTHING TO EXPORT — THE SONG IS EMPTY"); completion(nil); return }
        let folder = store.audioFolder.deletingLastPathComponent().appendingPathComponent("Bounces", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let out = folder.appendingPathComponent("\(project.name) \(stamp)\(options.fileSuffix)")
        let names = project.immersiveObjectChannels().map { id in project.track(id)?.name ?? "Object" }
        let job: ImmersiveExportJob
        do {
            job = try ImmersiveExportJob(options: options, url: out, title: project.name, engineRate: engine.sampleRate, objectChannelNames: names)
        } catch {
            flash("EXPORT FAILED — \(error.localizedDescription.uppercased())"); completion(nil); return
        }
        guard beginRender("EXPORTING \(options.kind.label.uppercased()) — RENDERING") else { job.cancel(); completion(nil); return }
        bounceProgress = 0
        engine.renderImmersive(job, frames: Int64(seconds * engine.sampleRate), progress: { [weak self] p in self?.renderProgress(p) }) { [weak self] result in
            guard let self else { return }
            self.endRender()
            switch result {
            case .success(let url):
                self.exportURL = url
                self.flash("EXPORT DONE — \(url.lastPathComponent.uppercased())")
                completion(url)
            case .failure(let e):
                self.flash("EXPORT FAILED — \(e.localizedDescription.uppercased())")
                completion(nil)
            }
        }
    }
}
