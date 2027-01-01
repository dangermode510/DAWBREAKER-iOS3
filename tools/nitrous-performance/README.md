# Nitrous performance regression

Run `sh tools/nitrous-performance/check.sh`. The harness lifts the actual performance controller and MIDI queue admission code and replaces only unavailable platform/session boundaries. It checks live pad revoicing, strict Key mode, melody ownership, independent bass voicing, timer cancellation, Stop, and exact UMP releases at saturation. The chordtyping suite separately exhausts scale/voicing combinations.

Nitrous generates notes through the selected/armed instrument input and records via the normal MIDI path. Bass is a voice on that instrument, not a new track. The optional upper keyboard melody stays independent of chord modifiers. Articulation repeats are press-relative and tempo-based on the control clock; they are not a host-phase-locked sample-accurate arpeggiator. External MIDI keyboards retain their standard MIDI route. Native iPad interaction and audio listening still require device verification.

The right-hand touch board mirrors the physical number row `5 6 7 8 9 0 - +`. Key mode places the selected scale's immediately lower degree at 5 and tonic at 6; + reaches degree VII for seven-tone scales. NOTE mode centers the same row on C, chromatically. The =/+ key and dedicated keypad + use the same displayed root but keep distinct held-note owners. Q W E R and A S D F retain their modifier and extension roles.
