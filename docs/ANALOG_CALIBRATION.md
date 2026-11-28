# Analog reference calibration — 2026-11-28

Scope: eight standalone vintage effects; existing parameter IDs, face art and routing preserved. This is specification-based calibration, not a new physical hardware capture.

## Changes

- Tube EQ: midrange high boost full travel +8 dB instead of +10 dB, while low peak/dip remain ±10 dB. Printed travel remains 0–10. Existing songs using the high peak can sound slightly different.
- FET: outer-button triples normalize to all-buttons behavior, with stale all-buttons detector charge cleared on leaving that mode or turning the attack off. No parameter renumbering.
- VCA: original equipment documentation lists 120 dB/s release; RMS decay constant now follows that specification rather than 125 dB/s.
- BUS COMP: 100 ms fast stage retained, long stage calibrated to 12 s to 97% recovery, using a 3.422 s time constant. The time convention is a modeling assumption, not a measured hardware trace.
- OPTO, RED COMP, GRAPHIC EQ and CONSOLE EQ: existing published control ranges and core topology reviewed; no speculative coefficient changes. Need independent captures of harmonics, transient and phase behavior, and control interaction before claiming matching sound.

## Regression verification

Existing tools/vintageeq and tools/vintagecomp audits extended for the changed targets. Native build, offline full regression and physical unit A/B remain to be run. No added audio-thread allocation, no extra oversampling, no new latency.

Reference values taken from original manufacturer technical specifications and original equipment instructions. The proprietary product names are intentionally omitted from repository documentation.
