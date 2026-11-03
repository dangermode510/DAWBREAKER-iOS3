# DAWBREAKER code guide (read this first)

DAWBREAKER is an iPad DAW written in Swift and SwiftUI. Each file does one job.

## The files

| File | What it does |
|---|---|
| `DAWBREAKERApp.swift` | App start. Creates the four long-lived objects once: engine, store, session, display clock. |
| `Catalog/ParameterMap.swift` | **The one parameter map.** `ParameterID`, `ParameterSpec` (range, default, unit, taper, formatting), `Gain` helpers. Knobs, labels, MIDI, presets and DSP all read from here. |
| `Catalog/EffectCatalog.swift` | Every loadable rack effect (`ProcessorDescriptor`), the browser's planned list, and the TRIM module's DSP. |
| `Model/Project.swift` | The project value: tracks, buses, master, racks, slots, chain presets. All the rules about what a valid project is (eight slots, stable instance IDs). |
| `Model/Plugins.swift` | `PluginSource` (internal module or AUv3), `AUv3Component`, the instrument slot and the green MIDI FX chain. |
| `Model/FXClipboard.swift` | Copy / Paste a plug-in slot (with its state) or a send onto another track; kinds never cross. |
| `Model/ProjectStore.swift` | Files: save, open, autosave, recovery, chain presets. `UndoHistory`. |
| `Model/Session.swift` | The edit funnel. Every change goes through here: undo, project value, engine hand-off, autosave, the small observable boxes views watch (`ChannelLive`, `ParameterLive`). |
| `Engine/AudioProcessor.swift` | What a rack effect looks like to the engine, and `SmoothedValue`. |
| `Engine/AudioGraph.swift` | The realtime graph: `ChannelNode`, `SlotNode`, `GraphSnapshot` and its `render`. |
| `Engine/AudioEngine.swift` | iOS audio, the snapshot hand-over, the parameter mailbox, the transport, telemetry publishing. |
| `Engine/RealtimeLock.swift` | The audio-safe lock, fixed sample buffers, the integer sample delay. |
| `Engine/AUv3Host.swift` | Loads an AUv3 and drives its render block from our graph; `AUv3EffectProcessor` for rack slots. |
| `Engine/PluginRegistry.swift` | Scans the AUv3s installed on the iPad, grouped by company. |
| `Engine/MIDIInput.swift` | CoreMIDI keyboards → a ring the audio thread drains every block. |
| `Engine/AudioAnalysis.swift` | Pitch (YIN), tempo (onset autocorrelation) and key (chroma) detection. Pure functions, never on the audio thread. |
| `Engine/LiveInputAnalyzer.swift` | Live note / cents / tempo of the incoming audio: input-callback tap → background queue → Inspector readout. |
| `Engine/TimeStretch.swift` | Offline time-stretch (pitch kept) into a new file, for Match Track Tempo. |
| `Engine/AudioToMIDI.swift` | Extract Notes (polyphonic) and Extract Drums (onsets → GM kick/snare/hats). |
| `Engine/StemSeparator.swift` | Drums / bass / vocals / other split, streamed to four WAVs. |
| `Model/AudioExtraction.swift` | Region menu › Audio: runs those in the background, places the new tracks, shows progress. |
| `Model/ClipAnalysis.swift` | Region menu: Match Track Tempo, Track Match, Key Detect, Detect and Match. |
| `Model/RegionSelection.swift` | Tracks area drag-select (the Pointer's rubber band) and the multi-region edits it enables: group move / ⌥-copy / trim, Cut / Copy / Paste / Delete of the selection. |
| `Engine/Telemetry.swift` | The structs the audio thread fills and the screen reads. |
| `UI/DisplayClock.swift` | The one display link; meter ballistics (`ChannelMeter`, `ModuleMeter`). |
| `UI/Palette.swift` | **The colour palettes** (Studio Black, Graphite, Midnight Blue): semantic roles, `PaletteStore` (saved choice), `@PaletteWatch`, `.paletteScene()`, the Settings › Appearance picker. Rules in `docs/DESIGN_RULES.md`. |
| `UI/DAWMenu.swift` | **App-drawn menus**: the app's `Menu` (replaces SwiftUI's), `.dawContextMenu` (touch-and-hold / right-click), `MenuCheckedLabel`, `.dawMenuClip()`, the panel and its presenter per scene. |
| `UI/Hardware.swift` | Colors (surface roles come from the palette; `Hardware.Art` is fixed for plug-in artwork) and the control family: knob, long fader, LED ladder, VU, switches, keys, Dry/Wet slider. |
| `UI/RootView.swift` | Shell: transport bar, page switcher, bottom rail, page placeholders, audio settings. |
| `UI/MixerView.swift` | The console: strips, master, add-track, track inspector. |
| `UI/RackDrawerView.swift` | The per-track rack drawer, module frame, TRIM face. |
| `UI/EffectBrowserView.swift` | The plug-in lists (INTERNAL / EXTERNAL by company), the slot browser sheet and the left BROWSER panel. |
| `UI/PluginWindowView.swift` | An AUv3's own view, in a sheet. |
| `UI/Shortcuts.swift` | The keyboard-shortcut table, the hidden key layer, the list in Settings. |
| `Stock/StockPlugins.swift` | The built-in plug-in layer: `StockInstance`, `StockInstrument`, the catalog. |
| `Stock/RedClipStock.swift`, `ConsoleEStock.swift`, `MS26Stock.swift`, `BreakBossStock.swift` | Each app as a built-in: DSP driven from the engine, face in the plug-in window, state with the project. |
| `Stock/PrismEQStock.swift`, `Engine/PrismEQDSP.swift`, `UI/PrismEQFace.swift` | PRISM EQ, the stock 24-band parametric / dynamic EQ: model + state, real-time DSP, spectrum face. |
| `Stock/<Name>/` | The app's own sources, ported by `tools/port_app.py`; `PORT_NOTES.md` lists the renamed names. Do not edit these by hand: fix in the app's repo and re-run the port. |
| `Editors/PianoRoll/` | CPTP's piano roll, ported file for file. |
| `Editors/AudioEditorView.swift`, `Model/AudioEditing.swift` | The audio editor (E on an audio track): waveform view, tools, Select mode, Selection / Functions menus; its commands go through the session's edit funnel. |
| `Model/AudioTakesChords.swift`, `Engine/ChordDetection.swift` | Take folders (pack, choose take, comp, unpack, flatten) and chord detection / chord track for audio regions. |
| `Tests/SelfTest.swift` | Checks the core rules at launch in debug builds. |

