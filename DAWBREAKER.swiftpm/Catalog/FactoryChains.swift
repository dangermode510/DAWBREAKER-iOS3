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
        vocal("vox.gunna", "Velvet Trap", "Smooth tuned melodic rap; warm body and soft wide tails.", [
            tune(12, 100, 16), pre(hpf: 2, lowAt: 3, low: 1, midAt: 4, mid: 1.5, hf: 2), optical(4, 3, attack: 10, release: 300, gain: 3.5), fet(31, 29, 4, 6, 0), opto(35, 55), strip(hpf: 90, lmf: -2.5, hmf: 1, hmfAt: 3500, hf: 1.5, hfAt: 12000, output: 1.5),
            ess(6500, -25, 6), stereo(250, 375, 2.2, 0.08), space(3, 2, 40, 12)]),
        vocal("vox.thug", "Elastic Melody", "Firm pitch, agile peak control, bright animated doubles.", [
            tune(5, 100, 8), pre(hpf: 3, midAt: 4, mid: 3, hf: 2, drive: 1), optical(2, 4, attack: 3, release: 150, gain: 5.5), fet(34, 30, 5, 7, 1), strip(hpf: 105, lmf: -2, hmf: 2, hmfAt: 3200, hf: 1.5),
            ess(7000, -26, 8), thick(12), stereo(180, 375, 3, 0.1), space(1, 2.5, 35, 13)]),
        vocal("vox.future", "Dark Melodic Trap", "Strong correction, dense midrange, dark tape and hall.", [
            tune(2, 100, 5), pre(hpf: 2, lowAt: 3, low: 1.5, midAt: 2, mid: 1.5, hf: -1, drive: 1), optical(2, 4, attack: 5, release: 200, gain: 5), fet(34, 30, 5, 6, 1), opto(38, 55), strip(hpf: 80, lmf: -1.5, lmfAt: 280, hmf: 1, hmfAt: 2500, hf: -1, output: 1),
            ess(5900, -25, 7), tape(380, 28, 12), space(7, 2.8, 30, 14, high: 4800)]),
        vocal("vox.don", "Floating Space", "Tuned, airy and spacious with a centered dry vocal.", [
            tune(8, 100, 12), pre(hpf: 3, midAt: 4, mid: 1, hf: 3.5), optical(5, 2.5, attack: 20, release: 500, gain: 3), opto(42, 61), strip(hpf: 100, lmf: -3, hmf: 1, hf: 2.5, hfAt: 12000, output: 1),
            ess(7000, -24, 7), thick(15), stereo(250, 500, 3, 0.12), space(1, 3.2, 48, 19)]),
        vocal("vox.chris", "Silky Lead", "Natural melodic correction, polished analog serial leveling.", [
            tune(35, 90, 35), pre(hpf: 2, lowAt: 3, low: 1, midAt: 4, mid: 1.5, hf: 2.5), optical(4, 3, attack: 10, release: 300, gain: 3.5), fet(29, 30, 3, 5, 0), opto(37, 56), strip(hpf: 80, lmf: -2, hmf: 1.5, hmfAt: 3200, hf: 2, hfAt: 12000, output: 1),
            ess(7200, -25, 6), tape(95, 15, 7), space(3, 1.7, 32, 10)]),
        vocal("vox.laroi", "Emotional Pop", "Forward, intimate verses and bright, sustained hooks.", [
            tune(18, 95, 25), pre(hpf: 2, midAt: 4, mid: 2.5, hf: 2), optical(3, 3, attack: 8, release: 250, gain: 4), fet(30, 30, 4, 6, 0), opto(34, 54), strip(hpf: 90, lmf: -2, hmf: 2, hmfAt: 3200, hf: 1.5, hfAt: 12000, output: 1),
            ess(6800, -26, 7), tape(250, 23, 9, sync: 5), space(3, 2.2, 38, 13)]),
        vocal("vox.yeat", "Rage Vocal", "Instant tune, hard compression and subtle parallel grit.", [
            tune(0, 100, 0), pre(hpf: 3, midAt: 4, mid: 3, hf: 1, drive: 2), optical(1, 4, attack: 2, release: 120, gain: 6), fet(36, 30, 7, 7, 1), strip(hpf: 115, lmf: -3, hmf: 2.5, hmfAt: 3500, hf: 0.5),
            color(5, 0.18), ess(6300, -28, 9), stereo(125, 250, 2.5, 0.09), space(7, 1.6, 20, 9)]),
        vocal("vox.sza", "Intimate Air", "Breathy texture, gentle tuning and a quiet plate.", [
            tune(65, 80, 55), pre(hpf: 2, lowAt: 3, low: 0.5, midAt: 3, mid: 0.5, hf: 3.5), optical(6, 2.5, attack: 25, release: 600, gain: 2.5), opto(35, 58), strip(hpf: 75, lmf: -1.5, lmfAt: 280, hmf: 0.5, hf: 3, hfAt: 14000, output: 0.5),
            ess(7800, -25, 6), thick(6), tape(130, 15, 6), space(3, 2.5, 45, 12)]),
        vocal("vox.popradio", "Pop Vocal · Radio Bright", "Firm radio-ready presence and clean short stereo space.", [
            tune(25, 92, 25), vocalEQ(90, -2.5, 2, 3), red(-12, 2, 3), ess(7400, -27, 7), stereo(110, 160, 1.5, 0.06), space(3, 1.4, 30, 9)]),
        vocal("vox.gospel", "Gospel Vocal · Open & Powerful", "Natural dynamic rise, smooth opto and open hall.", [
            vocalEQ(70, -1, 1.5, 2), consoleEQ(0, 0, 1), fet(28, 25, 2, 4), opto(33, 54), ess(7000, -23, 5), space(1, 2.8, 42, 17)])
    ]
    // MARK: Artist vocal styles on the classic recording chain
    //
    // The eight artist leads above and the eighteen signature styles below are built on the classic
    // vocal recording chain: VINTAGE CONSOLE EQ as the class-A preamp and EQ, OPTICAL (the tube
    // optical compressor) behind it, then the FET and / or OPTO leveler the style calls for, and
    // CONSOLE E as the console channel (filters, mud and presence, air, the final level). The tune,
    // de-esser, colour, modulation (FLANGER, PHASER, ENSEMBLE), delays (TAPE DELAY, STEREO DELAY)
    // and HALO reverb follow. Each compressor's make-up gives back what it takes and CONSOLE E's
    // OUTPUT trims the rest, so the core lands within about 0.3 dB of the dry vocal at −18 dBFS RMS
    // (measured on a sung lead). Signature styles: Library › Audio Patches › Factory › VOCALS · SIGNATURE.

    /// VINTAGE CONSOLE EQ as the preamp: HIGH PASS step (0 off, 1 50, 2 80, 3 160, 4 300 Hz), LOW
    /// step (0 off, 1 35, 2 60, 3 110, 4 220 Hz), MID step (0 off, 1 360, 2 700, 3 1.6k, 4 3.2k,
    /// 5 4.8k, 6 7.2 kHz), HF 12 kHz shelf. `drive` raises LINE GAIN 5 dB a step into the
    /// transformers and trims OUTPUT back by the same, so it adds colour, not level.
    private static func pre(hpf: Int, lowAt: Int = 0, low: Double = 0, midAt: Int = 0, mid: Double = 0, hf: Double = 0,
                            drive: Int = 0) -> FactoryChain.Module {
        m("danger.studioconsoleeq", nil, ["vconsole.eq": 1, "vconsole.hpf": Double(hpf), "vconsole.lowfreq": Double(lowAt), "vconsole.low": low,
                                          "vconsole.midfreq": Double(midAt), "vconsole.mid": mid, "vconsole.hf": hf,
                                          "vconsole.linegain": Double(2 + drive), "vconsole.output": Double(-5 * drive)])
    }
    /// OPTICAL on MANUAL timing: THRESHOLD in dBu (+4 dBu = −18 dBFS RMS), RATIO, ATTACK and
    /// RELEASE in ms, GAIN = make-up in dB.
    private static func optical(_ threshold: Double, _ ratio: Double, attack: Double, release: Double, gain: Double) -> FactoryChain.Module {
        m("danger.optical", nil, ["optical.threshold": threshold, "optical.ratio": ratio, "optical.timing": 2,
                                  "optical.attack": attack, "optical.release": release, "optical.gain": gain])
    }
    /// CONSOLE E as the console channel: HPF in, LMF cut, HMF presence (bells, Q 1), HF shelf,
    /// XFMR, OUTPUT. Its compressor and gate stay out: the outboard chain before it does the dynamics.
    private static func strip(hpf: Double, lmf: Double = 0, lmfAt: Double = 300, hmf: Double = 0, hmfAt: Double = 3000,
                              hf: Double = 0, hfAt: Double = 10000, xfmr: Bool = false, output: Double = 0) -> FactoryChain.Module {
        m("danger.consoleechannel", nil, ["cee.hpfin": 1, "cee.hpf": hpf, "cee.lmf": lmf, "cee.lmffreq": lmfAt, "cee.hmf": hmf,
                                        "cee.hmffreq": hmfAt, "cee.hf": hf, "cee.hffreq": hfAt, "cee.xfmr": xfmr ? 1 : 0, "cee.output": output])
    }
    private static func flange(rate: Double, depth: Double, feedback: Double, mix: Double, delay: Double = 1.5) -> FactoryChain.Module {
        m("danger.stockflanger", nil, ["flanger.rate": rate, "flanger.depth": depth, "flanger.feedback": feedback, "flanger.mix": mix,
                                       "flanger.delay": delay, "flanger.highcut": 8000])
    }
    /// PHASER: STAGES step (0 = 2 … 5 = 12 stages).
    private static func phase(stages: Int, rate: Double, depth: Double, feedback: Double, mix: Double) -> FactoryChain.Module {
        m("danger.stockphaser", nil, ["phaser.stages": Double(stages), "phaser.rate": rate, "phaser.depth": depth,
                                      "phaser.feedback": feedback, "phaser.mix": mix])
    }
    /// ENSEMBLE: CHARACTER 0 clean, 1 bucket brigade.
    private static func ensemble(_ voices: Int, depth: Double, shimmer: Double, mix: Double, bbd: Bool = false, spread: Double = 80) -> FactoryChain.Module {
        m("danger.stockensemble", nil, ["ensemble.voices": Double(voices), "ensemble.depth": depth, "ensemble.shimmer": shimmer,
                                        "ensemble.mix": mix, "ensemble.character": bbd ? 1 : 0, "ensemble.spread": spread])
    }
    private static func signature(_ id: String, _ name: String, _ note: String, _ modules: [FactoryChain.Module]) -> FactoryChain {
        chain("vox.sig." + id, "VOCALS · SIGNATURE", "Signature · " + name, note, modules)
    }

    /// HALO rooms: 0 ROOM, 1 HALL, 2 CHAMBER, 3 PLATE, 4 CATHEDRAL, 5 BLOOM, 6 SMOOTH, 7 DARK.
    /// TAPE DELAY SYNC: 5 1/8, 6 1/8D, 8 1/4, 9 1/4D. FET RATIO: 0 4:1, 1 8:1, 14 all buttons in.
    static let signatureStyles: [FactoryChain] = [
        signature("rage", "Rage Bell Lead", "Instant hard tune, the class-A pre driven hot with a 3.2 kHz push, the tube optical grabbing fast, a FET with every ratio button in, CONSOLE E trimming the mud, parallel saturation and a short dark room.", [
            tune(0, 100, 0), pre(hpf: 3, midAt: 4, mid: 4, hf: 3, drive: 2), optical(1, 4, attack: 2, release: 120, gain: 6), fet(38, 34, 6, 7, 14), strip(hpf: 160, lmf: -2, hmf: 1.5, hmfAt: 3200, hf: 1, output: 1),
            color(5.5, 0.25), ess(6200, -28, 9),
            stereo(125, 250, 1.5, 0.08), space(7, 1.3, 12, 9, high: 6000)]),
        signature("bounce", "Bright Melodic Bounce", "Fast tuning, the class-A pre lifting 12 kHz air over a tucked low end, the tube optical, the FET into the leveler, CONSOLE E polish, bright stereo throws and a short plate.", [
            tune(2, 100, 4), pre(hpf: 3, lowAt: 3, low: 1.5, midAt: 4, mid: 1, hf: 4), optical(3, 3, attack: 6, release: 200, gain: 4), fet(33, 30, 5, 6, 1), opto(30, 52), strip(hpf: 150, lmf: -2, hmf: 1, hf: 2, hfAt: 14000, output: 2),
            ess(7400, -27, 8), stereo(180, 270, 2.2, 0.12), space(3, 1.6, 25, 11)]),
        signature("pocket", "Nasal Melody Pocket", "Medium tuning, the class-A pre pushing 1.6 kHz for the nasal edge, the tube optical, the leveler then the FET, CONSOLE E, warm tape slap and a small room.", [
            tune(8, 100, 10), pre(hpf: 3, lowAt: 3, low: -2, midAt: 3, mid: 4, hf: 1.5), optical(3, 3, attack: 10, release: 300, gain: 5), opto(36, 59), fet(30, 29, 4, 6, 0), strip(hpf: 140, lmf: -1.5, lmfAt: 350, hmf: 1.5, hmfAt: 1600, hf: 1, output: 1.5),
            ess(6800, -26, 7), tape(150, 18, 9), space(0, 0.8, 15, 7)]),
        signature("elastic", "Elastic Falsetto Throws", "Fast tuning that lets the cracks through, the class-A pre driven with a 4.8 kHz edge, a quick tube optical into an aggressive FET, CONSOLE E presence, a slow phaser swirl and wide stereo throws into a hall.", [
            tune(4, 100, 8), pre(hpf: 3, midAt: 5, mid: 3, hf: 3, drive: 1), optical(2, 4, attack: 4, release: 180, gain: 5.5), fet(35, 30, 6, 7, 1), strip(hpf: 120, lmf: -2, hmf: 2, hmfAt: 4000, hf: 2, hfAt: 12000),
            ess(7000, -26, 8),
            phase(stages: 1, rate: 0.3, depth: 40, feedback: 20, mix: 25), stereo(250, 375, 3, 0.16), space(1, 2.4, 30, 14)]),
        signature("silk", "Silk Pop R&B Lead", "Natural tuning, the class-A pre with 12 kHz air, the tube optical, the classic FET into leveler pair, CONSOLE E smoothing, a clean two-voice ensemble, eighth-note tape echo and a plate.", [
            tune(30, 90, 30), pre(hpf: 2, lowAt: 3, low: 1, midAt: 4, mid: 1, hf: 3.5), optical(4, 3, attack: 10, release: 300, gain: 3.5), fet(29, 30, 3, 5, 0), opto(36, 56), strip(hpf: 85, lmf: -2, hmf: 1, hf: 2.5, hfAt: 12000, output: 1),
            ess(7400, -25, 6), ensemble(2, depth: 20, shimmer: 10, mix: 18), tape(250, 20, 8, sync: 5), space(3, 1.8, 30, 11)]),
        signature("haze", "Dark Trapsoul Haze", "Gentle tuning, the class-A pre thinning the lows and rolling off the top, a slow tube optical into the leveler, CONSOLE E darkening further, long dotted tape repeats and a dark hall.", [
            tune(25, 90, 25), pre(hpf: 3, lowAt: 3, low: -2, midAt: 4, mid: 1.5, hf: -3), optical(5, 2.5, attack: 20, release: 600, gain: 3), opto(40, 60), strip(hpf: 140, lmf: -2, lmfAt: 250, hmf: 1, hmfAt: 2000, hf: -3, hfAt: 8000, output: 1),
            ess(6500, -24, 6),
            tape(380, 30, 14, sync: 6), space(7, 3.2, 35, 18, high: 4200)]),
        signature("warmsoul", "Warm Lo-Fi Soul", "Untuned and warm: the class-A pre driven with a low lift and the top eased, a slow tube optical into the leveler, CONSOLE E with its transformer in, tape-style saturation, a bucket-brigade ensemble, tape echo and a chamber.", [
            pre(hpf: 2, lowAt: 3, low: 3, midAt: 2, mid: 1, hf: -2, drive: 2), optical(5, 3, attack: 20, release: 500, gain: 3), opto(38, 60), strip(hpf: 80, lmf: -1, hmf: 0.5, hmfAt: 2500, hf: -2, hfAt: 8000, xfmr: true),
            color(3.5, 0.22), ess(6600, -24, 5),
            ensemble(3, depth: 30, shimmer: 15, mix: 22, bbd: true), tape(170, 22, 10), space(2, 1.6, 28, 12, high: 6500)]),
        signature("float", "Airy Trapsoul Float", "Soft tuning, the class-A pre opening a lot of 12 kHz air, a slow tube optical into the leveler, CONSOLE E adding 16 kHz sheen, a wide clean ensemble, stereo echoes and a long hall.", [
            tune(40, 88, 40), pre(hpf: 3, lowAt: 3, low: -1, midAt: 4, mid: 0.5, hf: 5), optical(6, 2.5, attack: 25, release: 600, gain: 2.5), opto(34, 58), strip(hpf: 120, lmf: -2.5, hmf: 0.5, hf: 3, hfAt: 16000, output: 0.5),
            ess(8000, -25, 7),
            ensemble(4, depth: 35, shimmer: 20, mix: 25, spread: 100), stereo(270, 410, 2.5, 0.12), space(1, 3.2, 45, 17)]),
        signature("breathy", "Breathy Alt-R&B Layers", "Light tuning, the class-A pre scooping 700 Hz with 12 kHz air for the breath, a gentle tube optical into the leveler, CONSOLE E air, a clean ensemble, soft tape echo and a plate.", [
            tune(55, 85, 50), pre(hpf: 2, midAt: 2, mid: -2, hf: 4), optical(5, 2.5, attack: 15, release: 400, gain: 2.5), opto(32, 56), strip(hpf: 90, lmf: -2, lmfAt: 450, hmf: 0.5, hmfAt: 3500, hf: 3, hfAt: 14000, output: 1.5),
            ess(7800, -25, 6),
            ensemble(3, depth: 25, shimmer: 15, mix: 20), tape(130, 15, 7), space(3, 2.4, 40, 13)]),
        signature("storyteller", "Dynamic Storyteller", "Untuned and up front: the class-A pre warm with chest and diction, a firm tube optical into the FET so every line stays level, CONSOLE E clarity, a quick tape slap and a very short room.", [
            pre(hpf: 3, lowAt: 3, low: 1, midAt: 3, mid: 2.5, hf: 2, drive: 1), optical(3, 4, attack: 5, release: 200, gain: 5), fet(30, 31, 4, 5, 0), strip(hpf: 120, lmf: -1.5, hmf: 2, hf: 1, output: -0.5),
            ess(6600, -25, 7),
            tape(90, 8, 5), space(0, 0.5, 10, 4)]),
        signature("anthem", "Anthem Hype Host", "A shouted host tag: the class-A pre driven hard with presence and top, the tube optical slammed, a FET with every button in, CONSOLE E bite, heavy saturation, big stereo echoes and a hall.", [
            pre(hpf: 3, midAt: 4, mid: 5, hf: 4, drive: 2), optical(0, 4, attack: 2, release: 120, gain: 7), fet(40, 35, 6, 6, 14), strip(hpf: 160, lmf: -3, hmf: 2, hmfAt: 3200, hf: 2, output: 0.5),
            color(4.5, 0.3), ess(6400, -27, 8),
            stereo(375, 500, 3.5, 0.2), space(1, 2.8, 20, 16)]),
        signature("diva", "Island Pop Diva", "Firm pop tuning, the class-A pre with a 3.2 kHz push and 12 kHz air, the tube optical, the FET into the leveler, CONSOLE E polish, stereo echoes and a plate.", [
            tune(15, 98, 18), pre(hpf: 3, midAt: 4, mid: 2, hf: 3.5), optical(3, 3, attack: 8, release: 250, gain: 4.5), fet(32, 30, 4, 6, 1), opto(32, 53), strip(hpf: 110, lmf: -2, hmf: 1.5, hf: 2, hfAt: 12000, output: 2),
            ess(7400, -27, 7), stereo(250, 375, 2, 0.1), space(3, 1.9, 32, 12)]),
        signature("noir", "Cinematic Vintage Noir", "Untuned and dark: the class-A pre driven with a low lift and the top rolled off, a slow tube optical into the leveler, CONSOLE E with its transformer in, quarter-note tape echo, a dark ensemble and a long cathedral.", [
            pre(hpf: 2, lowAt: 3, low: 2.5, midAt: 2, mid: 1, hf: -4, drive: 1), optical(5, 3, attack: 20, release: 600, gain: 3), opto(42, 62), strip(hpf: 80, lmf: -1, hmf: 0.5, hmfAt: 2000, hf: -2, hfAt: 7000, xfmr: true),
            ess(6400, -24, 5),
            tape(420, 35, 16, sync: 8), ensemble(2, depth: 20, shimmer: 8, mix: 15, bbd: true), space(4, 5.5, 40, 26, high: 5200)]),
        signature("lyricist", "Raw Lyricist Center", "Untuned and natural: the class-A pre for warmth and clarity, the tube optical, the leveler into a light FET, CONSOLE E, and only a short room.", [
            pre(hpf: 2, lowAt: 2, low: 1.5, midAt: 3, mid: 2, hf: 1), optical(4, 3, attack: 10, release: 300, gain: 3.5), opto(34, 57), fet(28, 30, 3, 5, 0), strip(hpf: 85, lmf: -1.5, hmf: 1.5, hf: 1, output: 0.5),
            ess(6300, -24, 6),
            space(0, 0.45, 10, 4)]),
        signature("psychedelic", "Psychedelic Auto Haze", "Hard tune, the class-A pre driven with bite, a quick tube optical into a fast FET, CONSOLE E, saturation, a slow jet flanger, long stereo echoes and a blooming reverb.", [
            tune(0, 100, 0), pre(hpf: 3, midAt: 4, mid: 3, hf: 2.5, drive: 1), optical(2, 4, attack: 3, release: 150, gain: 5.5), fet(36, 30, 6, 7, 1), strip(hpf: 130, lmf: -2, hmf: 1.5, hmfAt: 3200, hf: 1.5),
            color(4.5, 0.25), ess(6400, -27, 8),
            flange(rate: 0.15, depth: 60, feedback: 50, mix: 30, delay: 2), stereo(375, 500, 3.8, 0.22), space(5, 4.5, 30, 22, high: 6000)]),
        signature("moody", "Dark Moody Melodic", "Gentle tuning, the class-A pre warming 220 Hz and darkening the top, a slow tube optical into the leveler, CONSOLE E, eighth-note tape echo and a small dark room.", [
            tune(30, 90, 30), pre(hpf: 2, lowAt: 4, low: 2, midAt: 2, mid: -1.5, hf: -3), optical(5, 2.5, attack: 20, release: 500, gain: 2.5), opto(36, 58), strip(hpf: 70, lmf: -1, lmfAt: 500, hmf: 1, hmfAt: 2000, hf: -2.5, hfAt: 8000, output: 1),
            ess(6200, -25, 6),
            tape(250, 18, 6, sync: 5), space(7, 2, 25, 9, high: 5000)]),
        signature("doubles", "Wide Pop-Trap Doubles", "Quick tuning, the class-A pre with 12 kHz air, the tube optical, the FET into the leveler, CONSOLE E, a wide four-voice ensemble for a doubled sound, stereo echoes and a plate.", [
            tune(10, 100, 12), pre(hpf: 3, midAt: 4, mid: 1, hf: 3), optical(3, 3, attack: 8, release: 250, gain: 4), fet(33, 30, 5, 6, 1), opto(32, 53), strip(hpf: 120, lmf: -2, hmf: 1, hf: 2, hfAt: 12000, output: 2),
            ess(7000, -26, 7),
            ensemble(4, depth: 30, shimmer: 20, mix: 30, spread: 100), stereo(250, 375, 2.5, 0.12), space(3, 2.2, 30, 13)]),
        signature("neon", "Neon Falsetto Echo", "Tuned falsetto with class-A pre air, the tube optical, the FET into the leveler, CONSOLE E sheen, an eighties bucket-brigade ensemble, dotted tape echo and a big hall.", [
            tune(12, 95, 15), pre(hpf: 3, midAt: 4, mid: 1, hf: 4), optical(3, 3, attack: 8, release: 250, gain: 4), fet(31, 30, 4, 6, 1), opto(33, 53), strip(hpf: 115, lmf: -2, hmf: 1, hmfAt: 3200, hf: 2.5, hfAt: 14000, output: 2),
            ess(7600, -26, 7),
            ensemble(3, depth: 35, shimmer: 25, mix: 25, bbd: true), tape(375, 40, 18, sync: 6), space(1, 3.6, 35, 20)]),
    ]

    // Factory Audio Patches only — these never enter the 500-series chain list.
    private static func crush(_ bits: Double, _ rate: Double, _ wet: Double) -> FactoryChain.Module {
        m("danger.studiobitcrusher", nil, ["crush.bits": bits, "crush.rate": rate], wet: wet)
    }
    private static func formant(_ shift: Double, _ speed: Double) -> FactoryChain.Module {
        m("danger.pitchline", nil, ["pitchline.songkey": 1, "pitchline.speed": speed, "pitchline.amount": 100,
                                    "pitchline.humanize": 0, "pitchline.formanton": 1, "pitchline.formant": shift])
    }
    static let stockVocalExpansion: [FactoryChain] = [
        chain("vox.plus.01", "VOCALS · MAIN", "Hip-Hop · Classic Boom Bap", "Hip-Hop lead: fet leveling, slap texture.", [vocalEQ(85, -2, 2, 0), fet(30, 25, 3, 4, 0), ess(6500, -25, 7), tape(105, 12, 7), space(0, 0.6, 18, 5)]),
        chain("vox.plus.02", "VOCALS · MAIN", "Hip-Hop · West Coast Pocket", "Hip-Hop lead: fet leveling, slap texture.", [vocalEQ(80, -2, 2.5, 1), fet(32, 25, 4, 6, 0), ess(6500, -25, 7), tape(90, 15, 8), space(0, 0.75, 22, 6)]),
        chain("vox.plus.03", "VOCALS · MAIN", "Hip-Hop · Bay Bounce", "Hip-Hop lead: fet leveling, stereo texture.", [vocalEQ(105, -3, 3, 1), fet(34, 24, 5, 6, 1), ess(6500, -25, 7), stereo(95, 150, 1.5, 0.08), space(2, 0.8, 20, 5)]),
        chain("vox.plus.04", "VOCALS · MAIN", "Hip-Hop · Intimate Storyteller", "Hip-Hop lead: opto leveling, minimal ambience texture.", [vocalEQ(65, -1, 1, 1), opto(32, 53), ess(6500, -25, 7), space(0, 0.5, 12, 4)]),
        chain("vox.plus.05", "VOCALS · MAIN", "Hip-Hop · East Coast Grit", "Hip-Hop lead: fet leveling, color texture.", [vocalEQ(90, -2, 3, -0.5), fet(35, 23, 5, 5, 1), ess(6500, -25, 7), color(3, 0.16), space(0, 0.55, 15, 4)]),
        chain("vox.plus.06", "VOCALS · MAIN", "Hip-Hop · Underground Dust", "Hip-Hop lead: opto leveling, color texture.", [vocalEQ(110, -2, 1, -2), opto(38, 54), ess(6500, -25, 7), color(3.8, 0.25), space(2, 1, 12, 7)]),
        chain("vox.plus.07", "VOCALS · MAIN", "Hip-Hop · Clean Radio Lead", "Hip-Hop lead: red leveling, slap texture.", [vocalEQ(95, -3, 2, 2), red(-11, 2, 2), ess(6500, -25, 7), tape(80, 10, 6), space(3, 1.1, 28, 6)]),
        chain("vox.plus.08", "VOCALS · MAIN", "Hip-Hop · Low Register Weight", "Hip-Hop lead: fet leveling, minimal ambience texture.", [vocalEQ(65, -3, 1.5, 0.5), fet(30, 25, 3, 5, 0), ess(6500, -25, 7), space(0, 0.7, 20, 5)]),
        chain("vox.plus.09", "VOCALS · MAIN", "Hip-Hop · Fast Flow Clarity", "Hip-Hop lead: fet leveling, slap texture.", [vocalEQ(110, -3, 3, 1.5), fet(32, 24, 5, 7, 0), ess(6500, -25, 7), tape(65, 8, 5), space(0, 0.4, 15, 3)]),
        chain("vox.plus.10", "VOCALS · MAIN", "Hip-Hop · Cinematic Verse", "Hip-Hop lead: opto leveling, stereo texture.", [vocalEQ(80, -1.5, 1, 1), opto(40, 54), ess(6500, -25, 7), stereo(270, 410, 2, 0.07), space(1, 1.8, 42, 10)]),
        chain("vox.plus.51", "VOCALS · MAIN", "Hip-Hop · Golden Era Warmth", "Rounded top, saturated midrange and dry optical leveling.", [vocalEQ(78, -1.5, 1, -0.5), opto(36, 54), color(2.8, 0.18), ess(6200, -24, 6), space(0, 0.5, 12, 3)]),
        chain("vox.plus.52", "VOCALS · MAIN", "Hip-Hop · Oakland Street Narrative", "Focused storytelling with punch and restrained room.", [vocalEQ(82, -2.5, 2.2, 0.8), consoleEQ(0, 1, 0.5), fet(31, 25, 4, 5), ess(6400, -25, 6), space(0, 0.45, 18, 4)]),
        chain("vox.plus.53", "VOCALS · MAIN", "Hip-Hop · Sample Soul Pocket", "Warm analog presence and unobtrusive tape slap.", [vocalEQ(90, -2, 0.8, 0.5), opto(34, 53), tube(1.2), ess(6800, -24, 6), tape(120, 14, 6), space(2, 0.9, 22, 7)]),
        chain("vox.plus.54", "VOCALS · MAIN", "Hip-Hop · Hard Consonants", "Fast release and controlled sibilance for dense lyrics.", [vocalEQ(105, -3, 1.5, 0.5), fet(33, 24, 6, 7, 1), ess(7100, -27, 9), space(0, 0.35, 12, 3)]),
        chain("vox.plus.55", "VOCALS · MAIN", "Hip-Hop · Close Mic Authority", "Low-mid cleanup and gentle serial compression for a centered lead.", [vocalEQ(72, -3.5, 1.6, 1), fet(29, 25, 3, 5), opto(30, 52), ess(6200, -24, 6)]),
        chain("vox.plus.56", "VOCALS · MAIN", "Hip-Hop · Jazz Rap Velvet", "Open dynamics, smooth optical ride, subtle tube air.", [vocalEQ(75, -1, 0.5, 0.7), opto(29, 53), tube(0.8), ess(6600, -23, 5), space(2, 1.25, 28, 9)]),
        chain("vox.plus.57", "VOCALS · MAIN", "Hip-Hop · Concrete Presence", "Dense midrange and parallel color without a washed-out tail.", [vocalEQ(95, -2.8, 2.8, -0.2), fet(34, 24, 5, 6, 1), color(4.2, 0.16), ess(6400, -26, 7), space(0, 0.55, 15, 4)]),
        chain("vox.plus.58", "VOCALS · MAIN", "Hip-Hop · Smooth Baritone", "Retains weight while opening diction and easing low-mid masking.", [vocalEQ(60, -2.5, 1.2, 1.2), red(-9, 1, 1.5), opto(30, 52), ess(5800, -24, 5), tape(82, 10, 5)]),
        chain("vox.plus.59", "VOCALS · MAIN", "Hip-Hop · Bright Headroom", "Gentle peak catching and controlled high-end clarity.", [vocalEQ(100, -2, 1.8, 2), fet(28, 25, 3, 5), ess(7500, -26, 7), tube(0.7), space(3, 0.85, 28, 5)]),
        chain("vox.plus.60", "VOCALS · MAIN", "Hip-Hop · Late Night Monologue", "Warm intimate lead with a dark, low-level ambience.", [vocalEQ(70, -1.2, 0.8, -0.8), opto(35, 54), tape(145, 17, 7), ess(6100, -24, 5), space(7, 1.4, 32, 8, high: 4800)]),
        chain("vox.plus.11", "VOCALS · MAIN", "Rap · Dry Punch", "Rap lead: fet leveling, minimal ambience texture.", [vocalEQ(100, -3, 3, 1), fet(33, 24, 5, 6, 1), ess(6500, -25, 7), space(0, 0.4, 12, 3)]),
        chain("vox.plus.12", "VOCALS · MAIN", "Rap · Detroit Pocket", "Rap lead: fet leveling, slap texture.", [vocalEQ(90, -2, 3, 0.5), fet(35, 23, 6, 7, 1), ess(6500, -25, 7), tape(75, 9, 5), space(0, 0.45, 14, 3)]),
        chain("vox.plus.13", "VOCALS · MAIN", "Rap · Drill Steel", "Rap lead: red leveling, stereo texture.", [vocalEQ(120, -3, 2.5, -0.5), red(-14, 3, 3), ess(6500, -25, 7), stereo(125, 190, 1.8, 0.07), space(7, 0.9, 20, 6)]),
        chain("vox.plus.14", "VOCALS · MAIN", "Rap · Melodic Trap Satin", "Rap lead: serial FET and optical leveling, stereo texture.", [tune(12, 100, 16), vocalEQ(85, -2.5, 1.5, 2), fet(31, 25, 4, 6, 0), opto(32, 53), ess(6500, -25, 7), stereo(250, 375, 2.2, 0.09), space(3, 1.7, 35, 10)]),
        chain("vox.plus.15", "VOCALS · MAIN", "Rap · Rage Edge", "Rap lead: fet leveling, color texture.", [tune(0, 100, 0), vocalEQ(115, -3, 3, 0), fet(36, 23, 7, 7, 1), ess(6500, -25, 7), color(5, 0.2), space(7, 1.25, 20, 7)]),
        chain("vox.plus.16", "VOCALS · MAIN", "Rap · Dark Trap Lead", "Rap lead: serial FET and optical leveling, slap texture.", [tune(4, 100, 5), vocalEQ(80, -1.5, 1, -1), fet(33, 24, 5, 6, 1), opto(32, 53), ess(6500, -25, 7), tape(380, 25, 11), space(7, 2.3, 32, 12)]),
        chain("vox.plus.17", "VOCALS · MAIN", "Rap · Atlanta Bounce", "Rap lead: fet leveling, stereo texture.", [tune(9, 100, 10), vocalEQ(100, -3, 2.5, 1), fet(34, 25, 5, 7, 1), ess(6500, -25, 7), stereo(180, 270, 2, 0.1), space(3, 1.3, 28, 8)]),
        chain("vox.plus.18", "VOCALS · MAIN", "Rap · Wide Hook Center", "Rap lead: red leveling, chorus texture.", [tune(18, 95, 22), vocalEQ(100, -2, 1, 2), red(-12, 2, 2), ess(6500, -25, 7), thick(10), space(1, 2, 38, 12)]),
        chain("vox.plus.19", "VOCALS · MAIN", "Rap · Whisper Trap", "Rap lead: opto leveling, slap texture.", [tune(25, 90, 30), vocalEQ(110, -2, 0.5, 2.5), opto(44, 56), ess(6500, -25, 7), tape(115, 15, 8), space(3, 1.8, 32, 11)]),
        chain("vox.plus.20", "VOCALS · MAIN", "Rap · Raw Cypher", "Rap lead: fet leveling, minimal ambience texture.", [vocalEQ(75, -1.5, 2, 0), fet(29, 26, 3, 5, 0), ess(6500, -25, 7), space(0, 0.35, 10, 2)]),
        chain("vox.plus.61", "VOCALS · MAIN", "Rap / Trap · Trap Ice Lead", "Fast pitch lock, clean high end and short plate.", [tune(6, 100, 8), vocalEQ(108, -3, 2, 2.2), fet(33, 25, 5, 7, 1), ess(7200, -26, 8), space(3, 1.1, 28, 8)]),
        chain("vox.plus.62", "VOCALS · MAIN", "Rap / Trap · Memphis Dark Pocket", "Low-register tuning and dark slap with aggressive peak control.", [tune(10, 95, 12), vocalEQ(82, -2, 1.8, -1.2), fet(35, 24, 6, 6, 1), ess(6100, -26, 8), tape(115, 18, 8), space(7, 0.8, 18, 6)]),
        chain("vox.plus.63", "VOCALS · MAIN", "Rap / Trap · Jersey Bounce Lead", "Quick consonants with short stereo punctuation.", [vocalEQ(118, -3.2, 3, 1), fet(34, 24, 5, 7, 1), ess(6800, -26, 8), stereo(72, 108, 1, 0.07), space(0, 0.45, 12, 4)]),
        chain("vox.plus.64", "VOCALS · MAIN", "Rap / Trap · Plugg Dream Lead", "Soft tuned lead and airy, filtered ambience.", [tune(20, 95, 20), vocalEQ(90, -2, 0.8, 2.5), opto(37, 54), ess(7300, -24, 6), thick(9), space(5, 2.8, 46, 16)]),
        chain("vox.plus.65", "VOCALS · MAIN", "Rap / Trap · West Coast Trap Snap", "Dry punch and tight, centered pitch-corrected delivery.", [tune(12, 95, 15), vocalEQ(95, -2.7, 2.6, 0.8), fet(33, 25, 4, 6, 1), ess(6600, -25, 7), tape(75, 11, 6)]),
        chain("vox.plus.66", "VOCALS · MAIN", "Rap / Trap · Southern Melodic Glide", "Flexible tuning, optical sustain and warm syncopated echo.", [tune(28, 92, 32), vocalEQ(80, -1.8, 1.2, 1.5), fet(29, 25, 3, 5), opto(34, 53), ess(6700, -25, 6), stereo(250, 375, 2.6, 0.1), space(3, 1.8, 35, 11)]),
        chain("vox.plus.67", "VOCALS · MAIN", "Rap / Trap · Hard Tune Center", "Instant correction with serial dynamics and very little width.", [tune(0, 100, 0), vocalEQ(100, -3, 2.1, 1), fet(34, 24, 6, 7, 1), opto(31, 52), ess(6800, -27, 9), space(0, 0.6, 22, 5)]),
        chain("vox.plus.68", "VOCALS · MAIN", "Rap / Trap · Drill Close Range", "Tight peaks and narrow, dark ambience for forceful delivery.", [vocalEQ(112, -3.3, 2.8, -0.8), fet(35, 23, 6, 7, 1), ess(6400, -26, 8), color(3.2, 0.12), space(7, 0.55, 15, 4)]),
        chain("vox.plus.69", "VOCALS · MAIN", "Rap / Trap · Trap Air Hook", "Breath detail, smooth leveling and wide filtered delays.", [tune(14, 98, 16), vocalEQ(105, -2.5, 1, 3), red(-11, 2, 2), ess(7800, -26, 7), stereo(180, 360, 2.8, 0.12), space(1, 2.4, 45, 15)]),
        chain("vox.plus.70", "VOCALS · MAIN", "Rap / Trap · Underground Rage Bite", "Saturated edge and rapid tuning without excessive reverb.", [tune(2, 100, 3), vocalEQ(125, -3, 2.5, -0.5), fet(36, 23, 7, 7, 1), color(5.5, 0.22), ess(6500, -28, 9), tape(125, 16, 7)]),
        chain("vox.plus.21", "VOCALS · MAIN", "R&B · Silk Lead", "R&B lead: serial FET and optical leveling, chorus texture.", [tune(45, 85, 45), vocalEQ(75, -1.5, 1, 2.5), fet(28, 26, 3, 5, 0), opto(32, 53), ess(7400, -24, 5), thick(5), space(3, 1.8, 40, 11)]),
        chain("vox.plus.22", "VOCALS · MAIN", "R&B · Midnight Neo Soul", "R&B lead: opto leveling, color texture.", [vocalEQ(70, -1, 0.3, 1), opto(38, 54), ess(7400, -24, 5), color(2, 0.12), space(7, 1.8, 35, 13)]),
        chain("vox.plus.23", "VOCALS · MAIN", "R&B · Breathy Close", "R&B lead: opto leveling, slap texture.", [tune(65, 80, 55), vocalEQ(85, -2, 0, 3), opto(34, 54), ess(7400, -24, 5), tape(115, 10, 5), space(3, 1.2, 45, 9)]),
        chain("vox.plus.24", "VOCALS · MAIN", "R&B · Velvet Low Tenor", "R&B lead: red leveling, minimal ambience texture.", [vocalEQ(65, -2, 1, 1), red(-9, 1, 2), ess(7400, -24, 5), space(2, 1.4, 35, 8)]),
        chain("vox.plus.25", "VOCALS · MAIN", "R&B · Open Falsetto", "R&B lead: opto leveling, chorus texture.", [tune(55, 85, 50), vocalEQ(120, -2, -0.5, 2), opto(30, 53), ess(7400, -24, 5), thick(8), space(1, 2.7, 55, 15)]),
        chain("vox.plus.26", "VOCALS · MAIN", "R&B · Modern Soul Belt", "R&B lead: serial FET and optical leveling, minimal ambience texture.", [vocalEQ(80, -2, 1.5, 1.5), fet(30, 25, 2, 4, 0), opto(32, 53), ess(7400, -24, 5), space(1, 2.2, 42, 12)]),
        chain("vox.plus.27", "VOCALS · MAIN", "R&B · Bedroom Satin", "R&B lead: red leveling, stereo texture.", [tune(30, 90, 30), vocalEQ(95, -2, 0.5, 2), red(-11, 2, 2), ess(7400, -24, 5), stereo(110, 160, 1.6, 0.08), space(3, 1.6, 30, 10)]),
        chain("vox.plus.28", "VOCALS · MAIN", "R&B · 90s Slow Jam", "R&B lead: opto leveling, slap texture.", [vocalEQ(80, -1.5, 1, 1.5), opto(40, 55), ess(7400, -24, 5), tape(160, 18, 9), space(1, 3.1, 50, 17)]),
        chain("vox.plus.29", "VOCALS · MAIN", "R&B · Airy Alternative", "R&B lead: red leveling, chorus texture.", [tune(40, 85, 40), vocalEQ(100, -2, 0.5, 3), red(-10, 1, 1), ess(7400, -24, 5), thick(12), space(5, 3.5, 60, 18)]),
        chain("vox.plus.30", "VOCALS · MAIN", "R&B · Warm Acoustic Soul", "R&B lead: opto leveling, minimal ambience texture.", [vocalEQ(70, -1, 0.8, 0.7), opto(28, 53), ess(7400, -24, 5), space(2, 1.1, 24, 7)]),
        chain("vox.plus.71", "VOCALS · MAIN", "R&B · Velvet Alto", "Gentle pitch shaping, optical leveling and smooth top end.", [tune(55, 85, 50), vocalEQ(85, -1.8, 0.4, 1.8), opto(34, 54), ess(7300, -24, 5), space(3, 1.9, 45, 13)]),
        chain("vox.plus.72", "VOCALS · MAIN", "R&B · Silk & Tape", "Soft harmonic body and restrained vintage tape echo.", [vocalEQ(75, -1.4, 0.8, 1.2), opto(37, 54), color(2.4, 0.12), ess(6900, -24, 5), tape(150, 16, 8), space(2, 1.6, 35, 10)]),
        chain("vox.plus.73", "VOCALS · MAIN", "R&B · Intimate Whisper", "Quiet passages stay present without excessive brightness.", [vocalEQ(100, -2.5, 0.3, 2.5), red(-11, 1, 1.5), opto(32, 53), ess(7900, -25, 7), space(3, 1.4, 48, 9)]),
        chain("vox.plus.74", "VOCALS · MAIN", "R&B · Power Ballad Silk", "Serial peak control with open plate and late reflections.", [vocalEQ(82, -2, 1.4, 2), fet(30, 25, 2, 4), opto(34, 54), ess(7200, -25, 6), space(1, 3.4, 55, 18)]),
        chain("vox.plus.75", "VOCALS · MAIN", "R&B · Alternative R&B Haze", "Relaxed tuning with a thin chorus and spacious bloom.", [tune(45, 85, 42), vocalEQ(95, -2.2, 0.5, 2), opto(35, 53), ess(7600, -24, 6), thick(13), space(5, 3.6, 60, 17)]),
        chain("vox.plus.76", "VOCALS · MAIN", "R&B · Classic Soul Color", "Midrange warmth, natural dynamics and a short chamber.", [vocalEQ(70, -1, 1.5, 0), consoleEQ(0, 0.8, 0.5), opto(38, 54), color(2.7, 0.16), ess(6500, -24, 5), space(2, 1.3, 24, 10)]),
        chain("vox.plus.77", "VOCALS · MAIN", "R&B · Modern Gospel Lead", "Natural phrasing, controlled belt peaks and wide hall tail.", [vocalEQ(80, -1.5, 1.5, 1.8), fet(28, 25, 2, 4), opto(31, 53), ess(6900, -23, 5), space(1, 2.8, 45, 15)]),
        chain("vox.plus.78", "VOCALS · MAIN", "R&B · Midnight Falsetto", "Delicate leveling, de-essed air and dark stereo reflections.", [tune(65, 80, 55), vocalEQ(130, -2, -0.5, 2.8), opto(29, 53), ess(8000, -25, 6), stereo(130, 210, 1.8, 0.09), space(7, 2.2, 48, 14)]),
        chain("vox.plus.79", "VOCALS · MAIN", "R&B · Clean Pop-Soul Lead", "Controlled compression and light tube sheen for a polished center.", [tune(35, 90, 35), vocalEQ(90, -2.4, 1.6, 1.6), red(-10, 2, 2), tube(1.2), ess(7400, -26, 6), space(3, 1.5, 35, 9)]),
        chain("vox.plus.80", "VOCALS · MAIN", "R&B · After Hours Slow Jam", "Dark warm body, soft tuning and late stereo echo.", [tune(40, 90, 40), vocalEQ(75, -1.5, 0.6, 0.8), opto(40, 55), ess(6900, -24, 6), stereo(310, 470, 2.5, 0.1), space(7, 2.5, 40, 15, high: 5200)]),
        chain("vox.plus.31", "VOCALS · AD-LIBS", "Ad-Lib · Trap Wide Reply", "Supporting vocal: fet leveling, stereo texture.", [tune(5, 100, 5), vocalEQ(220, -2, 1, -1), fet(34, 22, 6, 7, 1), ess(6800, -25, 8), stereo(250, 500, 3, 0.17), space(3, 1.8, 25, 14)]),
        chain("vox.plus.32", "VOCALS · AD-LIBS", "Ad-Lib · Dry Hype", "Supporting vocal: fet leveling, minimal ambience texture.", [vocalEQ(150, -2, 3, 0), fet(36, 22, 6, 7, 1), ess(6800, -25, 8), space(0, 0.35, 12, 3)]),
        chain("vox.plus.33", "VOCALS · AD-LIBS", "Ad-Lib · Dark Doubles", "Supporting vocal: opto leveling, chorus texture.", [vocalEQ(170, -2, -1, -3), opto(40, 52), ess(6800, -25, 8), thick(20), space(7, 1.6, 18, 12)]),
        chain("vox.plus.34", "VOCALS · AD-LIBS", "Ad-Lib · High Air Double", "Supporting vocal: red leveling, chorus texture.", [tune(20, 95, 20), vocalEQ(180, -2, 0, 2), red(-12, 2, 1), ess(6800, -25, 8), thick(18), space(3, 1.8, 24, 14)]),
        chain("vox.plus.35", "VOCALS · AD-LIBS", "Ad-Lib · Gang Chant", "Supporting vocal: fet leveling, chorus texture.", [vocalEQ(130, -2, 1, -1), fet(35, 23, 5, 6, 1), ess(6800, -25, 8), thick(25), space(2, 1.2, 15, 12)]),
        chain("vox.plus.36", "VOCALS · AD-LIBS", "Ad-Lib · Whisper Halo", "Supporting vocal: opto leveling, chorus texture.", [vocalEQ(230, -2, -1, 2), opto(46, 54), ess(6800, -25, 8), thick(15), space(5, 3.2, 45, 22)]),
        chain("vox.plus.37", "VOCALS · AD-LIBS", "Ad-Lib · Ping Pong Throws", "Supporting vocal: fet leveling, stereo texture.", [vocalEQ(200, -2, 1, -2), fet(32, 23, 4, 6, 0), ess(6800, -25, 8), stereo(375, 750, 3.5, 0.28), space(1, 2.1, 30, 16)]),
        chain("vox.plus.39", "VOCALS · AD-LIBS", "Ad-Lib · R&B Harmony Stack", "Supporting vocal: opto leveling, chorus texture.", [tune(45, 90, 40), vocalEQ(150, -2, -1, 1), opto(32, 52), ess(6800, -25, 8), thick(22), space(3, 2.2, 35, 19)]),
        chain("vox.plus.41", "VOCALS · AD-LIBS", "Ad-Lib · Distant Shout", "Supporting vocal: fet leveling, slap texture.", [vocalEQ(250, -2, 1, -3), fet(34, 21, 6, 6, 1), ess(6800, -25, 8), tape(210, 25, 14), space(7, 2.6, 20, 24)]),
        chain("vox.plus.42", "VOCALS · AD-LIBS", "Ad-Lib · Stereo Hype Double", "Supporting vocal: fet leveling, stereo texture.", [vocalEQ(165, -2, 2, 0), fet(33, 23, 5, 7, 1), ess(6800, -25, 8), stereo(30, 45, 0, 0.2), space(2, 1, 15, 9)]),
        chain("vox.plus.43", "VOCALS · AD-LIBS", "Ad-Lib · Melodic Counterline", "Supporting vocal: opto leveling, stereo texture.", [tune(15, 100, 15), vocalEQ(135, -2, 0, 1.5), opto(35, 53), ess(6800, -25, 8), stereo(250, 375, 2, 0.12), space(3, 1.9, 35, 13)]),
        chain("vox.plus.44", "VOCALS · AD-LIBS", "Ad-Lib · Tucked Unison", "Supporting vocal: red leveling, minimal ambience texture.", [vocalEQ(140, -2, -1, 0), red(-11, 2, 1), ess(6800, -25, 8), space(0, 0.75, 18, 9)]),
        chain("vox.plus.45", "VOCALS · AD-LIBS", "Ad-Lib · Lo-Fi Callout", "Supporting vocal: fet leveling, color texture.", [vocalEQ(320, -2, 2, -4, lp: 3900), fet(32, 22, 5, 6, 1), ess(6800, -25, 8), color(4, 0.3), space(2, 0.8, 12, 7)]),
        chain("vox.plus.49", "VOCALS · AD-LIBS", "Ad-Lib · Soul Choir Bed", "Supporting vocal: opto leveling, chorus texture.", [vocalEQ(145, -1.5, -1, 1), opto(29, 53), ess(6800, -25, 8), thick(24), space(1, 3.3, 45, 22)]),
        chain("vox.plus.50", "VOCALS · AD-LIBS", "Ad-Lib · Close Double", "Supporting vocal: red leveling, stereo texture.", [vocalEQ(120, -2, 0, 0.5), red(-9, 1, 1), ess(6800, -25, 8), stereo(24, 36, 0, 0.12), space(0, 0.45, 10, 4)]),
        chain("vox.creative.01", "VOCALS · CREATIVE", "Creative · AM Radio", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(350, -2, 2, -4, lp: 3500), ess(6500, -25, 7), color(5, 0.45), tape(90, 12, 12)]),
        chain("vox.creative.02", "VOCALS · CREATIVE", "Creative · Broken Pager", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(450, -2, 3, -5, lp: 2900), ess(6500, -25, 7), crush(5, 4500, 0.7), stereo(90, 180, 1, 0.15)]),
        chain("vox.creative.03", "VOCALS · CREATIVE", "Creative · Underwater Dream", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(100, -2, -2, -5, lp: 1700), ess(6500, -25, 7), thick(40), space(7, 5, 20, 38, high: 2600)]),
        chain("vox.creative.04", "VOCALS · CREATIVE", "Creative · Glass Cathedral", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(125, -2, 1, 4, lp: 16000), ess(6500, -25, 7), tube(2.5), space(4, 7, 65, 42)]),
        chain("vox.creative.05", "VOCALS · CREATIVE", "Creative · Ghost Bloom", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(180, -2, -2, 0, lp: 8500), ess(6500, -25, 7), thick(30), space(5, 8, 60, 45)]),
        chain("vox.creative.06", "VOCALS · CREATIVE", "Creative · Robot Lock", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(130, -2, 2, 0, lp: 10000), ess(6500, -25, 7), formant(-3, 0), color(3.5, 0.3), stereo(90, 180, 1, 0.12)]),
        chain("vox.creative.07", "VOCALS · CREATIVE", "Creative · Alien High", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(200, -2, 1, 2, lp: 10000), ess(6500, -25, 7), formant(7, 0), thick(22), space(2, 2, 28, 20)]),
        chain("vox.creative.08", "VOCALS · CREATIVE", "Creative · Deep Monster", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(90, -2, -1, -2, lp: 5500), ess(6500, -25, 7), formant(-8, 0), color(4, 0.32), space(7, 2.4, 15, 22)]),
        chain("vox.creative.09", "VOCALS · CREATIVE", "Creative · Cassette Memory", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(160, -2, 0, -2, lp: 6500), ess(6500, -25, 7), crush(12, 16000, 0.3), tape(170, 35, 22), space(2, 1.5, 15, 12)]),
        chain("vox.creative.10", "VOCALS · CREATIVE", "Creative · 8-Bit Transmission", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(250, -2, 2, -1, lp: 6000), ess(6500, -25, 7), crush(8, 8000, 0.85), stereo(125, 250, 2, 0.2)]),
        chain("vox.creative.11", "VOCALS · CREATIVE", "Creative · Digital Dust", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(145, -2, 1, 0, lp: 9500), ess(6500, -25, 7), crush(12, 22000, 0.45), thick(10), space(0, 1.2, 20, 13)]),
        chain("vox.creative.12", "VOCALS · CREATIVE", "Creative · Megaphone", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(500, -2, 4, -4, lp: 4500), ess(6500, -25, 7), color(6, 0.5), fet(35, 22, 6, 7, 1)]),
        chain("vox.creative.13", "VOCALS · CREATIVE", "Creative · Tape Spiral", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(140, -2, 0, -2, lp: 7200), ess(6500, -25, 7), tape(470, 55, 35), space(7, 3.5, 30, 20)]),
        chain("vox.creative.14", "VOCALS · CREATIVE", "Creative · Dub Chamber", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(190, -2, 0, -1, lp: 8500), ess(6500, -25, 7), tape(375, 60, 28), space(2, 3, 25, 23)]),
        chain("vox.creative.15", "VOCALS · CREATIVE", "Creative · Long Distance Echo", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(250, -2, -1, -2, lp: 5200), ess(6500, -25, 7), stereo(500, 750, 5, 0.4), space(7, 4, 35, 25)]),
        chain("vox.creative.16", "VOCALS · CREATIVE", "Creative · Stereo Mirage", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(145, -2, 0, 2, lp: 13000), ess(6500, -25, 7), stereo(28, 43, 0, 0.28), thick(38), space(3, 1.7, 28, 18)]),
        chain("vox.creative.17", "VOCALS · CREATIVE", "Creative · Frozen Air", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(170, -2, -1, 3, lp: 15000), ess(6500, -25, 7), thick(35), space(5, 12, 75, 55)]),
        chain("vox.creative.18", "VOCALS · CREATIVE", "Creative · Industrial Vocal", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(210, -2, 3, -2, lp: 7600), ess(6500, -25, 7), crush(7, 11000, 0.55), color(6, 0.4), space(0, 0.8, 10, 15)]),
        chain("vox.creative.19", "VOCALS · CREATIVE", "Creative · Satin Hallucination", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(110, -2, 0, 2, lp: 14000), ess(6500, -25, 7), formant(3, 12), thick(28), space(6, 4.5, 48, 30)]),
        chain("vox.creative.20", "VOCALS · CREATIVE", "Creative · Telephone Slap", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(420, -2, 2, -4, lp: 3300), ess(6500, -25, 7), fet(33, 22, 6, 6, 1), tape(140, 18, 23)]),
        chain("vox.creative.21", "VOCALS · CREATIVE", "Creative · Double Vision", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(160, -2, 0, 1, lp: 11000), ess(6500, -25, 7), formant(-2, 8), stereo(35, 70, 0, 0.35), thick(32)]),
        chain("vox.creative.22", "VOCALS · CREATIVE", "Creative · Broken Cassette", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(280, -2, 1, -3, lp: 4900), ess(6500, -25, 7), crush(9, 9000, 0.6), tape(220, 32, 30)]),
        chain("vox.creative.23", "VOCALS · CREATIVE", "Creative · Dream Choir", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(130, -2, -1, 2, lp: 14000), ess(6500, -25, 7), formant(2, 30), thick(45), space(4, 5.5, 55, 40)]),
        chain("vox.creative.24", "VOCALS · CREATIVE", "Creative · Neon Tunnel", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(200, -2, 2, 1, lp: 9000), ess(6500, -25, 7), stereo(190, 380, 4, 0.33), space(2, 3.8, 15, 30)]),
        chain("vox.creative.25", "VOCALS · CREATIVE", "Creative · Hard Tune Vapor", "Deliberately stylized vocal effect; adjust wet balance to taste.", [vocalEQ(130, -2, 1, 2, lp: 12000), ess(6500, -25, 7), formant(0, 0), stereo(250, 500, 3, 0.22), space(5, 5, 40, 35)])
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
    static let audioPatchFolders = ["VOCALS", "VOCALS · SIGNATURE", "VOCALS · MAIN", "VOCALS · AD-LIBS", "VOCALS · CREATIVE", "DRUMS", "BASS", "GUITAR & KEYS", "LO-FI & CREATIVE", "PODCAST & VOICE"]
    static var audioPatchChains: [FactoryChain] {
        stockVocals + signatureStyles + stockVocalExpansion + all.filter { audioPatchFolders.contains($0.folder) && $0.folder != "VOCALS" && $0.id != "voice.over" } + [stockVoiceOver]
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
