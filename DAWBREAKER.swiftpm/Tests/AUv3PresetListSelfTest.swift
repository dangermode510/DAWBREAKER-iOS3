// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: AUv3 presets in the Library, the pure rules (Model/AUv3PresetList.swift), R AUV3 PRESETS
//
// Pure: no Session, no AVFoundation. Also run on Linux by tools/auv3presets/check.sh. The
// Library side (folders, search items, loading and undo) is in auv3PresetRegressions
// (Tests/LibraryPagesSelfTest.swift).

enum AUv3PresetListSelfTest {
    static func sheet(_ sub: String, maker: String, name: String, version: UInt32 = 1,
                      factory: [AUv3PresetRecord] = [], user: [AUv3PresetRecord] = [], failed: Bool = false) -> AUv3PresetSheet {
        func code(_ s: String) -> UInt32 { s.utf8.prefix(4).reduce(0) { $0 << 8 | UInt32($1) } }
        return AUv3PresetSheet(type: code("aumu"), subType: code(sub), manufacturer: code("Test"), name: name,
                               manufacturerName: maker, version: version, kind: "INSTRUMENT", factory: factory, user: user, failed: failed)
    }

    static func run(_ check: (Bool, String) -> Void) {
        // What a plug-in reports, tidied.
        let c = AUv3PresetList.clean(factory: [(0, " Init "), (1, ""), (2, "Bass"), (2, "Bass again"), (-1, "stray")],
                                     user: [(-2, "zeta"), (-1, "Alpha"), (-1, "Alpha"), (3, "not a user one"), (-3, "  ")])
        check(c.factory.map(\.name) == ["Init", "Bass"], "R AUV3 PRESETS: factory presets keep the plug-in's order, trimmed, nameless and repeated numbers dropped")
        check(c.user.map(\.name) == ["Alpha", "zeta"], "R AUV3 PRESETS: presets saved in the plug-in are listed by name, once each")
        check(c.factory.allSatisfy { !$0.isUser } && c.user.allSatisfy(\.isUser), "R AUV3 PRESETS: below zero = saved in the plug-in, else factory")

        // Ids: the same preset always gets the same Library / Favorites id.
        let f = AUv3PresetRecord(number: 4, name: "Pad"), u = AUv3PresetRecord(number: -4, name: "Pad")
        check(AUv3PresetList.itemID(key: "aumu/Synt/Test", kind: "INSTRUMENT", record: f) == "auv3preset.INSTRUMENT.aumu/Synt/Test.f.4",
              "R AUV3 PRESETS: a factory preset's id is its plug-in and number")
        check(AUv3PresetList.itemID(key: "aumu/Synt/Test", kind: "INSTRUMENT", record: u) != AUv3PresetList.itemID(key: "aumu/Synt/Test", kind: "INSTRUMENT", record: f),
              "R AUV3 PRESETS: a saved preset never shares a factory preset's id")
        check(AUv3PresetList.key(type: 0x61756D75, subType: 0x53796E74, manufacturer: 0x54657374) == "aumu/Synt/Test",
              "R AUV3 PRESETS: the plug-in key matches the plug-in list's four-character codes")

        // Which plug-ins are read.
        let a = sheet("AAAA", maker: "Zed", name: "Alpha", version: 1, factory: [f])
        let b = sheet("BBBB", maker: "Acme", name: "Beta", version: 1, failed: true)
        let cache = [a.key: a, b.key: b]
        let installed = [AUv3PresetList.Installed(key: a.key, version: 1), AUv3PresetList.Installed(key: b.key, version: 2),
                         AUv3PresetList.Installed(key: "aumu/CCCC/Test", version: 1), AUv3PresetList.Installed(key: a.key, version: 1)]
        check(AUv3PresetList.toRead(installed: installed, cache: cache, everything: false) == [b.key, "aumu/CCCC/Test"],
              "R AUV3 PRESETS: only new plug-ins and updated ones are read (a read one is never loaded again)")
        check(AUv3PresetList.toRead(installed: installed, cache: cache, everything: true) == [a.key, b.key, "aumu/CCCC/Test"],
              "R AUV3 PRESETS: READ AGAIN reads every installed plug-in once")
        check(AUv3PresetList.installedOnly(cache, installed: [installed[0]]).keys.sorted() == [a.key],
              "R AUV3 PRESETS: a deleted plug-in's presets leave the Library")

        // Library order: company, then name; plug-ins without presets are not folders.
        let z = sheet("DDDD", maker: "acme", name: "Zeta", factory: [f])
        let y = sheet("EEEE", maker: "Acme", name: "alpha", user: [u])
        check(AUv3PresetList.withPresets([a, b, z, y]).map(\.name) == ["alpha", "Zeta", "Alpha"],
              "R AUV3 PRESETS: plug-ins with presets, by company then name; empty or unreadable ones left out")

        // The cache file.
        let data = AUv3PresetList.encode(cache) ?? Data()
        check(AUv3PresetList.decode(data) == cache, "R AUV3 PRESETS: the cache reads back exactly what was saved")
        check(AUv3PresetList.decode(Data("{\"version\":99,\"sheets\":[]}".utf8)).isEmpty && AUv3PresetList.decode(Data("junk".utf8)).isEmpty,
              "R AUV3 PRESETS: a cache from another format or a damaged one is ignored (read again)")
    }
}
