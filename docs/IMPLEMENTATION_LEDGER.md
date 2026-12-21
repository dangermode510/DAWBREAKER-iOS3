# Master DAW expansion: implementation ledger

The record of the master expansion assignment: what is built, where it lives, what checks it,
what was measured and what is still open. Newest batch first in "Batches"; the requirement
tables below are kept current with each push. This ledger is a record and never replaces the
work itself.

Status words:
- **Built**: source on `main`, covered by a Linux check or the in-app Full Diagnostics.
- **Partial**: some of the requirement exists; the gap is named.
- **Missing**: nothing yet.
- **Refactor**: exists but has to be reorganised before it can meet the requirement.
- **Device**: built, needs the iPad (gesture feel, frame rate, audio hardware, real AUv3s).
- **Blocked**: cannot be done here; the dependency is named.

No line in this file says a thing compiled for iPad or ran on an iPad unless a Codemagic build
or a device report is cited. Linux checks compile only the sources they list.

## Batches

### Chase Notes and stacked same-pitch playback (2026-12-15)
- Restored `Engine/MidiTrackPlayer.swift` and `Model/Settings.swift` after they were replaced by stubs. Overlapping notes of one pitch are reference-counted: a note-off is sent only when the last one ends, so a shorter stacked clip no longer silences a longer one. A new note of that pitch still retriggers.
- `AppSettings.chaseNotes` (default on) is applied to each MIDI player when the graph is built. On start or locate, every note still held at the playhead is played. Off keeps the 50 ms early-note window. The switch is Settings › App › Recording › Chase Notes.
- Not compiled here: this environment has no Swift toolchain. iPad playback of a stacked same-pitch pair, and Play in the middle of a held note with Chase on and off, still need a device check.

### Build 260 diagnostic repair and MIDI continuity (2026-12-14)
- The owner supplied build 260 Full Diagnostics from commit `7458e49e`: 7,717 of 7,733 checks passed, with 16 assertions failing. `Model/Session.swift` now retains a region selection while focus changes during a cross-track pick; the existing cross-track window and grouped mute assertions cover the selection and its single undo step.
- `Model/InputMonitoring.swift` routes live MIDI around high-latency inserts even when Low Latency Mode is off. The short hardware buffer remains opt-in. `Stock/QuickSamplerStock.swift` ignores semantically unchanged project state during graph rebuilds and fully clears an old sample when saved settings are corrupt. `Stock/MS26/MSAudioEngineHost.swift` writes deterministic key order for state snapshots. These paths have in-app regression assertions in the monitor, Q-Sampler and project recall suites.
- `Engine/AUv3Host.swift` requests in-process instantiation for Apple system Audio Units such as AUDelay; third-party AUv3s retain out-of-process hosting. `Catalog/PluginBlurbs.swift` supplies SPACES's missing tile description. Diagnostic fixtures now give both pre- and post-fader meter readings; the plug-in window assertion accounts for a faceplate's required aspect ratio. The polyphonic stereo check now measures audio on an actually silent channel, separating cross-channel bleed from a tone's own spectral sidebands.
- Verification here: `git diff --check`, the installed-skills publisher integrity check and a duplicate/length audit of plug-in blurbs passed. No Swift toolchain or Apple SDK is installed in this workspace, so these changes have not been compiled or rerun on iPad. Build 260 is evidence of the previous commit, not a result for this batch. Apple AU loading, live MIDI continuity and all 16 device assertions still require a new owner diagnostic run.
- `Tests/PerformanceSelfTest.swift` now also checks that changing the live keyboard target reuses the sounding MIDI track's player and plan; the event cursor and held note state live in that player. This assertion remains unrun until an Apple build or a Swift toolchain is available.

### Spaces master Audio FX and environment faces (2026-12-14)
- Added `danger.spaces` to the stock Audio FX catalog using the existing Spaces filter/crossfeed and click-free bank crossfade (`Engine/SpacesFXDSP.swift`, `Engine/SpacesMonitor.swift`, `Stock/Kit/KitEffects.swift`). The insert keeps its room, brightness, on/off, Export Bypass, catalog correction, target and selected imported measurement in project state through the kit parameter and state path (`Stock/Kit/SpacesStock.swift`). It can be inserted on Stereo Out; its six factory scene presets and Get Started text make it discoverable. The master insert suppresses the older post-master monitor stage while present, avoiding double processing. Export Bypass defaults on, while turning it off deliberately prints the insert's curve in an offline bounce.
- `UI/SpacesPanel.swift` now serves both the old monitor and an insert's project-owned settings, with undoable parameter edits. Replaced the six schematic scenes with one static, generated photographic atlas (`Resources/SpacesScenes.png`): studio, club, centered car interior with both front speakers, Bluetooth boombox, cellphone, and neutral headphone reference. The car tile fits the panel width to keep both speakers in view. Art is original generated imagery, not third-party brand art. The legacy monitor remains available when the master insert is absent; its settings remain separate from project inserts.
- `Tests/SpacesSelfTest.swift` adds source-level checks for insert registration, six presets, project recall of a selected measurement, live processing and dry export. No Apple compilation, iPad visual review, measured room simulation or DSP benchmark is claimed here. The six scene EQ/crossfeed curves remain translation checks rather than measured acoustic room models.
- The listening-model chooser now opens directly and groups the 736 bundled headphone responses by category and brand, with search and a brand filter. Import accepts over-ear, in-ear, earbud and monitor measurements and preserves the category in saved state. The browser explicitly reports a missing bundled catalog. Bundle lookup checks both SwiftPM's flattened resources and the generated app's possible `Resources` subdirectory; scene art uses the same lookup. No measured monitor catalog was added because the linked Squiglink host was inaccessible here, and the bundled AutoEq source has headphones only. `Tests/SpacesSelfTest.swift` now checks resource presence, representative category/brand grouping and imported monitor recall.

### MIDI record versus audition timing (2026-12-14)
- Traced external and on-screen keys through `MIDIInput`, `MidiTrackPlayer.capture`, `HostTiming`, the 30 Hz take drain and `MidiPlan.build`. Live MIDI was recorded earlier for plugin delay compensation but not for the output route and audio buffer heard by the performer. Audio takes already used device latency; reusing their full round trip for MIDI would wrongly add microphone input latency.
- `Model/InputMonitoring.swift` now calculates output-only MIDI record compensation. `Engine/AudioEngine.swift` updates its audio and MIDI offsets together when the route, buffer or Recording Offset setting changes and passes the MIDI offset through `HostTiming`; `Model/Session+Record.swift` refreshes it after starting the audio device for a take. `Engine/MidiTrackPlayer.swift` applies it equally to note-on, note-off and controller events, including Record MIDI to Track Here. MIDI forwarded from another track stays on the song clock; BreaKing's generated notes remain unshifted. `Engine/AudioGraph.swift` passes the source type to the capture point. The live note path still reaches the instrument immediately; only the saved take position changes. No callback allocation or file work was added.
- Settings shows separate reported audio and MIDI path delays, and Full Diagnostics exports the applied compensation frame counts (`UI/SettingsAppPanes.swift`). `Tests/MonitorSelfTest.swift` covers output-only offset and user adjustment; `Tests/MIDIKeyboardSelfTest.swift` covers live and internal note placement, tapped MIDI FX and replay at the corrected beat. Owner device listening and Apple compilation remain to verify actual route latency; no latency measurement was invented.

### Q Sampler project recall and Follow Tempo audio (2026-12-13)
- Traced saved `QSPatch` decoding through sample load, tempo render and voice publication. The patch decoder already preserves saved pitch, cue and speed settings; the weak path was the disposable Follow Tempo audio. Its cache name used only a sample filename and ratio, accepted any existing file and allowed overlapping writes. A reopened project could therefore decode a partial or obsolete stretch.
- `Stock/QuickSamplerStock.swift` now keys stretch copies by source path, size, modification time, ratio and cache version; validates frame count, rate and channel format; renders into a temporary file and publishes it only after validation. A serial worker and one outstanding job per sampler prevent overlapping writes. Sample/tempo changes invalidate old jobs; a failed render keeps the original sound and avoids repeated render attempts. Corrupt patch data resets that instance and shows an error instead of retaining another project's sound. The stretch cache prunes old copies toward 512 MiB after a render, retaining the current file, and idle/missing samples do not start a tempo timer. No file work was added to the audio callback.
- `UI/SettingsAppPanes.swift` adds a read-on-demand `qSamplerRecall` record to the exported Full Diagnostics JSON. It lists saved/live settings agreement, source and playback frames, engine rate, song and source tempos, requested/applied stretch ratios, and any load/render status for each loaded Q Sampler. `Tests/QuickSamplerSelfTest.swift` adds diagnostic and recall checks for saved Follow Tempo/cue settings, incomplete cache rejection, finished render audio/length, cache reuse and source revision invalidation. Tests were added but not executed here per the owner's test handoff; Apple compilation and old-project listening remain device work. No DSP quality benchmark was measured.

### Spaces model catalog, targets and comparison (2026-12-13)
- Added a searchable listening-model picker opened from Spaces' dropdown. It ships 736 distinct
  over-ear, in-ear and earbud model/variant response profiles from the pinned AutoEq `oratory1990`
  collection. The generated 128-point response table is 0.1 dB quantized, 20 Hz–20 kHz; its
  source revision, target files and MIT notice are bundled beside it. The build script is
  `tools/spaces/build_catalog.py`. Source rig labels are preserved in the picker. The catalog
  is loaded on demand, never in the audio callback.
- A chosen model corrects toward Neutral Reference, Harman or Studio Reference curves supplied for
  that measurement category. A second measured model from the same source rig can be selected
  as a simulation target. The six-band reciprocal EQ is fitted against the response difference
  on the control thread, with the existing bank crossfade on the live monitor output. The picker
  also accepts an imported headphone or monitor CSV. Built-in model correction is tied to the
  selected output route; it does not follow an unrelated output device.
- The source provides magnitude responses but no individual phase curves. The IIR correction is
  minimum phase; independent measured-phase inversion is not implemented. DAWBREAKER has not
  verified the source's ISO/IEC/ITU compliance, individual fit or seal, or AirPods Pro adaptive
  EQ states. There are no measured speaker profiles in this collection; the original six Spaces
  scenes remain translation checks. Regression source: `Tests/SpacesSelfTest.swift` covers catalog
  count and IDs, response normalization, self-simulation, route affinity and existing correction
  tests. Apple compilation, device listening and Full Diagnostics remain with the owner.

### Spaces live monitoring and six faceplates (2026-12-13)
- Added a control-room processor after the live stereo master and metronome. It is absent from
  `renderOffline`, so bounce and export cannot print the translation curve. The six original
  translation checks are Professional Studio, Club, Car Stereo, Bluetooth Boombox, Cellphone
  and Human Linear. Each has its own static SwiftUI faceplate. The mixer MON section and Audio
  Settings open the same panel. Brightness adjusts a shelf above 10 kHz.
- The processor reuses `VintageChain` and `PrismSection`, with twelve preallocated sections per
  bank and a 20 ms crossfade for room, correction and bypass changes. Filter coefficients and
  headroom are calculated outside the audio callback. No project track gains a default insert.
  A measured headphone response can be imported as a bounded CSV and is tied to the current
  output UID; changing outputs stops applying that correction until the matching route returns.
  The preference record is saved separately from up to sixteen measurements, so dragging the
  brightness control never re-encodes the measurement collection.
  No invented AirPods Pro 1/2/3 calibration or Slate room response is included. Apple's adaptive
  EQ is controlled by iOS. These EQ and crossfeed checks are **not** measured acoustic room or
  individualized HRTF simulations; that fidelity remains open pending licensed measurements or
  user-provided impulse responses.
- Sources: `Model/Spaces.swift`, `Model/Settings.swift`, `Model/Session+Settings.swift`,
  `Engine/SpacesMonitor.swift`, `Engine/AudioEngine.swift`, `Engine/AudioDevices.swift`,
  `UI/SpacesPanel.swift`, `UI/AltMixer.swift`, `UI/SettingsAppPanes.swift`. Regression source:
  `Tests/SpacesSelfTest.swift` (CSV validation, correction, persistence, scene response,
  activation and bypass). Source review only; owner is running Apple and device tests.

### Plugin face A/B bank unification (2026-12-13)
- The spatial face's A/B key now invokes the same session bank as the native plug-in window bar.
  The face lamp follows that bank when either key is used. This removes the face's competing,
  unsaved local A/B state and uses the established plugin-state undo step. Sources:
  `UI/PluginWebFace.swift`, `Resources/PluginFaces/dbface_host.js`. Regression source:
  `tools/pluginfaces/behave.js` checks that pressing the face posts a bank swap without local
  parameter edits. JavaScript syntax and diff review passed; browser, Apple and device checks
  remain with the owner.

### SUPER SAMPLER pre/post spectrum (2026-12-13)
- The face's new Spectrum page compares the effect slot's real input and output streams on
  one frequency grid. `PluginWebFaceLink` reads the existing two rings from one tap opening,
  resamples each independently to the face rate, and sends both in one ordered script call.
  The output spectrum uses a fixed 2048-sample window and the face engine's FFT; it computes
  only while that page is drawn and new output is available. The established main and filter
  pages remain. Sources: `UI/PluginWebFace.swift`, `Resources/PluginFaces/dbface_host.js`,
  `Resources/PluginFaces/dbface_rebuilt.js`. Regression source: `Tests/KitSelfTest.swift`
  checks pre/post isolation and shared tap ownership. The owner is running tests; this batch
  has source review only. Apple compilation and device visualization remain unverified.

### FORMANT pitch, link and robot (2026-12-13)
- FORMANT now adds an independent ±24 semitone PITCH control using the existing pitch-synchronous
  shifter and tracker, LINK to move its cepstral formant envelope with the changed pitch, and
  ROBOT to snap tracked notes to the nearest chromatic semitone. The original SHIFT and TILT
  remain separate. The original dry path and pitched/formant path share the reported window plus
  shifter latency. Pitch tracking rests when neither pitch nor robot is active; buffers are
  prepared outside rendering. Sources: `Engine/Kit/FormantDSP.swift`, `Stock/Kit/KitEffects.swift`,
  `Resources/PluginFaces/dbface_rebuilt.js`. Regression source: `Tests/KitSelfTest.swift`.
- The source and JavaScript syntax were reviewed, but the owner requested to execute tests
  personally. Audible quality, on-device latency and Apple compilation remain unverified.

### Offline polyphonic onset restoration (2026-12-13)
- The existing phase vocoder now restores a short original-speed attack around each mapped
  transient after overlap normalization. A shared stereo crossfade preserves left/right balance;
  the original sample remains unmodified. This path runs only during offline rendering.
  Source: `Engine/StretchEngine.swift`. Regression source: `Tests/FlexSelfTest.swift` checks
  a stretched stereo impulse at its mapped sample. The regression was added but not run at
  the owner's request. Comparative quality against other DAWs remains unmeasured.

### Q-Sampler pad learn, time controls, horizontal FX wheel and stereo meters (2026-12-13)
- Hot Cue MIDI learn now waits for an onscreen target pad, binds that pad to the next controller
  note or CC press, saves each pairing in its own undo step, and stays in learn mode until exited.
  Mapped pads have a green indicator; the selected unmapped pad keeps a white line. Any of the
  sixteen onscreen cues can be selected. Learn input reaches the selected pad before an enabled
  control surface can consume its message; ordinary input keeps its previous surface priority.
  Undo/redo also refreshes the input router when assignments change. Sources:
  `Engine/MIDIInput.swift`, `Engine/MIDIControlRouter.swift`, `Model/MIDILearn.swift`,
  `Model/Session+MIDILearn.swift`, `Model/Session.swift`, `UI/QuickSamplerFace.swift`. Regression source:
  `Tests/MIDILearnSelfTest.swift`, `Tests/QuickSamplerSelfTest.swift`.
- Hot Cues and slices have saved, independent pitch and speed settings. Auto, Drums, Tonal and
  Texture use bounded, overlapping grains; Tape retains linked pitch and speed. Slice settings
  follow a moved marker and clear with a changed sample. Sources: `Engine/QuickSamplerDSP.swift`,
  `Stock/QuickSamplerStock.swift`, `UI/QuickSamplerFace.swift`; regression source:
  `Tests/QuickSamplerSelfTest.swift`. This is a real-time sampler stretch path, **not** a claim of
  superior offline quality. A measured offline quality comparison remains open.
- The Audio FX picker, its categories and recents, and the shared plug-in carousel accept
  vertical mouse-wheel notches as horizontal travel. Touch and trackpad scrolling retain their
  native path. Source: `UI/HorizontalMouseWheel.swift`, `UI/NewTrackCarouselView.swift`,
  `UI/QuickTrackView.swift`; regression source: `Tests/SelfTest.swift`.
