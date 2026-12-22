# Architecture migration: Swift + C++ + Metal

Progress log for moving DAWBREAKER's performance-critical code into a native C++ audio core
and a Metal graphics core, one verified piece at a time. A later session resumes from
"Next steps".

## Decisions

- **C++ is the only path. The app no longer builds in Swift Playgrounds** (decided 2026-12-22).
  Swift Playgrounds on iPad compiles Swift targets only. The app is built with Xcode: the iPad
  workflow in `.github/workflows/testflight.yml` / `codemagic.yaml` runs `xcode/generate.py` and
  XcodeGen. The `.swiftpm` still opens in Xcode on a Mac, where `Package.swift` builds
  `Native/` as the `DAWNative` C++ target.
- **A kernel moves only when it matches.** Each C++ kernel must give the same samples as the
  Swift code that defined it, bit for bit (floating-point contraction off, same operation
  order), on impulse, silence, sine, sweep, noise and transient signals at uneven block sizes.
  `tools/native/check.sh` proves this. A kernel that would change the sound does not move.
- **The whole plug-in keeps its sound.** Beyond the kernel test, every stock effect and
  instrument's output is locked by hash in `tools/soundlock` (below). A port passes only with the
  reference unchanged; a push that means to change a sound rewrites the reference and says so.
- **Never slower.** A kernel moves only when the C++ timing is equal or better.
- **Block calls only.** Swift calls the native core once per block (or per 256-frame chunk, or
  per control stretch where the control rate needs the audio's own state, as the instrument
  voices do every 16 frames), never per sample. The memory a kernel works on is allocated once by its Swift owner. The C++
  side reads and writes it and never allocates, locks, throws or does I/O (enforced by
  `tools/native/check.sh`).

## Build wiring

| Piece | What it does |
|---|---|
| `DAWBREAKER.swiftpm/Native/DAWNative.h` | The C interface Swift sees. The Xcode build's bridging header. |
| `DAWBREAKER.swiftpm/Native/*.cpp` | C++20 kernels, `extern "C"` entry points, `#pragma clang fp contract(off)`. |
| `Package.swift` | `DAWNative` C++ target (C++20, no exceptions or RTTI); `AppModule` depends on it and excludes `Native/`. |
| `xcode/generate.py` | Copies `Native/*.cpp` and `*.h` into `xcode/build/app/Sources/Native`. |
| `xcode/project.yml` | `SWIFT_OBJC_BRIDGING_HEADER`, `CLANG_CXX_LANGUAGE_STANDARD: c++20`, libc++, exceptions and RTTI off. |
| Swift call sites | `#if canImport(DAWNative) import DAWNative #endif` (SwiftPM); in the Xcode build the bridging header makes the functions global. |
| `tools/native/swiftc` | The Linux checks' compiler wrapper: compiles the C++ core once (cached by source hash) and links it, as Xcode does. Every check that compiles `Engine/DSPKit.swift` uses it (45 checks; `tools/native/check.sh` fails if one doesn't). |

## Audit and baselines (2026-12-22, Linux, 4-core x86 box, Swift 6.0.3, clang 18)

Measured before any change:

- **Render path real-time safety** (`tools/rtaudit`): 101 effects on 20 tracks, 6 sampler voice
  tracks, 2 sends; 3,000 blocks of 256 frames with parameter changes, bypass, fader, pan, mute,
  stop and start. **0 heap allocations, 0 waiting locks.** Bypass: 101 effects fade with no
  click.
- **CPU** (`tools/cpu`): every stock effect under 2 % of one core. Heaviest peaks: IR ROOM
  2.02 % (99th-percentile block), RED CLIP 4x 1.59 %, RESTORE 1.16 %, MS26 presets
  0.47–0.65 % average. 1,000 plug-ins on 1,000 tracks (100 playing): 8.21 % of one core.
