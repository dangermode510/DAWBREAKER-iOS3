// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Splice sounds (Model/SpliceSounds.swift), R SPLICE
//
// Pure: Splice's folder, the names it writes, tempo and key read from them. Also run on Linux by
// tools/splice/check.sh.

enum SpliceSoundsSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        typealias I = SpliceSounds.Info
        func info(_ s: String) -> I { SpliceSounds.info(name: s) }

        // Splice's folder.
        let samples = URL(fileURLWithPath: "/private/var/mobile/Containers/Shared/AppGroup/X/File Provider Storage/Splice/Samples", isDirectory: true)
        check(SpliceSounds.isSplice(samples) && SpliceSounds.isSpliceRoot(samples)
              && SpliceSounds.displayName(samples) == "Splice Samples",
              "R SPLICE: On My iPad › Splice › Samples shows as Splice Samples")
        let pack = samples.appendingPathComponent("packs/Lo-Fi Keys", isDirectory: true)
        check(SpliceSounds.isSplice(pack) && !SpliceSounds.isSpliceRoot(pack) && SpliceSounds.displayName(pack) == "Lo-Fi Keys",
              "R SPLICE: a folder inside Splice keeps its own name")
        let other = URL(fileURLWithPath: "/var/mobile/Documents/Drums", isDirectory: true)
        check(!SpliceSounds.isSplice(other) && !SpliceSounds.readsName(other.appendingPathComponent("Kick 120.wav"))
              && SpliceSounds.displayName(other) == "Drums",
              "R SPLICE: other sound folders are left alone")
        let opened = URL(fileURLWithPath: "/var/mobile/Documents/Samples/Opened/PL_88_keys_Am.wav")
        check(SpliceSounds.readsName(opened) && SpliceSounds.readsName(samples.appendingPathComponent("x.wav")),
              "R SPLICE: sounds in Splice's folder and in Samples › Opened read tempo and key from the name")

        // Tempo and key from the name.
        check(info("PL_RNB_88_guitar_loop_C#min.wav") == I(tempo: 88, keyRoot: 1, minor: true, isLoop: true),
              "R SPLICE: PL_RNB_88_guitar_loop_C#min = 88 BPM, C# minor, loop")
        check(info("Hip Hop Loop 90 BPM Am") == I(tempo: 90, keyRoot: 9, minor: true, isLoop: true),
              "R SPLICE: a written BPM and Am")
        check(info("SS_TPF_120_drums_full.wav") == I(tempo: 120, keyRoot: nil, minor: false, isLoop: true),
              "R SPLICE: a bare tempo word makes a loop with no key")
        check(info("KSHMR_808_02_(F).wav") == I(tempo: nil, keyRoot: 5, minor: false, isLoop: false),
              "R SPLICE: 808 and 02 are not tempos; (F) at the end is F major")
        check(info("OS_Vocal_One_Shot_120_Ebm.wav").tempo == nil && info("OS_Vocal_One_Shot_120_Ebm.wav").keyRoot == 3
              && info("OS_Vocal_One_Shot_120_Ebm.wav").minor && !info("OS_Vocal_One_Shot_120_Ebm.wav").isLoop,
              "R SPLICE: a one-shot never gets a tempo, Ebm reads as E♭ minor")
        check(info("Synth_Loop_140_Bb.wav") == I(tempo: 140, keyRoot: 10, minor: false, isLoop: true),
              "R SPLICE: Bb at the end is B♭ major")
        check(info("Pad_100_C_Minor.wav").keyRoot == 0 && info("Pad_100_C_Minor.wav").minor,
              "R SPLICE: C Minor in two words")
        check(info("Bass_Loop_95_F#m").keyRoot == 6 && info("Bass_Loop_95_F#m").minor && info("Bass_Loop_95_F#m").tempo == 95,
              "R SPLICE: Bass is not a key, F#m is")
        check(info("A_Kick_Hit.wav").isEmpty && info("Kick_080.wav").tempo == nil,
              "R SPLICE: a lone letter mid-name is not a key; 080 is not a tempo")
        check(info("Keys_Loop_76_GM").keyRoot == 7 && !info("Keys_Loop_76_GM").minor,
              "R SPLICE: GM is G major")
        check(info("PL_RNB_88_guitar_loop_C#min").tag == "88 BPM · C# MIN" && info("Snare_03").tag == "",
              "R SPLICE: the row tag reads 88 BPM · C# MIN, nothing when the name says nothing")
    }
}
