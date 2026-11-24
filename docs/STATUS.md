## 23 November 2026 — Console E knobs stop after screen recording / Control Center

- **Likely root cause:** Console E's rotary controls use `ColorKnob` → `KnobTurnModifier`, which requires `PressDown.grabMayStart` from a window-wide `PressDownTracker`. The switches are regular Buttons and bypass this guard. When iPadOS interrupts the app for Control Center / screen capture, that press recognizer can lose the active touch sequence, explaining why buttons still tap but knob drags are refused. A device reproduction is still needed to prove this was the exact failure.
- **Recovery on main:** `ToolCursor` now clears the global press state on `UIApplication.willResignActiveNotification`, replaces the window's `PressDownTracker` on `UIApplication.didBecomeActiveNotification`, and also restores it on `UIScreen.capturedDidChangeNotification` (recording status changes without a full foreground cycle). Reattachment on the same UIWindow also checks that the recognizer still exists before returning.
- **Interrupted gesture cleanup:** UIKit `PressDownTracker.reset()` now releases knob scroll guards and track reorder holds on every reset path. `KnobTurnModifier.onDisappear` uses its full `close()` path to end a started knob edit's undo transaction when an individual Console E section closes.
- **Non-goals:** No Console E DSP, mixer values, knobs' response curve, pointer behavior, or trackpad scroll gating was changed. The guard that ignores indirect two-finger trackpad scrolling stays intact.
- Added `tools/consoleinput/check.sh`; updated `tools/trackpad/check.sh` for the revised cleanup. Source-level checks must still be run by the iPad/macOS build; no TestFlight upload.

### Device verification
1. Open several Console E sections in the Mixer, including mixed ON/OFF and expanded/collapsed strips; check HPF, EQ, gate/comp, pan and faders before recording.
2. Start an iPad screen recording from Control Center, return to DAWBREAKER, and adjust the same knobs, then repeat with recording stopped. Buttons and knob drag gestures should both respond.
3. While recording, toggle Console E ON/OFF and open/close various strips, then rotate their controls again. Recheck knobs after a phone/notification interruption and switching apps.
4. Two-finger trackpad scroll across a knob must not change its value; an actual click-drag must. Vertical scrolling must not fight a held knob, and undo of one turn must remain one step.

## What changed (23 November 2026) — lower floating keys and mixer MIDI playheads

- The existing seven glass navigation circles now sit approximately 10 points closer to the bottom of the available space: the invisible button lane is 60 pt (was 64) and the clearance is 4 pt (was 12). Circle sizes and hit targets remain 54 pt/48 pt. The controls still respect the home-indicator inset and rise above Quick Track, the Mixer beneath it, or Play Surfaces; the Projects page still hides them.
- MIDI clip preview tiles at the top of each Mixer channel now have a playhead line and small head that follows the same transport-position box used by the Fader/editor playheads. The line traverses the clip from its song-beat start to end as the transport plays, and also follows seeking, stopping, and loop restarts.
- The preview uses the existing `LayerPlayhead` Core Animation layer with an optional normalized-to-clip-width mode, rather than a per-strip SwiftUI GeometryReader, separate clock, timer or repeating Canvas redraw. Audio clip waveforms and all tile tap, long-press, drag-to-copy, and other mixer behaviors remain unchanged.
- Updated focused floating-navigation assertions and debug self-tests and added `tools/mixerplayhead/check.sh` for view wiring, beat alignment, and syntax. Changes committed to `main`; no iPad runtime build or TestFlight upload has been performed.

### What to test
- With no lower dock open, verify the seven glass circles are lower but remain above the home indicator on iPads with and without Stage Manager; their hit areas and labels should still work.
- Open Quick Track alone, Quick Track with Mixer beneath it, and Play Surfaces in either configuration: the circles should hug the top of those docks more closely without blocking plug-in controls or keyboard notes.
- In the Mixer, play a MIDI region: its miniature notes remain fixed while the line/head runs left-to-right across its clip preview. Seek to another bar, pause, restart and engage Cycle: the playhead follows each change and disappears outside the clip's time span. Confirm audio tiles do not show a MIDI playhead.
- Tap a Mixer preview to open its editor; long-press and drag it to another track: the playhead never intercepts these gestures. Scroll a large mixer with meters and playback running and verify no performance regression.

## What changed (23 November 2026) — independent overlapping MIDI takes

- MIDI clips that overlap on one track are no longer automatically selected or moved as a group. A regular click or drag selects the specific clip hit; moving, copying, trimming or deleting it does not act on the other overlapping take.
- The existing box/rubber-band selection, Shift-click and Select All remain explicit multi-selection actions. Dragging a clip that is already in that selection moves the selected clips together, including across tracks where their types match. Undo continues to treat the group move as one edit.
- After recording, the newest clip on the focused track is selected by default; other cycle-recorded or simultaneously recorded clips remain independent instead of all being automatically selected together.
- A new **Select Overlapping Take** submenu on a MIDI clip makes fully covered takes reachable. Choosing a take focuses just that clip and temporarily brings its view forward for hit-testing, so the next drag moves the chosen take without relocating or merging it.
- Overlapping MIDI data, playback, record takes, clip IDs, and join behavior remain otherwise unchanged. Added model self-tests for one-take movement versus explicit group movement, plus focused source and pure Swift regression scripts. No iPad build or TestFlight deployment was performed.

