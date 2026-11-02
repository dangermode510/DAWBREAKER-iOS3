# DAWBREAKER Plugin Design Rules

Standing rules for every plugin, instrument and effect that ships inside DAWBREAKER — stock modules (MS26, BreakBoss, Red Clip, Console E, TUNE, the step sequencer) and anything new. The goal: one family. A player should be able to pick up any Danger Audio module and already know how it works.

These rules build on the locked architecture rules in `HANDOFF_BRIEF.txt` (one parameter map; Dry/Wet on every module; animation driven by real DSP state; DSP / UI / MIDI / presets / sequencer / routing kept modular; presets restore actual state; real-time safe audio; regression-test every change). Nothing here overrides those.

---

## 1. Shell — every plugin wears the same frame

- Every module has the same header strip, in the same order: **name · preset browser · A/B · bypass · Dry/Wet · undo**.
- One shared component kit: knob, fader, button, toggle, meter, LFO/graph view, step grid. No plugin invents its own version of a control.
- Color code matches the rack: **green** = MIDI FX, **blue** = audio FX, **Danger red** reserved for clip/danger states only. Instruments use the neutral panel palette.
- Landscape iPad first. Each faceplate must fit both the rack-slot plugin window size and the full-screen size without re-laying out controls (scale, don't rearrange).

## 2. Controls — one gesture language

- Vertical drag = coarse. Two-finger drag or slow drag = fine. Double-tap = reset to default. Long-press = MIDI learn / automation menu.
- Minimum touch target 44 pt.
- Labels always show the real value with units (dB, ms, Hz, %, semitones). Never raw 0–127.
- Any control you can touch, you can automate and MIDI-map. If it's in the parameter map, it lives in all five places: knob, label, MIDI, preset, engine.

## 3. Truth — the UI never lies

- Meters, LEDs, LFO shapes, waveform and spectrum displays are driven only by DSP state. If the engine isn't running, the display is still. No fake meters, no decorative motion.
- Every module reports its latency to the host. Effects used while tracking (TUNE, Console E) keep wet monitoring low-latency.
- Bypass is click-free and preserves tails where it matters (reverb, delay).

## 4. Presets — restore means restore

- One preset format across all modules. Loading a preset restores the exact engine state — including routing, modulation assignments and sequencer data — not just knob positions.
- Every module ships a factory bank sorted by the same categories the browser uses (Amps and Pedals, Delay, Distortion, Dynamics, EQ, Filter, Imaging, Modulation, Pitch, Reverb, Utility; MIDI FX categories likewise).
- Presets saved in a stock module open identically in the standalone AUv3 version, and vice versa.

## 5. Performance — protect the groove

- No allocations, locks, or file I/O on the audio thread. Ever.
- Oversampling and other heavy modes are user-selectable and labeled. Nothing silently eats CPU.
- Every build runs the regression pass: load old presets, automation sweep on every parameter, bypass toggle under audio, sample-rate change (44.1 / 48 / 96 kHz), host tempo change.

## 6. Identity — one brand, two homes

- The standalone AUv3 and the in-DAWBREAKER internal module share the same code and look pixel-for-pixel. The only difference is the header's host controls.
- Typography, spacing, panel textures and color tokens come from one design-system file in `Design/`. A change there propagates to every module.
- Module names, preset names and labels use the same casing and voice everywhere (DAWBREAKER style: short, all-caps module names, sentence-case labels).

---

## Checklist before a module is "done"

- [ ] Header strip complete and in standard order
- [ ] Built only from the shared component kit
- [ ] Correct rack color
- [ ] Fits rack-slot and full-screen sizes
- [ ] Gestures, 44 pt targets, real-unit labels
- [ ] Every parameter automatable + MIDI-mappable via the parameter map
- [ ] All displays driven by DSP state
- [ ] Latency reported; bypass click-free
- [ ] Presets restore full state; factory bank categorized
- [ ] Audio-thread safe; heavy modes opt-in
- [ ] Regression pass green
- [ ] AUv3 and internal module identical

---

## Interface design: touch-first hardware (added 2026-11-02, from Tyrone's brief)

DAWBREAKER is a professional app built for touch, so it combines three approaches. Check every screen against them.

### 1. Natural, touch-first interaction (NUI)
- **Direct manipulation.** You touch the thing itself, not a tool that stands for it. Pinch to zoom into waveforms and notes. Drag loops and plug-ins straight onto the timeline. Swipe faders.
- **Playable surfaces.** The screen becomes the instrument: piano keys, drum pads and so on. They respond to several fingers at once, with real velocity and expression.

### 2. Hybrid skeuomorphism
- **Real-world metaphors.** Knobs turn, sliders slide, and compressor and VU meters twitch like 1970s and 80s hardware, so a producer knows what a control does at a glance.
- **Realism where it explains, flat where it clears.** Hardware faces and meters look real. Navigation, menus and editing chrome stay flat and quiet.

### 3. Core pillars
- **Multi-touch Play Surfaces.** On-screen piano, guitar and bass fretboards, violin and cello fingerboards, drum pads and chord strips, so an external controller is never required.
- **Adaptive Inspector and plug-in area.** Mixer, Inspector and plug-in chain collapse and expand to fit the screen without cluttering the main workspace. An iPad screen is far smaller than studio monitors, so the layout is made of adaptive panels, not floating windows.
- **Contextual UI.** Controls show and hide with the task. For example, the mixer gives up its room when the piano roll opens.
- **High-density scaling.** Lots of professional information in an optimized layout. Collapsible menus and slide-out drawers (Library, Inspector) keep the canvas as large as possible.

### Checklist for every screen
- [ ] Can it be done by touching the object directly (drag, pinch, swipe) rather than through a menu?
- [ ] Do the controls look and move like the hardware they stand for, while the chrome stays flat?
- [ ] Does it fit and stay fully usable at every panel size, collapsing rather than clipping?
- [ ] Does it only show what the current task needs?
