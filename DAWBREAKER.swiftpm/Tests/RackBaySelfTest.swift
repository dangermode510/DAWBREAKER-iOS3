import Foundation
@MainActor extension SelfTest {
    static func rackBayRegressions(_ check: (Bool, String) -> Void) {
        let source = PluginSource.internalModule(typeID: TrimProcessor.descriptor.typeID)
        var a = Series500InsertState()
        a.load(source, at: 2); a.load(source, at: 5)
        guard let first = a.bays[2], let second = a.bays[5] else { check(false, "R NATIVE 500: load modules"); return }
        check(first.bypassed && second.bypassed && first.instanceID != second.instanceID, "R NATIVE 500: new bays off and separate")
        a.bays[2]?.dryWet = 0.25; a.bays[2]?.bypassed = false
        a.load(source, at: 2)
        check(a.bays[2]?.dryWet == 0.25 && a.bays[2]?.bypassed == false && a.bays[5]?.instanceID == second.instanceID, "R NATIVE 500: replacement retains mix and power")
        let data = a.encoded()
        check(Series500InsertState.decoded(data) == a, "R NATIVE 500: state round trip")
        let one = Series500InsertInstance(), two = Series500InsertInstance()
        one.projectStateChanged(data); two.projectStateChanged(data)
        if let saved = a.bays[2]?.instanceID, let i = one.runtimeID(for: saved), let j = two.runtimeID(for: saved) {
            check(i != j, "R NATIVE 500: copied rack runtime identities independent")
            _ = one.set(i, ParameterLive.dryWetID, 0.75)
            check(two.live(j, ParameterLive.dryWetID)?.value == 0.25, "R NATIVE 500: independent module state")
        } else { check(false, "R NATIVE 500: runtime identities restored") }
        let empty = Series500InsertProcessor(state: Series500InsertState(), runtimeIDs: [:])
        empty.prepare(sampleRate: 48000, maximumFrames: 128)
        check(empty.children.isEmpty && empty.latencySamples == 0, "R NATIVE 500: empty rack has no child DSP or latency")
    }
}
