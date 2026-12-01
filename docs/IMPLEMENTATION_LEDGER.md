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
| Full Diagnostics crash | Partial | breadcrumbs + staged run + engine hand-back built; the crashing stage is not yet identified on a device |

### 6. Buttons and controls
| Item | Status | Gap |
|---|---|---|
| Implicit (solo) mute shown, synchronized flashing | Missing | needs a shared indication phase and header/mixer/inspector state |
| Solo Safe, Exclusive Solo | Missing | |
| Multiple solos | Built | `Project.soloedChannels()` |
| Swipe across M/S/R | Missing | |
| Record-arm indicators | Built | headers and mixer |
| Double-tap reset, Shift fine drag | Built | knobs and faders (dawbreaker-virtual-knobs) |
| Option-click reset | Partial | not on every control |
| Value tooltips | Partial | readouts on knobs; no hover tooltip |
| A/B and previous-state compare | Missing | for stock plug-ins (BreaKing has its own) |
| MIDI Learn | Built | Settings › MIDI and controller learn (midiLearnRegressions) |
| Peak hold, tap to reset | Built | mixer meters (LayerNeedles, AltSegmentMeter) |
| Momentary controls, global FX bypass | Missing | |

### 7. Gestures
| Item | Status | Gap |
|---|---|---|
| Horizontal pinch, vertical pinch for height, two-finger scroll | Built, Device | |
| Two-finger tap undo, three-finger tap redo | Missing | |
| Edge auto-scroll while editing | Built | EdgeScroller |
| Double-tap ruler for cycle around selection | Missing | |
| Double-tap fader to unity | Built | |
| Option-drag duplicate clips | Built | dawbreaker-shift-copy; plug-ins: Missing |
| ⌘ secondary tool, restored on release | Built, Device | a68bfc5 |
| Pencil hover previews | Missing | |
| Multi-touch faders | Device | |
| Plug-in drag-copy between channels | Partial | slot copy/move exists (pluginSlotDrop) |

### 9. Audio editing and arrangement
| Item | Status | Gap |
|---|---|---|
| Take folders, quick swipe comping | Partial | take folders exist (Flashback cycle takes, AudioTakesChords); swipe comping to check |
| Transient detection | Built | ChopSlicer onsets, StretchEngine transients |
| Non-destructive elastic audio | Built | Follow Tempo / StretchEngine (flex) |
| Audio to MIDI (pitched, drums) | Built | `Model/AudioExtraction.swift` |
| Strip Silence | Built | b3b4e18 |
| Spectral editing | Missing | |
| Arrangement markers, section rearrangement | Missing | |
| Automatic crossfades, non-destructive fades | Partial | fades built; automatic crossfade on overlap to check |
| Zero-crossing editing | Partial | Q-Sampler only |
| Freeze, Bounce in Place | Built | dawbreaker-track-freeze, BounceInPlace |
| Flatten, Commit | Missing | |
| Slip, shuffle, spot | Missing | |
| Groove extraction | Missing | |

### 10. MIDI
| Item | Status | Gap |
|---|---|---|
| Retrospective MIDI record | Built | Capture (Shift-R, `Session+Flashback.swift`) |
| Retrospective overdub | Missing | |
| Smart Quantize | Built | Quick Quantize Classic/Smart (541163d) |
| Groove Pool | Missing | |
| Ghost notes from other tracks | Built | `Session+GhostNotes.swift` |
| Chord detection and labels | Built | `Engine/ChordDetection.swift`, audio editor chords |
| Global Chord Track | Missing | |
| Strum | Built | Strum & Expression |
| Humanize | Built | |
| Probability, ratchet, conditional trigs | Partial | step sequencer has chance and repeats; per-note in the roll missing |
| MIDI Transform, scale fold, velocity curves | Missing | |

### 11. Creative stock plug-ins
| Plug-in | Status | Notes |
|---|---|---|
| SUPER SAMPLER | Missing | next batch; existing BITCRUSHER and DOWNSHIFT DSP reviewed for reuse |
| SHAPESHIFT | Missing | builds on FORMANT's LPC formant engine and PITCHLINE's shifter, not a copy |
| DUST, FRACTURE, MOTION, PHANTOM, MEMORY, AFTERLIFE, IMPACT, PULSE, RESONANCE | Missing | FRACTURE overlaps TIMEBOMB and PULSE overlaps DETONATOR: extend or share their engines instead of duplicating |

### 12. Mixing and mastering
| Processor | Status | Where |
|---|---|---|
| Dynamic EQ | Built | PRISM EQ (dynamic + spectral per band) |
| Multiband compressor | Built | QUADPRESS, MULTIPRESSOR |
| Spectral compressor | Partial | PRISM SPECTRAL per-bin; no stand-alone |
| Adaptive resonance suppressor | Built | DEFUSE |
| True Peak limiter | Partial | ADAPTIVE LIMITER / LIMITER; oversampled true-peak ceiling to verify |
| De-esser | Built | DE-ESSER |
| Multiband saturation | Missing | |
| Convolution reverb with IR import | Missing | |
| Denoiser, de-reverb | Missing | |
| Subharmonic generator | Built | BUNKER |
| Phase and timing alignment | Partial | OFFSET (manual sample delay); automatic alignment missing |
| Loudness meter LUFS-I/S/M, LRA, dBTP | Built | LUFS METER; standard conformance test to add |
| Reference matching | Built | MIRROR EQ (spectrum); dynamics matching missing |
| Mastering assistant, editable | Built | FINISHER |

### 13. Universal modulation router
Missing. Per-plug-in modulation exists (VECTOR mod slots, MS26), no shared router.

### 14. Automation and mixer
| Item | Status |
|---|---|
| Read / Touch / Latch / Write | Built (`AutomationMode`) |
| Trim mode, curve shapes | Missing |
| VCA groups, mixer snapshots | Missing |
| Folder and summing stacks | Built (track stacks) |
| Pre/post-fader sends, sidechain, PDC | Built (send modes, sidechain keys, LatencySelfTest) |

### 15. Sampling
| Item | Status |
|---|---|
| Q-Sampler slicing (transient, manual), zero crossing, reverse, Follow Tempo, BPM and key | Built |
| Drag slices to MIDI, normalise, optimise, sixteen typing keys, C1 chromatic default | To audit |
| Link import | Waiting on the owner's choice (the bundled video-page extractor breaks the names rule and that site's terms) |
| Velocity layers, round robin, choke, per-pad pitch/env, outputs, kit classification | Partial (BreaKing engine has layers, round robin, choke) |
| Offline stem separation | Built (HTDemucs, off the audio thread) |

### 16. Workflow
| Item | Status |
|---|---|
| Templates, recent plug-ins, favourites, autosave and crash recovery | Built |
| Command palette, custom shortcuts, project versions, Collect and Save, stem / batch export | Missing |

### 17–19. Engine, performance, regression
Ongoing in every batch: each push lists the checks run and the CPU figures measured.

## Measurements
| What | Result | Where measured |
|---|---|---|
| Diagnostic breadcrumb write | 0.55–0.78 ms per stage | Linux, tools/diagnostics |
| PRISM EQ 24 bands | 1.06–1.41 % of one core (budget table), 1.42–1.89 % measured | Linux, tools/prism |
