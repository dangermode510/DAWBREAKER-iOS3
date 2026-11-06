# DAWBREAKER — signal path and tap points

Documented once, here, so nothing changes silently (brief, section C).

## Per track (software instrument)

```
MIDI in  ->  MIDI FX slot 1..8 (green)  ->  INSTRUMENT  ->  [audio path below]
```

MIDI FX run in slot order; a bypassed or not-yet-loaded unit is skipped (events pass
through). MIDI input is routed to the armed track's instrument, or the selected track's
when none is armed.

## Audio tracks: input monitoring (Tyrone 2026-11-06)

```
mic / interface -> input ring (backlog trimmed to two blocks) -> Input Gain
   -> monitoring gate (feedback protection: 10 ms fade; howl = instant cut)
   -> source of every monitoring audio track (I ON, or AUTO and armed), summed with its regions
   -> [the channel strip below, unchanged]
mic / interface -> record ring (raw, before the gate), timed at song position minus the round trip
```

Low Latency Mode bypasses plug-ins over the limit on the monitored path (the track, the auxes
and stacks it feeds, the master) while monitoring is heard. Model/InputMonitoring.swift.

## Per track (the channel strip, Logic's order; Tyrone 2026-11-06)

```
source -> INPUT TRIM -> AUDIO FX inserts (Quick Track Audio FX 1..8, then Efx Rack 1..8)
            |
            +--> PRE FADER sends   (blue ring with a line: no fader, no pan)
            |
          FADER + MUTE/SOLO
            |
            +--> POST FADER sends  (blue ring: at the fader's level, before the pan)
            |
          PAN
            |
            +--> POST PAN sends    (green ring: after the fader and the pan)
            |
          OUTPUT: Stereo Out, a bus or a Summing Stack main
```

- Every send taps the signal AFTER the Audio FX inserts, whatever its mode: what the
  inserts do to the sound is what the aux gets.
- Each send has its own mode (Model/SendModes.swift); Post Pan is the default and is what
  the old POST switch was; the old PRE is Pre Fader.
- Post Fader follows the fader sample by sample (the same gains the channel plays), so a
  fader move never zips the send.
- A muted channel sends nothing, in every mode.
- Empty slots pass through. Bypassed slots pass the dry signal delayed by the module's
  reported latency, so bypass never shifts time.
- Pan is constant-power: -3 dB at centre, 0 dB hard left/right.
- Mute and solo are a smoothed gain (10 ms), never a hard cut.

## Buses A / B / C

```
send sum  ->  RACK (8 slots)  ->  FADER  ->  PAN  ->  MUTE/SOLO  ->  MASTER sum
```

## Master

```
track + bus sum  ->  RACK (8 slots)  ->  FADER  ->  MONITOR level  ->  output
```

The MONITOR knob is a listening level after the master fader; it is not in any render.

## Dry/Wet inside one slot

```
in --+--> [delay = module latency] --> dry --+
     |                                       +--> out = mix(dry, wet)
     +--> [module DSP]               --> wet --+
```

- Modules whose wet is in phase with their input (`dryWetIsCorrelated = true`: gain, EQ,
  saturation, dynamics) mix with a **linear** law: `out = wet·w + dry·(1-w)`.
- Decorrelated modules (reverb, long delay) mix with an **equal-power** law. AUv3 effects
  use equal-power because their wet/dry relationship is unknown.
- AUv3 latency (`AUAudioUnit.latency`) is read when the unit finishes loading and the slot's
  dry delay is rebuilt to match.
- Bypass multiplies `w` by an in-circuit gain that fades over 30 ms; when it reaches 0 the
  module's DSP is skipped and only the delayed dry passes.
- Chain bypass sets every slot's in-circuit gain, so it is the same click-free, time-aligned
  path.

## Latency

- Each processor reports `latencySamples`; the slot's dry delay matches it.
- Whole-chain latency compensation between tracks (so a track with a lookahead limiter stays
  aligned with the others) is Milestone 4, alongside recording.

## Threads

- The audio thread adopts a whole new `GraphSnapshot` at a block boundary (try-lock); nodes
  are reused by UUID so smoothers, meters and (later) delay lines carry on.
- Parameter changes travel through a fixed-size mailbox and are applied between blocks.
- Telemetry is published under a try-lock; a busy lock means "keep accumulating maxima",
  never "wait".
