// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Renaming a project (the project name's menu › Rename…, and the Projects page)
//
// A project's file is `<name>.dawbreaker` in Documents (Model/ProjectStore.swift), so a name is
// also a file name. The rule here decides what a typed name becomes and whether it may be
// used: never empty, never a hidden file, never the file of another project (compared without
// case, so "Beat" and "beat" never fight over one file on the iPad). Renaming to the name it
// already has (or only changing its case) is allowed. Pure, so tools/projectrename/check.sh runs it.

enum ProjectRename {
    static let maxLength = 100

    /// The name as it will be used: spaces and line breaks around it trimmed.
    static func cleaned(_ typed: String) -> String {
        typed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The file name (without `.dawbreaker`) a project of this name is saved as.
    static func fileStem(_ name: String) -> String {
        let safe = name.replacingOccurrences(of: "/", with: "-")
        return safe.isEmpty ? "Untitled" : safe
    }

    /// What is wrong with `name` (already cleaned), or nil when it can be used. `current` is the
    /// project's own name now; `takenStems` are the file stems of every saved project (its own
    /// file may be among them).
    static func problem(_ name: String, current: String, takenStems: [String]) -> String? {
        if name.isEmpty { return "Type a name for the project." }
        if name.hasPrefix(".") { return "A project name can't start with a dot." }
        if name.count > maxLength { return "Keep the name under \(maxLength) characters." }
        let stem = fileStem(name).lowercased()
        let own = fileStem(current).lowercased()
        if stem != own && takenStems.contains(where: { $0.lowercased() == stem }) {
            return "Another project is already called “\(name)”."
        }
        return nil
    }
}
