# Q-Sampler consolidation
Implemented source changes: manual slice mode, C1 defaults for new slices, contextual options, reset synth parameters, retune, reanalysis, clear markers, non-destructive gain optimize, crossfade law, ruler and stereo/mono display, authorized link WAV import, optional 16-key map (first 16 slices, front sampler on the active MIDI input track). Preserve existing saved start keys. Slice addresses exempt from song transpose and scale lock.

Karate is withdrawn from the stock catalog and factory preset list. Its old DSP, tests, metadata, window and helper references are retained in this pass; shared import and key routing still have Chop-named dependencies. Old Karate instruments are not promised to reopen. Full physical removal requires dependency cleanup, including standalone checks and preset expectations. No claim of complete removal.

Not yet implemented: Auto-Loop, reimport original/optimized, crop, MIDI pattern copy, drum-machine creation, transient+note detector parity, full song key estimation. The current link importer reuses the existing video resolver and may fail for inaccessible or unsupported videos. Gain optimization uses amp gain with its existing limits.

Stability work: previous commit f22570e remains first triage pass. Remaining audio engine, recall and performance failures documented in SELF_TEST_TRIAGE_2026-11-29.md are open. No iPad/Xcode compile or measured CPU/GPU validation available here. No self-test failures declared resolved without a device report.
