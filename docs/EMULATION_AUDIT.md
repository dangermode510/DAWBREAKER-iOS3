# 500-series emulation audit

How close each 500-series module is to the analog circuit class it models, measured, not read
from the code. Every number below comes from `tools/emulation/check.sh`, which renders test
signals offline through the real module code (48 kHz, 256-frame blocks, module output only, no
rack Dry/Wet) and reads what a bench engineer would read off the hardware.

## Method

- **Circuit class.** Each module is matched to the class of hardware it models (FET limiting
  amplifier, optical leveller, console VCA bus compressor, passive LC program EQ, open-reel tape,
  BBD chorus, transistor ladder filter, and so on). The targets are the published behaviour of
  that class: attack and release times and how they are defined, static ratio and knee, band
  frequencies, gains and slopes, harmonic profile (second against third) and how it moves with
  level, noise, DC and frequency response.
- **Signals.** Steady sines (gain, harmonics, static curves), level steps on a 4 kHz carrier
  (attack and release as the 63 % time of the gain change in dB, the usual definition), long and
  short bursts (program-dependent release), impulses after a silent pre-roll (phaser notches,
  echo spectra), 5 ms noise bursts (decay time from the energy-decay curve), silence (noise floor).
- **Verdict.** MATCH: inside the window. CLOSE: outside by under half the window's width. OFF:
  further out. Every window is a gate in the check: it fails when a module drifts OFF.
- **Scope.** 81 listed modules. 42 model analog hardware and are measured against it. The other
  39 have no analog counterpart (digital delays and reverbs, pitch, imaging, metering, utilities,
  generators); they get a sanity pass (finite output, silence in gives silence out, no DC).

Run it: `SWIFTC=path/to/swiftc tools/emulation/check.sh` (about 30 s to build, 7 s to measure).
`EM_ONLY=danger.glow` measures one module.

## What was off, and what changed

Ranked by how far each module sat outside its class before this audit (sum of window widths
outside). These were fixed in the first pass; each module's table further down is the result after both passes.

| # | Module | Measured before | Cause | Fix |
|---|---|---|---|---|
| 1 | BLACK 76 | release 242 ms at the 50 ms setting; never released within 4 s at 1.1 s; −4.2 dB at 30 Hz | the release ran on the linear detector (slow in dB) and program dependence slowed it up to 3×; the DC blocker's corner sat at 38 Hz | RELEASE and ATTACK moved onto the gain-control voltage in dB (`GainSmoother`), program dependence capped at 1.6×; DC blocker at 3 Hz; the even-harmonic colour no longer leaves a DC step |
| 2 | PROGRAM EQ | flat setting −4.2 dB at 30 Hz; ATTEN 10 reached −23 dB; BOOST + ATTEN gave −4.8 dB at 40 Hz (cut, not the lift) | 38 Hz DC blocker; the attenuation shelf sat above the boost, so it won | boost is a resonant shelf at LOW FREQ (with its dip above), attenuation a broad shelf at 0.6 × LOW FREQ; DC blocker at 3 Hz |
| 3 | TAPE ECHO | first echo at 287 ms on a 420 ms setting | the delay time glided up from zero for 0.25 s after every load or reset, so the first echoes came early and swept in pitch | the first time after a reset is taken at once |
| 4 | PRE AMP | −11 dB at 20 Hz, −3 dB at 60 Hz with the high-pass off; −4.8 dB at 16 kHz on LINE | the tube stage's DC blocker ran at the 2× rate with the 48 kHz pole (corner 76 Hz); impedance and Miller poles too low | tube-stage DC blocker at 3 Hz at any rate; 1.2 kΩ and up stay within 1 dB to 16 kHz |
| 5 | GLOW | LIMIT: input up 10 dB, output down 3.4 dB (−20 → −10 dBFS); attack 3.5 ms | the cell read the output through a 12 ms detector; at 12:1 the lag over-reduced and the slow half held it for seconds | the light panel follows the program arriving at the cell; all timing is the cell's (10 ms attack, half in 60 ms, the rest over 1–15 s, slower after long reduction) |
| 6 | PRESS | release 584 ms at 150 ms; attack 0.75 ms at 3 ms | timing on the squared detector | timing on the gain-control voltage in dB |
| 7 | GLUE | release 277 ms at 0.1 s, 3.5 s at 1.2 s | same | same, AUTO keeps its 0.1 → 1.2 s program-dependent release |
| 8 | DESK | HIGH PASS 12 dB/oct | one biquad | third-order 18 dB/oct, as on the console |
| 9 | REEL | 0.06 % THD at the operating level, 0.95 % at +12 dB DRIVE | the tape curve reached 3 % only 17 dB over the operating level | new tape curve: 0.24 % at −18 dBFS, 3 % about 11 dB above, mostly third harmonic, no hard ceiling; DC blocker at 3 Hz |
| 10 | EQ COMP | RATIO 3 measured 1.68:1 | a feed-forward ratio formula on a feedback detector gives 1 + (1 − 1/R) | detector on the program arriving at the cell: RATIO is the static ratio |
| 11 | SVT CLASSIC | −15 dB at 40 Hz, −26 dB at 30 Hz; ULTRA HI +4.5 dB at 8 kHz; ULTRA LO +0.9 dB at 40 Hz | the tube-stage DC blocker (76 Hz, twice); shelf corners at the published frequency give half the gain there | DC blocker fixed (output trimmed 4.4 dB so levels hold); ULTRA HI corner 3.5 kHz (+8.6 dB at 8 kHz), ULTRA LO a 40 Hz bell |
| 12 | FAST | odd harmonics only | symmetric `tanh` | second harmonic that grows with reduction, as a FET stage makes |
| 13 | SAT-X | TUBE turned odd when driven (H2/H3 0.13 at MID 6) | a centred triode curve clips both sides alike | the triode is biased off centre (H2/H3 3.3 at MID 3, 1.2 at MID 6) |
| 14 | TAPE CASSETTE | second harmonic louder than the third | bias asymmetry term too large | asymmetry 0.06 → 0.02: odd-dominant, as tape is |

