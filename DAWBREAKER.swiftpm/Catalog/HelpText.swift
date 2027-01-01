// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Help tips: the words
//
// What a key, tool or window does, in one or two plain sentences. Shown in a help bubble
// (UI/HelpTip.swift): turn on the top bar's single ? and hover a control or window title,
// or tap it on a touch screen. The control's usual action is not performed during inspection.
// A key's entry is found by the name the key already gives VoiceOver ("Pointer", "Cycle"), so
// the bubble and VoiceOver's hint say the same thing.
//
// `shortcut` names a row of UI/Shortcuts.swift (`ShortcutTable`): the bubble shows that row's
// keys as they are on this iPad, so a change in Settings › Keyboard Shortcuts shows here too.
// Plug-in help is built from the plug-in catalogs (Model/PluginHelp.swift), not from here.
// Checked on Linux by tools/helptips/check.sh (lengths, wording, every name and shortcut found).

/// One help bubble: a title, an optional bold line under it, the text, and the keys.
struct HelpTip: Equatable {
    var title: String
    var summary: String? = nil
    var text: String
    /// The keys, as shown ("Shift-R"). Filled in by the view from `HelpText.Entry.shortcut`.
    var keys: String? = nil
}

enum HelpText {
    /// A help tag's text: two lines of a 280 pt bubble at most.
    static let maxTagLength = 160
    /// A tool window's text: a few lines more.
    static let maxWindowLength = 320

    struct Entry: Equatable {
        let text: String
        /// The `ShortcutTable` row whose keys go with it, if any.
        var shortcut: String? = nil
    }

    /// The help tag for a key, by the name it gives VoiceOver. A name with a live part after the
    /// key's own word ("Undo Move Region", "Record, armed") finds that word's entry.
    static func tag(named name: String) -> (title: String, entry: Entry)? {
        if let e = tags[name] { return (name, e) }
        for cut in [",", " "] {
            if let r = name.range(of: cut), let e = tags[String(name[..<r.lowerBound])] {
                return (String(name[..<r.lowerBound]), e)
            }
        }
        return nil
    }

    /// The help for a tool window, by its title.
    static func window(_ title: String) -> Entry? { windows[title] }

    // MARK: Keys

