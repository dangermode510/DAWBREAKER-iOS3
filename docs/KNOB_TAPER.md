# Knob taper audit

Every continuous knob is rendered on the real DSP at every 1 % of its travel by
`tools/knobtaper/check.sh` (R KNOB TAPER). For each knob the check asks:

- **READOUT**: the text the knob shows has its unit (%, dB, Hz, ms, s, st, ct …), reads back to
  the same travel, and moves one way only. The value shows while turning, from the same parameter
  map the DSP reads.
- **TRAVEL**: no 10 % span is flat and the first 1 % already changes the sound (no dead zone).
- **EVEN**: amount knobs (MIX, DEPTH, AMOUNT …): x % of the knob gives about x % of the effect
  (within 20 points; 10 % gives at least 4 %). Mix knobs follow MixLaw's early-in curve.
- **RESPONSE**: a jump from 20 % to 80 % (and back) is 90 % heard within 8 ms of an instant jump
  (the glide itself takes 3.5 ms), and adds no click (no burst above 8 kHz over either steady
  setting).

A finding the circuit explains (a passive tone stack, a threshold above the test program, a supply
that sags) is printed as a note with its reason (`KnobClass` in tools/knobtaper/taper.swift), not
failed. "Settles with the sound" means the sound itself carries the old setting (a compressor's
release, a reverb tail, an LFO's phase), so there is no fixed arrival time to measure; the knob
still glides in 1.5 ms.

Stored values keep their meaning everywhere: old songs, presets and automation sound the same.

## How the glide works now

- Every knob glides on its travel for 1.5 ms (`ControlGlide.seconds`; was a glide stepped once per
  buffer, about 200 ms at 256 frames). While anything glides a module renders in 16-frame slices.
- Gains and mixes ramp per sample (`GainRamp`); delay times crossfade over 5 ms (`CrossfadeTap`);
  filters are Direct Form I so a coefficient glide never clicks; reverb line lengths slew
  (`LengthSlew`).
- Unit-less dials read what the DSP applies (amp gains in dB, tone stacks as a percentage of the
  pot, counts as voices / stages), from formulas the DSP and readout share (`DialLaw`).
- Stock plug-ins get the same 1.5 ms glide from their host (`KitMailbox`; before, a knob jumped
  unsmoothed at the next audio block). While a knob glides the host renders 16-frame slices; a
  note starts at the knob's new value, not part-way through the glide; a song start or seek takes
  every value at once. Output, mix, width and threshold gains ramp per sample (`GainRamp`).
- MS26's de-zipper (levels, cutoffs, resonance, drive, DRONE, SUSTAIN) has a 1.5 ms time
  constant (`MS26ControlGlide`, was 5 ms).
- Readouts of stock plug-ins show st / ct / × / Hz / Q / ratio and the value a limit holds them at;
  TAPGRID tap times show the grid step they play when SYNC is on.

## 500-series modules (530 knobs: 0 failing, 99 notes)

"What was wrong" is the same audit run on the code before this change.

| Unit | Knob | Reads 0 / 50 / 100 % | What was wrong | What changed | Result |
|---|---|---|---|---|---|
| BLACK 76 | INPUT | -12.0 dB / +12.0 dB / +36.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| BLACK 76 | OUTPUT | -24.0 dB / -6.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.0 ms |
| BLACK 76 | ATTACK | 20 µs / 126 µs / 800 µs | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: little to act on in the test program there |
| BLACK 76 | RELEASE | 50.0 ms / 234.5 ms / 1.10 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| BRITISH TUBE LEAD | GAIN | -34.0 dB / -11.5 dB / +0.0 dB | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → -34.0 dB / -11.5 dB / +0.0 dB | pass, settles with the sound; note: the power supply sags about 12 ms after a gain rise, so the first moment is hotter (a 30 ms glide still does it) |
| BRITISH TUBE LEAD | TREBLE | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 241.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 1.5 ms (was 241.5) | pass, 1.5 ms |
| BRITISH TUBE LEAD | MIDDLE | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 243.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 2.0 ms (was 243.5) | pass, 2.0 ms |
| BRITISH TUBE LEAD | BASS | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, 3.5 ms; note: its bass pot does little near the top and at the very bottom, as the circuit does |
| BRITISH TUBE LEAD | PRESENCE | -3.0 dB / +2.0 dB / +7.0 dB | readout had no unit ("0.0" has no unit); heard after 226.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → -3.0 dB / +2.0 dB / +7.0 dB; heard in 3.5 ms (was 226.0) | pass, 3.5 ms |
| BRITISH TUBE LEAD | MASTER | -inf dB / -9.6 dB / +0.0 dB | readout had no unit ("0.0" has no unit); heard after 243.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → -inf dB / -9.6 dB / +0.0 dB; heard in 2.0 ms (was 243.0) | pass, 2.0 ms; note: more MASTER adds little |
| CABINET | POSITION | 0 % / 50 % / 100 % | heard after 247.0 ms to 90 % | heard in 3.5 ms (was 247.0) | pass, 3.5 ms |
| CABINET | DISTANCE | 0.5 m / 2.8 m / 5.0 m | nothing | glide now 1.5 ms (was about 200 ms) | pass, 2.0 ms |
| CABINET | LOW CUT | 20.0 Hz / 63.2 Hz / 200 Hz | heard after 228.5 ms to 90 % | heard in 4.0 ms (was 228.5) | pass, 4.0 ms |
| CABINET | HIGH CUT | 5.00 kHz / 10.0 kHz / 20.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 3.0 ms |
| CABINET | ROOM | 0 % / 50 % / 100 % | heard after 194.0 ms to 90 % | heard in 0.5 ms (was 194.0) | pass, 0.5 ms |
| CABINET | LEVEL | -12.0 dB / +0.0 dB / +12.0 dB | heard after 275.5 ms to 90 % | heard in 1.5 ms (was 275.5) | pass, 1.5 ms |
| FLEXI AMP | GAIN | -34.0 dB / -11.5 dB / +0.0 dB | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → -34.0 dB / -11.5 dB / +0.0 dB | pass, settles with the sound |
| FLEXI AMP | BASS | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, 3.0 ms; note: its bass pot does little near the top and at the very bottom, as the circuit does |
| FLEXI AMP | MID | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 232.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 2.0 ms (was 232.5) | pass, 2.0 ms |
| FLEXI AMP | TREBLE | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 214.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 1.5 ms (was 214.0) | pass, 1.5 ms |
| FLEXI AMP | PRESENCE | -3.0 dB / +2.0 dB / +7.0 dB | readout had no unit ("0.0" has no unit); heard after 226.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → -3.0 dB / +2.0 dB / +7.0 dB; heard in 2.0 ms (was 226.0) | pass, 2.0 ms |
| FLEXI AMP | MASTER | -inf dB / -9.6 dB / +0.0 dB | readout had no unit ("0.0" has no unit); heard after 231.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → -inf dB / -9.6 dB / +0.0 dB; heard in 2.5 ms (was 231.5) | pass, 2.5 ms; note: more MASTER adds little |
| JAZZ AMP 120 | VOLUME | -18.0 dB / -3.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 3.5 ms |
| JAZZ AMP 120 | TREBLE | -15.0 dB / +0.0 dB / +15.0 dB | heard after 247.0 ms to 90 % | heard in 0.5 ms (was 247.0) | pass, 0.5 ms |
| JAZZ AMP 120 | MIDDLE | -12.0 dB / +0.0 dB / +12.0 dB | heard after 252.5 ms to 90 % | heard in 1.0 ms (was 252.5) | pass, 1.0 ms |
| JAZZ AMP 120 | BASS | -15.0 dB / +0.0 dB / +15.0 dB | heard after 264.5 ms to 90 % | heard in 0.5 ms (was 264.5) | pass, 0.5 ms |
| JAZZ AMP 120 | CHORUS RATE | 0.10 Hz / 0.89 Hz / 8.00 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| JAZZ AMP 120 | CHORUS DEPTH | 0 ms / 1.60 ms / 3.20 ms | heard after 243.0 ms to 90 % | heard in 0.5 ms (was 243.0) | pass, 0.5 ms |
| JAZZ AMP 120 | REVERB | -inf dB / -10.5 dB / -4.4 dB | readout had no unit ("0.0" has no unit); heard after 205.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → -inf dB / -10.5 dB / -4.4 dB; heard in 0.5 ms (was 205.0) | pass, 0.5 ms |
| PRE AMP | INPUT GAIN | -10.0 dB / +10.0 dB / +30.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 1.5 ms |
| PRE AMP | OUTPUT | -30.0 dB / -10.0 dB / +10.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.0 ms |
| PRE AMP | DRIVE | -8.0 dB / +6.8 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: −8 … −2 dB into the tube stays clean (the readout says so) |
| SVT CLASSIC | GAIN | -26.0 dB / -10.8 dB / +0.0 dB | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → -26.0 dB / -10.8 dB / +0.0 dB | pass, settles with the sound |
| SVT CLASSIC | BASS | -15.0 dB / +0.0 dB / +15.0 dB | heard after 224.0 ms to 90 % | heard in 0.0 ms (was 224.0) | pass, 0.0 ms |
| SVT CLASSIC | MID LEVEL | -10.0 dB / +0.0 dB / +10.0 dB | heard after 214.0 ms to 90 % | heard in 3.5 ms (was 214.0) | pass, 3.5 ms |
| SVT CLASSIC | TREBLE | -15.0 dB / +0.0 dB / +15.0 dB | heard after 217.5 ms to 90 % | heard in 0.5 ms (was 217.5) | pass, 0.5 ms |
| SVT CLASSIC | MASTER | -4.4 dB / +5.1 dB / +9.5 dB | readout had no unit ("0.0" has no unit); heard after 246.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → -4.4 dB / +5.1 dB / +9.5 dB; heard in 0.0 ms (was 246.5) | pass, 0.0 ms |
| TONE CONTROL | BASS | -12.0 dB / +0.0 dB / +12.0 dB | heard after 255.5 ms to 90 % | heard in 0.0 ms (was 255.5) | pass, 0.0 ms |
| TONE CONTROL | MID | -12.0 dB / +0.0 dB / +12.0 dB | heard after 248.5 ms to 90 % | heard in 2.5 ms (was 248.5) | pass, 2.5 ms |
| TONE CONTROL | TREBLE | -12.0 dB / +0.0 dB / +12.0 dB | heard after 265.0 ms to 90 % | heard in 4.0 ms (was 265.0) | pass, 4.0 ms |
| TONE CONTROL | OUTPUT | -18.0 dB / -3.0 dB / +12.0 dB | heard after 274.0 ms to 90 % | heard in 5.0 ms (was 274.0) | pass, 5.0 ms |
| EQ COMP | LOW | -12.0 dB / +0.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| EQ COMP | HIGH | -12.0 dB / +0.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| EQ COMP | MID FREQ | 250 Hz / 1.00 kHz / 4.00 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| EQ COMP | MID GAIN | -12.0 dB / +0.0 dB / +12.0 dB | heard after 219.5 ms to 90 % | heard in 0.0 ms (was 219.5) | pass, 0.0 ms |
| EQ COMP | THRESHOLD | -30.0 dB / -15.0 dB / +0.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: little to act on in the test program there |
| EQ COMP | RATIO | 2.0:1 / 6.0:1 / 10:1 | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: little to act on in the test program there |
| EQ COMP | RELEASE | 100 ms / 1.05 s / 2.00 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: a time past what the 0.8 s test render can hear |
| EQ COMP | OUTPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 273.5 ms to 90 % | heard in 4.5 ms (was 273.5) | pass, 4.5 ms |
| PROGRAM EQ | LOW BOOST | +0.0 dB / +6.8 dB / +13.5 dB | heard after 216.0 ms to 90 % | heard in 0.5 ms (was 216.0) | pass, 0.5 ms |
| PROGRAM EQ | LOW ATTEN | +0.0 dB / -8.8 dB / -17.5 dB | heard after 230.5 ms to 90 % | heard in 0.0 ms (was 230.5) | pass, 0.0 ms |
| PROGRAM EQ | HIGH BOOST | +0.0 dB / +8.0 dB / +16.0 dB | heard after 246.5 ms to 90 % | heard in 4.0 ms (was 246.5) | pass, 4.0 ms |
| PROGRAM EQ | BANDWIDTH | Q 2.2 / Q 0.9 / Q 0.6 | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| PROGRAM EQ | HIGH ATTEN | +0.0 dB / -8.0 dB / -16.0 dB | heard after 246.0 ms to 90 % | heard in 3.5 ms (was 246.0) | pass, 3.5 ms |
| SOUND IMPROVED | PROCESS | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 237.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 2.5 ms (was 237.5) | pass, 2.5 ms |
| SOUND IMPROVED | LO CONTOUR | +0.0 dB / +6.0 dB / +12.0 dB | heard after 242.0 ms to 90 % | heard in 3.5 ms (was 242.0) | pass, 3.5 ms |
| SOUND IMPROVED | TUNE | 1.20 kHz / 2.68 kHz / 6.00 kHz | heard after 265.0 ms to 90 % | heard in 2.5 ms (was 265.0) | pass, 2.5 ms |
| SOUND IMPROVED | OUTPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 271.0 ms to 90 % | heard in 3.5 ms (was 271.0) | pass, 3.5 ms |
| DIGITAL DISTORTION | DRIVE | +0.0 dB / +18.0 dB / +36.0 dB | heard after 235.5 ms to 90 % | heard in 2.5 ms (was 235.5) | pass, 2.5 ms |
| DIGITAL DISTORTION | CLIP | -24.0 dB / -12.0 dB / +0.0 dB | heard after 234.0 ms to 90 % | heard in 3.0 ms (was 234.0) | pass, 3.0 ms |
| DIGITAL DISTORTION | BITS | 4.0 bit / 10.0 bit / 16.0 bit | nothing | glide now 1.5 ms (was about 200 ms) | pass, 6.0 ms; note: the top bits change it 6 dB each, far under the 4-bit swing |
| DIGITAL DISTORTION | RATE | 1.00 kHz / 6.93 kHz / 48.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: each new rate re-steps the waveform |
| DIGITAL DISTORTION | TONE | -12.0 dB / +0.0 dB / +12.0 dB | heard after 219.0 ms to 90 %; click: +16 dB above 8 kHz (-55 dBFS) | heard in 3.0 ms (was 219.0) | pass, 3.0 ms |
| DIGITAL DISTORTION | OUTPUT | -inf dB / -30.0 dB / +0.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.0 ms |
| PHONOGRAPH | AGE | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 229.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 2.5 ms (was 229.5) | pass, 2.5 ms |
| PHONOGRAPH | CRACKLE | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, settles with the sound; note: the crackle itself is clicks |
| PHONOGRAPH | NOISE | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 199.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 2.0 ms (was 199.0) | pass, 2.0 ms |
| PHONOGRAPH | WOBBLE | ±0 ms / ±1.10 ms / ±2.20 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 1.5 ms |
| PHONOGRAPH | TONE | -12.0 dB / +0.0 dB / +12.0 dB | heard after 265.5 ms to 90 % | heard in 3.5 ms (was 265.5) | pass, 3.5 ms |
| PHONOGRAPH | OUTPUT | -24.0 dB / -6.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 3.5 ms |
| TAPE CASSETTE | INPUT | -12.0 dB / +3.0 dB / +18.0 dB | heard after 247.0 ms to 90 % | heard in 4.5 ms (was 247.0) | pass, 4.5 ms |
| TAPE CASSETTE | SATURATION | -4.4 dB / +7.2 dB / +12.0 dB | heard after 238.5 ms to 90 % | heard in 0.5 ms (was 238.5) | pass, 0.5 ms |
| TAPE CASSETTE | WOW | ±0 ms / ±2.25 ms / ±9.00 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.5 ms |
| TAPE CASSETTE | FLUTTER | ±0 ms / ±200 µs / ±800 µs | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| TAPE CASSETTE | NOISE | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 189.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 2.5 ms (was 189.0) | pass, 2.5 ms |
| TAPE CASSETTE | OUTPUT | -24.0 dB / -6.0 dB / +12.0 dB | heard after 276.0 ms to 90 % | heard in 5.0 ms (was 276.0) | pass, 5.0 ms |
| DISTORTION | DRIVE | +1.0 dB / +33.8 dB / +66.7 dB | heard after 277.5 ms to 90 % | heard in 0.5 ms (was 277.5) | pass, 0.5 ms; note: more gain adds little |
| DISTORTION | TONE | 475 Hz / 3.89 kHz / 31.8 kHz | heard after 240.0 ms to 90 % | heard in 3.0 ms (was 240.0) | pass, 3.0 ms |
| DISTORTION | LOW CUT | 20.0 Hz / 100 Hz / 500 Hz | nothing | heard in 8.5 ms (was 276.5) | pass, 8.5 ms; note: its phase settles over a few cycles |
| DISTORTION | HIGH CUT | 2.00 kHz / 6.32 kHz / 20.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 2.0 ms |
| DISTORTION | BIAS | -100 % / 0 % / +100 % | readout had no unit ("-1.00" has no unit); heard after 261.5 ms to 90 % | readout -1.00 / +0.00 / +1.00 → -100 % / 0 % / +100 %; heard in 0.0 ms (was 261.5) | pass, 0.0 ms |
| DISTORTION | OUTPUT | -30.0 dB / -12.0 dB / +6.0 dB | heard after 283.0 ms to 90 % | heard in 4.0 ms (was 283.0) | pass, 4.0 ms |
| LO-FI | BITS | 4.0 bit / 10.0 bit / 16.0 bit | nothing | glide now 1.5 ms (was about 200 ms) | pass, 6.0 ms; note: the top bits change it 6 dB each, far under the 4-bit swing |
| LO-FI | RATE | 2.00 kHz / 9.80 kHz / 48.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| LO-FI | WOW | ±0 ms / ±4.24 ms / ±12.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| LO-FI | FLUTTER | ±0 ms / ±354 µs / ±1.00 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| LO-FI | NOISE | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 205.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 3.0 ms (was 205.5) | pass, 3.0 ms |
| LO-FI | TONE | 2.50 kHz / 6.61 kHz / 17.5 kHz | heard after 267.0 ms to 90 % | heard in 4.0 ms (was 267.0) | pass, 4.0 ms |
| LO-FI | DRIVE | +0.0 dB / +10.9 dB / +15.6 dB | heard after 231.0 ms to 90 % | heard in 3.0 ms (was 231.0) | pass, 3.0 ms |
| LO-FI | OUTPUT | -24.0 dB / -6.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 2.5 ms |
| SAT-X | LOW DRIVE | +0.0 dB / +13.5 dB / +24.1 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 2.0 ms |
| SAT-X | MID DRIVE | +0.0 dB / +13.5 dB / +24.1 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 3.5 ms |
| SAT-X | HIGH DRIVE | +0.0 dB / +13.5 dB / +24.1 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 3.0 ms |
| SAT-X | OUTPUT | -18.0 dB / -6.0 dB / +6.0 dB | heard after 286.0 ms to 90 % | heard in 4.0 ms (was 286.0) | pass, 4.0 ms |
| SAT-X | LOW XOVER | 60.0 Hz / 190 Hz / 600 Hz | heard after 284.0 ms to 90 % | heard in 5.5 ms (was 284.0) | pass, 5.5 ms |
| SAT-X | HIGH XOVER | 1.50 kHz / 4.24 kHz / 12.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 3.5 ms |
| AM MODULATION | RATE | 0.05 Hz / 0.71 Hz / 10.0 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| AM MODULATION | DEPTH | 0 % / 50 % / 100 % | heard after 229.5 ms to 90 % | heard in 3.0 ms (was 229.5) | pass, 3.0 ms |
| AM MODULATION | CARRIER | 0.50 Hz / 31.6 Hz / 2.00 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| AM MODULATION | BIAS | 0 % / 50 % / 100 % | heard after 229.5 ms to 90 % | heard in 3.0 ms (was 229.5) | pass, 3.0 ms |
| AM MODULATION | SPREAD | 0 % / 50 % / 100 % | heard after 254.5 ms to 90 % | heard in 3.5 ms (was 254.5) | pass, 3.5 ms |
| AM MODULATION | OUTPUT | -24.0 dB / -6.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.0 ms |
| AUTO PAN | RATE | 0.05 Hz / 1.00 Hz / 20.0 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| AUTO PAN | DEPTH | 0 % / 50 % / 100 % | heard after 219.0 ms to 90 % | heard in 2.5 ms (was 219.0) | pass, 2.5 ms |
| AUTO PAN | PHASE | 0° / 90° / 180° | heard after 175.0 ms to 90 % | heard in 4.5 ms (was 175.0) | pass, 4.5 ms |
| AUTO PAN | SHAPE | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 4.0 ms; note: between sine and triangle the pan swing barely changes shape |
| AUTO PAN | OFFSET | L64 / C / R63 | heard after 229.0 ms to 90 % | heard in 3.0 ms (was 229.0) | pass, 3.0 ms |
| AUTO PAN | OUTPUT | -24.0 dB / -6.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.0 ms |
| CHORUS | RATE | 0.05 Hz / 0.63 Hz / 8.00 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| CHORUS | DEPTH | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 6.5 ms; note: the sweep's delay swing (ms) is in step with the knob; any sweep moves the waveform at once |
| CHORUS | DELAY | 1.00 ms / 5.48 ms / 30.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| CHORUS | FEEDBACK | 0 % / 45 % / 90 % | heard after 252.0 ms to 90 % | heard in 0.0 ms (was 252.0) | pass, 0.0 ms |
| CHORUS | WIDTH | 0 % / 50 % / 100 % | heard after 209.0 ms to 90 % | heard in 2.0 ms (was 209.0) | pass, 2.0 ms |
| CHORUS | OUTPUT | -24.0 dB / -6.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 3.5 ms |
| CHORUS-1 | INPUT LEVEL | -12.0 dB / +0.0 dB / +12.0 dB | heard after 233.5 ms to 90 % | heard in 4.5 ms (was 233.5) | pass, 4.5 ms |
| CHORUS-1 | INTENSITY | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, settles with the sound; note: the sweep's delay swing (ms) is in step with the knob; any sweep moves the waveform at once |
| CHORUS-1 | VIB RATE | 0.50 Hz / 2.00 Hz / 8.00 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| CHORUS-1 | VIB DEPTH | 0 ms / 1.25 ms / 2.50 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| ENSEMBLE | RATE | ×0.40 / ×1.00 / ×1.60 | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| ENSEMBLE | DEPTH | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, 5.0 ms; note: the sweep's delay swing (ms) is in step with the knob; any sweep moves the waveform at once |
| ENSEMBLE | VOICE | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 233.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 2.0 ms (was 233.0) | pass, 2.0 ms |
| ENSEMBLE | DRIVE | +0.0 dB / +9.5 dB / +14.0 dB | heard after 219.0 ms to 90 % | heard in 1.5 ms (was 219.0) | pass, 1.5 ms |
| ENSEMBLE | PRESENCE | -6.0 dB / +0.0 dB / +6.0 dB | heard after 225.0 ms to 90 % | heard in 3.0 ms (was 225.0) | pass, 3.0 ms |
| ENSEMBLE | OUTPUT | -24.0 dB / -6.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 3.5 ms |
| FLANGER | RATE | 0.10 Hz / 1.00 Hz / 10.0 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| FLANGER | DEPTH | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 4.5 ms; note: the sweep's delay swing (ms) is in step with the knob; any sweep moves the waveform at once |
| FLANGER | DELAY | 100 µs / 1.41 ms / 20.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.0 ms |
| FLANGER | FEEDBACK | -100 % / 0 % / 100 % | heard after 265.0 ms to 90 % | heard in 2.0 ms (was 265.0) | pass, 2.0 ms |
| FLANGER | OUTPUT | -inf dB / -24.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 4.5 ms |
| FM MODULATION | CARRIER | 20.0 Hz / 316 Hz / 5.00 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| FM MODULATION | MOD RATE | 0.10 Hz / 2.24 Hz / 50.0 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| FM MODULATION | INDEX | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, 8.0 ms |
| FM MODULATION | FEEDBACK | -100 % / 0 % / +100 % | readout had no unit ("-1.00" has no unit) | readout -1.00 / +0.00 / +1.00 → -100 % / 0 % / +100 % | pass, 5.5 ms |
| FM MODULATION | SPREAD | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 6.0 ms |
| FM MODULATION | OUTPUT | -inf dB / -27.0 dB / +6.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 4.0 ms |
| MULTI CHORUS | VOICES | 1 voice / 9 voices / 16 voices | readout had no unit ("1" has no unit) | readout 1 / 9 / 16 → 1 voice / 9 voices / 16 voices | pass, settles with the sound; note: the readout stays 1 voice across it; a whole voice joins or leaves |
| MULTI CHORUS | RATE | 0.05 Hz / 0.71 Hz / 10.0 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| MULTI CHORUS | DEPTH | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 6.0 ms; note: the sweep's delay swing (ms) is in step with the knob; any sweep moves the waveform at once |
| MULTI CHORUS | DELAY | 500 µs / 5.00 ms / 50.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 8.5 ms; note: glides about 20 ms so the pitch bends instead of zipping |
| MULTI CHORUS | DETUNE | 0 % / 25 % / 50 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| MULTI CHORUS | WIDTH | 0 % / 50 % / 100 % | heard after 214.5 ms to 90 % | heard in 2.5 ms (was 214.5) | pass, 2.5 ms |
| MULTI CHORUS | OUTPUT | -inf dB / -24.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 4.5 ms |
| OPTO TREMOLO | RATE | 0.05 Hz / 10.0 Hz / 20.0 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| OPTO TREMOLO | DEPTH | 0 % / 50 % / 100 % | heard after 229.0 ms to 90 % | heard in 3.5 ms (was 229.0) | pass, 3.5 ms; note: the dip is in step with the knob in dB (100 % = 30 dB, 50 % = 15 dB), as the opto cell's |
| OPTO TREMOLO | SHAPE | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 254.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 0.5 ms (was 254.5) | pass, 0.5 ms |
| OPTO TREMOLO | BIAS | -100 % / 0 % / +100 % | readout had no unit ("-1.00" has no unit); heard after 221.0 ms to 90 % | readout -1.00 / +0.00 / +1.00 → -100 % / 0 % / +100 %; heard in 0.5 ms (was 221.0) | pass, 0.5 ms |
| OPTO TREMOLO | OUTPUT | -18.0 dB / -3.0 dB / +12.0 dB | heard after 274.0 ms to 90 % | heard in 5.0 ms (was 274.0) | pass, 5.0 ms |
| PHAZER 90 | SPEED | 0.08 Hz / 0.80 Hz / 8.00 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| PHAZER 90 | OUTPUT | -inf dB / +0.0 dB / +6.0 dB | heard after 218.5 ms to 90 % | heard in 1.5 ms (was 218.5) | pass, 1.5 ms |
| PHAZER 10 | SPEED | 0.05 Hz / 0.63 Hz / 8.00 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| PHAZER 10 | INTENSITY | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 230.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 2.0 ms (was 230.5) | pass, 2.0 ms |
| PHAZER 10 | STAGES | 2 stages / 6 stages / 10 stages | readout had no unit ("2" has no unit) | readout 2 / 6 / 10 → 2 stages / 6 stages / 10 stages; heard in 2.5 ms (was 104.0) | pass, 2.5 ms; note: the readout stays 2 stages across it; a pair of all-pass stages joins or leaves (a different notch count) |
| PHAZER 10 | OUTPUT | -inf dB / +0.0 dB / +6.0 dB | heard after 219.0 ms to 90 % | heard in 2.0 ms (was 219.0) | pass, 2.0 ms |
| ROTARY SPEAKER | SLOW SPEED | 0.30 Hz / 0.90 Hz / 1.50 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| ROTARY SPEAKER | FAST SPEED | 4.50 Hz / 6.00 Hz / 7.50 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| ROTARY SPEAKER | ACCEL | 3.00 s / 1.65 s / 300 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| ROTARY SPEAKER | BALANCE | -100 % / 0 % / +100 % | readout had no unit ("-1.00" has no unit); heard after 255.5 ms to 90 % | readout -1.00 / +0.00 / +1.00 → -100 % / 0 % / +100 %; heard in 2.5 ms (was 255.5) | pass, 2.5 ms |
| SMALL PHAZER | RATE | 0.10 Hz / 1.00 Hz / 10.0 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| SMALL PHAZER | OUTPUT | -inf dB / -24.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.5 ms |
| SLICER | DEPTH | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| SLICER | DUTY | 5 % / 50 % / 100 % | 1 % does nothing (-120 dB of the swing) | readout 0 % / 50 % / 100 % → 5 % / 50 % / 100 %; heard in 10.0 ms (was 48.5) | pass, 10.0 ms; note: the readout stays 5 % across it |
| SLICER | ATTACK | 500 µs / 15.8 ms / 500.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| SLICER | OUTPUT | -inf dB / -24.0 dB / +12.0 dB | heard after 42.5 ms to 90 % | heard in 5.5 ms (was 42.5) | pass, 5.5 ms |
| TREMOLO | RATE | 0.10 Hz / 1.00 Hz / 10.0 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| TREMOLO | DEPTH | 0 % / 50 % / 100 % | heard after 156.5 ms to 90 % | heard in 3.0 ms (was 156.5) | pass, 3.0 ms |
| TREMOLO | SHAPE | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 156.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 2.5 ms (was 156.5) | pass, 2.5 ms |
| TREMOLO | PHASE | 0° / 90° / 180° | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| TREMOLO | OUTPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 273.5 ms to 90 % | heard in 4.5 ms (was 273.5) | pass, 4.5 ms |
| DIGITAL DELAY | TIME L | 20.0 ms / 316.2 ms / 5.00 s | click: +35 dB above 8 kHz (-51 dBFS) | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms; note: a time past what the 0.8 s test render can hear |
| DIGITAL DELAY | TIME R | 20.0 ms / 316.2 ms / 5.00 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms; note: a time past what the 0.8 s test render can hear |
| DIGITAL DELAY | FEEDBACK | 0 % / 49 % / 98 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| DIGITAL DELAY | WIDTH | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| DIGITAL DELAY | LOW CUT | 20.0 Hz / 113 Hz / 640 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| DIGITAL DELAY | HIGH CUT | 1.00 kHz / 4.47 kHz / 20.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| DIGITAL DELAY | OUTPUT | -inf dB / -24.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.5 ms |
| REVERSE | FEEDBACK | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| REVERSE | WINDOW | 10 % / 55 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| REVERSE | CROSSFADE | 4 % / 50 % / 100 % | 1 % does nothing (-120 dB of the swing); heard after 177.5 ms to 90 % | readout 0 % / 50 % / 100 % → 4 % / 50 % / 100 %; heard in 0.0 ms (was 177.5) | pass, 0.0 ms; note: the readout stays 4 % across it |
| REVERSE | TONE | -12.0 dB / +0.0 dB / +12.0 dB | heard after 247.5 ms to 90 % | heard in 3.5 ms (was 247.5) | pass, 3.5 ms |
| REVERSE | OUTPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 279.0 ms to 90 % | heard in 3.5 ms (was 279.0) | pass, 3.5 ms |
| AUTO WAH | SENSITIVITY | +6.0 dB / +20.8 dB / +35.6 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms; note: little to act on in the test program there |
| AUTO WAH | RANGE | 1.0 oct / 3.0 oct / 5.0 oct | nothing | glide now 1.5 ms (was about 200 ms) | pass, 6.5 ms |
| AUTO WAH | Q | Q 1.0 / Q 5.5 / Q 10.0 | heard after 265.5 ms to 90 % | heard in 3.0 ms (was 265.5) | pass, 3.0 ms |
| AUTO WAH | DECAY | 50 ms / 425 ms / 800 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| ENV FILTER | SENSITIVITY | +6.0 dB / +20.8 dB / +35.6 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms; note: little to act on in the test program there |
| ENV FILTER | ATTACK | 100 µs / 1.73 ms / 30.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| ENV FILTER | RELEASE | 10.0 ms / 173.2 ms / 3.00 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms; note: little to act on in the test program there |
| ENV FILTER | CUTOFF | 20.0 Hz / 632 Hz / 20.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 3.0 ms; note: the envelope sweep already opens the filter past the program's top there |
| ENV FILTER | RESONANCE | Q 0.6 / Q 6.1 / Q 11.6 | heard after 238.0 ms to 90 % | heard in 2.5 ms (was 238.0) | pass, 2.5 ms |
| ENV FILTER | DEPTH | 0.0 oct / 2.5 oct / 5.0 oct | nothing | glide now 1.5 ms (was about 200 ms) | pass, 4.5 ms |
| FILTER C | CUTOFF | 20.0 Hz / 632 Hz / 20.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 11.5 ms; note: the cutoff glides 3.5 ms so the resonance sweeps instead of zapping, then rings in |
| FILTER C | RESONANCE | Q 0.6 / Q 7.5 / Q 14.6 | heard after 274.5 ms to 90 % | heard in 3.0 ms (was 274.5) | pass, 3.0 ms |
| FILTER C | DRIVE | +0.0 dB / +10.9 dB / +15.6 dB | heard after 254.5 ms to 90 % | heard in 1.0 ms (was 254.5) | pass, 1.0 ms |
| FILTER C | KEY TRACK | 0 % / 50 % / 100 % | heard after 247.5 ms to 90 % | heard in 4.5 ms (was 247.5) | pass, 4.5 ms |
| FILTER C | ENV AMOUNT | -5.0 oct / +0.0 oct / +5.0 oct | nothing | glide now 1.5 ms (was about 200 ms) | pass, 8.5 ms; note: the ring at the old sweep dies away |
| FILTER C | OUTPUT | -10.0 dB / +0.0 dB / +10.0 dB | heard after 273.5 ms to 90 % | heard in 3.5 ms (was 273.5) | pass, 3.5 ms |
| FILTER FORMANT | VOWEL A | A / I / U | nothing | glide now 1.5 ms (was about 200 ms) | pass, 9.5 ms; note: three formant resonances ring in at the new vowel |
| FILTER FORMANT | VOWEL B | A / I / U | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| FILTER FORMANT | MORPH | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 9.5 ms; note: three formant resonances ring in at the new vowel |
| FILTER FORMANT | RESONANCE | Q 3.0 / Q 11.5 / Q 20.0 | heard after 277.0 ms to 90 % | heard in 3.5 ms (was 277.0) | pass, 3.5 ms |
| FILTER FORMANT | OUTPUT | -inf dB / -3.1 dB / +2.9 dB | heard after 207.5 ms to 90 % | heard in 2.0 ms (was 207.5) | pass, 2.0 ms |
| FILTER M | CUTOFF | 20.0 Hz / 632 Hz / 20.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 7.0 ms |
| FILTER M | EMPHASIS | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, settles with the sound |
| FILTER M | CONTOUR | 0.0 oct / 2.5 oct / 5.0 oct | nothing | glide now 1.5 ms (was about 200 ms) | pass, 2.5 ms |
| FILTER M | DRIVE | +0.0 dB / +12.0 dB / +16.9 dB | heard after 257.0 ms to 90 % | heard in 2.0 ms (was 257.0) | pass, 2.0 ms |
| FILTER M | KEY TRACK | 0 % / 50 % / 100 % | heard after 256.5 ms to 90 % | heard in 3.0 ms (was 256.5) | pass, 3.0 ms |
| FILTER M | OUTPUT | -inf dB / -27.0 dB / +6.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.5 ms |
| FILTER PHAZER | CUTOFF | 60.0 Hz / 849 Hz / 12.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 2.5 ms |
| FILTER PHAZER | RESONANCE | Q 0.6 / Q 5.1 / Q 9.6 | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| FILTER PHAZER | PHASE | 0.05 Hz / 0.71 Hz / 10.0 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| FILTER PHAZER | FEEDBACK | 0 % / 42 % / 85 % | heard after 266.5 ms to 90 % | heard in 3.5 ms (was 266.5) | pass, 3.5 ms |
| FILTER PHAZER | DEPTH | ±0.0 oct / ±1.5 oct / ±3.0 oct | heard after 267.0 ms to 90 % | heard in 0.0 ms (was 267.0) | pass, 0.0 ms |
| FILTER PHAZER | OUTPUT | -inf dB / -3.1 dB / +2.9 dB | heard after 211.0 ms to 90 % | heard in 2.5 ms (was 211.0) | pass, 2.5 ms |
| FILTER R | CUTOFF | 20.0 Hz / 632 Hz / 20.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 4.0 ms |
| FILTER R | RESONANCE | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 265.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 3.0 ms (was 265.5) | pass, 3.0 ms |
| FILTER R | ENV AMOUNT | -5.0 oct / +0.0 oct / +5.0 oct | nothing | glide now 1.5 ms (was about 200 ms) | pass, 4.5 ms |
| FILTER R | KEY TRACK | 0 % / 50 % / 100 % | heard after 247.5 ms to 90 % | heard in 3.0 ms (was 247.5) | pass, 3.0 ms |
| FILTER R | HIGH PASS | 20.0 Hz / 141 Hz / 1.00 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 2.0 ms |
| FILTER R | OUTPUT | -inf dB / -27.0 dB / +6.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 6.0 ms |
| LFO FILTER | CUTOFF | 50.0 Hz / 707 Hz / 10.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 6.0 ms |
| LFO FILTER | RESONANCE | Q 0.6 / Q 6.1 / Q 11.6 | heard after 251.0 ms to 90 % | heard in 1.5 ms (was 251.0) | pass, 1.5 ms |
| LFO FILTER | RATE | 0.05 Hz / 0.71 Hz / 10.0 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| LFO FILTER | DEPTH | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 3.0 ms; note: the sweep's octaves are in step with the knob; any sweep moves the waveform at once |
| LFO FILTER | PHASE | 0° / 180° / 360° | nothing | glide now 1.5 ms (was about 200 ms) | pass, 2.5 ms |
| LFO FILTER | OUTPUT | -inf dB / -27.0 dB / +6.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.5 ms |
| WAH | RANGE | 450–1.5k Hz / 321–2.2k Hz / 250–2.9k Hz | heard after 240.0 ms to 90 % | heard in 0.5 ms (was 240.0) | pass, 0.5 ms |
| WAH | Q | Q 1.5 / Q 5.5 / Q 9.5 | heard after 274.0 ms to 90 % | heard in 2.0 ms (was 274.0) | pass, 2.0 ms |
| WAH | POSITION | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 4.5 ms |
| WAH | OUTPUT | -inf dB / -1.9 dB / +4.1 dB | heard after 216.0 ms to 90 % | heard in 2.5 ms (was 216.0) | pass, 2.5 ms |
| AMBIENCE | SIZE | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| AMBIENCE | DECAY | 100 ms / 5.05 s / 10.0 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| AMBIENCE | PRE DELAY | 0 ms / 250.0 ms / 500.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| AMBIENCE | DIFFUSION | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| AMBIENCE | DAMPING | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| AMBIENCE | WIDTH | 0 % / 50 % / 100 % | heard after 225.5 ms to 90 % | heard in 3.0 ms (was 225.5) | pass, 3.0 ms |
| AMBIENCE | OUTPUT | -24.0 dB / +0.0 dB / +24.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.5 ms |
| CONVEROOM | SIZE | ×0.32 / ×1.87 / ×1.87 | flat 35→45 % (-120 dB of the swing, heard 0.00 dB) | readout ×0.10 / ×5.05 / ×10.00 → ×0.32 / ×1.87 / ×1.87 | pass, settles with the sound; note: the readout stays ×1.87 across it |
| CONVEROOM | PRE DELAY | 0 ms / 150.0 ms / 300.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| CONVEROOM | DECAY | 140 ms / 42.1 s / 60.0 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: a time past what the 0.8 s test render can hear |
| CONVEROOM | EARLY LEVEL | -24.0 dB / -9.0 dB / +6.0 dB | heard after 267.5 ms to 90 % | heard in 2.5 ms (was 267.5) | pass, 2.5 ms; note: early reflections at −24 dB sit under the tail |
| CONVEROOM | LOW CUT | 20.0 Hz / 141 Hz / 1.00 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 3.0 ms |
| CONVEROOM | HIGH CUT | 5.00 kHz / 10.0 kHz / 20.0 kHz | heard after 229.0 ms to 90 % | heard in 3.5 ms (was 229.0) | pass, 3.5 ms |
| CONVEROOM | OUTPUT | -24.0 dB / -6.0 dB / +12.0 dB | heard after 290.0 ms to 90 % | heard in 5.0 ms (was 290.0) | pass, 5.0 ms |
| DIRECT | DELAY L | 0 ms / 50.0 ms / 100.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 1.5 ms |
| DIRECT | DELAY R | 0 ms / 50.0 ms / 100.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.0 ms |
| DIRECT | LEVEL L | -inf dB / -27.0 dB / +6.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.0 ms; note: a level near silence (-inf dB) |
| DIRECT | LEVEL R | -inf dB / -27.0 dB / +6.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 4.5 ms; note: a level near silence (-inf dB) |
| DIRECT | DIFFUSION | 0 % / 50 % / 100 % | heard after 230.0 ms to 90 % | heard in 2.5 ms (was 230.0) | pass, 2.5 ms |
| DIRECT | WIDTH | 0 % / 50 % / 100 % | heard after 214.0 ms to 90 % | heard in 0.5 ms (was 214.0) | pass, 0.5 ms |
| DIRECT | OUTPUT | -inf dB / -27.0 dB / +6.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.5 ms |
| GATED REVERB | SIZE | ×0.20 / ×2.60 / ×5.00 | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| GATED REVERB | GATE TIME | 5.00 ms / 31.6 ms / 200.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| GATED REVERB | PRE DELAY | 0 ms / 80.0 ms / 160.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| GATED REVERB | THRESHOLD | -60.0 dB / -35.0 dB / -10.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms; note: little to act on in the test program there |
| GATED REVERB | HOLD | 10.0 ms / 70.7 ms / 500.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| GATED REVERB | RELEASE | 20.0 ms / 141.4 ms / 1.00 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| GATED REVERB | DIFFUSION | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| GATED REVERB | OUTPUT | -24.0 dB / -6.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 4.0 ms |
| HALL REVERB | SIZE | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| HALL REVERB | DECAY | 800 ms / 3.10 s / 12.0 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| HALL REVERB | PRE DELAY | 0 ms / 100.0 ms / 200.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| HALL REVERB | DIFFUSION | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| HALL REVERB | LOW DECAY | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| HALL REVERB | HIGH DAMP | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| HALL REVERB | WIDTH | 0 % / 50 % / 100 % | heard after 216.5 ms to 90 % | heard in 2.5 ms (was 216.5) | pass, 2.5 ms |
| HALL REVERB | OUTPUT | -inf dB / -2.9 dB / +3.1 dB | heard after 215.0 ms to 90 % | heard in 1.5 ms (was 215.0) | pass, 1.5 ms |
| INVERSE | RISE TIME | 10.0 ms / 70.7 ms / 5.00 s | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | readout 1.00 ms / 70.7 ms / 5.00 s → 10.0 ms / 70.7 ms / 5.00 s | pass, settles with the sound; note: the readout stays 10.0 ms across it |
| INVERSE | TAIL | 50 ms / 15.0 s / 30.0 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms; note: a time past what the 0.8 s test render can hear |
| INVERSE | PRE DELAY | 0 ms / 250.0 ms / 500.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms; note: a time past what the 0.8 s test render can hear |
| INVERSE | SIZE | 10 % / 105 % / 200 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| INVERSE | DIFFUSION | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| INVERSE | HIGH CUT | 1.00 kHz / 4.47 kHz / 20.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| INVERSE | WIDTH | 0 % / 100 % / 200 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| INVERSE | OUTPUT | -24.0 dB / +0.0 dB / +24.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.0 ms |
| INVERSE | MOD | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| INVERSE | DAMP | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| ROOM REVERB | SIZE | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| ROOM REVERB | DECAY | 160 ms / 716 ms / 3.20 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| ROOM REVERB | PRE DELAY | 0 ms / 50.0 ms / 100.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| ROOM REVERB | DIFFUSION | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| ROOM REVERB | EARLY LEVEL | -24.0 dB / +0.0 dB / +24.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 3.5 ms; note: early reflections at −24 dB sit under the tail |
| ROOM REVERB | HIGH DAMP | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 2.0 ms |
| ROOM REVERB | WIDTH | 0 % / 50 % / 100 % | heard after 216.0 ms to 90 % | heard in 3.0 ms (was 216.0) | pass, 3.0 ms |
| ROOM REVERB | OUTPUT | -24.0 dB / +0.0 dB / +24.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.0 ms |
| STEREO IMAGER | WIDTH | 0 % / 100 % / 200 % | heard after 201.5 ms to 90 % | heard in 3.0 ms (was 201.5) | pass, 3.0 ms |
| STEREO IMAGER | BALANCE | L 100 % / C / R 100 % | heard after 247.0 ms to 90 % | heard in 3.0 ms (was 247.0) | pass, 3.0 ms |
| STEREO IMAGER | BASS FREQ | 20.0 Hz / 70.7 Hz / 250 Hz | nothing | heard in 9.5 ms (was 270.0) | pass, 9.5 ms; note: its phase settles over a few cycles of the bass |
| STEREO IMAGER | DELAY | 0 ms / 5.00 ms / 10.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 4.5 ms |
| STEREO IMAGER | OUTPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 276.0 ms to 90 % | heard in 3.0 ms (was 276.0) | pass, 3.0 ms |
| PRESS | INPUT | -24.0 dB / +0.0 dB / +24.0 dB | heard after 254.5 ms to 90 % | heard in 0.0 ms (was 254.5) | pass, 0.0 ms |
| PRESS | OUTPUT | -24.0 dB / +0.0 dB / +24.0 dB | click: +27 dB above 8 kHz (-49 dBFS) | glide now 1.5 ms (was about 200 ms) | pass, 1.0 ms |
| PRESS | ATTACK | 100 µs / 1.00 ms / 10.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: little to act on in the test program there |
| PRESS | RELEASE | 50.0 ms / 223.6 ms / 1.00 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, 15.0 ms |
| PRESS | MIX | 0 % / 50 % / 100 % | heard after 254.5 ms to 90 % | heard in 0.0 ms (was 254.5) | pass, 0.0 ms |
| GLUE | THRESHOLD | -20.0 dB / -5.0 dB / +10.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: little to act on in the test program there |
| GLUE | RATIO | 1.5:1 / 5.8:1 / 10:1 | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms; note: little to act on in the test program there |
| GLUE | ATTACK | 100 µs / 1.73 ms / 30.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: little to act on in the test program there |
| GLUE | RELEASE | 100 ms / 1.55 s / 3.00 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| GLUE | SC HPF | OFF / 70.7 Hz / 250 Hz | nothing | readout 20.0 Hz / 70.7 Hz / 250 Hz → OFF / 70.7 Hz / 250 Hz | pass, 0.0 ms; note: filters the detector only (what the compressor listens to); the readout stays OFF across it |
| GLUE | MAKEUP | -12.0 dB / +6.0 dB / +24.0 dB | heard after 274.0 ms to 90 %; click: +25 dB above 8 kHz (-46 dBFS) | heard in 0.0 ms (was 274.0) | pass, 0.0 ms |
| GLUE | MIX | 0 % / 50 % / 100 % | heard after 254.5 ms to 90 % | heard in 0.0 ms (was 254.5) | pass, 0.0 ms |
| FAST | INPUT | -24.0 dB / +0.0 dB / +24.0 dB | heard after 73.5 ms to 90 %; click: +27 dB above 8 kHz (-53 dBFS) | heard in 0.0 ms (was 73.5) | pass, 0.0 ms |
| FAST | OUTPUT | -24.0 dB / +0.0 dB / +24.0 dB | click: +27 dB above 8 kHz (-47 dBFS) | glide now 1.5 ms (was about 200 ms) | pass, 1.0 ms |
| FAST | ATTACK | 100 µs / 1.00 ms / 10.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| FAST | RELEASE | 30 ms / 515 ms / 1.00 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: a time past what the 0.8 s test render can hear |
| FAST | HPF | OFF / 122 Hz / 250 Hz | nothing | readout 60.0 Hz / 122 Hz / 250 Hz → OFF / 122 Hz / 250 Hz | pass, 0.0 ms; note: filters the detector only (what the compressor listens to); the readout stays OFF across it |
| FAST | MIX | 0 % / 50 % / 100 % | heard after 255.0 ms to 90 % | heard in 0.0 ms (was 255.0) | pass, 0.0 ms |
| GLOW | PEAK REDUCTION | thr +0.0 dB / thr -20.0 dB / thr -40.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: little to act on in the test program there |
| GLOW | GAIN | -20.0 dB / +5.0 dB / +30.0 dB | click: +21 dB above 8 kHz (-41 dBFS) | glide now 1.5 ms (was about 200 ms) | pass, 1.0 ms |
| GLOW | MIX | 0 % / 50 % / 100 % | heard after 254.5 ms to 90 % | heard in 0.0 ms (was 254.5) | pass, 0.0 ms |
| BANDPRESS | LOW X | 40.0 Hz / 200 Hz / 1.00 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| BANDPRESS | HIGH X | 1.00 kHz / 3.46 kHz / 12.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| BANDPRESS | LOW | -40.0 dB / -20.0 dB / +0.0 dB | heard after 221.5 ms to 90 % | heard in 0.0 ms (was 221.5) | pass, 0.0 ms; note: acts on what crosses it |
| BANDPRESS | MID | -40.0 dB / -20.0 dB / +0.0 dB | heard after 202.5 ms to 90 % | heard in 0.0 ms (was 202.5) | pass, 0.0 ms; note: acts on what crosses it |
| BANDPRESS | HIGH | -40.0 dB / -20.0 dB / +0.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms; note: acts on what crosses it |
| BANDPRESS | RATIO | 1.0:1 / 5.5:1 / 10:1 | heard after 276.0 ms to 90 % | heard in 4.5 ms (was 276.0) | pass, 4.5 ms; note: little to act on in the test program there |
| BANDPRESS | RELEASE | 20.0 ms / 141.4 ms / 1.00 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| BANDPRESS | OUTPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 254.5 ms to 90 %; click: +20 dB above 8 kHz (-57 dBFS) | heard in 0.0 ms (was 254.5) | pass, 0.0 ms |
| BRICK | CEILING | -12.0 dB / -6.0 dB / +0.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: little to act on in the test program there |
| BRICK | GAIN | +0.0 dB / +12.0 dB / +24.0 dB | heard after 129.0 ms to 90 %; click: +24 dB above 8 kHz (-52 dBFS) | heard in 0.0 ms (was 129.0) | pass, 0.0 ms; note: the limiter holds the peaks |
| BRICK | RELEASE | 10.0 ms / 100.0 ms / 1.00 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| TRANSIENT | ATTACK | -100 % / 0 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 2.5 ms |
| TRANSIENT | SUSTAIN | -100 % / 0 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| TRANSIENT | OUTPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 254.5 ms to 90 %; click: +20 dB above 8 kHz (-57 dBFS) | heard in 0.0 ms (was 254.5) | pass, 0.0 ms |
| SILENCE | THRESH | -80.0 dB / -40.0 dB / +0.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms; note: little to act on in the test program there |
| SILENCE | RANGE | -80.0 dB / -40.0 dB / +0.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| SILENCE | ATTACK | 100 µs / 2.24 ms / 50.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| SILENCE | HOLD | 1.00 ms / 22.4 ms / 500.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| SILENCE | RELEASE | 5.00 ms / 70.7 ms / 1.00 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| SIBIL | FREQUENCY | 2.00 kHz / 4.90 kHz / 12.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| SIBIL | THRESHOLD | -40.0 dB / -20.0 dB / +0.0 dB | nothing | heard in 1.0 ms (was 274.0) | pass, 1.0 ms; note: little to act on in the test program there |
| SIBIL | RANGE | +0.0 dB / -12.0 dB / -24.0 dB | nothing | heard in 0.0 ms (was 1.0) | pass, 0.0 ms; note: little to act on in the test program there |
| DESK | INPUT TRIM | -24.0 dB / +0.0 dB / +24.0 dB | click: +27 dB above 8 kHz (-47 dBFS) | glide now 1.5 ms (was about 200 ms) | pass, 1.0 ms |
| DESK | HIGH PASS | OFF / 63.2 Hz / 200 Hz | 1 % does nothing (-120 dB of the swing); heard after 260.5 ms to 90 % | readout 20.0 Hz / 63.2 Hz / 200 Hz → OFF / 63.2 Hz / 200 Hz; heard in 2.0 ms (was 260.5) | pass, 2.0 ms; note: the readout stays OFF across it |
| DESK | LOW PASS | 3.00 kHz / 7.75 kHz / OFF | nothing | readout 3.00 kHz / 7.75 kHz / 20.0 kHz → 3.00 kHz / 7.75 kHz / OFF | pass, 4.5 ms |
| DESK | HF | -15.0 dB / +0.0 dB / +15.0 dB | heard after 274.0 ms to 90 %; click: +27 dB above 8 kHz (-57 dBFS) | heard in 4.0 ms (was 274.0) | pass, 4.0 ms |
| DESK | HF HZ | 6.00 kHz / 9.80 kHz / 16.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| DESK | HMF | -15.0 dB / +0.0 dB / +15.0 dB | heard after 264.5 ms to 90 % | heard in 2.0 ms (was 264.5) | pass, 2.0 ms |
| DESK | HMF HZ | 600 Hz / 1.90 kHz / 6.00 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| DESK | LMF | -15.0 dB / +0.0 dB / +15.0 dB | heard after 261.5 ms to 90 % | heard in 2.5 ms (was 261.5) | pass, 2.5 ms |
| DESK | LMF HZ | 100 Hz / 346 Hz / 1.20 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| DESK | LF | -15.0 dB / +0.0 dB / +15.0 dB | heard after 250.0 ms to 90 % | heard in 4.0 ms (was 250.0) | pass, 4.0 ms |
| DESK | LF HZ | 20.0 Hz / 63.2 Hz / 200 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| DESK | GATE THRESH | -60.0 dB / -30.0 dB / +0.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| DESK | RANGE | +0.0 dB / -30.0 dB / -60.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| DESK | COMP THRESH | -40.0 dB / -20.0 dB / +0.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| DESK | RATIO | 1.5:1 / 5.8:1 / 10:1 | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| DESK | ATTACK | 100 µs / 1.73 ms / 30.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| DESK | RELEASE | 100.0 ms / 547.7 ms / 3.00 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| DESK | OUTPUT | -24.0 dB / +0.0 dB / +24.0 dB | click: +27 dB above 8 kHz (-47 dBFS) | glide now 1.5 ms (was about 200 ms) | pass, 1.0 ms |
| DESK | LEVEL | -24.0 dB / -6.0 dB / +12.0 dB | heard after 274.0 ms to 90 %; click: +22 dB above 8 kHz (-58 dBFS) | heard in 0.0 ms (was 274.0) | pass, 0.0 ms |
| MASTER | GLUE | thr -2.0 dB / thr -11.0 dB / thr -20.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| MASTER | WIDTH | 0 % / 100 % / 200 % | heard after 256.0 ms to 90 % | heard in 0.0 ms (was 256.0) | pass, 0.0 ms |
| MASTER | AIR | +0.0 dB / +3.0 dB / +6.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| MASTER | CEILING | -3.0 dB / -1.5 dB / +0.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| MASTER | LOUDNESS | +0.0 dB / +6.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| SCULPT | INPUT | -24.0 dB / +0.0 dB / +24.0 dB | click: +27 dB above 8 kHz (-47 dBFS) | glide now 1.5 ms (was about 200 ms) | pass, 1.0 ms |
| SCULPT | OUTPUT | -24.0 dB / +0.0 dB / +24.0 dB | click: +27 dB above 8 kHz (-47 dBFS) | glide now 1.5 ms (was about 200 ms) | pass, 1.0 ms |
| SCULPT | HF HZ | 3.00 kHz / 6.00 kHz / 12.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| SCULPT | HF | -15.0 dB / +0.0 dB / +15.0 dB | heard after 274.0 ms to 90 %; click: +32 dB above 8 kHz (-56 dBFS) | heard in 4.0 ms (was 274.0) | pass, 4.0 ms |
| SCULPT | HM HZ | 800 Hz / 1.55 kHz / 3.00 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| SCULPT | HM | -15.0 dB / +0.0 dB / +15.0 dB | heard after 256.5 ms to 90 % | heard in 2.0 ms (was 256.5) | pass, 2.0 ms |
| SCULPT | LM HZ | 200 Hz / 400 Hz / 800 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| SCULPT | LM | -15.0 dB / +0.0 dB / +15.0 dB | heard after 240.5 ms to 90 % | heard in 1.0 ms (was 240.5) | pass, 1.0 ms |
| SCULPT | LF HZ | 30.0 Hz / 60.0 Hz / 120 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| SCULPT | LF | -15.0 dB / +0.0 dB / +15.0 dB | heard after 250.0 ms to 90 % | heard in 4.0 ms (was 250.0) | pass, 4.0 ms |
| EDGE | DRIVE | +0.0 dB / +15.0 dB / +30.0 dB | heard after 225.0 ms to 90 %; click: +34 dB above 8 kHz (-50 dBFS) | heard in 0.0 ms (was 225.0); click removed (+34 → +0 dB) | pass, 0.0 ms |
| EDGE | SOFT | 0 % / 50 % / 100 % | heard after 237.5 ms to 90 % | heard in 0.0 ms (was 237.5) | pass, 0.0 ms |
| EDGE | OUTPUT | -24.0 dB / -12.0 dB / +0.0 dB | heard after 254.5 ms to 90 % | heard in 0.0 ms (was 254.5) | pass, 0.0 ms |
| OVER | DRIVE | +0.0 dB / +26.4 dB / +38.2 dB | readout had no unit ("0.0" has no unit); heard after 255.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → +0.0 dB / +26.4 dB / +38.2 dB; heard in 0.0 ms (was 255.5) | pass, 0.0 ms |
| OVER | TONE | 800 Hz / 3.20 kHz / 12.8 kHz | readout had no unit ("0.0" has no unit); heard after 253.5 ms to 90 %; click: +19 dB above 8 kHz (-53 dBFS) | readout 0.0 / 5.0 / 10.0 → 800 Hz / 3.20 kHz / 12.8 kHz; heard in 4.0 ms (was 253.5) | pass, 4.0 ms |
| OVER | LEVEL | -inf dB / -6.9 dB / -0.9 dB | readout had no unit ("0.0" has no unit); heard after 210.5 ms to 90 %; click: +18 dB above 8 kHz (-52 dBFS) | readout 0.0 / 5.0 / 10.0 → -inf dB / -6.9 dB / -0.9 dB; heard in 0.0 ms (was 210.5) | pass, 0.0 ms |
| OVER | DRY / WET | 0 % / 50 % / 100 % | heard after 255.5 ms to 90 %; click: +19 dB above 8 kHz (-56 dBFS) | heard in 0.0 ms (was 255.5) | pass, 0.0 ms |
| CRUSH | BITS | 1.0 bit / 8.5 bit / 16.0 bit | nothing | click removed (+8 → +2 dB) | pass, 10.0 ms; note: the top bits change it 6 dB each, far under the 4-bit swing; each new depth re-steps the waveform |
| CRUSH | RATE | 100 Hz / 2.10 kHz / 44.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: each new rate re-steps the waveform |
| CRUSH | DRIVE | +0.0 dB / +12.0 dB / +16.9 dB | heard after 255.0 ms to 90 % | readout +0.0 dB / +13.5 dB / +24.1 dB → +0.0 dB / +12.0 dB / +16.9 dB; heard in 0.5 ms (was 255.0) | pass, 0.5 ms |
| CRUSH | MIX | 0 % / 50 % / 100 % | heard after 247.0 ms to 90 % | heard in 0.0 ms (was 247.0) | pass, 0.0 ms |
| CRUSH | LOW PASS | 20.0 Hz / 632 Hz / 20.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 3.5 ms |
| TAPE ECHO | TIME | 20.0 ms / 173.2 ms / 1.50 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: a time past what the 0.8 s test render can hear |
| TAPE ECHO | REPEATS | 0 % / 55 % / 110 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| TAPE ECHO | WOW | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| TAPE ECHO | DRIVE | +0.0 dB / +10.9 dB / +15.6 dB | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → +0.0 dB / +10.9 dB / +15.6 dB | pass, 0.0 ms |
| TAPE ECHO | MIX | 0 % / 50 % / 100 % | heard after 231.0 ms to 90 % | heard in 0.0 ms (was 231.0) | pass, 0.0 ms |
| SPACE | SIZE | ×0.40 / ×1.00 / ×1.60 | readout had no unit ("0.0" has no unit); click: +35 dB above 8 kHz (-55 dBFS) | readout 0.0 / 5.0 / 10.0 → ×0.40 / ×1.00 / ×1.60 | pass, settles with the sound |
| SPACE | DECAY | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, settles with the sound |
| SPACE | PRE-DELAY | 0 ms / 125.0 ms / 250.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| SPACE | DAMP | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, settles with the sound |
| SPACE | WIDTH | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 197.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 0.0 ms (was 197.0) | pass, 0.0 ms |
| SPACE | MIX | 0 % / 50 % / 100 % | heard after 234.5 ms to 90 % | heard in 0.0 ms (was 234.5) | pass, 0.0 ms |
| PLATE | DECAY | 500 ms / 1.73 s / 6.00 s | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 500 ms / 1.73 s / 6.00 s | pass, settles with the sound |
| PLATE | PRE-DELAY | 0 ms / 60.0 ms / 120.0 ms | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 ms / 60.0 ms / 120.0 ms | pass, settles with the sound |
| PLATE | DAMP | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, settles with the sound |
| PLATE | WIDTH | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 197.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 0.0 ms (was 197.5) | pass, 0.0 ms |
| PLATE | MIX | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 229.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 0.0 ms (was 229.0) | pass, 0.0 ms |
| PLATE | INPUT | -12.0 dB / +0.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| PLATE | OUTPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 265.0 ms to 90 %; click: +23 dB above 8 kHz (-57 dBFS) | heard in 0.0 ms (was 265.0) | pass, 0.0 ms |
| SPRING | TENSION | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, settles with the sound |
| SPRING | DECAY | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, settles with the sound |
| SPRING | TONE | 1.00 kHz / 2.45 kHz / 6.00 kHz | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 1.00 kHz / 2.45 kHz / 6.00 kHz | pass, settles with the sound |
| SPRING | MIX | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 246.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 0.0 ms (was 246.5) | pass, 0.0 ms |
| SPRING | PRE-DELAY | 0 ms / 125.0 ms / 250.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| SPRING | INPUT | -12.0 dB / +0.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| TUNE | SPEED | 0 ms / 200.0 ms / 400.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| TUNE | AMOUNT | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: the correction in cents is in step with the knob (distance × AMOUNT); any pitch shift moves the waveform at once |
| TUNE | MIX | 0 % / 50 % / 100 % | heard after 239.0 ms to 90 % | heard in 0.0 ms (was 239.0) | pass, 0.0 ms |
| NOTE | SEMITONES | -12.0 st / +0.0 st / +12.0 st | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| NOTE | CENTS | -100 ct / +0 ct / +100 ct | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| NOTE | MIX | 0 % / 50 % / 100 % | heard after 247.0 ms to 90 % | heard in 0.0 ms (was 247.0) | pass, 0.0 ms |
| SHIFT | DETUNE | ±0 ct / ±25 ct / ±50 ct | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| SHIFT | DELAY | 0 ms / 20.0 ms / 40.0 ms | click: +46 dB above 8 kHz (-40 dBFS) | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| SHIFT | MIX | 0 % / 50 % / 100 % | heard after 240.0 ms to 90 % | heard in 0.0 ms (was 240.0) | pass, 0.0 ms |
| VOXFORM | FORMANT | -12.0 st / +0.0 st / +12.0 st | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| VOXFORM | MIX | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| TUNER | A = | 430.0 Hz / 440.0 Hz / 450.0 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| SCOPE | GAIN | -24.0 dB / +0.0 dB / +24.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| TRIM | INPUT | -24.0 dB / +0.0 dB / +24.0 dB | heard after 55.0 ms to 90 % | heard in 0.0 ms (was 55.0) | pass, 0.0 ms |
| TRIM | OUTPUT | -24.0 dB / +0.0 dB / +24.0 dB | heard after 55.0 ms to 90 % | heard in 0.0 ms (was 55.0) | pass, 0.0 ms |
| TRIM | PAN | L64 / C / R63 | heard after 55.5 ms to 90 % | heard in 0.0 ms (was 55.5) | pass, 0.0 ms |
| SPLIT | MID | -24.0 dB / -6.0 dB / +12.0 dB | heard after 274.0 ms to 90 %; click: +22 dB above 8 kHz (-58 dBFS) | heard in 0.0 ms (was 274.0) | pass, 0.0 ms |
| SPLIT | SIDE | -24.0 dB / -6.0 dB / +12.0 dB | heard after 274.0 ms to 90 % | heard in 0.0 ms (was 274.0) | pass, 0.0 ms |
| TEST | FREQ | 20.0 Hz / 632 Hz / 20.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| TEST | LEVEL | -60.0 dB / -30.0 dB / +0.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.0 ms |
| REEL | DRIVE | -12.0 dB / +3.0 dB / +18.0 dB | heard after 276.5 ms to 90 % | heard in 0.0 ms (was 276.5) | pass, 0.0 ms |
| REEL | WOW | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 2.0 ms |
| REEL | HISS | 0 % / 50 % / 100 % | heard after 191.0 ms to 90 % | heard in 0.0 ms (was 191.0) | pass, 0.0 ms |
| REEL | OUTPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 260.5 ms to 90 %; click: +18 dB above 8 kHz (-54 dBFS) | heard in 0.0 ms (was 260.5) | pass, 0.0 ms |
| RESTORE | REDUCE | +0.0 dB / -20.0 dB / -40.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| RESTORE | FLOOR | -60.0 dB / -30.0 dB / +0.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| RESTORE | SMOOTH | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| TAPE ECHO [retired] | TIME | 60.0 ms / 489.9 ms / 4.00 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: a time past what the 0.8 s test render can hear; the repeats bend in pitch while the speed changes |
| TAPE ECHO [retired] | FEEDBACK | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| TAPE ECHO [retired] | RECORD LEVEL | -8.0 dB / +4.6 dB / +9.5 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| TAPE ECHO [retired] | TONE | 1.50 kHz / 4.24 kHz / 12.0 kHz | heard after 240.5 ms to 90 % | heard in 3.5 ms (was 240.5) | pass, 3.5 ms |
| TAPE ECHO [retired] | WOW | ±0.00 % / ±0.30 % / ±0.60 % | heard after 276.5 ms to 90 % | heard in 4.0 ms (was 276.5) | pass, 4.0 ms |
| TAPE ECHO [retired] | FLUTTER | ±0.00 % / ±0.07 % / ±0.15 % | heard after 267.5 ms to 90 % | heard in 3.5 ms (was 267.5) | pass, 3.5 ms |
| TAPE ECHO [retired] | OUTPUT | -inf dB / -27.0 dB / +6.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 6.0 ms |
| OVERSCREAM [retired] | DRIVE | +21.5 dB / +31.7 dB / +41.5 dB | heard after 223.5 ms to 90 % | heard in 1.5 ms (was 223.5) | pass, 1.5 ms; note: the readout stays +21.5 dB across it |
| OVERSCREAM [retired] | TONE | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 201.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 2.5 ms (was 201.0) | pass, 2.5 ms |
| OVERSCREAM [retired] | LEVEL | -24.9 dB / -9.9 dB / +5.1 dB | heard after 265.5 ms to 90 % | heard in 3.5 ms (was 265.5) | pass, 3.5 ms |
| CRUSHER [retired] | BITS | 1.0 bit / 8.5 bit / 16.0 bit | nothing | glide now 1.5 ms (was about 200 ms) | pass, 3.0 ms; note: the top bits change it 6 dB each, far under the 4-bit swing |
| CRUSHER [retired] | RATE | 500 Hz / 4.90 kHz / 48.0 kHz | nothing | click removed (+11 → +2 dB) | pass, settles with the sound |
| CRUSHER [retired] | DRIVE | +0.0 dB / +12.0 dB / +16.9 dB | heard after 210.5 ms to 90 % | readout +0.0 dB / +13.5 dB / +24.1 dB → +0.0 dB / +12.0 dB / +16.9 dB; heard in 2.5 ms (was 210.5) | pass, 2.5 ms; note: +0.5 dB more into the quantiser at 1 % |
| CRUSHER [retired] | JITTER | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| CRUSHER [retired] | TONE | 800 Hz / 4.00 kHz / 20.0 kHz | heard after 274.0 ms to 90 % | heard in 3.5 ms (was 274.0) | pass, 3.5 ms |
| CRUSHER [retired] | OUTPUT | -24.0 dB / -6.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 5.0 ms |
| CHANNEL STRIP [retired] | INPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 273.5 ms to 90 % | heard in 4.5 ms (was 273.5) | pass, 4.5 ms |
| CHANNEL STRIP [retired] | HIGH PASS | OFF / 77.5 Hz / 300 Hz | 1 % does nothing (-120 dB of the swing); heard after 276.5 ms to 90 % | readout 20.0 Hz / 77.5 Hz / 300 Hz → OFF / 77.5 Hz / 300 Hz; heard in 5.0 ms (was 276.5) | pass, 5.0 ms; note: the readout stays OFF across it |
| CHANNEL STRIP [retired] | HIGH | -15.0 dB / +0.0 dB / +15.0 dB | heard after 274.0 ms to 90 %; click: +27 dB above 8 kHz (-57 dBFS) | heard in 4.0 ms (was 274.0) | pass, 4.0 ms |
| CHANNEL STRIP [retired] | MID | -15.0 dB / +0.0 dB / +15.0 dB | heard after 283.0 ms to 90 % | heard in 2.0 ms (was 283.0) | pass, 2.0 ms |
| CHANNEL STRIP [retired] | MID FREQ | 400 Hz / 1.60 kHz / 6.40 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| CHANNEL STRIP [retired] | LOW | -15.0 dB / +0.0 dB / +15.0 dB | heard after 256.5 ms to 90 % | heard in 4.0 ms (was 256.5) | pass, 4.0 ms |
| CHANNEL STRIP [retired] | COMP THRESH | -30.0 dB / -15.0 dB / +0.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, 6.5 ms; note: little to act on in the test program there |
| CHANNEL STRIP [retired] | COMP RATIO | 2.0:1 / 5.0:1 / 8.0:1 | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| CHANNEL STRIP [retired] | OUTPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 273.5 ms to 90 % | heard in 4.5 ms (was 273.5) | pass, 4.5 ms |
| STUDIO [retired] | ROOM SIZE | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, settles with the sound |
| STUDIO [retired] | DECAY | 200 ms / 1.00 s / 5.00 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| STUDIO [retired] | PRE DELAY | 10.0 ms / 56.6 ms / 320.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| STUDIO [retired] | EARLY LEVEL | -12.0 dB / +0.0 dB / +12.0 dB | heard after 264.5 ms to 90 % | heard in 3.0 ms (was 264.5) | pass, 3.0 ms; note: early reflections at −12 dB sit under the tail |
| STUDIO [retired] | DAMPING | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, settles with the sound |
| STUDIO [retired] | WIDTH | 0 % / 50 % / 100 % | heard after 213.5 ms to 90 % | heard in 2.0 ms (was 213.5) | pass, 2.0 ms |
| STUDIO [retired] | OUTPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 273.5 ms to 90 % | heard in 4.5 ms (was 273.5) | pass, 4.5 ms |
| DIGITAL REVERB [retired] | DECAY | 200 ms / 8.10 s / 16.0 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: a time past what the 0.8 s test render can hear |
| DIGITAL REVERB [retired] | PRE DELAY | 0 ms / 160.0 ms / 320.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| DIGITAL REVERB [retired] | DIFFUSION | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| DIGITAL REVERB [retired] | MOD RATE | 0.10 Hz / 1.00 Hz / 10.0 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| DIGITAL REVERB [retired] | MOD DEPTH | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: the sweep's delay swing (ms) is in step with the knob; any sweep moves the waveform at once |
| DIGITAL REVERB [retired] | HIGH CUT | 2.50 kHz / 7.07 kHz / 20.0 kHz | heard after 267.5 ms to 90 % | heard in 3.5 ms (was 267.5) | pass, 3.5 ms |
| DIGITAL REVERB [retired] | OUTPUT | -24.0 dB / -9.0 dB / +6.0 dB | heard after 287.0 ms to 90 % | heard in 4.5 ms (was 287.0) | pass, 4.5 ms |
| SPRING REVERB [retired] | DWELL | -10.5 dB / +3.8 dB / +8.9 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| SPRING REVERB [retired] | DECAY | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, settles with the sound |
| SPRING REVERB [retired] | TONE | -9.0 dB / +0.0 dB / +9.0 dB | heard after 221.5 ms to 90 % | heard in 4.0 ms (was 221.5) | pass, 4.0 ms |
| SPRING REVERB [retired] | TENSION | ×1.30 / ×1.00 / ×0.70 | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → ×1.30 / ×1.00 / ×0.70 | pass, settles with the sound |
| AMP ROOM [retired] | GAIN | +0.0 dB / +27.4 dB / +39.2 dB | readout had no unit ("0.0" has no unit); heard after 276.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → +0.0 dB / +27.4 dB / +39.2 dB; heard in 0.0 ms (was 276.5) | pass, 0.0 ms; note: more GAIN adds little |
| AMP ROOM [retired] | BASS | -12.0 dB / +0.0 dB / +12.0 dB | readout had no unit ("0.0" has no unit); heard after 258.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → -12.0 dB / +0.0 dB / +12.0 dB; heard in 2.5 ms (was 258.0) | pass, 2.5 ms |
| AMP ROOM [retired] | MID | -12.0 dB / +0.0 dB / +12.0 dB | readout had no unit ("0.0" has no unit); heard after 229.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → -12.0 dB / +0.0 dB / +12.0 dB; heard in 4.0 ms (was 229.5) | pass, 4.0 ms |
| AMP ROOM [retired] | TREBLE | -12.0 dB / +0.0 dB / +12.0 dB | readout had no unit ("0.0" has no unit); heard after 214.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → -12.0 dB / +0.0 dB / +12.0 dB; heard in 0.5 ms (was 214.5) | pass, 0.5 ms |
| AMP ROOM [retired] | PRESENCE | -8.0 dB / +0.0 dB / +8.0 dB | readout had no unit ("0.0" has no unit); heard after 232.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → -8.0 dB / +0.0 dB / +8.0 dB; heard in 3.0 ms (was 232.0) | pass, 3.0 ms |
| AMP ROOM [retired] | MASTER | -inf dB / -8.0 dB / -1.9 dB | readout had no unit ("0.0" has no unit); heard after 203.5 ms to 90 %; click: +25 dB above 8 kHz (-49 dBFS) | readout 0.0 / 5.0 / 10.0 → -inf dB / -8.0 dB / -1.9 dB; heard in 0.0 ms (was 203.5); click removed (+25 → +0 dB) | pass, 0.0 ms |
| ECHO [retired] | TIME | 1.00 ms / 44.7 ms / 2.00 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms; note: a time past what the 0.8 s test render can hear |
| ECHO [retired] | FEEDBACK | 0 % / 48 % / 95 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| ECHO [retired] | TONE | 500 Hz / 3.16 kHz / 20.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 4.0 ms |
| ECHO [retired] | MIX | 0 % / 50 % / 100 % | heard after 239.5 ms to 90 % | heard in 0.0 ms (was 239.5) | pass, 0.0 ms |
| HEAT [retired] | DRIVE | +0.0 dB / +12.0 dB / +24.0 dB | heard after 246.0 ms to 90 %; click: +17 dB above 8 kHz (-55 dBFS) | heard in 0.0 ms (was 246.0) | pass, 0.0 ms |
| HEAT [retired] | BIAS | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| HEAT [retired] | TONE | 2.00 kHz / 6.32 kHz / 20.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 4.5 ms |
| HEAT [retired] | OUTPUT | -24.0 dB / -6.0 dB / +12.0 dB | heard after 274.0 ms to 90 %; click: +25 dB above 8 kHz (-52 dBFS) | heard in 0.5 ms (was 274.0) | pass, 0.5 ms |
| HERITAGE [retired] | LOW BOOST | +0.0 dB / +7.0 dB / +14.0 dB | readout had no unit ("0.0" has no unit); heard after 238.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → +0.0 dB / +7.0 dB / +14.0 dB; heard in 0.0 ms (was 238.0) | pass, 0.0 ms |
| HERITAGE [retired] | LOW ATTEN | +0.0 dB / -6.0 dB / -12.0 dB | readout had no unit ("0.0" has no unit); heard after 236.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → +0.0 dB / -6.0 dB / -12.0 dB; heard in 1.0 ms (was 236.5) | pass, 1.0 ms |
| HERITAGE [retired] | HIGH BOOST | +0.0 dB / +7.5 dB / +15.0 dB | readout had no unit ("0.0" has no unit); heard after 246.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → +0.0 dB / +7.5 dB / +15.0 dB; heard in 4.0 ms (was 246.5) | pass, 4.0 ms |
| HERITAGE [retired] | BANDWIDTH | Q 2.4 / Q 1.4 / Q 0.4 | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → Q 2.4 / Q 1.4 / Q 0.4 | pass, 0.0 ms |
| HERITAGE [retired] | HIGH ATTEN | +0.0 dB / -8.0 dB / -16.0 dB | readout had no unit ("0.0" has no unit); heard after 246.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → +0.0 dB / -8.0 dB / -16.0 dB; heard in 3.5 ms (was 246.0) | pass, 3.5 ms |
| FOLLOW [retired] | CUTOFF | 20.0 Hz / 632 Hz / 20.0 kHz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 8.5 ms; note: the ring at the old cutoff dies away |
| FOLLOW [retired] | RESONANCE | Q 0.5 / Q 6.0 / Q 11.5 | readout had no unit ("0.0" has no unit); heard after 285.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → Q 0.5 / Q 6.0 / Q 11.5; heard in 2.5 ms (was 285.5) | pass, 2.5 ms |
| FOLLOW [retired] | ENV DEPTH | +0.0 oct / +2.0 oct / +4.0 oct | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → +0.0 oct / +2.0 oct / +4.0 oct | pass, 4.0 ms |
| FOLLOW [retired] | ATTACK | 100 µs / 3.16 ms / 100.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: little to act on in the test program there |
| FOLLOW [retired] | RELEASE | 10.0 ms / 100.0 ms / 1.00 s | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound; note: little to act on in the test program there |
| FOLLOW [retired] | INPUT | -12.0 dB / +0.0 dB / +12.0 dB | nothing | glide now 1.5 ms (was about 200 ms) | pass, settles with the sound |
| FOLLOW [retired] | OUTPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 274.0 ms to 90 % | heard in 0.0 ms (was 274.0) | pass, 0.0 ms |
| VOWEL [retired] | VOWEL MORPH | U / A / O | readout had no unit ("0.00" has no unit) | readout 0.00 / 2.00 / 4.00 → U / A / O | pass, 12.5 ms; note: three formant resonances ring in at the new vowel |
| VOWEL [retired] | RESONANCE | Q 2.0 / Q 11.0 / Q 20.0 | readout had no unit ("0.0" has no unit); heard after 274.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → Q 2.0 / Q 11.0 / Q 20.0; heard in 1.5 ms (was 274.0) | pass, 1.5 ms |
| VOWEL [retired] | FORMANT SHIFT | -12.0 st / +0.0 st / +12.0 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12.0 st / +0.0 st / +12.0 st | pass, 5.0 ms |
| VOWEL [retired] | ENV AMOUNT | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); 1 % does nothing (-120 dB of the swing) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, settles with the sound; note: the envelope moves MORPH in step with the knob, up to the last vowel |
| VOWEL [retired] | ATTACK | 1.00 ms / 10.0 ms / 100.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| VOWEL [retired] | DRY / WET | 0 % / 50 % / 100 % | heard after 235.5 ms to 90 % | heard in 0.0 ms (was 235.5) | pass, 0.0 ms |
| VOWEL [retired] | INPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 274.0 ms to 90 % | heard in 0.5 ms (was 274.0) | pass, 0.5 ms |
| VOWEL [retired] | OUTPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 274.0 ms to 90 % | heard in 0.0 ms (was 274.0) | pass, 0.0 ms |
| FIELD [retired] | WIDTH | 0 % / 100 % / 200 % | heard after 201.0 ms to 90 % | heard in 0.0 ms (was 201.0) | pass, 0.0 ms |
| FIELD [retired] | BASS MONO | OFF / 89.4 Hz / 400 Hz | 1 % does nothing (-120 dB of the swing); heard after 230.0 ms to 90 % | readout 20.0 Hz / 89.4 Hz / 400 Hz → OFF / 89.4 Hz / 400 Hz; heard in 2.5 ms (was 230.0) | pass, 2.5 ms; note: the readout stays OFF across it |
| FIELD [retired] | BALANCE | -100 % / 0 % / 100 % | heard after 254.0 ms to 90 % | heard in 0.0 ms (was 254.0) | pass, 0.0 ms |
| FIELD [retired] | ROTATE | -45° / 0° / +45° | readout had no unit ("-45.00" has no unit); heard after 219.0 ms to 90 % | readout -45.00 / 0.00 / 45.00 → -45° / 0° / +45°; heard in 0.0 ms (was 219.0) | pass, 0.0 ms |
| ENSEMBLE [retired] | RATE | 0.05 Hz / 2.52 Hz / 5.00 Hz | readout had no unit ("0.05" has no unit) | readout 0.05 / 2.52 / 5.00 → 0.05 Hz / 2.52 Hz / 5.00 Hz | pass, settles with the sound |
| ENSEMBLE [retired] | DEPTH | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 2.5 ms; note: the sweep's delay swing (ms) is in step with the knob; any sweep moves the waveform at once |
| ENSEMBLE [retired] | MIX | 0 % / 50 % / 100 % | heard after 254.5 ms to 90 % | heard in 0.0 ms (was 254.5) | pass, 0.0 ms |
| MOTION [retired] | RATE | 0.10 Hz / 10.0 Hz / 20.0 Hz | readout had no unit ("0.10" has no unit) | readout 0.10 / 10.05 / 20.00 → 0.10 Hz / 10.0 Hz / 20.0 Hz | pass, settles with the sound |
| MOTION [retired] | DEPTH | 0 % / 50 % / 100 % | heard after 156.5 ms to 90 % | heard in 2.0 ms (was 156.5) | pass, 2.0 ms |
| SWEEP [retired] | RATE | 0.10 Hz / 5.05 Hz / 10.0 Hz | readout had no unit ("0.10" has no unit) | readout 0.10 / 5.05 / 10.00 → 0.10 Hz / 5.05 Hz / 10.0 Hz | pass, settles with the sound |
| SWEEP [retired] | DEPTH | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 289.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 3.5 ms (was 289.0) | pass, 3.5 ms; note: the sweep's range is in step with the knob; any sweep moves the waveform at once |
| SWEEP [retired] | FEEDBACK | 0 % / 45 % / 90 % | readout had no unit ("0.0" has no unit); heard after 252.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 45 % / 90 %; heard in 2.0 ms (was 252.0) | pass, 2.0 ms |
| SWEEP [retired] | MIX | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 256.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 0.0 ms (was 256.0) | pass, 0.0 ms |
| FLANGE [retired] | RATE | 0.01 Hz / 2.50 Hz / 5.00 Hz | readout had no unit ("0.01" has no unit) | readout 0.01 / 2.50 / 5.00 → 0.01 Hz / 2.50 Hz / 5.00 Hz | pass, settles with the sound |
| FLANGE [retired] | DEPTH | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 % | pass, 3.5 ms; note: the sweep's delay swing (ms) is in step with the knob; any sweep moves the waveform at once |
| FLANGE [retired] | DELAY | 200 µs / 5.20 ms / 10.2 ms | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0 → 200 µs / 5.20 ms / 10.2 ms | pass, 63.5 ms; note: glides 10 ms so the pitch bends instead of zipping |
| FLANGE [retired] | FEEDBACK | 0 % / 45 % / 90 % | readout had no unit ("0.0" has no unit); heard after 250.5 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 45 % / 90 %; heard in 0.5 ms (was 250.5) | pass, 0.5 ms |
| FLANGE [retired] | MIX | 0 % / 50 % / 100 % | readout had no unit ("0.0" has no unit); heard after 237.0 ms to 90 % | readout 0.0 / 5.0 / 10.0 → 0 % / 50 % / 100 %; heard in 0.0 ms (was 237.0) | pass, 0.0 ms |
| PULSE FX [retired] | SMOOTH | 1.00 ms / 10.0 ms / 100.0 ms | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| PULSE FX [retired] | DEPTH | 0 % / 50 % / 100 % | nothing | glide now 1.5 ms (was about 200 ms) | pass, 0.0 ms |
| IR ROOM [retired] | PRE | 0 ms / 60.0 ms / 120.0 ms | click: +23 dB above 8 kHz (-40 dBFS) | click removed (+23 → +1 dB) | pass, settles with the sound |
| IR ROOM [retired] | LOW CUT | 20.0 Hz / 126 Hz / 800 Hz | nothing | glide now 1.5 ms (was about 200 ms) | pass, 3.0 ms |
| IR ROOM [retired] | HIGH CUT | 2.00 kHz / 6.32 kHz / 20.0 kHz | heard after 291.0 ms to 90 %; click: +25 dB above 8 kHz (-37 dBFS) | heard in 4.0 ms (was 291.0); click removed (+25 → +5 dB) | pass, 4.0 ms |
| IR ROOM [retired] | MIX | 0 % / 50 % / 100 % | heard after 243.5 ms to 90 %; click: +23 dB above 8 kHz (-34 dBFS) | heard in 0.0 ms (was 243.5); click removed (+23 → +0 dB) | pass, 0.0 ms |

