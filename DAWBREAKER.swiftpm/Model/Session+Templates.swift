// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Save As…, Save as Template… and starting songs from templates
//
// The rules are in Model/ProjectTemplates.swift (what a template keeps) and
// Model/ProjectRename.swift (names). New Project and New Tape start from the default template
// (only the app's own store: a self-test's throwaway session always starts empty).

extension Session {
    /// The templates folder beside the projects.
    var templates: ProjectTemplateStore { ProjectTemplateStore(documents: store.documents) }

    /// A new song (the one on the deck is saved first): from the default template if there is
    /// one, else empty; `template` picks another one by name ("" = empty). Named `name`, else the first free
    /// "Untitled" name, so it never saves over another song. No undo step.
    func newProject(named name: String? = nil, template: String? = nil) {
        if waitsForExport("A NEW SONG") { return }
        guard saveBeforeLeaving() else { return }
        let title = name ?? ProjectRename.firstFree(takenStems: store.projectStems())
        startSong(newSong(named: title, template: template))
    }

    /// The song a new project starts as. A template that can't be read gives an empty song.
    func newSong(named name: String, template: String? = nil) -> Project {
        let pick = template ?? (store.usesAppDefaults ? templates.defaultName : nil)
        guard let pick, !pick.isEmpty else { return Project.new(name: name) }
        guard let t = try? templates.load(pick) else {
            flash("TEMPLATE \(pick.uppercased()) COULDN'T BE READ")
            return Project.new(name: name)
        }
        return ProjectTemplateRule.start(t, name: name)
    }

    /// Build the whole new tape off the live session. Save its chosen name, identity,
    /// settings and tracks before publishing it to the arrangement. A refused write keeps
    /// the previous studio and the form intact; no blank or half-created tape takes over.
    @discardableResult
    func createProject(_ plan: NewProjectPlan) -> String? {
        if waitsForExport("CREATING A SONG") { return "Wait for the export to finish." }
        let name: String
        switch plan.resolvedName(takenStems: store.projectStems()) {
        case .success(let n): name = n
        case .failure(let refused): return refused.reason
        }
        guard saveBeforeLeaving() else { return "The current project could not be saved. Resume it first to protect your edits." }
        var song: Project
        if let template = plan.template, !template.isEmpty {
            do { song = ProjectTemplateRule.start(try templates.load(template), name: name) }
            catch { return "The template could not be read: \(error.localizedDescription)" }
        } else { song = Project.new(name: name) }
        plan.applyTiming(to: &song.tempo, key: &song.key, metre: &song.timeSignature)
        for t in plan.tracks {
            var o = NewTrackOptions()
            o.openEditor = false
            o.instrument = t.instrument
            let type: NewTrackType = t.kind == .midi ? .midi : .audio
            song.tracks.append(contentsOf: plannedPlainTracks(type, count: 1, options: o,
                                                               startingAt: song.tracks.count + 1))
        }
        ProjectKeyFollow.apply(to: &song)
        do { try store.save(song) }
        catch { return "The new project could not be saved: \(error.localizedDescription)" }
        startSong(song)
        didSave(project)
        if let first = project.tracks.first?.id { focusTrack(first) }
        flash("NEW TAPE · \(name.uppercased())")
        return nil
    }

    /// Save As…: the song as it is now becomes a new project under `typed` (its own file, id
    /// and autosave) and stays open; the project it came from keeps its file as it was. Undo
    /// keeps working on the copy. Returns what is wrong with the name instead, changing nothing.
    @discardableResult
    func saveProjectAs(_ typed: String) -> String? {
        let name = ProjectRename.cleaned(typed)
        if let problem = ProjectRename.copyProblem(name, current: project.name, takenStems: store.projectStems()) { return problem }
        var p = songToWrite()
        let id = UUID()
        p.id = id
        p.name = name
        do { try store.save(p) } catch { return "The copy could not be saved: \(error.localizedDescription)" }
        // Every undo and redo state becomes the copy's, so undo never writes over the original.
        history.patchAll { $0.id = id; $0.name = name }
        commit(p)
        didSave(p)
        flash("SAVED AS \(name.uppercased())")
        return nil
    }

    /// Save as Template…: the song as it is now, cut down to `options`, saved as a template
    /// (one of the same name is replaced). `makeDefault` makes it the template new projects
    /// start from. Returns what is wrong instead.
    @discardableResult
    func saveTemplate(named typed: String, options: TemplateOptions, makeDefault: Bool) -> String? {
        let name = ProjectRename.cleaned(typed)
        if let problem = ProjectTemplateRule.problem(name) { return problem }
        let song = ProjectTemplateRule.strip(songToWrite(), options, defaultInstrument: Session.defaultInstrument)
        let store = templates
        do {
            try store.save(ProjectTemplate(templateName: name, options: options, project: song))
        } catch {
            return "The template could not be saved: \(error.localizedDescription)"
        }
        if makeDefault { store.defaultName = ProjectRename.fileStem(name) }
        templatesVersion += 1
        flash(makeDefault ? "TEMPLATE \(name.uppercased()) · DEFAULT" : "TEMPLATE \(name.uppercased()) SAVED")
        return nil
    }

    /// Templates › Default for New Projects: `name`, or nil for an empty project.
    func setDefaultTemplate(_ name: String?) {
        templates.defaultName = name
        templatesVersion += 1
        flash(name.map { "NEW PROJECTS START FROM \($0.uppercased())" } ?? "NEW PROJECTS START EMPTY")
    }

    /// Templates › Delete Template (after its confirmation). Songs made from it keep everything.
    func deleteTemplate(_ name: String) {
        templates.delete(name)
        templatesVersion += 1
        flash("DELETED TEMPLATE \(name.uppercased())")
    }
}
