// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Factory chain presets
//
// Whole-rack chains: the modules, their order and their settings, the way an engineer patches a
// rack for a vocal, a drum bus or a master. Each module in a chain starts from one of its own
// factory presets (Catalog/ModuleFactoryPresets.swift) and may adjust a few controls on top, so a
// chain and the presets it is built from always sound the same; the slot shows the preset's name.
// Names describe the use, never a studio, engineer or product. Chains use the modules the Efx
// Rack lists (the check fails on a retired one). Red Clip (a stock 500-series panel) loads with
// its own defaults.
//
// Recalled through the same path as a user's .dbchain (fresh instance IDs, so tracks never share
// modules): Efx Rack › CHAIN PRESET, Library › Audio Patches › Factory (the track chains) and
// search. The rack the chain makes (`preset`, `audioPatch`) is in Catalog/FactoryChainRack.swift.
// Overrides are filtered against each module's descriptor and clamped there, so a value that does
// not exist on a module can never reach the engine. tools/modulepresets/check.sh renders every
// chain through its modules on Linux.

struct FactoryChain: Identifiable {
    /// One module of the chain: its factory preset (by name) plus any controls set on top.
    struct Module {
        let typeID: String
        let preset: String?
        let values: [String: Double]
        /// The slot's Dry/Wet; nil = the preset's, else fully wet.
        let dryWet: Double?
    }

    let id: String
    let folder: String
    let name: String
    let notes: String
    let modules: [Module]
}

enum FactoryChains {
    static let folders = ["VOCALS", "DRUMS", "BASS", "GUITAR & KEYS", "LO-FI & CREATIVE", "PODCAST & VOICE", "MIX BUS & MASTER", "FX SENDS"]

    /// A module from its factory preset, with `values` (full parameter IDs) set on top.
    private static func m(_ typeID: String, _ preset: String? = nil, _ values: [String: Double] = [:], wet: Double? = nil) -> FactoryChain.Module {
        FactoryChain.Module(typeID: typeID, preset: preset, values: values, dryWet: wet)
    }

    private static func chain(_ id: String, _ folder: String, _ name: String, _ notes: String, _ modules: [FactoryChain.Module]) -> FactoryChain {
        FactoryChain(id: id, folder: folder, name: name, notes: notes, modules: modules)
    }

    static let all: [FactoryChain] = vocals + drums + bass + guitarAndKeys + creative + voice + mixBus + sends

