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
  device measurement. MS26 at 0.25 %: the Swift control tick was then 31 % of MS26's
  instructions (moved next, MS26 control code below).
- **Fixed after the move (2026-12-22, changes the sound lock on purpose)**: a Q-Sampler steal fade
  that ended partway through a 16-frame stretch left the rest of that stretch at full level (a
  tick). The voice now stops on the fade's last sample. tools/qsvoices STEAL FADE measures it;
  NOTCH STEAL and the stock lock's Q-Sampler "engaged high" were re-recorded, nothing else moved.

### MS26 control code (2026-12-22)

- **MS26's control tick → C++** (`Native/MS26Control.cpp`). Everything MS26 worked out once per
  16-sample stretch (8 when a cord samples the sound into pitch or a filter) in Swift now runs in
  the core: both envelopes (delay, attack, decay, SUS TIME fade, release, hold, loop and trigger
  modes, SNAP), the LFO (four shapes, FADE, RETRIG, the random hold), glide, the de-zipper on
  every knob, the patch-bay outputs and every cord sum, the legacy mod matrix, MOD wheel vibrato,
  KB TRACK, both filters' coefficients, PWM / DRIVE / AMP / PAN ramps, the steal fade and FOLLOW's
  GATE re-strike. One call per lane group per block, `daw_ms26_render`: gather the voices into
  the group, tick + `daw_ms26_run` per stretch, scatter back. Swift crosses once per block, not
  once per voice per stretch.
- **State**: each voice's state is a C struct, `DAWMS26Voice` (Native/DAWNative.h), held as
  `MS26Voice.core`. Swift keeps only what the audio never reads per stretch: turning parameters
  into knob values (`apply(parameters:)`), copying cords in (`setRouting`, then
  `daw_ms26_cords_changed` works out the patched jacks, audio-rate cords and control rate),
  and LFO SYNC's tempo maths. Note on / off, legato retune, restart, sample rate, smoothing snap
  and the per-block envelope rates are single C++ functions the Swift calls. `EnvelopeGenerator`,
  `MS26FilterCoefficients`, `MS26AudioCords`, the Swift `controlTick`, `gather`, `scatter` and
  the group set-up are gone. The bank hands voices to the core by `MS26Voice.coreOffset`.
  Jack numbers the core reads are constants in the header; the MS26 self-test checks them against
  `MS26Jack`.
- **Faster without changing a sample**: the four 2^x a tick takes (both oscillators, both cutoffs)
  and KB TRACK's log2 are remembered with their argument and only worked out again when it moves
  (a pure memo: same input, same bits). A dead branch went (PWM B's 0.15 base for wave number
  4, which no oscillator wave has), and so did the voice's two unused `Oscillator` copies.
- **Sound**: `tools/soundlock` ms26 701 / 701 (INIT and all 700 factory patches) unchanged, before
  and after merging the saturation step. The core's double min / max / clamp went into
  `Native/DSPMath.h` under their own names (`dmin`, `dmax`, `lmin`, `clampD`), so no float call
  can pick a double overload.