    static let tags: [String: Entry] = [
        // Control bar
        "All Projects": Entry(text: "Saves the song and opens the Projects page."),
        "Settings": Entry(text: "App and project settings: audio, MIDI, appearance, view, recording and keyboard shortcuts.", shortcut: "Settings"),
        "Undo": Entry(text: "Takes back the last edit. Right-click or two-finger tap it for the whole history.", shortcut: "Undo"),
        "Redo": Entry(text: "Puts back the last edit Undo took away.", shortcut: "Redo"),
        "Back one bar": Entry(text: "Moves the playhead back one bar. With Shift on the keyboard, eight bars.", shortcut: "Rewind 1 bar"),
        "Forward one bar": Entry(text: "Moves the playhead forward one bar. With Shift on the keyboard, eight bars.", shortcut: "Forward 1 bar"),
        "Go to beginning": Entry(text: "Stops and puts the playhead back at the start, or at the cycle's start while Cycle is on.", shortcut: "Go to Beginning"),
        "Stop": Entry(text: "Stops playback and any recording.", shortcut: "Play / Stop"),
        "Play": Entry(text: "Plays the song from the playhead.", shortcut: "Play / Stop"),
        "Pause": Entry(text: "Stops playback where it is.", shortcut: "Play / Stop"),
        "Record": Entry(text: "Records on every armed track. Right-click it for Capture as Recording.", shortcut: "Record"),
        "Capture": Entry(text: "Turns what you just played while stopped or playing, without recording, into a clip. Lit red once something is caught.", shortcut: "Flashback Capture Recording"),
        "Cycle": Entry(text: "Loops the yellow range in the ruler. Hold or right-click it for Label Punch.", shortcut: "Cycle Mode"),
        "Playback mode": Entry(text: "Song Mode plays the clips; Pattern Mode plays the Step Sequencer patterns. Hold it for both and Back to Arrangement.", shortcut: "Pattern / Song Mode"),
        "Back to Arrangement": Entry(text: "Every track goes back to playing its clips. Lit while a pattern plays over the arrangement.", shortcut: "Back to Arrangement"),
        "Low Latency Mode": Entry(text: "Uses the chosen audio buffer with the live monitoring path, keeping pitch correction active."),
        "Count-in": Entry(text: "Bars of click before a recording starts. Tap to turn it on or off, hold to pick the length.", shortcut: "Count In On / Off"),
        "Metronome": Entry(text: "The click. Tap to turn it on or off, hold for its sound, level and count-in options.", shortcut: "Metronome On / Off"),
        "Musical typing": Entry(text: "The letter keys play notes on the selected track while the Caps Lock light is on."),
        "Tempo": Entry(text: "The song's tempo. Drag it left or right to change it, or tap it for Tap Tempo."),
        "Tempo down": Entry(text: "Slows the song by 1 BPM."),
        "Tempo up": Entry(text: "Speeds the song up by 1 BPM."),
        "Key": Entry(text: "The song's key and scale. Scale Lock, Snap to Scale, PITCHLINE, TUNE and KEYMAP follow it."),
        "DSP load": Entry(text: "How much of each audio buffer the song uses, and the buffer size. Red, or a count of missed buffers, means clicks."),
        // Tracks area: View
        "Wide track headers": Entry(text: "Widens the track headers to show each track's Volume and Pan knobs."),
        "Regions": Entry(text: "Shows the clips on every track."),
        "Automation": Entry(text: "Shows the automation lanes, to draw volume, pan and plug-in moves over time."),
        // Tracks area: Tools
        "Select": Entry(text: "While it is lit, each tap on a track adds it to the selection or takes it out. Tap Select again to leave."),
        "Pointer": Entry(text: "Moves, copies, trims and selects clips. Shift-drag copies."),
        "Pencil": Entry(text: "Makes Pencil the ⌘ tool: hold ⌘ and click a lane to draw a new clip."),
        "Clip Gain": Entry(text: "The selected audio clip's volume slider slides out from its left edge: −48 to +24 dB, without touching the fader."),
        "Trim": Entry(text: "Drag a clip's edges to make it shorter or longer."),
        "Loop": Entry(text: "Drag a clip's right edge to repeat it."),
        "Scissors": Entry(text: "Makes Scissors the ⌘ tool: hold ⌘ and click a clip to split it there."),
        "Eraser": Entry(text: "Makes Eraser the ⌘ tool: hold ⌘ and click a clip to delete it."),
        "Stretch": Entry(text: "Drag a clip's edge to stretch or squeeze it in time."),
        // Tracks area: Navigate
        "Follow playhead": Entry(text: "The Tracks area scrolls with the playhead while the song plays."),
        "Zoom out": Entry(text: "Shows more of the song. Pinching sideways over the lanes zooms too."),
        "Zoom in": Entry(text: "Shows less of the song in more detail."),
        // Window keys along the bottom
        "Library": Entry(text: "Sounds, patches, presets, loops and MIDI files. Drag any of them onto a track.", shortcut: "Browser (Library)"),
        "Inspector": Entry(text: "Every setting of the selected track and clip.", shortcut: "Inspector (selected track)"),
        "Fader": Entry(text: "The selected track's channel strip at the side, with any send's aux beside it.", shortcut: "Fader (Inspector channel strip)"),
        "Editors": Entry(text: "The piano roll for MIDI clips, the audio editor for audio clips, the Step Sequencer for patterns.", shortcut: "Editor (Piano Roll / Audio)"),
        "Plug-ins": Entry(text: "Quick Track: the selected track's instrument, MIDI FX and Audio FX as cards.", shortcut: "Plug-in area (track quick access)"),
        "Mixer": Entry(text: "Every track's channel strip: faders, pan, sends and plug-in slots.", shortcut: "Mixer"),
        "Play Surfaces": Entry(text: "Keyboard, drum pads and chord strips to play the selected track by touch.", shortcut: "Play Surfaces (Keyboard)"),
        "Nitrous mode": Entry(text: "Plays chords with performance controls for voicing, bass, strum, arpeggios and patterns."),
        "Play velocity": Entry(text: "Sets the velocity of new notes you play on a MIDI track."),
        "Track": Entry(text: "Shows the selected track’s instrument, MIDI FX and Audio FX."),
        "Sends": Entry(text: "Shows send destinations and levels for the selected track."),
        "Output": Entry(text: "Shows the output channel and its plug-in chain.")
    ]