### What to test
- Record two MIDI takes with overlapping or identical start/end bars. Click either exposed clip and drag: only the chosen clip moves; the other notes stay on their original beats.
- With one take completely covering another, open the clip context menu › Select Overlapping Take › choose the lower take. It should become accessible and move independently.
- Draw a rubber-band box touching both takes and drag either selected clip: both move together. Confirm Shift-click selection behaves the same; click another region to exit the group.
- Stop a cycle recording that created multiple regions: the newest take alone is selected, and each take keeps its recorded notes. Verify Undo/Redo, copy, trim, loop, Join, trackpad and touch dragging.
- Recheck disabled/muted takes and projects with many overlapping regions. iPad visual/hit-test and recording validation are still required.

## What changed (23 November 2026) — dock-aware navigation, New Tape and snap toolbar

- Floating navigation now uses the actual current dock layout: when Quick Track is open, the circular window buttons float above its cards instead of covering controls. If the Mixer is docked beneath Quick Track, its height is included; Play Surfaces clearance still stacks correctly. Resizing the iPad window or dock recomputes the position without reserving a navigation bar.
- The Projects tape deck no longer displays the workstation's floating circles. OPEN PROJECT and tape selection remain the Projects navigation.
- NEW TAPE › CREATE PROJECT enters the arrangement with the newly created, saved project, using the chosen name, template, tempo, key/scale, time signature and track/instrument choices. If the deck is rendering a tape, it releases the engine first and dismisses Projects only after the new song is active.
- The Tracks toolbar no longer has the redundant Files section or separate Map to White / Reject Out buttons; those scale options remain inside the key-and-scale context menu. Import and create actions elsewhere in the app are unchanged.
- The arrangement Snap chip watches the zoom's own observable box, updating its displayed value immediately as the user pinches or presses Zoom ±. The Snap menu names its adaptive choices Smart (Zoom) and Smart Fine (Zoom); manually chosen Step, Beat and Bar values stay fixed intentionally.
- Focused regression checks cover dock clearance, hidden Projects buttons, new tape navigation, and smart-snap source and numerical behavior. Changes are on `main`; no iPad build or TestFlight submission has been performed.

### What to test
- Open Quick Track alone, with Mixer, and alongside Play Surfaces: floating circles should hover above the highest lower dock, never covering cards or playable keys. Close/reopen while resizing a Stage Manager window.
- In Projects, verify there are no floating circles. NEW TAPE › CREATE PROJECT should immediately enter the newly created arrangement and recall its chosen tempo, key, scale, meter, tracks, instruments and template. Repeat when the tape deck is rendering.
- Confirm the Tracks toolbar has no Files / White / Reject keys; key-and-scale menu still offers Map to White and Reject Out.
- Pick Smart (Zoom) in the Snap menu, then pinch or use zoom keys: the readout and actual clip placement should shift from coarse bars/beats to finer divisions as the grid becomes denser. Explicit Step/Beat/Bar snap choices should remain fixed.
- Verify reduced motion, narrow windows, pointer/touch interaction and no DSP regression.

## What changed (23 November 2026) — floating navigation and editor cleanup

- Removed the solid bottom navigation bar from both the workstation and Projects screen. All seven existing window actions remain, with unchanged SF Symbols and Get Started tour anchors, in independent glass circles (Library / Inspector / Fader · Editors / Plug-ins / Mixer · Play Surfaces).
- Arrangement, mixer, docked editors and Projects canvas now lay out down to the bottom of the window. Navigation is an overlay, not a fixed-height row. Buttons clear the home indicator and move above Play Surfaces when the keyboard is open, so playable keys are not covered.
- Adaptive 54 pt / 48 pt circular targets (44 pt minimum), native translucent material, theme-aware rims, restrained shadow, active-state tint and reduced-motion-aware key press feedback. Narrow Stage Manager widths get a horizontally scrolling fallback rather than tiny targets.
- Removed the Aurora rendering overlays and Settings switch; normal MIDI notes and audio waveforms are visible again. Added the velocity-lane Randomize action (selected notes, or every note when none selected; one Undo step). Improved AUv3 bus enablement, timestamped input pulls and diagnostic display.
- Added a floating navigation regression script and updated debug self-test clearance rules. Changes are committed to `main` only; no TestFlight/App Store upload. The current changes still need an Xcode/iPad build and gesture/visual verification.

### What to test
- Confirm no horizontal navigation bar appears on the Tracks, Mixer, Editor, Play Surfaces or Projects screens; content extends behind the floating controls.
- Tap every original circular window key; check its lit/off state, iPad pointer hover, project open/close, Get Started highlighting and window stacking.
- With Play Surfaces open, verify floating controls lift above the keyboard; multi-touch playing at its bottom edge must not be intercepted.
- Check 13-inch iPad, compact Stage Manager window, light/dark/Spatial/Precision Dark palettes, Reduce Transparency/Reduce Motion, and screen rotation.
- Confirm Pro-Q 4 actually receives and modifies audio in a new iPad build; a previously captured flat analyzer recording alone does not verify the latest host changes.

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