- **CPU**: instructions (callgrind, deterministic), MS26 bank render, 8-note chord in POLY, 3 s x 3:

  | Case | Swift tick | C++ tick |
  |---|---|---|
  | INIT | 408 M | 380 M (−7 %) |
  | INIT + Silk Chords | 885 M | 813 M (−8 %) |
  | INIT + Choir Glow | 942 M | 872 M (−7 %) |

  On Silk Chords the control part (everything but the audio loop's 535 M) went 350 M → 278 M
  (−21 %). Wall-clock on this box could not separate the two: pinned, alternating runs swung
  ±15 % either way (best runs: INIT 0.74 → 0.64 %, Silk Chords 0.87 → 0.85 %, Choir Glow
  1.03 → 1.04 %), so the instruction counts are the figure. tools/cpu MS26 rows on the final
  build: INIT 0.63 %, Silk Chords 0.79 %, Choir Glow 0.97 %, Clock Drift 0.79 %.
- **Not reached**: 0.25 % for MS26. The audio loop (`daw_ms26_run`) is now about 65 % of MS26's
  instructions, so even a free control tick leaves INIT near 0.45 % here; the next gains are in
  that loop or in ticking four voices' controls in one vector, and the iPad's own reading.

### MS26 voice loop in two passes (2026-12-22)

- **What was slow**: `runGroup`, the one loop that does oscillators, mixer, DRIVE, both filters,
  amplifier, FOLLOW and PAN per sample, holds about 45 vectors live. x86 has 16 vector registers,
  so the compiler spilled about 40 of them to the stack and back every sample; the Apple-silicon
  build spilled too (17 stack accesses per sample in the arm64 code for INIT). The filter pair
  itself is bound by its own recurrence (state → next state, about 20 cycles a sample on x86).
- **`runPlain`** (Native/MS26Voices.cpp): when no lane has FOLLOW on (`espOn` false), nothing
  after the filters feeds the oscillators, so a stretch (≤ 16 frames) runs as two loops: (1)
  noise, PWM ramps and audio-rate PWM cords, both oscillators, the mixer, DRIVE with its cords,
  into `mixedAt[16]` (and OSC A / OSC B / NOISE per sample when AMP or PAN cords read them);
  (2) both filters, AMP with its cords, the steal fade and PAN. Every expression and its order is
  the fused loop's; the cords read the held `feedback` exactly as the fused loop does (ESP OUT
  doesn't move without FOLLOW). `runGroup` stays as it was for FOLLOW.
- **`addLanes`**: the lanes of four samples are transposed and added lane 0 + 1 + 2 + 3 in floats
  (the same order as the per-sample sum), converted and added into the doubles; with PAN off the
  sum is worked out once for both sides.
- **Sound**: `tools/soundlock` ms26 701 / 701 unchanged. In that run 93 % of stretches took the
  plain path without cords and 7 % with audio-rate cords; no factory patch in the lock turns
  FOLLOW on, so the FOLLOW path is the unchanged one.
- **CPU** (Linux x86 box, noisy VM):
  - Audio loop alone: a harness links the old and new `MS26Voices.cpp` side by side and runs
    INIT chord states captured from the bench (16-frame stretches) 4,000 times each, alternating,
    best run: 55–60 → 41–43 cycles per sample (−26..−29 %), output and state bytes identical.
  - tools/cpu MS26 rows, 6 alternating runs, median: INIT 0.414 → 0.322 %, Silk Chords
    0.567 → 0.447 %, Choir Glow 0.649 → 0.500 %, Clock Drift 0.496 → 0.414 % (−17..−23 %).
    Earlier in the session, with the box quieter, best INIT runs were 0.32 → 0.25 %.
  - Instructions (callgrind) fell only 8 %: the gain is the stack traffic, which callgrind
    doesn't weigh.
  - Apple silicon (llvm-mca, apple-m1 model, arm64 build of the INIT loop): fused loop 161
    instructions, 17 stack accesses, ~99 modelled cycles per sample; the two loops plus the sum
    ~156 instructions, 1 stack access, ~69 modelled cycles (about −30 %). A model, not a reading.
- **Not reached reliably**: 0.25 % for INIT. It touches 0.25 % on this box only when the box is
  quiet; the typical figure is 0.31–0.32 %. What is left, by size: the control tick (about a third
  of MS26 now: flat, ~740 instructions per voice per stretch, no single hot spot), then the filter
  pair's recurrence (latency-bound; only a second group of voices in the same loop can hide it,
  which needs the bank to hand the core up to 8 same-shape voices, and only chords of 5+ notes
  gain). The iPad's own MS26 readout is the figure that counts.

### Saturation: tape, drive, clippers, vintage EQs, MIC CHECK (2026-12-22)

- **`Native/Saturation.cpp`**: TAPE CASSETTE, DISTORTION, OVERSCREAM and SAT-X run their
  oversampled body as one block call per channel (`daw_tape_2x`, `daw_distortion_2x`,
  `daw_overscream_2x`, `daw_satx_2x`). The Swift owners render in chunks of up to 256 frames:
  gliding knobs are worked out ahead into `ChunkLanes` (Engine/DSPKit.swift), the 2x up and down
  filters run block-wise (`Oversampler2x.upsample`/`downsample`), and the C++ runs the
  waveshapers, biquads and DC blockers in between with the same operation order.