    static let vocals: [FactoryChain] = [
        chain("vox.rock", "VOCALS", "Rock Vocal · Bite & Plate", "Pre amp warmth, presence EQ, a FET leveling the peaks, de-essed, bright plate.", [
            m("danger.preamp", "Vocal Warmth"), m("danger.sculpt", "Vocal Presence"), m("danger.black76", "Vocal Leveler"),
            m("danger.sibil", "Male Vocal De-Ess"), m("danger.plate", "Bright Vocal Plate"),
        ]),
        chain("vox.soul", "VOCALS", "Soul Vocal · Warm & Bright", "Passive program EQ for air, optical leveling, warm tape, a long plate.", [
            m("danger.programeq", "Vocal Air"), m("danger.glow", "Smooth Vocal"), m("danger.tapecassette", "Warm Vocal Tape"),
            m("danger.plate", "Long Ballad Plate"),
        ]),
        chain("vox.hiphop", "VOCALS", "Hip-Hop Lead · Tight & Forward", "Forward EQ, FET into opto for a pinned level, de-essed, short slap and a little air.", [
            m("danger.sculpt", "Rap Vocal Forward"), m("danger.black76", "Rap Vocal Pin"), m("danger.glow", "Smooth Vocal"),
            m("danger.sibil", "Male Vocal De-Ess"), m("danger.digidelay", "Vocal Slapback"), m("danger.ambience", "Vocal Ambience"),
        ]),
        chain("vox.rnb", "VOCALS", "R&B Vocal · Silky Air", "Smooth EQ and compression, velvet opto, de-essed, top air, a thickener and a ballad hall.", [
            m("danger.eqcomp", "Smooth Vocal"), m("danger.glow", "Velvet Leveler"), m("danger.sibil", "Female Vocal De-Ess"),
            m("danger.programeq", "Vocal Air"), m("danger.shift", "Vocal Thickener"), m("danger.hallreverb", "Ballad Hall"),
        ]),
        chain("vox.pop", "VOCALS", "Pop Lead · Polished", "Tight pitch correction, the full channel strip, FET bite, de-essed, eighth echo and plate space.", [
            m("danger.tune", "Pop Tight"), m("danger.desk", "Lead Vocal Strip"), m("danger.fast", "Vocal Bite", ["fast.output": -2]),
            m("danger.sibil", "Female Vocal De-Ess"), m("danger.tapeecho", "Eighth Note Echo"), m("danger.space", "Vocal Plate Space"),
        ]),
        chain("vox.trap", "VOCALS", "Trap Vocal · Hard Tune", "Instant pitch correction, forward EQ, aggressive FET, hard de-ess, dotted ping pong and hall.", [
            m("danger.tune", "Hard Tune Effect"), m("danger.sculpt", "Rap Vocal Forward"), m("danger.fast", "Aggressive Vocal"),
            m("danger.sibil", "Hard De-Ess"), m("danger.digidelay", "Ping Pong Dotted (120 BPM)"), m("danger.hallreverb", "Vocal Hall"),
        ]),
        chain("vox.ballad", "VOCALS", "Ballad Vocal · Big Hall", "Pre amp warmth, polished EQ and compression, velvet opto, warm repeats and a long hall.", [
            m("danger.preamp", "Vocal Warmth"), m("danger.eqcomp", "Vocal Polish"), m("danger.glow", "Velvet Leveler"),
            m("danger.sibil", "Female Vocal De-Ess"), m("danger.tapeecho", "Quarter Warm Repeats", ["tape.mix": 15]), m("danger.hallreverb", "Ballad Hall"),
        ]),
        chain("vox.backing", "VOCALS", "Backing Vocals · Wide & Tucked", "Thinner strip, bus glue, widened with micro-pitch, set back in a room.", [
            m("danger.desk", "Backing Vocal Strip"), m("danger.glue", "Vocal Bus Glue"), m("danger.shift", "Wide Backing Vocals"),
            m("danger.roomreverb", "Vocal Room"),
        ]),
        chain("vox.adlib", "VOCALS", "Ad-Lib · Thin & Wide", "Band-limited, compressed hard, spread wide and echoed so it sits behind the lead.", [
            m("danger.filterr", "Radio Band"), m("danger.fast", "Aggressive Vocal", ["fast.output": -7]), m("danger.shift", "Wide Backing Vocals"),
            m("danger.digidelay", "Quarter Echo (120 BPM)"),
        ]),
        chain("vox.lofi", "VOCALS", "Lo-Fi Vocal · Telephone Tape", "A thin telephone band, sampler grit, then a worn tape wobble.", [
            m("danger.tonecontrol", "Telephone Band"), m("danger.lofi", "Lo-Fi Vocal"), m("danger.tapecassette", "Worn Pocket Player", ["tc.wow": 4, "tc.flutter": 3]),
        ]),
    ]


