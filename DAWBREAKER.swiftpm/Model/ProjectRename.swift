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

    /// Foreign project labels must remain names, not hidden/traversal components, and fit
    /// the filesystem even after a numerical collision suffix. Keep ordinary Unicode intact.
    static func importName(_ raw: String) -> String {
        let replaced = String(raw.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }.joined())
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\\", with: "-")
        let clean = cleaned(replaced).drop(while: { $0 == "." })
        var result = ""
        for c in clean {
            if result.count >= 90 || result.utf8.count + String(c).utf8.count > 170 { break }
            result.append(c)
        }
        return cleaned(result).isEmpty ? "Imported Project" : cleaned(result)
    }

    /// What is wrong with `name` (already cleaned), or nil when it can be used. `current` is the
    /// project's own name now; `takenStems` are the file stems of every saved project (its own
    /// file may be among them).
    static func problem(_ name: String, current: String, takenStems: [String]) -> String? {
        if name.isEmpty { return "Type a name for the project." }
        if name.hasPrefix(".") { return "A project name can't start with a dot." }
        if name.count > maxLength { return "Keep the name under \(maxLength) characters." }
        // A slash remains the historical hyphen alias, but the actual leaf must obey the
        // same byte/control-character rules as the safe file boundary (including extension).
        let leaf = fileStem(name) + ".dawbreaker"
        if leaf.utf8.count > 255 { return "That project name is too long to save as a file." }
        if leaf.contains("\\") || leaf.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return "A project name can't contain a backslash or control character."
        }
        let stem = fileStem(name).lowercased()
        let own = fileStem(current).lowercased()
        if stem != own && takenStems.contains(where: { $0.lowercased() == stem }) {
            return "Another project is already called “\(name)”."
        }
        return nil
    }

    /// The name a new song takes: "Untitled", else "Untitled 2", "Untitled 3"… whichever file
    /// is free, so a new song never saves over another one.
    static func firstFree(_ base: String = "Untitled", takenStems: [String]) -> String {
        let taken = Set(takenStems.map { $0.lowercased() })
        if !taken.contains(fileStem(base).lowercased()) { return base }
        var n = 2
        func candidate(_ n: Int) -> String {
            let suffix = " \(n)"
            var stem = base
            while stem.count + suffix.count > maxLength || (fileStem(stem + suffix) + ".dawbreaker").utf8.count > 255 {
                guard !stem.isEmpty else { return "Untitled" + suffix }
                stem.removeLast()
            }
            return stem + suffix
        }
        while taken.contains(fileStem(candidate(n)).lowercased()) { n += 1 }
        return candidate(n)
    }

    /// What is wrong with `name` (already cleaned) as the name of a copy (Save As…): as
    /// `problem`, and the song's own name is taken too.
    static func copyProblem(_ name: String, current: String, takenStems: [String]) -> String? {
        if let p = problem(name, current: "", takenStems: takenStems) {
            if fileStem(name).lowercased() == fileStem(current).lowercased() {
                return "That is this project's name. Type a new name for the copy."
            }
            return p
        }
        return nil
    }
}