- **Language A/B** on a representative kernel (8-band stereo peaking EQ cascade plus tanh,
  256-frame blocks), identical output checksum: C++ 38.5 ns/frame, the app's Swift `SIMD2`
  code 52.6 ns/frame, scalar Swift 85 ns/frame. So C++ is about 27 % faster on this kind of
  loop on this machine. Apple-silicon numbers come from the device build.

What the audit found in the existing architecture:

- **Audio thread**: `AVAudioSourceNode` render block in `Engine/AudioEngine.swift` renders an
  immutable `GraphSnapshot` (`Engine/AudioGraph.swift`). A new snapshot is swapped in from the
  main thread; old ones are parked in `retired` and freed on the main thread once neither the
  audio thread nor the render-ahead workers use them (deferred reclamation). Control changes
  reach the audio thread through per-channel lock-free queues (`frontChanges`). `RenderWorkers`
  spread tracks over cores in the device's audio workgroup (via `dlsym`,
  `Engine/RealtimeCalls.swift`). `RenderAhead` renders tracks that aren't played live about
  40 ms ahead.
- **Track isolation**: every track owns its `ChannelNode` buffers, slot instances and MIDI
  player. Selection only sets the live MIDI target. This is now proven by `tools/isolation`
  (below).
- **DSP**: about 35,000 lines in `Engine/`, 68,000 in `Stock/`, plus the 500-series modules in
  `Catalog/Modules`. Already allocation-free, raw-pointer and `SIMD2` code, with Accelerate
  (vDSP) for FFTs and convolution. C++ brings nothing to the vDSP calls. The gains are in
  scalar and `SIMD2` sample loops (filters, waveshapers, oversampling, voices).
- **Graphics**: no Metal yet. Meters and scroll bars are on `CALayer`s (no SwiftUI rebuilds),
  68 SwiftUI `Canvas` views (waveforms, roll, faces). The device baseline (build 276 self-test)
  had 13 mixer frames over 50 ms, longest 219 ms.

## Done

### Stage 1 (2026-12-22)

- **Native core and build wiring** (table above).
- **`Oversampler2x` block path → C++** (`Native/Oversampler2x.cpp`). `Oversampler2x.oversampled`
  (tube amps, SVT, PRE AMP) now upsamples and downsamples each 256-frame chunk in C++.
  Bit-identical to `upsample` / `downsample` on all six signals. Stereo up and down,
  256-frame blocks: **Swift 0.138 % → C++ 0.110 % of one core (−20 %)**. `tools/rtaudit` with
  the native core linked: 0 allocations, 0 waiting locks, same bypass results.
- **`tools/isolation`** (R TRACK ISOLATION), real mixer graph, all checks bit for bit:
  +48 dB of gain on one track leaves the others identical. The gain changes the mix by exactly
  its own track's change. Two instances of the same effect are independent. Selecting any of
  four tracks leaves the mix identical. A live note reaches only the selected instrument.
  Note-off ends the note (no stuck note). Each check also has a control that shows the test can
  see a failure.

### Sound lock (2026-12-22)

- **`tools/soundlock`** (R SOUND LOCK): every stock effect's and instrument's output, hashed bit
  for bit, against `tools/soundlock/reference/*.txt`. Each plug-in is built from the app's own
  sources the way its other checks build it and driven through its real host (kit mailbox,
  automation path, voice bank), at its defaults and every control at 27 % and 73 % of its travel.
  Effects get impulse, sine, exponential sweep, white noise, silence, a stereo pair and
  transients; instruments a phrase (legato, mod wheel, bend), a range (five velocities, low and
  high notes, fast repeats on uneven offsets, a chord, all notes off) and, for drum kits, every
  piece. Everything runs in uneven blocks (256, 31, 256, 128, 1, 200, 64, 256, 97 …) with
  `AudioRandom.fixedSeed`. Each entry is an FNV-1a hash of the output bits plus the peak level,
  so a mismatch says which signal moved and by how much.