    // Standalone Audio FX vocal patches. Keep legacy rack recipes for old rack-chain
    // compatibility and their DSP tests; the Library and defaults use these replacements.
    private static func vocalEQ(_ hp: Double, _ mud: Double, _ presence: Double, _ air: Double, lp: Double? = nil) -> FactoryChain.Module {
        var v: [String: Double] = ["truephase.on1": 1, "truephase.freq1": hp, "truephase.gain1": 1,
            "truephase.freq3": 280, "truephase.gain3": mud, "truephase.q3": 1.2,
            "truephase.freq5": 3200, "truephase.gain5": presence, "truephase.q5": 0.9,
            "truephase.freq7": 11000, "truephase.gain7": air]
        if let lp { v["truephase.on8"] = 1; v["truephase.freq8"] = lp; v["truephase.gain8"] = 2 }
        return m("danger.truephase", nil, v)
    }
    private static func consoleEQ(_ low: Double, _ mid: Double, _ air: Double) -> FactoryChain.Module {
        m("danger.studioconsoleeq", nil, ["vconsole.eq": 1, "vconsole.lowfreq": 3, "vconsole.midfreq": 4, "vconsole.low": low, "vconsole.mid": mid, "vconsole.hf": air])
    }
    private static func tube(_ air: Double) -> FactoryChain.Module {
        m("danger.studiotubeeq", nil, ["vtube.highfreq": 5, "vtube.highboost": air, "vtube.bandwidth": 5, "vtube.midin": 0])
    }
    private static func fet(_ input: Double, _ output: Double, _ attack: Double, _ release: Double, _ ratio: Double = 0) -> FactoryChain.Module {
        m("danger.fet", nil, ["fet.input": input, "fet.output": output, "fet.attack": attack, "fet.release": release, "fet.ratio": ratio])
    }
    private static func opto(_ peak: Double, _ gain: Double) -> FactoryChain.Module {
        m("danger.opto", nil, ["opto.peak": peak, "opto.gain": gain])
    }
    private static func red(_ threshold: Double, _ ratio: Double, _ makeup: Double, mix: Double = 100) -> FactoryChain.Module {
        m("danger.redcomp", nil, ["redcomp.threshold": threshold, "redcomp.ratio": ratio, "redcomp.attack": 3,
                                  "redcomp.auto": 1, "redcomp.makeup": makeup, "redcomp.mix": mix])
    }
    private static func ess(_ hz: Double, _ threshold: Double, _ range: Double) -> FactoryChain.Module {
        m("danger.studiodeesser", nil, ["sibil.frequency": hz, "sibil.threshold": threshold, "sibil.range": range, "sibil.split": 1])
    }
    private static func tune(_ speed: Double, _ amount: Double, _ human: Double) -> FactoryChain.Module {
        m("danger.pitchline", nil, ["pitchline.songkey": 1, "pitchline.speed": speed, "pitchline.amount": amount,
                                    "pitchline.humanize": human, "pitchline.flex": human / 2, "pitchline.vibrato": human])
    }
    private static func tape(_ time: Double, _ feedback: Double, _ mix: Double, sync: Double = 0) -> FactoryChain.Module {
        m("danger.studiotapedelay", nil, ["tape.time": time, "tape.sync": sync, "tape.feedback": feedback,
                                         "tape.wow": 8, "tape.drive": 2, "tape.mix": mix])
    }
    private static func stereo(_ left: Double, _ right: Double, _ feedback: Double, _ wet: Double) -> FactoryChain.Module {
        m("danger.studiostereodelay", nil, ["dd.timel": left, "dd.timer": right, "dd.feedback": feedback,
            "dd.lowcut": 180, "dd.highcut": 5200, "dd.width": 85, "dd.sync": 0, "dd.link": 0], wet: wet)
    }
    private static func space(_ room: Double, _ decay: Double, _ pre: Double, _ mix: Double, high: Double = 8500) -> FactoryChain.Module {
        m("danger.halo", nil, ["halo.room": room, "halo.decay": decay, "halo.predelay": pre,
                               "halo.lowcut": 180, "halo.highcut": high, "halo.mix": mix])
    }
    private static func thick(_ mix: Double) -> FactoryChain.Module {
        m("danger.stockchorus", nil, ["chorus.mode": 1, "chorus.mix": mix, "chorus.width": 80, "chorus.feedback": 0])
    }
    private static func color(_ amount: Double, _ wet: Double) -> FactoryChain.Module {
        m("danger.studiocolorglow", nil, ["satx.low": 1, "satx.mid": amount, "satx.high": 1, "satx.mode": 1, "satx.link": 1], wet: wet)
    }
    private static func vocal(_ id: String, _ name: String, _ note: String, _ modules: [FactoryChain.Module]) -> FactoryChain {
        chain(id, "VOCALS", name, note, modules)
    }
    static let stockVocals: [FactoryChain] = [
        vocal("vox.rock", "Rock Vocal · Bite & Plate", "Analog bite, controlled peaks and a bright plate.", [
            vocalEQ(85, -2, 2.5, 1), consoleEQ(0, 1, 1), fet(30, 26, 3, 5), ess(6500, -24, 6), space(3, 1.8, 30, 12)]),
        vocal("vox.soul", "Soul Vocal · Warm & Bright", "Warm optical leveling, tape color and a long plate.", [
            vocalEQ(75, -1.5, 0.5, 0.5), opto(45, 56), tube(1.7), color(2.5, 0.15), space(3, 2.6, 35, 17)]),
        vocal("vox.hiphop", "Hip-Hop Lead · Tight & Forward", "Serial FET and optical leveling, short slap, focused lead.", [
            vocalEQ(85, -3, 2, 1), fet(34, 26, 5, 6, 1), opto(32, 52), ess(6500, -25, 7), tape(95, 12, 8), space(0, 0.55, 18, 5)]),
        vocal("vox.rnb", "R&B Vocal · Silky Air", "Velvet leveling, restrained width and filtered hall.", [
            vocalEQ(80, -2, 0.8, 1), red(-9, 2, 2), opto(38, 54), tube(1.6), ess(7200, -25, 6), thick(7), space(1, 2.8, 40, 15)]),
        vocal("vox.pop", "Pop Lead · Polished", "Tight pitch, analog presence, controlled sibilance and plate.", [
            tune(15, 100, 20), vocalEQ(90, -2.5, 2, 2.5), fet(30, 26, 4, 5), ess(7200, -26, 7), tape(250, 20, 9, sync: 5), space(3, 1.8, 35, 10)]),
        vocal("vox.trap", "Trap Vocal · Hard Tune", "Hard pitch lock, fast FET, filtered stereo repeats.", [
            tune(0, 100, 0), vocalEQ(100, -3, 2, 1.5), fet(34, 25, 6, 6, 1), ess(6800, -26, 9), stereo(250, 375, 2.4, 0.08), space(1, 2.1, 32, 10)]),
        vocal("vox.ballad", "Ballad Vocal · Big Hall", "Natural dynamics, warm repeats and spacious hall.", [
            vocalEQ(70, -1.5, 0.8, 2), consoleEQ(0, 0, 1.5), opto(37, 54), ess(7000, -24, 5), tape(500, 22, 10, sync: 8), space(1, 3.5, 45, 19)]),
        vocal("vox.backing", "Backing Vocals · Wide & Tucked", "Lean harmonies, gentle glue and stereo chorus.", [
            vocalEQ(150, -3, -1, 0), m("danger.buscomp", nil, ["buscomp.threshold": -3, "buscomp.ratio": 0, "buscomp.attack": 4, "buscomp.release": 4, "buscomp.hpf": 100, "buscomp.makeup": 1]), thick(25), space(0, 1.1, 18, 16)]),
        vocal("vox.adlib", "Ad-Lib · Thin & Wide", "Band-limited ad-libs, pinned peaks and wide echoes.", [
            vocalEQ(220, -2, 1, -2, lp: 7200), fet(35, 22, 6, 7, 1), thick(25), stereo(250, 500, 3, 0.16)]),
        vocal("vox.lofi", "Lo-Fi Vocal · Telephone Tape", "Telephone EQ, mild digital grit and worn tape repeats.", [
            vocalEQ(320, -2, 2, -5, lp: 3600), color(4, 0.35), tape(110, 18, 12)]),
        vocal("vox.gunna", "Gunna Inspired · Velvet Trap", "Smooth tuned melodic rap; warm body and soft wide tails.", [
            tune(12, 100, 16), vocalEQ(85, -2.5, 1.4, 2), fet(31, 26, 4, 6), opto(35, 54), ess(6500, -25, 6), stereo(250, 375, 2.2, 0.08), space(3, 2, 40, 12)]),
        vocal("vox.thug", "Young Thug Inspired · Elastic Melody", "Firm pitch, agile peak control, bright animated doubles.", [
            tune(5, 100, 8), vocalEQ(105, -2, 2.5, 1.5), fet(34, 26, 5, 7, 1), ess(7000, -26, 8), thick(12), stereo(180, 375, 3, 0.1), space(1, 2.5, 35, 13)]),
        vocal("vox.future", "Future Inspired · Dark Melodic Trap", "Strong correction, dense midrange, dark tape and hall.", [
            tune(2, 100, 5), vocalEQ(80, -1.5, 1, -0.5), fet(34, 25, 5, 6, 1), opto(38, 54), ess(5900, -25, 7), tape(380, 28, 12), space(7, 2.8, 30, 14, high: 4800)]),
        vocal("vox.don", "Don Toliver Inspired · Floating Space", "Tuned, airy and spacious with a centered dry vocal.", [
            tune(8, 100, 12), vocalEQ(100, -3, 1, 3), opto(42, 56), ess(7000, -24, 7), thick(15), stereo(250, 500, 3, 0.12), space(1, 3.2, 48, 19)]),
        vocal("vox.chris", "Chris Brown Inspired · Silky Lead", "Natural melodic correction, polished analog serial leveling.", [
            tune(35, 90, 35), vocalEQ(80, -2, 1.5, 2.5), fet(29, 26, 3, 5), opto(37, 55), ess(7200, -25, 6), tape(95, 15, 7), space(3, 1.7, 32, 10)]),
        vocal("vox.laroi", "The Kid LAROI Inspired · Emotional Pop", "Forward, intimate verses and bright, sustained hooks.", [
            tune(18, 95, 25), vocalEQ(90, -2, 2.5, 2), red(-12, 3, 3), ess(6800, -26, 7), tape(250, 23, 9, sync: 5), space(3, 2.2, 38, 13)]),
        vocal("vox.yeat", "YEAT Inspired · Rage Vocal", "Instant tune, hard compression and subtle parallel grit.", [
            tune(0, 100, 0), vocalEQ(115, -3, 2.5, 0.5), fet(36, 24, 7, 7, 1), color(5, 0.18), ess(6300, -28, 9), stereo(125, 250, 2.5, 0.09), space(7, 1.6, 20, 9)]),
        vocal("vox.sza", "SZA Inspired · Intimate Air", "Breathy texture, gentle tuning and a quiet plate.", [
            tune(65, 80, 55), vocalEQ(75, -1.5, 0.5, 3), opto(35, 54), ess(7800, -25, 6), thick(6), tape(130, 15, 6), space(3, 2.5, 45, 12)]),
        vocal("vox.popradio", "Pop Vocal · Radio Bright", "Firm radio-ready presence and clean short stereo space.", [
            tune(25, 92, 25), vocalEQ(90, -2.5, 2, 3), red(-12, 2, 3), ess(7400, -27, 7), stereo(110, 160, 1.5, 0.06), space(3, 1.4, 30, 9)]),
        vocal("vox.gospel", "Gospel Vocal · Open & Powerful", "Natural dynamic rise, smooth opto and open hall.", [
            vocalEQ(70, -1, 1.5, 2), consoleEQ(0, 0, 1), fet(28, 25, 2, 4), opto(33, 54), ess(7000, -23, 5), space(1, 2.8, 42, 17)])
    ]
    static let stockVoiceOver = chain("voice.over", "PODCAST & VOICE", "Voice-Over · Clean & Close", "Dry, articulate broadcast voice with controlled dynamics.", [
        vocalEQ(80, -2.5, 1.5, 0.5), red(-12, 2, 2), opto(30, 53), ess(6300, -24, 6)
    ])

