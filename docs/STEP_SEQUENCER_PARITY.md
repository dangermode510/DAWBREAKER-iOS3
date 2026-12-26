# Step Sequencer workflow parity checklist

Each line: the workflow, its state, and where it lives. Paths are relative to `DAWBREAKER.swiftpm/`.
States: **Built** (in the code, covered by a check where one can run on Linux), **Existing** (was
already in the app), **Not built** (with the reason). Nothing here is verified on an iPad yet:
the SwiftUI and Session code is only compiled by the iPad build.

## Lanes and headers

- Lane colour = the lane track's own colour, read from the track every redraw. Built. `Editors/BeatSequencerView.swift` `lane(_:)` (`row.color.color`).
- Header order: power, chevron, track icon, name (bypass reason under it when bypassed), M, S, ↻ (new random part). Row pitch remains in the Row inspector; pitch +/− keys removed. Lane menu on long press and on the bottom bar's …; ROLL in it and on the tool row's Lanes menu. Built. `laneHeader`, `BeatLaneLamp`, `BeatLaneStrip`; rule R SEQ NAMES in `tools/beatseq/check.sh`.
- No Drum / Synth dropdown; row kind lives in the Row inspector. Built. `StepInspector.rowTab`.
- Picked lane: accent outline, no fill. Built. `laneHeader` background overlay.

## Velocity lane

- One shared lane docked at the bottom, open by default, picked lane's colour, with all parameter modes in its dropdown while the main grid stays Step On/Off. Built. `velocityLane`, `StepSeqState.velocityOpen`.
- Editing unlit steps on purpose ("Unlit steps too"): waiting velocity used when the step lights. Built. `unlitVelocityKeys`, `BeatStepMeta.pendingVelocity`, `StepEdit.set` (.onOff / .velocity); R SEQ MODES.

## Subrows

- Expandable subrows per edit mode, never a mode twice; replace, move, rotate, reset, remove, add. Built. `subrows`, `subrowHeader`; `Session.toggleRowExpanded` / `setSubrow` / `replaceSubrow` / `moveSubrow` / `rotateSubrow` / `resetSteps`.

## Face (the approved design, 2026-12-23)

- Flat dark face: tool row, strip row (kit / pattern, Steps, Rate, Direction, beat grouping, ↻ rotate count, ⏭ start, mini map, … bar edits), bar-pill ruler (no redundant edit-mode toolbar), flat cells, bottom bar, inspector at the right edge. Built. `Editors/BeatSequencerView.swift`, `Editors/StepSequencerParts.swift` (`StepFace`, `StepPicker`, `StepMiniMap`, `StepSpinner`).
- Two-column kit and pattern pickers with category highlight in the strip's colour. Built. `StepKitPatternStrip`, `StepPicker`.

## Kit / pattern strip

- [kit icon][◀][kit ▾][▶] | [pattern icon][◀][pattern ▾][▶], one strip. Built. `Editors/StepSequencerParts.swift` `StepKitPatternStrip`.
- Separate category menus; arrows cycle within the picked category. Built. `StepPatternStore.stepKit(from:by:in:)`, `step(from:by:in:)`, `kitCategory` / `patternCategory`.
- Every existing kit and pattern kept (All Kits = the factory banks as before; All Patterns by style); user-imported kits (Imported Folders, User Kits). Built. `StepPatternStore.kitEntries`, `Session.loadStepKitEntry`.
- Save / load / search patterns, templates, favorites, user folders, default template. Built. `saveStepPattern`, `loadUserStepPattern`, `setDefaultStepTemplate`, `applyDefaultStepTemplate` (from `createDrumSequencer`); search in `StepInspector.patternTab`; R SEQ SAVE.

## Edit modes (`Model/StepSequencerRows.swift` `StepEditMode`, `StepEdit`; R SEQ MODES)

