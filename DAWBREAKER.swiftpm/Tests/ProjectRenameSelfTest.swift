// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Rename… (the project name's menu, the Projects page)
//
// `ProjectRenameSelfTest.run` is pure (the name rule and the file move; tools/projectrename/check.sh
// runs it on Linux). `projectRenameRegressions` renames the open song on a throw-away session:
// title, file, contents and autosave follow; empty and taken names change nothing; undo and
// redo move the file back and forth.

enum ProjectRenameSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let taken = ["Untitled 4", "Beat", "Hook Ideas"]
        check(ProjectRename.cleaned("  Night Drive \n") == "Night Drive", "R PROJECT RENAME: spaces around the name must be trimmed")
        check(ProjectRename.problem("", current: "Untitled 4", takenStems: taken) != nil, "R PROJECT RENAME: an empty name must be refused")
        check(ProjectRename.problem(ProjectRename.cleaned("   "), current: "Untitled 4", takenStems: taken) != nil,
              "R PROJECT RENAME: a name of only spaces must be refused")
        check(ProjectRename.problem("Beat", current: "Untitled 4", takenStems: taken) != nil, "R PROJECT RENAME: another project's name must be refused")
        check(ProjectRename.problem("beat", current: "Untitled 4", takenStems: taken) != nil,
              "R PROJECT RENAME: another project's name in other case must be refused (one file on the iPad)")
        check(ProjectRename.problem("Night Drive", current: "Untitled 4", takenStems: taken) == nil, "R PROJECT RENAME: a free name must be taken")
        check(ProjectRename.problem("Untitled 4", current: "Untitled 4", takenStems: taken) == nil, "R PROJECT RENAME: its own name must be allowed")
        check(ProjectRename.problem("UNTITLED 4", current: "Untitled 4", takenStems: taken) == nil, "R PROJECT RENAME: changing only the case must be allowed")
        check(ProjectRename.problem(".hidden", current: "Untitled 4", takenStems: taken) != nil, "R PROJECT RENAME: a hidden-file name must be refused")
        check(ProjectRename.problem(String(repeating: "a", count: ProjectRename.maxLength + 1), current: "x", takenStems: []) != nil,
              "R PROJECT RENAME: a name too long for a file must be refused")
        check(ProjectRename.fileStem("A/B") == "A-B" && ProjectRename.fileStem("") == "Untitled", "R PROJECT RENAME: the file name must be safe")
        check(ProjectRename.problem("Hook/Ideas", current: "x", takenStems: ["Hook-Ideas"]) != nil,
              "R PROJECT RENAME: a name that saves as another project's file must be refused")
        if let msg = ProjectRename.problem("Beat", current: "x", takenStems: taken) {
            check(msg.contains("Beat"), "R PROJECT RENAME: the refusal must say which name is taken")
        }

        check(ProjectRename.problem("bad\\name", current: "x", takenStems: []) != nil, "R PROJECT RENAME: backslashes never enter a filename")
        check(ProjectRename.problem("bad\u{1}name", current: "x", takenStems: []) != nil, "R PROJECT RENAME: control characters never enter a filename")
        check(ProjectRename.problem(String(repeating: "😀", count: 80), current: "x", takenStems: []) != nil, "R PROJECT RENAME: UTF8 bytes including extension bound the name")
        check(ProjectRename.problem(String(repeating: "😀", count: 60), current: "x", takenStems: []) == nil, "R PROJECT RENAME: a long valid Unicode filename works")
    }
}

@MainActor extension SelfTest {
    static func projectRenameRegressions(_ check: (Bool, String) -> Void) {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("DAWBREAKER-RENAME-S-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        s.newProject(); s.renameProject("Beat"); s.save()
        s.newProject(); s.renameProject("Untitled 4"); s.addTrack(kind: .midi); s.save()
        let id = s.project.id, tracks = s.project.tracks
        let old = s.store.url(for: s.project)

        check(s.renameOpenProject(to: "") != nil && s.project.name == "Untitled 4", "R PROJECT RENAME: an empty name must change nothing")
        check(s.renameOpenProject(to: "beat") != nil && s.project.name == "Untitled 4" && fm.fileExists(atPath: old.path),
              "R PROJECT RENAME: another project's name must change nothing")
        check(s.renameOpenProject(to: "  Night Drive ") == nil && s.project.name == "Night Drive", "R PROJECT RENAME: the title must take the new name")
        let new = s.store.url(for: s.project)
        let onDisk = try? s.store.load(new)
        check(!fm.fileExists(atPath: old.path) && onDisk?.name == "Night Drive" && onDisk?.id == id && onDisk?.tracks.map(\.id) == tracks.map(\.id),
              "R PROJECT RENAME: the file must move to the new name with the same song inside")
        check(s.store.projectStems().sorted() == ["Beat", "Night Drive"], "R PROJECT RENAME: the Projects page must list the new name, not the old")
        check(s.history.undoLabel == "Rename project", "R PROJECT RENAME: Rename… must be one undo step")
        s.undo()
        check(s.project.name == "Untitled 4" && fm.fileExists(atPath: old.path) && !fm.fileExists(atPath: new.path),
              "R PROJECT RENAME: undo must give back the old name and move the file back")
        s.redo()
        check(s.project.name == "Night Drive" && fm.fileExists(atPath: new.path) && !fm.fileExists(atPath: old.path),
              "R PROJECT RENAME: redo must rename it again, file too")
        check(s.project.tracks.map(\.id) == tracks.map(\.id), "R PROJECT RENAME: renaming must keep every track")
        // An occupied undo target must not mutate the deck or either history stack.
        var competing = Project.new(name: "Untitled 4")
        competing.id = UUID()
        try? s.store.save(competing)
        let count = s.history.undoCount
        s.undo()
        check(s.project.name == "Night Drive" && s.history.undoCount == count && s.lastSaveError != nil,
              "R PROJECT RENAME: failed rename undo retains name and undo history")
        check((try? s.store.load(old))?.id == competing.id, "R PROJECT RENAME: failed undo preserves other tape")
        // Force a filesystem save failure, then try opening another tape: the dirty
        // project and its undo stack must stay on the deck.
        try? fm.removeItem(at: new)
        try? fm.createDirectory(at: new, withIntermediateDirectories: true)
        s.addTrack(kind: .audio)
        let dirty = s.project, dirtyUndo = s.history.undoCount
        check(!s.open(old) && s.project == dirty && s.history.undoCount == dirtyUndo,
              "R PROJECT RENAME: failed save prevents abandoning the dirty tape")
    }
}
