# DAWBREAKER — implementation status

This is the honest state of the project. The App Store copy never claims more than what is
marked **Working** here. Update it with every milestone.

**Changelog rule:** every "## " entry below becomes the app's What's New and TestFlight's What to
Test. Write each one as a plain feature note: what changed and how to use it. Never quote, paraphrase
or name the person who asked for it (no "Name: ...", "User: ...", "X asked for..." lines, no pasted
prompts, no "(date, name)" in titles). Titles are "## What changed (date)".

Last updated: Milestone 1.7 (stock plug-ins built in: Red Clip, Console E, MS26; BreakBoss removed 2026-11-06; sequencer stacks 2026-11-06; drum step sequencer with kits, patterns and Drum Buss export 2026-11-06; Alternate Grey / White 2026-11-06; piano roll ⌘Q / ⌘S Strum & Expression 2026-11-06 (card fits on screen, Flam on every note); Label Punch 2026-11-06; input monitoring + Low Latency Mode 2026-11-06; Library preview crash fix 2026-11-06; FX rack Audio FX only, bigger faces + hold to reorder 2026-11-06; FX rack units one size, fit the window 2026-11-06; playhead scrubbing + timeline alignment 2026-11-06; near-zero-latency stock plug-ins 2026-11-06; Shift-drag to copy 2026-11-07; mixer clip drag to copy 2026-11-07; velocity lane fold 2026-11-07; Step Sequencer window 2026-11-07, fixed-size keys + two-finger scroll 2026-11-07; Delete with the Play Surface open 2026-11-07; count-in on by default 2026-11-07; Quick Sampler playheads, waveform and zoom 2026-11-07; Library search 2026-11-07; clips copy and paste onto other tracks 2026-11-07; clips dragged up stay in sight 2026-11-08).



## Quick Sampler: two-finger zoom like the Tracks area (2026-11-08)

- **Two fingers on the Quick Sampler's waveform now work the same way as in the Tracks area and the editors.** Pinch sideways to zoom in and out in time; the spot under your fingers stays put, down to single samples. Pinch up / down to zoom the waveform's height (1× to 16×), which makes quiet tails and fades easy to see. Scroll sideways with two fingers to move through the sample. Each touch is either a scroll or a zoom, never both.
- **Trackpad and mouse:** pinch zooms around the pointer, scrolling sideways moves through the sample, and ⌥-scroll zooms, the same as in the Tracks area.
- While two fingers are down, markers don't move; if the first finger had started dragging one, it is put back.
- The zoom bar shows the time zoom and, when it isn't 1×, the height zoom; Fit resets both.
- Two-finger gestures also work in the full-screen plug-in window (views inside a full-screen window are now only blocked by what sits over that window).
- Code: `UI/QuickSamplerFace.swift` (`RollGestures` on the waveform, `QSWaveWindow.clampedGain`), `UI/GestureShield.swift` (`GestureShields.screenRoot`), `Editors/TwoFingerGestures.swift`. Self-test R QS ZOOM; `tools/qsplayhead/check.sh` (17 checks, passing). Not compiled for iPad here. Manual check: open a Quick Sampler, pinch sideways on a transient until the dots appear, pinch up / down to grow the waveform, two-finger scroll sideways, then tap Fit; open the plug-in full screen and repeat.

## Drag clips up or down onto any track (2026-11-08)

- **A clip moved or Shift-copied up or down stays in sight the whole way.** The lane it is dragged out of is now drawn over the other lanes (and their automation lanes) while the drag lasts, so the clip is never hidden behind the track below and is seen sitting in the lane it will land on, whether that lane is above or below. Let go and it lands on that track; audio still goes only onto audio tracks and MIDI onto MIDI tracks.
- Code: `Model/GestureBox.swift` (`liftedLanes`), `UI/TracksRegionView.swift`, `UI/TracksAreaView.swift`. Self-test R CLIP PASTE also copies a clip up two tracks past a tall lane. Not compiled for iPad here; Codemagic builds from main. Manual check: Shift-drag a clip from the bottom track up two tracks, then a clip from the top track down two tracks with automation lanes shown; both stay visible and land on the track under the finger.

## Smoother screen: dragging, scrolling, playhead and meters (2026-11-07)

- **Dragging no longer redraws the whole app.** Moving or trimming clips, dragging notes, drawing automation, dragging the cycle or punch range, painting steps and drawing a drag-select box used to redraw every view in DAWBREAKER on each step of the finger (mixer strips, every track header, plug-in faces, the control bar), up to 120 times a second. Now only the editor being dragged in redraws while the finger moves; everything else catches up once, when it lets go. With many tracks this is the difference between a drag that stutters and one that follows the finger.
- **Playhead and meters at the screen's full rate.** On a ProMotion iPad the playhead, the meters and the position readouts now move at 120 frames a second, in step with scrolling, instead of 60 (every other frame, which looked like judder next to a smooth scroll). If the screen falls behind it drops to 60 (30 on other iPads) and comes back when it can; Settings › Audio › General › Display Drops shows when.
- **No more hitch every third of a second.** The keyboard shortcut handler checked whether a text field had the keyboard by walking every view on screen three times a second, a regular pause with big sessions. It now asks the system directly.
- **Drag-select and piano-roll marquee change the selection only when it really changes**, instead of on every step.
- Code: `Model/GestureBox.swift` (`session.gesture`), `Model/Session.swift` (`liveEdit`, marquee / drag-select / group-drag / tool-pie properties forward to the box), `Model/Session+Notes.swift`, `Model/Session+Controls.swift`, `Model/Session+Sequencer.swift`, `Model/RegionSelection.swift`, the Tracks area, ruler, lanes, regions, automation lanes, piano roll, velocity lane, audio editor, step sequencer, Inspector and tool pie (`Watching(session.gesture)`), `UI/DisplayClock.swift` (screen rate), `UI/KeyHost.swift` (first responder asked of UIKit). New self-test R GESTURE. Not compiled for iPad here; Codemagic builds from main. Manual check: with a big session, drag a clip, a group of clips, notes in the piano roll, an automation point and the cycle bar: each follows the finger smoothly; meters and the playhead move smoothly while scrolling.

## Copy and paste clips onto another track (2026-11-07)

- **⌘C / ⌘V for clips in the Tracks area.** Pick a clip (or several), press ⌘C, tap another track's header or empty lane, and press ⌘V: the copy lands on that track at the playhead, the original stays. ⌘X cuts. Audio clips go onto audio tracks and MIDI clips onto MIDI tracks; pasting onto a track of the other kind says so and puts nothing anywhere else. Several clips copied together keep their spacing in time and across tracks, counted from the track you paste on. One undo takes a paste back.
- **By touch:** touch and hold a clip › Copy, then touch and hold the empty lane of the other track › Paste (it lands at the playhead).
- **⌘X / ⌘C / ⌘V follow what is picked:** with notes picked in the open piano roll they copy notes, with regions or a range picked in the audio Editor they act there, otherwise they act on clips. ⌘V pastes whatever was copied last.
- **Shift-drag a clip onto another track lands where the finger is.** Dragging a clip up or down now counts each lane's own height (tall and short lanes mixed, automation lanes shown), so the clip lands on the lane under the finger, and while dragging it sits inside that lane instead of floating between two. The Marquee tool's track range counts lanes the same way.
- Code: `Model/ClipPaste.swift` (pure rules), `Model/Session+Regions.swift` (`pasteRegion`), `Model/RegionSelection.swift` (`laneRows`, `laneShift`), `UI/Shortcuts.swift`, `UI/TracksRegionView.swift`, `UI/TracksLane.swift`. Self-test R CLIP PASTE (`Tests/ClipPasteSelfTest.swift`, `Tests/ClipPasteSessionSelfTest.swift`); the pure part passes on Linux (`tools/clippaste/check.sh`, 18 passed). Not compiled for iPad here; Codemagic builds from main. Manual check: copy an audio clip, tap another audio track, ⌘V; try a MIDI track (refused); Shift-drag a clip from a short lane past a tall one.
## Self-Test no longer crashes the app (2026-11-07)

- **Settings › General › RUN SELF-TEST runs to the end again.** New projects start with no tracks, but the save-and-restore check still expected the two tracks new projects used to have, and stopped the app when it reached for the first one. The check now builds its own tracks.
- **A failed check can no longer stop the app.** Every check that reads tracks, lanes, notes, regions or buses the app produced now reads them safely: if something comes out shorter than expected, that line shows as a failed check (✕ with its message) in the Self-Test list instead of closing DAWBREAKER.
- Code: `Tests/SelfTestIndex.swift` (`array[test: i]`, nil past the end), `Tests/SelfTest.swift`, `Tests/AudioEditorSelfTest.swift`, `Tests/PluginSlotSelfTest.swift`, `Tests/SequencerStackSelfTest.swift`, `Tests/TrackRoutingSelfTest.swift`, `Tests/SettingsSelfTest.swift`, `Tests/SendModeSelfTest.swift`. Not compiled for iPad here; Codemagic builds from main. Manual check: Settings › General › RUN SELF-TEST shows a summary (and any ✕ lines) and the app stays open.

## Crash reports name the code that crashed (2026-11-07)

- TestFlight builds now keep the app's function names inside the app, so a crash report saved on the iPad (Settings › Privacy & Security › Analytics Data) says which part of DAWBREAKER stopped, instead of bare numbers. Nothing changes in how the app runs.
- Code: `codemagic.yaml` (archive with `STRIP_INSTALLED_PRODUCT=NO STRIP_SWIFT_SYMBOLS=NO`; symbols are still uploaded to App Store Connect as before). Manual check: the next crash report from a TestFlight build shows DAWBREAKER function names on its frames.

## Smoother playback: lighter on the CPU with any number of tracks (2026-11-07)

- **Plug-in faces rest when the machine stops.** Reels, discs, rotors and the tape echo's loop used to redraw 60 times a second even with the song stopped and nothing playing. They now run while the song plays or sound passes through, coast to a stop like a motor, and then cost nothing until they move again. The SCOPE face on the 500-series rack redraws 30 times a second straight from its capture, instead of every display frame plus a second refresh per tick.
- **No more system random-number calls while audio plays.** Noise and random features (TEST noise, SPRING's tank kick, PULSE random pattern, the random LFO shape, ARP random, GROOVE) asked the system's secure generator for every sample or note, which takes a lock and now and then a system call, a common cause of clicks. They now use a fast generator made for audio; the sound is the same kind of random.
- **The other CPU cores join in only when the mix needs them.** A light session (a few tracks, the step sequencer, a couple of plug-ins) renders on one core again, so no extra threads are woken every buffer. Once the mix takes more than about a third of each buffer's time, the tracks spread across the cores; when it drops back below about an eighth, they come back to one core. Settings › Audio › General › Engine shows which (1 core, light mix, or n cores, heavy mix). At most 6 cores are used, so slower efficiency cores don't hold up a buffer.
- **Stress Test: Big Session.** Two new rows render 200 tracks at once (150 looped audio clips, 50 MIDI tracks playing busy note patterns through a synth, 50 plug-ins, two returns with a reverb) on one core and on every core.
- Code: `UI/GearFaces.swift` (`MotionGate`), `UI/FaceExtras.swift`, `UI/ModuleFace500.swift` (ScopeFace), `Engine/DSPKit.swift` (`AudioRandom`), the modules above, `Engine/AudioEngine.swift` (`spreadAcrossCores`, 35 % on / 12 % off), `Engine/RenderWorkers.swift` (up to 5 workers), `Engine/StressTest.swift` (`mixed`), `UI/SettingsAppPanes.swift`. Self-test R PERF now also checks the big-session mix on one core against all cores (must be identical) and the noise generator; R LATENCY still passes on Linux (`tools/latency/check.sh`, 9 passed). Not compiled for iPad here; Codemagic builds from main. Manual check: with a few tracks, the step sequencer and two plug-ins, playback and the screen should be smooth; Settings › Audio › General shows 1 core (light mix). Then run Big Session and Big Session, All Cores in the Stress Test.

## Search the whole Library from any page (2026-11-07)

- **A search field now sits at the top of the Library on every page**, in both the Classic and the Alternate theme: on the list of pages, in Sample Folders, the plug-in pages, the AUv3 pages and the patch pages. Type and the results replace the page; clear the field (✕) and the page comes back.
- **It finds everything the Library holds:** instruments, Audio FX and MIDI FX (stock, Danger Audio modules and every AUv3 on the iPad, by name, maker or tag), sounds and folders in your Sample Folders (every subfolder, any depth), the step sequencer's drum kits, their sounds and the drum patterns, your instrument / audio / track stack patches, MS26, Red Clip and Console E presets (factory and your own) and Efx Rack chains (factory and your own).
- **Several words narrow it down in any order**, and case, accents and file-name separators don't matter: "kick 808" finds `808_Kick-Hard.wav`; "trap bass" finds the TRAP bank's bass presets. Results are grouped (Instruments, Audio FX, MIDI FX, Drum Kits, Drum Patterns, Sounds, Folders, Patches, Presets), closest names first; the group for the page you searched from comes first. Long groups show 40 with "Show all".
- **Results work like they do on their own page:**
  - plug-ins: tap to add to the selected track (an instrument goes on the selected MIDI track, or a new track), or drag onto a lane, a track header or an editor; hold for New track / Load / Add.
  - sounds: tap to hear it in the preview player under the results (scrub, volume, the same player as Sample Folders); drag onto a track, a header (Quick Sampler / Sequencer Stack) or an editor to add it.
  - folders: tap to open it in Sample Folders; drag to add every sound in it.
  - drum kits: tap to load onto the selected sequencer stack (or start a new Step Sequencer with it); drag onto a track header to make a Sequencer Stack of its sounds.
  - drum patterns: tap to load onto the selected sequencer stack (or a new Step Sequencer).
  - patches: tap to load, the same as on the patch pages.
  - presets: tap to load onto that plug-in on the selected track; if the track doesn't have it yet it's added first (MS26 on a new track when the selected track can't hold an instrument). Chains load onto the selected track's Efx Rack.
- Sample Folders are looked through in the background (nothing is opened on the main thread, and no sound is read, only names), again whenever a folder is added or removed or the Library opens. While that runs the results say so.
- The plug-in pages and the AUv3 pages no longer have their own search boxes; the Library's field covers them.
- Code: `Model/LibrarySearchRank.swift` (matching and ranking), `Model/LibrarySearch.swift` (`LibraryIndex`, the items, what each result does), `UI/LibrarySearchView.swift` (field + results), `UI/EffectBrowserView.swift` (`BrowserPanel`), `UI/SampleFoldersView.swift` (`SampleFolders.bookmarkedFolders`, `startAt`). Self-test R LIBRARY SEARCH. Not compiled for iPad here; Codemagic builds from main. Manual check: open the Library (both themes), type "kick" and see kits, kit sounds and your folder sounds; tap a sound (it plays), drag it onto a lane; type a synth name and tap it; select a sequencer stack and tap a pattern; open a page, type, clear the field and see the page come back.

## Quick Sampler: a playhead for every voice, clip-quality waveform and zoom (2026-11-07)

- **Playheads:** every note the Quick Sampler plays draws its own amber playhead over the waveform, from the moment it is triggered until that voice ends. Each line moves at its voice's own speed (higher keys run faster, Reverse runs backwards, Follow Tempo and loops are followed), runs smoothly between audio blocks, stops at the sample's end and fades out with the release. The newest note's line is the brightest and has a small flag at the top; up to 8 are shown at once. Only the playhead layer redraws while notes play.
- **Sharp waveform:** the sample is drawn the same way audio clips are: one min / max / RMS column per screen pixel from the sample's peak cache, the samples themselves joined by a line once zoomed past one sample per pixel, and a dot on every sample further in. A stereo sample whose sides differ shows a left and a right lane.
- **Zoom:** pinch the waveform to zoom in and out (the spot under the fingers stays put), drag empty waveform to move through the sample while zoomed, or use the new zoom bar under the waveform: the whole sample with the shown part framed (drag or tap it to move), − / + (anchored on the newest playhead when it is in view, otherwise the middle), the zoom amount, and Fit to show the whole sample. Zoom goes all the way in to about 24 single samples across the waveform. Start / end, fade, loop and slice markers follow the zoom, so they can be placed down to the sample. Loading a new sample shows it whole again.
- Code: `Engine/QuickSamplerDSP.swift` (`QSPlayheads`, `publishHeads`), `Stock/QuickSamplerStock.swift` (`playheads`), `UI/QuickSamplerFace.swift` (`QSWave`, `QSPlayhead`, `QSZoomBar`, `QSPinch`, `QSWaveWindow`). Self-tests R QS PLAYHEAD and R QS ZOOM; Linux check `tools/qsplayhead/check.sh` (17 checks, passing). Not compiled for iPad here; Codemagic builds from main. Manual check: load a sample, hold a key: one playhead runs across; play a chord on different keys: one line per note at different speeds; release a Classic note: its line fades; pinch in on a transient until dots appear; drag the S marker there; tap Fit.

## Clips and notes never move during a two-finger scroll (trackpad, mouse or touch) (2026-11-07)

- **The app now knows whether anything is actually pressed.** A trackpad or mouse two-finger scroll presses nothing, but iPadOS still delivers it to the clip (or note) under the pointer as a drag, so the clip slid along with the scroll. The earlier guard waited for the app's own scroll handling to start, which doesn't always happen before (or at all when) the drag arrives. Now every editing drag checks, when it begins, whether a finger, Pencil or click is down; if nothing is, it's a scroll and nothing is moved, trimmed, selected or drawn. Click-dragging with the trackpad or mouse and dragging with a finger work as before.
- **Two fingers on the glass:** a clip, note or audio-region drag stops and is put back the moment a second finger touches the screen, whichever recognizer notices first.
- **No half-moved clips:** if the system cuts a clip drag off without an end (a scroll or a gesture taking over), the clip goes back to where it was.
- Covers the Tracks area (clips, drag-select, Pencil and Marquee on empty lanes, automation), the piano roll (notes) and the audio editor (regions).
- Code: `UI/ToolCursor.swift` (`PressDown`, `PressDownTracker` on the window), `UI/TracksRegionView.swift`, `UI/TracksLane.swift`, `UI/AutomationLaneView.swift`, `Editors/RollNoteGrid.swift`, `Editors/AudioEditorView.swift`. Self-test R PRESS DOWN. Not compiled for iPad here; Codemagic builds from main. Manual check: zoom in, pointer over a clip, two-finger scroll left / right on the trackpad (also with a mouse wheel and with two fingers on the screen, also during playback): the clip stays on its bars; click-drag and finger-drag a clip and its grabbers: they still move and trim.

## Count-in is on by default (2026-11-07)

- **New projects start with COUNT IN switched on at 1 Bar**, so pressing Record clicks one bar (1-2-3-4) before the take starts. The COUNT IN key's lamp is lit in a new project; tap it to turn the count-in off, hold it to pick 2 or 4 bars, or change it in Settings › Project › Recording › Count-in.
- Projects that were saved with the count-in off keep it off; the setting is still saved with each project.
- Code: `ProjectSettings.countIn` default in `Model/Settings.swift`. Self-test SETTINGS COUNT-IN in `Tests/SettingsSelfTest.swift`. Manual check: make a new project, see the COUNT IN lamp lit, press Record at bar 1 and hear a full bar counted in before recording starts.


## Delete works while the Play Surface is open (2026-11-07)

- **Delete deletes whatever is selected even with the Play Surface open**: selected notes in the editor, automation points, clips, or tracks. Before, opening the Play Surface switched off every key except Space, Return, R and P, so Delete did nothing until it was closed.
- Both Delete keys work (Delete / Backspace and forward delete), from a hardware keyboard or the iPad's keyboard cover, and still work if a pad on the Play Surface has just been touched.
- With several tracks selected, Delete removes all of them as one undo step (the same as Delete in the track menu; the master stays).
- Code: `KeyHost.liveWithPlaySurface` in `UI/KeyHost.swift` (keys left on while the Play Surface is open; the raw Delete press is a fallback when a control swallows the key command), `Session.deleteSelection` in `Model/Session+Notes.swift` (multi-track selection). Self-test R KEYS. Not compiled for iPad here; Codemagic builds from main. Manual check: open the Play Surface (P), select a clip and press Delete (it goes), select notes in the piano roll and press Delete, select two tracks and press Delete, play a few notes on the typing keys to confirm they still play.

## Step Sequencer window: keys keep their size, two-finger sideways scrolling (2026-11-07)

- **Steps no longer shrink or stretch when the Step Sequencer window is resized.** Every key is one size (22 pt wide) at any window size: a wider window shows more steps, a narrower one fewer.
- **Two fingers sideways** on the steps (or a trackpad / mouse scroll) move the grid through bars 1–4; the ruler, every lane and every open drop-down lane move together. Up and down still scrolls the lane list. The scroll stops at step 1 and at step 64.
- The window opens 2 bars wide (as much as the screen allows). Stretching it (or ⤢) shows more of bars 3–4 at the same key size; all 4 bars side by side need about 1,730 pt, wider than an iPad screen, so the rest is a two-finger swipe away. The ruler's left side says which bars are showing (BARS 1–2, BARS 2–4…) and reminds you to use two fingers when not every bar fits. The BARS 1–2 / BARS 3–4 page buttons are gone; scrolling replaces them.
- A key or bar drag that turns into a two-finger scroll is taken back with no undo step, as in the piano roll. Two-finger scrolls in the window never move the arrangement behind it, and a window over the sequencer (the FX rack) still keeps its scrolls to itself.
- Code: `SequencerViewport` in `Model/SequencerSteps.swift` (key size, scroll range, step under a point), `Editors/StepSequencerView.swift` (lanes, ruler and drop-downs draw through it; `RollGestures` for the scroll), `UI/FloatingSequencerWindow.swift` (opening width `twoBarWidth`), `RollGestures(shieldID:)` / `shieldsGestures(id:)` so a window's own grid can scroll inside it. Self-tests R SEQ WINDOW (pure ones pass in `tools/sequencer/check.sh`, 49 checks). Not compiled for iPad here; Codemagic builds from main. Manual check: open a SEQ stack's window (E), resize it narrower and wider (keys stay the same size), two-finger swipe left over the steps (bars 3–4 come into view), paint with one finger (still paints), in both themes.

## Step Sequencer: its own movable, resizable window (2026-11-07)

- **The step sequencer opens in its own window**, the same kind of window as the floating FX rack: drag its title bar to move it, drag its left, right or bottom edge or the grip in its lower-right corner to resize it. It stays inside the workspace and remembers where it was left. ⤢ fills the workspace (again puts it back); ✕ closes it.
- **E opens it** (and the Editors key) only when a sequencer stack, one of its lanes or one of their clips is selected; E again closes it. With any other track or clip selected, E opens the Editors pane as before. A new Step Sequencer stack opens with its window showing.
- **2 bars, or 4 when stretched.** The window opens showing bars 1–2 (BARS 1–2 / BARS 3–4 under the toolbar flips between halves). Stretch it wider (about 1000 pt) and all four bars show side by side. A 4-bar pattern shows its remaining notes in bars 3–4; for a 1- or 2-bar pattern the bars past its end show empty and dimmed. Lighting a step there makes the pattern long enough to hold it (2 bars for bar 2, 4 bars for bars 3–4), as one undo step.
- **COPY 1–2 → 3–4** in the window's title bar copies what plays in bars 1–2 of every lane (steps with their velocity, pitch, offset, chance and repeats) onto bars 3–4 and makes the pattern 4 bars. A 1-bar pattern repeats its bar through bars 2–4. One undo step.
- The step grid is no longer in the Editors pane: on a sequencer stack the pane says where the steps are and has an Open / Close Step Sequencer key. Clips a lane exports to the Drum Buss still open in the piano roll.
- Both themes: the window takes the theme's palette and corners like the FX rack. The resize handles sit in the window's own margin, never over a key or a lane's buttons; when the FX rack is also open (a lane's Audio FX…) it shows above the sequencer window.
- Code: `UI/FloatingSequencerWindow.swift` (window, `SequencerWindowGeometry`), `Editors/StepSequencerView.swift` (`visibleBars`, dimmed bars past the pattern), `Model/Session+Sequencer.swift` (`toggleEditor` routing via `editorSequencerID`, `growSequencerPattern`, `copySequencerBarsForward`), `Model/SequencerSteps.swift` (`shown`, `barsToFit`, `grown`, `copiedForward`). Self-tests R SEQ WINDOW in `Tests/SequencerStackSelfTest.swift` and `Tests/SequencerStepsSelfTest.swift` (pure ones pass in `tools/sequencer/check.sh`, 44 checks). Not compiled for iPad here; Codemagic builds from main. Manual check: select a SEQ stack's lane and press E (the window opens at 2 bars), stretch it wide (bars 3–4 appear, empty for a 2-bar pattern), tap COPY 1–2 → 3–4 (bars 3–4 fill), select another MIDI track and press E (the piano roll opens in the Editors pane), in both themes.

## Tracks area and editors: a trackpad or mouse scroll never drags a clip (2026-11-07)

- **Clips stay on their bars while you scroll with a trackpad or mouse.** iPadOS hands a two-finger trackpad scroll to the clip under the pointer as a drag as well as to the scroll, so the clip moved along with the scroll and seemed to stay on screen while the bars went by, then jumped back to its real place afterwards. While a trackpad or mouse scroll runs, clip moves and trims, drag-select and automation drags now stand aside, and a drag the scroll had already started is taken back with no undo step, exactly as for two fingers on the screen. Clips only move when you drag them yourself.
- The piano roll and the audio editor do the same for notes and audio regions.
- Code: `UI/TracksGestures.swift` (the trackpad scroll marks a scroll running), `UI/TracksRegionView.swift` (a drag that met a scroll is taken back for good), `Editors/TwoFingerGestures.swift` (roll and audio editor). Not compiled for iPad here; Codemagic builds from main. Manual check: zoom in, put the pointer over a clip and two-finger scroll left and right on the trackpad (also during playback): the clip scrolls with its bars; then click-drag the clip to check it still moves.

## Piano roll: fold and unfold the velocity lane (2026-11-07)

- The velocity lane under the piano roll now has a **›** key at the left of its top row, next to the Velocity tab, in both themes (Classic and Alternate). Tap it (or the Velocity tab) to fold the lane shut: only its top row stays, and the notes get the rest of the height. The › points right while folded and turns down when open. Tap again to unfold it.
- Folded, the Draw and Ramp keys hide with the lane; unfolding brings them back as they were.
- The lane remembers whether it was folded or open, on this iPad, for every project, including after the app is closed.
- The Alternate header's Velocity menu also has **Fold Velocity Lane** (greyed out while the lane is hidden). Hiding the lane altogether still works as before (VELOCITY in the Classic header, Velocity Lane in the Alternate menu).
- No overlays: folding changes the lane's own height (176 pt open, 38 pt folded), the notes area above shrinks or grows to match, and the lane clips to its box.
- Code: `Editors/VelocityLane.swift` (the › key, `VelocityLane.height(folded:)`), `Editors/PianoRollView.swift`, `Session.velocityLaneFolded` in `Model/Session.swift`. Self-test R VELOCITY FOLD in `Tests/SelfTest.swift`. Not compiled for iPad here; Codemagic builds from main. Manual check: open a MIDI region in the piano roll, tap › (the lane folds to one row and the notes grow), close and reopen the app (still folded), tap › again (the lane and its Draw / Ramp keys return), in both themes.

## Mixer strips: MIDI FX, Instrument and Audio FX plug-in slots, hold and drag to reorder (2026-11-07)

- **Every mixer strip now lists its plug-ins as slots, in both themes** (Classic and Alternate), like Logic's channel strip. From the top: a **MIDI FX** box (green slots, then **+ MIDI FX**), the **Instrument** slot (amber, or **+ Instrument**), and an **Audio FX** box (blue slots, then **+ Audio FX**). Under them the **Efx Rack** key opens the 500-series bays as before (they play after the Audio FX). Returns and the Stereo Out show their Audio FX slots; a Folder Stack's main shows "No Plug-ins" in the same space.
- **+ MIDI FX / + Audio FX / + Instrument** open the same plug-in menu as Quick Track (search, Recent, Danger Audio, Audio Units by developer) and add the pick at the end of that chain. A 500-series module picked there goes to the Efx Rack, as everywhere else. A chain with all eight loaded shows FULL. Touch and hold a + row to paste a copied plug-in.
- **Each slot:** power (bypass), the plug-in's name and the up / down grabber. Tap the slot to open the plug-in's window. **Touch and hold, then drag up or down** to move it in its chain: the slot lifts, the slots it passes slide over to make room, and letting go puts it there (one undo step; the sound follows the new order straight away). Touch and hold without moving for the slot's menu: Copy, Paste, Remove, Open, Bypass, Replace… (swaps the plug-in in the same place), Move Up, Move Down.
- **Strips stay lined up:** every strip in a mixer gets the same number of rows in each box (the most any strip needs, plus the + row), so faders, keys and meters stay level across the mixer whatever each track has loaded.
- The Alternate strip's FX key is now labelled **Efx Rack n/8** (tap: the 500-series bays; hold: Efx Rack or MIDI FX in Quick Track).
- No overlays: every slot is a fixed-height row inside its box, and the boxes clip to their own size.
- Code: `Model/PluginSlotRules.swift` (chain order, uniform rows, heights), `Model/Session+PluginSlots.swift` (`moveAudioFX`, `moveMidiFX`, `replaceAudioFX`, `replaceMidiFX`, `pluginSlotRows`, `Rack.moveLoaded`, `MidiRack.moveLoaded`), `UI/MixerPluginSlots.swift` (the slots, the + rows, the hold-and-drag `PluginSlotGrip`), `UI/ConsoleStrip.swift`, `UI/MixerView.swift`, `UI/AltMixer.swift`. Checks: self-test R MIXER SLOTS (`Tests/PluginSlotSelfTest.swift`: order rule, rows, drag landing, moves / undo / engine order / Replace through a Session) and `tools/pluginslots/check.sh` on Linux with Swift 6.0.3: **38 passed**. Not compiled for iPad here; Codemagic builds from main. Manual check: on a MIDI track add two MIDI FX and three Audio FX from the strip's + rows, hold the first Audio FX and drag it to the bottom (the sound and Quick Track follow), undo, then check the faders still line up across strips with different numbers of plug-ins, in both themes.

## Mixer: hold a strip's clip and drag it onto another strip to copy it (2026-11-07)

- In the mixer (Classic and Alternate), touch and hold a strip's clip tile for a moment, then drag it sideways onto another strip's clip tile, including one that shows NO CLIP. Let go there and a copy of the clip is put on that track at the same place in the song. The original stays where it was. One undo step.
- Audio clips go only onto audio tracks and MIDI clips only onto MIDI tracks. While dragging, the held tile gets a blue edge, the tile under the finger gets a green edge when the clip can go there (an empty tile reads COPY HERE) and a red edge reading AUDIO ONLY or MIDI ONLY when it can't. Letting go on a red tile, on the held tile itself or off the tiles copies nothing.
- The mixer holds still while a clip is held, and dragging to its left or right edge scrolls the strips so a track further along can be reached. A plain tap on the tile still opens the clip in its editor.
- Code: `Model/MixerClipCopy.swift` (`MixerClipDrop` rule, `Session.copyClip(_:fromTrack:toTrack:)`), `UI/MixerClipDrag.swift` (the hold-and-drag, tile lookup, edge scroll, `MixerClipTileState`), `ClipTile` in `UI/ConsoleStrip.swift` (used by both mixers). Self-test R MIXER CLIP COPY in `Tests/SelfTest.swift`. Not compiled for iPad here; Codemagic builds from main. Manual check: on a mixer with two MIDI tracks and an audio track, hold the first MIDI strip's clip, drag it onto the second MIDI strip's NO CLIP tile and let go (a copy appears there and in the Tracks area at the same bar); drag it over the audio strip (red, MIDI ONLY) and let go (nothing copied); undo removes the copy.

## Shift-drag to copy: regions, notes, automation, plug-ins and channel strips (2026-11-07)

- **Regions (audio and MIDI):** hold Shift and drag a region by its middle to copy it; the original stays where it was and an outline shows where the copy lands. Grab the middle, not the edges: the edges still trim, loop and stretch. A region in a multi-selection copies the whole selection. Shift-drag on a region that isn't selected copies just that region (Shift-click without a drag still adds it to the selection or takes it out, and a click on stacked capture clips still picks them as before). The same works on regions in the audio editor.
- **Notes in the piano roll:** select notes, hold Shift and drag them to copy them to a new pitch and / or time. The originals stay put and the copies are selected.
- **Release order:** the copy is decided when the drag is let go. Let go of the mouse, trackpad or finger first while Shift is still down = a copy. Let go of Shift first = a plain move. While dragging, the drawing follows the key: press or release Shift mid-drag and the region / notes / points switch between a copy outline and a move at once. ⌥-drag still copies the same way.
- **Automation between parameters:** in an automation lane's parameter menu, Shift-click (or ⌥-click) another parameter to copy the curve shown onto it. Each point keeps its place in the range (pan's full left → a send's 0 %, full right → 100 %), the beats stay, and the lane switches to the new parameter. The same menu, and the lane's right-click / touch-and-hold menu, have **Copy Curve To ›** for doing it without a key. Shift-drag on automation points copies them too. Each copy is one undo step.
- **Plug-ins onto another track:** in the Efx Rack, hold a unit's bar, then Shift-drag it out of the rack onto another track's header, lane or mixer strip and let go: a copy with all its settings (new instance) goes into that track's first free slot. Quick Track cards work the same way (hold the card, then Shift-drag). Shift-dragged inside the rack it lands on that slot as before.
- **Channel strip settings onto another track:** hold a track header or a mixer strip's name plate, then Shift-drag it onto another track and let go: the channel strip setting (plug-ins with their settings, instrument, MIDI FX, Console E channel, input trim; not the fader, pan, mute or regions) is copied onto that track, and the track order stays as it was. While Shift is down the other rows stay where they are; let go of Shift and the drag is a normal track move again. The Copy / Paste clipboard is left alone.
- **Touch, mouse and trackpad:** a new **Shift key** sits beside Undo / Redo in the control bar (both themes). Hold it with one finger while another finger drags, or double-tap it to latch it on (it stays lit with a bar under the arrow; tap once to let go) for a mouse, trackpad or one hand. With a keyboard attached, the keyboard's Shift does all of the above.
- Code: `Model/CopyDrag.swift` (the pure rules: `ShiftKeyLatch`, `TrackDropTargets`, `AutomationCopy`, `NoteCopyDrag`), `Model/Session+CopyDrag.swift` (`copyHeld`, `CopyKeyLive`, `copyAutomation`, `pickAutomationTarget`, `copyAudioEffect` / `copyMidiEffect(toTrack:)`, `copyChannelStrip(from:to:)`), `UI/CopyKey.swift` (Shift key, `.trackDropTarget`, `.trackDropShield`), `UI/TracksRegionView.swift`, `Editors/RollNoteGrid.swift`, `Editors/AudioEditorView.swift`, `UI/AutomationLaneView.swift`, `UI/RackDrawerView.swift`, `UI/QuickTrackView.swift`, `UI/TrackReorderGesture.swift`, `UI/ShellBars.swift`, `UI/AltShell.swift`. Self-tests R COPY DRAG (`Tests/CopyDragSelfTest.swift`, `Tests/CopyDragSessionSelfTest.swift`); the pure rules run on Linux with Swift 6.0.3 by `tools/copydrag/check.sh`: **21 passed**. Not compiled for iPad here; Codemagic builds from main. Manual check: Shift-drag a region by its middle and let go with Shift down (copy), then again letting go of Shift first (move); hold the control bar's Shift key with one finger and drag notes with another; Shift-click Pan → Send 1 in an automation lane's menu; hold a rack unit's bar and Shift-drag it onto another track's header; hold a mixer strip's name plate and Shift-drag it onto another strip.

## Tracks area: each clip's grabbers trim only that clip, clips stay put while scrolling (2026-11-07)

- **Two clips side by side:** the right clip's grabbers now work. The lane draws clips in time order, so a later clip sits on top of the one before it and its left grabber is the one under the finger or pointer where the two meet. A left grabber only ever moves that clip's left edge, and a right grabber only that clip's right edge, with a mouse, trackpad or finger.
- **Trims never move other clips.** With two clips selected (clips lying over each other select together), dragging one clip's grabber used to trim the other clip as well, so the clip next to it appeared to be trimmed from the wrong side. Moves and ⌥-copies still carry the whole selection.
- **Scrolling and zooming never push the clips right.** The arrangement can't scroll or zoom to before bar 1 any more, so a two-finger scroll left (or a pinch) at the song start stops with bar 1 on the left edge instead of sliding every clip to the right. Clips stay on their bars at every zoom.
- Code: `UI/TracksRegionView.swift` (trims on the grabbed clip only), `UI/TracksLane.swift` and `Model/Regions.swift` (`RegionEdge.layered`), `Model/LiveBoxes.swift` and `Model/Session+Layout.swift` (scroll never below beat 0). Self-tests R TRACKS TRIM (on device). Not compiled for iPad here; Codemagic builds from main. Manual check: two clips touching on one track, select both, drag the right clip's left grabber and then its right grabber (only the right clip changes); two-finger scroll left at bar 1 (nothing slides right).

## The mix renders on every CPU core (2026-11-07)

- **Tracks now render side by side on all of the iPad's cores** instead of one after another on a single core. Each block, every track's own work (its regions or instrument and its plug-ins) is shared out across the cores; the sends, faders, buses, stacks and master then mix in the usual order. The sound is exactly the same as before, sample for sample. Expect roughly 3 to 4 times the tracks and plug-ins before the DSP load fills up on a 4-core iPad, and more headroom at the 64-sample Low Latency buffer.
- **Settings › Audio › General › Engine:** **Use All CPU Cores** (on by default) and a **Rendering On** row that shows how many cores the mix is using. Turn it off to go back to one core.
- **Stress Test:** a new **100 Tracks + Plug-ins, All Cores** row renders the plug-in test mix on every core and shows how much of each block's time it needs.
- Code: `Engine/RenderWorkers.swift` (worker pool: realtime time-constraint threads sized to the I/O buffer, lock-free task claiming), `Engine/AudioGraph.swift` (`GraphSnapshot.renderFront`, `parallelTracks`, heaviest tracks first), `Engine/AudioEngine.swift` (`useAllCores`), `Engine/StressTest.swift`, `Model/Settings.swift`, `UI/SettingsAppPanes.swift`. Checks: `tools/multicore/check.sh` on Linux with Swift 6.0.3 and swift-atomics (every task runs exactly once per block over 10,000 blocks, results identical to one core, a second caller is refused, **3.8× faster** on a 4-core machine); self-test R PERF now renders the stress mix on one core and on all cores and requires the two outputs to be identical (with and without plug-ins). Not compiled for iPad here; Codemagic builds from main. Manual check: open Settings › Audio › General, run 100 Tracks + Plug-ins and then the All Cores row, and compare.

## Stock plug-ins: near-zero latency (2026-11-06)

- **IR ROOM now has no latency at all** (it was 512 samples, 10.7 ms). The convolution is split three ways: the first 63 samples of the room run directly on the vector unit, the next stretch through a small 64-sample FFT stage and the long tail through the 512-sample one, each lined up so the sum is the whole room from the very first sample. The reverb starts on the same sample as the dry sound, so PRE is now exact (0 ms means no gap) and Low Latency Mode keeps IR ROOM on while you monitor. Every space sounds as loud as before.
- **REEL delays by 1.5 ms** instead of 5.3 ms. Its hiss and crackle noise now come from a fast generator made for the audio thread (same white noise).
- **TUNE answers in 10 ms** instead of about 20 ms (shorter pitch grains, still two cycles of a low voice). It now reports its true delay, so the slot's Dry / Wet lines up, and TUNE's own MIX knob no longer combs when set below 100 %. VOXFORM's MIX knob is lined up the same way.
- Every stock plug-in at 48 kHz: **0** for Console E, PRISM EQ, DOWNSHIFT, IR ROOM and every EQ, compressor, delay, modulation, drive and reverb module; **0 to 5 samples** for Red Clip (its oversampling filters); **72 samples (1.5 ms)** for REEL, and for BRICK and MASTER (limiter look-ahead); **481 (10 ms)** for TUNE; **768 (16 ms)** for RESTORE (spectral analysis); **1106 (23 ms)** for VOXFORM (formant grains). The last three need to look ahead by nature; Low Latency Mode bypasses them on a monitored track.
- Code: `Engine/FFTConvolver.swift` (`ZeroLatencyConvolver`; `PartitionedConvolver` takes a partition size and is now exact at unit gain), `Catalog/Modules/SpectralModules.swift` (IR ROOM renders in blocks), `Catalog/Modules/VisualModules.swift` (REEL, VOXFORM), `Catalog/Modules/PitchModules.swift` (TUNE), `Catalog/Modules/TimeModules.swift` (`GrainShifter.latency`). Self-test R LATENCY (`Tests/LatencySelfTest.swift`, 9 checks), run on Linux with Swift 6.0.3 against the real modules by `tools/latency/check.sh`: **9 passed** (the convolver matches a plain convolution to 2e-6). The check against Apple's own vDSP runs on the iPad with the other self-tests. Not compiled for iPad here; Codemagic builds from main. Manual check: put IR ROOM on a snare with PRE at 0 and MIX at 100: the room starts with the hit, with no gap.

## Stacked capture clips select together, and Join merges them (2026-11-06, Tyrone)

- Tyrone: "when capture recording has 2 clips on top of each other, click and dragging to select the clips needs to select them both together, in the context menu in the bounce section we need to activate the join. join will join these 2 midi clips together with the notes now on 1 clip together, removing the overlap".
- **Selecting a stack** (`Session.overlapStack` / `selectRegionStack`, `Model/RegionSelection.swift`; `UI/TracksRegionView.swift`): a plain click, or a click-drag that starts on a clip, now picks that clip and every clip stacked on it on the same track (anything overlapping it in time, and anything overlapping those). Dragging moves them together, ⌥-drag copies them together. Shift-click still adds or removes one clip. A clip already in a multi-selection keeps that selection. Drag-select on empty lane space already took every clip it touched, stacked ones included.
- **Join is active** (region menu › Bounce and Join › **Join n Regions**, `Session.joinCandidates(trackID:regionID:)`): it now works on the Marquee selection, else the selected clips on that track (stack click, drag-select, Shift-click), else the clips stacked under the one you right-clicked. Before, it was greyed out unless you'd used the Marquee tool.
- **MIDI Join removes the overlap** (`Session.joinedMidiRegion` / `mergedOverlaps`): one clip from the first start to the last end holds every note where it played. Notes of one pitch that overlap (the same note in two captures, or one ringing into the next) become a single note from the first start to the last end, at the louder velocity. Notes that only touch stay separate. Audio Join is unchanged (rendered).
- Self-tests R CAPTURE STACK (7 checks in `Tests/SelfTest.swift`: stack picks both, a clip apart stays alone, joined span, overlapping same-pitch notes merged, louder velocity kept, touching notes kept apart, a duplicate note kept once). Those lines passed on Linux against a copy of the pure functions; the iPad app was not compiled here (no Xcode), Codemagic builds from main.
- Manual check on the iPad: make two Flashback captures over the same bars, click one: both light; right-click › Bounce and Join › Join 2 Regions: one clip with every note, no doubled notes.

## Tracks area: zoom never pulls the grid away from bar 1 (2026-11-06)

- Zooming out near the start of the song no longer opens a shaded empty strip before bar 1 that pushed the whole grid, ruler and clips to the right. Bar 1 now stays on the left edge of the lanes at every zoom, as in Logic; away from the song start a pinch still keeps the clip under your fingers.
- Code: `Model/Timeline.swift` (`ZoomLock.start`, `BeatMap.scrollAfterPan` never go below beat 0). Self-test R TIMELINE updated (17 checks, run on Linux with Swift 6.0.3 by `tools/timeline/check.sh`: **17 passed**). Not compiled for iPad here; Codemagic builds from main. Manual check: with the view at bar 1, pinch out over a clip: bar 1 stays at the left edge.

## Tracks area: clip grabbers trim at every zoom, pinch keeps clips under each finger (2026-11-06)

- **Trim grabbers work after a zoom or scroll.** A clip's drag read its position in a space that didn't move with the clip, so once a zoom or scroll moved the clip away from the lanes' left edge, a grab on its start or end grabber landed in the middle and moved the clip instead of trimming it (and trims, fades, Marquee and Scissors cuts landed on the wrong beat). Every clip gesture now reads the lane's own space: the grabbers are always the clip's first and last 16 pt, and the edge lands on the beat under the finger / pointer.
- **Trim finer the closer you zoom.** With Snap on Line (the default) a trim snaps to the grid line the zoom draws, from a bar zoomed out down to 1/128 beat zoomed all the way in; the Snap readout shows the current value.
- **Pinch / spread: the clip stays under each finger.** A time pinch now scales by how far apart the fingers are sideways (not the slanted distance between them), and it starts from where the fingers came down, so the beat under each finger stays under that finger the whole way, even when the fingers aren't level or only one of them moves. The clip grows and shrinks in place around the fingers instead of sliding.
- Code: `UI/TracksRegionView.swift` (gestures in `TrackLaneView.space`), `UI/TracksLane.swift`, `Editors/TwoFingerGestures.swift` (`TwoFingerSession`: sideways span for time zoom, first step anchored where the fingers came down), `UI/TracksAreaView.swift`. Self-tests R TRACKS PINCH and R TRACKS TRIM (on device); the pinch rule was also run on Linux against the real `TwoFingerSession` and `ZoomLock` (each finger's beat stays within 1e-13 pt). Not compiled for iPad here; Codemagic builds from main. Manual check: zoom in on a clip with a pinch over it (it grows around your fingers), then drag its right and left grabbers (it trims, finer the closer you are zoomed).

## FX rack: every unit the same size, whole face fits the window (2026-11-06)

- **Every unit in the FX rack is now the same width and height**, loaded or empty. Faces with different shapes (Console E, Red Clip, Edge and the other faceplates) are scaled down uniformly to fit that one bay and sit centred in it; nothing is stretched or restyled.
- **The whole face and its Dry / Wet bar always show.** Unit height comes from the rack window (docked or floating), so nothing is cut off at the bottom and the rack only scrolls sideways. Make the rack window taller to make every face bigger.
- Console E and Red Clip show their whole panel in the rack (no up / down scrolling inside the face); their plug-in windows still open zoomed in as before.
- Units stay flush side by side with no outlines, and holding a unit's bar and dragging still moves it along the chain.

## Tracks area: smooth playhead scrubbing, ruler / grid / clips locked together at every zoom (2026-11-06)

- **The ruler no longer slides off the grid.** Zoomed in close, a cycle (or punch) band wider than the screen made the ruler wider than the lanes and it was centred over them, so the bar numbers sat up to half a band away from the grid lines and the clips. The ruler is now exactly the lanes' width and draws only the part of each band that is on screen.
- **One beat-to-position mapping** (`BeatMap`) is shared by the ruler, the grid, every region, the automation lanes and the playhead, so a beat lands at the same x in all of them at every zoom. Grid lines and ruler ticks are made from whole multiples of their step (never added up step by step) and both are centred on the exact x, so they can't creep apart far along the song or at the finest zoom (1/128 beat).
- **Scrub the playhead smoothly.** Drag its head or line with a finger, mouse or trackpad and it follows exactly, every frame, with no snapping. The ruler's bar-number row scrubs too: touch or click there and drag. While dragging the playhead is drawn from the drag itself, not from the engine (which idles at 10 updates a second while stopped), and after letting go it stays put until the engine catches up, so it never jumps back and forth. The counter updates at full rate while scrubbing. (The drag used to measure the finger against the playhead's own moving position and snap to the grid, which made it skip about.)
- **Pinch / spread zoom stays on the fingers.** Two-finger pinch, trackpad pinch, ⌥-scroll and the zoom keys all go through one zoom rule (`ZoomLock`): the beat under the fingers when the pinch starts stays under the fingers for the whole pinch, in and out, and moves with them if they move. Zoom only redraws the Tracks area now (the zoom value moved off the session into the Tracks area's own scroll box), so pinching is lighter.
- **Zooming out near bar 1 no longer slides the clips.** The view may show a shaded strip before bar 1 instead (at most 90 % of the view); scroll forwards to close it. Nothing can be placed or recorded in that strip, and a hand scroll never goes further back than the song start.
- Code: `Model/Timeline.swift` (new: `BeatMap`, `ZoomLock`, `ScrubRule`), `Model/LiveBoxes.swift` (`ArrangeScroll.pointsPerBeat` / `map` / `zoomLock`, new `PlayheadScrub`), `Model/Session+Transport.swift` (`scrubPlayhead`, `endScrub`), `UI/TracksRuler.swift` (ruler, `RulerBand`, grid, playhead), `UI/TracksAreaView.swift`, `UI/TracksGestures.swift` (pinch end), `UI/TracksRegionView.swift`, `UI/TracksLane.swift`, `UI/AutomationLaneView.swift`. Self-test R TIMELINE / R SCRUB (`Tests/TimelineSelfTest.swift`, 17 checks, run on Linux with Swift 6.0.3 by `tools/timeline/check.sh`: **17 passed**). Not compiled for iPad here; Codemagic builds from main. Manual check: zoom in until the cycle band is wider than the screen and check bar numbers sit on the grid's bar lines and clip edges; drag the playhead slowly with a finger, a mouse and the trackpad (no jumps, no snapping); pinch in and out over a clip near bar 1 and away from it (the clip stays under the fingers).

## Drum step sequencer: 4-bar lanes, drop-down lanes, note repeats, kits and patterns, export to the Drum Buss (2026-11-06)

- **It replaces the earlier Step Sequencer grid** (one sequencer, not two). A sequencer stack is still a Summing Stack (SEQ n) with one Quick Sampler track per lane, so every lane keeps its own Audio FX, fader, pan, M / S and meter, and the stack's main sums them.
- **Make one:** + (Add Track) › Step Sequencer (drum kit), or New Track / Create Track › Step Sequencer: a lane for every sound of a kit. Sounds dropped on the track headers › Sequencer Stack / Add to SEQ n, Create Sequencer Stack in a region's or track's menu, and sounds dropped on the sequencer still work (each sound a lane). Arrangement drops still load audio.
- **The look of the screenshots:** near-black lanes of tall grey keys, light and dark by beat, a red line under the bar ruler (1, 1.2, 1.3, 1.4, 2 …) showing where the song is. **A key looks the same lit or not; only its lamp lights red.** Repeats show as dots in the lamp, a pitch as +n under it, a step that only sometimes plays has a dimmer lamp.
- **4 bars of 16 steps** (BARS 1 / 2 / 4). When the screen is too narrow for 64 keys, BARS 1–2 / 3–4 above the lanes pages the grid.
- **Tap** a key on / off, **drag along** a lane to paint, **pull down on a lit key** for note repeats (2 … 8 in the step; push up for fewer).
- **Drop-down lanes:** ▶ on a lane opens VELOCITY, PITCH, OFFSET and CHANCE tabs; drag a bar up or down (or across bars). PITCH is a small note grid with KEY, scale, SNAP (dragged pitches stay in the key), FIT (moves the lane into the key) and + / − (an octave). The dice randomise that value. CHANCE really plays: the engine rolls each note every time round (new `MidiNote.chance`, read in `MidiTrackPlayer`).
- **Lane menu** (right-click or hold a lane): Fill Every Step / Every 2 Steps / Every 4 Steps, Randomize, Humanize, Quantize, Clear Lane, Export MIDI to Drum Buss, show / hide the drop-down, Audio FX…, Remove Lane. Each lane also has VOL and PAN knobs (up / down only, like every knob), a green lamp (lane on / off), a dice (a new part from the loaded pattern's style) and ✕ (clear).
- **SWING** (on / off key + amount knob), **HUMANIZE** (press to nudge every lane's velocity and timing; the knob sets how much) and **QUANTIZE** (everything back on the 1/16 grid) in the toolbar. VEL sets new steps' velocity; CLEAR empties every lane; AT BAR ◀ ▶ / ⤓ moves where the pattern plays.
- **KIT and PATTERN drop-downs with ◀ ▶:** 438 kits (by genre tab › genre) and 1,804 patterns (by style), brought back as plain data from the old drum machine's stock kits, sounds and pattern bank (`Resources/DrumKits`, made by `tools/drumkits/build_kits.py`). Nothing in them or the UI says BreakBoss, BreaKing or BK. A kit swaps every kit lane's sound and keeps the steps; a pattern fills the kit lanes and brings its swing (the song's tempo stays).
- **Export to the arrangement:** the MIDI key on a lane puts one pass of it on a **new track with its own MIDI clip** inside a **Summing Stack called Drum Buss** (made the first time, reused after). The track has the lane's sound, Audio FX, fader and pan; notes sit on C1 + each step's pitch, so double-clicking the clip edits the pitch in the piano roll. The lane's lamp goes off so the part doesn't play twice (turn it back on any time).
- Every edit is one undo step (drags too). Older stacks from earlier today open with their steps read from their notes. Nothing is drawn over anything else: ruler, lanes and drop-downs are their own rows.
- Note: the sequencer uses its own look (grey keys with a soft gradient, red lamps) to match the reference screenshots; the rest of the shell stays flat.
- Code: `Model/SequencerSteps.swift` (lanes, steps → notes, fills, repeats, humanize / quantize, patterns), `Model/Session+Sequencer.swift` (lanes as tracks, kits, patterns, Drum Buss export), `Model/DrumKitLibrary.swift`, `Editors/StepSequencerView.swift` (new UI), `Engine/MidiTrackPlayer.swift` (chance), `Model/Regions.swift`, `Model/Project.swift` (`Track.drumLane`), add-track menus. Self-tests R SEQ STEPS (38, run on Linux with Swift 6.0.3: **38 passed**), R SEQ STACK and R SEQ KITS (on device). The chance roll was also run on Linux (30 % chance played 1,217 of 4,000 passes, every note-off matched). Not compiled for iPad here; Codemagic builds from main. Manual check in Tests/SelfTest.swift ("Drum step sequencer").

## Piano roll: pan / volume column removed (2026-11-06)

- The Alternate theme's Midi Window piano roll no longer has the pan knob, volume fader and dB readout column left of the keys. The keyboard now starts at the window's left edge and the note grid gets that 96 pt back. The track's pan and volume are still in the mixer, the Fader dock and the track header.
- Code: `Editors/PianoRollView.swift` (`AltRollChannel` and the side column removed; grid, velocity lane, zoom and pointer maths no longer offset by it). Syntax-checked only, not compiled for iPad here; Codemagic builds from main. Manual check: Alternate theme, open a MIDI region in the Midi Window: keys at the left edge, notes still land under the finger / pointer, pinch zoom stays under the fingers.

## Strum & Expression card fits on screen, clear switches, Flam on every note (2026-11-06)

- **The whole card shows now.** The piano roll's ⌘S Strum & Expression card opened downwards from the roll and ran off the bottom of the screen behind the bottom bar, hiding the Expression sliders and the Reset / Accept keys. It now opens upwards from the middle of the roll and is laid out wide and short (about 330 pt tall): Start on the left, End with the option switches and Reset / Accept in the middle, Expression on the right. The lower half of the notes stays in view while you shape them. In a narrow window it stacks Start | End over Expression, and only in a window too small for either does it scroll instead of cutting off.
- **Every knob shows its value.** Start Time, Start Velocity and End Time each have a STRENGTH and a TENSION virtual knob (slide up / down, Shift for fine, double-tap to reset) with the value printed under it.
- **Clear on / off switches** for Start, End, Preserve end, Trigger ahead, Chop chords and Alternate direction: each is a row with its name and a switch, and the whole row is one tap target.
- **Expression sliders, each with a typed value:** Humanize, Strum, Flam, Flam velocity and Swing.
- **Flam works on every note.** In a chord, every note after the first lands the Flam time behind it (as before). A note on its own now gets a flam stroke: a softer grace note of the same pitch the Flam time before it, so drum hits and single-note lines flam too. **Flam velocity** (10–100 %, default 60 %) sets how loud the grace note is. Grace notes preview live, land with Accept as part of the one undo step, and ✕ takes them away again.
- Code: `Editors/NoteExpressionWindow.swift` (wide / stacked / scrolling layouts, `ExpressionSwitch`, knob labels, Flam velocity slider), `Editors/PianoRollView.swift` (popover pinned to the middle of the roll, opening upwards), `Model/NoteExpression.swift` (`flamVelocity`, `flamStroke`, `graceID`). Self-tests R EXPRESSION (a lone note's grace note: pitch, timing, velocity, stable ID; chords add no notes) and R EXPRESSION WINDOW (Flam preview adds grace notes, ✕ removes them). The expression rules compiled and run on Linux with Swift 6.0.3: **29 passed**. The window is syntax-checked only, not compiled for iPad here; Codemagic builds from main. Manual check: select a chord and some lone notes, press ⌘S: the whole card is visible above the bottom bar; flip each switch, turn each knob, move Flam (grace notes appear before the lone notes), Accept, then Undo once.

## Changelog and notes are plain feature notes now (2026-11-06)

- What's New and TestFlight's What to Test now read as plain feature notes. Quotes of requests and names were taken out of every changelog entry, the design docs and the code comments, and each entry was rewritten to say what changed.
- New rule at the top of this file: entries never quote, paraphrase or name whoever asked for a change. CODE_GUIDE says the same.
- The What's New script compares entry titles without their "(…)" notes, so the rewritten titles don't all come back as new in the next build.
- No app behaviour changed. Code: `docs/STATUS.md`, `docs/DESIGN_RULES.md`, `docs/SIGNAL_PATH.md`, `DAWBREAKER.swiftpm/CODE_GUIDE.md`, `codemagic/scripts/whats_new.py`, comments only in the Swift files and `tools/face_tags.py`.

## Every knob: click (or touch) and slide up / down only, Shift for fine (2026-11-06)

- **One way to turn every knob in the app:** click (trackpad / mouse) or touch, then slide up to turn it up and down to turn it down. Sideways does nothing, with every input. This covers the mixer, Fader dock, track headers, every plug-in face (PRISM EQ, DOWNSHIFT, Quick Sampler, the 500-series modules, Console E's and Red Clip's panels, MS26, the gear faces) and the windows (Strum & Expression).
- **Circular drag is gone.** Settings › Knobs › Knob Drag is removed; with it set to Circular every knob followed the finger round its centre, (PRISM EQ's knobs included). Nothing in the app turns a knob round any more.
- **One steady rate.** The speed-based fine rate (slow drag = a fifth of the speed) is gone from every knob: it made trackpad drags crawl and the rate jump about. A knob now moves the same amount for the same slide, fast or slow. **Hold Shift** for fine (a fifth of the rate). The weight stays (450 pt of slide for a full sweep, 6 pt break-away; Red Clip's knobs keep their 900).
- **Replaces the 500-series mouse left / right** from earlier today (dc82732): sideways never turns any knob now, mouse included. The swipe / scroll turning stays removed.
- **Console E's own channel-strip face** (the Console E window's strip, its own knob code, not KnobTurn) gets the same rules: up / down only (it used to count right as up), one steady 0.6 °/pt, Shift 0.12 °/pt, no circular. This is a hand edit in a ported file (`Stock/ConsoleE/CEChannelStripView.swift`); the patch for the Console E app's repo is in the project files: `patches/consolee-knobs-up-down-only.patch`.
- Faces and art untouched; only the gestures changed (plus comment text and MS26's VoiceOver hint).
- Code: `UI/KnobTurn.swift` (mode always vertical; Shift-only fine; hover / pointer and 500-series code removed), `UI/SettingsAppPanes.swift` (Knob Drag row removed, footer), `Stock/ConsoleE/CEChannelStripView.swift`. Self-tests R KNOB: a slow drag keeps the same rate, Shift is a fifth, every knob is vertical, sideways never turns, plus the earlier checks. The KnobTurn maths and its 20 checks compiled and run on Linux with Swift 6.0.3: **20 passed**. Not compiled for iPad here; Codemagic builds from main. Manual check: PRISM EQ, a 500-series module and the mixer: click-drag each knob slowly up / down (steady), sideways (nothing), with Shift (fine).
## FX rack faces much bigger, flush side by side, hold to reorder (2026-11-06)

- **Bigger:** every face in the FX rack now draws at 560 pt tall (was 320), about 1.75× bigger, with its own proportions. Only the size changed: no face was restyled. The floating rack window opens taller (up to 800 pt, 90 % of the workspace) to fit a whole face. A window or dock shorter than a face scrolls up / down as before, and resizing still never stretches a face.
- **No outlines, side by side:** units sit flush, with no gaps, no border round each unit, no blue selection outline, no accent outline on a drop target, and no dashed outline on an empty bay (it's a plain blank panel with + SLOT n). The face fills its unit edge to edge. The unit's slim bar (≡ number, name, IN, A/B, ⋯) is above it and Dry / Wet below, as before.
- **Hold to reorder, like tracks:** touch and hold a unit's bar for a moment, then drag it sideways. It lifts and follows your finger, the units it passes slide over to make room, and letting go puts it there. This changes the insert order, as one undo step ("Reorder rack"). Near the left / right edge the rack scrolls by itself. ⌥ held as you let go copies it there instead (the old ⌥-drag). It uses the same gesture and motion as the Tracks area and the mixer. The old wiggle mode (DONE key) and the ◀ n ▶ keys over each face are gone. VoiceOver has Move left / Move right on each unit.
- A wide face can reach either end: in the rack the place is decided by its leading edge (dragging left) or trailing edge (dragging right) passing a neighbour's middle (`TrackReorderPlan.byEdge`). Tracks and mixer strips are unchanged.
- Code: `UI/RackDrawerView.swift` (`faceHeight` 560, flush cavity, `RackUnitReorder`, `RackUnitGrip`, `ModuleFrame` without outline, dead slot-card row and wiggle reorder removed), `Model/TrackReorder.swift` (`byEdge`), `UI/FloatingRackWindow.swift` (taller default). Self-test R RACK UNITS (face size, fixed empty-bay ids, landing, slide to make room, a wide face reaching the end). Not compiled here (no Swift toolchain in this session); Codemagic builds from main. Manual check: load three modules, hold one's bar, drag it past the next one, let go (order changes in the chain and the sound); scroll the rack sideways normally without holding.

## FX rack is Audio FX only (2026-11-06)

- **What it held before:** besides its eight Audio FX bays, the FX rack (docked or floating) had a MIDI FX / AUDIO FX switch on tracks that take an instrument. MIDI FX opened green MIDI FX bays in the rack, and the rack could still open the instrument browser.
- **Now:** the FX rack shows only the track's Audio FX. The MIDI FX / AUDIO FX switch is gone, its browser lists only 500-series Audio FX, and anything else is refused with "… IS NOT AN AUDIO FX — THE FX RACK HOLDS AUDIO FX ONLY". Its title always reads EFX RACK n/8 (docked bar and floating window). Copy / Paste / Reorder in the rack are Audio FX only.
- **MIDI FX and the instrument** stay where Logic keeps them: Quick Track (Plug-ins window › Track), before the Audio FX. A MIDI FX opens its 500-series face in its own plug-in window from there, as before. Nothing loaded is lost or moved.
- **MIDI FX key** (Classic mixer strip) and **FX › MIDI FX** (Alternate mixer hold menu) now show the track's MIDI FX in Quick Track instead of the rack. A docked FX rack steps aside so Quick Track shows; a floating one stays open. The Classic key lights while Quick Track shows that track's chain, and tapping it again closes the Plug-ins window.
- 500-series faces are untouched.
- Code: `UI/RackDrawerView.swift` (MIDI section, instrument bar and `MidiModuleFace` removed), `Model/Session+Rack.swift` (`openRack(_:)` / `toggleRack(_:)` without a section, `showMidiFX`, `toggleMidiFX`, `midiFXShowing`), `Session.rackSection` removed, `UI/MixerView.swift`, `UI/AltMixer.swift`, `UI/FloatingRackWindow.swift`, `UI/RootView.swift`. Self-test R RACK AUDIO ONLY "the MIDI FX key must show Quick Track's MIDI FX, never the FX rack". Not compiled here (no Swift toolchain in this session); Codemagic builds from main. Manual check: on a MIDI track open EFX RACK (no MIDI FX switch, Audio FX only), then tap MIDI FX on the strip (Quick Track opens on its MIDI FX).

## 500-series knobs: click-drag up / down; with a mouse left / right too (2026-11-06)

- **Every knob on a 500-series face** (the Danger Audio modules, Console E's and Red Clip's 500-series panels, in the Efx Rack and in their own windows) now turns only by click (or touch) and slide: up = up, down = down. Settings › Knobs › Knob Drag: Circular no longer applies to them.
- **With a trackpad or a finger:** up / down only; sideways does nothing.
- **With a mouse:** up / down, and left / right as well (right = up, left = down).
- Shift held = fine, as on every knob. No swipe or scroll turning. Only the gesture changed: the faces, art and layout are untouched (`.knobs500()` sets an environment flag and draws nothing).
- **How it tells a mouse from a trackpad (limit, said plainly):** iPadOS doesn't say which device moves the pointer. A mouse wheel scrolls in steps and a trackpad scrolls smoothly, so the app notes which kind the last scroll was. Until you've scrolled once with the mouse wheel it counts as a trackpad (up / down only). An Apple Magic Mouse scrolls smoothly, so it counts as a trackpad.
- Code: `UI/KnobTurn.swift` (`sideways` turns, `knobs500()` / `knobSeries500` environment, `PointerDevice` scroll-kind watchers that never begin), `.knobs500()` on the faces in `UI/RackDrawerView.swift`, `UI/PluginWindowView.swift`, `Stock/ConsoleEStock.swift`, `Stock/RedClipStock.swift`. Self-test R KNOB "a 500-series knob turns left / right with a mouse (right = up), never with a trackpad". The KnobTurn maths and its 20 checks compiled and run on Linux with Swift 6.0.3: **20 passed**. Not compiled for iPad here; Codemagic builds from main. Manual check: open a 500-series module, trackpad click-drag a knob up / down (turns) and sideways (nothing); with a mouse, scroll the wheel once anywhere, then drag left / right (turns).

## Sequencer stack drop flow matched to Logic: headers ask "Create new track with…", the arrangement loads audio (2026-11-06)

- **In the recording:** a sound dropped on the track headers opens *Create new track with…* (Sample Alchemy / Quick Sampler / Drum Machine Designer / Cancel). Dropped on the arrangement, it becomes an audio track with the clip, no question. DAWBREAKER now does the same.
- **Arrangement (the lanes, and the empty space under them):** sounds load as audio, never a menu or the sequencer. The clip lands at the drop beat on the audio track under your finger, or on a new audio track. Several picked sounds land end to end. A sound on a sequencer stack's lane is audio too.
- **Track headers (the Tracks area, and the empty space under them):** sounds open **Create new track with…** at the drop point. Nothing is added until you pick:
  - **Quick Sampler:** one sound, a new track with it mapped from C1. This is the old Sample to Keyboard. It's hidden when several sounds were dragged.
  - **Sequencer Stack:** a new SEQ n with one Quick Sampler track per sound, and the Step Sequencer opens.
  - **Add to SEQ n:** only when dropped on a sequencer stack's main or row. Each sound becomes a new row.
  - **Cancel**, or tap outside the menu.
- Also: an audio region's menu has **Create Sequencer Stack** (from that region's sound, or from every picked audio region's sound) and **Sample to Keyboard**. A track's menu has **Create Sequencer Stack** (every audio region on the picked audio tracks). The audio stays where it is. Sounds or a folder dropped on the Step Sequencer grid still add rows.
- This replaces the first version of this morning's sequencer stacks (entry below). That version made a stack straight from a drop on any empty space, the lanes included.
- Code: `Model/HeaderDrop.swift`, `UI/SampleDropChoiceView.swift` (Create new track with…), `UI/TracksAreaView.swift`, `UI/DragPayload.swift` (no sequencer paths from the arrangement), `Model/Session+Sequencer.swift` (`createSequencerStack(fromRegions:/fromRegion:/fromTracks:)`, `audioSounds(ofRegions:)`, `sampleToKeyboard(regionID:)`), `UI/TracksMenus.swift`.
- Self-tests:
  - **R SEQ STACK:** sounds on the headers open the menu and add nothing yet. Sounds on the arrangement load as audio with no stack and no menu. Sequencer Stack makes SEQ 1 with KICK 01 / SNARE 02 rows. A sound on a stack's header offers Add to it, and Add makes a third row. Create Sequencer Stack from an audio region makes SEQ 2 and leaves the audio where it is. The step, rate, Scale Lock, save and Flatten checks are as before.
  - **R DROP:** a sound on the headers asks and adds nothing yet.
  - The manual check is rewritten for this flow.
- Every changed Swift file parses (Swift 6.0.3 on Linux), and R SEQ STEPS still passes 25 of 25 there. The app itself isn't compiled here, so the next Codemagic build is the test.

## Crash fix: tapping a sound in the Library froze and killed the app (2026-11-06)

- Crash report from build 30 (iPad Pro, iPadOS 27.0, 03:49).
- **What happened:** iOS killed the app with its watchdog (0x8BADF00D): the screen stopped responding for too long. The report shows the main thread stuck in `read()` inside `AVAudioPlayer(contentsOf:)`, called straight from a button tap. That was the Library › Sample Folders preview: tapping a sound opened it on the main thread, and when the sound lived in iCloud Drive (or another Files provider) and wasn't on the iPad yet, iOS fetched it from the internet inside that read, so the whole app waited on the download until it was killed.
- **The fix: sounds you pick are never opened on the main thread before they are on the iPad** (new `Model/FileLoading.swift` + `Model/FileLoading+Cloud.swift`):
  - **Library preview:** a tap returns at once. The panel under the list says **LOADING…**, or **DOWNLOADING FROM ICLOUD…** with a cloud icon on the row, while the sound comes down and its player is opened in the background; it plays as soon as it's ready. Tapping another sound, or closing the Library, cancels the one still loading (the newest tap always wins, a late one is thrown away). A download that takes over 90 s says **STILL DOWNLOADING — TAP AGAIN IN A MOMENT**; no connection says **COULDN'T DOWNLOAD — CHECK THE CONNECTION**; a file that isn't audio says **COULDN'T READ THIS FILE**. The play key waits until the sound is ready. The overview strip is still read in the background after it starts playing.
  - **Every Library drop** (onto track lanes and headers, the space under the tracks, the Step Sequencer grid, the editors, Quick Sampler's face): the sounds (or a folder's sounds, up to 64) are brought down in the background first, and the control bar says **DOWNLOADING n SOUNDS FROM ICLOUD…**. Then the drop lands exactly as before. Sounds that couldn't come down are skipped and the bar says how many (**1 OF 4 SOUNDS COULDN'T DOWNLOAD — SKIPPED**).
  - **Every Files import** (Import Audio in the Tracks area and the audio editor, Quick Sampler's Load, importing a project on the Projects deck) does the same before it copies.
  - Non-iCloud providers (Dropbox, servers, USB drives) are asked to hand over the real file with a coordinated read, also in the background.
- **Also moved off the main thread:** the Projects deck opened its tape's player on the main thread after rendering it; it now opens in the background with the tape's envelope.
- **Still on the main thread (not part of this crash):** decoding a project's own audio clips when a project opens or after an import. Those files are already in the app's own folder, so they never wait on the network; a very long clip can still make opening a project pause for a moment.
- **Overlays:** none added. The preview's LOADING / DOWNLOADING note sits in the time's own line; the row's icon changes in place.
- Files: new `Model/FileLoading.swift`, `Model/FileLoading+Cloud.swift`, `Tests/FileLoadingSelfTest.swift`, `Tests/FileLoadingSessionSelfTest.swift`, `tools/fileloading/check.sh`; changed `UI/SampleFoldersView.swift` (`SamplePreview`, the preview panel and row icon), `UI/DragPayload.swift` (`readied`, `keeping`), `UI/TracksAreaView.swift`, `Editors/AudioEditorView.swift`, `UI/QuickSamplerFace.swift`, `UI/ProjectsView.swift`, `Model/TapeDeck.swift`, `Model/Session.swift` (control-bar messages); code guide.
- Checks: self-test **R FILE LOADING** (a tap returns at once with LOADING and no player, a second tap doesn't restart, a newer tap replaces, closing cancels, the background player opens a WAV, a missing file fails instead of hanging, a slow download says so, drops keep the sounds that came down, plus the pure rules). Linux, Swift 6.0.3: `tools/fileloading/check.sh` **16 passed** (iCloud states, asks once, polls every step, gives up at the limit, cancel stops the wait at the next check and a cancelled load never touches the file, the messages).
- Manual check on the next build: in the Files app make sure a sound in an iCloud Drive Sample Folder shows the cloud icon (not downloaded; long-press › Remove Download if needed). In DAWBREAKER, Library › Sample Folders, tap it: the app keeps responding, the panel says DOWNLOADING FROM ICLOUD…, then it plays. Tap another sound while one is downloading: the new one wins. Turn on Airplane Mode and tap another cloud sound: COULDN'T DOWNLOAD — CHECK THE CONNECTION, and the app never freezes. Drag a not-downloaded sound onto a track: the bar says DOWNLOADING SOUND FROM ICLOUD…, then the region appears.

## Input monitoring on audio tracks, Low Latency Mode and on-time takes (2026-11-06)

- **What was wrong before:** the I key on the track header only switched between ON and AUTO in the project; the engine heard the input only on an ARMED track, so I on an unarmed track did nothing, the mixer strips had no I key at all, nothing stopped the iPad speaker howling into its own mic, and recorded takes landed late by the whole round trip.
- **The I key (Logic's input monitoring):** on every audio track header (Classic expanded and compact, Alternate), every mixer strip (Classic and Alternate, keys now M S I R in four equal places on every strip so they line up across the mixer) and the Fader window. Tap: ON ↔ AUTO, one undo step.
  - **ON** (amber): the track plays its input whether it is armed or not.
  - **AUTO** (the default, softer amber while live): the track plays its input while it is record-armed, so arming a track is enough to hear yourself.
  - **OFF** (track inspector's MONITOR row, or the expanded header's IN menu: Input Monitoring Auto / On / Off): never.
  - The input goes through the track's whole channel strip, exactly like a region: input trim, the built-in console, every Audio FX insert, the Pre / Post Fader / Post Pan sends to the auxes, the fader, pan and its output (Stereo Out, a bus or a Summing Stack main), then the master. Frozen tracks play their render, never the input.
  - A track that wants its input switches the mic / interface on by itself (iOS asks for the microphone the first time). Plugging in a mic or interface flashes its name ("MONITORING <INPUT>").
- **Feedback protection:**
  - On the iPad's own speaker, monitoring is held (the I key turns grey with an amber outline and the bar says "MONITORING HELD ON THE IPAD SPEAKER — PLUG IN HEADPHONES"). Headphones, an interface or any other output: it runs. Settings › Audio › General › **Monitor Through Speaker** lets it run on the speaker anyway.
  - Whatever the output, a monitored input pinned at full scale (-1 dBFS) for 0.4 s is a howl: monitoring is cut at once on the audio thread and a card asks **Monitor Again** / **Keep Monitoring Off** (a tap on a grey I key also lets it back). Loud singing or playing that drops below -1 dBFS now and then never trips it. Settings › **Feedback Protection** turns the detector off.
  - Bluetooth and AirPlay outputs work but flash a warning about their delay (about 200 ms / seconds) once.
  - Holding is a 10 ms fade (no click); the howl cut is instant.
- **Low Latency Mode** (Settings › Audio › General, on by default, Logic's): while a track's input is heard, the I/O buffer drops to **64 samples** (1.3 ms at 48 kHz; your own buffer size comes back when monitoring stops), and every plug-in on the monitored path (the track, the auxes and stacks it feeds, the master) with more latency than the **Limit** (5 ms by default; 1, 3, 5, 10 or 20 ms) is bypassed until monitoring stops. Those slots show **LOW LATENCY BYP** in the rack; the project's own bypass is never changed. TUNE (21 ms) and look-ahead plug-ins are the usual ones; raise the limit to keep them in while tracking. Plug-ins under the limit (EQ, compressors, saturation, Console E…) stay in, so you track through your effects with the smallest delay the iPad can do.
- **The monitoring path never lags:** if the input and output clocks drift or a stall leaves a backlog, the input ring drops the oldest frames so what you hear stays within a block of the mic (never while a take is writing).
- **Takes land on time (recording latency compensation):** what you play against what you hear reaches the app one round trip late (output latency + input latency + two I/O buffers, as iOS reports them). Every take, Label Punch pass and Flashback capture is now moved earlier by that much, so it sits where you heard it. Settings › Audio › General › Recording Latency shows the reported round trip, **Compensate Recording Latency** (on) and an **Offset** in ms (+ earlier, − later) for devices that report their delay wrongly.
- **Overlays:** none added. The I key's held outline is the key's own border; the feedback card is a system confirmation like the automation-move question.
- Files: new `Model/InputMonitoring.swift` (the pure rules: modes, I key state, routes, holds, howl detector, Low Latency path / buffer / limit, round trip), `Model/Session+Monitoring.swift`, `UI/MonitorKey.swift`, `Tests/MonitorSelfTest.swift`, `Tests/MonitorSessionSelfTest.swift`, `tools/monitor/check.sh`; changed `Engine/AudioEngine.swift` (monitoring gate + fade, howl detector, Low Latency bypass in the graph build, monitoring buffer, compensated record / punch / Flashback position, sink re-made after a route change), `Engine/AudioGraph.swift` (`monitorInput`, `anyInputMonitor`), `Engine/AudioInput.swift` (`trimBacklog`), `Engine/Telemetry.swift`, `UI/DisplayClock.swift`, `Model/Settings.swift` (six App Settings), `Model/Session.swift`, `Model/Session+Settings.swift`, `Model/Project.swift` (`MonitorMode.title`), `UI/TracksHeaderRow.swift`, `UI/ConsoleStrip.swift`, `UI/AltMixer.swift`, `UI/FaderDock.swift`, `UI/MixerView.swift`, `UI/RackDrawerView.swift`, `UI/RootView.swift`, `UI/SettingsAppPanes.swift`.
- Checks: self-test **R MONITOR** (I on monitors an unarmed track, AUTO only while armed, OFF never, MIDI tracks have none, undo, Low Latency Mode bypasses TUNE on the monitored track and the master but not an unmonitored track, never touches the project's bypass, lets go when monitoring stops / is held / the mode is off, old projects open on AUTO, plus every pure rule). Linux, Swift 6.0.3: `tools/monitor/check.sh` **38 passed** (modes, key states, route classes, holds, howl trips at exactly 0.4 s and never on loud playing, 64-sample buffer, limit, monitored path through stacks / sends / aux into aux / loops, round-trip frames, backlog trim); `tools/punch/check.sh` 22, `tools/flashback/check.sh` 27, `tools/sends/check.sh` 7 and `tools/perf/check.sh` still pass. Not yet run on an iPad (no Xcode here).
- Manual check on the next build: plug in headphones, tap I on an unarmed audio track with a reverb on a send and a compressor insert: you hear the mic through both, the meter moves, the buffer in Settings › Audio › General reads 64. Unplug the headphones: the I key goes grey and the bar says monitoring is held; plug back in and it comes back. Put TUNE on the track: it shows LOW LATENCY BYP while I is on and comes back when I is off. Record a take clapping to the click: the claps sit on the beats.

## Label Punch: punch in / punch out recording with red locators, separate from the cycle (2026-11-06)

- **Turning it on:** right-click, two-finger tap or touch and hold the Cycle key in the control bar (Classic and Alternate) › **Label Punch** (ticked while on). Shift-C does the same. One undo step; the yellow cycle is not touched.
- **The red locators:** the ruler gets its own red punch strip between the yellow cycle band and the bar numbers (the ruler grows by 14 pt while Label Punch is on and shrinks back when it is off, so nothing is drawn on top of the cycle or the numbers, and the header column grows with it so the lanes stay lined up). Drag the left end = punch in, the right end = punch out, the middle = move both, drag in an empty part of the strip = draw a new range. They snap to the arrangement's snap, stay in order, and are at least a sixteenth long. First time on: bar 2 to bar 4.
- **Recording with Label Punch on:** press Record as usual. Cycle on: the transport plays from the cycle start and keeps cycling exactly as before. Cycle off: it plays from the playhead if that is before punch in, otherwise from one bar before punch in, so there is always a lead-in. The count-in still clicks first. Nothing is written until the playhead reaches punch in, and writing stops at punch out:
  - **Audio:** cut on the exact sample frames of punch in and punch out (inside the audio block, not at block edges), on every armed audio track. With Cycle on, every pass through the punch range is a new take; the second and later passes are packed with the first into a **take folder** over the punch range (newest take plays; choose / comp takes as with any take folder).
  - **MIDI:** only notes that start between the locators are recorded (you still hear everything you play); a note still held at punch out ends exactly at punch out. Overlapping MIDI Recordings' Replace clears from punch in.
  - If the punch range is completely outside the cycle, Record says "PUNCH IS OUTSIDE THE CYCLE — NOTHING WILL RECORD".
- **Saved with the project** (`Project.transport`: `punchEnabled`, `punchInBeats`, `punchOutBeats`). Projects from before this open with Label Punch off and their cycle as it was.
- **Also fixed on the way:** the first audio pass of every take used to lose whatever arrived before the first 30 Hz drain (up to about 33 ms) because the record ring was cleared when the file opened, which also put the take a little out of time. The ring now counts the frames it holds per pass, so a take keeps its very first frames and each punch pass gets exactly its own frames.
- **Overlays:** none added. The punch strip is its own row of the ruler; its faint red wash is the strip's background (behind the band, no touches).
- Files: new `Model/PunchRecording.swift` (the pure rules), `UI/LabelPunchMenu.swift`, `Tests/PunchSelfTest.swift`, `Tests/PunchSessionSelfTest.swift`, `tools/punch/check.sh`; changed `Model/Project.swift` (`TransportState` + tolerant decoding), `Model/Session+Transport.swift` (`togglePunch`, `setPunchRange`, `punchLabel`), `Model/Session+Record.swift` (take start, punch passes, take folders, MIDI clipping), `Model/AudioTakesChords.swift` (`Region.takeFolder(packing:)`, shared by Pack Take Folder), `Engine/AudioEngine.swift` (punch locators in the transport message, frame-exact punch recording, record passes), `Engine/AudioInput.swift` (ring frame counts, `drain(limit:)`, `discard(upTo:)`), `Engine/MidiTrackPlayer.swift`, `Engine/Telemetry.swift`, `UI/TracksRuler.swift`, `UI/TracksAreaView.swift`, `UI/ShellBars.swift`, `UI/RootView.swift`, `UI/AltShell.swift`, `UI/Shortcuts.swift`.
- Checks: self-test **R PUNCH** (menu toggle and undo, cycle untouched, locators snap / order / save / old projects, ruler strip height, MIDI player keeps only notes inside the range and ends held notes at punch out, take folders from passes, plus every pure rule). Linux, Swift 6.0.3: `tools/punch/check.sh` **22 passed** (frame-exact punch in / out, count-in never kept, take start with and without Cycle, two passes back to back between two screen ticks land in two files with exactly their own frames); `tools/flashback/check.sh` 27, `tools/sends/check.sh` 7, `tools/downshift/check.sh` 20, `tools/sequencer/check.sh` 25 passed, `tools/perf/check.sh` all passed. The app itself (SwiftUI / iOS) could not be built on Linux; it needs the next Codemagic build.
- Manual check on the next build: arm an audio track, right-click the Cycle key › Label Punch, drag the red band over one bar in the middle of the cycle, press Record and sing through the whole cycle a few times: only the red bar's part is recorded each pass, the cycle keeps looping, and the passes stack into one take folder. Then try a MIDI track holding a chord across punch out: the notes end on the red band's end.

## Audio waveforms: sharp at every zoom, down to single samples (2026-11-06)

- **Why they looked like clumps (the cause found in the code):** a clip kept ONE number per 256 frames (the loudest sample, sign thrown away), and the Tracks area drew each column from a single one of those numbers picked at the column's position, mirrored round the centre. So zoomed out it skipped most of the audio (short hits vanished or jumped around), and zoomed in it stayed blocky: 256 samples became one flat bar, however far you zoomed.
- **Now every clip has a multi-resolution peak cache** (`Engine/WavePeaks.swift`, built once when the clip loads or a Flex render finishes, off the main thread for Flex): for each side, the true minimum, maximum and RMS of every 16 frames, then every 64, 256, 1024 … frames. A column on screen asks for exactly the frames under it and gets the real loudest and quietest sample (whole blocks from the coarsest level that fits, the edges from finer levels, under 16 frames straight from the samples). A one-sample click shows at full height at every zoom.
- **Drawn per device pixel, with a sharp edge** (`UI/WaveformPainter.swift`): zoomed out, a filled min / max envelope (the real shape, top and bottom, no longer mirrored) with the RMS body brighter inside it and a one-pixel outline along the peaks. Zoom in past one sample per pixel and you see the samples themselves joined by a line; further in (4 pt or more between samples) every sample gets a dot. No blur at any zoom.
- **Stereo:** a stereo clip whose sides differ splits into a left lane and a right lane once the region is 56 pt or taller (shorter regions show both sides in one lane). Mono clips stay one lane.
- **Both places:** regions in the Tracks area and the audio editor (where region gain, fades and the waveform zoom still scale the height). Loops, trims and the on-screen-only window (huge clips at close zoom) all go through the same layout code.
- **Performance (the 100-track rule):** nothing redraws during playback; the waveform only redraws on scroll / zoom. Linux timing: a full-screen redraw of 20 stereo regions, 2732 pixels wide, two lanes each, reads its peaks in under 5 ms at the worst zoom. The cache costs about 10 % of the clip's sample memory (937 KB for 20 s of stereo) and builds in about 4 ms per 20 s.
- Files: new `Engine/WavePeaks.swift`, `UI/WaveformPainter.swift`, `Tests/WaveformSelfTest.swift`, `tools/waveform/`; changed `Engine/AudioClips.swift` (`ClipBuffer` builds the cache; the old peaks list is now derived from it, still used by the Fader dock scope), `Engine/FlexCache.swift`, `UI/TracksRegionView.swift` (`RegionWaveformView`), `Editors/AudioEditorView.swift`, `tools/flex` and `tools/perf` check scripts, code guide.
- Checks: self-test R WAVEFORM (7 checks: exact min / max per column, the click at every zoom, envelope / line / dots, loop and trim, no gaps between columns). Linux, Swift 6.0.3: `tools/waveform/check.sh` **28 passed** (4,000 random ranges against a brute-force scan: min / max within one 1/8192 step, never inside the true peaks), `tools/flex/check.sh` 23 passed, `tools/perf/check.sh` all passed. The SwiftUI drawing is not compiled here (no Xcode); Codemagic builds from main.
- Manual check on the next build: import a drum loop, pinch-zoom from the whole song down to a single hit. Zoomed out, every hit should be a sharp spike, not a clump; keep zooming and the waveform should get more detailed all the way down to a line through the samples, then dots on each sample. Make the track taller: a stereo clip splits into L and R lanes. Open it in the audio editor and do the same.

## Sends carry the Audio FX, with Logic's three send modes; adding an Audio FX no longer breaks Tracks / Sends (2026-11-06)

- Built to Logic's channel strip order: Audio FX inserts, then the send taps (Post Pan green ring, Post Fader blue ring, Pre Fader blue ring with a line), then fader and pan, then the output.
- **The channel strip now runs in exactly that order** (engine, `GraphSnapshot.render`): source → trim → Audio FX inserts (Quick Track Audio FX, then the Efx Rack) → **Pre Fader** sends → fader (with mute / solo) → **Post Fader** sends → pan → **Post Pan** sends → output (Stereo Out, a bus or a Summing Stack main). Every send taps after the inserts in every mode, so what an Audio FX does to the track is what the aux gets. Post Fader is new: it is sent at the fader's level but not panned, and follows a moving fader sample by sample. A muted track sends nothing in any mode.
- **Honest note on "the send doesn't carry the Audio FX":** reading the engine, the old PRE and POST sends were already taken after the inserts, so no code path was found that sent the dry sound. The new self-test proves it through the engine's own render. If an aux still sounds dry on the device, the likely culprits are the insert being bypassed or the track's plug-ins not loaded yet (Only Load Plug-ins Needed for Playback; selecting the track loads them); tell me which plug-in and track and it gets traced.
- **A mode for each send, with the rings.** Green ring = Post Pan, blue ring = Post Fader, blue ring with a line = Pre Fader. Tap the ring to pick the mode:
  - Quick Track › Sends: the ring sits beside each send's name ("Send 1 · Post Fader"), the card's edge takes the ring's colour, and the card's touch-and-hold menu and the Bus picker menu both list the three modes.
  - Mixer (Classic and Alternate): a ring next to each send control on every strip.
  - Old projects: a send that was PRE opens as Pre Fader, POST as Post Pan (which is what POST always was), so they sound the same. New sends start Post Pan.
  - Mode changes are one undo step each, save with the project, travel with Copy / Paste Send and with track stack patches, shift with their aux when an aux is removed, and reset with Remove All Sends / Reset Channel Strip.
- **Why Tracks and Sends broke when an Audio FX was added (the cause found in the code; not seen on a device here):** stock Audio FX with their own window (PRISM EQ, DOWNSHIFT) open the moment they're added, and that window took over the Plug-ins dock at its saved 564 pt. Quick Track's Track · Sends · Output tabs disappeared under it with no way back but ✕, and with the Mixer open the Tracks area was squeezed down to one row.
- **Fix:** the window still opens on add (as asked for PRISM EQ), but now (1) it opens in the room Quick Track had plus what the Tracks area can spare, and the Tracks area keeps at least 30 % of the column beside it (drag the window's bar to size it yourself; that sticks), (2) its bar names the plug-in and channel ("PRISM EQ · VOCALS") and has a **‹ Quick Track** key (‹ Efx Rack when it came from the docked rack) that goes straight back to the Track · Sends · Output tabs with the plug-in still loaded and playing. No overlays: the ring and the back key sit in their own frames.
- Files: new `Model/SendModes.swift`, `UI/SendModeRing.swift`, `Tests/SendModeSelfTest.swift`, `tools/sends/check.sh`; changed `Engine/AudioGraph.swift`, `Engine/AudioEngine.swift`, `Model/Project.swift` (`Track.sendModes` replaces `sendPre`), the send edits (Sends, FX clipboard, stack patches, channel strip actions), Quick Track, both mixers, the Sends cards, `RootView` (plug-in window bar), `Session+Layout` / `Session+PluginWindows`. `docs/SIGNAL_PATH.md` shows the new order.
- Checks: self-tests R SEND MODES (through the engine's own render: an insert that halves the sound, fader −12 dB, pan hard left; Pre Fader / Post Fader / Post Pan each give the exact level; mute; a moving fader; old PRE / POST projects; save / open; undo; paste; aux removal) and R PLUG-IN DOCK (adding PRISM EQ with the Mixer open no longer crushes the Tracks area; ‹ goes back to Quick Track and the Sends tab works). Here on Linux: `tools/sends/check.sh` runs the engine's send code (7 passed) and `tools/perf/check.sh` still passes; changed Swift files parse with Swift 6.0.3. Not compiled for iPad here (no Xcode); Codemagic builds from main.
- Manual check on the next build: put PRISM EQ or DOWNSHIFT on a track with Quick Track and the Mixer open (the Tracks area stays usable; ‹ Quick Track brings the tabs back); send that track to an aux and change the ring between green / blue / blue-with-line while moving the fader and pan: Pre Fader ignores both, Post Fader follows the fader only, Post Pan follows both, and the aux always hears the Audio FX.

## Mixer: hold a strip and drag it to move the track, like the arrangement (2026-11-06)

- **Why it didn't work (the cause found in the code; not seen on a device here):** the mixer's strips sit in a scroll view. After the hold, the first sideways move was taken by the mixer's own scroll, which cancelled the strip's drag, so the mixer scrolled and the strip never moved. The old "hold the scroll still" switch only came on after the drag had started, which was too late.
- **Fix:** the moment the hold lands (0.3 s, before the finger moves), the mixer's scroll switches off (`TrackReorderHold` in `UI/TrackReorderGesture.swift`, read by the same scroll guard that keeps the mixer still while a knob turns, `UI/KnobScrollGuard.swift`). It comes back on when you let go, when the touch is taken away, or when the track menu opens. Classic and Alternate mixers both.
- **How it works now (same as the Tracks area):** touch and hold a track's name plate at the top of its strip, or the level readout at its foot, then drag left or right. The strip lifts and follows your finger, the strips it passes slide over, and letting go drops it there as one undo step ("Move Track"). It's the same move and the same track list as the arrangement, so the Tracks area and the mixer always show the same order. Stacks move as one block, a subtrack stays inside its stack, and dragging to the left or right edge scrolls the mixer. Returns (aux strips) aren't tracks, so they don't move. Holding still without dragging still opens the strip's menu.
- No overlay: the strips themselves move.
- Self-test: R TRACK MOVE (the mixer keeps still while a strip is held, and scrolls again after). The scroll rule compiled and run on Linux with Swift 6.0.3 (pass); changed files pass `swiftc -parse`. Not compiled for iPad here (no Xcode); Codemagic builds from main.
- Manual check on the iPad, in both themes: open the Mixer, hold track 1's name plate, drag it two strips right and let go. It should become track 3, in the Tracks area too. Undo puts it back. A normal sideways swipe on the strips (no hold) still scrolls the mixer.

## DOWNSHIFT: no more loop-length limit (2026-11-06)

- DOWNSHIFT kept a fixed 30 s of audio to play its slowed loops from, so 8-bar loops below about 64 BPM restarted early. That cap is gone.
- **Now** the history is sized for the song when DOWNSHIFT loads (8 bars in the current time signature at a tempo a quarter slower than the song's, plus a second), and twice a second the plug-in checks the tempo and time signature again. When they need more, the main thread builds a bigger history, copies the audio already there, and hands it to the audio thread. The audio thread copies the last few blocks and switches over between two blocks. It never allocates and never waits, and the sound carries on through the switch. The history never shrinks while the plug-in is loaded. At 120 BPM in 4/4 it uses about 23 s of audio (about 9 MB at 48 kHz), and at 20 BPM about 2 minutes.
- Code: `DownshiftMath.historyFrames`, `DownshiftProcessor.ensureHistory` / `takeHistory` (Engine/DownshiftDSP.swift), and the half-second timer in `DownshiftInstance` (Stock/DownshiftStock.swift).
- Self-test R DOWNSHIFT has 2 more checks. An 8-bar loop at 60 BPM (32 s, past the old cap) with 4× and a 500 ms FX tail plays whole with no early restart. A tempo drop from 140 to 50 BPM mid-play grows the history with no early restart and no click. Linux (Swift 6.0.3, `tools/downshift/check.sh`): **20 passed**. The timer code is not compiled here (no Xcode); Codemagic builds from main. Manual check: set the song to 60 BPM, use 8 BARS at 4×, and listen for a whole loop without a restart; then drop the tempo while playing.

## Mixer Console E knobs: click-drag up / down, Shift for fine (2026-11-06)

- **Up / down only.** Click (trackpad / mouse) or touch a knob and slide up to turn it up, down to turn it down. Sideways no longer counts at all: before, right also turned a knob up and left turned it down, and a slanted trackpad stroke could lock sideways and follow the wobble, which is what sent the value all over the place.
- **Trackpad click-drag turns at the full rate.** The slow-drag fine rate (meant for fingers) made a trackpad drag crawl at a fifth of the speed, so the knob seemed stuck. A drag that starts with the pointer on the knob now keeps the full rate.
- **Hold Shift for fine** (a fifth of the rate) while dragging, with a hardware keyboard.
- **Steady rate:** the finger-speed reading is smoothed over 70 ms instead of per event, so uneven trackpad events no longer flick between fine and full mid-turn.
- The two-finger swipe added earlier today (0fe7110) is removed completely, with its Settings row. Two-finger swipes scroll the mixer as before.
- Code: `UI/KnobTurn.swift` (vertical mode reads only up / down; `pointer` turns, `fineKeyDown`; `KnobHoverClock` tells a pointer click from a finger), `UI/KeyHost.swift` + `Model/Session.swift` (Shift), `UI/SettingsAppPanes.swift` (footer text). Self-tests R KNOB: sideways never turns a knob, a slanted up-and-left stroke turns it up, uneven event timing keeps a steady rate, a slow pointer drag keeps the full rate; plus the earlier knob checks. The KnobTurn maths and its 19 checks compiled and run on Linux with Swift 6.0.3: **19 passed**. Not compiled for iPad here (no Xcode); Codemagic builds from main. Manual check: Alternate mixer, click HMF FREQ and slide up then down slowly (it keeps moving), slide sideways (nothing), hold Shift and slide (fine).

## Projects page (Alternate) rebuilt 1:1 from the mockup picture (2026-11-06)

- The Alternate Projects page now matches the dark tape-deck mockup 1:1.
- **The files:** every commit and branch was checked. No code or artwork for this dark deck was ever in the repo. The first Alternate build (2026-11-04) used the silver reel-deck picture (`TapeDeckPlate`). The dark deck only exists in the mockup picture, so this build takes it from that picture.
- **Deck face from the picture itself:** new asset `AltDeckPlate` (Resources/Assets.xcassets) is the mockup's deck cut out of the picture: deck face, screws, guide rollers, head block and the tape between them. The reels and the climbing tape are painted out, because those move. The reels are drawn on it at the picture's own places and sizes, with colours and window shapes matched to the picture (smoked flange, three rounded windows, the brown pack showing through, the dark hub and silver spindle, the window angles the picture has at rest). The animation is the same as before: packs trade tape, reels run up, coast and shuttle, the climbing tape follows the pack, highlights run along the whole tape path, and the head lamp lights while recording.
- **Layout and colours from the picture's measurements** (about 1.21 picture pixels per point), with colours sampled from it: a 51 pt header with // DAWBREAKER | Projects; a 74 pt toolbar with Search Projects, Sort, New Tape (reel mark) and Import; the tape column edge to edge (cards 82 pt with a reel mark, a divider, the name, BPM | key and the date, and the tape on the deck outlined in blue); a hairline; the deck column with the title and the deck box (top-lit charcoal, a light line under the reels, LCD counter, L / R VU windows, the 68 × 45 transport keys, the green Play); then the blue OPEN PROJECT, DUB and Rename; the bottom bar under both.
- **Changed from the earlier Alternate page:** the ‹ back key and the ⋯ key on each card are gone because the mockup has neither. You leave through OPEN PROJECT or any bottom-bar key. A card's Open / Dub / Rename / Duplicate / Delete menu is now a long-press on the card, and swipe left still deletes.
- Self-test R REELS 13 / 13 on Linux (`tools/reels/check.sh`). Changed Swift files parse (Swift 6.0.3). Previewed side by side with the mockup in a browser port of the same measurements. Not compiled here (no Xcode); Codemagic builds from main. Manual check on the iPad in Alternate: the page matches the mockup, the reels turn and trade tape on Play, long-press a card for its menu.

## DOWNSHIFT: a new stock half-time Audio FX (2026-11-06)

- **DOWNSHIFT** is DAWBREAKER's own half-time plug-in with its own name and look: speed modes, loop lengths, Smooth with Sustain / Swell / Percussive / FX, band split with band solo, dry/wet, and power with fade-in / fade-out up to 16 bars. HalfTime screenshots were used for what it does, not how it looks; no Cableguys name, logo or artwork.
- **Where:** Audio FX › STOCK AUDIO FX › DOWNSHIFT (category PITCH; search "half time", "slow down", "tape", "beat drop"…), also in Quick Track's Audio FX. It is a regular Audio FX with its own window (opens on load like PRISM EQ), never a 500-series module.
- **What it does:** the track is cut into loops on the song grid; each loop plays the start of what came in, slowed.
  - **GEAR** 1.5× (a fifth down, triplet feel), **2×** (classic half-time, an octave down), 4× (quarter speed, two octaves down).
  - **LOOP** 1/16, 1/8T, 1/8, 1/4, 1/2, 1 BAR, 2, 4, 8 BARS, synced to the song tempo and bar grid (it keeps its own clock at the song tempo while stopped). Short loops work like a pitch shifter at the song's tempo, long ones slow the whole groove like tape or a sampler.
  - **SMOOTH** 0–500 ms crossfade where loops meet, with a mode: **PERC** (the new loop starts at once so drum attacks stay, the old one dies away), **SUSTAIN** (equal-power, no clicks or pops), **SWELL** (the new loop swells in over the old), **FX** (the old loop slows to a stop like tape while the new one comes in). Never longer than a quarter of the loop.
  - **BAND**: two green handles (20 Hz–20 kHz, at the ends = OFF) pick the range that gets slowed, Linkwitz-Riley 24 dB/oct crossovers that add back flat; outside the band the audio plays as it was. **SOLO** (headphones) plays only the band, its original against its slowed copy through MIX.
  - **MIX** 0–100 % original vs. effect.
  - **POWER** with **FADE IN** / **FADE OUT** (FAST = 10 ms, 1/16 … 16 BARS, in the song's tempo). Automate POWER for beat drops and transitions; the POWER key's ring shows how far the effect is faded in.
- **Automation:** every control has a lane (POWER, GEAR, LOOP, SMOOTH, SMOOTH MODE, BAND LOW / HIGH, BAND SOLO, MIX, FADE IN, FADE OUT); automated controls move on the face. Edits are undo steps (one per knob turn or band drag) and the settings save with the project.
- **Face** (`UI/DownshiftFace.swift`): DAWBREAKER's flat plug-in face, dark in Classic and in every Alternate tone (`.pluginFace()`, `Hardware.Face.*` colours), virtual knobs (FADE IN, FADE OUT, SMOOTH, MIX), lit keys for GEAR / LOOP / SMOOTH mode / SOLO, and a loop display (what came in, what plays slowed, the loop's playhead, how far the effect is in). No overlays: the legend sits under the display and the playhead is drawn inside it.
- **No length limit** (fixed the same morning, see the entry above): the history grows with the song's tempo and time signature, so 8-bar loops play whole at any tempo. Latency is 0.
- Code: `Engine/DownshiftDSP.swift` (patch, parameter map, mailbox, crossovers, processor), `Stock/DownshiftStock.swift` (model, instance, catalog entry), `UI/DownshiftFace.swift`; registered in `StockCatalog.all`.
- Self-tests R DOWNSHIFT (`Tests/DownshiftSelfTest.swift`): each GEAR drops a 440 Hz sine to 293 / 220 / 110 Hz, POWER off is a straight wire, MIX 0 is the original, audio below the band passes unslowed, BAND SOLO plays only the band, the split adds back flat at 100 Hz / 1 kHz / 8 kHz, FADE IN 1 BAR is half in after half a bar, FADE OUT 16 BARS takes 32 s at 120 BPM, SUSTAIN / SWELL / FX loop changes don't click, automated POWER hands back the dry sound, IDs and defaults match, state round-trips and is sanitised; plus a catalog check (Audio FX, own window, not 500-series). DSP checks compiled and run on Linux with Swift 6.0.3: **18 passed** (`tools/downshift/check.sh`). The face and catalog code are not compiled here (no Xcode); Codemagic builds from main. Manual check on the iPad: insert DOWNSHIFT on a drum track, play: 2× / 1 BAR halves the groove; switch LOOP to 1/16 (pitch drops, tempo kept); set BAND LOW to ~200 Hz so the kick stays; SOLO; set FADE OUT 2 BARS and tap POWER (the effect fades out over two bars, ring empties); automate POWER and check it follows the lane.

## Build numbers and the changelog now show in the app and in TestFlight (2026-11-06)

- **Why the number looked stuck:** Codemagic already gave every TestFlight upload a new build number (one above every build in App Store Connect; Apple refuses a repeat). But the *version* is fixed at 0.1.0 in Package.swift, so TestFlight always headlines "0.1.0", and the app showed no version or build anywhere. A Swift Playgrounds run always reads build 1 (Package.swift's own number). Nothing told you which build you had.
- **Why the changelog never showed:** this file was never sent anywhere. The TestFlight step only gave the build to the internal testers and left "What to Test" empty (the one function that wrote it is for external testing, isn't run, and pointed at a file that doesn't exist), and the app had no What's New.
- **Now:** Settings › General › **This Build** reads "Version 0.1.0 (build N)" from the app's Info.plist (the number Codemagic stamped), plus **What's New (n)**, which opens the changelog entries that went into this build. Every Codemagic TestFlight build runs `codemagic/scripts/whats_new.py`: it takes the entries in this file added since the last successful build (`$CM_PREVIOUS_COMMIT`; the latest 8 when that isn't known), bundles them into the app as `WhatsNew.txt`, and once Apple has processed the build saves their titles and first lines (TestFlight's 4000-character limit) as the build's **What to Test**, so TestFlight shows them too.
- The version stays 0.1.0 on purpose: a new version for every build would send each one back through Beta App Review for external testers. Change `displayVersion` in Package.swift when you want a new version.
- New file `Model/BuildInfo.swift`. Self-test SETTINGS THIS BUILD (What's New parsing, the label). Checks here: `whats_new.py` run against this file (3 entries since 3 commits back; 8 with no previous build; TestFlight text under 4000), codemagic.yaml loads, asc.py compiles, BuildInfo compiled and run with Swift 6.0.3 on Linux, changed Swift files parse. Not compiled for iPad here (no Xcode); Codemagic builds from main. Manual check on the next TestFlight build: TestFlight's What to Test lists the newest changes; Settings › General › This Build shows that build's number and What's New opens the list.

## BreakBoss removed completely: its AUv3 and old picks hidden too (2026-11-06)

- The built-in BreakBoss and all its code and sounds were already deleted (be65819). Two ways it could still show up are now closed as well.
- **The BreakBoss AUv3 is never listed.** If the separate BreakBoss app is installed on the iPad, its Audio Unit used to appear among the Danger Audio stock instruments, the AUv3 lists and Quick Track. `PluginRegistry.isBreakBoss` now drops it from every plug-in list the scan builds.
- **Old picks are dropped.** A BreakBoss saved in Quick Track's recent plug-ins (built-in or AUv3) is removed when the app starts. An old project with the BreakBoss AUv3 in an Instrument, MIDI FX or Audio FX slot opens with that slot empty (no MISSING box), and its regions stay, as for the built-in BreakBoss.
- The last comment mentions are gone. "BreakBoss" is left only in the code that removes it (the open-project rule, the list filter) and its self-tests.
- Self-test R BREAKBOSS REMOVED: two more checks (the AUv3 is recognised and only it, and an old project's BreakBoss AUv3 instrument is dropped on open).
- Checks here: the changed files parse (Swift 6.0.3 on Linux). The app is not compiled here; Codemagic builds from main.

## Projects page (Alternate) back to the mockup's charcoal look, list fixed, bottom bar (2026-11-06)

- **What happened:** the rebuilt page read the app's colour palette, and the test iPad is on Midnight Blue, so the whole page (deck box, keys, list) came out navy with a seafoam OPEN PROJECT instead of the mockup's charcoal greys and blue. The tape list also hugged its cards and sat in the middle of its column, so names, BPM, key and date were cut off ("90… | C N…"). The VU needles at rest ran down through the L / R letters. And the mockup's bottom bar was missing (Projects covers the whole screen).
- **Fixed (UI/ProjectsView.swift Alternate branch, UI/AltTapeDeck.swift):** the page now has its own fixed look (`DeckLook`: charcoal canvas, panels and keys, black meter windows, blue accent), the same in every palette and Alternate tone. That means a blue OPEN PROJECT with white text, a green lit Play, a blue outline on the tape on the deck, and the deck box in charcoal. The page's keys are `DeckKeyFace` / `DeckIconKey` / `DeckDropdownFace` / `DeckWordmark` (the Alternate key shapes in those colours).
- **Tape list** fills its column (wider: 36 % of the page, 340–540 pt) so every card shows the name, BPM | key and the date.
- **VU meters:** the needle now starts well above its pivot, so at rest it lies along the left of the scale and never crosses the L / R letter.
- **Bottom bar** (as in the mockup): the app's Alternate bottom bar sits under the page in the same charcoal (`AltViewBar(deckLook:onPick:)`). A key opens its view (Library, Inspector, Fader, Editors, Plug-ins, Mixer, Play Surfaces) and leaves Projects so you see it. Elsewhere the bar is unchanged.
- Self-test R REELS still 13 / 13 on Linux (`tools/reels/check.sh`); changed Swift files parse (Swift 6.0.3). Not compiled here (no Xcode); Codemagic builds from main. Manual check on the iPad in Alternate with Midnight Blue: the Projects page is charcoal like the mockup, the cards show their full text, needles rest clear of the letters, and the bottom bar keys open their views.

## ⌘S no longer saves (2026-11-06)

- ⌘S is now only **Strum & Expression** in the piano roll, so there is no confusion with saving. Outside the roll it no longer saves; the control bar says to open the piano roll and that Save is Shift-⌘S. **Save Project stays on Shift-⌘S** (and autosave is unchanged). The shortcut list in Settings reads "Strum & Expression (piano roll)". Manual check: Editor closed, ⌘S shows the notice and doesn't save; Shift-⌘S saves; ⌘S in the roll opens the window.

## Build fix: Shortcuts.swift (2026-11-06)

- The ⌘Q / ⌘S change broke the Codemagic build: the "⌘S window is open" key guard was pasted twice, once by mistake into the Settings shortcut list's view (`ShortcutListView`), where there is no session ("cannot find 'session' in scope", "explicit 'return' in a result builder"). Removed that stray copy; the real guard in the key handler is unchanged. The rest of the ⌘Q / ⌘S change was checked again for duplicate pastes (none). Manual check: Settings › Shortcuts lists ⌘Q and ⌘S; ⌘S in the piano roll opens Strum & Expression.

## Fit to Scale in the piano roll, and Scale Lock now works as one with it (2026-11-06)

- Scale Lock, scale highlighting and Fit to Scale now work as one: pressing Scale Lock highlights the notes in the scale, fits incoming MIDI and locks the piano roll's notes to that scale.
- **Fit to Scale** (ported from CPTP's `ScaleFit.swift`): in the piano roll's right-click / long-press menu ("Fit to Scale (D MIN)") and as a header key (the Alternate header's ♫ list key, the Classic header's FIT TO SCALE). It works on the selected notes, or every note in the region when nothing is selected, against the project's key, whether Scale Lock is on or not. Only pitch changes; one undo step. Each out-of-key note moves to the closest scale note; exactly between two, it goes 1) to the side not already sounding at that time, 2) the way the melody was going (up if the note is higher than the previous note in time order, down if lower), 3) otherwise down. Notes that end up on the same pitch and start (within 2 ticks) merge, keeping the later end and the higher velocity. The notice reads "MOVED N NOTES INTO KEY, MERGED M DOUBLED" or "EVERYTHING IS ALREADY IN KEY".
- **Scale Lock = highlighting + incoming MIDI fitted + roll notes locked, all by the same rule.** Pressing Scale Lock highlights the scale (as before), fits every note in the melodic regions with Fit to Scale (and again whenever the key or scale changes while it is on; this replaces the plain "nearest, ties down" snap from earlier tonight), and fits live MIDI the same way: MIDI keyboards, the typing keyboard and the Play Surface now break ties toward the side that isn't already held, then the direction you played from the last key, then down (a C# played after an A sounds D, after an E sounds C; a C# with C held sounds D). What is recorded is the fitted note. Map to Whites and Reject Out are unchanged. Notes drawn with the Pencil, pasted and stamped are fitted against the notes already in the region (a C# drawn on a sounding C lands on D); dragged notes only stop on scale rows (as before).
- **Five more scales from CPTP's list**: Whole Tone, Diminished, Phrygian Dominant, Hungarian Minor, Japanese (added after Chromatic, so the KEY MAP / TUNE modules' saved scale positions are unchanged). The LCD key readout now has a distinct three-letter name for each scale (Major / Minor Pentatonic were "MAJ" / "MIN" before, the same as Major / Minor).
- Code: `Model/ScaleFit.swift` (`ScaleFit.fit`, `notice`), `MusicScale.fitPitch` + `liveNote(previous:sounding:)` (`Model/Scales.swift`), `MidiTrackPlayer` (last key pressed, held notes; allocation-free), `Session.fitToScale`, `scaleLockPitch`, `snapRegionsToKey` (`Model/Session+Notes.swift`), the menu and header keys (`Editors/PianoRollView.swift`), Pencil and Stamp (`Editors/RollNoteGrid.swift`). `MusicScale.snapNotes` is gone (Fit to Scale replaces it).
- Self-tests: R FIT TO SCALE (CPTP's checks: C# in a chord with C goes up to D, rising C# → D, falling C# → C, a lone tie goes down, in-key notes stay with "Everything is already in key", a note pushed onto a taken pitch merges keeping the higher velocity and later end, only selected notes move and only in pitch, every scale has its own short name) and R SCALE SNAP rewritten for the shared rule (region fit, chord C + C# → C + D, live ties by direction and held notes). Pure parts compiled and run on Linux (Swift 6.0.3): 23 passed. The app itself is not compiled here (no Xcode); the next Codemagic build is the test. Manual check: turn Scale Lock on in D minor with out-of-key notes in a region (they move into key, rows highlight), play C# on a MIDI keyboard after A then after E (D, then C), right-click › Fit to Scale with Scale Lock off on a selection, then Undo.

## Piano roll: ⌘Q Quantize and ⌘S Strum & Expression window (2026-11-06)

- **⌘Q** quantizes the selected notes (or every note if none are selected) to the Snap setting. **⌘S** opens a small Strum & Expression window for the selected notes.
- **⌘Q (piano roll has focus):** the selected notes, or every note in the region when none is selected, snap their starts to the roll's **Snap** menu value (Main = the arrangement's snap; Line / Cell = what the zoom shows; None falls back to the grid line). Lengths are kept. One undo step ("Quantize"); the control bar says e.g. QUANTIZED 8 NOTES TO 1/16. Outside the piano roll it says to open the roll. The right-click menu's Quantize now shows ⌘Q. DAWBREAKER has no slide notes, so "notes/slides" is notes.
- **⌘S (piano roll has focus): Strum & Expression window**, a small window over the roll in DAWBREAKER's own look (palette colours, virtual knobs, lamp switches). It shapes the selected notes, or all of them:
  - **Start** (lamp on / off): **Time** strength (strum spread up to 1 beat, lowest note first) and tension (the ramp's curve: + bunches the notes early, − late); **Velocity** strength (later notes softer, down to −80 %) and tension. **Preserve end** keeps each note's end where it was (the strummed notes get shorter); **Trigger ahead** moves the strum earlier so its last note lands on the beat.
  - **End** (lamp, off at first): **Time** strength / tension: the notes let go one after another, the first-struck note ringing longest.
  - **Chop chords** (a chord's notes end where the next chord starts), **Alternate direction** (every second chord strums upwards).
  - **Expression** sliders with a typed value box beside each: **Humanize** 0–50 ms (random timing ± that, a little velocity too; the same note always gets the same nudge), **Strum** 0–200 ms (more strum spread, in ms, follows the tempo), **Flam** 0–60 ms (every note after a chord's first lands that far behind it), **Swing** 50–75 % on the roll's snap (50 = straight, 66 ≈ triplet).
  - Every move shows on the notes straight away (live preview from the notes as they were when the window opened). **Accept** keeps them as **one undo step** ("Strum / Expression"); **Reset** puts every control back to zero and the notes back; **✕** (or ⌘W, or the editor closing) puts the notes back with nothing in Undo. ⌘S again = Accept. A tap outside doesn't close it (so a preview is never lost by accident); Space still plays so you can hear it; other keys wait until it's closed. Also in the roll's right-click menu: Strum & Expression… ⌘S.
- **⌘S elsewhere still saves.** Save Project stays on Shift-⌘S everywhere; ⌘S saves whenever the piano roll doesn't have focus (Editor closed, or an audio track in the Editor).
- Rules in `Model/NoteExpression.swift`, window in `Editors/NoteExpressionWindow.swift`, session side in `Model/Session+Notes.swift`; shortcuts in `UI/Shortcuts.swift` (listed in Settings). No overlays on the roll: the window is a system popover, shielded from the roll's gestures.
- Self-tests: R EXPRESSION (23 checks: neutral leaves notes alone, chords found, strum order and spread, tension, Preserve End, Trigger Ahead, Alternate Direction, velocity ramp, Start off, End Time, Strum / Flam ms follow the tempo, Humanize steady and in range, Swing, Chop Chords, only targets move), also on Linux: `tools/expression/check.sh` (23 passed here). R QUANTIZE KEY (⌘Q to the roll's Snap, all notes when none selected) and R EXPRESSION WINDOW (preview, ✕ restores, Accept = one undo step) through a Session.
- Checks here: every changed Swift file parses (Swift 6.0.3 on Linux) and the rules pass on Linux; the app is not compiled here (no Xcode / iOS SDK), so the next Codemagic build from main is the compile test. Manual check on the iPad: open a MIDI region in the roll, select a few notes, ⌘Q (they jump to the Snap); deselect, ⌘Q (all notes); ⌘S, turn Start Time and Velocity, flip Alternate direction, type 60 in Swing, play, then Accept and ⌘Z (one step back); ⌘S, change things, ✕ (notes unchanged); close the Editor and press ⌘S (saves).

## Alternate theme: Dark, Grey and White colours (2026-11-06)

- The Alternate theme now comes in a white and a grey version as well.
- **Settings › App Settings › Appearance › Theme** now has an **Alternate Colors** row under the Classic / Alternate cards: **Dark** (the colour palette as before), **Grey** (mid-grey panels, dark text) and **White** (white panels, light-grey canvas, dark text). Each card is a miniature of the Alternate shell in that tone. Picking one also switches to Alternate. Saved on the iPad (`DAWBREAKER.AltTone.v1`), like the theme; not an undo step, nothing reaches the engine, every window redraws in place. **Classic is unchanged and always dark.**
- How it works: `AltTone` (UI/Palette.swift) builds a light `ColorPalette` with the same roles (canvas, panel, popover, control, well, accent) plus per-palette text and accent ink, so every Alternate window that reads a role follows: top bar, view bar, Tracks, regions' outlines, ruler, mixer, Console E channel section, Piano Roll, Step Sequencer, Audio editor, Library / Browser, Inspector, Fader window, Quick Track, rack drawer frame, Settings, DAW menus, and the new tape-deck Projects page (its cards, deck box, counter and meter windows). The palette you picked keeps its accent hue, deepened for light surfaces (blue, ember or seafoam). System menus, alerts and keyboards switch to the light appearance too.
- Readability: self-tested contrast in both light tones for every palette: primary text 7:1 or better on every surface, secondary text 4.5:1, white ink on the accent 4.5:1, the focus-ring accent 3:1 on the canvas. Amber labels, LCD readouts (tempo / position) and cream fader names switch to deeper inks on the light tones (`Hardware.amberInk`, `lcdInk`, `creamInk`); hairlines, washes and shades soften (`Hardware.hairline`, `wash`, `shade`, `edge`); ink on lit accent keys turns white (`Hardware.onAccent`). Region labels stay white on the track colour. Meters, track and region colours, Record red, play green, the playhead and the orange // mark do not change.
- **Plug-in faces are not restyled**: the 500-series units, the stock faces (Red Clip, Console E, MS26, PRISM EQ), Quick Sampler, the DESK face, AUv3 / TRIM cards and the rack module cards read `ColorPalette.face` (always the dark palette) through `Hardware.Face` and the new `.pluginFace()` marker, so the shared knobs, switches and labels on a face stay dark in Grey and White. In ModuleFace500 / QuickSamplerFace only the token names changed (to `Hardware.Face.*`); they draw exactly as before. The tape-deck art (reels, tape, rollers, head) stays dark on purpose.
- No overlays added.
- Self-tests: Palette (light tones' contrast, Dark tone is the palette itself, Classic never light, faces always dark, unknown tone falls back to Dark) and Theme (selecting a tone saves it, draws the light shell, faces stay dark, Classic stays dark, restoring works).
- Checks here: every changed Swift file parses (Swift 6.0.3 on Linux); the app is not compiled here (no Xcode / iOS SDK), so the next Codemagic build from main is the compile test. Manual check on the iPad: Settings › Appearance › Alternate Colors › White, then Grey, then Dark; walk Tracks, Mixer, Piano Roll, Step Sequencer, Library, Inspector, Fader, the rack and a plug-in window (faces stay dark), Projects, Settings and a ⋯ menu; switch to Classic (dark as before).

## Alternate theme: tape-deck Projects page rebuilt, with real tape animation (2026-11-06)

- The Alternate Projects page is rebuilt from the tape mockup (tape list left, dark reel-to-reel deck right) with proper tape animations. Git history had no earlier code for this dark deck (the old Alternate page used the silver bitmap plate), so it is drawn fresh. **Classic is unchanged.**
- **Layout (UI/ProjectsView.swift, Alternate branch):** header ‹ · // DAWBREAKER | Projects; toolbar row with Search Projects, Sort (Recent / Name / BPM), then **New Tape** and **Import** on the right. Left panel: one card per tape with a reel mark, a divider, the name, BPM | key and the date (the tape on the deck outlined in the accent), ⋯ menu (Open, Dub, Rename, Duplicate, Delete). Right: the song's name, BPM | metre | key and the deck status, then the deck box, then **OPEN PROJECT**, **DUB**, **Rename**. Swipe left to delete, tap to load, double-tap to open all work as before. The dashed New Tape card under the list is gone (New Tape is in the toolbar, as in the mockup).
- **The deck (new UI/AltTapeDeck.swift), drawn in SwiftUI, no bitmap:** two smoked reels with the brown tape pack showing through the flange and its three windows, NAB hub, guide rollers, head block and the tape threaded between them; under it the tape counter (hh:mm:ss:hundredths), L and R VU meters (green · yellow · red scale, white needle) and the transport: to start, stop, play, record, loop.
- **Tape animation, tied to the real tape (never a free-running timer):**
  - the left (supply) pack shrinks and the right (take-up) pack grows with the tape's place; the wound area is kept, so the radius follows a square root like real tape;
  - both reels turn anticlockwise playing forward, each at tape speed ÷ its pack radius, so the nearly empty reel spins fastest and the speeds trade over the song;
  - play runs the reels up to speed, stop lets them coast down; going back to the top (or loading another song) shuttles the reels backwards fast and slows them into place;
  - the tape path's highlights run left to right and the guide / head rollers turn with the tape;
  - while a song is recorded onto its tape (rendering) the reels run, the take-up pack fills with the render's progress and the head block's lamp is red;
  - the VU needles read the tape's own samples (the deck's existing envelope meter), each on its own side.
  - The frame clock only runs while something moves, the page is on screen and the app is active; with Reduce Motion on the packs still show the place but nothing spins.
- **New transport keys:** **Record** records the song onto a fresh tape (throws the cached tape away and renders again, e.g. after an AUv3 was updated; if it was playing it plays again from the top when done). **Loop** plays the tape round and round (`TapeDeck.looping`). Space / Return still drive the tape.
- **No overlays:** the reels are a Canvas in their own row of the deck box; counter, meters and keys sit in rows under it with dividers, nothing is drawn on top of anything else. The rows narrow for portrait (search box, Dub and Rename keys size to fit).
- Self-test: R REELS (13 checks, `Tests/TapeReelSelfTest.swift`): packs trade tape keeping the wound area, the tape meets each pack on a true tangent, run-up and coast instead of jumps, both reels anticlockwise with the near-empty one faster, the shuttle to the top runs backwards and settles exactly, Reduce Motion shows the place without spinning. They also run on Linux: `tools/reels/check.sh` (13 passed here).
- Checks here: every changed Swift file parses (Swift 6.0.3 on Linux) and the reel drawing's geometry was previewed in a browser port. The app itself is not compiled here (no Xcode / iOS SDK); the next Codemagic build from main is the compile test. Manual check on the iPad in Alternate: load a tape, play (reels run up, packs trade, tape moves, needles move), stop (coast), to start (shuttle back), record (reels run while it renders, lamp red), loop, search / sort / New Tape / Import / swipe to delete.

## Sequencer stacks: drop sounds on the Tracks area, one track per sound, a new Step Sequencer (2026-11-06)

- Drop sounds from the Library straight onto the Tracks area to make a sequencer stack: each sound gets its own track, grouped like a Summing Stack, so you can add Audio FX. Built from scratch (nothing restored from the deleted BreakBoss / Step Sequencer), modelled on Logic's Drum Machine Designer with its Step Sequencer.
- **Drop sounds on the empty space under the tracks** (the header column or the lanes): a new **sequencer stack** appears at the bottom, named SEQ 1, SEQ 2… It is a Summing Stack: the main is an aux that takes Audio FX (Quick Track and the Efx Rack), sends and automation, and under it **each sound has its own software instrument track** with Quick Sampler (One Shot, the sound on C1), its own Audio FX, fader, pan, M / S and meter. Every sound plays into the main, the main into the Stereo Out. Collapse, mute / solo through the main, R arming every row, Flatten Stack, Delete, Save Patch all work as on any Summing Stack. The stack is selected and the Step Sequencer opens.
  - What changed for the empty space: a sound dropped on the empty lane space used to make a new audio track with the clip; it now makes a sequencer stack. A sound dropped on an audio track's lane still places the clip there, a folder dropped on the empty space still lays its sounds end to end on a new audio track, and instruments / effects drop as before.
  - A sound on a normal track's header still asks what to do; the box now offers **Sample to Keyboard / Sequencer Stack / Cancel**.
- **Several sounds at once**: Library › Sample Folders, open a folder, tap **SELECT**, tap the sounds to pick them (the key shows "3 PICKED"), then drag any picked sound: they all come, in list order, one row each. A drag of an unpicked sound brings just that one. Tap the key again to finish picking (tapping a sound previews it again).
- **Add rows**: drop sounds (one, several picked, or a whole folder) onto the stack's main or any row (header or lane) or onto the Step Sequencer itself: a row per sound at the bottom of the stack, with an empty region where the other rows have their pattern. Up to 32 sounds per stack. Audio FX dropped on the Step Sequencer go on the main.
- **The Step Sequencer** (E on the main or any row; the dock title reads STEP SEQUENCER · SEQ 1). One row per sound track, in stack order:
  - Header: **STEPS** (8, 12, 16, 24, 32, 48, 64), **RATE** (1/4, 1/8, 1/8T, 1/16, 1/16T, 1/32), **SWING** (0–50 %, every second step late), **◀ PATTERN BAR n ▶** and the playhead key (which bar's pattern the grid edits), **STEPS / VELOCITY** edit mode, **VEL** for new steps, **PIANO ROLL** (the selected row), **CLEAR** (every row).
  - Step lights: the step numbers, and while the song is inside the pattern the step it is on lights. Only this strip follows the song position.
  - A row: colour, name (tap = select that track and hear the sound through its plug-ins), its note (Up / Down a semitone or an octave, back to C1; the row's steps move with it), **M**, **S**, ⋯ (Clear Row, Open in Piano Roll, Audio FX…, Remove Row), then the steps. STEPS mode: tap a step on / off, drag along the row to paint (the first step decides on or off); turning a step on plays the sound. VELOCITY mode: drag up / down on lit steps. Lit steps are brighter the harder they hit.
  - The last row is a dashed DROP SOUNDS HERE box. Nothing is drawn over anything else: the step lights are their own row and each row's cells are one drawing with one drag.
- **Steps are plain MIDI notes** in each row's own region (a looping pattern region, four bars, made with the stack), so the Tracks area shows them, the piano roll edits them (PIANO ROLL; a STEP SEQUENCER bar above the roll goes back), and Undo, save, bounce and export need nothing new. Each tap, paint drag, velocity drag, Clear, row note, STEPS / RATE / SWING change and row added or removed is one undo step. A new rate, swing or length keeps every lit step on its step number (Logic's way); steps past a shorter pattern keep their notes for when it grows again. A region shorter than the pattern shows the extra steps dimmed (can't be lit).
- **Scale Lock leaves sequencer rows alone** (their notes are pads, not pitches): turning it on or changing the key never moves their notes, and live notes into a row are not snapped (the engine skips them too).
- Code: `Model/SequencerSteps.swift` (pure: settings, rates, step positions, light / clear / velocity, retime, step lights), `Model/Session+Sequencer.swift` (creating stacks and rows, step edits, settings, row note, Scale Lock skip via `Project.isSequencerRow`), `Editors/StepSequencerView.swift` (the grid), `Editors/PianoRollEditorView.swift` (routing, `SequencerRollBar`), `Track.sequencer` / `Track.stepPitch` (saved, old projects open with neither), drops in `Model/HeaderDrop.swift`, `UI/DragPayload.swift` (`fileURLs`, `sounds`), `UI/TracksAreaView.swift`, `UI/SampleDropChoiceView.swift`, picking in `UI/SampleFoldersView.swift`, the dock title in `UI/RootView.swift`, the engine's Scale Lock skip in `Engine/AudioEngine.swift`.
- Self-tests: **R SEQ STEPS** (25 checks, pure: new regions, lighting / clearing / velocity, a near-grid note lights its step, later bars of a loop, outside steps, rate / swing / length retiming, step lights, clamped decoding) compiled and run on Linux with Swift 6.0.3 (`tools/sequencer/check.sh`): 25 passed. **R SEQ STACK** runs through a Session on the iPad: two picked sounds below the tracks make SEQ 1 (Summing aux main, two Quick Sampler one-shot rows, routed into the main, looping regions, editor open), steps are notes, a paint drag is one undo step, a new rate keeps step numbers, a sound on a row adds a third row with a matching empty region (one undo step), Scale Lock in E major leaves the rows on C1, row note / CLEAR / Remove Row, save and open keep the sequencer, Flatten ends it. R DROP updated (the Sample to Keyboard box now comes from a drop on a track's header).
- Manual check added to Settings › Self-Test (the whole flow, both themes, no overlaps). Every changed Swift file parses (Swift 6.0.3 on Linux); the app itself is not compiled here (no Xcode / iOS SDK), so the next Codemagic build from main is the compile test.

## BreakBoss and the Step Sequencer removed, to start a sequencer from scratch (2026-11-06)

- **BreakBoss is gone entirely**: the instrument (`Stock/BreakBossStock.swift`), all of its ported sources (`Stock/BreakBoss/`: Face 2, engine, sampler, kits, patterns, KIT menu support, BB PATTERN), and its bundled kits / samples / pattern bank / artwork (`Resources/BreakBoss/`, about 167 MB off the app). It is no longer in the Library, the instrument lists, Quick Track (B) or the + menu.
- **The Step Sequencer is gone entirely**: the editor tab, its grid and model (`Editors/StepSequencerView.swift`, `Model/StepSequencer*.swift`), the STEP SEQUENCER MIDI FX (`danger.stepseq`) and its category, the STEP SEQUENCER pick in Quick Track, the rack's OPEN STEP SEQUENCER face, Create Pattern Region in the empty-area menu, and the region's step SWING value. The Editor pane (E) on a MIDI track now shows only the **Piano Roll**, with no tab bar above it.
- **Library**: the empty Patterns page (it pointed at BreakBoss's patterns) is removed.
- **Sound dropped on the track headers**: the box now offers **Sample to Keyboard / Cancel** (Add to BreakBoss and its pad grid are gone).
- **Scale Lock**: every MIDI track snaps now (the old skip for drum Step Sequencer tracks went with the sequencer).
- **Old projects open cleanly**: on open, an Instrument slot holding a built-in instrument this build doesn't have (BreakBoss) is left empty, and the STEP SEQUENCER MIDI FX slot is emptied (the existing rule for missing MIDI FX). The track, its MIDI regions and notes, sends and audio FX all stay, so the drum parts can be played by another instrument. AUv3 slots still show MISSING as before.
- Not touched: MS26's own 12-step sequencer (part of the synth's face), and the separate BreakBoss AUv3 app if it is installed on the iPad (that shows up under AUv3 like any other plug-in).
- Self-test: R BREAKBOSS REMOVED (3 checks) opens an old project with a BreakBoss instrument, a STEP SEQUENCER MIDI FX and a MIDI region: the instrument and MIDI FX slot come back empty and the region and its note stay. The step-sequencer self-tests and the BreakBoss pad-name drop checks are removed with the code. Manual check updated ("No sequencer for now").
- Checks here: every changed Swift file parses (Swift 6.0.3 on Linux), and no remaining file uses a name that only the deleted files declared. The app itself is not compiled here (no Xcode / iOS SDK); the next Codemagic build from main is the compile test.

## KIT menu in the Step Sequencer header (2026-11-06)

- New KIT chip beside PATTERNS: every BreakBoss factory kit under MODERN / VINTAGE / TEXTURE and their genre tabs, the DRUM MACHINE ERA kits, and MY KITS (kits saved in BreakBoss). The current kit is checked and shown on the chip.
- Picking a kit loads it on the track's BreakBoss and puts BreakBoss in that kit's mode, like BreakBoss's own KITS menu. On a track without BreakBoss it loads BreakBoss first (Undo brings the old instrument back) and switches the rows to BreakBoss's pads.
- Self-test: R STEP SEQ checks a kit picked on a plain track loads BreakBoss with that kit, in its mode, on pad rows.

## Top bar: SOLO / TAP TO CLEAR button removed (2026-11-06)

- **Both themes (UI/ShellBars.swift `ShellTopBar`, UI/AltShell.swift top bar):** the key that showed while any track was soloed is gone. Nothing replaces it; the bar's Spacer takes the room, so the wrench / Settings key and the right-hand keys sit where they always sat, with no gap or empty box.
- Track S buttons (track header, inspector, mixer) are unchanged: tap S again to unsolo. `Session.clearAllSolos()` stays in the model for later use.
- Manual check on the iPad, in Classic and Alternate: solo a track, the top bar no longer shows SOLO; the S buttons still solo and unsolo. Not compiled here (no Swift toolchain); Codemagic builds from main.

## Bottom bar fixed properly: Play Surfaces (piano) far right, Editors (4-square) centre-left (2026-11-06)

- The 2026-11-05 change ("Bottom bar: piano key opens Play Surfaces, 4-square opens the Editors", below) got this wrong. It left the keys where they were and swapped what they opened, so the far-right key opened the Editors. This puts each window's key in its right place instead.
- **Both themes (UI/ShellBars.swift `ViewBar`, UI/AltShell.swift `AltViewBar`):** the far-right key is the piano key and opens **Play Surfaces**. The first key of the centre group (middle-left) is the 4-square and opens the **Editors**, then Plug-ins, then Mixer. Each key lights when its window is open.
- Sizes and layout are the same as before: in Alternate the centre keys keep their tiles and the far-right key stays a bare glyph. Shortcuts unchanged: **E** = Editors, **P** = Play Surfaces.
- Manual check on the iPad, in Classic and Alternate: the piano key at the far right opens the keyboard; the 4-square at the left of the centre group opens the Piano Roll / Step Sequencer. Not compiled here (no Swift toolchain in this environment); Codemagic builds from main.

## Scale Lock snaps the piano roll's notes, and re-snaps them when the key changes (2026-11-06)

- **Turning Scale Lock on snaps every note already in the project's MIDI regions to the scale** (nearest scale note, down first on a tie, the same rule live notes use). **Changing the key or the scale while Scale Lock is on re-snaps them all to the new scale** (C major → C minor turns every E into Eb). This goes for every way the key changes: the piano roll's and Play Surface's Scale Lock row, the key drop-downs, the top bar's key, and Detect and Match (which switches Scale Lock on). It is one undo step together with the key change, so Undo puts the notes and the key back. Turning Scale Lock off leaves the notes where they are.
- **Moving notes with Scale Lock on lands them on scale notes only**: dragging up or down skips the rows outside the scale (a chord keeps each note in key), and the moved notes are heard again only when their snapped pitches really change, so a drag through an out-of-key row does not retrigger. Drawing (Pencil), pasting, the arrow keys and Stamp Chord already landed in key; Stamp Chord's fixed chords (not the key chords) now snap their out-of-key notes too, and its outline shows the snapped chord.
- **Only a drum Step Sequencer is left alone**: a track whose editor is the Step Sequencer showing BreakBoss pads or GM drums never snaps (its notes are pads, not pitches). Every track shown in the piano roll snaps, BreakBoss tracks included. (Same-night follow-up: the first version skipped every BreakBoss track while the roll still highlighted the scale, so on such a track the rows changed and the notes did not.)
- Two notes that snap onto the same pitch at the same start become one note (the longer is kept), so a C and C# chord never turns into a doubled C.
- Code: `MusicScale.snapNotes` and `MusicScale.movedPitches` (`Model/Scales.swift`, pure); `Session.scaleLockMask(for:)`, `scaleLockSkips`, `snapRegionsToKey` (`Model/Session+Notes.swift`), called from `setKey` (`Model/Session+Transport.swift`) and `applyKey` (`Model/ClipAnalysis.swift`); the move drag and Stamp Chord in `Editors/RollNoteGrid.swift`.
- Self-test (R SCALE SNAP, 11 checks): C# E F# in C major become C E F and keep their ids; changing to C minor re-snaps E to Eb; Scale Lock off changes nothing; C + C# at one start merge into the longer note; the same pitch at different starts stays two notes; a move up one / two rows in C major lands on scale notes; moves stay in MIDI range. The pure part was compiled and run on Linux (Swift 6.0.3): 11 passed. The app itself is not compiled here (no Xcode); the next Codemagic build is the test. Manual check: draw C# D# F# notes with Scale Lock off, turn Scale Lock on in C major (they snap to C D F), switch the scale to C minor (E notes become Eb), drag a note up and down (it only stops on scale rows), then Undo.

## Piano roll: moved notes and chords are heard again, on their own track (2026-11-06)

- **What happened:** the retrigger from 2026-11-04 was still in the code, but it played the notes the way a MIDI keyboard does: into the MIDI input, which goes to the **armed** track (or the selected one) and, since the 2026-11-05 Scale Lock work, through **Scale Lock**. So with any other track armed the chord played on that track (or nothing), and with Scale Lock on (D Minor in the screenshot) every out-of-key pitch was snapped to a neighbour (no new pitch heard), dropped by Reject Out or remapped by Map to Whites. The auditions could also be recorded or captured by Flashback. The arrow-key transpose only sounded for 0.12 s.
- **Fixed, like Logic:** every piano roll audition now plays on **the edited region's own track**, straight to its instrument, at the note's real pitch: dragging a note, several notes or a chord up / down (each new pitch stops the last and plays the moved notes at their own velocities, held until you lift), the arrow-key / menu transpose (the whole chord, 0.3 s, a new press stops the last one), a tapped note, a drawn note and a stamped chord. Never through Scale Lock, never recorded, never captured, whatever track is armed or selected. A panic (instrument swap, the track leaving the graph) stops them too. The keyboard column still plays like a keyboard (to the MIDI input).
- Code: `AuditionRing` and `MidiTrackPlayer.audition` (`Engine/MidiTrackPlayer.swift`, main pushes under the lock, the audio thread only try-locks, nothing allocates), `AudioEngine.audition(trackID:pitch:velocity:)`, `Session.auditionNoteOn / auditionNoteOff / auditionBriefly` and the transpose audition (`Model/Session+Notes.swift`), the piano roll calls (`Editors/RollNoteGrid.swift`).
- Self-test (R ROLL AUDITION): a chord pushed as auditions sounds at its own pitches and velocities with Scale Lock + Map to Whites + Reject Out on and the transport recording; nothing is recorded; the old pitch stops and a repeated pitch retriggers; a panic stops every audition. Manual check on the iPad: turn Scale Lock on, arm a different track, select a chord in the piano roll and drag it up: you hear C, C#, D… on the chord's own instrument; arrow up / down walks it audibly.

## Clips stay on their bars when you zoom and scroll (2026-11-06)

- **Pinch and ⌥-scroll zoom only anchor at your fingers / pointer now.** Before, if the playhead was on screen and the zoom would push it off, the view slid to keep the playhead in (`PlayheadKeep`, added 2026-11-05). That slide moved the clips out from under your fingers, so a clip near the fingers jumped away instead of growing in place. That rule is gone from the Tracks area, the piano roll and the audio editor: the bar under your fingers stays under them at every zoom, like Logic. The playhead can now leave the screen while you zoom; Catch Playhead (→|) still brings it back while playing.
- **The zoom keys (magnifiers) zoom around the playhead when it is on screen, else the middle of the view** (`ZoomKeyAnchor`, `Model/Snap.swift`). In the Tracks area they used to zoom from the left edge, so every clip to the right slid sideways; the piano roll's keys did the same. The audio editor's Zoom In / Zoom Out follow the same rule.
- **Zoomed in close, a clip's notes / waveform are drawn only for the part on screen** (`RegionView.shown`, `UI/TracksRegionView.swift`). A clip many screens wide used to be one giant drawing, past what the iPad's GPU draws in one piece. The notes are still laid out from the clip's own start, so each sits on the same beat as before.
- **A lane's regions can no longer be pushed sideways by a wide band.** A Marquee or pencil preview wider than the screen (zoomed in close) made the lane's stack wider than the lane, and it was centred, shifting every region on that lane off its bar. The lane is now pinned to its left edge (`UI/TracksLane.swift`).
- Self-test (R ZOOM ANCHOR, replaces R PLAYHEAD's zoom check): a zoom key keeps the visible playhead's beat in place, keeps the middle in place when the playhead is off screen, and a pinch keeps the beat under the fingers in place even when the playhead leaves the screen. Not compiled here (no Xcode); the next Codemagic build is the test. Manual check: zoom in and out on a MIDI clip with pinch, ⌥-scroll and the magnifier keys in the Tracks area and the piano roll, then scroll left and right at close zoom: the clip and its notes must stay on the same bar lines throughout.

## Piano roll: Stamp Chord chords are at least one bar long (2026-11-06)

- A stamped chord is now one snap long but never shorter than **one bar of the song's time signature** (4 beats in 4/4, 3 in 3/4, 6 in 6/8). It used to be at least one beat. A snap longer than a bar keeps its length. The outline shown before you place the chord is the same length. The notes can still be trimmed or lengthened afterwards with the Pointer.
- Code: `StampChord.length(snap:beatsPerBar:)` in `Model/ChordStamps.swift`, used by the stamp and its outline in `Editors/RollNoteGrid.swift`.
- Self-test (R STAMP): stamped notes are a bar long at 1/16 snap in 4/4, 3 beats in 3/4, and an 8-beat snap stays 8 beats. Not compiled here (no Xcode); the next Codemagic build is the test. Manual check: stamp a chord at 1/16 snap and check it reaches the next bar line.

## The Step Sequencer is the editor's only sequencer again (2026-11-06)

- The Editor pane's tabs are Piano Roll · Step Sequencer. The BreakBoss (Face 2) tab is gone; loading BreakBoss on a track now opens the Step Sequencer, whose rows are BreakBoss's pads and whose BB PATTERN bar plays BreakBoss's kits' patterns.
- Kept on the Step Sequencer: two-finger / trackpad horizontal scrolling, Library and Files drops on each row's sound name, and the row menu's Import from Files… / Back to the Kit's Sound.
- Self-test: R STEP SEQ checks the two tabs and that loading BreakBoss opens the Step Sequencer.

## BreakBoss's sequencer back to how it was before 0bb128c (2026-11-06)

- The sequencer goes back to how it was before the last fix.
- Undone: BreakBoss's sequencer (Face 2) no longer writes its edits into the track's clip, and loading BreakBoss no longer turns its own pattern off. BreakBoss plays its own pattern with the song again (FOLLOW DAW), as before; BB PATTERN on the Step Sequencer's BreakBoss bar still turns it off so only the clip plays.
- Kept: a note deleted from a clip while it sounds stops at once (`MidiTrackPlayer.releaseDropped`, R MIDI self-test), two-finger scrolling, and the sound-name drops and Import from Files….

## Sound names in the sequencers: drop Library sounds or files on them, right-click › Import from Files… (2026-11-06)

- **BreakBoss's sequencer (Face 2):** each track header (KICK, CLAP…) takes a sound dragged from the Library (since 4c81363) or a file dragged straight from the Files app (it always did); the right-click / touch-and-hold menu on the name says **Import from Files…** (was "Load Sample…") and opens the Files picker for that track. The track takes the sound and its name; its notes stay.
- **DAWBREAKER's Step Sequencer** (`Editors/StepSequencerView.swift`): each row name now takes a Library sound, a file dragged from the Files app, or a file from its right-click / touch-and-hold menu › **Import from Files…**; **Back to the Kit's Sound** puts the kit's sound back. On a BreakBoss track the pad behind the row takes the sound (BreakBoss's rack shows it too). A track with another instrument plays that one instrument on every row, so its menu says so instead.
- `LibrarySound.fromFile` copies the picked or dropped file while its security scope is open; `KnockController.revertRackSound` puts a track's kit sound and name back together; `Session.importSound(_:onStepRow:trackID:)`, `revertRowSound`, `breakBossPad(for:trackID:)`.
- Two-finger sideways scrolling stays in both sequencers.
- Self-test R STEP SEQ: a file imported onto a BreakBoss row becomes that pad's sound under its own name; the menu's Import is offered on BreakBoss tracks only; Back to the Kit's Sound brings the kit's kick back. Parsed with Swift 6.0.3 on Linux; not compiled with Xcode here.

## Alternate theme no longer lags: the mixer and top bar redraw only what moves (2026-11-06)

- **Why it lagged:** the meters update every screen frame (60 to 120 times a second). In the Alternate mixer each whole channel strip was listening to its meter, so every frame SwiftUI rebuilt every strip in full: the name plate, sends, pan, fader and all ~30 Console E knobs and switches, for every track, on screen or not. On top of that each strip's level ladder was 40 separate shapes and each master VU 46 tick shapes plus 10 labels, all rebuilt per frame, and the top bar ran its live position three times (ViewThatFits keeps its full, compact and scrolling versions alive). Classic strips are much lighter, so they hid the same pattern.
- **Fixes (look unchanged):**
  - `UI/AltMixer.swift`: `AltStrip` and `AltMasterSection` no longer observe the meter; only the meter views do (`AltSegmentMeter`'s ladder and clip lamp, `AltArcVU`'s needle, `AltGRMeters`). The strips sit in a `LazyHStack`, so only strips on screen are built and metered.
  - `UI/AltShell.swift`: `AltSegmentMeter` draws its 40 segments in one Canvas (`AltMeterLadder`); the well and printed scale are built once. `AltArcVU` draws its ticks in one Canvas built once; only the needle (`AltVUNeedle`, one Canvas) follows the meter. Same colours, sizes, hold and clip rules.
  - `AltTopBar`: only the bar ViewThatFits is showing runs the live position and song time; the other two hold a still copy of the same size.
- Follows the 100-track rules: nothing new publishes per frame; the only per-frame work is the meters' own small views.
- Self-tests: R ALT METER (the ladder lights every segment the level reaches into, the peak hold lights exactly one, none at rest). Manual check added (Alternate mixer with 20+ tracks playing stays smooth and looks the same). Checked here with Swift 6.0.3 on Linux: every changed file parses. Not compiled with Xcode here; Codemagic builds from main.

## Removing a step removes the clip's note and stops its sound; BreakBoss's own pattern no longer plays beside the clip (2026-11-06)

- **The sound stops (`Engine/MidiTrackPlayer.swift`):** when a clip changes while the song plays (a step cleared in either sequencer, a note deleted in the piano roll), every note the player has sounding that the new clip no longer holds at the playhead gets its note-off at once. Its note-off used to leave with the deleted note, so the sound rang on (a held Quick Sampler note until Stop). Notes still in the clip keep sounding untouched.
- **Where the extra kick and snare came from:** BreakBoss's own sequencer (FOLLOW DAW, on by default) played its pattern with the song alongside the clip, and edits in the BreakBoss tab only changed that hidden pattern, never the clip. Now:
  - **BreakBoss's sequencer edits the clip.** A step drawn or removed, a preset, a cleared track or Undo in the BreakBoss tab (or BreakBoss's plug-in window) writes the pattern on its screen into the track's clip a quarter second after the last change, as one undo step (`KnockController.onPatternEdited` → `Session.mirrorBreakBossPattern`). So a step removed there is removed from the clip, and the piano roll and Step Sequencer show it.
  - **Loading BreakBoss leaves its own pattern off** (clip plays its pads), so only clips trigger the kit. BB PATTERN on the Step Sequencer's BreakBoss bar still turns BreakBoss's own pattern on for anyone who wants it, and says that it then plays on top.
- Self-tests: R MIDI (a note deleted while it sounds gets one note-off at once, and only once; run here on Linux with Swift 6.0.3: all 6 player checks pass) and R STEP SEQ (BreakBoss loads with its own pattern off; steps drawn in BreakBoss's sequencer are clip notes; a step removed there is removed from the same clip; one Undo brings it back). Everything else checked by parsing only; Codemagic builds from main.

## Both step sequencers work: DAWBREAKER's Step Sequencer is back next to BreakBoss's, two-finger scrolling, Library sounds onto track headers (2026-11-05)

- **Three editor tabs on every MIDI track** (`Editors/PianoRollEditorView.swift`, both themes): **Piano Roll · Step Sequencer · BreakBoss**. The title bar says which (MIDI WINDOW · PIANO ROLL / STEP SEQUENCER / BREAKBOSS SEQUENCER).
  - **Step Sequencer** is DAWBREAKER's own again (restored from before 5915dea: `Editors/StepSequencerView.swift`, `Model/StepSequencer.swift`, `Model/StepSequencerSession.swift`): works on any instrument, its steps are the region's notes (the piano roll sees them, the song plays them, Undo works), velocity / repeat / length / pitch / offset lanes, swing, BreakBoss's PATTERNS written as notes, BREAKBOSS → CLIP and BB PATTERN on a BreakBoss track. Its MIDI FX (STEP SEQUENCER in the MIDI FX list and in the instrument list, `danger.stepseq`) and region swing are back too; Create Pattern Region opens it.
  - **BreakBoss** is BreakBoss's own sequencer (Face 2) with its kits, patterns and modes, unchanged (the kit still decides the mode). On a track without BreakBoss the tab loads it (Undo brings the old instrument back); loading BreakBoss anywhere opens this tab.
- **Two-finger sideways scrolling** in both: two fingers on the grid (or a trackpad / mouse swipe) slide it along the pattern. The Step Sequencer moves a step at a time (the page arrows still jump a page; the header shows which steps are on screen); Face 2 slides smoothly, and two fingers up / down still move its rack. Both read the fingers on the window (`RollGestures`, the piano roll's), because the one-finger drawing gesture on the grid takes the first finger, which kept Face 2's own two-finger pan from ever starting. A second finger landing takes back what the first finger just drew.
- **Library sounds onto a track header:** drag a sound from the Library (Sample Folders) onto a track header in Face 2's rack (or a channel in its drum roll) and that track plays the new sound, with its name; the pattern stays. On the Step Sequencer, drop it on a row's name: on a BreakBoss track the pad that row plays takes the sound (BreakBoss's rack shows it too). A track with another instrument plays one instrument on every row, so the drop says so and changes nothing. An instrument or effect dropped there still loads on the track as before.
- Self-tests: R STEP SEQ is back in the suite (grid rules, the steps are the clip, swing, patterns, the MIDI FX) plus the three tabs (Step Sequencer keeps the instrument, BreakBoss loads BreakBoss, Piano Roll closes both) and Library drops (a sound is copied out under its own name, a folder is not a sound, a row drop on a non-BreakBoss track changes nothing). Manual check added. Checked here with Swift 6.0.3 on Linux: every changed file parses. Not compiled with Xcode here; Codemagic builds from main.

## BreakBoss Face 2 is the one step sequencer: the kit decides the mode, patterns move between modes (2026-11-05)

- **Already so, checked again:** the Editor pane's STEP SEQUENCER tab is BreakBoss's Face 2 on every MIDI track, and no other step sequencer is left in the DAW (the homemade grid and its MIDI FX were deleted earlier today). MS26's 12-step analog sequencer stays: it is part of that synth's own face, not a DAW sequencer, and the stock plug-in faces are not touched.
- **Face 1 removed completely:** its last piece, the map from Face 1's printed bottom-row knobs to each mode's knobs (`TrackFX.face1`, `face1Places`) and its self-test, is deleted. Face 1 wording is gone from the GENERAL page ("MODERN FINISH", the Platinum plate is Face 2's) and the self-tests.
- **The kit decides the mode (`Stock/BreakBoss/BBKitLibrary.swift`, `BBKnockController.swift`):** every kit belongs to one mode's bank, and picking it (KITS menu, ◀ ▶ kit arrows, or one of your own kits) puts Face 2 in that mode: a Vintage kit gives VINTAGE, a Texture kit TEXTURE, a Modern kit MODERN. The DRUM MACHINE ERA kits play in Modern (they are drum machines; they left the acoustic Vintage bank on Oct 29). Your own kit plays in the mode of the kit it was made from. The KIT readout shows the kit and its mode ("NEO SOUL A · VINTAGE").
- **Picking a mode on its own** (gear menu › Mode, the menu's GENERAL and ENGINE pages) loads a kit from that mode's bank under the same genre tab as the kit you had (Soul & R&B stays Soul & R&B), so the kit and the mode always match. Picking the mode you are already in changes nothing.
- **Kits:** the KITS menu and the kit arrows show every bank in every mode, under "GENRE · MODE" headings, so you can reach any mode from its kits. Vintage's bank still holds only acoustic kits (no Vintage trap or West Coast).
- **Patterns go back and forth between modes:** every mode's PATTERNS menu, pattern arrows and GENERATE genre list now hold every style (Vintage used to hide trap, drill, West Coast, Bay Area and 80s Pop patterns). Changing the kit or the mode never changes the pattern or its edits.
- Self-tests (BreakBoss self-test): every mode browses every kit bank and every pattern style; every kit in a bank plays in that bank's mode; DRUM MACHINE ERA kits play in Modern; a mode picked on its own lands on a kit of its bank and keeps the genre tab; on a live controller a Vintage kit gives VINTAGE and a Texture kit TEXTURE with the pattern unchanged, picking MODERN loads a Modern kit and keeps the pattern, and a saved kit plays in its base kit's mode. Checked here with Swift 6.0.3 on Linux: every changed file parses. Not compiled with Xcode here; Codemagic builds from main.
- Hand edit in `Stock/BreakBoss/` (see PORT_NOTES.md), also saved as `patches/breakboss-kit-decides-mode.patch` in the project files for the BreakBoss repo.

## Inspector key always sits between Library and Fader, both themes (2026-11-05)

- The Classic theme's bottom bar had Library · Fader · Inspector. It is now **Library · Inspector · Fader** (`UI/ShellBars.swift`, `ViewBar`), the same order the Alternate theme's bar (`AltViewBar`) already used. The panels themselves already opened in that order on screen.
- Manual check added to the list in `Tests/SelfTest.swift`. Not compiled here (no Xcode); Codemagic builds from main.

## Build fix: Export Mix render compiles again (2026-11-05)

- Codemagic build 56 failed with one compile error, twice on the same line: `AudioEngine.swift` "cannot find 'floatFile' in scope". The Export Mix change (3611305) added a `floatFile` choice (32-bit float for the mix, 24-bit for Freeze / Bounce in Place / Join) to `runOffline`, but the file is opened in `runOfflineBody`, which never received it.
- Fix (`Engine/AudioEngine.swift`): `runOffline` now passes `floatFile` on to `runOfflineBody`. Nothing else changes: the mix still renders 32-bit float, track renders 24-bit.

## Tap to Tempo pop-up: tempo slider added (2026-11-05)

- The Tap to Tempo pop-up (tap the BPM in the top display) now has all three ways to set the tempo together: the **TAP TO TEMPO** pad, a **tempo slider**, and the **typed value** with SET. The nudges (−1 / −0.1 / +0.1 / +1, ½× / 2×) stay.
- The slider sits right under the pad, runs 20…400 BPM in whole BPM, and has 20 / 400 labels at its ends. The engine follows while you drag, and letting go is one undo step (not one per notch). The display does not blank to the "Tempo" readout while it moves.
- All three stay in step. Tapping or sliding moves the big number, the slider and the typed field together. A typed value moves the slider. The field also follows undo, nudges and the display's own drag, except while you are typing in it.
- Self-test: the slider's whole-BPM steps and clamping, the tempo it is let go at, and one undo step per slider move.

## Export Mix: WAV first, MP3 built with DAWBREAKER's own encoder (2026-11-05)

- **Export Mix window (`UI/ExportMixWindow.swift`).** Project menu › **Export Mix…** (was "Bounce Mix (WAV)", both themes) and the top bar's share key open it. Format: **WAV** (picked by default) and **MP3** side by side, then **More Formats** (AIFF, CAF, FLAC, ALAC, AAC, M4A, MP4A, M4R, M4B). Under it only the rows the format takes: **Bit Depth** 16-bit / 24-bit / 32-bit float (WAV, CAF; AIFF, FLAC, ALAC 16 / 24), **Bit Rate** 128 / 192 / 256 / 320 kbps (MP3), **Sample Rate** Project / 44.1 / 48 / 88.2 / 96 kHz (MP3 and AAC stop at 48: 88.2 goes to 44.1, 96 to 48, shown as "→ 48 kHz"), **Dither** (16-bit only, on by default). A summary line ("WAV · 24-bit · 48 kHz") and EXPORT. Choices are kept on this iPad (`AppSettings.exportOptions`); the default is WAV, 24-bit, the project's rate.
- **EXPORT** renders the whole song (every track, rack, bus, master) to a 32-bit float WAV, then writes the file: the progress card shows RENDERING then WRITING. The file goes to Documents/Bounces and the share sheet opens.
- **Render and conversion (`Engine/DubEncoder.swift`).** The mix render (`AudioEngine.bounce`, also the Projects deck's tape) is now 32-bit float instead of 24-bit, so 32-bit float exports keep levels over 0 dBFS and 16 / 24-bit are cut once from full precision. Other rates go through Apple's mastering-quality sample-rate converter (`ResampledReader`). 16-bit gets TPDF dither (`TPDFDither`, fixed seed so the same mix gives the same file) and clamps overs instead of wrapping. Freeze, Bounce in Place and Join still render 24-bit (unchanged).
- **MP3 (`Engine/MP3Encoder.swift`, `Engine/MP3Tables.swift`).** iPadOS has no MP3 encoder, and LAME was not bundled: it is C (Swift Playgrounds builds only Swift) and its LGPL licence forbids further restrictions on replacing the library, which the App Store's terms and code signing impose (the same clash got VLC pulled in 2011). So DAWBREAKER has its own encoder in pure Swift, written from the MPEG-1 standard (ISO/IEC 11172-3; the MP3 patents ran out in 2017). MPEG-1 Layer III, constant bit rate 128-320 kbps, 32 / 44.1 / 48 kHz, stereo or joint (mid / side) stereo per frame: polyphase filterbank, MDCT with alias reduction, a low-pass that fits the bit rate (17 kHz at 128, 19 at 192, 19.7 at 256, 20.5 at 320), rate loop, Huffman with the cheapest tables and region split, bit reservoir, an ID3v2.4 tag (song title, "DAWBREAKER") and an Info frame so players show the right length. The tables are the standard's own numbers. Long blocks only (no short-block switching or psychoacoustic model), so 256-320 kbps is the setting to use; 320 is the default.
- **Measured on Linux (`tools/mp3/check.sh`, new):** every rate × bit rate decodes with ffmpeg in strict mode (`-err_detect explode`), frames chain to the end, the bit rate is exact, the level is within 0.03 dB and the signal-to-noise ratio is 25-47 dB on a tone-plus-noise test. On a music-like test its SNR was as good as LAME's at the same bit rates (LAME still sounds better at 128 kbps because it has a psychoacoustic model). Encoding is about 25× faster than real time on one core.
- **Projects deck DUB:** WAV and MP3 first, the rest under More Formats; each item shows what it writes from the saved export options ("WAV — 24-bit · 48 kHz", "MP3 — 320 kbps · 48 kHz"). The greyed-out "MP3 — NOT BUILT YET" and "M4P — NOT POSSIBLE" items are gone (M4P is Apple's DRM store format; nobody can write it).
- Self-test R EXPORT (`Tests/ExportSelfTest.swift`): WAV 24-bit project rate is the default and WAV / MP3 lead the lists; 96 kHz stays 96 for WAV and folds to 48 for MP3 / AAC; AIFF and FLAC never get float; dither stays within two 16-bit steps and averages to zero, and overs clamp; MP3 frames chain and the Info frame is there; a 48 kHz render exported as 16-bit 44.1 kHz WAV and as MP3 reads back (Apple's decoder for the MP3) at the right rate, length and level. The pure parts (options, dither, MP3 frames) were compiled and run here with Swift 6.0.3 on Linux; the AVFoundation and SwiftUI parts were not compiled here (no Xcode); Codemagic builds from main.
- Manual check on the iPad: project menu › Export Mix… shows WAV picked at 24-bit and the project rate; pick MP3 (Bit Rate row appears, Sample Rate offers Project / 44.1 / 48), pick 16-bit WAV (Dither row appears); EXPORT, then play the file from the share sheet / Files.
## Save a whole track stack as one patch, like Logic (2026-11-05)

- Saving a whole track stack is now built. It was listed as not built under Track Stacks below.
- **Save:** select a Folder Stack's or Summing Stack's main (SUB n / SUM n), then Track menu › **Save Patch**, or the main's mixer strip menu › **Save Patch**. The box says it saves the whole stack. It writes one **track stack patch**, `Documents/Patches/<name>.dbstack` (`Model/TrackStackPatches.swift`, `ProjectStore.saveStackPatch`). With several tracks selected, each picked stack saves as one stack patch and the other tracks save their channel strips ("NAME – TRACK"); a subtrack inside a picked stack goes with its stack. Save Patch is no longer greyed on a Folder Stack's main.
- **What a stack patch holds:** the main and every subtrack (stacks inside stacks too), in order, with kind, name, colour, icon, lane height and collapsed state; each instrument with its state (stock plug-in state or the AUv3's full state, read live from the engine); MIDI FX; Audio FX in both zones (Quick Track Audio FX and the Efx Rack 500-series bays) with bypass, dry/wet, A/B banks, module presets and plug-in state; the console (DESK settings, input trim, fader, pan, pan mode and spread, mute), so the stack's balance comes back; sends (level, pre/post, Send slots); every aux the stack sends to or outputs to, with its name, colour, plug-ins and console; and routing inside the stack (a subtrack playing into its Summing main, outputs into a saved aux).
- **Not in a patch** (they belong to the song, as in Logic): regions, automation, freeze renders, record arm, solo, the test signal. An output to a channel outside the stack goes back to its default (its stack main or the Stereo Out). An aux's own sends are not saved.
- **Load:** Library › **Track Stack Patches** (Alternate theme root list; Classic: YOUR SOUNDS › **Your Track Stack Patches**). Each row shows Folder or Summing, how many subtracks, instruments, FX and auxes. Tap one, or hold › Load: the whole stack comes in as a new stack below the selected track (inside the same stack as that track), or at the bottom when nothing is selected, and the new main is selected. A mixer strip's menu › Load Patch › **Track Stacks** loads one below that strip. Track menu › **Show Patches** on a stack main opens this page. Hold › Delete Patch removes one.
- **Auxes on load:** an aux in the song with the same name and the same plug-ins is reused; otherwise the saved aux is added with its plug-ins and console. Eight auxes is the limit; a send that would need a ninth is dropped and the flash says how many.
- Every track, instrument and plug-in gets a fresh ID, so a loaded stack never shares state with the original or another copy. Loading is one undo step (tracks and added auxes together).
- Self-test **R STACK PATCH** (`Tests/StackPatchSelfTest.swift`): a Summing Stack with a nested Folder Stack, instrument, both FX zones, a bypassed plug-in, a pre-fader send to an aux and an output into the main saves as one patch that the Library lists (and not as a channel strip patch), without regions or arm; loading adds all five tracks with new IDs below the stack, the same plug-ins and settings, fader and pan, the send on the same aux pre-fader in its slot, PAD's output on the new main, the folder inside, the aux reused; Undo removes it in one step; in a song without the aux it is added with its plug-in and the send feeds it; Delete removes the file; the patch survives encode / decode. Manual check added to the list in `Tests/SelfTest.swift`. Checked here with Swift 6.0.3 on Linux: every changed file parses, and `TrackStackPatch`'s save / load logic was compiled and run against stand-in types (sends remapped, aux reused / added, ninth aux dropped, routing inside the stack, fresh IDs). Not compiled with Xcode here; Codemagic builds from main.
## Fit to Tempo and Follow Tempo now sit at the top of the arrangement's audio right-click menu (2026-11-05)

- **Why:** the items were in the region menu, but in its middle: under Cut / Copy, Loop, Split, Bounce, Name, Mute, then six analysis items. On a long menu that put them below the fold (the menu scrolls when it's taller than the screen), so the right-click didn't show them. With Flex Off in Settings they were also greyed out.
- **Fix (`UI/TracksMenus.swift`, `UI/AudioAnalysisMenu.swift`):** for an audio region, the arrangement's right-click / two-finger tap / touch-and-hold menu is now Cut · Copy · Paste · Delete, then straight away **Fit to Tempo (current BPM)**, **Follow Tempo / Tempo Sync**, **Stretch Mode ›** and **Slicing ›**. Then Loop, Split, Bounce and Join, Name and Color, Mute, then **Audio Analysis ›**, which now holds Tempo Detect, Pitch Detection, Key Detect, Match Track Tempo, Track Match, Detect and Match, Stem Separation and MIDI Extraction, so the menu is short. The audio editor's menu also lists Fit to Tempo first. Same menu in Classic and Alternate (the region view and its menu are shared).
- **Never greyed out:** with Flex Off in Settings › Project › Flex, picking Fit to Tempo, Follow Tempo, Quantize Slices or Match Track Tempo turns Flex on (Flex On, Smart Tempo Off) and does it, with a flash saying so.
- Self-test R FOLLOW TEMPO updated: with Flex Off, Follow Tempo from the menu turns Flex on and follows. The SwiftUI menu was syntax-checked here, not compiled (no Xcode). `tools/flex/check.sh` still passes.
- Manual check on the iPad: right-click (and two-finger tap, and touch-and-hold) an audio region in the arrangement, in both themes. Fit to Tempo and Follow Tempo / Tempo Sync should be the first rows under Cut / Copy. If they aren't, the build is older than this change.

## Flashback Capture key beside Record, and Logic's audio rules (2026-11-06)

- **The Capture key** (`UI/CaptureKey.swift`): right after Record in the transport, in both themes (Alternate `AltShell`, Classic `ShellBars` and the older `RootView` bar). Logic's glyph: a square frame with the record dot inside. **Grey** while there is nothing to capture, **red** as soon as a performance has been caught (a note played on a MIDI track and not captured yet, or at least 4 s of playback heard on a record-enabled audio track). Pressing it (or Shift-R) drops the performance onto the track as a new region where it was played, then the key goes grey again. The key watches its own small box (`FlashbackLive`, checked 4 times a second from a cheap counter per MIDI track and the audio stretch list), so nothing else redraws.
- **Audio now follows Logic's rules** (changed from yesterday): input is buffered only while the transport plays with an audio track record-enabled (nothing while stopped), a capture needs at least 4 s of playback and keeps at most the last minute, placed exactly where it was heard, with no silence trimming (silence alone is still not captured). The selected-track fallback is gone: audio goes to the record-enabled audio tracks, like Logic.
- **MIDI is unchanged:** works during playback (placed where you played it, cycle passes merged) and while stopped (the last phrase at the playhead).
- Self-tests R FLASHBACK: 27 checks now (key grey / red / grey after capture / a stray note-off doesn't light it; stopped audio never captured; under 4 s captures no audio; at most the last minute). `tools/flashback/check.sh`: 27 passed on Linux. The iOS app was not compiled here (no Xcode); Codemagic builds from main.
- Manual check on the iPad: the Capture key is grey; play a few notes on a MIDI track: it turns red; press it: a region appears where you played and the key goes grey. Arm an audio track, play the song 4 s+ while singing: red; press: a CAPTURE clip appears where you sang.

## Flashback Capture Recording (Shift-R), like Logic (2026-11-05)

- Shift-R used to say NOT BUILT YET (MILESTONE 4); it now works, like Logic's Capture Recording.
- **What it does:** while no take is recording, DAWBREAKER keeps what you just played. Press **Shift-R** (or touch-and-hold / right-click the Record button › **Capture as Recording (Shift-R)**, in both themes) and the last performance becomes a region, without playing it again.
  - **MIDI:** a new MIDI region (whole bars around the notes) on the track that heard the notes (the armed MIDI track or the selected track first, else whichever track was played most recently). Notes are after Scale Lock, exactly as heard.
  - **Audio input:** with the input on, the last minute or so (64 s at 48 kHz) is kept; Shift-R writes the last performance to a new clip (Settings › App › Recording's file type and bit depth) named CAPTURE n and puts it on every armed audio track (else the selected audio track). Silence before and after is trimmed (30 ms kept before, 0.4 s after).
  - **Played while the transport ran:** everything since that play started (all cycle passes merged for MIDI; for audio, the last full cycle pass, or the pass before when the cycle only just wrapped), placed exactly where it was heard. A note held over the cycle wrap ends at the cycle end. Stopping first and then pressing Shift-R still finds it.
  - **Played while stopped:** the last phrase (after the last silence of 8 s or more), placed at the playhead with its own timing at the project tempo.
  - Each capture is one undo step. What was captured is not captured again: a second Shift-R with nothing new says NOTHING TO CAPTURE. While a take is recording it says to stop the take first. A take's count-in playing is not kept.
- **How (no allocation on the audio thread, per the 100-track rules):** `Engine/Flashback.swift`. Each MIDI track's player writes the live notes it plays (but doesn't record) into a fixed `FlashbackMIDIRing` (2048 events, oldest overwritten, try-lock only). The engine copies input blocks into one `FlashbackAudioRing` per cycle sub-block, marking a new stretch whenever the song position jumps (stop / play, locate, cycle wrap, a take); its storage is made only when the input is first switched on, while the device is stopped. The engine now keeps a running frame clock and a transport run counter (HostTiming `clock` / `run`) for the timing. The rules that pick the performance are pure functions (`FlashbackCapture.midi`, `audioCandidates`, `audibleSpan`); `Session.captureRecording` (`Model/Session+Flashback.swift`) builds the regions; audio files are written off the main thread.
- Self-tests: R FLASHBACK (22 checks in `Tests/FlashbackSelfTest.swift`, run at launch and in Settings › SELF-TEST): notes keep their beats, no double capture, stop-then-capture, stopped phrase at the playhead with its timing, the 8 s phrase gap, cycle-wrap notes, held keys, the MIDI ring's overwrite order, the audio ring's wrap / copy / stretch breaks, short cycle pass rule, silence trimming. `tools/flashback/check.sh` runs the same checks on Linux: 22 passed here. The iOS app itself was not compiled here (no Xcode); Codemagic builds from main.
- Manual check on the iPad: play notes on a MIDI track while the song plays (not recording), press Shift-R: a region appears with them in place. Stop, noodle a phrase, Shift-R: a region at the playhead. Arm an audio track, sing a line, Shift-R: a CAPTURE clip appears.
## Catch Playhead (→| key) now follows when stopped too, and catches at once when turned on (2026-11-05)

- The →| key in the Tracks toolbar, the piano roll toolbar and the audio editor is Catch Playhead (Follow): while it is lit the view keeps the playhead in sight.
- Why it looked broken: it only acted during playback. With the transport stopped and the playhead off screen (the screenshot: playhead at 1.1.4, Tracks area scrolled to bar 1.6, piano roll at bar 4), lighting the key or moving the playhead did nothing.
- Now, like Logic: turning the key on brings the playhead into view at once; while stopped, moving the playhead (Go to Start, rewind, a ruler tap) brings it into view; a hand scroll while stopped is never pulled back; during playback it pages as before, and a hand scroll still pauses it for 1.2 s.
- One shared rule (PlayheadCatch in Model/Snap.swift) for all three followers. Self-test: R CATCH. Manual check: scroll the Tracks area away from the playhead while stopped, then tap →| off and on: the view jumps to the playhead. Press Go to Start: the view follows. Same in the piano roll.

## PRISM EQ is back, as a regular Audio FX plug-in (2026-11-05)

- PRISM EQ comes back as a regular Audio FX after it was removed ("PRISM EQ removed" below) while the 500-series rule was being built ("Only plug-ins with a 500-series face are 500-series plug-ins" below).
- PRISM EQ is restored exactly as it was (DSP Engine/PrismEQDSP.swift, face UI/PrismEQFace.swift, stock entry Stock/PrismEQStock.swift, self-tests Tests/PrismEQSelfTest.swift). Its face is unchanged.
- **Where it shows up:** it has no 500-series face, so `Rack.isSeries500` says no and it is a regular stock audio plug-in. Quick Track (B) › + Audio FX lists it as "Stock"; the Browser (Y) › Audio Effects lists it under **STOCK AUDIO FX — DANGER AUDIO**, above the **500 SERIES — EFX RACK** list. Picking it puts a card in the track's Audio FX row and opens its window. It never takes an Efx Rack bay, never counts toward EFX RACK n/8, and the Efx Rack's + SLOT browser doesn't list it.
- Projects saved while PRISM EQ was in an Efx Rack bay (before today) open with it moved to the track's Audio FX, bands and settings kept (`Rack.rehomed`). Projects saved while it was removed open with it working again.
- Self-tests: R 500 SERIES (PRISM EQ is not 500-series, lands in Audio FX, a bay refuses it), R PRISM EQ (loading it opens its window and finds it in Audio FX), plus PRISM EQ's own DSP tests. Not compiled here (no Swift toolchain in this environment); Codemagic builds from main.

## Library and Inspector share one slot, like Logic (Alternate theme) (2026-11-05)

- **What Logic does (from the recording):** Library and Inspector are two pages of one left slot, about 320 pt wide on a 13-inch iPad. Switching between them cross-fades inside the slot and nothing else on screen moves. Opening or closing the slot is instant (no slide); the Tracks area keeps its header width and zoom and just gets narrower. Its bottom-left keys are Library, Inspector, Channel Strip, shoulder to shoulder.
- **What ours did:** the Library (300 pt) and the Inspector (260 pt, often squeezed to ~200) were two different panels with different widths that slid in from the left, so every switch between them pushed the Tracks area, the Fader strip and every dock sideways. The bottom-left keys were Fader, Browser, Inspector, 92 pt apart.
- **Now, Alternate theme (`UI/RootView.swift`, `Session.leftWidths(total:sharedSlot:)` / `dragLibraryBorder` in `Model/Session+Layout.swift`):**
  - One slot, one width (`browserWidth`, minimum 220 pt, still within the 45 % left-side limit). Library and Inspector both fill it, so switching pages never moves or resizes anything else.
  - Switching cross-fades (0.2 s ease-in-out) inside the slot. During the fade both pages are drawn in the slot, one fading out and one fading in; that is the only time two things share the slot (listed here as an intentional, momentary overlay, clipped to the slot).
  - Opening and closing are instant, with no slide, as in Logic. Dragging the slot's border resizes the one slot (both pages); double-tapping it closes the slot.
- **Bottom bar (`AltViewBar` in `UI/AltShell.swift`):** Logic's order and spacing: Library (folder), Inspector (ⓘ), then Fader, 56 pt keys 2 pt apart at the far left. The key is now called "Library" for VoiceOver.
- Classic theme is unchanged. Plug-in faces untouched.
- Self-test R LIBRARY SLOT (`Tests/SelfTest.swift`): Library and Inspector report the same slot width; dragging the border widens the one slot and stops at 220 pt; a closed slot takes no width. R LAYOUT now checks the Classic widths explicitly. Not compiled here (no Xcode); Codemagic builds from main.
- Manual check on the iPad (Alternate theme): open the Library, then tap Inspector and back: the pages fade and the Tracks area, Fader strip and docks stay still. Close and reopen: no slide.

## Option opens the tool pie, Command uses the picked tool (2026-11-05)

- **Now (`Model/Session+Tools.swift`):** ⌘ no longer opens the tool pie. ⌥ does, over the Tracks area, the piano roll and the audio editor:
  - **Hold ⌥ still** for a moment: the pie opens at the pointer. Move toward a slice and let go of ⌥ to pick it (let go in the centre to close without picking).
  - **Tap ⌥** (press and let go quickly): the pie opens and stays open. Click a slice, or point at one and tap ⌥ again, to pick it. A click outside or any other key closes it.
  - The pick is the **⌘ tool**: while ⌘ is held the pointer is that tool (and takes its shape); let go of ⌘ and the Pointer is back. The pie's hub now shows ⌥.
- **⌥'s other jobs are kept.** If anything else happens while ⌥ is down, the pie doesn't open for that press: a click or touch (⌥-drag copy of regions, notes, automation points and rack slots), a trackpad scroll (⌥-scroll zoom), another key (⌥ shortcuts), or the pointer moving more than 6 pt. Clicks are seen by a new `PressWatcher` on the app window (`UI/ToolCursor.swift`) that never takes a touch away from anything.
- ⌘-scroll (Command-swipe, axes swapped) no longer has anything to do with the pie. The two-finger touch-and-hold pie is unchanged (its pick stays on as the pointer).
- **Known conflict:** if you hold ⌥ still for longer than the hold delay (0.35 s) *before* you click, the pie opens first; click outside it to close it, then ⌥-drag. Pressing the click within the delay, or moving the pointer first, keeps ⌥-drag copy as before.
- Settings › Keyboard Shortcuts footer updated to match.
- Self-tests R OPTION PIE (`Tests/SelfTest.swift`): ⌘ doesn't open the pie; an ⌥ tap opens it and keeps it open; letting go of ⌥ picks the slice pointed at as the ⌘ tool; ⌘ held uses it and letting go brings the Pointer back; ⌥ with a click, a scroll, another key or a moving pointer doesn't open it; another key closes it; ⌥ away from the editing windows does nothing. R TOOLS updated for ⌥. Not compiled here (no Xcode); Codemagic builds from main.
- Manual check on the iPad with a keyboard and trackpad: over the arrangement, tap ⌥ (pie stays open, click Scissors), then hold ⌘ and click a region (it splits); let go of ⌘ (Pointer). Hold ⌥ still, move toward Fade, let go of ⌥ (Fade picked). ⌥-drag a region (copies, no pie). ⌥ + two-finger scroll (zooms, no pie).

## Each floating window keeps its own two-finger scrolling (2026-11-05)

- **The bug:** the Tracks area's and the piano roll's two-finger scroll / pinch recognizers sit on the app's window (so a region's drag can't steal the fingers). They kept only touches and trackpad scrolls over their own lanes, but didn't know what was drawn on top of the lanes. So a two-finger scroll in the floating FX rack (or the Settings window, an open menu, a popover, a sheet) scrolled the rack AND the arrangement behind it. The same went for mouse-wheel scrolls and ⌥-scroll / pinch zoom.
- **Now (`UI/GestureShield.swift`, `RollGestures.covers` in `Editors/TwoFingerGestures.swift`):** a point counts for the lanes only if nothing sits over it.
  - Windows drawn over the workspace mark their own frame with `.shieldsGestures()`: the floating FX rack, the Settings window, the DAW menus (while open) and the modal cards (render progress). The frame goes in a plain table that is never published, so moving or resizing the rack redraws nothing else. Nothing is drawn: no overlay.
  - Anything iOS presents over the app (popovers, sheets, the full-screen plug-in window, the Projects page) is found by asking the window what is under the point; if it isn't the app's own screen, the touch belongs to that window.
  - The windows' own scrolling (the rack bay, Settings pages, menu lists) is unchanged, and the arrangement keeps every scroll that starts outside them. Touch, trackpad and mouse wheel all follow the same rule. The docked windows (Editor, Plug-ins, Mixer, Play Surfaces) sit beside the arrangement, never over it, so each already scrolls on its own.
- Self-test R WINDOW SCROLL (`Tests/SelfTest.swift`): with a window marked over part of the piano roll, the roll's recognizers take nothing under it and still take touches beside it, and take everything again once the window closes. Not compiled here (no Xcode); Codemagic builds from main.
- Manual check on the iPad: open a track's FX rack floating over the arrangement and two-finger scroll inside it (fingers, trackpad, mouse wheel, ⌥-scroll): only the rack moves. Scroll the arrangement beside the rack: it scrolls as before. Same with Settings open and with a popover open.

## Count-in plays a full, evenly timed 1-2-3-4 before the take (2026-11-05)

- **The bug:** a take with a count-in jumped the playhead to (take start − count length), and that position was turned into a frame by truncating toward zero. Before bar 1 the position is negative, so truncating moved it *later* by a fraction of a frame, just past the "1". At tempos that don't divide the sample rate evenly (93, 97, 71.3 BPM…, i.e. most real tempos) the first click was skipped and you heard only "2 3 4". At 120 BPM it happened to work. The metronome's own step maths had the same fraction-of-a-frame weakness at block edges.
- **Now (`Engine/AudioEngine.swift`):** Record sends one message, `startTake`, that sets the take's first frame, the count-in length, record and play in the same audio block (before, four separate messages could straddle a block). The count-in clicks are placed backwards from the take's first frame: click *k* of *N* sits exactly `round((N − k) × frames per beat)` frames before it, so the count is always full (1 bar in 4/4 = 1-2-3-4, 3/4 = 1-2-3, 2 bars = 8 clicks, x/4 settings = x clicks), evenly spaced to the frame, and the take begins exactly one beat after the last click, wherever the playhead sits (mid-bar too). The "1" uses the Bar sound when Bar is on; the count clicks even with the metronome off.
- A 40 ms silent pre-roll comes before the first click so the "1" is never the very first frame the transport plays (where an audio device that has just started may still be fading in), so it's heard whole.
- With the metronome on, its regular clicks wait until the take starts, so the count-in isn't doubled by a second grid. Regular metronome clicks are now placed on exact frames from the song start, each in exactly one block.
- Self-tests R COUNT IN (`Tests/SelfTest.swift`): 4/6/8-beat counts at 93, 97, 120, 71.3 and 133 BPM, 44.1 and 48 kHz, take starts on bar 1 and mid-bar, block sizes 64 to 512: exactly N clicks, in order, evenly spaced (±1 frame), the last one a beat before the take, the first one after the pre-roll; Count-in None starts on the take's first frame; metronome steps click once each with none missing. Compiled and run on Linux Swift 6.0.3 here (7 passed, 0 failures); the same 93 BPM case with the old maths gives only 3 clicks. The engine and Session changes weren't compiled here (no Xcode).
- Manual check on the iPad: Settings › Project › Recording › Count-in 1 Bar, tempo 93, metronome off, press Record at bar 1: a full 1-2-3-4 and recording starts on the next beat. Repeat with the playhead mid-bar and with the metronome on.

## Play Surface lights the keys you play on the typing keyboard and MIDI keyboards (2026-11-05)

- With the Play Surface open, a key held on the **typing keyboard** or on an **external MIDI keyboard** now lights the matching Play Surface key (amber), exactly as a touch on the screen does, and goes dark when you let go. Chords, the same key from two sources, All Notes Off and a keyboard being unplugged are all handled. Note previews from the piano roll light their keys briefly too, because they're played the same way.
- **Map to Whites / Reject Out:** the key that lights is the key you pressed. Under Map to Whites that's the white key (labelled with the note it plays). A key Scale Lock silences (a black key under Map to Whites, an out-of-key note under Reject Out) lights faintly, so you see the press but can tell it didn't sound.
- How: every live note already goes through `MIDIInput.push` (typing keyboard, MIDI keyboards, Play Surface). It now also tells a small new box, `HeldKeys` (`Engine/HeldKeys.swift`), which counts the keys down. Changes are coalesced into one main-thread notification and only the Play Surface's keyboard view redraws; nothing else in the app re-renders, and the audio thread never touches it.
- Self-test R HELD KEYS (`Tests/SelfTest.swift`, `heldKeysRegressions`): keys pressed on any channel show held; a key held from two sources stays lit until both let go; note-on velocity 0 counts as a note-off; a stray note-off can't underflow; All Notes Off clears everything; a plain CC doesn't redraw. Compiled and run on Linux Swift 6.0.3 here with the R SCALE LOCK tests (0 failures). The keyboard view change wasn't compiled here (no Xcode).
- Manual check on the iPad: open the Play Surface (P) on a MIDI track, play the typing keyboard and a MIDI keyboard; the matching keys light and go dark on release. Turn on Map to Whites and try a black key (faint) and white keys (bright).

## Bottom bar: piano key opens Play Surfaces, 4-square opens the Editors (2026-11-05)

- **Alternate theme (UI/AltShell.swift, `AltViewBar`):** the centre piano-key tile now opens and closes **Play Surfaces**; the 4-square glyph at the far right now opens and closes the **Editors**. Before, it was the other way round.
- **Classic theme (UI/ShellBars.swift, `ViewBar`):** same arrangement so both themes agree. The centre key is now the piano key (Play Surfaces) and the far-right key is the 4-square (Editors); the centre pencil glyph is gone from this bar.
- Positions, key sizes, tiles and spacing are unchanged; only which window each key opens (and its lit state) moved. Keyboard shortcuts unchanged and still match: **E** = Editors, **P** = Play Surfaces.
- Manual check on the iPad, in both themes: tap the centre piano key and the keyboard Play Surface opens with the key lit; tap the far-right 4-square and the editor (Piano Roll / Step Sequencer / Audio) opens with that key lit. Not compiled here (no Swift toolchain in this environment); Codemagic builds from main.

## Every knob turns with Console E's and Red Clip's weight (2026-11-05)

- What those apps do: Console E's own knobs need about 6 pt of movement to break free (like a real pot's static friction), then turn 0.6 °/pt when moving and 0.12 °/pt when creeping (a full sweep in ~450 pt). Red Clip's knobs take 900 pt for a full sweep.
- **The shared knob engine now has that weight (`UI/KnobTurn.swift`), so every knob in the app gets it** (mixers, Fader window, inspector, 500-series faces, stock plug-in faces, gear):
  - **6 pt break-away** (was 3): a resting or tapping finger never nudges a knob.
  - **Heavier travel** (`KnobTurn.weighted`): a full sweep takes at least 450 pt of drag at full speed (Console E's rate; the app's knobs were 200 pt) and never less than 1.5 × a knob's own travel (BreakBoss's 400 pt knobs are now 600, stepped selectors 1.5 to 2.25 × heavier). Red Clip's 900 pt stays as it is.
  - **Finer when creeping:** a slow drag moves at a fifth of the rate (was a quarter), like Console E's 0.12 of 0.6 °/pt, so exact values are easy.
- Circular Knob Drag still follows the finger round the knob (only the break-away changed there). Console E's own plug-in window face keeps its own knob code, which this matches.
- Self-tests R KNOB updated for the 6 pt break-away and fine rate, plus the weights.
- Not checked on an iPad yet (no Xcode here).

## Only plug-ins with a 500-series face are 500-series plug-ins (2026-11-05)

- PRISM EQ itself was removed from main a few minutes earlier (see "PRISM EQ removed" below), so this change builds the rule rather than moving PRISM EQ. If PRISM EQ comes back, the rule puts it in Audio FX automatically.
- **The rule (Model/Project.swift, `Rack.isSeries500`):** a plug-in belongs in the 500-series Efx Rack only if it has a 500-series style face: every Danger Audio module (`EffectCatalog`, drawn by `ModuleFace500` / the approved 500 art) plus Console E's and Red Clip's 500-series panels. Everything else (every AUv3, Danger Audio apps installed as AUv3s, any stock plug-in drawn in its own window) is a regular audio plug-in for the track's **Audio FX** (Quick Track, B). `Rack.zone(for:)` follows the rule, so adding, pasting, dropping and chain presets agree. Before, any internal plug-in went to the Efx Rack, whatever its face.
- **Browser lists (UI/EffectBrowserView.swift):** Audio FX lists now head the 500-series list **500 SERIES — EFX RACK**. Regular stock audio FX get their own **STOCK AUDIO FX — DANGER AUDIO** section above it when there are any (Danger Audio AUv3s used to sit under the 500-series heading). The Efx Rack's own + SLOT browser now lists only 500-series plug-ins; AUv3s no longer show there just to be refused. An Efx Rack bay that is handed a non-500 plug-in says "AUV3 EFFECTS GO IN QUICK TRACK › AUDIO FX (B) — THE EFX RACK HOLDS 500-SERIES FACES ONLY".
- **Older projects:** anything without a 500-series face saved in an Efx Rack bay moves to the track's Audio FX when the project opens, keeping its settings (`Rack.rehomed`, run by `ProjectStore.migrate`). If the Audio FX row is full (8/8) it stays in its bay and keeps playing rather than being deleted. Efx Rack chain presets recall only 500-series modules.
- **Audit:** all 43 `EffectCatalog` audio modules, Console E and Red Clip have 500-series faces and stay in the Efx Rack. Instruments (BreakBoss, MS26, Quick Sampler) and MIDI FX were already in their own sections. No 500-series face was touched.
- Self-tests (R 500 SERIES, `Tests/SelfTest.swift`): AUv3s are not 500-series; every 500-series module, Console E and Red Clip are; a stock plug-in is 500-series exactly when its face sits in the bay; an old project's non-500 plug-in moves out of the bay keeping its state; chain presets recall only 500-series modules. Not compiled here (no Swift toolchain in this environment); Codemagic builds from main.

## Hold and drag a track to reorder it, in the Tracks area and the mixer (2026-11-05)

- **Tracks area:** touch and hold a track header for a moment (0.3 s), then drag up or down. The track lifts with a shadow and follows your finger along with its lane and automation lane. The tracks it passes slide over to make room, and when you let go it sits there. The mixer follows too, because it's the same track list.
- **Mixer:** touch and hold a track's name plate at the top of its strip, or its foot under the fader (Logic's name tile is at the bottom), then drag sideways. The strips make room the same way. This works in both the Classic and Alternate mixers. The mixer's scrolling holds still while you drag, so the strip and the mixer never move together. Returns (aux strips) aren't tracks, so they don't move.
- **Stacks, like Logic:** a stack main moves with all its subtracks as one block. A subtrack moves only inside its own stack (the drag stops at the stack's edges). A track can't be dropped between a stack's subtracks.
- **One undo step** ("Move Track") per drop. A drop back where it started changes nothing and adds no undo step.
- **The track menu still opens** if you touch and hold without moving (0.5 s), as before. Once a drag starts, the menu stays shut for that touch (`DAWMenuHold`). A quick tap still selects, and knobs and faders that start turning straight away don't start a move.
- No overlay: the rows themselves move (`.trackReorderRow`). Only the rows redraw while you drag (`TrackReorderMotion`), so this stays smooth with many tracks.
- Edge auto-scroll: drag a track to within 64 pt of the top or bottom of the Tracks area (or the left or right edge of the Classic or Alternate mixer) and the list scrolls by itself, faster the closer you get (up to 1100 pt/s past the edge). The dragged track stays under your finger, the tracks it passes make room, and the scroll stops at the ends of the list. Self-test: R TRACK MOVE (edge speeds). Manual check: in a project with 30+ tracks, hold a track header, drag it to the bottom edge and keep holding; the list should scroll and the track should drop where you let go. Same sideways in both mixers.
- Self-tests (R TRACK MOVE, `Tests/SelfTest.swift`): passing a track makes room and lands after it, a stack makes room and moves as one block, a subtrack never leaves its stack, the project order follows the drop, a track can't go between a stack's subtracks, and one undo step. The drag maths (`TrackReorderPlan`) was compiled and run here with Swift 6.0.3 on Linux (pass), and the changed files pass `swiftc -parse`. Manual check on the iPad: hold track 1's header, drag it under track 3 and let go (it should become track 3, in the mixer too), then Undo. Hold a mixer strip's name and drag it two strips right. Hold still on a header and the track menu should open.

## PRISM EQ removed (2026-11-05)
- The stock PRISM EQ is gone: its DSP (Engine/PrismEQDSP.swift), face (UI/PrismEQFace.swift), stock entry (Stock/PrismEQStock.swift) and self-tests. It no longer appears under Audio FX › Danger Audio or in Quick Track. A project saved with PRISM EQ on a track opens with that slot as a missing plug-in (like any plug-in that isn't installed); the rest of the project is untouched. Console E and Red Clip are unchanged.

## Knob value tags clear the printed names on every 500-series face (2026-11-05)
- **Value tags (UI/ApprovedFaces.swift, UI/FaceTagPlacement.swift):** a face knob's resting value tag used one fixed offset under every knob, which landed on the name printed there (FEEDBACK, TONE, MIX, PRESENCE, MASTER…). `tools/face_tags.py` now reads each face's art, finds the printed name under every knob (241 knobs, 50 faces) and writes where the tag goes: just below the name; just under the knob when there is no room below the name and that leaves it clear; on the knob's lower edge only where the rows are too tight for either (REEL SPEED/DRIVE/WOW, PRESS INPUT). Run the script again after a face's art or knob layout changes. Self-test: every face knob has a measured place.
- **Turning:** the trackpad / mouse reversing is fixed in UI/KnobTurn.swift; see "Knobs on the trackpad and mouse: no reversing" below.
- The knob grids themselves (AMP ROOM, REEL…) match their art: the layout positions agree within a pixel or two; the uneven look came from the tags covering the names.

## Step Sequencer is BreakBoss's Face 2 again; the rest of BreakBoss removed (2026-11-05)

- **What happened:** an earlier decision (made outside this repo) was to remove the BreakBoss app from the code and use ONLY BreakBoss's Face 2 sequencer, with its modes. Not knowing that, the Step Sequencer commit (44b32ed, 2026-11-04) took Face 2 out of the Editor pane's STEP SEQUENCER tab and put in a step grid DAWBREAKER drew itself to look like it. This puts Face 2 back as the only step sequencer. The rule is now in CODE_GUIDE and project memory.
- **Face 2 is the step sequencer, everywhere:** every MIDI track's Editor pane (E) has PIANO ROLL / STEP SEQUENCER tabs. STEP SEQUENCER shows BreakBoss's Face 2 (`SequencerView`). On a track without BreakBoss, picking the tab loads BreakBoss as the track's instrument. If the track already had an instrument, the control bar says "STEP SEQUENCER REPLACES <name> · UNDO TO GET IT BACK", and one Undo restores it. BreakBoss's plug-in window opens on Face 2 too, and loading BreakBoss from the browser, + › Instrument or Quick Track opens the tab (the old "Open Step Sequencer / Open BreakBoss" question is gone, because they are the same thing now). Create Pattern Region opens Face 2 on a BreakBoss track and the piano roll otherwise.
- **The modes, on Face 2:** the gear menu has **Mode** (MODERN / VINTAGE / TEXTURE) and **Pads** (ONE-SHOT / LOOP). The BreaKing control panel's GENERAL page has the same two rows, which used to be Face 1 buttons. Everything else Face 2 had stays: tools, lanes (VELOCITY / PITCH / NOTE OFFSET / CHANCE), TEMPO SYNC / FOLLOW DAW, swing / humanize, bars, the sound library, the channel rack, piano rolls, the SAMPLER, the mode's FX rail, power, PATTERN and KIT. PATTERN and KIT now also have what Face 1's browsers had: INIT, **Save Preset As… / Save Kit As…** and deleting your own. FOLLOW DAW is on by default, so Face 2's pattern plays with the song.
- **Removed:** Face 1 (the faceplate with its pads, scope, BPM display, knobs and layout file), the slider from Face 2 back to Face 1, the tutorial, the 12 performance pads, the material test, the bug reporter, Face 1's loop editor and export sheet, Face 1's images (Plate_, REC / PLAY / ONE-SHOT / LOOP / LED / CLIPPER overlays, Mat*: about 11 MB) and `KnockLayout.json`. DAWBREAKER's lookalike sequencer is also gone: `Editors/StepSequencerView.swift`, `Model/StepSequencer.swift`, `Model/StepSequencerSession.swift`, its self-test, the STEP SEQUENCER MIDI FX (`danger.stepseq`), its + › Instrument entry, the region SWING field and BREAKBOSS PATTERN → CLIP. A saved project that had the old MIDI FX opens with that slot empty (ProjectStore drops MIDI FX that no longer exist).
- **Kept, because Face 2 plays through them:** BreakBoss's drum engine, the three modes' DSP, the sampler, kits, patterns, the sound library and the 155 MB of stock samples. The pieces of the deleted Face 1 files that Face 2 still used are in `Stock/BreakBoss/BBFace2Support.swift`. `Stock/BreakBoss/PORT_NOTES.md` lists what a re-port from the BreakBoss repo must exclude, and that `BBFace2Support.swift` must be put back afterwards.
- 500-series plug-ins untouched. Not compiled here (no Xcode): run Codemagic's **DAWBREAKER build check** on main. Manual check: put MS26 on a MIDI track, press E, tap STEP SEQUENCER: BreakBoss's Face 2 opens there and the control bar says it replaced MS26 (Undo brings MS26 back). Gear › Mode › VINTAGE: the FX rail changes to Vintage's knobs. Gear › Pads › ONE-SHOT. Tap steps and play the song: the pattern plays with it.

## Code refactor: smaller files, same behaviour (2026-11-05)

- Code refactor. Nothing the app does changes: the same code moves into smaller files that each do one job, so it is easier to find and change. The 500-series plug-ins and the `Stock/<Name>/` ports are untouched.
- **Session (Model/Session.swift, was 3,864 lines, now ~580):** the session's state, `init` and the edit funnel (`edit`, `liveEdit`, `commit`, undo / redo) stay there. Its methods moved, unchanged, into 16 `extension Session` files by job: `Session+Layout`, `+Transport`, `+Record`, `+Notes`, `+Regions`, `+Arrangement`, `+Tracks`, `+Sends`, `+Controls`, `+Rack`, `+PluginWindows`, `+Export`, `+Files`, `+Settings`, `+Tools`, `+QuickTrack`. The small observable boxes (`ChannelLive`, `ParameterLive`, `ReadoutLive`, `ArrangeScroll`) moved to `Model/LiveBoxes.swift`. CODE_GUIDE's file table lists every file.
  - Swift's `private` only reaches one file, so the helpers and state those files share (`commit`, `pushMIDITarget`, the recording state…) are now internal, and `project`, `structureVersion` and the other read-only values are marked "set only by Session (Model/Session*.swift)": views still change them only through the session's methods.
- **Tracks area (UI/TracksAreaView.swift, was 2,190 lines, now ~600):** the view keeps its toolbar, header column, ruler / lanes layout, scrolling and zoom. Its sub-views moved out unchanged: `UI/TracksHeaderRow.swift`, `UI/TracksRuler.swift`, `UI/TracksLane.swift`, `UI/TracksRegionView.swift`, `UI/TracksGestures.swift`, `UI/TracksMenus.swift`. They were file-private; they are now internal (no other type in the app has the same names).
- **Piano roll (Editors/PianoRollView.swift, was 1,882 lines, now ~680):** the keyboard column / `NoteAudition` / `RollGeometry` → `Editors/RollKeyboard.swift`; the note grid → `Editors/RollNoteGrid.swift`; the velocity lane → `Editors/VelocityLane.swift`; the two-finger scroll / pinch pieces (`TwoFingerSession`, `TwoFingerTracker`, `PinchOwner`, `RollGestures`) → `Editors/TwoFingerGestures.swift`.
- **Settings window (UI/SettingsWindow.swift, was 1,300 lines, now ~225):** the shared rows and bindings → `UI/SettingsControls.swift`; the App Settings pages → `UI/SettingsAppPanes.swift`; the Project Settings pages → `UI/SettingsProjectPanes.swift`.
- **AudioEngine.swift stays one file on purpose:** its `private` state (the transport, snapshot hand-over, mailbox, telemetry staging) is what keeps the audio thread's data out of reach of the rest of the app (CODE_GUIDE rules 1 and 2). Splitting it would make that state visible app-wide, so it was left whole.
- **Duplicates removed:** two identical "project with the plug-ins' live states" helpers (Model/FXClipboard.swift, Model/ChannelStripActions.swift) are now one (`projectWithLiveStates`); Bounce in Place, Join and Freeze each copied the same three lines to store the plug-ins' states before rendering, now one call (`storeLivePluginStates`, Model/Session+Export.swift). The near-identical scroll-view probes (UI/KnobScrollGuard.swift, UI/AxisLockedScroll.swift) and the two-finger coordinators (Tracks area, piano roll) were left as they are: merging them needs the iPad compiler to check.
- **Build fix (Codemagic build 54):** the archive stopped on one error, in `Model/TrackRouting.swift` `normalizeOutputs` (from the Fader window routing work, not the refactor): it read the project's targets while changing a track in place, which Swift refuses ("overlapping accesses"). The valid targets are now worked out first, then each output is fixed. The result is the same, because fixing an output never changes which channels are targets. Every refactored file compiled in that build.
- **Checks:** every original line is accounted for (a script compares the old file against the new ones line by line), every file parses with the Swift 6 compiler, a script confirms nothing private is used from another file, and the Linux checks pass (tools/perf: all; tools/flex: 23 pass) after every step. The iPad build itself is Codemagic's **DAWBREAKER build check**; run it on main to confirm.

## Audio time-stretch, Follow Tempo and FL-style slicing on the waveform's right-click menu (2026-11-05)

- Three things are built: transient detection with slice markers, time-stretch algorithms that keep the pitch (Rhythmic / Slicing, Monophonic, Polyphonic phase vocoder), and per-region **Follow Tempo** so audio stays locked to the grid when the BPM changes. Right-click (or two-finger tap) the audio waveform for a menu like FL Studio's. Audio stretch was listed as not built before this.
- **Where it is:** right-click, two-finger tap or touch-and-hold an audio region's waveform, in the Tracks area or the audio editor (the same menu in both). The new items sit at the top of the menu, above Tempo Detect:
  - **Follow Tempo** (ticked when on, with the audio's own tempo): the region's beats become beats of its audio. Turning it on moves nothing (the audio is measured at the tempo it plays at now). From then on, changing the BPM stretches it with the pitch kept, so its downbeats stay on the bar lines. Off: it plays at its own speed again, resized so it still holds the same audio.
  - **Fit to Tempo** (FL's item): Tempo Detect, then Follow Tempo from the detected tempo. The loop is stretched to the project tempo now and follows it after that. A half- or double-time reading is taken toward the project tempo.
  - **Stretch Mode ›** Auto · Slice (Rhythmic) · Monophonic (Tones) · Polyphonic (Complex) · Speed (Varispeed). Ticked on the current one; Auto names what it picked once it has run ("Auto (Slice (Rhythmic))").
  - **Slicing ›** Detect Transients (Low / Medium / High sensitivity) · Slice at Transients · Slice to Grid (1 Bar, 1 Beat, 1/8, 1/16) · Quantize Slices to Grid (1 Beat, 1/8, 1/16) · Clear Warp Markers · Clear Slice Markers.
  - Follow Tempo, Stretch Mode and Clear Warp Markers act on every selected audio region when the menu's region is one of several selected. Every item is one undo step.
- **Transient detection** (`Engine/TransientDetector.swift`): spectral flux (how much each frequency bin got louder against the last 5.8 ms window, so a hi-hat counts as much as a kick and a held chord's beating counts for nothing), an adaptive threshold (running median plus a margin the sensitivity sets), at least 45 ms between hits, then each marker is moved back to the sample where the attack starts. The markers are saved on the clip and drawn on the waveform as thin white lines (amber when Quantize has pinned that hit to the grid), in the Tracks area and the audio editor.
- **The stretch engine** (`Engine/StretchEngine.swift`, new, ours, replacing Apple's time-pitch unit everywhere):
  - *Slice (Rhythmic):* cuts at the transients and plays each slice from its own attack at its new place. Slower: the gap after each hit is time-filled with a crossfaded loop of the slice's tail that fades down into the next hit. Faster: each slice is cut short with a 3 ms fade. Best for drums and percussive loops.
  - *Monophonic (Tones):* TD-PSOLA. The pitch is tracked (YIN on a decimated copy, every 5 ms), pitch marks go on each period's peak, and two-period grains are laid one period apart in the output, repeated or skipped to follow the timing, so the pitch is exactly kept. Unvoiced parts use short grains at the mapped place. Best for bass, vocals, leads.
  - *Polyphonic (Complex):* a phase vocoder (4096-point FFT at 44.1 / 48 kHz, 8192 above, 75 % overlap) with identity phase locking (every bin turns with its spectral peak, so partials stay coherent instead of smearing) and phase reset on transients (attacks stay sharp). Stereo is one complex FFT per frame (left real, right imaginary) with the same rotation on both channels, so the stereo image holds. Best for chords, pads and full mixes.
  - *Speed (Varispeed):* plain resampling (4-point Hermite); pitch follows, like tape.
  - *Auto:* tracks the pitch and looks at the hits; strongly periodic → Monophonic, sharp hits carrying most of the energy → Slice, otherwise Polyphonic.
  - One render handles a plain ratio and warp markers alike: the timing is a piecewise-straight map from output frames to source frames (`StretchTimeline`).
- **Follow Tempo in the engine** (`Engine/FlexCache.swift`, `Model/FlexTime.swift`): the stretch is rendered once per clip / mode / tempo / warps on a background queue into an ordinary clip buffer, and the audio thread plays that buffer exactly like any other clip. The 100-track mixer path (vector runs, no audio-thread allocation) is unchanged, so following the tempo costs no playback CPU. While a stretch renders, the region shows a **FOLLOW TEMPO** progress bar and plays its clip unstretched; when it lands, the engine switches to it (no undo step). A tempo drag never queues renders: anything the last graph build didn't ask for is cancelled, and unused stretches are freed. The region's tag reads e.g. **FOLLOW 98 BPM SLICE · 4 WARPS**, and its waveform is drawn from what is heard.
- **Warp markers / Quantize Slices to Grid:** each detected hit is pinned to the nearest grid line of the song (worked out from where the region's file starts, so it lines up even when the region is trimmed off the grid); the audio between hits is stretched to fit. Two hits on one line: the nearer one wins. Quantize turns Follow Tempo on.
- **Slice at Transients / Slice to Grid** (FL's Chop): the region becomes one region per hit / grid step; every piece plays exactly what it played before (offsets kept), the fade-in stays on the first piece and the fade-out on the last, slivers shorter than 1/128 beat are merged. Looped regions ask for Loop off first.
- **The Tracks toolbar's Stretch key works now** (it said "NOT BUILT YET"): with it lit (or ⌥ held), dragging an audio region's start / end edge time-stretches the audio to fill the new length, pitch kept (Follow Tempo with the audio counted at a new tempo, no new file). MIDI regions still stretch their notes.
- **Also changed:**
  - **Smart Tempo** (Settings › Project › Flex) now uses Follow Tempo: imported audio is analysed and *follows* the project tempo from its detected tempo, instead of being rendered once into a new file at today's tempo.
  - **Match Track Tempo**, the audio editor's **Stretch** tool and Quick Sampler's Follow Tempo render with the new engine (`Engine/TimeStretch.swift`) in the region's Stretch Mode, and the slice markers move with the audio. Track Match leaves following regions alone (they're measured in their own beats).
  - MIDI Extraction, Stem Separation, Detect Chords, Normalize, the Fader window's waveform and the mixer's mini waveform read what is heard (the stretch) for a following region.
  - A bounce / freeze / bounce in place started while a stretch is still rendering waits for it, so the render has the audio on the grid.
  - **Flex Off** in Settings refuses Follow Tempo, Fit to Tempo, Quantize and the audio Stretch tool, and the engine plays every clip at its own speed.
- Saved with the project: Follow Tempo, its source tempo, the Stretch Mode and warp markers on each region, the slice markers and their sensitivity on each clip. Older projects open with Follow Tempo off and Auto.
- **Self-tests:**
  - R FLEX / R FOLLOW TEMPO / R WARP / R QUANTIZE / R TRANSIENTS / R SLICE / R MONOPHONIC / R POLYPHONIC / R SPEED / R AUTO (`Tests/FlexSelfTest.swift`): ×2 timeline; 4 s of 120 BPM = 8 beats; 120 → 100 BPM stretches by 1.2; warp markers that cross are dropped and beats ↔ seconds round-trip; Quantize pins hits to beats 1, 2, 3 and to the song's grid when the file starts half a beat off it; 5 hits → 5 markers within 4 ms; silence, a steady tone and a held chord give no slices; Slice at ×2 and ×0.75 puts every hit at 2× / 0.75× its time; Monophonic at ×1.5 and ×0.7 keeps 196 Hz within 1 % and the level within 1.5 dB; Polyphonic at ×1.25 and ×0.8 keeps A3, C4, E4 at their levels with nothing in between, and keeps left and right apart; Speed at ×2 halves the pitch; Auto picks Slice / Monophonic / Polyphonic for drums / a bass note / a chord.
  - R FLEX CACHE (Linux check): a render lands, a stale tempo's render is cancelled, the stretch is the right length with its waveform, the progress bar clears.
  - Session (`Tests/FlexSessionSelfTest.swift`): Follow Tempo on keeps the region in place; 120 → 100 BPM keeps its 8 beats holding the whole 4 s; off keeps the same audio; Fit to Tempo from 98 BPM (and a half-time 49 reading); Stretch Mode; Slice to Grid makes 4 pieces with their audio in place, fades and slivers right, undo puts it back; slice markers drawn on the right beats at any tempo; Quantize and Clear; the Stretch tool on audio; Flex Off refuses; older projects open with it off; it all saves and loads.
  - **Run here:** `tools/flex/check.sh` (new) compiles the app's detector, stretch engine, Follow Tempo map, render cache and FlexSelfTest with Swift 6.0.3 on Linux: 23 passed, 0 failed. A 30 s stereo clip stretched in 0.55 s (Polyphonic), 0.17 s (Monophonic), 0.10 s (Slice) on this machine with the plain Swift FFT; the iPad uses Accelerate's. The session tests, the engine hookup and the SwiftUI menu were not compiled here (no Xcode); the modified files were syntax-checked.
- Manual checks on the iPad (also in Settings' manual list): Follow Tempo on a drum loop, change the BPM while playing (after the FOLLOW TEMPO bar fills, hits stay on the grid, pitch unchanged); each Stretch Mode at 70 % and 140 %; Detect Transients / Slice at Transients / Slice to Grid / Quantize / Clear and undo; the Stretch key or ⌥-drag of an audio edge; a bounce right after a tempo change; the menu lines up with no overlap in both shells.

## Knobs on the trackpad and mouse: no reversing (2026-11-05)

- **Found a second way a knob could reverse:** in VERTICAL Knob Drag, sideways movement also counted (right = up, left = down) on every move. A trackpad or mouse never moves dead straight, so a slow upward click-drag drifting left could count as down for a moment. Each turn now **locks to the axis it starts along** (`KnobTurn.axisDecideAfter`, 4 pt after the dead zone): an up / down turn counts only up / down, a sideways turn only sideways. Dragging right still turns a knob up when that is the way you start.
- **Scroll held from the click, not after 3 pt:** a trackpad click-drag could start the mixer scrolling before the knob's dead zone was crossed. Scroll views holding knobs now keep still from the moment a click or touch lands on a knob until it lifts (`KnobTurnModifier`, `KnobTurnActivity`).
- Self-test R KNOB: a trackpad-style click-drag (uneven, coalesced jumps with sideways wobble) up only turns up, then down only turns down.
- Not checked on an iPad yet (no Xcode here).

## Mixer: real gain-reduction meters in dB, and knobs that always turn the way you drag (2026-11-05)

- **Why the GR never showed:** the channel's built-in Console E strip (`ConsoleEProcessor`, `Stock/ConsoleEStock.swift`) cleared the DSP's gain-reduction figures at the end of every block, and the channel read them straight after, so it always got 0 dB. The Alternate mixer's GR lamps and the Console E slot's gain-reduction readout were both reading that 0. Fix: the processor keeps the block's compressor and gate reduction before the DSP clears them (and the deepest since the last publish for the slot).
- **New GR meters (`UI/AltConsoleE.swift`, `AltGRMeters`):** the DYNAMICS section of every Alternate mixer strip now has two meters, **COMP** and **GATE**, each a bar on the console's GR scale (1 · 3 · 6 · 10 · 15 · 20 dB, evenly spaced, mint to 3 dB, amber to 6, red beyond) with the reading in dB beside it ("-4.2"). The engine now reports the compressor and the gate / expander separately (`ChannelTelemetry.compGR` / `gateGR`, `ChannelMeter.compGR` / `gateGR`): instant attack, 30 dB/s fall back, rest at 0.0. Only the meter view watches the channel meter now, so 60 Hz meter movement no longer redraws the strip's knobs (performance rules). The strip's minimum height grew 30 pt for the meters (`AltStrip.minimumHeight`).
- **Why the knobs flipped:** the shared knob engine (`UI/KnobTurn.swift`) read the finger in the knob's OWN coordinate space. In the mixer that space scrolls: an up / down drag on a knob also scrolled the strips, so the knob slid under the finger and the reading went backwards and forwards. On faces whose cap art rotates with the value (Console E's 500-series panel) the space also turned with the knob, so past a quarter turn up became down.
- **Fix:** every knob now reads the finger on the **screen** (`.global`) and maps it into the knob's units with the knob's on-screen scale (`KnobScreenMap`; measured once when a touch lands, so scrolling a page of knobs costs nothing). Drag up = up, drag down = down, on touch, trackpad and mouse, and it never flips. While any knob turns, the scroll view holding it keeps still: new `UI/KnobScrollGuard.swift` (`.stillWhileKnobsTurn()`, also part of `.scrollLockedToOneAxis()`) switches the scroll's pan off for the turn. On: both mixers (strips and master), the rack drawer, the Console E panel and the track inspector. Every knob in the app uses this engine, so all of them get the fix.
- Self-tests: R CONSOLE E GR (compressor and expander reduction reach the channel and the slot; nothing at defaults), R GR METER (ballistics, scale, reading), R KNOB (dragging up only turns up, down only down, in a zoomed face; re-measuring mid-turn doesn't jump; scroll keeps still while turning).
- Not checked on an iPad yet (no Xcode here). Stock app repos (BreakBoss, MS26, Red Clip, Console E) carry their own copy of `KnobTurn.swift`: copy this one over when they are next updated.

## Two-finger scroll from anywhere in the Tracks area and piano roll; the playhead never disappears (2026-11-05)

- **Why two fingers didn't scroll over regions:** the Tracks area read two fingers only through a two-finger `UIPanGestureRecognizer`. When the first finger landed on a region, the region's own drag claimed the touch and the pan never began, so two fingers only scrolled over empty lane space. The piano roll already had the fix: a finger tracker that reads every touch from first contact and can't be stopped by another gesture.
- **Fix (`UI/TracksAreaView.swift`, `TracksGestures`):** the Tracks area now uses the same parts as the piano roll: `TwoFingerTracker` plus the pan plus the pinch, all feeding `TwoFingerSession`. Two fingers scroll **left / right and up / down from anywhere**: empty space, over regions, over the ruler, and now over the **track headers** too, where up / down scrolls the tracks and a vertical pinch sets the track height. Each scroll locks to one axis, never diagonal, and a touch is a scroll or a zoom, never both.
- **A region drag the first finger started is taken back** the moment the second finger lands (`takeBackDrag`): a move, copy, trim, loop, stretch, fade, scissors preview or marquee. The region goes back where it was, there's no undo step and nothing is saved, and the touch only scrolls. The piano roll already did this for notes.
- **The playhead never disappears:**
  - *Zoom keeps it on screen* (`PlayheadKeep`, `Model/Snap.swift`). Zooming still happens around your fingers or pointer. But if the playhead was on screen and zooming in close would push it off, the view slides just enough to keep it in, 5 % from the edge. This applies to the Tracks area, piano roll and audio editor. If you had already scrolled the playhead off screen, the zoom leaves it alone.
  - *Scrolling no longer switches Follow off* (`FollowPause`). Before, any hand scroll during playback turned Follow Playhead off for good, so zoomed in close, the playhead ran off the screen and never came back. Now a scroll pauses Follow while you move, and 1.2 s after your fingers stop, the view catches the playhead again. The FOLLOW keys still turn it off when you want that. Same in the Tracks area, piano roll and audio editor.
- Self-tests (R PLAYHEAD): zooming in close keeps a visible playhead in view (either edge), leaves it alone if it was in view anyway or already scrolled away, and a hand scroll only pauses Follow. The R ROLL TWO-FINGER tests cover the shared two-finger logic. Compiled and run here with Swift 6.0.3 on Linux (pass). The iPad build is still the real test. Manual check: in the Tracks area, put both fingers on a region and drag up / down and sideways (the region must not move), do the same over the track headers, then in the piano roll over notes. Play at close zoom, scroll away and let go: within about a second the view should catch the playhead. Pinch in close around a spot near the playhead: it stays on screen.

## Play Surface Scale Lock: key / scale menu, Map to Whites, Reject Out (2026-11-05)

- The Play Surface's Scale Lock gets a drop-down to choose the key and scale, plus tick boxes for **Map to Whites** and **Reject Out**.
- **New Scale Lock row** under the Play Surface header (`UI/PlaySurfaceView.swift`): the SCALE LOCK key, the key / scale drop-down, and the MAP TO WHITES and REJECT OUT tick boxes, with one line on the right saying what the keys do right now. It's a row of its own so the header never runs out of width on a narrow iPad; the keyboard is 35 pt shorter. The old "SCALE LOCK · D NATURAL MINOR" button in the header is gone (the row replaces it). Nothing overlaps: the row is a plain HStack between the header and the keys.
- **The drop-down** (app-drawn menu) shows the key and scale, e.g. "D NATURAL MINOR ▾". Inside: **Key ›** (12 roots) and **Scale ›** (all 13 scales), the current one ticked, then Scale Lock, Map to Whites and Reject Out as toggles. It is the project's key, so the LCD, piano roll and Play Surface stay in step.
- **Map to Whites:** the white keys play the chosen scale in order and the black keys play nothing. C4 plays the root nearest middle C (D4 in D minor, B3 in B major), D4 the 2nd note, E4 the 3rd, and so on, wrapping into the next octave after the scale's last note (7-note scales line up an octave per octave; pentatonic and blues keep stepping). On the Play Surface each white key is labelled with the note it plays (the root in the accent colour) and the black keys are dimmed.
- **Reject Out:** a note outside the key is dropped instead of snapped: it isn't played and isn't recorded, and its note-off is dropped too, so nothing hangs. On the Play Surface the out-of-key keys are dimmed. Without either option Scale Lock snaps to the nearest note as before.
- **Every live input gets it**, not just the on-screen keys: MIDI keyboards (external MIDI), the typing keyboard and the Play Surface all go through the MIDI track player (`Engine/MidiTrackPlayer.swift`), which now asks `MusicScale.liveNote` (`Model/Scales.swift`, pure and allocation-free) what each key press plays. The player records what it plays, so recordings hold the mapped notes and never the rejected ones. Polyphonic key pressure follows the mapped note and is dropped for a rejected key.
- Ticking Map to Whites or Reject Out switches Scale Lock on too (an option ticked with the lock off would do nothing). Both options save with the project (`MusicalKey.mapToWhites` / `rejectOut`; older projects open with them off) and are undo steps like the key.
- **Fix on the way:** the old top-bar key menu (`setKey(root:minor:)`) replaced the whole key, which switched Scale Lock off as a side effect. It now changes only the root and Major / Minor.
- Self-test R SCALE LOCK / R REJECT OUT / R MAP TO WHITES (`Tests/SelfTest.swift`, `scaleLockRegressions`): snap unchanged without options; Reject Out drops C# in C major and keeps E; C4…C5 in D minor play D E F G A Bb C D; black keys silent; C blues steps and wraps (and B3 plays Bb3); B major's C4 plays B3; every white key's note is in key and in MIDI range; through the player a rejected note is neither sent nor recorded and its note-off vanishes; a mapped note plays, releases and records as the mapped pitch. These and the existing R MIDI / R RECORD player tests were compiled and run on Linux Swift 6.0.3 here (0 failures). The SwiftUI row was not compiled here (no Xcode).
- Manual check on the iPad: open the Play Surface (P) on a MIDI track; pick a key and scale from the drop-down; tick MAP TO WHITES and play the white keys (the scale in order, labels match, black keys dimmed and silent); untick it, tick REJECT OUT and play out-of-key keys and a MIDI keyboard while recording (nothing sounds or lands in the region); check nothing overlaps in portrait and landscape.

## Performance pass: 100+ tracks at low CPU, any frame rate (2026-11-05)

- Target: the app runs smoothly at any frame rate with 100+ tracks playing at no more than 10 % CPU, with simpler code and nothing broken. The CPU figure can't be measured here (no iPad, no Xcode), so there is now a way to measure it on the device: **Settings › General › Stress Test** (below).
- **The whole app no longer redraws 60 times a second while playing (the biggest UI cost).** The display clock was an environment object about 50 views held, and it published the song position every frame. That meant the root view, the top bar, the Tracks area, every mixer strip and every open plug-in face re-ran their layout every frame during playback. The clock now never publishes. What changes lives in three small boxes in `UI/DisplayClock.swift`: `position` (every frame while moving), `state` (play / stop, tempo, metre, sample rate, only when they change) and `engineHealth` (about once a second). Only the views that show them watch them, through `TransportReader`, `PlayStateReader` and `HealthReader`: the playheads, the LCD position and time, the play keys, the DSP lamp, step lights and reels. `clock.transport` / `clock.health` still read the current values for buttons and gestures.
- **Piano roll and velocity lane:** the playhead is its own thin view (`TimelinePlayhead`) over the grid, so the note grid isn't redrawn every frame to move one line. The roll still switches to the region under the playhead, but redraws only when that region changes. The Follow Playhead pagers in the Tracks area, piano roll and audio editor listen to the position box directly.
- **Meters:** each channel / module meter now tells its views once per tick with every reading (it was up to 10 separate publishes per meter per tick). It says nothing at all when nothing moved, and a meter resting at the floor costs nothing. The PRE / POST meter setting was read from UserDefaults by every meter every tick (6,000 reads a second with 100 tracks); it's kept in memory now.
- **Scrolling the Tracks area** no longer redraws every view that watches the session (the mixer's strips, the top bar, the inspector, the rack). The scroll position moved into its own box (`Session.arrangeScroll`); only the Tracks area watches it. `session.scrollBeats` / `scrollY` read and write it as before.
- **Audio engine (every block, every track):**
  - Settled faders and pans (nearly always) are done as whole-block vector maths (Accelerate's vDSP on the iPad, `Engine/VectorOps.swift`) instead of a per-sample loop with cos / sin and meter bookkeeping. The meters measure the same peaks and RMS. A channel that is silent, muted or faded out skips its multiply and is not mixed into its bus or the master.
  - Mixing into buses and the master, settled sends and instrument peak meters are vector operations too.
  - Audio regions play in contiguous runs (one vector multiply-add per run) instead of sample by sample. Fades are still per sample, but only where a fade actually is. The Linux check below measured region playback for 100 tracks at about 14× less work. **Fix:** a looped region with a negative offset used to play single stray samples before its start (a click); it's silent there now.
  - A fully wet plug-in (Dry/Wet 100 %, not bypassed: nearly every insert) now just runs the plug-in. The dry copy and the per-sample dry/wet mix are skipped; the dry delay is still fed for plug-ins with latency, so turning Dry/Wet down stays in time.
  - **No allocation on the audio thread:** the telemetry publish built a new array of every channel (`tracks + buses + [master]`) every block. It is built once with the graph now (rule 1 of the code guide).
- **Graph rebuilds (every edit):** finding each track's node and each plug-in in the previous graph searched every channel and every slot (for 100 tracks with plug-ins, hundreds of thousands of comparisons and hundreds of temporary arrays per edit). They are dictionary lookups now. A MIDI track's note plan is only rebuilt when its regions changed, so an edit on one track doesn't re-sort every other track's notes, and the player keeps its place.
- **Settings › General › Stress Test (new, `Engine/StressTest.swift`):** renders a test mix of its own (100 tracks, 100 tracks + plug-ins, or 200 tracks; each a looped clip with pan, fader and two sends to two returns; the plug-in run adds SCULPT and PRESS on every track and SPACE on a return) for 10 seconds on a background thread. It times the work with the thread's CPU clock and shows the share of one core it needed, against the 10 % target. Your project and the running engine are not touched. While a project plays, **DSP Load** in the same window (and the top bar's DSP lamp) is the live figure.
- **Linux check (`tools/perf/check.sh`):** lifts the region playback and vector maths straight out of the app's sources, compiles them with a Swift toolchain, checks them against the old per-sample loop (9 cases: loops, offsets, fades, clip ends) and times both. It passed here: identical output, region playback for 100 tracks × 10 s went from 0.26 s to 0.019 s of CPU on this machine.
- What this does not change: plug-ins themselves (the 500-series DSP, AUv3s, the stock instruments) cost what they cost, and the 500-series faces look exactly as before (only what makes them redraw changed). With heavy plug-ins on 100 tracks, the 10 % target depends on the plug-ins chosen; the stress test's plug-in run shows where this iPad lands.
- Self-test R PERF (`Tests/PerformanceSelfTest.swift`): region runs equal the per-sample loop (9 cases); the settled fader / pan block equals the per-sample law, with the same peaks and RMS; a silent channel adds nothing; a muted channel ends silent; a settled send; the graph finds every channel and plug-in by ID and reuses nodes; an unchanged MIDI track keeps its plan and an edited one gets a new one; a meter publishes once per tick and goes quiet at rest; the clock's boxes publish only on change; the stress test runs. The existing TRIM / bypass / 50 % dry-wet / mute render checks cover the new fast paths too. It was not compiled here (no Xcode); only the files' syntax and the Linux-checked parts were.
- Manual checks on the iPad:
  - Settings › General › Stress Test › 100 Tracks: note the % (target under 10 %). Then 100 Tracks + Plug-ins.
  - Open a song with many tracks, play it with the Mixer open and watch DSP Load in Settings (or the top bar lamp). Scroll the Tracks area while playing: it should stay smooth, and the mixer meters keep moving.
  - While playing: the playhead, the LCD position and time, the play key, PULSE FX step lights, TAPE ECHO / REEL reels and the piano roll's and velocity lane's playhead all still move. The piano roll still switches to the next region under the playhead. Follow Playhead still pages in the Tracks area, piano roll and audio editor.
  - Meters: play then stop; every meter falls to the floor and the clip lights stay latched until tapped. Switch Meters PRE / POST; it takes effect at once.

## X no longer makes the mixer glitch: one key press, one toggle (2026-11-05)

- **Cause:** one press of X reaches the app up to three ways: a UIKit key command, the raw press and the GameController keyboard. The old guard (`fireOnce`, `UI/KeyHost.swift`) dropped a copy only if it came within 150 ms of the first, measured when each copy was *handled*. Opening the mixer builds every strip on the main thread, which takes longer than 150 ms. So the second path's copy of the same press ran after the window had passed and closed the mixer again: open, close, sometimes open. Holding X did the same thing through UIKit's key repeat, because window keys were allowed to repeat.
- **Fix:** a new `KeyPressGate` (`UI/KeyHost.swift`) replaces the time window.
  - Once the GameController keyboard has delivered any key, it is the only path for every key it can see. It never misses a key while the app is in front, and it has no key repeat. The UIKit paths then add nothing, however late they arrive.
  - The arrows and Undo / Redo still repeat while held, through UIKit, but never within 0.35 s of the GameController press itself.
  - Before the GameController has spoken (the first press after launch, or no hardware keyboard), the first path wins, a copy from another path within 0.5 s is dropped, and window keys don't auto-repeat. A quick Space-Space still pauses.
- This covers every window key the same way (X mixer, E editor, B plug-ins, V fader, P play surface, Y browser, I inspector), not only X.
- Self-test (R KEYS): the first press plus a late copy toggles once. After that, a key command 0.6 s late or a held key does nothing. Arrows repeat, but not as a copy. Without the GameController keyboard, one press still toggles once. Compiled and run here with Swift 6.0.3 on Linux (pass); the app itself needs the iPad build. Manual check: press X ten times slowly, and the mixer should open and close in turn with no flicker. Hold X, and it should stay put. Hold → in the arrangement, and the playhead should keep stepping.

## Regression check: mixer scroll, piano roll two-finger scroll, note retrigger (2026-11-05)

- Regression check: each feature from the 2026-11-04 / 05 work was checked against main as it is now, including the trackpad changes made since (fe2d6e7):
  - **Mixer, no diagonal scroll:** built. It's on both mixers (Classic and Alternate) and the FX rack. ⌘ + trackpad scroll swaps the axes, as asked in the trackpad change.
  - **Piano roll two-finger scroll, up / down and left / right, never diagonal:** built. The recognizers are on the window (the 2026-11-05 fix). The audio editor shares them.
  - **Selected notes / chords retrigger at each new pitch while dragged:** built. The arrow-key transpose plays the whole chord too.
  - Nothing from these asks is left unbuilt.
- **Simplified:** the two-finger state machine moved out of the UIKit coordinator into a pure `TwoFingerSession` (`Editors/PianoRollView.swift`). The coordinator now only passes it what each recognizer sees and acts on what comes back. Behaviour is unchanged.
- **Tested here:** a Swift 6.0.3 toolchain was downloaded for Linux, and the pure parts were compiled and run: `TwoFingerIntent`, `TwoFingerSession`, `NoteAudition` and the pure part of `ScrollAxisLock`, with the self-test lines for them. All pass. New self-tests (R ROLL TWO-FINGER) check three things. Three recognizers seeing the same fingers scroll once and only up / down, and lifting ends the touch. The two-finger pan alone scrolls from where the fingers came down. Spreading the fingers zooms time and never scrolls. The UIKit / SwiftUI parts still need the iPad build (no Xcode here).

## Fader window routing menu, like Logic Pro for iPad's channel strip Options (2026-11-05)

- Built from Logic's Options › Output pages. The button now opens that menu for the selected channel (`UI/TrackRoutingMenu.swift`). The rules and edits are in `Model/TrackRouting.swift`. Every change is one undo step and is saved with the song.
- **Search** at the top lists every matching item from every page in one list.
- **Output › Stereo Output:** checked when the channel plays to the Stereo Out, directly or through a sub master fader. Picking it on a Summing Stack subtrack takes that track past the sum.
- **Bus:** Bus 1, 2 … are the auxes in order (the same numbers as the Sends menu). After them come the Summing Stack mains in track order (Bus 3 Sum 3 …). Each row shows the bus number over the aux or sum it feeds. A bus that would feed back into the channel is greyed out ("Would feed itself"). **Create New Bus** makes a new aux and routes the channel into it, up to eight auxes. A Summing Stack subtrack shows its sum checked by default.
- **Pan Options:** Balance (the pan law the app always had, still the default) or **Stereo Pan** (new). Stereo Pan pans each side of a stereo signal on its own, so the image moves as a whole. A **SPREAD** knob shows under the Fader window's pan readout in Stereo Pan mode. It sits in its own row; nothing is laid over the fader.
- **Sub Master Fader:** No Sub Master Fader, or Sub 1, Sub 2 … (the Folder Stack mains, shown as "Sub 1 (Sub 1)"). Picking one moves the track under that folder. No Sub Master Fader takes it out and places it after the folder.
- **Remove Output Assignment** (red): the channel plays nowhere. Its sends still feed their auxes, like Logic.
- **Engine:** tracks and auxes now share one routing table (`Project.signalRouting()`), so a track can play into an aux and an aux can play into a Summing Stack main. Render order is worked out so everything plays before what it feeds. A send only reaches an aux that renders later. A route that would make a loop falls back to the default route, and a bad table falls back to "everything to the master". Removing an aux or flattening a sum sends its channels back to their default output.
- No overlays: the menu is a popover anchored to the button. The SPREAD knob only appears in Stereo Pan mode, and the fader shrinks to make room for it.
- Self-test R ROUTING covers: default outputs, bus numbers, Output to a bus / Stereo Output / Remove Output Assignment in the engine table and render order, undo, a refused loop and a looped saved file, Create New Bus, removing an aux, Sub Master in and out, Pan Options, the Stereo Pan law, and save / open. It was not compiled here (no Xcode).
- Manual checks on the iPad:
  - Select a track and tap the sliders button at the top of the Fader window. Pick Bus › Bus 1: the track should play through Aux 1 (turn Aux 1's fader down to hear it).
  - Make a Summing Stack. Its subtrack's Bus page should show Sum checked. Pick Output › Stereo Output and the track should skip the sum.
  - Set Pan Options to Stereo Pan, then turn SPREAD down on a wide stereo sound: it should narrow to the middle.
  - Tap Remove Output Assignment: the meter still moves but nothing is heard.
  - Type "sub" in Search: only the Sub Master Fader items should show.

## Trackpad and mouse work like Logic Pro for iPad in every window (2026-11-05)

- Built to Logic Pro for iPad's trackpad list: click selects / deselects or plays keys and pads; Control-click or two-finger click / tap opens menus; drag and drop moves regions, draws automation and turns knobs and faders; two-finger scroll moves across the tracks area and timelines; pinch zooms horizontally, and Shift zooms both ways; Option-drag copies; Shift-click selects several; Command-swipe inverts the scroll axis. The rules are in one place now (`UI/Trackpad.swift`), and every window's recognizers use them: the Tracks area, automation lanes, piano roll, audio editor, mixer and rack.
- **Command-swipe (new):** hold ⌘ and two-finger scroll, and the axes swap. An up / down swipe scrolls sideways and a sideways swipe scrolls up / down. This works in the Tracks area, piano roll, audio editor (up / down there scrolls through time) and mixer. A ⌘-scroll no longer opens the ⌘ tool pie. **Change:** ⌘-scroll used to zoom; ⌥-scroll still zooms.
- **Two-finger scroll** locks to the axis it starts along, never diagonal, in every window. The Tracks area's trackpad scroll and its two-finger scroll on the screen weren't locked before; both are now.
- **Pinch:** zooms time only. **Shift + pinch** zooms time and height together (track height, piano roll rows, audio editor waveform). Before, Shift-pinch zoomed height only. ⌥-scroll follows the same rule.
- **Tracks area recognizers moved to the window**, the same fix the piano roll got (4a005c0). They were on the wrapper SwiftUI puts around an invisible view, which may never get touches on the iPad. They are kept to the lanes (`RollGestures.covers`). A finger pinch / ⌥-scroll zoom now anchors where the fingers or pointer actually are; it was off by the track-header width. A one-finger region drag doesn't start while two fingers are scrolling or pinching.
- **Control-click** opens the same app-drawn menu as a right-click (`ControlClickRecognizer` in `UI/DAWMenu.swift`'s gesture bridge, on the window). It fires as the button goes down, so the item's own click never runs. Two-finger click / tap is the secondary click iPadOS already sends. **Right-click selects first:** a region (Tracks area or audio editor), a note or an automation point under the pointer that isn't selected gets selected before its menu opens, so the menu acts on it (`.onDAWContextMenuOpen`).
- **Automation lanes** (Tracks area and audio editor) were rebuilt for the pointer (`UI/AutomationLaneView.swift`, `Model/Automation.swift`):
  - Click a point to select it (amber). Shift-click adds a point or takes it out. Click on empty lane deselects, or adds a point when nothing is selected. Double-click deletes.
  - Drag a point to move it; with more than one selected, they all move together, keeping their shape, inside the range and the snap. ⌥-drag copies them (dashed outlines show where the copies land, the originals stay, the copies become the selection).
  - **Drag on empty lane draws automation:** a point at each snap step, replacing the points it crosses. A drag is one undo step.
  - Right-click / Control-click / two-finger click / touch-and-hold: Delete Point(s), Select All Points, Deselect All, Clear this lane. **Delete** removes the selected points. Picking a region or a track header ends the point selection.
- **Audio editor:** Shift-click adds a region to the selection or takes it out (outside Select mode too), Shift-drag on an unselected region carries it with the selection, and ⌥-drag with the Pointer copies (the ghosts and copy were already there for the Copy tool).
- **Mixer:** Shift-click on strips selects a range of tracks, the same as track headers (Classic, Console E and Alternate strips), and every selected strip shows its outline. ⌘-scroll swaps the mixer's axes; a swapped scroll stops where the fingers lift (no coast).
- **Rack:** ⌥-drag a plug-in card (or a bay, while reordering) onto another slot copies it there with its settings and state, as a new instance. A plain drag still moves it. Never across Efx Rack / Quick Track Audio FX.
- Already in place and unchanged: click / Shift-click / ⌥-drag on regions and notes, Shift-click on track headers, dragging knobs and faders, clicking Play Surface keys and pads.
- Self-test R TRACKPAD covers: Command-swipe swap, axis lock, pinch / Shift-pinch axes, ⌥-scroll zoom, Control-click, the mixer's swapped offset staying inside the content, automation group move / draw / Shift-click / ⌥-copy / Delete, Shift-click mixer strips, and the rack ⌥-copy. It was not compiled here (no Xcode).
- Manual checks on the iPad with a trackpad and keyboard:
  - In the Tracks area, two-finger scroll should move up / down or sideways only. Hold ⌘ and swipe up / down: the bars should move. Pinch should zoom time; Shift-pinch should zoom time and track height.
  - Control-click and two-finger click a region: it should get selected and its menu should open.
  - With automation on, click, Shift-click, drag, ⌥-drag and draw on a lane, then press Delete.
  - Repeat the scroll and pinch checks in the piano roll and audio editor.
  - In the mixer, ⌘-swipe and Shift-click strips.

## Piano roll two-finger scrolling really works now: recognizers on the window (2026-11-05)

- The piano roll gets two-finger vertical and horizontal scrolling, with no diagonal scroll. The 2026-11-04 rebuild still didn't scroll on the iPad.
- **Why it never worked:** the roll's two-finger recognizers (finger tracker, two-finger pan, pinch, trackpad scroll, two-finger hold) were attached to the superview of an invisible UIKit view inside the roll. That superview is a small wrapper SwiftUI puts around the view. SwiftUI hit-tests its own content, so a touch on the roll goes to the hosting view and never to that wrapper, and the recognizers never saw a finger. It is the same bug the context menus had on 2026-11-03 ("Context menus open again" below). The extra pan added yesterday sat on the same wrapper, so it couldn't help.
- **Fix (`Editors/PianoRollView.swift`, `RollGestures`):** the recognizers now go on the **window**, which every touch passes through, and they reattach on layout if SwiftUI added the view before its hierarchy was complete. The delegate keeps them to the roll: a finger counts only if it lands on the roll where it is on screen, not where its dock clips it away (`RollGestures.covers`), and a trackpad scroll or pinch counts only with the pointer over the roll. They take no touches from anything else and draw nothing, so there is no overlay.
- Behaviour is as described on 2026-11-04. Two fingers scroll **up / down** through the pitches or **left / right** through time, locked to the way they start and never diagonal. A pinch zooms and never scrolls. The keyboard scrolls with the grid, and the first finger's edit is taken back. The trackpad scroll locks the same way. The audio editor uses the same `RollGestures`, so its two-finger scroll and pinch get the same fix.
- Self-test (R ROLL TWO-FINGER): a touch on the visible roll counts, one where the dock clips it or one off the roll doesn't. The app was not compiled here (no Xcode). Manual check on the iPad: open the piano roll, put two fingers on the grid and drag up, then down, then sideways. The pitches and then the bars should move, with no diagonal drift. Pinch should still zoom, and a two-finger drag over the Tracks area must not move the roll.

## Bottom window bar: flush on the bottom edge, glyphs half the old tile size (2026-11-05)

- The bottom window bar had a gap below it: the iPad's home-indicator safe area. The shell now ignores the bottom container safe area (`RootView`), so the slim bottom window bar sits flush on the screen's bottom edge (Play Surfaces reach the edge instead when open). The on-screen keyboard inset still applies. `.defersSystemGestures(on: .bottom)`: a tap on the bar is always a tap; going home from the bottom edge takes a second swipe. (Commit 64a798a; its changelog entry was missed then and is added here.)
- The bottom row icons were too small after that change. The old square tiles were 36 pt tall, so the glyphs are now 18 pt, half that (64a798a had taken them to 13). The Fader and Inspector drawings were redrawn at 18 pt to match.
- The bar grew only as much as the glyphs need: 32 pt (28 in 64a798a; 46 and 70 before that). Each key's touch area is 48 pt wide and the full bar height, inside the bar.
- Self-test R GLYPH KEYS checks a bar of 32 pt or less with 18 pt glyphs. Manual check: nothing shows under the bottom bar on an iPad with a home indicator; each window button opens its window on the first tap. Not compiled here (no Xcode).

## FX rack: resizing shows more rack, never stretches the faces (2026-11-04)

- Resizing reveals more rack space or allows scrolling; it never stretches the plug-in faces.
- The rack drew every face at whatever height the dock or the floating rack window had left, so dragging the window taller or shorter zoomed the faces. Faces are now drawn at one fixed height (`RackDrawerView.faceHeight`, 320 pt, about what the default dock gave them) and keep their own proportions. A wider window shows more of the eight positions; a taller one leaves room under them; a window shorter than a face scrolls up / down, and the bay still scrolls sideways (one direction at a time). The same in the docked Plug-ins window and in the floating window, in both themes.
- Build 51's error (`Palette.swift:192`, "'self' used … before all stored properties are initialized") is from commit 63692d6; it was fixed in df3e9f9, so a build from the current main gets past it.
- No overlays added. Manual check on the iPad: open RACK with two or three modules, drag the floating window's corner bigger and smaller: the faces stay the same size, more positions come into view, and a short window scrolls. Not compiled here.

## Console E channel strip on every track; every Classic button in Alternate; build 51 fix (2026-11-04)

- Tracks keep Console E's look with all the HP / LP knobs, comp and gate: a digital SSL-style channel strip that works like one, using Console E's code. Every button of the current version is on the Alternate version too, especially the FX rack, piano roll, toolbar and MIDI clip buttons.
- **Build 51 fix:** `PaletteStore.init` read `paletteID` before `theme` was set ("'self' used … before all stored properties are initialized"). It now reads both saved values into locals first. That was the only error in the build log.
- **Built-in Console E strip on every channel** (`ChannelNode.channelE`, `Stock/ConsoleEStock.swift`). Every track, bus and the master now has Console E's own DSP (`ChannelStripDSP`, through its parameter mailbox, the same code as the CONSOLE E plug-in) in its channel path: input trim → DESK console → **Console E** → the eight inserts. Its settings are the track's own (saved in the project under the plug-in's ids `consolee.<n>`, one undo step per touch, Copy / Paste Channel Strip Setting copies them, the control-bar readout shows "TRACK · CONSOLE E · HIGH-PASS"). It is skipped (no CPU) until a control leaves its default, and resets when it comes back in.
- **The Alternate mixer's channel section** (`UI/AltConsoleE.swift`): a flat, digital SSL-style strip on every track and return, in signal order. IN: line trim, Ø, ANALOG, BYPASS. FILTERS: HPF, LPF, 24 dB low-pass, SPLIT. DYNAMICS: DYN IN, POST EQ, gain-reduction lamps; COMP threshold / ratio / release / FAST ATTACK; GATE / EXP threshold / range / release / FAST / EXP. EQ: EQ IN, BLACK (242) / brown; HF gain / freq / BELL, HMF and LMF gain / freq / Q, LF gain / freq / BELL; EQ → DYN sidechain. OUT: output, width. Every knob is the shared virtual knob on Console E's own tapers (double-tap = default). CONSOLE E ⌄ folds the section on every strip (the dot lights while the strip is doing something); the mixer scrolls up / down when it is open. The Classic strip still shows the DESK console; the Console E strip runs in both themes.
- **Classic buttons added to Alternate:**
  - Top bar: « / » (a bar back / on), the song time, musical typing, DSP load.
  - Tracks toolbar: wide / narrow headers, Regions, Trim, Loop, Scissors, Stretch (still "not built", as in Classic), Text, zoom − / +; the file menu has New audio track / New MIDI track again.
  - Track headers: the I (input monitoring) key on audio tracks.
  - Piano roll header: the region name under the track, Follow, a new-note velocity slider, zoom − / +, delete selected notes as their own keys (the ⋯ menu is gone).
  - Mixer strips: the clip preview tile (tap opens the clip in its editor), the automation mode menu, DESK (opens the DESK console face, the Classic DYN key).
  - Floating FX rack: ⤢ fills the workspace and puts the window back (the docked rack's ≡).
  - Unchanged because both themes already share them: the FX rack's own slots and keys (RackDrawerView), the MIDI / audio clips and their menus and grabbers, the view bar.
  - Rows too wide for the window drop the title / wordmark first, then scroll sideways, so no key is ever cut off.
- No new overlays.
- Self-tests (`Tests/SelfTest.swift`, R CONSOLE E CHANNEL): neutral at its defaults (a 60 Hz tone passes unchanged), HPF 350 Hz cuts it, skipped until a control moves, ids kept apart from DESK's, a knob stores on the track clamped to Console E's range, switches land on on / off. Not compiled here. Manual check on the iPad: Alternate mixer, a drum track playing: turn HPF up and hear the lows go, push COMP threshold down with RATIO up and see the GR lamps; set it all back and hear no difference from before.

## Alternate theme, floating FX rack, flat clips, ⌘ tool switch (2026-11-04)

- New **Alternate theme** setting, built from 7 mockups (mixer, browser + piano roll, piano roll, projects, settings, clip menu, tracks), with the FX rack as a resizable floating window that can be moved around. Also: Scale Lock turns scale highlighting on too; smaller Piano Roll header text, with toolbar icons shifted left for a Ghost Note button next to Scale Lock; no separate song sections in the arrangement (it stays blank); flat, square MIDI clips with grabbers on both ends to trim / stretch MIDI and audio clips; piano roll notes have no grabbers but trim automatically; hold ⌘, pick a tool, use the tool.
- **Theme setting.** Settings › App › **Appearance** (new, first page) has THEME: **Classic** (the shell as it was) or **Alternate** (the mockups' flat studio layout), and the COLOR PALETTE picker, moved there from View. Theme and palette are independent; every palette works with both. Saved in UserDefaults (`DAWBREAKER.ShellTheme.v1`), held by `PaletteStore` next to the palette, so every `@PaletteWatch` view redraws on a switch (`UI/ShellTheme.swift`). Settings also has a **Shortcuts** page (the keyboard shortcut list). In Alternate the Settings window has its title on the left and the picked page has an accent bar down its left edge.
- **What Alternate changes** (`UI/AltShell.swift`, `UI/AltMixer.swift`, plus branches in the existing views):
  - **Top bar**: wordmark; the project name (tap: Projects; hold: Save, New, All Projects, Bounce, Undo, Redo); transport (to start, stop, green play, record, cycle); bar.beat.sixteenth position ("005.1.1"); tempo (drag, tap for tap tempo); time signature; key ("F Minor"); a SOLO badge while anything is soloed; undo / redo, metronome (tap toggles, hold for count-in), automation, settings.
  - **View bar**: Fader, Browser, Inspector on the left; big Editors / Plug-ins / Mixer tiles in the middle; Play Surfaces on the right.
  - **Mixer**: Tracks / Returns tabs and Add Track; wide strips with name plate, FX key (tap: Efx Rack; hold: audio or MIDI FX), S1 / S2 send sliders, pan virtual knob, M / S / R, a big fader beside a segment meter and the dB readout; master section with L / R arc VUs (PRE / POST), the master fader, and MON (MONO, DIM, monitor level).
  - **Tracks**: "Tracks" title, Pointer / Pencil / Automation keys, Snap, file menu, Follow, key; flat headers (colour bar, icon, name, M / S / R / freeze; volume slider, pan knob and FX key when the headers are wide); "+ Add Track" under the headers; no number column.
  - **Piano roll**: a 46 pt header with a 17 pt title, the tools moved left (Pointer, Pencil, Scissors, Stamp with the ⌘ mark, chord menu), Velocity menu, Snap, key, **Scale Lock**, **Ghost** next to it, typing keyboard, and a ⋯ menu (Follow, Zoom, Delete Selected Notes). A pan knob and fader for the track sit left of the keys. The Piano Roll / Step Sequencer tabs are segmented keys.
  - **Browser**: search, category rows (Instruments, Audio Effects, MIDI Effects, Samples, Loops, Patches, Audio Patches, Favorites), INTERNAL instrument cards (+ adds the instrument on a new track) and EXTERNAL AUv3 rows; search results with kind tabs. Every page it opens is the Classic page it was.
  - **Projects**: wordmark header with New Tape / Import, search and Sort, tape cards (reel, name, BPM | key, edited) with the deck's tape outlined in the accent, a dashed New Tape card, and the deck panel: name, BPM | signature | key | tracks, the reels, L / R arc VUs, counter, rewind / stop / play, Dub, Rename, Open Project. Swipe to delete, ⋯, tap and double-tap work as in Classic.
  - **Menus**: submenus cascade out beside their parent (right, or left when the right is full), level with the row that opened them, and the open row is highlighted. Another row closes the open submenu first; the open row tapped again closes it. Where two panels can't sit side by side (narrow window) the menu slides its pages in one panel as in Classic.
  - Unchanged in both themes: every plug-in face and the 500-series modules; every knob is still the shared virtual knob.
- **Floating FX rack** (`UI/FloatingRackWindow.swift`). RACK / FX opens the track's Efx Rack (or MIDI FX rack) in a window over the workspace. Drag the title bar to move it; drag its left, right or bottom edge or the corner grip to resize. It stays between the top and bottom bars, never gets smaller than 460 × 300, follows the selected track, and opens where it was left (saved). **Dock** puts the rack back in the Plug-ins window; the docked rack's bar has **Float** to lift it out again. ✕ closes it (nothing is unloaded). Floating is the default; Dock is remembered too.
- **Scale Lock now lights the scale**: the in-key rows of the grid and the keyboard are highlighted only while Scale Lock is on (`MusicalKey.highlightMask`).
- **Song sections**: the arrangement has none and none were added; it stays blank.
- **Clips are flat and square** (both themes): no rounded corners on audio or MIDI regions or their copy ghost. Both ends have a grabber: drag to trim, ⌥-drag the end of a **MIDI** clip to stretch its notes. **Not built: stretching audio clips** (it needs audio time-stretch / flex, which DAWBREAKER doesn't have yet); audio clips trim from both ends.
- **Piano roll notes have no grabbers.** With the Pointer, touching within 10 pt of either end of any note (a third of the note when it is short) trims that end; the middle moves it; a drag on empty grid lasso-selects.
- **⌘ tool switch.** The Pointer is the main tool (select, trim, drag-select). Hold ⌘ and keep still for a moment: the pie opens; pick a tool (tap it, or release ⌘ over it). That tool is now the ⌘ tool: while ⌘ is held the cursor is that tool, let go and it is the Pointer again. Hold ⌘ and start working straight away to use the last ⌘ tool without the pie. A touch-and-hold pie (no keyboard) still sets the main tool.
- **Intentional overlays** (each drawn over the workspace on purpose, inside its own outline, taking touches only inside itself): the floating rack window (its resize strips are inside its own edges, none outside it); the cascading menu panels (side by side, never over each other).
- Self-tests (`Tests/SelfTest.swift`, `UI/ShellTheme.swift`, `UI/DAWMenu.swift`): THEME (fallback, save / restore without touching the palette, alt position and key names, meter scale); R RACK FLOAT (opens without the Plug-ins window, ✕, Dock, Float, window geometry: default inside the workspace, minimum size, kept on screen, left edge, re-clamp); R RACK DOCK runs in docked mode; R ROLL TRIM; R TOOLS (⌘-pie pick is the ⌘ tool, active only while ⌘ is held, pie waits for a still pointer); MENUS cascading (stacking, replace, close, placement, narrow fallback, no overlap).
- **Not compiled here** (no Xcode / Swift toolchain). Manual check on the iPad: Settings › App › Appearance › Alternate, then check the top bar, view bar, mixer, tracks, piano roll, browser and Projects against the mockups; switch back to Classic and see the old shell. Open RACK on a track: move and resize the window, Dock it, Float it, ✕. Turn Scale Lock on and see the scale rows light. Hold ⌘ over the piano roll, pick Scissors, keep ⌘ held and cut a note, let go and select with the Pointer. Open a menu with a submenu in Alternate and see it cascade.

## Marquee tool taken out of the tool pie (2026-11-04)

- The **Marquee** (the dashed-square icon) is gone from the tool pie in the Tracks area, the piano roll and the audio editor, and from the piano roll's header tool keys, which are built from the same list. The pies now read: Tracks area Pointer · Pencil · Scissors · Fade; piano roll Pointer · Pencil · Scissors · Stamp; audio editor Pointer · Scissors · Fade · Loop · Stretch · Copy.
- **Drag-select stays on the Pointer.** In the Tracks area a Pointer drag on empty space draws the selection box (every region it touches, across tracks); in the piano roll a Pointer drag on empty grid lassoes notes. Neither path changed.
- The Tracks area's ⌘-click alternate now starts on **Pencil** (it was Marquee), the same as the piano roll; after you pick a tool in the pie, that tool is the ⌘ alternate as before.
- The audio editor's own **Select** key in its tool row is kept. It is that editor's Select mode (the time range and the Selection / Cut / Copy / Paste row), not a pie tool, and the audio editor's Pointer is Trim, so it has no other way to select a range.
- Self-tests (`Tests/SelfTest.swift`, R TOOLS) updated: each window's pie has no Marquee, picking it does nothing and leaves the pie open, the ⌘ alternate starts on Pencil. The app was not compiled here (no Xcode / Swift toolchain). Manual check on the iPad: hold ⌘ (or two-finger touch-and-hold) over the Tracks area, piano roll and audio editor and see no dashed-square slice; drag on empty lane space with the Pointer and the selection box still picks regions.

## Mixer scrolls one way at a time; piano roll two-finger scroll rebuilt; dragged notes retrigger (2026-11-04)

- **Mixer: no diagonal scrolling.** A drag in the mixer now moves the strips up / down **or** left / right. Whichever way the finger (or trackpad) starts moving is the only way the mixer moves until you lift and the scroll's coast stops. A new drag picks its axis again. `UI/AxisLockedScroll.swift` adds `.scrollLockedToOneAxis()`: it turns on UIKit's directional lock and also holds the other axis where the drag found it, because UIKit's lock alone still lets a drag that starts diagonally go diagonal. Nothing is drawn and it takes no touches (a zero-size probe inside the scroll content). Faders, knobs and the master's own up / down scroll are unchanged.
- **Piano roll: two-finger scroll rebuilt.** The earlier version only listened through a custom touch tracker, so if iPadOS never handed it the fingers the roll didn't scroll at all. Two fingers are now also read by a real two-finger pan recognizer, the same kind the Tracks area uses, plus the pinch. All three feed one decision, so a finger move still scrolls only once and a touch is still a scroll **or** a zoom, never both. Scrolling is now locked to one axis like the mixer: up / down through the pitches, or sideways through time, never diagonal (before, a diagonal drag moved both ways). The trackpad scroll locks the same way. The first finger's edit is still taken back when the second lands, and the keyboard still scrolls with the grid.
- **Dragged notes retrigger, like Logic.** Drag a selected note, several notes or a chord up or down in the piano roll and each time it reaches a new pitch the old pitch stops and the moved notes play again at the new pitches, each at its own velocity, and they hold until you lift (or until the next pitch). A sideways drag on the same pitch doesn't retrigger. ⌥-drag copies retrigger the same way. A two-finger take-back, a cancelled touch or closing the editor stops every note, so nothing hangs. A pitch two notes land on plays once, and at most 16 notes sound at a time (`NoteAudition`). The arrow-key transpose now plays every transposed note (a chord as a chord) instead of only the first one.
- Self-tests (`Tests/SelfTest.swift`): R MIXER SCROLL (axis decided from the travel, a tie is up / down, the other axis held, nothing moves before it is decided), R ROLL TWO-FINGER updated (diagonal drags lock to their main axis, no free axis left), R ROLL RETRIGGER (old pitch off, new chord on in order, velocities clamped, duplicates and out-of-range pitches dropped, released on stop, 16-note cap). The app was not compiled here (no Xcode / Swift toolchain). Manual check on the iPad: open the mixer with more tracks than fit and the dock short, drag diagonally and see only one axis move; in the piano roll, two fingers up / down scroll the pitches with no sideways drift; select a C major chord, drag it up and hear C#, D, D# … each played as you pass it, silence when you lift.

## 500-series pass 2: hardware behaviour, real lamps, key / knob / switch motion (2026-11-04)

- Every module's DSP was read against the unit it is modelled on (the list is in "Effects audit" below). These were wrong or missing and are fixed:
  - **NOTE, SHIFT, TUNE, VOXFORM clicked** about 25 times a second. The shared grain pitch shifter crossfaded its two read heads the wrong way round, so each head jumped while it was at full volume. Each head is now silent where it jumps (measured on a sine: largest sample jump 0.006, was 0.58).
  - **TUNE never corrected pitch** at the engine's usual block size. Its 256-sample hop counter was reset every block, so with 128-frame blocks it never reached a hop. The counter now runs across blocks. SPEED 0 is now true hard tune (instant snap); before, it still glided.
  - **BRICK** (look-ahead brickwall): the gain now ramps down across the look-ahead window (a running minimum, then a moving average of the same length), so it is already down when the peak arrives and never steps. Output never passes the ceiling, and nothing under the ceiling is touched.
  - **PRESS** (dbx 160 style): true-RMS detector and a wide over-easy knee (10 dB). It now reacts to loudness, not peaks: a square wave is held harder than a sine of the same peak.
  - **GLUE** (console bus compressor): AUTO is now program-dependent release, about 0.1 s after a transient and stretching toward 1.2 s while the mix is held down. Before, AUTO pinned release to 2.5 s or more. RATIO (1.5 / 2 / 4 / 10), ATTACK (0.1 / 0.3 / 1 / 3 / 10 / 30 ms) and RELEASE (0.1 / 0.3 / 0.6 / 1.2 / 3 s) now click between those positions like the hardware's rotary switches.
  - **SWEEP** (phaser): first-order all-pass stages like the classic phasers, so 4 / 8 / 12 stages give 2 / 4 / 6 notches. Before, 2nd-order sections doubled the notches.
  - **SILENCE and DESK's gate**: hysteresis (they open at THRESH and close 4 dB under it), and DESK's gate holds 20 ms, so a note hovering at the threshold no longer makes them chatter.
  - **ENSEMBLE**: the delayed voices are band-limited the way a bucket-brigade chip limits them (about 9 kHz), so the wet is darker than the dry, as on the classic ensembles.
  - Checked and left as they were, because they already behave like their hardware: DESK EQ and compressor, FAST, GLOW (done in this thread earlier), SCULPT, HERITAGE, SIBIL, SPACE, PLATE, SPRING, ECHO, TAPE ECHO, MOTION, FLANGE, PULSE FX, FOLLOW, VOWEL, CRUSH, OVER, EDGE, HEAT, AMP ROOM, FIELD, SPLIT, TRANSIENT, BANDPRESS, MASTER, REEL, IR ROOM, TEST, TUNER, SCOPE, RESTORE, TRIM. The MIDI FX (ARP, CHORD, CONTROL, GROOVE, KEYMAP, REPEAT, VELOCITY) aren't emulations of audio hardware.
- **Lamps and lit keys** (`UI/FaceLights.swift`, `FaceGlow`): every lit key, LED and lamp on every face now lights the way a real one does. Each has a near-white hot core, a lens glowing in its own colour, light spilling onto the panel round it, and a small lens reflection. Lamps warm up in about 60 ms and glow down over about 260 ms, the way a filament does. The colour is read from the art: GLOW's IN glows amber, TUNE's SONG KEY blue, TUNER's MUTE red, SILENCE's GATE green, and DESK's GATE and COMP LEDs in their own colours. Keys printed unlit glow incandescent amber. A key that is printed lit goes properly dark when switched off: the lens and the printed glow round it both dim. The playing PULSE FX step throws light too.
- **Key motion:** every key on every face travels in while it's held. The printed cap is pushed in inside its bezel and springs back on release. Lifting your finger on the key switches it; sliding off cancels, like a real key.
- **Knob motion:** stepped knobs (every selector, synced note values, GLUE's detents) click into each position with a small overshoot and settle. Smooth knobs follow the finger exactly, and glide with weight when something else moves them: double-tap to default, a preset, undo or automation. Before, they jumped. Faders (DESK LEVEL) glide the same way. GLOW's MODE lever snaps over centre with a spring.
- Faces: no art was changed. The light, key travel and knob caps are drawn from each face's own pixels. On overlays: the lamp light spills a little past each key's edge, as real light does. It is drawn over the panel, takes no touches and covers no control. That is the only thing drawn outside a control's own outline.
- Self-test `Tests/Module500SelfTest.swift` (R 500 …): NOTE +5 st on a sine is click-free; TUNE pulls 450 Hz to 440 in 128-frame blocks; BRICK never passes the ceiling and leaves quiet audio alone; PRESS squeezes a square harder than a sine; SILENCE stays open 2 dB under THRESH and closes well under; GLUE AUTO releases slower after a long hold; GLUE RATIO detents; lamp colours from the art (GLOW IN amber, TUNE SONG KEY blue, TUNER MUTE red).
- Manual check on the iPad: hold a key and watch it go in, then release it and watch it light up and glow down; double-tap a knob and watch it glide home; turn GLUE's RATIO and feel it click 1.5 / 2 / 4 / 10; put NOTE on a vocal at +5 and listen for the old buzz (gone); put TUNE on a vocal at SPEED 0 for hard tune. Not compiled here (no Xcode).

## Fader window: moving waveform and clip light (2026-11-04)

- **Moving waveform.** A box in the Fader window, above the fader, draws the selected clip around the playhead. The playhead is the fixed line in the middle of the box and the clip scrolls right to left under it while the song plays (8 beats across: 4 behind, 4 ahead). It also follows the playhead when you move it while stopped. Audio clips show their waveform, trimmed, looped and gained exactly like the region in the Tracks area; MIDI clips show their notes. With no clip selected, it shows every clip on the selected track, so it still moves with the song. The clip's name sits under the box ("NO CLIP" on a bus, the master or an empty track). Muted clips draw dimmed. (`UI/FaderDockScope.swift`, `DockScopeView`.)
- **Peak indicator / clip light**, centred over the fader: shows the highest peak since it was last cleared, in dBFS ("-∞" when nothing has played, "+1.4" over 0). It turns red when the channel clips and stays red until you tap it; the tap clears the held peak and the clip mark on that channel's other meters too. It follows the Pre / Post meter setting. (`DockPeakLight`; the held peak is `ChannelMeter.peakHoldDecibels`, cleared by `resetClip`.)
- **No overlays.** Both are their own boxes stacked in the Fader column (waveform, clip light, then the fader), centred on the fader's track; nothing is laid over the fader, the cap or the meter. The playhead line and the box border are drawn inside the waveform's own canvas. The fader gets shorter by the height of the two boxes (about 75 pt).
- Self-tests (R FADER SCOPE, R FADER PEAK): a selected clip is the one drawn, else every clip on the selected track, a bus draws nothing; trimmed and looped clips map to the right part of the waveform and nothing draws outside the region; the held peak keeps the loudest peak and does not fall back, a clip lights the light and reads with "+", and a tap clears both. The app was not compiled here (no Swift toolchain in this environment). Manual check: open the Fader window (V), select an audio clip, press Space: the waveform scrolls under the centre line. Push a track's fader until it clips: the light goes red with the peak; tap it to clear.

## The Step Sequencer is DAWBREAKER's own: its steps are notes in the clip (2026-11-04)

- **Why it never worked:** the STEP SEQUENCER tab showed BreakBoss's own sequencer, which keeps its pattern inside BreakBoss and plays it there. Nothing it drew was a note in a DAWBREAKER region, so the piano roll, recording and the song never saw it. On top of that BreakBoss starts in LOOP mode with FOLLOW DAW on, so clip notes 36–47 launched its loops instead of playing its pads.
- **New Step Sequencer** (`Editors/StepSequencerView.swift`, rules in `Model/StepSequencer.swift`, session edits in `Model/StepSequencerSession.swift`), built from BreakBoss's sequencer: channel rack on the left (row name: tap to hear it and pick it; ◀ ▶ shift the row round the pattern; dice for new steps; trash to clear), the step grid (16 steps a bar at 1/16), and the lane under it for the picked row: **VELOCITY**, **REPEAT** (1–4 hits in a step, BreakBoss's note repeat), **LENGTH** (808 ties), **PITCH** (808 row, ±12) and **OFFSET** (push / pull). Header: DRAW / ERASE, STEP (1/8, 1/8T, 1/16, 1/16T, 1/32), BARS 1 / 2 / 4 / 8, ROWS, PATTERNS, a **SWING** virtual knob (BreakBoss's 50–72 %, moves every odd step's notes; off on triplet steps), a **VEL** virtual knob for new steps, LANE. Drag across the grid to paint or erase steps. The playing step lights while the song plays.
- **Every lit step is a note in the track's MIDI region.** There is no second copy anywhere: a step written here shows in the piano roll at once, a note drawn or moved in the piano roll lights its step, both edit the same region (the selected one, else the one under the playhead), every edit is one undo step, and the transport plays and records them like any region. A step sitting off the grid (drawn in the piano roll) lights its nearest step; a pitch no row owns gets its own row under the set, so nothing in the clip is hidden.
- **Any instrument:** ROWS picks BREAKBOSS PADS (its channel rack, 808 first; pads on notes 36–47, the 808 on 48–84 with 60 = the kit's tuning, the same map BreakBoss's MIDI export uses), GM DRUMS (AUv3 kits, Quick Sampler kits), KEY NOTES (two octaves of the project key) or CHROMATIC. It starts on BreakBoss pads with BreakBoss, key notes with MS26, GM drums otherwise.
- **Where it is:** the Editor pane (E) now has PIANO ROLL / STEP SEQUENCER tabs on **every** MIDI track (before: only BreakBoss tracks). Create Pattern Region opens it on any instrument. It is also its own plug-in: **STEP SEQUENCER** in the MIDI FX list (green slot, in front of any instrument; its window is the step grid; on the audio thread it passes the clip's MIDI to the instrument unchanged) and in the + › Instrument list (loads that MIDI FX, plus BreakBoss when the slot is empty). Loading it opens the sequencer.
- **BreakBoss into the song:** on a BreakBoss track a bar under the header has **BREAKBOSS PATTERN → CLIP** (the pattern on BreakBoss's screen, with its swing, written into the clip as notes: hits with their note offset and track push / pull, rolls as repeats, 808 notes pitched and held) and **BB PATTERN ON / OFF**. **PATTERNS** writes any of BreakBoss's presets (every genre) into the clip; the row dice use BreakBoss's channel randomizer in that genre. The first step written on a BreakBoss track puts BreakBoss in PADS mode with FOLLOW DAW off (the control bar says so) so the clip plays its pads and its own sequencer doesn't play on top; BB PATTERN ON turns its own pattern back on. BreakBoss's CHANCE and HUMANIZE have no MIDI form, so imported notes always play, as written.
- New `Region.stepSwing` (the SWING knob's position; older projects open with 0). MIDI FX names now come from the MIDI FX catalog (a slot used to fall back to its type ID).
- **No overlays:** header (one row, or two when the pane is narrow), BreakBoss bar, rack | grid, lane, all side by side or stacked; the grid and rack are clipped with `.contentShape(Rectangle())`. The playing step's highlight is drawn in the grid's own background and takes no touches. BreakBoss's own face and its Face 2 sequencer are untouched (no `Stock/BreakBoss/` edits; the three BreakBoss patches in project files were already in this copy).
- Self-tests (R STEP SEQ, `Tests/StepSequencerSelfTest.swift`): steps are notes on the beats, a lit step taps off, an off-grid piano-roll note lights its step, REPEAT, SWING (and its one-step undo), row shift wraps, playhead step follows the loop, BreakBoss rows and pattern → notes (808 pitch and length, a roll as one step), GM mapping, a step is in the region the piano roll edits and plays on every loop pass, a piano-roll note lights its step, undo, BARS, PATTERNS, the MIDI FX in the list, opening on load, passing MIDI unchanged, and the instrument-list pick. The grid rules and the BreakBoss conversion were compiled and run here with Swift 6.0.3 on Linux (all pass); the app itself was not compiled here (no Xcode). Manual check: put BreakBoss on a track, E › STEP SEQUENCER, tap kick steps 1, 5, 9, 13 and play: you hear the kick; switch to PIANO ROLL: four C1 notes; drag one note in the roll, back to STEP SEQUENCER: its step moved. Record-arm and record over it: the pattern plays while you record.

## Return goes to the cycle start, Space plays / pauses, from every window (2026-11-04)

- **Return / Enter** (and keypad Enter, and the on-screen to-start keys): Cycle on puts the playhead on the cycle's first beat, wherever the cycle sits; Cycle off puts it on the song start. If the song is playing it keeps playing from there (`Session.returnToStart`, `Session.returnTarget`). Loading or deleting a project still rewinds to the song start.
- **Space** still plays / pauses (`Session.togglePlay`).
- **Every window:** both keys already reach the transport three ways (UIKit key command, the raw press and the GameController keyboard, which sees every key on any screen: arrangement, piano roll, audio editor, mixer, plug-in windows, sheets and full-screen covers); one press fires once. Only a text field being typed in keeps Space and Return for itself. The Projects page still uses them for its tape deck.
- **BreakBoss no longer grabs Space inside DAWBREAKER.** Its sequencer view made itself focusable and played its own pattern on Space even as a plug-in, so Space in an open BreakBoss window played BreakBoss as well as the song. As a plug-in it now leaves Space to the DAW (standalone BreakBoss unchanged). This is a hand edit in `Stock/BreakBoss/BBSequencerView.swift`; the same change is in project files `patches/breakboss-daw-owns-space.patch` for the BreakBoss repo before any re-port.
- Self-tests (R KEYS) updated: Return with Cycle on goes to the cycle start (cycle at beat 32 → 32; an engine at beat 12 with a cycle from beat 8 lands on beat 8), Cycle off goes to 0, an empty cycle goes to 0. The app was not compiled here (no Swift toolchain in this environment); manual check: open the piano roll, a plug-in window and the mixer in turn, set a cycle at bar 9, press Return in each, and the playhead jumps to bar 9; turn Cycle off and Return jumps to bar 1.

## Piano roll Scissors: every cut is a new note that plays (2026-11-04)

- Cutting a note with Scissors makes separate notes, so one note cut once plays twice, and each further cut adds another note that plays.
- **What was checked:** Scissors already cut the touched note into two notes, each with the note's pitch and velocity, on the snap. But a cut could make the second piece silent. The first piece's end (start + length) can land a tiny fraction past the cut in floating point. Its note-off then came just after the next piece's note-on and switched the new piece off. That depended on where you cut. **Fixed:** the MIDI player puts every note-on and note-off on a fine grid (a billionth of a beat), so a piece's note-off and the next piece's note-on fall on the same beat and the note-off always goes first (`Engine/MidiTrackPlayer.swift`). Every piece now retriggers.
- **Several notes at once:** clicking a selected note with Scissors now cuts every selected note that crosses that beat, in one undo step (`Session.splitNotes`). Clicking an unselected note cuts only that note, as before.
- Self-tests (R TOOLS): one note cut twice leaves three notes with the same pitch and velocity, the player plays three note-ons and never has two sounding at once, a cut on three selected notes cuts the two it crosses and leaves the third, and one Undo puts them back. The app was not compiled here (no Xcode). Manual check: cut a long note twice and play it; you should hear three hits.

## The tool picked in the pie becomes the pointer (2026-11-04)

- Hold ⌘ (or touch and hold with two fingers) over the Tracks area, the piano roll or the audio editor and pick a tool in the pie: that tool now becomes the pointer and stays on until you pick Pointer again. Before, a ⌘ pick only worked while ⌘ stayed held.
- **The pointer shows the tool.** Over the window, the trackpad / mouse pointer takes the tool's shape: a crosshair for Marquee, a pencil, scissors, a stacked chord for the piano roll's Stamp Chord tool, a fade ramp, and in the audio editor a loop arrow, a stretch arrow and a plus for Copy. The Pointer tool keeps the normal system pointer, and so does the pie itself while it is open. This is done with one iPadOS pointer interaction on the app's window (`UI/ToolCursor.swift`). It is not a view drawn over the screen, so there is no overlay and nothing that takes touches.
- **Every tool works where you click.** In the Tracks area, Scissors cuts MIDI and audio regions where you click (hold and slide to place the cut), Pencil draws a region, Marquee selects a time range and Fade drags fades. In the piano roll, Scissors cuts the note you click, Pencil draws notes and Marquee selects a range. In the audio editor, Pointer is Trim, Marquee is Select mode, Scissors is Split, and Loop, Stretch and Copy are its own tools.
- **New in the audio editor:** a ⌘ / two-finger tool pie (it had none), and a **Fade** tool (also in its tool row). Drag in a region's left half to set its fade-in, the right half for its fade-out, on the editor's snap, with one undo step per drag.
- **⌘ held** flips to the alternate tool for one click, like Logic's ⌘-click tool: the last tool you picked while the Pointer is on, or the Pointer while another tool is on. The pointer's shape follows.
- Picking a Tracks toolbar mode (Loop, Split, Text) hands the pointer back to Pointer, and a pie pick sets the toolbar back to Trim, so the two never fight over what a click does. The piano roll's tool keys in its header do the same as the pie.
- Self-tests (R TOOLS) updated: a pie pick sets only that window's pointer and stays after ⌘ is let go, ⌘ flips to the alternate, the audio editor's pie maps to Trim / Select / Split / Fade, every pointer shape is wound one way so it fills as one shape, and the Tracks toolbar hands the pointer back. The app was not compiled here (no Xcode), and the pointer shapes need a look on an iPad with a trackpad.

## Piano roll: Stamp Chord tool with a chord dropdown (2026-11-04)

- The piano roll toolbar gets a chord stamp button, with the chord picked from a drop-down of every chord type CPTP has. CPTP's chord stamps were left out when the CPTP port was removed (see "Not carried over from CPTP" below); they are back, rebuilt on DAWBREAKER's own roll.
- **STAMP** tool (♫ glyph) in the piano roll toolbar, after Pointer / Marquee / Pencil / Scissors, with the **chord dropdown** right beside it showing the chord picked (for example "Major ▾"). Tap the glyph to make Stamp the touch / click tool, or pick a chord in the dropdown, which also turns the tool on.
- **The dropdown holds every chord in CPTP's stamp menu**, in CPTP's groups and order (`Model/ChordStamps.swift`, copied from CPTP's `RollStampMenu.swift`): Major & Minor (4), Sevenths (6), Extended (7), Altered & Symmetric (5), Suspended (4), Added Tones (5), Intervals & Octaves (10). That is 41 chords. **From the Key** has CPTP's key chords too: Triad, 7th, 9th and Sus, stacked in thirds through the project's scale from the degree you tap. It also has CPTP's **Voicing** (Close, Open, Drop 2, Spread).
- **Placing:** with Stamp on, touch the grid and the chord shows as outlines under the finger. Slide to move it, and lift to place it. With a trackpad the outline follows the pointer and a click places it. The chord's root sits on the row you tap and every note starts on the snap (Snap menu). The notes are one snap long but never shorter than a beat, like CPTP. They use the roll's VEL. Scale Lock moves the root into the key, as CPTP did. Notes above 127 are left out. Each stamp is one undo step, the new notes come out selected, and you hear the chord. Stamp places a chord on top of existing notes too; switch back to Pointer to move them. Outside the region nothing is placed. A second finger (scroll / zoom) cancels the stamp, like the other tools.
- **Tool pie:** Stamp is a slice in the piano roll's ⌘ pie and in the two-finger touch-and-hold pie, so it can be the ⌘ tool as well. The Tracks area's pie is unchanged.
- **No overlays:** the dropdown sits in the toolbar row next to the tools; the stamp outline is drawn in the grid's own canvas and takes no touches.
- Self-tests (R STAMP): there are 41 chords in 7 groups, a fixed chord sits on the tapped row, From the Key gives Dm on D and G7 on G in C major, Open and Drop 2 voice like CPTP, Scale Lock moves the root into the key, notes past 127 are dropped, stamped notes start together and are at least a beat long, and picking a chord turns the Stamp tool on. The R TOOLS pie test now expects Stamp in the piano roll's pie. The app was not compiled here (no Xcode). Manual check: on the iPad, pick Minor 7th in the dropdown, tap the roll on D3 at bar 2, and check D F A C appear on the snap and that Undo removes them in one step.

## Pinch zoom in the piano roll and audio editor works like the arrangement (2026-11-04)

- The two-finger squeeze / spread zoom in the Tracks area is now in the piano roll and the audio editor too, zooming the notes and clips, with the snap to grid changing with the zoom the same way the arrangement does.
- **Zooms around your fingers:** in both editors a pinch now keeps the beat (and, zooming the rows, the pitch) under your fingers where it is, like the Tracks area. Before, the piano roll zoomed from its left edge and the audio editor from the middle, so what you pinched slid away.
- **Trackpad / touchpad pinch:** goes through the same SwiftUI path the Tracks area uses (iPadOS gives trackpad pinches to it) and zooms around the pointer; ⇧-pinch zooms the rows (piano roll) or the waveform height (audio editor). ⌘/⌥-scroll zooms around the pointer too. A pinch that reaches both the UIKit and the SwiftUI recognizers zooms once (`PinchOwner`).
- **Snap follows the zoom:** with Line (the audio editor's default, and the piano roll's Main → the arrangement's Line), the Snap readout walks Bar → 1/2 → 1/4 → 1/8 → 1/16 → 1/32 → 1/64 → 1/128 as you spread, and back as you pinch, and moves, trims, splits, new notes and Quantize land on it. The piano roll now zooms out as far as the Tracks area (2 pt per beat), so Line reaches Bar there as well. The audio editor's grid and snap readout now use the song's bar length (they assumed 4/4). Bar numbers in both rulers step 1, 2, 4, 8… as you zoom out, like the arrangement's.
- **A pinch on a clip never edits it:** in the audio editor, if the first finger started moving, trimming or looping a clip (or drawing a range) before the second finger landed, that is taken back with no undo step and the selection is put back. The piano roll already did this.
- Two-finger scrolling is unchanged in both editors (the roll's up / down through the pitches, sideways through time).
- Files: `Editors/PianoRollView.swift` (`RollGestures` passes the anchor; `PinchOwner`), `Editors/AudioEditorView.swift`, `Model/AudioEditing.swift`, `Model/Snap.swift` (`ZoomAnchor`), `Model/Session.swift` (`cancelLiveEdit`).
- Self-test (R EDITOR PINCH): zoom keeps the beat under the fingers, never scrolls before bar 1, the audio editor's Line snap walks Bar … 1/128 with zoom, uses the song's bar length, a fixed snap ignores zoom, the piano roll's zoom range reaches Bar and the finest line, one pinch never zooms twice. Manual check: open the piano roll, Snap on Main (arrangement on Line), spread two fingers over a note and watch it stay under your fingers while the Snap readout goes Bar → 1/2 → … → 1/128; draw and move a note at each step. Repeat in the audio editor (E on an audio track) over a clip, and with a trackpad pinch around the pointer. Not compiled here (no Xcode).

## PROJECTS: swipe a tape to delete it (2026-11-04)

- **Swipe left on a tape** in the PROJECTS list and a red **DELETE** key comes in from the right edge, beside the card. Let go past halfway and it stays open; tap DELETE to delete. Swipe all the way (about 220 pt) and the confirmation opens straight away. Tapping any card, or swiping it back, closes the key. A mostly vertical drag still scrolls the list. Only one tape shows its key at a time. The ⋯ menu's Delete… still works as before.
- **Always asks first:** "Delete <name>?" with Delete / Cancel. It says what goes (the project file, its autosave and its cached tape) and that it can't be undone. Audio takes stay in the Audio folder, because duplicated projects can share them.
- **What is removed** (`Session.deleteProject`, `ProjectStore.deleteProject`, `TapeDeck.forget`): the `.dawbreaker` file, its autosave (so the recovery prompt never brings it back), and every cached deck tape of that project in Caches/Tapes, under any fingerprint. A deck switch or dub that was waiting to go to that project is dropped.
- **Deleting the tape on the deck** (the open project): the deck stops and ejects it (NO TAPE), the pending autosave is cancelled, the files go, then the newest other project opens and is threaded onto the deck. The dialog names the project that will open. If it was the last project, a new empty Untitled project is made, saved and put on the deck. If that tape is still rendering, the delete waits for the render to finish (the deck says DELETING AFTER THE TAPE IS THREADED) and then happens.
- **No overlays:** the card and its DELETE key sit side by side in a row as wide as the card. The swipe moves the pair by layout (negative leading padding), not by an offset, and the row is clipped with `.contentShape(Rectangle())`, so the hidden key takes no touches and the ⋯ menu still opens where it is drawn. The confirmation is the system dialog, as before.
- Self-tests (R TAPE): deleting a closed project removes its file and cached tape and leaves the open project open; deleting the open project removes its file, autosave and tape, ejects the deck and opens the newest other project; deleting the last project leaves one new Untitled project. The app was not compiled here (no Xcode). Manual check: on the iPad, swipe a tape left, check the key sits beside the card, cancel, then swipe again and delete the tape that is on the deck.

## Quick Sampler: undo and automation (2026-11-04)

- Project rule: nothing is left as "not built", so the two gaps from the Quick Sampler entry below are now built.
- **Undo / redo:** every edit on Quick Sampler's face goes into the project as the instrument's state, so Undo / Redo cover it. One knob turn or one marker drag (start, end, fades, loop, a slice) is one undo step. Switching modes, menus, keys, Re-slice, loading / removing / recording a sample and Detect Tempo are one step each. Undoing past the first edit of a Quick Sampler added empty (+ › Instrument) puts it back to empty. A tempo found by detection after a save stays when an undo brings back the same file.
- **Automation:** Quick Sampler's knobs now appear in the track's automation lanes as "QUICK SAMPLER · CUTOFF" and so on. The 34 knobs covered are sample start / end, root tune, loop crossfade, coarse, fine, glide, pitch envelope depth / time, the Filter switch, cutoff, resonance, drive, filter key tracking, filter envelope depth and its ADSR, volume, pan, velocity, the amp ADSR, both LFOs' rate and amount, and the four Mod Matrix amounts. READ plays the lanes. In LATCH, turning a knob while the song plays writes the lane, like the other plug-ins. The lane's value replaces the knob's on the audio thread (no locks or allocation). Removing or switching off the lane gives the knob back. Parameter IDs are saved in projects as `qs.<name>`.
- Built for every stock instrument, not only Quick Sampler: an instrument slot's stock plug-in can now keep its state in the project (`StockProjectState`) and take automation (`StockAutomatedInstrument`, plus the `StockAutomation` table on its descriptor). The engine, the automation lanes (range, name, flat line) and the control-bar readout all read instrument slots now. MS26 and BreakBoss still save their state as before; they don't publish an automation table yet.
- Self-tests (R QUICK SAMPLER): a face edit reaches the project, Undo puts the face back and Redo returns it, a two-step knob turn undoes in one step, Cutoff is offered as a lane with Cutoff's range and name, and a Volume lane at -60 dB turns the sampler down, with the level coming back when the lane goes. The voice engine's automation was also compiled and run here on Linux. The app itself was not compiled here (no Xcode).

## Library drag and drop by zone, and the stock Quick Sampler (2026-11-04)

- Three drop zones: the Library / Inspector (left), the track headers (middle), the arrangement (right). What a Library drag does now depends on where it lands.
- **Sound → track headers:** a box opens where the finger let go with three choices (`Model/HeaderDrop.swift`, `UI/SampleDropChoiceView.swift`):
  - **Sample to Keyboard:** a new green track named after the sound, with **QUICK SAMPLER** in its Instrument slot and the sound mapped from **C1** (the key labelled C1 on the Play Surface plays it at its own pitch, other keys transpose it). The sound is copied into the project's Audio folder, so it reopens with the project.
  - **Add to BreakBoss:** BreakBoss's 12 pads appear (pads 7–12 over 1–6, as on its face) with the pad the name suggests already lit (kick → KICK, 808 → 808, open hat → OPEN HAT, hat, snare, clap, rim, tom, cymbal, perc; otherwise the first empty pad). Tap a pad and the sound loads there, through BreakBoss's own Import (the same as loading a sound on the pad yourself). It goes to the BreakBoss on the track under the finger, else the selected track's, else the first one in the song; with none, a new BREAKBOSS track is made. BreakBoss's ported code was not changed.
  - **Cancel** (or tapping outside the box): nothing happens.
- **Instrument → track headers:** a new track with that instrument, AUv3 or stock (the same as + › instrument). An effect dropped on a header goes onto that track; a folder makes a new audio track.
- **Sound → arrangement:** unchanged in behaviour and now self-tested: on empty space (or a MIDI lane) it makes a new audio track with the clip starting at the snapped beat under the finger; dropped on an audio track's lane it goes on that track at that beat, like Logic.
- **Quick Sampler** (new stock instrument; `Engine/QuickSamplerDSP.swift`, `Stock/QuickSamplerStock.swift`, `UI/QuickSamplerFace.swift`). Laid out like Logic's Quick Sampler, in the app's flat palette:
  - **Modes:** Classic (plays while held, released by the amp envelope, loops if Loop is on), One Shot (every note plays start → end, note-off ignored), Slice (cut at transients with a Sensitivity knob, at beats with a Division, or into an equal number of slices; slice 1 on the Start Key, C1, then one key each; Gate on makes slices stop at note-off), Recorder (Record / Stop, Arm to wait for the input to cross the Threshold, input meter; the take loads as the sample and the mode goes to Classic).
  - **Waveform:** drag S / E for start and end, the squares at the top for fade in / out, the loop band (Loop on) for loop start / end; Snap: Zero Crossing keeps markers on zero crossings. In Slice mode double-tap adds a slice, touch-and-hold on a slice removes it. The playhead shows where the newest voice is. Drop a sound from the Library on the waveform to replace the sample, or use the sample menu: Load Sample…, Detect Root Key, Detect Tempo, Map to C1, Remove Sample.
  - **Under the waveform:** Root Key (−/+) and its Tune, Playback Forward / Reverse, Loop (No Loop / Forward / Alternate) and Crossfade, Follow Tempo with the sample's tempo on a Sample BPM knob (read from the name, e.g. "88 EBK…" or "(125BPM)", else detected; a knob, not −/+ tempo keys) and Speed (¼× … 4×). Follow Tempo plays a time-stretched copy (pitch kept) made again whenever the song's tempo changes.
  - **LFO 1 / LFO 2:** on, rate in Hz or synced (4 bars … 1/32, dotted, triplets), fade in, phase, waveform (sine, triangle, saw up / down, square, sample & hold, noise), Poly / Mono, Key Trigger, amount, via (mod wheel, velocity, aftertouch), target (pitch, cutoff, resonance, volume, pan, drive). **Mod Matrix:** four slots of source / via / target / amount (sources include both LFOs, filter and amp envelopes, velocity, mod wheel, aftertouch, pitch bend, key position, random; Sample Start as a target).
  - **Pitch:** coarse, fine, glide, pitch envelope depth and time, bend range, Key Tracking. **Filter:** on, LP 12 dB Lush / LP 24 / HP 12 / HP 24 / BP 12 / Notch, cutoff, resonance, drive, key tracking, envelope depth, ADSR. **Amp:** volume, pan, velocity, voices (1 = mono … 32), ADSR. Sustain pedal, pitch bend, mod wheel and aftertouch are read from MIDI.
  - Every knob is a virtual knob (`VirtualKnob` + `KnobTurn`). Its state (the patch) is saved with the project as the instrument's state.
- Recorder mode uses a new input tap on the engine (`AudioEngine.samplerTap`), copied only while recording (one try-lock and a copy on the input thread, the same as the live analyzer's tap).
- **Intentional overlays:** the drop-choice box is a popover (it closes on tap outside); in the Quick Sampler window the playhead line, the marker labels and the status line are drawn inside the waveform and take no touches. Nothing else sits over anything.
- Undo and automation for Quick Sampler: see the entry above.
- Self-tests (`Tests/QuickSamplerSelfTest.swift`, R QUICK SAMPLER / R DROP): C1 plays the sample at its own pitch and C2 an octave up, Classic stops after note-off, One Shot plays through, forward and reversed alternate loops keep sounding, a 100 Hz LP 24 cuts a 220 Hz tone, transient slicing finds four hits and C#1 plays slice 2, Equal cuts the set count, the patch round-trips and older saves open, tempo from names, pads from names, a sound on the headers asks the three-way choice, Sample to Keyboard makes a Quick Sampler track holding a copy mapped from C1, an AUv3 instrument on the headers makes a new track, and a sound on empty arrangement makes a new audio track at the drop beat. The voice engine was also compiled and run here on Linux with stand-ins for the app types; the app itself was not compiled here (no Xcode). Manual checks are in Settings › SELF-TEST.

## GLOW: the COMP / LIMIT switch moves and works like an LA-2A (2026-11-04)

- **Why it was dead:** MODE was wired as a lit-key hotspot (a value-1 button), not a switch. A tap could only ever set LIMIT, never back to COMP, and all it drew was an amber shade over the printed lever. The lever art never moved.
- **The switch now moves** (`FaceToggle` / `FaceToggleView` in `UI/ApprovedFaces.swift`): the printed nut, bat and ball are cut out of GLOW's own art in a circle and swung about the nut, the same way the knob caps turn. LIMIT is the lever as printed (leaning toward LIMIT); COMP swings it 50° to lean toward COMP. Tap flips it; a sideways push picks that side. The edge of the cut-out is feathered so it blends into the panel. The GLOW face art is unchanged (no new or edited image), and no other 500-series face was touched. No overlays added: the turned circle sits on top of exactly the printed circle it came from, and its touch area is that circle (64 pt on the 307 pt face).
- **The DSP is now LA-2A style** (`GlowModule` in `Catalog/Modules/ApprovedModules.swift`):
  - Feedback detector: the cell hears its own output, as an LA-2A's T4 does, which gives the soft, program-dependent feel.
  - **COMP:** about 3:1 (measured 3.2:1) with a wide 10 dB soft knee. **LIMIT:** 12:1 slope with a tight 3 dB knee (measured well over 10:1 on a sine), so it holds the level lower and flatter at the same PEAK REDUCTION.
  - Optical timing: ~10 ms attack; release in two stages, about half let go in ~60 ms and the rest over 0.5 to 5 s. The slow stage gets slower the longer and harder the cell has been working, and recovers while it rests (the opto "memory").
  - PEAK REDUCTION, GAIN (10 = unity), MIX and IN work as before; switching MODE while playing glides through the cell, so it doesn't click.
- Self-test `Tests/GlowSelfTest.swift` (R GLOW): COMP ratio about 3:1, LIMIT 10:1 or more and lower than COMP, nothing happens under threshold, ~10 ms attack, half the release in 60 ms with the rest taking seconds, slower release after a long hold, and MODE being a two-angle toggle (not a lit key) on the face.
- Manual check on the iPad: load GLOW on a vocal, tap MODE: the lever swings to LIMIT, the needle digs deeper and the level flattens; tap again and it swings back to COMP. Not compiled here (no Xcode).

## Effects audit: every knob, switch and button works like its hardware; PRISM EQ opens (2026-11-04)

Every knob, switch and button on every effect now works and emulates the hardware it is modelled on, and PRISM EQ opens. GLOW's COMP / LIMIT switch was left alone (another thread is giving it LA-2A behaviour).

**Audit.** Every printed control on all 43 500-series faces, Console E and Red Clip was checked against the art and the parameter map: each one is bound to a parameter and each parameter reaches the DSP. What was wrong was behaviour: controls that went dead in some states, meters and lamps reading the wrong thing, and DSP that didn't act like the hardware.

**PRISM EQ is built** (24-band parametric / dynamic EQ, since 2026-11-03) but was easy to miss and could open on "NOT LOADED":
- Adding PRISM EQ now opens its window straight away (Logic opens a new plug-in). Tapping its card in the rack's slot row, or anywhere on its bay, opens it too (also any AUv3 / stock plug-in card).
- Quick Track › + Audio FX › Danger Audio now lists PRISM EQ (it loads into the track's Efx Rack and opens), next to the 500-Series Efx Rack link.
- Opening a plug-in window on a track whose plug-ins were left unloaded (Only Load Plug-ins Needed for Playback, or frozen) loads them first, so the window always has a running instance.
- A plug-in window opened while the Mixer or editor fills the screen brings the layout back, so the window is never hidden behind it.

**Dead controls fixed.**
- ECHO TIME, TAPE ECHO TIME, MOTION RATE: with SYNC lit the knob used to do nothing. Now it picks the note value (1/32 … 1 BAR, dotted and triplets), shown on its tag, like a hardware delay's tap/sync mode. SYNC off gives the free time back.
- FLANGE RATE: SYNC was fixed at one sweep per bar and RATE did nothing. Now RATE picks 4 BARS · 2 BARS · 1 BAR · 1/2 · 1/4 · 1/8 · 1/16 along its travel, shown on its tag.
- SWEEP's rate lamp blinked with signal; it now blinks with the LFO, as a phaser's rate LED does.
- OVER's meter (printed DRIVE) followed the output; it now reads how hard the drive stage is hit.
- PULSE FX froze on one step with the transport stopped (silence if that step was closed). It now keeps gating at the song tempo on its own clock, and the 16 step lamps keep walking.
- Console E's EQ SOLO always auditioned the HF band; touching a band's FREQ or Q now picks the band it auditions, as on the Console E app.

**DSP now closer to the hardware.**
- SPACE: SIZE only darkened the tail. Now it scales every delay in the tank (0.4× to 1.6×), so a bigger room has later, sparser reflections and a longer tail. The DECAY TIME pointer reads the real RT60.
- SCULPT: proportional Q like the classic 4-band 500-series EQs. Bells are broad for small moves and narrow as the boost or cut grows (Q 0.5 at 0 dB, 2.0 at ±15 dB).
- OVER DIODE: works like the green overdrive pedal. Only the mids and highs above about 720 Hz are driven into the diodes and the lows pass clean underneath (the mid hump). TUBE is unchanged.
- BANDPRESS crossovers and FIELD's BASS MONO used to copy one filter's memory into another while turning, which clicked. Each filter now keeps its own memory.
- Shared reverb parts (`Engine/DSPKit.swift`): comb and allpass delays can change length without allocating (`setLength`, `ReverbTank.setSize`).

**What each module is modelled on.** DESK: British console channel strip (E-series). GLUE: British console bus compressor. FAST: FET limiting amplifier (1176-style). GLOW: optical leveller (LA-2A-style). PRESS: VCA compressor (dbx-style). SCULPT: 4-band 500-series EQ (API-style, proportional Q). HERITAGE: passive program EQ (Pultec-style). BANDPRESS: 3-band compressor. BRICK: look-ahead brickwall limiter. TRANSIENT: transient designer. SILENCE: gate / expander. SIBIL: de-esser. MASTER: mastering chain (bus comp, width, air, limiter). SPACE: digital studio reverb (room / hall / plate). PLATE: plate reverb (EMT-style). SPRING: guitar-amp spring tank. IR ROOM: convolution reverb. ECHO: stereo digital delay. TAPE ECHO: tape echo (Space-Echo-style, wow, saturated repeats). ENSEMBLE: chorus / ensemble. MOTION: tremolo / auto-pan. SWEEP: 4/8/12-stage phaser. FLANGE: tape-style flanger. PULSE FX: tempo / trance gate. FOLLOW: envelope filter (Mu-Tron-style). VOWEL: formant filter. CRUSH: bit / sample-rate crusher. OVER: tube or diode overdrive (Tube-Screamer-style for DIODE). EDGE: clipper. HEAT: tape saturation. AMP ROOM: guitar / bass amp and cab. FIELD: stereo imager. SPLIT: mid / side matrix. TUNE: vocal pitch correction. NOTE: pitch shifter. SHIFT: micro-pitch doubler (H3000-style). VOXFORM: formant shifter. REEL: tape machine / vinyl. TRIM, TEST, TUNER, SCOPE, RESTORE: utilities. Console E: British console channel strip with brown / black EQ cards. Red Clip: mastering clipper. PRISM EQ: 24-band digital parametric / dynamic EQ.

- No faces restyled: the 500-series art is untouched (only behaviour: knob roles, lamps, needles). Every knob still turns with the shared virtual knob (`KnobTurn`). No overlays added.
- Self-test (`Tests/EffectHardwareSelfTest.swift`): flange sync note values; ECHO / TAPE ECHO / MOTION knobs carry their SYNC; OVER's meter follows DRIVE (more than 20 dB from 0 to 10); SWEEP's lamp follows the LFO; PULSE FX keeps gating when stopped; SPACE SIZE moves the energy centre more than 1.5×; SCULPT bells narrow with gain; BANDPRESS LOW X moves without a click; Console E solo bands; adding PRISM EQ opens its window with a running instance; opening it loads a deferred track. Manual check on the iPad: add PRISM EQ from the Efx Rack and from Quick Track's Audio FX; light ECHO's SYNC and turn TIME through 1/16 … 1 BAR; stop the transport with PULSE FX on a held note and watch the step lamps. Not compiled here (no Xcode); first build in Codemagic.

## Top-bar display: full position and song time, like Logic (2026-11-04)

- The display still showed "0…" on a build made before the 2026-11-03 fix (commit 8527586) landed: that build's top bar still had the old 52 pt key caps and the old DSP / COUNT IN widths. Since then the position text can't be cut off: it is `fixedSize`, and the display is never squeezed.
- Full time, as in Logic for iPad: the display now shows the song time beside the bars, as Logic does: BAR:BEAT:TICK (`009:02:480`), then MM:SS (`00:02`; H:MM:SS from an hour on), then the tempo slider (still a drag slider), then the metre over the key (`4/4` over `D MIN`), stacked like Logic's so the display stays narrow. Every text is one line at full width; nothing truncates, wraps or covers anything. No overlays added. 500-series plug-in faces untouched.
- Self-test: `ShellTopBarLCD.time` gives `00:02`, `12:34`, `1:02:15` and never a negative time; the position checks stay. Manual check on the 12.9" iPad: play past bar 10 and past one minute; the position, time, BPM, 4/4 and key all show in full. Not compiled here (no Xcode).

## Window buttons and edit-bar icons: much smaller, bare glyphs (2026-11-04)

- The window icons are much smaller and drawn as glyphs instead of flat squares.
- **Bottom window bar** (Browser, Fader, Inspector, Editors, Plug-ins, Mixer, Play Surfaces): the square tiles are gone. Each button is now a bare 16 pt glyph (was a 58 × 36 tile with a 23 pt icon). The bar is 34 pt tall (was 46, originally 70). The Fader and Inspector drawings were redrawn at the new size.
- **Edit bar under the transport** (track list, regions, automation, select, Trim, loop, scissors, stretch, text, region menu, Follow, ⋯): bare 13 pt glyphs, no tiles and no grey group rails. The bar is 32 pt (was 44). Snap's label and readout went down to 9 / 12 pt to fit.
- **On state:** the glyph itself turns the palette accent (a touch heavier) with a 2 pt accent line under it. Off is the plain text colour. New shared view `GlyphKey` in `UI/Hardware.swift`.
- **Touch:** each key's touch area is its whole invisible frame, which is the full bar height (46 pt wide at the bottom, 34 pt in the edit bar). It never reaches past its bar, so there is no hidden overlay on the windows. This is below the 44 pt tall rule in DESIGN_RULES on purpose, because the bars are meant to be slim.
- Self-test R GLYPH KEYS checks the bar heights and key width. Manual check: open each window from the bottom bar and pick each tool; the lit glyph turns the accent colour with the line under it. Not compiled here (no Xcode).

## Build fix: MIDI clock start position (2026-11-04)

- Codemagic error: `Engine/MIDIClock.swift:115: cannot assign to value: 'startBeat' is a 'let' constant`. In `configure(…startBeat:…)` the parameter has the same name as the clock's `startBeat` property, so the assignment hit the parameter. It now writes `self.startBeat`, so the clock really starts from the requested beat. The rest of the file has no other assignment to a shadowed parameter. Not compiled here (no Xcode).

## AI Stem Separation: the HTDemucs 6-stem model is in (2026-11-04)

- `dl.fbaipublicfiles.com` was allowed. Meta's htdemucs_6s weights (5c90dfd2, checksum prefix 34c22ccb as Demucs checks) were downloaded and converted with `tools/demucs/convert.py` to an FP16 Core ML program for iOS 16 (27.4 M parameters). They are now in `Resources/AIModels/` as `HTDemucs6.dmmodel` (620 KB) and `HTDemucs6.dmweights` (76 MB), with `HTDemucs6-LICENSE.txt` (MIT).
- With the real weights, the app's algorithm (numpy copy, `tools/demucs/mirror.py`) again equals Demucs' own `apply_model` (1.2 × 10⁻⁶ of full scale).
- **Stem Separation** now uses the model: All Stems gives VOCALS, DRUMS, BASS, GUITAR, PIANO, OTHER; Vocals + Instrumental, and each "… Only" choice, take what they need from the same six. The progress bar on the clip moves per 7.8 s segment.
- Safety net: if a segment comes back with NaN / infinity (an FP16 overflow on the Neural Engine), it is re-run on the CPU; if that fails too, the whole job falls back to the signal-processing splitter.
- The app is 76 MB bigger. The first separation compiles the model once (a few seconds); later ones start at once.
- Self-test R AI STEMS: the model files are in the app.
- Manual check: Settings › App › AI Models › HTDemucs 6-Stem › Load Now reads "Ready (Neural Engine)". Then Stem Separation › All Stems on a full song: six tracks under it, the original muted; play them together, they sum back to the song. Not run here (Core ML runs on Apple devices only); not compiled here.

## PROJECTS deck: each song plays as a WAV tape, VU needles follow it, DUB adds FLAC (2026-11-04)

- The selected project plays as a WAV file with the VU meters reacting to its signal; selecting a different project loads a different song onto the tape, and DUB exports it as the different audio file types. Before, the reels turned and the needles stayed still: the tape on the deck (Untitled 4) had 0 tracks, so there was nothing to read, and the needles only read the live engine.
- **Threading a tape** (`Model/TapeDeck.swift`): selecting a project (tap a tape, NEW TAPE, opening the page) renders the whole song through every track, rack, bus and the master (the same offline render as Bounce / Dub) into a 24-bit WAV. It waits for the song's AUv3s to finish loading first, up to 20 s, so the tape has every instrument on it. Tapes are cached in Caches/Tapes by a fingerprint of the song and its audio files, so an unchanged song loads at once and an edited one renders again. Renaming doesn't re-render. Choosing another tape while one renders waits for it, then switches.
- **PREVIEW plays the WAV** (AVAudioPlayer): Play / **Space** plays and pauses, Stop pauses, Rewind (and **Return**) goes back to the top and keeps playing if it was, RESET stops and rewinds. The arrangement's transport is stopped while you're on the page.
- **VU meters:** the L and R needles read the tape's own samples at the point being heard (output latency taken off). The levels come from an envelope measured once when the tape loads (peak and sum of squares per 256 frames, per side), fed through the same `ChannelMeter` ballistics as the console's VUs. Silence shows the floor.
- **Tape counter and reels:** the counter is the player's position (mm:ss:hundredths), and the reels turn while the tape plays. Both watch a small `TapePosition` object, so the rest of the page doesn't redraw 60 times a second.
- **Label strip** now ends with the tape's state: THREADING n %, TAPE m:ss, BLANK TAPE (a song with no regions; Play and DUB say so instead of running silently), or the latest note (DUB DONE — FILE).
- **DUB** encodes the tape on the deck, so there's no second render: WAV, AIFF, CAF, **FLAC (new; 24-bit, falls back to 16-bit if the encoder refuses 24)**, ALAC, AAC, M4A, MP4A, M4R (first 40 s), M4B. MP3 and M4P are still greyed out, for the same reasons as before. The ⋯ › Dub on another tape threads that tape first, then dubs it. Files go to Documents/Dubs and the share sheet opens.
- Open / double-tap on a tape while another is rendering waits for the render, then opens. If you leave the page mid-render, the existing render card (THREADING TAPE) shows over the arrangement until the render finishes. This is the same card Bounce and Dub use, not a new overlay.
- Self-tests (`Tests/TapeDeckSelfTest.swift`, R TAPE) cover: envelope peaks and RMS per side, a display tick shorter than a window, silence past the end, the deck's VU needles following the tape, fingerprint (same song / rename / edit), BLANK TAPE and Play on it, and a FLAC dub reading back with the same length and level.
- Manual check on the iPad: select a project with regions, watch THREADING reach 100 %, press Space, and the L/R needles should move with the song and the counter should run. Pick another tape and it should switch songs. Try DUB › FLAC and confirm the file plays in Files.
- Not compiled here (no Xcode).


## AI Stem Separation: HTDemucs 6-stem, everything but the model file (2026-11-04)

- Step two of the AI plan: Demucs.
- **Built:** `Engine/StemSeparatorAI.swift` runs Meta's **HTDemucs 6-stem** (vocals, drums, bass, guitar, **piano**, other; MIT) through Core ML. Core ML has no complex STFT, so only the network is converted (`tools/demucs/core.py`, `convert.py`); the app does the rest with vDSP: decode at 44.1 kHz, normalise, 7.8 s segments with 25 % overlap and Demucs' triangle cross-fade, reflect-padded STFT (4096 / 1024, periodic Hann), the model, iSTFT plus the waveform branch, overlap-add, streamed to one WAV per stem.
- **Checked:** the same algorithm written in numpy (`tools/demucs/mirror.py`) equals Demucs' own `apply_model` to 4 × 10⁻⁷ of full scale. The conversion to an FP16 Core ML program for iOS 16 works (tested on a stand-in model of the same shape: 27 M parameters, 75 MB).
- **Stem Separation › Piano Only** is new, and All Stems / Vocals + Instrumental include piano when the AI model runs. Without the model (or with AI Models off) the signal-processing splitter runs as before, and Piano Only gives OTHER with a message saying piano needs the AI model.
- **Settings › App › AI Models** has a Stem Separation row (status, Load Now, MIT licence). `Engine/AIModels.swift` now loads both models (Basic Pitch moved onto it).
- **Not in yet:** the model file itself. The workspace's network policy blocks `dl.fbaipublicfiles.com`, where Meta hosts the weights, so the real model couldn't be downloaded and converted. Until it is, the row reads "Model not in this build yet" and the old splitter runs. To finish: allow that domain (or run `tools/demucs/README.md` on a Mac), convert, and copy the two files into `Resources/AIModels/` as `HTDemucs6.dmmodel` / `.dmweights`.
- Self-tests (`Tests/AnalysisSelfTest.swift`, R AI STEMS): piano in the AI choices and the fallback to OTHER, reflect padding = numpy, Demucs' cross-fade, torch's periodic Hann.
- Not compiled here (no Xcode).


## Option / Shift editing, several tracks at once, Folder and Summing Stacks (2026-11-04)

- Option-drag duplicates clips and notes; Shift adds / removes clips, notes and tracks; Shift-tap on track headers selects a range; the arrangement's primary tool works like the piano roll's; clips move on the grid; selecting several tracks gives Logic's track menu; Folder and Summing Stacks are both built, each working the way Logic's does.
- **Option ⌥-drag a region** (`UI/TracksAreaView.swift` › `RegionView`): the original stays where it is and a dashed copy (the region's colour, ⊕ and its name) follows the finger **on the snap**, then lands there; on several selected regions every one is copied the same distance. Dropped where it started: nothing is copied. Onto a track of the other kind: "A COPY CAN ONLY GO ON A TRACK OF THE SAME KIND". The dashed copy is a drag preview that takes no touches (listed as an intentional overlay).
- **Option ⌥-drag a note** (piano roll, already built, checked): up / down copies to another pitch, left / right to another beat, both at once works; the copies are the new selection; one undo step.
- **Shift ⇧** (hardware keyboard):
  - Shift-tap a region or note: in or out of the selection, the rest kept. Shift-drag on a region that isn't selected: it joins the selection and they all move / ⌥-copy together.
  - Shift-drag on empty space (Tracks area and, new, the piano roll): the box adds to the selection. Shift-tap on empty piano roll grid keeps the selection.
  - Fixed in the piano roll: a plain tap on one note of a multi-selection picked an arbitrary selected note; it now picks the note tapped.
- **Track headers** (`Model/TrackSelection.swift`): tap = that track (and the start of a range); Shift-tap = every track from there to this one (Track 1, Shift-tap Track 5: 1 to 5); Shift-tap a selected track = just that one leaves. Every selected header and lane lights. With Settings › General › Select Regions on Track Selection on, all their regions are selected too.
- **Track menu** (right-click / touch-and-hold a header), Logic's layout, acting on **every selected track** (title: "4 Tracks"): Name, Color, and Icon › (Rename… / Name n Tracks… numbers them NAME 1, NAME 2 …; Color; Icon) · Duplicate · Duplicate with Content · Create Summing Stack · Create Folder Stack · (on a stack: Collapse / Expand Stack, Flatten Stack) · Show Patches · Save Patch · New Track › · Configure Track Header › · Freeze · **Delete** · **Delete Unused Tracks** (red). Each is one undo step. Duplicate puts the copies under the last selected track and selects them; a stack is duplicated whole.
- **Track stacks** (`Model/TrackStacks.swift`), both built:
  - **Folder Stack** (SUB n, violet, folder icon): organises. The main has a fader, pan, mute and solo that act on the whole group, and **no plug-ins, no sends, no R** (its header keeps the RACK key's space empty so headers line up; its mixer strip says NO PLUG-INS; loading a plug-in or turning a send says "SELECT A TRACK WHICH CAN HOST PLUG-INS"; the Plug-ins area shows "Select a track which can host plug-ins.", Logic's words).
  - **Summing Stack** (SUM n, the first track's colour, Σ icon): the subtracks play **into the main**, an aux that hosts Quick Track Audio FX and the Efx Rack, sends and automation, then the Stereo Out. Its **R** arms every subtrack.
  - Both: chevron on the main's header collapses / expands the subtracks; subtracks get a bracket in the stack's colour; the main's lane is tinted with the stack's name, subtrack lanes lightly tinted; collapsed, the main's lane shows a bar for every region inside. Muting the main mutes everything inside, soloing it solos everything inside, soloing a subtrack keeps its main sounding. Stacks can hold stacks. Flatten Stack hands the subtracks to the stack above and removes the main. Deleting a main deletes its stack (undo brings it back). Delete Unused Tracks keeps stacks with regions, removes empty ones.
  - Engine (`Engine/AudioGraph.swift`, `Engine/AudioEngine.swift`): each snapshot carries the routing table (output per track, render order with subtracks first and deeper mains first, which tracks are mains). Mains have no source; their buffer is the sum of their subtracks. A table that doesn't match the tracks falls back to plain routing, so the audio thread can never index out of range. Nothing allocates on the audio thread.
  - Old projects open unchanged (the three new track fields are optional on load).
- **Show Patches / Save Patch**: Save Patch saves the track's channel strip (one patch per track when several are selected, "NAME – TRACK"). Show Patches opens the Library on **Your Instrument Patches** (software instrument track) or **Your Audio Patches**; those pages are now built (they said NOT BUILT before): your saved patches, tap one to load it onto every selected track, right-click › Load / Delete Patch. The factory "Instrument Patches / Audio Patches" pages still say not built (there are no factory patches yet).
- **Arrangement primary tool = piano roll's**: one-finger / click-drag on empty space draws the selection box, drag a region to move it, ⌥ to copy, Shift to add. Moves (audio and MIDI, single or several, across tracks) land on the current Snap value, which follows the zoom. Region row moves now count the tracks on screen, so a collapsed stack doesn't throw them off.
- Intentional overlays (decoration only, no touches): the ⌥-copy preview, and the stack tint / name band on lanes.
- Track stack patches (saving a whole stack as one patch): built 2026-11-05, see "Save a whole track stack as one patch" above.
- Self-tests (`Tests/TrackStackSelfTest.swift`): R TRACKS (Shift range, Shift remove, menu targets, plain tap, Color and numbered Rename on several, one undo), R STACKS (summing main placement / routing / render order, mute and solo through a stack, collapse, folder holding a stack, nested render order, folder refuses plug-ins and sends, duplicate a stack whole, Delete Unused keeps stacks with regions, Flatten, delete a main with its stack and undo, broken stack heals, bad routing table never reaches the audio thread). Manual checks added to Settings › Self-Test.
- Build fix (Codemagic): `Tests/TrackStackSelfTest.swift` used `$0` inside a closure that already named its argument (`m`); the outer closure's argument is named now (`t`). Every other closure added in this change was checked for the same mistake.
## AI note detection: Basic Pitch on the Neural Engine (2026-11-04)

- Step one of the AI audio-detection plan: Basic Pitch first, Demucs stems next.
- **MIDI Extraction › Extract Notes** and **Pitch Detection** now use **Basic Pitch** (Spotify, ICASSP 2022, Apache 2.0), a neural network trained on piano, guitar, voice and mixed instruments. It runs on the iPad's Neural Engine, offline (`Engine/NeuralNotes.swift`).
  - The model ships unmodified in `Resources/AIModels/` (270 KB: `BasicPitch.bpmodel` and `.bpweights` are the model.mlmodel and weight.bin from Spotify's nmp.mlpackage, under neutral names so no build step touches them; `BasicPitch-LICENSE.txt` is its LICENSE and NOTICE). On first use the .mlpackage is rebuilt in Caches, compiled with Core ML and kept in Application Support, so later runs start at once.
  - Audio is resampled to 22 050 Hz and run in 2 s windows (30-frame overlap). The windowing, unwrapping, frame timing and note creation (onset 0.5, frame 0.3, 127.7 ms minimum, inferred onsets, "melodia" pass) are ported line for line from basic_pitch's inference.py / note_creation.py, so the notes match Spotify's.
  - Pitch Detection reads the model's pitch contour (a third of a semitone per bin, refined between bins): the frames where a key clearly sounds vote for the note, and their median gives the cents.
  - Extract Drums stays signal processing (Basic Pitch is not a drum model).
- **Settings › App › AI Models** (new page): Use AI Models switch (on by default; off, or if the model can't load, the old signal-processing detectors run), the model's status with Load Now, and the licence text (required by Apache 2.0).
- Self-tests (`Tests/AnalysisSelfTest.swift`, R AI NOTES): the post-processing on a made-up posteriorgram gives exactly C4 (frames 10 → 50, velocity 114) and C5 (from its inferred onset); frame times carry Basic Pitch's per-window offset; 36 164-sample hop; 48 k → 22 050 Hz resample; model files are in the app.
- Manual check: Settings › App › AI Models › Load Now reads "Ready (Neural Engine)". Then MIDI Extraction › Extract Notes on a piano or guitar part, and Pitch Detection on a vocal or bass: compare with Use AI Models off.
- Not compiled here (no Xcode). The model itself was not run here (Core ML runs on Apple devices only).

## Audio region menu: Tempo Detect, Pitch Detection, Stem Separation, MIDI Extraction (2026-11-04)

- Tempo detect, pitch detection, stem separation and MIDI extraction are in the context menu when you right-click the audio region.
- **What happened:** nothing was deleted. Key Detect, Match Track Tempo, Track Match, Detect and Match (9957ba1) and Extract Notes / Extract Drums / Stem Separation (0cb455f) were all still in the region menu. When the app-drawn menus replaced the iOS ones (c5669b8), the region's menu area was measured **before its offset on the lane**, so it sat at the lane's left edge, not where the clip is drawn. Right-click / touch-and-hold on any clip not at the start of the song opened the lane's menu (Create Region…) instead, and the audio tools looked gone. Fixed: the area is now taken where the region is drawn (`UI/TracksAreaView.swift` › `RegionView`).
- The audio region menu (Tracks area, and now also right-click / touch-and-hold on a region in the audio editor) has, in this order (`UI/AudioAnalysisMenu.swift`):
  - **Tempo Detect** (new): labels the clip with its tempo; project and region stay as they are.
  - **Pitch Detection** (new): YIN over the clip (first 2 min); the clear, pitched windows vote for their note. Labels the clip with its main note and tuning, e.g. `A2 +12¢`, and flashes the Hz. A drum loop or noise says "NO CLEAR PITCH". Meant for one voice or instrument (vocal, bass, lead, 808).
  - Key Detect, Match Track Tempo, Track Match, Detect and Match (as before).
  - **Stem Separation ›** All Stems (Vocals, Drums, Bass, Guitar, Other) · Vocals + Instrumental · Vocals Only · Drums Only · Bass Only · Guitar Only · Other Instruments Only. Each stem is its own audio clip on its own new track directly under the source, lined up with the region. All Stems and Vocals + Instrumental mute the original (they add back up to it); a single stem leaves it playing. **Guitar** is new: the separator now has five masks (`Engine/StemSeparator.swift`): guitar = the sustained, off-centre material from 80 Hz to 5 kHz. It is signal processing, not a trained model, so a guitar mixed dead centre goes with the vocals.
  - **MIDI Extraction ›** Extract Notes (melody and chords) · Extract Drums (kick, snare, hats). The notes go into a new MIDI region on a new MIDI track directly under the audio track, same start and length as the clip.
- **Progress on the clip** (`UI/ClipProgressBar.swift`): while any of these runs, a bar along the bottom inside the region shows the job's name (TEMPO DETECT, PITCH DETECTION, MATCH TRACK TEMPO, STEM SEPARATION, MIDI EXTRACTION…), a fill and the percent; a spinner while a step can't say how far it is. Match Track Tempo reports real progress from the time-stretch render; Stem Separation and MIDI Extraction from their passes; the detectors per step. The bar sits inside the region's frame and takes no taps (no overlay). The old "ANALYSING…" / "STEMS 35 %" text tags are gone from the label.
- The audio editor's Functions menu also has Pitch Detection, Tempo › Tempo Detect and the same Stem Separation choices.
- Old projects open unchanged (the clip's new `detectedPitch` is optional).
- Self-tests (`Tests/AnalysisSelfTest.swift`): R TEMPO DETECT (label only, one undo), R PITCH DETECTION (A2 +20 cents reads A2 +20¢, noise reads nothing, label, undo), R REGION MENU, R CLIP PROGRESS (clip and region jobs, late reports ignored), R STEMS (five stems full length, Vocals + Instrumental two files, which choices mute the original), R CLIP DECODE.
- Manual check: import a loop, put it at bar 5, right-click / touch-and-hold on it: the audio items appear (not Create Region). Run Tempo Detect, Pitch Detection on a bass or vocal, Stem Separation › All Stems and › Guitar Only, MIDI Extraction › Extract Notes: each shows the bar on the clip, then the label / new tracks right under it. Do the same on a region in the audio editor.

## Every knob is a virtual knob (2026-11-04)

- Every knob is a Virtual Knob: a range control whose values are shown on a circle (or a fragment of a circle).
- **One gesture engine for every knob** (`UI/KnobTurn.swift`: `KnobTurn` + `.knobTurn(...)`). Every knob's values sit on the same arc (270°, −135° … +135° from the top; a knob whose art prints a shorter arc, like MS26's WAVE or Console E's printed scales, uses its own arc) and turns the same way:
  - **Vertical drag** (default): up or right turns it up, down or left turns it down.
  - **Circular drag**: the knob follows the finger round its centre; further out = finer. New setting: **Settings › App Settings › View › Knobs › Knob Drag: Vertical / Circular** (per iPad).
  - **Fine adjust**: drag slowly and the knob moves at a quarter of the rate; speed up and it's back to full rate (Console E keeps its own speed-sensitive feel, and gets circular mode).
  - **Double-tap**: the default value (or the knob's own double-tap action, e.g. BreakBoss DELAY's tempo lock, MS26's preset position).
  - A 3 pt dead zone, so a tap never nudges a knob. Each knob keeps its own drag length (a BreakBoss Face 1 knob still has its heavy 560 pt pot weight, Red Clip its 900 pt tension).
- **The app's own knobs are drawn as virtual knobs** (`UI/VirtualKnob.swift`: `VirtualKnob`, `VirtualKnobDial`, `KnobArc`), flat palette, no gradients or shadows:
  - a track ring round the full range, **scale marks** round it (11, or one per step on a stepped knob), the **value filled along the ring** from its origin (the minimum, or the centre on pan / trim / EQ gain, marked with a dot), and a flat cap whose pointer points at the value;
  - **value while turning**: the name row turns amber and shows the value (as before); a knob with no name row shows a value tag above it while it turns;
  - same footprint as the old knob (diameter + 8 pt), so nothing in any layout moved.
  - Where: mixer strips (pan, sends, master monitor), Track Inspector (input trim, test signal Hz / dB), Sends, Quick Track cards and sends, Plug-ins tiles, track header pan, Fader dock pan (its green pan ring is now the knob's own arc, so the ring laid over the knob is gone), console strip (trim, HPF, comp, EQ gain / frequency, aux, pan). `HardwareKnob` and `ColorKnob` now draw this.
- **Plug-in faces keep their look exactly** and only turn as virtual knobs: the 500-series approved faces and module face (`MachinedKnob`, the old machined knob unchanged), the rack's TRIM face, the gear faces, PRISM EQ, Console E and Red Clip's panels, and the stock plug-ins' own knobs: BreakBoss (Face 1 knobs, material knobs, rack volume / pan, FX footer, swing / humanize, sampler knobs, track strip TUNE / DECAY / FILTER, repeat-division selector), MS26 (faceplate knobs with their notch clicks, OUTPUT, MOD AMOUNT and stacked-cord knobs, sequencer knobs), Red Clip's own knobs, Console E's channel-strip knobs.
  - New double-tap resets where a knob had none: BreakBoss FX footer knobs (main: the parameter's default; a track's own insert: neutral), SWING (its default), HUMANIZE (off), track strip TUNE (0), DECAY (full), FILTER (open).
  - BreakBoss's repeat-division selector keeps tap = next choice, so it has no double-tap reset (it has no default).
- Overlay (intentional, transient): the value tag above a knob with no name row exists only while a finger turns it and never takes touches. No other overlays added; one removed (the Fader dock's pan ring).
- `Stock/<Name>/` files were edited here (BreakBoss 8 files, MS26 2, Red Clip 2, Console E 1). The same changes for each app's own repo are in the project files: `patches/breakboss-virtual-knobs.patch` (apply after `patches/breakboss-group-note-edits.patch`), `patches/ms26-virtual-knobs.patch`, `patches/redclip-virtual-knobs.patch`, `patches/consolee-virtual-knobs.patch`. Each adds `KnobTurn.swift` to the app. Apply them before the next `tools/port_app.py` run, and pass `--exclude KnobTurn.swift` to the port (DAWBREAKER has the same file in `UI/`).
- Self-tests (`Tests/SelfTest.swift`, R KNOB): the arc's angles, tap dead zone, vertical drag rate, slow-drag fine rate, right = up, circular follows the finger, stops at the arc's end and turns straight back, no jump across the bottom of the circle, a shorter printed arc, stepped knobs land on steps, centre vs minimum fill, scale marks per step, unchanged footprint.
- Manual check: mixer pan knob: drag up, value shows in amber; drag slowly, it creeps; double-tap, back to C. Settings › View › Knobs › Knob Drag: Circular, then turn a BreakBoss Face 1 knob, an MS26 faceplate knob and a 500-series knob round with a finger: each follows the finger and keeps its own look.
- Not compiled here (no Xcode).

## Cycle: the first notes play on every pass (2026-11-04)

- **Cause:** the engine rendered each device buffer (256+ frames) whole and only checked for the cycle end afterwards. The buffer that crossed the end played a few ms past it, then the playhead jumped to *cycle start + that overshoot*. The MIDI player then looked for notes at or after that late position, so a note sitting right on the cycle start was skipped (or clipped), on almost every pass. The click on the downbeat and the start of audio regions lost the same few ms.
- **Fix, sample-accurate** (`AudioEngine.framesToCycleEnd`, used by the live render and every offline render): the buffer is split exactly at the cycle end. The first part ends on the cycle end; the rest starts exactly on the cycle start, so the MIDI player, the metronome, the MIDI clock and audio regions all see the cycle start on its own frame.
- At the wrap the notes still sounding from the end of the cycle are released at frame 0 **before** the new note-ons (`MidiTrackPlayer`), so a note ending on the cycle end never cuts the first note.
- **Early notes:** a note that starts up to 50 ms before the cycle start (played or quantised a hair early) and is still held at the cycle start now plays on the cycle start (`MidiTrackPlayer.earlyNoteSeconds`). The same applies when pressing play or locating onto a note. A note that ends exactly on the cycle start does not blip. Notes that began earlier than 50 ms are not chased, as in Logic.
- Self-tests (`Tests/SelfTest.swift`, R CYCLE): the split lands on the cycle end; three passes of a 4…8 cycle in 256-frame buffers play the cycle-start note on frame 0 every time, note-offs before note-ons, the early note picked up every pass, no blip.
- Manual check: cycle bars 2–3 with a MIDI region whose first note is on bar 2 beat 1, any instrument with a sharp attack (drum kit): every pass hits the downbeat cleanly, the click lands with it.
- Not compiled here (no Xcode).

## Efx Rack docks in the Plug-ins window; floating rack window removed (2026-11-04)

- The rack FX window was an overlay that popped up. The floating rack window (`UI/RackPopupWindow.swift`, which sat over every other window) is gone.
- RACK n/8 on a track header, EFX RACK / MIDI FX on a mixer strip, Open Efx Rack in Quick Track and the sends' aux rack keys now **dock that track's rack in the Plug-ins window at the bottom**, directly above the Mixer, in Quick Track's place. Nothing floats over anything.
  - Its bar reads `EFX RACK n/8 · TRACK` (or `MIDI FX n/8 · TRACK`). Drag the bar to resize it like any window (opens at 564 pt, the same as the Editor and a plug-in window; `Session.rackDockHeight`). The other windows and the Tracks area make room by the usual rules.
  - ≡ on the bar fills the screen with the rack; tap again and every window comes back as it was (the dock's own grabber, `Session.maximizedDock`).
  - ✕ (on the bar, or in the rack's header) closes it. Opened while the Plug-ins window was hidden, the window hides again; opened over Quick Track, Quick Track comes back. Hiding the Plug-ins window (B) closes the rack in it.
  - Open plug-in window / OPEN UI inside the rack puts that plug-in in front in the same dock; closing it brings the rack back (`Session.pluginDockContent`, `rackInFront`).
  - The docked rack still follows the selected track, every track keeps its own chain, and the module faces still size to the height they get. The 500-series faces are untouched.
  - The track header's RACK key no longer opens the Mixer too: the rack docks on its own.
- Self-tests (`Tests/SelfTest.swift`, R RACK DOCK / R GRABBER): RACK docks the rack resizable in the Plug-ins window, with its own height; ≡ in and out; a plug-in window goes in front and closing it brings the rack back; ✕ closes the window it opened or brings Quick Track back; hiding the window closes the rack; the Mixer never gets taller.
- Manual check: open the Mixer, tap EFX RACK on a strip: the rack appears above the strips with no shadow or floating frame; drag its bar, tap ≡ and back, tap another track (the rack follows), tap ✕.
- No overlays added; one removed. Not compiled here (no Xcode).
## ⌘ tool menu is now a pie menu (2026-11-04)

- The tool bubble is replaced by a **radial pie menu** (`ToolPieLayer` / `ToolPieView` / `ToolPieGeometry` in `UI/RootView.swift`, logic in `Session.setCmdHeld` / `pickTool`), in the Tracks area and the piano roll, the two places the bubble existed:
  - Hold ⌘ alone (~0.35 s) over the Tracks area or the piano roll: the pie opens **centred on the pointer**, one ring slice per tool with its icon and name, clockwise from the top. Tracks area: Marquee · Pencil · Scissors · Fade. Piano roll: Marquee · Pencil · Scissors. The ⌘ symbol sits in the hub.
  - **Move toward a slice** (any distance past an 18 pt dead centre): it fills with the accent colour. **Let go of ⌘ to pick it**, like Logic's tool menu. Letting go with the pointer still in the centre keeps the current tool. A click on a slice picks it at once and closes the pie.
  - The window's current ⌘ tool has an accent ring.
  - Touch: two fingers held still (~0.45 s) open the same pie at the fingers, with POINTER as the first slice. Tap a slice, or put a finger down and slide onto a slice and lift, to pick it (the pick stays on for touch until POINTER is picked, as before). The ✕ hub or a tap outside closes it.
  - Any other key with ⌘ (⌘Z…) still cancels the pie. Near a screen edge the pie is pulled in so it stays whole.
- Overlay (intentional, transient): while the pie is open, a clear full-screen layer follows the pointer and closes the pie on a tap / click outside it. It exists only while ⌘ is held or the touch pie is up. Flat palette colours (control / accent / popover, divider rim), no shadow.
- Self-tests (`Tests/SelfTest.swift`, R TOOLS): slice order clockwise from the top for 4 and 3 tools, dead centre, touch reach, pie kept on screen, each window's slice list, ⌘ release picks the pointed slice and closes, release in the centre keeps the tool, a tool the window doesn't offer is refused, a slice click picks and closes.
- Manual check (hardware keyboard + trackpad): hold ⌘ over the Tracks area, move right toward PENCIL, let go: toast "⌘ = PENCIL" and ⌘-drag draws a region. Same in the piano roll. Two-finger hold in the lanes, tap SCISSORS: one-finger taps now cut.
- Not compiled here (no Xcode).

## Plug-in window and editors follow the selected track; slimmer bars (2026-11-04)

- **Plug-in window follows the track** (`Session.followPluginWindow`, `Model/SelectionLinks.swift`), like Logic's linked plug-in window. Select another track (track header, mixer strip, Fader dock, keyboard, a new track) and the Plug-ins dock, or its full-screen copy, swaps to that track:
  - showing the old track's instrument → shows the new track's instrument;
  - showing an effect in MIDI FX or Audio FX slot n → shows the new track's effect in the same slot;
  - nothing in that place → the new track's instrument, else its first audio effect, else its first MIDI effect;
  - a track with no plug-ins at all → the old track's windows close and the dock shows the new track's chain (Quick Track already followed the selection).
  - Every track keeps its own plug-ins and settings; switching only changes what the window shows.
- **Editors follow the track** (`Session.followEditor`). A region picked on another track used to keep the Audio / MIDI editor on that track when a track was selected from the mixer, Fader dock or elsewhere. Selecting a track now lets that region go, so the editor shows the new track's regions (if a multi-selection already holds a region on the new track, that one is shown and the set is kept). The piano roll also scrolls to the new track's region and notes, and lets go of the old track's selected notes. The audio editor and Step Sequencer already re-focused on a new track.
- **Slimmer bars, more room for the instrument / effect face** (host chrome only; no plug-in face changed):
  - dock drag bars (PLUG-IN, EDITOR, MIXER, PLAY SURFACES): 32 → 24 pt; ✕ and grabber keys 18 pt tall with a touch area 10 pt larger all round;
  - plug-in title row (name · maker · ⤢ · ‹ PLUG-INS): about 52 → 34 pt; keys 28 pt with a touch area 6 pt larger;
  - bottom view bar (folder, fader, inspector, pencil, plug, mixer, keys): 70 → 46 pt; wells 58 × 36 pt, hit area 5 pt taller above and below.
  - About 50 pt more height for the plug-in face, which scales up to fill it.
  - BreakBoss's own bottom strip (power, pattern, BreaKing logo) is part of its face and stays untouched, as are the 500-series faces.
- Self-tests (`Tests/SettingsSelfTest.swift`, FOLLOW SELECTION): selecting another track moves the editor; the plug-in picked for the new track (same place, instrument, first effect, none). The dock layout self-tests use `Session.dockBarHeight` and follow the slimmer bar.
- Manual check: open BreakBoss on track 2 in the Plug-ins dock, tap track 1 (MS26): the dock shows MS26; tap track 2 again: BreakBoss. Open the piano roll on track 1, tap track 2's header in the mixer: the roll shows track 2's notes. Tap each view-bar well and each ✕ / ⤢ / ‹ PLUG-INS key with a finger.
- No overlays added. Not compiled here (no Xcode).

## Edit all selected notes together (2026-11-04)

- Piano roll (MIDI and drum tracks), like Logic Pro: with several notes selected, editing one edits them all.
  - **Length**: drag the tail of a selected note. Its end lands on the snap, and every selected note gets longer or shorter by the same amount. A note never goes below one snap step, and a note already shorter than that is never lengthened by a shrink.
  - **Start trim (new)**: drag the first 8 pt of a note wider than 30 pt. Its start moves on the snap with its end kept, and every selected note's start moves by the same amount. The middle of a note still moves it.
  - Grabbing an unselected note's tail or head still edits just that note and selects it.
  - **Velocity lane**: with more than one note selected, put the finger on a selected note's stem and drag. Every selected note moves by the same amount and keeps its distance from the others, held inside 1…127. The control bar shows the change (+12 / −8). Draw anywhere else and Ramp work as before.
  - **Velocity…** (right-click / long-press menu): with more than one note the slider moves them together from where they were (the window says "moved together"). One note still takes the slider's value.
  - Each drag is one undo step.
- Step Sequencer (BreakBoss's drum editor):
  - Velocity graph: a drag that starts on one of several selected notes moves all the selected notes by the same amount (0.05…1).
  - Draw tool: dragging the tail of one of several selected 808 notes trims them all. The SELECT tool's trim already did.
  - These edits are in the ported `Stock/BreakBoss/` files only. The same change for the BreakBoss app's own repo is in the project files as `patches/breakboss-group-note-edits.patch` (not pushed there yet). Apply it there before the next `tools/port_app.py` run, or the port will undo it.
- Self-tests: group length, group start trim, group velocity in the piano roll, and the drum roll's group velocity.
- Manual check: select three notes and drag one tail; all three change length. Select three notes, open the velocity lane and drag one selected stem; all three move with their differences kept. Then undo once; all three go back.
- No overlays added.
## Piano roll: two-finger vertical scrolling (2026-11-04)

- Two fingers dragged up or down now scroll the piano roll through the notes and pitches, on the screen and on a trackpad / Magic Keyboard (`Editors/PianoRollView.swift`).
- Why it didn't work before: the two-finger pan and the pinch ran at the same time, so moving two fingers up and down also zoomed the rows. The first finger also started its own one-finger edit (moved the note it landed on, drew a Pencil note, cut with Scissors or drew a selection box). On top of that, the keyboard on the left took no two-finger scroll at all.
- Now one tracker reads the fingers themselves, and each two-finger touch is decided once: a **scroll** when the fingers travel together, a **zoom** when their spread changes (`TwoFingerIntent`). A scroll never zooms and a zoom never scrolls. A scroll that starts mostly up / down stays on the pitches and never drifts in time (it also no longer turns Follow off). A sideways one stays on time. A diagonal one moves both ways. The roll catches up with the fingers from where they first came down, so nothing jumps.
- It works over the keyboard as well as over the grid. The keyboard and the grid read the same scroll position and row height, so the keys stay lined up with their rows while scrolling and zooming. Scrolling stops at the lowest and highest MIDI notes, as the scroll bar does, and zooming the rows keeps the view inside that range too.
- One-finger edits are untouched. When a second finger lands, whatever the first finger started is taken back with no undo step and nothing saved (`Session.cancelGesture`). That covers a move, a trim, an ⌥-copy, a Pencil note, a Scissors cut, a selection box or a Marquee. The selection is restored too, a key the first finger was playing stops, and nothing edits again until every finger is up.
- Pinch zoom works as before: fingers side by side zoom time, one above the other zoom the rows, and the snap still follows the zoom. The two-finger touch-and-hold tool bubble works as before.
- Trackpad: two-finger scroll locks to up / down or sideways the same way. ⌘/⌥-scroll and trackpad pinch still zoom (⇧ zooms the rows).
- No overlay is drawn. The gesture layer is the same invisible one as before, now covering the keyboard as well as the grid, and it takes no single touches.
- Self-test (`Tests/SelfTest.swift`, R ROLL TWO-FINGER): scroll vs zoom decisions, axis lock, and a taken-back note leaving the project and undo unchanged. Manual-check line added for the iPad. Not compiled here (no Xcode).

## Tap to Tempo pop-up on the BPM (2026-11-03)

- Tapping the BPM in the top bar's display now opens a small **Tap to Tempo** pop-up below it, like Logic Pro for iPad (`TapTempoPanel` in `UI/ShellBars.swift`). Dragging the BPM left / right still changes the tempo as before: one gesture tells them apart (a touch that moves less than 4 pt is a tap), so they never fight.
- The pop-up holds:
  - the tempo, large;
  - a big **TAP TO TEMPO** pad. It fires on touch-down, and the average of the last eight gaps between taps becomes the tempo. A pause over 2 s starts a new count. The pad shows TAP IN TIME, TAP AGAIN…, then the number of taps;
  - −1 / −0.1 / +0.1 / +1 nudges and ½× / 2×;
  - a field to type a tempo ("128", "97.3", "97,3" or "90 BPM") with SET. A non-number gets a red edge and changes nothing. Values clamp to 20…400.
- Every change is one undo step and the engine follows at once. While the pop-up is open, the display does not blank to the "Tempo" readout, so the pop-up stays anchored to a visible number. Taps are forgotten when it closes.
- The transport display keeps the size it has, so the full BAR:BEAT:TICK still shows. The pop-up is the standard iPad popover, the only thing drawn over the screen here, and it closes on a tap outside.
- Self-test: tap count, pause reset, reset on close, typed-value parsing and clamping. The manual-check list has the new BPM line.

## Settings window: App Settings and Project Settings (2026-11-03)

- The top bar's settings key is now a wrench. It opens a pop-up window over the workspace with **App Settings / Project Settings** tabs at the top centre and an ✕ at the top right. Tapping outside the window, Esc or ⌘W also closes it. A sidebar on the left picks the page, and the page scrolls on the right (`UI/SettingsWindow.swift`). Built from the 16 + 4 screenshots, drawn in DAWBREAKER's palette with the app-drawn menus. Everything the old Audio sheet held moved into the new pages: the palette picker and knob values (App › View), the engine status (App › Audio › General), the buffer size (App › Audio › Devices), self-test and keyboard shortcuts (App › General), New / Open project (Project › General), and MIDI status (App › MIDI).
- **Project Settings** (saved inside the project file, `Project.settings`; changing one is not an undo step, and undo / redo of other edits keeps them):
  - General: *Only load plug-ins needed for project playback* (on by default). When a project opens, tracks with nothing to play (no unmuted regions, not armed) and frozen tracks keep their plug-ins and state in the project but don't load them. They load as soon as the track is selected, armed or given a region.
  - Audio: *Sample Rate* 44.1 / 48 / 88.2 / 96 kHz. The engine restarts at that rate and every plug-in is prepared again. The footer says when the device runs a different rate.
  - Recording: *Count-in* None, 1–4 Bars, 1/4 … 16/4. The top bar's COUNT IN key shows the same list (beats in a submenu), and tap still turns it off and back on to the last length. It is now saved with the project.
  - Flex: *Flex & Smart Tempo* has five modes:
    - Flex Off: no stretching, and Match Track Tempo is greyed out.
    - Smart Tempo Off: audio is left as it comes in.
    - Smart Tempo On: imported audio is analysed and matched to the project tempo.
    - + Align Bars: the region's start then goes to the nearest bar.
    - + Align Bars and Beats: the region is first trimmed to its first downbeat.
  - Flex also has *Trim Start of New Regions*: imported regions start at their first downbeat (onset found, then refined to the sample).
  - Synchronization › General: *Sync Mode* Internal / External MIDI Clock. External follows Start, Stop, Continue, Song Position and the tempo (24 ticks per beat) from any enabled MIDI input.
  - Synchronization › MIDI: a DESTINATION table (Port Name | Clock | Delay [ms] −500…500 | PDC) for every MIDI destination plus a virtual port, "DAWBREAKER Virtual Out", that other apps can listen to (`Engine/MIDIClock.swift`). Clock is stamped from the audio thread's host time, so it is sample-accurate and not tied to the screen.
  - Synchronization › MIDI Clock:
    - *Mode*: Send Song Position Pointer (Stop, SPP, Continue on every locate) or Pattern (Start from the top each time).
    - *Clock Start*: a bar position, edited as bar / beat / division / tick.
  - Metronome:
    - SOURCE table (Use | Note Event | Note | Velocity) with Bar G5 127, Group D#5 119, Beat C5 112 and Division C2 60 (off), as in the screenshot. Groups follow the time signature: beat 3 in 4/4, beat 4 in 6/8, 3+2+2 in 7/8. Note sets the click pitch and Velocity its level.
    - Tone (round to woody tick) and Volume.
    - Output 1-2 / 3-4 …: with a multi-output interface, the click plays on its own pair while the mix stays on 1-2 (`Engine/Metronome.swift`). The count-in uses the same click.
  - Tuning:
    - *Tune* −50…+50 ct around 440 Hz. The preview voice reads a tuned note table; MS26, BreakBoss and AUv3 instruments get it as a pitch-bend offset, with a keyboard's wheel added on top.
    - *Software Instrument Scale*: Equal Tempered, Just (major / minor), Pythagorean, Meantone, Werckmeister III or Kirnberger III, built on the project key (`Engine/Tuning.swift`).
- **App Settings** (saved on this iPad for every project, `AppSettings` in `Model/Settings.swift`):
  - General: *Run in Background* (off lets go of the audio when the app leaves the screen, unless a take is recording, and takes it back on return), *Select Regions on Track Selection*, *Select Track on Region Selection* (off: picking a region leaves the track selection alone; the Editors pane follows the region either way).
  - Audio › Devices:
    - *Autoselect Audio Devices*: when off, the input picked in the Input list is kept and asked for again when devices change.
    - Output: the current output, plus iOS's route picker.
    - *iPad Microphone* orientation (Front / Back / Bottom, Stereo / Mono, from what the iPad offers).
    - *I/O Buffer Size*.
    - *Input Gain*: the interface's own gain when iOS allows it, otherwise the engine scales the input.
  - Audio › General: this tab was not in the screenshots, so I designed it. It has *Software Monitoring* (armed audio tracks hear their input; off for direct monitoring) and the engine status rows.
  - Recording:
    - *File Type* WAVE (BWF) / AIFF / CAF and *Bit Depth* 16 / 24 / 32-bit Float (no float in AIFF). Takes are written in that format.
    - *Overlapping MIDI Recordings* Cycle On / Cycle Off: Merge (as before), Replace (notes from earlier passes that the new take records over are removed, pass by pass in Cycle), or New Region (each take or pass gets its own region).
  - MIDI › In/Out:
    - *Bluetooth MIDI Devices* opens iOS's pairing screen.
    - A table of every MIDI input with a *Use* switch (a port that is off is ignored).
  - MIDI › Articulation Switches: a Name | Parameter | Set table. *MIDI Remote*, *MIDI Channel* and *Octave Offset* can each be Global or Per Track (kept with the track).
    - With Remote on, the 12 keys from the octave offset pick the target track's articulation instead of playing. The key goes to its instrument straight away and again each time playback starts, and is never recorded.
    - The page shows and clears the selected track's current articulation key.
  - Automation: *Move Track Automation with Regions* Never / Always (default) / Ask.
    - Always: the automation under a moved region moves with it (Move, Nudge, group moves). Points already in the new span are replaced. On a move to another track, volume, pan and sends go along and plug-in lanes stay.
    - Ask: a question after the move. "Move Automation" is its own undo step.
  - View:
    - *Region Color*: Individual, or As Track Color (regions show the track colour, and the region Color menu colours the track).
    - *Grid Lines Placement*: Background, or Foreground (drawn over the regions).
    - *MIDI Data Display as*: MIDI 1.0 / 0.0–127.9 / Percent, for the velocity readouts in the piano roll, its VEL popover, the Play Surface and the metronome table.
- What can't be built as shown:
  - **Ableton Link** needs Ableton's LinkKit library, which needs a licence from Ableton and is not in this project. Sync Mode offers External MIDI Clock instead, and the footer says so.
  - **Software Instrument Scale** retunes only the built-in preview voice. iOS gives a host no per-note tuning hook into another app's instrument, so AUv3 and stock instruments follow Tune but keep their own scale (the footer says so).
- Overlays (intentional, listed as the rules ask):
  - The Settings window and its dimmed scrim sit over the workspace. Tapping the scrim closes the window.
  - Foreground grid lines are drawn over the regions with `allowsHitTesting(false)`.
  - Nothing else is layered. Scroll areas are clipped with a matching `contentShape`. 500-series and plug-in faces are untouched.
- Self-test (`Tests/SettingsSelfTest.swift`, SETTINGS …): count-in lengths and the COUNT IN toggle, metronome groups / events / pitch and level / click rendering, tuning table and bend offset, clock and SPP parsing, tempo from ticks, bar positions, articulation keys, MIDI value display, every recording format writes and reads back, automation follow (same track, across tracks, trim isn't a move), first-downbeat detection, Flex modes, settings save / old-project defaults, settings not undone, selection links, deferred plug-ins loading on select. The count-in regression check was updated. Thirteen manual checks were added to the list (one per page). Not compiled here (no Xcode).
## Snap follows pinch / trackpad zoom, Logic-style (2026-11-03)

- Like Logic Pro for iPad: when you spread or pinch to zoom on the trackpad (or the screen), the snap value should change with the zoom. In Logic the Snap readout walks Bar → 1/2 → 1/4 → 1/8 → 1/16 → 1/32 → 1/64 as you zoom in and back to Bar as you zoom out.
- Before: the arrangement's default snap (Line) already snapped to the grid line the zoom drew, but the toolbar readout only ever said "Line", so you could not see the snap change; and zoomed far out, Line snapped to 2 or 4 bars.
- Now (`Model/Snap.swift`, `Model/Session.swift`, `UI/TracksAreaView.swift`): with Line (the default), the Tracks area's Snap readout shows the live value while you pinch, spread or use ⌘− / ⌘=: Bar, 1/2, 1/4, 1/8, 1/16, 1/32, 1/64, 1/128, then 1/128 beat at the deepest zoom. Moves, trims, drops, the playhead and scissors already used that value. Zoomed further out than a bar per grid line, the snap stays on Bar, as in Logic; the grid lines keep thinning out to 2 and 4 bars. Cell shows its value (half the line) the same way. A fixed snap (Beat, Step, Bar…) keeps its value at every zoom, as before.
- The Snap menu shows the current value beside Line and Cell ("Line (1/16)"), in the Tracks area, the Piano Roll and the Audio Editor. The Piano Roll readout ("Line · 1/16") now shows the capped snap too, so it also says Bar when zoomed right out.
- The ruler follows the zoom as well: ticks at the same grid as the lanes (beats taller, finer divisions short), so it subdivides as you zoom in, and bar numbers every 1, 2, 4, 8, 16… bars (1, 17, 33… when zoomed right out), counted from bar 1 so they no longer jump while you scroll.
- Alignment: the Snap readout has a fixed width (92 pt), so the value changing never shifts the Follow and More keys beside it. No overlays added. 500-series plug-in faces untouched. No iOS 17-only APIs.
- Self-test (`Tests/SelfTest.swift`, R SNAP ZOOM): the readout sequence across zoom levels, Line stops at one bar, a zoomed-in move lands on the finer snap, a fixed snap ignores zoom, ruler bar steps. Manual check: in the Tracks area with Snap on Line, spread two fingers on the trackpad and watch the readout go Bar → 1/2 → 1/4 → 1/8 → 1/16 … and the ruler ticks subdivide; drag a region at each step and see it land on that value; pinch back out to Bar. Not compiled here (no Xcode).

## Drag-select in the Tracks area (2026-11-03)

- Bug: with the Pointer, click-dragging on empty space in the arrangement did nothing. It now draws a drag-select box (rubber band) and selects every region the box touches, on every track it crosses, live as it grows. Works with a mouse or trackpad click-drag and a one-finger drag on the screen. It starts on any empty lane space and on the empty area under the last track, so it also draws in a project with no tracks yet (nothing to select there). Shift-drag adds to what is already selected; Shift-click on a region adds it or takes it out; a click on empty space clears the selection. A two-finger scroll never draws a box (a box started by the first finger is taken back and the selection restored).
- What the selection does (`Model/RegionSelection.swift`): drag any selected region and all of them move by the same amount, held at bar 1 with their spacing kept, and across tracks when every one lands on a track of its kind (otherwise they move in time only and the display says so); ⌥-drag copies all of them; dragging a start or end grabber trims that edge of every selected region by as much. The region menu's Cut / Copy / Delete act on the whole selection when the region is part of it, and Paste puts a multi-region copy back with the same spacing in time and across tracks (regions with no matching track below are left out, and the display says how many). The Delete key already deleted the whole selection. Each of these is one undo step.
- Unchanged: one-region move, trim, loop, stretch, fades, scissors, Marquee, Pencil, the region / lane / empty-space context menus, Library drag and drop onto lanes and empty space, two-finger scroll and pinch zoom. The Marquee tool still selects a time range; drag-select is the Pointer's.
- Overlay note: the drag-select box is drawn over the lanes only while the drag is on and takes no touches (`allowsHitTesting(false)`); nothing else was layered. 500-series plug-in faces untouched.
- Self-test (`Tests/SelfTest.swift`, R DRAG-SELECT): lane layout, the box picks only what it touches, group move and its single undo, bar-1 clamp, group trim, group ⌥-copy, group Copy / Paste with track spacing, group Delete. Manual check (also in the self-test list): on a project with a few tracks and regions, click-drag across empty lanes with the trackpad, then one-finger drag on the screen; the box draws and regions light as it touches them; drag one selected region (all move), ⌥-drag (all copy), trim one edge (all trim), right-click › Copy then Paste, Delete; ⌘Z each; two-finger scroll draws no box. Not compiled here (no Xcode).

## Palette switch no longer blanks the app; Settings layout; flat picker cards (2026-11-03)

- Bug: choosing a palette in Settings › Appearance turned the whole screen one flat colour (Graphite grey, Midnight navy) until the app was restarted. Cause: on a switch, `PaletteStore.applyToWindows()` (`UI/Palette.swift`) painted an opaque canvas-coloured background on every window of the scene, including the system windows that sit above the app (the text-effects and keyboard windows, normally transparent). Those then covered everything. A restart looked fixed because at launch only the app's own window was styled. Fix: window styling now sets only the dark appearance and the accent tint, never a background, and only on normal-level app windows; system overlay windows are left alone. The canvas colour still comes from the SwiftUI scene background, so the switch stays live.
- Bug: Settings text and labels overlapped. The Settings sheet was one fixed column taller than the sheet, so SwiftUI squeezed rows into each other (the picker cards' outlines ended above their names, captions sat on the title). Settings is now a header (AUDIO, Done) over one scrolling column where every row keeps its natural height; the inner Keyboard Shortcuts and Self-test scroll boxes are inline so nothing is nested or clipped.
- "Why is that box 3D?": the palette preview cards. Squeezed, their fill and outline were shorter than the preview strips, so the strips stuck out past an offset frame and read as a raised box; the tiny fader caps also used a gradient. Cards are now one fixed height (138 pt) in a single row of three equal widths, one flat fill and one outline, clipped, with flat fader caps. The lit glow (shadow) under on-state `SquareSwitch` keys is removed too, so lit keys are flat.
- 500-series plug-in faces untouched.
- Self-test (`PaletteSelfTest`): styling a window never paints its background and leaves overlay-level windows alone. Manual check: open Settings, switch Studio Black → Graphite → Midnight Blue → Studio Black with the keyboard shown and hidden; the app recolours in place every time; scroll Settings top to bottom and check no label overlaps. Not compiled here (no Xcode).

## Mixer strip context menu (2026-11-03)

- Right-click (trackpad) or touch-and-hold a mixer strip's name plate (top) or its level window at the foot of the strip (where Logic's name plate is); the Master strip's name plate too. Built from the Logic for iPad screenshot, in the app-drawn menu style:
  - Rename (a name prompt; not on the Master)
  - Copy Channel Strip Setting · Paste Channel Strip Setting · Save Patch (name prompt, saved as `Documents/Patches/<name>.dbpatch`) · Load Patch › (every saved patch, plus Delete Patch ›)
  - Switch Off All Effect Plug-ins (reads Switch On All Effect Plug-ins when every one is already off) · Remove Inactive Plug-ins · Remove All Effect Plug-ins · Remove All Sends
  - Reset Channel Strip · Delete (both red; Delete asks first and is greyed on the Master)
- What they act on (`Model/ChannelStripActions.swift`): a channel strip setting / patch holds the instrument, MIDI FX, Audio FX (Quick Track and Efx Rack), console (DESK) settings and input trim, not the fader, pan, mute, solo, sends, regions or automation. Paste / Load give every plug-in a fresh instance (two strips never share one) and only put an instrument or MIDI FX on tracks that take them. Effect plug-ins = Audio FX in both zones plus MIDI FX; the instrument is never removed by these. Reset Channel Strip clears effect plug-ins, sends, console, trim, pan, fader (0 dB), mute and solo; it keeps the instrument, name, colour, regions and automation. Delete removes a track, or an aux (other tracks' sends shift as with Remove Aux).
- Every item is one undo step. Items that have nothing to act on are greyed out (Paste with an empty clipboard, Remove Inactive with nothing bypassed, Remove All Sends with no sends).
- Self-test (`Tests/ChannelStripSelfTest.swift`): copy / paste with fresh instances and untouched fader, save / list / load / delete patch, switch off / on and per-plug-in undo, remove inactive / all, remove all sends, reset, delete track and aux, Master can't be deleted, one undo each. Manual check: open the menu on a track strip, an aux and the Master from both the name plate and the level window, by touch and by right-click, and run each item. Not compiled here (no Xcode).

## Tempo slider, Library drag and drop, sample preview (2026-11-03)

- Tempo (the tempo pop-up drew off the top of the screen): the BPM spot in the top bar's display is now a horizontal slider (`TempoSlider`, `UI/ShellBars.swift`). Drag left / right anywhere on it: 2 pt = 1 BPM, whole-BPM steps, 20…400; a thin bar under the number shows where the tempo sits in that range. The engine follows while you drag, letting go is one undo step. The pop-up panel (slider, ±1 / ±0.1 / ½× / 2× keys, TAP, typed entry) is removed. While the slider moves, the display keeps showing it (`setTempoLive(…, announce: false)`) instead of swapping to the "Tempo" readout, which would have hidden the slider mid-drag. VoiceOver: swipe up / down = ±1 BPM.
- Drag and drop was blocked . Causes found: (1) since the app-drawn menus, touch-and-hold on a Library row (AUv3 rows, sample folders) opens its menu at 0.5 s, and when the drag then lifted, the menu stayed open; its full-screen tap-outside layer sat over the lanes and swallowed every drop. Starting any Library drag now closes open menus (`DragPayload.dragBegan`, `UI/DAWMenu.swift`), and so does the system taking over the touch. (2) Sample drops had lost the Sample Folder's access (a URL that went through a drag loses its security scope), so the copy failed. Drags now carry the folder's bookmark and the drop opens the folder before copying (`UI/DragPayload.swift`, `SampleFolders.withAccess`). Subfolders also open through their top folder now, so their sounds list and preview. Neither 45316f8 nor 35880d9 blocked drops.
- What drags, and where it lands (`UI/DragPayload.swift`): AUv3 instruments / MIDI FX / effects, internal (stock) instruments and effects, single sounds, and whole sample folders (new). Targets: a Tracks lane (that track), the empty space under the tracks (a new track), and now the editor window too: Piano Roll (its track, at the beat under the finger), Step Sequencer (its track, at the playhead), Audio Editor (its track, at the beat under the finger), and the editor with no track / a bus (a new track). Audio dropped on a MIDI track's editor goes on a new audio track at that beat. A folder lays its sounds end to end on one audio track (the audio track it was dropped on, or a new track named after the folder), as one undo step, up to 64 sounds per drop (each is copied into the project).
- Sample Folders preview: tapping a sound now only selects it and plays it in a preview player under the list (`SamplePreview`, `SamplePreviewPanel`, `UI/SampleFoldersView.swift`): play / stop, the sound's overview with a playback cursor you drag back and forth to scrub (playback pauses under the finger and carries on when you let go), time, and a preview volume slider under it (remembered; the project's mix is untouched). Sounds are added only by dragging. The player sits in its own box under the list (no overlay) and stops when the Library closes.
- Self-test: `libraryDragAndTempoRegressions` (payload round trip with bookmark, a drag closes an open menu, folder sounds end to end, tempo slider steps and limits).
- Manual check: drag on the BPM left and right, check the number and bar follow and Undo restores it; long-press an AUv3 instrument in Browser › AUv3 Instruments, drag it onto a lane, onto empty space, and onto the Piano Roll; drag MS26 from Instruments onto the Piano Roll; in Sample Folders tap a sound (it plays, nothing is added), scrub the cursor, change the volume; drag the sound onto an audio lane and onto the Audio Editor; drag a folder onto empty space. Not compiled here (no Xcode).
- Not changed: the Browser's "Samples" and "Loops" pages are still the planned Danger Audio sound library (Milestone 4); your own sounds come from Sample Folders.
## Context menus open again (2026-11-03)

- Bug: no context menu opened anywhere (touch-and-hold or trackpad right-click). The app-drawn menus' recognisers were attached to the nearest UIKit view controller's view above an invisible probe. SwiftUI can wrap that probe in its own small container controller, so the recognisers sat on a view no touch ever reached; if the probe joined the window before its controller chain was complete they were never attached at all.
- Fix (`UI/DAWMenu.swift`): the touch-and-hold (0.5 s, one finger, still) and secondary-click recognisers now go on the window itself, which sees every touch, and are re-attached on layout if they were missed. Each presenter only answers touches on its own hierarchy (the outermost controller's view, so a sheet's menus never open the main window's and vice versa) and inside its own content. `dawHostingRoot` now returns that outermost root, which the menu buttons' popover fallback also uses.
- Unchanged: every context menu that was there is still registered: track headers (track menu), regions (region menu with Cut / Copy / Delete, Edit, Cycle, Name, Move, Trim, Audio: Match Track Tempo, Track Match, Key Detect, Detect and Match, Extract Notes / Drums, Stem Separation), lanes and the empty arrangement (Create MIDI / Pattern / Session Player Region, Paste, Select All, Select All Inside Cycle), Piano Roll notes, Quick Track cards and sends, AUv3 and sample folders, the bottom view-bar wells. The mixer had no context menu before and has none now.
- Manual check: on device, touch and hold (and right-click with a trackpad) a track header, a region, an empty lane, empty space under the tracks, a Piano Roll note, a Quick Track card and a sample folder; each opens its menu at the finger; a sheet's menus only answer inside the sheet. Not compiled here (no Xcode).

## Flat shell: old hardware look removed, no hidden cover-ups (2026-11-03)

- The old faceplate look is removed from the app; only the new palette UI stays, everything aligned, no overlays or cover-ups. Plug-in faces (Red Clip, Console E, MS26, BreakBoss, PRISM EQ and every 500-series module) are untouched.
- Removed: the screw heads (deleted `ScrewHead`, and the `screws:` option on `DAWPlatinumPlate` / `GraphitePanel`) from the top bar, track headers, fader dock and console strips; brushed-metal gradients and highlight lines on the bars; bevels, gradients, inner glows and drop shadows on panels, keys, transport keys, wells, M/S/R keys, LCD readouts and the track number column. Every shell surface is now one palette fill plus a 1 pt divider edge (`UI/Hardware.swift`, `UI/AnalogKit.swift`, `UI/ShellBars.swift`, `UI/RootView.swift`, `UI/TracksAreaView.swift`, `UI/FaderDock.swift`, `UI/ConsoleStrip.swift`). Sizes and positions are unchanged, so nothing moves.
- Hidden cover-ups fixed: SwiftUI's `clipped()` only hides overflow and still takes taps on it. Every clipped shell box now also limits its touches to its own frame: Browser, Inspector, track header rows, Tracks headers and lanes, Piano Roll, Audio Editor lanes and automation, the floating Efx Rack's contents. The bottom toast ("SAVED" etc.) no longer swallows taps under it.
- Overlays that stay on purpose (each only while it is showing): the Efx Rack window you open and move; the render progress card (blocks edits only while a bounce / freeze renders); an open menu's tap-outside-to-close layer; the ⌘ / two-finger tool pie; the selection outline on the selected track header and mixer strip.
- Manual check: every top-bar, Tracks toolbar, bottom-bar and dock key responds; track headers line up with their lanes at every header width and with automation shown; open each dock and side panel and tap controls at their edges; switch palettes and confirm no screws, gradients or glows remain outside plug-in faces. Not compiled here (no Xcode).

## Tracks toolbar taps work again (2026-11-03)

- Bug: none of the Tracks area's toolbar keys (header width, regions / automation, tools) responded. Same cause as the missing ruler below: the overflowing lanes column was centred upward and sat over the toolbar, and SwiftUI's `clipped()` only hides overflow, it still hit-tests it, so the lanes (regions, the empty drop space) took every tap meant for the toolbar.
- Fix (`UI/TracksAreaView.swift`): besides the fixed-height lanes box (below), the headers column, the lanes box and the whole arrangement area now carry `.contentShape(Rectangle())` after `clipped()`, so content scrolled or overflowing outside them can never take touches from the toolbar, the ruler or the docks.
- Manual check: tap each toolbar key above the track headers and lanes (header width, regions, automation, tool picks, +); scroll the tracks down and tap the ruler and the toolbar again; open a dock and tap its controls just under the lanes.

## Cycle ruler back in the Tracks area (2026-11-03)

- Bug: after the update the Tracks area had no cycle band, no loop points and no bar ruler. Cause: since the dock fix (cfcfba6) the lanes stack is deliberately taller than the area (tracks + a screen of empty drop space), and the lanes box used `maxHeight: .infinity`, which reports that taller size. The ruler + lanes column then overflowed, SwiftUI centred it, and the ruler (cycle band, bar numbers, locate strip) was pushed up off the top.
- Fix (`UI/TracksAreaView.swift`): the lanes box is now exactly the area's height under the ruler (top-aligned, clipped), so the ruler always sits at the top and lanes stay level with their track headers.
- Manual check: open a project with a few tracks; the yellow cycle band and bar numbers show above the lanes; drag the band's ends and body, tap it to switch Cycle on / off (top bar loop key follows), tap the lower half to move the playhead; open the Mixer / Editor dock and check clips still line up with their headers.

## Codemagic compile fixes (2026-11-03)

- Console E and Red Clip panel knobs: `knobBody` is now `@ViewBuilder` (it starts with `let`s, so Swift had no return to infer `some View` from).
- App-drawn menus: the touch-and-hold probe's `gestureRecognizerShouldBegin` is marked `override` (UIView already declares it; the same method still answers as the recognizers' delegate).
- PRISM EQ: node hit-testing no longer shadows the touch point with the patch (`let patch = shown`), so the distance uses the touch's x / y again.
- Manual check: on device, double-tap / drag a Console E and a Red Clip knob, long-press a track header for its menu, and drag a PRISM EQ node. Not compiled here (no Xcode); verified by the next Codemagic build.

## App-drawn menus (2026-11-03)

- Every menu in the app is drawn by DAWBREAKER in the current palette (`UI/DAWMenu.swift`): popover-role panel (opaque, so a red clip behind never tints it), 44 pt rows, icon column, destructive items in red, disabled items dimmed, checked items with a checkmark plus a 3 pt accent edge and the VoiceOver selected trait, a separate accent focus ring for the keyboard, Esc closes, tap outside closes, submenus slide in inside the same panel with a ‹ back row (works on narrow screens), long menus scroll, larger text widens the panel, Reduce Motion drops the animation.
- `Menu` is shadowed for the whole app module with the same initialisers, so every existing menu (top bar, project/title, key, count-in, snap, track header, track / region / arrangement submenus, Quick Track, rack slots, sends, Projects/Dub, Audio Editor Selection / Functions / Takes / view, piano roll key / scale / quantize, automation, MS26's expansion tabs, PRISM EQ's menus) uses it without changing its items. A menu inside a sheet without `.paletteScene()` shows the same panel in a popover.
- `.dawContextMenu` replaces `.contextMenu` on track headers, regions, lanes, empty arrangement space, piano roll, Quick Track cards / sends, AUv3 and sample folders, view-bar wells. Opens on touch-and-hold (one finger, 0.5 s, still) or secondary click (right-click / two-finger trackpad click), at the finger; the innermost area wins (region over lane), clips scrolled out of view (`.dawMenuClip()` on the lanes, headers, piano roll and every dock) never answer over something else; moving the finger after it opens closes it so drag-outs still work. VoiceOver: "Show menu" action on every context area and menu button.
- Stock plug-ins' own `.contextMenu` (MS26 presets, Console E memories) stay as their app wrote them (`Stock/` is ported, not hand-edited).
- Self-test: open / submenu / back / close; innermost area wins; empty lane; nothing outside; removed areas stop answering; a region scrolled under the headers doesn't steal the header's menu. Manual check added. Not compiled here (no Xcode).

## Colour palettes: Studio Black, Graphite, Midnight Blue (2026-11-03)

- Settings › Appearance › Color Palette: three named previews of the same miniature channel strips, each drawn in its own palette. The active one has a checkmark, an accent outline and the VoiceOver selected trait; keyboard focus is a separate accent ring. Tapping a preview recolours the whole workspace and the open picker at once.
- One source of truth (`UI/Palette.swift`): `PaletteStore` keeps the stable ID (`studioBlack`, `graphite`, `midnightBlue`) in the app-wide preferences (UserDefaults key `DAWBREAKER.ColorPalette.v1`, the store @AppStorage uses), restores it at launch, follows changes from other windows, and falls back to Studio Black for a new install or an unknown ID. The palette is not part of a project, so it carries across projects and windows. The app always draws dark, so the device's Light/Dark switch never overrides the choice.
- Tokens are exactly the brief's hex values (canvas, panel, popover, control, recessed well, accent; text #F3F4F6 / #B6BAC3; near-black ink on accent). `Hardware.surround / panel / panelLight / strip / rail / glass` and `Analog.graphite / graphiteDeep / navyGlass / platinum / engraving` now resolve from these roles, so every existing screen follows; literal greys in the shell, Tracks, Mixer, fader dock, Browser, Inspector, Projects, Settings, Quick Track / New Track, track and region views, Piano Roll, Audio Editor, sends, Play Surfaces, rack drawer and floating rack, plug-in window frame, progress card and tempo panel were moved onto roles. The pale platinum strips and ivory fader caps became raised charcoal (control role) with a bright index line; the bars lost their brushed grain (matte).
- Accent = navigation, selection and focus only: bottom view wells, dock grabbers, tool picks, selected strip / track / tape outlines, segmented switches, Done / Cancel, filled action keys. Not from the palette: track and region colours, Record red, Solo / Mute / Arm lamps, meter thresholds and clip red, the playhead, the orange DAWBREAKER mark, approved plug-in and tape-machine artwork (`Hardware.Art`, face files untouched apart from fixed display colours), OS file pickers, share sheets, alerts' layout and third-party AUv3 views (their container keeps the system tint).
- Every app-owned view carries `@PaletteWatch()`, so a switch re-evaluates views in place: same identity, no state reset, nothing closes, faders and selections stay, the engine and the undo history are never touched. Each sheet, popover, full-screen cover and the app's scene root get `.paletteScene()` (palette, tint, dark appearance, UIKit window tint for system menus, context menus, alerts and confirmation dialogs).
- Modal cards (progress, render) use the popover role over a 62 % black scrim. Rule recorded in `docs/DESIGN_RULES.md` › Colour palettes and in `CODE_GUIDE.md`.
- Self-test: spec hex values, Studio Black fallback for unknown / missing IDs, contrast (primary ≥ 7:1 on every surface, secondary ≥ 4.5:1 on surfaces, ink ≥ 7:1 on accent, accent ≥ 3:1 on canvas), surfaces stack dark → light, Studio Black darker than Graphite; in a real Session, cycling all three palettes saves the ID and leaves the undo history and project untouched. Three manual checks added to Settings › SELF-TEST.
- Limits: alerts and confirmation dialogs are still drawn by iOS (dark, accent tint). Menus are app-drawn now (next section). DAWBREAKER is an iPad-only target (Package.swift), so landscape iPhone is not built. Not compiled here (no Xcode); first build in Codemagic; screenshots and device checks pending.

## Audio editor (2026-11-03)

- The Editor pane (E) on an audio track is now a real audio editor (`Editors/AudioEditorView.swift`, commands in `Model/AudioEditing.swift`), laid out like a pro tablet DAW's audio track editor from the reference recording. Original look in DAWBREAKER's hardware style; no third-party art or names.
- Shows every region on the track: bar ruler with the cycle range (tap / drag to move the playhead), the region's name band (gain shown when not 0 dB), and the waveform split into left / right with an amplitude scale (100 … −100 %, or dBFS from … ›). The waveform is what plays: trim, loop, region gain and fades included; real samples when zoomed in, the peak overview when zoomed out. Pinch sideways = zoom time, pinch up/down = waveform zoom, two fingers = scroll; Follow Playhead.
- Toolbar: region view / automation view (the track's automation lane under the waveform) · Select · Trim (drag middle = move, the selection moves together; drag edges = trim, never before the file's start or past its end) · Loop (drag right to repeat) · Split (tap, or hold and slide to place the cut) · Stretch (drag the end: offline time-stretch, pitch kept, from the original file; shows ×factor while dragging) · Copy (drag = copy, ghost shows where it lands) · Snap (editor's own; Line follows zoom: 1/16 → 1/32…) · … (zoom in/out/fit, waveform zoom, follow, dBFS scale, import) · ═ full screen.
- Select mode: Select (tap to leave) · Selection ▾ (Select All, All Following of Same Track, All Following, All on Focused Track, All Inside Cycle on Focused Track, Deselect All) · Functions ▾ · Cut · Copy · Paste (at the playhead, spacing kept) · Delete. Taps toggle regions; a drag draws a time range, and Cut / Copy / Delete act on just that section (one undo step).
- Functions ▾: Edit (Undo, Redo, Duplicate, Repeat 1–8×, Mute/Unmute, Loop On/Off, Join, Bounce in Place) · Cycle (Set Cycle to Selection, Cycle On/Off, Select Inside Cycle) · Name and Color (Rename, Name by Track, Color) · Move (To Playhead, Nudge by snap / 1 bar) · Trim (Start/End to Playhead, Remove Overlaps) · Split (At Playhead, At Cycle Locators, At Selection Range) · Chords (Detect Key, Detect and Match) · Normalize Region Gain… (0 / −1 / −3 / −6 dBFS, or reset; the file is not changed) · Tempo (Match Track Tempo, Track Match).
- Keyboard with the editor focused on an audio track: Cmd-X / C / V / A and Delete act on the audio editor's selection.
- Takes and Folders (`Model/AudioTakesChords.swift`): Pack Take Folder (selected regions → one folder, last take active, every take lined up where it was recorded), choose Take 1…n / Next / Previous, Delete Active Take, Unpack to New Tracks, Flatten, Flatten and Merge. Comping: split the folder and pick a take per piece. The waveform's name band shows ⧉ active/total. A folder must be flattened before Stretch.
- Chords (`Engine/ChordDetection.swift`): Detect Chords every beat / 2 beats / bar (chroma vs. major, minor, 7, maj7, m7, dim, sus4, sus2 templates; neighbours merged), labels drawn on the waveform; Create Chord Track (MIDI region of the chords on a new track; detects first if needed); Clear Chords; Detect Key and Detect and Match stay there too.
- Stem Splitter…, Extract Notes to MIDI and Extract Drums to MIDI call the region menu's extraction (`Model/AudioExtraction.swift`); progress shows in the region's name band.
- Self-test (`Tests/AudioEditorSelfTest.swift`): snap, every Selection item, copy/paste spacing, cut + undo, range delete as one undo, trim limits, multi-region move, Loop, Repeat, Remove Overlaps, Nudge, Copy tool, Split on the grid; chords on synthetic C / Am, chord-track notes under a trim; take folder pack, take choice, comp split, unpack, flatten. Not compiled here (no Xcode); first build in Codemagic. Manual check on device: open an audio track's editor (E), try each tool and both menus, normalize a quiet region and watch the waveform grow, stretch a region and play it.

## PRISM EQ — stock parametric EQ (2026-11-03)

- New built-in audio effect **PRISM EQ** (Audio FX browser › EQ, "STOCK · BUILT IN"). Original design; no third-party code, art or names.
- DSP (`Engine/PrismEQDSP.swift`): up to 24 bands; shapes Bell, Low Shelf, High Shelf, Low Cut, High Cut, Notch, Band Pass, Tilt; cut slopes 6/12/18/24/36/48/72/96 dB/oct (Butterworth, Q adds resonance); per-band Stereo / Left / Right / Mid / Side; per-band dynamic EQ (threshold + range, cut or lift, 2:1 above threshold, global attack/release); hold-to-solo a band; global gain SCALE and OUTPUT. Zero latency.
- Real-time safety: all memory allocated in `init`/`prepare`; band settings arrive through a `tryLock` mailbox (never waits); filters are trapezoidal SVFs redesigned per 32-sample sub-block only while a band moves (or is dynamic), so drags and dynamic moves glide without zipper noise. Bands at 0 dB are skipped. No allocation, printing or UI access in `process`.
- Face (`UI/PrismEQFace.swift`): spectrum analyzer (pre / post / both, 4096-point FFT at 30 Hz, +3 dB/oct tilt), every band's curve plus the total, numbered nodes. Double-tap empty display = add band (cut/shelf/bell chosen by where you tap), drag node = frequency + gain (Q for cuts/notch/band-pass), pinch = Q, double-tap node = on/off. Band strip: shape, slope, placement, FREQ/GAIN/Q, DYNAMIC + THRESH/RANGE, HOLD SOLO, DELETE. Header: analyzer mode, display range ±3…30 dB, ATTACK, RELEASE, SCALE, OUTPUT, reset/starter menu.
- The drawn curve is computed from the exact same filter sections as the audio. State is saved per slot (`PrismPatch` JSON; older/partial patches load with defaults, values clamped).
- Self-test (`Tests/PrismEQSelfTest.swift`): fresh EQ is a wire; measured gain matches the drawn curve for every shape (±0.35 dB); cut slopes; SCALE/OUTPUT; mid/side/left placement; dynamic band cuts loud in-band signal only; solo; save round-trip; catalog + rack load. Manual check added to Settings › SELF-TEST.
- Automation (2026-11-03): every band in use offers FREQ, GAIN (gain shapes), Q and ON in the track's automation lane menu, plus OUTPUT and SCALE (`PrismParam`, ranges from `ParameterSpec`). Lanes play over the face's setting; when a lane is removed or the track's automation is OFF the face's value plays again. Automated nodes and curves move on the display. LATCH writes EQ moves while playing. The ID parser is allocation-free for the audio thread.
- Undo / redo (2026-11-03): every EQ edit lands in the project (slot state), so ⌘Z / the top-bar Undo cover the EQ: a node drag, pinch or knob turn is one step, taps / menus / add / delete one step each, labelled ("EQ band 2 gain", "Add EQ band"). Undo back past the first edit gives a flat EQ. Generic hooks for other stock plug-ins: `StockProjectState`, `StockAutomation`.
- Self-test: automation IDs round-trip, automated GAIN / FREQ / ON / OUTPUT change the sound, a removed lane hands back, lanes offer used bands only; in a real Session: add-band and drag are one undo step each, undo / redo restore the face, undo past the first edit is flat, lanes list the band with its range and name.
- Not yet: MIDI learn of EQ bands, linear-phase mode, external sidechain, M/S total curve (the total sums every band; non-stereo bands draw dashed). Not compiled here (no Xcode); first build in Codemagic.

## Archive syntax fix (2026-10-31)

- Escaped the `MidiStage.internal` case declaration in `Engine/AudioGraph.swift` with backticks.
- Manual source check: the only Swift change is the declaration; the existing `.internal(...)` references remain valid. `xcode/generate.py` copies this source into the archive build folder.
- Verification: the original file matches its Git blob and the corrected file differs by exactly those two backticks. A full Release archive and on-device testing remain pending in Codemagic because Xcode is unavailable in the editing environment.

## DSP type isolation fix (2026-10-31)

- DAW 500-series DSP helpers now use `DAWBiquad`, `DAWStereoBiquad`, `DAWOnePole` and `DAWEnvelopeFollower`, with their native module references updated. This separates them from the imported RedClip, ConsoleE and BreakBoss types while preserving the imported DSP sources.
- Manual source verification: scanned all 176 app Swift sources (excluding Package.swift); the three duplicate module-visible type names are gone and every native reference points to its DAW helper. Reversing the identifier renames reproduces the six original source files exactly, so the DSP formulas and access levels are unchanged.
- Full Xcode Release archiving and on-device audio testing remain pending in Codemagic; this editing environment has no Swift compiler or Xcode.

## Archive catalog and UI compatibility fixes (2026-10-31)

- Renamed the audio/MIDI bases' instance metadata to `moduleDescriptor` and explicitly typed all 49 static module descriptors. Factories and catalog entries keep their existing names and parameter definitions.
- Restored `Color(hex:)` in the DAW-side Red Clip adapter using the same packed sRGB conversion as the standalone theme. The imported face has 32 calls to this initializer; its missing definition also affected the reported SwiftUI gradient/button expressions.
- Renamed the DAW's private share presenter to `DAWShareSheet` to avoid BreakBoss's `ShareSheet` declaration.
- Manual source verification: all 176 app Swift sources were scanned for duplicate top-level type names, including private declarations; none remain. Both base initializers retain the `descriptor:` call label, static metadata is explicitly typed, and the Red Clip color initializer is present once.
- The full Xcode archive, including rechecking the three SwiftUI expression timeouts, remains pending in Codemagic because this editing environment has no Swift compiler or Xcode.

## Milestones (from the handoff brief, section I)

| # | Milestone | State |
|---|-----------|-------|
Updated 2026-11-03 from what the code holds. The rows further down were written at Milestone 1 and are older.

| # | Milestone | State |
|---|-----------|-------|
| 1 | Workstation shell, project/track model, transport, audio path, mixer; every track's RACK button opens its own empty eight-slot drawer | **Done** |
| 2 | Vertical slice: gain/trim, EQ, compressor, tape processor, delay/reverb with real telemetry and animation; save/restore and reorder/bypass tests | **Done**: Red Clip, Console E, MS26, BreakBoss, PRISM EQ, 500-series modules, console EQ/dynamics. |
| 3 | Instrument, MIDI and effect families from the catalogs; PIANO ROLL, STEP, LIBRARY | **Mostly done**: piano roll, BreakBoss step sequencer, internal MIDI FX, AUv3 instruments. Still to build: Library patches, loops, presets and favorites; MIDI Learn; the Inspector's transpose, velocity and limit rows. |
| 4 | Recording, editing, arrangement, AUv3 hosting, automation, rendering/export, TUNE, monitoring, Freeze/Bounce/Flatten/Commit, live mixing, recovery | **Mostly done**: MIDI and audio recording, arrangement, AUv3, automation, Bounce/Dub export, Freeze/Bounce in Place/Join in the background, MONO check, Export Mix (WAV first, MP3 with DAWBREAKER's own encoder, 2026-11-05). Still to build: the Audio Editor (fades, stretch, Flex), Tuner/TUNE, Takes/Folders. (Flashback Capture built 2026-11-05.) |
| 5 | Profiling, on-device audio and visual tests, builds and screenshots, limitations list | **In progress**: on-device testing and release prep (2026-11-03). |

## What Milestone 1 contains

| Area | State | Notes |
|------|-------|-------|
| Swift Playgrounds package, iPad only, iOS 16+ | Working | Same layout as MS26. `DAWBREAKER.swiftpm`. |
| GitHub Actions Release build | Working | `.github/workflows/build.yml`, runs on push. |
| Project model (tracks, buses, master, racks) | Working | Versioned JSON, `Model/Project.swift`. |
| Eight slots per track, start empty, ninth refused | Working | `Rack` enforces it; self-test checks it. |
| Any effect in any slot, duplicates allowed, independent instances | Working | Instance IDs are stable; chain recall mints new ones. |
| Add / replace / remove / reorder / bypass / chain bypass / reset / A-B | Working | Drawer UI + `Session`. |
| Dry/Wet on every module, latency-aligned dry path | Working | Linear law for correlated modules, equal-power otherwise. |
| Bypass click-free and time-aligned | Working | Fades the module's in-circuit gain, dry path keeps the latency delay. |
| Save / open / autosave / recovery | Working | Files › On My iPad › DAWBREAKER. |
| Undo / redo (structural edits and gestures) | Working | Whole-project snapshots, 200 deep. |
| Chain presets (.dbchain) | Working | Save/recall from the drawer's CHAIN PRESET menu. |
| Realtime engine: snapshot hand-over, mailbox, no allocation in render | Written | Needs on-device confirmation (bench harness is Milestone 5). |
| Transport: play/stop/return, tempo, loop range | Working | Position shown as bars.beats.ticks. Nothing plays yet besides test tones. |
| Mixer: strips, pan, sends A/B/C, M/S/R, long fader, LED meters | Working | Layout from mockup 01. |
| Buses A/B/C with racks and faders, post-fader sends | Working | |
| Master: VU L/R (0 VU = -18 dBFS), MONITOR, fader, rack | Working | VU ballistics are a first pass; calibration against tones is Milestone 2. |
| Meter telemetry: peak maxima across UI frames, clip latch, floor at silence | Working | One display link for everything, 60/30 Hz adaptive, stops when idle. |
| TRIM module (INPUT, OUTPUT, PAN, MONO, SWAP, PHASE L/R, output lamp) | Working | `Catalog/EffectCatalog.swift`. |
| Labelled TEST SIGNAL per track | Working | Design-preview only, off by default, amber when on. |
| Audio settings: actual sample rate / buffer, overruns, display drops | Working | Shown in ⚙. |
| Self-test at launch (debug builds) | Working | `Tests/SelfTest.swift`. |
| MIDI FX (green) and AUDIO FX (blue) keys on every track strip | Working | Green opens the MIDI chain with the instrument bar under it; blue opens the eight audio inserts with the instrument bar above. |
| Instrument slot per track (software-instrument and audio tracks) | Working | Buses and master refuse instruments. |
| MIDI FX chain: eight green slots, bypass, reorder, remove | Working (model/UI) | AUv3 MIDI processors are hosted; internal ones (ARP, CHORD, …) are Milestone 3. |
| AUv3 scan: instruments, MIDI FX, audio FX on this iPad, by company | Working | `Engine/PluginRegistry.swift`; rescans when apps are installed. |
| Left BROWSER panel (Y): INTERNAL + EXTERNAL lists, tap adds to selected track | Working | |
| Audio-effect browser categories (Amps and Pedals … Utility); MIDI categories (Arpeggiator … Velocity Processor) | Working | Internal entries listed greyed until built. |
| AUv3 audio effects hosted in rack slots (real render block, latency compensated) | Written | `Engine/AUv3Host.swift`. Needs on-device confirmation with real extensions. |
| AUv3 instruments hosted, played from external MIDI keyboards | Written | MIDI goes to the armed track's instrument, else the selected track's. |
| AUv3 MIDI processors chained before the instrument | Written, experimental | Depends on each extension implementing `midiOutputEventBlock`; verify per plug-in. |
| AUv3 state saved and restored with the project (`fullState`) | Working | Collected on SAVE. |
| AUv3 custom UI window (OPEN UI, V hides all) | Written | Shown as a sheet; one window at a time. |
| LOADING / READY / MISSING / FAILED shown on every AUv3 face | Working | A missing plug-in never pretends to be a working module. |
| Keyboard shortcuts (full list in ⚙ › Keyboard shortcuts) | Working | Keys for unbuilt features say so on screen. |
| Built-in stock plug-ins: RED CLIP (audio FX), CONSOLE E (audio FX), MS26 (instrument), BREAKBOSS (instrument, full 155 MB sample library bundled) | Written | Each is the app's own DSP, controller and face under `Stock/<Name>/`, ported by `tools/port_app.py` (colliding names prefixed; see each PORT_NOTES.md). Faces open in the plug-in window; state saved per slot/track. Needs its first compile. |
| Editors pane (E): Piano Roll Editor on MIDI tracks | Working | CPTP's roll, control for control (`Editors/PianoRoll/`), driven by the DAW transport. Scale lock, chord mode, chord stamps, generators, expression, lanes, typing keyboard (TYPING key), pinch/trackpad zoom, drag/export MIDI, presets. |
| Roll playback: each MIDI track's clip loops from song start in time with the transport | Working | Regions on a timeline (ARRANGE) are Milestone 4; until then a track plays its clip. |
| Preview synth sounds a MIDI track with no instrument | Working | Labelled; MIDI FX chain is not applied to the preview synth. |
| Record (R) into the selected MIDI track's roll from a MIDI keyboard or musical typing | Written | Arms the roll; recording runs while the transport plays. Count-in is Milestone 4. |
| Metronome (K / CLICK key) | Working | Accent on beat one; added after the master, not in any render. |
| Audio Editor (audio tracks) | Placeholder | Milestone 4 with recording. |
| ARRANGE / STEP / CLIPS / LIBRARY | Placeholder | Labelled "NOT BUILT YET", no imitation controls. |
| Record button, EXPORT | Disabled | Milestone 4. |
| Input trim knob on the strip | In inspector | The approved strip art has no trim knob; it lives behind the track name. |

## Known limitations in this commit

- Shortcut keys follow the agreed map: R record, K metronome, E editor, Cmd-X mixer, Cmd-M
  mute, Cmd-S solo, Shift-Cmd-S save, Cmd-C/V/Delete act on notes while the editor is open.
  While TYPING is on in the editor, single-letter DAW keys stand aside (they are piano keys).
- Piano roll state is saved as the roll's own JSON inside the track (`rollData`) and
  autosaved 1.5 s after the last note edit.

- AUv3 hosting has not been exercised on hardware yet. Instantiation, format negotiation
  (mono-only units are summed to stereo input), latency and `fullState` restore all need a
  pass with real extensions. Extensions that need a different sample rate or channel layout
  will report FAILED with the error text.
- AUv3 MIDI processors: chaining relies on the extension's MIDI output block being called
  during render; units that only emit MIDI through other means will not pass events on.
- Generic parameter controls for AUv3s without a custom view are Milestone 3; the window
  says so.
- Instruments without MIDI input (no keyboard, no editor yet) are silent by design.
- Sample-rate change rebuilds every processor and reloads every AUv3 (state carried over);
  there is a short gap while they reload.

- Not compiled or run on hardware yet (no Mac in the loop). The GitHub Actions build is the
  first compile. Expect first-build fixes.
- No audio sources besides the test tone: no regions, no recording, no instruments.
- Sample-rate change re-prepares processors in place on the main thread after the engine
  stops; a double-buffered re-prepare is planned.
- Telemetry can misattribute one display period right after a structural change (the
  staging arrays are re-sized before the audio thread adopts the new snapshot). Bounded,
  never crashes.
- Reorder is drag-across-slot-cards; a full long-press drag with live preview is planned.
- Nested/parallel routing inside the rack is intentionally absent until the serial rack is
  complete (brief, section C).

## Catalog matrix

Only entries with real DSP are registered in `EffectCatalog.all`. Everything else is listed
in `EffectCatalog.planned` so it shows greyed in the browser.

### Original concepts (66)

| Module | Family | DSP | Face | Telemetry | Validation |
|--------|--------|-----|------|-----------|------------|
| TRIM | Utility | Built | Built | Output peak | Self-test: gain, bypass, dry/wet, mute |
| VOLT, VECTOR, PHASE, SPECTRA, GRAIN, STRINGLAB | Synth engines | — | — | — | — |
| VAULT, CHOP, PADWORK, PULSE, SUBLINE, KITROOM | Sampling & rhythm | — | — | — | — |
| GRAND, TINES, ROTARY, CHAMBER, POCKET, VOXFORM | Keys & played | — | — | — | — |
| SCULPT, HERITAGE, PRESS, BANDPRESS, BRICK, EDGE | EQ & dynamics | — | — | — | — |
| TRANSIENT, SILENCE, SIBIL, TUNE, NOTE, SHIFT | Vocals & signal | — | — | — | — |
| SPACE, IR ROOM, ECHO, ENSEMBLE, MOTION, PULSE FX | Space & modulation | — | — | — | — |
| HEAT, REEL, AMP ROOM, FIELD, SCOPE, RACK | Color, routing, analysis | — | — | — | — |
| CHORD, ARP, MELODY, GROOVE, CONTROL, KEYMAP | MIDI (MIDI slots, not audio inserts) | — | — | — | — |
| TUNER, SPLIT, RESTORE, TEST, MASTER | Utilities & mastering | — | — | — | — |
| DESK, GLUE, FAST, GLOW, FOLLOW, VOWEL, CRUSH, OVER, SPRING, PLATE, SWEEP, FLANGE | Expansion | — | — | — | — |

### Requested reference catalog (74 names)

Retained as browsing identities. Each will map to an original implementation; the mapping
is recorded here when it exists. None are built yet.

AMPS (9): American Vintage T, British Tube Lead, Cabinet, Flexi Amp, Jazz Amp 120, Modern Tube Lead, Pre Amp, SVT Classic, Tone Control.
CHANNEL STRIP (4+2): Channel Strip, EQ 81, EQ Comp, EQ-PA, GSR Channel, Modern Channel.
DELAY (3): Digital Delay, Reverb Delay, Tape Echo.
DISTORTION (5): Crusher, Distortion, Lo-Fi, Overdrive, Overscream.
DYNAMICS (8): Black 76, British Dynamics, Bus Compressor, Compressor, De-Esser, Limiter, Model 670, White 2A.
EQ (4): British EQ, EQ PG, Parametric EQ, Vintage EQ-1A.
FILTER (10): Env Filter, Filter Formant, Filter Phaser, Filter-C, Filter-M, Filter-O, Filter-R, LFO Filter, Multi Filter, Wah 47.
MODULATION (17): AM Modulator, AutoPan, Chorus, Chorus C1, Electric Flanger, Ensemble, Env Flanger, Flanger, FM Modulator, Multi Chorus, Opto Tremolo, Phaser, Rotary Speaker, Slicer, Small Phazer, Tremolo, Uni-V.
REVERB (9): Ambience, ConvoRoom, Digital Reverb, Hall Reverb, Inverse Reverb, Plate Reverb, Room Reverb, Spring Reverb, Stereo Imager.
SATURATION (3): Phonograph, Saturator-X, Tape Cassette.

These names describe requested effects, not third-party code. No exact hardware emulation is
claimed anywhere.


## 2026-10-31 — Logic Pro for iPad layout, Tracks Area, Play Surface

- Shell now follows Logic Pro for iPad: control bar with LCD, Browser on the left (sections:
  DANGER AUDIO SOUNDS / PLUG-INS / YOUR SOUNDS; patch, loop, sample, preset, pattern and
  favorites pages are honest NOT BUILT YET placeholders — only the three plug-in pages are live),
  Tracks Area as the main screen, bottom pane slides up as Editor (E), Play Surface (P) or Mixer (M),
  inspector strip + plug-in cards (MIDI FX | instrument | Audio FX) when none of those is open.
- Tracks Area: Logic-style track headers (number cell in track colour, power, M, S, I, volume slider,
  instrument icon), toolbar with tool matrix (select / Trim / loop / scissors / stretch*), Snap menu,
  region menu, pinch zoom + two-finger scroll. *Stretch (Flex Time) built 2026-11-05: see "Audio time-stretch, Follow Tempo…" at the top.
- Regions: audio regions decoded into memory and mixed in the realtime render (no allocation on the
  audio thread); MIDI regions drive the track's roll. Drag / trim / loop / split work with the tools.
- Play Surface (P): multi-touch on-screen keyboard feeding the selected MIDI track's roll engine, so
  scale lock, typing keyboard and recording behave exactly like the Piano Roll's keyboard column.
- Shortcuts remapped on request: M mixer, S solo, P play surface, E editor, Cmd-M mute, Cmd-X cut.
- Not compiled since these changes: run the Codemagic "DAWBREAKER build check" and send the errors.
- Step Sequencer is no longer a DAW page. It is BreakBoss's editor: a track with BreakBoss as its
  instrument gets PIANO ROLL / STEP SEQUENCER tabs in the Editor pane (E), and loading BreakBoss from
  the Browser asks "Open Step Sequencer / Open BreakBoss". CLIPS/STEP pages removed from code.
- Left panel is Logic's: Y opens the Browser, I opens the Track Inspector (General / More / Channel
  sections) in the same panel; one at a time. E is the editor for every track type and resizes with the
  grabber. Inspector rows not yet wired (MIDI channels, delay, transpose, limits, freeze) say NOT BUILT.

## 2026-10-31 (later) — Own piano roll, MIDI engine, key host, drag & drop

- CPTP port removed. DAWBREAKER now has its own MIDI track player (`Engine/MidiTrackPlayer.swift`):
  regions own their notes (`Region.notes`), a per-snapshot immutable plan is walked on the audio
  thread with sample-accurate note on/off, seek/stop release every note, live input goes through
  Scale Lock and is recorded (R) into a region on the armed track while playing.
- `Editors/PianoRollView.swift`: scale highlighting (key + scale from the project's key), Scale Lock,
  ghost notes (other regions/tracks), tap to add, drag to move, tail drag to resize, lasso, double-tap
  delete, keyboard column plays the track, pinch zoom, two-finger scroll (up / down through the pitches, over the keys too), snap menu, velocity.
  Not carried over from CPTP: chord stamps, style generator, MIDI file drag-out (rebuild on request). Chord stamps were rebuilt on 2026-11-04 as the piano roll's Stamp Chord tool.
- `UI/KeyHost.swift`: UIKit key commands replace hidden SwiftUI buttons (shortcuts now reliable);
  typing keyboard (A–' / W–P, Z/X octave, C/V velocity) feeds the MIDI input ring when the Play
  Surface is open or the editor's TYPING is on; all shortcuts stand aside while the Play Surface is open.
- Delete removes whatever is selected: notes in the editor, else the selected region, else the track.
- Cycle bar on the ruler: drag ends to resize, body to move, tap to toggle; bar numbers on the ruler.
- Fresh projects open with no tracks. + menu offers Audio / MIDI / stock instruments / every AUv3
  instrument on the iPad; Browser rows drag onto a lane (loads onto that track) or empty space (new track).
- Metronome moved up beside the transport.
- Track header column resizes (drag the divider; narrow = number, name, icon only). B opens the
  plug-in area (track quick access); X also opens the mixer; V opens the Inspector's fader section;
  Shift-V hides plug-in windows. Smart Controls is a labelled NOT BUILT key for now.
- Shortcut map now: M mute, S solo, X mixer, B plug-in area, V fader, E editor, Y browser, I inspector, P play surface.

## 2026-10-31 (evening) — Stock 500-series effects, internal MIDI FX, audio recording, bounce

- Audio effects (Catalog/Modules, all real DSP, generic 500-series face from the parameter map):
  AMP ROOM · ECHO · TAPE ECHO · EDGE · HEAT · OVER · CRUSH · PRESS · GLUE · FAST · GLOW · BANDPRESS ·
  BRICK · TRANSIENT · SILENCE · SIBIL · DESK · MASTER · SCULPT · HERITAGE · FOLLOW · VOWEL · FIELD ·
  ENSEMBLE · MOTION · SWEEP · FLANGE · PULSE FX · NOTE · SHIFT · SPACE · PLATE · SPRING · TRIM · SPLIT · TEST.
  Also TUNE (vocal pitch correction: YIN tracker + grain shifter, key-locked) and TUNER. REEL (tape machine, reels turn with the transport), SCOPE (wave / spectrum / Lissajous from a lock-free buffer) and VOXFORM (formant shift via paired long/short grain shifts) added. Still planned: IR ROOM (needs impulse responses), RESTORE (noise reduction).
- MIDI FX (green slots, internal, sample-accurate): ARP · CHORD · CONTROL · REPEAT · GROOVE · KEYMAP · VELOCITY.
  SCRIPT stays planned (no scripting engine in the realtime path).
- Audio recording: arm an audio track (R on the header, or R key with it selected) → mic permission →
  input monitors through the track's rack; while the transport records, the take is written to
  Documents/Audio and lands as a region on every armed audio track.
- Bounce: the share key in the control bar renders the song offline (all tracks, racks, buses, master
  rack) to a 24-bit WAV in Documents/Bounces and opens the share sheet.
- Sample Folders page: add folders from Files (bookmarked), browse audio, tap or drag onto tracks.
- MS26 runs in plug-in mode inside the DAW (no built-in keyboard; the Play Surface plays it).

## 2026-10-31 (night) — Automation, IR ROOM, RESTORE, console materials

- Automation: lanes per track (VOLUME, PAN, SENDS, every module knob and Dry/Wet), READ / LATCH / OFF,
  evaluated per block on the audio thread from an immutable plan; LATCH writes what you touch while
  playing. Tracks Area automation view (toolbar toggle) with point add / drag / double-tap delete.
  The step-view toggle is gone from the Tracks Area.
- IR ROOM: real partitioned FFT convolution (Accelerate), four synthesised spaces. RESTORE: STFT
  spectral subtraction with a LEARN noise print. The catalog's planned list is now empty.
- Console materials: brushed-metal rails with screws, chunky bevelled key caps, amber-lit LCD glass,
  anodized track headers. Same layout as approved; only the surfaces changed.
- Known: a mixer fader does not move while READ automation drives it (the lane shows the curve).

## 2026-10-31 (morning) — Analog handoff: locked approved faceplates; piano roll keys

- DAWBREAKER_Analog_Claude_Handoff.pdf received (eight workspace states, locked FX faces, analog shell).
- The 16 modules with approved art (DESK, GLUE, FAST, GLOW, SCULPT, PRESS, SIBIL, SPACE, FOLLOW, VOWEL,
  CRUSH, OVER, SPRING, PLATE, SWEEP, FLANGE) now draw their approved panel 1:1 (Resources/FXFaces, cut
  from the four sheets, printed needles inpainted) with live controls placed over the printed ones:
  knob caps rotate as the original art, lit keys glow, needles swing from telemetry with ballistics,
  SIBIL's GR LEDs, CRUSH's kHz display and SPACE/PLATE decay pointers are live. Their DSP was rewritten
  to the exact printed control sets. Generic 500-series face only for modules without approved art
  (listed as art pending): AMP ROOM, ECHO, TAPE ECHO, EDGE, HEAT, BANDPRESS, BRICK, TRANSIENT, SILENCE,
  MASTER, HERITAGE, FIELD, ENSEMBLE, MOTION, PULSE FX, NOTE, SHIFT, TUNE, VOXFORM, IR ROOM, REEL, SCOPE,
  RESTORE, TRIM, SPLIT, TEST, TUNER.
- Knob hit-boxes on approved faces are aligned by eye to the art; needs on-device checking.
- Piano roll: ↑/↓ = ±1 semitone (next in-key note when Scale Lock is on), Shift-↑/↓ = ±octave, Cmd-A
  select all, Cmd-C/V/X; drawn and pasted notes land in key with Scale Lock on. Arrows no longer stand
  aside during musical typing.
- Not yet done from the analog handoff: the eight workspace states' shell changes (seven-icon bottom
  bar, project name / back to All Projects, Settings gear, Fader dock, Inspector quantize, SSL-style
  mixer strips with built-in EQ/dynamics, SEND 1/2 returns, clip preview tiles, Audio Editor tools).
- Sends work like Logic: up to eight aux returns (new projects start with SEND 1 and SEND 2, racks
  empty), per-channel send level and PRE/POST (pre = after the rack, before the fader; a muted channel
  sends nothing), Plug-ins dock → Sends tab with + NEW AUX, SEND TO NEW AUX, rename/remove, each
  aux's return level/mute and its AUDIO FX rack (opens the aux's rack in the Mixer). Sends are
  automatable (SEND 1…n).
- AUv3: the scanner no longer drops units that lack the v3 flag in the scan results (that flag is
  not reliable on iOS); Apple's built-in units are excluded by manufacturer instead. Browser has
  "AUDIO UNITS ON THIS IPAD" with AUv3 Instruments / MIDI FX / Effects in manufacturer folders; the
  Plug-ins dock's instrument slot has Logic's menu (Danger Audio, then AUv3 Instruments → maker).
- Older projects and autosaves now decode even when fields were added since they were saved.

## 2026-10-31 (late morning) — Analog shell from the handoff mockups, docks, console strips

- Shell rebuilt to the handoff: top bar = project name / ALL PROJECTS (title menu: Save, New, Bounce,
  Undo/Redo) · one transport (rewind, to start, stop, green play, red record, fast-forward, amber
  cycle) · navy LCD (009:01:000, BPM, signature, key) · metronome · COUNT IN lamp (one bar of click
  before the downbeat when armed; nothing records before the downbeat) · Settings gear.
  Bottom = exactly seven metal wells: Browser / Fader / Inspector · Editors / Plug-ins / Mixer · Play Surfaces.
- Docks are independent and can all be open together: Mixer, Editor, Plug-ins, Play Surfaces stack under
  Tracks, each with its own drag bar (drag to resize, double-tap or ✕ to close); Tracks keeps ≥ 120 pt and
  docks scale down to fit. Left panel (Browser/Inspector) resizes with its grabber; Fader dock (V) is the
  approved narrow dark strip (S, M, pan, R, ivory-cap fader with brushed-silver inset, meter, value).
- Track headers: expanded platinum (number column, name, M S R, IN, horizontal ivory fader with scale,
  colour pan knob, LED meter, RACK n/8) and compact; list icon / grabber switches. Regions are solid
  track colour with light waveforms/notes; audio blue, MIDI green by default.
- Mixer: slim E-series strips (name, clip tile → opens that region's editor, RACK / AUDIO EFX n/8, trim,
  HPF, COMP + COMP/GATE lamps, DYN = full approved DESK face for the channel, HF/HMF/LMF/LF colour gain +
  frequency knobs, AUX 1/2, pan, READ/LATCH/OFF, M S R, long fader, LED meters, exact level), aux returns
  left of the master, master with L/R VU, peak meters, output, MONITOR, DIM. Rack drawer sits ABOVE the
  strips with its own drag bar; module faces size to the drawer.
- Built-in console processing per channel (DESK DSP) after the input trim and before the 8 inserts;
  skipped while neutral; GR to the strip lamps.
- Meters: PRE / POST fader switch for every channel meter (Mixer header), remembered.
- Rack: hold a loaded slot ~0.35 s → cards wiggle → drag to reorder; DONE ends it. Card menu moved to ⋯.
- AUv3 scan: added AudioComponentFindNext fallback when the manager returns nothing.
- Not built yet: MONO check on master, Inspector quantize, Audio Editor fades/stretch/Flex tools.

## 2026-10-31 (midday) — Logic-style dock order, gear faces with animation, factory chains

- Dock order now matches Logic for iPad: Tracks · Editor · Plug-ins · Play Surfaces · Mixer. The
  Mixer is always last, sitting on the bottom buttons; strips are pinned to the bottom and open
  scrolled to the bottom (names, M/S, faders first; EQ/dynamics/sends appear as the dock grows).
  The FX rack opens above the strips and adds its own height to the mixer dock.
- The open FX rack follows the selected track. Each track keeps its own chain and every module
  instance keeps its own saved parameters (stored in the project per slot).
- Gear faces (UI/GearFaces.swift): every audio module without approved art now has its own
  hardware plate (painted or brushed metal, screws, engraved name, its own knob family:
  chicken-head, fluted, knurled silver, bakelite, colour caps) and a working window:
  REEL open reels (ω = tape speed / pack radius, 7½/15/30 IPS, motor ease, phase kept per
  instance) or a turning record at 33⅓/45/78 RPM in VINYL mode; TAPE ECHO loop + capstan whose
  speed follows the delay time, heads lit by the echo's own output; HEAT/AMP ROOM tube glow from
  drive + output; ENSEMBLE/MOTION LFO trace at the real rate (tempo sync aware); ECHO tap lamps at
  the real times; SILENCE gate lamp from real gate gain; PULSE FX steps from song position; EDGE
  transfer curve; TRANSIENT envelope; IR ROOM decay; FIELD width; TUNE/TUNER pitch; SCOPE/TEST
  scope; VU or GR needles on dynamics. Reduce Motion stops the mechanics, meters keep working.
- REEL gained TYPE: TAPE / VINYL (appended parameter; old projects default to TAPE). Vinyl voicing:
  rumble high-pass, narrower top, wow once per revolution, crackle from the HISS control.
- Factory chain presets (Catalog/FactoryChains.swift), in the rack's CHAIN PRESET menu by folder:
  Vocals (Rock FET→Opto, 60s Soul Program EQ + Plate, Hip-Hop Lead, R&B Silky Air, Lo-Fi Telephone),
  Drums (Parallel Smash bus, Kick & Snare Punch, Crushed Room, 808 Heat & Glue), Bass (DI Opto + Tape,
  Grit Amp), Guitar & Keys (Amp + Spring, Lead Stack & Echo, Vintage Ensemble, Dusty Vinyl),
  Mix Bus & Master (British Console bus, Tape & Program EQ, Analog Finish, Loud & Clean),
  FX Sends (Vocal Plate, Dub Echo, Big Hall). Values are filtered and clamped per module.
- Gear voicing targets (families, not claimed clones): GLUE = VCA bus comp, FAST = FET, GLOW = opto
  (two-stage release), PRESS = VCA, HERITAGE = passive program EQ (boost/atten trick, transformer),
  DESK = console strip, REEL/HEAT/TAPE ECHO = tape, PLATE/SPRING = plate and spring tanks,
  AMP ROOM = tube amp + cabs.
- Not compiled since 5a53510 — needs a Codemagic build check.

## 2026-10-31 (afternoon) — keys everywhere, AUv3 entitlement, full-screen plug-ins, fitted mixer

- Hardware keys work on every screen: shortcuts also arrive through the GameController keyboard,
  so Space/Return and the window keys work inside full-screen plug-in windows and sheets; one press
  arriving by two paths counts once. Text fields keep their typing.
- AUv3 discovery: iOS hides AUv3 extensions from hosts without Inter-App Audio. Added
  xcode/DAWBREAKER.entitlements (inter-app-audio), the archive is ad-hoc signed with it before export,
  and the TestFlight workflow turns INTER_APP_AUDIO on for the App ID through the API (also before the
  fallback profile is made). Needs a TestFlight build to verify on device.
- Plug-in windows (AUv3 interfaces and Danger Audio pages) open full screen.
- + menu: "Stereo Out (master track)" shows the master as the last track (fader, mute, master automation).
- Mixer strips and master scale to fit the dock height (Logic-style); sideways scrolling for many tracks.
- Plug-ins dock tiles carry the module's first three knobs; double-tap for the full interface.
- Trackpad: two-finger scroll pans the Tracks area and piano roll, ⌘/⌥-scroll zooms time (⇧ for
  height), trackpad pinch zooms (⇧-pinch for height).
- Open: "no audio" not reproduced here; needs a device report (does the metronome click?).

## 2026-10-31 (afternoon) — Record button, count-in, playhead drag

- Record (button / R) now starts a take, Logic-style: from the cycle start when Cycle is on, else
  from the start of the selected clip on the track, else from the playhead. COUNT IN clicks one bar
  first (even with the metronome off) and nothing from the count-in is kept (engine record threshold
  for audio and MIDI). Record again, Stop or Space ends the take; audio becomes a TAKE n clip.
- Track R buttons only arm (input live for audio); arming alone no longer records on Play.
- The playhead has a grab head in the ruler; drag it (or the line) to move it, snapped to the grid.

## 2026-10-31 (evening) — Projects menu (reel deck), Dubbing, cycle restart

- PROJECTS (‹ in the top bar / All Projects… / ⌘O) is the approved reel-to-reel menu: tape list with
  search, RECENT/NAME/BPM sort, ⋯ (Open, Dub, Rename, Duplicate, Delete), NEW TAPE, NEW PROJECT, IMPORT
  (.dawbreaker from Files). Tapping a tape loads it onto the deck; PREVIEW rewind/stop/play drive the real
  engine; L/R VUs read the master; TAPE COUNTER shows the song position, RESET returns to the start;
  OPEN PROJECT goes to the arrangement.
- Reel animation from the DAWBREAKER Reel Animation package (UI/TapeReels.swift): Core Animation rotors over
  the TapeDeckPlate art (cropped from the approved mockup), measured axle pivot, fixed caps/rims/tape path,
  tape-pack radii from the song position, exponential run-up/coast, phase kept across Play/Stop, display link
  only while moving and visible, Reduce Motion and scene activity honoured. The left reel carries the
  selected project's paper label and turns with it.
- Dubbing (Engine/DubEncoder.swift): renders the mix and encodes WAV / AIFF / CAF (24-bit), ALAC, AAC (.aac),
  M4A, MP4A (.mp4), M4R (ringtone, first 40 s), M4B; files go to Documents/Dubs and open in the share sheet.
  MP3 is built now (DAWBREAKER's own encoder, 2026-11-05, see "Export Mix" at the top). M4P is gone from the
  list: it is Apple's DRM store format and no app can write it.
- Space with Cycle on always restarts from the cycle's first bar; with Cycle off it resumes where it paused.

## 500-series faces (from DAWBREAKER_500_Series_Complete_PNGs) — WRITTEN, NOT BUILT
- 35 panels added as `Resources/FXFaces/fxface_*.jpg` (793×1983). The 16 earlier approved faces are untouched.
- `UI/ApprovedFaces500.swift`: 34 layouts. Every knob, key and switch is bound to the module's existing parameter ID (all IDs checked against the catalog).
- Needles (BANDPRESS, BRICK) follow real gain reduction; TUNER's needle follows real cents.
- `UI/FaceExtras.swift` live displays:
  - SILENCE: gate lamp.
  - PULSE FX: 16 step keys from the real pattern and song position.
  - TUNE and TUNER: note readouts.
  - SCOPE: live trace.
  - TAPE ECHO: spools and rollers.
  - REEL: reels (TAPE mode) or turning record (VINYL mode).
  - Motion stops when nothing is running and under Reduce Motion.
- Internal MIDI FX faces are in the MIDI rack. TRIM uses its new face. Bay widths follow each face's aspect ratio.
- Unverified: compile on Codemagic and on-device alignment of the overlays.

## AUv3 app icons in the browser — WRITTEN, NOT BUILT
- Browser → AUv3 Instruments / MIDI FX / Effects: each developer folder shows that developer's app icon, and each plug-in row shows its own app icon (from the system's Audio Unit registry; cached across rescans). A plain folder/symbol shows only when an app supplies no icon.

## Crash fix: adding an AUv3 (stack overflow) — WRITTEN, NOT BUILT
- Crash log 2026-10-31 23:24 (EXC_BAD_ACCESS, stack guard, main thread, endless recursion from a button tap).
- Cause: loading a unit reported `.loading` immediately; that rebuilt the engine graph before the new unit was registered, so the rebuild created and loaded another unit, which rebuilt again, forever.
- Fix (`AudioEngine.unit(for:…)`): register the unit before loading; ignore `.loading`; rebuild only when a load finishes, on the next run-loop turn.

## Clip timing, cycle range, rack drawer layout — WRITTEN, NOT BUILT
- Clips play where they're moved: a drag changed the project on screen only, and its final edit compared against the already-moved copy, saw no change, and never rebuilt the engine (or added an undo step). Drags (move / trim / loop) now remember the project from before the drag (`Session.liveEdit` / `edit`), so the engine always gets the drop.
- Same bug fixed for dragging the cycle range: the engine kept the old cycle start, so Play/Space with Cycle on jumped back to the wrong bar.
- Rack drawer: the slot-card row, the instrument bar and the SIGNAL FLOW / ADD EFFECT line are removed. The module faces now fill the drawer's full height (height taken from the space left; width follows each face's proportions). Empty bays (+ SLOT n) add a module, ◀ ▶ reorders, the instrument lives on the Plug-ins pane.

## Frozen playhead / dead meters — WRITTEN, NOT BUILT
- Cause: `DisplayClock` stopped its display link after ~3 s of silence while stopped, and nothing on the transport path (Space, Play button, keyboard) woke it, so playback ran with the playhead and every meter frozen.
- Fix: when idle it now drops to 10 Hz instead of stopping, and returns to full rate on the first tick that sees playback or signal (or on `wake()`).

## Logic-style dock layout + plug-in windows in the dock — WRITTEN, NOT BUILT
- Order top → bottom: Tracks · Editor · Plug-ins · Mixer · bottom button rail · Play Surfaces (always at the very bottom, under the rail).
- All docks can be open together; each resizes from its drag bar, and the column shrinks the others to make room (no overlapping).
- Plug-in windows (AUv3 instruments/effects, BreakBoss, MS26, modules) no longer cover the whole screen: they open in the Plug-ins dock, which grows to 560 pt by default and resizes like any dock; ‹ PLUG-INS returns to the plug-in cards. Module faces scale to the window height.

## Console E — DAWBREAKER 500-series faceplate — WRITTEN, NOT BUILT
- New art `Resources/FXFaces/fxface_consolee.jpg` (793 × 1983, the panel art with the printed fader cap lifted out) + `fxface_consolee_cap.png`.
- `Stock/ConsoleEPanelFace.swift`: every control bound to Console E's own `StripModel` (presets, A/B, undo and saved state unchanged; the Console E app and its AUv3 keep their own face).
  - 21 knobs (cut from the art, turned along each printed scale; HPF/LPF have an OUT detent); double-tap resets.
  - 20 keys incl. BROWN 02 / BLACK 242 and meter IN / OUT pairs; 9 status lamps.
  - GATE / COMP reduction LEDs, HEADROOM, L / R 10-LED ladders with clip, PK dBFS readouts (from the DSP meter mailbox, 30 Hz).
  - Output fader: the cap slides along the printed −24…+12 scale (down to −48 at the bottom).
- Shown in the plug-in window and directly in the rack bay (bay width follows the panel's proportions).

## MIDI recording fixes — WRITTEN, NOT BUILT
- Recorded notes re-firing / choking the held note: the player kept its event INDEX when the plan was rebuilt (every recorded note rebuilds it), so after an insert it replayed events already played. It now re-seeks by beat whenever the plan changes while playing.
- First note of the take lost: note-ons a hair before the record start (end of the count-in) were dropped. Notes up to one beat early are now kept and placed on the start beat; earlier count-in playing is still ignored.

## Self-test button + regression checks + hold-to-reorder — WRITTEN, NOT BUILT
- Settings › SELF-TEST › RUN SELF-TEST runs every automatic check in any build (TestFlight included) and shows "ALL n CHECKS PASSED" or each failure, plus the list of things to check by hand on the iPad. Debug builds still run it at launch.
- Uses a throwaway folder (`ProjectStore(root:)`) so it never touches real projects or autosaves.
- Regression checks added (prefix "R"), one per bug fixed tonight:
  - MIDI: a rebuilt plan mid-play replays nothing and cuts nothing; a note just before the downbeat is kept on beat 1; count-in playing isn't recorded.
  - Clips: a dragged clip plays where dropped; undo puts it back.
  - Cycle: a dragged range reaches the engine.
  - AUv3: one unit registered and reused (no load loop).
  - Docks: a plug-in window opens in / closes from the Plug-ins dock.
  - Console E: all 21 knob scales round-trip, HPF OUT detent, fader mapping, 21 knobs + 20 keys wired; in a TRIM(−6 dB) → Console E chain, IN reads −6 dB and OUT matches at default.
  - Rack: reordering moves the module with its settings.
- Hand checks listed in Settings: frozen playhead/meters, dock layout, plug-in window, Console E alignment, MIDI take feel, AUv3 add, hold-to-reorder.
- Hold-to-reorder is back in the rack: hold the ◀ n ▶ bar over a face → faces wiggle → drag by the bar → DONE.
- Not done yet: Codemagic running the self-test automatically (needs a simulator test step).

## Red Clip — DAWBREAKER 500-series faceplate — WRITTEN, NOT BUILT
- Art `Resources/FXFaces/fxface_redclip.jpg` (793 × 1983). `Stock/RedClipPanelFace.swift`, bound to Red Clip's own RCParamStore (presets, A/B, undo, LINK, saved state unchanged; the app and its AUv3 keep their face).
- 8 knobs (INPUT, CEILING, OUTPUT, WET, DRY, RED, FIRE, BROIL) cut from the art and turned ±135°; WET/DRY follow LINKED/UNLINKED; double-tap resets. Live value readouts under each.
- 17 keys: LINKED/UNLINKED, RED MODERN/CLASSIC, UNITY GAIN, BOX TONE ×3, DELTA, CLIP MODE ×3, OVERSAMPLING ×3, LINK, BYPASS.
- Screen = Red Clip's own live waveform screen; IN/OUT L/R LED ladders on the printed scale; CLIP dB readout from the clipper's reduction.
- Decisions: DRIVE has no knob and keeps its value; CEILING spans the full −36…0 dB.
- Shown in the rack bay and the plug-in window. Self-test: knob round-trips, ceiling range, keys wired, LED scale, linked WET/DRY, and a 0 dBFS tone through Red Clip in a rack stays under the ceiling.

## Plug-in window full screen — WRITTEN, NOT BUILT
- Plug-in windows still open in the Plug-ins dock. ⤢ in the window header takes it full screen; ⤡ brings it back; ‹ PLUG-INS closes it from either place.
- While full screen, the dock shows "PLUG-IN IS FULL SCREEN · BRING IT BACK HERE" (an AUv3's own view can only be shown in one place; the host hands it over both ways).
- Self-test: ⤢ / ⤡ / close checks added; hand check updated.

## Left side panels + arrangement always visible — WRITTEN, NOT BUILT
- Library/Browser (Y), Inspector (I) and Fader/VU (V) slide out from the left side by side and can all be open at once (was one panel at a time).
- Together they never exceed 45 % of the screen width; if they would, they shrink in proportion (minimums 180 / 170 pt); dragging a panel wider stops at the limit. The Tracks area keeps the rest.
- Centre column keeps the Tracks area at ≥ 150 pt tall with every dock open; Play Surfaces is capped at 30 % of the screen height.
- Self-test: all three open together; 45 % limit at 1024 / 1180 / 1366 pt; drag clamp. Hand checks updated.

## Shared borders (Logic docking model) — WRITTEN, NOT BUILT
- Lower docks (Editor · Plug-ins · Mixer): each drag bar is the border with the window directly above it; dragging trades height between those two only (one grows exactly as the other shrinks), stopping at either one's 120 pt minimum. The top bar borders the Tracks area, which takes the rest.
- Left side: the Library | Inspector border trades width between them; the border next to the Tracks area sets that panel's width (within the 45 % limit).
- Self-test: border trade, minimum stop and conserved total, Library | Inspector trade.
- Decision (A): Play Surfaces and the button rail run the full screen width along the bottom, under the Library / Inspector; Play Surfaces stays below the rail. (Already how it's built; no code change.)

## Build fix (Codemagic log 2026-11-01 07:27) — FIXED, NOT YET REBUILT
- First real compile of tonight's work: 6 errors, all in `Tests/SelfTest.swift` (Red Clip self-test calling Red Clip's main-thread face model from a non-main-actor function). Every other file compiled.
- Fix: the self-test entry points and regression checks are `@MainActor`; the launch run and the Settings button enter through `MainActor.assumeIsolated`.

## Library / Inspector share one spot — WRITTEN, NOT BUILT
- Library and Inspector take turns in one spot on the left: opening one replaces the other. Fader/VU still opens beside it. 45 % width limit unchanged.
- Self-test updated: Inspector replaces Library and back (Fader stays), width limit, drag clamp.

## Logic window sizes + launch on Projects — WRITTEN, NOT BUILT
- Measured from two Logic Pro for iPad recordings (13-inch, 1024 pt tall): Editor / Mixer / plug-in window open at 564 pt; the B strip is slim at 216 pt and keeps its size; Play Surfaces 364 pt alone, ~316 pt (31 % of the screen) with another window open; when windows compete the Tracks area gives way first (down to one row, 64 pt), then the big windows share the rest in proportion.
- `Session.dockLayout(column:)` / `playSurfaceHeight(screen:)` implement it; docks slide up from the bottom and back down (0.25 s).
- DAWBREAKER now opens on the Projects page (tapes). If there is unsaved work to recover, that prompt comes first; Start fresh then goes to the Projects page (NEW PROJECT is there).
- Self-test: Mixer alone 564, Play Surface 364 → ≤ 318 with Mixer, Editor + Mixer share equally with Tracks at one row, B stays 216.

## Recorded MIDI cut short on playback — FIXED, NOT BUILT
- From a test recording (2026-11-01 18:02): notes sound right while played live, then play back cut short.
- Cause: `MidiTrackPlayer` decided "seek / loop wrap" by comparing the block's start beat with the previous block's end beat (two Doubles computed different ways). They differ by rounding in ~35–55 % of blocks (measured: 7035 / 20000 at 48 kHz, 120 BPM), and each mismatch released every sounding plan note and skipped past notes already started — so recorded notes stopped a few milliseconds in. Live notes weren't affected.
- Fix: `HostTiming.frame` carries the exact timeline frame; the player compares whole frames.
- Self-test: a note held 8 beats at 97 BPM / 48 kHz in 256-frame blocks (beat worked out like the engine does) must play once with no early note-off.

## Piano roll: notes couldn't be grabbed to move — FIXED, NOT BUILT
- Cause: the row → pitch mapping rounded down, so every touch / click inside a note's row resolved to the row BELOW. Pressing a (selected) note missed it, started a selection box and cleared the selection; tapping empty grid also drew the new note one row low. The keyboard column had a related offset after fractional scrolling.
- Fix: `RollGeometry.pitch(forY:)` (rounds up; row p spans its own top to top + height), used by the grid and the keyboard column.
- Behaviour now (finger, trackpad click-drag, mouse click-drag): drag a note's body → moves it, or the whole selection if it's selected, on the snap; drag its right edge → length; drag empty grid → selection box; tap empty grid → note under the finger.
- Self-test: touches inside a row resolve to that row at several scroll positions.

## Tools: Pointer primary + ⌘ tool bubble + Marquee / Pencil / Scissors / Fade — WRITTEN, NOT BUILT
- Decisions: build Fade (audio fades) too; Tracks area AND piano roll; each window remembers its own ⌘ tool; touch uses a two-finger touch-and-hold bubble.
- Pointer is the default everywhere (select, move, trim corners; ⌥-drag copies a region / notes).
- Hold ⌘ alone (~0.35 s) over the Tracks area or the piano roll → a bubble by the pointer: Marquee · Pencil · Scissors · Fade (Fade: Tracks area only). ⌘-click/drag uses the picked tool; letting go of ⌘ → Pointer. Any other key with ⌘ (⌘Z…) cancels the bubble. Defaults: Marquee (Tracks), Pencil (piano roll).
- Touch: two fingers held still ~0.45 s → the same bubble plus POINTER; the pick stays on for touch until POINTER is picked.
- Marquee: drag a time range (across tracks in the Tracks area); click plays just that section then stops; double-click cuts the regions (or notes) at its edges and selects the section.
- Pencil: Tracks area — tap = new 1-bar empty region, drag = region as long as the drag (MIDI or audio by track). Piano roll — tap/drag draws a note (drag = length); Pointer taps on empty grid now just deselect.
- Scissors: cuts a region (Tracks) or a note (piano roll) where clicked, on the snap.
- Fade: drag in from an audio region's left half (fade-in) or right half (fade-out); equal-power curves drawn on the region and played by the engine (`RegionPlay.fadeGain`); cuts keep each fade with its own piece; saved in the project (`fadeInBeats` / `fadeOutBeats`, older projects load with none).
- KeyHost tracks ⌘ / ⌥ on every screen (GameController + UIKit); they reset if the app goes to the background.
- Self-test: default Pointer, ⌘ tool per window, bubble picks, touch pick stays and resets, Marquee cut keeps fades on the right pieces, ⌥ copy, Pencil region, fade clamp, fade gain curve, Scissors on a note, piano-roll Marquee cut + select.

## Context menus, P key, zoom grid — WRITTEN, NOT BUILT
- Right-click / two-finger click or tap / touch-and-hold (SwiftUI context menus: all three):
  - Region: Cut · Copy · Delete row; Edit (Paste at Playhead, Duplicate); Cycle (Set Cycle to Region); Name (Rename); Move (To Playhead, Nudge ±1 bar); Trim (Start / End to Playhead); Split (At Playhead, At Marquee); Loop; Mute.
  - Track header: Name and Color (Rename, Color); Duplicate; Duplicate with Content (fresh plug-in instances, automation follows); Delete; Delete Unused Tracks.
  - Empty arrangement / lane: Paste at Playhead, New Audio Track, New MIDI Track, Clear Marquee.
  - Not built (Logic has them): Select submenu, Takes and Folders, Chords, Bounce or Join, Summing / Folder Stacks, Patches, track Icon.
- P always opens and closes the Play Surface (it stays live while the Play Surface / musical typing owns the letters; P is no longer a typing note).
- Zoom grid (`ZoomGrid`): piano roll and Tracks area draw the finest grid whose lines stay ≥ 14 pt apart, from 4 bars down to 1/128 note (1/32 beat); zoom limits raised (roll 1200, tracks 600 pt/beat). "Line" snap follows it and the snap readout shows the value ("Line · 1/64"). Trimming a note snaps its END to the grid (≥ one step).
- Self-test: paste/duplicate/duplicate track/delete unused, P key, zoom grid steps and label, trim snapping.
- Decision: the finest grid is 1/128 of a BEAT (four times finer than Logic's 1/128 note). Steps now go … 1/16 · 1/32 · 1/64 · 1/128 beat; readout says "1/128 beat" below 1/128 note. Zoom limits raised (roll 2400, tracks 2000 pt/beat) so the finest lines are reachable. Self-test updated.
- Piano roll header (tool area): Pointer · Marquee · Pencil · Scissors buttons, Logic-style. Tapping one sets the tool a touch / click uses (same as the touch-and-hold bubble; Pointer = normal); the current ⌘ tool is marked ⌘.

## Space / Return — WRITTEN, NOT BUILT
- Space (key, on-screen Play, Projects deck) uses `Session.togglePlay()`: it decides play vs pause from what the session last sent the engine (for 0.5 s), then from the engine — not from the display clock (which updates 10×/s when idle and made quick presses restart playback instead of pausing). The keyboard paths (UIKit key command, raw press, GameController keyboard on every screen incl. full-screen covers) are unchanged; text fields still get their own Space / Return.
- Cycle on: Space starts at the cycle's first bar (unchanged).
- Return / Enter (and the to-start keys): the playhead goes to the song start (1 1 1 1) even with Cycle on (was the cycle start).
- Self-test: quick second Space pauses, Space resumes, Return → frame 0 with Cycle on.

## Mixer / B strip sizing; typing velocity — WRITTEN, NOT BUILT
- Mixer strips under the bottom toolbar: `FitToHeight` measured its content through a preference key that didn't update inside the mixer's horizontal ScrollView, so the size stayed 0 and a zero-size, bottom-aligned frame pushed the strips below the window. Now it measures with a GeometryReader (onAppear / onChange), applies no size until measured, has no 40 % floor, and the strips are top-aligned: every strip and the master scale to the mixer's height at any size, with all meters, faders and labels showing.
- B strip: the content overflowed the slim 216 pt strip and was centred, so the Track / Sends / Output tabs went off the top and the sliders off the bottom. The pane is top-aligned (tabs always visible) and the Sends cards and the plug-in cards scale to fit.
- Typing keyboard: C / V no longer change velocity. One shared velocity (`Session.noteVelocity`) is set by the piano roll's VEL and the Play Surface's VEL; typed, played and drawn notes all use it.
- Self-test: FitToHeight scale (shrinks with no floor, never grows, unmeasured = no squeeze).

## Piano roll velocity lane (CPTP look) — WRITTEN, NOT BUILT
- Under the notes: a red-outlined Velocity tab, Draw / Ramp tools, 127 · 64 · 0 scale, one red stem + dot per note (white when selected), beat / bar lines, playhead. Draw: drag to set the note(s) under the finger (the selected one if a selected note is there). Ramp: drag a line; every note in its span (selected ones if any) gets a velocity on the slope. One undo step per stroke. VELOCITY in the roll header shows / hides it (shown by default).
- Self-test: Draw sets only the note under the finger, Ramp slopes, lane 127 / 0 mapping.
- Decision (mixer scroll): keep shrink-to-fit with sideways scroll only (no vertical scroll). No code change.

## Pan values, count-in 1/2/4 bars, R with the Play Surface — WRITTEN, NOT BUILT
- Pan knobs show their value like Logic (L64 … C … R63) on track headers, mixer strips, the fader strip, and every pan readout (ParameterMap .pan).
- COUNT IN: tap = on / off; hold (or right-click) = 1, 2 or 4 bars; label shows "COUNT IN 2/4". Takes locate that many bars early; the engine clicks the whole count-in and keeps nothing before the start.
- R (Record) stays live while the Play Surface is open / musical typing is on (R is not a typing note), so it starts the take with its count-in.
- Self-test: pan text, count-in lengths and on/off memory, R key.

## Sends knobs + the B strip's ✕ — FIXED, NOT BUILT
- Send knobs did nothing: the card read the channel's send level once (the view didn't observe the channel's live values), so the knob never redrew and every drag restarted from the stale value. `SendKnob` now observes `ChannelLive`.
- ✕ added sends: the Sends content overflowed the slim strip; SwiftUI's `.clipped()` hides overflow but still lets it take touches, so the overflowing "+ NEW AUX" key sat under the dock bar's ✕. Every dock now uses `.clipped().contentShape(Rectangle())` (no touches outside its frame) and the dock bars sit above their contents (zIndex), on top of last change's top-alignment + shrink-to-fit.
- Hand check added.

## Tempo panel (tap tempo, slider, options) — NOT BUILT
- Tap the BPM in the top bar: a panel opens under it (replaces the old type-in box).
- Big BPM readout; slider 20–400 (engine follows while you drag, one undo step when you let go).
- −1 / −0.1 / +0.1 / +1, ½× and 2×, TAP (average of the last 8 taps; a 2 s pause starts over), type a value + SET.
- Tempo keeps one decimal (e.g. 97.3); the top bar shows the decimal only when there is one.
- Self-test: R TEMPO checks (taps → 120, restart → 80, limit 400, slider commit).

## Build fix (Codemagic log 2026-11-02) — NOT BUILT
- `TempoPanel` clashed with BreakBoss's own `TempoPanel` → the top-bar one is now `TopBarTempoPanel` (fixes all 3 BreakBoss errors).
- SelfTest.swift now imports SwiftUI (it uses `EmptyView` in the layout check).
- Position LCD colour left exactly as before.

## Scissors, clip grabbers, window grabbers — NOT BUILT
- Scissors (Tracks area): hold on a clip and a cut line follows your finger on the snap; let go to cut. A tap cuts at once. Snap off ("(none)") = exactly where touched. Cuts can now be as close as 1/128 beat to an edge (was ¼ beat).
- Scissors (piano roll): cut on the NEAREST snap line (was always the line to the left).
- Every clip, MIDI and audio: start and end grabbers (full-height strips on both edges). Drag = resize. ⌥-drag on a MIDI clip's edge = stretch (notes and loop scale to fit). The old bottom-corner handles are replaced by the grabbers; the selected clip's top-right handle stays.
- Editor and Mixer bars: ≡ grabber (Logic). Tap = full screen under the top bar (side panels and Tracks hidden, nothing closed); tap again = every window back as it was. Opening another window or closing that one also brings the layout back.
- Self-test: R SCISSORS, R CLIP EDGES, R GRABBER.

## Quick Track (B), Efx Rack, pan ring — NOT BUILT
Matched to Logic's Plug-ins area: Quick FX play before the Efx Rack; Console E / Red Clip only as 500-series in the Efx Rack; stock MIDI FX in the menu; top-bar fixes come later.
- Rack model: one 16-slot array, two zones. Slots 0–7 = Efx Rack (500 series, what RACK n/8 counts; every rack screen unchanged). Slots 8–15 = Quick Track Audio FX (AUv3 effects). Engine plays 8–15 first, then 0–7. Zones enforced (wrongZone), no drags across zones. Old 8-slot projects migrate: modules keep their bay, AUv3 effects move to Quick Track. Chain presets cover the Efx Rack only and keep Quick Track FX on recall; Clear rack clears the Efx Rack only.
- Quick Track (UI/QuickTrackView.swift) replaces the old Plug-ins strip: one size (216 pt), no drag bar; swipe the header down to hide (slides away behind the windows below). Header: Track/Channel name, Track · Sends · Output, pencil (edit: ✕ on cards), Automation, ⋯ (Open Efx Rack, Hide).
  - Track: MIDI FX cards + MIDI FX │ instrument card / + Instrument │ Audio FX cards + Audio FX │ Efx Rack n/8. Compact cards: power, name, up to 4 controls (stepped → value menu, switch, knob). Tap = open; long-press / right-click = Open, Bypass, Replace…, Remove. Cards scale in.
  - + menus: search, Recent (last 5 per kind, kept between launches), Danger Audio (MIDI FX by Logic's names: Arpeggiator, Chord Trigger, Modulator, Note Repeater, Randomizer, Transposer, Velocity Processor; instruments MS26, BreakBoss; Audio FX: a link to the 500-series Efx Rack), Audio Units by developer (drill in).
  - Sends: Send n cards (Send 1 · Aux name, Bus n picker, level knob showing dB while turning) + Send n. Sends menu: buses, Create New Bus (makes an aux, feeds it, shows it with ‹ back), Remove Send. New Track.sendSlots (older projects: every send turned up becomes a slot).
  - Aux (from a send): the send on the left, the aux's Audio FX on the right.
  - Output: Stereo Out Audio FX + Mastering (adds / opens the MASTER module in the Stereo Out Efx Rack).
- Windows slide over the ones above them (z order: Editor < Quick Track < Mixer; each drag bar just above its own window).
- Mixer: AUDIO FX n/8 keys now read EFX RACK n/8; the rack rises from behind the strips with a spring.
- Fader dock: green pan ring from centre to the pan position.
- Not done from the recording: AUv3 and MS26 cards show no knobs (no parameter list read from them yet); the fader dock does not add the aux / Stereo Out strip beside the track strip; no dictation mic in the search fields (the iPad keyboard's mic works).
- Self-test: R QUICK FX, R QUICK TRACK, R SENDS, R PAN, R MIDI FX; R LAYOUT updated (Quick Track no longer resizes, by request).

## Context menus, Freeze, Bounce/Join, Follow Playhead, roll scroll, control-bar readout — NOT BUILT
Decisions: icon replaces the header's type well (DAWBREAKER's ♫/waveform); build Freeze; build Bounce in Place and Join.
- Track header menu: New Track (Audio / Software Instrument / Aux), New Audio Track, New Software Instrument (MIDI track + Quick Track open on its Instrument slot), Duplicate Track (settings, no regions) + Duplicate with Content, Delete Track, Delete Unused Tracks, Rename Track or Change Icon (Rename, Color, 29 icons), Configure Track Header (Mute, Solo, Record Enable, Input Monitoring, Freeze — remembered on this iPad), Freeze / Unfreeze.
- Header: icon shows in the type well (compact) and beside the name (expanded); M / S / I / ❄ / R follow Configure Track Header.
- Freeze: offline render of the track after its plug-ins (before fader/pan/sends) from the start to its last region + 2 s; the track then plays that file only (instrument, MIDI FX, regions and plug-ins not processed). Plug-in states are collected first; Unfreeze restores. Frozen regions show dimmed with ❄.
- Engine: CaptureTap in the graph render (offline only) copies one track before or after its rack; AudioEngine.renderTrack writes it to a 24-bit WAV, optionally rendering a temporary project (others muted) and putting the live one back.
- Region menu: Cut / Copy / Paste / Delete, Loop, Split at Playhead (+ at Marquee), Bounce and Join (Bounce in Place → new "… BNC" audio track under it, original muted; Join → the Marquee's regions on that track: MIDI merges notes exactly as played, audio renders the regions alone), Name and Color (rename, region color), Mute Region; the earlier Edit / Cycle / Move / Trim submenus stay.
- Empty grid menu: Create Track, Paste, Insert Silence, Delete Section (Marquee selection, else the Cycle range; all tracks, regions cut at the edges, automation moves).
- Piano roll menu: Quantize (to the snap; selected notes or all), Velocity… (slider popover, one undo step), Transpose (±semitone / ±octave), Nudge (±one snap).
- Follow Playhead: Tracks area (arrow-to-line key by Snap) and piano roll (FOLLOW) page with playback; scrolling sideways by hand while playing turns it off (Logic's Catch).
- Piano roll: vertical scroll limited to the MIDI range (0–127; nothing beyond, C10 does not exist in MIDI) and a scroll bar on the right to jump anywhere.
- Control bar: pan / volume / trim / sends / any plug-in or console knob show "TRACK · WHAT" and the value in the top display for 1.5 s (own small object: no app-wide redraws).
- Self-test: R FOLLOW, R ROLL SCROLL, R JOIN, R SECTION, R REGION COLOR, R TRACK MENU, R FREEZE, R ROLL MENU, R READOUT.
- Not done: Freeze/Bounce render is not covered by the self-test (needs the device paused) — hand check.
- Review fixes: a frozen track skips the rack stage on playback (its render already has trim, console and plug-ins — no double trim); volume / pan / send automation keeps running on frozen tracks; Freeze, Bounce in Place and audio Join render with Cycle off so they run straight through.

## Control-bar readout matched to Logic — NOT BUILT
- The WHOLE display (position, BPM, metre, key) gives way to the value alone, centred and letter-spaced; it comes back 1.5 s after the last change. No name line (kept for VoiceOver only).
- Pan reads Logic's signed scale (-64 … 0 … +63); levels "-1.0 dB" / "+0.4 dB" / "0.0 dB" / "-∞ dB" (volume, trim, sends). Plug-in knobs show their own formatted value.
- Self-test: R READOUT updated (+32) and a format check (-54 / 0 / +63, dB strings).
## Control bar shows every value you change — NOT BUILT
- Already showing (last build): fader Volume, Pan (L64 … C … R63), Trim, Sends, every rack module / console / MIDI FX knob.
- Added: Mute, Solo, Record arm, Input Monitoring, Automation mode, Dry/Wet, slot Bypass, Rack Bypass, master MONITOR level, Tempo (slider, ±, tap, typed), Key / scale / Scale Lock, Test Signal, region Fade In / Out, note Velocity.
- Plug-in faces: Red Clip, Console E, MS26 and BreakBoss report every control moved on their own panels ("TRACK · PLUG-IN · CONTROL" / value, in the panel's own units). AUv3s report through their parameter tree while their window is open (so a plug-in's own LFOs never take over the display). Preset loads that move many controls at once are not shown.
- Self-test: R READOUT (fader volume, Mute, Red Clip / Console E value text, tempo text).
- Hand check on the iPad: turn an MS26 knob and a third-party AUv3 knob; the top display shows the name and value for 1.5 s.

## Mixer strips as wide as an effect slot, vertical scroll — NOT BUILT
- Replaces the earlier decision (shrink-to-fit, sideways scroll only). Strips no longer shrink to the dock's height.
- Every strip (tracks, aux returns, + AUDIO / + MIDI, master) is drawn at one fixed scale so a track strip is exactly as wide as an empty effect slot (120 pt; `RackDrawerView.emptySlotWidth`). Names, knobs, faders and meters all grow with it (about 2.5× bigger than they were in the screenshot).
- The strips scroll sideways AND up/down; the master stays pinned on the right and scrolls up/down on its own.
- Self-test: R LAYOUT (strip width = slot width, never shrunk). Hand check: shorten the mixer and scroll down to the faders.

## Dead transport / frozen meters, Space not playing, VU needles — NOT BUILT
- Likely cause of all three together: iOS stopped the audio device (an interruption that never sent "ended", another app taking audio while DAWBREAKER was in the background, media services reset, or Freeze / Bounce / Join failing to restart it with a silent `try?`). Nothing restarted it, so the playhead and every meter froze, and Space kept sending Stop because the engine's last report still said "playing".
- Fixes: `AudioEngine.ensureRunning()` (re-activates the audio session and starts the device). Called by Space / Play, on returning to the foreground, after every Freeze / Bounce / Join / song bounce, and on media-services reset. Display-clock watchdog: one second with no audio periods while the app is active → restart (at most every 2 s). Space on a stopped device starts it and plays (no more Stop-only presses).
- VU meters: L and R needles now read their own side (they both showed the L+R average). Between audio periods the reading is held up to 0.15 s instead of feeding silence, so needles no longer sag or flicker with large buffers.
- AUv3 readout (previous change): the parameter observer can fire from the audio thread very often; it now records under a lock and queues at most one main-thread hop, and read-only parameters (a plug-in's own meters) are ignored, so it can never flood the main thread.
- ~~Known limit: Freeze / Bounce / Join still render on the main thread.~~ Fixed 2026-11-03: they now render in the background (see "Background renders" below).
- Self-test: R VU (per-side RMS), R READOUT (one hop, preset loads show nothing). Hand check: play, switch to another audio app and back, press Space → plays; meters and the master / Projects VUs move with the audio.

## Efx Rack bar gets the ≡ full-screen grabber — NOT BUILT
- The "TRACK — EFX RACK n/8" bar now has the same ≡ button as the MIXER bar, beside its ✕. Tap: the rack fills the whole Mixer window (strips hidden) and the Mixer goes full screen under the top bar. Tap again (or close the rack): everything comes back as it was. The bar doesn't resize while full screen.
- Self-test: R GRABBER (rack full screen on and back).
## Copy / Paste plug-ins and sends (Logic's Quick Track Copy · Paste) — NOT BUILT
- Hold a MIDI FX or Audio FX card in Quick Track: the menu opens with Logic's row Copy · Paste · Remove. Copy takes the whole slot: plug-in, every parameter, bypass, Dry/Wet, A/B, and for an AUv3 or a stock plug-in its full state read from the running unit at that moment. Paste on a card replaces it; hold the + MIDI FX / + Audio FX tile and pick Paste to add the copy at the end of the chain.
- Kinds never cross: Audio FX paste only into Audio FX, MIDI FX only into MIDI FX (on MIDI/audio tracks, never buses), a send only onto a send. An AUv3 always lands in Quick Track Audio FX and a Danger Audio module in the Efx Rack, wherever it was pasted. Every paste is a new instance, so the two tracks never share settings. One undo step.
- Efx Rack drawer: ⋯ on a module has Copy and Paste; empty bays show ⋯ › Paste while something of that kind is copied.
- Sends: hold a send card in Quick Track › Sends for Copy · Paste · Remove; hold + Send n to paste as a new send. The aux, level and pre/post go together. Pasting onto a track that already sends to that aux just sets that send (never two sends to one aux).
- Code: `Model/FXClipboard.swift` (`Session.fxClipboard`, copy/paste funnel through `edit`), cards in `UI/QuickTrackView.swift`, drawer menu in `UI/RackDrawerView.swift`.
- Self-test: R FX PASTE (settings and bypass carried, new instance, original untouched, Audio FX ↔ MIDI FX refused both ways, send aux/level/pre carried, no duplicate send). Hand check: load an AUv3 on track 1, change a knob in its window, Copy, Paste on track 2's + Audio FX, open it: same setting.

## Red Clip and Console E panels much bigger — NOT BUILT
- Both panels (in the Efx Rack and in their plug-in window) are drawn 2.2× bigger than "whole panel fits the height" (`PanelZoom`, `RedClipPanelFace.zoom`, `ConsoleEPanelFace.zoom`): every knob, key, printed label, readout and meter grows together, and the panel scrolls up/down to reach the rest. Never wider than the space it is given. In the rack each takes a 2.2× wider bay.
- Knobs and the Console E fader still turn by dragging on them; drag on the panel between controls to scroll.
- Self-test: R CONSOLE E (2.2× scale, width limit). Hand check: knobs still turn inside the scrolling panel.

## Ultra-low latency at 128, DSP meter, static — NOT BUILT
- Buffer: 128 frames (2.7 ms at 48 kHz) is the default on every build now, Swift Playgrounds included (was 256 there). Saved choices start over at 128 once (key v2); Settings still offers 64…1024. The buffer is requested in frames at the rate the hardware really runs (44.1 kHz interfaces got the wrong size) and after the session is active, so iOS doesn't override it.
- DSP meter: the audio thread times every render (two clock reads, no locks) against the buffer's duration. Top bar shows "DSP x %" (green < 40 %, amber < 70 %, red above or when the peak nears 100 %) with the buffer size, and a count of missed buffers. Settings shows DSP LOAD (average and peak) and MISSED BUFFERS. A missed buffer is exactly what "static" / clicks are, so this tells us whether the static is CPU.
- Render path trimmed: the pan law (cos + sin) is computed once per block when pan is at rest instead of twice per sample on every channel; trim at 0 dB skips its loop. Master output turns NaN / infinity from a misbehaving plug-in into silence instead of noise.
- Not measured here: the 2 % target needs the iPad (no device or Xcode in this environment). Read DSP x % in the top bar with a real project at 128. Third-party AUv3s run out of process and usually cost the most; Swift Playgrounds debug builds run the DSP several times slower than the Codemagic Release build, so judge 2 % on the Release build.
- Possible static sources still to rule out on the device if the DSP meter stays low: input monitoring with the mic and speaker (feedback), Bluetooth output (forces big buffers), clipping above 0 dBFS on the master.
- Self-test: R LATENCY (128 default, pan law in the fast path).

## Pitch, note and tempo detection; region menu Match Track Tempo / Track Match / Key Detect / Detect and Match — NOT BUILT
- Detectors (`Engine/AudioAnalysis.swift`, pure functions): pitch by YIN (note, cents, Hz; 50 Hz – 1.5 kHz, monophonic), tempo by spectral-flux onsets + autocorrelation comb (60–190 BPM, whole-BPM snap, loops ≤ 32 s snap to a whole number of bars), key by chroma against the Krumhansl–Kessler major/minor profiles. Tuned on synthetic signals first (numpy prototype): clicks at 60–150 BPM read within ±0.2 BPM; I–IV–V–I and i–iv–V–i read the right key. Very fast or sparse material (e.g. 174) can read half time — the tempo panel's ½× / 2× fixes it; Match Track Tempo already folds half/double readings toward the project tempo.
- Live input (`Engine/LiveInputAnalyzer.swift`): Inspector (I) › audio track › "Input Pitch and Tempo" › Detect ON. Shows the held note (e.g. A4), cents (green within ±5), Hz, and the tempo of the last 8 s with SET to make it the project tempo. Turns the input on (mic permission) if it isn't. Realtime cost: the input callback does one try-lock + copy per block into its own ring while Detect is on, nothing when off; the render thread is untouched. Analysis runs on a background queue at 20 Hz (pitch) and 1 Hz (tempo).
- Region menu on audio regions (`Model/ClipAnalysis.swift`, menu in `UI/TracksAreaView.swift`):
  - Match Track Tempo: detects the clip's tempo, then time-stretches it (Apple's time-pitch unit, offline in a private engine, pitch kept) to the project tempo into a new WAV in Documents/Audio; the region plays the new clip and is resized to cover the same music. Re-matching after a tempo change stretches from the original file again. One undo step returns to the original clip.
  - Track Match: project tempo = the clip's tempo; that region is rescaled in beats so its audio isn't cut off. One undo step.
  - Key Detect: labels the clip with its key (white tag under the region name, with the tempo once known).
  - Detect and Match: Key Detect, then the project key becomes it (root + Major / Natural Minor) and Scale Lock turns on — live notes, the piano roll's drawn/moved notes and the Play Surface all snap to it.
  - Results are stored on the clip (`AudioClip.detectedTempo` / `detectedKey`, `stretchedFrom`), so a second ask is instant; older projects open unchanged.
- Self-test: R PITCH, R TEMPO, R KEY, R TRACK MATCH, R KEY DETECT, R DETECT AND MATCH, R CLIP DECODE (`Tests/AnalysisSelfTest.swift`). Hand check on the iPad: import a loop with a known BPM at a different project tempo → Match Track Tempo → it plays in time with the metronome; Track Match → the BPM in the top bar becomes the loop's; Detect and Match on a song in a known key → LCD key changes, SCALE LOCK lit in the piano roll; Inspector › Detect ON, sing or play a note → note name and cents follow.
- Not checked here: no Swift compiler or Xcode in this environment, so the first compile is Codemagic's; the offline time-stretch and the live input path need the device.

## SCOPE: VIEW knob reaches LISSAJOUS; live Lissajous display — NOT BUILT
- Cause: the panel prints VIEW as LISSAJOUS (left) · WAVE (top) · SPECTRUM (right), but the knob's drag went by value order (WAVE 0 → SPECTRUM 1 → LISSAJOUS 2). Turning left toward LISSAJOUS stopped at WAVE. Now a selector whose printed order differs from its value order is dragged along the printed positions, for every 500-series face (`FaceKnob.printedOrder`).
- The screen also only redrew when something else on the face changed, and only while the transport moved. It now watches VIEW and GAIN itself and redraws every display frame (also while stopped, e.g. live input).
- Lissajous (goniometer) animation from the real audio: L and R are captured as matched pairs (one lock per pair, so a skipped write can never shift L against R; before they were two separate buffers read at different moments). Mono is a vertical line, wide stereo spreads sideways, out-of-phase lies flat. Graticule with the mid / side axes, the L and R diagonals and a ring; the trace fades from old (dim) to new (bright) like phosphor. GAIN scales it. Same drawing in the generic SCOPE face.
- Self-test: R SCOPE (printed knob order, matched pairs, mono vertical).

## Undo / Redo keys in the top bar — NOT BUILT
- Two transport-style keys right after the project name: ↶ Undo, ↷ Redo. They use the same 200-step history as ⌘Z / ⇧⌘Z and the project menu, are greyed out and disabled when there is nothing to undo or redo, and VoiceOver reads what they will undo ("Undo Volume").
- Manual check added to the self-test list.

## Values on every stock knob — NOT BUILT
- Every knob on the 500-series faces, Red Clip, Console E, the generic module and gear faces now shows its value in its own units: a small dark tag under the knob, and a big amber one above the knob while it turns (above, so the finger doesn't cover it).
- Settings › KNOB VALUES: ALWAYS (default) or WHILE TURNING (tags only appear while a knob turns).
- Control bar: every one of these knobs already reports through `Session.setParameter` (500-series, console, MIDI FX) or the stock readout hooks (Red Clip, Console E, MS26, BreakBoss; commit 1473fd4). None of it has been on a device yet; if the control bar still shows nothing after this build, that's a bug to chase with a screen recording.
- Not changed: MS26's and BreakBoss's own faceplates are their apps' code (ported, not edited here). BreakBoss already shows each knob's value on its screen; both report to the control bar.

## Efx Rack is its own floating window; Mixer is tracks and faders only — NOT BUILT (floating window replaced by the docked rack, 2026-11-04)
- The Mixer window no longer holds the rack drawer or its bar: METERS row, strips and master only. Its height no longer grows when a rack opens.
- RACK / EFX RACK / MIDI FX on any strip (or the track menus) open the rack as a floating window over every other window (`UI/RackPopupWindow.swift`): drag the title bar to move it, drag the amber corner grip to resize (min 420 × 300), ≡ (or double-tap the title) fills the screen and back, ✕ closes. It can't be dragged off screen. Position and size stay for the session. Everything inside is the same rack (slots, faces, chain bypass, presets, copy / paste); faces size to the window's height.
- The earlier "≡ on the EFX RACK bar makes the Mixer full screen" is replaced by the window's own ≡.
- Self-test: R GRABBER (window full screen and back, docks untouched), R RACK WINDOW (mixer height unchanged, stays on screen).

## Mixer strips: meters inside the fader, collapsible channel section, left-aligned; clips stay on their tracks — NOT BUILT

- Each mixer strip's fader is now `MeteredStripFader` (`UI/ConsoleStrip.swift`). Its recessed track has the printed scale lines (+6 … -60) and the L/R meters on either side of the slot. A live signal trail (a mirrored waveform scrolling up) sits behind them. The meters use the fader's own dB scale, so a level reads against the same line the cap uses. The master fader uses it too.
- New **COLLAPSE** control, in the mixer's top row and on every strip. It hides trim, HPF, dynamics, EQ, AUX, pan and automation mode on all strips, and the fader grows from 150 to 530 pt, taking the hidden section's room. The choice is remembered (`DAWBREAKER.MixerStripsCollapsed.v1`).
- The mixer's 2-D scroll view no longer centres the strips. They are pinned top-left, so track 1 sits at the left edge.
- Fixed clips jumping onto the wrong track when a dock (Mixer, Editor) opened or closed (`UI/TracksAreaView.swift`). When the arrangement got shorter than the tracks, the lane stack overflowed and SwiftUI centred it, which pushed the ruler and every clip up. The headers stayed pinned to the top. Both stacks are now pinned top-leading at their natural height, so a header and its clips always share one y.
- Self-test:
  - R STRIP METER: meter mapping and signal trail bounds.
  - R STRIP COLLAPSE: fader length.
  - Two new manual checks: left edge, meters in the fader, collapse; and clips staying on their headers while docks open and close.
- Not checked here: no Swift compiler in this environment, so the first compile is Codemagic's.

## Background renders (Freeze, Bounce in Place, Join, Bounce Mix, Dub); master MONO check; Inspector Freeze row — NOT BUILT

- Every offline render now runs on its own queue (`AudioEngine.runOffline`), so the screen keeps moving. While it runs, a card shows its name and the percentage (`RenderProgressCard` in `UI/RootView.swift`).
- The card takes touches until the render finishes, and keyboard shortcuts wait. An edit mid-render would change what is being rendered.
- The device stays paused during the render:
  - The watchdog, `ensureRunning` and route-change restarts all leave it alone.
  - Transport messages from the UI are dropped (`EngineMessage.isTransport`).
  - The render's finish puts back the project, the playhead and play state, then restarts the device.
- The render thread never frees old graph snapshots; the main thread's display tick does that. A failed render deletes its half-written file.
- Master **MONO** now works. It sums the live output to mono (L+R)/2 for monitoring only; bounces stay stereo, and it isn't saved.
- Inspector › More › **Freeze Mode** is now live ("Post FX · Freeze / Frozen"), with the same toggle as the header's Freeze key.
- Self-test: R RENDER (two checks). Manual checks added for the four renders and for MONO.
- Not checked here: no Swift compiler in this environment.

## Arrangement right-click menu: Create MIDI / Pattern / Session Player Region, Select All, Select All Inside Cycle — NOT BUILT

- Right-clicking (or long-pressing) an empty part of the Tracks area now opens Logic's empty-area items above the existing ones (`ArrangementMenu` in `UI/TracksAreaView.swift`). The Create items land on the bar under the pointer; with a touch, they land at the playhead.
  - **Create MIDI Region**: an empty one-bar region.
  - **Create Pattern Region**: a looping one-bar region. It opens in BreakBoss's Step Sequencer when that is the track's instrument, and in the piano roll otherwise.
  - **Create Session Player Region**: Drummer, Bass or Keys. It writes four bars in the project key, on i–VI–III–VII for minor-type scales and I–V–vi–IV otherwise. The Drummer plays a General MIDI groove with a crash and a fill (`Session.sessionPlayerNotes`).
  - On an audio track, the Create items are greyed out. In the space under the tracks, they make a new Software Instrument track first.
  - **Select All** and **Select All Inside Cycle** select every region, or every region touching the cycle (`selectedRegionIDs`). The selected regions are highlighted, Delete removes them all in one undo step, and picking one region ends the group.
- Not touched: the right-click menu on clips (`RegionMenu`) belongs to the pitch/key/tempo detection work (Match Track Tempo, Extract Notes and so on).
- Self-test: R SESSION PLAYER (parts stay in their bars and in key). Manual check added.
## Region menu › Audio: Extract Notes, Extract Drums, Stem Separation — NOT BUILT
- Right-click an audio region › Audio › Extract Notes / Extract Drums / Stem Separation. Each works on exactly what the region plays (from its trim, one pass) and puts the result on new tracks right under the source, lined up with the region. One undo step each. While it runs the region shows "NOTES 40 %" / "DRUMS …" / "STEMS …"; nothing runs on the audio thread (background queue).
- Extract Notes (`Engine/AudioToMIDI.swift`): polyphonic, up to six notes at once, C2–C7, iterative estimate-and-cancel over harmonic peaks; notes ≥ 110 ms; velocity from loudness. → new MIDI track "<track> NOTES" with one MIDI region. Limit: a quieter note an octave/fifth above a louder one can hide in its harmonics; dense mixes → separate stems first.
- Extract Drums: onset detection + band split per hit → GM kick 36, snare 38, closed hat 42, open hat 46 (open when the highs still ring after 150 ms). → new MIDI track "<track> DRUMS". It plays with the preview synth until you load a drum instrument (e.g. BreakBoss) on it.
- Stem Separation (`Engine/StemSeparator.swift`): DRUMS (percussive part of a harmonic/percussive median split), BASS (harmonic below 150–250 Hz), VOCALS (centre-panned harmonic 150 Hz–8 kHz), OTHER (the rest) → four audio tracks; the source region is muted (unmute it to compare). The four masks sum to one, so the stems added together equal the original exactly (checked in the numpy mirror to 1e-16). It is signal processing, not a trained model, so the split is cleaner than nothing but well short of a neural separator (Demucs-class); a Core ML model can replace `StemSeparator.separate` later behind the same call.
- Entry points for other screens (the Audio Editor's Functions menu): `Session.extractNotes / extractDrums / separateStems(regionID:trackID:)`.
- Prototyped in numpy first: C–F–G–C chords, a melody and a drum pattern with kick+hat, snare+hat and open hats all came out right, apart from octave-hidden chord tones over a C3 bass.
- Self-test: R EXTRACT NOTES (triad → C4 E4 G4, next note on time, placed under the source in beats, one undo), R EXTRACT DRUMS (kick-snare-kick-snare → 36 38 36 38 on the beat), R STEMS (four files, each the region's length). Hand check: a drum loop → Extract Drums → load BreakBoss on the new track and it plays the same groove; a full song → Stem Separation → solo VOCALS.


## Track header divider: two fixed sizes, tap or flick (like Logic for iPad) — NOT BUILT

- The divider between the track headers and the lanes is no longer freely draggable (`HeaderWidthToggle` in `UI/TracksAreaView.swift`). A tap toggles it. A quick drag right opens it, and a quick drag left closes it.
- It switches between two fixed widths: wide (560 pt, the full channel header) and narrow (210 pt: number, name, icon, M S I R).
- The header content is pinned to the left edge and clipped. Before, at in-between widths the over-wide header row was centred, cutting off the name and buttons on the left.
- Self-test: R HEADER WIDTH (two checks). Manual check added.

## Trackpad pinch zooms the Tracks area — NOT BUILT

- A trackpad or touchpad pinch in the Tracks area now zooms horizontally. Spreading the fingers zooms in, pinching zooms out, and the bar under the pointer stays put. Shift-pinch changes track height. This runs through a SwiftUI `MagnificationGesture` on the lanes, which iPadOS feeds trackpad pinches to.
- Finger pinches on the screen stay with the UIKit recognizer in `TracksGestures`, which reads the finger angle (horizontal = zoom, vertical = height). That recognizer now ignores the trackpad (which reports no touches) and tells the session while it runs (`touchPinchActive`), so the two never zoom twice.
- Shift is now tracked by `KeyHost` (`Session.shiftHeld`). Manual check added; this needs a trackpad on the device, so there is no self-test line.

## Codemagic: App Store Connect calls retry (build failed on a Team ID timeout)

- A build failed in step 3: `asc.py team-id` hit a 60 s read timeout on `/v1/bundleIds`, so the step stopped with "add APPLE_TEAM_ID".
- Every App Store Connect call in `codemagic/scripts/asc.py` now retries network errors, timeouts, HTTP 429 and 5xx up to 5 times. The waits grow 5/10/20/40 s, the timeout is 120 s, and each retry is logged on stderr. If App Store Connect still doesn't answer, the call reports status 0 with a plain message instead of a traceback.
- `codemagic.yaml` runs the Team ID lookup twice, 30 s apart, before giving up. The failure message now says where to find the Team ID. A pinned `APPLE_TEAM_ID` still skips the lookup.
- Checked here: the retry path, by calling `asc.call` with a fake connection that times out twice and then answers (returns 200), and one that never answers (returns status 0 after 5 tries). `codemagic.yaml` parses.
