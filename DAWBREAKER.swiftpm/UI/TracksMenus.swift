// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Context menus (what DAWBREAKER can do today)

/// A region's menu: Cut · Copy · Paste · Delete across the top; for audio, Fit to Tempo, Follow
/// Tempo, Stretch Mode and Slicing next, then the clip items (UI/AudioClipMenu.swift); Duplicate,
/// Reverse MIDI, Quantize and the region parameters for MIDI (UI/RegionParameterMenu.swift); then Loop, Split, Bounce, Name, Color, Mute, Audio Analysis ›, Cycle, Move, Trim.
/// The same menu in the Tracks area and the audio editor.
struct RegionMenu: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let region: Region
    let onRename: (Region) -> Void
    @EnvironmentObject var session: Session

    var body: some View {
        ControlGroup {
            Button { session.cutRegion(region.id, trackID: track.id) } label: { Label("Cut", systemImage: "scissors") }
            Button { session.copyRegionToClipboard(region.id, trackID: track.id) } label: { Label("Copy", systemImage: "doc.on.doc") }
            Button { session.pasteRegion(onTrack: track.id, atBeat: session.playheadBeats) } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                .disabled(session.regionClipboard == nil)
            Button(role: .destructive) {
                if session.selectedRegionIDs.count > 1, session.selectedRegionIDs.contains(region.id) { session.deleteSelectedRegions() }
                else { session.deleteRegion(region.id, trackID: track.id) }
            } label: { Label("Delete", systemImage: "trash") }
        }
        // Overlapping MIDI takes remain separate clips. When one take completely
        // covers another, this menu exposes the lower one without merging or
        // moving either. Selecting it lifts its clip above the stack so the next
        // pointer/touch drag edits THAT take alone. The user still makes groups
        // explicitly with the selection box or Shift-click.
        if region.kind == .midi {
            let takes = track.sortedRegions.filter {
                $0.kind == .midi && $0.startBeats < region.endBeats && $0.endBeats > region.startBeats
            }
            if takes.count > 1 {
                Menu {
                    ForEach(takes.indices, id: \.self) { index in
                        let candidate = takes[index]
                        Button {
                            session.selectTrackForRegion(track.id)
                            session.selectRegionForDirectHit(candidate.id)
                            session.tracksMarquee = nil
                        } label: {
                            let name = "Take \(index + 1) · \(candidate.name)"
                            if session.selectedRegionID == candidate.id {
                                MenuCheckedLabel(name)
                            } else {
                                Text(name)
                            }
                        }
                    }
                } label: {
                    Label("Select Overlapping Take", systemImage: "square.on.square")
                }
            }
        }
        // Audio: the clip items right under Cut / Copy, where a right-click on the
        // waveform lands (2026-11-05: they were buried mid-menu, below the fold).
        if region.kind == .audio {
            AudioFlexMenuItems(regionID: region.id, trackID: track.id)
            Divider()
            // Duplicate, Trim to Cycle, Reverse Audio, Transpose, Gain, Fades, Sample to Keyboard,
            // Export Clip, Add to Library (UI/AudioClipMenu.swift): every audio clip alike.
            AudioClipMenuItems(regionID: region.id, trackID: track.id)
            Divider()
        } else {
            Button { session.duplicateRegion(region.id, trackID: track.id) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
            // Reverse MIDI: the notes play back to front inside the clip, each keeping its length
            // (Model/ClipReverse.swift); this clip, or every selected MIDI clip. Again = forwards.
            Button { session.reverseMIDIClip(regionID: region.id, trackID: track.id) } label: {
                let n = session.midiMenuTargets(regionID: region.id, trackID: track.id).count
                Label(n > 1 ? "Reverse MIDI (\(n) Clips)" : "Reverse MIDI", systemImage: "arrow.uturn.backward")
            }
            // Quantize (every grid), its Q-values, Transpose / Velocity / Dynamics / Gate Time /
            // Delay: how the region plays (UI/RegionParameterMenu.swift).
            Divider()
            RegionParameterMenuItems(region: region, trackID: track.id)
            Divider()
        }
        // Loop Off really turns looping off (it used to set Loop again).
        Button { session.setRegionLooped(region.id, trackID: track.id, !region.looped) } label: {
            Label(region.looped ? "Loop Off" : "Loop", systemImage: "arrow.triangle.2.circlepath")
        }
        Button { session.splitRegion(trackID: track.id, atBeat: session.playheadBeats) } label: {
            Label("Split at Playhead", systemImage: "scissors")
        }
        .disabled(!(region.startBeats < session.playheadBeats && region.endBeats > session.playheadBeats))
        if let m = session.tracksMarquee, m.tracks.contains(track.id) {
            Button("Split at Marquee Selection") { session.isolateMarquee(m) }
        }
        Menu {
            Button { session.openBounceInPlace(regionID: region.id, trackID: track.id) } label: { Label("Bounce in Place…", systemImage: "waveform.badge.plus") }
            let joinCount = session.joinCandidates(trackID: track.id, regionID: region.id).count
            Button { session.joinRegions(trackID: track.id, regionID: region.id) } label: {
                Label(joinCount >= 2 ? "Join \(joinCount) Regions" : "Join (select two or more regions)", systemImage: "rectangle.compress.vertical")
            }
            .disabled(joinCount < 2)
        } label: { Label("Bounce and Join", systemImage: "square.stack.3d.down.right") }
        // Rename sits in the menu itself (there is no Text tool): right-click / two-finger tap
        // a MIDI or audio clip › Rename….
        Button { onRename(region) } label: { Label("Rename…", systemImage: "character.cursor.ibeam") }
        Menu {
            Menu("Color") {
                if AppSettings.shared.regionColor == .asTrackColor {
                    // Regions show their track's colour (Settings › App › View): colour the track.
                    ForEach(TrackColor.allCases, id: \.self) { c in
                        Button(c.rawValue.capitalized) { session.setColor(track.id, c) }
                    }
                } else {
                    Button("Track Color") { session.setRegionColor(region.id, trackID: track.id, nil) }
                    ForEach(TrackColor.allCases, id: \.self) { c in
                        Button(c.rawValue.capitalized) { session.setRegionColor(region.id, trackID: track.id, c) }
                    }
                }
            }
        } label: { Label("Color", systemImage: "paintpalette") }
        if region.kind == .midi && !region.controls.isEmpty {
            // Recorded pedal / wheels / bend (Model/MidiControls.swift).
            Menu {
                ForEach(MidiControls.summary(region.controls), id: \.controller) { s in
                    Button(role: .destructive) { session.deleteControllerData(region.id, trackID: track.id, controller: s.controller) } label: {
                        Label("Delete \(MidiControl.name(s.controller)) (\(s.count))", systemImage: "trash")
                    }
                }
                Divider()
                Button(role: .destructive) { session.deleteControllerData(region.id, trackID: track.id, controller: nil) } label: {
                    Label("Delete All Controller Data", systemImage: "trash")
                }
            } label: { Label("Controller Data (\(region.controls.count))", systemImage: "slider.horizontal.3") }
        }
        if region.isAnyTakeFolder {
            // Take folders (cycle recordings and Flashback Captures): choose the take that plays.
            Menu {
                TakeFolderMenuItems(region: region, trackID: track.id)
            } label: { Label("Take Folder (\(region.activeTake + 1) of \(region.takeCount))", systemImage: "square.stack") }
        }
        Button { session.setRegionMuted(region.id, trackID: track.id, !region.muted) } label: {
            // Several clips picked: the whole selection, audio and MIDI, on every track.
            let noun = session.groupSelection(containing: region.id) == nil ? "Region" : "Regions"
            Label((region.muted ? "Unmute " : "Mute ") + noun, systemImage: region.muted ? "speaker.wave.2" : "speaker.slash")
        }
        if region.kind == .audio {
            Menu {
                AudioDetectionMenuItems(regionID: region.id, trackID: track.id)
            } label: { Label("Audio Analysis", systemImage: "waveform.badge.magnifyingglass") }
        }
        Divider()
        Menu("Cycle") {
            Button("Set Cycle to Region") { session.setCycle(toRegion: region.id, trackID: track.id) }
        }
        Menu("Move") {
            Button("Spot Position…") { session.clipPlacementRequest = .init(field: .spot, track: track.id, region: region.id) }
            let ordered = track.sortedRegions
            if let index = ordered.firstIndex(where: { $0.id == region.id }) {
                if index > 0, ordered[index - 1].endBeats <= region.startBeats {
                    Button("Shuffle Earlier") { session.shuffleClip(region.id, on: track.id, later: false) }
                }
                if index + 1 < ordered.count, region.endBeats <= ordered[index + 1].startBeats {
                    Button("Shuffle Later") { session.shuffleClip(region.id, on: track.id, later: true) }
                }
            }
            Button("To Playhead") { session.moveRegion(region.id, trackID: track.id, toBeat: session.playheadBeats, commit: true) }
            Button("Nudge Left 1 Bar") { session.nudgeRegion(region.id, trackID: track.id, bars: -1) }
            Button("Nudge Right 1 Bar") { session.nudgeRegion(region.id, trackID: track.id, bars: 1) }
        }
        Menu("Trim") {
            if region.kind == .audio, !region.looped, session.audioContentBeats(region) != nil {
                Button("Slip Content…") { session.clipPlacementRequest = .init(field: .slip, track: track.id, region: region.id) }
            }
            Button("Start to Playhead") { session.trimRegion(region.id, trackID: track.id, leftEdgeTo: session.playheadBeats, commit: true) }
            Button("End to Playhead") { session.trimRegion(region.id, trackID: track.id, rightEdgeTo: session.playheadBeats, commit: true) }
        }
    }
}

