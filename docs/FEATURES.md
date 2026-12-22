## Native C++ audio core: amp room, REVERSE, ECHO, kit delays
- **Next build:** DAWBREAKER.swiftpm/Native/AmpRoom.cpp (new): `daw_cabinet_mic_run` (CABINET's mic chain after the speaker slots, two-lane filters), `daw_jazz_preamp_run` / `daw_jazz_chorus_run` (JAZZ AMP 120 around its EQ: preamp, spring, triangle LFO, BBD chorus / vibrato), `daw_spring_reverb_run` (SPRING REVERB, peak out). Native/Delays.cpp: `daw_reverse_run` (REVERSE), `daw_echo_run` (ECHO). Native/KitTime.cpp (new): `daw_offset_run`, `daw_tapgrid_run` (pans per block), `daw_halo_run`. Native/DSPBlocks.h (new): shared delay / tap / glide / GainRamp / biquad / one-pole / allpass / DC-blocker / noise pieces; Delays.cpp, Reverb.cpp, Amps.cpp use it. `SpringTank` = `DAWSpring`, `ReverseReader` = `DAWReverseHead`, `GainRamp` = `DAWGainRamp`; Swift `Allpass1`, `TapVoice` and the Swift loops removed. tools/native amproom.swift, kittime.swift, delays.swift (REVERSE, ECHO): bit-identical, 440 checks; soundlock modules 303/303, stock 251/251. Linux: CABINET −38 % instructions, TAPGRID 1.50 → 0.77 %, HALO 1.87 → 1.29 %, ECHO 0.147 → 0.079 %, JAZZ 0.50 → 0.39 %, SPRING REVERB 1.50 → 1.31 %, REVERSE 0.173 → 0.154 % (four windows in one four-lane step). Untested on iPad.

## Q-Sampler steal fade ends silent
- **Next build:** Native/QSVoice.cpp: a voice whose 4 ms steal fade reaches zero stops on that sample, so the rest of its 16-frame stretch stays silent (it played at full level, a tick). tools/qsvoices adds STEAL FADE (the stolen note's gain over the fade, at all 16 stretch offsets, never returns once at zero: 1.000 before, 0.000 now) and re-records NOTCH STEAL; tools/soundlock stock re-records only Q-Sampler "engaged high" (250 of 251 settings unchanged).

## Native C++ audio core: MS26 voice loop in two passes
- **Next build:** Native/MS26Voices.cpp: `runPlain` renders a lane group's stretch as two loops when no lane has FOLLOW on (oscillators, PWM, mixer, DRIVE and the audio-rate cords into PWM / DRIVE first, into a 16-frame buffer; then both filters, AMP and PAN with their cords, steal fade), then `addLanes` sums the lanes four samples at a time (transposed, lane 0 + 1 + 2 + 3 in floats as before). `runGroup` (one loop) stays for FOLLOW. Bit-identical (soundlock ms26 701/701). Audio loop 55–60 → 41–43 cycles per sample on the Linux box (−26..−29 %, INIT chord states, min of 4,000 runs, same output bytes); tools/cpu MS26 rows −17..−24 % in alternating runs (INIT 0.39 → 0.31 %, quiet-box best 0.32 → 0.25 %). Untested on iPad.

## Track stack fold key and drop-from-behind sections
- **Next build:** close slides back: `Motion.foldStack` runs the press in the stack's spring, so a closing stack's rows (`StackDrop.target`, the press's own transaction) slide up behind the main from where they are; opening rows still start from their own state (`shown`, new rows). Closing is that one spring only (the row's own state no longer also animates a close); opening rows start from their own state. Rows carry `.transition(.identity)`. Header fold key, mixer folder key and Expand / Collapse Stack all use it. Untested on iPad.
- **Next build:** UI/StackFoldViews.swift (new): `StackFoldKey` (a header key, M S R size and key face, replaces the chevron on stack mains), `StackPlatesGlyph` (lid in the stack's colour, two plates gathered behind it closed and hanging indented open, moved with the stack's spring; also the mixer's `MixerFolderArrow`), `StackFoldRow` (each Tracks area row with its 2 pt gap; inside a moving stack it moves with the block, drawn only below the main's bottom edge, laid out at height × shown so the rows under the stack glide). Model/StackFold.swift (new, pure): `StackFoldPlace` (block offset and drawn window), `StackFoldBox`, `Project.foldLineage` / `foldRows` / `foldPlaces`, R STACK FOLD. Model/Session+StackFold.swift: `foldStack` (header key, mixer folder key, Expand / Collapse Stack; model changes at once, rows stay drawn for `MotionSpec.stackFoldSettle`), `foldArrangeRows`. UI/Motion.swift: `Motion.stackFold` (critically damped spring, response 0.24 s, retargets mid-move; Reduce Motion = the short fade), `Motion.isStackFold`. UI/TracksAreaView.swift: headers and lanes draw `foldArrangeRows`; the paged area's no-animation transaction (since 311c21e2, which had silently stopped the old `.folderDrop` stack transitions) lets the stack's spring through. tools/stackfold (rules, source, cost: 0.5–0.7 ms per press on 1,000 tracks, about the same as `arrangeTracks` on every redraw). Untested on iPad.

## Metal drawing for waveforms and clip notes
- **Next build:** DAWBREAKER.swiftpm/Graphics (new): `DrawList` / `DrawLayer` (a view's drawing as layers, each one colour's rects, ellipses, bands and polylines filled or stroked as one) and `DrawBatch` (GPU instances, packs of four layers, off-screen shapes culled), `MetalCanvas.swift` (`MetalCore`: one device, queue and three pipeline states; `MetalDrawing` / `MetalDrawView`: CAMetalLayer, presented with the Core Animation transaction, three reused instance buffers, never waits for the GPU), `DrawShaders.metal` (one render pass per view: fills add exact area coverage into a memoryless RGBA16F target, strokes OR 32-sample masks into a memoryless RGBA32Uint target, mitred corners like the old path stroke, one composite per pack). On it: `RegionWaveformView` and `MiniNotesView` (Tracks area), the audio editor's waveform (chord names stay in a Canvas above), the live take's waveform (the REC band stays in a Canvas below) and both Q-Sampler waves (labels and window box stay in Canvases). `WaveformPainter.add(to:)` builds layers; its GraphicsContext drawing is removed. xcode/generate.py copies Graphics/*.metal. tools/metal (R METAL, 52 checks: layouts vs the .metal, packing, a line-for-line Swift copy of the shader against a 32 x 32-sample reference of the old path fills and mitred strokes: fills mean 0.02–0.83 of 255, outline mean 4.2 with the same ink, controls that must fail). tools/frame and tools/rollkeys rules follow the new code. Slice markers are now one layer per colour (overlapping markers no longer double up). Untested on iPad.

## Native C++ audio core: MS26 control code
- **Next build:** DAWBREAKER.swiftpm/Native/MS26Control.cpp (new): `daw_ms26_render` renders a lane group's block in C++ (gather, a control tick per 16- or 8-sample stretch, `daw_ms26_run`, scatter): both envelopes, LFO, glide, de-zipper, patch-bay outputs and cord sums, legacy mod matrix, MOD wheel vibrato, KB TRACK, filter coefficients, PWM / DRIVE / AMP / PAN ramps, steal fade, FOLLOW GATE. Voice state = `DAWMS26Voice` (Native/DAWNative.h) in `MS26Voice.core`; note on / off, retune, restart, sample rate, smoothing snap, block prep and `daw_ms26_cords_changed` are C++. Swift `EnvelopeGenerator`, `MS26FilterCoefficients`, `MS26AudioCords`, `controlTick`, `gather` / `scatter` removed. 2^x and KB TRACK log2 memoised per voice. Bit-identical (soundlock ms26 701/701); MS26 instructions −7..−8 %, control part −21 %. Untested on iPad.

## Native C++ audio core: saturation
- **Next build:** Native/Saturation.cpp (TAPE CASSETTE tape, DISTORTION op-amp stage, OVERSCREAM clipper, SAT-X three bands, all at 2x), Native/VintageAnalog.cpp (VintageCircuit nodal solve, graphic network, VintageStage, VintageTransformer), Native/MicDrive.cpp (MIC CHECK DRIVE), Native/DSPMath.h (shared Swift-exact min / max / tanhFast). Catalog/Modules/FXDrive.swift renders in 256-frame chunks: glides into ChunkLanes, then one native call per channel inside Oversampler2x.oversampled. Engine/VintageEQDSP.swift and Engine/Kit/MicCheckDSP.swift oversample a chunk at a time (Oversampler2x.upsample / downsample into buffers). SUPER SAMPLER stays on its per-sample path: its block form measured 1.4 % more instructions (its core is Swift), so it waits for its core's port. Swift per-sample loops these replaced removed (VintageStage/VintageTransformer/VintageCircuit/VintageGraphicNetwork ticks, MIC CHECK colour). Output bit-identical on all 101 rack effects and the kit effects at 44.1 / 48 / 96 kHz with knob moves. Untested on iPad.

## Native C++ audio core: shared EQ filters (stage 3)
- **Next build:** DAWBREAKER.swiftpm/Native/Filters.cpp (new): `daw_svf_cascade` / `daw_svf_cascade2` (PRISM EQ band sections, one call per band in `PrismEQProcessor.runChain`) and `daw_biquad_pair_cascade` (Engine/DSPKit.swift `DAWBiquadChain`, mask-selected sections). SCULPT, DESK, HERITAGE (Catalog/Modules) and FINISHER ASSIST EQ (Engine/Kit/DynamicsFXDSP.swift) run their EQ through it. Bit-identical (tools/native/filters.swift, sound lock unchanged); SCULPT −20 %, DESK/FINISHER −38 %, PRISM −33 % CPU on the Linux box. tools/prism links the native core. Untested on iPad.

## Snap modes (Main / Line / Cell / (none) / fixed) and Input Quantize
- **Next build:** Model/Snap.swift: `SnapValue` cases Main, Line, Cell, (none), then 1/4 step, 1/2 step, Step, 1/6 step, 1/3 step, 1/2 beat, Beat, 1/6 beat, 1/3 beat, Bar, 2 bars, 4 bars. 1/4 beat removed (same length as Step; a saved 1/4 beat opens as Line). `menuGroups` gives the menu sections (Steps, Step Triplets, Beats, Beat Triplets, Bars), each fine to coarse. Cell is now the zoom line's size (was half of it), and `place` puts an event at the start of its cell (Line and fixed values: nearest line). `shift` handles moves: Cell counts cells crossed from the grab point. `resolved(main:)` gives Main in the piano roll and the audio editor (newly offered there), `readout` / `chip` give the key text ("Line 1/16", "Main Beat"). `InputQuantize` plus `AppSettings.inputQuantize` (Settings › App › Recording, off by default): recorded MIDI note starts go to the nearest line of the Tracks snap when it is a fixed value, lengths kept (Session+Record drain and close). Snapping goes through `place` in Session.snapBeat, audioSnap, roll scissors, and through `NoteDragShift(snap:grab:)` for roll moves. Menu: UI/AnalogKit.swift `SnapMenuItems(lineBeats:beatsPerBar:)`. tools/snapzoom (R SNAP MODES: place, shift, Main, readouts, Input Quantize, every value once, no two lengths alike). Untested on iPad.

## Native C++ audio core (stage 1)
- **Next build:** amps, cabinets, reverb rooms and delays in C++. Native/Amps.cpp (`daw_tube_amp_run`, `daw_bass_amp_run`, `daw_pre_amp_run`; `TriodeStage` = `DAWTriode`, `ToneStack` = `DAWToneStack`), Native/Reverb.cpp (`daw_room_run`: `EarlyReflections` + `FDNReverb`, per 256-frame stretch), Native/Delays.cpp (`daw_digital_delay_run`, `daw_tape_echo_run`; `CrossfadeTap` = `DAWCrossfadeTap`); speaker models, JAZZ AMP EQ, amp filters and TONE CONTROL on `DAWBiquadChain`. All bit-identical (tools/native amps/reverb/delays references; soundlock modules 303/303, stock 251/251, rcce, mixer). Linux timings: tube amp 4 stages 1.43 → 0.68 %, SVT CLASSIC 1.01 → 0.47 %, PRE AMP 0.69 → 0.43 %, reverb room 0.49 → 0.38 %, DIGITAL DELAY 0.128 → 0.093 %, TAPE ECHO 0.134 → 0.128 %. Untested on iPad.
- **Next build:** SUPER SAMPLER's whole core in C++: Native/SuperSampler.cpp `daw_ss_run` (input gain, PRE, RATE / BITS / DRIVE in ORDER at 1x or 2x, POST, NOISE, GAIN MATCH, aligned MIX, QUALITY dip, OUTPUT, 32-frame control rate; both channels' filter cascades as two lanes). State in `DAWSuperSampler` (DAWNative.h); `SVFSection` / `SVFCascade` / `Glide1` are typealiases of `DAWSVFSection` / `DAWSVFCascade` / `DAWGlide1`; `Oversampler2x.native` lends the rings; Native/Oversampler2x.h and DSPMath.h (`push`, `read`, `bipolar`, `unit`) shared, the copies in Delays.cpp and Reverb.cpp removed. tools/native/supersampler.swift: the old Swift engine frozen, 1,928/1,928 renders bit-identical (outputs and meters); soundlock modules 303/303, stock 251/251. Callgrind −9 to −22 % instructions by mode. Untested on iPad.
- **Next build:** Mixer channel strip in C++ (migration step 5): Native/MixerStrip.cpp `daw_strip_trim`, `daw_strip_fader_pan` (Balance at rest / gliding, Stereo Pan, pan bypassed; fader × mute/solo/VCA glide; pre and post meters; the Post Fader gain ramp) and `daw_send_add` (gliding sends, fixed scale or following the fader). Each works a 64-sample chunk's gains first, then scales, pans and meters; mute at exactly 1 and centre pan skip their × 1 multiplies (no bit changes). `ChannelNode.renderStrip` / `renderFaderAndPan` / `addSend` call them whenever a control moves; settled blocks keep the Accelerate path. Engine/NativeMixer.swift (DAWGlide / DAWStripMeter glue), `SmoothedValue.state`. tools/native/mixer.swift: the old Swift loops frozen as the reference, bit-identical on six signals × three pan modes + sends, timings (Linux x86: fader automation 0.044 → 0.041 %, fader + pan 0.055 → 0.048 %, Stereo Pan 0.093 → 0.079 %, send 0.016 → 0.014 % of one core). tools/soundlock part `mixer` (real graph, six tracks, two auxes, four scenarios; reference written from the pre-change code). tools/sends and the knob-taper mixer builder link the core. Untested on iPad.
- **Next build:** instrument voices in C++. Native/QSVoice.cpp (`daw_qs_voice_run`): Q-Sampler's sample loop (envelopes, Hermite / grain / Freeze reads, forward-loop crossfade, region fades, drive or LUSH soft clip, TPT filters 12/24 dB, Hot Cue pad filter, level and pan ramps, steal fade, loop / region ends) for one voice over one 16-frame control stretch; Engine/QuickSamplerDSP.swift keeps the control rate, voice state in `DAWQSVoiceState` (`QSVoice.dsp`), Freeze stream read ahead per stretch. Native/MS26Voices.cpp (`daw_ms26_run`): MS26's four-lane voice loop (both oscillators per wave pair, noise, mixer, DRIVE, HP + LP filters, amplifier, steal fade, FOLLOW, PAN, lane sum into the output) per control stretch; `MS26LaneGroup` is now the shared `DAWMS26Group`. Both bit-identical (tools/soundlock stock 251/251, ms26 701/701; tools/qsvoices R QS VOICES, 9 cases × 2 block patterns). tools/native/check.sh now requires tools/native/swiftc in every script that compiles any app file calling the core (getstarted, qsplayhead wired). Linux best-of timings: Q-Sampler plain 0.43 → 0.30 %, slices 0.31 → 0.12 %, Hot Cues 0.24 → 0.09 %, steal 0.66 → 0.29 %, LP24 + drive 2.59 → 2.54 % (libm tanh bound); MS26 INIT 0.76 → 0.71 %, Silk Chords 0.86 → 0.80 %, Cross FM Bell 1.43 → 1.27 %. Untested on iPad.
- **Next build (tools only):** tools/soundlock (R SOUND LOCK): every stock effect's and instrument's output hashed bit for bit against tools/soundlock/reference (101 500-series modules, every kit effect and instrument, PRISM EQ, DOWNSHIFT, Q-Sampler, MS26 INIT + 700 factory patches, RED CLIP 1x/2x/4x, CONSOLE E, BreaKing), defaults and every control at 27 % / 73 %, seven test signals or three MIDI scripts, uneven blocks, AudioRandom.fixedSeed; UPDATE=1 renders twice before writing. Knob-taper / knob-depth / face-audit builders link the native core again; MS26 and Q-Sampler builders compile again. docs/ARCHITECTURE_MIGRATION.md.
- **Next build:** DAWBREAKER.swiftpm/Native (new): DAWNative.h (C interface, the Xcode build's bridging header), Oversampler2x.cpp (C++20, `daw_os2x_upsample` / `daw_os2x_downsample`, contraction off, bit-identical). Engine/DSPKit.swift `Oversampler2x.oversampled` calls them per 256-frame chunk (the Swift `upsample` / `downsample` stay for per-sample users). Package.swift `DAWNative` C++ target; xcode/generate.py copies Native; xcode/project.yml bridging header, C++20, no exceptions / RTTI. The app no longer builds in Swift Playgrounds (C++ needs Xcode). tools/native (R NATIVE: bit-identity on six signals, timing Swift 0.138 % → C++ 0.110 %, build and real-time source rules) and tools/native/swiftc (links the core into the 45 Linux checks that compile DSPKit.swift). tools/isolation (R TRACK ISOLATION, real mixer graph, bit for bit). Plan and audit: docs/ARCHITECTURE_MIGRATION.md. Untested on iPad.

## Plug-in windows draw less while several are open
- **Next build:** Resources/PluginFaces/dbface_host.js `soundUnread`: PRISM EQ skips the repaint a sound feed alone would cause while the processor's own picture (`prismLive`, about 30 a second) is fresh, since nothing then reads the fed sound and the frame would be the same pixels (EQ Match, a spectral band without the processor's movement, or a stale picture still repaint on every feed); half as many PRISM EQ repaints. dbface_hud.js `shadowCard`: a floating card's blurred shadow (HUD faces' `hudGlass`, PRISM EQ's band HUD in dbface_f7.js) drawn once into a bitmap at the canvas's own pixels and sub-pixel offset, copied in after, redrawn on a new size, place, scale or fill; about a fifth less per PRISM EQ frame. tools/pluginfaces behave.js: quiet-feed and cached-shadow checks (worst channel step 1). Untested on iPad.

## HUD slider touch area
- **Next build:** UI/InstrumentHUD.swift `FaceHUDSlider`: the track's content shape runs from 3 pt above to 8 pt below the drawn 22 pt track (33 pt), inside the cell's own spacing and padding; the value still follows the finger's x. Untested on iPad.

## Flex Pitch in the audio editor

- **Next build:** Model/FlexPitch.swift (new, pure): `FlexEditorMode` (Flex Pitch + the four Flex Time stretch modes), `NoteReset` (seven right-click Reset items), `FlexHotSpot` (six hot spots on a note block ≥ 72 × 12 pt, middle band left to the block), `FlexPitchMIDI` (edited notes → MIDI per region pass, cut to the region, velocity −48…0 dBFS → 1…127). Model/NoteTune.swift: `TunedNote.driftIn` / `driftOut` (the movement off the centre at the note's first / last 120 ms, at most a third of it, raised-cosine eased; split keeps the scoop on the first half and the fall on the second, join takes the last fall; older notes decode with both 1), `fineCents`; `NoteParam.fine` (−49…+49 ¢ inside the semitone), `.driftIn`, `.driftOut`; HUD main rings Pitch / Fine / Drift / Vibrato / Level, More Drift In / Drift Out / Formant / Length / Time. Engine/NoteTuneDSP.swift reads the edge amounts. Model/Session+FlexPitch.swift: `toggleAudioFlex`, `setAudioFlexMode` (Flex Time modes set the regions' Stretch Mode, one undo), `resetNotes`, `createMIDITrackFromFlexPitch` (analyses missing clips first via `detectNotes(done:)`, new MS26 track under the audio track, one undo). Editors/TuneNoteEditorView.swift: `NoteEditorSource` (`init(trackID:)` for the audio editor, starts at the waveform's scroll and zoom), hot spots drawn and dragged (SELECT, PITCH · TIME; fine key ×0.2), pointer hover, right-click menu. Editors/AudioEditorView.swift: Flex key + mode menu, notes replace the waveform in Flex Pitch, Functions › Edit › Create MIDI Track from Flex Pitch Data. UI/Shortcuts.swift ⌘F. UI/TracksRegionView.swift: double-click a clip with the Pointer opens the editor. R FLEX PITCH (Tests/NoteTuneSessionSelfTest.swift); tools/notespage section 4 (Fine −20 ¢ heard at −21 ¢, Drift In 0 / Out 200 %: scoop 90 → 2 ¢, fall 80 → 155 ¢, middle untouched, renderer moved at the edges only). Untested on iPad.

## Right mouse button as a tool (Settings › View › Mouse)
- **Next build:** Model/CursorRules.swift: `RightClickMode` (Opens Context Menu / Is Assigned to a Tool / Opens Tool Menu) and `RightClickRule` (pure: menu off the editing windows or under a floating window, the assigned tool kept to the window's pie tools, defaults Scissors / Pencil / Scissors, `tool(in:rightHeld:normal:)`). Model/Settings.swift: `rightClickMode`, `rightClickTracksTool`, `rightClickRollTool`, `rightClickAudioTool`, `rightClickTool(_:)`, `setRightClickTool(_:window:)`. UI/ToolCursor.swift: `PressDownTracker.rightButton` decides each right-button press as it goes down (before the cursor latches its shape); `PressDown.rightHeld` while held as a tool, `PressDown.rightPressOpensMenu`; Opens Tool Menu opens the touch pie (`showTouchToolBubble`, pick = main tool). Model/Session+Tools.swift: `activeTool` returns the right button's tool in its window while held; `activeTrackTool` sets the toolbar mode aside. UI/DAWMenu.swift: the secondary-click recogniser stands aside when the press was a tool or the pie; Control-click unchanged. UI/SettingsAppPanes.swift: View › Mouse section. R RIGHT CLICK in tools/cursor. Untested on iPad.

## Q-Sampler Freeze loop

- **Next build:** Engine/QSFreeze.swift: `QSLoopMode.freeze` (Loop menu, Classic and Recorder; `repeats` false, so the voice never wraps). `QSFreezePrint` (main thread, carried by `QSRuntime.freeze`, rebuilt by `QSFreezeKey` when LOOP START / END, Reverse or the rate change): the loop's average spectrum at the level of the frame ending at LOOP END, each steady partial turning at its own frequency (read from three frames a hop apart) with its neighbouring bins locked to it, unsteady bins given a random turn each hop; 4,096-point frames at 48 kHz, hop 1,024, Hann overlap-add. `QSFreezeVoices`: each voice slot's phasors, overlap-add and stream ring (memory mapped on demand), one inverse FFT per hop per channel (one for a mono sample), phasors set back to size every 1,024 hops. The voice melts linearly (equal power with that switch) from the sample into its stream across LOOP START → LOOP END and plays the stream alone after, at its pitch (key, bend, glide, modulation); reverse freezes at LOOP START. `QSHermite` shared by the voices and the stream. Stock/QuickSamplerStock.swift `pickLoop`: Freeze on a whole-sound loop lands on the held body (`QSFreeze.autoLoop`: LOOP END on the last 10 ms still within 6 dB of the loudest, LOOP START 80 ms before). UI/QuickSamplerFace.swift: Freeze in the Loop menu, no X-Fade knob for it, band reads FREEZE. Tests/QSFreezeSelfTest.swift (R QS FREEZE), tools/qsfreeze; QSFreeze.swift added to the checks that build the voice engine.

## External clock sync with hardware (lock, start, clock while stopped, sync pulse)
- **Next build:** Model/ClockSync.swift (new, pure): `ClockTickLog` (96-tick least-squares tempo and beat line, gap restart), `ClockFollowState.beat(at:)` (nil after 0.25 s / 8 ticks of silence), `ClockLock` (jump ≥ 50 ms, start closing at 1 ms, settle under 0.2 ms, at most blockFrames/64 and 32 samples per block; cycle fold and short-way gap), `ClockGrid.forEach` / `freeRun`, `PulseWriter`. Engine/MIDIClock.swift: `MIDIClockFollower` logs ticks under a `RealtimeLock`, Start/Continue bump `run`, Song Position while stopped bumps `located`, tempo reported after 12 ticks then ≥ 1 s apart and ≥ 0.05 BPM; `MIDIClockOutput` jump test is run / lap (not frame continuity), Clock While Stopped free-runs ticks, `renderPulse`. Engine/AudioEngine.swift `followExternalClock` (once per callback: starts the run where the clock is heard, output latency + delay compensation + Offset; nudges or jumps), locates / Return dropped while the clock runs, `.transportSettings` rescales the song frame to keep the beat, Sync Pulse written after the mix (`setPulseOutput`, outputs opened by `wantedOutputChannels`). Engine/MidiTrackPlayer.swift: a block within 64 frames (or the same beat) of the last, same run and lap, is not a seek (`jumpToleranceFrames`). Model/Settings.swift: `clockWhileStopped`, `syncPulse` (`SyncPulse`), `clockOffsetMilliseconds`. UI/SettingsProjectPanes.swift: Offset, Clock While Stopped, Sync Pulse rows. Session: `followExternalStart`, follow callbacks no longer locate. R CLOCK SYNC (Tests/ClockSyncSelfTest.swift), tools/clocksync. Untested on iPad and with hardware.
## Fast Export Mix

- **Next build:** offline renders (`AudioEngine.runOfflineBody`) pass `renderWorkers` to `GraphSnapshot.render` whenever Use All CPU Cores is on, so every track's front renders on all cores each 4,096-frame block whatever the spread switch says (bit-identical to one core: tools/dspsession). Export Mix and DUB write WAV / AIFF / CAF / MP3 at the project rate through `ExportStream` (Engine/DubEncoder.swift) while the mix renders: blocks gathered into `DubEncoder.chunkFrames` chunks, written on the stream's own queue (8 chunks in flight at most), byte-identical to the render-then-encode path (R EXPORT self-test); other formats and rate changes keep the float WAV + `DubEncoder.encode` pass. `MP3File` shared by both paths. MP3Encoder: scratch buffers made once, each gain tried once, early stop when one channel overruns the budget, Huffman table costs per span cached; 2.9x faster on the Linux box, output identical across 32 / 44.1 / 48 kHz × 128-320 kbps; tools/mp3 passes. Untested on iPad.
## One tap picks one clip; 500 RACK module identities

- **Next build:** Model/RegionSelection.swift `selectRegionForTap` (a tap without a drag leaves only the hit clip picked) used by the clip tap in UI/TracksRegionView.swift; `selectRegionForDirectHit` (press that starts a drag) still keeps an explicit group. Stock/Series500Insert.swift `RackSlot.uniqueNestedModules` lets Model/ProjectStore.swift's identity repair make the modules inside a 500 RACK insert unique across channels, with automation following. Tests: R CLIP MUTE (Tests/PluginWindowSessionSelfTest.swift), R DSP ISOLATION (Tests/SelfTest.swift, reads the module inside the insert), tools/pluginidentity (500 RACK modules), tools/takemove, tools/clipmute.
## Steady playback in heavy sessions

- **Next build:** Engine/RenderAhead.swift: `AheadTrack` keeps a source ring (the front before the plug-ins, tapped in `GraphSnapshot.renderFrontBody(sourceTap:)`) beside the finished ring, both 4,096 frames (was one ring of 8,192). A control change (`serve(control:)`) no longer drops the ring and reruns the source: `replaySource` feeds the source frames already made into the live plug-ins (`renderFrontBody(replayed: true)`, no MIDI out) and the instrument resumes live on the frame it had reached, so `MidiTrackPlayer` never sees a jump. Not wanted (target, multi-core switch off) = drain, never drop; a worker that falls short keeps finished chunks. `AheadRenderer.takeWorkTicks` goes into the multi-core switch's work (it flapped off/on every ~4 s under load). Ahead workers: time-constraint on the chunk period (`AheadRenderer.schedule`, 50 % computation), no device workgroup. tools/dspsession note-list check (312 notes: before +8, now exact); AudioGraph compiles on Linux again (`SpacesRoom.effectTypeID`). Untested on iPad.

## Quick Track swipe-down follows the finger

- **Next build:** swiping the Quick Track header down moves the whole window 1:1 with the finger (was the header alone at 0.35×), a fifth of the move upward. Release hides it past 40 % of its height or on a downward flick over 500 pt/s (a flick back up keeps it); the slide-out and the snap-back are springs started at the finger's speed, read from its last 50 ms (`SwipeDismiss`, `SwipeVelocity` in Model/SwipeDismiss.swift; `QuickTrackSwipe` in UI/QuickTrackView.swift, offset redrawn alone per move). A drag the system cancels settles back; Reduce Motion uses the dock's fade. R SWIPE self-test; `tools/swipedismiss/check.sh`. Untested on iPad.

## Undo history list on the Undo key

- **Next build:** right-click, two-finger tap or Control-click on the Undo key opens `UndoHistoryList` (UI/UndoHistoryMenu.swift) in the app-drawn menu panel: every undo step, newest first, 5 rows of 44 pt showing and the rest in a lazy scrolling list, with "UNDO HISTORY · n STEPS" above. A row takes that step and every newer one back as one move (`Session.undo(steps:)`, `UndoHistory.undo(steps:current:)`); each goes onto the redo list on its own, so Redo brings them back one at a time. `UndoHistory` has no step limit any more (was 200); snapshots share the unchanged parts of the song. R UNDO HISTORY self-test; `tools/undohistory/check.sh` (21 / 21, 5,000 steps back at once 0.2 ms). Untested on iPad.

## PITCHLINE and FORMANT vocal quality

- **Next build:** Engine/Kit/PitchLineEngine.swift: `PitchLineShifter.bandLimited` (PITCHLINE always, FORMANT while PITCH or ROBOT moves the notes) runs the input through `ShifterGuard`, a 4th-order Butterworth low-pass at 0.45 × rate ÷ read speed, faded in over the first semitone up; the head reads with `DelayLine.readCubic` (4-point Hermite, Engine/DSPKit.swift). `FormantLPC.color`'s peak guard is a smoothed gain (1.5× input peak, 0.5 ms down, 50 ms up) with a hard limit at 1.8× instead of a per-sample clamp at 1.5×. Engine/Kit/FormantDSP.swift: envelope from the sung (pre-shift) voice, harmonic peak-hold, held under the fundamental, lifter 60 % of the period (1.4–3 ms); bin gain = envelope at f·2^(−target/12) − envelope at f·2^(−moved/12), so PITCH keeps formants unless LINK; SHIFT eases out on unvoiced sound (~10 ms); gain range −30…+30 dB; tracker runs while the stage runs. Measured (synthetic vowel, 48 kHz): PITCHLINE TRANSPOSE +12 clean-ness 11.7 → 30.7 dB (dry 29.6), +7 22.9 → 28.2 dB, −12 hash bursts on 30 % of 2 ms frames → none; FORMANT PITCH ±7 / ±12 formant error 4.0–6.1 dB → 0.6–1.8 dB. CPU (Linux box): FORMANT ON 1.15 → 1.70 %, PITCHLINE 0.51 → 0.73 %. tools/pitchline FLEX TUNE step check allows a 0.05-cent reading wobble once the full vibrato is kept (the reader's own noise). Kit 353/353. Untested on iPad; real-voice listening pending.

## Notices as a live pill from the top

- **Next build:** every `session.flash(…)` line and Learn MIDI's prompts show in `NoticePillLayer` (UI/NoticePill.swift), a top overlay in UI/RootView.swift that replaced the bottom toast: drops in on a spring (`NoticePillSpec`), a new line morphs the same pill, sits under ExportProgressChip during a background export, pass-through touches, VoiceOver announcement, Reduce Motion fade. `Session.transientSerial` makes only the latest line's 2.5 s timer clear it. R NOTICE self-test; `tools/noticepill/check.sh` (16 / 16). Untested on iPad.

## Settings peek while dragging a colour slider

- **Next build:** dragging the Workspace Background hue slider fades the Settings window and scrim out (`SettingsWindow.peek`, `\.settingsPeek` environment binding set from the slider's `onEditingChanged`, `SettingsPeek.hiddenOpacity` keeps the slider tracking, `.motion(.window, open:)`); release fades it back. iPad check pending.

## Quick Track card tap toggles its plug-in window

- **Next build:** a tap on a Quick Track card (header or body; instrument, MIDI FX, Audio FX) opens its plug-in window, a second tap closes it (`Session.togglePluginWindow`, `Session.pluginWindowShowing` in Model/Session+PluginWindows.swift). A window that is open but tucked, hidden by Shift-V or on another track opens instead. The card menu's Open only opens. Self-test lines in Tests/PluginWindowSessionSelfTest.swift (R PLUG-IN WINDOWS). iPad check pending.

## PRISM EQ band controls

- **Next build:** PRISM EQ is never taken out for its delay (see Live playing below); the live-limit notice is gone.
- **Next build:** the face draws what the processor measures (UI/PrismFaceLive.swift → `__dbf.prismLive`, dbface_f7.js `liveOf` / `calc`): input, output and side chain key spectra in dBFS on the face's grid (tap `PrismAnalyzerTap`), each band's movement and detector level (`PrismMailbox.readLevels`, `PrismSpectralStage.level`), the spectral stage's movement shared between overlapping spectral bands, AUTO GAIN's trim; repaints from it even with no sound fed to the page. SC menu is the slot's real side chain (None, Input 1-2 / 1 / 2, tracks and auxes; act `KEY` → `PrismFaceLive.pickKey`). Spectral bins take the band's deepest point within half a bin (`PrismSpectralStage.weigh`), so low bands reach their range. Tests: R PRISM SPECTRAL (Tests/PrismProSelfTest.swift), tools/pluginfaces/prism_hud.js.
- **Next build:** graph-first face: `bare` faces skip the title strip (dbface_host.js `schromeBare`), meters / output column / chips row removed, slim `bottomBar`, output panel (`drawOutputPanel`), instances panel (`drawInstances`, slide-up, red clash glow) fed live by UI/PrismInstanceFeed.swift through `PluginFaceSource.faceLive` (`__dbf.others`, `OPEN INSTANCE`); the SwiftUI Instances page is gone (UI/PrismWebFace.swift). PRISM EQ joins REBUILT (dbface_rebuilt.js). Tests: tools/pluginfaces/prism_hud.js.
- **Next build:** band card docked at the foot of the graph (`drawBandHUD`, `CARD_H`): FREQ / GAIN / Q rings, shape + stereo placement drop-downs, ‹ › band picker, ✕, slope as a drag value; curve-drag band creation (`curveAt`, `newShape`), pointer hover preview (`hover` / `drawPreview`, dbface_host.js `hoverAt`), tap on a band's coloured area selects (`areaHit`), multi-band drag scales gains. Tests: tools/pluginfaces/prism_hud.js.
- **Next build:** dynamic range ±30 dB with graph range handle (`bandHandles` / `dragHandle` in dbface_f7.js, zero range turns dynamics off), Option + wheel range (`F.altWheel`, dbface_host.js), ATTACK / RELEASE in % (`PrismBand.attack` / `release`, 50 % = frequency-dependent auto), soft knee, auto threshold (`autoThreshold`), Band / Free triggering with low / high cuts (`triggerFree`, `triggerLow`, `triggerHigh`; graph daggers), Ext key, hold-to-listen trigger solo. Tests: PrismProSelfTest DYNAMIC, tools/pluginfaces/prism_hud.js.
- **Next build:** band context menu (Stereo / Left / Right / Mid / Side, on/off, Dynamic, Spectral, Delete): `bandMenu` as the face's `F.ctx` in dbface_f7.js; dbface_host.js opens it on right-click / Control-click and on a two-finger tap (down within 0.3 s, up within 0.5 s, still), WebKit's own menu suppressed. Test: prism_hud.js (right-click and two-finger tap set the placement).
- **Next build:** band card dynamics section between GAIN and Q (THRESH slider + live level meter `st.lv`, ATTACK / RELEASE rings, RANGE ring around GAIN with ring-vs-knob press split, Spectral DENSITY slider + Tilt key, Resonance in More) in dbface_f7.js; `PrismBand.spectralTilt` (3 dB/oct around 1 kHz, default on, per-bin factors in PrismSpectralStage); spectral FFT size follows RESOLUTION (LOW ½, MEDIUM, HIGH 2×, MAX = HIGH; `ensureSpectralStage(sampleRate:resolution:)`); DENSITY = loudest level within 0–4 bins. Tests: PrismProSelfTest (resolution latency, tilt), prism_hud.js (ring, density, tilt).
- **Next build:** analyzer pre / post spectra + sidechain key line drawn again on the graph (dbface_f7.js DISP; they had been removed with the card rework); the band card drops by half the free space under its node.
- **Next build:** band card Dynamic / Spectral keys + » / « dynamics row (THRESH, RANGE, ATTACK, RELEASE, DENSITY, Resonance) in Resources/PluginFaces/dbface_f7.js; per-band `attackMs` / `releaseMs` in `PrismBand` (patch-wide ATTACK / RELEASE removed), per-band detector coefficients in Engine/PrismEQDSP.swift; spectral DENSITY groups neighbouring bins (`PrismSpectral.densityRadius`, 0–4 bins); single tap on the graph closes the card, double tap adds a band (one-tap add removed from dbface_host.js). Checks: tools/pluginfaces/prism_hud.js, behave.js, prism_main.swift.
- **Next build.** The graph, selected-band card and open menu each handle their own touches. Band edits refresh the response curve with the transport stopped. Browser regression coverage exercises the controls at their painted positions at two window sizes. Physical iPad verification is pending.

## SHAPESHIFT formant interpolation
- **Next build:** Engine/Kit/PitchLineEngine.swift uses even-covariance eight-point interpolation and a 40 dB regularization floor in the measured LPC path. Direct PITCHLINE prediction retains its prior floor. tools/shapeshift covers −12, −9, −5, +5, +9 and +12 semitones with a 200-cent formant-centre tolerance (previously 250 at three settings); measured extreme error remains 181 cents. Real vocal listening remains pending.

## Glass plugin HUD controls and diagnostic repairs
- **Next build:** MIDI variation playback now carries note probability, conditional pass and ratchet metadata through `MidiPlan` into the real-time player. `tools/trackplayback` passes 31/31; device audition remains pending.
- **Next build:** Source verification passed SUPER SAMPLER, modulation, sample references, project recall and export/project packaging. Device validation remains required for AUv3 recall, external media, mixer pacing and plugin feel.
- **Current UI correction:** the generic `PluginHUDControls` experiment was removed. Existing plug-in front panels are restored; PRISM EQ alone uses a selected-band oval glass HUD over the analyzer graph, expanding for dynamic/spectral context. Native visual/touch verification pending.
- **Next build:** Model/ProjectStore.swift preserves unique IDs and repairs duplicate IDs; Model/Session+Regions.swift selection-aware mute; UI/PlaySurfaceView.swift Seventh/Suspended typing rows. Executable source regressions in tools/pluginidentity, tools/clipmute and tools/chordtyping. Full device diagnostics and mixer performance verification pending.

## FORMANT vocal formant shifter (rebuilt)
- **Next build:** stock Audio FX `danger.vocalformant` rebuilt. Engine/Kit/FormantDSP.swift is its own engine: an STFT (N 1024 at 48 kHz, hop N/4, L+R in one complex FFT), a cepstral envelope (1.4 ms lifter, measured every second hop), a moved envelope (SHIFT ±12 st) plus TILT (±2.4 dB/oct from 1 kHz, ±12 dB at most) as per-bin gain, DRIVE (tanh with lean, level-matched at −10 dBFS), MIX on MixLaw, OUTPUT. Latency N, compensated; at rest no FFT runs and the output is the delayed input bit for bit. The face is a new design in Resources/PluginFaces/dbface_rebuilt.js (XY pad, envelope, output), loaded before the host; approved files untouched, and tools/pluginfaces names it and leaves it out of the pixel compare, with a pad touch test in behave.js. Self-test R FORMANT: delayed wire, MIX 0, F1 moves with SHIFT, pitch kept, TILT, DRIVE, no click turning on, 44.1–192 kHz. CPU 1.14 % (FORMANT ON). The old LPC FORMANT and its CONSONANTS knob are removed.
## Multi-clip mute; no pop-ups on cross-track picks
- **Next build:** Model/Session+Regions.swift `setRegionMuted` acts on `groupSelection(containing:)` (every picked clip on any track, one undo "Mute Regions"), `toggleMuteSelectedRegions` for ⌃M in the Tracks area ("Mute / Unmute Selected Clips", the piano roll's ⌃M stays its twin). Model/TrackWindows.swift `regionPickShowsWindows`, Model/SelectionLinks.swift `selectTrackForRegion(_:bringWindows:)` / `regionPickBringsWindows`, `Session.select(_:bringWindows:)`: a clip pick whose selection spans tracks moves the focus without showing that track's windows (tap, Shift-click, drag, selection box). Tests R TRACK WINDOWS + R CLIP MUTE (Tests/PluginWindowSessionSelfTest.swift), tools/trackwindows.
## Track header keys and selecting kept apart
- **Next build:** Model/HeaderHitZones.swift `HeaderHit` (band 4–8 pt above and below the keys, `keySize` shrinks keys on short rows to ≥ 18 pt, `touchHeight` ≤ 44 pt and inside the row, `keyMayAct` refuses keys during and 0.3 s after a two-finger press); UI/ToolCursor.swift `PressDown.multiTouchLiftedAt` / `headerKeyMayAct`; UI/TracksHeaderRow.swift header keys (`AltSwitchKey.touch`, `MonitorKeyAlt.touchHeight` / `mayAct`); UI/SwitchSwipeGesture.swift swipe and momentary hold refuse a pinch. Tests/HeaderHitSelfTest.swift (R HEADER HIT), tools/headerhit.

## Same sound on every input and output
- **Next build:** Engine/DeviceRoute.swift `sessionPlan(inputEnabled:headsetMic:builtInStereoMic:)` → `SessionPlan` (`measurementMode`, `bluetoothCallProfile`); Engine/AudioEngine.swift `configureSession` is play-and-record always (the `.playback` session for input off is gone), `.measurement` mode (falls back to `.default` if refused), `.default` only while the input is on with the iPad Microphone on a Stereo pattern; `setSessionChoices(headsetMic:builtInStereoMic:)` replaces `setBluetoothHeadsetMic`; `AudioDevices.isStereoPattern`. tools/devices.
## Bluetooth plays in full stereo quality
- **Next build:** Engine/AudioEngine.swift `configureSession` opens only the stereo Bluetooth profile (`.allowBluetoothA2DP`); the headset call profile (`.allowBluetoothHFP`) is added only when `DeviceRoute.allowsBluetoothCallProfile(inputEnabled:headsetMic:)` says so (input on and Settings › Audio › Devices › Bluetooth Headset Mic on, `AppSettings.bluetoothHeadsetMic`, default off). `AudioEngine.setBluetoothHeadsetMic` sets the session up again and restarts the device in a device pass. tools/devices.
## Plug-in menus as frosted glass carousels
- **Next build:** UI/QuickTrackView.swift `PluginCarouselPicker` replaces the list menu for MIDI FX and instruments too (Audio FX already used it): developer carousel (`NewTrackInstrumentCarousel` kind-aware: effect tiles with blurbs for MIDI FX), category keys (EffectCategory / InstrumentCategory / MidiEffectCategory), RECENT; `CarouselApp(midi:)` with `midiColor` / `midiIcon`. UI/SpatialShell.swift `MenuGlass` / `.menuGlass()` (`SpatialLook.menuOpacity` 0.50 dark, 0.46 light, 0.62 graphite; popover backing via `presentationBackground`) and `.menuRows()`; `NewTrackCarouselStyle` cards / keys at plate cover and wells at 0.20 in Spatial. Output menu (UI/TrackRoutingMenu.swift) and Create New Track use the glass; popover sites pass `paletteScene(background: false)`. tools/newtrack, tools/theme.
## Approved plug-in faces, drawn by their own code
- **Next build:** Resources/PluginFaces (the approved page's files, unchanged, sha256 in tools/pluginfaces/approved.sha256, + dbface_host.js: live 32 kHz input in place of the demo loop, controls re-ranged to the real ParameterSpecs and synced both ways, the page's touch handling, BPM COUNTER's detector on the live input), Model/PluginFaceBridge.swift (face list, page, PluginFaceResampler, PluginFaceBinding), UI/PluginWebFace.swift (WKWebView per face, KitFaceTap input, one undo per touch, slot bypass and dry / wet), KitInstance.makeFace + 5 : 3 window plate for the 70 kit Audio FX. CLASSIC / NEW FACE and UI/SpatialFXMockup* removed. CONSOLE E on its hardware plate alone (ConsoleEFaces / SpatialFXConsoleFace removed). tools/pluginfaces.
- **Next build:** face controls reach their parameters: PluginFaceDesigns.pins (face label → parameter id, ahead of the name match: FINISHER, SCORCH, BLAST RADIUS, DETONATOR, PITCHLINE, QUADPRESS, SUPER SAMPLER, GAIN); a −1…1 pan reads ±100; dbface_host.js mirrors (DETONATOR's steps ↔ its STEP parameters) and proxies (TAPGRID's panel LEVEL / PAN / TONE / PITCH → the picked tap); touch added to screens after layout (crossovers and frequency lines, DOWNSHIFT gear stick, SWINGSHIFT swing, TAPGRID pads). tools/pluginfaces/audit.sh (report of unbound controls: 146 → 22, the rest are face-only keys). Open: TIMEBOMB drawn lines and jog, FRACTURE painted steps, PULSE curves, LEVEL / LUFS reset, OUTPOST and I/O ping, LOCKSTEP analyze, MIRROR EQ / DUST import, TAPGRID pads show the design's levels.
- **Next build:** MANGLE ORDER = all 24 orders of DRIVE / FILTER / SQUASH / THUMP (Mangle.stageOrder, no arrays on the audio thread; 0 and 1 as before; DC blocker now right after DRIVE); dbface_host.js mgPtr + MANGLE draw0 wrapper: hold 280 ms on a room, drag, rooms slide, release sets ORDER (identity order draws the design untouched). Tests/KitSelfTest R KIT MANGLE ORDER, behave.js finger hold-drag.
- **Next build:** dbface_host.js hzPtr `amt`: up / down between band lines sets the band's amount (COLOR GLOW LOW/MID/HIGH DRIVE, SCORCH DRIVE n, BLAST RADIUS WIDTH n); behave.js finger-touch tests (FRACTURE paint, COLOR GLOW lines + bands).
- **Next build:** face keys, menus and drawings reach the plug-ins: PluginFaceSource.faceAct (LUFS METER RESET, LEVEL METER RESET PEAK · CLIP, OUTPOST / I/O PING with the measured latency shown, LOCKSTEP ANALYZE → DELAY / INVERT / ROTATE, TIMEBOMB's platter jog, IMPORT AUDIO on MIRROR EQ / DUST / FINISHER via KitWebFace), sidechain menus (PluginFaceDesigns.sidechainMenu: PULSE and WIRETAP SIDECHAIN, LOCKSTEP KEY list the song's tracks → Session.setSidechainSource), Model/PluginFaceExtras.swift (FRACTURE's painted patterns, PULSE's drawn curves, TIMEBOMB's 12 slots of TIME / VOLUME lines ↔ KitExtras, one undo step a touch; TIMEBOMB's PATTERN shows the slot's pattern), TimebombPattern.segment laws = the face's (down-bent CURVE t^(1/k), STAIRS reach the end on the last step), FINISHER's reference name on its face. UI/PrismInstancesPage.swift: the Instances key opens its own page (every PRISM EQ in the song: track, slot, band count, bypass, curve from PluginFacePrism.response, Open). tools/pluginfaces extras_main.swift + behave.js.
- **Next build:** PRISM EQ, DOWNSHIFT, RED CLIP and the 8 MIDI FX on their approved faces: UI/PluginFaceSources.swift (PluginFaceSource per kind: kit, DOWNSHIFT, RED CLIP with the face's RED / RED MODE / FIRE / UNITY GAIN names, PRISM EQ, MIDI FX), Model/PluginFacePrism.swift (PRISM EQ face state ↔ PrismPatch, bands keep their slots), FaceInputTap (Engine/AudioProcessor.swift) on PRISM EQ / DOWNSHIFT / RED CLIP processors, dbface_host.js `state` / `tempo` / `idle` and knob-on-steps names, Session.pluginPlate 5 : 3 for every approved face, old kit `d.face` hooks removed. Open: PRISM EQ's graph overlay of other instances and its sidechain menu show the design's names.
- **Next build:** Old Audio FX / MIDI FX faces deleted: UI/EffectFaces*.swift, MidiStockFaces*.swift, PrismEQFace, DownshiftFace, RedClipStockHybridFace, StudioFXFaces, SpatialFXFaces, SpatialFXArt (38 files) and the old face parts left in InstrumentFaceKit / FaceSpectrum; UI/StockFXAccents.swift keeps PITCHLINE's accent and FaceMeterRow; StudioFXAccent (Stock/Kit/StudioFXSuite.swift). PITCHLINE window NOTES ⇄ FACE (Session.hasNotesBarKey). KitFace stays as the unused fallback in KitInstance.makeFace.
- **Next build:** dbface_host.js: `window.__snap` (the approved page's undo hook the faces' drag code calls; its absence stopped every drag display), PRISM EQ one tap adds a band (handed to the face's double-tap code; hint text swapped at fillText). tools/pluginfaces/behave.js real-tap + every-face touch sweep.
- **Next build:** PRISM EQ band Shape / Slope menus apply the pick: dbface_host.js `__dbf.state` keeps each band's object (matched by slot `s`) when the app sends its state back after a touch, so the menu, which holds the band it opened on, edits the live band (was editing a discarded copy). tools/pluginfaces/behave.js picks all 10 shapes and Brickwall with a state push between open and pick.
## DOWNSHIFT Spatial layout; vectorscope key corners
- **Next build:** UI/DownshiftFace.swift (DSSpeed + DSSpeedTrace, gear gate under it, Original / Slowed / Band displays, LOOP and GEAR knobs in the plate), UI/SpatialFXArt.swift (gear gate `readout`), UI/StereoFieldScope.swift (end keys rounded to the frame).
## Vectorscope view keys never covered
- **Next build:** Engine/StereoFieldTap.swift StereoScopeLayout: keys 36–50 pt wide by the scope's width; the mode title (StereoScopeLayout.titleWidth 104 pt) centred level with the keys only when it clears them and the meter, else on a line under the keys (field top 28 pt below the keys). UI/StereoFieldScope.swift places the title at that width. tools/stereofield/render.sh takes SCOPE_W / SCOPE_H.
## Smooth Mixer trackpad scrolling
- **Next build:** UI/AxisLockedScroll.swift `noPointerHover()` is now `PointerScrollRest`: a pointer pan (no touches) on the enclosing UIScrollView turns `PointerScrollBox.sliding` on, the content's `allowsHitTesting` goes off (no hover, cursor claims or hover tags on strips sliding under the resting pointer), and it comes back once `PointerScrollRestRule.settled` (no pan, no coast; rechecked every 0.08 s only while a coast runs). Mixer strip row + master scroll. UI/ToolCursor.swift `PointerMoveRule`: the window hover watcher skips reports with no move. UI/SpatialFXArt.swift DOWNSHIFT gear gate gets a PressGate. tools/mixer R POINTER REST.
## PRISM EQ Spatial layout
- **Next build:** UI/PrismEQFace.swift: mode and tools bars on top (display range and More in the tools bar), side column (PrismHeader: name, PrismMovement band movement, dynamics timing, scale, output, pan, polarity), EQ MATCH above the chips, ADD BAND fixed at the right, lit-key toggles, DENSITY always shown.
## CONSOLE E Basic and Advanced screens, DOWNSHIFT gear gate, FLANGER turbine
- **Next build:** UI/SpatialFXArt.swift (ConsoleEFaces: hardware plate with ADVANCED, Spatial pages with BASIC; DownshiftGearGate; FlangerTurbine), UI/ConsoleEFace.swift consoleEHardware, Stock/ConsoleE/ConsoleEChannelStock.swift plate restored.
## Spatial faces for the stock Audio FX and MIDI FX
- **Next build:** UI/SpatialFX.swift (the look, the `spatialFX` environment value, accents and live columns per plug-in), UI/SpatialFXFeed.swift + UI/SpatialFXScreens.swift (live spectrum, waveform, spectrogram, gain reduction, levels, correlation, in / out, scope), UI/SpatialFXFaces.swift (dynamics, distortion, delay, imaging, metering and utility faces; CONSOLE E on three pages); Engine/KitCore.swift KitFaceTap feeds an open face.
## Selected track headers highlighted
- **Next build:** UI/TrackFocusViews.swift FocusInk.wash (accent 0.28 focused / 0.15 other selected) and FocusInk.outline (accent 0.9 / 0.4); UI/TracksHeaderRow.swift lays both over the header (Spatial plate: wash under the glow and sheen, 1.5 pt outline over the rim; Precision Dark: wash over the lifted row, 1 pt outline). tools/theme line.
## Control surfaces
- **Next build:** (build 243 compile fix: ControlSurfaceOutput.send counts packet-list bytes instead of an optional bind on MIDIPacketListAdd) Model/ControlSurfaces.swift (SurfaceCatalog, SurfaceInput, SurfaceState, SurfaceKey, LearnedControl, SurfaceConfig, SurfaceStore), Model/SurfaceCodecs.swift (SurfaceDecoder: mixer + handshake answer, console zone / port, wide24, desk32, encoders32, grid ×3 layouts, padKeyboard native SysEx, learned), Model/SurfaceEncoder.swift (greeting, farewell, per-frame changes only), Engine/ControlSurfaceIO.swift (ControlSurfaceRouter on the MIDI thread, ControlSurfaceOutput), Model/Session+ControlSurfaces.swift (ControlSurfaceHub, inputs through the screen's setters, 20 Hz frames), UI/ControlSurfaceSettings.swift (Settings › MIDI › Control Surfaces). MIDIByteParser keeps SysEx up to 64 bytes. Tests/ControlSurfacesSelfTest.swift (R CONTROL SURFACES), tools/controlsurfaces.
## Step Sequencer keys hop when played
- **Next build:** Model/BeatGrid.swift BeatHop (lift curve: up in 30 % of 0.26 s, eased back down, 5 pt; hops: the lit steps still in the air from the pattern position, swing, tempo and loop start), LaneSource.playsSteps. Editors/BeatSequencerView.swift BeatLaneHops (one Canvas over each lane's keys, inside the lane's scroll leaf; watches only the song position; well, shade, lifted key; Reduce Motion brightens without moving), BeatSequencerView.hopSpan shared with the ruler. Tests/BeatGridSelfTest.swift R SEQ HOP (tools/beatseq).
## Hot Cue pad ink and names
- **Next build:** UI/QuickSamplerFace.swift: QSPadLook.readableInk (white or SwitchInk.dark by WCAG contrast on the pad colour; pads, start and END flags), Rename Pad goes through NameText.oneLine, the picked pad's name on the waveform is clipped before its END flag. .agents/skills updated to the publishers' latest releases (SOURCES.md), tools/skills/check.sh verifies every file's blob ID and mode.
## Q-Sampler Hot Cue pad editing
- **Next build:** Engine/QuickSamplerDSP.swift: QSPatch.cuePads ([QSPadSettings] ×16: end, name, color, pitch, fine, filter, attack, release, hold; own decoder, sanitized); QSHotCues.end(of:pad:), move (start / end kept in order inside the markers), nudged (Snap only when it moves the arrow's way), plays → QSRuntime.pads ([QSPadPlay]), clear / clearAll reset settings; QSVoice pad sound (own pitch, AR envelope in place of AMP, 12 dB LP/HP filter with coefficients fixed at note-on, Trigger release = fade into the end, Hold = note-off releases). Stock/QuickSamplerStock.swift: selectedPad, viewSpan, setPad, movePad, nudgePad / endPadNudge (one undo step per held key). Model/Session+PadKeys.swift: pressing a pad picks it; PadPress carries pad + sampler. UI/KeyHost.swift: padArrow (held pad key + ← → / ⇧← ⇧→), pad key lifts go back to the sampler (Hold releases straight-in pads too). UI/QuickSamplerFace.swift: QSMarkersLayer.shownPads (picked pad's start + END flags, tinted stretch, name), .cueEnd drag, QSPadEditor, QSPadMenu, QSPadMenuColors, QSPadLook, Rename Pad box. tools/qshotcues, Tests/QSHotCuesSelfTest.swift.
## Insta-Master on the Master track (replaces the Mastering card)
- **Next build:** Insta-Master goes straight from listening to engineer mode (no list of plug-ins and moves first): each plug-in goes on the master and opens as soon as it is decided, while the next is decided. The chain is picked per song from CONSOLE E, DEFUSE, OPTO, BUS COMP, VINTAGE TUBE EQ, EXCITER, SCORCH, FINISHER and LUFS METER, each only when the song measures a need; the result card lists what was used and what was left out and why (Engine/InstaMasterChain.swift needed/passed, Model/Session+InstaMaster.swift InstaMasterBuild, Model/InstaMasterShow.swift add/allAdded). tools/instamaster: three test songs get three different chains.
- **Next build:** Insta-Master works the real plug-ins on screen: once the chain is chosen, each plug-in's own window opens in chain order and its knobs, switches and pages move to the settings one control at a time, sound following (Model/InstaMasterShow.swift, Model/InstaMasterPerformance.swift, KitModel.perform / hand, __dbf.hand in dbface_host.js, hudHand in dbface_hud.js); a strip at the top shows the chain and what each plug-in does, SKIP sets the rest at once; then the verdict card. tools/instamaster show lines, tools/pluginfaces FINISHER hand.
- **Next build:** Insta-Master builds a whole mastering chain: Engine/InstaMasterChain.swift (CONSOLE E → DEFUSE → BUS COMP → VINTAGE TUBE EQ → SCORCH → FINISHER → LUFS METER, each decided from the render as the stage before leaves it and run offline; verdict from LUFS METER), Model/InstaMasterRack.swift (chain slots marked "Insta-Master", set again in place, own Audio FX keep their places; InstaMasterRun), Model/Session+InstaMaster.swift (one "Insta-Master" undo step, master fader 0 dB, Cancel at any point), UI/InstaMasterWindow.swift (sped-up chain animation, verdict, OPEN FINISHER / EXPORT MASTER / DONE), Finisher.balanceDeviation shared with ASSIST. tools/instamaster.
- **Next build:** Model/Session+InstaMaster.swift (instaMaster: FINISHER last on the master or reused and un-bypassed, offline render of the song with FINISHER and later slots bypassed and the master fader at 0 dB, cancellable card; instaMasterFinish: decode, measure off the main thread, one "Insta-Master" setMany, status line, window on ASSIST via KitInstance.cache). Engine/Kit/FinisherInstaMaster.swift (Finisher.hear, Finisher.instaMaster: ASSIST tone from Finisher.settings or Finisher.match with a reference, LOUDNESS GAIN landed by running a fresh FinisherDSP over the render with secant steps, INPUT past 24 dB, never turned down). UI/QuickTrackView.swift QuickInstaMasterTile on any master row (Output tab and the Stereo Out track); Session.openMastering and the MASTER-module card removed. UI/EffectFacesFinisher.swift opens on the requested page. tools/finisher INSTA-MASTER lines.
## Plain descriptions under Audio FX and MIDI FX tiles
- **Next build:** Catalog/PluginBlurbs.swift (PluginBlurb.table: one plain line per Danger Audio Audio FX and MIDI FX, max 54 characters; PluginBlurb.tags for other developers' Audio Units from AVAudioUnitComponent.allTagNames, now kept on InstalledPlugin.tags). UI/NewTrackCarouselView.swift: CarouselApp.blurb, Audio FX tiles 40 pt taller with a fixed three-line description slot (instrument carousel unchanged). UI/QuickTrackView.swift: QuickPluginMenu rows show the line under the name (MIDI FX, instruments, recents, search, Audio Units). UI/EffectBrowserView.swift: PluginListView rows use it, two lines; search matches it. Tests/PluginBlurbsSelfTest.swift (R PLUGIN BLURBS), tools/pluginblurbs.
## Q-Sampler Video Links field
- **Next build:** UI/QuickSamplerFace.swift QSVideoLinkField (header, after the sample menu: paste, Return or ↓, spinner, failures in the top display) and QSLinkLoader (shared with the Import Link sheet: per-video saved copy, direct media links to WAV).

## Build 238 Full Diagnostics fixes
- **Next build:** Model/AppStateConvert.swift RackModule reads parameter values as a JSON object or the rack app's flat [id, value, …] list (500 RACK app songs convert again); Engine/DubEncoder.swift TPDFDither clamps with plain compares; Engine/StressTest.swift settles until every quiet slot sleeps (20 s cap); test expectations updated (Tests/MIDIKeyboardSelfTest, SelfTest, PluginWindowSessionSelfTest, EffectHardwareSelfTest, CopyDragSessionSelfTest); ProjectRecall / Monitor checks report what they saw. tools/builtinapps.

## Q-Sampler Hot Cues and live cue marking
- **Next build:** Engine/QuickSamplerDSP.swift: QSPatch.hotCuesOn / hotCues (16 fractions, −1 empty) / cueStartKey (84 = C6); QSHotCues (sanitized, pad(forNote:), frames inside the markers, drop = cue + slice marker + Slice Mode Manual, clear, nearest, playhead from QSPlayheads); QSRuntime.cueFrames; QSVoice.deck (from the cue to the end marker, forward, root pitch, no loop, 64-frame declick; the next deck voice chokes the last in 4 ms); QuickSamplerEngine.direct (QSDirect: face pad notes, LIVE, Stop; fixed-capacity, taken under tryLock) and deckSounding. Stock/QuickSamplerStock.swift: dropCue (snapped), clearCue, clearAllCues, toggleLive, deckPad lights. Model/Session+PadKeys.swift: hotCuePress / hotCueRelease (MIDI input on the sampler's own track so pads record, else straight in); HOT CUES gives the front sampler Z X C V / A S D F / Q W E R / 1 2 3 4 (UI/KeyHost.swift, empty key drops a cue). UI/QuickSamplerFace.swift: QSHotCuePanel (4×4 pads, Live / Stop, Cue Key, Clear All Cues), QSCuePad (plays on press, PressGate, context menu), cue flags on the waveform (drag, hold to clear). tools/qshotcues, Tests/QSHotCuesSelfTest.swift (R QS HOT CUES).

## Spectral Edit
- **Next build:** Model/SpectralEdit.swift (pure: SpectralSelection, SpectralAction CUT / −12 / −6 / +6 dB / KEEP ONLY, SpectralAxis log 30 Hz…Nyquist, STFT 2048 / hop 512 with square-root Hann both ways, soft 10 ms and ⅙-octave edges, only the box's span rebuilt, spectrogram bytes 1024 × 256), Model/Session+SpectralEdit.swift (openSpectralEditor, spectralSpan, applySpectralEdit: both channels off the main thread, new file, this clip only, one "Spectral Edit" step), Editors/SpectralEditorView.swift (picture in the faces' palette, drag a box 1:1, readout, keys, UNDO / DONE; SpectralEditSheet at the root), UI/AudioClipMenu.swift Spectral Edit…. tools/spectraledit (24 measured lines + wiring rules).

## Exports render in the background
- **Next build:** Engine/RenderHold.swift (pure: newest song, messages in order capped at 4,096, last playhead move, play / record dropped). Engine/AudioEngine.swift: `apply` holds during an offline render, `applyNow` for the render's own project and the end, `post` holds screen messages (renderOwnPost lets the engine's own apply through), the render's end replays held messages, applies the held song and locates to a held playhead. Session.RenderJob.background (Export Mix, export sets, immersive); beginRender / endRender block live notes; waitsForExport on play, record, plug-in parameters, open / new song / version; autosave waits. UI: ExportProgressChip (RootView, top), ExportWaitVeil over plug-in faces; keys keep working (Shortcuts, KeyHost). Freeze / Bounce in Place / Join / Commit keep the full-screen card. tools/renderhold.

## MIDI Transform scale fold and range fold
- **Next build:** Model/MIDITransform.swift MIDIPitchFold (toScale through MusicScale.snap, intoRange by octaves, narrow range to the nearer edge); MIDITransform.scaleMask / foldRange applied after the transpose. Editors/MIDITransformPanel.swift: Fold to scale (song key), Fold into range (Lowest / Highest). tools/miditransform fold lines.

## Live clip edits and note repeats

- **Next build.** Touch-activated gain fader, live waveform and clip/note trim previews, exact spot placement, audio slip, adjacent shuffle and double-tap selection cycle. Piano-roll per-hit probability, ratchet rate, velocity ramp and cycle conditions, plus retrospective MIDI overdub. Details and device status in [the implementation ledger](IMPLEMENTATION_LEDGER.md).

## FINISHER accent: the vectorscope's cyan
- **Next build:** UI/EffectFacesFinisher.swift FaceAccent.finisher dark = StereoScopeStyle.trace (0.0, 0.69, 0.86), light (0.0, 0.50, 0.68); was gold. Functional amber compressor GR on DYNAMICS unchanged.

## FINISHER IMAGER STEREOIZE (DELAY ms, MODE I / II) and WIDTH slider beside the scope
- **Next build:** Engine/Kit/FinisherSuiteDSP.swift: FinisherStereoize (side-only: 180 Hz high-passed mid copy, lag 0–20 ms read between samples and gliding ~5 ms, level 0.35 faded in over the first 1 ms so 0 ms adds nothing; MODE II adds four Schroeder allpasses 1.3–7.3 ms g 0.6, both run so MODE crossfades) after the IMAGER bands; params finisher.img.st.on / st.delay (default 5 ms) / st.mode (I, II). UI/EffectFacesFinisher.swift: FinisherVerticalSlider (relative drag, one undo a drag, double tap resets, PressGate); IMAGER stereoColumns: picked band's WIDTH and STEREOIZE (on, DELAY, MODE) between the scope and the band plates. tools/finisher STEREOIZE lines (mono sum untouched, 60 Hz centred, 0 ms silent, lag measured 2 / 12 ms), CPU line with STEREOIZE on; knob audit FINISHER MODULES rig with STEREOIZE on.

## Step Input (Step Recording)
- **Next build:** Model/StepInput.swift (pure: StepSize, StepTarget, StepCursor with chords, StepEntry, StepInput.regionPick / grown / contentBeat / positionText / event / playheadMovedByHand), Model/Session+StepInput.swift (StepInputBox: size kept in UserDefaults, cursor, target, Delete history; setStepInput, currentStepTarget: showing Step Sequencer's selected lane, else the open roll's MIDI track; entries through edit("Step Input"), Scale Lock, clips grow / new clip at the bar, playhead = roll cursor; stepInputMove, stepInputDeleteLast; Flashback rings marked captured). Engine/MIDIInput.swift: setStepTap (atomic flag, sink on the main thread; pedal down held back while on). BeatGrid.withEnteredStep + Session.enterSequencerStep / removeSequencerNotes. UI/StepInputBar.swift (bar, StepSizeMenuItems, StepRecordingMenuItems on the Capture key's context menu and the ••• menu, StepCursorColumn on the lanes). ← / → in UI/Shortcuts.swift, Delete in Session.deleteSelection. tools/stepinput, Tests/StepInputSelfTest.swift (R STEP INPUT) + session lines in SelfTest.

## Vectorscopes rebuilt: Polar Level, Polar Sample, Lissajous
- **Next build:** Engine/StereoFieldTap.swift (Foundation only): StereoFieldScopeMath.polar (linear, folded up, stops on the arc) and .lissajous (diamond edges = one channel at full scale), StereoFieldLevelShape (181 one-degree bins, energy over the frame's samples + 16 dB, own 30 dB scale, ±1-bin spread at 0.5, fill falls 60 dB/s, outline holds the fill and falls 8 dB/s), StereoScopePhosphor (bilinear dots that add up, dim per frame, lit-rectangle paint, ≤ 420k pixels), StereoScopeMode / Style / Layout (keys, title, arc and 45° lines or diamond and cross, vertical correlation meter, balance tick, Chaikin outline). UI/StereoFieldScope.swift redrawn on CALayers (dots as one image), accent parameter gone; L/R/MID/SIDE bars, horizontal correlation and balance bars, dB arcs and clip marks removed. STEREO SPREAD and FINISHER IMAGER. tools/stereofield 80 checks (projections, level shape, phosphor, frame cost) + render.sh (Linux pictures of every mode). FINISHER IMAGER STEREOIZE removed (params finisher.img.st.*).

## FINISHER IMAGER WIDTH SPECTRUM, MAXIMIZER STEREO INDEPENDENCE, CPU under 2 % with everything on
- **Next build:** Engine/Kit/FinisherWidthSpectrum.swift (new, main thread: 4096-point complex FFT with mid real / side imaginary, 96 log bands 20 Hz–20 kHz, side share 0…1 + level, 60 ms rise / 300 ms fall); UI/EffectFacesFinisher.swift FinisherWidthModel (reads StereoFieldRing 30 Hz while shown, feeds silence when nothing new) + FinisherWidthSpectrumScreen (IMAGER's third screen key). Engine/Kit/FinisherSuiteDSP.swift: FinisherGainFollower (lookahead window + box + MODE release, one per linked / left / right), STEREO INDEPENDENCE params finisher.max.ind.transient / ind.sustain (0–100 %, default 0) / ind.link (face-only, on), attack mark held for the release; peak() returns each side and reads its window as SIMD4 dot products; FinisherRunningMin replaces the 63-value scan; hot loops on locals. DynamicsFXDSP ASSIST tone as one biquad-pair store. MAXIMIZER page: CHARACTER / TRANSIENT side by side, STEREO INDEPENDENCE plate. tools/finisher: STEREO INDEPENDENCE and WIDTH SPECTRUM lines, CPU line with independence on (1.27 %).

## FINISHER IMAGER LINK BANDS, correlation / gain-reduction traces, maximizer GR meter
- **Next build:** Engine/Kit/FinisherSuiteDSP.swift: param finisher.img.link (face-only). UI/EffectFacesFinisher.swift: FinisherViewKeys (shared with the MAXIMIZER graph), FinisherTrace (scale, waveform, line), FinisherCorrelationTrace (IMAGER CROSSOVER / CORRELATION), FinisherBandReductionTrace (DYNAMICS CROSSOVER / GAIN REDUCTION), waveform behind the MAXIMIZER GR trace, GR bar inside IN + GAIN RED. readout on FinisherThresholdMeter, LINK BANDS via onChange of the four widths; FinisherSuiteMeters keeps peaks, correlation, per-band reduction and level histories. LINK BANDS not audited by the knob audit.

## Open plug-in faces follow a rebuilt instance; scope feed kept per slot
- **Next build:** Engine/AudioEngine.swift keeps one StereoFieldRing per stereo-field slot (stereoFields, dropped when the slot leaves the project) and hands it to every new KitInstance of that slot through KitEffectProcessor.shareStereoField (Engine/KitCore.swift), so a scope open across a rebuild (sample-rate change, deferred plug-ins unloaded / loaded) keeps receiving sound. UI/PluginWindowView.swift StockFaceHost keys the face by the instance (.id(ObjectIdentifier(stock))), so meter polls and @StateObjects are made for the new instance instead of staying on the dead one. FinisherImager.measure (Engine/Kit/FinisherSuiteDSP.swift) meters each band's sides with IMAGER off. New tools/scopefeed: real mixer graph, stereo and hard-left clips through STEREO SPREAD (track) and FINISHER (master), 17 checks.

## FINISHER DYNAMICS gain reduction on the crossover screen
- **Next build:** UI/EffectFacesFinisher.swift FinisherDynamicsPage passes a paint closure to FinisherBandScreen: per band compGR + limitGR meters (30 Hz) as a bar from the top (Hardware.amber compressor, Hardware.ledRed limiter share, ink edge, total dB), 24 dB = 60 % of the plot.

## Stereo scopes drawn on the level scale
- **Next build:** Engine/StereoFieldTap.swift: StereoFieldScopeMath.polar and .lissajous place samples by StereoFieldMath.radius (48 dB scale, rim 0 dBFS) instead of linear amplitude; new StereoFieldLevelShape (73 bins, RMS fill and peak outline per direction, spread to ±5 bins so a centred sound is a lobe, held, falling 30 dB/s). UI/StereoFieldScope.swift uses it for POLAR LEVEL (no trail), POLAR SAMPLE dots 2.4 pt round (≤ 1,400 a frame), LISSAJOUS trace 1.1 pt (≤ 2,400 points). STEREO SPREAD and FINISHER IMAGER. tools/stereofield 67 checks.

## FINISHER IMAGER vectorscope, tall threshold meter
- **Next build:** FINISHER's KitDefinition sets stereoField, so its KitEffectProcessor keeps a StereoFieldRing (written after the slot, only while watched); UI/EffectFacesFinisher.swift IMAGER page puts StereoFieldScope (Polar Sample / Polar Level / Lissajous, L R MID SIDE bars, correlation, balance) beside a 2 × 2 grid of band WIDTH plates and OVERALL WIDTH, crossover screen 196 pt; FinisherCorrelation removed. FinisherThresholdMeter is a fit: false plate filling its row (−30…0 dB scale every 3 dB, IN / OUT peak bars, THRESHOLD and CEILING tab handles). StereoFieldScope runs unless the scene is in the background (it stopped and cleared on .inactive) and keeps its picture when paused; tools/stereofield two new source rules.

## CONSOLE E lights 1.75 × bigger, separate compressor and gate GR columns
- **Next build:** every lamp and LED on the CONSOLE E face 1.75 × its first size (ConsoleEFaceArt.lightScale in UI/ConsoleEFaceArt.swift), softer when lit (ConsoleELampColour.glow 0.32, lens 0.8 over the dark lens; halo 1.0 lamps / 0.8 LEDs) ( with the legends, scale marks and rules moved there as data). New compressor GR column (Meter.compReduction) next to the gate / expander's (Meter.gateReduction). ConsoleEChannel.ReductionHold shows the real reduction now, or a dip that came and went since the last screen frame, replacing the summed column that fell at 20 dB/s. The meter corner of the silver panel is repainted from the plate's plain metal, with the meter, HOLD and IN / OUT switch laid out again. tools/consoleeface checks GR against measured loss, frame by frame and on a 6 ms burst, the light sizes, and that nothing overlaps.

## FINISHER mastering suite (DYNAMICS, EXCITER, IMAGER, MAXIMIZER)
- **Next build:** Engine/Kit/FinisherSuiteDSP.swift: FinisherSplit (4-band Linkwitz-Riley on SIMD4 lanes + allpass compensation); FinisherDynamics (per band compressor then limiter in dB, PEAK / ENV / RMS detectors, gain worked out every 8 samples and glided, ADAPTIVE burst release, PARALLEL, BAND GAIN, AUTO makeup, STEREO linked or MID / SIDE, ON / SOLO / PARALLEL / BAND GAIN glide 3 ms; EXCITER and IMAGER SOLO glide over the block); FinisherExciter (first-order ADAA curves TAPE / TUBE / TRIODE / HARD per band, AMOUNT = 24 dB × √(AMOUNT/10) of drive, MIX, STEREO / MID ONLY / SIDE ONLY); FinisherImager (per-band side gain 0–200 %); FinisherMaximizer (1.3 ms look-ahead, CLEAN / PUNCH / SMOOTH / LOUD, CHARACTER = release, TRANSIENT, 4x true-peak, 68 samples at 48 kHz reported); FinisherDSP adds INPUT / OUTPUT, GAIN MATCH (3 s power, only down), TARGET LOCK (rides LOUDNESS GAIN at most 1 dB/s, held after unlock until KitEffects onChange writes it into LOUDNESS GAIN), module fades; StereoLoudness exact true-peak skip; UI/EffectFacesFinisher.swift five-page face (crossover screen with draggable lines and glass ON / SOLO); 5 presets; tools/finisher (31 lines), R PLUGIN DSP base, knob audit FINISHER + FINISHER MODULES rigs. 1.76 % CPU all on, 0.64 % as loaded.

## PRISM EQ filter type menu shapes
- **Next build:** UI/PrismEQFace.swift band editor's SHAPE menu rows are Label(type, icon) with PrismShapeIcon.menuImage(shape): each PrismShapeIcon path stroked once (26 × 14 pt, 1.6 pt round line) into a template UIImage, built once for all ten shapes, so the menu tints it. Untested on iPad.

## Tracks area key row fits the narrow headers
- **Next build:** UI/TracksAreaView.swift headers(): the + / Library / Find / FX / M / S row overflowed the 210 pt narrow header after the FX key (a982d4e), so SwiftUI centred it and the + slid left over the inspector. Gap 4 pt on narrow headers (10 wide), Spacer(minLength: 0), row pinned leading. Untested on iPad.

## Clips follow every zoom step (R ZOOM LANES)
- **Next build:** UI/TracksAreaView.swift hands the ArrangePage value from ArrangePageReader into pagedArea, headers, lanes and shownRows as a parameter instead of reading arrangeScroll.page.value inside the closures. The closures captured nothing that changed on a zoom step, so SwiftUI kept the old lanes (clips at the old zoom) while ArrangeShift moved them by the new scroll; they caught up only on the next unrelated redraw. tools/snapzoom (3 rules). Untested on iPad.

## Damaged song file recovery
- **Next build:** Session.open: when ProjectStore.loadLatest throws, ProjectStore.newestReadableCopy(named:) searches every Versions/<id>/ folder newest first for a backup or version that decodes and has the file's song name; it opens with a flash naming its date. tools/projectversions (3 tests + 1 rule).

## Audio-thread audit (R RT AUDIT)
- **Next build:** tools/rtaudit builds the real GraphSnapshot (tools/dspsession recipe) with all 101 loadable effects (8 per audio track), Q-Sampler MIDI and sequencer tracks, two sends and the master, and counts malloc / calloc / realloc / memalign and pthread_mutex_lock calls made by the render thread (interposed by tools/rtaudit/rtcount.c, armed per block) through render plus block-boundary work (setParameter, setBypassed, fader / pan / mute, stop / start). Found and fixed: ReverbTank.set(feedback:damp:) and reset() joined their line arrays (`combsL + combsR`) every block. Now 0 allocations, 0 waiting locks over 3,000 blocks at 64 / 256 frames and 1,000 at 1024.

## Sound filters, tags and Find Similar Sounds
- **Next build:** Model/SoundFilters.swift (SampleType / SoundGenre from name and folder words, SoundFacts from analysis or SoundNameTags, SoundFilter type / genre / key incl. Song Key relative / tempo incl. Song Tempo half-double / length / tag, SoundSimilarity.rank, SoundTimbre eight features), Model/SoundTagStore.swift (your type, genres, tags by Library id), LibraryIndex.soundFilter / findSimilar (filtering and ranking on its worker; up to 60 sounds measured per search via AudioAnalysisCenter.analyseTimbre, Sample Folder scope opened for the job), FileAnalysis.timbre (measured in detect), UI/SoundFilterBar.swift (filter key, menus, Sounds like …, Tags ›, New Tag…) in the search field, search results and Sample Folders rows. tools/soundfilters (59 tests + 9 wiring rules).

## Automatic crossfades
- **Next build:** AppSettings.autoCrossfadeMs (Settings › View, Off / 5 / 10 / 20 / 50 ms). Session.edit runs Session.autoCrossfade for edits AutoCrossfade.applies(to:) (move, nudge, copy, paste, trim, duplicate of regions or clips): on each audio track, clips new or with a moved start / end (AutoCrossfade.touched) get Crossfade.applied at each join with a partner; overlaps resolve with the later clip taking over (earlier trimmed back first); pairs with a crossfade or an own fade on that side untouched. Same undo step. tools/crossfade (auto tests + 4 wiring rules).

## Command palette (⌘K) and custom keyboard shortcuts
- **Next build:** ⌘K opens UI/CommandPaletteView.swift (every built shortcut through CommandPaletteRunner, set by ShortcutLayer to the keys' own perform, plus the project menu's commands; CommandSearch word-start ranking, Return / ↑ / ↓ / Esc). Settings › Keyboard Shortcuts: Change / Reset / Reset All; AppSettings.shortcutOverrides by name over ShortcutTable.defaults (ShortcutCustomizing: no clash within app-wide or within piano roll rows, no lone modifier, ⌘Q kept, Play / Stop, Go to Beginning, Delete selection and Quick Quantize fixed); the key host captures the next press (no shortcut fires meanwhile) and republishes its key commands on ShortcutTable.changedNotification. tools/shortcuts (pure tests + 9 wiring rules).

## Stems, mix versions, extra formats; project versions, backups, Collect and Save, packages
- **Next build:** ExportSetOptions (AppSettings.exportSet: stems, mixVersions, extraFormats) in Export Mix › Also Export; ExportSet.renders (main mix, then one per MixSnapshot recalled, then a stem per playing track with the other playing tracks muted and solos cleared, auxes / stack mains / master untouched; names numbered when repeated), Session.exportSet renders each through AudioEngine.bounce(using:restore:) and writes each in every format into Bounces/<song> <stamp>/ (cancellable, keeps finished files). ProjectStore.save backs up the replaced file into Versions/<id>/ (skipped when identical, newest 10 kept); Save Version… / Versions… (UI/ProjectVersionsWindow.swift; Open saves first, drops every plug-in instance and loads the version). Collect and Save (copyIntoProject shared with Copy into Project, one undo, then save). Export Project Package… (song + Audio folder with every clip and every Audio file a plug-in state names; import of a package folder copies new files only). tools/exportset (R EXPORT SET, R PROJECT PACKAGE + 15 rules), tools/projectversions (R PROJECT VERSIONS, 12 tests + 7 rules).

## BreaKing pad outputs
- **Next build:** PadSettings.outputBus (aux id; kept by new sounds, kits, presets, INIT); pad sound panel › Output (Main or a song aux, DAWBREAKER only, `KnockController.hostAuxes` from the engine); KnockEngine plays a routed pad's voices straight into its own output (`padOutput`, after LEVEL, PAN and insert, past the bus and master; `.padOutputs` mask from `BreaKingInstance.outputsRouted`, only pads whose aux exists); BreaKingDrums is a StockMultiOutput (OUT n = pad n into its aux); the engine reads the routes live (`StockLiveOutputs`) and re-applies when one moves (`AudioEngine.stockOutputsRerouted`). tools/breaking (R BREAKING PAD OUTPUTS: routing, silence on Main, CPU with every pad out 1.5 % on the Linux box, + 5 wiring rules).

## Q-Sampler slices to MIDI, per-slice reverse, Trim Silence; drum short names
- **Next build:** QSPatch.reversedSlices (by slice start; toggled in Functions › Reverse Slice; QSRuntime.sliceReversed; the voice XORs it with REVERSE; ◀ on the key label); QSSliceMIDI.notes (one note per slice from the start key, song tempo or the sample's with Follow Tempo) → Session.slicesToMIDIRegion (MIDI key tap, Functions menu; one undo, region at the playhead's bar) and QSSliceMIDI.file (format 0, 480 ppq) for the MIDI key's drag as a .midiFile payload; Optimize › Trim Silence (QSSliceMIDI.audibleRange, −60 dBFS, markers only), Normalize renamed. BreaKing SoundType.named: KD/KCK/KICKER, SNR/SN, CP/CLP/HANDCLAP, RS/SIDESTICK, TM/FLOORTOM/RACKTOM, CYM/CRS/RD/CHINA, PRC/SHK/CB; "Bass Drum" = kick. tools/sampleslices (R SAMPLER SLICES + 8 rules), tools/drumnames.

## Mixer groups, VCA faders and mix snapshots
- **Next build:** Project.mixGroups (Model/MixGroups.swift): one group per channel (never the master), links VOLUME (relative dB, floor stays), PAN, MUTE, SOLO, ARM, SENDS (relative dB, off stays off) through Session.groupPeers (⌥ held = alone), each peer's move latched to automation; VCA per group (−90 … +6 dB since 2026-12-08, mute) applied in the engine after the fader through ChannelNode.vcaGain on the mute/solo glide (post-fader sends follow), Applied.vcaGain diffs it on every edit, drags post directly; Project.mixSnapshots save / recall (one undo) / update / delete every channel's fader, pan, width, trim, mute, solo, sends, slot bypasses and every VCA; strip menu › Group, strip group label, mixer header GROUPS panel (links, colour, name, VCA fader and M) and SNAPSHOTS menu (UI/MixGroupsPanel.swift); deleted tracks leave their groups. tools/mixgroups (R MIX GROUPS + 16 wiring rules).
- **Next build:** VCA strips and VCA automation (Model/VCAAutomation.swift, UI/MixerVCAStrips.swift): a strip per group with its VCA on between the track strips and the master (name, channel count, lane mode, M, channel fader, level; three shown, more scroll); `AutomationTarget.vca(group:)` lane on the group's first channel (`Project.vcaLaneHolder`), played on every member as `AutomationPlan.Target.vca` setting `ChannelNode.vcaGain` (fader law, off at −90 dB, VCA mute holds it silent), in the holder's mode; the VCA fader latches it (Touch / Latch / Write / Trim); `Applied.vcaAutomated` gives the fader's level back when the lane stops; `keepingVCALanes` hands the lane on when the first channel leaves or is deleted, `tidyVCALanes` drops strays and a deleted group's lane; MIDI Learn reaches the VCA; VCA range now −90 … +6 dB. tools/vcaautomation (R VCA AUTOMATION, R MIX GROUPS, 18 wiring rules).

## Touch, Latch, Write and Trim automation; S-curves and curve shapes
- **Next build:** AutomationMode OFF / READ / TOUCH / LATCH / WRITE / TRIM (lane header menu, Quick Track, mixer strip). Writing passes (Model/AutomationWriter.swift, Model/Session+AutomationWrite.swift) follow the playhead every display frame (AudioEngine.displayTick from DisplayClock); a lane being written stands aside in the engine (AudioEngine.suspendedAutomation) so the control sounds; TOUCH ends at let-go (gesture end, or 0.5 s still for controllers), LATCH and WRITE hold to the stop, WRITE starts every lane of the track at play, TRIM shifts the lane's own points inside the range (no lane: TOUCH); cycle laps end and start cleanly; held values slide one point; one undo per gesture plus "Write Automation" for later writing; changing the mode ends the track's passes. Segment shapes: AutomationPoint.sCurve (S segment, strength in curve; plays as AutomationCurve.sCode), lane menu Shape › Straight / Exponential / Logarithmic / S-Curve on selected points; S drawn as two mirrored half-bends with its handle in the middle. tools/automationwrite (R AUTOMATION WRITE + 8 wiring rules), tools/automationcurve (S-curve and shape tests).

## Modulation on auxes and the master; SIDECHAIN modulator; rings and drag on every knob

- **Next build:** auxes and the master run their modulation plan (front before the rack, strip after) and their automation lanes (both previously built but never run by the graph); Modulation… in every mixer strip menu, the window shows any focused channel. New source kind SIDECHAIN (ModSource.keySource: a track or aux; peak of its post-insert, pre-fader tap per block, ATTACK / RELEASE as FOLLOWER); taps made for routed SIDECHAIN keys, keyed tracks render after their keys (lateTracks deps, never rendered ahead); rings, Modulate menu and modulator drops (ModulationDrag text payload) on stock face knobs (KitFaceKnob via FaceValueKnob), track header Volume (fader-law ring) and Pan, mixer Pan and send knobs; strips redraw on route changes (MixerStripState.modRoutes, the routes as text); tools/modulation 98 + 13 wiring rules.

## SPECTRAL PRESS (spectral compressor)

- **Next build:** stock Audio FX danger.spectralpress (DYNAMICS folder): STFT of 1024 (2048 at 88.2/96 kHz), four to a frame, Hann; each bin's level (loudest of it and its neighbours, as a sine) followed by ATTACK / RELEASE at the hop rate; THRESHOLD −80…0 tilted by TILT ±6 dB/oct about 1 kHz; RATIO 1–20 with 6 dB soft knee, DIRECTION DOWN / UP (UP never lifts what sits 40 dB under); RANGE 0–30 dB; SMOOTHING over ±8 bins; FOCUS LOW/HIGH (third-octave fade); STEREO / L·R / MID·SIDE; DELTA; MIX (shared early-in curve) and OUTPUT; one frame latency reported; face with 20-band screen; 15 presets; Engine/Kit/SpectralPressDSP.swift, UI/EffectFacesSpectralPress.swift; tools/spectralpress (14 lines), R KIT, R PLUGIN DSP. 0.9 % CPU. LOCKSTEP accent now signal green.

## Vintage EQ sample-rate accuracy

- **Next build:** VINTAGE TUBE EQ (program network) and VINTAGE CONSOLE EQ (whole channel) run 2x oversampled below 80 kHz (Oversampler2x, 23 samples reported, dry side delayed to match; console hiss scaled √2 for the band the way down removes); console channel top uses the pre-warped Butterworth within an octave of Nyquist (no lift at 96 kHz); tools/vintageeq SAMPLE RATES section (44.1 / 48 kHz against 96 kHz, ±1 dB to 16 kHz, worst now 0.8 dB) and an impulse-latency check for all three.

## FINISHER reference matching (tone and dynamics)

- **Next build:** FINISHER takes a reference (IMPORT REFERENCE, drop; extras refSpectrum / refDynamics / referenceName) and a LOUDNESS TARGET key REFERENCE; LISTEN keeps 10 ms steps (peak, K-weighted power, GLUE's detector level; 10 minutes); at LISTEN's end Finisher.match runs FINISHER's chain (GLUE curve, gain, limiter at CEILING, EQ's loudness change) over those steps for GLUE 0–100 and the gain that reaches the reference's integrated loudness, picks the GLUE nearest the reference's momentary spread and LRA, and sets EQ toward the reference's tone; one undo step; Engine/Kit/FinisherMatch.swift; tools/finishmatch (11 lines).

## LOCKSTEP (phase and timing alignment)

- **Next build:** stock Audio FX danger.lockstep (UTILITY folder), sidechain KEY: ANALYZE on the last 1.4 s (capture handed to the processor) finds the lag by phase-weighted analytic cross-correlation within ±10 ms, then refines lag and turn on the plain analytic correlation within 1 ms (envelope peak, parabolic fraction, phase there) and sets DELAY ±10 ms (4-point Lagrange, 20 ms glide), INVERT, ROTATE ±90° (2047-tap Kaiser 90° filter, parity-split SIMD dot products) in one undo step; live SUM correlation meter (key delayed by the latency); latency 1503 samples at 48 kHz reported; face with the correlation across ±10 ms; 5 presets; Engine/Kit/LockstepDSP.swift, UI/EffectFacesLockstep.swift; tools/lockstep (14 lines), R KIT, R PLUGIN DSP. 1.1 % CPU with ROTATE on.

## HUSH (voice denoiser and de-reverb)

- **Next build:** stock Audio FX danger.hush (UTILITY folder): STFT of 1024 (2048 at 88.2/96 kHz), four to a frame, Hann, linked stereo; DENOISE 0–30 dB with ADAPTIVE (presence-weighted noise follower, capped at 8× the quietest of eight 0.3 s stretches so held notes stay) / LEARN / FIXED, decision-directed gain leaned to the floor by presence; SENSITIVITY ±10 dB, ADAPT 1–20 %; DEREVERB 0–30 dB late-tail estimate (ROOM DECAY 0.1–4 s, EARLY 10–120 ms); SMOOTHING; LISTEN CLEAN / REMOVED (sum = input within −139 dB); OUTPUT; one frame latency reported; face with 20-band screen; 15 presets; Engine/Kit/HushDSP.swift, UI/EffectFacesHush.swift; tools/hush (13 lines), R KIT, R PLUGIN DSP. 1.0 % CPU.
- **Next build:** stock Audio FX danger.miccheck MIC CHECK (CHANNEL STRIP, 2026-12-21): 74 microphone models (38 large, 36 small, 8 collections) as up to 6 filters each + body (tube / FET iron / clean / dynamic / ribbon / crystal); DISTANCE 2–60 cm proximity per pattern (soft-held), OFF AXIS 0–90° high shelf, PATTERN (own / cardioid / omni / figure 8 on multi-pattern mics), LOW CUT 75 / 150 Hz, RECORDED ON source correction (flat / stage dynamic / built-in mic), DRIVE at 2x oversampling (ADAA soft clip, residual only), MIX, OUTPUT; 20 ms bank cross-fade on mic change; 23-sample latency; face with mic pictures, collections and response curve; 29 presets; Engine/Kit/MicCheckModels.swift, Engine/Kit/MicCheckDSP.swift, UI/MicCheckFace.swift, Resources/MicCheck/; tools/miccheck (30 lines), R KIT, R PLUGIN DSP. 0.45 % CPU. Face pass: picture column 200–300 pt by window width, collection rows scroll sideways (names never cut), 44 pt press areas on chips and ‹ ›, playing-collection dot, screen labels ≥ 4.5:1.

## SCORCH (multiband saturation)

- **Next build:** stock Audio FX danger.scorch (SATURATION folder): four bands on three LR4 crossovers (allpass-aligned), per band DRIVE 0–24 dB, TYPE TAPE / TUBE / CLIP / FOLD, LEVEL ±12 dB, SOLO; MIX, OUTPUT; make-up keeps a −12 dBFS sine's peak at any DRIVE; first-order antiderivative anti-aliasing with a 7-tap pre-emphasis and a half-sample allpass (flat within 0.25 dB to 16 kHz at low level, 4 samples latency reported, dry held in step); 2 Hz DC blocker on the added part; face with draggable crossovers and each band's curve; 15 presets; Engine/Kit/ScorchDSP.swift, UI/EffectFacesScorch.swift; tools/scorch, R KIT, R PLUGIN DSP.

## LIMITER true peak

- **Next build:** BRICK (the LIMITER and ADAPTIVE LIMITER's last stage) reads its need 4× oversampled (12-tap Kaiser interpolator) with a parabola through each local top, so CEILING is a true-peak ceiling: within +0.1 dB on sines to 18 kHz, squares, 20 kHz band-limited noise and drums (tools/truepeak, 16× reference). Known limit: content in the top 4 kHz up to Nyquist can still pass up to 1.4 dB (full-band noise) and 2.6 dB (clicks alternating at 24 kHz) over. Latency now 78 samples at 48 kHz and equal to what it reports (it was one sample shorter). 1.1 % CPU.

## LUFS METER conformance

- **Next build:** tools/loudness checks LUFS METER's engine against EBU Tech 3341 cases 1–5 (48 and 44.1 kHz), its true-peak cases 15–19, Tech 3342 LRA cases 1–4, gating against a block-by-block reference, momentary / short-term timing, reset and CPU (0.4 %). All pass; no change to the meter.

## RESONANCE (tuned resonators)

- **Next build:** stock Audio FX danger.resonance (FILTER folder): up to 16 two-pole resonators (unity gain at their pitch, eight at a time in SIMD); MODE SCALE (every app scale) / CHORD (10 chords) / HARMONIC / INHARMONIC (stiff-string stretch k·√(1+B·k²)), ROOT, OCTAVE, VOICES, DECAY (60 dB time), DAMPING, EXCITE AMOUNT / TONE / TRANSIENTS, WIDTH, MIX, OUTPUT; wet levelled by the bank's bandwidth; face with the resonators on a keyboard; 15 presets; Engine/Kit/ResonanceDSP.swift, UI/EffectFacesResonance.swift; tools/resonance, R KIT, R PLUGIN DSP. **Open:** does not follow the song's key yet (ROOT and SCALE are set on the plug-in).

## PULSE (drawable rhythm)

- **Next build:** stock Audio FX danger.pulsecurve (MODULATION folder), its own engine (not DETONATOR's): four lanes VOLUME, PAN, FILTER (LP/HP/BP, LOW, HIGH, RESONANCE), PITCH (±24 st, two-tap shifter, direct path at no change), curves of up to 32 points joined by quadratic Bézier segments (drawn on the face, saved in the song, one undo per drag) or 11 built-in SHAPEs; SYNC RATE 1/32–4 bars or HZ; LOOP / ONE SHOT; TRIGGER SONG / AUDIO / MIDI (track notes to the sample, through the processor's slices) / SIDECHAIN (shared sidechain menu); THRESHOLD, SMOOTH, MIX, OUTPUT; 21 presets; Engine/Kit/PulseDSP.swift, Stock/Kit/PulseStock.swift, UI/EffectFacesPulse.swift, KitNoteTriggerDSP in Engine/KitCore.swift; tools/pulse, R KIT, R PLUGIN DSP.

## MEMORY, AFTERLIFE, IMPACT

- **Next build:** MEMORY stock Audio FX danger.memory (MODULATION folder): eight switchable modules TAPE (DRIVE, TONE), WOW, FLUTTER, DRIFT, STEREO WEAR, DROPOUTS, DUST (CRACKLE, HISS), RADIO (TUNE, BAND), MIX, OUTPUT; 12 ms delay compensated; face with tape speed needle, dropout level and module lamps; 16 presets; Engine/Kit/MemoryDSP.swift, UI/EffectFacesMemory.swift; tools/memoryfx, R KIT, R PLUGIN DSP.
- **Next build:** AFTERLIFE stock Audio FX danger.afterlife (REVERB folder): eight-line feedback network with PRE-DELAY, SIZE, DECAY, DIFFUSION, SHIMMER with seven pitches, FREEZE, REVERSE with LENGTH, MODULATION, LOW/HIGH CUT, DECAY SHAPE (NATURAL/GATED/SWELL/DUCKED, SHAPE TIME), WIDTH, MIX, OUTPUT; no delay; face with the tail outline and level; 17 presets; Engine/Kit/AfterlifeDSP.swift, UI/EffectFacesAfterlife.swift; tools/afterlife, R KIT, R PLUGIN DSP. **Open:** SHIMMER pitches the first four of the eight lines (the mix spreads it to the rest).
- **Next build:** IMPACT stock Audio FX danger.impact (DYNAMICS folder): three-band transient shaper, fourth-order crossovers LOW X / HIGH X adding back flat, ATTACK and SUSTAIN per band (±18 dB), LENGTH, PUNCH, parallel SATURATE with DRIVE, AUTO GAIN, MIX, OUTPUT; no delay; face with each band's gain and the AUTO GAIN correction; 14 presets; Engine/Kit/ImpactDSP.swift, UI/EffectFacesImpact.swift; tools/impact, R KIT, R PLUGIN DSP.

## PHANTOM (spectral effects)

- **Next build:** stock Audio FX danger.phantom (PITCH folder): FREEZE with FREEZE FADE, SMEAR, DECAY (60 dB time), HARMONICS (partials vs noise), PITCH ±24 st with phase locking, ATMOSPHERE, RESOLUTION FAST/FINE/ULTRA (1024/2048/4096 at 48 kHz, delay = one frame, compensated), MIX, OUTPUT; face with the output spectrum and the frozen moment's outline; 18 presets; Engine/Kit/PhantomDSP.swift, UI/EffectFacesPhantom.swift; tools/phantom, R KIT, R PLUGIN DSP. **Open:** no stereo-linked spectral mode (each side is worked on its own).

## MOTION PAD (touch effects)

- **Next build:** stock Audio FX danger.motionpad (MODULATION folder; named MOTION PAD as the 500 RACK has a MOTION module): XY pad, momentary TOUCH and HOLD, MODEs FILTER, ECHO, REPEAT, STUTTER, TAPE STOP, DUB, BREAKDOWN, CUSTOM (X and Y CONTROL from 9 controls), SYNC, ECHO LEVEL, RELEASE, GESTURE record/play (1–8 bars, saved in the song), MIX, OUTPUT; face with the pad, unit lamps and the gesture's place; 17 presets; Engine/Kit/MotionPadDSP.swift, Stock/Kit/MotionPadStock.swift, UI/EffectFacesMotionPad.swift; tools/motionpad, R KIT, R PLUGIN DSP. **Open:** one touch point (a second finger does nothing).

## FRACTURE (glitch sequencer)

- **Next build:** stock Audio FX danger.fracture (MODULATION folder): 16 steps on GRID 1/8 · 1/16 · 1/16T · 1/32, STEPS 1–16, moves REPEAT, STUTTER, REVERSE, SCRATCH, TAPE STOP, PITCH UP/DOWN, FILTER, per-step CHANCE and RATCHET 1–4, patterns A–D saved in the song (CLEAR, RANDOM), VARIATION, REPEAT length, PITCH, FILTER + RESONANCE, SCRATCH, SMOOTH, MIX, OUTPUT; follows the song's beat, free clock when stopped; face with MOVE/CHANCE/RATCHET lanes and the step playing; 22 presets; Engine/Kit/FractureDSP.swift, UI/EffectFacesFracture.swift; tools/fracture, R KIT, R PLUGIN DSP.

## DUST (granular texture)

- **Next build:** stock Audio FX danger.dust (DELAY folder): INPUT ring (8 s, POSITION reaches 4 s) or imported SAMPLE, FREEZE, SCAN, SIZE, DENSITY or SYNC grid, six grain shapes, PITCH/FINE, PITCH SCATTER with SNAP, VOICES 1–4 with CHORD, POS SCATTER, JITTER, REVERSE, SPREAD, CHAOS, FEEDBACK, TONE, MOTION record/play of POSITION (1–8 bars, saved in the song), MIX, OUTPUT; face with the span, POSITION and live grains; 25 presets; Engine/Kit/DustDSP.swift, Stock/Kit/DustStock.swift, UI/EffectFacesDust.swift; tools/dust (34 lines), R KIT, R PLUGIN DSP. **Open:** a MIDI-played instrument version (DUST is an effect; MORPHEIND remains the granular instrument).

## Universal modulation (engine)

- **Next build (engine only):** per-track ModRack saved in the song: LFO, ENVELOPE, SHAPE, RANDOM, STEPS, VELOCITY, NOTE PITCH, PRESSURE, FOLLOWER, MACRO; routes to every automation target with depth, bipolar, invert, curve; tempo sync and phase; rides on automation; follower→instrument loops refused; undo; block-rate preallocated plan, only routed sources run; Model/ModSource.swift, Model/Modulation.swift, Model/Session+Modulation.swift, Engine/ModulationCore.swift, Engine/ModulationPlan.swift, Engine/ModulationBuild.swift; tools/modulation, R MODULATION self-test lines. **Open:** auxes and the master, sidechain follower from another track.
- **Next build (window):** Modulation window (Shift-M, track and mixer strip menus; window stack, Shift-V, ⌘W, dock clearance): ADD, per-kind settings, live meters, steps and shape editors, routes with depth/±/INV/curve/✕, Route to… menu; CONNECT pick (next control moved on the track, connected when the touch ends); plug-in control knobs get a Modulate menu (connect / New LFO / window / Remove) and a modulation ring; sliders one undo step per drag, heard ~7×/s while dragging; Model/ModulationRules.swift, Model/Session+ModulationWindow.swift, UI/ModulationWindow.swift, UI/ModulationRing.swift; tools/modulation (89). **Open:** rings and the knob menu only on host-drawn plug-in knobs (Quick Track cards, generic control views), not on custom plug-in faces, track header or mixer knobs.

## ⌥-click reset

- **Next build:** ⌥-click resets knobs, faders, header sliders, inspector value keys and clip gain to their defaults (the double-tap reset); claims ⌥ so the tool pie stays shut; UI/OptionClickReset.swift; tools/optionreset.

## Global FX bypass (FX key)

- **Next build:** FX key in the Tracks area bar: tap latches every Audio FX slot out (all channels), hold is momentary; slot bypasses, undo and the song untouched; reset on song open; Model/GlobalFXBypass.swift, AudioEngine.globalFXBypass; tools/fxbypass, R FX BYPASS self-test lines.

## A/B compare and Compare with Opened

- **Next build:** A/B key on every plug-in window bar (floating and full screen): first tap makes B a copy of A, taps swap, one undo each; hold for Copy A↔B and Compare with Opened; stock, module and AUv3 plug-ins, through the preset-load path; banks for the session only; Model/PluginCompare.swift, UI/PluginCompareKey.swift; R A/B self-test lines.

## Mute and solo indication, Solo Safe, Exclusive Solo, swipe toggles

- **Next build:** implicit mute (M flashes on channels a solo silences; one shared blink across headers, Mixer, Fader window, sequencer lanes; steady with Reduce Motion); Solo Safe (track and strip menus, slash on S, saved in the song); Exclusive Solo (⌥ press on S, one undo); swipe across header M / S keys sets every track passed, one undo; Model/TrackRouting.swift, Model/SwitchSwipe.swift, UI/ChannelIndicators.swift, UI/SwitchSwipeGesture.swift; tools/solo check.

## SHAPESHIFT

- **Next build:** stock Audio FX vocal transformer: PITCH ±24, FINE ±100 c and FORMANT ±12 apart (NATURAL, LINKED, ROBOT, WHISPER), DOUBLE (detune, spread, width), four harmonies (SCALE steps in key or SEMITONES, own formant/level/pan, duck on breaths), FOLLOW KEY from the song, LIVE 0.5 ms or MIX 25 ms look-ahead (compensated), glide, humanize, MIX; 29 presets; Engine/Kit/ShapeshiftDSP.swift on the shared PeriodHead and LPCPredictor in Engine/Kit/PitchLineEngine.swift, UI/EffectFacesShapeshift.swift; tools/shapeshift check.

## SUPER SAMPLER

- **Next build:** stock Audio FX: resampler (250 Hz–96 kHz, anti-alias with strength, jitter linked/independent, hold/linear/sinc, reconstruction), bit reducer (3–24 bits, round/truncate, dither, noise shaping), pre and post filters (LP/HP/BP, 12–96 dB/oct), seven drive types, ORDER, ECO/HIGH/ULTRA (2x core), noise, gain match, latency-aligned MIX; 23 samples latency; 100 presets in seven folders; Engine/Kit/SuperSamplerDSP.swift, UI/EffectFacesSuperSampler.swift; tools/supersampler check.

## Full Diagnostics stages and breadcrumbs

- **Next build:** Full Diagnostics runs stage by stage with a progress line; a stopped run is named at next launch (Tests/DiagnosticTrail.swift); the live engine's module clock and outboard hook are restored after every stage; fixture unwraps report failures instead of crashing. Vocal chain presets renamed by sound.

## Arrangement zoom, Stereo Spread, and chord generator removal

- **Next build:** A trackpad pinch before the first hover anchors on the playhead or view centre, not dropped; old chord generator settings are cleared on launch.

- **Next build:** Continuous cursor-anchored arrangement zoom updates clips and ruler together. Locksmith is removed. Existing generated clips remain editable MIDI regions. Stereo Spread shares a synchronized live signal feed across all three vectorscope modes.

## 24 November 2026 — Hybrid Spatial stock plug-in UI (Next build; device testing pending)

All in-app **stock plug-in faces** now share the approved hybrid Spatial treatment: crisp smoked glass panels and meters, metallic virtual knobs, precise reflections, subtle accent arcs, and no soft raised-neumorphic shells. This includes the stock instrument, MIDI FX, audio FX, sampler and utility face families; the newly added meter/imaging/utility, dynamics, distortion, delay and vintage EQ stock lineup; and individual hybrid shells for PRISM EQ, DOWNSHIFT, and Red Clip's **stock window**. Their existing control ranges, DSP, MIDI/automation gestures, real waveforms and meters remain intact.

**Exceptions by design:** BreaKing and MS26 stay unchanged; 500-series faces (including Red Clip's rack panel), external AUv3 artwork and the integrated Console E mixer strip stay unchanged. No additional live blur, per-frame shaders or audio-thread work. The changes are on `main`; they have not been compiled, visually tested or performance-measured on iPad, and they have not been submitted to TestFlight.

## 24 November 2026 — Stock Audio FX: complete lineup (Next build, iPad verification pending)

**34 additional standalone stock Audio FX** plus the existing LUFS METER cover the screenshot reference lineup: Metering (BPM Counter, Correlation Meter, Level Meter, LUFS Meter, Tuner), Imaging (Direction Mixer, Stereo Spread), Utility (Gain, I/O, Test Oscillator), EQ (Vintage Console, ten-band Graphic, Tube), Dynamics (Adaptive Limiter, Compressor, De-Esser, Enveloper, Expander, Limiter, Multipressor, Noise Gate), Distortion (Bitcrusher, Color Glow, Clip Distortion, Distortion, Distortion Plus, Overdrive, Phase Distortion, Exciter), Delay (Multi-Tap Designer, Echo, Sample Delay, Stereo Delay, Tape Delay), and Modulation (Chorus).

Every added item has an independent, saved stock Audio FX identity and original full-window Danger Audio face, not a 500-series face or slot. Mature DAWBREAKER DSP kernels are reused under the hood for 24 functions; BPM/phase analyzers, ten-band graphic EQ and phase-warp distortion are new. Level Meter shows real stereo peak, true peak, RMS, clip latch and peak hold; Exciter adds harmonics in parallel; Chorus uses stereo fractional delay. I/O uses actual hardware send/return and latency PING, and Test Oscillator runs on silent tracks. New editor includes a 26-tap grid with per-selected-tap controls. Plug-ins use existing theme, automation, presets, and undo/redo plumbing.

**State: source implemented on main, not yet iPad-built, sound-verified, visually reviewed, or released to TestFlight.** The feature names COLOR GLOW, DISTORTION PLUS and MULTI-TAP DESIGNER are original alternatives to Apple-specific effects; they are not algorithm-identical reproductions.

## Intelligent Cursor: contextual primary and visual Command secondary — 24 November 2026

- **Next build:** Normal trackpad/mouse hover chooses the correct edit cursor automatically (trim, fade, move, note resize, pencil). The Option pie stores each editor's persistent secondary without activating it; holding Command makes **the real pointer glyph and editing action** temporarily switch to that chosen tool, and release immediately restores the contextual primary. Both are driven by existing UIKit hover/key-change invalidations, with no display-link polling or added UI update loop. The Mixer is explicitly excluded: ordinary system arrow, regular mixer controls/scroll, and no Option pie there. Runtime regression and source checks added; iPad latency/performance test pending.

## Bounce in Place full source power-off — 24 November 2026

- **Next build:** A completed Bounce in Place to New Track powers down the entire original track instead of only muting the bounced source clips. Its clips, header, mixer strip and Quick Track plug-in controls are greyed out; instrument, MIDI FX, Audio FX, Console E, 500-series rack, sends, input and automation do not run on the powered-off source. New bounced audio stays on and receives solo if needed. Source Mute/Leave/Delete choices remain for its saved clips, and Undo restores the pre-bounce project. Replace Track, failed and cancelled renders are unchanged. Source and UI checks added; iPad validation pending.

# DAWBREAKER — feature list

Every feature built into DAWBREAKER since 31 October 2026, grouped by area, with its state and the
commit that landed it. As of 13 November 2026 (main at fc2fe64).

States:

- **TestFlight**: in a TestFlight build (everything up to commit 000b98b).
- **Next build**: on main, in the next TestFlight build.
- **Removed**: taken out and kept out.
- **Open**: not built yet, or waiting on a decision.

Keep this file current: add a line when a feature lands, move it to Removed when it goes.

## Tracks area and editing

**Transport and top bar**

- Record button, count-in (1, 2 or 4 bars, on by default, a full even 1-2-3-4), Shift-K toggles it. TestFlight, bfeb0ba, d8343d7, bf30f2f
- Low Latency, Count-in and Metronome keys beside the display. TestFlight, 369b600
- Display shows full BAR:BEAT:TICK plus song time. TestFlight, a0b7f1e
- Tap to Tempo pop-up under the BPM, with a 20 to 400 BPM slider. TestFlight, a115e82, ebf636c, 729d2e5
- Undo and Redo keys in the top bar. TestFlight, 03371d5
- Song End marker: a flag in the bar ruler's number row (bar 129 in a new song; older songs open at bar 129 or after their last clip). Drag it to make the song shorter or longer, it lands on a bar line, past the edge of the lanes they scroll that way; one undo. Past it is shaded and out of bounds: playback stops on it (Cycle keeps looping, a take records on and moves it out), Play at or past it starts from bar 1, clips placed past it move it out. Export Mix, the Projects deck's tape and immersive export run bar 1 to the end plus a 2 s tail. Next build, 72989e8
- Rename… in the project name's menu (both themes, right after Save): a name prompt prefilled with the current name; renames the song and its file, the title and the Projects page follow, everything inside stays; an empty name or another project's name is refused with the reason and the typed name kept; one undo step, and undo / redo move the file too. Renaming a tape on the Projects page follows the same rule. Next build, 45bf16c
- Save As… in the project name's menu, after Save: the song as it is becomes a new project under the typed name (prefilled with the next free one) and stays open; the original is left as it is; undo stays on the copy. Next build, 1164f1b
- Save as Template… in the project name's menu: name plus Mixer / Plug-ins / Tempo & Key (on) and Clips / Automation / Media (off) switches, Default for New Projects; same name replaces. Templates menu: New Project From, Default for New Projects (one at a time, or none), Delete Template (asks). Unlimited templates in Documents/Templates (.dbtemplate). New Project and New Tape start from the default. Next build, 1164f1b
- New songs take the first free Untitled name (never another song's file). Next build, 1164f1b
- Space plays and pauses, Return goes to the cycle start, from every window. TestFlight, cd07902
- SOLO / TAP TO CLEAR key removed from the top bar; Tracks title removed from the toolbar. TestFlight, 6f8a0c5, 623aaf3
- Control bar shows every value that changes. TestFlight

**Tracks, headers and focus**

- Track focus: new tracks selected, focused and scrolled into view; Select key, track search, Select Track. TestFlight, 47e3e6e
- Create New Track: + opens MIDI / Audio / Sequencer cards with their default shown, Number of Tracks with no upper limit (4 or 100 in one undo step), and a ••• options page per type (instrument or patch, MIDI input, audio device / format / channel / Ascending, kit, Open Browser, Play Surface, Editor). Next build
- Create New Track instrument carousel: one card per developer by app icon (real AUv3 icons, lettered tile fallback), Danger Audio first with MS26 picked, several-app developers split into one card per app with a fan-out animation and fold back with ✕, A to Z jump keys, Create key naming the pick; drawn for Classic, Spatial and Precision Dark. Next build, 30f3bbc
- Create New Track search: a Search field on the A to Z row filters the carousel by instrument or developer name (inside folder cards too), best match first, tap or Return picks like a card, clearing brings the row back with the pick in view; Classic, Spatial and Precision Dark. Next build, d78a001
- Track On/Off power light on every header. TestFlight, dc51d32
- Track Freeze on every header, Freeze modes, frozen-track locks. TestFlight, 045b032
- Solo All key above the headers. TestFlight, a9b8548
- Mute All key beside Solo All above the headers: unlit mutes every track, lit (anything muted) unmutes everything; one undo step; Ctrl-Opt-Cmd-M; Classic, Spatial and Precision Dark. Next build
- Hold and drag a track to reorder it, with edge auto-scroll. TestFlight, d2d182c, 3db8bbb
- One shared lane height for every track type; headers resize together. TestFlight, fc8fadd
- Track header divider: tap or flick between two widths. TestFlight, fae69a3
- Volume and Pan knobs on every wide track header (Spatial and Precision Dark), each with its value on a line under it (dB; C, L64 … R63) and its name above on tall tracks; the volume slider is gone. Next build, 728ab40
- Folder and Summing Stacks; save a whole stack as one patch. TestFlight, 13f8dbf, 73f5a9d
- Rename from the clip and track menus (Text tool removed). TestFlight, 9b69f05
- Track, aux and region names pasted with line breaks become one line, 100 characters at most; four-digit track numbers fit the Classic header box; region and chord labels stay inside their boxes. Next build, 9382a7e
- Audio tracks: Audio FX only, Input picker, yellow I (input monitoring) key before R. TestFlight, 3a09748, 912d3c8
- Track Inspector playback rows: Delay, Transpose, Velocity Offset, Key and Velocity Limit, No Transpose, No Reset. TestFlight, 675ab1f
- Track Inspector fits its panel with no fixed widths. TestFlight, 29f3e5f

**Clips and regions**

- Clips stay on their bars at every zoom; bar 1 stays on the left edge. TestFlight, 02fda85, ef0ba2f
- Each clip's grabbers trim only that clip, at every zoom. TestFlight, 1d87b4b, 3a2ab51
- Trimming a clip moves only that edge: notes stay on their beats even when the start is pulled earlier than the first note; looped clips loop on into the new room; 24 pt edge grab. Next build
- Touch, hold, then drag to move a clip; drag up or down onto any track. TestFlight, efa18af
- Cut, copy and paste clips onto another track. TestFlight, 9947dfe
- Shift-drag to copy regions, notes, automation, plug-ins and strips. TestFlight, 7ce4f2c
- Drag-select with the Pointer, auto-scroll past the edge. TestFlight, 5fba599, eae05b3
- Moving or copying a clip onto the track headers, the ruler or any edge of the lanes scrolls the Tracks area that way (sideways and up / down, faster further past), the clip staying under the finger. Next build, ddf2866
- Piano roll drag-select with the Pointer selects each note the moment the box reaches it and plays it there (notes leaving and coming back play again; chords play together). Next build, c931856
- Create MIDI Region on any lane; Normalize Audio. TestFlight, 369b600
- Historical: stacked capture clips selected together automatically (80604ed); superseded by independent take selection in the next build. Explicit Join remains available.
- Freeze, Bounce in Place, Join, Bounce Mix and Dub render in the background. TestFlight, 3b0baf6
- Cancel on the freeze progress card (and Esc): stops the render and leaves the track as it was; stops a multi-track run. Next build, 294a96c
- Clip menu always wins over the lane menu at every zoom. Next build, efead8c

**Ruler, cycle and punch**

- iPad compile fix: Tracks ruler menu and drawing split into smaller view builders; piano roll note and ghost outline sizes typed explicitly. Next build
- Cycle ruler; drag the band to move it, grab either end; bigger handles. TestFlight, 6e66d81, 2d60413
- Every cycle lap plays its first notes and becomes its own take. TestFlight, 858f8c5, a922849
- Label Punch: punch in / out recording with red locators on its own ruler, drawn and dragged like the cycle. TestFlight, f05319f, d6cec6f, bd7e02c
- Catch Playhead follows when stopped too. TestFlight, db62544
- Smooth playhead scrubbing; ruler, grid and clips locked together. TestFlight, 27269fc

**Recording**

- Flashback Capture (Shift-R) with its key beside Record: MIDI and audio, one take per cycle pass, mixer moves captured as automation. TestFlight, 96db379, a922849, a0168e8
- Capture Recording writes only to the selected track(s): each selected MIDI track its own new notes, each selected audio track the input; never an unselected or merely armed track. Next build
- Step Input (Step Recording, the Capture key's menu): keys enter notes into the piano roll or steps into the Step Sequencer while stopped, cursor moves one step; step size 1/1 … 1/32 and triplets; REST / → / pedal skip, BACK / ←, Delete takes back; chords. Next build
- Input monitoring, Low Latency Mode and on-time takes. TestFlight, df2ac98
- Audio takes and folders, comp by split. TestFlight, c2e2a59
- Recordings draw while they come in: an audio take grows on its track as a red ● REC clip with its waveform (and on the mixer's clip tile); a MIDI take grows to the playhead with every held key drawn as a growing note, in the Tracks area and the piano roll. Next build, c90f902f
- Recorded clips come up selected when the take ends, replacing the old selection: the MIDI clip, every armed audio track's new clip, several tracks at once; nothing recorded leaves the selection alone; one undo still removes the take. Next build, 972f395

**Tools and automation**

- Tool pie on Option; Command uses the picked tool; the picked tool becomes the pointer; Marquee removed. TestFlight, 085cfe5, f89a456, 81a5f37
- Paint tool for notes (piano roll). Painting regions on Tracks lanes removed; Clip Gain holds its Tracks slot. TestFlight, a3d9f7c; Next build, 7e94fdb2
- Clip Gain tool (Tracks toolbar and pie, in Paint's place): the selected audio clip's volume slider slides out from behind its left edge and back in when deselected or another tool is picked; thumb follows the finger −48 to +24 dB, Shift fine, 0 dB catch, double-tap resets; drag on the clip works too; applied before plug-ins and fader in playback, bounces and exports; waveform drawn at the gain; several selected clips move together, one undo; Inspector Clip Gain row. Next build, 7e94fdb2
- Clip Gain tool in the audio editor's tool row and ⌥ pie: drag up / down on a region (all selected regions together), Shift fine, 0 dB catch, one undo per drag. Next build
- Clip Gain volume slider in the audio editor: with Clip Gain picked (or held on ⌘) and the audio editor in focus, each selected audio region shows the volume slider at its left; the Tracks area shows its own only while it has the focus. Next build
- ⌘ Key Readout also shows the cursor shape on screen, the shape asked for under the pointer and how many views claim it. Next build
- ⌘ Key Readout logs each pointer refresh (⌘ state and the shape wanted) and each shape the iPad asks for and draws; 14 lines. Next build
- ⌘ tool never stays after ⌘ is let go: a ⌘ hold the app only saw in a click's or wheel's keys ends on the next pointer move, click or wheel turn without ⌘; a hold from a real ⌘ key-down still ends only on its key-up. The piano roll wheel reads its own keys, so ⌘ + wheel sets only the Stamp's length and a wheel turn after ⌘ is up sets the selected notes. Next build
- No main tool: a click is always the Pointer with the Intelligent Cursor. The tool keys (Tracks toolbar Pencil / Clip Gain / Scissors, piano roll tool keys, audio editor tool row) and the ⌥ pie pick the ⌘ tool, lit on its key; Pointer / Trim stays the click. The two-finger touch pie (no keyboard) still sets a tool for fingers; Loop and Stretch stay Tracks toolbar modes. Next build
- Fade handles follow the fade across the whole clip: each dot sits at its fade's real end (no longer held at the clip's middle) and a press on it grabs that fade again, including a fade pulled full length into the far corner. Next build
- Fade and crossfade handles on audio clips are 12 pt circles (were 7 pt squares); the corner bands that catch them are 20 pt tall (were 14) and a drawn fade's end catches from 12 pt (was 8). Next build
- The drawn editing pointer moves with every click-drag (trim, fade, move, knob turn) and keeps the drag's shape until release, also when the drag leaves its window (UI/ToolCursor.swift `pressMoved`, PressDownTracker). Next build
- Fixed cursor shapes (default; Settings › View › Cursor › Cursor Shapes Fixed / Intelligent): each tool's own pointer over its window (⌘ tool while ⌘ is held, Pointer = arrow); knobs, faders, sliders, borders and window edges keep theirs; a press holds the shape of its job (trim, fade, move, turn) until let go; knob and fader drags show their shape in the mixer too; clips and notes don't change the pointer on hover. Next build
- Intelligent Cursor keeps its shapes while ⌘ is held: clip trim edges, fade handles and crossfade corners (Tracks area), note ends (piano roll) and region edges (audio editor) show and do their own action with every ⌘ tool; the ⌘ tool takes the middle and empty space. Only the mixer keeps the plain arrow. Next build
- Clip Gain drag heavy for fine-tuning on the clip and its slider: 20 pt a dB, Shift 80 pt a dB (was 3 dB per 20 pt, slider 1:1 over its height); mouse wheel over an audio clip / audio editor region with the Clip Gain tool: same weight as the drag (20 pt of travel a dB, Shift 80 pt), all selected clips, one undo per turn. Next build
- Option pie in every editor (Tracks, piano roll, audio editor) assigns the Command tool only: the window's main tool stays the Pointer, the picked tool works while ⌘ is held and the pointer shape follows ⌘ at once. Next build, 909b3111
- Holding ⌘ always gives the window's ⌘ tool in the Tracks area, piano roll and audio editor, whatever the main tool (tool-row keys, Select mode, Tracks toolbar modes); ⌘ gives the Pointer only when the main tool already is the ⌘ tool; every click, touch and pointer move re-reads ⌘ so it never sticks. Next build
- Picking Pointer in the ⌥ pie keeps every window's ⌘ tool (it used to reset it to Pointer, leaving ⌘ dead); ⌘ is checked against the hardware keyboard on each click and pointer move, and event flags can only turn it on. Next build
- ⌘ held read from every key event in the app (UIApplication.sendEvent); a cancelled ⌘ press (focus moved, iPadOS ⌘-hold overlay) no longer releases the secondary tool; a ⌘-click always counts as ⌘. Next build
- ⌥ pie, pointer tool shape and ⌘ secondary tool follow the window with the key focus (Tracks area / audio editor / piano roll); Tracks Clip Gain slider hidden while the editor has focus; audio editor tool keys set its ⌘ tool (Clip Gain with ⌘: drag and wheel, 20 pt a dB, Shift finer). Next build
- ⌥ tap opens the tool pie (its pick is the ⌘ tool); ⌥ hold is only the copy key (⌥-drag copies regions, notes, automation points, plug-ins) and never opens the pie; a copy drag closes a tapped-open pie without a pick (OptionKeyRule). Next build
- ⌘ pointer shape holds while the pointer moves: clicks and pointer moves may only turn ⌘ on, never off; only a real ⌘ key-up releases it. Next build
- ⌘ held keeps the Intelligent Cursor's context shapes (trim, fade side, loop, move, razor) from the ⌘ tool's own rules instead of a plain tool icon; the pointer's tool shape follows the window under it, the ⌥ pie the window in focus. Next build
- Tracks toolbar in foldable labelled groups (View, Tools, Snap, Navigate, Scale), each folds with its own arrow; every key has its name under the icon. Files menu key and the separate Map to White / Reject Out keys taken off the toolbar (both stay in the key and scale menu). Next build, e6b46f77, bdd1db87, 0256ae50, 29d761a5
- Snap menu names its zoom-following choices Smart (Zoom) and Smart Fine (Zoom); the Snap chip updates live while zooming. Replaced: the choices are now Line and Cell (see Snap modes). 0256ae50, 4fcc20a4
- Smart (Zoom) is the default snap in the Tracks area, the piano roll and the audio editor; every new song (New Project, New Tape, templates) opens on it instead of the last song's snap; saved songs keep theirs. Next build
- Grid lines follow each window's Snap (Tracks area, piano roll, audio editor, and their rulers): finer values draw closer lines, Beat / Bar hide finer ones, triplet values draw triplet lines; Smart keeps the zoom's grid; a value too fine to draw at the zoom (under 6 pt) or None shows the zoom's lines. Next build, 453ca98 + iPad compile fix
- Overlapping MIDI takes stay separate: a click or drag picks only the clip hit; a box, Shift-click or Select All still moves several together; after recording only the newest take is selected; clip menu › Select Overlapping Take reaches a fully covered take. Next build, 81cd0e8, bdd7468, 46b2f18, 94dcb9f
- Bendable automation curves. TestFlight, 970d3e2
- Automation lanes: Pointer drag-selects, Pencil draws. TestFlight, 1b2e7d7
- Delete acts only on the area clicked last; with a lane picked while the Step Sequencer window shows it never removes the sequencer or lanes. TestFlight, 046dbde, b16c2fc
- Clips picked in the Tracks area (a box, Shift-clicks, a tap; Step Sequencer lane clips too) go on the first Delete: picking them gives the Tracks area the key focus and lets go of picked automation points; a lane picked while the Step Sequencer window shows still never removes the sequencer or a lane. Next build, 72989e8
- Delete with a Step Sequencer's stack header (SEQ n) selected removes the sequencer and every lane, one undo. Not yet on TestFlight

## Piano roll and MIDI

- Drag MIDI files from anywhere (Files, other apps, Mail, iCloud Drive, the Library) onto a track, empty space or a header; a pop-up asks Import Tempo or Match Project Tempo; one undo. Next build, 083e374
- Key and scale on every MIDI clip (imported, recorded, drawn, rolled), read from its notes and updated as you edit; same tag as audio clips; Library › MIDI Files rows show each file's key; never changes the song's key. Next build, eccfd9e
- MS26 is the default instrument for every new software instrument track unless a default patch is set. Next build, 083e374
- Piano roll: selected notes or a chord dragged to an edge of the roll scroll it that way (left, right, up, down), faster the further past, and keep following the finger while it holds still. Next build, 72989e8

**Piano roll**

- Own piano roll with two-finger scrolling (screen and trackpad) and pinch zoom like the Tracks area. TestFlight, fcbbb0f, 4a005c0, b68fad0
- Edit all selected notes together. TestFlight, a9e78a2
- Several clips picked on a track (Select then tap, Shift-tap, a drag box): the piano roll shows every picked clip's notes as real notes at their song places and edits them together with every tool, key and menu; a new note goes into the clip under it, a note dragged into another picked clip moves to that clip, no drawing in the gaps; ghost notes stay for unpicked clips and other tracks. Next build, see the Several clips in the piano roll STATUS entry
- Pointer selects, trims, moves and auditions; Pencil draws and trims, a second tap deletes. TestFlight, d803ac7
- 16 pt trim zone at both ends of every note; several selected notes trim together. TestFlight, bf13844
- New notes copy the last note's length (1 beat to start) and start at velocity 127, sounding like played keys. TestFlight, f32c966, 7626b8f
- Drawing while playing never sounds twice; moved notes retrigger on their own track. TestFlight, 854aad0, e9f9f37
- Scissors: every cut piece plays. TestFlight, 037e5b2
- Stamp Chord tool with all chords in a dropdown, chords at least one bar. TestFlight, 0c86a89, 5f1ea65
- Next Chord (Chord Assist): a sparkle at the end of the last chord while a progression is being built (never while drawing melody or editing single notes); four ideas (Resolve, Movement, Tension, Color) read from the progression and key; hold to hear, tap to insert as normal notes with voice leading, one undo; styles, Simple / Advanced and borrowed chords in Settings › Chord Assist. Next build, see the Next Chord STATUS entry
- Control-↓ / Control-↑ chord inversion keys. Removed, 5945437 (Shift-I inverts the selected notes instead)
- Moving or copying notes in the piano roll shifts the whole group by one whole-grid-step amount (drag rounded to the nearest step), so every note keeps its rhythm; notes are never snapped one by one; the group stops at the clip start. Next build, 4af2fcb
- Every key on the piano roll's keyboard shows its note name (C3, C#3, D3 …), sized to fit its row at every vertical zoom; Cs stay bold. Next build, 108291e
- Shift-I in the piano roll inverts the selected notes: they turn upside down across their own span (the highest becomes the lowest), in scale steps when all are in key so they stay in key, by semitones otherwise; every other note is left alone; one undo; a single note never moves. Next build, 5945437
- \ Trim Note End to Remove Overlaps in the piano roll: each selected note still sounding when a later note starts ends where that note begins; chords keep their notes whole; one undo. Next build, 108291e
- Piano roll note keys: ⌘T splits notes at the playhead (the selected ones it crosses, or every note under it with none selected), ⌘J joins the selected notes of each pitch into one, ⌃M mutes or unmutes the selected notes (muted notes draw faint with a dashed edge, in the roll and on the clip, and never play), ⌘R repeats the selection straight after itself (rounded to Snap), ⇧\ trims each selected note's end to the next note (longer or shorter); each is one undo. Next build, d2c5a97 (⌘T is no longer Musical Typing anywhere: Caps Lock is its switch)
- Musical typing keeps playing after a preset is picked in an external plug-in's own window: the note and octave keys also come through the GameController keyboard, one note per key whichever path arrives first. Next build, 21fa618
- Typing keyboard takes the hardware keyboard back from a plug-in's own window: after a press in it ends or it reports a preset load while showing (only while typing, pads or KARATE SAMPLER own the letters; no held note cut). Next build, 554a72c
- Typing keyboard holds the hardware keyboard while an external plug-in's window is open (hidden text-input holder, re-asked after each press in the window, each preset load, and each second without a key). Next build, edf4058
- Adding an external plug-in no longer crashes: its view is closed to the keyboard-focus search, and the keyboard is left alone for 1 s while the view connects. Next build, 7976d05
- ⇧\ is now Extend Ends to Next Chord (force legato): every selected note, chord notes included, ends exactly where the next chord starts, longer or shorter; a strummed chord counts as one chord; \ uses the same chord grouping. Next build
- Piano roll note trims never jump: a press on a note's start or end changes nothing until the drag moves 4 pt; a note already shorter than one grid step (after \ or ⇧\) keeps its length and start when grabbed (it used to grow to a whole step, or its start jumped a step earlier); an off-grid edge only snaps to a grid line in the way it is dragged; edges snap to the song's grid even in a clip that starts off it. Next build
- Piano roll trackpad grab: with the Pointer, 5 pt just outside a note's start or end also grabs that end, and the pointer shape, the |↔| hover and the click all ask one hit test, so what the pointer shows is what the click and drag does. Next build
- ⌥⇧-drag a note's end in the piano roll (Align Ends to Exact Grid Line): every selected note ends on the same grid line, the nearest to the dragged end; one undo "Align Note Ends". Next build
- Quick Quantize window open: the ⌘T / ⌘J / ⌃M / ⌘R / ⇧\ note keys no longer run twice behind it (they were wired into the window's key filter by mistake). Next build
- ⌘Q is the piano roll's Quantize and never quits or closes the app: the iPad menu's own ⌘Q command is taken out. Next build, 108291e
- ⌘Q never quits: the menu bar's Quit comes out through the iPadOS 26 menu system too, and the app's ⌘Q sits on the window so it reaches Quick Quantize whatever has the keyboard. Next build, 8b31391 + iPad compile fix
- ⌘Q taken in the app's event path before any menu sees it, so it only opens / closes Quick Quantize; Quit removed from every menu level. Next build
- Command-Q quantizes to Snap; Command-S opens Strum & Expression, a floating window that moves and resizes, Flam on every note. TestFlight, 83c037d, 7c4f101
- Strum & Expression only changes the selected notes in place: no control adds, doubles or redraws a note (Flam no longer adds a grace note to a lone note; Flam Velocity now softens the flammed notes themselves), and notes drawn or deleted while it is open stay that way. Next build
- Strip Silence, Ctrl-X (and the audio clip menu): floating window with Threshold, Min Region, Pre-Attack, Post-Release and Fade; the parts to cut are dimmed over the clips live; Accept or Ctrl-X again cuts each selected audio clip into its kept parts, one undo; ✕ / ⌘W leaves them. Next build
- Bounce in Place opens the Bounce In Place window first (nothing renders until Bounce): Name (region name + _bip), Destination New Track / Replace Track, Destination File one per track / per region, Source Mute / Leave / Delete, Include Effect Plug-ins, Audio Tail in File, Audio Tail in Region, Volume/Pan Automation, Normalize Off / Prevent Overload / On, Restore Defaults; the choices are kept for the next bounce. Next build, 517abaf
- ⌘J joins the selected regions: one track as the region menu's Join; several tracks onto the top one (MIDI at once, audio after a Mono / Stereo Mixdown choice); ⌘J in the piano roll still joins notes. Next build
- The trackpad pointer no longer sticks on a clip's trim shape after the pointer leaves a clip unseen (a drag ending off it, Clip Gain edits). Next build
- ⌘Q is Quick Quantize again and never quits (it had moved to ⌥Q and ⌘Q could quit): caught before any menu, Quit out of the menu bar. Next build, 9dcdd9c7
- Command-Q quantizes to Snap and opens Quick Quantize, a floating window like Strum & Expression: Grid (keys + full list), Classic / Smart, Strength, Swing, Range, Flam, Velocity, Length, previewed live; Accept or ⌘Q again = one undo, ✕ / ⌘W puts the notes back. Next build, 541163d
- Region Quantize in the clip and piano roll menus: Off, 1/1–1/64, triplets, 1/16 and 1/8 Swing A–F, tuplets; Q-Swing, Q-Strength, Q-Range, Q-Flam, Q-Velocity, Q-Length, Classic / Smart; plays without changing the notes, Apply writes them. Next build, 1e134a2
- Region parameters (Transpose, Velocity, Dynamics, Gate Time, Delay) and the Inspector's Region page. Next build, 1e134a2
- Velocity lane folds with an arrow and starts folded. TestFlight, f6d7afe
- Velocity lane Randomize key: new random velocities for the selected notes (or every note in the clip), each one different from before, one undo. Next build, f02e5dc1, 2686d81c, 1f818613
- Piano roll toolbar in foldable labelled groups (Tools, Velocity, Grid, Scale, View, Playback); tool keys show their names, Musical Typing key labelled Typing. Next build, 296e16af, baaebaa5
- Tracks and piano roll toolbar sections reorder by holding a section's header and dragging it sideways (finger, trackpad or mouse): it follows the finger, the others slide aside, it glides into place; a tap still folds; each toolbar keeps its order across launches. Next build, 43f69b5
- Toolbar section headers: tap folds / unfolds again (lost in 43f69b5), fold state kept per toolbar across launches. Next build
- Floating window keys about 20 pt lower (home-indicator strip no longer counted twice; just above Quick Track when open). Next build
- Notes coloured by velocity in the piano roll and its velocity lane: soft purple / blue, middle green / yellow, hard orange / red; the colour follows every velocity change at once; selected notes lighter with an edge in the text colour. Next build, see the velocity colours STATUS entry
- Ghost notes: pick which tracks show, each in its own colour; ticks stay open and redraw at once. TestFlight, dbd8410, 5a24796, 41e1c72
- Fit to Scale, Snap to Scale, Map to White and Reject Out on the edit bar. TestFlight, 21c9816, a3d9f7c
- Scale Lock snaps drawn, dragged, pasted and arrow-moved notes on every clip, sequencer clips too. TestFlight, 52978bd, 7f7cded
- Scale Lock checked for every scale, every key and every row: Pencil, Paint, Stamp Chord and paste always land on the nearest scale note; the Stamp Chord outline shows exactly where its notes will land. Next build, c931856
- Mouse wheel over selected notes: one snap step longer / shorter a notch (never under a step, one undo per turn); ⌘ + wheel with the Stamp picked sets the Stamp's length (one step to 16 bars, outline + flash show it); ⌘↑ / ⌘↓ do the same on a trackpad. Next build
- Notes placed by the Stamp, Pencil or Paint are left unselected (the wheel then scrolls); a plain wheel scroll in the roll never brings back an earlier selection or blocks the next click. Next build
- Pan / volume column beside the keys removed. TestFlight, b547d69

**MIDI input and routing**

- Any class-compliant MIDI keyboard, per-track MIDI input and channel, recorded pedal and wheels, Network MIDI switch. TestFlight, 4219765
- Play Surface lights the keys being played; Scale Lock with key / scale menu, Map to Whites, Reject Out. TestFlight, 7ba45fa, b88f58b
- Play Surface chord rows: number row = triads in the key and scale, QWERTY = sevenths, home row = Sus / Dim / Alt optional row; 4 Rows adds a second optional row on Z to /, never the same type twice. Next build, c2cbfc9f
- Learn MIDI (Command-L): control anything from a hardware controller. TestFlight, 3afde39
- Learn MIDI from a third-party AUv3 plug-in's own window: grab its control, move a controller, the controller drives that parameter. Next build, f3ac6984
- Keyboard transport buttons press the control bar's keys: rewind, forward, stop, play, record (MIDI Machine Control or controllers 115–119 out of the box); any button, pad or key can be learned onto them or onto Capture Recording in Settings › MIDI › Transport Buttons. Next build, 2ffaa56
- Internal MIDI In and MIDI Out Channel in the Track Inspector. TestFlight, 6fa6002
- Record MIDI to Track Here and Add Plug-in Before on MIDI FX slots. TestFlight, 4c548ea
- External MIDI FX output connected before the plug-in starts, every note of a chord kept, so Record MIDI to Track Here records what an AUv3 MIDI FX plays. Next build, ec0605c, 40aa660, fe15168
- Drop .mid files from anywhere with an Import Tempo / Match Project Tempo pop-up. Open, in progress

## Step Sequencer and kits

- Step Sequencer built from scratch as DAWBREAKER's own, in its own movable, resizable window with fixed-size keys and sideways scrolling. TestFlight, abf7fa4, 2ea1026, db94117
- Soft redesign with pads, 2 or 4 bars, a velocity lane. TestFlight, a1ec523
- 4-bar lanes, drop-down velocity / pitch / offset / chance lanes, note repeats, KIT and PATTERNS menus. TestFlight, 776742f, 6ad2ee9
- Lighting a step while playing never sounds twice. TestFlight, a6c1606
- Drop Library sounds or files on a sound name; right-click, Import from Files. TestFlight, 368cd22
- Sequencer stacks: drop sounds on the Tracks area for one track per sound; headers ask Create new track with. TestFlight, 033a7f8, 3f8f7fe
- Steps and piano roll clips kept apart: ROLL makes a clip and turns the lane off (since 42b44ba it gives the track to the arrangement and keeps the lamp lit), UPDATE or NEW when the lane comes back on, steps land on C3. TestFlight, 000b98b
- PIANO ROLL clips never land on top of a lane's clips (no double hits). TestFlight, 6f81c15
- Scrolling the Step Sequencer redraws only the keys, ruler and velocity bars; Step Sequencer Scroll row in Smoothness, R SEQ STALL. Next build, 6af641c
- Always-visible scroll bar on the Step Sequencer toolbar: two fingers, trackpad or the bar scroll it sideways; only the bar redraws. Next build, a6a7b7f
- Each Step Sequencer lane has a slim name bar across its full width above its steps, so the whole track name and its sound always show; tap it to pick and hear the lane. Next build, 4586bb1
- Lanes that are on play with the window open, hidden or closed; each lane's clip lands at the cycle's first bar on its own track. Next build, d3b6f2e
- Pattern Mode and Song Mode (PAT / SONG key, Shift-P): Pattern plays only the sequencers; in Song each lane's track plays its clips or its steps, never both; a bypassed lane's grey lamp plays its pattern over the arrangement until Back to Arrangement (Shift-B); clips stay independent copies; click-free switching. Next build, 42b44ba
- The Step Sequencer switches Pattern / Song by itself: while its window shows, its lanes play their steps (clips quiet) and the rest of the song keeps playing; closing or hiding it hands them back to the arrangement. Next build, 2a06e4e
- ON / OFF key on the Step Sequencer toolbar: off, no lane plays its steps and the lanes' clips play (window open or closed); the toolbar's PIANO ROLL turns it off; new patterns go into new clips at the lane's next free spot (cycle start, else bar 1); saved with the song, one undo. Next build, 49f70c8
- HALF TIME key on the Step Sequencer toolbar: the pattern plays at half speed (each step an 1/8, twice the bars, same tempo) in Pattern and Song Mode; PIANO ROLL / UPDATE clips play it the same way, SWING moves the off 1/8s; saved with the song, one undo. Not yet on TestFlight
- Kits sorted into Vintage, Modern and Texture; Drum Machine Era kits Vintage only. TestFlight, cb2f7f6, e2b4c12
- 466 kits, 2,063 patterns and 1,277 one-shots (Library › Sounds), kept when the built-in drum instrument was removed. Next build, e1b1ea1
- 28 one-shot kits (14 styles, A and B) bundled in the app. TestFlight, b8aed88
- 459 new patterns; older trap banks removed. TestFlight, ff036ba
- Sounds load as un-edited one-shots at root C3. TestFlight, 29112bd, 2426123
- International and Pop sound packs. Open

## Audio and analysis

- Full audio editor (E on an audio track) with pinch zoom and a Follow Playhead key. TestFlight, 0a98ffb, bf13844
- Waveforms sharp at every zoom, down to single samples. TestFlight, 934f94c
- Waveforms show more detail: peaks on a detail curve (quiet tails, room and hi-hats stand up), the RMS body at its true height so hits stand out, red clip marks at −0.1 dBFS; live recording draws per device pixel with the same curve and marks. Next build, 728ab40
- Time-stretch, Fit to Tempo, Follow Tempo and slicing on the audio right-click menu. TestFlight, 56f40d0, 1f5b122
- Audio region menu: Tempo Detect, Pitch Detection, Stem Separation, Extract Notes, Extract Drums. TestFlight, c8317e6, 0cb455f
- On-device stem separation (6 stems) on the Neural Engine. TestFlight, f2358fd
- Stem Separation with Cycle on splits only the part inside the cycle; stems land in a Folder Stack (one stem a track) and the original is muted only inside the cycle. Next build, 4f8ebb7
- Stem Separation puts its tracks in as soon as the six stems are split; the vocal model's cleaner VOCALS and INSTRUMENTAL replace those two tracks' sound when its pass lands; asked splits go ahead of background tempo / key work and run on the fast cores. Next build
- VOCALS and INSTRUMENTAL from a dedicated vocal model (Mel-Band RoFormer, FV4 vocal weights) at overlap 8; Settings › AI Models › Vocal Overlap (2 / 4 / 8 / 16). Next build, d6dfaea
- The stem model loads only while stems are split (region menu, Split in Background) and is let go after; KARATE SAMPLER no longer splits every new sound by itself. Next build, 99fbdc9
- AI note detection model for Extract Notes and Pitch Detection (both now signal processing only). Removed, cdaa803
- Pitch, note and tempo detection on incoming audio. TestFlight, 9957ba1
- Audio clip menu on every audio clip: Duplicate, Trim to Cycle, Reverse, Transpose, Gain, Fades, Export Clip, Add to Library. Next build, efead8c
- Reverse Audio (only the clicked or selected clips, ticked while reversed, again = forwards, no new file) and Reverse MIDI (notes mirrored in the clip, lengths kept, pedal and bend mirrored as held values, again = back). Next build, 6030f473
- Automatic analysis: every imported sound gets BPM, key and scale (modes, pentatonics, blues) in the background, shown on clips and Library rows; stems only when asked; Smart Tempo off by default (turn it on in Settings › Project › Flex). Next build, d175d06
- Imported audio never changes the project tempo or key by itself; only Match Project Tempo from the clip menu does. Next build, 65dee46
- Reference in Place (default, Settings › General › Sample Files): sounds from Files, external drives, Files-app drops and the Library play where they live, nothing copied; OFFLINE regions when a drive is unplugged, back by themselves when it returns; clip menu Relink, Find Offline Sounds in Folder, Copy into Project. Samplers (Q-Sampler, kit pads, KARATE SAMPLER, Step Sequencer lanes) and Library › Loops / Samples imports reference in place too (Library links; folders become Sample Folders); Settings › General › Offline Sounds › FIND IN FOLDER relinks them. Share-sheet sounds, other apps' drags, bundled kit sounds and Red Clip LOAD still copy. Next build, 9c84d0a + 2f2bdbb
- Safer file imports: every import path checks the file kind and size first (sounds 2 GB, MIDI 16 MB, songs 128 MB, presets 32 MB) and says why a file is turned down; one list of sound and MIDI kinds for the app. Next build, bf13ec21
- DOWNSHIFT LOOP ALL: all audio at half speed, an octave down, nothing dropped. TestFlight, 5d5d574
- USB-C audio devices plug in and out safely. TestFlight, 74f63f8, 4c80285
- 128-frame buffer by default, audio device watchdog and restart. TestFlight, 60e8218, 669bdbb
- Every meter reads the real audio. TestFlight, 8215daf

## Mixer and routing

- Console E channel strip on every track; Console on/off key; starts folded; each strip folds its own, saved with the song. TestFlight, ed2e6665, f811d12, 093b626; Next build, 2c85881, ff962a6 (section built only while ON)
- Console E knobs click-drag up / down, Shift for fine; LPF OUT fully right, turning left sweeps 22 kHz down to 3 kHz. TestFlight, 0fe7110, 86b1739; Next build, 9c9672a
- Meters and signal trail inside the fader; real gain-reduction meters in dB. TestFlight, cfcfba6, 53ec9d9
- MIDI FX, Instrument and Audio FX slots on every strip, hold and drag to reorder. TestFlight, a5c1224
- Drag plug-ins between strips, Shift to copy, Command-C / Command-V. TestFlight, a22f892
- Hold a strip's clip and drag it to another strip to copy it. TestFlight, 3b82299
- Hold a strip and drag it to move the track. TestFlight, 13ce349
- Mixer strip menu: Rename, Copy / Paste Channel Strip, Save / Load. TestFlight, 27fb551
- Track stacks show as folders in the mixer. TestFlight, 745c01d
- Sends carry the Audio FX, with three send modes; solo keeps its path; pan routing. TestFlight, cfc7f39, cf87758
- AUv3 plug-ins follow the song: tempo, time signature, beat and bar, play / record / cycle, position and the moment the transport changes reach every external instrument, Audio FX and MIDI FX. Next build, a0144f8, ec0605c, 1af8adc
- Audio into and out of AUv3 effects: mono-out plug-ins play in both sides, plug-ins that bring no buffers or their own buffers are fed and heard. Next build, 5fc3fe2, 32c56fc, 1af8adc
- External Audio FX keep rendering while the song plays (rest only when stopped and silent); AUv3 Audio FX that take MIDI get the track's notes. Next build, 1af8adc
- External (AUv3) instruments rest when idle: no notes or pedal held, no MIDI and silent output for 2 s plus their tail; any MIDI, play, stop, locate or cycle wrap wakes them on that buffer. Next build
- Render-ahead: tracks not played live render about 40 ms ahead on the other cores in bigger blocks (bit-identical to live); played, armed, monitored, MIDI-fed and sidechain tracks stay live; a selected track plays out and comes back. Next build
- Knob moves heard at once on tracks rendering ahead: a knob, switch, Dry/Wet, bypass or trim takes the track back to live in the next buffer (5 ms fade from the audio rendered ahead), and it stays live until its controls are still for a second. Next build, 9dcdd9c7
- Route Effects Rack before Audio FX, per channel in Quick Track's ••• menu. Removed, 1734505c: the 500 RACK is an ordinary Audio FX insert whose card is moved like any other; old songs open with it first or last as the switch had it, with the old rack power. Unused Session.setEfxRackFirst taken out and tools/rackorder updated to the insert, 2026-12-02
- MIDI clip notes are placed by song position, so they land on the same sample at any buffer size. Next build
- NEW TAPE › CREATE PROJECT opens the new song in the arrangement straight away. Next build, c8f9c5eb
- Projects page only opens, makes, renames, dubs and deletes projects: tapping a tape reads only its file (name, BPM, metre, key, tracks, length, last edited), nothing loads or plays; OPEN PROJECT / double-tap is the only load. DUB exports the picked song in any of the 11 formats, with bit depth, sample rate, 16-bit dither and MP3 bit rate in the same menu (shared with Export Mix); a song that isn't open is opened to render its mix. Next build, c7a5828, 72ed997
- Projects page plays no instruments: MIDI keyboards, the typing keyboard and pad keys are ignored while it shows (only note offs pass), anything sounding is let go as it opens, and playing comes back once a song is open. Next build, e50c04e
- No limit on auxes, sends, Audio FX or MIDI FX (the 500 rack keeps 8 modules). TestFlight, ceea91f
- Audio FX always play before the Efx Rack; RACK ON / OFF in the docked Efx Rack switches only the eight 500-series bays, kept through chain recall. Next build, 65171ba1
- Outside AUv3s: every input and output bus is set up and switched on, stereo interleaved output is handled, an auxiliary input gets the channel's sidechain, a failed MIDI FX passes its notes on, and the plug-in badge reads RENDER or AUDIO INPUT NOT PULLED when a plug-in fails. Next build, 65171ba1, 75b79c4b, 1bc7f4e7
- Mixer clip tiles: a MIDI clip's preview has a playhead line that follows the transport across the clip. Next build, 6499516, cf7b818, 9ee9abe
- Mixer two-finger trackpad scrolling keeps its axis for the whole gesture (no jitter); scroll bars redraw once per frame. Next build, 9ac71f2b
- Console E knobs keep working after Control Center, screen recording or another interruption; a section folded mid-turn closes that knob's undo step. Next build, 57609d9, 152f1d1
- Fader window: routing menu, moving waveform and clip light. TestFlight, cd85852, 6acc7b4
- Fader window shows the tapped send's aux as a second strip beside the track. Next build, 42bd3ed
- Fader window shows every aux the track's sends feed side by side (the tapped one lit), so no return leaves the window while another is worked on; four strips wide at most, more scroll. Removed, 856c29aa (replaced by one aux at a time)
- Fader window shows only the track until a send's aux is tapped in Quick Track; then only that one aux beside it (name lit), another send's aux swaps it in place. Next build, 28b3844b
- Sends blend: any number of sends from one channel each add into their own aux in parallel, measured on Linux (8 sends, 8 effects, 3 modes) and on the iPad (R SENDS BLEND). Next build, 856c29aa
- Tapping the clip above the fader in the Fader window opens it in its editor (MIDI: the piano roll), the same as tapping a strip's clip in the Mixer. Next build, c931856
- Send knobs and sliders read in dB (-∞ to 0 dB). Next build, 42bd3ed
- Spatial mixer send rows show the aux's name (not B1 / B2); Post Pan ring has a dot so modes differ by shape. Next build, b6157ed
- Immersive mixing: 3D panning, binaural and speaker monitoring, ADM export. TestFlight, 3c8b87f
- Every Mix / Dry-Wet knob heard from 1 %, no doubled dry on reverbs and delays. TestFlight, e8787b3
- Two-finger scrolls stay in the mixer, one axis at a time, no strip rebuilt mid-scroll. TestFlight, 2692c2a, 9c72e0f, 24b7482
- Mixer rebuilt so each strip redraws only on its own change. TestFlight, c8b24ee; Next build, 2c85881
- Mixer froze during two-finger trackpad scrolls (knobs and faders grabbed the scroll): fixed. Next build, 22af885
- Always-visible mixer scroll bars (strips both ways, master up / down), shared ShownScrollBar. Next build, ff962a6
- Mixer, track header and Fader dock meters and the scroll bars drawn on the screen's own layers: no SwiftUI rebuild per meter tick or scroll step, meters keep reading while scrolling. Next build, 9c9672a
- Mixer scrolling lag with many strips. Open, waiting on a device check of the layer-drawn meters

## Windows and gestures

**Windows**

- Plug-in windows float side by side and tuck to the screen edges; ON / OFF key in the title bar; full screen. TestFlight, 0b76505, 3e900db
- Every track keeps its own plug-in windows; windows follow the selected track. TestFlight, 98bcca9, 2ce4c4c
- AUv3 plug-in views kept out of the window's layout (sized by the window only, unrelated redraws skip them); a plug-in's read-only meters no longer count as edits. Next build, 2c89de3, c3a90d3, 1af8adc
- Windows keep their own touches and their own two-finger scrolling. TestFlight, 981c643, 1c3c888
- The pressed or newly opened pop-up window (Efx Rack, plug-in windows, Step Sequencer, Strum & Expression) comes to the front of all the others; the front window owns its keys. Next build, see the window-order STATUS entry
- Key focus: Tracks area, Editors and Mixer take focus; arrow keys follow it, Tab moves it. TestFlight, 98c8f76
- Opening the editor hides pop-up windows and Quick Track; Shift-V hides and shows pop-ups only; E, P, Space and Shift-V always work. TestFlight, 4987345, e1142a4
- Focused track stays in view as windows stack. TestFlight, b095a9c
- B (Quick Track) nudges overlapping floating windows up above its top bar. TestFlight, 2225e6d
- V (Fader window) nudges overlapping floating windows right past its edge; with Quick Track open too, they clear both. Next build, b861fd8a
- Every pop-up window moves aside for the Library (Y), Inspector (I), Fader window (V), Quick Track (B), docked Efx Rack and Mixer (X) as they open or grow; newly opened pop-ups start clear of them; grid plug-in windows tile in the room left; all stay floating and resizable. Next build, e22f09f
- Open and close animations everywhere. TestFlight, 8ffa81c
- Window keys float: seven separate glass circles (Library, Inspector, Fader · Editors, Plug-ins, Mixer · Play Surfaces) over a full-height workspace, no bottom bar; they rise above Quick Track (and the Mixer under it) and Play Surfaces, stay clear of the home indicator, and are not shown on the Projects page. Next build, d0aaf018, 4b76ac45, f524d6ed, bd7dad36, 1f29c67
- Library and Inspector share one slot; Inspector key sits between Library and Fader. TestFlight, f374250, 58684c6
- Resizable window: fills an external display under Stage Manager, any window size or orientation; the Tracks area and Play Surfaces size from the window, not the iPad screen. Next build, e2252ff

**Trackpad, mouse and touch**

- Two-finger trackpad scroll is the main scroll: starts at once, glides, never moves clips or notes. TestFlight, 6cc79f0, ff83bc4, 8b975f5, b9763d2
- Two-finger scroll from anywhere in the Tracks area and piano roll. TestFlight, 74113ee
- Trackpad pinch zoom around the pointer; Snap follows zoom; pinch keeps working after finger pinches. TestFlight, e9643ae, 37709b5, 16dcb34
- Two fingers over the track headers: full-height headers scroll; when windows shrink them, one swipe moves exactly one track. TestFlight, cc22524, 6854902
- Mouse wheel scrolls every area to the end: every notch moves (Tracks area, headers, piano roll, audio editor through time, Step Sequencer, Q-Sampler, PITCHLINE notes, mixer); one notch = one track over shrunk headers; ⌘ + wheel scrolls sideways. Next build, see the Mouse wheel STATUS entry
- ⌘ held shows the ⌘ tool's Intelligent Cursor shapes (claims re-resolved) over its plain icon; a click without ⌘ ends a missed hold; Settings › View › ⌘ Key Readout (off by default) shows where ⌘ is seen. Next build
- Context menus only on two-finger tap, right-click or Control-click, never on a finger touch. TestFlight, 27f50d0, 5b3c7a2
- Two-finger trackpad scrolls pass over every control in the app (step keys, keyboards, lanes, playhead, window edges, plug-in faces) and never edit, play or move anything; a check fails on any new drag that skips this. Next build, 6af641c
- Window and panel borders stay under the pointer for trackpad click-drag, mouse and finger: Editor, Mixer, docked Efx Rack and Play Surfaces bars, Library and Inspector borders, floating window edges and corner grip (edges take a press up to 6 pt outside the window). Next build, a57acf0
- Intelligent Cursor: the trackpad / mouse pointer shows what a click does where it rests (clip move / copy / trim / stretch / scissors / loop, audio clip fade handles at the top corners, piano roll move / resize / pencil / scissors, velocity lane, automation point / bend / pencil, audio editor tools, knobs, pan knobs, faders, sliders, panel borders, window edges and corner, scroll bars); the edit always matches the shape; a press holds its shape; Settings › View › Intelligent Cursor (On / Off, Standard / Precision, Transitions, Contextual Tool Switching). Next build, 9f2ba8d9
- Track Color (Settings › View › Tracks): Static (default), Auto Assign 24 (new tracks step through a 24-colour rainbow), Auto Assign 96 (96 close shades); one perceived lightness, readable in every theme and palette; colour counter saved per song, an undo step; Clip Color as Track Color On / Off switch (clips follow the track). Next build, 00c6d4f
- Mixer and Fader window: only faders show a pointer shape, no pointer work while the mixer scrolls (mixer trackpad scrolling as smooth as before the Intelligent Cursor). Next build, 096935b2
- Mixer and Fader window: the system arrow only, faders included; no pointer code runs over them. Next build, 8aa3a1da
- Fader window takes the Intelligent Cursor again: fader, pan and spread knobs show their pointer shapes (the mixer keeps the system arrow). Next build, 28b3844b
- Crossfades between audio clips: drag the top corner where two audio clips on one track meet (trackpad / mouse, Contextual Tool Switching on); equal-power, limited by each clip's hidden audio, back to the join takes it off, one undo. Next build, c4e7e278
- Fades and crossfades agree: Export Clip / Add to Library fade equal-power like playback; a fade asked for on a crossfaded side (Fade tool, drawn fade, audio editor, clip menu) resizes the crossfade on both clips. Next build, b1677115
- Fade handles at an audio clip's bottom corners, crossfade handles at its top corners where another audio clip meets it (trackpad / mouse, Contextual Tool Switching on). Next build, f7c955b4
- MS26 and BreaKing pointer shapes: MS26 knobs, switches, jacks and router cords; BreaKing pads, knobs and BPM window; worked out by each app's own rule (no shared code), touch frames from the same sizes. Next build, 6f28b21e
- App-drawn menus; checkbox menus that stay open with a Done key. TestFlight, c5669b8, 40ac7c5
- Every knob is a virtual knob: click or touch and slide up / down, Shift for fine, heavy feel with break-away. TestFlight, 5e9109b, ee492c9, c80ec93
- Three-finger swipe. Removed, ff1a219

## Stock instruments

- **MS26** semi-modular synth fully built in, every preset in the Library, OUTPUT 10 on every patch, Tilt off, own CPU readout, chords at about a third of the CPU. TestFlight, fc601af, 27c38a9, a73a323
- **MS26 lighter voices**: pulse-width maths once per stretch while it holds still, zero cords skipped; 8-note chord 0.78–1.11 % (was 0.96–1.16 %), same output. Next build
- **Q-SAMPLER**: Classic, One Shot, Slice, Recorder; a playhead per voice, zoom, undo and automation, VELOCITY starts at 100. TestFlight, 5b383b7, 0cc6c29, cddabaa, b342f22
- Q-Sampler playheads: every note runs a thin light line through the waveform at its own speed (pitch, Follow Tempo, Reverse), from its start to where it stops, one per sounding voice, newest brightest, fading with the release; drawn on animation layers by its own display link, full rate only while a voice sounds. Next build, 06d7fa1
- Quick Sampler renamed Q-Sampler everywhere it shows (Library, track names, menus, drop choices, undo names, docs). Next build, 06d7fa1
- DANGER CHOP renamed KARATE SAMPLER and GRAIN renamed MORPHEIND everywhere they show (Library, plug-in lists, faces, keys, docs); saved songs open them as before. Next build, 72989e8
- **KARATE SAMPLER: Removed** (next build): the stem sampler is gone from the app with its pads, banks, keys, presets and checks. Video-link import lives on in Q-Sampler only (IMPORT LINK, menu item "Import Video / Media Link…"); Q-Sampler SLICE with Map to Keys keeps the 16 pad keys. A song saved with it opens without it.
- DANGER STEMS own stem model: training kit in tools/stemtrain, waiting on multitrack stems and a cloud GPU run. Open
- **SPECTRA** morphing synth, with tempo SYNC on the LFO, MORPH LFO and MOD ENVELOPE (4 bars to 1/64). TestFlight, 55a14a5, cb2abc0
- **MORPHEIND** sample resynthesis, **VOLT** subtractive synth, **VECTOR** three-oscillator synth. TestFlight, 55a14a5
- **CHAMBER** strings, **HORNLINE** brass and sax. TestFlight, 55a14a5
- Own faces with live waveform screens for every stock instrument. TestFlight, 8e82981, 0ec3dd4
- Add Track lists instruments in developer folders, Danger Audio first by category, then each AUv3 developer A to Z. TestFlight, fb68c3d
- Red Clip, Console E, MS26 and the 500 series owned in-app, no outside app needed; old songs migrate. TestFlight, 57894ad
- **BreaKing** back as the stock drum pads, Library › INTERNAL › Instruments › DRUMS: the pad face only, no sequencer face; pad 1 is C3 and the 12 pads run up the octave to B3 (808 from C4); keys Z X C V / A S D F / Q W E R play pads 1 to 12 while its window is in front; drag a sample from the Library onto a pad to load it. Next build, 82ce61b
- BreaKing pad taps on the face record: the note goes into the track (armed, else selected) like the keys; NOTE REPEAT and LOOP pads play straight; the sequencer slider is gone from the plate. Next build, 8cc7e6ae
- BreaKing LOOP mode records: every hit the loop plays goes into the take as a note (pads C3 to B3, the 808 at its pitch), keys that start the loop are not recorded; a clip's note in LOOP mode plays one hit, never a loop. Next build, 031db357
- BreaKing tracks keep their pads: Scale Lock (live, drawn and on a key change), Song Transpose, clip key tags and Chord Assist never move or read BreaKing's notes, so pad 1 records and plays back on C3, pad 2 on C#3 … pad 12 on B3. Next build, 3a08b5a1
- Step Sequencer: the lanes are exactly the kit's sounds, one per sound, after every kit pick; lanes with clips and your own sounds leave too (one with clips as a plain track that keeps them); extra lanes only when you add them. Next build, fd4b960e
- Step Sequencer: a pattern leaves a lane only for each kit sound it plays (none for a part the kit has no sound for); a kit change with a pattern loaded keeps those plus lanes with your steps; ADD LANE lists the kit's other sounds. Next build, 9d147e6e
- Step Sequencer: the 808 lane starts on the project key's root in octave 3 (key of F → F3) on a new sequencer and on every kit pick; move its notes freely in the piano roll after. Next build, fe900da3
- Step Sequencer: M and S keys on every lane (the lane track's own Mute and Solo, same as its header and mixer strip; one undo each). Next build, 5b1eb21a
- Q-Sampler switches to MONO when you pick One Shot and when a sequencer lane loads a sound. Next build, 82ce61b
- DESK listed under CHANNEL STRIP in the 500 RACK (was under Dynamics). Next build, 82ce61b
- **Next build:** PRISM EQ band card keeps one height: Dynamic slides the threshold, range, attack, release, auto threshold, side chain key and trigger out to the right; Spectral slides density, Tilt and Resonance out after it; More (band steps, Invert gain) last (dbface_f7.js `drawBandHUD`, `F.pd`). Untested on iPad.
- **Next build:** plug-in windows with drawn faces resize by width or height alone; every drawn face (and the instrument faces) re-lays out for the window's shape at the same control size (dbface_host.js `size`, SW × SH; `WindowPlate.anyShape`; `FaceCanvas`). PRISM EQ: More widens the band card to the right; 90 dB analyzer range reaches −90. Printed plates keep their shape. Untested on iPad.
- **Next build:** HUD instrument faces: SPECTRA, VECTOR, VOLT, MORPHEIND, HORNLINE and CHAMBER are a slim section bar, their display as large as the face allows and one floating HUD at the display's foot (flat rings, sliders, switches, drop-downs; the rest behind More, which widens the HUD to the right), keyboard below (UI/InstrumentHUD.swift). Q-SAMPLER keeps its panels with flat rings and slimmer panel bars. Untested on iPad.
- PHASE, STRINGLAB, PADWORK, TINES, ROTARY, POCKET, VOXFORM instruments. Open, planned, not built

## Stock effects

- **Next build:** HUD plug-in faces (Resources/PluginFaces/dbface_hud.js): every web face but PRISM EQ and CONSOLE E is its screens plus one floating HUD (ring / slider / number per control from `HUDK`, sections from the face's panels, at most 4 controls, 2 menus and 4 switches and fewer when the screen is narrow, the rest behind More, which widens the same HUD to the right; HUDs slide open and shut; every control behind More works), docked at the foot of the largest screen and kept inside it; slim page / section bar, no title strip, no branding (I/O and OUTPOST's diagram says Song). PRISM EQ band HUD rebuilt in dbface_f7.js (rings, threshold column, drag numbers, red range in the Gain ring, density grabber, More menu). SPACES controls in a SwiftUI HUD over the room scene (UI/SpacesPanel.swift). Tests: tools/pluginfaces/behave.js HUD rules over all 80 faces, prism_hud.js. PRISM EQ's side-chain band (Free trigger) glows in the band's colour and its More list opens to the right. Untested on iPad.
- **Next build:** HUD More only widens: same height, extras slide out from behind the HUD's right edge in its own lanes, over the next screen if needed (dbface_hud.js `hudMoreLay`, UI/InstrumentHUD.swift `moreBody`); More / ✕ / bar tabs touch areas 44 pt at the default window; DOWNSHIFT gear gate and PITCHLINE notes laid out above the HUD (`hudReserve`) (commit: this push)
- **PRISM EQ**: 24 bands, dynamic and spectral, natural and linear phase, EQ match, sketch, ±36 dB grid, sidechain from a key or the device input, every band control automatable. TestFlight, 0dd00ab, 5a85316, 1a4e033, 929f3f9, 675ab1f
- **PITCHLINE** pitch correction: Live under 1 ms, Low Latency and High Quality modes, Modern / Classic, formant, HUMANIZE, FLEX TUNE, VOICE ranges starting on Soprano, LEARN VOICE, note editor with SELECT and TIME tools. TestFlight, 039845c, 9db9a47, 4fdc18c, 9dd4349
- PITCHLINE detection and snapping rebuilt after a measured audit: no octave slips, vibrato stays on its note, chords left alone, corrections on time in every MODE (HIGH QUALITY 25.5 ms), one clean shifter; AMOUNT, HUMANIZE and KEEP VIBRATO heard from 1 % on the MIX curve; tools/pitchline check. Next build, 360b737
- PITCHLINE corrects at every RETUNE SPEED (SPEED sets how fast a note lands, half-way = 50 ms), MIX is one voice (no doubled sound), HUMANIZE from 1 %; NOTES page pitch edits exact to the cent, SPLIT / JOIN keep unedited notes, tools/notespage check of every knob and toolbar action. Next build, 9ee1894
- PITCHLINE FLEX TUNE never stops the correction (the note lands, only wide moves are left), HUMANIZE keeps held notes on pitch and lets their wobble breathe, KEEP VIBRATO keeps the vibrato on a landed note; tools/pitchline measures all three. Next build, 09819c4
- PITCHLINE live and notes on one screen: LIVE · NOTES on the glass, LIVE while the track records, NOTES once it has a recording, the corrected pitch drawn over the notes at the playhead, note tools on the glass, NOTES page and bar key removed for PITCHLINE (TUNE keeps its page); screen draws in step with the display, rests in silence, never redraws the face. Next build, 7b54473
- PITCHLINE / TUNE NOTES page: notes picked one by one (tap, Shift-tap, box, ← →, ⌘A) and moved up / down (drag, ↑ ↓, Shift octave, Option 10 cents); the picked notes' controls in a floating HUD under them (Pitch to the cent, Drift, Vibrato, Level, More: Formant, Length, Time; ▼ ▲, To note, Straight, No vibrato, Join, Split at playhead, Reset); knob row under the notes removed; tools/notespage checks the rings, steps and HUD placement. Next build, untested on iPad
- One key for the song: PITCHLINE, TUNE and KEYMAP take the project's key and scale when added or opened and follow every key change (toolbar, Play Surface, undo); FOLLOW PROJECT KEY on by default, picking a key on the plug-in turns it off for that plug-in, back on takes the project's key; channel strip tile shows the key; tools/projectkey check. Next build, 711b437 + iPad compile fix
- **DEFUSE** resonance suppressor: finds harsh rings anywhere from 50 Hz to 20 kHz against the surrounding spectrum and cuts only them, live; DEPTH, SHARPNESS, SELECTIVITY, ATTACK, RELEASE, FOCUS LOW / HIGH with LOW / HIGH WEIGHT, CHANNELS (STEREO, L / R, MID / SIDE, MID ONLY, SIDE ONLY), DELTA, MIX; screen of what is taken out; 9 presets; 21 ms delay, compensated; tools/defuse check. Next build, 81cd1fa
- **Vintage EQ family**: VINTAGE TUBE EQ (passive tube program EQ + midrange unit, boost-and-cut lows, tube and transformer colour, optional mains hum), VINTAGE GRAPHIC EQ (ten octave bands, ±12 dB, proportional Q, op-amp and transformer colour, VU meters, overload lamp), VINTAGE CONSOLE EQ (stepped class-A preamp line / mic, 12 kHz shelf, inductor mid and low bands, 18 dB/oct high-pass, transformers, fader); hardware faces with turning parts and VU ballistics; replaces the placeholder EQs of the same names; tools/vintageeq check (52 measurements, CPU under 0.5 % each). Next build, 65c6b4a
- Vintage EQs follow their circuits: tube program section solved as its passive network (LF within 0.84 dB of measured hardware curves, boost + cut together on the same parts), graphic EQ bands summed in one amplifier at 2x rate (proportional Q, ±4 dB at half travel, 23-sample delay compensated), console 12 kHz shelf exact and −3 dB at 40 kHz top. Next build
- Vintage EQ faces rebuilt: one touch layer per face (every control works; switches no longer swallow the panel's touches), Console E drag (450 pt sweep at any window size, Shift fine), graphic sliders dragged up / down in their slots, plate-shaped windows at a large default size, ghost-free plates, art needles, dark lamps when off, midrange MAINS on its own; tools/vintageeq drives every control and sweeps every value through the audio. Next build
- CONSOLE E stock plug-in (Library › INTERNAL › Audio FX › CHANNEL STRIP, `danger.consoleechannel`): the mixer strip's DSP behind a new hardware face from the supplied plate and sheets (full-size sprites, plate-shaped window, dark lamps when off, live scales); adds MIC input (FLIP), compressor ATTACK / COMPRESS make-up / AUTO release / LINK, gate ATTACK, CMP IN · GATE · EXP IN / GATE IN, GR / OVLD / OVERLOAD lamps, 12-LED meter with HOLD and IN / OUT, fader, OUTPUT; tools/consoleeface drives every control through the face. Next build
- CONSOLE E window cut to the faceplate's panel edges (no border inside the window); meter OUT / IN switch reads the output or the incoming signal (after input stage and pad), checked through the face. Next build
- STEREO SPREAD stereo field on its screen: half-circle field (mono up, speakers at 45°, out-of-phase floor) with per-frame sample rays and fading trails, L / R / MID / SIDE bars with peak marks and held peaks, correlation bar; own CALayers and display link (screen rate with sound, 15 Hz at rest), output copy only while the window is open (0.003 % CPU); tools/stereofield. Next build
- **OPTO, FET, VCA, RED COMP, BUS COMP** vintage compressors (Dynamics), each on its own animated hardware face (printed-scale knobs, lit buttons, VU / gain-reduction needles with real meter ballistics): OPTO optical leveler (two-stage program-dependent release, COMPRESS / LIMIT, EMPHASIS, GAIN after the cell with unity at 50), FET limiter (20–800 µs attack, 50 ms–1.1 s release, ratio buttons with combinations and all-buttons mode), VCA true-RMS hard-knee compressor (1:1 … ∞:1, 125 dB/s release, threshold lamps, PULL/SC external side chain), RED COMP compressor / limiter printed and working as the hardware (COMPRESSOR in, ratio 1.5 / 2 / 3 / 5 / 7 / 10, threshold −24 … +12 dBu, 300 µs–90 ms attack, 0.1–4 s release + auto, make-up 0 … +20, limiter −24 … +12 dBu with LIMIT lamp, VU at +4 / +14 dBu; INPUT and DRY/WET as extras), BUS COMP console bus compressor (stepped attack / release + AUTO, SC filter, mix, auto fade); 29 presets; 0.2–0.4 % CPU each; tools/vintagecomp measures every unit against published hardware figures. Next build
- Vintage hardware faces (the three VINTAGE EQs and OPTO, FET, VCA, RED COMP, BUS COMP) re-rendered from the hardware models: clean see-through plates (no knob ghosts, no frame line), one turning picture per knob centred on its shaft with a fixed contact shadow (UI/VintagePartArt.swift), no light fringe or faint box round any part; controls, parameters and DSP unchanged; tools/vintagecomp and tools/vintageeq check every part picture is clear at its edge. Next build
- Vintage hardware faces in true colour: plates, knobs (OPTO's solid moulded GAIN / PEAK REDUCTION knobs), buttons, levers, lamp lenses (each state with its own shadow), lamp light rendered from the revised hardware models with a plain display curve; meter cards drawn from each needle's own calibration (red zones, minor ticks, lit / dark), compressor needles on a pivot below the window, needle shadow, a glass layer over needle and card; tools/vintagecomp and tools/vintageeq check every model picture is clear at its edge. Next build
- Vintage light-up buttons glow when on (FET RATIO / METER, VCA POWER / METER, CONSOLE EQ EQ / PHASE, RED COMP meter lamp in both positions): lit states rendered with the lamps at full strength plus a `<name>_glow` screen layer placed by UI/VintagePartArt.swift. Next build
- **Faceplate windows** (WindowPlate, Model/PluginWindowLayout.swift): a plug-in whose face is a hardware plate opens at the plate's own size and shape, plate edge = window edge, and keeps the shape through every resize and nudge (compressors: FET 900, OPTO 879, VCA 772, RED COMP 768, BUS COMP 265 pt wide). Next build
- **Vintage compressor controls rebuilt**: still knob bodies with turning pointers cut from the supplied art (FET, VCA, BUS COMP), OPTO selector on its art pivot, Console E drag measured on screen (KnobTurn screenTravel, 450 pt per sweep), true unlit button/lamp art, needles as shapes traced from the supplied needle; tools/vintagecomp checks every control against a parameter and every image. Next build
- **Vintage compressors: every control live**: tools/vintagecomp sweeps every control across its travel and every pair at both ends (no dead values, none silencing another beyond in / out switches); FET METER OFF meter-only, ATTACK OFF detent, VCA PULL/SC unpatched = own input, RED AUTO RELEASE scaled by RELEASE. Next build
- **TIMEBOMB** time and volume patterns on the song's grid: TIME line (lower it to replay what just played; slopes for half speed, double speed and reverse; curves for tape stops and scratches; stairs and holds for repeats and rolls) and VOLUME line (gates, pumps, tremolo) with LINE / CURVE / S-CURVE / STAIRS / HOLD segments, SNAP 1/2 to 1/32 and triplets, LENGTH 1 beat to 2 bars, 12 SLOTS switched live or by automation, 36 + 36 factory patterns, ATTACK / RELEASE / TENSION, TIME MIX, VOLUME MIX, SMOOTH (click-free jumps), SCRATCH jog; no delay; 0.2 % CPU; 10 presets; tools/timebomb check. Next build, 7dad5d3
- **LUFS METER** loudness meter on its own (METERING): MOMENTARY, SHORT-TERM, INTEGRATED (LUFS), RANGE (LU), TRUE PEAK per side (dBTP), highest momentary / short-term, 60 s history, TARGET −14 / −16 / −18 / −23 / −24, PEAK LIMIT −1 / −2, PAUSE, AUTO RESET, RESET; sound untouched; 0.4 % CPU; 4 presets. Next build, 1bc226f
- **FLANGER** swept comb flanger (MODULATION): RATE / SYNC NOTE, SINE / TRIANGLE, DELAY 0.1–10 ms, DEPTH (±3 octaves), FEEDBACK ±95 %, INVERT, STEREO PHASE, HIGH CUT, MIX, OUTPUT; live comb screen; 8 presets; 0.5 % CPU; Engine/Kit/ModFXDSP.swift, UI/EffectFacesModFX.swift, tools/modfx. Next build
- **PHASER** all-pass phaser (MODULATION): 2–12 STAGES, RATE / SYNC NOTE, SINE / TRIANGLE, CENTRE, DEPTH (±3 octaves), FEEDBACK ±90 %, STEREO PHASE, MIX, OUTPUT; live notch screen; 8 presets; 0.5 % CPU at 12 stages; tools/modfx. Next build
- **ENSEMBLE** multi-voice chorus (MODULATION): 2–6 VOICES, RATE, DEPTH, SHIMMER RATE, SHIMMER, SPREAD, CLEAN / BBD, TONE, MIX, OUTPUT; voices-in-the-field screen; 7 presets; 1.6 % CPU at six voices; tools/modfx. Next build
- **SCANNER** organ scanner vibrato and chorus (MODULATION): V1–V3, C1–C3, RATE, STEREO PHASE, CHORUS MIX, TONE, OUTPUT; nine-tap screen; 0.2 % CPU; 6 presets. Next build, 1bc226f
- **BUNKER** sub-octave generator (PITCH): OCTAVE −1 / −2, FOCUS, SENSITIVITY, GLIDE, SHAPE, SUB, DRY; screen names the bass and sub notes; 0.2 % CPU; 5 presets. Next build, 1bc226f
- **BLAST RADIUS** multiband stereo imager (IMAGING): 3 crossovers (draggable), WIDTH 0–200 %, GAIN, SOLO per band, OUTPUT; per-band correlation and fan; 0.35 % CPU; 5 presets. Next build, 1bc226f
- **SHRAPNEL** spectral gate (FILTER): CENTER, BANDWIDTH, THRESHOLD, SUPER, SUB, OUTSIDE, SMOOTH, SWEEP RATE / DEPTH, MIX; draggable threshold and band; 21 ms delay, compensated; 0.8 % CPU; 5 presets. Next build, 1bc226f
- **DETONATOR** step effects (MODULATION): FILTER, DRIVE, PAN, GATE lanes of 16 drawable steps with ON, LENGTH, RATE (1/4–1/32, triplets), GLIDE; FILTER TYPE, RESONANCE, DEPTH, DRIVE MAX, MIX, OUTPUT; follows the song; 0.5 % CPU; 6 presets. Next build, 1bc226f
- **WIRETAP** vocoder (FILTER): CARRIER SYNTH (follows the voice's pitch, SAW / SQUARE, TRANSPOSE ±24) / SIDECHAIN (menu on the face: tracks, auxes, device inputs) / NOISE; BANDS 5–20, LOW, HIGH, Q, FORMANT ±12, ATTACK, RELEASE, UNVOICED, SPREAD, MIX, OUTPUT; band meters and pitch heard; 0.83 % CPU; 6 presets. Next build, 8c4785d
- **SWINGSHIFT** swing for audio (PITCH): GRID 1/8 / 1/16, SWING 50–80 %, MODE STRETCH (phase-aligned grains, pitch kept) / TAPE (pitch bends), GRAIN, MIX; pair diagram, drag to set SWING; no latency; 0.22 % CPU; 6 presets. Next build, 8c4785d
- **Stock effect sidechain**: kit Audio FX take a sidechain key (`KitSidechainDSP`), set from the face's menu (slot's sidechain source). Next build, 8c4785d
- **CONVEROOM IR LOAD**: the printed IR LOAD key opens Files; the impulse picked (copied to Documents/Impulses, named on the slot) plays through zero-latency convolution after PRE DELAY, before LOW / HIGH CUT, STEREO, OUTPUT; up to 6 s, unit energy; LCD shows its name, lamp lit; ‹ › back to the rooms (one undo). Next build, 17a7687
- **OUTPOST** hardware insert (UTILITY): SEND OUT 3-4…15-16 and RETURN IN 1-2…15-16 through the interface, SEND / RETURN LEVEL, INVERT, LATENCY (samples, compensated, dry delayed to match), MIX; PING measures the round trip and sets LATENCY; offline renders play the delayed dry; opens the interface's outputs and the input; 0.1 % CPU. Next build, 17a7687
- **DOWNSHIFT** half-time: GEAR 1.5×, 2×, 4×, no loop-length cap, LOOP ALL as the default. TestFlight, f644d3e, f9fc4ee, 5d5d574
- **RED CLIP** clipper (4× oversampling on bounce) and **CONSOLE E** channel strip as stock plug-ins. TestFlight, 57894ad, 0feba02
- **TRUEPHASE EQ**, **MIRROR EQ**, **QUADPRESS**, **HALO**, **TAPGRID**, **OFFSET**, **MANGLE**, **FINISHER**, each with its own face. TestFlight, 55a14a5, 66ff8c0, 0ec3dd4
- Stock plug-ins sorted by type, then category, in every list and in Audio FX search. TestFlight, d74744e, b07a518
- Near-zero latency on stock plug-ins; plug-in delay compensation. TestFlight, 99694bd, 5a85316
- Plug-in delay compensation counts instrument latency (AUv3 and built-in, `ChannelEntry.latency`), follows an AUv3's latency while it runs (KVO on `latency`, re-read at every play, `AUv3Unit.refreshLatency`), and delays sidechain keys to meet their slot (`DelayCompensation.keyDelay`, `SidechainKeyLine`); Source Only freeze / bounces skip the instrument's latency. Tests: R DELAY COMPENSATION (tools/prism). Next build
- Every plug-in under 2 % of one core; silent plug-ins sleep; tube amps under half their old CPU. TestFlight, ea7d6d0, d4e1966
- Factory presets for PRISM, DOWNSHIFT, Q-Sampler and every kit plug-in (159). TestFlight, 675ab1f
- Commit Through This Effect (freeze up to a chosen effect). TestFlight, 675ab1f
- Knobs that did too little now sweep a clearly audible range; a check fails on weak knobs. TestFlight, aced2e1
- Every 500-series, stock plug-in, MS26, Red Clip, Console E, Q-Sampler and KARATE SAMPLER knob and every mixer fader, pan and send heard within a few ms (1.5 ms glide), reads its real value with a unit, no dead zones (Console E BROWN to ±18 dB, even Red Clip BROIL, Q-Sampler VELOCITY straight and LOOP X-FADE to the longest crossfade); per-knob report docs/KNOB_TAPER.md. Next build
- DANGER FLUX eight-pedal multi-effect. Removed, d16e53c (old songs open with that slot empty)

## 500 RACK and its modules

- Efx Rack docked in the Plug-ins window, Audio FX only, 8 modules, faces bigger and one size, flush side by side, hold to reorder. TestFlight, 2891c1f, 42b2957, 16f6623, 3376e9b
- Rack synced with the 500 RACK app: 52 new modules, faces matching the app. TestFlight, 3eea1f8
- Only plug-ins with a 500-series face are 500-series plug-ins; modules only go in the Efx Rack. TestFlight, 07d2368
- Adding a module never slides the other units: tapped bay, else first empty bay (Red Clip last empty bay). Next build, a75535c
- Module menu on every unit's name: Search All Modules…, DANGER AUDIO and category folders; swaps in the same bay keeping IN and Dry / Wet, one undo. Next build, a75535c
- About 100 audio modules: channel strips, compressors (BLACK 76, GLOW, GLUE, FAST, PRESS), EQs, reverbs, delays, amps, filters, modulation, TUNE, TUNER, SCOPE. On main
- Every control works like its hardware; real lamps and key, knob and switch motion. TestFlight, 54f04e0, 814129a
- Knobs click-drag up / down (left / right with a mouse too), value tags below the printed names. TestFlight, dc82732, 0c383db
- GLOW (WHITE 2A): COMP / LIMIT lever like a classic optical leveller, two-stage release up to 15 s, deep red printing. TestFlight, 033cff7, 02f1a6c, 4dc80f0
- TUNE edits recordings note by note, with a low-latency live path. TestFlight, bf704dc, b07a518
- SCOPE reaches LISSAJOUS. TestFlight, 9d81855
- Rack units: soft bars, IN / A switches and Dry/Wet. TestFlight, d2dfadb
- 42 hardware-modelling modules measured and brought inside their circuit class (docs/EMULATION_AUDIT.md). TestFlight, 3a370cf, ce4f277
- 498 factory presets on 81 modules, 58 rack chains under CHAIN PRESET. TestFlight, 2a0286e
- MODERN TUBE LEAD. Removed, c98adf0 (old songs get BRITISH TUBE LEAD)
- CONSOLE E as a 500 RACK module and plug-in (its panel, plug-in window and Library presets); Console E stays on every mixer channel strip. Removed, Next build, 7d0f63f (old songs open with that bay empty)
- Same mix curve and knob depths in the 500 RACK app. Open

## MIDI FX

- **ARPEGGIATOR**, the first stock MIDI FX, with its own cyan face and PATTERN strip. TestFlight, e3df394
- Built-in MIDI FX: **CHORD**, **CONTROL** (LFO to CC), **REPEAT**, **GROOVE**, **KEYMAP**, **VELOCITY**, **REMAP**. TestFlight (REMAP 4c548ea)
- Every MIDI FX is a stock plug-in with its own Spatial face in its own window (own accent, LIVE screen of notes / velocities / controllers in and out, keyboard, previews from the engine); none is in the 500 RACK. Next build, 84158c9
- 500-series MIDI FX faceplates and the 500-series ARP (old songs open it as the ARPEGGIATOR with its settings). Removed, Next build, 84158c9
- ARP and ARPEGGIATOR follow the transport: Stop silences them, keys played while stopped pass as plain notes, held keys return on Play, LATCH holds only played keys. TestFlight, 9a31ffa, f91d161
- MIDI FX browser split into STOCK and 500 SERIES (now STOCK only); Show Details and Show Presets on MIDI FX. TestFlight, e3df394, 675ab1f
- Copy and paste MIDI FX, Audio FX and sends onto another track. TestFlight, f7ba8e4
- Script MIDI FX. Not possible on iPad (no script engine)

## Library and browser

- Drag and drop by zone: sounds on headers ask Sample to Keyboard, Add, or Create new track with; each header is its own lit drop cell. TestFlight, 4575227, 26fb2f6
- MIDI files dropped on the Library are kept in Library › MIDI Files (import, search, favorites, drag onto the tracks). Next build, 083e374
- 8,000 factory chord loops in Library › MIDI Files › Factory Patterns: 80 genre folders A to Z, 100 loops each, rows straight inside the genre; 4 or 8 bars in 4/4, major / minor / dorian, key, scale degrees and tempo on each row; search by genre, key, tempo or chord; drag onto the tracks; Play key. Next build
- ~~1,700 factory MIDI patterns in 15 genres (chords, melodies, basslines, full loops)~~ Removed 2026-12-19: replaced by the 8,000 chord loops.
- Library › MIDI Files Play key: loops a factory pattern or your own MIDI file on the selected MIDI track's instrument at the project tempo, in time with the bars while the song plays, sample-accurate, never recorded; follows the track you pick, stops on leaving the page; search / Favorites results play on tap; MIDI rows no longer cut off (name, chords, key · tempo · length on their own lines). Next build
- ~~LOCKSMITH chord generator window~~ Removed 2026-11-30 (bd99cb9): window, Shift-G, toolbar key, model and checks gone; clips it placed stay ordinary MIDI regions.
- Search the whole Library from any page. TestFlight, ebc96a6
- Import Audio Patches, Loops and Samples from Files; save Plug-in Presets; favorite anything. TestFlight, c3b7b1a
- Every plug-in's presets in the Library, AUv3 factory and saved presets included. TestFlight, b3398cc
- 500-series presets under Library › Plug-in Presets and on each slot. TestFlight, 2a0286e
- Tempo and key read from sound names; BPM and key shown on rows after analysis. TestFlight, 192db8e; Next build, d175d06
- Sample preview, with the preview crash fixed. TestFlight, 011408a
- Quick Track (B): cards for every plug-in, tap the header to open, hold and drag to reorder, Replace on every card (swaps in place, one undo), knobs and pickers on every card. TestFlight, 03f7342, 1fd8154, 1e8c14b, 675ab1f
- Library folders open in place, accordion style: tap a folder to drop its contents down under it, tap again to close; nested folders, several open at once, remembered across launches (Sample Folders, Loops, Samples, Plug-in Presets, Audio Patches, plug-in and AUv3 folders). Next build, c5f5b0a
- AUv3 lists as developer folders in the Library and Browser too. Open
- Library organised with nothing listed twice: INTERNAL (Danger Audio) and EXTERNAL (AUv3s on this iPad) at the top, each holding Instruments, MIDI FX and Audio FX in that order; then Instrument Patches, Audio Patches, Track Stack Patches, Plug-in Presets, Samples, Sample Folders, Loops, MIDI Files, Favorites. The separate Instruments, Audio Effects and MIDI Effects pages are gone; MS26 presets live in Plug-in Presets › MS26 with a folder per bank. Next build, 2fbc2a2

## Themes and UI

- Precision Dark is the default theme for new installs (picked themes stay picked; saved Spatial-family IDs open in Spatial). Next build
- Spatial backdrop back to a dark navy to light blue gradient (one static layer; lifted for Grey and White). Next build
- Spatial: one shared frosted background behind the Tracks area, its toolbar, the Library and the Fader window (the backdrop under one veil; the work areas and gutters draw nothing of their own), so they read as one surface. Next build
- Spatial seamless thin frost: Library / Inspector card, Fader window, toolbar, header strip, ruler, track list area and gutters all the same see-through frost (only rims mark the cards); glass search field; Library rows and track headers as glass plates. Next build
- Spatial more see-through: Library / Inspector card and Fader window are light glass panes on the shared background; keys and plates clearer (60 % on the dark palettes). Readability self-test on the side cards near the backdrop's brightest corner. Next build
- Spatial Library: open folders' lists, Sample Folders, Plug-in Presets, MIDI Files and the page list see-through on the card's glass (no black block), accordion folders with frosted glass headers, the sample player a frosted strip. Next build
- Spatial track headers as light glass panes (frost, sheen, light rim) on the shared background; the header column draws no panel of its own. Next build
- Glass keys for SELECT, ADD FOLDER, READ AGAIN, the sample player's play key, the toolbar section keys (Navigate, View, Snap, Scale, Tools) and the keys on the export, template, versions, render and immersive cards. Next build
- Two looks: Spatial (Dark, Grey, White), the default, and Precision Dark; Classic removed, a saved Classic choice opens in Spatial. TestFlight, c656503, d832e3d, 23e3baf; Classic removed Next build, 309b36e
- Spatial windows clearly see-through (plug-in windows, Efx Rack, Step Sequencer, Strum & Expression at 72 %, plug-in faces with nothing behind them). Next build, 728ab40
- Spatial theme replaces the soft (neumorphic) look: frosted see-through panels, keys and bars floating over a softly lit backdrop, wide soft shadows, thin light rims, lit keys that lift and glow, knobs with glowing value arcs, frosted floating windows; stock plug-in faces follow it, 500-series faces unchanged; painted glass (no live blur). Saved Alternate opens as Spatial. Next build, a751f19
- Spatial is the default theme for new installs (a picked theme stays picked). Next build, 86796d0, a751f19
- Control bar in the console layout with a backlit LCD (seven-segment position, song time and ‹ tempo ›, dot-matrix metre and key, glass, pixel grid and sheen), smaller keys; never scrolls: what does not fit goes into •••, Settings always at the right edge. Next build, 86796d0
- Open and close animations about a fifth quicker. Next build, 86796d0
- Everything opens twice as fast: Library, side panels, Editor, Mixer, Quick Track, Play Surfaces, pages 0.12 s (was 0.24), pop-up windows 0.11 s (was 0.22), menus 0.10 s; Mixer builds off-screen strips from 0.2 s; Library re-opens without redrawing, chains no longer read on the main thread. Next build, 7976d05
- Open pop-up windows cost next to nothing: shadow drawn once on its own GPU layer, built-in faces not rebuilt by song edits elsewhere, no automation polling unless a lane exists. Next build, 278265d
- Closes run at three quarters of the open time; panels and windows opened or closed from the keyboard slide about a third faster (never under 0.1 s). Next build, a527c19
- Library / Inspector panel and Fader window as rounded glass cards with a rim and backdrop gutter; Library and Inspector swap by sliding out left, then in from the left; clearer Spatial glass on panels, pages, windows, Settings, track headers, Quick Track, Play Surfaces and the Fader window. Next build, 6afecba
- Colour palettes: Studio Black, Graphite, Midnight Blue and Red. TestFlight, 018f4d1, 3a57127
- Rounded clips; old hardware look removed; no overlays or cover-ups. TestFlight, b6b12cb, 35880d9
- New stock plug-ins get a spatial face with their own accent. Next build, a751f19
- 44 pt touch on track header keys (M S I R Freeze, gap round R); drawn Freeze snowflake; dark letter on lit amber keys; long project, track and instrument names take two lines. Next build, b6157ed
- Spatial glass readability self-test (text on panes and keys over pure white and black behind a window). Next build, b6157ed
- Projects page (Spatial and Precision Dark): tapes list with search, sort, New Tape, Import, swipe to delete; the picked project's facts with OPEN PROJECT, DUB and Rename. TestFlight, 7c08a9e, 69aa7c2, bd0348e, cb38c62; deck taken out, Next build, 72ed997
- Projects page follows the colour palette and tone (Studio Black Dark keeps the mockup colours; layout, reels and green PLAY unchanged). Next build, 3fe7bff
- (Replaced by the New Tape pop-up) New Tape: the new tape's card opens with a blank title in typing mode and "Name your new tape" above it; Return names it, leaving keeps the typed name, blank keeps Untitled N, a taken name shows the reason and stays open; the deck title follows the typing; long-press New Tape for Empty Tape or any template. Next build, 1164f1b
- New Tape pop-up: Project Name (blank, typing, refused names shown), Start From (Empty / templates, default picked, fills tempo / key / metre), Tempo (typed or − +, 20–400), Key + 18 scales, Time Signature 2/4–7/4 or 1–16 beats over a quarter, Add Audio / MIDI Track rows with an instrument per MIDI track, CREATE PROJECT (saved, on the deck, nothing to undo). Next build, ee66cef1
- Open: /8 time signatures (the ruler, grid and metronome count quarter-note beats). Open
- Window buttons and edit-bar icons as small bare glyphs; bottom window bar flush on the edge. TestFlight, c5e29f9, 64a798a, a1b0c08
- Get Started: one-time guided tour of the screen, workflows and every stock plug-in. TestFlight, be1eb95
- Get Started brought up to date: Arranging and Automation and Modulation chapters, steps for everything added since, stale steps rewritten (window keys, themes, tools, 500 RACK insert, Projects page, Insta-Master). Next build
- New app icon. TestFlight, 86999be
- No other companies' names anywhere in the app. TestFlight, fc0501c
- Glass theme. Removed, 7ba9fea (saved Glass opens as Spatial)
- Glass theme (glassmorphism, vivid backdrop with real blur). Removed, next build (a saved Glass choice opens in Spatial)
- Soft (neumorphic) Alternate theme. Removed, a751f19 (replaced by Spatial; Classic keeps its soft keys)
- Red as its own theme card or a palette. Open
- Shell keys sink when touched and lift when let go (Spatial and Precision Dark; Classic and plug-in faces keep their own press). Next build, 39ff5bc
- Reduce Transparency or Increase Contrast draws Spatial solid; Increase Contrast adds a clear edge. Next build, 39ff5bc
- Spatial glass on the docked windows' bars (32 pt tall, bigger ✕; `DockBarFill`, `DockDragBar.keyHeight` in UI/RootView.swift, `Session.dockBarHeight`), the Play Surfaces rows and keys, and Create New Track's MIDI / Audio / Sequencer cards and rows (`NewTrackCarouselStyle`). Next build
- Smallest shell text 9 pt, six text sizes for the shell (9, 11, 13, 15, 17, 22 pt). Next build, 39ff5bc
- Nothing moves at rest: FM, AM and LFO screens move with the sound; lamps breathe on the system's animation layer. Next build, 39ff5bc
- Editor playheads, master arc VU needles and Classic VU needles drawn on animation layers; true-peak window redraws only when it changes. Next build, 39ff5bc
- Quick Track's plug-in moves, tabs and Edit use the app's open and close moves. Next build, 39ff5bc
- Landscape only on the iPad's screen (both landscape positions; Stage Manager and external displays unchanged). Next build, 39ff5bc

## Settings and self-tests

- Settings window (wrench): App Settings and Project Settings. TestFlight, d2cf384
- Every setting, plug-in state and AUv3 state comes back with its song, recovered songs included. TestFlight, 5b9038c, 3aac108
- This Build page: build number and changelog in the app and in TestFlight. TestFlight, 61b91f7
- AI Models page: background stems switch (off by default). Next build, d175d06
- Smart Tempo on by default (Project › Flex). Next build, d175d06
- Settings › App Settings › Audio › Input Gain reads and works in dB, −30 to +30 dB (0.0 dB is the input as it arrives), in 0.1 dB steps; tap the value to return to 0.0 dB; same on every input, applied before monitoring and recording, glides without clicks while moved. Next build, f53dda3
- Song Transpose under Tuning. TestFlight, 675ab1f
- SELF-TEST in Settings: plug-in controls, project recall, presets, sequencer, removed plug-ins and more. TestFlight, d702b82
- Stress Test: 1,000 tracks with frozen tracks. TestFlight, 2c826ad
- DSP meter reads true; DSP by Track; the multi-core engine engages only when needed. TestFlight, bc77be9
- Smoothness counter reads the real refresh rate and names the slowest window. Next build, f2854c8
- Freeze watchdog: Last Freeze in Smoothness, frames over 50 ms counted, R MIXER STALL self-test. Next build, 22af885
- Lag Finder card in Smoothness: main-thread time per part, redraws per view, CPU per thread kind, heat, verdict, Meters and Playhead hold keys; LCD readouts at 30 a second while playing. Next build, 43c36022
- Instruments render every block while playing (rest only when stopped); render-ahead only when the mix needs the other cores; Low Latency Mode off by default. Next build, 5f49eb80
- About 90 regression checks in tools/ run before every push, including the names check and the weak-knob check. On main

## Export and build

- Export Mix: WAV first (16, 24 or 32-bit float, sample rate, dither), MP3 from DAWBREAKER's own encoder. TestFlight, 3611305
- Export Clip from the audio clip menu. Next build, efead8c
- ADM export for immersive mixes. TestFlight, 3c8b87f
- TestFlight builds: build number = highest + 1, changelog as What to Test, crash reports that name the code. TestFlight, bc64843, 943dc69
- Version follows the build number: build N is version 0.N.0 (TestFlight and Settings › General › This Build). Next build
- Mix renders on every CPU core; far less memory for big sessions; 100+ tracks at low CPU. TestFlight, d9a65c5, 638e856, 3200745
- Lighter mixer redraws (0.59 % of a core for 228 strips, was 1.3–1.5 %), delay lines and reverb tanks, and Q-Sampler voices; every effect and Q-Sampler patch tested sample-identical. Next build, 88951b4
- Plug-in faces draw less: rotary horn rests while stopped, blink lamps redraw only on their edges, REEL face at 60 frames a second. Next build, 9c93de9
- Repository hardening: no secrets in history, signing files and compiled Python ignored, website actions pinned to exact commits, stem model checkpoint checked by SHA-256 before it is opened. On main, bf13ec21
- Website and privacy policy page (site/) taken out of the app's repository. Removed
- TestFlight build runs only when started by hand; a push to main never uploads. Next build, 65171ba1
- Network tempo link between apps. Not possible (licence)

## Removed

- Projects page tape deck: the song rendered to a cached WAV tape, PLAY / STOP / REWIND / RECORD / LOOP, the animated reels, counter and L / R VU needles, the J37 tape row (knobs, keys, per-song settings, J37 dubs), Space / Return on the page. The page only opens, makes, renames, dubs and deletes projects. Next build, 72ed997
- Q-Sampler's amber flash over the played region on every note (the playhead line shows each note instead). Removed, 06d7fa1
- DANGER FLUX eight-pedal multi-effect; old songs open with that slot empty. d16e53c
- Built-in drum instrument (pad face, bus FX, presets, AUv3 listing), e1b1ea1; brought back as BreaKing with the pad face only (see Stock instruments).
- SUBLINE, GRAND, PULSE, KITROOM and VAULT stock instruments; old songs open with that slot empty. Next build, 82ce61b
- CONSOLE E in the 500 RACK (module, plug-in window, Library presets); the channel strip's Console E stays. Old songs open with that bay empty. Next build, 7d0f63f
- Three-finger swipe. ff1a219
- Old Trap, Alt, Dark and ATL Trap patterns. ff036ba
- MODERN TUBE LEAD 500 module. c98adf0
- Glass theme. 7ba9fea
- Classic theme and all its views (console mixer, classic bars, headers, Library, Projects deck, VU meters); Spatial is the default and a saved Classic choice opens in Spatial. Next build, 309b36e
- Soft (neumorphic) Alternate theme, replaced by Spatial. a751f19
- Marquee tool in the tool pie. 81a5f37
- Text (Aa) tool, replaced by Rename. 9b69f05
- SOLO / TAP TO CLEAR top-bar key. 6f8a0c5
- Command-S saving (it opens Strum & Expression in the piano roll). e60ea01
- Floating Efx Rack window, replaced by the docked rack. 2891c1f
- Bottom bar under the workspace, replaced by the floating window keys. Next build, d0aaf018
- Clip Aurora (lights over clips that hid their notes); tried and taken out with its setting. Next build, c901edac
- Fixed tiling or pinned windows: tried and rejected.

## Open decisions

- ROLL in the Step Sequencer: export one lane (current) or all on-lanes.
- Kit names: unbranded (current) or carry the drum app's name.
- AUv3 developer folders in the Library and Browser.
- Same mix curve, knob depths and red WHITE 2A face in the 500 RACK app.
- More bite on FORMANT SHIFT.
- Red as its own theme card or a palette.
- First feature for an in-house AI model.
- Window docking.
- International and Pop sound packs.
- Keep the Trapsoul, Drill, Memphis and Phonk patterns.
- Keep the current swing style name.
- Boom Bap kits under Modern or Vintage.
- Cut and Copy following the key focus like Delete.
- New notes at exactly 127 or a natural 121 to 127.
- The seven planned instruments: PHASE, STRINGLAB, PADWORK, TINES, ROTARY, POCKET, VOXFORM.

## Mixer cleanup — 26 November 2026

- Removed the built-in Console E UI, fold and power buttons, gain-reduction views, and per-channel processor allocation and render path. Console E remains available as an optional stock Audio FX insert. Older mixer Console E values are retained but no longer processed; legacy DESK, input trim, slots, meters, sends, faders and routing remain unchanged. Earlier Console E mixer features listed above are superseded.

## Editor cursor rendering — 26 November 2026

- The Command readout resolved the correct secondary shape but showed no native style acknowledgments. A single reusable CAShapeLayer now draws the resolved editor glyph on hover and immediately on modifier transitions. A native pointer interaction on the hit view requests hiding of the system pointer while the glyph is present. No timer, display link, touch overlay or audio work. Device verification pending.

## Tempo, floating navigation and vocal patches — 26 November 2026

- The large Tap to Tempo LCD is the numeric BPM entry (digits and one decimal separator, Return/SET to commit); redundant lower field removed. Horizontal tempo slider has a circular thumb.
- Floating navigation icons are hidden by default, reveal individually during their existing shortcuts (Y/I/V/E/B/X/P) or as a group while the pointer hovers near them. Small touch reveal handles keep the controls reachable without a mouse. Existing Quick Track/Play Surfaces clearance and Projects-page exclusion are retained.
- Window keys: lower edge just above the home indicator (counted from the screen edge); a key shown by its letter fades 0.5 s after the letter comes up (was 1.5 s), hide fade 0.05 s, touch reveal 0.6 s; the left keys slide right of the open Library / Inspector / Fader window in the panels' motion, without resizing the row. Next build (untested on iPad)
- 75 additional stock-only Audio Patches: 30 lead vocal chains, 20 ad-lib/backing chains and 25 creative chains. Existing vocal patches retained. New Track menu uses Audio Patch catalog rather than legacy rack chains. Presets are engineering starting points, not verified on recorded vocals.

- 18 signature vocal styles (VOCALS · SIGNATURE audio patches): current hip-hop, R&B and pop lead sounds named by sound, each a vintage EQ (TUBE / CONSOLE / GRAPHIC), vintage compressors in series (FET, OPTO, VCA, RED COMP), de-esser, and the style's saturation, FLANGER / PHASER / ENSEMBLE, tape or stereo delay and HALO; PITCHLINE first where tuned. Catalog/FactoryChains.swift signatureStyles, R AUDIO TRACK lines. Next build
- Vocal expansion rebalance: exactly 100 additional stock-only patches (20 hip-hop leads, 20 rap/trap leads, 20 R&B leads, 15 ad-lib/double/backing and 25 creative). The original 20 vocal patches and separate voice-over remain. Five overlapping supporting presets were retired without reusing their IDs.

- Piano roll selection labels: selected single notes show key-aware pitch names; simultaneous chord selections show chord symbol on the highest note and Roman numeral (project key, including chromatic alterations) on the middle note. Separate progression events are labeled separately. Existing canvas and cached chord recognition, no DSP. Stamp chord menu now assigns the secondary instead of latching the primary; all editor primary tools reset on Command release without losing secondary assignments. A Command stamp released before the pointer lifts is canceled.
- **Swipe across R** (audio tracks arm or disarm in one swipe, headers and mixer, one undo). Next build
- **Momentary M / S** (hold 0.35 s: on only while held, no undo step). Next build
- **Values on hover** on plug-in face knobs (vintage faces, Console E, Red Clip, MS26 screen, hardware, gear and approved faces; VirtualKnob with Show Knob Values off). Next build
- **Modulation on 500-series and vintage hardware faces**: ring, Modulate menu and drag-to-connect. Next build
- **Follow Chords** (Track Inspector): MIDI tracks follow the Chord Track live (Chord Tones / Roots). Next build
- **Snap to Zero Crossings** for audio cuts and trims (Settings and Snap menu). Next build
- **Grid / Slip / Spot drag modes** in the Tracks area Snap menu. Next build
- **Move Section To** any place (marker menu), any section length. Next build
- **Commit to Editable Audio keeps what the render doesn't hold** (Commit Through, Source Only); frozen tracks commit their freeze render. Next build
- **Comp Takes… swipe comping** on audio take folders: swipe a take row to play it there, tap for a whole piece; one undo step per swipe. Next build
- **Three-finger tap undo, three-finger double-tap redo**, app-wide (window tracker); piano roll two-finger undo removed. Next build
- **Pencil hover previews** in Tracks lanes (one-bar ghost) and automation lanes (ghost point). Next build
- Floating navigation keys and reveal handles hide under pop-up windows, never on top. Next build
- Approved Spatial layouts for 70 stock audio plug-ins as generic plates (c2e1c09). Removed: replaced by the approved faces' own drawing code (below)
- Caps Lock is the typing keyboard's only on / off switch: typing is on exactly while the Caps Lock light is on (read from every key event, so a lock already on at launch or a missed press is put right by the next key); opening a Play Surface no longer turns typing on; ⌘T no longer switches it; the TYPING keys are lamps that name Caps Lock when pressed. Next build
- Live MIDI follows Low Latency Mode (off: the Settings buffer, nothing bypassed; no automatic 64-sample drop on a selected MIDI track); plug-in faces at most 60 fps and idle while unseen. Next build
- No plug-in is ever taken out of the sound for its delay, in any mode (SlotNode's live direct path, `LowLatency.bypasses` and the Limit setting removed); Low Latency Mode only shortens the buffer; selecting a track rebuilds nothing unless Low Latency Mode is on (`Session.pushMIDITarget`, `live` in `AudioEngine.applyInternal`). Tests: R MONITOR / R MIDI LATENCY (Tests/MonitorSessionSelfTest.swift), tools/monitor, tools/livebypass. Next build
- Several plug-in windows: a face is laid out once its window holds still (stretched during opening, tiling and drags; `PluginFaceResize`, `PluginFaceHostView`); the front face draws every frame, the next every 2nd, the rest every 3rd, a wholly covered one not at all (`PluginFacePace`). Tests: R FACE PACE / R FACE RESIZE (Tests/PluginWindowSelfTest.swift), tools/pluginwindows. Next build
