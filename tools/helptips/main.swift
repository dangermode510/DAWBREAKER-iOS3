// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Help bubbles (Catalog/HelpText.swift): words for every key and window that asks, real shortcut
// rows, lengths that fit, plain sentences, and a bubble that stays on screen.
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    if !ok { failures += 1; print("FAIL  \(what)") }
}

func plain(_ text: String, _ what: String, max: Int) {
    check(!text.isEmpty && text.count <= max, "\(what) fits the bubble (\(text.count) of \(max))")
    check(text == text.trimmingCharacters(in: .whitespacesAndNewlines) && !text.contains("  "), "\(what) has no stray spaces")
    check(text.first.map { $0.isUppercase || $0.isNumber || "⌘?".contains($0) } ?? false, "\(what) starts with a capital")
    check(text.hasSuffix("."), "\(what) ends with a full stop")
}

// Every key and window that asks has words.
check(tagNames.count >= 40, "the scan found the keys (\(tagNames.count))")
for name in tagNames { check(HelpText.tag(named: name) != nil, "key \"\(name)\" has a contextual tip") }
check(windowNames.count >= 10, "the scan found the contextual window targets (\(windowNames.count))")
for name in windowNames { check(HelpText.window(name) != nil, "window \"\(name)\" has help") }

// The words.
let rows = Set(shortcutRows)
check(rows.count > 50, "the scan found the shortcut rows (\(rows.count))")
for (name, e) in HelpText.tags.sorted(by: { $0.key < $1.key }) {
    plain(e.text, "tag \"\(name)\"", max: HelpText.maxTagLength)
    if let s = e.shortcut { check(rows.contains(s), "tag \"\(name)\" names a real shortcut row (\(s))") }
}
for (name, e) in HelpText.windows.sorted(by: { $0.key < $1.key }) {
    plain(e.text, "window \"\(name)\"", max: HelpText.maxWindowLength)
    if let s = e.shortcut { check(rows.contains(s), "window \"\(name)\" names a real shortcut row (\(s))") }
}

// Names with a live part find their key's words.
check(HelpText.tag(named: "Undo Move Region")?.title == "Undo", "\"Undo Move Region\" reads Undo's tag")
check(HelpText.tag(named: "Record, armed")?.title == "Record", "\"Record, armed\" reads Record's tag")
check(HelpText.tag(named: "Pointer")?.title == "Pointer", "an exact name reads its own tag")
check(HelpText.tag(named: "Nothing here") == nil, "no tag for an unknown key")

// Placement: under what it explains, above when there is no room, never off screen.
let screen = CGSize(width: 1180, height: 820)
let key = CGRect(x: 100, y: 10, width: 44, height: 40)
check(HelpTipPlace.y(anchor: key, height: 60, in: screen) == key.maxY + HelpTipPlace.gap, "opens under a key at the top")
check(HelpTipPlace.opensDown(anchor: key, height: 60, in: screen), "a key at the top opens downward")
let low = CGRect(x: 600, y: 770, width: 44, height: 40)
let lowY = HelpTipPlace.y(anchor: low, height: 80, in: screen)
check(lowY + 80 <= low.minY, "opens above a key at the bottom")
check(!HelpTipPlace.opensDown(anchor: low, height: 80, in: screen), "a key at the bottom opens upward")
check(HelpTipPlace.x(anchor: key, width: 300, in: screen) == HelpTipPlace.margin, "kept off the left edge")
let right = CGRect(x: 1160, y: 300, width: 20, height: 20)
check(HelpTipPlace.x(anchor: right, width: 300, in: screen) == screen.width - 300 - HelpTipPlace.margin, "kept off the right edge")
let mid = CGRect(x: 500, y: 300, width: 40, height: 40)
check(HelpTipPlace.x(anchor: mid, width: 200, in: screen) == 420, "centred on what it explains")
let tall = HelpTipPlace.y(anchor: CGRect(x: 0, y: 400, width: 10, height: 10), height: 790, in: screen)
check(tall >= HelpTipPlace.margin && tall + 790 <= screen.height, "a bubble taller than either side stays on screen")

print(failures == 0 ? "helptips: all passed (\(HelpText.tags.count) tags, \(HelpText.windows.count) windows, \(tagNames.count) keys asking)" : "helptips: \(failures) failed")
exit(failures == 0 ? 0 : 1)
