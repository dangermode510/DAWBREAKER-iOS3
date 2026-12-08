// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Get Started: the words
//
// Every written step of the tour (Model/GetStarted.swift), chapter by chapter, plus a line on
// how to use each stock plug-in and each 500-series folder. A stock plug-in or folder added to
// the catalogs needs its line here: the self-test (R GET STARTED) names any that are missing.
// Plain feature notes: what a thing is, where it is, how to use it.

enum GetStartedText {
    private typealias S = TourStep

    /// The written steps that open a chapter.
    static func written(_ chapter: TourChapter) -> [TourStep] {
        switch chapter {
        case .welcome: return welcome
        case .screen: return screen
        case .tracks: return tracks
        case .recording: return recording
        case .editors: return editors
        case .plugins: return plugins
        case .instruments: return [S(id: "instruments.intro", chapter: .instruments, title: "The stock instruments",
            text: "Every instrument below is built in and plays on a MIDI track. Each step says what it is and how to play it; Try it adds a new track with that instrument, selected, with its card in Quick Track. Tap the card's name row to open its own panel. Play it from Play Surfaces (P), a MIDI keyboard or musical typing (⌘T).",
            spot: .pluginsKey, panels: .plugins, keys: "B")]
        case .midiFX: return [S(id: "midifx.intro", chapter: .midiFX, title: "The stock MIDI FX",
            text: "MIDI FX change the notes before they reach the instrument: arpeggios, chords, repeats, random feel, transposing. They sit left of the instrument card in Quick Track and run top to bottom. Select a MIDI track first, then Try it adds the MIDI FX to it.",
            spot: .pluginsWindow, panels: .plugins, keys: "B")]
        case .audioFX: return [S(id: "audiofx.intro", chapter: .audioFX, title: "The stock Audio FX",
            text: "Audio FX process the sound of a track, an aux or the master. They sit right of the instrument card in Quick Track; there is no limit on how many a track holds. Drag a card to change the order, Shift-drag to copy it to another track. Select a track first, then Try it adds the effect to it.",
            spot: .pluginsWindow, panels: .plugins, keys: "B")]
        case .rack: return rackIntro
        case .mixer: return mixer
        case .windows: return windows
        case .finish: return finish
        }
    }

    /// The written steps that close a chapter (after its plug-in steps).
    static func closing(_ chapter: TourChapter) -> [TourStep] {
        switch chapter {
        case .instruments: return [S(id: "instruments.more", chapter: .instruments, title: "AUv3 instruments and patches",
            text: "Instruments installed on the iPad as AUv3 are in Library › EXTERNAL › Instruments and in + › MIDI ••• › Patch / Instrument, grouped by company. Save a track's whole setup (instrument, MIDI FX, Audio FX, sends) with Save Patch in the track menu; it shows up in the Library under Instrument Patches.",
            spot: .libraryPanel, panels: .library, keys: "Y")]
        case .audioFX: return [S(id: "audiofx.more", chapter: .audioFX, title: "Presets, bypass and automation",
            text: "Every plug-in window has a PRESET key: load the factory presets, save your own, find them again in Library › Plug-in Presets. The power key on a card turns that plug-in off without losing its settings. Any knob can be automated: pick LATCH in the track's automation menu, play, and move the knob.",
            spot: .pluginsWindow, panels: .plugins)]
        default: return []
        }
    }

    // MARK: Welcome

    private static let welcome: [TourStep] = [
        S(id: "welcome.hello", chapter: .welcome, title: "Welcome to DAWBREAKER",
          text: "This walkthrough shows you around: the screen, how to record, edit and mix, and every stock instrument and effect. It takes a few minutes; you can stop at any time and pick it up again from Settings › General › Get Started or the project menu (tap the project name).",
          panels: .closed),
        S(id: "welcome.how", chapter: .welcome, title: "How this guide works",
          text: "Next and Back step through. The part of the screen each step talks about gets a ring, and the windows it needs open by themselves. Try it does the thing for you (it can be undone with ⌘Z). Use the chapter menu at the top left of this card to jump ahead. When you finish or tap End, your windows go back the way they were.",
          panels: .closed)
    ]

    // MARK: The screen

    private static let screen: [TourStep] = [
        S(id: "screen.layout", chapter: .screen, title: "The workspace",
          text: "The control bar runs along the top, the Tracks area fills the middle, and the bottom bar opens everything else. Windows stack under the Tracks area: Editors, Plug-ins and the Mixer, each with its own drag bar. The Library, Inspector and Fader slide in from the left.",
          spot: .tracksArea, panels: .closed),
        S(id: "screen.projects", chapter: .screen, title: "Project name and All Projects",
          text: "Tap ‹ or the name to save and go to the Projects page. Two-finger tap or right-click the name for the project menu: Save, New Project, All Projects, Export Mix, Immersive, Undo and Redo.",
          spot: .projects, panels: .closed, keys: "⌘N · ⌘O"),
        S(id: "screen.undo", chapter: .screen, title: "Undo and Redo",
          text: "Every edit can be undone, including plug-in knob moves and preset loads. The keys grey out when there is nothing to undo or redo.",
          spot: .undo, panels: .closed, keys: "⌘Z · Shift-⌘Z"),
        S(id: "screen.transport", chapter: .screen, title: "Transport",
          text: "Back a bar, go to the beginning, stop, play, record, Capture, forward a bar and Cycle. Space plays and stops from anywhere; Return goes to the beginning; , and . move a bar (with Shift, eight bars).",
          spot: .transport, panels: .closed, keys: "Space · Return · , ."),
        S(id: "screen.display", chapter: .screen, title: "The display",
          text: "Bars and beats, the song time, the tempo, the time signature and the key. Drag the tempo left or right to change it, or tap it for Tap Tempo. Tap the key to pick the project's key and scale; Scale Lock and Snap to Scale follow it. While you move any control the display shows its value.",
          spot: .display, panels: .closed),
        S(id: "screen.metronome", chapter: .screen, title: "Metronome and count-in",
          text: "Tap for the click; hold for the count-in length and the metronome options. A small lamp shows the count-in is on.",
          spot: .metronome, panels: .closed, keys: "K · Shift-K"),
        S(id: "screen.typing", chapter: .screen, title: "Musical typing",
          text: "With a hardware keyboard, musical typing turns the letter keys into a piano for the selected track. While it is on, plain letters play notes instead of running shortcuts. While the piano roll has the key focus ⌘T splits notes instead; its TYPING key turns typing on and off there.",
          spot: .typing, panels: .closed, keys: "⌘T"),
        S(id: "screen.settings", chapter: .screen, title: "Settings",
          text: "App Settings (audio devices, latency, MIDI, appearance, the keyboard shortcut list and the self-test) and Project Settings (tempo, metronome, recording) are here. Appearance picks the Spatial or Precision Dark look and its colours.",
          spot: .settings, panels: .closed, keys: "⌘,"),
        S(id: "screen.bottombar", chapter: .screen, title: "The bottom bar",
          text: "Left: Library, Inspector and Fader. Middle: Editors, Plug-ins and Mixer. Right: Play Surfaces. Each key opens or closes its window and stays lit while it is open. Every one has a key on the keyboard too.",
          spot: .editorsKey, panels: .closed, keys: "Y · I · V · E · B · X · P")
    ]

