# OPTICAL: the tube optical compressor

A stock Audio FX (Library › INTERNAL › Audio FX › Dynamics), separate from OPTO. Mono or stereo,
type ID `danger.optical`.

| Part | File |
|---|---|
| DSP, laws, calibration | `DAWBREAKER.swiftpm/Engine/Kit/OpticalDSP.swift` |
| SIDECHAIN BUS link | `DAWBREAKER.swiftpm/Engine/Kit/OpticalLink.swift` (engine wiring in `Engine/AudioEngine.swift`, `opticalLink`) |
| Factory presets | `DAWBREAKER.swiftpm/Engine/Kit/OpticalPresets.swift` |
| Definition | `DAWBREAKER.swiftpm/Stock/Kit/VintageCompressors.swift` (`optical`) |
| Face | `DAWBREAKER.swiftpm/UI/OpticalFace.swift`, placement `UI/OpticalPartArt.swift`, pictures `Resources/VintageComp/vcomp_optical_*` |
| Check | `tools/optical/check.sh` (DSP audit `audit.swift`, pictures `faces.sh`) |

## Signal path

Input transformer → optical element (lamp and photocell) → push-pull tube amplifier with the
make-up GAIN → output transformer. The detector is separate: it reads the input (feed-forward),
turns the level over THRESHOLD into a control voltage through the RATIO law and the attack and
release circuits, and drives the lamp. The cell follows the lamp with its own fast rise and slower,
memory-stretched fall.

Calibration: +4 dBu = 0 VU = −18 dBFS RMS. THRESHOLD is in dBu and is defined, as on the hardware,
as the level that gives 1 dB of gain reduction. There is no limiter anywhere in the path.

## Controls

| Control | Range | Notes |
|---|---|---|
| GAIN | OFF … +30 dB | After the gain reduction, so it never moves the threshold. Linear in dB above −10, then fades to OFF. |
| RATIO | 2:1 … 10:1 | Continuous, logarithmic taper (the plate prints only 2:1 and 10:1). |
| THRESHOLD | OFF, +20 … −40 dBu | OFF is its own detent fully counter-clockwise. The plate prints off, 0, −10 … −40; +20 sits just clockwise of off. |
| ATTACK | 0.5 … 300 ms | Logarithmic. Used in MANUAL and, as the crossover, in FIX/MAN. |
| RELEASE | 50 ms … 10 s | Logarithmic. Used in MANUAL and FIX/MAN. |
| ATTACK/RELEASE SELECT | FIXED · FIX/MAN · MANUAL | See timing below. |
| METER | INPUT · COMPRESSION · OUTPUT | Meter only, not automated. |
| IN | in / out | Click-free 10 ms crossfade against the delayed dry signal. Automatable. |
| SIDECHAIN BUS SELECT | OFF · 1 · 2 | Links control, never audio. Not automated. |
| POWER | off / on | Off: lamp dark, needle on its pin, the signal passes untouched (still delayed by the reported latency so nothing jumps). |

Times are the time to 90 % of a change in dB.

## Timing

- **FIXED:** 1 ms attack, 50 ms release; the ATTACK and RELEASE knobs do nothing.
- **MANUAL:** the knobs, as calibrated above.
- **FIX/MAN:** the fixed and manual circuits both run and the deeper one wins. A short peak is
  caught by the fast attack and let go by the fast release; what the manual circuit gathered then
  recovers at the RELEASE setting. Sustained compression recovers like MANUAL. More ATTACK
  (clockwise) means a peak must last longer before the slow release takes over. It is not an
  average of the two.

## SIDECHAIN BUS 1 / 2

Every OPTICAL in a project joins one link. Units on the same bus share control voltages: the unit
compressing most drives the others, each unit applies its own RATIO to what it takes from the bus,
and a driven unit's ATTACK / RELEASE have no effect (as on the hardware). Bus 1 and bus 2 never
meet, and another project (another engine) has its own buses.

