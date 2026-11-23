## What changed (23 November 2026)

- Clip Aurora now uses a continuous, volumetric-looking track-colored smoke veil with broad, diffuse, overlapping light fields. Removed the previous hairline/ribbon emphasis; no opaque black clip backing, fibers or particles are drawn.
- MIDI notes are completely absent from the normal clip drawing when Aurora is enabled on a MIDI clip longer than one bar. Only while the cursor is actually over the clip is a masked copy rendered in a small 13-point-radius opening exactly at the cursor. Leaving the clip hides every note immediately, with no lingering note-reveal trail.
- The cursor stirs only a 24-point local area of the light-smoke field; direction and speed shape the displacement while nearby light settles. Existing clip audio energy, MIDI velocities and live track level control the cloud's flowing motion and brightness.
- Original track color, clip controls, existing layout, the OFF-by-default Settings › App › View switch, recording data, routing, plug-ins, audio engine and clip-editing gestures remain untouched. Cloud drawing is bounded to nine diffuse fields and uses no per-sample audio processing.
- Visual fidelity and smoothness require an iPad build and device review; a code check is not visual validation.

### What to test
- In Settings › App › View, turn Clip Aurora ON. On MIDI clips longer than one bar, no note bars should be visible without the cursor, including during recording and after the cursor leaves.
- Hover and move the cursor: only notes directly under the pointer should be exposed, in a roughly cursor-sized area; the cloud should locally swirl and then return without revealing the rest of the clip.
- The effect should resemble a softly illuminated smoke/cloud, not horizontal hairlines or wireframe waves; no black rectangle should appear.
- Check audio/MIDI dynamics, track recoloring, short clips, active MIDI recording, clip trim/copy/drag, mixer scrolling, and sessions with many visible clips for UI performance.

## What changed (23 November 2026)

- Reworked Clip Aurora to a soft, track-colored cloud that moves like suspended smoke/water rather than thin threads, particles or a black panel.
- On MIDI clips longer than one bar, notes are hidden by default. They are rendered only inside a small 16-point cursor reveal, with the surrounding cloud locally displaced within 24 points; the aperture fades closed after about 0.65 seconds.
- Cursor position, speed and direction make a tight local wake like a small swirl. Audio RMS / MIDI velocity plus the active clip's level modulate the cloud's shape and brightness. The audio DSP and clip data are untouched.
- Existing Settings › App › View › Clip Aurora switch (OFF by default) remains. Audio waveforms and clip controls remain available; live MIDI recording continues to show notes.
- No changes to mixer, project routing, plug-ins, cursor tools, scrolling or layout.

### What to test
- Enable Clip Aurora in Settings › App › View. A MIDI clip longer than one bar should show its track-color cloud but no notes before the cursor arrives.
- Sweep the pointer over the clip: only MIDI notes within a small area roughly the cursor's size should appear, with a localized water/smoke wake; the rest of the notes must remain hidden.
- Stop moving or leave the clip: the reveal closes and notes disappear; repeat quickly, slowly and diagonally.
- Play both MIDI and audio clips with different dynamics: the cloud should respond to each clip's signal without changing playback; ensure mouse/trackpad select, drag, trim, zoom and scroll still work.
- Verify clips no longer than one bar and active MIDI recording still show normal notes. Check many-clip performance with the feature ON/OFF. iPad visual and performance verification still required.

## What changed (22 November 2026)

- Refined the optional track-coloured Clip Aurora for MIDI and audio clips longer than one bar: three broad translucent light ribbons replace the opaque black cloud, hairline strands and particle fibers.
- The original waveform and MIDI notes remain visible behind the ribbons. Cursor speed and direction push the glowing sheets apart and make a short transparent reveal trail; the sheets settle again when movement stops.
- Each clip's stored audio energy or MIDI velocities shape the waves. Its live track meter adds extra swell and glow while that clip plays.
- Kept the existing Settings › App › View › Clip Aurora switch (default OFF), all clip editing tools, existing mixer / layout and audio DSP unchanged. One shared soft-glow pass and bounded frame/sample counts limit visualization work.

### What to test
- Turn Clip Aurora ON in Settings › App › View. Longer-than-one-bar MIDI and audio clips show translucent ribbons in the track's own color, **not** a black mask; one-bar and shorter clips are unchanged.
- Move the pointer slowly, quickly and diagonally across a clip: the broad ribbons should bend, part, clear briefly, and recover without intercepting clicks, trims or drags.
- Play clips with quiet and loud passages and MIDI notes of different velocities: check that swell and glow follow the individual clip and active track.
- With the feature ON and OFF, check clip selection, moving, trimming, fades, two-finger scroll, zoom, track color changes and idle CPU/GPU smoothness. An iPad device build is required to verify animation and performance.

## What changed (22 November 2026)

- Fixed intermittent mixer two-finger scrolling interruptions by retaining the directional axis while an indirect trackpad pan is active, even when the touch-drag flags are false.
- Combined redundant always-visible scrollbar thumb updates during high-frequency trackpad movement; the scroll content still follows UIKit immediately, and dragging the scrollbar thumb still responds immediately.
- Left the mixer layout, strips, faders, plug-ins and audio processing unchanged.

### What to test
- With a trackpad, scroll sideways and vertically across the mixer using two fingers; compare motion to mouse-wheel and scrollbar-thumb scrolling in both mixer layouts.
- Check short swipes, slow swipes, diagonal starts and momentum; verify no snap-back, jitter, skipped strips or axis switching.
- Drag and tap the always-visible scrollbar; its thumb must follow directly.
- Play a session while scrolling, and check Settings › General › Smoothness and DSP Load on the iPad. No iPad build or runtime gesture test has been completed yet.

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