The tube-stage DC blocker (`TriodeStage`) is shared by BRITISH TUBE LEAD and FLEXI AMP too:
their deliberate coupling-capacitor low cuts (20–260 Hz) now do the shaping alone, so they gain
some low end. Every factory preset and chain is still within its level window
(`tools/modulepresets/check.sh`); two presets were re-levelled (BLACK 76 · Rap Vocal Pin OUTPUT
3 → −0.5, PRE AMP · Bass DI Warmth OUTPUT −6 → −10).

## Second pass: the follow-ups

The first pass left eleven modules outside their class as voicing choices. They are corrected
here, and every one of their windows is now a gate like the rest.

| # | Module | Measured before | Cause | Fix | After |
|---|---|---|---|---|---|
| 1 | CHORUS-1 | no noise at all (−240 dBFS) | the bucket-brigade lines were noiseless | each line gets its own hiss at its input, filtered by the line's clock filters | −84 dBFS |
| 2 | PRE AMP | DRIVE 3: 1.5 % THD at −18 dBFS; DRIVE 10: H2/H3 0.54 | DRIVE was linear (1.5 into the tube at 3); the triode idled at the bend, so hard drive clipped both halves alike | DRIVE on a log scale (0.05 … 4.3 into the stage); the triode idles nearer grid conduction (`TriodeStage` operating point 0.6; 0, as before, for the amp stages), the level kept by the slope there | 0.67 %; H2/H3 1.39 |
| 3 | ROTARY SPEAKER | drum at FAST 3.4 Hz | the measurement starts after a reset and the drum spun up from SLOW over about 5 s | after a load or reset both rotors start at the set speed; ACCEL still runs when SPEED changes while playing | 5.5 Hz |
| 4 | REEL | WOW 20: 10.4 cents | the 7.3 Hz flutter was a fifth of the swing | flutter is 6 % of the swing | 5.1 cents |
| 5 | TAPE CASSETTE | SATURATION 4: 0.39 % THD; 2 / 2: 24 cents | tape drive low at 4; the WOW / FLUTTER dials rose early | drive 1.2 + 3.8 × dial (the output is levelled); WOW / FLUTTER on a square curve (`TapeWobble.deck`), 10 unchanged | 0.68 %; 10.3 cents |
| 6 | SPRING | DECAY 5: 1.2 s; 7 kHz −7.9 dB in the tail | loop feedback low in the middle; loop low-pass 1.5 … 9 kHz | feedback 1 − 0.32 × 0.12^(DECAY/10) (about 0.9 … 4.5 s); loop low-pass 1 … 6 kHz; 140 Hz high-pass on the wet (the transducers pass little bass) | 1.95 s; −14.7 dB |
| 7 | PLATE | DECAY 0: 0.26 s; DECAY 5: 0.5 s while the readout said 2 s | feedback was a straight line in DECAY, unrelated to the readout | the readout time (0.5 … 6 s, log) sets the feedback, g = e^(−0.09 s / time), so the plate decays in the time it shows | 0.49 s at 0, 1.73 s at 5, 6.4 s at 10 |
| 8 | OPTO TREMOLO | DEPTH 50: 5.1 dB | gain linear in the cell's light | the swing is even in dB (the cell's resistance follows the log of the light): 30 dB × DEPTH at the lamp's darkest | 13.3 dB |
| 9 | EQ COMP | RELEASE 0.5 s measured 1.02 s | the release slowed up to 3× with the cell's memory | capped at 1.6× | 657 ms |
| 10 | ENSEMBLE | fast LFO read 9 Hz | not the module: three lines 120° apart cancel most of the 6 Hz in the sum, and mean crossings read a blend of it and its third | the check now reads the strongest rate in the pitch track | 7.2 Hz |
| 11 | DISTORTION | BIAS +1: H2/H3 0.08 | the offset (0.35) was tiny against the op-amp's ±9 V swing | offset 3.5 × BIAS against the swing, so one half-wave clips sooner and longer | 1.20 |

