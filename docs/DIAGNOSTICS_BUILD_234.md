# iPad diagnostic baseline, build 234

The supplied Settings report for 0.234.0 completed 6,889 checks in 70.129 s on an eight-core iPad running iPadOS 27.0. It recorded 6,822 passes and 67 failures on 2026-12-04 at 03:30 UTC. The reported sample rate was 48 kHz, I/O buffer duration 10.667 ms and output latency 5.833 ms. Live monitoring was unmeasured. The report contains 127 manual checks. It does not identify the Git commit or include a physical loopback measurement.

All failures below are retained as the comparison set for the next device run. The implementation ledger names the paths changed since this report. A Linux pass does not close a device failure.

| Number | Device failure |
|---:|---|
| 1 | TRIM at -6 dB must give a 0.501 peak (got 0.557) |
| 2 | 50 % dry/wet must be the linear mix (got 0.687) |
| 3 | Palette Graphite Dark Spatial: secondary text below 4.5:1 on a pane over a window; Palette Graphite Dark Spatial: primary text below 7:1 on a pane over a window |
| 4 | MENUS: with no window over the point the smallest area still wins |
| 5 | R EXPORT: 16-bit export must clamp overs, not wrap |
| 6 | R MODULE PRESETS: a chain survives the save format |
| 7 | R ROLL JOIN SESSION: one picked clip is edited alone, as before |
| 8 | R A/B: Compare with Opened plays the plug-in as its window opened |
| 9 | R FX BYPASS: pressed again, the effects are back |
| 10 | R MODULATION: TRIM's input has a range to modulate |
| 11 | R MODULATION: a route builds the track's plan |
| 12 | R TRACK WINDOWS: the FX rack opened on the second track hides when the first is focused |
| 13 | R TRACK WINDOWS: the second track's FX rack comes back in its own place |
| 14 | R PLUG-IN WINDOWS: Shift-V never touches the editor, mixer, Plug-ins dock, Library or Play Surfaces |
| 15 | R PROJECT RECALL: MS26, a 500-series module, Red Clip, PRISM and a MIDI FX must load |
| 16 | R GET STARTED: every stock plug-in and 500-series folder has its words in Model/GetStartedText.swift (missing: CONSOLE E, 500 RACK) |
| 17 | R GET STARTED: Try it puts a stock Audio FX in the selected track's Audio FX and a module in its Efx Rack |
| 18 | R TOOLS: letting go of ⌘ must put the toolbar mode back |
| 19 | R TOOLS: a pointer move must never release a ⌘ hold from a real key-down (only its key-up does) |
| 20 | R TOOLS: the pie must show each window's tools, Pointer first (Stamp Chord in the piano roll only) |
| 21 | R STAMP: picking a chord in the roll's menu must turn the Stamp tool on |
| 22 | R DRAG-SELECT: a box in the gap between regions must select nothing |
| 23 | R KEYS: Space pressed right after Play must pause |
| 24 | R ROLL TWO-FINGER: the roll's window-level recognizers must take touches on the visible roll only |
| 25 | R RACK DOCK: RACK must dock the track's rack in the Plug-ins window, resizable like any window |
| 26 | R RACK DOCK: the docked rack must use its own height |
| 27 | R GRABBER: the docked Efx Rack's ≡ must fill the screen and come back |
| 28 | R RACK DOCK: a plug-in window opened from the rack must float, leaving the rack docked |
| 29 | R RACK DOCK: closing that plug-in window must leave the rack |
| 30 | R RACK DOCK: ✕ must close the rack and the Plug-ins window it opened |
| 31 | R RACK FLOAT: RACK must open the floating window without opening the Plug-ins window |
| 32 | R RACK FLOAT: ✕ must close the floating rack |
| 33 | R RACK FLOAT: Dock must put the open rack in the Plug-ins window |
| 34 | R RACK FLOAT: Float must lift the rack out and close the Plug-ins window it opened |
| 35 | R PAN: Balance must keep 0 dB at the centre and on the near side, and fade the far side |
| 36 | R KEY DETECT: the region must show F MIN (got F NAT) |
| 37 | R EXTRACT DRUMS: kick-snare-kick-snare must map to 36 38 36 38 on the beat (got [36, 36, 38, 36, 36, 38]) |
| 38 | R PRISM EQ: it must open its window when loaded (Red Clip shows in the bay) |
| 39 | R STRIP MENU: Paste must bring the plug-ins and trim |
| 40 | R STRIP MENU: Load Patch must apply the saved plug-ins |
| 41 | R SEQ AUTO: opening the sequencer window must play its lanes' steps (their clips quiet) without touching the song's mode |
| 42 | R SEQ STACK: Scale Lock must not move a lane's notes |
| 43 | R Q-SAMPLER: C#3 must play slice 2 |
| 44 | R PRISM SIDECHAIN SESSION: undo goes back to the track's key |
| 45 | R KIT: TIMEBOMB Beat One Four Times plays beat 1 again on beat 3 (error 0.71216285) |
| 46 | R KIT: DETONATOR GATE plays step 1 (0.3129187) and silences step 2 (0.18633978) |
| 47 | R KIT: DETONATOR PAN −100 % puts step 1 on the left |
| 48 | R KIT: SWINGSHIFT TAPE 66.7 % plays the off-beat at 2/3 of the pair (at 7315 of 12000) |
| 49 | R KIT: SWINGSHIFT keeps the downbeat on time (0.0) |
| 50 | R BUILT-IN APPS: an app's AUv3 means its built-in plug-in (none for Console E); others stay |
| 51 | R BUILT-IN APPS: an old song's Console E (bay or AUv3) opens empty, the other modules stay |
| 52 | R BUILT-IN APPS: an old song's Red Clip AUv3 opens as the built-in Red Clip in the Efx Rack (same id, Dry/Wet, sound) |
| 53 | R BUILT-IN APPS: a 500 RACK AUv3's modules move into the Efx Rack in order |
| 54 | R GLOW: MODE must be a toggle with a different lever angle for COMP and LIMIT |
| 55 | R 500 PRESS: RMS detection must squeeze a square harder than a sine of equal peak (20.241152 vs 19.470016 dB) |
| 56 | R PERF: a settled send must add level × signal |
| 57 | R PERF: silent tracks' plug-ins sleep and the playing ones sound (31 of 36 asleep) |
| 58 | R FREEZE: the 1,000-track test's frozen tracks play without plug-ins (4 frozen, 28 of 32 asleep) |
| 59 | R MIXER SLOTS: dragged past the end lands last |
| 60 | R SLOT DROP: a full chain refuses, the plug-in stays home |
| 61 | R SLOT DROP: a Shift-drop in its own chain copies it there |
| 62 | R SLOT DROP: ⌘V with no picked slot adds at the end |
| 63 | R SLOT DROP: ⌘V is one undo step |
| 64 | R SLOT DROP: ⌘V onto a full chain is refused |
| 65 | R MIDI RECORD POINT: the choices are the input and after each MIDI FX, in chain order |
| 66 | R MIDI RECORD POINT: Record MIDI to Track Here on ARP |
| 67 | R COPY DRAG: a channel strip Shift-dragged onto another track must copy its plug-ins and settings |
