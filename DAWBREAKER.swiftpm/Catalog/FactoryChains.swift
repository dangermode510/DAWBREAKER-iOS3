// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Factory chain presets
//
// Rack chains built the way classic studio chains are patched: the order and settings an
// engineer would reach for on a console session. Each one is a real ChainPreset of Danger
// Audio modules with real parameter values, recalled through the same path as a user's
// .dbchain (fresh instance IDs, so tracks never share modules). Names describe the style of
// chain, never a studio, engineer or third-party product: the gear families (FET, bus compressor,
// passive program EQ, plate, spring, tape) are functional targets, not claimed clones.
//
// Overrides are filtered against each module's descriptor and clamped, so a value that does
// not exist on a module can never reach the engine.

struct FactoryChain: Identifiable {
    let id: String
    let folder: String
    let name: String
    let notes: String
    let modules: [(typeID: String, values: ParameterValues, dryWet: Double)]

    var preset: ChainPreset {
        var rack = Rack()
        for (i, m) in modules.prefix(Rack.slotCount).enumerated() {
            var values = ParameterValues()
            if let d = EffectCatalog.descriptor(for: m.typeID) {
                values = d.defaults
                for (key, v) in m.values {
                    guard let spec = d.spec(key) else { continue }
                    values[key] = spec.clamped(v)
                }
            } else if StockCatalog.descriptor(for: m.typeID)?.kind != .audioEffect {
                continue     // stock effects (Red Clip) load with their own defaults
            }
            var slot = RackSlot(source: .internalModule(typeID: m.typeID), parameters: values)
            slot.dryWet = m.dryWet
            rack.slots[i] = slot
        }
        return ChainPreset(name: name, rack: rack)
    }
}

enum FactoryChains {
    static let folders = ["VOCALS", "DRUMS", "BASS", "GUITAR & KEYS", "MIX BUS & MASTER", "FX SENDS"]

    private static func m(_ typeID: String, _ values: ParameterValues = [:], wet: Double = 1) -> (typeID: String, values: ParameterValues, dryWet: Double) {
        (typeID, values, wet)
    }