## Stock plug-ins (561 knobs: 0 failing, 192 notes)

"What was wrong" is the same audit run on the code before this change (191 knobs failed there:
141 readouts without a unit, 30 clicks, the rest dead zones). PITCHLINE is audited on its own
(tools/pitchline) and is left out here; it still gets the host glide. A knob shown "(with X)" is
measured with the switch or band that makes it act turned on.

| Unit | Knob | Reads 0 / 50 / 100 % | What was wrong | What changed | Result |
|---|---|---|---|---|---|
| TRUEPHASE EQ | 1 FREQ | 20.0 Hz / 632 Hz / 20.0 kHz  (with 1 ON ON) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TRUEPHASE EQ | 1 Q | Q 0.30 / Q 0.77 / Q 2.0  (with 1 ON ON) | readout had no unit ("0.30" has no unit) | readout 0.30 / 0.77 / 2.00  (with 1 ON ON) → Q 0.30 / Q 0.77 / Q 2.0  (with 1 ON ON) | pass, 0.0 ms |
| TRUEPHASE EQ | 2 FREQ | 20.0 Hz / 632 Hz / 20.0 kHz  (with 2 GAIN +24.0 dB) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TRUEPHASE EQ | 2 GAIN | -24.0 dB / +0.0 dB / +24.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TRUEPHASE EQ | 2 Q | Q 0.10 / Q 1.1 / Q 12.0  (with 2 GAIN +24.0 dB) | readout had no unit ("0.10" has no unit) | readout 0.10 / 1.10 / 12.00  (with 2 GAIN +24.0 dB) → Q 0.10 / Q 1.1 / Q 12.0  (with 2 GAIN +24.0 dB) | pass, 0.0 ms |
| TRUEPHASE EQ | 3 FREQ | 20.0 Hz / 632 Hz / 20.0 kHz  (with 3 GAIN +24.0 dB) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TRUEPHASE EQ | 3 GAIN | -24.0 dB / +0.0 dB / +24.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TRUEPHASE EQ | 3 Q | Q 0.10 / Q 1.1 / Q 12.0  (with 3 GAIN +24.0 dB) | readout had no unit ("0.10" has no unit) | readout 0.10 / 1.10 / 12.00  (with 3 GAIN +24.0 dB) → Q 0.10 / Q 1.1 / Q 12.0  (with 3 GAIN +24.0 dB) | pass, 0.0 ms |
| TRUEPHASE EQ | 4 FREQ | 20.0 Hz / 632 Hz / 20.0 kHz  (with 4 GAIN +24.0 dB) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TRUEPHASE EQ | 4 GAIN | -24.0 dB / +0.0 dB / +24.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TRUEPHASE EQ | 4 Q | Q 0.10 / Q 1.1 / Q 12.0  (with 4 GAIN +24.0 dB) | readout had no unit ("0.10" has no unit) | readout 0.10 / 1.10 / 12.00  (with 4 GAIN +24.0 dB) → Q 0.10 / Q 1.1 / Q 12.0  (with 4 GAIN +24.0 dB) | pass, 0.0 ms |
| TRUEPHASE EQ | 5 FREQ | 20.0 Hz / 632 Hz / 20.0 kHz  (with 5 GAIN +24.0 dB) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TRUEPHASE EQ | 5 GAIN | -24.0 dB / +0.0 dB / +24.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TRUEPHASE EQ | 5 Q | Q 0.10 / Q 1.1 / Q 12.0  (with 5 GAIN +24.0 dB) | readout had no unit ("0.10" has no unit) | readout 0.10 / 1.10 / 12.00  (with 5 GAIN +24.0 dB) → Q 0.10 / Q 1.1 / Q 12.0  (with 5 GAIN +24.0 dB) | pass, 0.0 ms |
| TRUEPHASE EQ | 6 FREQ | 20.0 Hz / 632 Hz / 20.0 kHz  (with 6 GAIN +24.0 dB) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TRUEPHASE EQ | 6 GAIN | -24.0 dB / +0.0 dB / +24.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TRUEPHASE EQ | 6 Q | Q 0.10 / Q 1.1 / Q 12.0  (with 6 GAIN +24.0 dB) | readout had no unit ("0.10" has no unit) | readout 0.10 / 1.10 / 12.00  (with 6 GAIN +24.0 dB) → Q 0.10 / Q 1.1 / Q 12.0  (with 6 GAIN +24.0 dB) | pass, 0.0 ms |
| TRUEPHASE EQ | 7 FREQ | 20.0 Hz / 632 Hz / 20.0 kHz  (with 7 GAIN +24.0 dB) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TRUEPHASE EQ | 7 GAIN | -24.0 dB / +0.0 dB / +24.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TRUEPHASE EQ | 7 Q | Q 0.10 / Q 1.1 / Q 12.0  (with 7 GAIN +24.0 dB) | readout had no unit ("0.10" has no unit) | readout 0.10 / 1.10 / 12.00  (with 7 GAIN +24.0 dB) → Q 0.10 / Q 1.1 / Q 12.0  (with 7 GAIN +24.0 dB) | pass, 0.0 ms |
| TRUEPHASE EQ | 8 FREQ | 20.0 Hz / 632 Hz / 20.0 kHz  (with 8 ON ON) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TRUEPHASE EQ | 8 Q | Q 0.30 / Q 0.77 / Q 2.0  (with 8 ON ON) | readout had no unit ("0.30" has no unit) | readout 0.30 / 0.77 / 2.00  (with 8 ON ON) → Q 0.30 / Q 0.77 / Q 2.0  (with 8 ON ON) | pass, 0.0 ms |
| TRUEPHASE EQ | OUTPUT | -24.0 dB / +0.0 dB / +24.0 dB | click: +47 dB above 8 kHz (-26 dBFS) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.5 ms |
| MIRROR EQ | APPLY | -100 % / 50 % / 200 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| MIRROR EQ | SMOOTHING | 0 % / 50 % / 100 % | readout had no unit ("0.00" has no unit) | readout 0.00 / 0.50 / 1.00 → 0 % / 50 % / 100 % | pass, 0.0 ms |
| MIRROR EQ | MAX GAIN | +3.0 dB / +13.5 dB / +24.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| MIRROR EQ | LOW LIMIT | 20.0 Hz / 100 Hz / 500 Hz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| MIRROR EQ | HIGH LIMIT | 2.00 kHz / 6.32 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| MIRROR EQ | OUTPUT | -24.0 dB / +0.0 dB / +24.0 dB | click: +47 dB above 8 kHz (-26 dBFS) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.5 ms |
| QUADPRESS | LOW / LO-MID | 30.0 Hz / 173 Hz / 1.00 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| QUADPRESS | LO-MID / HI-MID | 151 Hz / 949 Hz / 6.00 kHz | click: +37 dB above 8 kHz (-48 dBFS) | readout 150 Hz / 949 Hz / 6.00 kHz → 151 Hz / 949 Hz / 6.00 kHz | pass, 3.5 ms |
| QUADPRESS | HI-MID / HIGH | 1.26 kHz / 4.00 kHz / 16.0 kHz | 1 % does nothing (-120 dB of the swing); click: +43 dB above 8 kHz (-41 dBFS) | readout 1.00 kHz / 4.00 kHz / 16.0 kHz → 1.26 kHz / 4.00 kHz / 16.0 kHz | pass, 4.0 ms; note: the readout stays 1.26 kHz across it |
| QUADPRESS | OUTPUT | -24.0 dB / +0.0 dB / +24.0 dB | click: +43 dB above 8 kHz (-27 dBFS) | gain ramps per sample; host glide 1.5 ms | pass, 0.5 ms |
| QUADPRESS | MIX | 0 % / 50 % / 100 % | click: +39 dB above 8 kHz (-46 dBFS) | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms |
| QUADPRESS | LOW THRESH | -60.0 dB / -30.0 dB / +0.0 dB | nothing | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms; note: little to act on in the test program there |
| QUADPRESS | LOW RATIO | 1.0:1 / 4.5:1 / 20:1 | readout had no unit ("1.00" has no unit) | readout 1.00 / 4.47 / 20.00 → 1.0:1 / 4.5:1 / 20:1 | pass, 4.5 ms; note: little to act on in the test program there |
| QUADPRESS | LOW ATTACK | 100 µs / 4.47 ms / 200.0 ms | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound; note: shorter than a cycle of most notes |
| QUADPRESS | LOW RELEASE | 5.00 ms / 100.0 ms / 2.00 s | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound; note: shorter than a cycle of most notes |
| QUADPRESS | LOW EXPAND | -inf dB / -55.0 dB / -20.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-inf dB) |
| QUADPRESS | LOW GAIN | -24.0 dB / +0.0 dB / +24.0 dB | click: +36 dB above 8 kHz (-46 dBFS) | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms |
| QUADPRESS | LO-MID THRESH | -60.0 dB / -30.0 dB / +0.0 dB | click: +41 dB above 8 kHz (-43 dBFS) | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms; note: little to act on in the test program there |
| QUADPRESS | LO-MID RATIO | 1.0:1 / 4.5:1 / 20:1  (with LO-MID / HI-MID 6.00 kHz) | readout had no unit ("1.00" has no unit) | readout 1.00 / 4.47 / 20.00  (with LO-MID / HI-MID 6.00 kHz) → 1.0:1 / 4.5:1 / 20:1  (with LO-MID / HI-MID 6.00 kHz) | pass, 3.5 ms; note: little to act on in the test program there |
| QUADPRESS | LO-MID ATTACK | 100 µs / 4.47 ms / 200.0 ms  (with DETECT PEAK) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: shorter than a cycle of most notes |
| QUADPRESS | LO-MID RELEASE | 5.00 ms / 100.0 ms / 2.00 s  (with DETECT PEAK) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound; note: shorter than a cycle of most notes |
| QUADPRESS | LO-MID EXPAND | -inf dB / -55.0 dB / -20.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-inf dB) |
| QUADPRESS | LO-MID GAIN | -24.0 dB / +0.0 dB / +24.0 dB | click: +43 dB above 8 kHz (-28 dBFS) | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms |
| QUADPRESS | HI-MID THRESH | -60.0 dB / -30.0 dB / +0.0 dB | nothing | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms; note: little to act on in the test program there |
| QUADPRESS | HI-MID RATIO | 1.0:1 / 4.5:1 / 20:1  (with HI-MID / HIGH 16.0 kHz) | readout had no unit ("1.00" has no unit) | readout 1.00 / 4.47 / 20.00  (with HI-MID / HIGH 16.0 kHz) → 1.0:1 / 4.5:1 / 20:1  (with HI-MID / HIGH 16.0 kHz) | pass, 4.5 ms; note: little to act on in the test program there |
| QUADPRESS | HI-MID ATTACK | 100 µs / 4.47 ms / 200.0 ms  (with DETECT PEAK) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 4.0 ms; note: shorter than a cycle of most notes |
| QUADPRESS | HI-MID RELEASE | 5.00 ms / 100.0 ms / 2.00 s  (with HI-MID / HIGH 16.0 kHz) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 1.5 ms |
| QUADPRESS | HI-MID EXPAND | -inf dB / -55.0 dB / -20.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-inf dB) |
| QUADPRESS | HI-MID GAIN | -24.0 dB / +0.0 dB / +24.0 dB | nothing | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms |
| QUADPRESS | HIGH THRESH | -60.0 dB / -30.0 dB / +0.0 dB | nothing | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms; note: little to act on in the test program there |
| QUADPRESS | HIGH RATIO | 1.0:1 / 4.5:1 / 20:1 | readout had no unit ("1.00" has no unit) | readout 1.00 / 4.47 / 20.00 → 1.0:1 / 4.5:1 / 20:1 | pass, 4.5 ms; note: little to act on in the test program there |
| QUADPRESS | HIGH ATTACK | 100 µs / 4.47 ms / 200.0 ms | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: shorter than a cycle of most notes |
| QUADPRESS | HIGH RELEASE | 5.00 ms / 100.0 ms / 2.00 s | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 1.5 ms |
| QUADPRESS | HIGH EXPAND | -inf dB / -55.0 dB / -20.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-inf dB) |
| QUADPRESS | HIGH GAIN | -24.0 dB / +0.0 dB / +24.0 dB | nothing | gain ramps per sample; host glide 1.5 ms | pass, 0.5 ms |
| HALO | PRE-DELAY | 0 ms / 125.0 ms / 250.0 ms | nothing | pre-delay changes crossfade over 5 ms (was a jump that clicked); host glide 1.5 ms | pass, settles with the sound |
| HALO | DECAY | 200 ms / 2.45 s / 30.0 s | readout had no unit ("0.20" has no unit) | readout 0.20 / 2.45 / 30.00 → 200 ms / 2.45 s / 30.0 s | pass, settles with the sound |
| HALO | SIZE | 0 % / 50 % / 100 % | nothing | line lengths slide (±0.25 sample per sample) instead of jumping; host glide 1.5 ms | pass, settles with the sound |
| HALO | DENSITY | 0 % / 50 % / 100 % | nothing | diffuser lengths slide instead of jumping; host glide 1.5 ms | pass, settles with the sound |
| HALO | ATTACK | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound; note: little to act on in the test program there |
| HALO | EARLY | 0 % / 50 % / 100 % | nothing | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms |
| HALO | LOW DECAY | 0.25× / 1.00× / 4.00× | readout had no unit ("0.25" has no unit) | readout 0.25 / 1.00 / 4.00 → 0.25× / 1.00× / 4.00× | pass, settles with the sound |
| HALO | LOW FREQ | 50.0 Hz / 224 Hz / 1.00 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| HALO | HIGH DECAY | 0.10× / 0.45× / 2.00× | readout had no unit ("0.10" has no unit) | readout 0.10 / 0.45 / 2.00 → 0.10× / 0.45× / 2.00× | pass, settles with the sound |
| HALO | HIGH FREQ | 1.00 kHz / 4.00 kHz / 16.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| HALO | MOD DEPTH | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound; note: the sweep's delay swing (ms) is in step with the knob; any sweep moves the waveform at once |
| HALO | MOD RATE | 0.05 Hz / 0.50 Hz / 5.00 Hz | readout had no unit ("0.05" has no unit) | readout 0.05 / 0.50 / 5.00 → 0.05 Hz / 0.50 Hz / 5.00 Hz | pass, settles with the sound |
| HALO | WIDTH | 0 % / 75 % / 150 % | nothing | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms |
| HALO | LOW CUT | 20.0 Hz / 141 Hz / 1.00 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.0 ms |
| HALO | HIGH CUT | 1.00 kHz / 4.47 kHz / 20.0 kHz | click: +40 dB above 8 kHz (-55 dBFS) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.5 ms |
| HALO | MIX | 0 % / 50 % / 100 % | click: +37 dB above 8 kHz (-56 dBFS) | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms |
| TAPGRID | FEEDBACK | 0 % / 48 % / 95 %  (with TAPS 1) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | MIX | 0 % / 50 % / 100 % | click: +37 dB above 8 kHz (-49 dBFS) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms |
| TAPGRID | LOW CUT | 20.0 Hz / 200 Hz / 2.00 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 4.0 ms |
| TAPGRID | HIGH CUT | 1.00 kHz / 4.47 kHz / 20.0 kHz | click: +37 dB above 8 kHz (-50 dBFS) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 4.5 ms |
| TAPGRID | T1 TIME | 1.00 ms / 63.2 ms / 4.00 s | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T1 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: a level near silence (-60.0 dB) |
| TAPGRID | T1 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 1.5 ms |
| TAPGRID | T1 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 1.5 ms |
| TAPGRID | T1 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, settles with the sound |
| TAPGRID | T2 TIME | 1.00 ms / 63.2 ms / 4.00 s | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T2 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-60.0 dB) |
| TAPGRID | T2 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T2 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T2 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T3 TIME | 1.00 ms / 63.2 ms / 4.00 s | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T3 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-60.0 dB) |
| TAPGRID | T3 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T3 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T3 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T4 TIME | 1.00 ms / 63.2 ms / 4.00 s | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T4 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB  (with T4 TIME 1.00 ms) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: a level near silence (-60.0 dB) |
| TAPGRID | T4 PAN | L64 / C / R63  (with T4 TIME 1.00 ms) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 1.5 ms |
| TAPGRID | T4 TONE | 200 Hz / 2.00 kHz / 20.0 kHz  (with T4 TIME 1.00 ms) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 1.5 ms |
| TAPGRID | T4 PITCH | -12 st / +0 st / +12 st  (with T4 TIME 1.00 ms) | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00  (with T4 TIME 1.00 ms) → -12 st / +0 st / +12 st  (with T4 TIME 1.00 ms) | pass, settles with the sound |
| TAPGRID | T5 TIME | 1.00 ms / 63.2 ms / 4.00 s  (with TAPS 5) | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T5 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T5 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T5 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T5 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T6 TIME | 1.00 ms / 63.2 ms / 4.00 s  (with TAPS 6) | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T6 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T6 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T6 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T6 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T7 TIME | 1.00 ms / 63.2 ms / 4.00 s  (with TAPS 7) | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T7 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T7 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T7 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T7 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T8 TIME | 1.00 ms / 63.2 ms / 4.00 s  (with TAPS 8) | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T8 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T8 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T8 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T8 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T9 TIME | 1.00 ms / 63.2 ms / 4.00 s  (with TAPS 26) | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T9 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T9 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T9 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T9 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T10 TIME | 1.00 ms / 63.2 ms / 4.00 s  (with TAPS 26) | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T10 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T10 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T10 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T10 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T11 TIME | 1.00 ms / 63.2 ms / 4.00 s  (with TAPS 26) | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T11 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T11 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T11 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T11 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T12 TIME | 1.00 ms / 63.2 ms / 4.00 s  (with TAPS 26) | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T12 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T12 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T12 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T12 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T13 TIME | 1.00 ms / 63.2 ms / 4.00 s  (with TAPS 26) | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T13 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T13 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T13 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T13 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T14 TIME | 1.00 ms / 63.2 ms / 4.00 s  (with TAPS 26) | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T14 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T14 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T14 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T14 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T15 TIME | 1.00 ms / 63.2 ms / 4.00 s  (with TAPS 26) | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T15 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T15 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T15 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T15 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T16 TIME | 1.00 ms / 63.2 ms / 4.00 s  (with TAPS 26) | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.0 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T16 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T16 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T16 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T16 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T17 TIME | 1.00 ms / 63.2 ms / 4.00 s  (with TAPS 26) | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.0 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T17 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T17 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T17 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T17 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T18 TIME | 1.00 ms / 63.2 ms / 4.00 s  (with TAPS 26) | flat 0→10 % (-120 dB of the swing, heard 0.00 dB); 1 % does nothing (-120 dB of the swing) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.5 ms; note: the readout stays 250.0 ms across it |
| TAPGRID | T18 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T18 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T18 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T18 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T19 TIME | 1.00 ms / 63.2 ms / 4.00 s | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T19 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T19 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T19 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T19 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T20 TIME | 1.00 ms / 63.2 ms / 4.00 s | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T20 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T20 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T20 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T20 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T21 TIME | 1.00 ms / 63.2 ms / 4.00 s | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T21 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T21 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T21 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T21 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T22 TIME | 1.00 ms / 63.2 ms / 4.00 s | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T22 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T22 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T22 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T22 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T23 TIME | 1.00 ms / 63.2 ms / 4.00 s | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T23 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T23 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T23 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T23 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T24 TIME | 1.00 ms / 63.2 ms / 4.00 s | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T24 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T24 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T24 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T24 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T25 TIME | 1.00 ms / 63.2 ms / 4.00 s | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T25 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T25 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T25 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T25 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| TAPGRID | T26 TIME | 1.00 ms / 63.2 ms / 4.00 s | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T26 LEVEL | -60.0 dB / -27.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T26 PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T26 TONE | 200 Hz / 2.00 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| TAPGRID | T26 PITCH | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| OFFSET | OUTPUT | -24.0 dB / -6.0 dB / +12.0 dB | nothing | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms |
| MANGLE | DRIVE | 0 % / 50 % / 100 % | nothing | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms |
| MANGLE | TONE | 1.00 kHz / 4.47 kHz / 20.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| MANGLE | CUTOFF | 30.0 Hz / 735 Hz / 18.0 kHz | click: +34 dB above 8 kHz (-40 dBFS) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| MANGLE | RESONANCE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| MANGLE | ENV AMOUNT | -100 % / 0 % / 100 % | click: +28 dB above 8 kHz (-45 dBFS) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 1.5 ms |
| MANGLE | ENV ATTACK | 500 µs / 10.0 ms / 200.0 ms  (with ENV AMOUNT 100 %) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: shorter than a cycle of most notes |
| MANGLE | ENV RELEASE | 10.0 ms / 141.4 ms / 2.00 s  (with ENV AMOUNT 100 %) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: little to act on in the test program there |
| MANGLE | LFO AMOUNT | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 5.5 ms |
| MANGLE | LFO RATE | 0.05 Hz / 1.00 Hz / 20.0 Hz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| MANGLE | SQUASH | 0 % / 50 % / 100 % | click: +24 dB above 8 kHz (-49 dBFS) | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms |
| MANGLE | THUMP | +0.0 dB / +6.0 dB / +12.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 1.0 ms |
| MANGLE | MIX | 0 % / 50 % / 100 % | nothing | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms |
| MANGLE | OUTPUT | -24.0 dB / -6.0 dB / +12.0 dB | click: +27 dB above 8 kHz (-42 dBFS) | gain ramps per sample; host glide 1.5 ms | pass, 0.5 ms |
| FINISHER | EQ AMOUNT | 0 % / 75 % / 150 %  (with SUB +9.0 dB) | nothing | band gains recompute without an allocation on the audio thread; host glide 1.5 ms | pass, 25.0 ms; note: scales every band; the test turns SUB up, and its 60 Hz shelf's phase settles over a few cycles of the bass |
| FINISHER | SUB | -9.0 dB / +0.0 dB / +9.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 16.5 ms; note: its phase settles over a few cycles of the bass |
| FINISHER | LOW | -9.0 dB / +0.0 dB / +9.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| FINISHER | LOW MID | -9.0 dB / +0.0 dB / +9.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| FINISHER | PRESENCE | -9.0 dB / +0.0 dB / +9.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.0 ms |
| FINISHER | BITE | -9.0 dB / +0.0 dB / +9.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.0 ms |
| FINISHER | AIR | -9.0 dB / +0.0 dB / +9.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.0 ms |
| FINISHER | GLUE | 0 % / 50 % / 100 % | nothing | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms; note: it acts on the peaks that cross it |
| FINISHER | WIDTH | 0 % / 100 % / 200 % | nothing | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms |
| FINISHER | LOUDNESS GAIN | +0.0 dB / +12.0 dB / +24.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: the limiter holds the peaks |
| FINISHER | CEILING | -6.0 dB / -3.0 dB / +0.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound; note: little to act on in the test program there |
| VOLT | BEND RANGE | 0 st / 12 st / 24 st | readout had no unit ("0.00" has no unit) | readout 0.00 / 12.00 / 24.00 → 0 st / 12 st / 24 st | pass, 0.0 ms |
| VOLT | GLIDE | 0 ms / 1.00 s / 2.00 s  (with VOICES 1) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| VOLT | VOLUME | -40.0 dB / -14.0 dB / +12.0 dB | click: +13 dB above 8 kHz (-37 dBFS) | click removed (+13 → +0 dB); gain ramps per sample | pass, 0.0 ms |
| VOLT | B TUNE | -24 st / +0 st / +24 st | readout had no unit ("-24.00" has no unit) | readout -24.00 / 0.00 / 24.00 → -24 st / +0 st / +24 st | pass, 0.0 ms |
| VOLT | B FINE | -50 ct / +0 ct / +50 ct | readout had no unit ("-50.00" has no unit) | readout -50.00 / 0.00 / 50.00 → -50 ct / +0 ct / +50 ct | pass, 10.5 ms; note: heard at once; the oscillators' phase keeps the move until the next note |
| VOLT | OSC MIX | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.0 ms |
| VOLT | PULSE WIDTH | 5 % / 50 % / 95 %  (with OSC A PULSE) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 4.0 ms |
| VOLT | SYNC PITCH | 0.0 st / 24.0 st / 48.0 st  (with ENGINE SYNC) | readout had no unit ("0.00" has no unit) | readout 0.00 / 24.00 / 48.00  (with ENGINE SYNC) → 0.0 st / 24.0 st / 48.0 st  (with ENGINE SYNC) | pass, 10.5 ms; note: heard at once; the oscillators' phase keeps the move until the next note |
| VOLT | SYNC ENV | -48 st / +0 st / +48 st  (with ENGINE SYNC) | readout had no unit ("-48.00" has no unit) | readout -48.00 / 0.00 / 48.00  (with ENGINE SYNC) → -48 st / +0 st / +48 st  (with ENGINE SYNC) | pass, 7.0 ms |
| VOLT | TABLE POS | 0 % / 50 % / 100 %  (with ENGINE TABLE) | readout had no unit ("0.00" has no unit) | readout 0.00 / 7.50 / 15.00  (with ENGINE TABLE) → 0 % / 50 % / 100 %  (with ENGINE TABLE) | pass, 6.5 ms |
| VOLT | TABLE ENV | -100 % / 0 % / +100 %  (with ENGINE TABLE) | readout had no unit ("-15.00" has no unit) | readout -15.00 / 0.00 / 15.00  (with ENGINE TABLE) → -100 % / 0 % / +100 %  (with ENGINE TABLE) | pass, 3.5 ms; note: below about −15 % the envelope pushes the table position past its first frame, where it stops; a fast move is heard as a short sweep |
| VOLT | FM RATIO | 0.50× / 2.45× / 12.00×  (with ENGINE FM) | readout had no unit ("0.50" has no unit) | readout 0.50 / 2.45 / 12.00  (with ENGINE FM) → 0.50× / 2.45× / 12.00×  (with ENGINE FM) | pass, 0.0 ms |
| VOLT | FM DEPTH | 0 % / 50 % / 100 %  (with ENGINE FM) | readout had no unit ("0.0" has no unit) | readout 0.0 / 5.0 / 10.0  (with ENGINE FM) → 0 % / 50 % / 100 %  (with ENGINE FM) | pass, 5.5 ms; note: the FM index is in step with the knob (0 … 10); FM's sidebands move the waveform at once and fold back and forth as the index grows |
| VOLT | FM ENV | -100 % / 0 % / +100 %  (with ENGINE FM) | readout had no unit ("-10.00" has no unit) | readout -10.00 / 0.00 / 10.00  (with ENGINE FM) → -100 % / 0 % / +100 %  (with ENGINE FM) | pass, 2.5 ms; note: below −20 % the envelope pulls the FM index under zero, where FM stops (no negative index) |
| VOLT | NOISE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms |
| VOLT | CUTOFF | 30.0 Hz / 735 Hz / 18.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 1.5 ms; note: the top of its range opens past what the notes have there |
| VOLT | RESONANCE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 4.0 ms |
| VOLT | FILTER ENV | -100 % / 0 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 4.5 ms |
| VOLT | KEY TRACK | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.0 ms |
| VOLT | F ATTACK | 1 ms / 100 ms / 10.0 s | readout had no unit ("0.00" has no unit) | readout 0.00 / 0.10 / 10.00 → 1 ms / 100 ms / 10.0 s | pass, 0.0 ms; note: shorter than a cycle of most notes; the readout stays 1 ms across it |
| VOLT | F DECAY | 5 ms / 224 ms / 10.0 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00 → 5 ms / 224 ms / 10.0 s | pass, 0.0 ms |
| VOLT | F SUSTAIN | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| VOLT | F RELEASE | 5 ms / 224 ms / 10.0 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00 → 5 ms / 224 ms / 10.0 s | pass, 0.0 ms; note: a time past what the 0.25 s test render can hear |
| VOLT | ATTACK | 1 ms / 100 ms / 10.0 s | readout had no unit ("0.00" has no unit) | readout 0.00 / 0.10 / 10.00 → 1 ms / 100 ms / 10.0 s | pass, 0.0 ms; note: the readout stays 1 ms across it |
| VOLT | DECAY | 5 ms / 224 ms / 10.0 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00 → 5 ms / 224 ms / 10.0 s | pass, 0.0 ms; note: shorter than a cycle of most notes; the readout stays 5 ms across it |
| VOLT | SUSTAIN | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| VOLT | RELEASE | 5 ms / 224 ms / 10.0 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00 → 5 ms / 224 ms / 10.0 s | pass, 0.0 ms |
| VOLT | VELOCITY | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| VOLT | LFO RATE | 0.05 Hz / 1.22 Hz / 30.0 Hz  (with LFO › FILTER 100 %) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound; note: its phase runs on from where it was, so the filter sits elsewhere than in a steady render; nothing jumps |
| VOLT | VIBRATO | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| VOLT | LFO › FILTER | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.0 ms |
| VOLT | LFO › SHAPE | 0 % / 50 % / 100 %  (with ENGINE TABLE) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.0 ms |
| VOLT | WHEEL › VIBRATO | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| VOLT | CHORUS | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.0 ms |
| VECTOR | BEND RANGE | 0 st / 12 st / 24 st | readout had no unit ("0.00" has no unit) | readout 0.00 / 12.00 / 24.00 → 0 st / 12 st / 24 st | pass, 0.0 ms |
| VECTOR | GLIDE | 0 ms / 1.00 s / 2.00 s  (with VOICES 1) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| VECTOR | VOLUME | -40.0 dB / -14.0 dB / +12.0 dB | click: +6 dB above 8 kHz (-41 dBFS) | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms |
| VECTOR | OSC 1 TUNE | -36 st / +0 st / +36 st | readout had no unit ("-36.00" has no unit) | readout -36.00 / 0.00 / 36.00 → -36 st / +0 st / +36 st | pass, 3.0 ms |
| VECTOR | OSC 1 FINE | -50 ct / +0 ct / +50 ct | readout had no unit ("-50.00" has no unit) | readout -50.00 / 0.00 / 50.00 → -50 ct / +0 ct / +50 ct | pass, 21.0 ms; note: heard at once; the oscillators' phase keeps the move until the next note |
| VECTOR | OSC 2 TUNE | -36 st / +0 st / +36 st | readout had no unit ("-36.00" has no unit) | readout -36.00 / 0.00 / 36.00 → -36 st / +0 st / +36 st | pass, 33.5 ms; note: heard at once; the oscillators' phase keeps the move until the next note |
| VECTOR | OSC 2 FINE | -50 ct / +0 ct / +50 ct | readout had no unit ("-50.00" has no unit) | readout -50.00 / 0.00 / 50.00 → -50 ct / +0 ct / +50 ct | pass, 0.0 ms |
| VECTOR | OSC 3 TUNE | -36 st / +0 st / +36 st | readout had no unit ("-36.00" has no unit) | readout -36.00 / 0.00 / 36.00 → -36 st / +0 st / +36 st | pass, 2.0 ms |
| VECTOR | OSC 3 FINE | -50 ct / +0 ct / +50 ct | readout had no unit ("-50.00" has no unit) | readout -50.00 / 0.00 / 50.00 → -50 ct / +0 ct / +50 ct | pass, 28.5 ms; note: heard at once; the oscillators' phase keeps the move until the next note |
| VECTOR | VECTOR X | -100 % / 0 % / +100 % | readout had no unit ("-1.00" has no unit) | readout -1.00 / 0.00 / 1.00 → -100 % / 0 % / +100 % | pass, 2.5 ms |
| VECTOR | VECTOR Y | -100 % / 0 % / +100 % | readout had no unit ("-1.00" has no unit) | readout -1.00 / 0.00 / 1.00 → -100 % / 0 % / +100 % | pass, 0.0 ms; note: near the top OSC 1 already has almost all of it, and at the bottom edge the dot is level with OSCs 2 and 3 |
| VECTOR | MOTION RATE | 0.02 Hz / 0.45 Hz / 10.0 Hz  (with MOTION CIRCLE) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a rate whose cycle (25 s) is far longer than the 0.25 s test render; the readout stays 0.02 Hz across it |
| VECTOR | MOTION DEPTH | 0 % / 50 % / 100 %  (with MOTION CIRCLE) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms |
| VECTOR | RING 1×2 | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 1.0 ms |
| VECTOR | PULSE WIDTH | 5 % / 50 % / 95 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.0 ms |
| VECTOR | CUTOFF 1 | 30.0 Hz / 735 Hz / 18.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 1.0 ms; note: the top of its range opens past what the notes have there |
| VECTOR | RESO 1 | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 4.5 ms |
| VECTOR | CUTOFF 2 | 20.0 Hz / 600 Hz / 18.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 6.0 ms |
| VECTOR | RESO 2 | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| VECTOR | FILTER BLEND | 0 % / 50 % / 100 %  (with FILTERS PARALLEL) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.0 ms |
| VECTOR | FILTER ENV | -100 % / 0 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.5 ms; note: the envelope pushes the cutoff past the top of its range there, where it stops |
| VECTOR | F ATTACK | 1 ms / 100 ms / 10.0 s | readout had no unit ("0.00" has no unit) | readout 0.00 / 0.10 / 10.00 → 1 ms / 100 ms / 10.0 s | pass, 0.0 ms; note: shorter than a cycle of most notes; the readout stays 1 ms across it |
| VECTOR | F DECAY | 5 ms / 224 ms / 10.0 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00 → 5 ms / 224 ms / 10.0 s | pass, 0.0 ms |
| VECTOR | F SUSTAIN | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| VECTOR | F RELEASE | 5 ms / 224 ms / 10.0 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00 → 5 ms / 224 ms / 10.0 s | pass, 0.0 ms; note: a time past what the 0.25 s test render can hear |
| VECTOR | ATTACK | 1 ms / 100 ms / 10.0 s | readout had no unit ("0.00" has no unit) | readout 0.00 / 0.10 / 10.00 → 1 ms / 100 ms / 10.0 s | pass, 0.0 ms |
| VECTOR | DECAY | 5 ms / 224 ms / 10.0 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00 → 5 ms / 224 ms / 10.0 s | pass, 0.0 ms; note: shorter than a cycle of most notes; the readout stays 5 ms across it |
| VECTOR | SUSTAIN | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| VECTOR | RELEASE | 5 ms / 224 ms / 10.0 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00 → 5 ms / 224 ms / 10.0 s | pass, 0.0 ms |
| VECTOR | LFO 1 RATE | 0.05 Hz / 1.22 Hz / 30.0 Hz  (with MOD 1 FROM LFO 1) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.5 ms; note: its phase runs on from where it was, so the sound sits elsewhere than in a steady render; nothing jumps |
| VECTOR | LFO 2 RATE | 0.02 Hz / 0.45 Hz / 10.0 Hz  (with MOD 1 FROM LFO 2) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: its phase runs on from where it was, so the sound sits elsewhere than in a steady render; nothing jumps |
| VECTOR | DRIVE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.5 ms |
| VECTOR | MOD 1 AMOUNT | -100 % / 0 % / 100 %  (with MOD 1 FROM LFO 1) | click: +7 dB above 8 kHz (-41 dBFS) | click removed (+7 → +5 dB) | pass, 0.0 ms |
| VECTOR | MOD 2 AMOUNT | -100 % / 0 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.5 ms |
| VECTOR | MOD 3 AMOUNT | -100 % / 0 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.5 ms; note: the filter envelope pushes its target past the end of its range there, where it stops |
| VECTOR | MOD 4 AMOUNT | -100 % / 0 % / 100 %  (with MOD 4 FROM LFO 1) | click: +7 dB above 8 kHz (-41 dBFS) | click removed (+7 → +5 dB) | pass, 0.0 ms |
| SPECTRA | BEND RANGE | 0 st / 12 st / 24 st | readout had no unit ("0.00" has no unit) | readout 0.00 / 12.00 / 24.00 → 0 st / 12 st / 24 st | pass, 0.0 ms |
| SPECTRA | GLIDE | 0 ms / 1.00 s / 2.00 s  (with VOICES 1) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | VOLUME | -40.0 dB / -14.0 dB / +12.0 dB | click: +7 dB above 8 kHz (-37 dBFS) | click removed (+7 → +0 dB); gain ramps per sample | pass, 0.5 ms |
| SPECTRA | A TUNE | -24 st / +0 st / +24 st | readout had no unit ("-24.00" has no unit) | readout -24.00 / 0.00 / 24.00 → -24 st / +0 st / +24 st | pass, settles with the sound |
| SPECTRA | A SHAPE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | A COLOR | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | A MOTION | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | A LEVEL | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | B TUNE | -24 st / +0 st / +24 st | readout had no unit ("-24.00" has no unit) | readout -24.00 / 0.00 / 24.00 → -24 st / +0 st / +24 st | pass, settles with the sound |
| SPECTRA | B SHAPE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | B COLOR | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 17.5 ms; note: one coming back starts at a different phase than in a steady render (the tone is heard at once) |
| SPECTRA | B MOTION | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | B LEVEL | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | MORPH | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound; note: near the top the sum passes B, where it stops |
| SPECTRA | MORPH ENV | -100 % / 0 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | MORPH LFO | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | PERFORM X | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound; note: its bottom pushes the morph past A, where it stops |
| SPECTRA | PERFORM Y | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | CUTOFF | 30.0 Hz / 735 Hz / 18.0 kHz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | RESONANCE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | FILTER ENV | -100 % / 0 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | MOD ATTACK | 1 ms / 100 ms / 10.0 s  (with ENV › MOTION 100 %) | readout had no unit ("0.00" has no unit) | readout 0.00 / 0.10 / 10.00  (with ENV › MOTION 100 %) → 1 ms / 100 ms / 10.0 s  (with ENV › MOTION 100 %) | pass, settles with the sound |
| SPECTRA | MOD DECAY | 5 ms / 224 ms / 10.0 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00 → 5 ms / 224 ms / 10.0 s | pass, 0.0 ms |
| SPECTRA | MOD SUSTAIN | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| SPECTRA | MOD RELEASE | 5 ms / 224 ms / 10.0 s  (with ENV › MOTION 100 %) | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00  (with ENV › MOTION 100 %) → 5 ms / 224 ms / 10.0 s  (with ENV › MOTION 100 %) | pass, settles with the sound |
| SPECTRA | ATTACK | 1 ms / 100 ms / 10.0 s | readout had no unit ("0.00" has no unit) | readout 0.00 / 0.10 / 10.00 → 1 ms / 100 ms / 10.0 s | pass, settles with the sound; note: shorter than a cycle of most notes |
| SPECTRA | DECAY | 5 ms / 224 ms / 10.0 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00 → 5 ms / 224 ms / 10.0 s | pass, settles with the sound; note: shorter than a cycle of most notes; the readout stays 5 ms across it |
| SPECTRA | SUSTAIN | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | RELEASE | 5 ms / 224 ms / 10.0 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00 → 5 ms / 224 ms / 10.0 s | pass, settles with the sound; note: the readout stays 5 ms across it |
| SPECTRA | LFO RATE | 0.02 Hz / 0.63 Hz / 20.0 Hz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | VIBRATO | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | CHORUS | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | SPACE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.0 ms |
| SPECTRA | MORPH ATTACK | 1 ms / 100 ms / 10.0 s | readout had no unit ("0.00" has no unit) | readout 0.00 / 0.10 / 10.00 → 1 ms / 100 ms / 10.0 s | pass, settles with the sound; note: shorter than a cycle of most notes; the readout stays 1 ms across it |
| SPECTRA | MORPH DECAY | 5 ms / 224 ms / 10.0 s  (with MORPH ATTACK 1 ms) | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00  (with MORPH ATTACK 0.00) → 5 ms / 224 ms / 10.0 s  (with MORPH ATTACK 1 ms) | pass, settles with the sound; note: shorter than a cycle of most notes; the readout stays 5 ms across it |
| SPECTRA | MORPH SUSTAIN | 0 % / 50 % / 100 %  (with MORPH ATTACK 1 ms) | nothing | readout 0 % / 50 % / 100 %  (with MORPH ATTACK 0.00) → 0 % / 50 % / 100 %  (with MORPH ATTACK 1 ms) | pass, settles with the sound |
| SPECTRA | MORPH RELEASE | 5 ms / 224 ms / 10.0 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00 → 5 ms / 224 ms / 10.0 s | pass, settles with the sound |
| SPECTRA | F ATTACK | 1 ms / 100 ms / 10.0 s | readout had no unit ("0.00" has no unit) | readout 0.00 / 0.10 / 10.00 → 1 ms / 100 ms / 10.0 s | pass, settles with the sound; note: shorter than a cycle of most notes; the readout stays 1 ms across it |
| SPECTRA | F DECAY | 5 ms / 224 ms / 10.0 s  (with F ATTACK 1 ms) | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00  (with F ATTACK 0.00) → 5 ms / 224 ms / 10.0 s  (with F ATTACK 1 ms) | pass, settles with the sound; note: shorter than a cycle of most notes; the readout stays 5 ms across it |
| SPECTRA | F SUSTAIN | 0 % / 50 % / 100 %  (with F ATTACK 1 ms) | nothing | readout 0 % / 50 % / 100 %  (with F ATTACK 0.00) → 0 % / 50 % / 100 %  (with F ATTACK 1 ms) | pass, settles with the sound |
| SPECTRA | F RELEASE | 5 ms / 224 ms / 10.0 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00 → 5 ms / 224 ms / 10.0 s | pass, settles with the sound |
| SPECTRA | MORPH LFO RATE | 0.02 Hz / 0.63 Hz / 20.0 Hz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| SPECTRA | ENV › MOTION | -100 % / 0 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| GRAIN | BEND RANGE | 0 st / 12 st / 24 st | readout had no unit ("0.00" has no unit) | readout 0.00 / 12.00 / 24.00 → 0 st / 12 st / 24 st | pass, 0.0 ms |
| GRAIN | GLIDE | 0 ms / 1.00 s / 2.00 s  (with VOICES 1) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| GRAIN | VOLUME | -40.0 dB / -14.0 dB / +12.0 dB | click: +28 dB above 8 kHz (-38 dBFS) | gain ramps per sample; host glide 1.5 ms | pass, 1.0 ms |
| GRAIN | START | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 109.0 ms; note: grains already playing finish at the old START; new ones (24 a second) start at the new one |
| GRAIN | END | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 212.0 ms; note: grains already playing finish at the old END; new ones (24 a second) play to the new one |
| GRAIN | POSITION | 0 % / 50 % / 100 %  (with START 100 %) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| GRAIN | SCAN | -200 % / 0 % / 200 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| GRAIN | GRAIN SIZE | 10.0 ms / 70.7 ms / 500.0 ms | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| GRAIN | DENSITY | 2 /s / 15 /s / 120 /s | readout had no unit ("2.00" has no unit); 1 % does nothing (-120 dB of the swing) | readout 2.00 / 15.49 / 120.00 → 2 /s / 15 /s / 120 /s | pass, settles with the sound; note: the readout stays 2 /s across it |
| GRAIN | PITCH SCATTER | 0.0 st / 6.0 st / 12.0 st | readout had no unit ("0.00" has no unit) | readout 0.00 / 6.00 / 12.00 → 0.0 st / 6.0 st / 12.0 st | pass, 0.0 ms |
| GRAIN | POS SCATTER | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| GRAIN | STEREO SPREAD | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| GRAIN | REVERSE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: the test hears about a dozen grains, so a 10 % span can add none |
| GRAIN | CUTOFF | 30.0 Hz / 735 Hz / 18.0 kHz | click: +21 dB above 8 kHz (-47 dBFS) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 1.5 ms |
| GRAIN | RESONANCE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.0 ms |
| GRAIN | ATTACK | 1 ms / 100 ms / 10.0 s | readout had no unit ("0.00" has no unit) | readout 0.00 / 0.10 / 10.00 → 1 ms / 100 ms / 10.0 s | pass, 0.0 ms; note: shorter than a cycle of most notes; the readout stays 1 ms across it |
| GRAIN | DECAY | 5 ms / 224 ms / 10.0 s | readout had no unit ("0.01" has no unit); flat 89→99 % (-31 dB of the swing, heard 0.02 dB) | readout 0.01 / 0.22 / 10.00 → 5 ms / 224 ms / 10.0 s | pass, 0.0 ms; note: a time past what the 0.25 s test render can hear |
| GRAIN | SUSTAIN | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| GRAIN | RELEASE | 5 ms / 224 ms / 10.0 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00 → 5 ms / 224 ms / 10.0 s | pass, settles with the sound |
| GRAIN | VELOCITY | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| VAULT | BEND RANGE | 0 st / 12 st / 24 st | readout had no unit ("0.00" has no unit) | readout 0.00 / 12.00 / 24.00 → 0 st / 12 st / 24 st | pass, 0.0 ms |
| VAULT | GLIDE | 0 ms / 1.00 s / 2.00 s  (with VOICES 1) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| VAULT | VOLUME | -40.0 dB / -14.0 dB / +12.0 dB | click: +44 dB above 8 kHz (-32 dBFS) | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms |
| VAULT | TUNE | -24 st / +0 st / +24 st | readout had no unit ("-24.00" has no unit) | readout -24.00 / 0.00 / 24.00 → -24 st / +0 st / +24 st | pass, 32.5 ms; note: heard at once; the oscillators' phase keeps the move until the next note |
| VAULT | VELOCITY | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| VAULT | CUTOFF | 30.0 Hz / 775 Hz / 20.0 kHz | click: +34 dB above 8 kHz (-43 dBFS) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms |
| VAULT | RESONANCE | 0 % / 50 % / 100 %  (with FILTER BAND) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 4.0 ms; note: the filter's resonance starts to peak above 10 %; below that it only shapes the corner |
| VAULT | FILTER ENV | -100 % / 0 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.5 ms; note: the envelope pushes the cutoff past the top of its range there, where it stops |
| VAULT | VEL › CUTOFF | 0 % / 50 % / 100 %  (with FILTER BAND) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.5 ms |
| VAULT | ATTACK | 0 ms / 71 ms / 10.0 s | readout had no unit ("0.00" has no unit) | readout 0.00 / 0.07 / 10.00 → 0 ms / 71 ms / 10.0 s | pass, 0.0 ms |
| VAULT | DECAY | 5 ms / 316 ms / 20.0 s  (with SUSTAIN 0 %) | readout had no unit ("0.01" has no unit); flat 87→97 % (-30 dB of the swing, heard 0.24 dB) | readout 0.01 / 0.32 / 20.00  (with SUSTAIN 0 %) → 5 ms / 316 ms / 20.0 s  (with SUSTAIN 0 %) | pass, 0.0 ms; note: a time past what the 0.25 s test render can hear |
| VAULT | SUSTAIN | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| VAULT | RELEASE | 5 ms / 224 ms / 10.0 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.22 / 10.00 → 5 ms / 224 ms / 10.0 s | pass, 0.0 ms |
| VAULT | F ATTACK | 0 ms / 71 ms / 10.0 s  (with FILTER ENV 100 %) | readout had no unit ("0.00" has no unit) | readout 0.00 / 0.07 / 10.00  (with FILTER ENV 100 %) → 0 ms / 71 ms / 10.0 s  (with FILTER ENV 100 %) | pass, 0.0 ms; note: shorter than a cycle of most notes |
| VAULT | F DECAY | 5 ms / 224 ms / 10.0 s  (with FILTER ENV 100 %) | readout had no unit ("0.01" has no unit); flat 55→65 % (-31 dB of the swing, heard 0.00 dB) | readout 0.01 / 0.22 / 10.00  (with FILTER ENV 100 %) → 5 ms / 224 ms / 10.0 s  (with FILTER ENV 100 %) | pass, 0.0 ms; note: a time past what the 0.25 s test render can hear |
| KITROOM | BEND RANGE | 0 st / 12 st / 24 st | readout had no unit ("0.00" has no unit) | readout 0.00 / 12.00 / 24.00 → 0 st / 12 st / 24 st | pass, 0.0 ms |
| KITROOM | GLIDE | 0 ms / 1.00 s / 2.00 s | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | VOLUME | -40.0 dB / -14.0 dB / +12.0 dB | nothing | gain ramps per sample; host glide 1.5 ms | pass, 1.0 ms |
| KITROOM | SNARE WIRES | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | BEATER | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | OVERHEADS | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | ROOM | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms |
| KITROOM | DRIVE | 0 % / 50 % / 100 % | nothing | the first 1 % fades the drive in (was a step from clean); 1 % and up unchanged; host glide 1.5 ms | pass, 0.5 ms; note: more DRIVE adds little |
| KITROOM | KICK TUNE | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| KITROOM | KICK DECAY | 25 % / 162 % / 300 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | KICK LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| KITROOM | KICK PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | SNARE TUNE | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| KITROOM | SNARE DECAY | 25 % / 162 % / 300 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | SNARE LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| KITROOM | SNARE PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | SIDE STICK TUNE | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| KITROOM | SIDE STICK DECAY | 25 % / 162 % / 300 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | SIDE STICK LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| KITROOM | SIDE STICK PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | HAT CLOSED TUNE | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| KITROOM | HAT CLOSED DECAY | 25 % / 162 % / 300 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| KITROOM | HAT CLOSED LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| KITROOM | HAT CLOSED PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | HAT PEDAL TUNE | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| KITROOM | HAT PEDAL DECAY | 25 % / 162 % / 300 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | HAT PEDAL LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| KITROOM | HAT PEDAL PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | HAT OPEN TUNE | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| KITROOM | HAT OPEN DECAY | 25 % / 162 % / 300 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: the next hit comes before the difference shows |
| KITROOM | HAT OPEN LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| KITROOM | HAT OPEN PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | TOM LOW TUNE | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| KITROOM | TOM LOW DECAY | 25 % / 162 % / 300 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | TOM LOW LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| KITROOM | TOM LOW PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | TOM MID TUNE | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| KITROOM | TOM MID DECAY | 25 % / 162 % / 300 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | TOM MID LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| KITROOM | TOM MID PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | TOM HIGH TUNE | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| KITROOM | TOM HIGH DECAY | 25 % / 162 % / 300 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | TOM HIGH LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| KITROOM | TOM HIGH PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | CRASH TUNE | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| KITROOM | CRASH DECAY | 25 % / 162 % / 300 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: the next hit comes before the difference shows |
| KITROOM | CRASH LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| KITROOM | CRASH PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | RIDE TUNE | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| KITROOM | RIDE DECAY | 25 % / 162 % / 300 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | RIDE LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| KITROOM | RIDE PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | RIDE BELL TUNE | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| KITROOM | RIDE BELL DECAY | 25 % / 162 % / 300 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: the next hit comes before the difference shows |
| KITROOM | RIDE BELL LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| KITROOM | RIDE BELL PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| KITROOM | CHINA TUNE | -12 st / +0 st / +12 st | readout had no unit ("-12.00" has no unit) | readout -12.00 / 0.00 / 12.00 → -12 st / +0 st / +12 st | pass, 0.0 ms |
| KITROOM | CHINA DECAY | 25 % / 162 % / 300 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: the next hit comes before the difference shows |
| KITROOM | CHINA LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| KITROOM | CHINA PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | BEND RANGE | 0 st / 12 st / 24 st | readout had no unit ("0.00" has no unit) | readout 0.00 / 12.00 / 24.00 → 0 st / 12 st / 24 st | pass, 0.0 ms |
| PULSE | GLIDE | 0 ms / 1.00 s / 2.00 s | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | VOLUME | -40.0 dB / -14.0 dB / +12.0 dB | nothing | gain ramps per sample; host glide 1.5 ms | pass, 0.5 ms |
| PULSE | DRIVE | 0 % / 50 % / 100 % | 1 % does nothing (-120 dB of the swing) | the first 1 % fades the drive in (was a step from clean); 1 % and up unchanged; host glide 1.5 ms | pass, 4.0 ms |
| PULSE | CRUSH | 0 % / 50 % / 100 % | 1 % does nothing (-120 dB of the swing) | below 8 % the first sample-hold step fades in (was only 16-bit rounding there, unheard); 8 % and up unchanged; host glide 1.5 ms | pass, settles with the sound; note: each new setting re-steps the waveform |
| PULSE | KICK TUNE | -24 st / +0 st / +24 st | readout had no unit ("-24.00" has no unit) | readout -24.00 / 0.00 / 24.00 → -24 st / +0 st / +24 st | pass, 0.0 ms |
| PULSE | KICK DECAY | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | KICK TONE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | KICK SNAP | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | KICK LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| PULSE | KICK PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | RIM TUNE | -24 st / +0 st / +24 st | readout had no unit ("-24.00" has no unit) | readout -24.00 / 0.00 / 24.00 → -24 st / +0 st / +24 st | pass, 0.0 ms |
| PULSE | RIM DECAY | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | RIM TONE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | RIM SNAP | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | RIM LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| PULSE | RIM PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | SNARE TUNE | -24 st / +0 st / +24 st | readout had no unit ("-24.00" has no unit) | readout -24.00 / 0.00 / 24.00 → -24 st / +0 st / +24 st | pass, 0.0 ms |
| PULSE | SNARE DECAY | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | SNARE TONE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | SNARE SNAP | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | SNARE LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| PULSE | SNARE PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | CLAP TUNE | -24 st / +0 st / +24 st | readout had no unit ("-24.00" has no unit) | readout -24.00 / 0.00 / 24.00 → -24 st / +0 st / +24 st | pass, 0.0 ms |
| PULSE | CLAP DECAY | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | CLAP TONE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | CLAP SNAP | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound; SNAP now adds the clap's crack evenly from 1 % (it added none below 40 %) |
| PULSE | CLAP LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| PULSE | CLAP PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | LOW TOM TUNE | -24 st / +0 st / +24 st | readout had no unit ("-24.00" has no unit) | readout -24.00 / 0.00 / 24.00 → -24 st / +0 st / +24 st | pass, 0.0 ms |
| PULSE | LOW TOM DECAY | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | LOW TOM TONE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | LOW TOM SNAP | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | LOW TOM LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| PULSE | LOW TOM PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | CLOSED HAT TUNE | -24 st / +0 st / +24 st | readout had no unit ("-24.00" has no unit) | readout -24.00 / 0.00 / 24.00 → -24 st / +0 st / +24 st | pass, 0.0 ms |
| PULSE | CLOSED HAT DECAY | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| PULSE | CLOSED HAT TONE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | CLOSED HAT SNAP | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | CLOSED HAT LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| PULSE | CLOSED HAT PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | OPEN HAT TUNE | -24 st / +0 st / +24 st | readout had no unit ("-24.00" has no unit) | readout -24.00 / 0.00 / 24.00 → -24 st / +0 st / +24 st | pass, 0.0 ms |
| PULSE | OPEN HAT DECAY | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: the next hit comes before the difference shows |
| PULSE | OPEN HAT TONE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | OPEN HAT SNAP | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | OPEN HAT LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| PULSE | OPEN HAT PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | HIGH TOM TUNE | -24 st / +0 st / +24 st | readout had no unit ("-24.00" has no unit) | readout -24.00 / 0.00 / 24.00 → -24 st / +0 st / +24 st | pass, 0.0 ms |
| PULSE | HIGH TOM DECAY | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | HIGH TOM TONE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | HIGH TOM SNAP | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | HIGH TOM LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| PULSE | HIGH TOM PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | CYMBAL TUNE | -24 st / +0 st / +24 st | readout had no unit ("-24.00" has no unit) | readout -24.00 / 0.00 / 24.00 → -24 st / +0 st / +24 st | pass, 0.0 ms |
| PULSE | CYMBAL DECAY | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: the next hit comes before the difference shows |
| PULSE | CYMBAL TONE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | CYMBAL SNAP | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | CYMBAL LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | CYMBAL PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | COWBELL TUNE | -24 st / +0 st / +24 st | readout had no unit ("-24.00" has no unit) | readout -24.00 / 0.00 / 24.00 → -24 st / +0 st / +24 st | pass, 0.0 ms |
| PULSE | COWBELL DECAY | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | COWBELL TONE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | COWBELL SNAP | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; SNAP now adds the stick click evenly from 1 % (it added none below 40 %) |
| PULSE | COWBELL LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| PULSE | COWBELL PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | PERC TUNE | -24 st / +0 st / +24 st | readout had no unit ("-24.00" has no unit) | readout -24.00 / 0.00 / 24.00 → -24 st / +0 st / +24 st | pass, 0.0 ms |
| PULSE | PERC DECAY | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | PERC TONE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | PERC SNAP | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| PULSE | PERC LEVEL | -40.0 dB / -17.0 dB / +6.0 dB | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: a level near silence (-40.0 dB) |
| PULSE | PERC PAN | L64 / C / R63 | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| SUBLINE | BEND RANGE | 0 st / 12 st / 24 st | readout had no unit ("0.00" has no unit) | readout 0.00 / 12.00 / 24.00 → 0 st / 12 st / 24 st | pass, 0.0 ms |
| SUBLINE | GLIDE | 0 ms / 1.00 s / 2.00 s  (with LEGATO ON) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| SUBLINE | VOLUME | -40.0 dB / -14.0 dB / +12.0 dB | nothing | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms |
| SUBLINE | TONE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.0 ms; note: the sub's sine has almost nothing above the tone filter at its dark end |
| SUBLINE | PICKUP | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 6.0 ms |
| SUBLINE | PLUCK POSITION | 5 % / 28 % / 50 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| SUBLINE | SUSTAIN | 10 % / 205 % / 400 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: past about 200 % the ring outlasts the 0.125 s test notes, which are released before the difference shows |
| SUBLINE | FINGER NOISE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| SUBLINE | AMP | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms |
| SUBLINE | VELOCITY | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| SUBLINE | RELEASE | 10 ms / 100 ms / 1.00 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.10 / 1.00 → 10 ms / 100 ms / 1.00 s | pass, 0.0 ms; note: a time past what the 0.25 s test render can hear |
| GRAND | BEND RANGE | 0 st / 12 st / 24 st | readout had no unit ("0.00" has no unit) | readout 0.00 / 12.00 / 24.00 → 0 st / 12 st / 24 st | pass, 0.0 ms |
| GRAND | GLIDE | 0 ms / 1.00 s / 2.00 s | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| GRAND | VOLUME | -40.0 dB / -14.0 dB / +12.0 dB | click: +25 dB above 8 kHz (-51 dBFS) | gain ramps per sample; host glide 1.5 ms | pass, 0.0 ms |
| GRAND | TONE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| GRAND | HAMMER | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| GRAND | DYNAMICS | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| GRAND | SUSTAIN | 25 % / 112 % / 200 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms; note: past about 160 % the strings ring longer than the 0.125 s test notes, which are damped before the difference shows |
| GRAND | STRING DETUNE | 0.0 ct / 3.0 ct / 6.0 ct | readout had no unit ("0.00" has no unit) | readout 0.00 / 3.00 / 6.00 → 0.0 ct / 3.0 ct / 6.0 ct | pass, 0.0 ms |
| GRAND | STRETCH | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| GRAND | MECHANICS | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| GRAND | LID | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| GRAND | WIDTH | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| GRAND | ROOM | 0 % / 50 % / 100 % | click: +22 dB above 8 kHz (-49 dBFS) | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms |
| GRAND | RELEASE | 30 ms / 173 ms / 1.00 s | readout had no unit ("0.03" has no unit) | readout 0.03 / 0.17 / 1.00 → 30 ms / 173 ms / 1.00 s | pass, settles with the sound |
| CHAMBER | BEND RANGE | 0 st / 12 st / 24 st | readout had no unit ("0.00" has no unit) | readout 0.00 / 12.00 / 24.00 → 0 st / 12 st / 24 st | pass, 0.0 ms |
| CHAMBER | GLIDE | 0 ms / 1.00 s / 2.00 s  (with LEGATO ON) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| CHAMBER | VOLUME | -40.0 dB / -14.0 dB / +12.0 dB | click: +13 dB above 8 kHz (-45 dBFS) | gain ramps per sample; host glide 1.5 ms | pass, 1.0 ms |
| CHAMBER | TUNING SPREAD | 0 ct / 15 ct / 30 ct | readout had no unit ("0.00" has no unit) | readout 0.00 / 15.00 / 30.00 → 0 ct / 15 ct / 30 ct | pass, settles with the sound |
| CHAMBER | VIBRATO | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| CHAMBER | VIBRATO RATE | 3.00 Hz / 5.50 Hz / 8.00 Hz | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, settles with the sound |
| CHAMBER | BOW NOISE | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| CHAMBER | BODY | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| CHAMBER | ATTACK | 5 ms / 100 ms / 2.00 s | readout had no unit ("0.01" has no unit) | readout 0.01 / 0.10 / 2.00 → 5 ms / 100 ms / 2.00 s | pass, settles with the sound |
| CHAMBER | RELEASE | 20 ms / 283 ms / 4.00 s | readout had no unit ("0.02" has no unit) | readout 0.02 / 0.28 / 4.00 → 20 ms / 283 ms / 4.00 s | pass, settles with the sound |
| CHAMBER | WIDTH | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| CHAMBER | ROOM | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 3.5 ms |
| HORNLINE | BEND RANGE | 0 st / 12 st / 24 st | readout had no unit ("0.00" has no unit) | readout 0.00 / 12.00 / 24.00 → 0 st / 12 st / 24 st | pass, 0.0 ms |
| HORNLINE | GLIDE | 0 ms / 1.00 s / 2.00 s  (with LEGATO ON) | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| HORNLINE | VOLUME | -40.0 dB / -14.0 dB / +12.0 dB | click: +13 dB above 8 kHz (-47 dBFS) | gain ramps per sample; host glide 1.5 ms | pass, 0.5 ms |
| HORNLINE | TUNING SPREAD | 0 ct / 15 ct / 30 ct  (with PLAYERS 2) | readout had no unit ("0.00" has no unit) | readout 0.00 / 15.00 / 30.00  (with PLAYERS 2) → 0 ct / 15 ct / 30 ct  (with PLAYERS 2) | pass, 0.0 ms |
| HORNLINE | BRIGHTNESS | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| HORNLINE | BREATH | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| HORNLINE | SCOOP | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| HORNLINE | GROWL | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 0.0 ms |
| HORNLINE | VIBRATO | 0 % / 50 % / 100 %  (with RELEASE 2.00 s) | nothing | readout 0 % / 50 % / 100 %  (with RELEASE 2.00) → 0 % / 50 % / 100 %  (with RELEASE 2.00 s) | pass, 0.0 ms |
| HORNLINE | ATTACK | 3 ms / 55 ms / 1.00 s | readout had no unit ("0.00" has no unit) | readout 0.00 / 0.05 / 1.00 → 3 ms / 55 ms / 1.00 s | pass, 0.0 ms |
| HORNLINE | RELEASE | 20 ms / 200 ms / 2.00 s | readout had no unit ("0.02" has no unit) | readout 0.02 / 0.20 / 2.00 → 20 ms / 200 ms / 2.00 s | pass, settles with the sound |
| HORNLINE | ROOM | 0 % / 50 % / 100 % | nothing | host glide 1.5 ms (was an unsmoothed jump at the next audio block) | pass, 2.5 ms |