## The rules that keep it fast and honest

1. **The audio thread never waits.** `AudioEngine.render` only *tries* locks. It never
   allocates, prints, or reads `@Published` values. Nodes it uses are released on the main
   thread (`retired`), never on the audio thread.
2. **Structure vs. value.** A structural change (add, remove, reorder, rename) builds a new
   `GraphSnapshot`. A value change (knob, fader) is a mailbox message. Never mutate a node
   the audio thread is using from the main thread; post a message.
3. **One parameter map.** No control, preset or DSP invents its own range or unit. Add a
   `ParameterSpec` and everything else follows.
4. **Small views watch small objects.** A strip watches its `ChannelLive`; a knob watches its
   `ParameterLive`; a meter watches its `ChannelMeter`. Never put `@ObservedObject var
   session` on a big view.
5. **Meters show measurements.** Nothing animates from a timer or a loop. Silence shows the
   floor. Peaks are maxima since the last publish, so a one-block hit is never missed.
6. **Eight slots per track, start empty.** `Rack` enforces it; `SelfTest` checks it. RACK is
   a button on every strip, never a page.
7. **Say what is not built.** Placeholders are labelled. Unbuilt effects are greyed. The
   matrix in `docs/STATUS.md` is the truth.

## Before you change anything

- Lock the approved layout (Design/Reference/01). Do not move controls or add navigation.
- Colours: app-owned surfaces, text and selection come from palette roles (`Hardware.surround`, `.panel`, `.popover`, `.control`, `.rail`, `.accent`, `.textPrimary`…), never literal greys. Each new view gets `@PaletteWatch() private var paletteWatch: ColorPalette`; each sheet / popover / cover / new window gets `.paletteScene()`. See `docs/DESIGN_RULES.md` › Colour palettes.
- Keep DSP, UI, MIDI, presets, sequencer and routing in their own files.
- A change to a working feature needs a self-test line or a manual check noted in
  `docs/STATUS.md`.
- Never upload to TestFlight or the App Store without Tyrone's explicit approval.
