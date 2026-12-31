# Plugin interaction regression
Run from a checkout with Swift (and the native core compiler used by
`tools/native/swiftc`):

```sh
tools/plugininteraction/check.sh
PI_ONLY="PITCHLINE,PITCHLINE LOW,PITCHLINE HQ,PITCHLINE CLASSIC" tools/plugininteraction/check.sh
PI_STEADY=1 tools/plugininteraction/check.sh
```

`PI_ONLY` is an exact comma-separated factory-name filter. A diagnostic that runs
an empty selection fails rather than passing. The inventory is derived from the
production DSP factories in `KitSelfTest.allEffects` and `KitInstrumentList.all`.
Prepared PITCHLINE and SHAPESHIFT variants are separate render paths, so their
parameter entries are intentionally counted more than once.

What this measures:
- Duplicate IDs, ID/index routing, combined low/high covering rows (every pair
  of parameter columns gets all four endpoint combinations), defaults, and an
  asymmetric interior row.
- Sequential edits of every parameter against the combined interior row;
  automation on every automatable parameter via the host's real ID setter,
  its actual mailbox readback and clearing the lane; verifies every other
  parameter target/readout is unaffected.
- Each row and edit renders real stereo audio through production Kit hosts.
  The actual DSP is prepared in sequence at 44.1, 48, 88.2, 96 and back
  at 48 kHz. Callback sizes vary from 1 to 1024 frames, with odd sizes and
  adjacent buffer write guards. Nonfinite samples and boundary corruption fail.
  Latency must be nonnegative. Large finite peaks are diagnostic review
  signals, not automatically bugs (legal gain/feedback can make them large).

What this does **not** certify:
- Audibility of every control in every algorithmic context. Intentional
  dependencies (e.g. an inactive band or an LFO in external-trigger mode)
  must be tested in explicitly activated contexts; `tools/knobtaper/check.sh`
  remains the longer strict travel/response audit.
- Optional `PI_STEADY=1` compares 250 ms of stationary default-setting output
  across fixed and mixed partitions, using two fixed-partition renders as the
  repeatability control. Nonrepeatable and partition-sensitive cases are reported
  for review, not silently passed as parity. This does not certify waveform
  equivalence during automation, physical device route/SRC
  switching, mixed slot bypass/dry-wet and PDC, unregistered graph effects,
  general 500-series modules, AUv3, Q-Sampler, MS26, or MIDI effect families.
  Dedicated family/host tests remain necessary.
- Native graphical front-panel binding, audio quality on an iPad, or every
  possible multiway combination; this is a strength-two endpoints matrix
  plus one interior context, not exhaustive continuous state-space coverage.

All checks print exact counts and failing rig/rate/parameter context.