    static let drums: [FactoryChain] = [
        chain("drum.nyc", "DRUMS", "Drum Bus · Parallel Smash", "Punch EQ, a VCA slammed and blended under the kit, bus glue, Red Clip last.", [
            m("danger.eqcomp", "Drum Punch"), m("danger.press", "Parallel Drum Smash"), m("danger.glue", "Drum Bus Glue"), m("danger.redclip"),
        ]),
        chain("drum.punch", "DRUMS", "Kick & Snare · Punch", "Pre amp drive, attack lifted, punch EQ, tape to round it off.", [
            m("danger.preamp", "Drum Drive"), m("danger.transient", "Punchy Kick"), m("danger.eqcomp", "Drum Punch"), m("danger.tapecassette", "Drum Tape Smash"),
        ]),
        chain("drum.kick", "DRUMS", "Kick · Thump & Click", "Gated tight, shaped low and click, attack lifted, FET for the thump.", [
            m("danger.silence", "Kick Gate Tight"), m("danger.sculpt", "Kick Shape"), m("danger.transient", "Punchy Kick"), m("danger.black76", "Kick Attack"),
        ]),
        chain("drum.snare", "DRUMS", "Snare · Crack & Plate", "Snare strip with gate, a FET for the crack, a short snare plate.", [
            m("danger.desk", "Snare Strip"), m("danger.fast", "Snare Crack"), m("danger.plate", "Snare Plate"),
        ]),
        chain("drum.gated", "DRUMS", "Snare · 80s Gated Room", "Body and crack EQ, sharper attack, a big room cut off short.", [
            m("danger.sculpt", "Snare Body & Crack"), m("danger.transient", "Snare Crack"), m("danger.gatedreverb", "Eighties Snare"),
        ]),
        chain("drum.room", "DRUMS", "Room Mics · Crushed Room", "FET with every ratio in, tail tightened, darkened.", [
            m("danger.black76", "Room Crush"), m("danger.transient", "Tight Room"), m("danger.filterm", "Drum Bus Darken"),
        ]),
        chain("drum.overheads", "DRUMS", "Overheads · Shine", "Lows out and top lifted, harsh cymbals tamed, gentle glue.", [
            m("danger.sculpt", "Overhead Shine"), m("danger.sibil", "Cymbal Tamer"), m("danger.glue", "Drum Bus Glue", ["glue.threshold": -8]),
        ]),
        chain("drum.dusty", "DRUMS", "Drum Bus · Dusty Sampler", "Played off a record into an old sampler, snapped back together.", [
            m("danger.phonograph", "Sampled Breaks"), m("danger.lofi", "Vintage Sampler Drums"), m("danger.press", "Drum Bus Snap"),
        ]),
        chain("drum.clip", "DRUMS", "Drum Bus · Hard Clip", "Bus glue, transistor saturation, hard clipped for loudness.", [
            m("danger.glue", "Drum Bus Glue"), m("danger.satx", "Drum Bus Saturation"), m("danger.edge", "Hard Clip Drums"),
        ]),
        chain("drum.808", "DRUMS", "808 · Heat & Glue", "Saturate the sub so it reads on small speakers, clip the peaks, keep the lows mono.", [
            m("danger.satx", "808 Heat"), m("danger.edge", "808 Clip"), m("danger.imager", "Bass Center"),
        ]),
    ]