- The digital level display and the Alternate mixer meter now show separate left/right signals
  in one meter track. The Fader dock meter has separate L/R ladders in one well. Sources:
  `Resources/PluginFaces/dbface_f3.js`, `UI/LayerMeters.swift`, `UI/FaderDock.swift`;
  regression source: `Tests/SelfTest.swift`.
- The owner requested to execute tests personally. These new checks were added but **not run**.
  Apple compilation, hardware MIDI learning, wheel direction and meter appearance require an
  iPad build and device check.

### Q-Sampler Hot Cue default boundaries (2026-12-12)
- An unset Hot Cue end now follows the next cue in sample order; the last cue follows the sample
  end marker. Explicit pad ends keep their own positions. Cue additions, moves and clears derive
  new default boundaries without rewriting saved pad settings. The editor's end caption and
  waveform flag use the same computed stop as the playback table. Sources:
  `Engine/QuickSamplerDSP.swift`, `UI/QuickSamplerFace.swift`.
- Regression source: `Tests/QSHotCuesSelfTest.swift` covers out-of-order pad assignments, frame
  boundaries, edit propagation, explicit ends, recall and voice stopping at the next cue.
  The owner requested to run tests personally; the check was added but not executed here.

### VCA automation and VCA strips (section 14, 2026-12-08)
- The last open part of section 14. `AutomationTarget.vca(group:)`: the lane sits on the group's
  first channel and follows its mode; the engine adds it to every member's plan as
  `AutomationPlan.Target.vca`, which sets `ChannelNode.vcaGain` on the audio thread (same law as
  the VCA fader, no allocation, rides the existing 10 ms mute/solo glide). The VCA fader latches
  the lane (Touch / Latch / Write / Trim); a pass suspends it like any other lane.
  `Applied.vcaAutomated` gives the fader's level back when the lane stops. Lanes follow the group
  through joins, leaves, track and aux deletes (`keepingVCALanes`), go with a deleted group, and a
  duplicated track leaves them behind. MIDI Learn reaches the VCA.
- Mixer: a VCA strip per group with its VCA on (UI/MixerVCAStrips.swift), between the track
  strips and the master. VCA range is now −90 … +6 dB to match the channel fader the strip uses.
- Model/VCAAutomation.swift (R VCA AUTOMATION), tools/vcaautomation. Never compiled for iPad.

### Sections 6 and 7 completed

- R swipe, momentary M / S, hover values on custom face knobs, app-wide three-finger undo / redo taps, Pencil hover in Tracks and automation lanes (see the requirement rows). Checks: solo (41), twofingertap (20), plus every check covering the touched files. Not measurable on Linux: the gestures on glass, hover on the iPad.

### MS26 CPU (section 18)

- The voice loop now works out each oscillator's pulse-width divisions (0.5 / PW, 0.5 / (1 − PW), 1 / PW, 1 / (1 − PW)) once per 16-sample stretch while the width holds still (no PW glide, no cord into PWM turned up), and only per sample while it moves; a cord destination (PWM A / B, DRIVE, AMP, PAN) whose cords are all at zero skips its per-sample sum. Same expressions, same order: the output is bit-identical. Source: `Stock/MS26/MSMS26VoiceLanes.swift` (`MS26PulseLanes`, `MS26SourceStage.steady`, `MS26VoiceLanes.any`), `Stock/MS26/MSMS26DSP.swift`. Checked by hashing every sample of every factory patch (701) plus INIT before and after: all identical. An 8-note chord: INIT 0.96 → 0.78 %, Silk Chords 1.14 → 0.97 %, Choir Glow 1.18 → 1.11 %; mean over all factory patches 1.16 → 1.04 %. **The 0.25 % goal is not met.** Why: the cost is per group of four voices (one note alone costs 0.34–0.49 %, the same as four), and the group's loop is oscillators, two saturating filters and the amplifier on every sample, already four voices per instruction. Getting to a quarter needs changes that alter the sound (control rate, cheaper saturation, fewer filter stages). Measured on the Linux x86 box only; the iPad's ARM cores have twice the vector registers, so its figure may be lower, unmeasured.

### Spectral editing (section 9)

- An audio clip's menu › Spectral Edit… opens a spectrogram of the part of the file the clip plays (log frequency 30 Hz to Nyquist, 72 dB shown, the faces' dark palette). A box dragged on it is applied with CUT, −12 dB, −6 dB, +6 dB or KEEP ONLY: each channel goes through a 2048-point STFT (hop 512, square-root Hann analysis and synthesis, which add back to the input exactly), each bin is scaled by the box's weight (raised-cosine edges, 10 ms and a sixth of an octave), and only the box's time plus one frame each side is rebuilt; everything else is copied. The result is a new file that only that clip plays, one undo step. Source: `Model/SpectralEdit.swift`, `Model/Session+SpectralEdit.swift`, `Editors/SpectralEditorView.swift`, `UI/AudioClipMenu.swift`. `tools/spectraledit` passed 24 measured lines (0 dB box returns the input within 1e-5; CUT takes a 5 kHz tone in the box down more than 60 dB and leaves a 200 Hz tone within 0.1 dB; −6 dB measures −6 ± 0.2 dB; KEEP ONLY; no edge jump; file ends; spectrogram rows) and its wiring rules; a 10 s stereo box takes 79 ms on the Linux box. Not checked on Linux: the window itself (SwiftUI) and the drag feel; the picture's colours.

### Background export (section 16)

- Export Mix, export sets (stems, mix versions) and immersive exports render while the song stays editable. The render still runs through the live graph with the device paused (AUv3s can't be run twice), so everything the screen would send it waits: `AudioEngine.apply` keeps only the newest song, `post` keeps mixer / tempo / cycle messages in order (playhead moves become where the transport goes back to; play and record are dropped), and the render's end replays the messages then applies the held song, whose apply sends every value that differs from the graph. Things that reach the graph without `apply` / `post` are refused with a message while a render runs: play, record, plug-in parameters (open plug-in faces, AUv3 views included, sit under a veil), live notes (MIDI input blocked), opening or starting another song; autosave waits. Freeze, Bounce in Place, Join and Commit keep the full-screen card: their results replace parts of the song, so editing it underneath them is not offered. Source: `Engine/RenderHold.swift`, `Engine/AudioEngine.swift`, `Model/Session+Export.swift`, `UI/RootView.swift` (`ExportProgressChip`), `UI/PluginWindowView.swift` (`ExportWaitVeil`). `tools/renderhold` (12 lines + 22 source rules) passed. Not measurable on Linux: the iPad export itself with edits during it, and the veil over an AUv3's own view.

### MIDI Transform scale fold and range fold

- The MIDI Transform panel has two folds, applied after Pitch in the same undo step. **Fold to scale** moves each note to the nearest note of the song's key (Scale Lock's rule: ties go down). **Fold into range** moves notes outside a lowest-to-highest range by octaves, so each keeps its note name; a range under an octave sends what can't fit to its nearer edge. Source: `Model/MIDITransform.swift` (`MIDIPitchFold`, `MIDITransform.scaleMask` / `foldRange` / `pitch`), `Editors/MIDITransformPanel.swift`. `tools/miditransform` now compiles the real `MusicScale` and passed its scale-fold, transpose-then-fold, range-fold, name-kept, narrow-range, combined and selection lines. The panel needs an iPad check.

### AUv3 MIDI scheduling and recorded-note playback repair

- AUv3 MIDI FX and instruments now receive events at the unit's absolute render sample time plus each event's block offset. The prior code added offsets to `AUEventSampleTimeImmediate`, which is a sentinel and could schedule events outside the intended block. A bounded, allocation-free ordering pass puts mixed live, clip, controller, and articulation messages in sample order before MIDI FX and instrument delivery. Sources: `Engine/AUv3Host.swift`, `Engine/AudioGraph.swift`, `Engine/MidiTrackPlayer.swift`.
- Playback now ignores an older overlapping same-pitch note's release after a newer onset. Live retriggers write the first note's matching note-off into the recording before the new note-on, preserving both notes. An active take keeps its original MIDI track as the input and drain destination even when the selected track changes. Sources: `Engine/MidiTrackPlayer.swift`, `Model/Session+Record.swift`, `Model/Session.swift`.
- Regression source: `Tests/MIDIKeyboardSelfTest.swift` and `Tests/MIDIRecordTargetSelfTest.swift`. The owner asked to handle test execution; these checks have **not been run** here. AUv3 compatibility, live latency, and audible playback still require a device build and keyboard test.

### Global chord guide and MIDI creation

- Added bounded, validated chord events at absolute beats to the version 2 project model. Existing version 1 songs decode with an empty guide. The ruler shows chord names in a dedicated row, and its menu adds, changes, or removes chords using the existing `ChordShape` catalog. Six key-relative progressions from the supplied examples insert one bar per chord without overwriting existing harmony. Each action uses Session undo/redo. Equal-length marker section swaps now carry chord events with their sections. The ruler can create ordinary editable MIDI from the guide on the selected MIDI track, or add a new instrument track, in one undo step. Source: `Model/ChordTrack.swift`, `Model/ChordProgressions.swift`, `Model/Session+ChordTrack.swift`, `Model/Project.swift`, `Model/ProjectStore.swift`, `Model/ArrangementSectionSwap.swift`, and `UI/TracksRuler.swift`.
- Regression source: `Tests/ChordTrackSelfTest.swift` and `Tests/ArrangementSectionSelfTest.swift` cover corrupt recall, beat boundaries, version 1 decoding, project persistence, edit history, key-relative patterns, MIDI generation, and section swaps. These tests have **not been run** at the owner's request. Apple compilation and device interaction are unverified. Live chord following by other MIDI tracks remains open.

### Three-finger redo in the main editors

- A stationary three-finger tap now calls the existing redo action in the Tracks area, its headers, and the piano roll. The shared `TwoFingerTracker` remains non-claiming so iPadOS can cancel a system gesture; cancellation, a fourth finger, a hold beyond 0.30 seconds, or movement beyond 8 points prevents redo. All three contacts must overlap, including at release. The two-finger undo rule is unchanged. Source: `Editors/TwoFingerGestures.swift`, `Editors/TwoFingerTapEligibility.swift`, `Editors/PianoRollView.swift`, `UI/TracksGestures.swift`, and `UI/TracksAreaView.swift`.
- The official Swift 6.2.3 Linux container passed 19 gesture gate checks in `tools/twofingertap` and parsed the changed UIKit/SwiftUI files. `tools/uicalls` and `tools/typenames` passed. Gesture arbitration with iPadOS system editing and accessibility gestures still needs on-device testing; the shortcut Redo remains available.

### Marker section exchange

- The arrangement ruler can exchange two equal-length sections through a marker's “Swap Section With” menu. `ArrangementSectionSwap` maps the two half-open beat ranges without shifting the intervening song or Song End. The session checks all tracks before editing, splits crossing audio and MIDI regions at section edges, moves their content offsets with each piece, moves automation points and marker labels, and records the change as one undo step. Frozen tracks with audio in either section and clips too short to split are refused. Source: `Model/ArrangementMarker.swift`, `Model/ArrangementSectionSwap.swift`, and `UI/TracksRuler.swift`.
- `ArrangementMarkerSelfTest` covers the beat mapping and invalid ranges; `ArrangementSectionSelfTest` covers clip offsets, automation, refusal, project undo and redo. The official Swift 6.2.3 Linux container ran `tools/arrangementmarkers`: 9 marker model checks passed, the isolated section transformation passed its clip, offset, automation and boundary checks, and source parsing and wiring passed. The full in-app session checks and an Apple build could not run here. Unequal-length section moves and iPad menu interaction remain open.

### Live MIDI direct bypass and six chord progressions

- `SlotNode` now crossfades from an insert's delayed dry path to the direct input when automatic live-path bypass engages. The normal user bypass retains its aligned dry path. A shared render-thread scratch pair preserves the undelayed samples only during the transition, and the steady live path skips insert DSP. The graph's rack latency and compensation plan use zero latency for these automatically bypassed inserts. A change to the automatic bypass state reaches reused nodes through the bounded front-change queue. Source: `Engine/AudioGraph.swift`, `Engine/AudioEngine.swift`, `Engine/RenderAhead.swift`, and `Stock/Series500Insert.swift`. `MonitorSessionSelfTest` covers ordinary versus live bypass with a 128-sample impulse and checks the live graph's reported latency; `tools/livebypass` compiles the actual slot on Linux and passed four impulse and transition checks. The in-app test requires Apple execution. Linux `tools/monitor` passed 42 checks, `tools/latency` passed its DSP suite, `tools/dspsession` compiled the graph and passed its render tests, and `tools/knobdepth` passed 121 rack and 33 stock Dry/Wet sweeps. `tools/rtaudit` measured zero allocations and zero waiting locks through 3,000 offline render blocks with 101 effects. I/O and AUv3 instrument latency still need measurement on an iPad.
- Six original, playable interpretations of the supplied Roman numeral shapes were added to the existing factory MIDI library: i–♭VII–iv, (i–♭VII)×3–v, iii–IV, i–♭VII–v–♭VI, i–♭III–♭VII–♭VI, and i–♭VII–♭VI. They appear in the Trap, Dark Trap, Pop, and R&B folders; the library now has 1,706 patterns. Source: `tools/midipatterns/catalogue.py`, `build_patterns.py`, six generated MIDI files, and `Resources/MIDIPatterns/MIDIPatterns.json`. `tools/midipatterns/check.sh` passed: all 1,706 MIDI files were rebuilt byte-for-byte, checked for unique names and progression shapes within their genres, parsed note-by-note, and read by the app's MIDI parser (36 checks, 0 failed). No iPad playback test was run.

### Automatic low-latency live MIDI route

- Live MIDI input already enters a fixed event ring from CoreMIDI and is drained by the audio callback without a main-thread hop. `AudioEngine` now applies the existing low-latency effect bypass to the selected or armed MIDI track's full output route, even when the separate Low Latency Mode switch is off. `Session+Monitoring` requests at most 64 I/O frames for that route and warns about Bluetooth or AirPlay delay when a MIDI instrument is live. Audio input monitoring still follows the switch. Changes are in `Engine/AudioEngine.swift`, `Model/InputMonitoring.swift`, and `Model/Session+Monitoring.swift`; the Settings explanation is in `UI/SettingsAppPanes.swift`.
- `MonitorSelfTest` covers the independent audio and MIDI policy and buffer request. `MonitorSessionSelfTest` checks that high-latency effects on the live MIDI and master paths are bypassed, unrelated audio effects are preserved, and selection away from MIDI restores normal processing. On Linux, `tools/monitor` passed 42 checks and `tools/latency` passed its DSP latency suite. Hardware output latency, the actual I/O buffer granted by iPadOS, and AUv3 instrument latency still require on-device measurement. Bluetooth and AirPlay transmission delay cannot be removed in DSP.

| Before | After | Why |
| --- | --- | --- |
| Settings implied the switch was required for responsive MIDI | Settings says live MIDI is protected automatically and the switch applies the same protection to audio input | The control's meaning matches the signal path without adding another control or animation |

### Build 26 Apple compiler type fixes

- The uploaded build 237 archive (`source_commit` `db7419d8`) reports three Swift type errors: a `Double` beat divided by an `Int` bar length and two `Int` bar lengths passed to groove capture methods that require `Double`. `Session+ArrangementMarkers.swift` and `Session+GroovePool.swift` now convert the time signature's integer beat count at those boundaries. `tools/arrangementmarkers` and `tools/groovepool` pass on Linux. A new Apple build of this commit is still pending.

### Build 23 PRISM sketch capture compile repair

- The uploaded `DAWBREAKER_23_artifacts.zip` archive reported two Swift compiler errors: `RollGestures` argument order and a weak capture of the `PrismDisplay` value type. The `RollGestures` call on current `main` already has `onTwoFingerTap` before `pinchOwner`. `PrismDisplay.finishSketch` now binds its `PrismEQModel` reference to a local class-typed constant before capturing it weakly for the background fit and main-thread patch edit. The fit stays off the main thread, and the patch edit stays on it. Source: `UI/PrismEQFace.swift`. Full Apple compilation remains pending; no new Codemagic build has been run for this commit.

### Clip Gain and trim live preview

- `RegionView` now looks up its current region during its existing per-gesture redraw. This keeps the audio waveform, clip edges, and Clip Gain fader tied to the non-destructive live model while a gain or trim drag is in progress, without invalidating the entire arrangement. A direct Clip Gain drag keeps the fader visible even if it began on an unselected clip. Source: `UI/TracksRegionView.swift`; `tools/clipgain` checks the live data binding and fader condition alongside the gain law. iPad gesture and rendering verification is pending.

### Piano-roll note hover preview

- The Pencil tool now outlines the exact note a tap would insert at the hovered beat and pitch, including the remembered length and Scale Lock pitch. The preview updates only when its snapped position or length changes, clears for a drag or multi-touch gesture, and never edits the project. Source: `Editors/RollNoteGrid.swift`. Pencil and pointer hover appearance and performance require an iPad run; no test run is claimed for this batch.