- **`Native/VintageAnalog.cpp`**: VINTAGE TUBE / GRAPHIC / CONSOLE EQ: the nodal circuit solve
  (`daw_circuit_run`, in Double as before), the graphic network (`daw_graphic_run`), the tube
  stage and output transformer (`daw_stage_run`, `daw_stage_transformer_run`). The Swift
  per-sample `tick`s they replace are deleted.
- **`Native/MicDrive.cpp`**: MIC CHECK's drive body (`daw_mic_colour`): biased curve, iron,
  DC blocking and the body glide, run per oversampled chunk. A chunk ends before the frame where
  a body fade finishes, so the body switch lands on the same sample.
- **`Native/DSPMath.h`**: Swift's `min`/`max`/clamp semantics and the fast tanh, shared.
- **Proof**: an FNV hash of every rack effect's output (101 effects) and of the three vintage
  EQs and MIC CHECK at 44.1/48/96 kHz with knobs moving, old tree against new: all bit-identical
  (a control edit to one tape constant did change the hash). Sound lock
  (`SL_PART="modules stock"`, 303 + 251 settings) unchanged.
- **Cost**: tools/cpu timing, best of 4, % of one core: TAPE CASSETTE 1.147 → 0.799, DISTORTION
  1.652 → 1.015, OVERSCREAM 1.114 → 0.495, SAT-X 1.855 → 1.264. Instruction counts (callgrind,
  one second of audio, noise-free): VINTAGE TUBE 362.1M → 318.3M (−12 %), GRAPHIC 136.6M → 122.7M
  (−10 %), CONSOLE 116.9M → 113.6M (−3 %), MIC CHECK 94.48M → 94.32M (−0.2 %).
- **SUPER SAMPLER stayed on its per-sample path** here: its block form was bit-identical but measured
  149.2M against 147.2M instructions (+1.4 %), because its core was still Swift. Its whole core
  moved later the same day (below).
- **Checks run**: tools/native, tools/soundlock (`modules stock`), tools/miccheck,
  tools/supersampler, tools/kit, tools/emulation, tools/vintagecomp, tools/uicalls, tools/names
  and the other checks compiling the touched files. Failing the same way on plain main, so not
  from this step: tools/plugindsp (RESONANCE `rs.songkey`), tools/pluginfaces, tools/qshotcues,
  tools/vintageeq (VINTAGE TUBE every band in over 2 % on main too, 2.2–2.4 %; this step lowers its
  instruction count 12 %). CPU-timing checks over budget on this loaded box in code this step did
  not touch: afterlife, dust, finisher, lockstep, modfx, scorch, shapeshift, cpu (RED CLIP 4x).

### Amps, cabinets, reverb rooms, delays (2026-12-22)

- **`Native/Amps.cpp`**: the 2x bodies of the tube amps (FLEXI AMP and the other `TubeAmpCore`
  voices: up to four triodes, the tone stack in Double, crossover low-pass, sag and the power
  stage), SVT CLASSIC (`daw_bass_amp_run`: input high-pass, two triodes, the six-band EQ, sag) and
  PRE AMP (`daw_pre_amp_run`). `TriodeStage` and `ToneStack` are now the C structs `DAWTriode` and
  `DAWToneStack` (typealiases, set from Swift as before). The tube stages run one stage at a time
  over 256-sample stretches, and every coefficient is held pre-splatted in a vector register: with
  scalar coefficients clang spilled to the stack and the C++ was 20–40 % slower than the Swift.
- **Cabinets and tone filters**: the speaker models (`SpeakerModel`, six sections), JAZZ AMP's EQ,
  the amps' input, bright, presence and resonance filters and TONE CONTROL run through
  `DAWBiquadChain` (`Native/Filters.cpp`) a block at a time.
- **`Native/Reverb.cpp`**: the reverb room (`EarlyReflections` + the eight-line `FDNReverb` tail,
  modulation, damping, freeze, size and pre-delay glides) as `daw_room_run`. `ReverbBase` calls it
  per 256-frame stretch (one frame at a time while DIGITAL REVERB is switching algorithm, so the
  switch lands on the same sample).
- **`Native/Delays.cpp`**: DIGITAL DELAY (`daw_digital_delay_run`: both lines, crossfading taps,
  cut filters, feedback, width) and TAPE ECHO (`daw_tape_echo_run`: tape loop, head filters,
  wow, flutter, drift, glides, hiss). `CrossfadeTap` is now the C struct `DAWCrossfadeTap`.