    static let bass: [FactoryChain] = [
        chain("bass.di", "BASS", "Bass DI · Program EQ + Tape", "Program EQ low lift with the boost-and-cut trick, compression, tape round-off.", [
            m("danger.programeq", "Bass Weight"), m("danger.eqcomp", "Bass Even"), m("danger.tapecassette", "Bass Tape Round"),
        ]),
        chain("bass.grit", "BASS", "Bass · Grit Amp", "Bass head through a 1x15, FET to flatten the pick.", [
            m("danger.svt", "Rock Growl"), m("danger.cabinet", "1x15 Bass Cab"), m("danger.black76", "Bass Grip"),
        ]),
        chain("bass.round", "BASS", "Bass · Clean & Round", "DI warmth, optical leveling, growl EQ, lows kept centred.", [
            m("danger.preamp", "Bass DI Warmth"), m("danger.glow", "Round Bass"), m("danger.sculpt", "Bass Growl"), m("danger.imager", "Bass Center"),
        ]),
        chain("bass.synth", "BASS", "Synth Bass · Weight & Bite", "Ladder round-off, low weight, mid bite, even level, mono lows.", [
            m("danger.filterm", "Bass Ladder"), m("danger.sculpt", "Synth Bass Weight"), m("danger.satx", "Synth Bite"),
            m("danger.press", "Bass Even"), m("danger.imager", "Bass Center"),
        ]),
        chain("bass.funk", "BASS", "Bass · Funk Envelope", "Envelope wah into a bright bass head and cabinet.", [
            m("danger.autowah", "Bass Envelope"), m("danger.svt", "Bright Pick"), m("danger.cabinet", "1x15 Bass Cab"),
        ]),
    ]

