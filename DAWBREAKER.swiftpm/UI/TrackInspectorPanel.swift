import SwiftUI

/// The Inspector (I): the left-panel track inspector, General and More sections. Every row
/// edits the project; the playback rows (Delay, Transpose, Velocity, limits, No Transpose,
/// No Reset) shape how a MIDI track's notes play (Model/TrackPlayback.swift).
struct TrackInspectorPanel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var generalOpen = true
    @State private var moreOpen = false
    @State private var inputAnalysisOpen = true
    @State private var nameDraft = ""
    @State private var editingName = false
    @State private var regionGeneralOpen = true
    @State private var regionQuantizeOpen = true
    @State private var regionDetailsOpen = false
    @State private var inspectorGainOrigins: [UUID: (track: UUID, decibels: Double)]? = nil
    @State private var pinnedRegionID: UUID? = nil
    @State private var pinnedTrackID: UUID? = nil

    /// A pinned Inspector follows its original target rather than subsequent selections.
    private var inspectedRegionTarget: (track: Track, region: Region)? {
        if let id = pinnedRegionID {
            for track in session.project.tracks {
                if let region = track.region(id) { return (track, region) }
            }
            return nil
        }
        return session.inspectedRegion
    }

    private var inspectedTrackTarget: Track? {
        if let id = pinnedTrackID { return session.project.track(id) }
        return session.selectedChannelID.flatMap { session.project.track($0) }
    }

    private var inspectorPinned: Bool { pinnedRegionID != nil || pinnedTrackID != nil }

    private func toggleInspectorPin() {
        if inspectorPinned {
            pinnedRegionID = nil
            pinnedTrackID = nil
        } else if session.inspectorPage == .region, let target = session.inspectedRegion {
            pinnedRegionID = target.region.id
        } else if let track = inspectedTrackTarget {
            pinnedTrackID = track.id
        }
    }

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        VStack(spacing: 0) {
            header
            if session.inspectorPage == .region {
                regionPage
            } else if let track = inspectedTrackTarget {
                let id = track.id
                ScrollView {
                    VStack(spacing: 0) {
                        section("General", open: $generalOpen) { general(track) }
                        section("More", open: $moreOpen) { more(track) }
                        if track.kind == .audio {
                            section("Input Pitch and Tempo", open: $inputAnalysisOpen) {
                                InputAnalysisReadout(analyzer: session.liveAnalyzer)
                            }
                        }
                        section("Channel strip (fader)", open: $session.inspectorFaderOpen) {
                            TrackInspectorView(channelID: id)
                        }
                    }
                    .padding(.horizontal, LibraryLook.inset).padding(.top, 6)
                    .padding(.bottom, 12)
                    .stillWhileKnobsTurn()
                }
            } else {
                Text("Select a track.").font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background {
            if paletteWatch.spatial { MenuGlass(blursBackdrop: false) }
            else { Hardware.arrangementChrome }
        }
    }

    private var header: some View {
        // Several tracks selected: the Inspector edits only the focused one (the first picked).
        let focused = inspectedTrackTarget?.name ?? "—"
        let many = session.selectedTrackIDs.count
        let name = many > 1 ? "\(focused) · focused of \(many) selected" : focused
        return HStack(spacing: 10) {
            Button { session.inspectorOpen = false } label: {
                Image(systemName: "arrow.up.left").font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                // The title picks the page: Track (the focused track) or Region (the picked region).
                Menu {
                    ForEach(InspectorPage.allCases, id: \.self) { page in
                        Button { session.inspectorPage = page } label: {
                            MenuCheckedRowLabel(checked: session.inspectorPage == page) { Text(page.rawValue) }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(session.inspectorPage.rawValue).font(.system(size: 22, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Inspector page: \(session.inspectorPage.rawValue)")
                Text(session.inspectorPage == .region ? (inspectedRegionTarget.map { $0.region.name.isEmpty ? $0.track.name : $0.region.name } ?? "No region picked") : name)
                    .font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            }
            Spacer()
            HelpButton(window: "Inspector")
            Button(action: toggleInspectorPin) {
                Image(systemName: inspectorPinned ? "pin.fill" : "pin")
                    .font(.system(size: 14))
                    .foregroundStyle(inspectorPinned ? paletteWatch.accent : Hardware.textSecondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!inspectorPinned && (session.inspectorPage == .region ? session.inspectedRegion == nil : inspectedTrackTarget == nil))
            .accessibilityLabel(inspectorPinned ? "Unpin Inspector" : "Pin Inspector")
        }
        .padding(.horizontal, 14).frame(height: 58)
    }

    // MARK: Region page (Model/RegionQuantize.swift, Model/Session+RegionParams.swift)

    /// The picked region: General (Name, Mute, Loop, and for MIDI Transpose, Velocity,
    /// Dynamics, Gate Time, Delay; for audio Gain), Quantize (MIDI: the grid and every Q-value),
    /// Details (write into the notes, reset). With several regions selected the rows act on all.
    @ViewBuilder private var regionPage: some View {
        if let picked = inspectedRegionTarget {
            let track = picked.track, region = picked.region
            ScrollView {
                VStack(spacing: 0) {
                    section("General", open: $regionGeneralOpen) { regionGeneral(track, region) }
                    if region.kind == .midi {
                        section("Quantize", open: $regionQuantizeOpen) { regionQuantize(track, region) }
                        section("Details", open: $regionDetailsOpen) { regionDetails(track, region) }
                    } else {
                        section("Quantize", open: $regionQuantizeOpen) {
                            row("Q-Strength") {
                                InspectorValueKey(value: region.audioQuantizeStrength, range: 0...100,
                                                  defaultValue: 100, text: { "\($0)%" },
                                                  set: { v, live in
                                                      if !live {
                                                          session.setAudioQuantizeSettings(regionID: region.id, trackID: track.id, strength: v)
                                                      }
                                                  }, minWidth: 80)
                            }
                            row("Q-Swing") {
                                InspectorValueKey(value: region.audioQuantizeSwing, range: 50...75,
                                                  defaultValue: 50, text: { "\($0)%" },
                                                  set: { v, live in
                                                      if !live {
                                                          session.setAudioQuantizeSettings(regionID: region.id, trackID: track.id, swing: v)
                                                      }
                                                  }, minWidth: 80)
                            }
                            row("Quantize Slices") {
                                Menu {
                                    Button("1/4 Note") { session.quantizeSlices(regionID: region.id, trackID: track.id, grid: 1) }
                                    Button("1/8 Note") { session.quantizeSlices(regionID: region.id, trackID: track.id, grid: 0.5) }
                                    Button("1/8 Triplet") { session.quantizeSlices(regionID: region.id, trackID: track.id, grid: 1.0 / 3.0) }
                                    Button("1/16 Note") { session.quantizeSlices(regionID: region.id, trackID: track.id, grid: 0.25) }
                                    Button("1/16 Triplet") { session.quantizeSlices(regionID: region.id, trackID: track.id, grid: 1.0 / 6.0) }
                                    Button("1/32 Note") { session.quantizeSlices(regionID: region.id, trackID: track.id, grid: 0.125) }
                                    Button("1/64 Note") { session.quantizeSlices(regionID: region.id, trackID: track.id, grid: 0.0625) }
                                } label: { pickerKey(audioQuantizeDivisionLabel(region.audioQuantizeGrid), lit: !region.warpMarkers.isEmpty) }
                            }
                            row("Reset Quantize") {
                                actionKey("Reset", enabled: !region.warpMarkers.isEmpty ||
                                          region.audioQuantizeStrength != 100 ||
                                          region.audioQuantizeSwing != 50 ||
                                          abs(region.audioQuantizeGrid - 0.25) > 0.000001) {
                                    session.resetAudioQuantization(regionID: region.id, trackID: track.id)
                                }
                            }
                        }
                        section("Audio Analysis", open: $inputAnalysisOpen) { audioAnalysis(track, region) }
                    }
                }
                .padding(.horizontal, LibraryLook.inset).padding(.top, 6)
                .padding(.bottom, 12)
                .stillWhileKnobsTurn()
            }
        } else {
            Text("Select a region.").font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// One Region page value row (an `InspectorValueKey` on a `RegionParameters` value).
    private func regionValue(_ track: Track, _ region: Region, _ label: String, _ value: Int, _ range: ClosedRange<Int>, _ neutral: Int,
                             _ text: @escaping (Int) -> String, pointsPerStep: CGFloat = 4,
                             _ set: @escaping (inout RegionParameters, Int) -> Void) -> some View {
        row(label) {
            InspectorValueKey(value: value, range: range, defaultValue: neutral, text: text,
                              set: { v, live in session.setRegionParams(region.id, trackID: track.id, label, live: live) { set(&$0, v) } },
                              pointsPerStep: pointsPerStep, minWidth: 80)
        }
    }

    @ViewBuilder
    private func regionGeneral(_ track: Track, _ region: Region) -> some View {
        row("Name") { value(region.name.isEmpty ? "—" : region.name) }
        row("Mute") { checkKey(region.muted) { session.setRegionMuted(region.id, trackID: track.id, !region.muted) } }
        row("Loop") { checkKey(region.looped) { session.setRegionLooped(region.id, trackID: track.id, !region.looped) } }
        if region.kind == .midi {
            let p = region.params
            regionValue(track, region, "Transpose", p.transpose, RegionParameters.transposeRange, 0, RegionParameters.signed) { $0.transpose = $1 }
            regionValue(track, region, "Velocity", p.velocity, RegionParameters.velocityRange, 0, RegionParameters.signed) { $0.velocity = $1 }
            regionValue(track, region, "Dynamics", p.dynamics, RegionParameters.dynamicsRange, 100, RegionParameters.percent, pointsPerStep: 2) { $0.dynamics = $1 }
            regionValue(track, region, "Gate Time", p.gateTime, RegionParameters.gateTimeRange, 100, RegionParameters.percent, pointsPerStep: 2) { $0.gateTime = $1 }
            regionValue(track, region, "Delay", p.delayTicks, RegionParameters.delayRange, 0, { RegionParameters.ticks($0) + " ticks" }, pointsPerStep: 1) { $0.delayTicks = $1 }
        } else {
            // Match the clip gain tool's 0.1 dB precision. InspectorValueKey uses Int,
            // so represent tenths of a decibel and convert only at the model boundary.
            // Live updates share the clip tool's per-region origin and commit one undo step.
            row("Clip Gain") {
                let now = Int((region.gainDecibels * 10).rounded())
                InspectorValueKey(value: now,
                                  range: Int(ClipGain.range.lowerBound * 10)...Int(ClipGain.range.upperBound * 10),
                                  defaultValue: 0,
                                  text: { ClipGain.text(Double($0) / 10) },
                                  set: { v, live in
                                      let target = Double(v) / 10
                                      if live {
                                          if inspectorGainOrigins == nil {
                                              inspectorGainOrigins = session.clipGainOrigins(regionID: region.id, trackID: track.id)
                                          }
                                          guard let origins = inspectorGainOrigins,
                                                let initial = origins[region.id]?.decibels else { return }
                                          session.setClipGain(origins, delta: target - initial, anchor: region.id, commit: false)
                                      } else if let origins = inspectorGainOrigins {
                                          inspectorGainOrigins = nil
                                          guard let initial = origins[region.id]?.decibels else { return }
                                          session.setClipGain(origins, delta: target - initial, anchor: region.id, commit: true)
                                      } else {
                                          session.changeClipGain(regionID: region.id, trackID: track.id, by: target - region.gainDecibels)
                                      }
                                  }, pointsPerStep: 2, minWidth: 80)
            }
            row("Audio Delay") {
                InspectorValueKey(value: region.audioDelayMilliseconds, range: -500...500,
                                  defaultValue: 0, text: { "\($0) ms" },
                                  set: { v, live in
                                      session.setAudioRegionDelay(regionID: region.id, trackID: track.id,
                                                                  milliseconds: v, live: live)
                                  }, pointsPerStep: 1, minWidth: 80)
            }
            row("Transpose") {
                Menu {
                    Button("Reset to 0") {
                        session.setAudioRegionTranspose(regionID: region.id, trackID: track.id, semitones: 0)
                    }
                    Divider()
                    ForEach(Array(-24 ... 24).filter { $0 != 0 }, id: \.self) { semitones in
                        Button(RegionParameters.signed(semitones) + " st") {
                            session.setAudioRegionTranspose(regionID: region.id, trackID: track.id, semitones: semitones)
                        }
                    }
                } label: {
                    pickerKey((region.audioTransposeSemitones == 0 ? "0" : RegionParameters.signed(region.audioTransposeSemitones)) + " st",
                              lit: region.audioTransposeSemitones != 0)
                }
            }
            row("Reverse") {
                checkKey(session.audioClip(for: region)?.reversedFrom != nil) {
                    session.reverseClip(regionID: region.id, trackID: track.id)
                }
                .disabled(session.regionProgress(for: region) != nil)
            }
            row("Flex / Follow Tempo") {
                checkKey(region.followTempo) {
                    session.setFollowTempo(regionID: region.id, trackID: track.id, on: !region.followTempo)
                }
            }
            row("Smart Tempo") {
                Menu {
                    Button("Detect File Tempo") {
                        session.runClipAction(.tempoDetect, regionID: region.id, trackID: track.id)
                    }
                    Divider()
                    Button("Sync Audio to Project") {
                        session.fitToTempo(regionID: region.id, trackID: track.id)
                    }
                    Button("Sync Project to Audio") {
                        session.tempoSyncFromAudio(regionID: region.id, trackID: track.id)
                    }
                } label: {
                    pickerKey("Tempo Options…", lit: region.followTempo)
                }
                .disabled(session.audioClip(for: region) == nil || session.regionProgress(for: region) != nil)
            }
            row("Stretch Mode") {
                Menu {
                    ForEach(StretchMode.allCases) { mode in
                        Button(mode.label) { session.setStretchMode(regionID: region.id, trackID: track.id, mode) }
                    }
                } label: { pickerKey(region.stretchMode.label, lit: region.followTempo) }
            }
        }
    }

    @ViewBuilder
    private func audioAnalysis(_ track: Track, _ region: Region) -> some View {
        let clip = session.audioClip(for: region)
        let analysis = session.regionProgress(for: region)
        row("Detected Key") { value(clip?.detectedKey?.label ?? (analysis != nil ? "Analyzing…" : "Not detected")) }
        row("File Tempo") { value(clip?.detectedTempo.map { Session.tempoText($0) } ?? "—") }
        row("Key Detect") {
            actionKey(analysis != nil ? "Analyzing…" : (clip?.detectedKey != nil ? "Detect Again" : "Detect"),
                      enabled: clip != nil && analysis == nil) {
                session.runClipAction(.keyDetect, regionID: region.id, trackID: track.id)
            }
        }
        row("Tempo Detect") {
            actionKey("Detect", enabled: clip != nil && session.regionProgress(for: region) == nil) {
                session.runClipAction(.tempoDetect, regionID: region.id, trackID: track.id)
            }
        }
    }

    /// Read the persisted division rather than showing a generic Grid label after recall.
    private func audioQuantizeDivisionLabel(_ beats: Double) -> String {
        let divisions: [(Double, String)] = [
            (1, "1/4 Note"), (0.5, "1/8 Note"), (1.0 / 3.0, "1/8 Triplet"),
            (0.25, "1/16 Note"), (1.0 / 6.0, "1/16 Triplet"),
            (0.125, "1/32 Note"), (0.0625, "1/64 Note")
        ]
        return divisions.first { abs($0.0 - beats) < 0.000001 }?.1 ?? "Grid…"
    }

    @ViewBuilder
    private func regionQuantize(_ track: Track, _ region: Region) -> some View {
        let p = region.params
        row("Quantize") {
            Menu {
                QuantizeGridMenuItems(current: p.quantize) { session.setRegionQuantize(region.id, trackID: track.id, $0) }
            } label: { pickerKey(p.quantize.label, lit: p.quantizes) }
        }
        regionValue(track, region, "Q-Swing", p.qSwing, RegionParameters.qSwingRange, 50, RegionParameters.percent) { $0.qSwing = $1 }
        regionValue(track, region, "Q-Strength", p.qStrength, RegionParameters.qStrengthRange, 100, RegionParameters.percent) { $0.qStrength = $1 }
        regionValue(track, region, "Q-Range", p.qRange, RegionParameters.qRangeRange, 0, RegionParameters.ticks, pointsPerStep: 1) { $0.qRange = $1 }
        regionValue(track, region, "Q-Flam", p.qFlam, RegionParameters.qFlamRange, 0, RegionParameters.ticks, pointsPerStep: 1) { $0.qFlam = $1 }
        regionValue(track, region, "Q-Velocity", p.qVelocity, RegionParameters.qVelocityRange, 0, RegionParameters.signedPercent) { $0.qVelocity = $1 }
        regionValue(track, region, "Q-Length", p.qLength, RegionParameters.qLengthRange, 0, RegionParameters.percent) { $0.qLength = $1 }
        row("Q-Algorithm") {
            Menu {
                QuantizeAlgorithmMenuItems(current: p.qAlgorithm) { a in
                    session.setRegionParams(region.id, trackID: track.id, "Q-Algorithm") { $0.qAlgorithm = a }
                }
            } label: { pickerKey(p.qAlgorithm.label, lit: p.qAlgorithm != .classic) }
            .accessibilityHint(p.qAlgorithm.detail)
        }
    }

    @ViewBuilder
    private func regionDetails(_ track: Track, _ region: Region) -> some View {
        let p = region.params
        row("Write Quantize") {
            actionKey("Apply to Notes", enabled: p.quantizes) { session.applyRegionQuantize(region.id, trackID: track.id) }
        }
        row("Write All") {
            actionKey("Apply to Notes", enabled: p.quantizes || p.shapesNotes) { session.applyRegionParams(region.id, trackID: track.id) }
        }
        row("Q-Values") {
            actionKey("Reset", enabled: true) { session.setRegionParams(region.id, trackID: track.id, "Reset Quantize Details") { $0.resetQuantizeDetails() } }
        }
        row("All Parameters") {
            actionKey("Reset", enabled: !p.isNeutral) { session.resetRegionParams(region.id, trackID: track.id) }
        }
    }

    // MARK: General

    @ViewBuilder
    private func general(_ track: Track) -> some View {
        row("Name") {
            if editingName {
                TextField("Name", text: $nameDraft, onCommit: { session.rename(track.id, nameDraft); editingName = false })
                    .textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    .font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).frame(minWidth: 60, maxWidth: 150)
            } else {
                Button { nameDraft = track.name; editingName = true } label: {
                    Text(track.name).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary)
                        .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.trailing)
                }.buttonStyle(.plain)
            }
        }
        row("Color") {
            Menu {
                ForEach(TrackColor.allCases, id: \.self) { c in
                    Button(c.rawValue.capitalized) { session.setColor(track.id, c) }
                }
            } label: {
                RoundedRectangle(cornerRadius: 6).fill(track.color.color).frame(width: 110, height: 30)
            }
        }
        row("Icon") {
            Image(systemName: track.kind == .midi ? "pianokeys" : "waveform")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.black.opacity(0.85))
                .frame(width: 30, height: 26)
                .background(RoundedRectangle(cornerRadius: 5).fill(track.kind == .midi ? Hardware.capGreen : track.color.color))
        }
        row("Default Region Type") { value(track.kind == .midi ? "MIDI" : "Audio") }
        if track.kind == .audio {
            // The Input panel: device, Autoselect, Input 1-2 / 1 / 2, Input Monitoring.
            row("Input") {
                InspectorInputKey(trackID: track.id) { text in AnyView(pickerKey(text, lit: false)) }
            }
        }
        if track.kind != .audio {
            // An audio track has no MIDI rows: its Input row is above.
            row("MIDI Input") { midiInputDevice(track) }
            row("Internal MIDI In") { internalMidiIn(track) }
            row("MIDI In Channel") { midiInputChannel(track) }
            row("MIDI Out Channel") { midiOutChannel(track) }
            row("Record MIDI") { midiRecordPoint(track) }
        }
        row("Delay") {
            playbackRow(track) { pb in
                InspectorValueKey(value: Int(pb.delayMs.rounded()), range: -500...500, defaultValue: 0,
                                  text: { $0 == 0 ? "0 ms" : String(format: "%+d ms", $0) },
                                  set: { v, live in session.setTrackPlayback(track.id, "Delay", live: live) { $0.delayMs = Double(v) } },
                                  pointsPerStep: 2, minWidth: 80)
            }
        }
    }

    /// Internal MIDI In (Model/InternalMIDI.swift): Off (the keyboards) or another MIDI track,
    /// whose MIDI after its MIDI FX this track plays. Tracks that would make a loop aren't offered.
    @ViewBuilder
    private func internalMidiIn(_ track: Track) -> some View {
        if track.kind == .midi {
            let choices = InternalMIDI.choices(for: track.id, in: session.project.tracks)
            let current = track.internalMidiIn.flatMap { id in choices.first { $0.id == id } }
            Menu {
                Button { session.setInternalMidiIn(track.id, source: nil) } label: {
                    if current == nil { Label("Off", systemImage: "checkmark") } else { Text("Off") }
                }
                if !choices.isEmpty { Divider() }
                ForEach(choices) { c in
                    Button { session.setInternalMidiIn(track.id, source: c.id) } label: {
                        if current?.id == c.id { Label(c.name, systemImage: "checkmark") } else { Text(c.name) }
                    }
                }
            } label: {
                pickerKey(current?.name ?? "Off", lit: current != nil)
            }
        } else {
            value("—")
        }
    }

    /// MIDI Input (Model/MIDIInputRouting.swift): All (every keyboard, merged) or one device;
    /// the list follows devices as they are plugged in and out.
    @ViewBuilder
    private func midiInputDevice(_ track: Track) -> some View {
        if track.kind == .midi {
            MIDIInputDeviceMenu(midi: session.engine.midiInput, track: track) { text, lit in AnyView(pickerKey(text, lit: lit)) }
        } else {
            value("—")
        }
    }

    /// MIDI In Channel: All or 1–16 (the iPad's own keys always play).
    @ViewBuilder
    private func midiInputChannel(_ track: Track) -> some View {
        if track.kind == .midi {
            Menu {
                Button { session.setMidiInputChannel(track.id, channel: nil) } label: {
                    if track.midiInputChannel == nil { Label("All", systemImage: "checkmark") } else { Text("All") }
                }
                Divider()
                ForEach(1...16, id: \.self) { ch in
                    Button { session.setMidiInputChannel(track.id, channel: ch) } label: {
                        if track.midiInputChannel == ch { Label("\(ch)", systemImage: "checkmark") } else { Text("\(ch)") }
                    }
                }
            } label: {
                pickerKey(MIDIInputRouting.channelLabel(track.midiInputChannel), lit: track.midiInputChannel != nil)
            }
        } else {
            value("—")
        }
    }

    /// MIDI Out Channel: All (each message keeps its channel) or 1–16.
    @ViewBuilder
    private func midiOutChannel(_ track: Track) -> some View {
        if track.kind == .midi {
            Menu {
                Button { session.setMidiOutChannel(track.id, channel: nil) } label: {
                    if track.midiOutChannel == nil { Label("All", systemImage: "checkmark") } else { Text("All") }
                }
                Divider()
                ForEach(1...16, id: \.self) { ch in
                    Button { session.setMidiOutChannel(track.id, channel: ch) } label: {
                        if track.midiOutChannel == ch { Label("\(ch)", systemImage: "checkmark") } else { Text("\(ch)") }
                    }
                }
            } label: {
                pickerKey(InternalMIDI.channelLabel(track.midiOutChannel), lit: track.midiOutChannel != nil)
            }
        } else {
            value("—")
        }
    }

    /// Record MIDI (Record MIDI to Track Here, Model/Session+MidiRecordPoint.swift): the
    /// track records at its input, or what one of its MIDI FX puts out.
    @ViewBuilder
    private func midiRecordPoint(_ track: Track) -> some View {
        if track.kind == .midi && track.supportsInstrument {
            let point = track.midiRack.recordPoint
            Menu {
                ForEach(Array(track.midiRack.recordChoices.enumerated()), id: \.offset) { _, c in
                    Button { session.setMidiRecordPoint(channelID: track.id, after: c.id) } label: {
                        if point == c.id { Label(c.title, systemImage: "checkmark") } else { Text(c.title) }
                    }
                }
            } label: {
                pickerKey(track.midiRack.recordPointTitle, lit: point != nil)
            }
        } else {
            value("—")
        }
    }

    /// A soft raised key holding a pop-up's value (pressed in and lit when set).
    private func pickerKey(_ text: String, lit: Bool) -> some View {
        HStack(spacing: 4) {
            Text(text).font(.system(size: 15)).lineLimit(1)
                .foregroundStyle(lit ? Hardware.onAccent : Hardware.textPrimary)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9))
                .foregroundStyle(lit ? Hardware.onAccent : Hardware.textSecondary)
        }
        .padding(.horizontal, 10)
        .frame(minWidth: 64, maxWidth: 170, minHeight: 30)
        .neuKey(on: lit, fill: Hardware.panel, onFill: Hardware.accent, corner: 6, depth: 2)
        .contentShape(RoundedRectangle(cornerRadius: 6))
    }

    // MARK: More

    @ViewBuilder
    private func more(_ track: Track) -> some View {
        row("Transpose") {
            playbackRow(track) { pb in
                InspectorValueKey(value: pb.transpose, range: TrackPlayback.transposeRange, defaultValue: 0, text: TrackPlayback.signed,
                                  set: { v, live in session.setTrackPlayback(track.id, "Transpose", live: live) { $0.transpose = v } })
            }
        }
        row("Velocity") {
            playbackRow(track) { pb in
                InspectorValueKey(value: pb.velocity, range: TrackPlayback.velocityRange, defaultValue: 0, text: TrackPlayback.signed,
                                  set: { v, live in session.setTrackPlayback(track.id, "Velocity Offset", live: live) { $0.velocity = v } },
                                  pointsPerStep: 4)
            }
        }
        row("Key Limit") {
            playbackRow(track) { pb in
                InspectorRangeKeys(low: pb.keyLow, high: pb.keyHigh, range: 0...127, text: NoteName.of,
                                   setLow: { v, live in session.setTrackPlayback(track.id, "Key Limit", live: live) { $0.setKeyLimit(low: v) } },
                                   setHigh: { v, live in session.setTrackPlayback(track.id, "Key Limit", live: live) { $0.setKeyLimit(high: v) } })
            }
        }
        row("Velocity Limit") {
            playbackRow(track) { pb in
                InspectorRangeKeys(low: pb.velocityLow, high: pb.velocityHigh, range: 1...127, text: { "\($0)" },
                                   setLow: { v, live in session.setTrackPlayback(track.id, "Velocity Limit", live: live) { $0.setVelocityLimit(low: v) } },
                                   setHigh: { v, live in session.setTrackPlayback(track.id, "Velocity Limit", live: live) { $0.setVelocityLimit(high: v) } })
            }
        }
        // The Freeze Mode (Model/TrackFreeze.swift): Pre Fader or Source Only, locked while
        // frozen; the Freeze row's ❄ key freezes / unfreezes (the header key does the same).
        row("Freeze Mode") {
            if track.kind == .audio || track.kind == .midi {
                let through = track.freezeCommitPosition != nil
                Menu {
                    ForEach(FreezeMode.allCases, id: \.self) { mode in
                        Button { session.setFreezeMode(track.id, mode) } label: {
                            MenuCheckedRowLabel(checked: !through && track.freezeMode == mode) { Text(mode.rawValue) }
                        }
                    }
                    // Commit Through This Effect: rendered up to and including that Audio FX.
                    if !track.rack.quickLoaded.isEmpty || !track.rack.efxLoaded.isEmpty {
                        Divider()
                        ForEach(track.rack.processingOrder.compactMap { track.rack.slots[$0] }, id: \.instanceID) { slot in
                            Button { session.setFreezeThrough(track.id, instance: slot.instanceID) } label: {
                                MenuCheckedRowLabel(checked: track.freezeThrough == slot.instanceID && through) { Text("Through \(slot.displayName)") }
                            }
                        }
                    }
                } label: {
                    pickerKey(track.freezeModeTitle, lit: through)
                }
                .disabled(track.frozenClipID != nil)
                .accessibilityHint(track.freezeCommitPosition != nil ? "Rendered through this plug-in; the Audio FX after it stay live" : track.freezeMode.detail)
            } else {
                value("—")
            }
        }
        row("Freeze") {
            if track.kind == .audio || track.kind == .midi {
                Button { session.toggleFreeze(track.id, alone: true) } label: {
                    HStack(spacing: 6) {
                        Text("❄").font(.system(size: 14, weight: .semibold))
                        Text(track.frozenClipID != nil ? "Frozen" : "Off").font(.system(size: 15)).lineLimit(1)
                    }
                    .foregroundStyle(track.frozenClipID != nil ? Hardware.onAccent : Hardware.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 64, minHeight: 30)
                    .neuKey(on: track.frozenClipID != nil, fill: Hardware.panel, onFill: Analog.audioBlue, corner: 6, depth: 2)
                    .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .shellKeyPress()
                .disabled(session.renderJob != nil)
                .accessibilityLabel(track.frozenClipID != nil ? "Unfreeze \(track.name)" : "Freeze \(track.name)")
            } else {
                value("—")
            }
        }
        // Existing No Transpose is also the explicit opt-out for audio and AUv3 drums
        // the host cannot classify. A sampler's slice addresses still stay fixed.
        row("No Transpose") {
            if track.kind.isTrack {
                let automatic = session.project.masterPitchDrumTrack(track)
                checkKey(track.playback.noTranspose || automatic) { session.toggleMasterPitchExemption(track.id) }
                    .disabled(automatic || track.frozenClipID != nil)
                    .accessibilityHint(automatic ? "Drum source stays at its original pitch" : "Song Transpose and Master Pitch leave this track alone")
            } else {
                value("—")
            }
        }
        // No Reset: stop and locate leave the pedal, bend and pressure as the regions left them.
        row("No Reset") {
            playbackRow(track) { pb in
                checkKey(pb.noReset) { session.setTrackPlayback(track.id, "No Reset") { $0.noReset.toggle() } }
                    .accessibilityHint("Stop leaves the sustain pedal, pitch bend and pressure as they are")
            }
        }
        // Follow Chords: the regions' notes play moved to fit the Chord Track (Model/ChordFollow.swift).
        row("Follow Chords") {
            if track.kind == .midi && !session.project.isPadTrack(track.id) {
                Menu {
                    ForEach(ChordFollow.allCases) { mode in
                        Button { session.setTrackPlayback(track.id, "Follow Chords") { $0.chordFollow = mode } } label: {
                            MenuCheckedRowLabel(checked: track.playback.chordFollow == mode) { Text(mode.rawValue) }
                        }
                    }
                } label: {
                    pickerKey(track.playback.chordFollow.rawValue, lit: track.playback.chordFollow != .off)
                }
                .accessibilityHint(session.project.chordTrack.isEmpty ? "Add chords to the Chord Track in the ruler first" : "Notes play moved to fit the Chord Track")
            } else {
                value("—")
            }
        }
    }

    /// A playback row's control on a MIDI track; "—" elsewhere (they shape notes).
    @ViewBuilder
    private func playbackRow<Content: View>(_ track: Track, @ViewBuilder _ content: (TrackPlayback) -> Content) -> some View {
        if track.kind == .midi { content(track.playback) } else { value("—") }
    }

    /// A one-shot key (Apply, Reset): a raised key, dimmed when there is nothing to do.
    private func actionKey(_ text: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.system(size: 15)).lineLimit(1).foregroundStyle(Hardware.textPrimary)
                .padding(.horizontal, 12)
                .frame(minWidth: 64, minHeight: 30)
                .neuKey(on: false, fill: Hardware.panel, onFill: Hardware.accent, corner: 6, depth: 2)
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .shellKeyPress()
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }

    /// A tick box key (lit when on).
    private func checkKey(_ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "checkmark")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Hardware.onAccent)
                .opacity(on ? 1 : 0)
                .frame(width: 34, height: 30)
                .neuKey(on: on, fill: Hardware.panel, onFill: Hardware.accent, corner: 6, depth: 2)
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .shellKeyPress()
        .accessibilityValue(on ? "On" : "Off")
    }

    // MARK: Pieces

    private func section<Content: View>(_ title: String, open: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        // Every section is a folder: its rows drop down from under the header and slide back
        // up into it, the chevron turning with them (UI/Motion.swift).
        VStack(spacing: 0) {
            // The Library's look (UI/LibraryLook.swift): a rounded folder header, the rows
            // on a soft plate under it.
            Button { Motion.run(.folder) { open.wrappedValue.toggle() } } label: {
                LibraryFolderHeader(title: title, open: open.wrappedValue)
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
            .zIndex(1)
            DropDown(open: open.wrappedValue) {
                VStack(spacing: 0) { content() }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .neuRaised(paletteWatch.panelRaised, corner: 10, depth: 2)
                    .padding(.top, 8)
            }
        }
    }

    /// Label left, control right; when the Inspector is too narrow for both on one line the
    /// control drops under its label, so no row lays out wider than the panel.
    private func row<Content: View>(_ label: String, @ViewBuilder trailing: () -> Content) -> some View {
        let control = trailing()
        let title = Text(label).font(.system(size: 15)).foregroundStyle(Hardware.textSecondary)
        return ViewThatFits(in: .horizontal) {
            HStack {
                title
                Spacer()
                control
            }
            VStack(alignment: .leading, spacing: 6) {
                title
                control
            }
            .padding(.vertical, 8)
        }
        .padding(.horizontal, 12).frame(minHeight: 46)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1).padding(.leading, 12) }
    }

    private func value(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
        }
    }
}