### Live MIDI event priority

- A keyboard note is now written to the bounded audio input ring before the Play Surface held-key display takes its separate lock or schedules a redraw. The display updates only for events the ring accepted. Source: `Engine/MIDIInput.swift`. The input-path ordering is statically reviewed; audible key latency still needs an iPad measurement across wired and wireless audio routes, instruments, and AUv3 chains.
- The Projects-page note gate is checked again inside the queue's publication lock. A note that passed the earlier fast check before the page opened can no longer arrive after the page's All Notes Off messages. Release messages remain accepted.
- The CoreMIDI packet parser now reads borrowed packet bytes directly and streams completed messages into the callback's existing batch. The Array copy of every packet and the parser's per-packet result Array are removed from that path; existing Array callers retain their API. `R TRANSPORT BUTTONS` gained a borrowed-versus-owned packet case in `Tests/TransportButtonsSelfTest.swift` for the owner to run. No iPad latency measurement or test execution is claimed for this batch.
- The per-source parser now mutates its dictionary value in place, retaining its pending-message and short-SysEx Array storage between packets without copy-on-write caused by a temporary parser copy. This remains a CoreMIDI callback change, not an audio-render callback change.

### Stereo vectorscope layout lifecycle

| Before | After |
| --- | --- |
| Every UIKit layout pass cleared Polar Level, Polar Sample, and Lissajous, even when their geometry had not changed. | The scope rebuilds its layers and clears the picture only when size, mode, or screen scale changes. A same-size pass preserves the live image. |

- Source: `UI/StereoFieldScope.swift`; the in-app `R STEREO FIELD` check in `Tests/SelfTest.swift` repeats an unchanged layout and verifies that it does not rebuild. The audio feed and DSP are unchanged. Linux `tools/stereofield` verifies the ring, all three projections, and their arithmetic; an iPad run is still required to confirm that the scopes now respond during playback. A visual design review cannot be completed without a running Apple UI, so no rendered result is claimed.

### Sequencer automatic playback regression

- Build 236's `R SEQ AUTO` combined assertion asked `BeatLane.keys` for its default Song mode even though opening the sequencer window puts that lane in Pattern mode while the song stays in Song mode. The fixture now passes the actual window edit mode and still verifies that the clip is quiet, the live step loop plays, the song mode is unchanged, and the arrangement bypass indication is active. Source: `Tests/BeatSequencerSelfTest.swift`. Linux `tools/beatseq` passed 97 grid checks; the session fixture needs device execution.

### PRISM sidechain undo regression

- Build 236's `R PRISM SIDECHAIN SESSION` final undo assertion expected the first track key after the test had already undone that key and replaced it with an input key. The fixture now redoes the track key before switching to the input, then verifies both undo transitions: track → input → track. Source: `Tests/PrismLinearSessionSelfTest.swift`. Linux `tools/prism` passed 153 isolated checks; its CPU probe measured 0.18–1.42% of one core across tested modes on this host. The in-app session assertion still needs an iPad run; this change does not alter sidechain routing.

### Native 500 RACK child modulation and automation

- A 500 RACK face addresses its TRIM child with a transient runtime ID, while the project stores a separate child ID. Modulation now saves the child ID and resolves it to the prepared child `SlotNode` in the audio graph. The same mapping provides parameter ranges, current values, MIDI Learn targets, automation choices, readable labels, and direct child parameter / Dry/Wet control. The render callback uses the existing preallocated modulation plan; the new ID lookup and state decoding run only during project or control work. Source: `Model/Session+Series500Targets.swift`, `Model/Session+MIDILearn.swift`, `Model/Session+Modulation.swift`, `Model/Session+Controls.swift`, `Model/Session+PluginControls.swift`, `Engine/AudioEngine.swift`.
- `R MODULATION` in `Tests/LibraryPagesSelfTest.swift` now checks both IDs, a resolved plan, duplicate refusal, and undo/redo against the native insert layout. It still needs an iPad Full Diagnostics run. Linux `tools/modulation` passed 98 checks, but its isolated harness cannot execute the Apple session or nested audio graph; no device result is claimed.

### Immediate transport and Command tool state

- Space now checks the session's recent Play/Stop intent before the engine device-running flag. A second press during device startup stops the just-requested playback. The existing iPad `R KEYS` session regression covers the two quick presses; device execution is pending.
- A real Command key-down now remains authoritative through pointer snapshots until its key-up, and releasing Command leaves the Tracks toolbar's primary mode selected. The tool-pie diagnostic expects the currently offered Eraser and Clip Gain tools rather than an obsolete list. `tools/cursor` covers pointer snapshots and the pure tool rule; the iPad session regressions still need a new run.
- Shift-V and opening an editor now hide only floating pop-up windows. The Plug-ins dock, including Quick Track, retains its state; session regressions and the code guide now agree on that behavior. Apple UI execution is pending.

### Stamp Chord and drag-select diagnostics

- Picking a chord in the piano roll now activates Stamp immediately and keeps it as the Command alternate once Pointer is restored; the menu and `R STAMP` session test use that same behavior. The `R DRAG-SELECT` empty-space fixture now uses beats 6.25–7.75, which are actually between the second track's clip ending at beat 6 and the next clip starting at beat 8. Both session checks require an iPad run.

### Sequencer and MIDI record-point diagnostic reconciliation

- The sequencer Scale Lock check now verifies that drum step pitches remain at their pad address while the piano roll's scale mask remains active, matching the existing lane editing rule. Record MIDI to Track Here checks now use the stock processor's current “ARPEGGIATOR” display name. These change the iPad session assertions, not the audio engine; a new device run is required.

### Built-in app project migration diagnostics

- The iPad migration fixture now checks the current native insert layout: legacy Console E instances and their automation are removed while unrelated 500-series modules survive in the native 500 RACK state; Red Clip keeps its Audio FX position, instance ID, Dry/Wet and sound; an old 500 RACK AUv3 becomes a native insert containing the same modules in order. The conversion's unsupported-state guard remains under test. Source: `Tests/BuiltInAppsSelfTest.swift`; the pure converter is covered by `tools/builtinapps`. Apple project migration execution is pending.

### Project recall with native 500 RACK

- The full-song recall fixture now addresses the 500-series module through its native 500 RACK insert and runtime child ID, then verifies the saved child state after reopening. Red Clip is located in Audio FX. This preserves the original round-trip assertions for module parameters, Dry/Wet and Red Clip's own face; Apple session execution is pending. Linux `tools/projectrecall` verifies the pure view and decoder rules.

### Channel-strip copy and GLOW diagnostic fixtures

- The channel-strip copy/paste fixture now uses two ordinary Audio FX inserts in the correct quick zone, so it checks two distinct copied plug-ins, trim, undo and patch loading without invoking legacy 500 RACK migration. GLOW's MODE assertion checks the active face's two distinct lever poses or legacy angles. These are in-app checks pending the next iPad run; no audio processor changed.

### Mixer slot reorder and expandable Audio FX diagnostic

- A mixer plug-in slot dragged to the far end could land one slot early. The shared reorder plan clamped the moving slot exactly onto the last slot's midpoint, then treated that tie as before it. The plan now resolves midpoint ties in the drag direction, preserving upward moves and the separate edge-based FX rack rule. `tools/quickreorder` passed 496 checks including forward/reverse boundaries; `tools/pluginslots` passed 61 rule checks.
- Full Diagnostics' slot-drop fixture still treated eight Audio FX as a hard limit. The current rack adds slots beyond eight, so the fixture now checks an actual cross-track copy into a filled initial chain, its preserved original and expanded storage, and paste at the end of the expanded chain. The device session tests are written but have not run here. This does not clear other build 236 failures; they need a new Full Diagnostics run tied to the app's source commit.

### MIDI Groove Pool

- MIDI clips now have a Groove Pool menu to extract a sixteenth-step timing/accent template from the clip as heard, apply a saved template to the selected MIDI clips, or remove a template. Audio clips can also extract a template from detected transients and 20 ms onset peaks; analysis runs on a background queue in overlapping eight-second chunks with a bounded 4,096-onset result. Templates are saved in the project and bounded to 64; recall sanitizes damaged values and duplicate names/IDs. A full pool appears in native 16-item submenus. Capture, application and deletion are undoable. Applying a template writes any active region quantize timing first and switches that grid off so it cannot erase the new groove; the other playback rows remain. The audio callback has no new work. Source: `Model/GroovePool.swift`, `Model/AudioGrooveAnalysis.swift`, `Model/Session+GroovePool.swift`, `Model/Project.swift`, `UI/RegionParameterMenu.swift`, `UI/AudioClipMenu.swift`. `tools/groovepool` covers timing, accents, audio onsets across a chunk boundary and a trimmed region, phase, strums, bounds and persistence. Audio onset feel and the iPad menus still need device validation.

### Arrangement markers

- Named markers now live in the project model and use the shared ruler `BeatMap`. A secondary click or two-finger tap on the ruler adds a marker at that fractional beat; clicking a marker's flag offers navigation, rename and removal. The ruler menu also lists saved markers in groups of 16 for navigation. Add, rename and removal use the session undo funnel. Recall bounds the count to 256 and sanitizes invalid positions, duplicate IDs and names. Source: `Model/ArrangementMarker.swift`, `Model/Session+ArrangementMarkers.swift`, `Model/Project.swift`, `UI/TracksRuler.swift`. `tools/arrangementmarkers` passed five value/persistence cases and source wiring. The iPad ruler menu and rendering need device verification; section rearrangement remains open.

### Full Diagnostics build 236 baseline

- The owner supplied a completed iPad run for 0.236.0: 6,910 of 6,950 checks passed in 49.784 s; 40 failed. The reported I/O buffer was 10.667 ms at 48 kHz, output latency 5.833 ms and live input latency unmeasured. The report lacks a Git hash, so the remaining failures cannot be attributed to a precise source revision. The previous build 234 baseline had 67 failures; 27 of those messages are absent from this run. Export clamping, modulation, windows, mixer stalls, shortcuts and several rack/slot and sequencing tests remain red. A fresh device run is needed after fixes; source checks alone cannot clear them.
- The current Get Started catalog has now gained written Console E and 500 RACK descriptions. Its iPad session assertion was updated to inspect the module inside the saved `Series500InsertState` in the Audio FX chain; it had checked the old `efxLoaded` storage even though the insertion path now creates a native 500 RACK insert. The Linux catalog check includes both real type IDs and passed 76 checks. The two iPad failures remain unverified until a new run. The current `TPDFDither.apply` source was also compiled and probed with the report's ±1.5 input; it returned 0.9999695 and −1.0. That does not explain the iPad export failure, so export remains open for exact-build investigation.
- Codemagic's generated app Info.plist now embeds the checkout's 40-character Git revision and checks it again in the archived app. Full Diagnostics includes that revision as `sourceCommit` when available; Swift Playgrounds reports simply omit it. A local `DAWBREAKER_BUILD=237 python3 xcode/generate.py` run produced version 0.237.0 and a plist revision matching `git rev-parse HEAD` at generation time. Apple archive and installed-app JSON still need Codemagic/device verification.

### Full Diagnostics build 238

- 0.238.0 (source 7d490a0): 7,017 of 7,033 passed in 29.0 s at 44.1 kHz; 16 failed. A previous run had stopped at stage 90 (LibrarySearch); this run completed that stage, and no crash log came with the stop.
- Fixed in code: BUILT-IN APPS (reproduced on Linux once tools/builtinapps took ParameterID's keyed-JSON conformance as the app has it: `"parameters":[]` failed the whole rack; RackModule now reads both layouts). PERF / FREEZE (measured on Linux: ECHO's slot sleeps 9.1 s after its input stops, the stress warmup allowed 4.45 s; the warmup now settles until every quiet slot sleeps, 20 s cap, so a slot that never sleeps still fails). EXPORT clamp rewritten without min/max; not reproducible on Linux, the check now prints the values.
- Stale expectations updated: ROLL AUDITION (release-first order from 7d490a0), MIDI CONTROLS count-in (the retrigger check reused the inbox), TRACK WINDOWS (FX rack opt-in since d7cc17f), PRISM EQ (Red Clip opens its window since 1734505), COPY DRAG (promoteLegacy500 wraps bays), ROLL TWO-FINGER (global shield frames from the Settings window).
- PROJECT RECALL duplicate: the check read the song's last track (VOX) instead of the copy, which goes right below the original; fixed.
- Still open, now reporting detail: PROJECT RECALL off / AUV3, MONITOR and MIDI LATENCY live MIDI bypass. They need the next device run.

### Q-Sampler slice diagnostic

- The build 234 Full Diagnostics slice check still played C#3 after the owner-approved default slice keyboard mapping moved to C1. It now derives both the second-slice and out-of-range notes from the patch's `sliceStartKey`; the current C#1 mapping is also covered by the compiled `tools/sampleslices` voice test. Source: `Tests/QuickSamplerSelfTest.swift`, `Tests/QSSlicesSelfTest.swift`. The full in-app diagnostic check still needs an Apple SDK run.

### RESONANCE project key follow

- RESONANCE now has a FOLLOW PROJECT KEY control in its NOTES face, using the same saved and undoable key-follow path as PITCHLINE, TUNE and KEYMAP. New instances take the project's root and scale; a manual ROOT or SCALE change turns following off. Older saved RESONANCE patches without the switch migrate to an explicit off state and keep their tuning. General factory presets retain manual tuning and the follow choice; scale-specific presets set the switch off so their named scale remains audible. Source: `Engine/Kit/ResonanceDSP.swift`, `Model/ProjectKeyFollow.swift`, `Model/StockFactoryPresets.swift`, `UI/EffectFacesResonance.swift`. `tools/projectkey` passed 25 cases including every project scale, new instance and legacy recall; `tools/factorypresets` covered general and scale-specific preset recall; the RESONANCE DSP runner passed its pitch, ring, level and CPU checks. Apple UI build and patch recall still need device validation.

### Live MIDI keyboard latency and Intelligent Cursor

- The selected MIDI instrument now joins the live graph even when it is not record armed. Its Internal MIDI chain root is included. Plug-in delay compensation no longer inserts a connection delay on this live path; Low Latency Mode bypasses high-latency inserts along that path (including auxes and master) and requests the 64-frame buffer while keys are played. The graph refreshes only when selection enters, leaves or changes a MIDI destination. Source: `Engine/AudioEngine.swift`, `Model/InputMonitoring.swift`, `Model/Session+Record.swift`, `Model/Session+Monitoring.swift`. `tools/monitor` passed 41 pure-rule checks; the in-app graph bypass/compensation checks are written in `Tests/MonitorSessionSelfTest.swift` but have not run without Apple SDK. `tools/latency` passed its stock DSP checks. Bluetooth/AirPlay, instrument attack, AUv3 latency and hardware output latency still require an iPad measurement.
- The mixer no longer suppresses cursor hover claims. Its faders and knobs show their own shapes; the editor's secondary tool remains confined to editing surfaces. Intelligent is the default cursor mode for the new `cursorMode.v2` setting, replacing the former fixed default while retaining Fixed as a choice. Existing clip and note hit rules continue to provide both trim edges and the pressed shape. Source: `UI/CursorEngine.swift`, `UI/ToolCursor.swift`, `UI/RootView.swift`, `Model/CursorRules.swift`, `Model/Settings.swift`. `tools/cursor` passed 630,851 rule cases and its source checks. iPad pointer rendering and mixer hover performance require device verification.

### Console E face-feed verification

- The Console E Linux runner attaches the same `DisplayFeed` the face uses to a processing `ConsoleEChannelDSP` and verifies compressor gain reduction, gate gain reduction and overload arrive in their separate meter slots. It also measures the reduction against the actual processed audio. The face checks for new readings every 200 ms while resting, but its old 32-bucket feed retained a brief peak for only about 267 ms; a delayed UI frame could miss it. The feed now keeps 128 fixed buckets (about one second, 4 KiB) and records only while the face is attached. `tools/consoleeface` passed its DSP, LED threshold, layout, delayed-wake, bounded-history and CPU checks (0.99% of one Linux core in this run). The compressor and gate are optional and off until their `CMP IN` or `GATE / EXPAND` controls are enabled; their mode lamps show switch state, while the two GR columns show actual audio reduction. iPad face behavior still requires device verification.

### MIDI Transform velocity curves

- The existing MIDI Transform panel now applies absolute first-to-last velocity curves to selected notes or the whole region, with Linear, Ease In, Ease Out and S Curve shapes. Chord notes at one beat share a velocity; the separate velocity offset follows the curve. The existing Session edit keeps the operation and joined-clip updates undoable. Source: `Model/MIDITransform.swift`, `Editors/MIDITransformPanel.swift` and `Tests/RollJoinSessionSelfTest.swift`.
- The production model passed `tools/miditransform` on Linux for endpoints, selected scope, same-beat notes, curve shapes, clamping, combined timing and persistence. The in-app joined-clip Undo check is written but requires Apple compilation and a Full Diagnostics run. The panel's touch layout still needs an iPad check.

