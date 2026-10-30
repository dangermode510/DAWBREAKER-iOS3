# DAWBREAKER

An original multitrack DAW for iPad by Danger Audio: an analog-console mixer with an
eight-slot effect rack on every track, stock instruments and effects with hardware-style
faces, and meters that only ever show what the audio engine measured.

**Status: Milestone 1 of 5.** The console, the per-track rack, the project model, the
realtime engine and the first module (TRIM) are built. Recording, instruments, the
remaining pages and the effect catalog follow. See `docs/STATUS.md` for the honest matrix.

## Open it

- On the iPad: open `DAWBREAKER.swiftpm` in Swift Playgrounds and press Run. Landscape,
  iPadOS 16 or later.
- Every push to `main` compiles the package for iPad on GitHub Actions (`Actions` tab).
  Nothing is uploaded to TestFlight or the App Store without explicit approval.

## Layout

```
DAWBREAKER.swiftpm/     the app (the only thing Swift Playgrounds opens)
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
