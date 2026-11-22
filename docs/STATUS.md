## What changed (22 November 2026)

- Added Clip Aurora under App Settings › View, off by default, for MIDI and audio clips longer than one bar.
- Draws fine, flowing threads in each track's own colour over its existing MIDI notes or audio waveform.
- The movement follows each clip's source dynamics (audio RMS or MIDI note velocities) with a live track-level pulse during playback.
- Sweeping a mouse or trackpad cursor reveals the notes or waveform underneath; the trail closes again after the cursor leaves.
- The existing clip editing tools, layout, audio engine, routing and plug-in processing are unchanged.

### What to test
- Enable Clip Aurora in Settings › App › View. Clips longer than one bar should show track-coloured auroras; one-bar and shorter clips remain unchanged.
- Play MIDI and audio clips with quiet and loud passages. Motion should reflect source dynamics and active track level.
- Sweep the cursor across a clip to reveal its waveform or notes, then leave it to let the covering return.
- Check clip select, move, trim, fade, split, right-click menus, hover cursors and scrolling with the effect on and off.
- Check track recolouring, playback and Stop, and a project with many clips for smoothness. This needs an iPad runtime build.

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