### Piano roll two-finger cancellation

- A cancelled UIKit touch is no longer eligible for the piano roll's two-finger Undo, even if the other finger ends normally afterward. The tracker carries the cancellation through the gesture; `TwoFingerTapEligibility` checks it. `tools/twofingertap` now passes nine cases including cancelled touches. The changed Swift files parse on Linux; actual iPad gesture arbitration remains a device check.

### Build artifacts 22 and 23 archive repair

- Both supplied archives run `MARKETING_VERSION=0.236.0 CURRENT_PROJECT_VERSION=236` and report the same Apple compiler errors. The piano roll now passes `RollGestures` arguments in declaration order. PRISM EQ's SKETCH fit no longer weakly captures the `PrismDisplay` value type; it clears the preview on release, fits off the main thread, and applies to a live model on the main queue. An unused `Session+Tracks` binding from Commit to Audio was also removed.
- Linux `swiftc -frontend -parse` passed for all 932 Swift sources; `tools/uicalls` checked 903 app files with zero call errors, `tools/typenames` found no top-level clashes among 3,354 declarations, and `tools/names` found no forbidden names across 7,508 files. `tools/twofingertap` passed eight cases, `tools/prism` passed, and `git diff --check` passed. The changed files stay in their existing Editors, UI and Model directories. These checks cannot prove an Apple SDK archive succeeds. The archive's previously reported KeyEquivalent, HeldKeys and YouTubeKit warnings were addressed in the preceding batch and need a new Apple archive to verify.

### Build artifact 19 review and iOS 16 warning fixes

- The supplied `DAWBREAKER_19_artifacts.zip` contains an archive log with `MARKETING_VERSION=0.236.0` and `CURRENT_PROJECT_VERSION=236`. Its Prism EQ optional-model compile error is already corrected on `main` by `01b67161`; the older artifact 14 Flashback subscript error was corrected by `21d636f1`. Neither historical failed archive proves this branch compiles on Apple SDK.
- The same archive reported app warnings from comparing `KeyEquivalent` values on an iOS 16 deployment target and capturing a non-Sendable `HeldKeys` object in a notification observer. `UI/Shortcuts.swift` now switches on the key character and `Tests/SelfTest.swift` compares a Sendable object identifier; the shortcut serialization assertion runs in Full Diagnostics on Apple. The vendored YouTubeKit async completion handler is now marked `@Sendable` to match URLSession's callback. Linux strict-concurrency typecheck of that source passed with FoundationNetworking, and `tools/shortcuts/check.sh` passed. Apple recompilation remains pending.
- Codemagic's TestFlight artifact bundle now includes `build-info.txt` with selected marketing version, App Store Connect build number and Git commit. The artifact upload sequence is independent of the app's build number. `tools/codemagic/test_build_numbers.py` covers the selection and metadata wiring.

### Batch MIDI Transform

- Added the piano roll's MIDI Transform panel for one undoable pitch, timing (960 PPQ ticks), duration and velocity edit of selected notes or every note in the editing region. Joined MIDI clips use the existing `RollJoin` split path, and unrelated probability and ratchet data remains on each note. Source: `Model/MIDITransform.swift`, `Model/Session+Notes.swift`, `Editors/MIDITransformPanel.swift`, `Editors/PianoRollView.swift`.
- `tools/miditransform/check.sh` compiled and ran the production model on Linux: selection, all-note scope, all four dimensions, bounds, note identity, performance metadata and JSON persistence passed. The in-app `R MIDI TRANSFORM` joined-clip and undo checks were added to `Tests/RollJoinSessionSelfTest.swift` but still need an Apple SDK/device run. Native UI layout and interaction remain unverified here.

### Live edits, MIDI repeats and the build 234 device run

- The new iPad evidence supersedes the earlier report's pending full run. See [the 67 individual failures](DIAGNOSTICS_BUILD_234.md). The device completed the suite. Reproduction on the candidate build and hardware latency, listening and frame pacing remain open.
- Clip Gain now activates from the Tracks and audio editor toolbars and keeps the fader on screen at the left edge. The lane and editor consume the current region on a drag tick. Clip and note trims follow unsnapped pointer travel and snap on release. See `TracksLane.swift`, `TracksRegionView.swift`, `AudioEditorView.swift`, `RollNoteGrid.swift` and `Session+Regions.swift`.
- Exact spot placement, audio source slip and adjacent shuffle are in the clip context menu. The bar-number ruler accepts a double tap to cycle the marquee or the span of selected clips. These actions use the project's edit history.
- The roll exposes per-note probability, pass conditions, repeat division and a first-to-last repeat velocity ramp, including 1/32 triplets. The plan expands repeats off the audio thread. The Capture key can merge notes and controllers into a selected MIDI clip, including a trimmed loop. See `Regions.swift`, `MidiTrackPlayer.swift`, `PianoRollView.swift`, `ClipPlacement.swift` and `Session+Flashback.swift`.
- Commit to Editable Audio is now present in the track action menu. It renders the selected track off the audio thread to a new audio region and records the track conversion as one undoable edit. The freeze standalone regression fixture now avoids shadowing Accelerate's `all()` function; `tools/freeze/check.sh` passed 54 checks. Measured frozen render CPU was 0.002% of one core for one track and 2.136% for 1,000 tracks (48 kHz, 256-frame blocks).
- Piano roll two-finger tap now invokes the existing undo stack. The shared tracker accepts only two direct touches with at most 12 points of travel and a 350 ms maximum duration; scroll, pinch and long-press paths remain unchanged. `tools/twofingertap/check.sh` passes 8 threshold and rejection cases. Three-finger redo and Pencil hover remain open; the gesture still needs iPad feel/conflict verification.
- The Build 234 drum-extraction failure was reproduced against its synthetic fixture: the detector reported a weak low-frequency transient about 48 ms before each snare as an extra kick. Extraction now finds onset peaks before classification and drops a weak low-only peak when a much stronger mid-band onset follows within 70 ms. `tools/drumonsets/check.sh` passes 7 evidence/filter cases. The full Accelerate-based `R EXTRACT DRUMS` runner still needs Apple SDK/device verification.
- The Build 234 `R KEY DETECT` readout showed `F NAT` for the explicit standard minor scale. `MusicScale.shortName` now returns `MIN` for `minor`, so clip and project key labels use the same abbreviation. The actual `Scales.swift` compiled in a Linux fixture and its minor, major and harmonic-minor abbreviations passed; the in-app analysis check still needs an Apple SDK run.
- The Build 234 `R 500 PRESS` square-versus-sine failure traced to a 0.5 ms mean-square detector that followed a 200 Hz waveform's peaks. PRESS now averages mean square for 5 ms, with its user ATTACK and RELEASE still applied to the gain voltage. A Linux probe compiled the actual `DAWEnvelopeFollower`, `GainSmoother` and `GainComputer` source and measured 18.20 dB reduction for the sine versus 20.24 dB for the square at the fixture settings. The full `R 500 PRESS` module assertion and transient listening still need Apple SDK/device verification.
- The Build 234 `R PERF` settled-send assertion reused a channel left with `postFaderSilent` true by its preceding mute case, then manually wrote samples and expected the default Post Pan send to add them. The fixture now selects Pre Fader for those new source samples. `SendModeSelfTest` separately covers Post Pan; the revised in-app fixture needs an Apple SDK run.
- The Build 234 TRIM and 50% Dry/Wet checks measured the maximum starting only 4,096 frames after a newly enabled rack insert, during its host bypass crossfade. They now measure after 24,000 frames. The Dry/Wet expectation now uses the shared `MixLaw` (2/3 wet at the middle of the control) instead of an obsolete linear average. These are diagnostic fixture corrections; the full offline engine assertions still need an Apple SDK run.
- The Build 234 frozen stress run counted 28 of 32 quiet plug-ins asleep. Its five-second warmup let quiet fixture regions play and then ended before FIELD's 5.1-second tail plus the engine's two-second sleep wait had elapsed. The warmup now follows the latest fixture region end and the maximum installed tail, with a quarter-second margin; the 32-asleep assertion remains in place and needs an Apple SDK run.
- FINISHER's four Exciter Mix controls had a linear amplitude map while the other stock mix controls use `MixLaw`. The targeted rendered-audio `tools/knobdepth/check.sh` stock sweep initially failed all four at 25% and 50%; after using the shared curve it passed all four. `tools/finisher/check.sh` also passed all its DSP checks, measuring 1.69% of one core with every module active and 0.58% as loaded in its Linux fixture. The change computes four curves per processing block and adds no render-thread allocation. iPad feel and listening remain pending.
- Build 234 follow-up includes a scoped 120 BPM clock for the offline rhythmic fixtures, exact-unity balance, more opaque Graphite panes and corrected fixtures for context-menu geometry, explicit MIDI selection, optional rack presentation, factory-chain round trips, compare-with-opened and global bypass. All 67 outcomes still require comparison on device.
- Linux checks include clipgain (71), cliptrim (32), regionquantize (39), waveform (35), timeline (86), theme (79), kit (312), flashback (60), stepinput (34), cycle (51) and modulepresets (11,950). Counts describe the individual runners. The waveform, fader, and cursor were reviewed at source and still need a rendered iPad test.
- Pinned full upstream skill directories and licenses are in `.agents/skills`. The project-specific SwiftUI and Design Review sources are `write-swift` and `ui-review`.

### Batch 36 (2026-12-02): sections 17–19, engine audit, acceptance and regression runs
- R BYPASS CLICKS added to tools/rtaudit: every one of the 101 built-in effects is bypassed and
  brought back on a 220 Hz sine; the largest sample step during the 30 ms fade must stay within
  the steady signal's own step + 0.005. Result: 0 of 101 click (closest: JAZZ AMP 120, 0.003
  inside the bound). Switched hard with the fade skipped, 46 of 101 would click, so the test can
  see a click.
- Audit runs (all passed on the Linux box, 2026-12-02): rtaudit, dspsession, cpu, memory,
  memoryfx, latency, signalflow, solo, fxbypass, meters, waveform, idlemotion, frame,
  windowisolation, lagfinder, diagnostics, perf, multicore, projectrecall, projectversions,
  samplereference, fileloading, importlimits, exportset, bounceinplace, auv3presets,
  modulepresets, factorypresets, timeline, snapzoom, trackpad, cliptrim, clippaste, crossfade,
  plugindsp, emulation, studiofx, scorch, shapeshift, supersampler, vintagecomp, truepeak,
  loudness, hush, spectralpress, prism, modulation, automationwrite, automationcurve, mixgroups,
  templates, mp3, vintageeq, pitchline, immersive, uicalls, names.
- No source change to the app in this batch.

### Batch 35 (2026-12-02): section 17, damaged project recovery
- A song file that fails to decode opens its newest readable backup or version (found by the
  song's name, since the damaged file's id can't be read), skipping damaged backups.
- Limits: a file that decodes but holds wrong values isn't detected. Recovery needs at least
  one earlier Save of the same song made with this build (backups started in Batch 30).

### Batch 34 (2026-12-02): section 17, audio-thread audit
- New R RT AUDIT (tools/rtaudit): counts every heap allocation and waiting mutex lock the render
  thread makes, with all 101 built-in effects in the real graph, through parameter changes,
  bypass on / off, fader, pan and mute moves and transport stop / start.
- Found: the shared reverb tank (Engine/DSPKit.swift › ReverbTank) built two new arrays per call
  of set(feedback:damp:), which the reverbs call every block: about 25 allocations per block per
  reverb in the session. Fixed by walking the lines in place (same arithmetic, same output).
- Measured after the fix (Linux box): 0 allocations and 0 waiting locks in 3,000 blocks at 64
  and 256 frames and 1,000 blocks at 1024 frames.
- Not covered by this run: AUv3 plug-ins (out of process, not on Linux), MS26 / Red Clip /
  BreaKing / SUPER SAMPLER and the other stock instruments the dspsession recipe doesn't compile,
  the device callback's own code in AudioEngine.swift (AVFoundation), and multi-core render
  workers. Those stay covered by their own checks' rules, not by a counted run.

### Batch 33 (2026-12-02): section 16, sample tags, filters and similar-sample search
- Filters by type, genre, key (or the song's key), tempo (or the song's), length and your own
  tags, typed text or not; your own type, genres and tags per sound; Find Similar Sounds.
- Similarity is measured, not guessed from names alone: each sound's analysis now also keeps
  eight timbre numbers (length, level, attack, sustain, zero crossings, low share, high share,
  movement). Measured on this box: ranking 40,000 sounds 12 ms on the Library's worker, one
  20-second sound's timbre 6 ms on the analysis worker.
- Limits: type and genre come from names and folders (an unnamed sound has none until you tag
  it); timbre is a small hand-built measure, not a trained model, so "similar" means close in
  those eight numbers plus the facts above. Sounds analysed before this build get their timbre
  the first time Find Similar needs it. At most 60 sounds are measured per search.

### Batch 32 (2026-12-02): section 16, automatic crossfades
- Settings › View › Automatic Crossfades (Off by default, so existing editing is unchanged):
  a move, nudge, copy, paste or trim that leaves an audio clip meeting or overlapping another
  gives the pair a crossfade of the chosen length, in the same undo step. Built on the existing
  crossfade (overlap plus equal-power fades), so nothing new runs on the audio thread.
- Limits: the length in beats is taken from the song's main tempo (a tempo change at the join
  makes it a little longer or shorter than the chosen milliseconds). Clips dropped in from the
  Library or recorded next to another don't get one (only the edits above apply it).

### Batch 31 (2026-12-02): section 16, command palette and custom shortcuts
- ⌘K opens a searchable list of every working shortcut and the project menu's commands; each
  runs through the same path as its keys.
- Every listed shortcut can now be assigned other keys in Settings › Keyboard Shortcuts (kept
  on this iPad, by name). The window reserves physical ⌘Q inside the app, even when Quick
  Quantize is assigned a different chord, so it cannot quit the app.
- Limits: the palette's ↑ / ↓ keys are SwiftUI key shortcuts beside a focused text field; not
  yet tried on an iPad keyboard. Changes are per iPad, not per song.

### Batch 30 (2026-12-02): section 16, export sets, versions, backups, packages
- Already built: project templates, track presets (patches and track stack patches), recently
  used plug-ins (Quick Track), plug-in and Library favourites, autosave with crash recovery,
  atomic project writes (temporary file then swap), missing-file recovery (OFFLINE clips,
  Relink, Find Offline Sounds in Folder), sample-rate conversion on import and export
  (converter in Engine/AudioClips.swift and Engine/DubEncoder.swift).
- New: stem export, batch export in several formats, one export per mix snapshot; rolling
  backups on Save and named versions; Collect and Save; project packages (export and import).
- Limits: stems are rendered one after another in full (a 20-track song is 21 renders). A
  package leaves out sounds a sampler references outside the app (Ref-<id> names); they stay
  references. Renders still cover the screen while they run (background bounce is not built:
  an edit mid-render would change what is being rendered).

