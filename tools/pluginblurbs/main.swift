// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// What each plug-in does (Catalog/PluginBlurbs.swift): every line fits its tile, reads as a
// sentence fragment, and other developers' Audio Units show their own tags. Which plug-ins need
// one is the app's self-test (R PLUGIN BLURBS): it needs the whole catalog.
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    if !ok { failures += 1; print("FAIL  \(what)") }
}

check(PluginBlurb.table.count >= 90, "every Audio FX and MIDI FX has a line (\(PluginBlurb.table.count))")
for (id, text) in PluginBlurb.table.sorted(by: { $0.key < $1.key }) {
    check(id.hasPrefix("danger."), "\(id) is a Danger Audio id")
    check(!text.isEmpty && text.count <= PluginBlurb.maxLength, "\(id) fits three lines of its tile (\(text.count) of \(PluginBlurb.maxLength))")
    check(text == text.trimmingCharacters(in: .whitespaces) && !text.hasSuffix("."), "\(id) has no stray space or full stop")
    check(text.first.map { $0.isUppercase } ?? false, "\(id) starts with a capital")
    check(text.uppercased() != text, "\(id) is plain words, not a label in capitals")
}
check(PluginBlurb.text("danger.pitchline") == "Puts singing in tune, live or note by note", "PITCHLINE's line")
check(PluginBlurb.text(nil) == nil && PluginBlurb.text("danger.nothing") == nil, "no line for an unknown plug-in")
check(PluginBlurb.tags(["Effects", "Delay", "Reverb"]) == "Delay · Reverb", "an Audio Unit shows its maker's tags")
check(PluginBlurb.tags(["Delay", "delay", " Filter "]) == "Delay · Filter", "tags once each, trimmed")
check(PluginBlurb.tags(["A", "B", "C", "D"]) == "A · B · C", "at most three tags")
check(PluginBlurb.tags(["Effects", "Audio Effects"]) == nil && PluginBlurb.tags([]) == nil, "no tags, no line")

print(failures == 0 ? "pluginblurbs: all passed (\(PluginBlurb.table.count) plug-ins)" : "pluginblurbs: \(failures) failed")
exit(failures == 0 ? 0 : 1)