    static let all: [FactoryChain] = [
        // VOCALS
        FactoryChain(id: "vox.rock", folder: "VOCALS", name: "Rock Vocal · FET + Plate",
                     notes: "Pre amp with the low end cut, console EQ for presence, a fast FET on the peaks, plate for depth.",
                     modules: [
                        m("danger.preamp", ["pre.hpf": 2, "pre.drive": 2]),
                        m("danger.channelstrip", ["cs.hpf": 90, "cs.mid": 2.5, "cs.midfreq": 3200, "cs.high": 2]),
                        m("danger.black76", ["b76.input": 8, "b76.output": -4, "b76.attack": 0.3, "b76.release": 300, "b76.ratio": 0]),
                        m("danger.digireverb", ["dr.algorithm": 2, "dr.decay": 2.2, "dr.predelay": 20], wet: 0.35)
                     ]),
        FactoryChain(id: "vox.soul", folder: "VOCALS", name: "60s Soul Vocal · Program EQ + Tape",
                     notes: "Passive program EQ lifts the top, gentle compression, warm cassette, then a bright plate.",
                     modules: [
                        m("danger.programeq", ["peq.highfreq": 1, "peq.highboost": 4, "peq.bandwidth": 2.5, "peq.lowfreq": 1, "peq.lowatten": 2]),
                        m("danger.eqcomp", ["eqc.eqin": 0, "eqc.threshold": -16, "eqc.ratio": 3, "eqc.release": 0.6]),
                        m("danger.tapecassette", ["tc.saturation": 4, "tc.wow": 1, "tc.flutter": 1, "tc.noise": 1, "tc.type": 1]),
                        m("danger.digireverb", ["dr.algorithm": 2, "dr.decay": 3.5, "dr.predelay": 10], wet: 0.4)
                     ]),
        FactoryChain(id: "vox.hiphop", folder: "VOCALS", name: "Hip-Hop Lead · Tight & Forward",
                     notes: "Console EQ, FET into a second compressor for a pinned level, short slap and a small room.",
                     modules: [
                        m("danger.channelstrip", ["cs.hpf": 100, "cs.mid": 3, "cs.midfreq": 2500, "cs.high": 3]),
                        m("danger.black76", ["b76.input": 10, "b76.output": -5, "b76.attack": 0.1, "b76.release": 150, "b76.ratio": 1]),
                        m("danger.eqcomp", ["eqc.eqin": 0, "eqc.threshold": -14, "eqc.ratio": 4, "eqc.release": 0.3]),
                        m("danger.digidelay", ["dd.timel": 120, "dd.timer": 128, "dd.feedback": 1.5, "dd.highcut": 5000], wet: 0.4),
                        m("danger.roomreverb", ["rr.size": 25, "rr.decay": 30], wet: 0.25)
                     ]),
        FactoryChain(id: "vox.rnb", folder: "VOCALS", name: "R&B Vocal · Silky Air",
                     notes: "Gentle compression with an airy top, a light doubler, long hall.",
                     modules: [
                        m("danger.eqcomp", ["eqc.high": 4, "eqc.midgain": -2, "eqc.midfreq": 350, "eqc.threshold": -18, "eqc.ratio": 2.5]),
                        m("danger.soundimproved", ["si.process": 3, "si.locontour": 2]),
                        m("danger.multichorus", ["mc.voices": 2, "mc.depth": 15, "mc.detune": 9, "mc.delay": 14], wet: 0.3),
                        m("danger.hallreverb", ["hr.size": 70, "hr.decay": 60, "hr.predelay": 40], wet: 0.35)
                     ]),
        FactoryChain(id: "vox.lofi", folder: "VOCALS", name: "Lo-Fi Vocal · Telephone Tape",
                     notes: "Thin console band, crushed, then cassette wobble.",
                     modules: [
                        m("danger.channelstrip", ["cs.hpf": 300, "cs.mid": 6, "cs.midfreq": 1500, "cs.high": -10]),
                        m("danger.lofi", ["lofi.bits": 10, "lofi.rate": 8000, "lofi.wow": 4, "lofi.noise": 3, "lofi.tone": 3, "lofi.drive": 4]),
                        m("danger.tapecassette", ["tc.type": 0, "tc.saturation": 6, "tc.wow": 6, "tc.flutter": 4, "tc.noise": 4])
                     ]),
        // DRUMS
        FactoryChain(id: "drum.nyc", folder: "DRUMS", name: "Drum Bus · Parallel Smash",
                     notes: "Console EQ, a hard FET slammed and blended back under the dry kit, bus glue.",
                     modules: [
                        m("danger.channelstrip", ["cs.low": 3, "cs.high": 3, "cs.mid": -3, "cs.midfreq": 400]),
                        m("danger.black76", ["b76.input": 18, "b76.output": -10, "b76.attack": 0.6, "b76.release": 100, "b76.ratio": 3], wet: 0.35),
                        m("danger.eqcomp", ["eqc.eqin": 0, "eqc.threshold": -10, "eqc.ratio": 2, "eqc.release": 0.3]),
                        m("danger.redclip")
                     ]),
        FactoryChain(id: "drum.punch", folder: "DRUMS", name: "Kick & Snare · Punch",
                     notes: "Pre amp drive, EQ and a quick compressor, tape to round it.",
                     modules: [
                        m("danger.preamp", ["pre.drive": 4]),
                        m("danger.eqcomp", ["eqc.low": 3, "eqc.high": 2, "eqc.threshold": -12, "eqc.ratio": 4, "eqc.release": 0.15]),
                        m("danger.tapecassette", ["tc.type": 2, "tc.saturation": 5, "tc.wow": 0, "tc.flutter": 0, "tc.noise": 0])
                     ]),
        FactoryChain(id: "drum.room", folder: "DRUMS", name: "Room Mics · Crushed Room",
                     notes: "FET with every ratio in, gated and darkened.",
                     modules: [
                        m("danger.black76", ["b76.input": 20, "b76.output": -12, "b76.attack": 0.02, "b76.release": 50, "b76.ratio": 3]),
                        m("danger.channelstrip", ["cs.gate": 1, "cs.low": 4, "cs.high": -4])
                     ]),
        FactoryChain(id: "drum.gated", folder: "DRUMS", name: "Snare · 80s Gated Room",
                     notes: "A big room cut off short, the classic 80s snare.",
                     modules: [
                        m("danger.eqcomp", ["eqc.high": 3, "eqc.threshold": -14, "eqc.ratio": 4, "eqc.release": 0.2]),
                        m("danger.gatedreverb", ["gr.size": 1.5, "gr.hold": 180, "gr.threshold": -30], wet: 0.6)
                     ]),
        FactoryChain(id: "drum.808", folder: "DRUMS", name: "808 · Heat & Glue",
                     notes: "Saturate the sub so it reads on small speakers, glue it, keep the lows mono.",
                     modules: [
                        m("danger.satx", ["satx.low": 6, "satx.mid": 3, "satx.high": 1, "satx.mode": 1, "satx.output": -4]),
                        m("danger.eqcomp", ["eqc.eqin": 0, "eqc.threshold": -10, "eqc.ratio": 4, "eqc.release": 0.3]),
                        m("danger.imager", ["im.bassmono": 1, "im.bassfreq": 150]),
                        m("danger.redclip")
                     ]),
        // BASS
        FactoryChain(id: "bass.di", folder: "BASS", name: "Bass DI · Program EQ + Tape",
                     notes: "Program EQ low lift with the classic boost-and-cut trick, compression, tape round-off.",
                     modules: [
                        m("danger.programeq", ["peq.lowfreq": 2, "peq.lowboost": 5, "peq.lowatten": 3]),
                        m("danger.eqcomp", ["eqc.eqin": 0, "eqc.threshold": -18, "eqc.ratio": 3, "eqc.release": 0.5]),
                        m("danger.tapecassette", ["tc.type": 1, "tc.saturation": 4, "tc.wow": 0.5, "tc.flutter": 0.5, "tc.noise": 0.5])
                     ]),
        FactoryChain(id: "bass.grit", folder: "BASS", name: "Bass · Grit Amp",
                     notes: "Bass head through a 1x15, FET to flatten the pick.",
                     modules: [
                        m("danger.svt", ["svt.gain": 6, "svt.bass": 6, "svt.midlevel": 2, "svt.treble": 4]),
                        m("danger.cabinet", ["cab.cab": 3]),
                        m("danger.black76", ["b76.input": 8, "b76.output": -4, "b76.attack": 0.5, "b76.release": 400, "b76.ratio": 0])
                     ]),
        // GUITAR & KEYS
        FactoryChain(id: "gtr.surf", folder: "GUITAR & KEYS", name: "Guitar · Amp + Spring",
                     notes: "Clean amp into a slapback and a drippy spring tank.",
                     modules: [
                        m("danger.flexiamp", ["flexi.voice": 0, "flexi.gain": 4, "flexi.treble": 6]),
                        m("danger.cabinet", ["cab.cab": 1]),
                        m("danger.tapeechounit", ["te.time": 110, "te.feedback": 15], wet: 0.5),
                        m("danger.springreverb", ["sr.dwell": 6, "sr.decay": 6, "sr.tension": 4, "sr.drip": 1])
                     ]),
        FactoryChain(id: "gtr.lead", folder: "GUITAR & KEYS", name: "Guitar Lead · Stack & Echo",
                     notes: "Overdrive into a British stack, wide echo, hall.",
                     modules: [
                        m("danger.overscream", ["os.drive": 5, "os.tone": 6]),
                        m("danger.britishlead", ["btl.gain": 8, "btl.middle": 7, "btl.presence": 6]),
                        m("danger.cabinet", ["cab.cab": 2]),
                        m("danger.digidelay", ["dd.timel": 375, "dd.timer": 500, "dd.feedback": 3.5, "dd.width": 100], wet: 0.5),
                        m("danger.hallreverb", ["hr.decay": 50], wet: 0.3)
                     ]),
        FactoryChain(id: "keys.vintage", folder: "GUITAR & KEYS", name: "Keys · Vintage Ensemble",
                     notes: "String ensemble, slow opto tremolo, warm cassette.",
                     modules: [
                        m("danger.stringensemble", ["ens.rate": 4, "ens.depth": 4]),
                        m("danger.optotremolo", ["ot.rate": 4.5, "ot.depth": 25]),
                        m("danger.tapecassette", ["tc.saturation": 3, "tc.wow": 3, "tc.flutter": 2, "tc.noise": 1])
                     ]),
        FactoryChain(id: "keys.organ", folder: "GUITAR & KEYS", name: "Organ · Rotary Cabinet",
                     notes: "Driven rotary speaker into a small room.",
                     modules: [
                        m("danger.rotary", ["rot.speed": 0, "rot.drive": 1]),
                        m("danger.roomreverb", ["rr.size": 35, "rr.decay": 35], wet: 0.3)
                     ]),
        FactoryChain(id: "keys.vinyl", folder: "GUITAR & KEYS", name: "Keys · Dusty Vinyl",
                     notes: "Crushed a little, played back off a worn record.",
                     modules: [
                        m("danger.crusher", ["crush.bits": 12, "crush.rate": 22000, "crush.drive": 1], wet: 0.5),
                        m("danger.phonograph", ["phono.age": 6, "phono.crackle": 4, "phono.noise": 3, "phono.wobble": 3, "phono.rpm": 0])
                     ]),
        // MIX BUS & MASTER
        FactoryChain(id: "bus.console", folder: "MIX BUS & MASTER", name: "Mix Bus · Console Glue",
                     notes: "4:1 bus compression with a touch of top and bottom, 2 dB of make-up.",
                     modules: [
                        m("danger.eqcomp", ["eqc.low": 1, "eqc.high": 1.5, "eqc.threshold": -8, "eqc.ratio": 4, "eqc.release": 0.6, "eqc.output": 2])
                     ]),
        FactoryChain(id: "bus.tape", folder: "MIX BUS & MASTER", name: "Mix Bus · Tape & Program EQ",
                     notes: "Print to tape, passive top lift, gentle glue.",
                     modules: [
                        m("danger.tapecassette", ["tc.type": 2, "tc.saturation": 3, "tc.wow": 0.5, "tc.flutter": 0.5, "tc.noise": 0.5]),
                        m("danger.programeq", ["peq.highfreq": 1, "peq.highboost": 2, "peq.lowboost": 1.5]),
                        m("danger.eqcomp", ["eqc.eqin": 0, "eqc.threshold": -6, "eqc.ratio": 2, "eqc.release": 0.3])
                     ]),
        FactoryChain(id: "master.analog", folder: "MIX BUS & MASTER", name: "Master · Analog Finish",
                     notes: "Program EQ, gentle compression, width with mono lows, Red Clip last.",
                     modules: [
                        m("danger.programeq", ["peq.highfreq": 1, "peq.highboost": 1.5, "peq.lowboost": 1]),
                        m("danger.eqcomp", ["eqc.eqin": 0, "eqc.threshold": -8, "eqc.ratio": 2, "eqc.release": 0.5]),
                        m("danger.imager", ["im.width": 110, "im.bassmono": 1, "im.bassfreq": 120]),
                        m("danger.redclip")
                     ]),
        FactoryChain(id: "master.loud", folder: "MIX BUS & MASTER", name: "Master · Loud & Clean",
                     notes: "Three-band saturation, bus compression, mono lows, Red Clip last.",
                     modules: [
                        m("danger.satx", ["satx.low": 2, "satx.mid": 2, "satx.high": 1, "satx.mode": 0]),
                        m("danger.eqcomp", ["eqc.eqin": 0, "eqc.threshold": -10, "eqc.ratio": 3, "eqc.release": 0.3, "eqc.output": 3]),
                        m("danger.imager", ["im.bassmono": 1, "im.bassfreq": 100]),
                        m("danger.redclip")
                     ]),
        // FX SENDS
        FactoryChain(id: "send.plate", folder: "FX SENDS", name: "Send · Vocal Plate",
                     notes: "Filtered plate for a send bus.",
                     modules: [
                        m("danger.channelstrip", ["cs.hpf": 200]),
                        m("danger.digireverb", ["dr.algorithm": 2, "dr.decay": 2.5, "dr.predelay": 20, "dr.highcut": 9000])
                     ]),
        FactoryChain(id: "send.dub", folder: "FX SENDS", name: "Send · Dub Echo",
                     notes: "Tape echo on the edge of runaway into a spring.",
                     modules: [
                        m("danger.tapeechounit", ["te.time": 500, "te.feedback": 75, "te.wow": 4, "te.record": 7]),
                        m("danger.springreverb", ["sr.decay": 7])
                     ]),
        FactoryChain(id: "send.hall", folder: "FX SENDS", name: "Send · Big Hall",
                     notes: "Long hall, low end cut so it stays out of the kick.",
                     modules: [
                        m("danger.channelstrip", ["cs.hpf": 180]),
                        m("danger.hallreverb", ["hr.size": 90, "hr.decay": 80, "hr.predelay": 30])
                     ]),
        FactoryChain(id: "send.reverse", folder: "FX SENDS", name: "Send · Reverse Swell",
                     notes: "Quarter-note reverse echoes into a swelling inverse reverb.",
                     modules: [
                        m("danger.reverse", ["rv.time": 3, "rv.feedback": 30]),
                        m("danger.inverse", ["iv.rise": 400, "iv.tail": 2])
                     ])
    ]

    static func chains(in folder: String) -> [FactoryChain] { all.filter { $0.folder == folder } }

    /// Library › Audio Patches › Factory: the chains made for a track (the mix bus, master and
    /// send chains stay Efx Rack chains only).
    static let audioPatchFolders = ["VOCALS", "DRUMS", "BASS", "GUITAR & KEYS"]
    static var audioPatchChains: [FactoryChain] { all.filter { audioPatchFolders.contains($0.folder) } }
    static func chain(id: String) -> FactoryChain? { all.first { $0.id == id } }
}

extension FactoryChain {
    /// This chain as a factory audio patch: an audio track's strip with the chain in its Efx Rack,
    /// Input Monitoring Auto and Input 1-2 (what a new audio track has).
    var audioPatch: ChannelStripSetting {
        var t = Track(name: name, kind: .audio)
        t.rack = preset.makeRack()
        return ChannelStripSetting(name: name, track: t)
    }
}
