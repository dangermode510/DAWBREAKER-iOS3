# Nitrous performance regression

Run `sh tools/nitrous-performance/check.sh`. The harness lifts the actual performance controller and MIDI queue admission code and replaces only unavailable platform/session boundaries. It checks live pad revoicing, strict Key mode, melody ownership, independent bass voicing, timer cancellation, Stop, and exact UMP releases at saturation. The chordtyping suite separately exhausts scale/voicing combinations.

Nitrous generates notes through the selected/armed instrument input and records via the normal MIDI path. Bass is a voice on that instrument, not a new track. The optional upper keyboard melody stays independent of chord modifiers. Articulation repeats are press-relative and tempo-based on the control clock; they are not a host-phase-locked sample-accurate arpeggiator. External MIDI keyboards retain their standard MIDI route. Native iPad interaction and audio listening still require device verification.