/// Live pitch, note and tempo of the incoming audio (mic or interface). Watches only the
/// analyzer, so the inspector doesn't redraw 20 times a second.
struct InputAnalysisReadout: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var analyzer: LiveInputAnalyzer
    @EnvironmentObject var session: Session

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Detect").font(.system(size: 15)).foregroundStyle(Hardware.textSecondary)
                Spacer()
                Button { analyzer.toggle() } label: {
                    Text(analyzer.running ? "ON" : "OFF")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(analyzer.running ? Hardware.onAccent : Hardware.textPrimary)
                        .frame(width: 56, height: 28)
                        .background(RoundedRectangle(cornerRadius: 5).fill(analyzer.running ? Hardware.accent : Hardware.rail))
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 12).frame(minHeight: 46)
            if analyzer.running {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(analyzer.heldNote).font(.system(size: 34, weight: .semibold, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                        .frame(minWidth: 90, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(analyzer.pitch.map { String(format: "%+.0f ¢", $0.cents) } ?? "—")
                            .font(.system(size: 15, weight: .medium, design: .monospaced))
                            .foregroundStyle(abs(analyzer.pitch?.cents ?? 99) <= 5 ? Hardware.capGreen : Hardware.amber)
                        Text(analyzer.pitch.map { String(format: "%.1f Hz", $0.hz) } ?? "no pitch")
                            .font(.system(size: 12, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                HStack {
                    Text("Tempo").font(.system(size: 15)).foregroundStyle(Hardware.textSecondary)
                    Spacer()
                    Text(analyzer.tempo.map { Session.tempoText($0.bpm) } ?? "listening…")
                        .font(.system(size: 15, weight: .medium, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                    if let t = analyzer.tempo {
                        Button("SET") { session.setTempo(t.bpm) }
                            .font(.system(size: 12, weight: .bold)).buttonStyle(.bordered)
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 46)
            }
        }
    }
}

/// Track Inspector › Input (audio tracks): "iPad Microphone · Input 1"; tap for the Input panel.
private struct InspectorInputKey: View {
    let trackID: UUID
    let face: (String) -> AnyView
    @EnvironmentObject var session: Session
    @State private var open = false

    var body: some View {
        let _ = session.settingsVersion
        let input = session.project.track(trackID).map { session.inputSummary($0) }
        Button { open = true } label: { face(input.map { "\($0.device) · \($0.channels)" } ?? "—") }
            .buttonStyle(.plain)
            .audioTrackInputPopover($open, trackID: trackID, session: session)
    }
}

/// Track Inspector › MIDI Input: watches the MIDI input so devices plugged in or out show at once.
private struct MIDIInputDeviceMenu: View {
    @EnvironmentObject var session: Session
    @ObservedObject var midi: MIDIInput
    let track: Track
    let key: (String, Bool) -> AnyView

    var body: some View {
        let choices = MIDIInputRouting.deviceChoices(connected: midi.sourceNames, current: track.midiInputDevice)
        Menu {
            Button { session.setMidiInputDevice(track.id, device: nil) } label: {
                if track.midiInputDevice == nil { Label("All", systemImage: "checkmark") } else { Text("All") }
            }
            if !choices.isEmpty { Divider() }
            ForEach(choices) { c in
                Button { session.setMidiInputDevice(track.id, device: c.name) } label: {
                    if track.midiInputDevice == c.name { Label(c.label, systemImage: "checkmark") } else { Text(c.label) }
                }
            }
        } label: {
            key(MIDIInputRouting.deviceLabel(track.midiInputDevice), track.midiInputDevice != nil)
        }
    }
}
