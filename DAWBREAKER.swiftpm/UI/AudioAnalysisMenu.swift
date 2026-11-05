// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Audio region menu: analysis, stems and MIDI extraction
//
// The same items in the Tracks area's region menu and the audio editor's region menu
// (right-click, two-finger click / tap, or touch-and-hold on an audio region):
//
//   Fit to Tempo · Follow Tempo / Tempo Sync · Stretch Mode ›   FL Studio's clip items, always first
//   Slicing › Detect Transients / Slice at Transients /  slice markers, chops, warp to the grid
//             Slice to Grid / Quantize Slices to Grid / Clear …   (Model/FlexTimeEdits.swift)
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
        // FL Studio's audio-clip items first: Fit to Tempo, Follow Tempo, Stretch Mode, Slicing.
        AudioFlexMenuItems(regionID: regionID, trackID: trackID)
        Divider()
        AudioDetectionMenuItems(regionID: regionID, trackID: trackID)
    }
}

/// Tempo / pitch / key detection, tempo matching, Stem Separation and MIDI Extraction. The audio
/// editor shows them in its menu; the Tracks area's region menu keeps them in one Audio Analysis
/// submenu so Fit to Tempo and Follow Tempo stay at the top where a right-click lands.
struct AudioDetectionMenuItems: View {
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

/// Follow Tempo, Fit to Tempo, Stretch Mode and Slicing (Model/FlexTimeEdits.swift): the waveform's
/// right-click menu, FL Studio style, in the Tracks area and the audio editor.
struct AudioFlexMenuItems: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let regionID: UUID
    let trackID: UUID
    @EnvironmentObject var session: Session

    private struct Grid: Hashable { let name: String; let beats: Double }       // beats < 0: one bar
    private static let sliceGrids = [Grid(name: "1 Bar", beats: -1), Grid(name: "1 Beat", beats: 1),
                                     Grid(name: "1/8 Note", beats: 0.5), Grid(name: "1/16 Note", beats: 0.25)]
    private static let quantizeGrids = [Grid(name: "1 Beat", beats: 1), Grid(name: "1/8 Note", beats: 0.5), Grid(name: "1/16 Note", beats: 0.25)]

    var body: some View {
        let region = session.project.track(trackID)?.region(regionID)
        let clip = region.flatMap { session.audioClip(for: $0) }
        let follows = region?.followsTempo == true
        let mode = region?.stretchMode ?? .auto
        // Never greyed out: with Flex Off in Settings, picking one turns Flex on (Model/FlexTimeEdits.swift).
        Button { session.fitToTempo(regionID: regionID, trackID: trackID) } label: {
            Label("Fit to Tempo (\(Session.tempoText(session.project.tempo)))", systemImage: "arrow.left.and.right.square.fill")
        }
        Button { session.setFollowTempo(regionID: regionID, trackID: trackID, on: !follows) } label: {
            if follows {
                MenuCheckedLabel("Follow Tempo / Tempo Sync (\(Session.tempoText(region?.sourceTempo ?? 0)))")
            } else {
                Label("Follow Tempo / Tempo Sync", systemImage: "metronome.fill")
            }
        }
        Menu {
            ForEach(StretchMode.allCases) { m in
                Button { session.setStretchMode(regionID: regionID, trackID: trackID, m) } label: {
                    let title = m == .auto ? autoTitle(region) : m.label
                    if m == mode { MenuCheckedLabel(title) } else { Label(title, systemImage: m.symbol) }
                }
            }
        } label: { Label("Stretch Mode: \(mode == .auto ? autoTitle(region) : mode.label)", systemImage: mode.symbol) }
        Menu {
            Menu {
                ForEach(TransientDetector.Preset.allCases, id: \.self) { p in
                    Button { session.detectTransients(regionID: regionID, trackID: trackID, sensitivity: p.sensitivity) } label: {
                        if let s = clip?.transientSensitivity, abs(s - p.sensitivity) < 1e-6, clip?.transients != nil {
                            MenuCheckedLabel("\(p.rawValue) Sensitivity")
                        } else { Text("\(p.rawValue) Sensitivity") }
                    }
                }
            } label: { Label(clip?.transients.map { "Detect Transients (\($0.count))" } ?? "Detect Transients", systemImage: "waveform.badge.magnifyingglass") }
            Button { session.sliceAtTransients(regionID: regionID, trackID: trackID) } label: {
                Label("Slice at Transients", systemImage: "scissors")
            }
            .disabled(region?.looped == true)
            Menu {
                ForEach(Self.sliceGrids, id: \.self) { g in
                    Button(g.name) {
                        session.sliceToGrid(regionID: regionID, trackID: trackID, grid: g.beats < 0 ? session.beatsPerBar : g.beats)
                    }
                }
            } label: { Label("Slice to Grid", systemImage: "square.split.1x2") }
            .disabled(region?.looped == true)
            Menu {
                ForEach(Self.quantizeGrids, id: \.self) { g in
                    Button(g.name) { session.quantizeSlices(regionID: regionID, trackID: trackID, grid: g.beats) }
                }
            } label: { Label("Quantize Slices to Grid", systemImage: "squareshape.split.3x3") }
            Divider()
            Button { session.clearWarpMarkers(regionID: regionID, trackID: trackID) } label: {
                Label("Clear Warp Markers", systemImage: "xmark.circle")
            }
            .disabled(region?.warpMarkers.isEmpty != false)
            Button { session.clearSliceMarkers(regionID: regionID, trackID: trackID) } label: {
                Label("Clear Slice Markers", systemImage: "xmark")
            }
            .disabled(clip?.transients == nil)
        } label: { Label("Slicing", systemImage: "square.split.diagonal.2x2") }
    }

    /// "Auto (Slice)" once Auto has chosen for this clip.
    private func autoTitle(_ region: Region?) -> String {
        guard let region, let chosen = session.autoStretchChoice(for: region) else { return StretchMode.auto.label }
        return "Auto (\(chosen.label))"
    }
}