## MS26 (53 knobs: 0 failing, 27 notes)

Rendered on the real voice bank in POLY with a four-note chord. On the code before this change
9 knobs were heard in 12 to 17 ms (the de-zipper had a 5 ms time constant; now 1.5 ms, with the
filters still gliding their coefficients sample by sample), 19 panel readouts were a 0 to 10 dial
number with no unit, LFO RATE read "0 Hz" at its bottom, and every MS26 readout in Quick Track and
automation was a bare number. Those now all use the panel's text (`MS26ValueText`). The time knobs
in Quick Track also turned linearly (10 % of the knob was already 1 s); they now follow the
panel's curve. Stored values are unchanged.

A knob shown "(in patch …)" is measured in the first factory patch where it changes the sound (a
MOD AMOUNT knob only in a patch with a cord in its jack). EXT IN, the FOLLOW section, GLIDE (the
test plays chords in POLY) and ENV 1 TRIG are heard only with outside audio or in a patch the
factory bank doesn't have; for those the readout and the click test still ran.

| Unit | Knob | Reads 0 / 50 / 100 % | What was wrong | What changed | Result |
|---|---|---|---|---|---|
| MS26 | TUNE | -12.00 st / +0.00 st / +12.00 st | Quick Track / automation readout had no unit | unit st (was ST); every readout uses the panel's text | pass, 0.0 ms |
| MS26 | PW | 5 % / 50 % / 95 % | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms |
| MS26 | PWM AMOUNT | 0 % / 50 % / 100 % | panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text | pass, 0.0 ms |
| MS26 | TUNE | -12.00 st / +0.00 st / +12.00 st | Quick Track / automation readout had no unit | unit st (was ST); every readout uses the panel's text | pass, 0.0 ms |
| MS26 | PW | 5 % / 50 % / 95 % | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms |
| MS26 | PWM AMOUNT | 0 % / 50 % / 100 % | panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text | pass, 0.0 ms |
| MS26 | OSC A | 0 % / 50 % / 100 % | heard after 13.5 ms to 90 %; panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text; de-zipper 1.5 ms, heard in 3.0 ms (was 13.5) | pass, 3.0 ms |
| MS26 | OSC B | 0 % / 50 % / 100 % | heard after 13.5 ms to 90 %; panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text; de-zipper 1.5 ms, heard in 3.0 ms (was 13.5) | pass, 3.0 ms |
| MS26 | NOISE | 0 % / 50 % / 100 % | heard after 12.5 ms to 90 %; panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text; de-zipper 1.5 ms, heard in 3.5 ms (was 12.5) | pass, 3.5 ms |
| MS26 | EXT IN | 0 % / 50 % / 100 % | panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text | pass, 0.0 ms |
| MS26 | CUTOFF | 50.0 Hz / 866 Hz / 15.00 kHz | heard after 17.0 ms to 90 %; Quick Track / automation readout had no unit | every readout uses the panel's text; de-zipper 1.5 ms, heard in 1.0 ms (was 17.0) | pass, 1.0 ms |
| MS26 | RESONANCE | 0 % / 50 % / 100 % | heard after 13.5 ms to 90 %; panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text; de-zipper 1.5 ms, heard in 3.0 ms (was 13.5) | pass, 3.0 ms |
| MS26 | CUTOFF | 50.0 Hz / 866 Hz / 15.00 kHz | heard after 14.0 ms to 90 %; Quick Track / automation readout had no unit | every readout uses the panel's text; de-zipper 1.5 ms, heard in 3.5 ms (was 14.0) | pass, 3.5 ms |
| MS26 | RESONANCE | 0 % / 50 % / 100 % | heard after 12.5 ms to 90 %; panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text; de-zipper 1.5 ms, heard in 3.5 ms (was 12.5) | pass, 3.5 ms |
| MS26 | KEY TRACK | 0 % / 50 % / 100 % | panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text | pass, 0.0 ms |
| MS26 | ENV AMT | 0 % / 50 % / 100 % | panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text | pass, 0.0 ms; note: the envelope pushes the cutoff past the top of its range there, where it stops |
| MS26 | MOD AMT | 0 % / 50 % / 100 % | panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text | pass, 0.0 ms |
| MS26 | DRIVE | 0 % / 50 % / 100 % | heard after 12.0 ms to 90 %; panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text; de-zipper 1.5 ms, heard in 0.5 ms (was 12.0) | pass, 0.5 ms |
| MS26 | LFO RATE | 0.10 Hz / 1.41 Hz / 20.0 Hz  (in patch Pulse Weight) | read "0 Hz" at the bottom (0.10 Hz); Quick Track / automation readout had no unit | Hz with two decimals under 10 Hz; every readout uses the panel's text | pass, 0.0 ms; note: a rate whose cycle (6 s) is far longer than the 0.25 s test render; a rate whose cycle (9 s) is far longer than the 0.25 s test render |
| MS26 | FADE | 0 ms / 1.25 s / 10.00 s  (in patch Pulse Weight) | Quick Track / automation knob was linear in time (10 % of it = 1 s); Quick Track / automation readout had no unit | Quick Track knob follows the panel's curve; every readout uses the panel's text | pass, 0.0 ms; note: a time past what the 0.25 s test render can hear; the readout stays 0 ms across it |
| MS26 | GLIDE | 0 ms / 1.25 s / 10.00 s | Quick Track / automation knob was linear in time (10 % of it = 1 s); Quick Track / automation readout had no unit | Quick Track knob follows the panel's curve; every readout uses the panel's text | pass, 0.0 ms |
| MS26 | DRONE | 0 % / 50 % / 100 % | heard after 14.0 ms to 90 %; panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text; de-zipper 1.5 ms, heard in 3.5 ms (was 14.0) | pass, 3.5 ms |
| MS26 | ATTACK | 1 ms / 1.25 s / 10.00 s | Quick Track / automation knob was linear in time (10 % of it = 1 s); Quick Track / automation readout had no unit | Quick Track knob follows the panel's curve; every readout uses the panel's text | pass, 0.0 ms; note: the readout stays 1 ms across it |
| MS26 | DECAY | 1 ms / 1.25 s / 10.00 s  (in patch Copper Sub) | Quick Track / automation knob was linear in time (10 % of it = 1 s); Quick Track / automation readout had no unit | Quick Track knob follows the panel's curve; every readout uses the panel's text | pass, 0.0 ms; note: a time past what the 0.25 s test render can hear; the readout stays 1 ms across it |
| MS26 | SUSTAIN | 0 % / 50 % / 100 %  (in DECAY 10 ms) | panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text; de-zipper 1.5 ms (was 5 ms) | pass, 0.0 ms |
| MS26 | SUS TIME | 50 ms / 3.79 s / HOLD | Quick Track / automation knob was linear in time (10 % of it = 1 s); Quick Track / automation readout had no unit | Quick Track knob follows the panel's curve; every readout uses the panel's text | pass, 0.0 ms; note: a time past what the 0.25 s test render can hear |
| MS26 | RELEASE | 1 ms / 1.25 s / 10.00 s | Quick Track / automation knob was linear in time (10 % of it = 1 s); Quick Track / automation readout had no unit | Quick Track knob follows the panel's curve; every readout uses the panel's text | pass, settles with the sound; note: a time past what the 0.25 s test render can hear; the readout stays 1 ms across it |
| MS26 | ATTACK | 1 ms / 1.25 s / 10.00 s  (in patch Copper Sub) | Quick Track / automation knob was linear in time (10 % of it = 1 s); Quick Track / automation readout had no unit | Quick Track knob follows the panel's curve; every readout uses the panel's text | pass, 0.0 ms; note: a time past what the 0.25 s test render can hear; the readout stays 1 ms across it |
| MS26 | DECAY | 1 ms / 1.25 s / 10.00 s  (in patch Copper Sub) | Quick Track / automation knob was linear in time (10 % of it = 1 s); Quick Track / automation readout had no unit | Quick Track knob follows the panel's curve; every readout uses the panel's text | pass, 0.0 ms; note: a time past what the 0.25 s test render can hear; the readout stays 1 ms across it |
| MS26 | SUSTAIN | 0 % / 50 % / 100 %  (in patch Copper Sub) | panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text; de-zipper 1.5 ms (was 5 ms) | pass, 0.0 ms |
| MS26 | SUS TIME | 50 ms / 3.79 s / HOLD  (in patch Random Stepper) | Quick Track / automation knob was linear in time (10 % of it = 1 s); Quick Track / automation readout had no unit | Quick Track knob follows the panel's curve; every readout uses the panel's text | pass, 0.0 ms; note: a time past what the 0.25 s test render can hear; the readout stays 50 ms across it |
| MS26 | RELEASE | 1 ms / 1.25 s / 10.00 s  (in patch Copper Sub) | Quick Track / automation knob was linear in time (10 % of it = 1 s); Quick Track / automation readout had no unit | Quick Track knob follows the panel's curve; every readout uses the panel's text | pass, 0.0 ms; note: a time past what the 0.25 s test render can hear; the readout stays 1 ms across it |
| MS26 | INPUT GAIN | ×0.0 / ×5.0 / ×10.0 | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms |
| MS26 | SENSITIVITY | 0 % / 50 % / 100 % | panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text | pass, 0.0 ms |
| MS26 | FOLLOW | 1 ms / 32 ms / 250 ms | Quick Track / automation knob was linear in time (10 % of it = 1 s); Quick Track / automation readout had no unit | Quick Track knob follows the panel's curve; every readout uses the panel's text | pass, 0.0 ms |
| MS26 | RELEASE | 5 ms / 317 ms / 2.50 s | Quick Track / automation knob was linear in time (10 % of it = 1 s); Quick Track / automation readout had no unit | Quick Track knob follows the panel's curve; every readout uses the panel's text | pass, 0.0 ms |
| MS26 | THRESHOLD | 0 % / 50 % / 100 % | panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text | pass, 0.0 ms |
| MS26 | ENV OUT | 0 % / 50 % / 100 % | panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text | pass, 0.0 ms |
| MS26 | PITCHENV | 0 % / 50 % / 100 % | panel read a 0–10 dial number (5.0) with no unit; Quick Track / automation readout had no unit | reads the share of its effect in %; every readout uses the panel's text | pass, 0.0 ms |
| MS26 | FOLLOWHIGHCUT | 200 Hz / 1.79 kHz / 16.00 kHz | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms |
| MS26 | A PITCH | -100 % / +0 % / +100 %  (in patch Valve Bass) | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms |
| MS26 | B PITCH | -100 % / +0 % / +100 %  (in patch Deep Relay) | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms |
| MS26 | PWM A | -100 % / +0 % / +100 %  (in patch Pulse Weight) | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms |
| MS26 | PWM B | -100 % / +0 % / +100 %  (in patch Iron Floor) | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms |
| MS26 | HP CUTOFF | -100 % / +0 % / +100 %  (in patch Iron Floor) | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms |
| MS26 | LP CUTOFF | -100 % / +0 % / +100 %  (in patch Copper Sub) | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms |
| MS26 | HP RES | -100 % / +0 % / +100 %  (in patch Tube Pressure) | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms; note: in the patch it sits at the bottom |
| MS26 | LP RES | -100 % / +0 % / +100 %  (in patch Brown Wire) | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms; note: the cord pushes the resonance to its top there, where it stops |
| MS26 | FILTER DRIVE | -100 % / +0 % / +100 %  (in patch Copper Sub) | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms; note: in the patch it sits at the bottom |
| MS26 | AMP | -100 % / +0 % / +100 %  (in patch Rubber Floor) | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms; note: the cord pushes the amp to full there, where it stops |
| MS26 | PAN | -100 % / +0 % / +100 %  (in patch Arc Pointer) | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms |
| MS26 | ENV 1 TRIG | -100 % / +0 % / +100 % | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms |
| MS26 | ENV 2 TRIG | -100 % / +0 % / +100 %  (in patch Mono Torch) | Quick Track / automation readout had no unit | every readout uses the panel's text | pass, 0.0 ms; note: a negative depth never crosses the trigger level |

