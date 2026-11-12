// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: tempo and key from sound names (Model/SoundNameTags.swift), R NAME TAGS
//
// Pure: which sounds are read, and tempo and key read from their names. Also run on Linux by
// tools/nametags/check.sh.

enum SoundNameTagsSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        typealias I = SoundNameTags.Info
        func info(_ s: String) -> I { SoundNameTags.info(name: s) }

        // Which sounds are read: the user's, never the app's own stock sounds.
        let app = "/private/var/containers/Bundle/Application/X/DAWBREAKER.app"
        let folder = URL(fileURLWithPath: "/private/var/mobile/Containers/Shared/AppGroup/X/File Provider Storage/Samples/packs/Lo-Fi Keys", isDirectory: true)
        let opened = URL(fileURLWithPath: "/var/mobile/Documents/Samples/Opened/DA_88_keys_Am.wav")
        check(SoundNameTags.readsName(folder.appendingPathComponent("Keys 90 Am.wav"), bundlePath: app)
              && SoundNameTags.readsName(opened, bundlePath: app),
              "R NAME TAGS: sounds in Sample Folders and in Samples › Opened read tempo and key from the name")
        check(!SoundNameTags.readsName(URL(fileURLWithPath: app + "/StockSamples/bk_kick_120.wav"), bundlePath: app)
              && SoundNameTags.readsName(URL(fileURLWithPath: app + "x/Kick 120.wav"), bundlePath: app),
              "R NAME TAGS: the app's own stock sounds are left alone")

        // Tempo and key from the name.
        check(info("DA_RNB_88_guitar_loop_C#min.wav") == I(tempo: 88, keyRoot: 1, minor: true, isLoop: true),
              "R NAME TAGS: DA_RNB_88_guitar_loop_C#min = 88 BPM, C# minor, loop")
        check(info("Hip Hop Loop 90 BPM Am") == I(tempo: 90, keyRoot: 9, minor: true, isLoop: true),
              "R NAME TAGS: a written BPM and Am")
        check(info("DA_TPF_120_drums_full.wav") == I(tempo: 120, keyRoot: nil, minor: false, isLoop: true),
              "R NAME TAGS: a bare tempo word makes a loop with no key")
        check(info("BK_808_02_(F).wav") == I(tempo: nil, keyRoot: 5, minor: false, isLoop: false),
              "R NAME TAGS: 808 and 02 are not tempos; (F) at the end is F major")
        check(info("OS_Vocal_One_Shot_120_Ebm.wav").tempo == nil && info("OS_Vocal_One_Shot_120_Ebm.wav").keyRoot == 3
              && info("OS_Vocal_One_Shot_120_Ebm.wav").minor && !info("OS_Vocal_One_Shot_120_Ebm.wav").isLoop,
              "R NAME TAGS: a one-shot never gets a tempo, Ebm reads as E♭ minor")
        check(info("Synth_Loop_140_Bb.wav") == I(tempo: 140, keyRoot: 10, minor: false, isLoop: true),
              "R NAME TAGS: Bb at the end is B♭ major")
        check(info("Pad_100_C_Minor.wav").keyRoot == 0 && info("Pad_100_C_Minor.wav").minor,
              "R NAME TAGS: C Minor in two words")
        check(info("Bass_Loop_95_F#m").keyRoot == 6 && info("Bass_Loop_95_F#m").minor && info("Bass_Loop_95_F#m").tempo == 95,
              "R NAME TAGS: Bass is not a key, F#m is")
        check(info("A_Kick_Hit.wav").isEmpty && info("Kick_080.wav").tempo == nil,
              "R NAME TAGS: a lone letter mid-name is not a key; 080 is not a tempo")
        check(info("Keys_Loop_76_GM").keyRoot == 7 && !info("Keys_Loop_76_GM").minor,
              "R NAME TAGS: GM is G major")
        check(info("DA_RNB_88_guitar_loop_C#min").tag == "88 BPM · C# MIN" && info("Snare_03").tag == "",
              "R NAME TAGS: the row tag reads 88 BPM · C# MIN, nothing when the name says nothing")
    }
}
