// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Rename… and Save As… (the project name's menu, both themes, and the Projects page's tapes)
//
// The app's own name prompt (as Save Preset… and Rename tape): a text field prefilled with the
// name now, Rename / Cancel. A name the rule refuses (Model/ProjectRename.swift: empty, taken by
// another project, a leading dot, too long) brings the prompt back with the typed name and
// the reason under the title, so nothing typed is lost.

/// The name prompt itself. `rename` returns what is wrong with the name, or nil when it was used.
struct ProjectNamePrompt: ViewModifier {
    let title: String
    @Binding var isPresented: Bool
    /// The name to start from each time the prompt opens fresh.
    let current: String
    /// The key that uses the name, and the line under the title until a name is refused.
    var action = "Rename"
    var note = "Renames the project and its file. Everything in it stays as it is."
    let rename: (String) -> String?
    @State private var text = ""
    @State private var problem: String? = nil

    init(title: String, isPresented: Binding<Bool>, current: String, action: String = "Rename",
         note: String = "Renames the project and its file. Everything in it stays as it is.",
         rename: @escaping (String) -> String?) {
        self.title = title
        _isPresented = isPresented
        self.current = current
        self.action = action
        self.note = note
        self.rename = rename
    }

    func body(content: Content) -> some View {
        content
            .alert(title, isPresented: $isPresented) {
                TextField("Name", text: $text)
                Button(action) {
                    problem = rename(text)
                    // An alert closes on any button: a refused name shows it again with the reason.
                    if problem != nil { DispatchQueue.main.async { isPresented = true } }
                }
                Button("Cancel", role: .cancel) { problem = nil }
            } message: {
                Text(problem ?? note)
            }
            .onChange(of: isPresented) { open in if open && problem == nil { text = current } }
    }
}

/// The open project's Rename… prompt (`Session.renamingProject`). Attached once, at the root.
struct RenameProjectAlert: ViewModifier {
    @EnvironmentObject var session: Session

    func body(content: Content) -> some View {
        content.modifier(ProjectNamePrompt(title: "Rename Project",
                                           isPresented: $session.renamingProject,
                                           current: session.project.name) { session.renameOpenProject(to: $0) })
    }
}

/// The project name's menu › Save As… (`Session.savingProjectAs`): the copy's name, prefilled
/// with the next free name after the song's own (Beat → Beat 2).
struct SaveProjectAsAlert: ViewModifier {
    @EnvironmentObject var session: Session

    func body(content: Content) -> some View {
        content.modifier(ProjectNamePrompt(title: "Save As",
                                           isPresented: $session.savingProjectAs,
                                           current: ProjectRename.firstFree(
                                               session.lastSaveError == nil ? session.project.name : ProjectRename.importName(session.project.name),
                                               takenStems: session.store.projectStems()),
                                           action: "Save",
                                           note: session.lastSaveError.map { "Could not save the original: \($0). Save a new tape to preserve your work. The original stays as it is." }
                                               ?? "Saves this song as a new project and keeps working in it. The project it came from is left as it is.") {
            session.saveProjectAs($0)
        })
    }
}