How it stays deterministic and safe on the audio thread: each unit publishes the highest voltage of
its block into a fixed cell stamped with the render cycle, and reads its peers' cells from the
previous cycle (one block behind, ramped over 64 frames). No locks, no allocation, no dependence on
render order or on which core a track renders on. A unit switched OUT, powered off, set to OFF,
removed or closed stops publishing and drops out within one block. Tracks holding an OPTICAL always
render live, never ahead. 256 units fit on one project's buses; any beyond run on their own.

This is not the external audio sidechain that VCA's PULL/SC offers: no audio crosses the link.

## Oversampling and latency

The amplifier runs at 2× through the shared half-band oversampler: at +20 dBu out on a 9 kHz tone
the strongest folded harmonic is −84 dB, against −54 dB without it. Latency: 23 samples, reported to
delay compensation; the dry path inside the unit (IN/OUT and POWER crossfades) is delayed by the
same amount. Transformers and detector run at the base rate.

## What is published and what is modelled

Held to published figures (the hardware's manual and spec sheet), measured by `tools/optical`:

- Threshold = 1 dB of reduction across +20 … −40 dBu and every ratio (0.99 … 1.04 dB).
- Ratio slopes exact far over threshold (2, 3, 5, 10:1).
- Basic gain: −30 dBu in, GAIN full, 2:1 → 0 dBu out (−0.02 dBu).
- Fixed attack / release about 1 ms / 50 ms (1.3 ms / 63 ms with the cell's own rise and fall).
- Manual attack 0.5 … 300 ms, release 50 ms … 10 s; release check: 10 dB on the meter back to
  0 VU in about 10 s at full release.
- Bus tracking within ±1 dB; most compression controls; slaves' attack / release inert.
- THD at 40 Hz below 0.15 % at 0 and +10 dBu (0.012 % / 0.072 %).
- About 1 % THD at +21 dBu in and +26 dBu out (0.74 % / 0.62 %).
- Response 5 Hz … 25 kHz +0.5 / −3 dB (−3.02 dB / −2.83 dB at 96 kHz).
- Meter accuracy ±0.5 dB (measured ±0.02 dB).

Modelling choices (no published figure; chosen and documented, not measured on hardware):

- Detector feed-forward with a 2.5 dB soft knee.
- Cell 0.2 ms rise, 2 … 8 ms fall stretched by a slow memory of how hard it has worked (after
  10 s of deep work the fixed release is about 8 ms slower).
- Push-pull amplifier: second harmonic about a third of the third at high level, rising with level.
- Transformer cores bite only at low frequencies and high level.
- Hiss is left out (the hardware's −85 dBu noise floor is not added).

## Face

The faceplate and every moving part come from the Optical Blender model in the Color and Texture
pack (scene view settings kept as authored, no tint). The bare plate keeps only what is fixed on the
hardware (print, screws, rack slots, the knob bushings). Each knob is rendered every 10 degrees as a
whole assembly so its highlights stay put; the face shows the nearest frame and turns it the last few
degrees about the pivot. Levers, IN, power and the lamp are rendered at each position with their own
contact shadows. The VU card is lit and dim, the needle is a separate blade turned about its pivot
below the window and seen only through the window, and the glass lies over it. The VU scale on the
card was rebuilt on true arcs about that pivot (−20 … +3 VU, linear in voltage) so every mark sits
where the needle points for it.

Rendering is a scratch pipeline (Blender 4.3.2, Cycles, 128 samples, 100 px per model unit, crop
to the plate, contact shadows from a shadow catcher feathered to zero alpha at their edges). Re-run
it and replace the pictures and `UI/OpticalPartArt.swift` together; `tools/optical/faces.sh` checks
the result.

## Validation still needed on an iPad

Linux checks cannot compile the SwiftUI face or run the app. On a device: the iPad build compiles;
the face draws at the plate's shape with no outlines at several window sizes; knob, lever, IN and
power gestures feel right (drag weight, double-tap default, hover readouts with a trackpad); the
needle moves smoothly at 60 Hz; GPU and memory with several OPTICAL windows open; CPU per instance on
device (0.7 % of one core on the Linux build box); automation, MIDI Learn, undo and project recall
of every control; two units on one bus in a real session, live and in an offline bounce.
