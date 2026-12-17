// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The audio clip menu's own items
//
// In the region menu (UI/TracksMenus.swift › RegionMenu) of every audio clip, in the Tracks area
// and the audio editor, under Fit to Tempo / Follow Tempo / Stretch Mode / Slicing:
//
//   Duplicate · Trim to Cycle · Reverse Audio · Transpose › · Gain › · Strip Silence… · Fade In › · Fade Out ›
//   Create Sequencer Stack · Sample to Keyboard · Export Clip… · Add to Library
//   Sample File › (a referenced clip only: where it lives, Relink…, Find Offline Sounds in
//   Folder…, Copy into Project; titled OFFLINE when its file can't be reached)
//
// Recorded, imported from Files or dragged in from the Library: all the same clip, all the same
// items (a referenced one adds its Sample File menu). With several clips selected they act on every selected audio clip (the title says how
// many). The work: Model/Session+AudioClipMenu.swift.

struct AudioClipMenuItems: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let regionID: UUID
    let trackID: UUID
    @EnvironmentObject var session: Session

    var body: some View {
        let region = session.project.track(trackID)?.region(regionID)
        let title: (String) -> String = { session.audioMenuTitle($0, regionID: regionID, trackID: trackID) }
        Button { session.duplicateRegion(regionID, trackID: trackID) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
        Button { session.trimToCycle(regionID: regionID, trackID: trackID) } label: {
            Label(title("Trim to Cycle"), systemImage: "arrow.right.and.line.vertical.and.arrow.left")
        }
        // Reverse Audio: only this clip (or the selected clips) plays backwards; ticked while it
        // does, and choosing it again plays it forwards.
        Button { session.reverseClip(regionID: regionID, trackID: trackID) } label: {
            if region.flatMap({ session.audioClip(for: $0) })?.reversedFrom != nil { MenuCheckedLabel(title("Reverse Audio")) }
            else { Label(title("Reverse Audio"), systemImage: "arrow.uturn.backward") }
        }
        Menu {
            Button("Reset to 0") { session.setAudioRegionTranspose(regionID: regionID, trackID: trackID, semitones: 0) }
            Divider()
            ForEach(AudioClipEdits.transposeSteps, id: \.self) { st in
                Button(AudioClipEdits.transposeLabel(st)) { session.setAudioRegionTranspose(regionID: regionID, trackID: trackID, semitones: st) }
            }
        } label: { Label(title("Transpose"), systemImage: "arrow.up.arrow.down") }
        Menu {
            ForEach(AudioClipEdits.gainSteps, id: \.self) { step in
                Button(String(format: "%+.0f dB", step)) { session.changeClipGain(regionID: regionID, trackID: trackID, by: step) }
            }
            Divider()
            // Normalize Audio: the clip's gain so its loudest peak reaches 0 dBFS.
            Button { session.normalizeAudio(regionID: regionID, trackID: trackID) } label: { Label("Normalize Audio", systemImage: "speaker.wave.3") }
            Button { session.changeClipGain(regionID: regionID, trackID: trackID, by: nil) } label: { Label("Reset Gain (0 dB)", systemImage: "arrow.counterclockwise") }
        } label: { Label(title(String(format: "Gain (%+.1f dB)", region?.gainDecibels ?? 0)), systemImage: "speaker.wave.2") }
        // Spectral Edit…: the clip as a picture of its frequencies; a box drawn on it is cut, turned
        // down or up, or kept alone (Editors/SpectralEditorView.swift). This clip only.
        Button { session.openSpectralEditor(regionID: regionID, trackID: trackID) } label: {
            Label("Spectral Edit…", systemImage: "waveform.path.ecg.rectangle")
        }
        // Strip Silence… (Ctrl-X): the quiet parts cut out, previewed first (UI/StripSilenceWindow.swift).
        Button { session.openStripSilence(regionID: regionID, trackID: trackID) } label: {
            Label(title("Strip Silence…"), systemImage: "waveform.badge.minus")
        }
        Button { session.captureAudioGroove(regionID: regionID, trackID: trackID) } label: {
            Label("Extract Groove to Pool", systemImage: "waveform.path")
        }
        .disabled(session.project.groovePool.count >= GrooveTemplate.maximumCount)
        fadeMenu(title("Fade In"), current: region?.fadeInBeats, icon: "chart.line.uptrend.xyaxis") {
            session.setClipFade(regionID: regionID, trackID: trackID, fadeIn: $0)
        }
        fadeMenu(title("Fade Out"), current: region?.fadeOutBeats, icon: "chart.line.downtrend.xyaxis") {
            session.setClipFade(regionID: regionID, trackID: trackID, fadeOut: $0)
        }
        Divider()
        // The sound as an instrument: a sequencer stack (each picked sound on its own track,
        // Step Sequencer) or Sample to Keyboard (Model/Session+BeatSequencer.swift).
        let picked = session.selectedRegionIDs.contains(regionID) && session.selectedRegionIDs.count > 1
        Button { session.createSequencerStack(fromRegion: regionID) } label: {
            Label(picked ? "Create Sequencer Stack (\(session.audioSounds(ofRegions: Array(session.selectedRegionIDs)).count) Sounds)" : "Create Sequencer Stack",
                  systemImage: "square.grid.4x3.fill")
        }
        Button { session.sampleToKeyboard(regionID: regionID) } label: { Label("Sample to Keyboard (Q-Sampler)", systemImage: "pianokeys") }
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