The level of every factory preset and chain is still inside its window
(`tools/modulepresets/check.sh`). PLATE presets now ring for the time their readout shows
(longer than before from DECAY 2 up); PRE AMP below DRIVE 6 is cleaner than before, at 10 as hot.

Measured, close enough to leave: GLOW's slow release after a 1 s hold (11 s to 90 %, inside the
class's 1 … 15 s), DESK's low-pass (15 dB/oct between 6 and 12 kHz: the 12 dB/oct filter steepens
near the top of the band at 48 kHz), BRITISH TUBE LEAD and FLEXI AMP (gain structure, presence and
tone stack inside their windows).

## Measured tables (after the fixes)

Output of `tools/emulation/check.sh` on this commit.

### BLACK 76 — FET limiting amplifier (class-A line amp, output transformer)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| ratio 4 above threshold | about 4:1 (3 … 5.5) | 4.02 :1 | MATCH |
| ratio 20 above threshold | limiting, 12:1 or more | 20.1 :1 | MATCH |
| attack, fastest | 20 µs class (≤ 0.5 ms at this resolution) | 0.00 ms | MATCH |
| attack, slowest | 800 µs (0.4 … 1.6 ms) | 1.25 ms | MATCH |
| release, fastest (63 %) | 50 ms (25 … 100) | 68.8 ms | MATCH |
| release, slowest (63 %) | 1.1 s (0.55 … 2.2 s) | 1627 ms | MATCH |
| THD, no reduction (−30 dBFS) | 0.02 … 0.5 % | 0.03 % | MATCH |
| THD at ~10 dB reduction | rises with reduction: 0.3 … 3 % | 1.53 % | MATCH |
| H2 / H3 at ~10 dB reduction | even-dominant (> 1) | 21.4 × | MATCH |
| response 30 Hz … 16 kHz, no reduction | flat within 1 dB | 0.04 dB | MATCH |
| noise floor | silent in, silent out | -240 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -127 dBFS | MATCH |

### FAST — FET compressor

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| ratio 4 above threshold | about 4:1 (3 … 5.5) | 4.26 :1 | MATCH |
| ratio 20 above threshold | 12:1 or more | 20.7 :1 | MATCH |
| attack at 0.1 ms | ≤ 0.5 ms | 0.25 ms | MATCH |
| release at 1 (100 ms) | 50 … 200 ms | 129 ms | MATCH |
| THD, no reduction (−30 dBFS) | 0.02 … 0.5 % | 0.03 % | MATCH |
| H2 / H3 at ~10 dB reduction | even-dominant (> 1) | 2.73 × | MATCH |
| noise floor | silent in, silent out | -240 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -110 dBFS | MATCH |

### GLOW — optical leveller (electro-luminescent cell, tube make-up)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| COMP ratio above the knee | about 3:1 (2.5 … 4.5) | 3.00 :1 | MATCH |
| LIMIT ratio above the knee | high: 8:1 … 30:1 | 12.0 :1 | MATCH |
| attack (63 %) | about 10 ms (5 … 20) | 10.8 ms | MATCH |
| reduction left 60 ms into the release | about half (0.06 s for 50 %): 35 … 65 % | 54.9 % | MATCH |
| time to 90 % release after a 1 s hold | complete release over 1 … 15 s | 11347 ms | MATCH |
| program dependence (left after 1 s: 6 s hold ÷ 0.3 s hold) | slower after long reduction: 1.2× or more | 1.25 × | MATCH |
| THD at −18 dBFS, no reduction | 0.05 … 0.5 % | 0.08 % | MATCH |
| H2 / H3 at −18 dBFS | even-dominant (> 1) | 71477 × | MATCH |
| response 30 Hz … 16 kHz | flat within 0.5 dB | 0.12 dB | MATCH |
| noise floor | silent in, silent out | -240 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -108 dBFS | MATCH |