    // MARK: Tracks

    private static let tracks: [TourStep] = [
        S(id: "tracks.add", chapter: .tracks, title: "Add a track",
          text: "+ opens Create New Track: tap MIDI (a track that plays an instrument, MS26 to start), Audio (for microphones and audio files) or Sequencer (a drum machine with a lane per sound). Number of Tracks makes as many as you like at once; ••• on a card sets its options first (instrument or patch, input, kit, what opens afterwards). New tracks appear at the bottom, selected.",
          spot: .addTrack, panels: .closed, tryIt: .newInstrumentTrack),
        S(id: "tracks.headers", chapter: .tracks, title: "Track headers",
          text: "Tap a header to select the track. The green light turns a track off completely (no CPU), then Mute, Solo, Record Enable, Input Monitoring and Freeze. Touch and hold, then drag to move a track; pinch to change the height of every track. Two fingers up or down over the headers move the focus a track at a time.",
          spot: .trackHeaders, panels: .closed, keys: "M · S · ↑ ↓"),
        S(id: "tracks.menu", chapter: .tracks, title: "The track menu",
          text: "Two-finger tap or right-click a header for its menu: rename, colour, duplicate, delete, Turn Track Off, Freeze, Save Patch, and Create Folder Stack or Summing Stack from the selected tracks. A Folder Stack groups tracks; a Summing Stack also mixes them into one channel that can take effects and sends.",
          spot: .trackHeaders, panels: .closed),
        S(id: "tracks.functions", chapter: .tracks, title: "Function buttons",
          text: "The row over the tracks: header size, regions or automation view, Select (taps add tracks and regions to the selection), then the tools: Pointer, Pencil, Paint, Trim, Loop, Scissors and Stretch. Then the file menu, Snap, Snap to Scale and Follow Playhead.",
          spot: .functionButtons, panels: .closed),
        S(id: "tracks.pie", chapter: .tracks, title: "The tool pie",
          text: "Hold ⌥ (Option) and the tool pie opens at the pointer; let go over a tool and it becomes the ⌘ tool, used while ⌘ is held. Without a keyboard, touch and hold with two fingers to open it and pick the main tool.",
          spot: .functionButtons, panels: .closed, keys: "⌥"),
        S(id: "tracks.regions", chapter: .tracks, title: "Regions",
          text: "Drag a region to move it, drag its edges to trim, Shift-drag to copy (Shift let go first moves it instead). Loop repeats it, Scissors splits it, Stretch fits it to a new length. Two-finger tap or right-click a region for its menu: rename, take folders, quantize, Bounce in Place and more.",
          spot: .tracksArea, panels: .closed, keys: "⌘X · ⌘C · ⌘V · Delete"),
        S(id: "tracks.ruler", chapter: .tracks, title: "Ruler, Cycle and Label Punch",
          text: "Drag the ruler to move the playhead. Tap the cycle row to turn Cycle on; drag its ends to set the loop, drag the middle to move it. Label Punch (Shift-C, or two-finger tap the Cycle key) adds a red row under the bar numbers: recording only happens between its ends.",
          spot: .ruler, panels: .closed, keys: "C · Shift-C"),
        S(id: "tracks.zoom", chapter: .tracks, title: "Zoom and scroll",
          text: "Pinch sideways over the lanes to zoom in time; two fingers (or a trackpad) scroll. The snap follows the zoom when it is set to Line. Shift-V hides the pop-up windows (plug-ins, FX rack, Step Sequencer, Strum & Expression) so you can see the editor, mixer and Play Surfaces under them; press it again to bring them back.",
          spot: .tracksArea, panels: .closed, keys: "Shift-V"),
        S(id: "tracks.automation", chapter: .tracks, title: "Automation",
          text: "The automation key shows a lane under each track. Pick a parameter (volume, pan, sends or any plug-in knob), then draw points with the Pencil, or set the track to LATCH, play and move the control. READ plays the lane back.",
          spot: .functionButtons, panels: .closed),
        S(id: "tracks.freeze", chapter: .tracks, title: "Freeze",
          text: "❄ in a header renders the track to audio so its plug-ins stop using CPU; tap again to unfreeze and edit it. With several tracks selected, ❄ freezes them all.",
          spot: .trackHeaders, panels: .closed)
    ]

    // MARK: Recording

