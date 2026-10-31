// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Factory chain presets
//
// Rack chains built the way classic studio chains are patched: the order and settings an
// engineer would reach for on a console session. Each one is a real ChainPreset of Danger
// Audio modules with real parameter values, recalled through the same path as a user's
// .dbchain (fresh instance IDs, so tracks never share modules). Names describe the style of
// chain, never a studio, engineer or third-party product: the gear families (FET, opto, VCA
// bus, passive program EQ, plate, spring, tape) are functional targets, not claimed clones.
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
        FactoryChain(id: "vox.rock", folder: "VOCALS", name: "Rock Vocal · FET into Opto",
                     notes: "Fast FET catches peaks, the opto levels the phrase, console EQ for presence, plate for depth.",
                     modules: [
                        m("danger.desk", ["desk.hpf": 90, "desk.hmf.gain": 2.5, "desk.hmf.freq": 3200, "desk.hf.gain": 2, "desk.lmf.gain": -2, "desk.lmf.freq": 300]),
                        m("danger.fast", ["fast.input": 8, "fast.output": -4, "fast.attack": 0.4, "fast.release": 0.8, "fast.ratio": 0]),
                        m("danger.glow", ["glow.peak": 18, "glow.gain": 12]),
                        m("danger.sibil", ["sibil.frequency": 6800, "sibil.threshold": -22, "sibil.range": 8]),
                        m("danger.plate", ["plate.decay": 4, "plate.predelay": 2, "plate.damp": 4, "plate.mix": 2.5])
                     ]),
        FactoryChain(id: "vox.soul", folder: "VOCALS", name: "60s Soul Vocal · Program EQ + Plate",
                     notes: "Passive program EQ lifts the top, opto smooths, warm tape, then a big bright plate.",
                     modules: [
                        m("danger.heritage", ["heritage.highboost": 4, "heritage.highf": 4, "heritage.bandwidth": 6, "heritage.lowcut": 2]),
                        m("danger.glow", ["glow.peak": 22, "glow.gain": 14]),
                        m("danger.reel", ["reel.speed": 1, "reel.drive": 4, "reel.wow": 10, "reel.hiss": 4]),
                        m("danger.plate", ["plate.decay": 6, "plate.predelay": 1, "plate.damp": 2, "plate.mix": 3.5])
                     ]),
        FactoryChain(id: "vox.hiphop", folder: "VOCALS", name: "Hip-Hop Lead · Tight & Forward",
                     notes: "Pitch-tight, FET into VCA for a pinned level, de-essed, short slap and a small room.",
                     modules: [
                        m("danger.tune", ["tune.speed": 15, "tune.amount": 85]),
                        m("danger.desk", ["desk.hpf": 100, "desk.hmf.gain": 3, "desk.hmf.freq": 2500, "desk.hf.gain": 3, "desk.hf.freq": 12000]),
                        m("danger.fast", ["fast.input": 10, "fast.output": -5, "fast.attack": 0.2, "fast.release": 0.5, "fast.ratio": 1]),
                        m("danger.press", ["press.input": 4, "press.ratio": 1, "press.attack": 5, "press.release": 120]),
                        m("danger.sibil", ["sibil.frequency": 7000, "sibil.threshold": -24, "sibil.range": 10]),
                        m("danger.echo", ["echo.sync": 5, "echo.feedback": 12, "echo.tone": 4000, "echo.mix": 12]),
                        m("danger.irroom", ["irroom.space": 0, "irroom.mix": 12])
                     ]),
        FactoryChain(id: "vox.rnb", folder: "VOCALS", name: "R&B Vocal · Silky Air",
                     notes: "Gentle opto, airy top shelf, widened doubles feel, long hall.",
                     modules: [
                        m("danger.tune", ["tune.speed": 40, "tune.amount": 70]),
                        m("danger.glow", ["glow.peak": 16, "glow.gain": 11]),
                        m("danger.sculpt", ["sculpt.hf.gain": 4, "sculpt.hf.freq": 10000, "sculpt.lm.gain": -2, "sculpt.lm.freq": 350]),
                        m("danger.sibil", ["sibil.frequency": 7500, "sibil.threshold": -26, "sibil.range": 9]),
                        m("danger.shift", ["shift.detune": 9, "shift.delay": 14, "shift.mix": 25]),
                        m("danger.space", ["space.type": 1, "space.size": 7, "space.decay": 6, "space.predelay": 40, "space.mix": 22])
                     ]),
        FactoryChain(id: "vox.lofi", folder: "VOCALS", name: "Lo-Fi Vocal · Telephone Tape",
                     notes: "Band-limited console filters, overdriven, cassette-speed tape wobble.",
                     modules: [
                        m("danger.desk", ["desk.hpf": 180, "desk.lpf": 4000, "desk.hmf.gain": 6, "desk.hmf.freq": 1500]),
                        m("danger.over", ["over.drive": 6, "over.tone": 4, "over.level": 4, "over.circuit": 1]),
                        m("danger.reel", ["reel.speed": 0, "reel.drive": 8, "reel.wow": 60, "reel.hiss": 30])
                     ]),
        // DRUMS
        FactoryChain(id: "drum.nyc", folder: "DRUMS", name: "Drum Bus · Parallel Smash",
                     notes: "Console EQ, a hard FET slammed and blended back under the dry kit.",
                     modules: [
                        m("danger.desk", ["desk.lf.gain": 3, "desk.lf.freq": 60, "desk.hf.gain": 3, "desk.lmf.gain": -3, "desk.lmf.freq": 400]),
                        m("danger.fast", ["fast.input": 18, "fast.output": -10, "fast.attack": 1.5, "fast.release": 0.4, "fast.ratio": 3], wet: 0.35),
                        m("danger.glue", ["glue.threshold": -8, "glue.ratio": 2, "glue.attack": 30, "glue.release": 0.3]),
                        m("danger.redclip")
                     ]),
        FactoryChain(id: "drum.punch", folder: "DRUMS", name: "Kick & Snare · Punch",
                     notes: "Transient lift, VCA with slow attack to let the stick through, tape to round it.",
                     modules: [
                        m("danger.transient", ["transient.attack": 40, "transient.sustain": -15]),
                        m("danger.press", ["press.input": 6, "press.attack": 10, "press.release": 100, "press.ratio": 1]),
                        m("danger.reel", ["reel.speed": 1, "reel.drive": 6, "reel.wow": 0, "reel.hiss": 0])
                     ]),
        FactoryChain(id: "drum.room", folder: "DRUMS", name: "Room Mics · Crushed Room",
                     notes: "Gate the tail, FET everything-in, dark and huge.",
                     modules: [
                        m("danger.silence", ["silence.threshold": -45, "silence.range": -20, "silence.release": 250]),
                        m("danger.fast", ["fast.input": 20, "fast.output": -12, "fast.attack": 0.1, "fast.release": 0.3, "fast.ratio": 3]),
                        m("danger.desk", ["desk.lpf": 9000, "desk.lf.gain": 4])
                     ]),
        FactoryChain(id: "drum.808", folder: "DRUMS", name: "808 · Heat & Glue",
                     notes: "Saturate the sub so it reads on small speakers, glue it, keep the lows mono.",
                     modules: [
                        m("danger.heat", ["heat.drive": 10, "heat.bias": 55, "heat.tone": 9000, "heat.output": -6]),
                        m("danger.glue", ["glue.threshold": -10, "glue.ratio": 4, "glue.attack": 3, "glue.release": 0.3]),
                        m("danger.field", ["field.bassmono": 150]),
                        m("danger.redclip")
                     ]),
        // BASS
        FactoryChain(id: "bass.di", folder: "BASS", name: "Bass DI · Opto + Tape",
                     notes: "Program EQ low lift with the classic boost-and-cut trick, opto, tape round-off.",
                     modules: [
                        m("danger.heritage", ["heritage.lowf": 1, "heritage.lowboost": 5, "heritage.lowcut": 3]),
                        m("danger.glow", ["glow.peak": 24, "glow.gain": 14]),
                        m("danger.reel", ["reel.speed": 1, "reel.drive": 5, "reel.wow": 5, "reel.hiss": 2])
                     ]),
        FactoryChain(id: "bass.grit", folder: "BASS", name: "Bass · Grit Amp",
                     notes: "Bass rig through the 8x10, FET to flatten the pick.",
                     modules: [
                        m("danger.amproom", ["amp.gain": 6, "amp.bass": 6, "amp.mid": 6, "amp.treble": 4, "amp.cab": 3]),
                        m("danger.fast", ["fast.input": 8, "fast.output": -4, "fast.attack": 3, "fast.release": 1, "fast.ratio": 0])
                     ]),
        // GUITAR & KEYS
        FactoryChain(id: "gtr.surf", folder: "GUITAR & KEYS", name: "Guitar · Amp + Spring",
                     notes: "Clean-ish amp into a drippy spring tank and a slapback.",
                     modules: [
                        m("danger.amproom", ["amp.gain": 4, "amp.treble": 6, "amp.cab": 0]),
                        m("danger.tapeecho", ["tape.time": 110, "tape.feedback": 15, "tape.mix": 20]),
                        m("danger.spring", ["spring.tension": 4, "spring.decay": 6, "spring.mix": 4])
                     ]),
        FactoryChain(id: "gtr.lead", folder: "GUITAR & KEYS", name: "Guitar Lead · Stack & Echo",
                     notes: "Driven stack, dotted-eighth echo, hall.",
                     modules: [
                        m("danger.over", ["over.drive": 5, "over.tone": 6]),
                        m("danger.amproom", ["amp.gain": 8, "amp.mid": 7, "amp.presence": 6, "amp.cab": 2]),
                        m("danger.echo", ["echo.sync": 6, "echo.feedback": 35, "echo.pingpong": 1, "echo.mix": 25]),
                        m("danger.space", ["space.type": 1, "space.decay": 5, "space.mix": 18])
                     ]),
        FactoryChain(id: "keys.vintage", folder: "GUITAR & KEYS", name: "Keys · Vintage Ensemble",
                     notes: "Ensemble chorus, slow tremolo, warm tape.",
                     modules: [
                        m("danger.ensemble", ["ensemble.rate": 0.5, "ensemble.depth": 40, "ensemble.mix": 40]),
                        m("danger.motion", ["motion.rate": 4.5, "motion.depth": 25, "motion.mode": 1]),
                        m("danger.reel", ["reel.speed": 1, "reel.drive": 3, "reel.wow": 15, "reel.hiss": 5])
                     ]),
        FactoryChain(id: "keys.vinyl", folder: "GUITAR & KEYS", name: "Keys · Dusty Vinyl",
                     notes: "Crushed a little, played back off a worn record.",
                     modules: [
                        m("danger.crush", ["crush.bits": 12, "crush.rate": 22000, "crush.mix": 50]),
                        m("danger.reel", ["reel.type": 1, "reel.speed": 0, "reel.wow": 30, "reel.hiss": 35, "reel.drive": 2])
                     ]),
        // MIX BUS & MASTER
        FactoryChain(id: "bus.console", folder: "MIX BUS & MASTER", name: "Mix Bus · British Console",
                     notes: "VCA bus compressor at 4:1, slow attack, auto release, 2 dB of glue.",
                     modules: [
                        m("danger.glue", ["glue.threshold": -6, "glue.ratio": 4, "glue.attack": 30, "glue.release": 0.6, "glue.schpf": 90, "glue.makeup": 2]),
                        m("danger.sculpt", ["sculpt.hf.gain": 1.5, "sculpt.hf.freq": 12000, "sculpt.lf.gain": 1, "sculpt.lf.freq": 40])
                     ]),
        FactoryChain(id: "bus.tape", folder: "MIX BUS & MASTER", name: "Mix Bus · Tape & Program EQ",
                     notes: "Print through 15 ips, passive top lift, gentle glue.",
                     modules: [
                        m("danger.reel", ["reel.speed": 1, "reel.drive": 3, "reel.wow": 5, "reel.hiss": 2]),
                        m("danger.heritage", ["heritage.highboost": 2, "heritage.highf": 6, "heritage.lowboost": 1.5]),
                        m("danger.glue", ["glue.threshold": -4, "glue.ratio": 2, "glue.attack": 10, "glue.release": 0.3])
                     ]),
        FactoryChain(id: "master.analog", folder: "MIX BUS & MASTER", name: "Master · Analog Finish",
                     notes: "Program EQ, opto, width, brickwall at -0.3.",
                     modules: [
                        m("danger.heritage", ["heritage.highboost": 1.5, "heritage.highf": 6, "heritage.lowboost": 1]),
                        m("danger.glow", ["glow.peak": 8, "glow.gain": 10]),
                        m("danger.field", ["field.width": 110, "field.bassmono": 120]),
                        m("danger.brick", ["brick.ceiling": -0.3, "brick.gain": 3, "brick.release": 80]),
                        m("danger.redclip")
                     ]),
        FactoryChain(id: "master.loud", folder: "MIX BUS & MASTER", name: "Master · Loud & Clean",
                     notes: "Three-band control, bus glue, limiter, Red Clip last.",
                     modules: [
                        m("danger.bandpress", ["bandpress.ratio": 2, "bandpress.lowt": -18, "bandpress.midt": -16, "bandpress.hight": -18]),
                        m("danger.glue", ["glue.threshold": -6, "glue.ratio": 2, "glue.attack": 10, "glue.release": 0.3]),
                        m("danger.brick", ["brick.ceiling": -1, "brick.gain": 5, "brick.release": 60]),
                        m("danger.redclip")
                     ]),
        // FX SENDS
        FactoryChain(id: "send.plate", folder: "FX SENDS", name: "Send · Vocal Plate",
                     notes: "Filtered, full-wet plate for a send bus.",
                     modules: [
                        m("danger.desk", ["desk.hpf": 200, "desk.lpf": 9000]),
                        m("danger.plate", ["plate.decay": 5, "plate.predelay": 2, "plate.mix": 10])
                     ]),
        FactoryChain(id: "send.dub", folder: "FX SENDS", name: "Send · Dub Echo",
                     notes: "Tape echo on the edge of runaway into a spring.",
                     modules: [
                        m("danger.tapeecho", ["tape.sync": 6, "tape.feedback": 75, "tape.wow": 35, "tape.drive": 5, "tape.mix": 100]),
                        m("danger.spring", ["spring.decay": 7, "spring.mix": 5])
                     ]),
        FactoryChain(id: "send.hall", folder: "FX SENDS", name: "Send · Big Hall",
                     notes: "Long hall, low end cut so it stays out of the kick.",
                     modules: [
                        m("danger.desk", ["desk.hpf": 180]),
                        m("danger.space", ["space.type": 1, "space.size": 9, "space.decay": 8, "space.predelay": 30, "space.mix": 100])
                     ])
    ]

    static func chains(in folder: String) -> [FactoryChain] { all.filter { $0.folder == folder } }
}