### Batch 29 (2026-12-02): section 15, BreaKing pad outputs
- Each BreaKing pad has an Output: Main (BreaKing's own output) or any aux in the song. A routed
  pad plays alone into that aux after its level, pan and insert, past BreaKing's bus and master.
  An aux that is deleted sends the pad back to Main. Kits and presets keep the routing.
- The multi-output path already in the engine (StockMultiOutput, unused since the kit
  instruments that had it were removed) carries it; BreaKing's routes are read live from its
  face, since its own state is only written to the song on save.
- Measured on the Linux box: 0.75 % of one core with every pad in the mix, 1.5 % with every pad
  on its own output. The difference is the faceplate's bus and master running on silence
  (denormal tails, which the iPad's audio thread flushes to zero). Not measured on an iPad.
- Q-Sampler's slice mode has no separate outputs (its slices are one voice engine's notes).
- Limits: like BreaKing's other face edits, a pad's Output is not an undo step. Freeze and
  Bounce in Place of the BreaKing track render its main output only; pads sent to an aux are
  in that aux.

### Batch 28 (2026-12-02): section 15, sampling
- Audit of Q-Sampler against the list: transient, beat-division, equal and manual slicing,
  sensitivity, zero-crossing snap, Follow Tempo stretching, BPM and key detection, sixteen
  typing keys (Map to Keys), C1 start key and the link import were already built.
- New: per-slice reverse, slices to MIDI (region and drag-out MIDI file), Trim Silence; the
  gain optimizer is the normalizer (non-destructive, −1 dB peak).
- Drum engine (BreaKing): velocity layers, round robin, choke groups, per-pad TUNE (±24 st),
  DECAY, LEVEL, PAN, FILTER, REVERSE and the SAMPLER window's envelopes, and classification of
  imported sounds by folder and file name, were already built; the short names are added here.
- Stem separation: built (HTDemucs, off the audio thread), unchanged.

### Batch 27 (2026-12-02): section 14, groups, VCA faders and snapshots
- Groups with links (Volume, Pan, Mute, Solo, Arm, Sends), relative moves, ⌥ to move one
  channel alone; VCA per group scaling members after their faders without moving them;
  snapshots of the whole mix with one-step recall. Model/MixGroups.swift (pure rules, R MIX
  GROUPS), Model/Session+MixGroups.swift, UI/MixGroupsPanel.swift, tools/mixgroups.
- The VCA rides the mute/solo smoother (10 ms), so it is click-free and costs nothing extra per
  sample. VCA automation lanes and a VCA strip in the mixer followed on 2026-12-08 ("VCA automation and VCA strips").
- Plug-in drag-copy between channels was already built (Shift-drag, Model/CopyDrag.swift).
- Never compiled for iPad; the panel's layout and the strip label are untested on a device.

### Batch 26 (2026-12-01): section 14, automation modes and curve shapes
- Correction: the table below said Read / Touch / Latch / Write were built. Only OFF, READ and
  LATCH existed, and LATCH wrote points only while a control moved (nothing held after letting
  go). TOUCH, WRITE and TRIM are new here, and LATCH now holds its last value to the stop.
- Writing passes: `AutomationPass` per channel and target, stepped from the display clock
  (`AudioEngine.displayTick`), so the lane is written to the playhead while the control is still
  too. A lane being written is left out of the engine's plan (`suspendedAutomation`), so the
  control's own value sounds; TRIM keeps playing its lane, so a trim is heard on the next pass.
  Controller touches end after 0.5 s still. Cycle laps end the lap and begin the next.
- Shapes: S segments (`AutomationPoint.sCurve`, `AutomationCurve.sCode`, two mirrored
  half-bends) and the lane menu's Shape › (Straight, Exponential, Logarithmic, S-Curve).
  Linear and exponential already existed as bends.
- Checks: tools/automationwrite (new, R AUTOMATION WRITE: TOUCH, held values, LATCH, WRITE,
  TRIM, range, own points, cycle laps; 8 wiring rules), tools/automationcurve (S and shapes).
  Never compiled for iPad; ride feel and the frame-rate cost of writing are untested on a device.

### Batch 25 (2026-12-01): section 13, auxes, the master and the SIDECHAIN source
- Found while auditing: the graph built automation and modulation plans for auxes and the master
  but never ran them, so their automation lanes were silent. Both now run (aux: automation and
  modulation front before the rack, strip after; master: the same before its rack and fader).
- SIDECHAIN source: `ModSource.keySource`; `ModRack.keySources` (routed only, each once) get
  sidechain taps; the plan reads each key's peak per block; `ChannelEntry.modKeySources` joins
  the late-track dependencies. tools/modulation 96 (adds SIDECHAIN behaviour, keys, saving) and
  8 wiring rules.
- Rings, the Modulate menu and drops on stock faces' knobs (`FaceModulation` on `FaceValueKnob`,
  from the instance's slot and `channelHolding`), the track header's Volume (ring on the fader
  law through `ModulationRing.position`) and Pan, mixer Pan and send knobs. Drag: a modulator's
  name drags a text payload (`ModulationDrag`), a knob's `modulationDrop` connects it on the same
  channel. Never compiled for iPad; drag-and-drop between the window and a plug-in window is
  untested on a device.
- Not covered: the vintage hardware faces (VINTAGE EQs, compressors) draw their own knobs and
  have no ring or drop; CONNECT reaches them (every kit parameter edit calls learnTouched).
  500-series module faces: not checked.

### Batch 24 (2026-12-01): section 12, vintage compressor audit across rates and the GR meter
- tools/vintagecomp gains EVERY UNIT AT EVERY RATE: OPTO, FET, VCA, BUS COMP and RED COMP at
  44.1 / 96 / 192 kHz against 48 kHz (steady reduction ± 0.5 dB; attack and release to 63 %,
  read off the meter every sample, ± 10 % + 2 samples) and each unit's GR meter against the gain
  change actually heard (± 0.5 dB). All 20 lines pass with no DSP change: reductions identical to
  0.01 dB, releases within 0.3 %, meters equal to the heard drop to 0.1 dB. The FET's fastest
  attack (≈ 60 µs) is 2–3 samples, so its spread across rates is sample resolution.

### Batch 23 (2026-12-01): section 12, SPECTRAL PRESS and the vintage EQs at 44.1 / 48 kHz
- SPECTRAL PRESS: stand-alone spectral compressor (per-bin DOWN / UP, TILT, RANGE, SMOOTHING,
  FOCUS, STEREO / L·R / MID·SIDE, DELTA, MIX). tools/spectralpress (14 lines, all pass): ratio
  0.334 dB/dB at RATIO 3, RANGE 6 → −6.00 dB, a quiet tone beside a pressed one untouched,
  UP lifts 20 dB under by 10.3 dB and leaves 55 dB under alone, result + DELTA = input
  (−139 dB), 0.86 % CPU. Fills "Spectral compressor" (was Partial: PRISM SPECTRAL only).
- Vintage EQ audit, new SAMPLE RATES section: the same top-band boosts at 44.1 / 48 kHz against
  96 kHz. Found: TUBE HIGH BOOST missed by 3.2 dB (8 kHz, 44.1 kHz), HIGH ATTEN by 7.4 dB (12 kHz),
  CONSOLE 7.2 kHz bell by 1.45 dB (16 kHz); GRAPHIC (already 2x) passed. Fix: TUBE program
  network and the whole CONSOLE channel at 2x below 80 kHz; worst misses now 0.13 / 0.21 / 0.02 dB.
  Also found: the CONSOLE channel top (40 kHz Butterworth, matched form) lifted 0.7 dB at 16 kHz
  at 96 kHz; within an octave of Nyquist it is now the pre-warped form (−0.01 dB at 20 kHz,
  −3.01 dB at 40 kHz). The latency check now plays an impulse and finds it at the declared
  latency for every unit at 44.1 / 48 / 96 kHz. TUBE 1.57 %, CONSOLE 0.84 % CPU.

### Batch 22 (2026-12-01): section 12, dynamics matching (FINISHER REFERENCE)
- FINISHER: reference import and a REFERENCE loudness target. Dynamics are momentary spread
  (400 ms, P90−P10 of gated blocks) and LRA (3 s, Tech 3342 gating); the match runs FINISHER's
  own chain over LISTEN's 10 ms steps rather than a rule of thumb. First version fed each step's
  peak into the detector and over-predicted GLUE by 0.7 LU; now LISTEN records the detector's own
  level (it hangs only on the sound), and prediction and real chain agree within 0.2 LU.
  tools/finishmatch (11 lines, all pass): dense reference within 0.4 LU loudness and 0.5 LU
  spread; loud (−9.6 LUFS) reference landed at −9.6; the mix as its own reference changes
  nothing; a more open reference leaves GLUE off; LISTEN's steps equal the offline ones.
  Known limit: GLUE sits before the gain at a fixed threshold, so on a very quiet mix (peaks
  near −18 dBFS) it can't make the sound much denser; the match then says how far it got.

### Batch 21 (2026-12-01): section 12, LOCKSTEP (phase and timing alignment)
- LOCKSTEP: automatic alignment against a sidechain KEY. ANALYZE: phase-weighted analytic
  correlation finds the lag (sure under unrelated noise), the plain analytic correlation refines
  lag and turn to what sums best (so a phase turn can't move the peak, and the turn is exact in the
  frequency domain). DSP: Lagrange fractional delay, Kaiser 90° filter (first 127-tap version only
  turned above ~200 Hz and was replaced before landing). tools/lockstep (14 lines, all pass):
  latency exact, DELAY within 0.043 samples, lags within 0.03, flips and turns within 0.01°,
  under 0 dB unrelated noise, end to end 0.999 alike after ANALYZE, a bass DI against a
  filtered amp at 0.815 where the best any setting can do is 0.819 (worked out on the spectrum).
  CPU 1.1 % with ROTATE on. OFFSET stays as the manual sample delay.

### Batch 20 (2026-12-01): section 12, HUSH (denoiser and de-reverb)
- HUSH: one STFT, two cleaners. DENOISE follows each bin's noise with a presence-weighted tracker
  (the chance a bin holds more than noise decides how far the noise level moves), capped at 8× the
  quietest of eight 0.3 s stretches so a held note is never learned as noise; LEARN / FIXED keep a
  learned noise. Gains: decision-directed, leaned to the floor as far as a bin looks like noise
  alone, never past DENOISE. DEREVERB: the late tail from each bin's power EARLY ms ago fallen by
  ROOM DECAY. Measured in tools/hush (13 lines, all pass): 11.5 dB off hiss at 12 dB with notes
  within 0.3 dB; 19.8 dB at 24 dB; a 2 s held note's 5th harmonic within 0.2 dB; ADAPTIVE catches
  a 10 dB rise in 3 s; LEARN/FIXED 11.9 dB; DEREVERB 8.2 dB off a 1 s tail; CLEAN + REMOVED = input.
  CPU 1.0 %. RESTORE (500-series) stays as it was. SCORCH moved to the SATURATION folder.

### Batch 19 (2026-12-01): section 12, first part (SCORCH, true-peak LIMITER, loudness conformance)
- SCORCH: multiband saturation, four bands, TAPE / TUBE / CLIP / FOLD each; its own processor (the
  crossover structs are the shared KitCrossover / KitCrossoverAllpass utilities, as BLAST RADIUS and
  QUADPRESS use). Anti-aliasing measured against the plain curves: 10–14 dB less fold-back on a
  7 kHz tone driven 18 dB. Coverage: tools/scorch (20 lines); R KIT; R PLUGIN DSP. CPU 1.7 %.
- LIMITER (BRICK): true-peak need (4× Kaiser interpolator + parabolic top), latency now exact (was
  one sample short of what it reported). tools/truepeak: 16× reference; within +0.1 dB on material
  up to 20 kHz; known limit above 20 kHz recorded as a guarded line. CPU 1.1 %.
- LUFS METER: tools/loudness, EBU Tech 3341 cases 1–5 and 15–19, Tech 3342 cases 1–4: all pass,
  meter unchanged. Signals are built from the published case descriptions, not the EBU files.

### Batch 18 (2026-12-01): RESONANCE (section 11.11)
- Up to 16 two-pole resonators, each scaled to unity gain at its own pitch, run eight at a time
  (SIMD8, one or two passes); designed on the audio thread without allocation only when a setting
  it hangs on moves (pitches written into a fixed buffer).
- Pitches: SCALE uses the app's own scale list, CHORD ten stacked chords, HARMONIC whole-number
  overtones, INHARMONIC the stiff-string stretch (B up to 0.01: the 8th overtone 4 semitones sharp).
- DECAY sets each resonator's pole radius for its 60 dB time (measured within 1 %); DAMPING divides
  it by 1 + 8·damping·octaves/3; the wet gain is 1/√(Σ bandwidth) so broad noise keeps its level
  within 1 dB from 0.3 s/4 voices to 10 s/16 voices. TRANSIENTS gates the excitation by how far a
  fast level stands over a slow one (a held tone drives the bank 39 dB less).
- Coverage: tools/resonance (18 lines); R KIT; R PLUGIN DSP. CPU 0.26 %.

### Batch 17 (2026-12-01): PULSE (section 11.10, as corrected)
- Its own processor, parameters, face, presets and type ID; DETONATOR's engine is not used and
  DETONATOR is unchanged. Shared utilities only: SVF sections, delay lines, glides, ramps, mix law.
- Curves: up to 32 points, a quadratic Bézier control per segment (two points at one time = a
  jump), tidied on every load (order, range, controls inside their segment). The main thread turns
  each lane's curve into a 513-point table (PulseCurves, through `take`); the audio thread reads
  tables only. Eleven built-in SHAPEs share the same renderer (SINE within 0.002 of a sine).
- Cycle: SONG trigger reads the host's beat each block, so ducks land on the beat to the sample;
  AUDIO and SIDECHAIN triggers use an instant-rise level with 6 dB of hysteresis; MIDI note-ons
  reach the DSP through a new `KitNoteTriggerDSP` path (ChannelEntry.noteEffects, fed from the
  track's MIDI out after the instrument; KitEffectProcessor keeps them per block and hands each to
  the slice it falls in). Note listeners do not sleep in silence.
- Face: curve editor (drag points 1:1, bend handles, add, double-tap remove, one undo per drag),
  lane tabs, faint other lanes, cycle playhead; sidechain menu shared with WIRETAP.
- Coverage: tools/pulse (28 lines: exactness, curves, beat lock, RATE, HZ, the four triggers incl.
  MIDI through the processor while a control glides, THRESHOLD, ONE SHOT, every lane, SMOOTH, extremes, CPU
  0.33 %); R KIT; R PLUGIN DSP.

### Batch 16 (2026-12-01): MEMORY, AFTERLIFE, IMPACT (sections 11.7–11.9)
- MEMORY: one modulated delay line per side (12 ms centre, the latency) carries WOW, FLUTTER, DRIFT
  and STEREO WEAR's azimuth; TAPE drives SUPER SAMPLER's TAPE curve level-matched, TONE a one-pole;
  DROPOUTS a wandering gain; DUST crackle and hiss from the audio-thread random source; RADIO a
  band-pass from SUPER SAMPLER's filter cascade, gain matched at its centre, then soft clip. Each
  module fades in and out over a few ms and costs nothing while off. 1.1 % CPU.
- AFTERLIFE: pre-delay, four all-pass diffusers, an eight-line Hadamard feedback network (integer
  lengths so FREEZE holds 30 s within 1.1 dB), damping per line, DC block and soft limit in the loop;
  SHIMMER: two-tap rotating shifters on four lines, its share taken from the plain feedback so loop
  gain never grows; REVERSE: two half-overlapped windowed pieces read backwards; DECAY SHAPE from
  fast and slow envelope followers. MODULATION by one sine and cosine per sample with fixed per-line
  offsets. First measurement 2.2–2.8 % CPU; now 1.1 %.
- IMPACT: Linkwitz-Riley fourth-order crossovers built from SUPER SAMPLER's state-variable sections,
  LOW passed through HIGH X's all-pass so the sum is flat (0.000 dB, 30 Hz–15 kHz); per band a peak
  held for 0.55 of a period of its lowest note feeds fast, slow and held followers (steady tones
  move < 0.4 dB at ±100 %); a new hit restarts the held follower so the last tail never lifts the
  next attack; TUBE-curve parallel saturation with a DC block; AUTO GAIN from 1.5 s powers. 0.9 % CPU.
- Coverage: tools/memoryfx, tools/afterlife, tools/impact (each line prints what it measured and
  its limit); R KIT; R PLUGIN DSP.
- Audit changes made honestly: AFTERLIFE's shimmer lines measure at SHIMMER 50 % right after the
  tone (at 100 % each pass climbs and the sound leaves through HIGH CUT within a few passes, by
  design); IMPACT's kick line allows 1.5 dB of MID's reach into a 60 Hz body (the crossover's slope
  leaves −16 dB of it in MID).

### Batch 15 (2026-12-01): PHANTOM (section 11.6)
- DSP: short-time Fourier transform (Hann in and out, quarter-frame hops, both sides in one complex
  transform); per bin: level and true frequency, FREEZE (captured levels, frequencies and phase
  relations, crossfaded), DECAY (peak hold falling 60 dB over the time), SMEAR (power spread over a
  window widening with frequency, its own unsteady phases), HARMONICS (peaks 8 dB over the bins
  3–8 away, with their lobes), PITCH (each partial's region moved by its own shift, phase-locked to
  the partial), ATMOSPHERE (phase drift; falls back smoothly). Unmoved, the analysis phase is
  played as it is, so at rest the output is the input one frame late (7.5e-8).
- RESOLUTION is a latency mode (KitLatencyModes, as PITCHLINE and SHAPESHIFT); a change starts the
  engine clean at the new frame. Buffers made in prepare for the largest frame.
- CPU: the per-bin phase maths runs eight bins at a time (SIMD8 atan2, sin/cos, wrap; checked
  against the library within 5e-6). First measurement with everything on was 2.9 %; now 1.2–1.4 %.
- Coverage: tools/phantom (delay at every RESOLUTION and rate, exact at rest and at MIX 0, freeze of a
  tone and of noise, fade without click, pitch ±12/+7/±24 with level kept, ULTRA low pitch, decay
  time, smear, harmonics both ways, atmosphere width and return, output, resolution change,
  extremes, CPU); R KIT; R PLUGIN DSP.

### Batch 14 (2026-12-01): MOTION PAD (section 11.5)
- Named MOTION PAD: the 500 RACK already has a MOTION module (tremolo / auto-pan).
- DSP: five units in a fixed order (REPEAT, TAPE, GATE, FILTER, ECHO), each with its own envelope
  (4 ms in, RELEASE out); a MODE is the macro saying which units play and what X and Y move;
  ECHO is a throw (the touch feeds it, the tail rings on, feedback soft-clipped); GATE follows the
  host beat; GESTURE records X, Y and touch into 3 × 256 points, saved by the instance when RECORD
  ends (as DUST's MOTION). Untouched, every mode is the input bit for bit. No latency.
- Coverage: tools/motionpad (filter both sides and open, resonance, release, hold, echo timing on
  the grid and free at 44.1–192 kHz, tail, feedback bound, repeat length and pitch, stutter on the
  grid, tape stop, dub, breakdown, custom, gesture record/play, extremes, CPU ≈ 1 %); R KIT;
  R PLUGIN DSP (held in DUB; RELEASE, HOLD, CUSTOM targets and GESTURE exempt with reasons).
- Honest notes: one touch point (multi-touch means the pad plus HOLD, not two fingers); the echo
  time glides when X moves (pitch bends, like a tape echo); never compiled for iPad yet.

### Batch 13 (2026-12-01): KARATE SAMPLER removed (owner's decision)
- Removed: Engine/ChopAudio, Engine/Kit/ChopDSP, ChopParams, ChopSlicer, ChopZoom, Stock/Kit/ChopStock,
  UI/ChopFace, UI/ChopLinkImport, Tests/ChopSelfTest, tools/chop, its presets, Get Started text,
  parameter readouts, pad-track rule, knob-audit rig and every test line that named it.
- Kept for Q-Sampler, renamed to its own files: Engine/SampleLink.swift (link rules),
  Engine/SampleLinkImport.swift (download and WAV conversion), Engine/SampleVideoSource.swift (video
  page links), Model/PadKeys.swift and Model/Session+PadKeys.swift (SLICE pad keys); tools/karatewav
  became tools/samplelinkwav (macOS only). The spectrum colour ramp moved into ClipSpectralPalette.
- Kept: the generic multi-output plumbing (KitAuxOutputs / StockMultiOutput / ChannelEntry.multiOut),
  now unused by any stock instrument.
- Names: 53 lines down to 42; all left are the vendored video library (40) and the two files that
  call it or match its link hosts (2). The video-link parser's own tests went with ChopSelfTest and
  are not yet back (their link strings name the site): waiting on how the names check should treat
  the video-link code.

### Batch 12 (2026-12-01): FRACTURE (section 11.4)
- Own engine, not TIMEBOMB's: TIMEBOMB plays one drawn time line (a continuous read depth) and
  has no place for per-step chance, ratchet, pitch or filter. FRACTURE is a step sequencer of
  moves over a 4-second input ring; nothing is shared but the kit host.
- DSP: steps from the host beat while playing (taken at each new block, run on between the
  kit's slices), a free clock at the tempo while stopped; CHANCE and VARIATION drawn at the step;
  each segment (step or ratchet) crossfades from the dry sound over SMOOTH; PITCH is a two-tap
  delay-line shifter with a 40 ms window at every rate; FILTER a state-variable low-pass sweeping
  from 18 kHz to FILTER. No latency, fixed memory.
- Coverage: tools/fracture (grid timing at every GRID and 44.1–192 kHz, each move measured,
  CHANCE 0/50, RATCHET, VARIATION, PATTERN, STEPS, free clock, clicks, extremes, saved patterns,
  CPU 0.16 / 0.38 %); R KIT; R PLUGIN DSP (base pattern puts every move in the first six steps);
  factory presets. Never compiled for iPad yet.
- Honest notes: PITCH, like every delay-line shifter, puts sidebands at the window rate round the
  new pitch (a slight warble on sustained tones); presets choose among patterns A–D and the
  settings, they do not carry patterns of their own.

### Batch 11 (2026-12-01): DUST (section 11.3)
- Read as an Audio FX texture processor with sample import, since the app already has a granular
  instrument (MORPHEIND). Polyphony "where appropriate" is VOICES 1–4 playing a CHORD per grain.
- DSP: 32-grain pool in fixed memory, power-of-two INPUT ring, envelope tables, linear reads;
  grains never overtake the write head (or the frozen end); SYNC follows the host beat across the
  kit's block slices; MOTION records the played POSITION into 256 points and the instance saves
  them when RECORD ends; sound and loop are handed together (`DustSource`).
- Coverage: tools/dust (pitch, chord, snap, reverse, freeze, sample, sync, jitter, spread, tone,
  feedback, motion, extremes, 44.1–192 kHz, CPU 0.2 % / 1.2 %); R KIT; R PLUGIN DSP (SOURCE,
  SCAN, GRID exempt with reasons); factory presets. Never compiled for iPad yet.
- Honest notes: a CHORD's root stands a few dB above the moved voices (its grains add in
  phase); grains with no place scatter on a frozen sound repeat at the grain rate, which colours
  the pitch (a comb), as any grain cloud does.

### Batch 10 (2026-12-01): modulation router, window (section 13)
- `FloatingWindowKind.modulation`, registered everywhere the other pop-ups are (stack, Shift-V,
  dock clearance, ⌘W when in front). Shift-M, track menu and mixer strip menu open it; it shows
  the focused track.
- CONNECT is a pick (`ModulationPick`): `learnTouched` (called by every control setter) hands
  the moved target to `modulationTouched`; it connects after the setter returns or, mid-drag,
  from `endGesture`, so the move and the connection are separate undo steps. Controls on other
  tracks are refused.
- Sliders: `beginModulationDrag` / `moveModulation` / `endModulationDrag`: the song changes per
  step (a `ModulationEdits` box redraws only the window), the engine is re-applied at most every
  0.15 s and at the end, one undo step. Laws in `ModSliderLaw` (log seconds and Hz, cubed
  smoothing, centred depth and curve) are checked round-trip.
- Knob ring and Modulate menu on `PluginControlCell` knobs (`ModulationRing`, `ModulateMenuItems`),
  ring reach from `ModulationRingMath.reach` (checked).
- Coverage: `tools/modulation` now 89 (adds pick, ring reach, slider laws, shape editing, and 18
  wiring rules). Never compiled for iPad yet.
- Not yet: rings and the menu on custom plug-in faces, track header and mixer knobs; drag a
  source onto a control (CONNECT does the same with a press and a move); auxes and the master.

### Batch 9 (2026-12-01): modulation router, engine (section 13)
- Model: `ModSource` (10 kinds, timed ones free in Hz or song-locked with phase), `ModRoute`
  (depth −1…1 of the target's range, bipolar / unipolar, invert, curve x² … √x), `ModRack` on
  every `Track` (16 sources, 64 routes, duplicate and loop refusal, Codable with defaults).
- Engine: `ModulationPlan` per track, all memory allocated when the graph is built; runs on the
  thread rendering the track's front after its source (notes from `midiOut`, peak level of the
  source) and before its plug-ins; volume, pan and sends with the strip on the audio thread.
  Targets resolve through the same function as automation lanes (`planTarget`); ranges and bases
  come from MIDI Learn's (`Session.modulationRange`), so on/off switches are left out. A target
  with a lane uses the lane's value at the block's beat as its base. A rebuild carries source
  state over; targets a plan stops driving are set back once (`rest`).
- AUv3 parameters get one value per block through `setAutomatedParameter`, the same scheduling
  automation uses; nothing is set at audio rate.
- Coverage: `tools/modulation` (43: every source's behaviour, the route law, clamping, smoothing,
  saving, loop refusal, CPU 0.05 % for 16 sources / 64 routes); dspsession and memory compile
  the plan with the graph; in-app R MODULATION (plan built, one undo, no plan without routes).
- Not yet: the window, assignment from parameter menus and drag, knob rings, sidechain follower
  from another track, auxes and the master (their strips are built elsewhere).

### Batch 8 (2026-12-01): ⌥-click reset (section 6)
- `UI/OptionClickReset.swift`: `OptionClick.claim()` reads ⌥ from the session the pointer belongs
  to; knobs run their double-tap reset from the tap branch of `KnobTurnModifier`, the others take
  a simultaneous tap beside their double-tap. `tools/optionreset` pins each pair.
- Not yet: hover value tooltips (knobs show their value while turning; nothing on hover).

### Batch 7 (2026-12-01): global FX bypass and a momentary control (section 6)
- `Model/GlobalFXBypass.swift`: `AudioEngine.globalFXBypass` joins each Audio FX slot's bypass in
  the graph pass (same click-free path as any bypass); `GlobalFXBypassRule` (tap latches, a hold
  of 0.35 s or more is momentary). Not saved, no undo step, cleared on song open (with the A/B
  banks). `FXBypassKey` in the Tracks area bar, press-gated against trackpad scrolls.
- Coverage: `tools/fxbypass/check.sh` (press rule, engine and song-open lines); in-app R FX BYPASS.
- Momentary controls: the FX key is the first; others (momentary mute/solo) not yet.

### Batch 6 (2026-12-01): A/B and previous-state compare (section 6)
- `Model/PluginCompare.swift`: `PluginState` (parameters, saved state blob, MIX) read from the
  running instance (`AudioEngine.liveState`), applied through `applyPluginState`, which preset
  loading now uses too (one path, one undo step). A/B banks per instance; Compare with Opened
  stores the state when a window first opens and drops it when the window closes.
- `UI/PluginCompareKey.swift` on the floating window bar and the full-screen header.
- Coverage: in-app R A/B lines (with R LIBRARY PAGES, on TRIM): copy, swap, swap back, one undo,
  Copy to other, Compare with Opened both ways. No Linux check: the logic needs a Session.
- Not yet: banks are not saved in the song; AUv3 swaps rely on the plug-in taking `fullState`.

### Batch 5 (2026-12-01): mute and solo controls (section 6)
- Implicit mute is its own state, never written to the track: `Project.implicitlyMutedChannels()`
  (not muted, not on a solo path, not Solo Safe) feeds `ChannelLive.implicitMute` and
  `MixerStripState.implicitMute`. One `IndicationPhase` timer drives every flashing key, runs
  only while a key flashes, and takes its phase from the clock, so keys stay in step.
- Solo Safe (`Track.soloSafe`, saved): `soloedChannels()` adds safe channels and what they play
  into, not what feeds them. Exclusive Solo: `Project.exclusiveSolo`, ⌥ on S or the track/mixer
  strip touch menu, one shared undoable Session action.
- Swipe across header M / S: `Model/SwitchSwipe.swift` (set, not toggle; each key once; one undo
  step: the first key is an `edit`, the rest join it), `UI/SwitchSwipeGesture.swift` (10 pt
  before it becomes a swipe; finger height read in the header column's own space).
- Mixer M / S now uses the same edit and undo step. Its key drag reads horizontal content
  coordinates from the strip row and finds the channel under the finger in constant time;
  a vertical scroll or two-finger touch does not start the swipe. The scroll view pauses only
  during an active swipe; the active flag publishes only at start/end. Tap suppression now
  remembers M versus S, so a swipe on one does not eat a quick tap on the other. Source:
  `Model/SwitchSwipe.swift`, `UI/SwitchSwipeGesture.swift`, `UI/MixerStripParts.swift`,
  `UI/AltMixer.swift`, `UI/TracksHeaderRow.swift`.
- Coverage: `tools/solo/check.sh` (31 rules lifted from the sources), in-app R SIGNAL FLOW lines
  (implicit mute in the strip state, Solo Safe, ⌥ exclusive with one undo, swipe with one undo).
- Not yet: swipe on R (record arm asks for the microphone and starts the record loop per track,
  so it needs its own pass). Mixer swipe and gesture
  arbitration against the header's hold-to-reorder need owner iPad testing; no tests were run
  for the mixer change at the owner's request.

### Batch 4 (2026-12-01): SHAPESHIFT
- Shared engine pieces, not copies: `PeriodHead` (the pitch-synchronous read head from PITCHLINE's
  shifter) and `LPCPredictor` (FORMANT's LPC analysis) are now types in
  `Engine/Kit/PitchLineEngine.swift`; PITCHLINE and FORMANT use them and their output is bit
  identical to before (same digest on the PITCHLINE and FORMANT rigs). `LPCPredictor.measure()`
  plus `predictMeasured(speed:)` gives every moved envelope from one autocorrelation (the
  envelope moved by s has autocorrelation R(k·s)), so seven voices cost one analysis.
- `Engine/Kit/ShapeshiftDSP.swift`: lead, two doubles and four harmonies on period heads over one
  whitened excitation, each coloured by its own moved envelope; transient rejoin; ROBOT pulse and
  WHISPER noise sources; key-step harmonies with hysteresis and the song key (`SongKeyFollower`);
  LIVE / MIX latency modes (`KitLatencyModes`); raw-pointer pools on the audio thread.
- Face: `UI/EffectFacesShapeshift.swift` (rose): voice map (pan across, semitones up and down,
  scale lines), LEAD, DOUBLE, MOTION, VOICE 1–4, OUTPUT plates. 29 presets in five folders.
- Coverage: `tools/shapeshift/check.sh` (37 measurements on a source-filter vowel: pitch to the
  cent, formant centre and envelope shape against the sung and moved envelopes, LINKED, scale and
  semitone harmonies, song key, inflection kept, doubles, spread, pan, level, ROBOT, WHISPER,
  breath duck, attack timing, HUMANIZE, latency in both modes, MIX 0 bit exact, host rates, CPU).
- Measured here: 0.54 % lead only, 1.35 % two harmonies, 1.47 % everything on (LINKED, MIX).
- Limit: FORMANT −5 lands +209 cents short of the moved formants' centre (shape 6.0 dB from
  the moved envelope against 6.2 dB from the kept one, so only slightly better than no move).
  Upward moves land within ±70 cents. Synthetic vowels only; no real-voice test yet.
- Not yet: A/B and the modulation router (sections 6 and 13). Never compiled for iPad yet.

### Batch 3 (2026-12-01): SUPER SAMPLER
- `Engine/Kit/SuperSamplerDSP.swift`: struct engine copied to a local each block (no exclusivity
  checks on the audio thread), real resampling with fractional clock crossings and a Lanczos-3
  table, TPT state-variable filter cascades, seven drive curves, bit reducer with dither and
  error-feedback shaping, noise, gain match, latency-aligned MIX. `Oversampler2x` moved to
  `Engine/DSPKit.swift` so every check that compiles kit DSP has it.
- Face: `UI/EffectFacesSuperSampler.swift` (deep cyan). Registered in `KitEffects`,
  `KitParamCatalog.byType`, Get Started text, `KitSelfTest.allEffects`, the plug-in DSP rigs.
- 100 presets (`StockFactoryPresets.superSampler`), folder counts 20/20/15/15/10/10/10, checked
  by R FACTORY PRESETS.
- Coverage: `tools/supersampler/check.sh` (aliasing, rate accuracy, bit depth SNR, dither,
  filter curves against the drawn curves, drive harmonics, latency in every mode, MIX null,
  click-free switching, host rates, CPU).
- Measured here: 0.53 % of one core at defaults, 1.41 % with every stage on (48 kHz, 256-frame blocks).
- Not yet: A/B compare and the universal modulation router (sections 6 and 13); the face
  draws the output spectrum only, not input against output. Never compiled for iPad yet.

### Batch 2 (2026-12-01): Full Diagnostics
- Saved breadcrumbs: `Tests/DiagnosticTrail.swift` writes the running stage (name, place, build,
  start time) atomically before each stage and deletes it at the end. A run that stops leaves
  it; Settings › Engineering Diagnostics then shows "The last Full Diagnostics run stopped
  during stage n of N, “name”" and the diagnostic JSON carries it as `previousRunInterrupted`.
  No file and no work unless a run is started.
- Staged runner: `SelfTest.stages` (core + 114 named regression stages). Settings runs
  `SelfTest.runStaged`, one stage per main-thread turn with its own autorelease pool, and the
  row shows "Running n of N: stage". The debug launch run keeps the synchronous `runReport`.
- Root cause fixed, production engine damaged by the tests: every temporary `AudioEngine()` a
  test built took the app-wide `ModuleClock.host` (a weak reference) and
  `OutboardIO.shared.changed` for itself. When the test engine went away the live engine's
  tempo-synced stock modules lost their clock until relaunch, and OUTPOST output changes went
  to a dead engine. The runner now hands both back to the live engine after every stage.
- Temporary Sessions no longer leave repeating timers behind (`Session.deinit`).
- Force unwraps on fixture lookups replaced by failing checks (track lookups, roll joins,
  reorder plans, note-expression lookups, PRISM MATCH target, track playback shape): a broken
  fixture is reported as a failure and the run continues.
- Coverage: `tools/diagnostics/check.sh` (breadcrumb lifecycle, torn file, no write outside a
  run, per-stage cost, unique stage names, Settings uses the staged runner, live engine hooks
  restored).
- Measured here: one breadcrumb write 0.55–0.78 ms on the 4-core Linux box.
- Not yet known: which stage the device crash happens in. The next device run of Full
  Diagnostics (crash or not) names it.

### Batch 1 (2026-12-01, 05b3d1f): skills, Locksmith cleanup, zoom review
- `.agents/skills/` holds the owner's account skills byte for byte, with `SOURCES.md`
  (account ids, upstreams, SHA-256). `AGENTS.md` names which skill applies to which work.
- Codex's zoom and Locksmith commits (8524506, 28db477, bd99cb9) reviewed against gestures and
  apple-design: a trackpad pinch before the first hover was dropped; it now anchors on the
  playhead (or centre). Locksmith's stored settings key is removed at launch.
- FORMANT got its Get Started text (the getstarted check failed on `main`).

### Batch 0 (2026-11-30, by the previous agent)
- 8524506, 28db477, bd99cb9: one page-to-live mapping for audio and MIDI clips, fractional-beat
  cursor anchor per trackpad step, zoom bounds at the destination scale, no animation during
  zoom; Locksmith window, model, shortcut, toolbar key and checks removed; Stereo Spread scopes.
- 82998ec, df9209a: diagnostic rack fixtures guarded.

## Requirements

### 3. Exclusions and removals
| Item | Status | Where |
|---|---|---|
| No playlist editing, no ripple editing | Built (none exists) | — |
| Locksmith removed | Built | bd99cb9; settings key cleared in `Model/Session.swift`; old clips stay MIDI regions |

### 4. Critical issues
| Item | Status | Where / gap |
|---|---|---|
| Cursor-anchored continuous zoom, shared viewport | Built, Device | `Model/Timeline.swift` (BeatMap, ZoomLock), `UI/TracksAreaView.swift`; R TIMELINE, R CLIP ZOOM; feel and frame pacing need the iPad |
| Touch pinch anchored to the gesture | Built, Device | `TracksGestures` via `ZoomLock.step` |
| Full Diagnostics crash | Device | Build 238 completed (16 of 7,033 failed; build 234 had 67). 11 fixed in 61cb9e9 and the duplicate-track check (it read the last track, not the copy); the rest report what they saw and need the next device run |

### 6. Buttons and controls
| Item | Status | Gap |
|---|---|---|
| Implicit (solo) mute shown, synchronized flashing | Built, Device | Batch 5; headers, Mixer, Fader window, sequencer lanes |
| Solo Safe, Exclusive Solo | Built, Device | Batch 5; Exclusive Solo is also in track and mixer strip touch menus |
| Multiple solos | Built | `Project.soloedChannels()` |
| Swipe across M/S/R | Built, Device | Headers and mixer M/S; R (audio tracks only, frozen and switched-off passed over, inputs enabled once at the end, refused microphone takes the arms back) in `Model/SwitchSwipe.swift`; tools/solo covers the arm rules |
| Record-arm indicators | Built | headers and mixer |
| Double-tap reset, Shift fine drag | Built | knobs and faders (dawbreaker-virtual-knobs) |
| Option-click reset | Built, Device | Batch 8: knobs, faders, sliders, inspector values, clip gain |
| Value tooltips | Built, Device | `.knobHover` (UI/KnobTurn.swift) on the custom face knobs: vintage touch layer (EQ faces, Console E) tags the control under the pointer, vintage compressors, approved and hardware faces, gear faces, Red Clip panel, MS26 panel (its screen readout); `KnobValueTag(hovered:)` shows even with Show Knob Values off. FaceDial faces, PRISM and Red Clip plate print values always |
| A/B and previous-state compare | Built, Device | Batch 6; every plug-in window; banks per session |
| MIDI Learn | Built | Settings › MIDI and controller learn (midiLearnRegressions) |
| Peak hold, tap to reset | Built | mixer meters (LayerNeedles, AltSegmentMeter) |
| Momentary controls, global FX bypass | Built, Device | FX key; M and S keys (headers and mixer): held 0.35 s still = momentary, no undo step (`MomentaryHold`, `Session.switchKeyPressing`); a slide after a hold swipes nothing |

### 7. Gestures
| Item | Status | Gap |
|---|---|---|
| Horizontal pinch, vertical pinch for height, two-finger scroll | Built, Device | |
| Two-finger tap undo, three-finger tap redo | Built, Device | Per the owner's choice: three-finger tap = undo, three-finger double tap = redo, app-wide (UI/UndoTapTracker.swift on the window, never claims touches); two fingers stay the context menu. Rules `UndoTapRule` / `UndoTapSequence` (tools/twofingertap) |
| Edge auto-scroll while editing | Built | EdgeScroller |
| Double-tap ruler for cycle around selection | Built, Device | Bar-number row, marquee or selected clips, one undo |
| Double-tap fader to unity | Built | |
| Option-drag duplicate clips | Built | Clip drags and plug-in slot drops both use Session.copyHeld (Shift or Option); device check pending |
| ⌘ secondary tool, restored on release | Built, Device | a68bfc5 |
| Pencil hover previews | Built, Device | Piano roll note; Tracks lane one-bar region ghost (`TrackLaneView.pencilHover`); automation lane ghost point (`AutomationGhost`). No other editor has a Pencil tool |
| Multi-touch faders | Device | |
| Plug-in drag-copy between channels | Built, Device | Mixer and Quick Track slots: drag to another strip moves, Shift or ⌥ held at release copies (with live settings, AUv3 state too), one undo (`Session.dropPluginSlot`, UI/MixerPluginSlots.swift) |

### 9. Audio editing and arrangement
| Item | Status | Gap |
|---|---|---|
| Take folders, quick swipe comping | Built | `Model/SwipeComp.swift` (cut, switch and rejoin rules; one undo step), `Editors/CompTakesView.swift` (Comp Takes… window: take rows, lit playing stretches, swipe and tap); `tools/swipecomp` 30 checks |
| Transient detection | Built | ChopSlicer onsets, StretchEngine transients |
| Non-destructive elastic audio | Built | Follow Tempo / StretchEngine (flex) |
| Audio to MIDI (pitched, drums) | Built | `Engine/AudioToMIDI.swift` + `Engine/DrumOnsetClassifier.swift`; `tools/audiotomidi` runs the in-app R EXTRACT NOTES / R EXTRACT DRUMS signals on Linux (window and multiply added to `tools/cpu/vdsp_shim.swift`): triad, following F, kick-snare-kick-snare 36 38 36 38 on the beat, 3 of 3 pass |
| Strip Silence | Built | b3b4e18 |
| Spectral editing | Built | Spectral Edit… on audio clips (tools/spectraledit) |
| Arrangement markers, section rearrangement | Built | Named undoable markers, equal-length swap and Move Section To (any length, before any section or to the end; `ArrangementSectionMove`, shared `SectionRearrangement` apply); `tools/arrangementmarkers`. iPad menu not yet seen on a device |
| Automatic crossfades, non-destructive fades | Built | fades; automatic crossfade on overlap (Batch 32) |
| Zero-crossing editing | Built | Q-Sampler slices, plus Snap to Zero Crossings for audio clip cuts and trims (`Model/ClipZeroCrossing.swift`); `tools/zerocross` |
| Freeze, Bounce in Place | Built | dawbreaker-track-freeze, BounceInPlace |
| Flatten, Commit | Built | Commit to Editable Audio flattens exactly what the render holds (`Model/TrackFlatten.swift`: instrument, MIDI FX, strip and the committed Audio FX; later FX stay on Commit Through, all stay on Source Only); frozen tracks commit their freeze render; `tools/trackflatten` |
| Slip, shuffle, spot | Built | Drag modes Grid / Slip / Spot (`Model/DragEditMode.swift`, Snap menu, saved with the view); Spot Position… in beats or frames, Slip Content…, adjacent shuffle. Ripple-style shuffle dragging excluded by decision |
| Groove extraction | Built, Device | MIDI notes and offline audio transients extract to the pool; iPad onset and menu validation pending |

### 10. MIDI
| Item | Status | Gap |
|---|---|---|
| Retrospective MIDI record | Built | Capture (Shift-R, `Session+Flashback.swift`) |
| Retrospective overdub | Built, Device | Capture menu, selected MIDI clip with preserved notes and CCs |
| Smart Quantize | Built | Quick Quantize Classic/Smart (541163d) |
| Groove Pool | Built, Device | MIDI templates persist with the project and apply as one undoable edit; menu needs iPad validation |
| Ghost notes from other tracks | Built | `Session+GhostNotes.swift` |
| Chord detection and labels | Built | `Engine/ChordDetection.swift`, audio editor chords |
| Global Chord Track | Built | `Model/ChordTrack.swift`, `Model/ChordProgressions.swift`, `Model/Session+ChordTrack.swift`, `UI/TracksRuler.swift`: saved bounded song-wide chord events with existing chord shapes, ruler editing, undo/redo, six key-relative progressions, section-swap following, and editable MIDI creation. `Tests/ChordTrackSelfTest.swift` covers recall, boundaries, edit history, patterns, and MIDI generation. Live follow-chord composition: Track Inspector › Follow Chords (Off / Chord Tones / Roots), `Model/ChordFollow.swift`, applied in `MidiPlan.build` and rebuilt on any chord change; R CHORD FOLLOW in `Tests/TrackPlaybackSelfTest.swift` (tools/trackplayback). |
| Strum | Built | Strum & Expression |
| Humanize | Built | |
| Probability, ratchet, conditional trigs | Built, Device | Piano-roll chance, per-hit velocity ramp, ratchet and pass conditions are carried through `MidiPlan` into the real-time player; `tools/trackplayback` now covers all three paths (31/31) and `tools/fracture` covers step chance/ratchet (all lines pass). Hardware audition remains pending |
| MIDI Transform, scale fold, velocity curves | Built | batch edit, velocity curves, scale fold and range fold (tools/miditransform) |

### 11. Creative stock plug-ins
| Plug-in | Status | Notes |
|---|---|---|
| SUPER SAMPLER | Device | Batch 3, pre/post spectrum and unified A/B face; global modulation router covers stock controls; new regression checks, device feel and Apple build pending |
| DUST | Built | Batch 11; Audio FX with sample import, not a MIDI instrument; Device for feel |
| SHAPESHIFT | Partial, Device | Expanded synthetic audit covers −12, −9, −5, +5, +9 and +12 semitones and passes pitch/finite/CPU checks; extreme formant-centre error remains 152–181 cents, so natural-voice and octave-range tuning remain open |
| FRACTURE | Built | Batch 12; own step engine (TIMEBOMB's time line can't carry chance, ratchet, pitch, filter); Device for feel |
| MOTION (as MOTION PAD) | Built | Batch 14; one touch point; Device for feel |
| PHANTOM | Built | Batch 15; each side worked on its own; Device for feel |
| MEMORY | Built | Batch 16; TAPE and RADIO use SUPER SAMPLER's shared curves and filters, its own engine otherwise; Device for feel |
| AFTERLIFE | Built | Batch 16; own eight-line network; SHIMMER on four of the eight lines; Device for feel |
| IMPACT | Built | Batch 16; own crossover and detectors; Device for feel |
| PULSE | Built | Batch 17; own engine and type ID (`danger.pulsecurve`), DETONATOR untouched; Device for feel and for drawing by finger |
| RESONANCE | Built | Batch 18 resonator bank; FOLLOW PROJECT KEY added with legacy patch preservation; Device for feel and recall |

Architecture audit (2026-12-01): every new creative plug-in was checked for a borrowed engine. DUST, FRACTURE, MOTION PAD, PHANTOM, MEMORY and AFTERLIFE each run their own processor; what they share is limited to basic utilities (one-pole and state-variable filters, gain ramps, the mix law, SUPER SAMPLER's saturation curves and fast tanh). FRACTURE names DUST only in a comment about reading the song position. No plug-in reskins another.

### 12. Mixing and mastering
| Processor | Status | Where |
|---|---|---|
| Dynamic EQ | Built | PRISM EQ (dynamic + spectral per band) |
| Multiband compressor | Built | QUADPRESS, MULTIPRESSOR |
| Spectral compressor | Built | SPECTRAL PRESS (Batch 23): per-bin DOWN / UP with TILT, FOCUS, DELTA; tools/spectralpress. PRISM SPECTRAL stays per band |
| Adaptive resonance suppressor | Built | DEFUSE |
| True Peak limiter | Built | LIMITER (BRICK) and ADAPTIVE LIMITER: 4× + parabolic true-peak need; tools/truepeak (16× reference) |
| De-esser | Built | DE-ESSER |
| Multiband saturation | Built | SCORCH (Batch 19) |
| Convolution reverb with IR import | Built | CONVEROOM (IR LOAD: the song's own impulse, faded at 6 s, unit energy; R LATENCY checks its timing) |
| Denoiser, de-reverb | Built | HUSH (Batch 20): adaptive / learned denoise + late-tail de-reverb; tools/hush |
| Subharmonic generator | Built | BUNKER |
| Phase and timing alignment | Built | LOCKSTEP (Batch 21): ANALYZE sets DELAY, INVERT, ROTATE against a KEY; tools/lockstep. OFFSET stays manual |
| Loudness meter LUFS-I/S/M, LRA, dBTP | Built | LUFS METER; tools/loudness (EBU Tech 3341 / 3342 cases) |
| Reference matching | Built | MIRROR EQ (spectrum); FINISHER REFERENCE (tone, loudness, spread and LRA; Batch 22, tools/finishmatch) |
| Mastering assistant, editable | Built | FINISHER |

### 13. Universal modulation router
Built (Batches 9–10, 25, and 2026-12-08 for the hardware faces): engine, model, saving, undo, the Modulation window, CONNECT, the knob Modulate menu and rings (host-drawn plug-in knobs) on tracks, auxes and the master; every listed source including SIDECHAIN (another channel's level). Rings, menu and drag-to-connect on stock faces, header, mixer pan and send knobs (Batch 25). The 500-series faces (`ApprovedFaceView`, Efx Rack and 500 RACK bays), the vintage EQs (one touch layer: rings per control, menu at the press point, drops located by point) and the vintage compressors now have rings, the Modulate menu and drops too (`Session.faceModulation`). Per-plug-in modulation (VECTOR, MS26) unchanged.

### 14. Automation and mixer
| Item | Status |
|---|---|
| Read / Touch / Latch / Write / Trim | Built (Batch 26: `AutomationMode`, `AutomationWrite`) |
| Linear, exponential and S-curves | Built (Batch 26: bends plus S segments, Shape › menu) |
| VCA groups, mixer snapshots, group editing | Built (Batch 27; VCA automation lanes and VCA strips: "VCA automation and VCA strips") |
| Plug-in drag-copy | Built (Shift-drag, Model/CopyDrag.swift) |
| Folder and summing stacks | Built (track stacks) |
| Pre/post-fader sends, sidechain, PDC | Built (send modes, sidechain keys, LatencySelfTest) |

### 15. Sampling
| Item | Status |
|---|---|
| Q-Sampler slicing (transient, manual), zero crossing, reverse, Follow Tempo, BPM and key | Built |
| Drag slices to MIDI, normalise, optimise (Trim Silence), reverse per slice, sixteen typing keys, C1 chromatic default | Built (Batch 28) |
| Link import | Built: Q-Sampler IMPORT LINK (Engine/SampleVideoSource.swift, the bundled extractor in Vendor/); kept as it is by the owner's choice on 2026-12-08 |
| Velocity layers, round robin, choke, per-pad pitch/env, kit classification, drum short names | Built (BreaKing; short names Batch 28) |
| Per-pad independent outputs | Built for BreaKing (Batch 29); Q-Sampler slices share one output |
| Offline stem separation | Built (HTDemucs, off the audio thread) |

### 16. Workflow
| Item | Status |
|---|---|
| Templates, recent plug-ins, favourites, autosave and crash recovery | Built |
| Stem, batch and mix-version export; project versions and backups; Collect and Save; project packages | Built (Batch 30) |
| Atomic saving, missing-file recovery, sample-rate conversion | Built (before) |
| Command palette, custom shortcuts | Built (Batch 31) |
| Automatic crossfades | Built (Batch 32) |
| Sample tags and filters, similar-sample search | Built (Batch 33) |
| Background bounce | Built (exports): Export Mix, stems and immersive render while the song is edited; Freeze / Bounce in Place / Join / Commit keep the full-screen card (their results replace parts of the song) |

### 17. Engine and performance audit
| Item | Status | Evidence / gap |
|---|---|---|
| Render-thread safety: no allocation, no waiting lock | Built | Batch 34: tools/rtaudit counts both; reverb tank allocation found and fixed. AUv3s, MS26, Red Clip, BreaKing and SUPER SAMPLER aren't in the counted session |
| Click-free bypass | Built | 30 ms in-circuit fade (`Engine/AudioGraph.swift` › SlotNode); Batch 36 measures all 101 effects |
| Skip inactive effects | Built | Silent slots sleep after 2 s + tail; 900 asleep plug-ins cost 2.4 % in all (tools/cpu) |
| Latency compensation, sample-accurate timing | Built | dry path delayed by each module's latency; R LATENCY, signalflow |
| Interruption, route change, media reset recovery | Built, Device | observers in `Engine/AudioEngine.swift` (interruption, route change, media services reset, stalled-device restart); needs real hardware to exercise |
| Project recall | Built | projectrecall, projectversions |
| Adaptive redraw, no idle animation, hidden windows | Built, Device | idlemotion (no endless SwiftUI loops), frame, windowisolation, Lag Finder; real frame pacing only on the iPad |
| Cached multi-resolution waveforms | Built | tools/waveform: redraw of 20 stereo regions across 2732 px 0.7–4.1 ms |
| Mixer meters | Built | CALayer meters (dawbreaker-layer-meters); tools/meters |
| Bounded caches, buffer reuse, streaming | Built | tools/memory: 100 tracks × 10 plug-ins + 100 clips = 12.4 MB engine; one scratch per render thread; read-ahead of clip pages |
| Ownership cycles | Built | `tools/cycles`: every source scanned for stored closures keeping self, links/timers aimed at self never invalidated, strong delegates; the scan must catch all 4 leaks in its fixture; app: 0 findings over 959 files |
| Damaged project data | Built | Batch 35: a file that fails to decode opens its newest readable backup |
| Plug-in failure recovery | Built, Device | AUv3 load and render errors show FAILED on the slot (`Engine/AUv3Host.swift`); focus fence for out-of-process views; real AUv3s only on the iPad |
| Missing media | Built | OFFLINE clips, Relink / Copy into Project (samplereference, fileloading) |
| Undo / redo | Built | one history of whole-project states, no step limit (`Model/ProjectStore.swift` › UndoHistory); right-click the Undo key for the list, a row takes several steps back as one move (UI/UndoHistoryMenu.swift); each feature's check covers its own undo |
| Diagnostics | Built | Batch 2: Full Diagnostics breadcrumbs, staged run |

### 18. Acceptance criteria: targets and measurements
Targets come from the assignment. A measurement is listed only where a test produced it; the
rest say what is missing.

| Target | Measured | Where |
|---|---|---|
| No dropouts under stress | Not measured: needs the iPad's audio device. Linux render of the 101-effect session runs 2.2× faster than real time on one core | tools/rtaudit |
| No clicks on tested transitions | 0 of 101 effects click on bypass out / in | tools/rtaudit (R BYPASS CLICKS) |
| No allocations or waiting locks in the callback | 0 / 0 at 64, 256 and 1024 frames | tools/rtaudit |
| Monitoring round trip under 10 ms | Not measured: hardware buffer and converter latency only exist on the iPad | — |
| Accurate plug-in latency | Every stock module's reported latency lines up with its output | tools/latency |
| Timeline alignment during zoom | Zoom anchor and page-to-live mapping pass | tools/timeline, tools/snapzoom, tools/trackpad |
| Smooth frame pacing | Not measured here: Settings › Smoothness on the iPad. Rules hold (no idle loops, no per-frame rebuilds) | tools/frame, tools/idlemotion |
| Low idle CPU | MS26 idle 0.002 %; 900 asleep plug-ins 0.0027 % each | tools/cpu |
| No rendering of hidden windows | rules pass | tools/windowisolation, tools/idlemotion |
| Bounded memory | 12.4 MB engine for 100 tracks × 10 plug-ins + 100 clips | tools/memory |
| Save and recall | pass | tools/projectrecall, tools/projectversions |
| Undo / redo | per-feature checks pass | e.g. tools/crossfade, tools/clippaste, tools/mixgroups |
| Full Diagnostics doesn't crash | Build 234 completed on iPad in 70.129 s with 67 failed assertions | tools/diagnostics |
| No new compile errors | Linux checks compile; uicalls passes; iPad compile not run since these batches | Codemagic not started (owner starts builds) |
| No new actionable warnings | Not measured: Linux swiftc output isn't the iPad build's | — |

### 19. Regression coverage
| Area | Check |
|---|---|
| Impulse responses, sweeps, filter slopes | plugindsp, emulation, prism, vintageeq |
| Anti-aliasing | scorch (aliasing per TYPE), supersampler (anti-aliasing and reconstruction) |
| Resampler, bit depth | supersampler (hold / linear / sinc, bit steps, dither, noise shaping), immersive (export bit depth) |
| Pitch and formant independence | shapeshift, pitchline |
| Harmonic processing, dynamics | scorch, vintagecomp, spectralpress, hush |
| True peak, loudness | truepeak, loudness |
| Modulation, automation | modulation, automationwrite, automationcurve |
| Plug-in latency, bypass | latency, fxbypass, rtaudit |
| Mute and solo | solo, signalflow |
| Gestures, zoom, clip alignment | windowisolation, timeline, snapzoom, trackpad, cliptrim, clippaste |
| Project and preset persistence | projectrecall, projectversions, auv3presets, modulepresets, factorypresets |
| Sample import, missing files, export | importlimits, samplereference, fileloading, exportset, bounceinplace |
| Memory and resources | memory, memoryfx |
| Diagnostics | diagnostics |
Not run: tools/knobtaper (knobs unchanged). Nothing here ran on an iPad.

## Measurements
| What | Result | Where measured |
|---|---|---|
| Audio-thread allocations / waiting locks, 101 effects + samplers + sends, 64 / 256 / 1024 frames | 0 / 0 (after the reverb tank fix; before: about 25 allocations per block per reverb) | Linux, tools/rtaudit |
| Bypass out / in clicks, 101 effects, 220 Hz sine | 0 click (46 would on a hard switch) | Linux, tools/rtaudit |
| Engine memory, 100 tracks × 10 plug-ins + 100 clips | 12.4 MB | Linux, tools/memory |
| 1,000 plug-ins on 1,000 tracks (100 playing) | 9.60 % of one core; 900 asleep 2.41 % | Linux, tools/cpu |
| Highest stock effect averages | INVERSE 1.09 %, RED CLIP 4× 1.47 %, IR ROOM 1.04 % (peak block 2.04 %, over the 2 % line) | Linux, tools/cpu |
| MS26, 8-note chord | 0.78–1.11 % (peak 1.45 %); one note 0.34–0.49 % (was 0.96–1.16 %, same output) | Linux, tools/cpu |
| Region reads, 100 tracks | 0.16 % (vector) vs 1.25 % (per sample) | Linux, tools/perf |
| Waveform redraw, 20 stereo regions × 2732 px | 0.69–4.06 ms by zoom | Linux, tools/waveform |
| Diagnostic breadcrumb write | 0.55–0.78 ms per stage | Linux, tools/diagnostics |
| SUPER SAMPLER | 0.53 % defaults, 1.41 % everything on | Linux, tools/supersampler |
| SHAPESHIFT | 0.54 % lead, 1.35 % two harmonies, 1.47 % everything on | Linux, tools/shapeshift |
| PRISM EQ 24 bands | 1.06–1.41 % of one core (budget table), 1.42–1.89 % measured | Linux, tools/prism |


## Build 276 follow-up: identity, selection, chord modes and glass HUDs

The supplied device run completed 7,817 checks in 26.818 seconds: 7,797 passed, 20 failed. Duplicate pasted reports represent one run. The first round-trip divergence was migration at `tracks[0].rack.slots[8].instanceID`.

Implemented:
- `Model/ProjectStore.swift`: corrected reversed Set insertion guard; unique identities stay intact, repeated identities receive new IDs and their channel's parameter/dry-wet automation and MIDI record tap follow. `tools/pluginidentity/check.sh` executes the production repair block with serializable fixtures: unique recall, four channels including bus/master, three plugin kinds, automation, record tap and idempotence.
- `Model/Session+Regions.swift`: selected target mutes the selection; stale track/region target refuses mutation. `tools/clipmute/check.sh` executes the production entry points and checks multi-track mutation, single transaction/snapshot restoration, Inspector path, toggle, unselected target and stale target.
- `UI/PlaySurfaceView.swift`: mode-specific chord rows, covered by `tools/chordtyping/check.sh` executing production types (exact seventh voicings, optional bass, suspended typing rows and all tonic/mode root layouts).
- `UI/PluginControlViews.swift`, `PluginWindowView.swift`, `NewTrackCarouselView.swift`: native lazy HUD grid with individually observed parameter controls, shared oval carousel glass, search, live readouts, existing setter/undo/modulation paths and specialized Editor access. No new animation or display timer. Native compilation, visual inspection and touch performance are unverified.
- `AGENTS.md`: records the glass HUD design requirement. Existing upstream skills remain installed and unchanged; prior integrity check passed.

Design review (source only):
| Before | After | Reason |
|---|---|---|
| Fixed plugin artwork was the default parameter surface | Searchable oval glass cards; specialized Editor remains accessible | Consistent control presentation without removing graphical editing |
| Generic choice and toggle targets were 30/24 pt high | Value-showing controls use 44 pt targets | Touch access |
| Labels had one line | HUD labels allow two centered lines; accessibility retains full names | Long parameter labels |
| Material could diverge from Add FX | Calls shared carousel material and transparency policy | Palette/accessibility consistency |

Remaining: run all 7,817 device checks again, investigate any remaining recall failures, profile the 219 ms mixer stalls on hardware, validate HUDs at narrow/full-screen sizes with long labels and large parameter sets, and finish the expansion items still classified incomplete or requiring hardware elsewhere in this ledger. This batch does not establish that all 22 sections are complete.


SHAPESHIFT source batch: `Engine/Kit/PitchLineEngine.swift` uses eight-point Lagrange interpolation of the even autocorrelation sequence, four padded measured lags, and a measured-path noise floor of 0.0001. Direct prediction retains 0.001. No render allocation or blocking was added. `tools/shapeshift/audit.swift` adds ±12 and −9 formant settings and tightens the old 250-cent centroid tolerance to 200 cents. A trial 150-cent criterion failed at the octave extremes (152 and 181 cents); this is not claimed as 150-cent accuracy. A lower 0.00001 floor was rejected because linked-mode accuracy regressed.

Executed Linux evidence for this batch:
- Plugin identity: 16 assertions passed using the production repair block.
- Clip mute: 7 assertions passed using production mutation entry points and undo snapshots; native undo/redo regressions added but not run here.
- Chord typing: 66 assertions passed using production chord types, including all 12 tonics and five mode root layouts.
- Plugin controls: 14 passed, 0 failed; reading 2,000 parameters 1.50 ms, card selection 0.127 ms, grouping 0.24 ms on this Linux host.
- SHAPESHIFT: passed. Measured formant-centre errors at −12/−9/−5/+5/+9/+12: +152/+38/+91/−4/+74/+181 cents. The −5 baseline was +209 cents. Pitch error at these settings rounds to 0.0 cents. Lead CPU 0.62%, two harmonies 0.91%, all voices 1.56% of one core. Synthetic measurements, not iPad or natural-vocal listening results.
- Swift syntax parsing of affected UI files passed. This is not Apple SDK type-checking or compilation.
- UI-call audit: 936 files, zero errors; naming audit passed after removing two pre-existing prohibited comparison names from comments.
- Upstream skill integrity passed; skill files unchanged. Applied Write Swift, Impeccable, Apple Design, Design Engineering, Design Review, Gestures and Break UI guidance. No new animations were introduced.

- General CPU suite: passed after restoring the omitted MS26 test layout from the sparse checkout. Example measurements: Console E 0.964% average / 1.33% p99 block share; Red Clip 4x 1.359% / 2.33%; MS26 eight-note INIT 0.592% / 1.96%, idle 0.002%. These are host measurements, not device acceptance measurements.
- No source files removed. Added six test files under `tools/pluginidentity/`, `tools/clipmute/`, `tools/chordtyping/`. Added device assertions in `Tests/SelfTest.swift` and `Tests/PluginWindowSessionSelfTest.swift`. Two comment-only naming fixes in `Model/Session+Tracks.swift` and `UI/TracksAreaView.swift` make the required naming audit pass.
- Apple compilation/TestFlight and physical-device tests were not executed in this Linux environment. The configured main-push build pipeline is separate from the local evidence above.

## Expansion reconciliation: source-complete areas and remaining device work

This pass audited the ledger's remaining `Partial`, `Missing` and `Device` rows against the current source and executable Linux checks.

Verified in this pass:
- Advanced editing, arrangement, mixing/mastering, modulation, sampling and project/media rows remain implemented in source; no new missing source subsystem was found in the ledger table.
- MIDI variation playback is source-complete: `MidiPlan` preserves probability, conditional pass and ratchet metadata, and `MidiTrackPlayer` consumes it without audio-thread allocation. `tools/trackplayback/check.sh` passed 31/31 plus its shaped-track CPU run at 0.0016% of one core. `tools/fracture/check.sh` passed every DSP, persistence and CPU line. `tools/miditransform/check.sh` passed selection, four edits, velocity curves, scale/range folds, bounds, identity and persistence. `tools/beatseq/check.sh` passed 104 checks.
- Universal modulation passed 98 checks, including 16 sources and 64 routes, at 0.037% CPU in `tools/modulation/check.sh`.
- SHAPESHIFT passed the expanded synthetic audit across six formant shifts and its CPU target in `tools/shapeshift/check.sh`; it remains Partial because measured extreme formant-centre error is 152–181 cents and real-vocal behavior is not verified.

Still open and intentionally not marked complete:
- Full Diagnostics, multi-touch faders, SUPER SAMPLER device feel, SHAPESHIFT natural-vocal/octave tuning, external-drive/iCloud media behavior, AUv3 recall, route changes, frame pacing and mixer stall profiling require Apple hardware or Codemagic.
- Monitoring round-trip latency below 10 ms is not demonstrated by the supplied report: its 1024-frame I/O buffer is 21.33 ms before other latency is included.
- The supplied Build 276 report remains the baseline until the owner runs the full suite after commit `df2bfa4`: 7,797/7,817 passed and 20 failed.
- Additional source checks in this reconciliation: SUPER SAMPLER passed its full anti-aliasing, resampling, quantization, filter, distortion, latency and CPU audit; `tools/supersampler/check.sh` measured 0.53% defaults and 1.47% all-on. Sample references passed 28/28. Project recall passed 14/14 plus source rules and autosave CPU; its harness was corrected to include the production `ZoomGrid` dependency. Export sets and project packages passed all checks.
### Build 276 UI correction — contextual PRISM band HUD

- Reverted the generic floating parameter HUD from `UI/PluginWindowView.swift`, `UI/PluginControlViews.swift`, and `UI/NewTrackCarouselView.swift`; other plug-ins are back on their prior front-panel/editor path.
- Updated `Resources/PluginFaces/dbface_f7.js`: the analyzer graph remains primary, the old separate editor row is removed, and only the selected PRISM band receives an in-graph oval glass HUD. The HUD exposes band enable, shape, slope, frequency, gain, Q, contextual dynamic/spectral/resonance toggles, threshold, range and density, plus a context menu.
- Static face checks and device visual verification remain required; no claim of iPad rendering verification is made here.

### PRISM interaction correction

- Prioritized PRISM HUD hit regions over the graph gesture so HUD toggles and menu buttons cannot fall through and create another band.
- Positioned the selected-band HUD below its node and bounded its context menu to a readable dropdown width.
- Hid the extra lower analyzer/tilt overlays from the primary graph so they are no longer mistaken for additional bands.
- Follow-up interaction repair: PRISM HUD hits are prioritized over the graph layer, pointer-backed controls are explicitly marked as HUD controls, node dragging tracks the pointer directly, and slope is now an interactive inline slider.

### PRISM band editing at the displayed control positions

The earlier hit-priority change still missed the visible card. In `Resources/PluginFaces/dbface_f7.js`, card controls now draw and register their targets in the same face coordinates. Each paint replaces the card’s targets. Band edits invalidate the response curves even between audio frames. In `dbface_host.js`, an open menu owns the press, and a drag that starts on the card stays there through release or cancellation. The face assigns new bands their patch slot and retains selection when the app returns slots in a different order.

`tools/pluginfaces/prism_hud.js` drives the production canvas and pointer handlers through `behave.js --prism-hud` at 1000 × 600 and 760 × 520. The previous version missed the painted Shape menu at both sizes. Coverage includes all ten shapes, node tracking, Frequency/Gain/Q drags, dynamic and spectral toggles, cut slope, touches from a second finger, cancellation and patch-slot ordering. The tests inspect the messages sent to the host and the number of bands after each edit. Native touch and trackpad verification in the iPad build remains open.

The final browser behavior run passed all PRISM assertions. Three SUPER SAMPLER assertions still fail (spectrum peaks, A/B message, synthetic pointer capture). The wider plug-in face check also reports mismatches against the recorded `dbface_f3.js` and `dbface_f7.js` hashes and the SUPER SAMPLER pixel comparison. The Swift face bridge, PRISM patch bridge and extras checks passed.

`tools/prism/check.sh` passed 153 checks on Linux. Its heaviest measured case used 1.89% of one core for 24 bands in Natural mode. This measures the DSP and excludes UI rendering and iPad hardware.
