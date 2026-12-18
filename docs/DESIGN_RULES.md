## 2026-12-18 — Floating oval plugin HUD controls

Built-in plugin parameter windows use floating oval glass cards, sharing `NewTrackCarouselStyle.parameterHUD()` with the carousel/Add FX material implementation. Parameter controls retain their existing bindings, automation, modulation, MIDI learn and undo paths. Specialized graphical editors remain available through EDITOR. This supersedes the fixed-face default below for host plugin parameter windows; integrated mixer controls and editor artwork remain intact.

Use semantic palette roles and the shared Reduce Transparency policy, native scrolling and lazy card construction. Keep per-parameter observation; no decorative animation, polling or per-card display clocks. Verify long labels, zero/many controls, narrow/full-screen windows, accessibility and iPad frame pacing before visual sign-off.

## 2026-11-24 — Stock plug-in hybrid Spatial skin (approved direction)

All stock instrument, MIDI and Audio FX window faces use the common `UI/StockFaceHybrid.swift` visual foundation, combined with existing `InstrumentFaceKit` controls: **thin translucent-looking smoked glass, sharp borders, restrained specular edges, readable telemetry wells, brushed/dark-metal cap treatment on interactive knobs, original per-plug-in accent colours, and subtle depth.** No raised, swollen, ceramic or pillow-like neumorphism. The reference is the approved hybrid glass + tactile-metal treatment, not a copy of another app's panel.

Styles are from semantic palette roles, not hard-coded neutral surfaces. Dark display panels use real DSP data and are still transparent processors where appropriate. Every stock plug-in keeps existing layout, parameter identity, gesture behavior and window resizing. Prefer shared components and the stock window roots over individual effect forks; new stock faces should inherit the hybrid recipe automatically. Respect system Reduce Transparency and contrast roles.

The global 500 RACK / analog hardware artwork remains locked: do not modify `Neumorphism.swift`, `ModuleFace500`, approved module art, MS26, or BreaKing when changing the stock hybrid. Red Clip's stock window is a separate face from its rack artwork. Integrated Console E strip lives inside the Mixer and retains its own established hardware controls.

Performance rule: no live backdrop blur, per-frame design effects, timers, extra gesture recognizers or audio-thread work in the hybrid material kit. The existing meter and waveform updates remain DSP-driven. Check `tools/stockhybrid/check.sh` and iPad frame smoothness/128-buffer audio before signing off.

# DAWBREAKER Plugin Design Rules

Standing rules for every plugin, instrument and effect that ships inside DAWBREAKER — stock modules (MS26, Red Clip, Console E, TUNE) and anything new. The goal: one family. A player should be able to pick up any Danger Audio module and already know how it works.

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

## Interface design: touch-first hardware (added 2026-11-02)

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

---

## Colour palettes and semantic roles (added 2026-11-03)

Settings › Appearance › Color Palette offers **Studio Black** (default), **Graphite** and **Midnight Blue**. One design, three colourings: typography, spacing, shapes, icons, light direction, layouts and touch targets are identical in all three. The source of truth is `DAWBREAKER.swiftpm/UI/Palette.swift`.

| Role | Studio Black | Graphite | Midnight Blue | Use it for |
|---|---|---|---|---|
| Canvas | #0E0E10 | #252528 | #0D1423 | The workspace behind everything (timeline, behind strips) |
| Panel | #1C1C1E | #333337 | #182235 | Strips, docks, bars, side panels |
| Popover | #252529 | #404045 | #202D44 | Menus, popovers, sheets, floating windows, modal cards |
| Control | #303035 | #505058 | #2C3C56 | Raised keys, caps, rows, toggles |
| Recessed well | #08080A | #19191C | #080E18 | Lanes, fader slots, meter glass, LCDs, text fields |
| Accent | #4DA3FF | #FF9A60 | #64D9C3 | Navigation, selection, focus — nothing else |

Shared in every palette: primary text #F3F4F6, secondary text #B6BAC3, near-black ink (#0A0B0D) on filled accent buttons.

**The rule for every screen, now and later**
- App-owned panels, rows, keys, toggles, faders, focused fields, disabled states and modal backdrops take their colour from a role: `Hardware.surround / panel / popover / control / rail (well) / glass / accent / accentInk / textPrimary / textSecondary / textDisabled / selection / backdrop`, or `ColorPalette` directly. Never write a literal grey for a surface.
- Every new app-owned `View` carries `@PaletteWatch() private var paletteWatch: ColorPalette` so it recolours in place. Every separately hosted view (sheet, popover, full-screen cover, floating window, a new scene) ends with `.paletteScene()`.
- Fixed, never from the palette: track and region colours (the project's), Record red, meter thresholds and overload red, the playhead, the fader index line, Solo / Mute / Arm lamp colours, the orange DAWBREAKER mark, approved plug-in and tape-machine artwork (`Hardware.Art`, `Hardware.cream`, `Hardware.dim`), OS file pickers, share sheets, permission prompts and third-party AUv3 views.
- Material is matte with subtly raised controls. Dials, caps and pressed keys get one restrained upper-left highlight and a short lower-right shadow (`PaletteRaised`). Lists, waveforms, grids and numeric displays stay crisp and flat.
- Selection uses the accent (outline or fill with ink); keyboard focus is a separate 2 pt accent ring (`.paletteFocusRing`); a checked row in an app-drawn list gets a checkmark and a 3 pt accent edge (`.paletteChecked`) plus the accessibility selected trait.
- Menus are app-drawn (`UI/DAWMenu.swift`): write `Menu { … } label: { … }` as usual (the app's `Menu` replaces SwiftUI's), mark the current choice with `MenuCheckedLabel("…")`, and use `.dawContextMenu { … }`, never `.contextMenu`. Put `.dawMenuClip()` on any clipped or scrolled container that holds context-menu areas.
- Modal backdrops use `Hardware.backdrop` (black 62 %) and cards use the popover role, so colourful clips behind never fight the labels.
- Secondary text belongs on surfaces (≥ 4.5:1); put primary text on controls. The self-test checks these contrasts for every palette.
- Changing the palette is never an edit: no undo step, no engine rebuild, no autosave, no view identity reset.