- On/Off, Velocity, Gate, Note, Octave. Built.
- Note Repeat 1–16 with velocity ramp end, curve and timing. Built. `BeatGrid.withRepeats(shape:)`, `Session.setRepeatShape`; R SEQ REPEATS.
- Chance. Built (rolled by the engine each pass, as before).
- Offset −50…+50 %. Built (−49…+50 so a step never lands on its neighbour's start); R SEQ MODES.
- Tie. Built. `StepEdit.tied`; R SEQ TIE.
- Skip. Built. R SEQ SKIP.
- Loop Start / Loop End. Built. R SEQ LOOP.
- Per-step rate. Built. `BeatStepMeta.rate`; R SEQ RATES.
- Conditions (1 of 2 … 4 of 4, First, Not First, Last, Not Last). Built. `StepCondition`; R SEQ CONDITIONS.
- Per-step MIDI channel. Built. `MidiNote.channel`, `MidiPlan` event channel; R SEQ CHANNEL.
- Articulation ID 0–255. **Not built**: DAWBREAKER has no articulation sets and no instrument reads an articulation ID, so a control would do nothing.

## Timing and playback (`StepRender`; R SEQ LENGTHS, RATES, DIRECTIONS, POLYMETER, SWING 8THS)

- Lengths 1–64 with the 3 / 4 / 5 / 7 families. Built. `BeatSequencer.lengthFamilies`, `lengthControl`.
- Any rate, straight / dotted / triplet. Built. `StepRate.all` (21).
- Polymeter: per-row length, loop, rate, direction, start offset. Built. `BeatRowSettings`, `StepRender.ticks`.
- Seven directions. Built. `StepDirection`.
- Swing on 8ths or 16ths. Built. `BeatSequencer.swingEighths`.
- Row and subrow rotation. Built. `rotateSequencer`, `rotateSubrow`; R SEQ ROTATE.
- Page cut / copy / paste / clear. Built. `StepPageStrip`, `Session.pageEdit`.
- Per-row playhead. Built. `StepRowPlayhead` (lanes with their own timing), hops otherwise.
- Mono. Built. `setStepValues` (.onOff on pitched rows).
- Randomize (any mode, picked steps or whole lane). Built. `StepEdit.randomized`; R SEQ RANDOM.

## Harmony (`StepHarmony`; R SEQ PITCH)

- Key and scale (pattern's own or the song's), Follow Song Key, No Transpose, Quantize to Scale. Built.
- Chord degrees (root … 13th) following the Chord Track or a track's MIDI chords. Built. `Project.stepHarmony`, `StepChordSource`.

## Recording

- Live pattern recording into the picked lane (quantized or with offset, velocity, length). Built. `sequencerLiveEvent`; R SEQ LIVE REC.
- Step input while playing or stopped. Built. `Model/Session+StepInput.swift` (`stepNoteOn`); `tools/stepinput`.
- Record to Arrangement. Existing. `recordSequencerPatterns` (transport RECORD).
- MIDI → pattern with a report of what didn't fit; pattern → MIDI (PIANO ROLL / ROLL). Built / Existing. `convertClipToPattern`, `StepRender.pattern(fromNotes:)`; R SEQ CONVERT.

## Automation rows

- Rows on real targets (controllers, bend, pressure, mixer / instrument / plug-in parameters), held or sliding, only on their own lane's track. Built. `BeatAutoRow`, `Project.playedAutomation`, `Engine/AudioEngine.swift`; R SEQ AUTOMATION.

## Inspector

- Pattern, Row and Step tabs. Built. `StepInspector`.

## Editing tools

- Step selection (tap / drag picks, whole row, lit steps), copy / cut / paste / clear. Built. `StepSeqState.pick`, Step tab; R SEQ CLIPBOARD.
- Sort, reorder (move), duplicate, remove unused rows, note-range rows. Built. Lane menu.
- Learn Add / Learn Assign (notes), parameter learn → automation row. Built. LEARN menu, `sequencerLearnParameter`.

## Engineering

- Undo for every edit (one step per tap or drag). Built. `changeStepLane` / `edit` / `liveEdit` + `commitSequencerGesture`.
- Save round-trip (new fields written only when set; old songs open unchanged). Built. `BeatSequencer` / `BeatLane` coding; R SEQ SAVE.
- Realtime thread: renders are built on the main thread and cached; the engine only reads regions and automation lanes it already had. Built. `StepRenderCache`, `Project.sequencerAudition`.
- New keyboard shortcuts for the sequencer. **Not built** (no shortcut list was given; existing E / Shift-V / Delete keep working).
- Pattern cells / a launch queue. **Not built**: DAWBREAKER has no clip-launch grid for them to live in.
