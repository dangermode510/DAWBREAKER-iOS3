// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Save Version…, Versions… (Model/ProjectVersions.swift)

extension Session {
    /// Save Version…: the song as it is now (every plug-in's live state included) kept under a
    /// name. The song itself is saved too, so its file and the version agree.
    func saveVersion(named typed: String) {
        let name = ProjectVersions.cleanName(typed)
        guard save() else { return }
        do {
            try store.saveVersion(songToWrite(), name: name)
            flash("SAVED VERSION \(name.uppercased())")
        } catch {
            flash("VERSION NOT SAVED — \(error.localizedDescription.uppercased())")
        }
    }

    /// The open song's versions and backups, newest first.
    func projectVersions() -> [ProjectVersion] { store.listVersions(of: project.id) }

    /// Open Version: that version becomes the song. The song as it was is saved first (and so
    /// kept as a backup); every plug-in is loaded again from the version's own settings.
    func openVersion(_ v: ProjectVersion) {
        if waitsForExport("OPENING A VERSION") { return }
        let loaded: Project
        do { loaded = try store.loadVersion(v) } catch {
            flash("VERSION DID NOT OPEN — \(error.localizedDescription.uppercased())"); return
        }
        stop()
        guard save() else { return }
        var song = loaded
        song.id = project.id
        song.name = project.name
        // The plug-ins running now hold the song's settings: they leave first, so the version's
        // own settings load into fresh ones.
        engine.apply(Project())
        engine.forgetHeldPluginStates()
        startSong(song)
        guard save() else { return }
        flash("OPENED \(v.isBackup ? "BACKUP" : "VERSION") \(v.name.uppercased()) — \(ProjectVersions.dateText(v.date).uppercased())")
    }

    func deleteVersion(_ v: ProjectVersion) {
        store.deleteVersion(v)
        flash("DELETED VERSION \(v.name.uppercased())")
    }
}