    static let guitarAndKeys: [FactoryChain] = [
        chain("gtr.surf", "GUITAR & KEYS", "Guitar · Amp + Spring", "Sparkling clean amp into a slapback and a drippy spring tank.", [
            m("danger.flexiamp", "Sparkle Clean"), m("danger.cabinet", "1x12 Small Combo"), m("danger.tapeecho", "Tape Slap"), m("danger.spring", "Surf Drip"),
        ]),
        chain("gtr.lead", "GUITAR & KEYS", "Guitar Lead · Stack & Echo", "Boost into a British stack, dark repeats, ambient hall.", [
            m("danger.over", "Lead Boost"), m("danger.britishlead", "Classic Rock Lead", ["btl.master": 1]), m("danger.cabinet", "4x12 Tight Dynamic"),
            m("danger.digidelay", "Dark Repeats"), m("danger.hallreverb", "Ambient Guitar Hall", wet: 0.25),
        ]),
        chain("gtr.rhythm", "GUITAR & KEYS", "Guitar · Tight Rhythm", "Gated, crunchy stack, dark ribbon cab, EQ to cut through.", [
            m("danger.silence", "Amp Hiss Gate"), m("danger.britishlead", "Crunch Rhythm"), m("danger.cabinet", "4x12 Ribbon Dark"),
            m("danger.sculpt", "Guitar Cut Through"),
        ]),
        chain("gtr.funk", "GUITAR & KEYS", "Guitar · Funk Clean", "Compressed, quacking envelope wah, bright clean amp, slow phase.", [
            m("danger.black76", "Clean Guitar Sustain"), m("danger.autowah", "Funk Quack"), m("danger.flexiamp", "Funk Clean"),
            m("danger.cabinet", "2x12 Open Clean"), m("danger.phazer90", "Slow Swirl"),
        ]),
        chain("gtr.ambient", "GUITAR & KEYS", "Guitar · Ambient Swell", "Shimmering chorus, a long wash of echoes, reverse swell, big hall.", [
            m("danger.chorus", "Clean Shimmer"), m("danger.digidelay", "Ambient Wash", ["dd.output": -3], wet: 0.2), m("danger.inverse", "Swell Guitar", wet: 0.25),
            m("danger.hallreverb", "Ambient Guitar Hall", wet: 0.2),
        ]),
        chain("gtr.acoustic", "GUITAR & KEYS", "Acoustic · Clear & Present", "Acoustic strip, FET for the strum, detail, a small room.", [
            m("danger.desk", "Acoustic Guitar Strip"), m("danger.fast", "Acoustic Strum"), m("danger.soundimproved", "Acoustic Detail"),
            m("danger.converoom", "Small Room Guitar"),
        ]),
        chain("keys.epiano", "GUITAR & KEYS", "Electric Piano · Chorus & Tremolo", "Piano body EQ, stereo tremolo, the 70s chorus, dark plate.", [
            m("danger.eqcomp", "Piano Body"), m("danger.tremolo", "Stereo Keys Wobble"), m("danger.chorus1", "Subtle Keys"), m("danger.plate", "Dark Keys Plate"),
        ]),
        chain("keys.piano", "GUITAR & KEYS", "Piano · Concert", "Piano strip, gentle opto, a concert hall.", [
            m("danger.desk", "Piano Strip"), m("danger.glow", "Piano Glow"), m("danger.converoom", "Concert Hall Piano"),
        ]),
        chain("keys.vintage", "GUITAR & KEYS", "Keys · Vintage Ensemble", "String ensemble, opto pulse, warm wobbly cassette.", [
            m("danger.stringensemble", "String Machine"), m("danger.optotremolo", "Keys Pulse"), m("danger.tapecassette", "Lo-Fi Keys Wobble"),
        ]),
        chain("keys.organ", "GUITAR & KEYS", "Organ · Rotary Cabinet", "Rotary speaker on slow into a large wooden room.", [
            m("danger.rotary", "Organ Slow"), m("danger.roomreverb", "Large Wood Room"),
        ]),
        chain("keys.vinyl", "GUITAR & KEYS", "Keys · Dusty Vinyl", "Crushed a little, played back off a worn record.", [
            m("danger.crush", "Dusty Synth"), m("danger.phonograph", "Lo-Fi Keys Record"),
        ]),
        chain("keys.pad", "GUITAR & KEYS", "Pad · Wide Wash", "Many-voice chorus, extra wide with mono lows, an endless hall.", [
            m("danger.multichorus", "Pad Ocean"), m("danger.imager", "Extra Wide Pad"), m("danger.hallreverb", "Infinite Pad", wet: 0.3),
        ]),
        chain("keys.lead", "GUITAR & KEYS", "Synth Lead · Bite & Echo", "Mid bite saturation, dotted ping pong, plate space.", [
            m("danger.satx", "Synth Bite"), m("danger.digidelay", "Ping Pong Dotted (120 BPM)"), m("danger.space", "Vocal Plate Space"),
        ]),
        chain("keys.pluck", "GUITAR & KEYS", "Synth Pluck · Filter Bounce", "Envelope filter bloom, lush chorus, dotted echo.", [
            m("danger.envfilter", "Keys Bloom"), m("danger.chorus", "Lush Eighties"), m("danger.digidelay", "Ping Pong Dotted (120 BPM)"),
        ]),
    ]

