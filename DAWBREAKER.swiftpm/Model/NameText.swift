// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Names typed or pasted for tracks, auxes and regions
//
// Every place that shows one of these names draws it on one line (two at most, in the headers
// that wrap). A name pasted from elsewhere can carry line breaks or tabs, and nothing limited its
// length, so a single paste could double a row's height or run a strip's name off its plate.
// The rule: spaces and line breaks around the name go, every run of white space that holds a
// line break or tab inside it becomes one space, and the name keeps at most `maxLength`
// characters (the project name's limit, Model/ProjectRename.swift). Ordinary typed names come
// out unchanged. Pure, so tools/nametext/check.sh runs it on Linux.

enum NameText {
    static let maxLength = ProjectRename.maxLength

    /// The name as it will be stored (before any upper-casing the caller does).
    static func oneLine(_ typed: String) -> String {
        var out = ""
        var afterBreak = false
        for ch in typed {
            if ch.isNewline || ch == "\t" { afterBreak = true; continue }
            if afterBreak {
                if ch == " " { continue }          // spaces after the break fold into it
                while out.last == " " { out.removeLast() }   // and spaces before it
                if !out.isEmpty { out.append(" ") }
                afterBreak = false
            }
            out.append(ch)
        }
        let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxLength else { return trimmed }
        return String(trimmed.prefix(maxLength)).trimmingCharacters(in: .whitespaces)
    }
}
