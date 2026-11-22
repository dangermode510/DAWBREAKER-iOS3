## What changed (22 November 2026)

- Improved external AUv3 input and output compatibility by validating plug-in bus formats and handling interleaved stereo output.
- Added visible diagnostic status for AUv3 render failures, including a safe fallback when an effect cannot render.
- Connected compatible external audio effects' auxiliary sidechain inputs to channel and device-input sidechain routing.
- Kept incoming MIDI notes flowing when an external MIDI effect fails to render.
- Fixed the signal path to run MIDI FX, instrument or audio source, Audio FX, enabled 500-series rack, sends and output in order.
- Added independent per-track RACK ON/OFF behavior, preserving ordinary Audio FX and rack settings.
- Changed the TestFlight build workflow to manual deployment.

### What to test
- Play third-party AUv3 instruments, MIDI effects and audio effects; confirm actual audible sound and note processing.
- Compare mono/stereo processing, parameter movement, time-synced effects and sidechain compressors.
- Turn the rack OFF and ON while audio effects run; verify smooth transitions, unchanged sends and project reload.
- Run a manual iPad archive build before uploading to TestFlight. iPad runtime compatibility remains to be verified.