    private static let recording: [TourStep] = [
        S(id: "recording.arm", chapter: .recording, title: "Arm and record",
          text: "Turn on Record Enable (R) in a track's header, then press Record. Audio tracks record the input; MIDI tracks record a keyboard, Play Surfaces or musical typing. The count-in, if on, plays first.",
          spot: .record, panels: .closed, keys: "R"),
        S(id: "recording.monitor", chapter: .recording, title: "Hearing yourself",
          text: "Input Monitoring (I in the header) lets you hear the input through the track's effects. Low Latency Mode keeps the delay short while you monitor by bypassing slow plug-ins. If a microphone howls, monitoring mutes and asks before turning back on.",
          spot: .trackHeaders, panels: .closed),
        S(id: "recording.cycle", chapter: .recording, title: "Recording in a cycle",
          text: "With Cycle on, every pass is its own take. Audio passes and MIDI passes are packed into a take folder: two-finger tap or right-click the region to pick a take, step through them, delete one or flatten the folder.",
          spot: .cycle, panels: .closed, keys: "C"),
        S(id: "recording.capture", chapter: .recording, title: "Capture",
          text: "Played something great without recording? Capture keeps what you just played, MIDI and audio, and turns it into a region. It lights up when there is something to capture.",
          spot: .capture, panels: .closed, keys: "Shift-R"),
        S(id: "recording.playsurface", chapter: .recording, title: "Play Surfaces",
          text: "An on-screen keyboard for the selected MIDI track. Its Scale Lock row keeps every note in the project's key: Map to Whites puts the scale on the white keys, Reject Out mutes notes outside it. A MIDI keyboard plugged in works the same way.",
          spot: .playSurfaceWindow, panels: .playSurface, keys: "P")
    ]

    // MARK: Editors

    private static let editors: [TourStep] = [
        S(id: "editors.open", chapter: .editors, title: "The Editors window",
          text: "Editors opens the editor for the selected track: the Piano Roll for a MIDI track, the Audio Editor for an audio track; select a region to edit it there. The drag bar resizes it; the grabber makes it full screen.",
          spot: .editorWindow, panels: .editor, keys: "E"),
        S(id: "editors.roll", chapter: .editors, title: "Piano Roll",
          text: "Tap with the Pencil to add a note, drag to move, drag an end to change its length (⌥⇧-drag an end: every selected note ends on that grid line). Paint draws a note on every snap step you pass. Arrows step and transpose (Shift: octaves); ⌥↑ / ⌥↓ pick chord tops or bottoms; ⌘Q quantizes; ⇧I flips the selection, in key; \\ trims overlaps, ⇧\\ extends ends to the next chord; ⌘T splits at the playhead, ⌘J joins, ⌃M mutes (faint, silent), ⌘R repeats the selection after itself.",
          spot: .editorWindow, panels: .editor, keys: "⌘Q · ⌘A · ⇧I · \\ · ⌘T · ⌘J · ⌃M · ⌘R"),
        S(id: "editors.velocity", chapter: .editors, title: "Velocity, Strum and Expression",
          text: "Open the velocity lane under the notes to draw how hard each note plays. ⌘S opens Strum & Expression: strum chords, add flams and shape velocity, previewed live; Accept keeps it as one undo step.",
          spot: .editorWindow, panels: .editor, keys: "⌘S"),
        S(id: "editors.audio", chapter: .editors, title: "Audio Editor",
          text: "Trim, split and move audio regions, pick takes, and stretch audio in time. Pitch notes detected in a vocal can be corrected note by note in the PITCHLINE or TUNE note editor.",
          spot: .editorWindow, panels: .editor),
        S(id: "editors.sequencer", chapter: .editors, title: "Step Sequencer",
          text: "+ › Step Sequencer makes a drum machine: one lane per sound, each lane its own track inside a stack. Tap pads to light steps, drag along a lane to paint, pull down on a pad for 2 to 8 repeats. The window opens on 2 bars; stretch it wider for all 4. Drop a Library sound on a lane's header to swap it. Lanes that are on loop the pattern in the cycle, window open or closed; PIANO ROLL (or a lane's ROLL) makes each lane's clip at the cycle's first bar on its own track and turns those lanes off; back on, UPDATE or NEW.",
          spot: .tracksArea, panels: .closed, tryIt: .newStepSequencer),
        S(id: "editors.sequencer2", chapter: .editors, title: "Patterns, swing and velocity",
          text: "STEPS sets 16, 32 or 64 steps. PATTERN fills the lanes with a beat for the kit, SWING plays the off-beat sixteenths late, HUMANIZE adds small changes to timing and velocity, QUANTIZE puts them back on the grid. The velocity lane under the pads shows the picked lane's velocities: drag to draw them, RANDOMIZE gives every lit step a new one. E on the sequencer's main track opens and closes its window.",
          spot: .tracksArea, panels: .closed, keys: "E")
    ]

    // MARK: Plug-ins and Library

    private static let plugins: [TourStep] = [
        S(id: "plugins.quick", chapter: .plugins, title: "Quick Track",
          text: "Plug-ins (B) shows the selected track's chain as cards, left to right: MIDI FX, the instrument, Audio FX, then the Efx Rack and the sends. + on a card picks a plug-in. Tap a card's name row to open the plug-in in its own window. Hold and drag a card to reorder; Shift-drag copies it to another track.",
          spot: .pluginsWindow, panels: .plugins, keys: "B"),
        S(id: "plugins.windows", chapter: .plugins, title: "Plug-in windows",
          text: "Each plug-in opens in its own window. Move it by the title bar, resize it from the edges, make it full screen with ⤢. Only the focused track's windows show, so moving to another track swaps them. HIDE tucks every window to the edges of the screen; tap a tab to bring them back.",
          spot: .pluginsWindow, panels: .plugins, keys: "⌘W"),
        S(id: "plugins.library", chapter: .plugins, title: "The Library",
          text: "Everything you can load. INTERNAL at the top holds Danger Audio's Instruments, MIDI FX and Audio FX (the 500-series modules too); EXTERNAL holds the AUv3s on this iPad by company. Under them: Instrument, Audio and Track Stack Patches, Plug-in Presets, Samples, Sample Folders, Loops, MIDI Files and Favorites. Search finds anything by name or kind. Tap an item to load it on the selected track, or drag it onto a track.",
          spot: .libraryPanel, panels: .library, keys: "Y"),
        S(id: "plugins.files", chapter: .plugins, title: "Your own sounds",
          text: "Import loops and samples from the Files app, or link a whole folder under Sample Folders. iCloud files download first; the app keeps working meanwhile. Every sample loads with its root note on C3.",
          spot: .libraryPanel, panels: .library),
        S(id: "plugins.inspector", chapter: .plugins, title: "The Inspector",
          text: "The selected track's settings in three tabs: Track, Sends and Output, plus its automation mode. It edits the focused track, the first one you selected.",
          spot: .inspectorPanel, panels: .inspector, keys: "I"),
        S(id: "plugins.fader", chapter: .plugins, title: "The Fader",
          text: "A full channel strip for the selected track beside the Tracks area: volume, pan, meters and its plug-in slots, without opening the Mixer.",
          spot: .faderPanel, panels: .fader, keys: "V")
    ]