    static let creative: [FactoryChain] = [
        chain("fx.radio", "LO-FI & CREATIVE", "Lo-Fi · AM Radio", "Band-limited and broken up, out of a small speaker.", [
            m("danger.filterr", "Radio Band"), m("danger.digitaldist", "Broken Radio Vocal"), m("danger.cabinet", "Small Radio Speaker"),
        ]),
        chain("fx.cassette", "LO-FI & CREATIVE", "Lo-Fi · Cassette Beat", "Sampler grit with tape wobble, played off a dusty 45.", [
            m("danger.lofi", "Cassette Beat"), m("danger.phonograph", "Dusty 45"),
        ]),
        chain("fx.underwater", "LO-FI & CREATIVE", "Creative · Underwater", "Muffled, seasick chorus, an endless hall.", [
            m("danger.filterc", "Underwater", ["fc.output": -3]), m("danger.chorus", "Seasick", ["ch.output": -2]), m("danger.hallreverb", "Infinite Pad", wet: 0.3),
        ]),
        chain("fx.robot", "LO-FI & CREATIVE", "Creative · Robot Voice", "Ring modulated, vowel-filtered, a short metallic room.", [
            m("danger.ammod", "Robot Voice"), m("danger.formant", "Robot Choir"), m("danger.direct", "Hollow Polarity", ["di.output": 4]),
        ]),
        chain("fx.reverse", "LO-FI & CREATIVE", "Creative · Reverse Swell", "Half-note reverse echoes into a ghostly inverse reverb.", [
            m("danger.reverse", "Half-Note Bloom"), m("danger.inverse", "Ghost Rise"),
        ]),
        chain("fx.stutter", "LO-FI & CREATIVE", "Creative · Stutter Gate", "Sixteenth-note stutter gate with quarter-note echoes.", [
            m("danger.slicer", "Vocal Stutter"), m("danger.digidelay", "Quarter Echo (120 BPM)"),
        ]),
    ]

    static let voice: [FactoryChain] = [
        chain("voice.podcast", "PODCAST & VOICE", "Podcast · Broadcast Voice", "Room tone reduced, broadcast strip, de-essed, a safety limiter.", [
            m("danger.restore", "Room Tone Reduce"), m("danger.desk", "Broadcast Voice"), m("danger.sibil", "Spoken Word"),
            m("danger.brick", "Transparent Peak Catch", ["brick.ceiling": -1]),
        ]),
        chain("voice.over", "PODCAST & VOICE", "Voice-Over · Clean & Close", "Noise between words eased down, polished EQ and opto, clarity.", [
            m("danger.silence", "Room Noise Expander"), m("danger.eqcomp", "Vocal Polish"), m("danger.glow", "Smooth Vocal"),
            m("danger.soundimproved", "Voice Intelligibility"),
        ]),
    ]