/// A track's menu (long-press / right-click its header): new tracks, Duplicate, Delete,
/// Rename / Color / Icon, Configure Track Header, Freeze.
struct TrackMenu: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    @EnvironmentObject var session: Session

    /// The track menu (the screenshot, 2026-11-04). With several tracks
    /// selected every item acts on all of them (Model/TrackSelection.swift).
    var body: some View {
        let ids = session.menuTracks(for: track.id)
        let many = ids.count > 1
        Text(many ? "\(ids.count) Tracks" : track.name)
        // One track in view (a dock fills the screen): pick which track the row shows.
        if session.showsSingleTrack {
            Menu { SelectTrackMenuItems() } label: { Label("Select Track", systemImage: "list.number") }
        }
        // Rename sits in the menu itself: right-click / two-finger tap a track header › Rename….
        Button { session.renameTrackRequest = track.id } label: {
            Label(many ? "Name \(ids.count) Tracks…" : "Rename…", systemImage: "character.cursor.ibeam")
        }
        Menu {
            Menu("Color") {
                ForEach(TrackColor.allCases, id: \.self) { c in
                    Button(c.rawValue.capitalized) { session.setTracksColor(ids, c) }
                }
            }
            Menu("Icon") {
                Button("Default") { session.setTracksIcon(ids, nil) }
                ForEach(Session.trackIcons, id: \.self) { name in
                    Button { session.setTracksIcon(ids, name) } label: { Label(name, systemImage: name) }
                }
            }
        } label: { Label("Color and Icon", systemImage: "paintpalette") }
        // Solo Safe: the picked tracks keep sounding while others are soloed (S shows a slash).
        let safe = ids.allSatisfy { session.project.track($0)?.soloSafe == true }
        Button { session.setSoloSafe(ids, !safe) } label: {
            Label(safe ? "Solo Safe Off" : "Solo Safe", systemImage: safe ? "checkmark.shield.fill" : "shield")
        }
        Button { session.exclusiveSolo(track.id) } label: {
            Label(session.isExclusivelySoloed(track.id) ? "Unsolo \(track.name)" : "Exclusive Solo \(track.name)",
                  systemImage: "speaker.wave.2.fill")
        }
        // Modulation: the focused track's modulators (Shift-M).
        if let first = ids.first, session.project.track(first) != nil {
            Button { session.openModulationWindow(for: first) } label: { Label("Modulation…", systemImage: "waveform.path") }
        }
        Button { session.duplicateTracks(ids, withContent: false) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
        Button { session.duplicateTracks(ids, withContent: true) } label: { Label("Duplicate with Content", systemImage: "square.on.square") }
        Divider()
        Button { session.createTrackStack(.summing, from: ids) } label: { Label("Create Summing Stack", systemImage: "sum") }
        Button { session.createTrackStack(.folder, from: ids) } label: { Label("Create Folder Stack", systemImage: "folder") }
        // Every audio region's sound on the picked tracks → a sequencer stack (Model/Session+BeatSequencer.swift).
        if ids.contains(where: { id in session.project.track(id).map { $0.kind == .audio && $0.regions.contains { $0.kind == .audio } } == true }) {
            Button { session.createSequencerStack(fromTracks: ids) } label: { Label("Create Sequencer Stack", systemImage: "square.grid.4x3.fill") }
        }
        if !many && track.isStackMain {
            Button { Motion.run(.folder) { session.toggleStackCollapsed(track.id) } } label: {
                Label(track.stackCollapsed ? "Expand Stack" : "Collapse Stack", systemImage: track.stackCollapsed ? "chevron.down" : "chevron.right")
            }
            Button { session.flattenStack(track.id) } label: { Label("Flatten Stack", systemImage: "square.stack.3d.down.right") }
        }
        Divider()
        Button { session.showPatches(for: track.id) } label: { Label("Show Patches", systemImage: "square.grid.2x2") }
        Button { session.savePatchTracksRequest = ids } label: { Label("Save Patch", systemImage: "square.and.arrow.down") }
            .disabled(!ids.contains { session.project.track($0).map { $0.canHostPlugins || $0.isStackMain } == true })
        Divider()
        // DAWBREAKER's own track items (kept from the earlier menu).
        Menu { NewTrackMenuItems() } label: { Label("New Track", systemImage: "plus") }
        Menu {
            DAWMenuChecklist(watching: session) {
                ForEach(Session.HeaderButton.allCases, id: \.self) { b in
                    Toggle(b.rawValue, isOn: Binding(get: { session.headerButtons.contains(b) }, set: { _ in session.toggleHeaderButton(b) }))
                }
            }
        } label: { Label("Configure Track Header", systemImage: "switch.2") }
        // Track On / Off acts on every selected track (Model/TrackPower.swift › TrackPowerPlan).
        Button { session.toggleTrackPower(track.id) } label: {
            Label((track.trackOff ? "Turn Track On" : "Turn Track Off") + (many ? " (Selected Tracks)" : ""), systemImage: "power")
        }
        // Freeze / Unfreeze acts on every selected track (Model/TrackFreeze.swift › FreezePlan).
        if track.kind == .audio || track.kind == .midi {
            Button { session.toggleFreeze(track.id) } label: {
                Label((track.frozenClipID != nil ? "Unfreeze" : "Freeze") + (many ? " Selected Tracks" : ""), systemImage: "snowflake")
            }
        }
        if track.kind == .audio || track.kind == .midi {
            Button {
                session.commitTracksToAudio(ids)
            } label: {
                Label("Commit to Editable Audio" + (many ? " (Selected Tracks)" : ""), systemImage: "waveform")
            }
        }
        Divider()
        Button(role: .destructive) { session.deleteTracks(ids) } label: { Label("Delete", systemImage: "trash") }
        Button(role: .destructive) { session.deleteUnusedTracks() } label: { Label("Delete Unused Tracks", systemImage: "trash.slash") }
    }
}

