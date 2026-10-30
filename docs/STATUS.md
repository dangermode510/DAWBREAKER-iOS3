# DAWBREAKER — implementation status

This is the honest state of the project. The App Store copy never claims more than what is
marked **Working** here. Update it with every milestone.

Last updated: Milestone 1 (first commit).

## Milestones (from the handoff brief, section I)

| # | Milestone | State |
|---|-----------|-------|
| 1 | Workstation shell, project/track model, transport, audio path, mixer; every track's RACK button opens its own empty eight-slot drawer | **Built, not yet run on a device** |
| 2 | Vertical slice: gain/trim, EQ, compressor, tape processor, delay/reverb with real telemetry and animation; save/restore and reorder/bypass tests | Not started (TRIM exists) |
| 3 | Instrument, MIDI and effect families from the catalogs; PIANO ROLL, STEP, LIBRARY | Not started |
| 4 | Recording, editing, arrangement, AUv3 hosting, automation, rendering/export, TUNE, monitoring, Freeze/Bounce/Flatten/Commit, live mixing, recovery | Not started |
| 5 | Profiling, on-device audio and visual tests, builds and screenshots, limitations list | Not started |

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
| ARRANGE / PIANO ROLL / STEP / CLIPS / LIBRARY | Placeholder | Labelled "NOT BUILT YET", no imitation controls. |
| Record button, EXPORT | Disabled | Milestone 4. |
| Input trim knob on the strip | In inspector | The approved strip art has no trim knob; it lives behind the track name. |

## Known limitations in this commit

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
