// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Real project, rack and clip types (device diagnostic; the pure DSP/map has its own Linux
/// regression). Changing Master Pitch never edits a clip or MIDI event.
enum MasterPitchModelSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        var project = Project.new(name: "Master Pitch test")
        project.songTranspose = -3
        let synth = Track(name: "Arbitrary drum-like title", kind: .midi)
        var drum = Track(name: "Arbitrary melodic title", kind: .midi)
        drum.instrument = InstrumentSlot(source: .internalModule(typeID: BreaKingStock.typeID))
        var lane = Track(name: "Lane", kind: .midi)
        lane.seqLane = BeatLane(pad: .kick)
        var bass = Track(name: "Bass", kind: .midi)
        bass.seqLane = BeatLane(pad: .bass808)
        var sampler = Track(name: "Sliced melody", kind: .midi)
        var patch = QSPatch(); patch.mode = .slice; patch.sampleName = "Vocal"; patch.slices = [0, 0.5]
        var slot = InstrumentSlot(source: .internalModule(typeID: QuickSamplerStock.typeID))
        slot.auState = QuickSamplerStock.encode(patch)
        sampler.instrument = slot
        var audio = Track(name: "Unknown", kind: .audio)
        var kick = AudioClip(name: "KICK", fileName: "kick.wav", sampleRate: 48000, frames: 48000, channels: 2)
        let voice = AudioClip(name: "VOICE", fileName: "voice.wav", sampleRate: 48000, frames: 48000, channels: 2)
        let kickRegion = Region(kind: .audio, name: "A new region label", startBeats: 0, lengthBeats: 2, audioClipID: kick.id)
        let voiceRegion = Region(kind: .audio, name: "KICK", startBeats: 2, lengthBeats: 2, audioClipID: voice.id)
        audio.regions = [kickRegion, voiceRegion]
        project.audioClips = [kick, voice]
        project.tracks = [synth, drum, lane, bass, sampler, audio]
        let before = project
        check(project.masterPitchSemitones == 0, "R MASTER PITCH: zero default")
        project.masterPitchSemitones = 5
        check(project.masterPitchOffset(synth) == 5 && project.masterPitchOffset(drum) == 0 && project.masterPitchOffset(lane) == 0,
              "R MASTER PITCH: known drums excluded without using track titles")
        check(project.masterPitchOffset(bass) == 5 && project.masterPitchOffset(sampler) == 5,
              "R MASTER PITCH: pitched 808 and sampler slices included")
        sampler.seqLane = BeatLane(pad: nil)
        patch.masterPitchDrum = false; patch.masterPitchBakedSemitones = 3
        slot.auState = QuickSamplerStock.encode(patch); sampler.instrument = slot
        check(project.masterPitchSamplerDelta(sampler, patch: patch) == 2,
              "R MASTER PITCH: imported custom lane keeps pitched and baked classification")
        patch.masterPitchDrum = true; slot.auState = QuickSamplerStock.encode(patch); sampler.instrument = slot
        check(project.masterPitchSamplerDelta(sampler, patch: patch) == 0,
              "R MASTER PITCH: imported tagged drum remains excluded on custom lane")
        check(project.masterPitchDelta(audio, clip: kick) == 0 && project.masterPitchDelta(audio, clip: voice) == 5,
              "R MASTER PITCH: drum and pitched sources on the same audio track stay independent")
        audio.playback.noTranspose = true
        check(project.masterPitchDelta(audio, clip: voice) == 0, "R MASTER PITCH: audio No Transpose explicitly opts out")
        audio.playback.noTranspose = false
        kick.masterPitchDrum = false
        check(project.masterPitchDelta(audio, clip: kick) == 5, "R MASTER PITCH: explicit source classification outranks filename")
        check(project.tracks == before.tracks && project.audioClips == before.audioClips && project.tempo == before.tempo && project.key == before.key,
              "R MASTER PITCH: no destructive notes, timings, clips or song key edit")
        if let data = try? JSONEncoder().encode(project), let decoded = try? JSONDecoder().decode(Project.self, from: data) {
            check(decoded.masterPitchSemitones == 5 && decoded.songTranspose == -3,
                  "R MASTER PITCH: independently recalled alongside old Song Transpose")
            var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            json["masterPitchSemitones"] = nil
            let legacy = (try? JSONSerialization.data(withJSONObject: json)).flatMap { try? JSONDecoder().decode(Project.self, from: $0) }
            check(legacy?.masterPitchSemitones == 0 && legacy?.songTranspose == -3,
                  "R MASTER PITCH: a legacy nonzero Song Transpose project remains unchanged")
        } else { check(false, "R MASTER PITCH: project encodes and decodes") }
        var print = AudioClip(name: "PRINT", fileName: "print.wav", sampleRate: 48000, frames: 48000, channels: 2)
        audio.playback.noTranspose = true
        project.stampMasterPitch(&print, sources: [(audio, [voiceRegion])])
        check(print.masterPitchDrum == false && print.masterPitchBakedSemitones == 0,
              "R MASTER PITCH: opted-out melodic print retains intrinsic type and actual zero offset")
        audio.playback.noTranspose = false
        check(project.masterPitchDelta(audio, clip: print) == 5, "R MASTER PITCH: print can opt back into pitch")
        project.stampMasterPitch(&print, sources: [(audio, [voiceRegion])])
        check(print.masterPitchBakedSemitones == 5 && project.masterPitchDelta(audio, clip: print) == 0,
              "R MASTER PITCH: a newly printed clip doesn't shift twice")
        project.masterPitchSemitones = -5
        check(project.masterPitchDelta(audio, clip: print) == -10,
              "R MASTER PITCH: printed file moves only by the new absolute interval")
        project.stampMasterPitch(&print, sources: [(audio, [kickRegion, voiceRegion])])
        check(print.masterPitchDrum == true && project.masterPitchDelta(audio, clip: print) == 0,
              "R MASTER PITCH: inseparable combined print retains drums unchanged")
    }
}
