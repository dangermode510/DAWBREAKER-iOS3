// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The audio clip menu
//
// The region menu (UI/TracksMenus.swift › RegionMenu) of every audio clip, in the Tracks area and
// the audio editor, drawn in sections that fold (tap the header) and move (hold the header, then
// drag; UI/DAWMenuSections.swift). Open at first, the items used most:
//
//   Clip      Rename… · Color › · Copy · Paste · Delete · Take Folder › (a take folder)
//   Position  Set Cycle to Region · Move › · Trim › (Trim to Cycle inside)
//   Tempo     Tempo Sync from Project · Tempo Sync from Audio · Stretch Mode › · Slicing ›
//   Audio     Reverse Audio · Audio Analysis ›
//
// Folded at first:
//
//   Edit                 Cut · Duplicate · Split at Playhead · Loop · Mute · Bounce and Join › ·
//                        Spectral Edit…
//   Gain and Pitch       Transpose › · Gain › · Fade In › · Fade Out › · Strip Silence…
//   Sampler and Export   Extract Groove to Pool · Create Sequencer Stack · Sample to Keyboard ·
//                        Export Clip… · Add to Library · Sample File › (a referenced clip only)
//
// Recorded, imported from Files or dragged in from the Library: all the same clip, all the same
// items. With several clips selected they act on every selected audio clip. The work:
// Model/Session+AudioClipMenu.swift. Spectral Edit… opens from the audio editor's Functions menu too.