/// Empty space in the arrangement: Create Track, Paste, Insert Silence, Delete Section.
struct ArrangementMenu: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let trackID: UUID?
    @EnvironmentObject var session: Session

    /// The bar that was right-clicked (pointer), else the playhead (a touch long-press).
    private var beat: Double { session.arrangeMenuBeat ?? session.playheadBeats }
    private var onAudioTrack: Bool { trackID.flatMap { session.project.track($0) }?.kind == .audio }

    var body: some View {
        // The empty-area menu: create regions, select.
        Group {
            // On an audio track the region goes on a new Software Instrument track right below.
            Button { session.createMidiRegion(trackID: trackID, atBeat: beat) } label: {
                Label(onAudioTrack ? "Create MIDI Region (new track below)" : "Create MIDI Region", systemImage: "pianokeys")
            }
            Menu {
                ForEach(Session.SessionPlayerStyle.allCases, id: \.self) { style in
                    Button(style.rawValue) { session.createSessionPlayerRegion(trackID: trackID, atBeat: beat, style: style) }
                }
            } label: { Label("Create Session Player Region", systemImage: "person.wave.2") }
            Divider()
            Button { session.selectAllRegions(insideCycle: false) } label: { Label("Select All", systemImage: "checkmark.rectangle.stack") }
            Button { session.selectAllRegions(insideCycle: true) } label: { Label("Select All Inside Cycle", systemImage: "repeat") }
        }
        Group {
            Divider()
            Menu { NewTrackMenuItems() } label: { Label("Create Track", systemImage: "plus") }
            Button { session.pasteRegion(onTrack: trackID, atBeat: session.playheadBeats) } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                .disabled(session.regionClipboard == nil)
            Divider()
            let section = session.editSection
            Button { session.insertSilence() } label: { Label("Insert Silence", systemImage: "arrow.right.to.line") }
                .disabled(section == nil)
            Button(role: .destructive) { session.deleteSection() } label: { Label("Delete Section", systemImage: "arrow.left.to.line") }
                .disabled(section == nil)
            if section == nil {
                Text("Select a section with the Marquee, or set the Cycle")
            }
            if session.tracksMarquee != nil {
                Divider()
                Button("Clear Marquee Selection") { session.tracksMarquee = nil }
            }
        }
    }
}