    // MARK: 500-series Efx Rack

    private static let rackIntro: [TourStep] = [
        S(id: "rack.intro", chapter: .rack, title: "The Efx Rack",
          text: "Every track, aux and the master has an Efx Rack: eight bays for 500-series modules, each drawn as real hardware. Open it from the Efx Rack card in Quick Track or EFX RACK on a mixer strip. It can float as a window or dock at the bottom.",
          spot: .pluginsWindow, panels: .plugins, tryIt: .openEfxRack),
        S(id: "rack.use", chapter: .rack, title: "Using the rack",
          text: "Tap an empty bay to pick a module. Each unit's bar has IN (on or bypassed), A/B (compare two settings) and a Dry/Wet slider. Hold a unit's bar and drag to reorder; Shift-drag copies it to another track. Save the whole rack as a chain and recall it on any track.",
          spot: .pluginsWindow, panels: .plugins),
        S(id: "rack.folders", chapter: .rack, title: "The modules",
          text: "The next steps go through every 500-series folder and the modules in it. Select a track, then tap a module to put it in that track's rack and see its face.",
          spot: .pluginsWindow, panels: .plugins)
    ]

    // MARK: Mixer and routing

    private static let mixer: [TourStep] = [
        S(id: "mixer.open", chapter: .mixer, title: "The Mixer",
          text: "One strip per track, then the auxes and the master. Each strip: plug-in slots, sends, the Console section, pan, the fader, meters, Mute, Solo, Input Monitoring and Record. ← and → step through strips when the Mixer has the key focus.",
          spot: .mixerWindow, panels: .mixer, keys: "X"),
        S(id: "mixer.sends", chapter: .mixer, title: "Sends and auxes",
          text: "A send copies a track's sound to an aux, usually for a shared reverb or delay. Tap a send slot and pick a bus, or Create New Bus. The ring shows the send's position: green after pan (the default), blue after the fader, blue with a line before the fader. There is no limit on sends or auxes; auxes can send to other auxes.",
          spot: .mixerWindow, panels: .mixer, tryIt: .newAux),
        S(id: "mixer.output", chapter: .mixer, title: "Outputs and stacks",
          text: "A strip's output goes to the Stereo Out, a bus, or nowhere. Summing Stacks mix their tracks into the stack's own strip, and Folder Stacks show as folders you can open and close in the Mixer just like in the Tracks area.",
          spot: .mixerWindow, panels: .mixer),
        S(id: "mixer.console", chapter: .mixer, title: "The Console section",
          text: "Every channel has a built-in console strip (EQ, gate and compressor). It starts off; turn it on with its ON key and fold it away when you don't need it.",
          spot: .mixerWindow, panels: .mixer),
        S(id: "mixer.master", chapter: .mixer, title: "The master",
          text: "The Stereo Out strip is the whole mix. In Quick Track its row has a Mastering card that adds the MASTER module (glue, width, air and limiter) to its Efx Rack. Add a Stereo Out track from + to automate the master.",
          spot: .mixerWindow, panels: .mixer),
        S(id: "mixer.copy", chapter: .mixer, title: "Copying strips",
          text: "The strip menu has Copy Channel Strip Setting and Paste; Shift-drag a strip onto another track to copy its whole chain. Plug-ins copy with ⌘C and paste with ⌘V onto the selected track.",
          spot: .mixerWindow, panels: .mixer, keys: "⌘C · ⌘V")
    ]

    // MARK: Windows and keys

    private static let windows: [TourStep] = [
        S(id: "windows.docks", chapter: .windows, title: "Stacking windows",
          text: "Editors, Plug-ins and the Mixer can all be open at once, stacked under the Tracks area, which always keeps the focused track in view. Drag a bar to trade height between two windows; double-tap it or ✕ to close; the grabber makes a window full screen.",
          spot: .tracksArea, panels: [.editor, .mixer]),
        S(id: "windows.focus", chapter: .windows, title: "Key focus",
          text: "With more than one window open, one has the key focus (a thin border). Tab moves it to the next window, Shift-Tab back; a tap in a window gives it the focus. The arrow keys work in that window: tracks and regions, notes, or mixer strips.",
          spot: .tracksArea, panels: [.editor, .mixer], keys: "Tab · Shift-Tab"),
        S(id: "windows.nudge", chapter: .windows, title: "Nudge",
          text: "In the Piano Roll, Shift-← and Shift-→ nudge the selected notes by the Nudge Value; set it from the note menu (Set Nudge Value).",
          spot: .editorWindow, panels: [.editor, .mixer], keys: "Shift-← →"),
        S(id: "windows.learn", chapter: .windows, title: "MIDI controllers",
          text: "⌘L starts Learn MIDI: move a control on screen, then a knob or fader on your controller, and they are linked. ⌘L again ends it. Settings › MIDI lists the connected keyboards and controllers.",
          spot: .settings, panels: .closed, keys: "⌘L"),
        S(id: "windows.shortcuts", chapter: .windows, title: "Every shortcut",
          text: "Settings › General › Keyboard Shortcuts lists every key command, grouped by what it does.",
          spot: .settings, panels: .closed, keys: "⌘,")
    ]

    // MARK: Projects and export

    private static let finish: [TourStep] = [
        S(id: "finish.projects", chapter: .finish, title: "Projects",
          text: "The Projects page shows every song as a tape. Open, dub, rename, duplicate or delete a tape, or start a NEW TAPE. Projects save as you work; Shift-⌘S saves now.",
          spot: .projects, panels: .closed, keys: "Shift-⌘S"),
        S(id: "finish.export", chapter: .finish, title: "Export Mix",
          text: "Project menu › Export Mix renders the song to WAV, MP3 and other formats, then opens the share sheet. Immersive mixes have their own panner and export from the same menu.",
          spot: .projects, panels: .closed),
        S(id: "finish.done", chapter: .finish, title: "You're ready",
          text: "That's the tour. Bring it back any time from Settings › General › Get Started or the project menu, and check Settings › General › This Build for what is new in each version. Now make something.",
          spot: .settings, panels: .closed)
    ]