### GLUE — console VCA bus compressor

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| ratio 4 above threshold | about 4:1 (3 … 5) | 4.00 :1 | MATCH |
| ratio 10 above threshold | about 10:1 (7 … 14) | 10.0 :1 | MATCH |
| attack at 10 ms (63 %) | 5 … 20 ms | 10.2 ms | MATCH |
| attack at 0.1 ms (63 %) | ≤ 1 ms | 0.25 ms | MATCH |
| release at 0.1 s (63 %) | 50 … 200 ms | 102 ms | MATCH |
| release at 1.2 s (63 %) | 0.6 … 2.4 s | 1202 ms | MATCH |
| AUTO: release after 5 s ÷ after 0.2 s | program dependent: 1.5× or more | 3.61 × | MATCH |
| THD, no reduction (−18 dBFS) | clean VCA: under 0.05 % | 0.00 % | MATCH |
| response 30 Hz … 16 kHz | flat within 0.3 dB | 0.00 dB | MATCH |
| noise floor | silent in, silent out | -240 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -173 dBFS | MATCH |

### PRESS — VCA compressor

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| ratio 4:1 above threshold | 3 … 5 | 4.00 :1 | MATCH |
| ratio 12:1 above threshold | 8 … 16 | 12.0 :1 | MATCH |
| attack at 3 ms (63 %) | 1.5 … 6 ms | 3.25 ms | MATCH |
| release at 150 ms (63 %) | 75 … 300 ms | 153 ms | MATCH |
| THD, no reduction (−30 dBFS) | clean VCA: under 0.05 % | 0.00 % | MATCH |
| noise floor | silent in, silent out | -240 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -240 dBFS | MATCH |

### DESK — large-format console channel (filters, 4-band EQ, gate, compressor)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| HIGH PASS slope (one octave below 200 Hz) | 18 dB/oct console filter (15 … 19) | 18.1 dB/oct | MATCH |
| LOW PASS slope (6 → 12 kHz, 3 kHz corner) | 12 dB/oct (steeper near the top of the band: 10 … 16) | 15.1 dB/oct | MATCH |
| HMF bell +15 dB at 1.5 kHz | 14 … 16 dB | 15.0 dB | MATCH |
| all EQ at 0 | flat within 0.1 dB | 0.00 dB | MATCH |
| compressor ratio 3 above threshold | 2.5 … 3.6 | 3.00 :1 | MATCH |
| compressor attack at 3 ms (63 %) | 1.5 … 6 ms | 2.25 ms | MATCH |
| gate RANGE 30 dB, closed | 27 … 33 dB of attenuation | 30.0 dB | MATCH |
| THD at −18 dBFS | clean console: under 0.01 % | 0.00 % | MATCH |
| noise floor | silent in, silent out | -240 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -240 dBFS | MATCH |

### EQ COMP — tube EQ into an optical-style compressor

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| LOW +12 at 30 Hz | shelf near full: 10 … 12.5 dB | 10.7 dB | MATCH |
| HIGH +12 at 16 kHz | shelf near full: 9 … 12.5 dB | 10.4 dB | MATCH |
| ratio 3 above threshold | 2.4 … 3.8 | 3.00 :1 | MATCH |
| attack (63 %) | optical: 5 … 20 ms | 12.2 ms | MATCH |
| release at 0.5 s (63 %) | 0.25 … 1 s | 657 ms | MATCH |
| all EQ at 0, comp out | flat within 0.2 dB | 0.00 dB | MATCH |
| noise floor | silent in, silent out | -240 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -240 dBFS | MATCH |

### SIBIL — de-esser (band-detected ducking)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| reduction on a 6.5 kHz tone 20 dB over threshold | close to RANGE 12 dB (9 … 12.5) | 12.0 dB | MATCH |
| reduction on 300 Hz at the same level | under 1 dB (band only) | 0.00 dB | MATCH |
| noise floor | silent in, silent out | -240 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -240 dBFS | MATCH |

### SILENCE — noise gate / expander

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| attenuation when closed (RANGE −60) | 55 … 62 dB | 60.0 dB | MATCH |
| open above threshold | 0 … 0.5 dB loss | 0.00 dB | MATCH |
| noise floor | silent in, silent out | -240 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -240 dBFS | MATCH |

### BRICK — digital brickwall limiter (no analog target)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| sample peak with +12 dB GAIN on a 0 dBFS tone | at or under CEILING −0.3 dBFS | -0.30 dBFS | MATCH |
| noise floor | silent in, silent out | -240 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -240 dBFS | MATCH |

