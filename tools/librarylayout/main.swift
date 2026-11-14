import Foundation
var pass = 0, fail = 0
func check(_ c: Bool, _ m: String) { if c { pass += 1 } else { fail += 1; print("  FAIL:", m) } }
typealias Page = BrowserPanel.Page

// Every page listed exactly once, INTERNAL then EXTERNAL then the rest.
let listed = Page.internalPages + Page.externalPages + Page.soundPages
check(listed.count == Set(listed).count, "no page is listed twice")
check(Set(listed) == Set(Page.allCases), "every page is listed")
check(Page.internalPages.map(\.kind) == LibraryPluginType.order.map { Optional($0) }, "INTERNAL: Instruments, MIDI FX, Audio FX")
check(Page.externalPages.map(\.kind) == LibraryPluginType.order.map { Optional($0) }, "EXTERNAL: Instruments, MIDI FX, Audio FX")
check(LibraryPluginType.order.map(LibraryPluginType.title) == ["Instruments", "MIDI FX", "Audio FX"], "type names")
check(Page.internalPages.map(\.rowTitle) == Page.externalPages.map(\.rowTitle), "INTERNAL and EXTERNAL name the types the same")
check(Page.internalPages.map(\.icon) == Page.externalPages.map(\.icon), "INTERNAL and EXTERNAL use the same type icons")
check(Page.internalPages.allSatisfy { !$0.isExternal } && Page.externalPages.allSatisfy(\.isExternal), "INTERNAL / EXTERNAL pages know which side they are")
check(Page.soundPages.map(\.rowTitle) == ["Instrument Patches", "Audio Patches", "Track Stack Patches", "Plug-in Presets",
                                          "Samples", "Sample Folders", "Loops", "MIDI Files", "Favorites"],
      "the pages: patches and presets, then sounds and files, then Favorites")
check(Page.soundPages.allSatisfy { $0.kind == nil }, "no plug-in type outside INTERNAL / EXTERNAL")
// No two rows on one level share a name; every page title is its own.
check(Set(Page.soundPages.map(\.rowTitle)).count == Page.soundPages.count, "no two root rows share a name")
check(Set(Page.allCases.map(\.title)).count == Page.allCases.count, "every page title is different")
check(Set(Page.soundPages.map(\.icon)).count == Page.soundPages.count, "every root row has its own icon")
check(!Page.soundPages.map(\.rowTitle).contains { ["Instruments", "MIDI FX", "Audio FX", "MIDI Effects", "Audio Effects"].contains($0) },
      "no Instruments / MIDI FX / Audio FX row outside INTERNAL and EXTERNAL")
// Requests by name still land (Track menu › Show Patches, clip › Add to Library, + › Open Browser).
for name in ["Your Instrument Patches", "Audio Patches", "Your Track Stack Patches", "Plug-in Presets", "Loops", "Samples", "MIDI Files"] {
    check(Page(rawValue: name) != nil, "\(name) still opens")
}
check(Page(rawValue: "Instrument Patches") == nil && Page(rawValue: "Your Audio Patches") == nil, "the duplicate pages are gone")
check(Page.patchPage(.audioPatches, for: .midi) == .yourInstrumentPatches && Page.patchPage(.yourInstrumentPatches, for: .audio) == .audioPatches,
      "a patch page follows the selected track's kind")
check(Page.patchPage(.loops, for: .midi) == nil, "other pages stay put")
check(Page.externalInstruments.searchGroup == .instruments && Page.internalAudioEffects.searchGroup == .audioEffects, "searching from a plug-in page lists that type first")
print("library layout: \(pass) passed, \(fail) failed")
exit(fail == 0 ? 0 : 1)