    static let mixBus: [FactoryChain] = [
        chain("bus.console", "MIX BUS & MASTER", "Mix Bus · Console Glue", "2:1 bus compression with a slow attack and a side-chain high pass.", [
            m("danger.glue", "Mix Bus Glue"),
        ]),
        chain("bus.tape", "MIX BUS & MASTER", "Mix Bus · Tape & Program EQ", "Print to 15 IPS tape, passive sheen, gentle glue.", [
            m("danger.reel", "15 IPS Bus"), m("danger.programeq", "Bus Sheen"), m("danger.glue", "Mix Bus Glue"),
        ]),
        chain("bus.wide", "MIX BUS & MASTER", "Mix Bus · Wide & Warm", "Cassette glue, a little more side, bus compression.", [
            m("danger.tapecassette", "Tape Glue"), m("danger.split", "Wider Sides", ["split.side": 1.5]), m("danger.glue", "Mix Bus Glue"),
        ]),
        chain("master.analog", "MIX BUS & MASTER", "Master · Analog Finish", "Program EQ air, master glue, width with mono lows, Red Clip last.", [
            m("danger.programeq", "Master Air"), m("danger.glue", "Master Touch"), m("danger.imager", "Master Width & Mono Lows"), m("danger.redclip"),
        ]),
        chain("master.loud", "MIX BUS & MASTER", "Master · Loud & Clean", "Density, three-band control, mono bass, a loud limiter.", [
            m("danger.satx", "Master Density"), m("danger.bandpress", "Master Three Band"), m("danger.imager", "Mono Bass Only"), m("danger.brick", "Loud Master"),
        ]),
        chain("master.stream", "MIX BUS & MASTER", "Master · Streaming Ready", "Mud cut, master glue, width, limited to −1 dB for streaming.", [
            m("danger.sculpt", "Bus Mud Cut"), m("danger.glue", "Master Touch"), m("danger.imager", "Master Width & Mono Lows"), m("danger.brick", "Streaming Safe"),
        ]),
        chain("master.one", "MIX BUS & MASTER", "Master · One Module", "The MASTER module alone: glue, width, air and limiter.", [
            m("danger.master", "Streaming Ready"),
        ]),
    ]

    static let sends: [FactoryChain] = [
        chain("send.plate", "FX SENDS", "Send · Vocal Plate", "Lows filtered out, a fully wet vocal plate.", [
            m("danger.filterr", nil, ["fr.cutoff": 20000, "fr.res": 0, "fr.highpass": 200, "fr.slope": 0]), m("danger.plate", "Send · Vocal Plate"),
        ]),
        chain("send.hall", "FX SENDS", "Send · Big Hall", "Lows filtered out so it stays out of the kick, a fully wet hall.", [
            m("danger.filterr", nil, ["fr.cutoff": 20000, "fr.res": 0, "fr.highpass": 180, "fr.slope": 0]), m("danger.space", "Send · Hall Space"),
        ]),
        chain("send.dub", "FX SENDS", "Send · Dub Echo", "Tape echo on the edge of runaway into a spring.", [
            m("danger.tapeecho", "Send · Tape Echo", ["tape.feedback": 80, "tape.wow": 40, "tape.drive": 6]), m("danger.spring", "Send · Spring"),
        ]),
        chain("send.echoplate", "FX SENDS", "Send · Echo Into Plate", "Quarter-note tape echo feeding a plate, fully wet.", [
            m("danger.tapeecho", "Send · Tape Echo"), m("danger.plate", "Send · Vocal Plate"),
        ]),
    ]

    static func chains(in folder: String) -> [FactoryChain] { all.filter { $0.folder == folder } }

    /// Library › Audio Patches › Factory: the chains made for a track (the mix bus, master and
    /// send chains stay Efx Rack chains only).
    static let audioPatchFolders = ["VOCALS", "DRUMS", "BASS", "GUITAR & KEYS", "LO-FI & CREATIVE", "PODCAST & VOICE"]
    static var audioPatchChains: [FactoryChain] {
        stockVocals + all.filter { audioPatchFolders.contains($0.folder) && $0.folder != "VOCALS" && $0.id != "voice.over" } + [stockVoiceOver]
    }
    static func chain(id: String) -> FactoryChain? { all.first { $0.id == id } }

    /// A chain module's parameters and Dry/Wet: the module's defaults, its factory preset, then
    /// the chain's own values (clamped). nil for a module without a descriptor (Red Clip).
    static func settings(_ m: FactoryChain.Module) -> (values: ParameterValues, dryWet: Double)? {
        guard let d = EffectCatalog.descriptor(for: m.typeID) else { return nil }
        var values = d.defaults
        var dryWet = 1.0
        if let name = m.preset, let p = ModuleFactoryPresets.presets(for: m.typeID).first(where: { $0.name == name }) {
            values = ModuleFactoryPresets.values(p, descriptor: d, current: d.defaults)
            dryWet = ModuleFactoryPresets.dryWet(p, current: 1)
        }
        for (key, v) in m.values {
            guard let spec = d.spec(ParameterID(key)) else { continue }
            values[spec.id] = spec.clamped(v)
        }
        return (values, m.dryWet ?? dryWet)
    }
}
