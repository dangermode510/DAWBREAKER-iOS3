import Foundation
@MainActor extension SelfTest {
    static func efxRackOrderRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-500-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let t = Track(name: "500 INSERTS", kind: .audio)
        s.edit("Track") { $0.tracks.append(t) }
        let rack = PluginSource.internalModule(typeID: Series500Stock.typeID)
        let eq = PluginSource.internalModule(typeID: PrismEQStock.descriptor.typeID)
        _ = s.loadEffect(rack, channelID: t.id, into: nil)
        _ = s.loadEffect(eq, channelID: t.id, into: nil)
        _ = s.loadEffect(rack, channelID: t.id, into: nil)
        let inserts = s.project.track(t.id)?.rack.quickLoaded ?? []
        guard inserts.count == 3 else { check(false, "R NATIVE 500: two racks and EQ are three normal inserts"); return }
        check(inserts[0].source == rack && inserts[1].source == eq && inserts[2].source == rack, "R NATIVE 500: arbitrary insert order")
        check(inserts[0].instanceID != inserts[2].instanceID && inserts[0].bypassed && inserts[2].bypassed, "R NATIVE 500: independent parent IDs, off by default")
        check(s.project.track(t.id)?.rack.efxLoaded.isEmpty == true, "R NATIVE 500: no track-owned modules")
        s.moveAudioFX(channelID: t.id, from: 2, to: 0)
        check(s.project.track(t.id)?.rack.quickLoaded.map(\.instanceID) == [inserts[2], inserts[0], inserts[1]].map(\.instanceID), "R NATIVE 500: move across ordinary FX")
        s.undo()
        check(s.project.track(t.id)?.rack.quickLoaded.map(\.instanceID) == inserts.map(\.instanceID), "R NATIVE 500: undo insert move")
    }
}