### PROGRAM EQ — passive LC program EQ with tube make-up amplifier

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| LOW BOOST 10 at 60 Hz: most lift, 20 … 100 Hz | about +13.5 dB (11.5 … 16) | 14.1 dB | MATCH |
| LOW ATTEN 10 at 60 Hz: gain at 20 Hz | toward −17.5 dB (−19.5 … −12) | -14.3 dB | MATCH |
| BOOST + ATTEN 10 at 60 Hz: deep bass (40 Hz) | they don't cancel: net lift +2 … +10 dB | 6.21 dB | MATCH |
| BOOST + ATTEN 10 at 60 Hz: dip above | a dip of −1 … −8 dB (lowest of 80 … 500 Hz) | -3.64 dB | MATCH |
| HIGH BOOST 10 at 10 kHz | about +18 dB peak (15 … 19) | 16.0 dB | MATCH |
| HIGH ATTEN 10 at 10 kHz: gain at 16 kHz | shelf toward −16 dB (−17 … −11) | -14.2 dB | MATCH |
| all at 0 | flat within 0.5 dB | 0.04 dB | MATCH |
| THD at −18 dBFS | tube line amp: 0.05 … 0.5 % | 0.25 % | MATCH |
| H2 / H3 at −18 dBFS | even-dominant (> 1) | 31.8 × | MATCH |
| noise floor | silent in, silent out | -240 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -104 dBFS | MATCH |

### SCULPT — 4-band console EQ (shelves and bells)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| HM bell +15 dB at 1.5 kHz | 14 … 16 dB | 15.0 dB | MATCH |
| LF shelf +15 dB at 20 Hz | 13 … 16 dB | 14.7 dB | MATCH |
| all at 0 | flat within 0.1 dB | 0.00 dB | MATCH |
| THD at −18 dBFS | under 0.01 % | 0.00 % | MATCH |
| noise floor | silent in, silent out | -240 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -240 dBFS | MATCH |

### TONE CONTROL — active three-band tone control (shelving bass and treble)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| BASS +12 at 40 Hz | 9 … 12.5 dB | 10.7 dB | MATCH |
| TREBLE +12 at 14 kHz | 9 … 12.5 dB | 11.3 dB | MATCH |
| all at 0 | flat within 0.2 dB | 0.00 dB | MATCH |
| THD at −18 dBFS | under 0.01 % | 0.00 % | MATCH |
| noise floor | silent in, silent out | -240 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -240 dBFS | MATCH |

### SOUND IMPROVED — phase-alignment enhancer (band delays, dynamic high lift)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| low band delayed against the highs (60 Hz, PROCESS IN vs out) | about 2.5 ms (2 … 3) | 2.26 ms | MATCH |
| LO CONTOUR 10: lift at 60 Hz | +3 … +12 dB | 8.80 dB | MATCH |
| noise floor | silent in, silent out | -240 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -132 dBFS | MATCH |

### BRITISH TUBE LEAD — British all-tube lead head (cascaded triodes, passive tone stack, push-pull power amp)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| THD at GAIN 6, −18 dBFS | driven: 10 … 60 % | 32.6 % | MATCH |
| tone stack at noon: mid dip (500 Hz vs mean of 100 Hz, 3 kHz) | scooped: −2 … −12 dB | -2.35 dB | MATCH |
| PRESENCE 0 → 10 at 3.5 kHz | +2 … +8 dB | 4.20 dB | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -125 dBFS | MATCH |

### FLEXI AMP — multi-channel tube guitar amp

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| CLEAN, −24 dBFS: THD | under 3 % | 1.59 % | MATCH |
| LEAD, −24 dBFS: THD | 10 % or more | 25.9 % | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -131 dBFS | MATCH |

### JAZZ AMP 120 — solid-state stereo chorus combo

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| VOLUME 5, −18 dBFS, effect off: THD | famously clean: under 1 % | 0.06 % | MATCH |
| CHORUS: one side dry (pitch wobble, left) | under 1 cent | 0.01 cents | MATCH |
| CHORUS: other side modulated (pitch wobble, right) | 3 cents or more | 8.28 cents | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -122 dBFS | MATCH |

### PRE AMP — tube microphone / line preamp (single-ended triode, transformers)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| THD at DRIVE 3, −18 dBFS | 0.05 … 1 % | 0.67 % | MATCH |
| H2 / H3 at DRIVE 3 | even-dominant (> 1) | 841 × | MATCH |
| THD at DRIVE 10, −12 dBFS | 1 … 15 % | 12.1 % | MATCH |
| H2 / H3 at DRIVE 10 | still even-dominant (> 1) | 1.39 × | MATCH |
| HPF 80: gain at 40 Hz | −6 … −20 dB | -13.7 dB | MATCH |
| response 30 Hz … 16 kHz, HPF 20 | flat within 1 dB | 0.63 dB | MATCH |
| noise floor | tube hiss allowed, under −80 dBFS | -240 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -104 dBFS | MATCH |