struct AudioClipMenuItems: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let region: Region
    let onRename: (Region) -> Void
    @EnvironmentObject var session: Session

    private var regionID: UUID { region.id }
    private var trackID: UUID { track.id }
    /// The clip as it is now (the menu stays open across edits: fades and Reverse tick live).
    private var live: Region { session.project.track(trackID)?.region(regionID) ?? region }

    var body: some View {
        DAWMenuSections(menu: "audioClip", sections: [
            DAWMenuSection("clip", "Clip") {
                Button { onRename(region) } label: { Label("Rename…", systemImage: "character.cursor.ibeam") }
                RegionColorMenu(track: track, region: region)
                RegionCopyItem(track: track, region: region)
                RegionPasteItem(track: track)
                RegionDeleteItem(track: track, region: region)
                RegionTakeFolderMenu(track: track, region: region)
            },
            DAWMenuSection("position", "Position") {
                RegionCycleItem(track: track, region: region)
                RegionMoveMenu(track: track, region: region)
                RegionTrimMenu(track: track, region: region)
            },
            DAWMenuSection("tempo", "Tempo") {
                AudioFlexMenuItems(regionID: regionID, trackID: trackID)
            },
            DAWMenuSection("audio", "Audio") {
                // Reverse Audio: only this clip (or the selected clips) plays backwards; ticked while it
                // does, and choosing it again plays it forwards.
                Button { session.reverseClip(regionID: regionID, trackID: trackID) } label: {
                    if session.audioClip(for: live)?.reversedFrom != nil { MenuCheckedLabel("Reverse Audio") }
                    else { Label("Reverse Audio", systemImage: "arrow.uturn.backward") }
                }
                Menu {
                    AudioDetectionMenuItems(regionID: regionID, trackID: trackID)
                } label: { Label("Audio Analysis", systemImage: "waveform") }
            },
            DAWMenuSection("edit", "Edit", folded: true) {
                RegionCutItem(track: track, region: region)
                RegionDuplicateItem(track: track, region: region)
                RegionSplitItems(track: track, region: region)
                RegionLoopItem(track: track, region: region)
                RegionMuteItem(track: track, region: region)
                RegionBounceJoinMenu(track: track, region: region)
                // Spectral Edit…: the clip as a picture of its frequencies; a box drawn on it is cut,
                // turned down or up, or kept alone (Editors/SpectralEditorView.swift). This clip only.
                Button { session.openSpectralEditor(regionID: regionID, trackID: trackID) } label: {
                    Label("Spectral Edit…", systemImage: "waveform.path.ecg")
                }
            },
            DAWMenuSection("gainPitch", "Gain and Pitch", folded: true) { gainAndPitch },
            DAWMenuSection("sampler", "Sampler and Export", folded: true) { samplerAndExport },
        ])
    }

    @ViewBuilder private var gainAndPitch: some View {
        Menu {
            Button("Reset to 0") { session.setAudioRegionTranspose(regionID: regionID, trackID: trackID, semitones: 0) }
            Divider()
            ForEach(AudioClipEdits.transposeSteps, id: \.self) { st in
                Button(AudioClipEdits.transposeLabel(st)) { session.setAudioRegionTranspose(regionID: regionID, trackID: trackID, semitones: st) }
            }
        } label: { Label("Transpose", systemImage: "arrow.up.arrow.down") }
        Menu {
            ForEach(AudioClipEdits.gainSteps, id: \.self) { step in
                Button(String(format: "%+.0f dB", step)) { session.changeClipGain(regionID: regionID, trackID: trackID, by: step) }
            }
            Divider()
            // Normalize Audio: the clip's gain so its loudest peak reaches 0 dBFS.
            Button { session.normalizeAudio(regionID: regionID, trackID: trackID) } label: { Label("Normalize Audio", systemImage: "speaker.wave.3") }
            Button { session.changeClipGain(regionID: regionID, trackID: trackID, by: nil) } label: { Label("Reset Gain", systemImage: "arrow.counterclockwise") }
        } label: { Label("Gain", systemImage: "speaker.wave.2") }
        fadeMenu("Fade In", current: live.fadeInBeats, icon: "chart.line.uptrend.xyaxis") {
            session.setClipFade(regionID: regionID, trackID: trackID, fadeIn: $0)
        }
        fadeMenu("Fade Out", current: live.fadeOutBeats, icon: "chart.line.downtrend.xyaxis") {
            session.setClipFade(regionID: regionID, trackID: trackID, fadeOut: $0)
        }
        // Strip Silence… (Ctrl-X): the quiet parts cut out, previewed first (UI/StripSilenceWindow.swift).
        Button { session.openStripSilence(regionID: regionID, trackID: trackID) } label: {
            Label("Strip Silence…", systemImage: "waveform.path")
        }
    }

    @ViewBuilder private var samplerAndExport: some View {
        Button { session.captureAudioGroove(regionID: regionID, trackID: trackID) } label: {
            Label("Extract Groove to Pool", systemImage: "metronome")
        }
        .disabled(session.project.groovePool.count >= GrooveTemplate.maximumCount)
        // The sound as an instrument: a sequencer stack (each picked sound on its own track,
        // Step Sequencer) or Sample to Keyboard (Model/Session+BeatSequencer.swift).
        Button { session.createSequencerStack(fromRegion: regionID) } label: {
            Label("Create Sequencer Stack", systemImage: "square.grid.3x3")
        }
        Button { session.sampleToKeyboard(regionID: regionID) } label: { Label("Sample to Keyboard", systemImage: "pianokeys") }
        Button { session.exportClip(regionID: regionID, trackID: trackID) } label: { Label("Export Clip…", systemImage: "square.and.arrow.up") }
        Button { session.addClipToLibrary(regionID: regionID, trackID: trackID) } label: { Label("Add to Library", systemImage: "books.vertical") }
        // A clip played from where it lives: where, Relink…, Copy into Project (UI/ClipRelinkPicker.swift).
        SampleFileMenuItems(regionID: regionID, trackID: trackID)
    }

    @ViewBuilder private func fadeMenu(_ name: String, current: Double?, icon: String, set: @escaping (Double) -> Void) -> some View {
        Menu {
            ForEach(AudioClipEdits.fadeChoices, id: \.self) { c in
                let beats = AudioClipEdits.fadeBeats(c, beatsPerBar: session.beatsPerBar)
                Button { set(beats) } label: {
                    if let current, abs(current - beats) < 1e-6 { MenuCheckedLabel(c.name) } else { Text(c.name) }
                }
            }
        } label: { Label(name, systemImage: icon) }
    }
}