    // MARK: Stock plug-ins (typeID → how to use it)

    static let pluginTips: [String: String] = [
        // Instruments
        "danger.ms26": "Two oscillators, the two filters with their peak and cutoff, envelopes and the modulation section, laid out like the hardware. Start from a factory patch in its patch list or Library › Plug-in Presets, then turn the filter knobs while you play.",
        "danger.quicksampler": "Drop a sample on its card or panel, or pick one from the Library. Classic plays it across the keys, One Shot plays it whole on every note, Slice cuts it at its hits, Recorder records a new one. Drag the markers on the waveform; two fingers zoom.",
        "danger.spectra": "Two sources, each a wavetable, additive, spectral or cloud engine. MORPH blends between them, with its own envelope and LFO, before the filter. Slow morphs make moving pads; fast ones make plucks and textures. SYNC keys lock the LFO, the MORPH LFO and the MOD ENVELOPE to note values at the song tempo.",
        "danger.grain": "Load a sample, then play it back as grains. POSITION picks where in the sample, SIZE and DENSITY set the grains, SCATTER spreads pitch, position and stereo. Classic plays the sample straight; Warp holds its timing as you play other notes.",
        "danger.volt": "A classic subtractive synth. Pick an ENGINE (analog, sync, table or FM), shape the two oscillators, then the FILTER with its envelope and key tracking. Great for basses, leads and stabs.",
        "danger.vector": "Three oscillators mixed by the vector pad: VECTOR MOTION moves the mix on its own. Two filters, in series or parallel, and two LFOs. Good for evolving pads and keys.",
        "danger.breakboss": "A drum machine with 12 pads, its kits, patterns, a sampler and an 808. Pick a KIT and a PATTERN on its face and press PLAY, or play the pads: MIDI notes C3 to B3 (pad 1 on C3), the keys Z X C V, A S D F, Q W E R on a keyboard, the 808 on its keys from C4 up. Drag a sound from the Library onto a pad to load it there.",
        "danger.chamber": "A string ensemble. Pick a SECTION, set how many players and how wide they sit. The EXPRESSION source picks what drives the dynamics; keyswitches change articulation while you play.",
        "danger.hornline": "Brass and saxophones with falls, doits and scoops. Pick the INSTRUMENT and players, then breath, growl and the mute. Keyswitches pick the articulation.",
        // MIDI FX
        "danger.arpstock": "The stock ARPEGGIATOR: hold a chord and it plays the notes one at a time, locked to the song. Tap a RATE, pick the ORDER, spread it over OCTAVES, set the GATE length, and LATCH keeps it going after you let go while the song plays.",
        "danger.chord": "One key plays a whole chord. Set the chord's notes once; every key you play then plays that shape from its own root.",
        "danger.control": "An LFO that sends a MIDI controller (for example the mod wheel) in time with the song, to move any instrument control that listens to it.",
        "danger.repeat": "Repeats each note at a rate synced to the tempo: rolls, ratchets and stutters, great on hi-hats.",
        "danger.groove": "Adds small random changes to timing, velocity and whether notes play at all, so parts sound less mechanical.",
        "danger.keymap": "Transposes the notes and snaps them to a scale, so anything you play stays in key.",
        "danger.velocity": "Scales, curves and limits velocity: make soft playing louder, even out a part, or cap the loudest notes.",
        "danger.remap": "Turns one MIDI controller into another, with an offset and scale: send a knob that moves the mod wheel to the controller your instrument listens to.",
        // Audio FX
        "danger.consoleechannel": "A full console channel strip with input gain, filters, compressor, gate or expander, four-band EQ and fader. Enable each section as needed and set its controls for the material on this track.",
        "danger.series500": "An eight-bay modular insert for the original 500-series processors. Open its face, choose modules in the bays, and change their order to build a custom chain; the insert stays optional on each track.",
        "danger.prismeq": "Add bands on the display and drag them; each band can be dynamic (it moves with the level) or spectral. Natural or linear phase, EQ Match from a reference, Sketch to draw a curve, and an analyzer behind it all.",
        "danger.downshift": "Half-time and slower: 1.5×, 2× or 4×, locked to the tempo. It can split the sound into bands so the lows stay put while the rest drops.",
        "danger.truephase": "Eight bands with no phase shift at all, for mastering and for parallel tracks that must stay lined up. Turn a band on, then set its frequency, gain and width.",
        "danger.mirror": "Learn the tone of a reference track, then the curve shapes your track toward it. AMOUNT sets how far, SMOOTH evens out the curve, the limits keep the extremes alone.",
        "danger.quadpress": "Four bands, each with its own compressor or expander. Set the crossovers, then control each band separately: tame a boomy low end without touching the vocal.",
        "danger.halo": "An algorithmic reverb whose decay can be set per frequency: short lows and long, bright highs, or the other way round. Use it on an aux with a send.",
        "danger.tapgrid": "A delay with up to 26 taps, each with its own tone, pitch and pan, synced to the tempo. Draw rhythms in the taps and add FEEDBACK for echoes.",
        "danger.offset": "Delays the left and right channels separately by a few samples, flips phase and swaps sides: fix timing between mics or widen a sound.",
        "danger.mangle": "Drive, filter, squash and thump in one box: start subtle for warmth, push it for destroyed drums.",
        "danger.finisher": "A mastering suite on five pages. ASSIST listens to the loudest part of the song and sets EQ, glue and loudness; IMPORT REFERENCE (or drop one on it) to match a finished record. DYNAMICS is a four-band compressor and limiter, EXCITER adds harmonics per band, IMAGER sets the width per band, adds width to mono sound with STEREOIZE (DELAY sets how wide, MODE I or II the character) and shows the stereo image live (POLAR SAMPLE, POLAR LEVEL or LISSAJOUS), the correlation over time, and the WIDTH SPECTRUM: how wide the sound is at each frequency, a flat line where it is mono. Drag the lines on the spectrum to move the crossovers, and use each band's ON and SOLO. MAXIMIZER sets the loudness: drag THRESHOLD and CEILING, pick a MODE, let each side limit on its own with STEREO INDEPENDENCE (TRANSIENT for attacks, SUSTAIN for held sound), and LOCK TO TARGET holds the short-term loudness on your TARGET. GAIN MATCH makes the bypass comparison fair.",
        "danger.pitchline": "Live pitch correction with about half a millisecond of delay, so you can sing through it. Set the key, SPEED and AMOUNT, keep vibrato, or open NOTES to correct each note by hand.",
        "danger.dust": "Turns the track into a cloud of short grains. POSITION says how far back they read (or where in an imported sound), SIZE and DENSITY how long and how many; FREEZE holds what is there. PITCH, VOICES and CHORD play the cloud as a chord; MOTION records your turns of POSITION and plays them back in time.",
        "danger.motionpad": "Hold a finger on the pad to play an effect; move it to play its two controls, let go and it returns. Pick a MODE: FILTER, ECHO, REPEAT, STUTTER, TAPE STOP, or DUB and BREAKDOWN, which play two at once. HOLD keeps it on; GESTURE RECORD keeps your moves and PLAY plays them back in time.",
        "danger.memory": "Wears the sound like old tape, records and radios. Each module has its own ON key: TAPE (drive and tone), WOW and FLUTTER (slow and fast pitch wobble), DRIFT (a slow wander), STEREO (worn sides), DROPOUTS, DUST (crackle and hiss) and RADIO (a narrow band you can TUNE).",
        "danger.afterlife": "A reverb for big spaces and strange tails. SIZE and DECAY set the space; SHIMMER pitches each pass up or down; FREEZE holds the tail for as long as it is on; REVERSE plays it backwards so it swells. DECAY SHAPE gates, swells or ducks the wet around what you play.",
        "danger.impact": "Shapes the hits of drums in three bands. ATTACK lifts or softens the start of each hit, SUSTAIN lifts or pulls down what rings after it; LOW X and HIGH X set where the bands split. PUNCH adds weight to the low end's hits, SATURATE blends in a driven copy, AUTO GAIN keeps the level steady.",
        "danger.pulsecurve": "Moves volume, pan, a filter and pitch with curves you draw over one cycle. Pick a lane on the screen, drag its points, bend the segments by their round handles, or start from a SHAPE (DUCK and PUMP for sidechain-style pumping). TRIGGER sets what starts each cycle: the song's beat, a hit in the audio, a MIDI note or the sidechain key; ONE SHOT plays it once per trigger.",
        "danger.resonance": "Makes whatever plays ring in chosen notes. Pick a MODE: a SCALE or CHORD from ROOT, or ROOT's overtones (HARMONIC, or stretched like a bell with INHARMONIC). DECAY sets how long they ring, DAMPING shortens the high ones; EXCITE shapes what drives them (TRANSIENTS: only the hits), WIDTH spreads the notes across the stereo field.",
        "danger.scorch": "Saturates the sound in four bands, each with its own curve: TAPE rounds, TUBE adds the warm 2nd harmonic, CLIP flattens and brightens, FOLD folds the wave into new overtones. Drag the dashed lines to move where the bands split; DRIVE pushes a band harder (its level stays put), LEVEL trims it after, SOLO hears it alone.",
        "danger.spectralpress": "A compressor for every frequency on its own: only what is loud at that pitch is pressed, the rest stays put. THRESHOLD sets where it starts (TILT slopes it across the range), RATIO how hard, RANGE how far at most; UP lifts the quiet frequencies instead. FOCUS keeps it to LOW…HIGH, SMOOTHING makes it rounder, DELTA plays what it takes away.",
        "danger.lockstep": "Lines this track up with another that hears the same sound (two microphones on a drum, a bass's DI and its amp). Pick that track in the KEY menu, play a part where both sound and press ANALYZE: it sets DELAY (this track earlier or later, up to 10 ms), INVERT and ROTATE (a phase turn for what a delay can't match). SUM shows live how well the two add up; every setting stays yours to change.",
        "danger.hush": "Cleans up a voice. DENOISE takes out steady noise under it (hiss, hum, air conditioning, room tone): ADAPTIVE follows the noise as it changes; LEARN listens to the noise played alone, FIXED then uses what it heard. SENSITIVITY moves how much counts as noise. DEREVERB takes out the room's tail: set ROOM DECAY to the room, EARLY keeps the first reflections. LISTEN REMOVED plays only what is taken out, to hear that nothing of the voice goes.",
        "danger.phantom": "Works on the sound's spectrum. FREEZE holds the moment you press it as a drone; DECAY leaves a trail that keeps the pitches; SMEAR blurs tones into bands; HARMONICS keeps only the tones (+) or only the noise (−); PITCH moves it all by up to two octaves; ATMOSPHERE makes it wide and airy. RESOLUTION trades attack for pitch detail.",
        "danger.fracture": "Plays glitches on the beat: pick a move (REPEAT, STUTTER, REVERSE, SCRATCH, TAPE STOP, PITCH UP or DOWN, FILTER) and paint it on the steps. CHANCE sets how often each step plays, RATCHET repeats it inside the step, VARIATION swaps in other moves now and then. Four patterns, A to D, to switch between or automate.",
        "danger.shapeshift": "Moves a sung voice's pitch and its formants apart: PITCH and FINE change the note, FORMANT the size and character of the voice. DOUBLE adds two copies left and right; turn on VOICE 1 to 4 for harmonies that follow the key. LIVE is for singing through it, MIX for the mix.",
        "danger.supersampler": "Real sample-rate reduction, bit reduction and drive in one box. Turn RATE down for older, darker, aliased sound; turn on BITS and lower the depth for grit; DRIVE adds weight. ORDER changes which stage hits first, the filters shape before and after, and GAIN MATCH keeps the level steady while you push it.",
        "danger.defuse": "Finds harsh rings and boxy build-ups anywhere in the spectrum as they happen and pulls only them down. DEPTH sets how far, SHARPNESS how narrow a peak must be, SELECTIVITY how far it must stick out; turn on DELTA to hear what is taken out.",
        "danger.timebomb": "Bends time and volume on the song's grid: lower the TIME line to replay what just played, slope it for half speed or reverse, bend it for tape stops and scratches; shape the VOLUME line for gates and pumps. Twelve SLOTS switch patterns live, and the jog scratches by hand.",
        "danger.levelmeter": "A transparent stereo dBFS meter with left/right sample or true peaks, 300 ms RMS, peak hold and clip warning. Place it anywhere in an audio chain to check headroom; RESET clears held peaks.",
        "danger.stockexciter": "An original parallel exciter for adding harmonics above a chosen frequency. Set FREQUENCY, DRIVE and HARMONICS, choose WARM or AIR, then blend to taste.",
        "danger.stockchorus": "A stereo chorus independent of the 500 Rack. RATE and DEPTH move the delayed voices; WIDTH spreads them, FEEDBACK changes texture, and DIMENSION makes a wider two-voice effect.",
        "danger.stockflanger": "A flanger: a very short delay swept by an LFO and mixed with the dry, so a comb of notches slides up and down. DELAY sets where the comb sits, DEPTH how far it sweeps, FEEDBACK how sharp and metallic it rings; INVERT gives the hollow flange. SYNC locks the sweep to the song's tempo.",
        "danger.stockphaser": "A phaser: 2 to 12 all-pass stages swept together and mixed with the dry, cutting one notch for every two stages. CENTRE sets where they sweep, DEPTH how far, FEEDBACK adds resonant peaks between the notches. SYNC locks the sweep to the song's tempo.",
        "danger.stockensemble": "A lush multi-voice chorus: up to six delayed copies, each moved by a slow sweep and a fast shimmer and spread across the stereo field. BBD darkens and softens the voices like the old chips; TONE sets how bright they are. Great on strings, pads, keys and backing vocals.",
        "danger.opto": "An optical leveler: turn PEAK REDUCTION up until the needle shows the reduction you want, then GAIN to bring the level back (50 is unity; GAIN never changes the compression). The release is slow and gets slower the longer it works, so it smooths vocals and bass without pumping. LIMIT squeezes harder.",
        "danger.fet": "A very fast FET limiter. INPUT drives it into compression, OUTPUT sets the level; ATTACK and RELEASE get faster as you turn them up. Press two ratio buttons together, or hold Shift, to combine them; all four in is the aggressive all-buttons sound.",
        "danger.vca": "A punchy true-RMS compressor with a hard knee. Set THRESHOLD until the ABOVE lamp lights on the loud hits, pick the COMPRESSION ratio (up to infinity), and make up with OUTPUT GAIN. Attack and release follow the music. Tap PULL/SC to have another track or input drive the compression.",
        "danger.redcomp": "A soft-knee stereo bus compressor. Pick a RATIO, set THRESHOLD, then ATTACK and RELEASE (or AUTO RELEASE). Use DRY/WET for parallel compression and MAKE-UP GAIN to match levels; the left VU switches between incoming audio and final output, and the right meter shows gain reduction. LIMITER ON adds a ceiling after the compressor (drag THRESH); LIMIT lights while it holds peaks.",
        "danger.buscomp": "A console bus compressor for gluing a mix. A few dB of reduction on the needle at 4:1 with a slow attack and AUTO release is the classic start. SC FILTER keeps the low end from pumping; AUTO FADE fades the output out over RATE.",
        "danger.studiotuner": "A dedicated chromatic tuner with frequency and note readouts. Feed a note into the track and adjust the instrument against the measured pitch.",
        "danger.studiodirectionmixer": "Place and balance sound in the stereo image using the module's native width, pan and center controls. Listen in mono to check compatibility.",
        "danger.studiostereospread": "Widen or narrow a track's stereo field in its own Audio FX window. Keep bass centered and check mono compatibility with the Correlation Meter.",
        "danger.studiogain": "Independent gain and channel-utility Audio FX. Use trim, pan, swap, polarity and mono controls to correct the signal before effects.",
        "danger.studiotestoscillator": "Generate a calibrated test tone even when the track has no recorded audio. Use this with Level Meter to inspect signal flow and output levels.",
        "danger.studioconsoleeq": "A class-A console channel: a stepped preamp with line and mic inputs, a 12 kHz shelf, inductor mid and low bands, a high-pass filter and a fader, with transformer colour in and out. Turn the red knob for drive, then the fader to set the level.",
        "danger.studiotubeeq": "A passive tube program EQ stacked over its midrange partner. Boost and cut the same low frequency together for a firm bottom with a dip just above it; add air with the high boost and its bandwidth.",
        "danger.studioadaptivelimiter": "Mastering-oriented dynamics adapted from the existing DAW DSP. Set output level and ceiling while watching the resulting level on a meter.",
        "danger.studiocompressor": "A standalone compressor with its own attack, release, ratio and threshold parameters, independent of the 500-series face.",
        "danger.studiodeesser": "A de-esser that detects strong sibilance and reduces it. Tune its frequency and sensitivity for vocals without dulling consonants.",
        "danger.studioenveloper": "Transient shaper for changing the initial hit and the sustain of a sound. Add snap to drums or soften overly sharp attacks.",
        "danger.studioexpander": "Downward expansion using the DAW's proven level-dependent dynamics engine. Set the threshold to quiet material between phrases.",
        "danger.studiolimiter": "An independent peak limiter in the Audio FX chain. Control the ceiling to keep signals below the intended level.",
        "danger.studiomultipressor": "Multiband compression for controlling bass, midrange and high frequencies independently. Use it when full-band compression pumps.",
        "danger.studionoisegate": "A noise gate that quiets the signal below a chosen level. Adjust its timing so voice and guitar note tails are not cut off.",
        "danger.studiobitcrusher": "Digital reduction of bit resolution and sample rate for crunchy drums and retro textures. Balance the output after heavy reduction.",
        "danger.studiocolorglow": "Danger Audio's original COLOR GLOW: layered nonlinear saturation for warmth and harmonic color, separate from any Apple-branded effect.",
        "danger.studioclipdistortion": "A clipping effect for adding harmonics and aggressive edges to drums, bass or guitars. Keep an eye on level after processing.",
        "danger.studiodistortion": "A classic distortion voice with independent tone and drive parameters in a full-window stock plug-in.",
        "danger.studiodistortionplus": "A more aggressive, digital-style distortion alternative for harsher textures and pronounced harmonics.",
        "danger.studiooverdrive": "Overdrive for softer nonlinear coloration and grit. Use a little for thickness or push it for saturation.",
        "danger.studioecho": "An independent echo effect with time and feedback parameters for repeated phrases and rhythmic textures.",
        "danger.studiostereodelay": "Stereo delay with controls for left/right behavior, feedback and blend. Use it to create offset echoes and width.",
        "danger.studiotapedelay": "Tape-flavored feedback delay with warmth and movement. Set repeat time and feedback for slapback or longer echoes.",
        "danger.studiobpmcounter": "A transparent audio BPM counter based on transient timing, with sensitivity and tempo-range controls. It is an estimate, not an automatic song-tempo change.",
        "danger.studiocorrelation": "Shows how similar the left and right channels are. +1 is in phase, 0 is unrelated, and −1 indicates potential mono cancellation.",
        "danger.studioio": "External hardware insert with send/return audio-interface pairs and latency PING. Connect outboard gear and record its return before offline bounce.",
        "danger.studiographiceq": "Ten octave bands from 31 Hz to 16 kHz, ±12 dB each, whose curves narrow as you push them further. ANALOG adds the op-amp and output transformer colour; the VU meters read the output.",
        "danger.studiophasedistortion": "Original phase-warp distortion, not a phaser. DRIVE shapes the waveform, PHASE WARP bends the harmonic structure, and MIX restores dry signal.",
        "danger.studiodelaydesigner": "An independent multi-tap delay built on the TAPGRID engine: up to 26 tempo-aware taps, feedback, tone and selectable timing.",
        "danger.studiosampledelay": "Stereo sample offset for aligning microphones or left/right channels precisely. Includes channel flip, swap and output trim.",
        "danger.lufsmeter": "Measures loudness the way streaming and broadcast deliveries ask for it: MOMENTARY, SHORT-TERM and INTEGRATED in LUFS, the loudness RANGE and the TRUE PEAK of each side. Put it last on the master, pick a TARGET and play the song through; the sound passes untouched.",
        "danger.scanner": "The vibrato and chorus of a tonewheel organ: a delay line read tap by tap by a spinning scanner. V1 to V3 wobble the pitch more each step; C1 to C3 play the wobble with the dry for a chorus. Lovely on keys, guitars and pads.",
        "danger.bunker": "Adds the octave below a bass line or kick: a clean sub that follows the notes and the dynamics. Set FOCUS near the bass's notes, raise SUB, and use SHAPE to make the sub easier to hear on small speakers.",
        "danger.blastradius": "Sets the stereo width per band: keep the low end in the middle, open the mids, spread the top. Drag the crossover lines on the screen; the correlation under each band turns red when the sides start to cancel.",
        "danger.vocalformant": "Moves the voice's formants, its size and throat, without touching the pitch. FORMANT up for a smaller, brighter voice, down for a bigger, darker one; CONSONANTS keeps breaths and S sounds natural. One voice at a time, no look-ahead, so it is safe while recording.",
        "danger.shrapnel": "Gates every frequency by its own level: inside the band, what is louder than THRESHOLD plays at SUPER and what is quieter at SUB. Pull SUB down for glassy, metallic leftovers; sweep the band for motion.",
        "danger.detonator": "Four step sequencers in time with the song: FILTER, DRIVE, PAN and GATE. Drag across the steps to draw them, set each lane's LENGTH, RATE and GLIDE, and turn lanes on and off as the part builds.",
        "danger.wiretap": "A vocoder: put it on a vocal and the voice's shape is pressed onto a carrier, so the carrier talks. SYNTH follows your pitch (TRANSPOSE moves it), SIDECHAIN takes a pad or chord track from the menu on the face, NOISE whispers. More BANDS is clearer; FORMANT makes the voice bigger or smaller.",
        "danger.outpost": "Puts outboard gear in the track like a plug-in: the sound goes out of the interface pair picked under SEND OUT into the gear and comes back on RETURN IN. Press PING once with the gear patched to measure the round trip, so the rest of the song stays in time. Bounces play the dry: record the gear's return to an audio track to keep it.",
        "danger.swingshift": "Swings straight audio to the beat: every pair of 1/8 or 1/16 steps is played long then short, so a straight loop shuffles. 50 % is straight, 66 % a triplet shuffle. STRETCH keeps the pitch; TAPE lets it bend with the timing."
    ]