### SVT CLASSIC — all-tube bass head (published tone-switch curves)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| MID FREQ 800 with MID +10: peak frequency | 800 Hz (700 … 920) | 849 Hz | MATCH |
| ULTRA HI on: change at 8 kHz | about +9 dB (6 … 12) | 8.60 dB | MATCH |
| ULTRA LO on: change at 40 Hz | about +2 dB (0.5 … 4) | 1.90 dB | MATCH |
| ULTRA LO on: change at 500 Hz | about −10 dB (−13 … −6) | -9.96 dB | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -116 dBFS | MATCH |

### CABINET — guitar / bass speaker cabinet and microphone

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| 4×12 CLOSED: 7 kHz vs 1 kHz | guitar speakers roll off: −10 dB or lower | -11.2 dB | MATCH |
| 4×12 CLOSED: 60 Hz vs 1 kHz | closed-back low end held: −10 … +4 dB | 1.35 dB | MATCH |
| 1×15 BASS: 50 Hz vs 1 kHz | bass cabinet reaches low: −6 … +6 dB | 4.74 dB | MATCH |
| noise floor | silent in, silent out | -240 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -97.4 dBFS | MATCH |

### REEL — open-reel tape machine (record/replay heads, bias, tape)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| THD at reference level (−18 dBFS), DRIVE 0 | 0.2 … 1.5 % | 0.23 % | MATCH |
| H3 / H2 at reference level | odd-dominant tape (H3 > H2) | 382319 × | MATCH |
| THD at +12 DRIVE (past the operating level) | 2 … 8 % | 3.21 % | MATCH |
| head bump at 15 ips (peak 30 … 150 Hz vs 1 kHz) | +0.5 … +3 dB | 2.37 dB | MATCH |
| HF compression: 10 kHz at −6 vs −30 dBFS, DRIVE +6 | high-level highs drop: −0.5 dB or lower | -2.67 dB | MATCH |
| wow and flutter at WOW 20 (pitch, peak to peak) | pro machine: 0.5 … 8 cents | 5.13 cents | MATCH |
| hiss at HISS 10 | −95 … −65 dBFS | -75.5 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -79.6 dBFS | MATCH |

### TAPE CASSETTE — compact-cassette deck (narrow tape, low speed)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| TYPE II at −30 dBFS: 12 kHz vs 1 kHz | −8 … 0 dB | -1.69 dB | MATCH |
| HF saturation: 10 kHz at −6 vs −30 dBFS | early HF overload: −1 dB or lower | -8.77 dB | MATCH |
| THD at −18 dBFS, SATURATION 4 | 0.5 … 4 % | 0.68 % | MATCH |
| H3 / H2 | odd-dominant (> 1) | 2.30 × | MATCH |
| wow and flutter at 2 / 2 (pitch, peak to peak) | 3 … 20 cents | 10.3 cents | MATCH |
| hiss at NOISE 2 | −70 … −45 dBFS | -51.5 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -104 dBFS | MATCH |

### PHONOGRAPH — acoustic / early electric record playback

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| 78 rpm: 8 kHz vs 1 kHz | narrow band: −6 dB or lower | -32.5 dB | MATCH |
| 78 rpm: 60 Hz vs 1 kHz | thin lows: −3 dB or lower | -38.0 dB | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -85.8 dBFS | MATCH |

### SAT-X — multiband saturation: tube / tape / transistor transfer curves

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| TUBE at MID 3: H2 / H3 at −12 dBFS | even-dominant (> 1) | 3.33 × | MATCH |
| TUBE at MID 6: H2 / H3 at −12 dBFS | still even-dominant when driven (> 1) | 1.21 × | MATCH |
| TAPE: H3 / H2 | odd-dominant (> 1) | 11604 × | MATCH |
| TRANS: H3 / H2 | odd-dominant (> 1) | 14736 × | MATCH |
| TRANS vs TAPE THD at the same drive | transistor clips harder (> 1×) | 1.98 × | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -137 dBFS | MATCH |

### DISTORTION — solid-state hard-clipping pedal (op-amp gain, diodes to ground)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| THD at DRIVE 6, −18 dBFS | heavy: 15 % or more | 40.7 % | MATCH |
| H3 / H2 at BIAS 0 | symmetric clipping: odd-dominant (> 3) | 489948 × | MATCH |
| H2 / H3 at BIAS +1 | asymmetry adds even: 0.2 or more | 1.20 × | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -144 dBFS | MATCH |

