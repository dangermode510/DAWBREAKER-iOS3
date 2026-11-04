// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Audio region menu: analysis, stems and MIDI extraction
//
// The same items in the Tracks area's region menu and the audio editor's region menu
// (right-click, two-finger click / tap, or touch-and-hold on an audio region):
//
//   Tempo Detect · Pitch Detection · Key Detect          what the clip is (labelled on the region)
//   Match Track Tempo · Track Match · Detect and Match   fit the clip to the project, or the project to it
//   Stem Separation › All Stems / Vocals + Instrumental / Vocals / Drums / Bass / Guitar /
//                     Piano / Other Instruments (AI model: Engine/StemSeparatorAI.swift)                  each stem → its own clip on its own track
//   MIDI Extraction › Extract Notes / Extract Drums      audio → a new MIDI track
//
// The work is in Model/ClipAnalysis.swift and Model/AudioExtraction.swift (background, one undo each).

struct AudioAnalysisMenuItems: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let regionID: UUID
    let trackID: UUID
    @EnvironmentObject var session: Session

    var body: some View {
        Button { session.runClipAction(.tempoDetect, regionID: regionID, trackID: trackID) } label: {
            Label("Tempo Detect", systemImage: "metronome")
        }
        Button { session.runClipAction(.pitchDetect, regionID: regionID, trackID: trackID) } label: {
            Label("Pitch Detection", systemImage: "tuningfork")
        }
        Button { session.runClipAction(.keyDetect, regionID: regionID, trackID: trackID) } label: {
            Label("Key Detect", systemImage: "music.note")
        }
        Button { session.runClipAction(.matchTrackTempo, regionID: regionID, trackID: trackID) } label: {
            Label("Match Track Tempo (\(Session.tempoText(session.project.tempo)))", systemImage: "arrow.left.and.right.square")
        }
        .disabled(!session.project.settings.flexMode.flexOn)      // Settings › Project › Flex › Flex Off
        Button { session.runClipAction(.trackMatch, regionID: regionID, trackID: trackID) } label: {
            Label("Track Match (Project Tempo to Audio)", systemImage: "arrow.left.arrow.right")
        }
        Button { session.runClipAction(.detectAndMatch, regionID: regionID, trackID: trackID) } label: {
            Label("Detect and Match (Project Key + Scale Lock)", systemImage: "lock")
        }
        // Stems and audio-to-MIDI (Model/AudioExtraction.swift). For a dense mix, separate
        // the stems first, then extract MIDI from the one you want.
        Menu {
            StemSeparationMenuItems(regionID: regionID, trackID: trackID)
        } label: { Label("Stem Separation", systemImage: "square.3.layers.3d") }
        Menu {
            Button { session.extractNotes(regionID: regionID, trackID: trackID) } label: {
                Label("Extract Notes (Melody and Chords)", systemImage: "pianokeys")
            }
            Button { session.extractDrums(regionID: regionID, trackID: trackID) } label: {
                Label("Extract Drums (Kick, Snare, Hats)", systemImage: "circle.grid.2x2")
            }
        } label: { Label("MIDI Extraction", systemImage: "pianokeys.inverse") }
    }
}

/// Stem Separation's choices: every stem, an acapella + instrumental pair, or one stem alone.
/// Each stem lands as its own audio clip on its own new track under the source, lined up with it.
struct StemSeparationMenuItems: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let regionID: UUID
    let trackID: UUID
    @EnvironmentObject var session: Session

    var body: some View {
        Button { session.separateStems(regionID: regionID, trackID: trackID, choice: .allStems) } label: {
            Label("All Stems (Vocals, Drums, Bass, Guitar, Piano, Other)", systemImage: "square.3.layers.3d")
        }
        Button { session.separateStems(regionID: regionID, trackID: trackID, choice: .vocalsAndInstrumental) } label: {
            Label("Vocals + Instrumental", systemImage: "person.wave.2")
        }
        Divider()
        Button { session.separateStems(regionID: regionID, trackID: trackID, choice: .single(.vocals)) } label: {
            Label("Vocals Only", systemImage: "music.mic")
        }
        Button { session.separateStems(regionID: regionID, trackID: trackID, choice: .single(.drums)) } label: {
            Label("Drums Only", systemImage: "circle.grid.2x2")
        }
        Button { session.separateStems(regionID: regionID, trackID: trackID, choice: .single(.bass)) } label: {
            Label("Bass Only", systemImage: "waveform.path")
        }
        Button { session.separateStems(regionID: regionID, trackID: trackID, choice: .single(.guitar)) } label: {
            Label("Guitar Only", systemImage: "guitars")
        }
        Button { session.separateStems(regionID: regionID, trackID: trackID, choice: .single(.piano)) } label: {
            Label("Piano Only", systemImage: "pianokeys.inverse")
        }
        Button { session.separateStems(regionID: regionID, trackID: trackID, choice: .single(.other)) } label: {
            Label("Other Instruments Only", systemImage: "pianokeys")
        }
    }
}