## Red Clip and Console E (32 knobs: 0 failing)

Rendered on the real DSP (Red Clip through its shared parameter memory, as the face writes it;
Console E through its strip, as the mixer runs it) with the test program in. On the code before
this change 26 of the 32 knobs failed: Red Clip knobs were heard after 35 to
50 ms, Console E knobs after 12 to 45 ms, and turning a Console E EQ gain fast clicked (up to
+33 dB above 8 kHz) because its filters recomputed their coefficients under the old history.
Both now glide in 1.5 ms (Red Clip's BYPASS and UNITY fades keep their 15 ms), Console E's
filters are Direct Form I and a band left at 0 dB keeps its history in step so turning it back in
is clean. In Quick Track and automation every readout was a bare number (Red Clip's under code
names such as INPUTDB); they now read the panel's own text and names. Console E's high- and
low-pass knobs in Quick Track spent most of their travel below 1 Hz; they now read OUT for the
first 4 % and follow the panel's curve after. Console E's switches show as switches there, not
knobs. Stored values are unchanged.

A knob shown "(with …)" is measured with that one other setting changed, because at the defaults
it has nothing to act on (a compressor needs a ratio, a gate its range).

| Unit | Knob | Reads 0 / 50 / 100 % | What was wrong | What changed | Result |
|---|---|---|---|---|---|
| RED CLIP | INPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 35.5 ms to 90 %; Quick Track showed a bare number under the code name (e.g. INPUTDB) | glide 1.5 ms, heard in 2.0 ms (was 35.5); Quick Track and automation read the panel's text and names | pass, 2.0 ms |
| RED CLIP | DRIVE | +0.0 dB / +6.0 dB / +12.0 dB | heard after 35.5 ms to 90 %; Quick Track showed a bare number under the code name (e.g. INPUTDB) | glide 1.5 ms, heard in 2.0 ms (was 35.5); Quick Track and automation read the panel's text and names | pass, 2.0 ms |
| RED CLIP | CEILING | -36.0 dB / -18.0 dB / 0.0 dB | heard after 50.5 ms to 90 %; Quick Track showed a bare number under the code name (e.g. INPUTDB) | glide 1.5 ms, heard in 4.0 ms (was 50.5); Quick Track and automation read the panel's text and names | pass, 4.0 ms; note: little to act on in the test program there |
| RED CLIP | MIX | 0% / 50% / 100%  (with BOX TONE MODERN) | heard after 36.5 ms to 90 %; Quick Track showed a bare number under the code name (e.g. INPUTDB) | glide 1.5 ms, heard in 3.5 ms (was 36.5); Quick Track and automation read the panel's text and names | pass, 3.5 ms |
| RED CLIP | OUTPUT | -12.0 dB / +0.0 dB / +12.0 dB | heard after 36.0 ms to 90 %; Quick Track showed a bare number under the code name (e.g. INPUTDB) | glide 1.5 ms, heard in 2.5 ms (was 36.0); Quick Track and automation read the panel's text and names | pass, 2.5 ms |
| RED CLIP | GOLD | 0% / 50% / 100% | heard after 35.5 ms to 90 %; Quick Track showed a bare number under the code name (e.g. INPUTDB) | glide 1.5 ms, heard in 2.0 ms (was 35.5); Quick Track and automation read the panel's text and names | pass, 2.0 ms |
| RED CLIP | ALCHEMY | 0% / 50% / 100% | heard after 35.5 ms to 90 %; Quick Track showed a bare number under the code name (e.g. INPUTDB) | glide 1.5 ms, heard in 2.0 ms (was 35.5); Quick Track and automation read the panel's text and names | pass, 2.0 ms |
| RED CLIP | DRY | 0% / 50% / 100%  (with MIXER UNLINK ON) | heard after 36.0 ms to 90 %; Quick Track showed a bare number under the code name (e.g. INPUTDB) | glide 1.5 ms, heard in 2.5 ms (was 36.0); Quick Track and automation read the panel's text and names | pass, 2.5 ms |
| RED CLIP | WET | 0% / 50% / 100%  (with MIXER UNLINK ON) | heard after 36.0 ms to 90 %; Quick Track showed a bare number under the code name (e.g. INPUTDB) | glide 1.5 ms, heard in 2.5 ms (was 36.0); Quick Track and automation read the panel's text and names | pass, 2.5 ms |
| RED CLIP | BROIL | 0% / 50% / 100% | heard after 41.0 ms to 90 %; Quick Track showed a bare number under the code name (e.g. INPUTDB) | glide 1.5 ms, heard in 2.5 ms (was 41.0); Quick Track and automation read the panel's text and names | pass, 2.5 ms; BROIL now sets its lift in dB evenly (10 % = 10 % of the full +8.1 dB on quiet material; it bent with the square, so 10 % gave about 2 %) |
| CONSOLE E | LINE TRIM | -20.0 dB / +0.0 dB / +20.0 dB | heard after 23.0 ms to 90 %; Quick Track showed a bare number | glide 1.5 ms, heard in 0.0 ms (was 23.0); one readout everywhere (the panel's), with its unit | pass, 0.0 ms |
| CONSOLE E | MIC GAIN | 0.0 dB / 25.0 dB / 50.0 dB | heard after 23.0 ms to 90 %; Quick Track showed a bare number | glide 1.5 ms, heard in 0.0 ms (was 23.0); one readout everywhere (the panel's), with its unit | pass, 0.0 ms |
| CONSOLE E | HIGH-PASS | OUT / 70 Hz / 350 Hz | heard after 19.5 ms to 90 %; Quick Track showed a bare number; Quick Track knob spent most of its travel below 1 Hz (a log scale from 0) | glide 1.5 ms, heard in 2.5 ms (was 19.5); one readout everywhere (the panel's), with its unit; Quick Track knob: OUT for the first 4 %, then the panel's curve; filters are Direct Form I, so a fast turn never clicks | pass, 2.5 ms; note: the readout stays OUT across it |
| CONSOLE E | LOW-PASS | OUT / 7.79 kHz / 22.00 kHz  (with BLACK 242 EQ ON) | heard after 29.5 ms to 90 %; Quick Track showed a bare number; Quick Track knob spent most of its travel below 1 Hz (a log scale from 0) | glide 1.5 ms, heard in 3.5 ms (was 29.5); one readout everywhere (the panel's), with its unit; Quick Track knob: OUT for the first 4 %, then the panel's curve; filters are Direct Form I, so a fast turn never clicks | pass, 3.5 ms; note: the readout stays OUT across it |
| CONSOLE E | COMPRESSOR THRESHOLD | -20.0 dB / -5.0 dB / +10.0 dB  (with COMPRESSOR RATIO ∞:1) | Quick Track showed a bare number | one readout everywhere (the panel's), with its unit | pass, settles with the sound; note: little to act on in the test program there |
| CONSOLE E | COMPRESSOR RATIO | 1.0:1 / 4.5:1 / ∞:1 | Quick Track showed a bare number | one readout everywhere (the panel's), with its unit | pass, settles with the sound |
| CONSOLE E | COMPRESSOR RELEASE | 100 ms / 632 ms / 4.00 s  (with COMPRESSOR RATIO ∞:1) | Quick Track showed a bare number | one readout everywhere (the panel's), with its unit; reads ms under 1 s | pass, settles with the sound |
| CONSOLE E | GATE THRESHOLD | -30.0 dB / -10.0 dB / +10.0 dB  (with GATE RANGE 40.0 dB) | Quick Track showed a bare number | one readout everywhere (the panel's), with its unit | pass, 0.0 ms; note: little to act on in the test program there |
| CONSOLE E | GATE RANGE | 0.0 dB / 20.0 dB / 40.0 dB  (with GATE THRESHOLD +10.0 dB) | Quick Track showed a bare number | one readout everywhere (the panel's), with its unit | pass, 0.0 ms; note: little to act on in the test program there |
| CONSOLE E | GATE RELEASE | 100 ms / 632 ms / 4.00 s | Quick Track showed a bare number | one readout everywhere (the panel's), with its unit; reads ms under 1 s | pass, 0.0 ms |
| CONSOLE E | HF GAIN | -18.0 dB / +0.0 dB / +18.0 dB | heard after 31.0 ms to 90 %; click: +33 dB above 8 kHz (-52 dBFS); Quick Track showed a bare number | glide 1.5 ms, heard in 4.5 ms (was 31.0); one readout everywhere (the panel's), with its unit; filters are Direct Form I, so a fast turn never clicks | pass, 4.5 ms; BROWN now reaches ±18 dB too, so the outer 3 dB act in both types |
| CONSOLE E | HF FREQUENCY | 1.50 kHz / 4.90 kHz / 16.00 kHz  (with EQ SOLO ON) | heard after 45.0 ms to 90 %; Quick Track showed a bare number | glide 1.5 ms, heard in 4.0 ms (was 45.0); one readout everywhere (the panel's), with its unit; filters are Direct Form I, so a fast turn never clicks | pass, 4.0 ms |
| CONSOLE E | HMF GAIN | -18.0 dB / +0.0 dB / +18.0 dB | heard after 28.0 ms to 90 %; Quick Track showed a bare number | glide 1.5 ms, heard in 2.5 ms (was 28.0); one readout everywhere (the panel's), with its unit; filters are Direct Form I, so a fast turn never clicks | pass, 2.5 ms; BROWN now reaches ±18 dB too, so the outer 3 dB act in both types |
| CONSOLE E | HMF FREQUENCY | 600 Hz / 2.05 kHz / 7.00 kHz  (with HMF GAIN +18.0 dB) | heard after 41.5 ms to 90 %; Quick Track showed a bare number | glide 1.5 ms, heard in 5.5 ms (was 41.5); one readout everywhere (the panel's), with its unit; filters are Direct Form I, so a fast turn never clicks | pass, 5.5 ms |
| CONSOLE E | HMF Q | Q 0.10 / Q 0.59 / Q 3.50  (with HMF GAIN +18.0 dB) | heard after 37.5 ms to 90 %; Quick Track showed a bare number | glide 1.5 ms, heard in 5.0 ms (was 37.5); one readout everywhere (the panel's), with its unit; reads Q 0.59 (was 0.6 Q) | pass, 5.0 ms |
| CONSOLE E | LMF GAIN | -18.0 dB / +0.0 dB / +18.0 dB | heard after 26.5 ms to 90 %; Quick Track showed a bare number | glide 1.5 ms, heard in 2.0 ms (was 26.5); one readout everywhere (the panel's), with its unit; filters are Direct Form I, so a fast turn never clicks | pass, 2.0 ms; BROWN now reaches ±18 dB too, so the outer 3 dB act in both types |
| CONSOLE E | LMF FREQUENCY | 200 Hz / 707 Hz / 2.50 kHz  (with LMF GAIN +18.0 dB) | heard after 41.5 ms to 90 %; Quick Track showed a bare number | glide 1.5 ms, heard in 3.0 ms (was 41.5); one readout everywhere (the panel's), with its unit; filters are Direct Form I, so a fast turn never clicks | pass, 3.0 ms |
| CONSOLE E | LMF Q | Q 0.10 / Q 0.59 / Q 3.50  (with LMF GAIN +18.0 dB) | heard after 39.0 ms to 90 %; Quick Track showed a bare number | glide 1.5 ms, heard in 4.5 ms (was 39.0); one readout everywhere (the panel's), with its unit; reads Q 0.59 (was 0.6 Q) | pass, 4.5 ms |
| CONSOLE E | LF GAIN | -18.0 dB / +0.0 dB / +18.0 dB | heard after 32.5 ms to 90 %; Quick Track showed a bare number | glide 1.5 ms, heard in 5.0 ms (was 32.5); one readout everywhere (the panel's), with its unit; filters are Direct Form I, so a fast turn never clicks | pass, 5.0 ms; BROWN now reaches ±18 dB too, so the outer 3 dB act in both types |
| CONSOLE E | LF FREQUENCY | 30 Hz / 116 Hz / 450 Hz  (with LF GAIN +18.0 dB) | heard after 12.5 ms to 90 %; Quick Track showed a bare number | glide 1.5 ms, heard in 3.0 ms (was 12.5); one readout everywhere (the panel's), with its unit; filters are Direct Form I, so a fast turn never clicks | pass, 3.0 ms |
| CONSOLE E | OUTPUT FADER | -48.0 dB / -18.0 dB / +12.0 dB | heard after 36.0 ms to 90 %; Quick Track showed a bare number | glide 1.5 ms, heard in 6.0 ms (was 36.0); one readout everywhere (the panel's), with its unit | pass, 6.0 ms |
| CONSOLE E | STEREO WIDTH | -100 % REV / MONO / +100 % | heard after 24.0 ms to 90 %; Quick Track showed a bare number; panel read 100% for both full and reversed | glide 1.5 ms, heard in 3.0 ms (was 24.0); one readout everywhere (the panel's), with its unit; reads a signed %, REV when reversed | pass, 3.0 ms |

## Quick Sampler (33 knobs: 0 failing, 8 notes)

Rendered on the real engine playing a looped sample (a saw's harmonics at scattered phases, so
every millisecond has something above 8 kHz; the click test plays the same loop as a pure sine),
a four-note chord held across the knob's jump; a turn is published to the engine as the face does
it. On the code before this change 32 of the 33 knobs failed: in Quick Track and automation every
readout was a bare number (the face had its own formatting), VOLUME, PAN and the velocity-to-volume
modulation clicked (+24 to +28 dB above 8 kHz), and every knob jumped to its new value at the
next audio block. Now the face, Quick Track and automation read one map (`QSAuto.specs`, with
readouts in `ParameterDisplay`); the level, pan, filter, sustain, velocity and modulation amounts
glide in 1.5 ms (level and pan ramp sample by sample); pitch and time knobs still take effect at
once. AMP ATTACK and FILTER ATTACK turned in a straight line in Quick Track (10 % was already
1 s); they now follow the face's curve. Stored values are unchanged.

LOOP X-FADE is "n/a" here because the test loop is seamless, so crossfading it changes nothing.

| Unit | Knob | Reads 0 / 50 / 100 % | What was wrong | What changed | Result |
|---|---|---|---|---|---|
| QUICK SAMPLER | SAMPLE START | 0.0 % / 50.0 % / 100.0 % | Quick Track and automation showed a bare number (0.00) | Quick Track and automation read the face's text | pass, 0.0 ms |
| QUICK SAMPLER | SAMPLE END | 0.0 % / 50.0 % / 100.0 % | Quick Track and automation showed a bare number (0.00) | Quick Track and automation read the face's text | pass, 0.0 ms; note: it acts only where a note plays up to it, and the 0.2 s test notes reach about half the sample |
| QUICK SAMPLER | ROOT TUNE | -50 ct / +0 ct / +50 ct | Quick Track and automation showed a bare number (-50.00) | Quick Track and automation read the face's text; reads ct (was c) | pass, 0.0 ms |
| QUICK SAMPLER | LOOP X-FADE | 0 % / 50 % / 100 % | Quick Track and automation showed a bare number (0.00); stopped early when the loop started near the sample's start | Quick Track and automation read the face's text; spans the longest crossfade the loop allows | pass, 0.0 ms (R QS X-FADE in tools/qsplayhead) |
| QUICK SAMPLER | COARSE | -24 st / +0 st / +24 st | Quick Track and automation showed a bare number (-24.00) | Quick Track and automation read the face's text | pass, 0.0 ms |
| QUICK SAMPLER | FINE | -50 ct / +0 ct / +50 ct | Quick Track and automation showed a bare number (-50.00) | Quick Track and automation read the face's text; reads ct (was c) | pass, 0.0 ms |
| QUICK SAMPLER | GLIDE | 0 ms / 2.50 s / 5.00 s | Quick Track and automation showed a bare number (0.00) | Quick Track and automation read the face's text | pass, 0.0 ms |
| QUICK SAMPLER | PITCH ENV DEPTH | -48 st / +0 st / +48 st | Quick Track and automation showed a bare number (-48.00) | Quick Track and automation read the face's text | pass, 0.0 ms |
| QUICK SAMPLER | PITCH ENV TIME | 1.00 ms / 70.7 ms / 5.00 s  (with PITCH ENV DEPTH +48 st) | Quick Track and automation showed a bare number (0.00) | Quick Track and automation read the face's text | pass, 0.0 ms |
| QUICK SAMPLER | CUTOFF | 20.0 Hz / 632 Hz / 20.0 kHz  (with FILTER ON) | none the test hears (it jumped at the next audio block) | glide 1.5 ms | pass, 3.0 ms |
| QUICK SAMPLER | RESONANCE | 0 % / 50 % / 100 %  (with FILTER ON) | Quick Track and automation showed a bare number (0.00) | Quick Track and automation read the face's text; glide 1.5 ms (it jumped at the next audio block), level and pan ramp per sample | pass, 4.5 ms |
| QUICK SAMPLER | DRIVE | 0 % / 50 % / 100 %  (with FILTER ON) | Quick Track and automation showed a bare number (0.00) | Quick Track and automation read the face's text; glide 1.5 ms (it jumped at the next audio block), level and pan ramp per sample | pass, 3.5 ms |
| QUICK SAMPLER | FILTER KEY TRACK | 0 % / 50 % / 100 %  (with FILTER ON) | Quick Track and automation showed a bare number (0.00) | Quick Track and automation read the face's text; glide 1.5 ms (it jumped at the next audio block), level and pan ramp per sample | pass, 2.5 ms |
| QUICK SAMPLER | FILTER ENV DEPTH | -100 % / 0 % / +100 %  (with FILTER ON) | Quick Track and automation showed a bare number (-1.00) | Quick Track and automation read the face's text; glide 1.5 ms (it jumped at the next audio block), level and pan ramp per sample | pass, 4.0 ms |
| QUICK SAMPLER | FILTER ATTACK | 100 µs / 31.6 ms / 10.0 s  (with FILTER ON, FILTER ENV DEPTH +100 %) | Quick Track and automation showed a bare number (0.0); Quick Track knob turned in a straight line (10 % was already 1 s) | Quick Track and automation read the face's text; Quick Track turns it on the face's curve | pass, 0.0 ms; note: shorter than a cycle of most notes |
| QUICK SAMPLER | FILTER DECAY | 1.00 ms / 100.0 ms / 10.0 s  (with FILTER ON, FILTER ENV DEPTH +100 %) | Quick Track and automation showed a bare number (0.00) | Quick Track and automation read the face's text | pass, 0.0 ms; note: shorter than a cycle of most notes |
| QUICK SAMPLER | FILTER SUSTAIN | 0 % / 50 % / 100 %  (with FILTER ON, FILTER ENV DEPTH +100 %) | Quick Track and automation showed a bare number (0.00) | Quick Track and automation read the face's text; glide 1.5 ms (it jumped at the next audio block), level and pan ramp per sample | pass, 0.0 ms; note: the filter is fully open there |
| QUICK SAMPLER | FILTER RELEASE | 1.00 ms / 100.0 ms / 10.0 s  (with FILTER ON, FILTER ENV DEPTH +100 %) | Quick Track and automation showed a bare number (0.00) | Quick Track and automation read the face's text | pass, 0.0 ms; note: a time past what the 0.25 s test render can hear |
| QUICK SAMPLER | VOLUME | -60.0 dB / -24.0 dB / +12.0 dB | click: +28 dB above 8 kHz (-46 dBFS); the face read -inf dB at the bottom, where the sound is -60 dB | glide 1.5 ms (it jumped at the next audio block), level and pan ramp per sample; reads -60.0 dB there | pass, 4.0 ms |
| QUICK SAMPLER | PAN | L64 / C / R63 | click: +25 dB above 8 kHz (-44 dBFS) | glide 1.5 ms (it jumped at the next audio block), level and pan ramp per sample | pass, 4.0 ms |
| QUICK SAMPLER | VELOCITY | 0 % / 50 % / 100 % | Quick Track and automation showed a bare number (0.00); soft notes followed the square of the velocity | Quick Track and automation read the face's text; glide 1.5 ms (it jumped at the next audio block), level and pan ramp per sample; level straight in velocity | pass, 4.0 ms (R QS VELOCITY in tools/qsplayhead) |
| QUICK SAMPLER | AMP ATTACK | 100 µs / 31.6 ms / 10.0 s | Quick Track and automation showed a bare number (0.0); Quick Track knob turned in a straight line (10 % was already 1 s) | Quick Track and automation read the face's text; Quick Track turns it on the face's curve | pass, 0.0 ms; note: shorter than a cycle of most notes |
| QUICK SAMPLER | AMP DECAY | 1.00 ms / 100.0 ms / 10.0 s  (with AMP SUSTAIN 0 %) | Quick Track and automation showed a bare number (0.00) | Quick Track and automation read the face's text | pass, 0.0 ms |
| QUICK SAMPLER | AMP SUSTAIN | 0 % / 50 % / 100 % | Quick Track and automation showed a bare number (0.00) | Quick Track and automation read the face's text; glide 1.5 ms (it jumped at the next audio block), level and pan ramp per sample | pass, 0.0 ms |
| QUICK SAMPLER | AMP RELEASE | 1.00 ms / 100.0 ms / 10.0 s | Quick Track and automation showed a bare number (0.00) | Quick Track and automation read the face's text | pass, settles with the sound |
| QUICK SAMPLER | LFO 1 RATE | 0.05 Hz / 1.41 Hz / 40.0 Hz  (with LFO 1 AMOUNT +100 %) | Quick Track and automation showed a bare number (0.05) | Quick Track and automation read the face's text | pass, 0.0 ms |
| QUICK SAMPLER | LFO 1 AMOUNT | -100 % / 0 % / +100 % | Quick Track and automation showed a bare number (-1.00) | Quick Track and automation read the face's text; glide 1.5 ms (it jumped at the next audio block), level and pan ramp per sample | pass, 6.5 ms |
| QUICK SAMPLER | LFO 2 RATE | 0.05 Hz / 1.41 Hz / 40.0 Hz  (with FILTER ON, LFO 2 AMOUNT +100 %) | Quick Track and automation showed a bare number (0.05) | Quick Track and automation read the face's text | pass, 0.0 ms |
| QUICK SAMPLER | LFO 2 AMOUNT | -100 % / 0 % / +100 %  (with FILTER ON) | Quick Track and automation showed a bare number (-1.00) | Quick Track and automation read the face's text; glide 1.5 ms (it jumped at the next audio block), level and pan ramp per sample | pass, 4.0 ms |
| QUICK SAMPLER | MOD 1 AMOUNT | -100 % / 0 % / +100 % | Quick Track and automation showed a bare number (-1.00); click: +24 dB above 8 kHz (-44 dBFS) | Quick Track and automation read the face's text; glide 1.5 ms (it jumped at the next audio block), level and pan ramp per sample | pass, 3.5 ms |
| QUICK SAMPLER | MOD 2 AMOUNT | -100 % / 0 % / +100 % | Quick Track and automation showed a bare number (-1.00) | Quick Track and automation read the face's text; glide 1.5 ms (it jumped at the next audio block), level and pan ramp per sample | pass, 4.0 ms |
| QUICK SAMPLER | MOD 3 AMOUNT | -100 % / 0 % / +100 % | Quick Track and automation showed a bare number (-1.00) | Quick Track and automation read the face's text; glide 1.5 ms (it jumped at the next audio block), level and pan ramp per sample | pass, 0.0 ms |
| QUICK SAMPLER | MOD 4 AMOUNT | -100 % / 0 % / +100 % | Quick Track and automation showed a bare number (-1.00) | Quick Track and automation read the face's text; glide 1.5 ms (it jumped at the next audio block), level and pan ramp per sample | pass, 3.5 ms |

## DANGER CHOP (14 knobs: 0 failing, 8 notes)

Rendered through the plug-in host on a made-up four-second song (four stems of steady tones and a
mix), every pad holding a 0.3 s chop, played by the chord's keys. DANGER CHOP was not in the stock
plug-in pass; its knobs already glided through the plug-in host from that pass. Pads 2 to 32 run
pad 1's code, so pad 1 stands for them. The one fault: the pads' START and END showed a bare
number (0.25) in Quick Track; they now read their place in the song (25.0 %). BEND RANGE and
ORIGINAL BPM read "n/a" because the test plays no pitch bend and SYNC is off.

| Unit | Knob | Reads 0 / 50 / 100 % | What was wrong | What changed | Result |
|---|---|---|---|---|---|
| DANGER CHOP | VOLUME | -40.0 dB / -14.0 dB / +12.0 dB | none | none needed (it glides through the plug-in host since the stock plug-in pass) | pass, 3.5 ms |
| DANGER CHOP | VELOCITY | 0 % / 50 % / 100 % | none | none needed (it glides through the plug-in host since the stock plug-in pass) | pass, 0.0 ms |
| DANGER CHOP | BEND RANGE | 0 st / 12 st / 24 st | none | none needed (it glides through the plug-in host since the stock plug-in pass) | pass, 0.0 ms |
| DANGER CHOP | VOCALS LEVEL | 0 % / 50 % / 100 % | none | none needed (it glides through the plug-in host since the stock plug-in pass) | pass, 2.0 ms |
| DANGER CHOP | MELODY LEVEL | 0 % / 50 % / 100 % | none | none needed (it glides through the plug-in host since the stock plug-in pass) | pass, 1.5 ms |
| DANGER CHOP | BASS LEVEL | 0 % / 50 % / 100 % | none | none needed (it glides through the plug-in host since the stock plug-in pass) | pass, 0.5 ms |
| DANGER CHOP | DRUMS LEVEL | 0 % / 50 % / 100 % | none | none needed (it glides through the plug-in host since the stock plug-in pass) | pass, 2.0 ms |
| DANGER CHOP | ORIGINAL BPM | AUTO / 150.00 BPM / 300.00 BPM | none | none needed (it glides through the plug-in host since the stock plug-in pass) | pass, 0.0 ms |
| DANGER CHOP | PAD 1 START | 0.0 % / 50.0 % / 100.0 % | Quick Track showed a bare number (0.00) | reads its place in the song in % | pass, 0.0 ms; note: past the pad's END (12.5 % in the test) the pad holds no chop; the face keeps START before END |
| DANGER CHOP | PAD 1 END | 0.0 % / 50.0 % / 100.0 % | Quick Track showed a bare number (0.00) | reads its place in the song in % | pass, 0.0 ms; note: before the pad's START (5 % in the test) the pad holds no chop, and past what the test's notes play of it nothing changes |
| DANGER CHOP | PAD 1 LEVEL | -60.0 dB / -24.0 dB / +12.0 dB | none | none needed (it glides through the plug-in host since the stock plug-in pass) | pass, 0.0 ms; note: a level near silence (-60.0 dB) |
| DANGER CHOP | PAD 1 FILTER | -100 % / 0 % / 100 % | none | none needed (it glides through the plug-in host since the stock plug-in pass) | pass, 0.0 ms |
| DANGER CHOP | PAD 1 ATTACK | 500 µs / 31.6 ms / 2.00 s | none | none needed (it glides through the plug-in host since the stock plug-in pass) | pass, 0.0 ms; note: shorter than a cycle of most notes |
| DANGER CHOP | PAD 1 RELEASE | 2.00 ms / 100.0 ms / 5.00 s  (with PLAY GATE) | none | none needed (it glides through the plug-in host since the stock plug-in pass) | pass, 0.0 ms; note: shorter than a cycle of most notes |

## Mixer, sends, inspector and sequencer lanes (5 controls: 0 failing)

Rendered on the channel strip's own code (ChannelNode's fader, pan and send loops lifted from
Engine/AudioGraph.swift with its glide settings) with the program material in. The strip's
gains already glide in 1.5 ms per sample since the first part of this audit (they glided 20 to
30 ms before); this rig measures them. Each control is read as the mixer draws it: FADER on the
console curve (LongFader: 0 dB at 75 % of the travel, -60 dB at 5 %, -∞ below that) with
StripLevel's text, PAN on its knob (L64 … C … R63), SPREAD (Pan Options › Stereo Pan) in %,
INPUT TRIM (the inspector) in dB, a SEND on its knob in dB (SendLevel).

The Fader Dock's and the console strip's fader readouts showed a bare number ("-6.0"), the
console strip's read -120.0 at the bottom, and an aux's level in the sends panel read -120.0 dB;
all now read like the mixer ("-6.0 dB", "-∞ dB"). The fader's curve is the console's (most of
its travel above -12 dB), not an amount, so EVEN does not apply to it.

Step Sequencer lanes are Quick Sampler tracks: their sound knobs are Quick Sampler's (above) and
their level and pan are the strip's (here).

| Unit | Control | Reads 0 / 50 / 100 % | What was wrong | What changed | Result |
|---|---|---|---|---|---|
| MIXER | FADER | -∞ dB / -10.0 dB / 6.0 dB | Fader Dock and console strip readouts had no unit; the console strip read -120.0 at the bottom | every fader readout reads "-6.0 dB" and "-∞ dB" | pass, 2.5 ms |
| MIXER | PAN | L64 / C / R63 | none | none needed | pass, 4.0 ms |
| MIXER | SPREAD | 0% / 50% / 100% | none | none needed | pass, 3.5 ms |
| MIXER | INPUT TRIM | -24.0 dB / +0.0 dB / +24.0 dB | none | none needed | pass, 2.5 ms |
| MIXER | SEND | -∞ dB / -6.0 dB / 0.0 dB | the sends panel's aux level read -120.0 dB at the bottom | reads -∞ dB | pass, 2.5 ms |

## Fixed after the audit (2026-11-14)

The four open questions were settled: there are no saved songs to keep sounding the same, so each
knob now does what it reads across its whole range.

- Console E's BROWN EQ reaches the knob's ±18 dB (it stopped at ±15 dB, so the last 3 dB at each
  end did nothing in BROWN). Stored gains above ±15 dB now play louder or quieter in BROWN.
- Red Clip BROIL sets its lift evenly in dB: 10 % of the knob is 10 % of the full lift (+8.1 dB on
  quiet material at 100 %). It bent its curve with the square of the amount, so 10 % gave about
  2 % of the lift and 25 % about 13 %. The checker now hears it move 7 % at 10 % and 42 % at 50 % on
  its test program, where louder parts are lifted less.
- PULSE clap and cowbell SNAP add their click evenly from the first per cent (none below 40 %
  before). The default 40 % now has some click. The click draws its noise even at 0 %, so the
  clap's noise after it no longer reshuffles when SNAP leaves 0 (the checker heard that as the
  whole clap changing at 1 %); every PULSE hit's noise is a new random run because of it.
- Quick Sampler, matched to the reference sampler's documented behaviour:
  - VELOCITY: the knob's share of the level is handed back in a straight line with the strike:
    at 25 % a velocity-0 note plays at 75 % and a full one at 100 %. It followed the square of the
    velocity, so soft notes were quieter than the reading said.
  - LOOP X-FADE: 0 to 100 % of the longest crossfade the loop allows (half the loop, or all the
    audio before the loop when that is shorter). It read 0 to 50 % of the loop but stopped early
    when the loop started near the sample's start, so the top of the knob did nothing there. Now
    every per cent lengthens it. A loop that starts at the very start of the sample has no audio
    to crossfade from, so the knob has nothing to do there (the same is true of the reference).
  - Checks: tools/qsplayhead (R QS X-FADE, R QS VELOCITY).

## Not changed

- The inspector's test tone LEVEL glides 20 ms: the same glide fades the tone in and out when it
  is switched, so it stays as it is.
- PITCHLINE is audited on its own (tools/pitchline).