### OVER — overdrive: TUBE (triode stage) or DIODE (diodes in the op-amp loop)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| TUBE: H2 / H3 at DRIVE 4, −18 dBFS | even present (> 0.3) | 0.40 × | MATCH |
| DIODE: H3 / H2 | symmetric: odd-dominant (> 3) | 403911 × | MATCH |
| DIODE: 100 Hz kept clean (THD on 100 Hz ÷ on 1 kHz) | lows pass under the clipping (< 0.7) | 0.00 × | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -143 dBFS | MATCH |

### CHORUS-1 — bucket-brigade chorus / vibrato ensemble

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| VIBRATO: wet path 10 kHz vs 1 kHz | BBD clock filters: −3 … −30 dB | -12.3 dB | MATCH |
| VIBRATO at RATE 4, DEPTH 4: pitch swing | 5 … 60 cents | 21.2 cents | MATCH |
| VIBRATO rate at 4 | 1 … 6 Hz | 1.50 Hz | MATCH |
| noise floor | BBD hiss: −95 … −65 dBFS | -84.3 dBFS | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -91.6 dBFS | MATCH |

### ENSEMBLE — string-machine ensemble (three BBD lines, slow + fast LFOs)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| ENSEMBLE: pitch swing | 5 … 60 cents | 46.0 cents | MATCH |
| ENSEMBLE: fast LFO rate | vibrato component 4 … 9 Hz (strongest in the pitch track) | 7.20 Hz | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -82.7 dBFS | MATCH |

### OPTO TREMOLO — photocell amp tremolo (lamp / LED into an LDR)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| DEPTH 100: level swing | deep: 12 dB or more | 26.6 dB | MATCH |
| RATE 5: rate | amp tremolo range: 3 … 8 Hz | 5.00 Hz | MATCH |
| DEPTH 50: level swing | 6 … 20 dB | 13.3 dB | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -169 dBFS | MATCH |

### PHAZER 90 — four-stage all-pass phaser (orange pedal)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| notches, SPEED 0 | two (four stages) | 2.00  | MATCH |
| BLOCK peak above SCRIPT peak (resonance) | feedback adds 1 … 8 dB | 2.97 dB | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -92.3 dBFS | MATCH |

### PHAZER 10 — two-to-ten stage all-pass phaser

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| notches at 4 stages | two | 2.00  | MATCH |
| notches at 10 stages | five | 5.00  | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -87.8 dBFS | MATCH |

### SMALL PHAZER — small all-pass phaser (four stages, as built)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| notches | two (four stages) | 2.00  | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -88.1 dBFS | MATCH |

### ROTARY SPEAKER — rotating horn and drum speaker cabinet

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| FAST: horn rate (pitch on 3 kHz) | about 6.7 Hz (5.5 … 7.5) | 6.29 Hz | MATCH |
| FAST: drum rate (level on 150 Hz) | a little slower, 4.5 … 6.8 Hz | 5.51 Hz | MATCH |
| SLOW: horn rate | about 0.8 Hz (0.5 … 1.2) | 0.77 Hz | MATCH |
| FAST: horn pitch swing | Doppler: 10 … 80 cents | 48.5 cents | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -83.3 dBFS | MATCH |

### FLANGER — flanger (short swept delay with feedback)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| notches with feedback 0, DEPTH 0, DELAY 2 ms | comb: 8 or more | 33.0  | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -106 dBFS | MATCH |

### FILTER M — four-pole transistor-ladder low-pass

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| 24 dB slope (2 → 4 kHz above a 500 Hz cutoff) | −21 … −25 dB/oct | -23.0 dB/oct | MATCH |
| gain at cutoff, EMPHASIS 0 | four poles at −3 dB each: −14 … −9 dB | -12.1 dB | MATCH |
| bass loss at EMPHASIS 8 (60 Hz) | ladder loses lows: −2 … −9 dB | -6.31 dB | MATCH |
| 12 dB setting slope | −10 … −13 dB/oct | -11.5 dB/oct | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -240 dBFS | MATCH |

### FILTER R — four-pole OTA synth low-pass

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| 24 dB slope | −21 … −25 dB/oct | -23.0 dB/oct | MATCH |
| 12 dB slope | −10 … −13 dB/oct | -11.5 dB/oct | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -121 dBFS | MATCH |

### FILTER C — two-pole state-variable synth filter

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| 12 dB slope | −10 … −13 dB/oct | -12.1 dB/oct | MATCH |
| bass held at RES 8 (60 Hz) | no ladder loss: −1.5 … +1.5 dB | 0.21 dB | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -240 dBFS | MATCH |

### WAH — inductor wah pedal (resonant band-pass)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| heel down: centre | 300 … 550 Hz | 318 Hz | MATCH |
| toe down: centre | 1.6 … 2.8 kHz | 2201 Hz | MATCH |
| peak Q at Q 5 | 2 … 8 | 5.01  | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -100 dBFS | MATCH |