- **Shared**: `DSPMath.h` (Swift's `min`/`max`, the fast tanh and Swift's `Float.pi`) is used by
  every new kernel; `daw_biquad` (the mono `DAWBiquad`) is shared with the saturation kernels.
  The Swift loops these replace are deleted; their old code is frozen as the reference in
  tools/native (amps.swift, reverb.swift, delays.swift), compared with knobs moving at 44.1, 48 and
  96 kHz.
- **Proof**: tools/native all bit-identical; sound lock unchanged: modules 303/303, stock 251/251,
  rcce 8/8, mixer 4/4. Control edits (one SVT sag constant, the nearest-float pi in the reverb)
  each broke the lock, so it sees these paths.
- **Cost** (tools/native, best of seven, % of one core at 48 kHz, Swift → C++): tube amp 1 stage
  0.55 → 0.35, 2 stages 0.87 → 0.46, 3 stages 1.16 → 0.57, 4 stages 1.43 → 0.68; SVT CLASSIC
  1.01 → 0.47; PRE AMP 0.69 → 0.43; reverb room 0.49 → 0.38; DIGITAL DELAY 0.128 → 0.093; TAPE
  ECHO 0.134 → 0.128.
- **Checks run**: tools/native, tools/soundlock (`modules stock rcce mixer`), tools/cpu,
  tools/dspsession, tools/rtaudit with the core linked (101 effects: 0 allocations, 0 waiting
  locks, 0 bypass clicks), glow, latency, memory, retiredmodules, truepeak, instamaster, vintageeq,
  uicalls, names, typenames. tools/consoleeface cannot run here on plain main either (it needs a
  git object this clone lacks).
- **Still Swift** at the end of this step: the cabinet's per-sample microphone chain, JAZZ AMP's
  spring and bucket-brigade lines, REVERSE, the kit delays (Engine/Kit/TimeFXDSP.swift) and the
  other `CrossfadeTap` users in the time modules. The next step (below) moved the first five.

### Amp room, REVERSE, ECHO and the kit delays (2026-12-22)

- **`Native/AmpRoom.cpp`**: CABINET's microphone chain after the two speaker slots
  (`daw_cabinet_mic_run`: slot crossfade, proximity, the three mics, cone position, the off-axis
  second mic, air, the room's twelve early-reflection taps, polarity, level, LOW / HIGH CUT; both
  sides of each stereo filter in one two-lane `BiquadLanes`), JAZZ AMP 120's transistor preamp
  (`daw_jazz_preamp_run`) and its spring, triangle LFO and bucket-brigade chorus / vibrato
  (`daw_jazz_chorus_run`; the active EQ and the 2x12 stay on `DAWBiquadChain` between them), and
  SPRING REVERB's one to three tanks (`daw_spring_reverb_run`, returns the block's peak for the
  window's springs). `SpringTank` is now the C struct `DAWSpring`; JAZZ AMP's lines are `DAWBBD`.
- **`Native/Delays.cpp`**: REVERSE (`daw_reverse_run`: both heads, the feedback, the tone tilt) and
  ECHO (`daw_echo_run`: crossfading taps, TONE in the loop, PING PONG). `ReverseReader` is now the
  C struct `DAWReverseHead`; DIGITAL REVERB and INVERSE still step it per sample from Swift inside
  `ReverbBase`'s wet loop (below).
- **`Native/KitTime.cpp`**: the kit's OFFSET (`daw_offset_run`), TAPGRID (`daw_tapgrid_run`: up to
  26 taps, pitch heads, tones, the feedback tap; each tap's pan gains are worked out once per block
  in Swift instead of every sample, the same numbers) and HALO (`daw_halo_run`: pre-delay
  crossfade and early taps, four diffusers, ATTACK, the eight-line network with three-band decay,
  DARK, width, cuts). Their lines are KitDelay-sized `DAWDelay` rings (`DAWDelay(kit:)`).
- **`Native/DSPBlocks.h`** (new, shared): delay-line push / read / Hermite read, the crossfading
  tap, `Glide` and `GainRamp` steps, mono and two-lane biquads, one-pole, first-order allpass, DC
  blocker, the audio-thread noise. Delays.cpp, Reverb.cpp and Amps.cpp lost their own copies.
  `GainRamp` is now the C struct `DAWGainRamp` (same fields, same methods); `daw_stereo_biquad`,
  `daw_allpass1` are the C forms of `DAWStereoBiquad` and `Allpass1` (the Swift `Allpass1` is gone:
  its only user was the spring).