- Coverage (1,272 locked settings; the renders take about 35 s, the whole check about 10 minutes
  with its five builds):
  `modules` 101 500-series modules (listed and retired); `stock` every kit effect and
  instrument (FINISHER, PITCHLINE, DEFUSE, the five vintage compressors, SUPER SAMPLER, MIC CHECK
  and the rest), PRISM EQ (two bands, every band shape with dynamic and spectral bands, linear
  and natural phase), DOWNSHIFT, Q-Sampler (plain and fully engaged), plus each plug-in DSP
  self-test rig in its own state; `ms26` INIT and all 700 factory patches on the voice bank;
  `rcce` RED CLIP at 1x, 2x, 4x and CONSOLE E; `breaking` BreaKing's three sound modes on 16
  factory kits.
- `UPDATE=1` renders each part twice and refuses to write a reference unless both runs match,
  so a lock can't hold an accidental source of chance.
- Not locked here: the 500 RACK insert itself (a rack of the locked modules), the MIDI FX (no
  audio), AUv3s, the mixer strip (locked by its own part, `mixer`, below), MS26's sequencer and output
  stage, OUTPOST's hardware loop (silent without an interface).
- The hashes are of the Linux build (glibc maths on x86-64). Apple's libm rounds some functions
  differently, so they lock the code's arithmetic, not the iPad's exact output.