### AUTO WAH — envelope-controlled filter pedal

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| UP: louder input moves the peak up (−10 vs −40 dBFS) | an octave or more (≥ 2×) | 9.24 × | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -160 dBFS | MATCH |

### TAPE ECHO — tape-loop echo (record/replay heads, saturating feedback)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| each repeat darker (brightness repeat 2 ÷ repeat 1) | under 0.9 | 0.69 × | MATCH |
| FEEDBACK 110: peak after 8 s | self-oscillates but stays bounded: −30 … +3 dBFS | -14.8 dBFS | MATCH |
| first echo time at 420 ms | within 3 % | 420 ms | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -94.5 dBFS | MATCH |

### PLATE — steel plate reverb (damper-set decay)

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| decay at DECAY 0 | short plate: 0.4 … 1.5 s | 0.49 s | MATCH |
| decay at DECAY 10 | long plate: 3.5 … 8 s | 6.44 s | MATCH |
| bright: 8 kHz vs 1 kHz in the tail, DAMP 0 | −8 dB or brighter | -5.80 dB | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -96.9 dBFS | MATCH |

### SPRING — two/three-spring reverb tank

| Parameter | Expected | Measured | Verdict |
|---|---|---|---|
| decay at DECAY 5 | 1.5 … 4 s | 1.95 s | MATCH |
| band-limited: 7 kHz vs 1 kHz in the tail | springs roll off: −10 dB or lower | -14.7 dB | MATCH |
| band-limited: 80 Hz vs 1 kHz in the tail | thin lows: −6 dB or lower | -15.5 dB | MATCH |
| DC on a loud 1 kHz tone | none (blocked) | -106 dBFS | MATCH |

### Digital by design (no analog target): sanity

| Module | Noise floor | DC | Finite |
|---|---|---|---|
| DIGITAL DISTORTION | has a noise control | -240 dBFS | yes |
| LO-FI | has a noise control | -78.2 dBFS | yes |
| AM MODULATION | -240 dBFS | -240 dBFS | yes |
| AUTO PAN | -240 dBFS | -198 dBFS | yes |
| CHORUS | -240 dBFS | -95.1 dBFS | yes |
| FM MODULATION | -240 dBFS | -240 dBFS | yes |
| MULTI CHORUS | -240 dBFS | -83.5 dBFS | yes |
| SLICER | -240 dBFS | -98.1 dBFS | yes |
| TREMOLO | -240 dBFS | -218 dBFS | yes |
| DIGITAL DELAY | -240 dBFS | -99 dBFS | yes |
| REVERSE | -240 dBFS | -128 dBFS | yes |
| ENV FILTER | -240 dBFS | -166 dBFS | yes |
| FILTER FORMANT | -240 dBFS | -225 dBFS | yes |
| FILTER PHAZER | -240 dBFS | -89.7 dBFS | yes |
| LFO FILTER | -240 dBFS | -167 dBFS | yes |
| AMBIENCE | -240 dBFS | -101 dBFS | yes |
| CONVEROOM | -240 dBFS | -124 dBFS | yes |
| DIRECT | -240 dBFS | -240 dBFS | yes |
| GATED REVERB | -240 dBFS | -101 dBFS | yes |
| HALL REVERB | -240 dBFS | -87.3 dBFS | yes |
| INVERSE | -240 dBFS | -101 dBFS | yes |
| ROOM REVERB | -240 dBFS | -78.0 dBFS | yes |
| STEREO IMAGER | -240 dBFS | -144 dBFS | yes |
| BANDPRESS | -240 dBFS | -154 dBFS | yes |
| TRANSIENT | -240 dBFS | -240 dBFS | yes |
| MASTER | -240 dBFS | -143 dBFS | yes |
| EDGE | -240 dBFS | -240 dBFS | yes |
| CRUSH | -240 dBFS | -62.0 dBFS | yes |
| SPACE | -240 dBFS | -124 dBFS | yes |
| TUNE | -240 dBFS | -99 dBFS | yes |
| NOTE | -240 dBFS | -240 dBFS | yes |
| SHIFT | -240 dBFS | -101 dBFS | yes |
| VOXFORM | -240 dBFS | -240 dBFS | yes |
| TUNER | -240 dBFS | -240 dBFS | yes |
| SCOPE | -240 dBFS | -240 dBFS | yes |
| TRIM | -240 dBFS | -240 dBFS | yes |
| SPLIT | -240 dBFS | -240 dBFS | yes |
| TEST | has a noise control | -240 dBFS | yes |
| RESTORE | -240 dBFS | -147 dBFS | yes |
