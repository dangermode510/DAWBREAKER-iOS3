# DAWBREAKER

An original multitrack DAW for iPad by Danger Audio: an analog-console mixer with an
eight-slot effect rack on every track, stock instruments and effects with hardware-style
faces, and meters that only ever show what the audio engine measured.

**Status: Milestone 1.5 of 5.** The console, the project model, the realtime engine, the
first module (TRIM), and per-track MIDI FX (green) / INSTRUMENT / AUDIO FX (blue) slots
with AUv3 hosting and a plug-in browser by company are built. Recording, the internal
instruments and effects, and the remaining pages follow. See `docs/STATUS.md`.

## Open it

- Build with Xcode: the app has a native C++ audio core (`DAWBREAKER.swiftpm/Native`), which
  Swift Playgrounds can't compile. On a Mac, open `DAWBREAKER.swiftpm` in Xcode; the iPad builds
  run through `xcode/generate.py` and XcodeGen (`.github/workflows/testflight.yml`). Landscape,
  iPadOS 16 or later.
- Codemagic builds and uploads it (`codemagic.yaml`): "DAWBREAKER build check" (unsigned compile), "DAWBREAKER TestFlight" (sign + upload, run by hand), "DAWBREAKER check" (App Store Connect status).
  Nothing is uploaded to TestFlight or the App Store without explicit approval.

## Layout

```
DAWBREAKER.swiftpm/     the app (Swift, plus the C++ audio core in Native/)
  Catalog/              the one parameter map and the effect catalog
  Model/                project value, files, undo, the session edit funnel
  Engine/               realtime audio
  UI/                   SwiftUI console, rack drawer, controls, display clock
  Tests/                launch self-test (debug builds)
  CODE_GUIDE.md         read this first
Design/Reference/       the 18 approved mockups from the handoff
docs/HANDOFF_BRIEF.txt  the complete implementation brief, as text
docs/STATUS.md          what works, what does not, the catalog matrix
docs/SIGNAL_PATH.md     tap points, dry/wet laws, threads
```

## Ground rules

RACK is a button on every mixer track, never a page. Every track starts with eight empty
slots. Every module has a Dry/Wet slider. Animation reflects real DSP, MIDI or transport
state; audio never waits for graphics. Reference product names in the catalog are requested
identities, not claims of emulation.

Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