- Same push: the knob-taper and knob-depth builders, `knobdepth/report.sh` and
  `pluginfaces/audit.sh` compiled `DSPKit.swift` without the native core since stage 1 (they
  didn't build); they now link it, and `tools/native/check.sh` checks every script in `tools/`,
  not only `check.sh` files. The MS26 builder also lacked `MSPointerRule.swift` and the Q-Sampler
  builder `QSFreeze.swift` (with the FFT it needs).
- Proof the lock bites: reordering one sum in `Native/Oversampler2x.cpp` (peaks unchanged to
  0.1 dB) failed exactly the 12 settings of the four amps that use it (BRITISH TUBE LEAD, FLEXI
  AMP, PRE AMP, SVT CLASSIC); the other 291 module settings stayed identical.

### Mixer channel strip, step 4 (2026-12-22)

- **What moved** (`Native/MixerStrip.cpp`): every per-sample path of `ChannelNode`. Input trim
  while it glides (`daw_strip_trim`); fader × mute/solo/VCA with the pan law and the pre- and
  post-fader meters whenever anything moves (`daw_strip_fader_pan`: Balance at rest, Balance
  gliding, Stereo Pan, pan bypassed for immersive placement; it also writes the per-sample gain the
  Post Fader sends follow); a send whose level glides or that follows a moving fader
  (`daw_send_add`). `Engine/NativeMixer.swift` copies the glides (`DAWGlide`, from
  `SmoothedValue.state`) and the meter sums (`DAWStripMeter`) in and out once per block.
- **What stayed**: the settled paths (nothing moving: almost every channel, almost always) are
  whole-block Accelerate calls (`VectorOps`: scale, peak, sum of squares, add, multiply-add). C++
  brings nothing to those on the iPad, and a fused C++ loop would sum the meters in a different
  order than vDSP does. The sum into auxes, stack mains and the master is `VectorOps.add` too.
- **Why it's faster at the same bits**: the glide is a serial recurrence and the libm sines and
  cosines clobber the float registers, so each 64-sample chunk works its gains out first (only
  the glides live across the calls), then scales, pans and meters in a second loop (sends and trim
  vectorise there). Mute settled at exactly 1 and centre pan skip their multiplies: x × 1 is x in
  IEEE arithmetic. Swift's `Float.pi` is rounded toward zero (`0x1.921fb4p+1`), so the C++ uses
  that constant, not the nearest float.
- **Bit-identity** (`tools/native/mixer.swift`): the old Swift loops are frozen there as the
  reference; on impulse, silence, sine, sweep, noise and transients, in three pan modes, with
  fader, mute, pan, width and trim targets changing at uneven block boundaries (glides landing
  mid-block, pan across the centre and past the sides), every output sample, Post Fader ramp,
  meter sum and glide state matches; sends at a fixed scale and following a fader ramp match.
  Using the nearest-float π instead fails it at once.
- **Timings** (Linux x86, 256-frame blocks, every control gliding, % of one core; the Swift side
  runs on an object like `ChannelNode`): fader automation 0.044 → 0.041 (−7 %), fader and pan
  0.055 → 0.048 (−13 %), Stereo Pan with pan and width 0.093 → 0.079 (−15 %), gliding Post Fader
  send 0.016 → 0.014 (−12 %). The check races the two sides in turns, best of seven each; on a
  busy machine the absolute numbers swing by 20 % or more, but C++ stayed ahead in every run. An earlier one-loop C++ version was 3–8 % slower than Swift on the
  pan paths; it did not ship.
- **Mixer sound lock** (`tools/soundlock` part `mixer`, built by the `tools/dspsession` recipe):
  the real `GraphSnapshot` with six audio tracks (the lock's six sounding signals), two auxes and
  the master, in the lock's uneven blocks, four scenarios: `rest` (set once), `moving` (fader,
  pan, trim, sends and mutes moving on a schedule, all three send modes, aux and master faders),
  `stereo pan` (pan and width moving), `solo and vca` (solo in and out, VCA gains). Each hashes the
  master output and every channel's meter sums. The reference was written from the code before
  this step; the new code matches it on all four. With the nearest-float π, `moving` and
  `stereo pan` fail.
- **Checks run**: tools/native, tools/soundlock (`mixer`), tools/isolation, tools/sends,
  tools/mixer, tools/stereofield, tools/mixgroups, tools/vcaautomation, tools/dspsession (alone;
  it misses its time limit when run beside another check), tools/memory, tools/rtaudit (0
  allocations, 0 waiting locks), tools/uicalls, tools/names, tools/typenames. tools/cpu fails on
  RED CLIP 4x at about 2.4–2.5 % average both with and without this change (plain main measured
  the same day), so that one is not from this step.

### Stage 3: shared EQ filters (2026-12-22)

- **`Native/Filters.cpp`**: two cascade kernels, run sample by sample through every section
  with the state in registers (each section's arithmetic unchanged, so bit-identical; a section
  can start on a sample while the one before it finishes, which the section-at-a-time Swift loop
  could not overlap).
  - `daw_svf_cascade` / `daw_svf_cascade2`: PRISM EQ's band sections (`PrismSection`, first- and
    second-order ZDF). `PrismEQProcessor.runChain` makes one call per band (stereo, left, right,
    mid or side). The Swift mono `PrismSection.run` is gone; `run2` stays for `VintageEQDSP`
    (the saturation step's file) and `tick` stays as the reference.
  - `daw_biquad_pair_cascade`: `DAWBiquadChain` (Engine/DSPKit.swift), a fixed chain of
    `DAWBiquadPair`s side by side; a bit mask picks the sections that run. Users: SCULPT (flat
    bands left out by the mask, as before), DESK (HIGH PASS after its one-pole, LOW PASS, four
    bands, then the gate and compressor per sample), HERITAGE (four bands, then the transformer),
    FINISHER's ASSIST EQ (six bands). DESK and HERITAGE ran two scalar `DAWBiquad`s per filter
    before; the pair's lanes do the same arithmetic, so they are bit-identical too.
- **Proof** (`tools/native/filters.swift`): six signals, uneven blocks, coefficients moving
  every block, four section masks, 1 to 11 PRISM sections (more than one native pass), against
  `DAWBiquadPair.process`, `DAWStereoBiquad` and `PrismSection.tick`: all bit-identical. Memory
  layouts the C++ reads (DAWBiquad 36, DAWBiquadPair 72, PrismSection 36, Lane 8 bytes) checked
  on both sides (`static_assert`, `MemoryLayout`). Sound lock (`SL_PART="modules stock"`)
  unchanged.
- **Timing** (256-frame stereo blocks, % of one core at 48 kHz, same box): 4-band EQ (SCULPT)
  Swift `SIMD2` 0.096 % → C++ 0.077 % (−20 %); 6-section EQ (DESK, FINISHER) 0.235 % → 0.146 %
  (−38 %); PRISM EQ 4 stereo bands × 2 sections 0.339 % → 0.227 % (−33 %).
- `tools/prism/check.sh` now links the native core; R NATIVE fails any check script that compiles
  `DSPKit.swift` or `PrismEQDSP.swift` without `tools/native/swiftc`.
- Left for their own steps: the per-sample biquads inside saturating loops (amps, FXDrive, Vintage
  EQ, MIC CHECK, delays and reverbs), where the filter sits between non-linear stages in one
  sample loop; they move with those effects' block rewrites.
- **Checks run**: tools/native, tools/soundlock (`modules stock mixer`), tools/prism,
  tools/rtaudit (0 allocations, 0 waiting locks), tools/isolation, tools/emulation, tools/uicalls,
  tools/names, tools/typenames. Failing the same way on plain main (measured the same day), so not
  from this step: tools/plugindsp (RESONANCE `rs.songkey` changes nothing), tools/finisher (CPU
  with every module on: 3.4 % on main, 3.2 % here, limit 2 %), tools/cpu (INVERSE, RESTORE,
  IR ROOM, RED CLIP 4x over budget on this loaded box).

### Instrument voices (2026-12-22)

- **Q-Sampler voices → C++** (`Native/QSVoice.cpp`, `daw_qs_voice_run`). The whole sample loop
  of `QuickSamplerEngine.renderVoices` (envelopes, Hermite / grain / Freeze reads, forward-loop
  crossfade, region fades, drive or the LUSH soft clip, the TPT filters at 12 and 24 dB, a Hot
  Cue pad's own filter, level and pan ramps, the steal fade, loop and region ends) for one voice
  over one control stretch. The control rate stays in Swift: the mod sources read the voice's
  own envelope levels at the end of the last stretch, so the stretch (16 frames) is the call.
  The voice's sample-rate state lives in `DAWQSVoiceState` (`QSVoice.dsp`, with the old field
  names as accessors); the stretch's values in `DAWQSStretch`. Freeze: the frozen stream is read
  ahead for the stretch along the positions the voice will play (they only step forward while
  it can freeze), the same reads in the same order. The Swift loop, `svf`, `grainRead`,
  `advanceBounds` and `QSEnvState.next` are gone.
- **MS26 voice lanes → C++** (`Native/MS26Voices.cpp`, `daw_ms26_run`). The four-lane loop
  (noise, both oscillators specialised per wave pair, mixer, DRIVE, HP and LP filters with
  their saturation, amplifier, steal fade, FOLLOW, PAN) plus the lane sum into the output, in
  clang vector types (`daw_f4` is Swift's `SIMD4<Float>`). `MS26LaneGroup` is now the shared
  `DAWMS26Group`, so the control tick writes the memory the kernel reads (no copies). The Swift
  wave helpers stay for the single `Oscillator` (self-test, tools). OscWave's raw values are
  0, 1, 2, 6, 7 (the kernel maps them; an early build that assumed 0…4 failed the lock on the
  118 table-wave patches, which is how the lock showed it).
- **Sound**: `tools/soundlock` stock 251 / 251 and ms26 701 / 701 unchanged. New
  `tools/qsvoices` (R QS VOICES): nine Q-Sampler cases (LP24 + resonance + drive, plain, LUSH
  with equal-power crossfade and poly pan LFO, HP24 reverse alternate loop with glide, pitch
  envelope and bend, notch with S&H pitch and steals, BP12 one-shot with fades, slices with
  grain time-stretch, Hot Cue pads with their filters, Freeze with LP24 drive), each at uneven
  and 256-frame blocks, hashed against the output of the Swift loop before the move.
- **CPU** (Linux, thread CPU time, best of runs, both sides built and run in the same session;
  this box's timings swing by up to 60 % between runs, so the minimum is the figure):

  | Case | Swift | C++ |
  |---|---|---|
  | Q-Sampler LP24 + reso + drive, 6 voices | 2.59 % | 2.54 % |
  | Q-Sampler plain, 6 voices | 0.43 % | 0.30 % |
  | Q-Sampler LUSH, crossfade, pan LFO | 1.92 % | 1.74 % |
  | Q-Sampler HP24 reverse alternate | 1.90 % | 1.31 % |
  | Q-Sampler notch, steal fades | 0.66 % | 0.29 % |
  | Q-Sampler BP12 one-shot | 0.54 % | 0.21 % |
  | Q-Sampler slices, grains | 0.31 % | 0.12 % |
  | Q-Sampler Hot Cue pads | 0.24 % | 0.09 % |
  | Q-Sampler Freeze LP24 | 2.01 % | 1.85 % |
  | MS26 INIT, 8-note chord | 0.76 % | 0.71 % |
  | MS26 Silk Chords | 0.86 % | 0.80 % |
  | MS26 Choir Glow | 1.01 % | 0.92 % |
  | MS26 Cross FM Bell | 1.43 % | 1.27 % |

  Instruction counts (callgrind, deterministic): MS26's audio loop 1.88 → 1.61 billion (−14 %)
  on Silk Chords; Q-Sampler's voice rendering 9.2 → 7.2 billion over the nine cases.
- **Not reached**: Q-Sampler LP24 + drive stays at about 2.5 % on this box. Two libm `tanh`
  calls per voice-sample are most of it (over the nine cases, libm `tanh` with its `expm1` is
  2.5 billion instructions beside 6.4 billion for the whole C++ voice loop, and nearly all of it
  is in the drive cases), and they must stay libm `tanh` to keep the sound; the iPad's libm is a different implementation and its time is a
  device measurement. MS26 at 0.25 %: the Swift control tick (`MS26Voice.controlTick`) is now
  31 % of MS26's instructions, the next piece to move.

### Metal graphics, step 1: waveforms and clip notes (2026-12-22)

- **Targets, picked from the code** (the Lag Finder reading on an iPad comes after the whole
  rebuild): meters, scroll bars, VU needles and playheads were already Core Animation layers
  (UI/LayerMeters.swift, LayerNeedles.swift, LayerPlayhead.swift), which the compositor draws on
  the GPU, so moving them gains nothing. The drawings the CPU rasterised on every scroll, zoom and
  recording frame were the SwiftUI `Canvas` waveforms and clip notes: `RegionWaveformView` and
  `MiniNotesView` (every visible clip in the Tracks area, redrawn as its on-screen slice moves),
  the audio editor's waveform, the live take (grows every frame while recording) and Q-Sampler's
  two waves. Those moved. The plug-in faces are web canvases (UI/PluginWebFace.swift), a separate
  job.
- **Renderer** (`Graphics/`): a view builds a `DrawList` (layers in painting order; each layer is
  one colour's shapes filled or stroked as one, exactly as one `GraphicsContext.fill(path)` was).
  `DrawBatch` turns it into 96-byte instances (rect, band trapezoid, ellipse, stroke segment,
  corner piece) in packs of four layers, culling anything off screen. `MetalDrawView` draws each
  view in one render pass: fills add their exact pixel area into a memoryless RGBA16F target (one
  channel per layer, so pieces that meet add up with no seam), strokes OR 32-sample masks into a
  memoryless RGBA32Uint target (overlaps at corners count once, like a path stroke; mitred
  corners with the path stroke's limit of 10), then one composite draw per pack reads both in
  tile memory (programmable blending), lays the colours over each other in order and clears them.
  Nothing but the drawable is written to memory. One device, queue and three pipeline states for
  the app; the shaders are compiled with the app (default.metallib from Graphics/*.metal).
  Each view reuses three instance buffers and never waits for the GPU (a frame whose buffer is
  still busy is drawn on the next pass). Drawings are presented with the Core Animation
  transaction (`presentsWithTransaction`), so a waveform never lags its clip while scrolling.
- **What stays SwiftUI**: text (chord names, ruler labels, the REC label) and the few rounded
  shapes around them, in a `Canvas` above or below the Metal view.
- **Same look, measured** (`tools/metal`, Linux, no GPU): a line-for-line Swift copy of the shader
  arithmetic against a 32 x 32-sample reference rasteriser of the shapes the old Canvas filled and
  stroked, at 2x, aligned and fractional. Mean difference in 8-bit steps over touched pixels:
  waveform body 0.02 / 0.04, MIDI notes 0.83 (worst 6.4, the reference's own rounding);
  1-pixel peak outline 4.2 (99 % within 16, worst 22; 32-sample steps) with the same total ink
  (0.999); whole waveform 1.1; zoomed-in line with dots 2.7. Controls (an outline a quarter pixel
  too wide, a body a quarter point low) fail. The first try (distance-based strokes, max blending)
  was 119 steps off at sharp corners; that is why strokes use masks.
- **Not measured yet**: frame time and CPU on an iPad (Settings › Smoothness, Lag Finder), and the
  real GPU's output against the old Canvas on screen. The iPad build check compiles the shaders.

## Next steps (in order)

1. **Per-sample oversampling users → block form, then C++**: `FXDrive` (tape, overdrive, edge,
   clipper), `VintageEQDSP` (tube, graphic, console), `SuperSamplerDSP`, `MicCheckDSP`. Each
   needs its waveshaper moved inside a block call. Bit-identity is checked against today's
   Swift.
2. ~~**Shared filters**~~ done (Stage 3 above).
3. **Instrument voices**: the audio loops are done (instrument voices stage above). Left: MS26's
   `controlTick` (31 % of its instructions now) and Q-Sampler's control stretch (LFOs, mod
   matrix, pitch, filter coefficients). Q-Sampler LP24 + drive needs an iPad reading first
   (libm `tanh` bound).
4. **Mixer core**: done for the per-sample strip paths (above). Left: the meters' publish step and
   `CompensationDelay`'s lines, if the Lag Finder shows them on an iPad.
5. **Region processing** (time stretch, `StretchEngine`) and pitch (PITCHLINE, `NoteTuneDSP`).
6. **Metal**: step 1 done (waveforms and clip notes, above). Next on the same renderer: the piano
   roll's note grid (Editors/RollNoteGrid.swift) and the Tracks-area grid and ruler lines, then
   the Spatial faces' live displays (UI/SpatialFXScreens.swift). The web plug-in faces need their
   own plan.

Each step: port, `tools/native/check.sh` bit-identity and timing, `tools/soundlock/check.sh`
unchanged (`SL_PART=` the families the kernel feeds), the checks that cover the file, the iPad build check, then remove the Swift loop the C++ replaced (Swift stays where
other code still calls it per sample).

## Device-only verification still needed

- Metal drawing (step 1): look at clip waveforms, MIDI clips, the audio editor, a recording take
  and Q-Sampler at several zooms in all themes; Smoothness and Lag Finder while scrolling a song
  with many audio clips.
- The iPad build compiles the C++ core and bridging header (GitHub Actions "Build check").
- Apple-silicon timings (Settings › Smoothness › Stress Test) for the tube amps before and after,
  for the mixer with fader automation on many tracks, and for MS26 and Q-Sampler (Q-Sampler LP24
  + drive against the 2 % cap).
- Buffer sizes 32–1024 and 44.1/48/88.2/96 kHz on hardware: the native kernels have no
  rate or block-size assumptions beyond the 256-frame chunk the Swift owner already used.
