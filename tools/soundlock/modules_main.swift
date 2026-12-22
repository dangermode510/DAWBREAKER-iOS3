import Foundation
// R SOUND LOCK, 500-series modules: every module the rack can load (listed and retired), built
// the way the rack builds it, its controls set and settled (no glide), each signal rendered in
// the uneven block pattern. SL_ONLY=NAME for one module.
AudioRandom.fixedSeed = 0x50_0D
let only = ProcessInfo.processInfo.environment["SL_ONLY"]
let t0 = Date()
var plugins = 0, lines = 0
for d in EffectCatalog.loadable where only == nil || d.displayName == only || d.typeID == only {
    plugins += 1
    for setting in SoundLock.settings {
        let entries = SoundLock.signals.map { sig -> String in
            let p = d.make()
            p.prepare(sampleRate: SoundLock.rate, maximumFrames: SoundLock.maxBlock)
            for s in d.parameters { p.setParameter(s.id, value: SoundLock.value(s, setting.travel)) }
            p.reset()
            return SoundLock.effect(sig) { l, r, n in p.process(StereoBlock(left: l, right: r, frames: n)) }
        }
        SoundLock.line("module/\(d.displayName) [\(d.typeID)]", setting.name, entries)
        lines += 1
    }
}
SoundLock.done("modules", plugins, lines, since: t0)
