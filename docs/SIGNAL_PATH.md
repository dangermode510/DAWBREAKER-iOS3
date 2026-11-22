# DAWBREAKER — signal path and tap points

Documented once, here, so nothing changes silently (brief, section C).

## Per track (software instrument)

```
MIDI in  ->  MIDI FX slot 1..8 (green)  ->  INSTRUMENT  ->  [audio path below]
```

MIDI FX run in slot order; a bypassed or not-yet-loaded unit is skipped (events pass
through). MIDI input is routed to the armed track's instrument, or the selected track's
when none is armed.

## Audio tracks: input monitoring (2026-11-06)

```
mic / interface -> input ring (backlog trimmed to two blocks) -> Input Gain (−30 … +30 dB, glides over one block)
   -> monitoring gate (feedback protection: 10 ms fade; howl = instant cut)
   -> source of every monitoring audio track (I ON, or AUTO and armed), summed with its regions
   -> [the channel strip below, unchanged]
mic / interface -> record ring (raw, before the gate), timed at song position minus the round trip
```

Low Latency Mode bypasses plug-ins over the limit on the monitored path (the track, the auxes
and stacks it feeds, the master) while monitoring is heard. Model/InputMonitoring.swift.

## Per track (the channel strip; 2026-11-06)

```
source -> INPUT TRIM -> AUDIO FX inserts (Audio FX 1..n, any number)
            -> Efx Rack 1..8 (only while this track's RACK ON switch is enabled)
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

- Audio FX always play before the Efx Rack. The old reverse-order setting is ignored on
  load; existing projects keep every slot and all their plug-in state.
- RACK ON/OFF is independent per channel. OFF fades the eight rack bays out and then skips
  their DSP; it never bypasses ordinary Audio FX, sends or the rest of the mixer.
- Every send taps the signal AFTER Audio FX and the enabled Efx Rack, whatever its mode: what the
  inserts do to the sound is what the aux gets.
- Each send has its own mode (Model/SendModes.swift); Post Pan is the default and is what
  the old POST switch was; the old PRE is Pre Fader.
- Post Fader follows the fader sample by sample (the same gains the channel plays), so a
  fader move never zips the send.
- A muted channel sends nothing, in every mode, and neither does one silenced by another
  channel's solo.
- Empty slots pass through. Bypassed slots pass the dry signal delayed by the module's
  reported latency, so bypass never shifts time.
- Pan (Balance, the default) is the stereo balancer: both sides at 0 dB in the centre;
  turning toward a side keeps that side at 0 dB and fades the other. It never boosts.
  Stereo Pan (Pan Options) places the left input at pan − spread and the right at
  pan + spread, each constant-power, summed.
- Mute and solo are a smoothed gain (10 ms), never a hard cut.

## Solo

While any channel is soloed, a channel sounds only when it is on a soloed path:
- the soloed channel itself (a soloed stack main solos everything inside it),
- everything it plays into through its output and its sends (stack mains, the auxes it
  feeds, on down to the master),
- everything routed into it through an output (soloing an aux or a Summing Stack brings
  the channels playing into it).
Everything else is silenced, sends included. `Project.soloedChannels()`.

## Auxes (any number)

```
sends + outputs routed in  ->  RACK (8 slots)  ->  the same strip as a track:
   [Pre Fader sends] -> FADER + MUTE/SOLO -> [Post Fader sends] -> PAN -> [Post Pan sends]
   -> output (Stereo Out, another aux or a Summing Stack main)
```

An aux can send to another aux (a reverb into a delay). It never sends to itself or back into
an aux that feeds it; the receiving aux always renders after the sending one.

There is no limit on auxes, sends, Audio FX or MIDI FX. Only the Efx Rack (500-series) has
eight bays. Every send slot can feed any aux. Each channel keeps one send per aux in a
`SendBank` the audio thread never resizes: when the project outgrows it the main thread makes
a bigger one, the next snapshot carries it, and the node keeps every old bank so none is freed
on the audio thread. The audio thread visits only the sends that are turned up or automated
(`ChannelEntry.sendBuses`), so a hundred auxes cost nothing for the sends that are off.

Sends blend, they never replace one another. Each send adds its own share into its own aux, in
parallel with every other send of the channel, and each aux adds its return into wherever it
plays. Measured on Linux by `tools/sendblend/check.sh` (one track into eight auxes with eight
different effects, all three modes: each aux plays exactly what its own send alone gives it, the
master is the dry track plus every return, moving or switching on one send leaves the others
untouched, aux into aux sums, delay compensation keeps every path lined up) and on the iPad by
R SENDS BLEND (`Tests/SendBlendSelfTest.swift`, through the same calls the send knobs make).

## Summing

Every channel plays into its destination by adding its samples (32-bit float), so there is
no clipping inside the mix: only the final output to the device is limited by the hardware.
A plug-in that produces NaN or infinity leaves the master as silence.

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

- The knob position x is first turned into the wet share `w = MixLaw.wet(x) = (1 − 0.25^x) / 0.75`
  (Engine/AudioProcessor.swift), the one curve every Mix / Dry-Wet knob in the app uses, so the
  effect is heard from the first percent: 1 % → 1.8 %, 10 % → 17 %, 25 % → 39 %, 50 % → 67 %,
  75 % → 86 %, 100 % → 100 %.
- Modules whose output is in phase with their input (`dryWetIsCorrelated = true`: gain, EQ,
  saturation, dynamics, and every module whose output already carries the dry: own MIX knob,
  the reverbs, delays and chorus / flanger family) mix with dry + wet = 1:
  `out = wet·w + dry·(1-w)`. Their dry is never added twice.
- Effects with no dry in their output and little in common with it (the amps, PHONOGRAPH,
  TEST) mix with an **equal-power** law on the same share. AUv3 effects use equal-power
  because their wet/dry relationship is unknown.
- tools/knobdepth/check.sh sweeps every one of them 0 … 100 %.
- AUv3 latency (`AUAudioUnit.latency`) is read when the unit finishes loading and the slot's
  dry delay is rebuilt to match.
- Bypass multiplies `w` by an in-circuit gain that fades over 30 ms; when it reaches 0 the
  module's DSP is skipped and only the delayed dry passes.
- Rack OFF fades only the eight rack bays' in-circuit gain. Audio FX remain active and
  time-aligned; the slots' DSP is skipped after the 30 ms fade.

## Latency

- Each processor reports `latencySamples`; the slot's dry delay matches it.
- Plug-in delay compensation (Model/DelayCompensation.swift): every connection (a channel's
  output and each send) has its own delay, so every path meets in time at the auxes, stack
  mains and the master. Live channels (monitored input, armed MIDI) are never delayed.

## Threads

- The audio thread adopts a whole new `GraphSnapshot` at a block boundary (try-lock); nodes
  are reused by UUID so smoothers, meters and (later) delay lines carry on.
- Parameter changes travel through a fixed-size mailbox and are applied between blocks.
- Telemetry is published under a try-lock; a busy lock means "keep accumulating maxima",
  never "wait".
