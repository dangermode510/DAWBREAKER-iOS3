# DAWBREAKER code guide (read this first)

DAWBREAKER is an iPad DAW written in Swift and SwiftUI. Each file does one job.

## The files

| File | What it does |
|---|---|
| `DAWBREAKERApp.swift` | App start. Creates the four long-lived objects once: engine, store, session, display clock. |
| `Catalog/ParameterMap.swift` | **The one parameter map.** `ParameterID`, `ParameterSpec` (range, default, unit, taper, formatting), `Gain` helpers. Knobs, labels, MIDI, presets and DSP all read from here. |
| `Catalog/EffectCatalog.swift` | Every loadable rack effect (`ProcessorDescriptor`), the browser's planned list, and the TRIM module's DSP. |
| `Model/Project.swift` | The project value: tracks, buses, master, racks, slots, chain presets. All the rules about what a valid project is (eight slots, stable instance IDs). |
| `Model/Plugins.swift` | `PluginSource` (internal module or AUv3), `AUv3Component`, the instrument slot and the green MIDI FX chain. |
| `Model/FXClipboard.swift` | Copy / Paste a plug-in slot (with its state) or a send onto another track; kinds never cross. |
| `Model/ProjectStore.swift` | Files: save, open, autosave, recovery, chain presets. `UndoHistory`. |
| `Model/Session.swift` | The edit funnel. Every change goes through here: undo, project value, engine hand-off, autosave, the session's state and `init`. Its methods are in the `Session+<Area>` files below. |
| `Model/Session+Layout.swift` | Window layout: left side panels (in the Alternate theme Library and Inspector are two cross-fading pages of one fixed-width slot, `leftWidths(sharedSlot:)`), docks and their Logic-style sizes, full screen, Tracks-area scrolling and header width. |
| `Model/Session+Transport.swift` | Play / stop / locate, the cycle, count-in, metronome, tempo (TAP) and key. |
| `Model/Session+Record.swift` | Live notes, the MIDI input target, Record / takes, recorded notes and audio takes. |
| `Model/Session+Flashback.swift`, `Engine/Flashback.swift`, `UI/CaptureKey.swift` | Flashback Capture (Shift-R, the Capture key beside Record: grey until something is caught, then red; Record button menu › Capture as Recording): the rolling MIDI (per player) and input histories the audio thread fills without allocating, the pure rules that pick the last performance, and turning it into regions. Checks: `Tests/FlashbackSelfTest.swift`, `tools/flashback/check.sh` on Linux. |
| `Model/PunchRecording.swift`, `UI/LabelPunchMenu.swift` | Label Punch (punch in / punch out recording): the Cycle key's menu (both control bars, Shift-C), the red punch strip in the ruler (`RulerView`, its own row: the ruler grows by `punchStripHeight`), `TransportState.punchEnabled / punchInBeats / punchOutBeats`. Pure rules (`PunchRange`: frame-exact kept frames, take start, MIDI clipping; `PunchPasses`: which ring frames belong to which pass). Engine: `AudioEngine.recordPunch` per sub-block, `recordPass` / `recordPassStartTotal` + `InputRing.pushedTotal / drainedTotal`; MIDI: `HostTiming.punchInBeat / punchOutBeat`, `MidiTrackPlayer.punchHeld`. Later cycle passes become a take folder (`Region.takeFolder(packing:)`). Checks: `Tests/PunchSelfTest.swift` + `Tests/PunchSessionSelfTest.swift` (R PUNCH), `tools/punch/check.sh` on Linux. |
| `Model/InputMonitoring.swift`, `Model/Session+Monitoring.swift`, `UI/MonitorKey.swift` | Input monitoring on audio tracks (the I key on headers, mixer strips and the Fader window, both themes): ON = always, AUTO = while armed, OFF = never (`InputMonitoring.wantsInput`); the input goes through the whole channel strip. Feedback protection: the iPad speaker holds monitoring unless Monitor Through Speaker (`MonitorRoute`, `MonitorHold`), the howl detector (`FeedbackDetector`, audio thread) cuts it and `Session.feedbackAlert` asks. Low Latency Mode: 64-sample buffer while monitoring (`LowLatency.bufferFrames`, `AudioEngine.setMonitoringBuffer`), plug-ins over the limit on the monitored path bypassed in the graph build (`LowLatency.monitoredPath`, `AudioEngine.lowLatencyBypassed`, never the project's bypass). Takes, punch passes and Flashback are timed by the song position minus the round trip (`RecordLatency.frames`, `AudioEngine.refreshRecordLatency`). `Session.syncInputMonitoring` runs after every commit, settings change and route change. Checks: `Tests/MonitorSelfTest.swift` + `Tests/MonitorSessionSelfTest.swift` (R MONITOR), `tools/monitor/check.sh` on Linux. |
| `Model/Session+Notes.swift` | The piano roll's note edits, velocity lane, Quantize / Nudge / Velocity menu, roll split / isolate, the roll's snap (`rollSnapBeats`, `rollCommandStep`), ⌘Q (`quantizeRoll`) and the ⌘S window's preview / Accept / Reset / ✕ (`openExpression`, `setExpression`, `acceptExpression`, `cancelExpression`). |
| `Model/Scales.swift`, `Model/ScaleFit.swift` | The scale list, Scale Lock's pure rules (`MusicScale.fitPitch`, `liveNote`) and Fit to Scale (`ScaleFit.fit`, ported from CPTP). Scale Lock = highlighting + live MIDI fitted + roll notes fitted (`Session.snapRegionsToKey`, `scaleLockMask`, `scaleLockPitch`). |
| `Model/NoteExpression.swift`, `Editors/NoteExpressionWindow.swift` | ⌘S in the piano roll: Strum & Expression (⌘S never saves; Save is Shift-⌘S). The pure rules (START / END strength and tension, velocity ramp, Preserve End, Trigger Ahead, Chop Chords, Alternate Direction, Humanize / Strum / Flam ms, Swing %) and the small window over the roll. Checks: `Tests/NoteExpressionSelfTest.swift` (R EXPRESSION), `tools/expression/check.sh` on Linux. |
| `Model/Session+Regions.swift` | Region edits in the Tracks area: snap, create, move / trim / loop, tools (split, fade, rename, mute, delete), region clipboard. |
| `Model/Session+Arrangement.swift` | Whole-arrangement edits: Bounce in Place, Join, Insert Silence, Delete Section, song length. |
| `Model/Session+Tracks.swift` | Add / duplicate / remove tracks, header buttons and icons, Freeze, mute / solo / arm / monitor mode / colour / name. |
| `Model/Session+Sends.swift` | Sends and aux returns, test signal, MONO check, monitor level. |
| `Model/SendModes.swift`, `UI/SendModeRing.swift` | Send modes (Logic's channel strip order): every send taps AFTER the Audio FX inserts; Post Pan (green ring, after fader and pan), Post Fader (blue ring, after the fader, before pan), Pre Fader (blue ring with a line, before fader and pan). `Track.sendModes`, `Session.setSendMode`; the ring, the ring-button mode menu and the three-key picker. Engine: `ChannelNode.sendMode` / `keepFaderTap` / `send` in `Engine/AudioGraph.swift`. Checks: `Tests/SendModeSelfTest.swift` (R SEND MODES, R PLUG-IN DOCK), `tools/sends/check.sh` on Linux. |
| `Model/Session+Controls.swift` | Knob / fader gestures, automation edits, module parameters, the control bar readout and `flash`. |
| `Model/Session+Rack.swift` | Rack drawer, floating FX rack, audio FX and MIDI FX slots, the instrument, chain presets. |
| `Model/Session+PluginWindows.swift` | Opening, closing and full-screening plug-in windows. |
| `Model/Session+Export.swift` | Export Mix (render to a 32-bit float WAV, then write it with the export options and open the share sheet), Dubbing from the deck, render jobs. |
| `Model/Session+Files.swift` | Projects menu: save, open, new, delete, recovery; importing audio. |
| `Model/Session+Settings.swift` | Applying Settings to the engine and devices. |
| `Model/Session+Tools.swift` | Edit tools: the ⌥ tool pie (hold or tap ⌥; a click, scroll or key during the press keeps ⌥-drag copy / ⌥-scroll zoom / ⌥ shortcuts instead), ⌘ held = the picked tool, play range. `UI/ToolCursor.swift` also hosts `PressWatcher`, which tells the session a click or touch went down. |
| `Model/Session+QuickTrack.swift` | Quick Track (B): recent plug-ins, quick add, Efx rack and mastering shortcuts. |
| `Model/LiveBoxes.swift` | The small observable boxes views watch: `ChannelLive`, `ParameterLive`, `ReadoutLive`, `ArrangeScroll`. |
| `Engine/AudioProcessor.swift` | What a rack effect looks like to the engine, and `SmoothedValue`. |
| `Engine/AudioGraph.swift` | The realtime graph: `ChannelNode`, `SlotNode`, `GraphSnapshot` and its `render`. |
| `Engine/AudioEngine.swift` | iOS audio, the snapshot hand-over, the parameter mailbox, the transport, telemetry publishing. |
| `Engine/RealtimeLock.swift` | The audio-safe lock, fixed sample buffers, the integer sample delay. |
| `Engine/AUv3Host.swift` | Loads an AUv3 and drives its render block from our graph; `AUv3EffectProcessor` for rack slots. |
| `Engine/PluginRegistry.swift` | Scans the AUv3s installed on the iPad, grouped by company. |
| `Engine/MIDIInput.swift` | CoreMIDI keyboards → a ring the audio thread drains every block; ports switched off in Settings, articulation remote keys, clock messages to the follower. |
| `Engine/HeldKeys.swift` | Keys held right now from every live source (typing keyboard, MIDI keyboards, Play Surface), kept by `MIDIInput.push`; the Play Surface lights them. |
| `Engine/AudioAnalysis.swift` | Pitch (YIN, plus a clip's main note for Pitch Detection), tempo (onset autocorrelation) and key (chroma) detection. Pure functions, never on the audio thread. |
| `Engine/LiveInputAnalyzer.swift` | Live note / cents / tempo of the incoming audio: input-callback tap → background queue → Inspector readout. |
| `Engine/TimeStretch.swift` | Offline time-stretch (pitch kept) into a new file with the stretch engine, for Match Track Tempo, the audio editor's Stretch tool and Quick Sampler. |
| `Engine/TransientDetector.swift` | Transient detection (spectral flux, adaptive median threshold, attack-exact markers): the slice markers. Pure Swift. |
| `Engine/StretchEngine.swift` | The time-stretch engine over a `StretchTimeline` (output ↔ source frames): Slice (Rhythmic), Monophonic (TD-PSOLA), Polyphonic (phase vocoder, identity phase locking, transient phase reset), Speed (varispeed), Auto (`classify`). Pure Swift; `tools/flex/check.sh` runs it on Linux. |
| `Engine/FlexCache.swift` | Follow Tempo's render cache: each following region's stretch rendered once on a background queue into a ClipBuffer the audio thread plays like any clip; stale renders cancelled. |
| `Model/FlexTime.swift`, `Model/FlexTimeEdits.swift` | Follow Tempo: a region's beats ↔ its file's seconds (`FlexTimeMap`, warp markers, Quantize); the region menu's Follow Tempo, Fit to Tempo, Stretch Mode, Detect Transients, Slice at Transients / to Grid, Quantize Slices, Clear items. |
| `Engine/NeuralNotes.swift`, `Resources/AIModels/` | AI note detection: Spotify's Basic Pitch model (Core ML, Neural Engine), compiled on first use; Extract Notes and Pitch Detection use it, with the DSP versions as fallback. Settings › App › AI Models. |
| `Engine/AIModels.swift` | On-device AI models: rebuilds a bundled model's .mlpackage, compiles it once, loads it (`AIModelLoader`). |
| `Engine/StemSeparatorAI.swift`, `tools/demucs/` | AI Stem Separation: Meta's HTDemucs 6-stem in Core ML; STFT / iSTFT / segmenting in Swift (checked against Demucs in `tools/demucs/mirror.py`); falls back to `StemSeparator`. |
| `Engine/AudioToMIDI.swift` | Extract Notes (polyphonic) and Extract Drums (onsets → GM kick/snare/hats). |
| `Engine/StemSeparator.swift` | Vocals / drums / bass / guitar / other split, streamed to one WAV per chosen output (a stem, or a sum such as Instrumental). |
| `Model/AudioExtraction.swift` | Region menu › Audio: runs those in the background, places the new tracks, shows progress. |
| `Model/ClipAnalysis.swift` | Region menu: Tempo Detect, Pitch Detection, Key Detect, Match Track Tempo, Track Match, Detect and Match; the progress state the clip's bar shows (`regionProgress`). |
| `UI/AudioAnalysisMenu.swift` | The audio region menu items (Tracks area and audio editor, right-click / two-finger tap / touch-and-hold on the waveform): Follow Tempo, Fit to Tempo, Stretch Mode, Slicing (`AudioFlexMenuItems`), the detectors, tempo matching, Stem Separation's choices, MIDI Extraction. |
| `UI/ClipProgressBar.swift` | The progress bar drawn inside a region while one of those jobs runs. |
| `Model/RegionSelection.swift` | Tracks area drag-select (the Pointer's rubber band) and the multi-region edits it enables: group move / ⌥-copy / trim, Cut / Copy / Paste / Delete of the selection. |
| `Engine/Telemetry.swift` | The structs the audio thread fills and the screen reads. |
| `Engine/VectorOps.swift` | Whole-block vector maths for the mixer (vDSP on the iPad): mix, send, gain, peak, sum of squares. |
| `Engine/StressTest.swift` | Settings › General › Stress Test: renders a made-up 100-track mix off the main thread and reports the share of one core it needed. `tools/perf/check.sh` checks the region / vector code on Linux. |
| `UI/DisplayClock.swift` | The one display link; meter ballistics (`ChannelMeter`, `ModuleMeter`); the clock's small boxes (`position`, `state`, `engineHealth`) and their readers (`TransportReader`, `PlayStateReader`, `HealthReader`, `TimelinePlayhead`, `Watching`). |
| `UI/Palette.swift` | **The colour palettes** (Studio Black, Graphite, Midnight Blue): semantic roles, `PaletteStore` (saved choice), `@PaletteWatch`, `.paletteScene()`, the Settings › Appearance picker, and the Alternate theme's tones (`AltTone`: Dark / Grey / White; Classic is always dark; `ColorPalette.face` + `.pluginFace()` keep plug-in faces dark). Rules in `docs/DESIGN_RULES.md`. |
| `UI/DAWMenu.swift` | **App-drawn menus**: the app's `Menu` (replaces SwiftUI's), `.dawContextMenu` (touch-and-hold / right-click), `MenuCheckedLabel`, `.dawMenuClip()`, the panel and its presenter per scene. |
| `UI/Hardware.swift` | Colors (surface roles come from the palette; `Hardware.Art` is fixed for plug-in artwork) and the control family: knob, long fader, LED ladder, VU, switches, keys, Dry/Wet slider. |
| `UI/RootView.swift` | Shell: transport bar, page switcher, bottom rail, page placeholders; hosts the Settings window. |
| `UI/FaderDock.swift`, `UI/FaderDockScope.swift` | The Fader window (V): the selected channel's fader, and above it the selected clip's moving waveform and the peak indicator / clip light. |
| `UI/MixerView.swift` | The console: strips, master, add-track, track inspector. |
| `UI/Trackpad.swift` | **Trackpad and mouse rules** (Logic Pro for iPad's): Command-swipe swaps the scroll axes, axis-locked scroll (`TrackpadScrollLock`), pinch / Shift-pinch axes, ⌥-scroll zoom, Control-click (`ControlClickRecognizer`). Every window's recognizers call these. |
| `UI/KnobTurn.swift`, `UI/VirtualKnob.swift`, `UI/KnobScrollGuard.swift` | The one knob engine (drag read on the screen, so up is always up), the app's knob, and `.stillWhileKnobsTurn()`: a scroll view holding knobs keeps still while one turns. |
| `Model/TrackReorder.swift`, `UI/TrackReorderGesture.swift` | Hold a track header or a mixer strip's name / foot, then drag: the track moves (stacks with their subtracks, subtracks inside their stack), the rows it passes make room, one undo step. `TrackReorderPlan` is pure; the rows watch `Session.trackReorder.motion`. |
| `UI/AxisLockedScroll.swift` | `.scrollLockedToOneAxis()`: a two-way ScrollView (the mixer) scrolls up / down or sideways, never diagonally (`ScrollAxisLock`). |
| `UI/GestureShield.swift` | `.shieldsGestures()`: a window drawn over the workspace (floating FX rack, Settings, menus, modal cards) keeps its own scrolls; the window-level Tracks / piano roll recognizers skip points it covers, and points under a UIKit presentation (`RollGestures.covers`). Any new floating window or overlay panel must use it. |
| `UI/RackDrawerView.swift` | The per-track rack drawer, module frame, TRIM face. |
| `UI/EffectBrowserView.swift` | The plug-in lists (INTERNAL / EXTERNAL by company), the slot browser sheet and the left BROWSER panel. |
| `UI/PluginWindowView.swift` | An AUv3's own view, in a sheet. |
| `UI/Shortcuts.swift` | The keyboard-shortcut table, the hidden key layer, the list in Settings. |
| `Stock/StockPlugins.swift` | The built-in plug-in layer: `StockInstance`, `StockInstrument`, the catalog. |
| `Stock/RedClipStock.swift`, `ConsoleEStock.swift`, `MS26Stock.swift` | Each app as a built-in: DSP driven from the engine, face in the plug-in window, state with the project. |
| `Stock/PrismEQStock.swift`, `Engine/PrismEQDSP.swift`, `UI/PrismEQFace.swift` | PRISM EQ, the stock 24-band parametric / dynamic EQ: model + state, real-time DSP, spectrum face. |
| `Stock/DownshiftStock.swift`, `Engine/DownshiftDSP.swift`, `UI/DownshiftFace.swift` | DOWNSHIFT, the stock half-time Audio FX: GEAR 1.5× / 2× / 4×, LOOP 1/16 – 8 bars on the song grid, SMOOTH (PERC / SUSTAIN / SWELL / FX crossfades), BAND split + SOLO, MIX, POWER with FADE IN / OUT up to 16 bars; every control automatable. Checks: `Tests/DownshiftSelfTest.swift` (R DOWNSHIFT), `tools/downshift/check.sh` on Linux. |
| `Stock/QuickSamplerStock.swift`, `Engine/QuickSamplerDSP.swift`, `UI/QuickSamplerFace.swift` | Quick Sampler, the stock one-sample instrument (Classic, One Shot, Slice, Recorder; mapped from C1): instance + sample loading / Follow Tempo / Recorder, voice engine and slicer, face. |
| `Model/HeaderDrop.swift`, `UI/SampleDropChoiceView.swift` | Library drops on the track headers: sounds open "Create new track with…" (Quick Sampler / Sequencer Stack / Add to SEQ n / Cancel), like Logic; an instrument makes a new track. The arrangement never asks: sounds there load as audio. |
| `Stock/<Name>/` | The app's own sources, ported by `tools/port_app.py`; `PORT_NOTES.md` lists the renamed names. Do not edit these by hand: fix in the app's repo and re-run the port. |
| `Editors/PianoRoll/` | CPTP's piano roll, ported file for file. |
| `Editors/PianoRollView.swift` | DAWBREAKER's piano roll (the Editor pane, E): header, layout, scroll bar, follow. Its parts: `Editors/RollKeyboard.swift` (keyboard column, `NoteAudition`, `RollGeometry` rows ↔ pitches), `Editors/RollNoteGrid.swift` (the grid of notes), `Editors/VelocityLane.swift`, `Editors/TwoFingerGestures.swift` (`TwoFingerSession` / `TwoFingerTracker` / `PinchOwner`, shared with the Tracks area). |
| `Editors/PianoRollEditorView.swift` | The Editor pane (E): Piano Roll for MIDI tracks, Audio Editor for audio, the Step Sequencer for a sequencer stack's main and rows (a row opened in the roll gets a STEP SEQUENCER bar above it). BreakBoss and the old Step Sequencer stay deleted (2026-11-06); `ProjectStore.migrate` empties an old project's slot that named them. |
| `Model/SequencerSteps.swift` | Sequencer stacks, the pure part: `SequencerSettings` (steps, rate, swing, pattern bar), `SequencerRate`, and `SequencerSteps` (which region a row edits, where each step sits in it, lighting / clearing / velocity, retiming on a new rate / swing / length, step lights). Steps are plain MIDI notes on the row's pitch. Linux check: `tools/sequencer/check.sh`. |
| `Model/Session+Sequencer.swift` | Sequencer stacks (2026-11-06): Sequencer Stack in the header drop's "Create new track with…" (or Create Sequencer Stack in an audio region's / track's menu) makes a Summing Stack main (`Track.sequencer`) with one Quick Sampler (one shot, C1) track per sound; Add to SEQ n or a drop on the grid adds rows; arrangement drops never do; step edits, Clear, rate / swing / length, pattern bar, row note (`Track.stepPitch`), PIANO ROLL. Rows are skipped by Scale Lock (`Project.isSequencerRow`, also in the engine). |
| `Editors/StepSequencerView.swift` | The Step Sequencer grid (`SequencerStackView`): header (steps, rate, swing, ◀ BAR ▶, STEPS / VELOCITY, VEL, PIANO ROLL, CLEAR), the step-light row (the only part that follows the song position), one row per sound (`SequencerRowGrid`: one Canvas, one drag for tap / paint / velocity), and the drop row. |
| `Engine/WavePeaks.swift`, `UI/WaveformPainter.swift` | Audio waveforms, sharp at every zoom. `WavePeaks` (built into every `ClipBuffer`): per channel min / max / RMS at 16, 64, 256 … frames, answering any frame range exactly (whole blocks from the coarsest level, edges from finer ones, under 16 frames from the samples). `WaveLayout` maps a region (trim, loop, visible window) onto clip frames and picks envelope / line / sample dots by zoom. `WaveformPainter` draws one column per device pixel (filled peaks, brighter RMS, one-pixel outline), used by the Tracks area's `RegionWaveformView` and the audio editor. Never draw from `ClipBuffer.peaks` (a coarse 256-frame overview kept for the Fader dock scope). Checks: `Tests/WaveformSelfTest.swift` (R WAVEFORM), `tools/waveform/check.sh` on Linux. |
| `Editors/AudioEditorView.swift`, `Model/AudioEditing.swift` | The audio editor (E on an audio track): waveform view, tools, Select mode, Selection / Functions menus; its commands go through the session's edit funnel. |
| `Model/AudioTakesChords.swift`, `Engine/ChordDetection.swift` | Take folders (pack, choose take, comp, unpack, flatten) and chord detection / chord track for audio regions. |
| `Model/TapeDeck.swift`, `Engine/DubEncoder.swift` | The PROJECTS deck: renders the selected song to a cached WAV tape, plays it, drives the deck's L / R VUs from the tape's envelope and the counter from its position; DUB encodes the tape with the saved export options. LOOP (`looping`) and RECORD (`recordAgain`: a fresh render of the tape) for the Alternate deck's keys. |
| `Model/FileLoading.swift`, `Model/FileLoading+Cloud.swift` | Sounds the user picked from Files are never opened on the main thread before they are on the iPad (build 30 was killed by the watchdog: a Library preview tap opened an iCloud placeholder with AVAudioPlayer on main and `read()` waited on the download). `FileLoading.makeLocal` (background only) asks iCloud for the file, waits cancellably with a time limit (`waitUntilLocal`, `LoadTicket`), then a coordinated read for other providers. The Library preview (`SamplePreview.select`) opens its player on `FileLoading.queue` (newest tap wins, LOADING / DOWNLOADING in the panel); every Library drop goes through `DragPayload.readied` and every Files import (`.fileImporter`) through `FileLoading.whenLocal` before the existing copy code runs. Never call `AVAudioPlayer(contentsOf:)` / `AVAudioFile(forReading:)` on a user's file from a button or a drop on the main thread. Checks: `Tests/FileLoadingSelfTest.swift` + `Tests/FileLoadingSessionSelfTest.swift` (R FILE LOADING), `tools/fileloading/check.sh` on Linux. |
| `UI/AltTapeDeck.swift` | The Alternate theme's Projects deck (the 2026-11-06 tape mockup), on the mockup's own deck face (`AltDeckPlate` asset, cut from the picture) with drawn, animated smoked reels whose packs trade tape with the tape's place, eased run-up / coast / shuttle (`ReelMotion`, pure numbers in `TapeReelMath`), moving tape path and rollers, VU meters, counter, reel glyph. Checks: `Tests/TapeReelSelfTest.swift`, `tools/reels/check.sh` on Linux. Classic keeps `UI/TapeReels.swift` (the bitmap deck). |
| `Engine/DubEncoder.swift` | **Export formats.** `DubFormat` (WAV and MP3 lead every list, the rest are More Formats), `ExportOptions` (format, bit depth 16 / 24 / 32-bit float, sample rate, 16-bit TPDF dither, MP3 bit rate; saved in `AppSettings.exportOptions`; WAV 24-bit at the project rate by default), `TPDFDither`, `ResampledReader` (Apple's mastering sample-rate converter), `DubEncoder.encode`. |
| `Engine/MP3Encoder.swift`, `Engine/MP3Tables.swift` | **DAWBREAKER's own MP3 encoder** (pure Swift, no LAME: Playgrounds builds only Swift and LAME's LGPL clashes with the App Store). MPEG-1 Layer III CBR 128-320 kbps, 32 / 44.1 / 48 kHz: filterbank, MDCT, mid / side, bit-rate low-pass, rate loop, Huffman with best region split, bit reservoir, ID3v2.4 tag and Info frame. The tables are the standard's numbers. `tools/mp3/check.sh` checks it on Linux (ffmpeg decodes every rate and bit rate strictly; level and SNR measured). |
| `UI/ExportMixWindow.swift` | The Export Mix window (project menu › Export Mix…, the top bar's share key): WAV / MP3 / More Formats, then only the rows the format takes (bit depth, MP3 bit rate, sample rate, dither), EXPORT. |
| `Tests/ExportSelfTest.swift` | Export defaults and lists, rate folding, float only where it fits, dither bounds, MP3 frame chain and Info frame, WAV 16-bit 44.1 kHz and MP3 round trips through Apple's readers. |
| `Tests/SelfTest.swift` | Checks the core rules at launch in debug builds. |
| `Model/BuildInfo.swift` | This build's version and build number (Info.plist, stamped by Codemagic) and its What's New (`WhatsNew.txt`, made from docs/STATUS.md by `codemagic/scripts/whats_new.py`). Shown in Settings › General › This Build. |
| `Model/Settings.swift` | **Settings** data: `ProjectSettings` (saved in `Project.settings`, changed only with `Session.updateSettings`, never an undo step) and `AppSettings` (this iPad, UserDefaults; after writing one call `Session.appSettingsChanged`). |
| `UI/TracksAreaView.swift` | The Tracks area: toolbar, header column, ruler and lanes, scrolling and zoom. Its parts: `UI/TracksHeaderRow.swift` (track header, header meter, horizontal fader), `UI/TracksRuler.swift` (bar ruler, grid, playhead), `UI/TracksLane.swift` (a lane, stack bands, drag-select box), `UI/TracksRegionView.swift` (a region with its waveform / notes), `UI/TracksGestures.swift` (two-finger scroll and pinch), `UI/TracksMenus.swift` (region, track and empty-area menus). |
| `UI/SettingsWindow.swift` | The wrench's window: App Settings / Project Settings tabs, sidebar pages, every row from the screenshots. Its parts: `UI/SettingsControls.swift` (section, row, switch, choice, number, check list, the settings bindings), `UI/SettingsAppPanes.swift` (App Settings pages), `UI/SettingsProjectPanes.swift` (Project Settings pages). |
| `Engine/Metronome.swift` | Metronome Bar / Group / Beat / Division events, tone, volume, output pair; the click voice (audio thread). |
| `Engine/MIDIClock.swift` | MIDI clock out (Song Position / Pattern, per-destination delay and PDC, the DAWBREAKER Virtual Out port) and the External MIDI Clock follower. |
| `Engine/Tuning.swift` | Software instrument Tune and Scale: the note → Hz table the preview voice reads, the pitch-bend offset other instruments get. |
| `Engine/AudioDevices.swift` | Settings › Audio › Devices: autoselect / input, output route, iPad microphone orientation, input gain. |
| `Model/AutomationFollow.swift` | Move Track Automation with Regions (Never / Always / Ask). |
| `Model/TrackSelection.swift` | Several tracks at once: Shift-tap ranges / removal on track headers, and the track menu's items acting on every selected track (rename, colour, icon, duplicate, delete, Save Patch, Show Patches). |
| `Model/TrackStacks.swift` | Folder Stacks and Summing Stacks (a sequencer stack is a Summing Stack whose main has `sequencer`): the stack fields' rules (`normalizeStacks`), what the Tracks area shows (`arrangeTracks`), the engine's routing table and mute / solo through stacks, create / flatten / collapse. |
| `Model/TrackStackPatches.swift` | Track stack patches: a whole Folder / Summing Stack (main, subtracks, instruments, MIDI FX, Audio FX, console, sends, the auxes it uses, routing inside it) saved as one `.dbstack` and loaded back from the Library as a new stack with fresh IDs; Save Patch on a stack main uses it. `SavedStackPatchesView` (UI/EffectBrowserView.swift) is its Library page. |
| `Model/TrackRouting.swift`, `UI/TrackRoutingMenu.swift` | The Fader window's routing menu (Logic's channel strip Options): Output (Stereo Output / Bus n / none), Pan Options (Balance / Stereo Pan), Sub Master Fader; the engine's routing table over tracks and auxes (`Project.signalRouting()`), loops broken. |
| `Model/SelectionLinks.swift` | Select Regions on Track Selection, Select Track on Region Selection, the editor's track. |
| `Tests/SequencerStepsSelfTest.swift`, `Tests/SequencerStackSelfTest.swift` | R SEQ STEPS (pure step rules, also on Linux) and R SEQ STACK (sounds → stack → rows, steps as notes, undo, rate, rows added, Scale Lock skip, save / open, Flatten) through a Session. |
| `Tests/SettingsSelfTest.swift` | One self-test per setting that changes behaviour. |
| `Tests/FlexSelfTest.swift`, `Tests/FlexSessionSelfTest.swift` | Transients, the four stretch algorithms (pitch, level, hit places, stereo), the Follow Tempo map (also on Linux), and the region-menu flex edits through a Session. |
| `Tests/PerformanceSelfTest.swift` | The 100-track performance pass: every shortcut (region runs, fader / pan block, silent channels, ID lookups, cached MIDI plans, once-per-tick meters, the clock's boxes) checked against the long way it replaced. |

## The rules that keep it fast and honest

1. **The audio thread never waits.** `AudioEngine.render` only *tries* locks. It never
   allocates, prints, or reads `@Published` values. Nodes it uses are released on the main
   thread (`retired`), never on the audio thread.
2. **Structure vs. value.** A structural change (add, remove, reorder, rename) builds a new
   `GraphSnapshot`. A value change (knob, fader) is a mailbox message. Never mutate a node
   the audio thread is using from the main thread; post a message.
3. **One parameter map.** No control, preset or DSP invents its own range or unit. Add a
   `ParameterSpec` and everything else follows.
4. **Small views watch small objects.** A strip watches its `ChannelLive`; a knob watches its
   `ParameterLive`; a meter watches its `ChannelMeter`. Never put `@ObservedObject var
   session` on a big view. The display clock never publishes: a view that shows the song
   position wraps just that part in `TransportReader(clock.position)` (play / stop / tempo:
   `PlayStateReader(clock.state)`; DSP load: `HealthReader(clock.engineHealth)`). Anything
   that changes every frame gets its own box, never a `@Published` on the session or the clock.
5. **Meters show measurements.** Nothing animates from a timer or a loop. Silence shows the
   floor. Peaks are maxima since the last publish, so a one-block hit is never missed.
6. **Eight slots per track, start empty.** `Rack` enforces it; `SelfTest` checks it. RACK is
   a button on every strip, never a page.
7. **Say what is not built.** Placeholders are labelled. Unbuilt effects are greyed. The
   matrix in `docs/STATUS.md` is the truth.

## Before you change anything

- Lock the approved layout (Design/Reference/01). Do not move controls or add navigation.
- Colours: app-owned surfaces, text and selection come from palette roles (`Hardware.surround`, `.panel`, `.popover`, `.control`, `.rail`, `.accent`, `.textPrimary`…), never literal greys. Each new view gets `@PaletteWatch() private var paletteWatch: ColorPalette`; each sheet / popover / cover / new window gets `.paletteScene()`. See `docs/DESIGN_RULES.md` › Colour palettes. The Alternate theme can be light (Grey / White): never write `Color.white` / `Color.black` for shell ink, lines or washes; use `Hardware.ink`, `.hairline`, `.edge`, `.wash(x)`, `.shade(x)`, `.amberInk`, `.lcdInk`, `.onAccent` (identical to the old colours on the dark palettes). Ink on a saturated fill (track colour, Record red) stays white. A plug-in face is wrapped in `.pluginFace()` and reads `Hardware.Face.*`.
- Keep DSP, UI, MIDI, presets, sequencer and routing in their own files.
- A change to a working feature needs a self-test line or a manual check noted in
  `docs/STATUS.md`.
- Never upload to TestFlight or the App Store without the owner's explicit approval.
- Changelog entries (`docs/STATUS.md`, which feeds What's New and TestFlight's What to Test),
  docs and code comments are plain feature notes. Never quote, paraphrase or name the person who
  asked for a change: no pasted prompts, no "Name: …" / "User: …" lines, no names in titles.