- **Proof**: tools/native (amproom.swift, kittime.swift, delays.swift: the old loops frozen as the
  reference): all bit-identical on six signals at 44.1, 48 and 96 kHz with every control moving
  between uneven blocks, the spring's peak, REVERSE's play head and TAPGRID's meters too (440
  checks pass). Sound lock: modules 303/303, stock 251/251 unchanged.
- **Cost** (tools/native, best of seven, % of one core at 48 kHz, Swift → C++; run alone): CABINET
  mic chain 1.149 → 1.038, JAZZ AMP 120 0.496 → 0.393, SPRING REVERB three springs 1.504 → 1.307,
  REVERSE 0.173 → 0.154 (its four crossfade windows worked out side by side in one
  four-lane step), ECHO 0.147 → 0.079, OFFSET 0.040 → 0.035, TAPGRID 8 taps 1.501 → 0.767, HALO 1.865 →
  1.292. CABINET by callgrind: 269.1M → 168.1M (−38 %). The first CABINET port (scalar filters per
  side) was 40 % slower; holding both sides in one two-lane filter is what made it faster.
- **Still Swift**: the 500-series reverb tanks (`ReverbTank`, `AllpassFilter`: SPACE, PLATE,
  SPRING with their `CrossfadeTap` pre-delays), `ReverbBase`'s wet loop (DIGITAL REVERB's
  NON-LIN / GATED / REVERSE shapes, INVERSE's reverse heads), SHIFT (`GrainShifter`), IR ROOM's and
  CONVEROOM's pre-delay taps (beside native-sized convolvers), CHORUS-1 and ENSEMBLE (`BBDLine`,
  `MorphLFO`).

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

### SUPER SAMPLER's whole core (2026-12-22)

