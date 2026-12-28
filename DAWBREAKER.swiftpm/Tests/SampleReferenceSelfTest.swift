// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: sounds played from where they live (Model/SampleReference.swift), R SAMPLE REFERENCE
//
// Pure: which files can be referenced and which must be copied, the setting, finding offline
// sounds again in a picked folder, what the user is told, and that a song keeps its references
// through a save (and an old song without them still opens). Also run on Linux by
// tools/samplereference/check.sh. The iOS half (bookmarks, the engine leaving an offline clip
// silent, Copy into Project) is in SampleReferenceSessionSelfTest.

enum SampleReferenceSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let docs = "/var/mobile/Containers/Data/Application/APP/Documents"
        let audio = docs + "/Audio"
        let bundle = "/private/var/containers/Bundle/Application/B/DAWBREAKER.app"
        let tmp = ["/var/mobile/Containers/Data/Application/APP/tmp", "/var/mobile/Containers/Data/Application/APP/Library/Caches"]
        let origin = { (p: String) in SampleReferenceRules.origin(path: p, documents: docs, audioFolder: audio, copied: tmp + [bundle]) }

        // Where a sound sits.
        check(origin("/private/var/mobile/Library/Mobile Documents/com~apple~CloudDocs/Drums/Kick.wav") == .original
              && origin("/private/var/mobile/Library/LiveFiles/com.apple.filesystems.userfsd/T7/Kits/Snare.wav") == .original,
              "R SAMPLE REFERENCE: a file in Files, iCloud Drive or on an external drive must be referenced where it is")
        check(origin(docs + "/Samples/Opened/Vox.wav") == .library("Samples/Opened/Vox.wav")
              && origin("/private" + docs + "/Loops/Funk 96 BPM.wav") == .library("Loops/Funk 96 BPM.wav"),
              "R SAMPLE REFERENCE: a sound in the app's Library must be referenced by its place in the Library (no bookmark, no copy)")
        check(origin(docs + "/Inbox/Shared Loop.wav") == .handedCopy && origin(docs + "/Inbox") == .handedCopy,
              "R SAMPLE REFERENCE: a share-sheet copy iOS put in the Inbox has no original and must be kept as a copy")
        check(origin(tmp[0] + "/FileDrop-1/0/Hat.wav") == .handedCopy && origin(tmp[1] + "/x.wav") == .handedCopy,
              "R SAMPLE REFERENCE: another app's drag arrives as a temporary copy and must be kept as a copy")
        check(origin(bundle + "/DrumKits/bke_kick.caf") == .handedCopy,
              "R SAMPLE REFERENCE: the app's own bundled kit sounds must be copied (their place changes with every update)")
        check(origin(audio + "/E3B0.wav") == .handedCopy,
              "R SAMPLE REFERENCE: a file already in the project's Audio folder is the project's own, never a reference")
        check(origin(docs + "Other/Kick.wav") == .original && SampleReferenceRules.isInside(docs + "/", folder: docs)
              && !SampleReferenceRules.isInside(docs + "X/a.wav", folder: docs),
              "R SAMPLE REFERENCE: folders must compare whole names (Documents is not DocumentsOther)")

        // The setting.
        check(SampleImportMode.standard == .referenceInPlace,
              "R SAMPLE REFERENCE: Reference in Place must be the default")
        check(SampleReferenceRules.references(.original, mode: .referenceInPlace)
              && SampleReferenceRules.references(.library("Samples/a.wav"), mode: .referenceInPlace)
              && !SampleReferenceRules.references(.handedCopy, mode: .referenceInPlace),
              "R SAMPLE REFERENCE: Reference in Place must reference originals and Library sounds and copy handed-over copies")
        check(!SampleReferenceRules.references(.original, mode: .copyIntoProject)
              && !SampleReferenceRules.references(.library("Samples/a.wav"), mode: .copyIntoProject),
              "R SAMPLE REFERENCE: Copy into Project must copy everything")
        check(SampleImportMode(rawValue: "Reference in Place") == .referenceInPlace && SampleImportMode(rawValue: "Copy into Project") == .copyIntoProject
              && SampleImportMode.allCases.count == 2,
              "R SAMPLE REFERENCE: the saved setting must read back as itself")
        check(SampleImportMode.footer(.referenceInPlace).contains("OFFLINE") && SampleImportMode.footer(.referenceInPlace).contains("share sheet"),
              "R SAMPLE REFERENCE: the setting must say plainly what iPadOS can't reference")

        // Finding offline sounds again.
        let cands = ["/Volumes/NEW/Drums/Kicks/Kick 1.wav", "/Volumes/NEW/Other/Kick 1.wav", "/Volumes/NEW/Drums/Snare.wav",
                     "/Volumes/NEW/A/Clap.wav", "/Volumes/NEW/B/Clap.wav"]
        let m = SampleReferenceRules.matches(wanted: ["/Volumes/T7/Drums/Kicks/Kick 1.wav", "/Volumes/T7/x/SNARE.WAV",
                                                      "/Volumes/T7/C/Clap.wav", "/Volumes/T7/Gone.wav"], candidates: cands)
        check(m.count == 4 && m[0] == 0, "R SAMPLE REFERENCE: a relink must pick the file whose folders match best")
        check(m.count == 4 && m[1] == 2, "R SAMPLE REFERENCE: a relink must match file names in any case")
        check(m.count == 4 && m[2] == nil, "R SAMPLE REFERENCE: two equally good files must not be guessed between")
        check(m.count == 4 && m[3] == nil, "R SAMPLE REFERENCE: a sound not in the folder must stay offline")
        check(SampleReferenceRules.sharedTail(["a", "b", "c"], ["x", "b", "c"]) == 2 && SampleReferenceRules.sharedTail([], ["a"]) == 0,
              "R SAMPLE REFERENCE: path tails must be counted from the file name up")

        // Samplers' sound names.
        let rid = UUID()
        let rname = SampleReferenceRules.referenceFileName(id: rid, pathExtension: "WAV")
        check(rname == "Ref-\(rid.uuidString).wav" && SampleReferenceRules.referenceID(inFileName: rname) == rid,
              "R SAMPLE REFERENCE: a sampler's referenced sound name must carry its reference id")
        check(SampleReferenceRules.referenceID(inFileName: "QuickSampler-\(rid.uuidString).wav") == nil
              && SampleReferenceRules.referenceID(inFileName: "Ref-nope.wav") == nil
              && SampleReferenceRules.referenceFileName(id: rid, pathExtension: "").hasSuffix(".wav"),
              "R SAMPLE REFERENCE: a copied sampler sound must never read as a reference")
        check(rname.count < 60, "R SAMPLE REFERENCE: a referenced sound name must stay short (stem file names are built from it)")

        // What the user is told.
        check(SampleReferenceRules.offlineMessage(count: 0, volumes: []) == "", "R SAMPLE REFERENCE: nothing offline must say nothing")
        check(SampleReferenceRules.offlineMessage(count: 3, volumes: ["T7", "T7", ""]) == "3 SOUNDS ARE OFFLINE — CONNECT “T7” OR RELINK",
              "R SAMPLE REFERENCE: offline sounds on one drive must name the drive")
        check(SampleReferenceRules.offlineMessage(count: 1, volumes: [""]) == "1 SOUND IS OFFLINE — RELINK FROM THE CLIP MENU"
              && SampleReferenceRules.offlineMessage(count: 2, volumes: ["A", "B"]) == "2 SOUNDS ARE OFFLINE — CONNECT 2 DRIVES OR RELINK",
              "R SAMPLE REFERENCE: offline sounds with no drive, or on several, must say how to get them back")
        check(SampleReferenceRules.backOnlineMessage(count: 2) == "2 OFFLINE SOUNDS ARE BACK" && SampleReferenceRules.backOnlineMessage(count: 0) == "",
              "R SAMPLE REFERENCE: sounds coming back must be said once")
        check(SampleReferenceRules.relinkMessage(found: 2, of: 2) == "ALL 2 SOUNDS RELINKED"
              && SampleReferenceRules.relinkMessage(found: 1, of: 3) == "1 OF 3 SOUNDS RELINKED"
              && SampleReferenceRules.relinkMessage(found: 0, of: 3) == "NONE OF THE OFFLINE SOUNDS ARE IN THAT FOLDER",
              "R SAMPLE REFERENCE: Find Offline Sounds in Folder must say how many it found")
        check(SampleReferenceRules.offlineLabel(volume: "t7") == "OFFLINE · T7" && SampleReferenceRules.offlineLabel(volume: nil) == "OFFLINE",
              "R SAMPLE REFERENCE: an offline region must say OFFLINE and the drive")

        // A song keeps its references through a save; an old song opens without them.
        var clip = AudioClip(name: "Kick", fileName: "Kick.wav", sampleRate: 48_000, frames: 4_800, channels: 2)
        clip.source = ClipSource(bookmark: Data([1, 2, 3]), folderBookmark: Data([4]), folderPath: "Kicks/Kick.wav",
                                 libraryPath: nil, path: "/Volumes/T7/Kicks/Kick.wav", volume: "T7")
        let back = (try? JSONEncoder().encode(clip)).flatMap { try? JSONDecoder().decode(AudioClip.self, from: $0) }
        check(back == clip && back?.isReferenced == true, "R SAMPLE REFERENCE: a saved song must keep each clip's bookmark, folder, path and drive")
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Take","fileName":"T.wav","sampleRate":44100,"frames":10,"channels":2}"#
        let oldClip = try? JSONDecoder().decode(AudioClip.self, from: Data(old.utf8))
        check(oldClip != nil && oldClip?.source == nil && oldClip?.isReferenced == false,
              "R SAMPLE REFERENCE: a song from before must open with every clip as the project's own copy")
        // Actual persisted AudioClip model: source type survives rename, copies and saves.
        check(oldClip?.allowsBackgroundStems == false && clip.allowsBackgroundStems,
              "R STEM ORIGIN: unknown legacy internal audio fails closed; verified legacy referenced imports qualify")
        var offline = oldClip!
        offline.source = ClipSource(path: "MissingTake.wav")
        check(!offline.allowsBackgroundStems, "R STEM ORIGIN: path-only offline placeholder is not proof of an import")
        for origin in [AudioClip.StemOrigin.imported, .bounced, .recorded, .stem, .unknown] {
            var sound = clip
            sound.stemOrigin = origin
            sound.name = "BOUNCED IMPORT TAKE VOCALS"  // a name is deliberately meaningless
            sound.source = nil
            let restored = (try? JSONEncoder().encode(sound)).flatMap { try? JSONDecoder().decode(AudioClip.self, from: $0) }
            let expected = origin == .imported || origin == .bounced
            check(restored == sound && restored?.allowsBackgroundStems == expected,
                  "R STEM ORIGIN: \(origin.rawValue) persists and has the right eligibility")
            sound.source = ClipSource(libraryPath: "Samples/Any.wav")
            check(sound.allowsBackgroundStems == expected, "R STEM ORIGIN: explicit provenance outranks reference metadata")
        }
        var copied = clip
        copied.stemOrigin = copied.effectiveStemOrigin
        copied.source = nil
        check(copied.allowsBackgroundStems, "R STEM ORIGIN: copying a verified legacy reference preserves import eligibility")
    }
}