    // MARK: 500-series folders (EffectCategory raw value → what lives there)

    static let rackFolderTips: [String: String] = [
        "AMPS": "Guitar and bass amps with their speakers: plug a guitar into an audio track or re-amp a recording.",
        "AMPS AND PEDALS": "Stomp boxes and amp pairs for guitars, keys and anything that wants grit.",
        "CHANNEL STRIP": "Whole console channels in one module: preamp, EQ and dynamics, to give every track the same desk sound.",
        "DELAY": "Tape, analog and digital echoes synced to the tempo.",
        "DISTORTION": "Clippers and distortion, from a touch of edge to full destruction. RED CLIP is here.",
        "DYNAMICS": "Compressors, limiters, gates and expanders to control level and punch. CONSOLE E is here too.",
        "EQ": "Equalisers in many console and studio styles, to shape the tone of each track.",
        "FILTER": "Sweepable filters for effects and movement.",
        "IMAGING": "Stereo width and placement: widen, narrow or move a sound in the stereo field.",
        "METERING": "Meters and analysers that show level, loudness and phase without changing the sound.",
        "MODULATION": "Chorus, flanger, phaser and tremolo: movement and width.",
        "PITCH": "Pitch tools, including TUNE for vocal correction.",
        "REVERB": "Rooms, plates, halls and springs. Put one on an aux and send tracks to it.",
        "SATURATION": "Tape, tube and transformer warmth, from subtle colour to heavy drive.",
        "UTILITY": "Gain, phase, routing and other everyday tools."
    ]
}