    // MARK: Tool windows

    static let windows: [String: Entry] = [
        "Quick Track": Entry(text: "The selected track's chain as cards, left to right: MIDI FX, the instrument, then Audio FX. Drag a card to reorder, Shift-drag to copy it to another track; a card's name opens its window. Sends and Output are on their own tabs.", shortcut: "Plug-in area (track quick access)"),
        "Library": Entry(text: "Instruments, MIDI FX and Audio FX (built in, then other developers'), patches, presets, samples, loops and MIDI files. Drag any of them onto a track; search finds anything by name or tag.", shortcut: "Browser (Library)"),
        "Inspector": Entry(text: "Every setting of the focused track, or of the picked clip: tap the title for Track or Region. The pin keeps it on that track while you select others.", shortcut: "Inspector (selected track)"),
        "Mixer": Entry(text: "Every track's channel strip: input, plug-in slots, sends, pan, fader and meter. Tracks, auxes and the master each have a page; drag a plug-in slot onto another strip to move it, with Shift to copy.", shortcut: "Mixer"),
        "Efx Rack": Entry(text: "The track's 500-series rack: eight bays for modules. Add a module from the browser; the name ⌄ on a unit swaps it in place. Units never move when one is added. Dock puts the rack back in the Plug-ins window."),
        "Step Sequencer": Entry(text: "A drum machine with one lane per sound of the kit. Tap steps to turn them on; ADD LANE brings in the kit's other sounds. COPY 1–2 → 3–4 repeats the first two bars. While this window is open its lanes play their steps."),
        "Quick Quantize": Entry(text: "Moves the selected notes onto the grid and shows the result as you change it. Strength, Swing, Range, Flam, Velocity and Length shape it. Accept keeps it; ✕ puts the notes back."),
        "Strum & Expression": Entry(text: "Strums the selected chords and shapes how notes start and end: strum time, velocity ramps, humanize, flam and swing, heard as you change them. Accept keeps it; ✕ puts the notes back.", shortcut: "Strum & Expression (piano roll)"),
        "Strip Silence": Entry(text: "Cuts the quiet parts out of the selected audio clips. Threshold sets what counts as quiet; Minimum Region, Pre-Attack, Post-Release and Fade shape the kept parts. ✕ leaves the clips as they are.", shortcut: "Strip Silence (selected audio clips)"),
        "Bounce In Place": Entry(text: "Renders the selected clips or tracks to new audio, as one undo step. Destination and Source say where the audio goes and what happens to the originals; the switches choose effects, tails and automation."),
        "Modulation": Entry(text: "Moves controls on the focused track from a modulation source. ADD puts in a source; CONNECT, then move any control on the track to wire it. DEPTH sets how far it moves.", shortcut: "Modulation (focused track)")
    ]
}

// MARK: - Where the bubble goes

/// Places a help bubble by what it explains: under it, centred on it, and above it when there
/// is no room below. Never past the screen's edge (`margin` from each side).
enum HelpTipPlace {
    static let gap: CGFloat = 6
    static let margin: CGFloat = 8

    /// The bubble's left edge.
    static func x(anchor: CGRect, width: CGFloat, in size: CGSize) -> CGFloat {
        let centred = anchor.midX - width / 2
        return min(max(centred, margin), max(margin, size.width - width - margin))
    }

    /// The bubble's top edge.
    static func y(anchor: CGRect, height: CGFloat, in size: CGSize) -> CGFloat {
        let below = anchor.maxY + gap
        if below + height <= size.height - margin { return below }
        let above = anchor.minY - gap - height
        if above >= margin { return above }
        return min(max(below, margin), max(margin, size.height - height - margin))
    }

    /// Opens downward (it sits under what it explains), else upward: the side it grows from.
    static func opensDown(anchor: CGRect, height: CGFloat, in size: CGSize) -> Bool {
        y(anchor: anchor, height: height, in: size) >= anchor.maxY
    }
}