/// A take folder's commands (audio or MIDI): every take (the one that plays checked), Next /
/// Previous, Delete Active Take, Flatten, and for MIDI Unpack. Region menu and piano roll menu.
/// The kinds of track a menu can add (the track menu and the arrangement's empty area).
struct NewTrackMenuItems: View {
    @EnvironmentObject var session: Session
    var body: some View {
        Button { session.addTrack(kind: .audio) } label: { Text("Audio Track"); Text(session.newAudioTrackSubtitle) }
        Button("Software Instrument") { session.addSoftwareInstrumentTrack() }
        Button("Step Sequencer") { session.createDrumSequencer() }
        Button("Aux") { session.addSendBus() }
    }
}

struct TakeFolderMenuItems: View {
    let region: Region
    let trackID: UUID
    @EnvironmentObject var session: Session

    var body: some View {
        ForEach(Array(region.takeNames.enumerated()), id: \.offset) { i, name in
            Button { session.chooseTake(i, regionID: region.id, trackID: trackID) } label: {
                if i == region.activeTake { MenuCheckedLabel(name) } else { Text(name) }
            }
        }
        Divider()
        Button("Next Take") { session.stepTake(regionID: region.id, trackID: trackID, by: 1) }
        Button("Previous Take") { session.stepTake(regionID: region.id, trackID: trackID, by: -1) }
        Divider()
        Button(role: .destructive) { session.deleteActiveTake(regionID: region.id, trackID: trackID) } label: { Text("Delete Active Take") }
        Button("Flatten") { session.flattenTakeFolder(regionID: region.id, trackID: trackID) }
        if region.kind == .audio && region.isTakeFolder {
            Button("Comp Takes…") { session.openCompTakes(regionID: region.id, trackID: trackID) }
        }
        if region.isMIDITakeFolder {
            Button("Unpack to Regions") { session.unpackMIDITakes(regionID: region.id, trackID: trackID) }
        }
    }
}