- **What moved**: `Native/SuperSampler.cpp` `daw_ss_run`, the effect's entire sample loop: input
  gain, PRE FILTER, the core (RATE: anti-alias, the jittered clock, hold / linear / Lanczos
  interpolation, reconstruction; BITS: dither, rounding or truncation, noise shaping; DRIVE: the
  seven curves, DC blocker, TAPE's top end, TONE tilt, compensation) in the ORDER picked, at the
  host rate (ECO) or twice it through Oversampler2x one sample at a time, POST FILTER, NOISE (white,
  pink, hiss), GAIN MATCH, the aligned MIX, the QUALITY dip and its in-block switch, OUTPUT, and the
  32-frame control rate (rate, bit and drive glides, the resampler's filters, the level trackers'
  gains). One call per block.
- **State**: one C struct, `DAWSuperSampler` (DAWNative.h), held by `SuperSamplerEngine`. Its delay
  rings are `DAWDelay`s the engine allocates; the oversamplers lend their rings per block
  (`Oversampler2x.native`). `SVFSection`, `SVFCascade` and `Glide1` are now typealiases of the C
  structs `DAWSVFSection`, `DAWSVFCascade`, `DAWGlide1`, so MEMORY, PULSE and IMPACT keep using them
  from Swift unchanged. The Swift engine keeps the knobs → settings step, the PRE / POST filter
  design and the tone poles; after a block that switched QUALITY it marks those for a rebuild, as
  the Swift loop did. `SampleRateReducer`, `BitReducer`, `SuperSampler.stage` / `orderStages` and the
  Swift sample loop are gone.
- **Speed**: both channels' filter cascades (anti-alias, reconstruction, PRE, POST) run side by
  side as two lanes (`daw_f2`); the two sides are always set alike, so one side's coefficients
  serve both. Shared helpers moved to headers: `Native/Oversampler2x.h` (one-sample up / down, used
  by the block calls too) and `DSPMath.h` (`push` / `read` for DelayLine memory, `bipolar` / `unit`;
  the copies in Delays.cpp and Reverb.cpp are gone).
- **Proof**: `tools/native/supersampler.swift` freezes the Swift engine as it was; R NATIVE renders
  it beside the app's on defaults and 240 seeded random settings, each changing to a second
  setting halfway (QUALITY dips, stage crossfades), at 44.1 / 48 / 96 kHz in uneven blocks:
  1,928 of 1,928 renders bit-identical, outputs and meters. A 0.004 % change to one noise constant
  made 592 of them differ, so the comparison bites. Sound lock `modules` 303/303 and `stock`
  251/251 unchanged.
- **Cost** (callgrind, 10 s of stereo noise at 48 kHz in 256-frame blocks, whole program):
  defaults (RATE, HIGH) 1,214M → 945M instructions (−22 %); every core stage, HIGH 1,439M → 1,195M
  (−17 %); everything on, ULTRA 1,901M → 1,549M (−18 %); ECO with DRIVE 580M → 528M (−9 %); idle
  core 265M → 239M (−10 %). tools/supersampler CPU line, run alone, old main then new, twice:
  everything on 1.48 / 1.62 % → 1.29 / 1.35 % of one core; defaults 0.51 / 0.63 % → 0.60 / 0.56 %
  (inside this box's noise).
- **Checks run**: tools/native, tools/soundlock (`modules stock`), tools/supersampler, tools/memoryfx,
  tools/pulse, tools/impact, tools/uicalls, tools/names, tools/typenames. The supersampler CPU line
  went over 2 % only while other checks ran beside it (2.17–2.46 %); alone it passes, as above.

## Next steps (in order)

1. ~~**Per-sample oversampling users**~~ done (Saturation above; SUPER SAMPLER's whole core above).
2. ~~**Shared filters**~~ done (Stage 3 above), and the filters inside the amps, reverb rooms and
   delays, the cabinet mic chain, JAZZ AMP, SPRING REVERB, REVERSE, ECHO and the kit delays
   (above). Left: the 500-series reverb tanks (`ReverbTank`, `AllpassFilter`: SPACE, PLATE,
   SPRING), `ReverbBase`'s wet loop, SHIFT, CHORUS-1 and ENSEMBLE.
3. **Instrument voices**: the audio loops, MS26's control tick and MS26's two-pass loop are done
   (above). Optional for MS26: two groups in one loop for 5+ note chords, a vector control tick. Left:
   Q-Sampler's control stretch (LFOs, mod matrix, pitch, filter coefficients). Q-Sampler LP24 + drive needs an iPad reading first
   (libm `tanh` bound).
4. **Mixer core**: done for the per-sample strip paths (above). Left: the meters' publish step and
   `CompensationDelay`'s lines.
5. **Region processing** (time stretch, `StretchEngine`) and pitch (PITCHLINE, `NoteTuneDSP`).
6. **Metal**: goes ahead without waiting for a device reading (decided 2026-12-22: the Lag
   Finder reading, Settings › Smoothness, is taken once ALL the architecture work is finished,
   not before). Step 1 done (waveforms and clip notes, above). Next on the same renderer: the
   piano roll's note grid (Editors/RollNoteGrid.swift) and the Tracks-area grid and ruler lines,
   then the Spatial faces' live displays (UI/SpatialFXScreens.swift). The web plug-in faces need
   their own plan.

Each step: port, `tools/native/check.sh` bit-identity and timing, `tools/soundlock/check.sh`
unchanged (`SL_PART=` the families the kernel feeds), the checks that cover the file, the iPad build check, then remove the Swift loop the C++ replaced (Swift stays where
other code still calls it per sample).

## Device-only verification still needed

Taken once, after ALL the architecture work is finished (no step waits on it):

- The Lag Finder reading (Settings › Smoothness) while playing.
- Metal drawing (step 1): look at clip waveforms, MIDI clips, the audio editor, a recording take
  and Q-Sampler at several zooms in all themes; Smoothness and Lag Finder while scrolling a song
  with many audio clips.
- The iPad build compiles the C++ core and bridging header (GitHub Actions "Build check").
- Apple-silicon timings (Settings › Smoothness › Stress Test) for the tube amps before and after,
  for the mixer with fader automation on many tracks, and for MS26 and Q-Sampler (Q-Sampler LP24
  + drive against the 2 % cap).
- Buffer sizes 32–1024 and 44.1/48/88.2/96 kHz on hardware: the native kernels have no
  rate or block-size assumptions beyond the 256-frame chunk the Swift owner already used.
