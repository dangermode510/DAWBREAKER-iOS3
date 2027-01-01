// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import Atomics
import CoreGraphics
import SwiftUI
import UIKit

// MARK: - Settings diagnostics
//
// Full Diagnostics yields between named stages and leaves an on-disk breadcrumb before each.
// Temporary engines run their graphs offline. The app's device and MIDI ports stay with playback.

enum SelfTest {
    static var lastReport: String = "not run"

    struct Report {
        var passed = 0
        var failures: [String] = []
        var failureTraces: [[String: String]] = []
        var stageTimings: [[String: String]] = []
        var total: Int { passed + failures.count }
        var summary: String { failures.isEmpty ? "ALL \(total) CHECKS PASSED" : "\(failures.count) OF \(total) CHECKS FAILED" }
    }

    /// One named group of checks. The name is what the crash breadcrumb shows.
    struct Stage {
        let name: String
        let run: @MainActor ((Bool, String) -> Void) -> Void
        init(_ name: String, _ run: @escaping @MainActor ((Bool, String) -> Void) -> Void) { self.name = name; self.run = run }
    }

    /// Collects the results of every stage; each stage runs inside its own autorelease pool.
    @MainActor final class Checker {
        var report = Report()
        func run(_ stage: Stage, index: Int, of count: Int) {
            DiagnosticTrail.mark(stage: stage.name, index: index, of: count)
            let started = ProcessInfo.processInfo.systemUptime
            var assertion = 0
            autoreleasepool {
                stage.run { condition, message in
                    assertion += 1
                    if condition { self.report.passed += 1 } else {
                        self.report.failures.append(message)
                        self.report.failureTraces.append([
                            "stage": stage.name, "assertion": String(assertion),
                            "message": message, "thread": Thread.isMainThread ? "main" : "background",
                            "elapsedMilliseconds": String((ProcessInfo.processInfo.systemUptime - started) * 1000)
                        ])
                    }
                }
            }
            report.stageTimings.append(["stage": stage.name, "milliseconds": String((ProcessInfo.processInfo.systemUptime - started) * 1000)])
        }
    }

    /// Every stage in run order: the core checks, then the regression list.
    @MainActor static var stages: [Stage] { [Stage("core") { check in coreChecks(check) }] + regressionStages }

    /// What the self-test cannot check, because it needs a screen, ears or hands. These are
    /// listed in Settings next to the result so they are tested by a person on the iPad.
    static let manualChecks: [String] = [
        "Help bubbles: with a trackpad or mouse, rest the pointer on Cycle, Pointer and the Mixer key: after a beat a bubble says what each does with its keys, and the next key along shows its bubble at once; pressing a key hides it; Settings › View › Help Tags Off stops them. Tap the ? on a plug-in window (stock and another developer's), the Step Sequencer, Quick Track, the Library and the Inspector: the bubble sits under the ?, never cut off by the window, and the next tap anywhere closes it; check Precision Dark and Spatial",
        "Get Started: delete the app (or Settings › General › Get Started › START), open a project: the Get Started card slides up above the bottom bar, the Tracks area gives way (nothing covered), and the step's part of the screen has an accent ring that takes no touches; Next / Back move, the chapter menu jumps, each step opens the windows it talks about; Try it on an instrument adds a track with it, on a 500-series module puts it in the Efx Rack; End the tour: the windows that were open before come back; it never opens by itself again, and RESUME in Settings picks up at the same step; check both Classic and Alternate",
        "AUv3 controls reach the sound: load an AUv3 effect (e.g. a delay) in Quick Track Audio FX, play audio, turn a knob on its card: the sound changes and the plug-in's own window shows the new value; open its window › Controls: the same knob there changes the sound too",
        "AUv3 automation: on that track pick LATCH, press Play and turn the card's knob: a lane appears named after the plug-in and the knob (not au.12); switch to READ and play again: the sound follows the lane; the lane menu lists the AUv3's controls",
        "AUv3 Learn MIDI: ⌘L, turn the AUv3's card knob, then turn a knob on a MIDI controller: the controller now moves that AUv3 control and the sound",
        "MS26 automation: on an MS26 track pick LATCH, play a held note, turn CUTOFF on its Quick Track card: a lane appears; READ and play: the cutoff follows the lane and the MS26 panel's knob moves with it",
        "Kit plug-in cards: load MANGLE, HALO and PITCHLINE, play audio, turn each card knob: every one changes the sound (they did nothing before) and keeps its value after closing and reopening the song",
        "Mixer speed: open the Mixer with 20+ tracks and the Console E section open, press Play: the meters, VU needles and the top bar's position move smoothly with no skipping, the DSP lamp stays put, and scrolling the mixer sideways stays smooth; the ladders, VUs, clip lamps and position look exactly as before",
        "Mixer MIDI mini-playhead: record a MIDI clip, open its Mixer channel and press Play. The preview notes stay put while its line and small head follow the current bar through the clip; seek, stop, loop and restart all update the head. Audio clip previews have no MIDI playhead. Tap the clip to open its editor and long-press to drag-copy it; neither gesture is blocked by the playhead. Repeat with 20+ playing tracks while scrolling the Mixer.",
        "BreaKing back as the stock drum pads: Library › INTERNAL › Instruments › Drums lists BREAKING (no KITROOM, PULSE, SUBLINE, GRAND or VAULT anywhere); load it on a MIDI track: Face 1 shows, the slider, the piano-keys button and a held pad never open Face 2 (a held pad opens its sound panel); with its window in front press Z X C V, A S D F, Q W E R: pads 1 to 12 play and light, arm the track and record: notes land on C3 to B3; the other shortcuts (Space, R, Shift-V, ⌘ keys) still work, and close the window: Z / X / C go back to their shortcuts; drag a sound from Library › Sounds onto pad 5: it plays that sound; + › Step Sequencer still lists every kit incl. the 28 PACK A / PACK B kits",
        "Step Sequencer: + › Step Sequencer (drum kit): SEQ n appears with a lane per kit sound and the pop-up window opens 2 bars (32 steps) wide; stretch the window: more steps show up to 64, the keys keep their size; shrink it: two fingers sideways (or a trackpad / mouse scroll) move through the steps; STEPS 16 / 32 / 64 change the length; tap keys to light them, drag along a lane to paint, pull DOWN on a key with a finger, trackpad or mouse: the key splits into 2 … 8 note repeats, push up for fewer; tap ROLL on a lane: the same notes open in the piano roll, move one there and the grid follows; drop a Library sound on a lane: that lane plays it; drop a file from the Files app on a lane, or tap FILES: sounds load (iCloud ones download first, the app keeps responding); PATTERN fills the kit lanes, SWING plays the off 16ths late (the piano roll stays on the grid), HUMANIZE moves velocity and timing a little, QUANTIZE puts timing back; while playing, lighting a step is silent until the playhead reaches it",
        "Samples from an external drive, played in place: plug in a USB-C drive, Settings › General › Sample Files = Reference in Place; Import Audio a sound from the drive, drag another from the Files app (Slide Over) onto a lane, and drop a Library Sample Folder sound on that drive: each plays, and iPad Settings › General › iPad Storage › DAWBREAKER does not grow by their size. Save, close, reopen the song: they play. Unplug the drive and reopen: the regions show OFFLINE · <drive name>, play silence, the control bar says CONNECT “<drive>” OR RELINK, nothing crashes; plug it back in: within 5 s the bar says the sounds are back and they play. On an OFFLINE clip, clip menu › OFFLINE › Relink… and pick the file; Find Offline Sounds in Folder… finds the rest; Copy into Project copies one in. Share a sound from another app's share sheet: it lands once (Library › Samples › Opened) and plays from there; Copy into Project mode copies as before",
        "Samplers and the Library from an external drive: with Reference in Place, load a sound from the drive into Q-Sampler, a kit pad and a Step Sequencer lane (Files picker and a drag from the Files app); each plays and iPad Storage › DAWBREAKER does not grow. Library › Samples › IMPORT FROM FILES a sound and a folder from the drive: the sound is listed first with a link mark, previews and drags onto a track; the folder shows under Sample Folders. Save, close, reopen: all play. Unplug the drive and reopen: the samplers say OFFLINE · <drive>, the link row says OFFLINE, nothing crashes; Settings › General › Sample Files › Offline Sounds counts them; plug the drive back: within 5 s they load and play. Move a file, then Offline Sounds › FIND IN FOLDER… on its new folder: the sampler plays it again",
        "Library sound from iCloud (build 30 crash): in Files, Remove Download on a sound in an iCloud Sample Folder, then tap it in Library › Sample Folders: the app keeps responding, the panel says DOWNLOADING FROM ICLOUD…, then it plays; tap another sound meanwhile and the new one wins; in Airplane Mode a cloud sound says COULDN'T DOWNLOAD — CHECK THE CONNECTION; dragging a not-downloaded sound onto a track says DOWNLOADING SOUND FROM ICLOUD… and then places it",
        "Floating navigation: in Spatial and Precision Dark, with no lower dock the seven glass circles sit close to the bottom safe area, never over the home indicator. With Quick Track (including when Mixer is docked below it) or Play Surfaces, the circles lift to stay above those docks without covering plug-in cards or playable keys. Projects has no floating controls.",
        "Floating navigation order: in both themes the left circles are Library · Inspector · Fader, the center are Editors · Plug-ins · Mixer, and Play Surfaces stays on the right; every circular hit target remains at least 48 pt.",
        "Flashback Capture (Shift-R): play notes on a MIDI track while playing (not recording), press Shift-R: a region appears with them where they were played; again with nothing new says NOTHING TO CAPTURE; notes played on a track that is not selected are never captured",
        "Flashback Capture stopped: play a phrase with the transport stopped, Shift-R: the region starts at the playhead with your timing; on a selected audio track, sing / play then Shift-R: a CAPTURE clip appears (silence trimmed); touch-and-hold Record › Capture as Recording does the same",
        "Follow Tempo (right-click / two-finger tap an audio waveform, Tracks area and audio editor): turn Follow Tempo on for a drum loop, change the BPM while playing; after the FOLLOW TEMPO bar fills, the hits stay on the grid lines and the pitch is unchanged; Fit to Tempo on a loop at another tempo stretches it to the project and the region tag reads FOLLOW <tempo> <mode>",
        "Stretch Mode: the same loop in Slice, Monophonic, Polyphonic and Speed at 70 % and 140 % of its tempo; Slice keeps every hit crisp, Monophonic suits a bass / vocal, Polyphonic a pad or full mix without phasiness, Speed changes the pitch like tape; Auto names its choice (Auto (Slice))",
        "Slicing: Detect Transients (Low / Medium / High) draws white lines at the hits; Slice at Transients and Slice to Grid cut the region into pieces that play exactly as before; Quantize Slices to Grid turns the lines amber and the hits land on the grid; Clear Warp / Slice Markers remove them; every step undoes",
        "Stretch tool (Tracks toolbar) or ⌥-drag of an audio region's edge: the audio fills the new length, pitch kept; a Bounce / Freeze right after a tempo change waits for the stretch and renders it on the grid",
        "Settings window: tap the wrench; the window opens over the workspace with App Settings / Project Settings at the top and ✕ at the right; every sidebar page opens, scrolls and lines up (no clipped or overlapping rows); tapping outside, ✕, Esc and ⌘W close it; every menu in it opens over the window",
        "Count-in: Settings › Project › Recording › Count-in 1 Bar, Metronome off, press Record at bar 1 at 93 BPM: a full 1-2-3-4 (accent on 1, evenly spaced) and the take starts on the next beat; repeat with the playhead mid-bar and with the metronome on (no extra clicks during the count)",
        "Settings › Project › Metronome: switch Division on (16ths click), turn Bar off (downbeat clicks as a beat), change a Note (pitch) and Velocity (level), Tone and Volume while playing; with an interface of 4+ outputs pick Output 3-4 and the click moves there while the mix stays on 1-2",
        "Settings › Project › Tuning: Tune +50 ct while a MIDI track plays the preview voice, MS26 and an AUv3 synth; all go sharp together; Just Intonation changes the preview voice's thirds only",
        "Settings › Project › Synchronization: turn Clock on for a hardware drum machine or the DAWBREAKER Virtual Out port in another app; Play starts it in time, a locate jumps it (Song Position), Delay and PDC shift it; External MIDI Clock follows a drum machine's Start / Stop / tempo",
        "Settings › Project › Audio: pick 44.1 kHz, then 96 kHz; audio restarts at the new rate with every plug-in still loaded; on a device that can't run it the footer says the rate in use",
        "Settings › Project › Flex: Smart Tempo On + Align Bars, import a loop at another tempo; it is stretched to the project and starts on a bar; Trim Start trims silence before the first hit; Flex Off greys out Match Track Tempo",
        "Settings › Project › General: open a big project with Only load plug-ins needed on; empty / frozen tracks load their plug-ins when selected or armed",
        "Settings › App › Audio: Autoselect off then pick an input; plug in a USB interface (Autoselect on switches to it); the output row opens the route picker; iPad Microphone orientation changes the recorded level; Input Gain reads −30 … +30 dB, tapping its value returns it to 0.0 dB, and it raises or lowers the recorded level without clicks while moved",
        "Bluetooth: with the input on and Bluetooth Headset Mic off (default), connect earbuds with a mic and play a song: it sounds the same as wired headphones (full stereo, no dull call sound) and records from the iPad Microphone; turn Bluetooth Headset Mic on and pick the earbuds' mic: it records from them (playback goes to call quality while it does); turn it off and playback is full quality again",
        "Same sound everywhere: play one song on the iPad speaker, wired headphones, Bluetooth earbuds and a USB interface, with the input off and then on (an audio track armed): the mix never changes when the input turns on; record one phrase on the iPad Microphone and on a USB mic: neither has automatic level riding, pumping or a thinned low end; set the iPad Microphone to a Stereo pattern and it still records in stereo",
        "Settings › App › Recording: record a take as AIFF 16-bit and CAF 32-bit Float; both play and show in Files; Cycle On = Replace re-records each pass, New Region makes a region per pass",
        "Settings › App › MIDI: Bluetooth MIDI Devices opens iOS's pairing screen; switching a port off silences that keyboard only; Articulation MIDI Remote on, the lowest 12 keys switch a keyswitched AUv3's articulation, are not recorded, and the articulation comes back on Play",
        "MIDI keyboards: plug a USB keyboard in while the app runs (it plays the armed track at once, velocity follows how hard you play); pair a Bluetooth MIDI keyboard in Settings › MIDI; turn on Network MIDI and connect from a Mac's Audio MIDI Setup; all three play together; unplug one while holding the pedal and a chord (nothing hangs)",
        "MIDI keyboards: Track Inspector › MIDI Input set to one keyboard: the other keyboards no longer play that track, the Play Surface and typing keys still do; MIDI In Channel 10 takes only a pad controller on channel 10; the choice is kept after relaunch and after unplugging the keyboard",
        "MIDI keyboards: record a piano part with the sustain pedal, mod wheel and pitch bend; play it back from the start and from the middle of a held pedal (it is down), stop mid-pedal (nothing rings on), loop the region (the pedal repeats); region menu › Controller Data › Delete Sustain removes only the pedal",
        "Settings › App › Automation: Always / Never / Ask while dragging a region with volume automation under it (Ask shows the question; Move Automation is its own undo step)",
        "Settings › App › View: Region Color As Track Color hides region colours (colouring a region colours the track); Grid Lines Foreground draws the grid over regions without blocking taps; Display as Percent shows velocity in %",
        "Settings › App › General: Run in Background off, switch apps (audio stops), come back (audio restarts); Select Regions on Track Selection / Select Track on Region Selection behave as named",
        "Menus (app-drawn): open the track menu over a red clip, the region menu, Color › (a colour), the snap menu and Audio Editor › Functions; panels are frosted glass (the work behind tints them, the text stays crisp), rows light on a rounded plate under the pointer, the current choice has a checkmark; the audio clip menu's sections fold on a tap and move on a hold then drag, and open the same way next time; ‹ goes back, Esc and tapping outside close; a two-finger tap and a right-click both open context menus, a one-finger hold opens none; dragging a plug-in out of the browser still works",
        "Colour palette: Settings › Appearance › Color Palette, cycle Studio Black / Graphite / Midnight Blue / Red during playback; audio never drops, faders stay put, armed / muted / soloed / selected tracks stay so, the open picker recolours too; relaunch and open another project, the choice is kept",
        "Colour palette: Browser beside Mixer, New Track, a nested track menu over a red clip, the docked Audio Editor and the rack above the Mixer show no stale pale panel or old accent in any palette (already-open and newly opened windows)",
        "Colour palette: in Settings switch every palette with the keyboard shown and hidden; the app recolours in place and never goes blank; scroll Settings top to bottom, no label overlaps, the three preview cards are flat with outlines matching their content",
        "Colour palette: dB scales, waveforms, selected rows, keyboard focus ring and disabled controls readable in every palette; device Light/Dark switch keeps the chosen palette",
        "Surfaces: in Spatial Dark / Grey / White and Precision Dark, keys, bars, strips, fader caps and meter wells look raised or pressed in with no outline boxes; lit keys look pressed; plug-in faces and 500-series units look exactly as before; nothing overlaps or shifts; scrolling 100 tracks and the Mixer stays smooth",
        "Theme: Settings › Appearance › Theme lists Precision Dark, Spatial and Crayon Session; an iPad that had the old Classic theme picked opens in Spatial. In Crayon Session verify paper texture, wax-colour tracks, spectral waveform, mixer and VU, step/piano-roll editing, menus and popovers, stock plug-in faces and unchanged MS26. With no StoreKit entitlement confirm Crayon is locked; in a verified sandbox preview switch, reopen, and switch back without changing the project.",
        "Precision Dark: Settings › Appearance › Theme › Precision Dark; every window redraws in charcoal (#121212 to #1E1E1E) with hairline-edged flat keys, lit keys glowing in their colour, uppercase mono window titles, monospaced position / tempo / meter numbers, hairline grid in the Tracks area with the bars in the accent, knobs as vector rings with a glowing arc, faders and sends glowing along their travel, VUs as glowing arcs, meters emerald / amber / magenta; play something: the top bar's analyser (cyan), vector scope (emerald) and correlation (amber, magenta when out of phase) move, and stop moving a second after the song stops; move a fader or knob: its name and value show in the HUD slot in the top bar (between the song time and the analyser) while the position stays in its display, and nothing floats over the workspace; the tone cards are replaced by a note and the Color Palette picks cyan / amber / emerald; open a stock plug-in and a 500-series unit: their faces look exactly as in Spatial; two-finger scrolling in the Tracks area and mixer is as smooth as Spatial (Settings › General › Smoothness)",
        "Automation curves: open a lane, add three points; a small diamond sits halfway along each segment; drag it up and down: the segment bends into a curve (convex / concave) and the playing value follows the curve (watch the fader during playback); double-click the diamond: straight again; Undo takes a bend back; an old song opens with straight lines",
        "FX rack window: open the floating EFX rack in Spatial (every tone) and Precision Dark; its title bar, keys, chain preset box, Close key and resize grip are soft, the units and their faces look exactly as before",
        "Library pages: open INTERNAL and EXTERNAL and every Library page (Instrument Patches, Audio Patches, Track Stack Patches, Plug-in Presets, Samples, Sample Folders, Loops, MIDI Files, Favorites, EXTERNAL's Instruments / MIDI FX / Audio FX) and search: each has the big title with ‹ back, the rounded search field, and every folder or group header is a rounded soft plate",
        "Inspector and Quick Track: the Inspector page has the Library's look (rounded section headers, rows on a soft plate); Quick Track's tabs, pencil, Automation, ⋯, plug-in cards, + tiles and Efx Rack tile are soft raised keys and plates; bypass, remove, Shift-drag copy and the menus still work",
        "Top bar keys: right of the display read Low Latency Mode (gauge), Count-in (1234, purple when on) and Metronome; tap each to switch it; hold 1234 for the count-in length; hold the metronome for Simple Mode, Click While Recording, …only During Count-in, Click While Playing (each ticks and is kept with the project) and Metronome Settings…, which opens Settings on Project › Metronome; record with …only During Count-in on: the count-in clicks, then silence",
        "Create MIDI Region: right-click (or touch and hold) an empty part of a MIDI track's lane › Create MIDI Region: an empty one-bar region at that bar; on an audio track's lane the same item adds a new Software Instrument track right below with the region; Undo removes it in one step",
        "Normalize Audio: right-click a quiet audio clip › Normalize Audio: its waveform grows and it plays louder, peaking at 0 dBFS; select several clips and pick it on one of them: all are normalized; Undo puts the gain back",
        "Rounded clips: audio and MIDI clips have slightly rounded corners at every zoom; the outline, edge grabbers, fades and waveform / notes stay inside the corners; a very short clip stays a small rounded box; the Shift-drag copy outline is rounded too",
        "Playhead and track meters move after 5 s stopped, then Space",
        "Docks: Tracks · Editor · Plug-ins · Mixer · buttons · Play Surfaces; all open together, each resizes, the arrangement stays visible",
        "Launch opens on the Projects page (tapes); Start fresh after a recovery prompt goes there too",
        "E, P, B, X open and close at the sizes and slide in from the bottom; Play Surfaces stays under the buttons",
        "Piano roll: drag a note (or a selection) by its body to move it on the snap; drag empty grid to select; tap adds a note under the finger",
        "Tools: hold ⌘ over the Tracks area / piano roll → bubble by the pointer; pick Marquee, Pencil, Scissors, Fade; ⌘-drag uses it; let go → Pointer",
        "Tools by touch: two fingers held still → bubble; the pick stays on until Pointer is picked",
        "Marquee: click plays just the section; double-click cuts it out. Fade: drag in from an audio region's edge and hear it",
        "Drag-select (Pointer): click-drag, trackpad drag or one-finger drag on empty lane space (or the empty area under the tracks, even with no tracks) draws a box and selects every region it touches, live; Shift adds; click empty space clears; two-finger scroll never draws a box",
        "Drag-select then: drag one of the selected regions → all move (across tracks when all fit); ⌥-drag copies all; trim an edge → all trim; right-click › Cut / Copy / Paste / Delete and the Delete key act on all; ⌘Z undoes each in one step",
        "Right-click / two-finger click / two-finger tap on the screen (never a one-finger hold): region menu on clips, track menu on headers, Paste / new track on empty space",
        "Clips onto another track: pick a clip, ⌘C (or touch-and-hold › Copy); tap another track of the same kind (audio or MIDI), ⌘V (or touch-and-hold its empty lane › Paste) → the copy lands there at the playhead; on a track of the other kind it says so and nothing moves. Shift-drag a clip up / down onto a taller or shorter lane → the copy sits in the lane under the finger and lands there",
        "Space plays / pauses on every screen (Projects, plug-in full screen, Settings, mixer…); Cycle on → restarts at the cycle start; Return → 1 1 1 1",
        "Mixer: every strip is as wide as an effect slot and readable; drag the mixer shorter and it scrolls up and down (master too); B strip: Track/Sends/Output tabs always on top, cards never cut",
        "Piano roll VELOCITY lane (CPTP look): Draw drags stems up/down, Ramp slopes them; selected notes white; VELOCITY in the header shows/hides it",
        "Play Surface › Scale Lock row: the key / scale drop-down picks key (Key ›) and scale (Scale ›) and shows them; MAP TO WHITES and REJECT OUT tick boxes switch Scale Lock on; with Map to Whites each white key shows the note it plays and black keys are dimmed and silent; with Reject Out out-of-key keys are dimmed, silent and not recorded (also from a MIDI keyboard); nothing overlaps the header or the keys",
        "Play Surface open: keys held on the typing keyboard and on a MIDI keyboard light the matching Play Surface keys (Map to Whites: the white key pressed lights; a key Scale Lock silences lights faintly) and go dark on release",
        "Typing keyboard: C and V do nothing; notes play at the VEL slider (piano roll and Play Surface share it)",
        "Track header: long-press / right-click → New Track items, Duplicate, Delete, Rename / Color / Change Icon (icon shows in the header), Configure Track Header, Freeze",
        "Freeze a MIDI track with an instrument: ❄ lights, it plays the same, CPU drops; Unfreeze brings everything back",
        "Every track header (wide and narrow) shows ❄ after R; the keys line up down the column; select 3 tracks, press ❄ on one: all three freeze one after another; ❄ on a frozen one unfreezes them",
        "Frozen track: dragging its regions, adding notes, loading or turning a plug-in, arming it all say it is frozen; fader, pan, sends, mute and solo still work. Inspector › Freeze Mode Source Only: freeze a synth with a reverb on it, the reverb's knobs still work",
        "Region menu: Cut / Copy / Paste / Delete, Loop, Split at Playhead, Bounce in Place… (opens the Bounce In Place window first: Name, Destination, File, Source, Include switches, Normalize; nothing renders until Bounce), Join (Marquee 2+ regions), Rename…, Color, Mute Region",
        "Empty grid menu: Create Track, Paste, Insert Silence / Delete Section (Marquee selection or Cycle)",
        "Piano roll right-click: Quantize, Velocity… slider, Transpose, Nudge",
        "Piano roll + Tracks: playhead shows; FOLLOW / Catch pages with playback; scrolling by hand while playing turns it off",
        "Piano roll: scroll bar on the right reaches the lowest and highest notes",
        "Piano roll two-finger scroll: on the screen, drag two fingers up / down over the grid and over the keyboard; the pitches scroll and the keys stay lined up with the rows, nothing zooms, no note moves, no note is drawn (Pencil) and no box appears; drag sideways to scroll time; pinch still zooms (side by side = time, one above the other = rows); on the trackpad, two-finger scroll up / down does the same; one-finger editing still works straight after",
        "Top bar: Undo / Redo keys after the project name; greyed out with nothing to undo / redo; same history as ⌘Z",
        "Top display: turning pan / volume / a send / any knob replaces the whole display with just the value (pan +25, volume -1.0 dB), then everything comes back",
        "B: Quick Track slides up; one size, no drag bar; swipe its header down to hide it. Open a floating plug-in and use B and Shift-V in either order to show both, only Quick Track, only the plug-in, or neither. Repeat on compact layout; tucked tabs stay tucked; a full-screen plug-in hides and returns to its floating frame with Shift-V",
        "Quick Track › Track: + MIDI FX / Instrument / Audio FX menus (search, Recent, Danger Audio, Audio Units by developer); cards slide in",
        "Quick Track › Sends: + Send → Create New Bus shows the aux (‹ back); Bus picker; Remove Send; knob shows dB while turning",
        "Quick Track › Output (and the Stereo Out track): Audio FX and Insta-Master; Insta-Master listens to the whole song, puts FINISHER last on the master, sets it and opens it on ASSIST",
        "Mixer: tracks and faders only; EFX RACK n/8 docks the rack in the Plug-ins window above the Mixer (no floating window): drag its bar to resize, ≡ fills the screen, ✕ closes",
        "Fader dock: green ring on the pan knob shows how far left / right",
        "Old project with an AUv3 effect in its rack: it moves to Quick Track Audio FX and still sounds",
        "Scissors: hold on a clip, the cut line follows the snap; let go to cut (snap off = exactly there)",
        "Every clip (MIDI and audio): drag its start / end grabber to resize; ⌥-drag a MIDI clip's edge to stretch its notes",
        "Editor / Mixer bar: tap the ≡ grabber for full screen, tap again to get every window back",
        "BPM in the top bar: drag left / right changes the tempo; a plain tap opens the Tap to Tempo pop-up (tap the pad in time → tempo follows, count shows; drag the slider → number and typed field follow, one undo on let-go; −1 / −0.1 / +0.1 / +1, ½× / 2×, type a value + SET); the display keeps its size and the whole position still shows",
        "B strip › Sends: each SEND knob turns and moves the send; the strip's ✕ closes it (never adds an aux)",
        "Pan knobs (track headers, mixer, fader strip) show L / C / R values; COUNT IN: tap on/off, hold for 1 · 2 · 4 bars; R records with the Play Surface open",
        "P opens and closes the Play Surface every time, even while it's open and typing is on",
        "Pinch out in the piano roll and Tracks area: grid lines get finer (to 1/128 beat); note trims snap to what's shown",
        "Left side: Library and Inspector swap in one spot; Fader/VU opens beside it; dragging wider stops before the arrangement is covered",
        "A plug-in window opens in the Plug-ins dock; ⤢ goes full screen, ⤡ comes back (AUv3 view moves both ways); ‹ PLUG-INS closes",
        "MIDI take with count-in: first note on bar 1 kept, held notes not cut, no double notes",
        "Adding an AUv3 instrument or effect: no crash, it loads and makes sound",
        "Red Clip panel: knobs, keys, readouts, meters and the screen sit on the art and move with the sound",
        "Hold the bar above a rack face: faces wiggle; drag one by its bar to a new place; DONE ends it",
        "PRISM EQ (Audio FX › EQ): double-tap the display adds a band; drag nodes, pinch for Q; spectrum moves with the music; HOLD SOLO; DYNAMIC band's bar moves on loud notes; settings come back after save / reopen",
        "Mixer: track 1 sits at the left edge; meters and the signal trail move inside each fader; COLLAPSE hides trim → READ and the faders run long",
        "Open and close the Mixer / Editor with more tracks than fit: every clip stays on its own track header",
        "Freeze a long track, Bounce in Place, Join two audio regions, Export Mix: the progress card counts up, the screen keeps moving, the result plays; Space waits until it's done",
        "Project menu › Export Mix…: WAV is picked, 24-bit, project rate; switch to MP3 (bit rate row appears, rates stop at 48 kHz), 16-bit WAV (Dither row appears); EXPORT renders, writes, opens the share sheet; the file plays in Files",
        "MASTER › MONO lights and the mix folds to mono in the speakers; tap again for stereo",
        "Tracks area with a trackpad: spread two fingers to zoom in, pinch to zoom out, around the pointer; Shift-pinch changes track height; a finger pinch on the screen still zooms",
        "Track header divider: tap it, or flick right / left: the headers snap between wide and narrow; the name and buttons stay at the left edge",
        "Right-click an empty lane: Create MIDI / Pattern / Session Player Region land on the clicked bar; Select All and Select All Inside Cycle highlight the regions; Delete removes them",
        "Tap track 1's header, Shift-tap track 5: tracks 1 to 5 light; Shift-tap track 3: only it goes dark; right-click one: the menu says 4 Tracks and Color / Duplicate / Delete act on all four",
        "Create Summing Stack: SUM n header with a chevron, the subtracks bracketed in its colour, its name on a tinted lane; a plug-in on SUM n changes the sound of every subtrack; the chevron hides and shows them",
        "Create Folder Stack: SUB n header with no RACK key; its fader / mute / solo change every subtrack; selecting it shows 'Select a track which can host plug-ins.' in the Plug-ins area",
        "Option-drag a region: the original stays, a dashed copy follows on the snap and lands there; Option-drag a note up / sideways: a copy lands on that pitch / beat",
        "Shift-tap regions and notes: each one goes in or out of the selection; Shift-drag on empty space adds to it; move / copy / delete act on all of them",
        "Track menu › Show Patches: the Library opens on Your Patches; tap one to load it onto every selected track; Save Patch with several tracks saves one each",
        "Make a Summing Stack of two instrument tracks with plug-ins and a send to SEND 1; Track menu on SUM n › Save Patch: Library › Track Stack Patches lists it; tap it: a new SUM stack appears below the selection with the same instruments, plug-ins (same settings), send levels and sound; Undo removes it in one step",
        "Library › Sample Folders: drag a kick onto the track headers; a box opens at the finger with Sample to Keyboard / Cancel; Cancel and tapping outside do nothing",
        "Sample to Keyboard: a new green track appears with Q-SAMPLER in its Instrument slot; open the Play Surface, go to C3: C3 plays the kick at its own pitch, C4 an octave up, C0 three octaves down",
        "Drag a sound onto the empty arrangement below the tracks: a new audio track appears with the clip starting on the bar under the finger",
        "Drag an AUv3 instrument (Library › AUv3) onto the track headers: a new track appears with that instrument loaded",
        "Q-Sampler window: Classic / One Shot / Slice / Recorder; drag S and E, the fade squares and (Loop on) the loop band; Snap Zero Crossing keeps clicks out; Slice mode marks the hits, double-tap adds a slice, touch-and-hold removes one; Recorder: Record, play into the mic, Stop: the take loads",
        "Q-Sampler: Follow Tempo on a drum loop, change the song tempo: the loop keeps its pitch and follows; every knob turns like the others (vertical / circular, slow drag fine, double-tap default)"
    ]

    @MainActor static func run() -> [String] { runReport().failures }

    /// Main thread: the Session and the built-in plug-ins' face models live there.
    @MainActor static func runReport() -> Report {
        let all = stages, box = Checker()
        DiagnosticTrail.begin(stages: all.count, build: BuildInfo.label)
        for (i, stage) in all.enumerated() { box.run(stage, index: i, of: all.count) }
        lastReport = box.report.failures.isEmpty ? box.report.summary : box.report.failures.joined(separator: "\n")
        DiagnosticTrail.finish()
        return box.report
    }

    /// The same stages one main-thread turn at a time, so the screen keeps drawing, the
    /// stage's temporary objects are released before the next one starts, and a saved
    /// breadcrumb names the stage that was running if the app stops (DiagnosticTrail).
    @MainActor static func runStaged(progress: @escaping @MainActor (Int, Int, String) -> Void,
                                     completion: @escaping @MainActor (Report) -> Void) {
        let all = stages, box = Checker()
        func step(_ i: Int) {
            guard i < all.count else {
                lastReport = box.report.failures.isEmpty ? box.report.summary : box.report.failures.joined(separator: "\n")
                DiagnosticTrail.finish()
                completion(box.report)
                return
            }
            progress(i, all.count, all[i].name)
            box.run(all[i], index: i, of: all.count)
            DispatchQueue.main.async { MainActor.assumeIsolated { step(i + 1) } }
        }
        DiagnosticTrail.begin(stages: all.count, build: BuildInfo.label)
        step(0)
    }

    /// The checks before the regression list: rack rules, slots, save / restore, the
    /// parameter map, a rendered tone, palettes and meters.
    /// Compare JSON structure, not dictionary ordering. Report paths only: project data
    /// may contain private file paths or opaque plug-in state.
    private static func differingJSONPaths(_ lhs: Any, _ rhs: Any, path: String = "$", limit: Int = 32) -> [String] {
        guard limit > 0 else { return [] }
        if let a = lhs as? [String: Any], let b = rhs as? [String: Any] {
            var result: [String] = []
            for key in Set(a.keys).union(b.keys).sorted() {
                let next = path + "." + key
                if let x = a[key], let y = b[key] {
                    result += differingJSONPaths(x, y, path: next, limit: limit - result.count)
                } else { result.append(next) }
                if result.count >= limit { break }
            }
            return result
        }
        if let a = lhs as? [Any], let b = rhs as? [Any] {
            if a.count != b.count { return [path + ".count"] }
            var result: [String] = []
            for i in a.indices {
                result += differingJSONPaths(a[i], b[i], path: path + "[" + String(i) + "]", limit: limit - result.count)
                if result.count >= limit { break }
            }
            return result
        }
        if let a = lhs as? NSObject, let b = rhs as? NSObject, a.isEqual(b) { return [] }
        return [path]
    }

    @MainActor static func coreChecks(_ check: (Bool, String) -> Void) {

        // Regression: both clip kinds use the same page-to-live viewport mapping.
        for scale in [24.0, 48.0, 96.0, 192.0, 12.0] {
            let live = BeatMap(startBeat: 17.25, pointsPerBeat: scale)
            let page = ArrangePage(beats: 17.25, y: 0, pointsPerBeat: scale)
            for beat in [18.0, 20.0, 32.0] {
                let translated = Double(page.map.x(beat)) - (live.startBeat - page.anchorBeat) * scale
                check(abs(translated - Double(live.x(beat))) < 0.001,
                      "R CLIP ZOOM: page and live grid must agree at every scale")
            }
        }
        // Rack rules
        var rack = Rack()
        guard rack.slots.count > Rack.slotCount, rack.slots.count >= 8 else {
            check(false, "Rack fixture has insufficient slots; cannot safely run legacy rack assertions")
            return
        }
        check(rack.slots.count == Rack.totalSlots && rack.loadedCount == 0, "fresh rack must be 0/8 (8 Efx Rack bays + 8 Quick Track Audio FX)")
        check(rack.isValid, "fresh rack must be valid")
        let trim = TrimProcessor.descriptor.typeID
        for _ in 0..<8 { _ = try? rack.add(typeID: trim) }
        check(rack.loadedCount == 8 && rack.isFull, "eight effects must load")
        var ninthRefused = false
        do { try rack.add(typeID: trim) } catch Rack.RackError.full { ninthRefused = true } catch {}
        check(ninthRefused, "a ninth effect must be refused")
        check(rack.isValid, "eight distinct instance IDs required")
        let idsBefore = rack.loaded.map(\.instanceID)
        try? rack.move(from: 0, to: 7)
        let idsAfter = rack.loaded.map(\.instanceID)
        check(idsBefore.count >= 2 && idsAfter.first == idsBefore[1] && idsAfter.last == idsBefore[0], "reorder must move the instance, not copy it")
        check(Set(idsAfter) == Set(idsBefore), "reorder must keep every instance ID")
        try? rack.remove(at: 3)
        check(rack.loadedCount == 7 && rack.slots[3] == nil, "remove must empty exactly that slot")
        var dupeRack = Rack()
        _ = try? dupeRack.add(typeID: trim)
        _ = try? dupeRack.add(typeID: trim)
        dupeRack.slots[0]?.parameters[TrimProcessor.P.input] = -6
        check(dupeRack.slots[1]?.parameters[TrimProcessor.P.input] == 0, "duplicate instances must not share parameters")
        var unknownRefused = false
        // Unknown effects classify as ordinary Audio FX, so exercise the actual
        // unknown-effect validation rather than the unrelated legacy bay-zone guard.
        let beforeUnknown = dupeRack
        do { try dupeRack.load(typeID: "danger.does-not-exist", into: Rack.slotCount) } catch Rack.RackError.unknownEffect { unknownRefused = true } catch {}
        check(unknownRefused && dupeRack == beforeUnknown, "an unknown effect must not load as a pass-through or modify the chain")

        // Two zones: AUv3 effects → Quick Track Audio FX, 500-series → Efx Rack; Quick FX play first.
        do {
            let au = PluginSource.auv3(AUv3Component(type: 0x61756678, subType: 0x54657374, manufacturer: 0x54657374, name: "Test FX", manufacturerName: "Tester"))
            var z = Rack()
            let a = try? z.add(au)
            let m = try? z.add(typeID: trim)
            check(a != nil && z.slots[Rack.slotCount]?.instanceID == a?.instanceID && z.slots[0]?.instanceID == m?.instanceID,
                  "R QUICK FX: an AUv3 effect must land in Quick Track Audio FX and a 500-series module in the Efx Rack")
            check(z.loadedCount == 1 && z.quickLoaded.count == 1 && z.loaded.count == 2, "R QUICK FX: RACK n/8 must count only the Efx Rack")
            var wrong = false
            do { try z.load(au, into: 3) } catch Rack.RackError.wrongZone { wrong = true } catch {}
            var wrong2 = false
            do { try z.load(typeID: trim, into: Rack.slotCount + 2) } catch Rack.RackError.wrongZone { wrong2 = true } catch {}
            check(wrong && wrong2, "R QUICK FX: AUv3 effects must stay out of the Efx Rack and 500-series modules out of Quick Track")
            var across = false
            do { try z.move(from: 0, to: Rack.slotCount) } catch Rack.RackError.wrongZone { across = true } catch {}
            check(across, "R QUICK FX: a module must never be dragged across zones")
            check(z.processingOrder.first == Rack.slotCount && z.processingOrder.last == Rack.slotCount - 1 && z.processingOrder.count == z.slots.count,
                  "R QUICK FX: the sound must pass Quick Track Audio FX first, then the Efx Rack")
            // No limit on Audio FX: twenty load, the zone grows, they all play before the Efx Rack.
            var many = Rack()
            for _ in 0..<20 { _ = try? many.add(au) }
            check(many.quickLoaded.count == 20 && many.isValid && many.processingOrder.count == many.slots.count
                  && many.processingOrder.prefix(20).allSatisfy { many.slots[$0] != nil },
                  "R QUICK FX: Audio FX must have no limit (twenty load, in order, before the Efx Rack)")
            var midi = MidiRack()
            for _ in 0..<12 { _ = try? midi.add(.internalModule(typeID: ArpModule.descriptor.typeID)) }
            check(midi.loadedCount == 12, "R QUICK FX: MIDI FX must have no limit (twelve load)")
            // An old eight-slot rack: modules keep their bay, AUv3 effects move to Quick Track.
            var old: [RackSlot?] = Array(repeating: nil, count: 8)
            old[2] = z.slots[0]; old[5] = z.slots[Rack.slotCount]
            let mig = Rack.migrated(fromOldSlots: old)
            check(mig.count == Rack.totalSlots && mig[2]?.instanceID == m?.instanceID && mig[Rack.slotCount]?.instanceID == a?.instanceID && mig[5] == nil,
                  "R QUICK FX: older projects must move AUv3 effects to Quick Track and keep 500-series bays")

            // Only plug-ins with a 500-series face are 500-series (2026-11-05): every
            // 500-series module and Red Clip; AUv3s and stock plug-ins drawn in their
            // own window are regular Audio FX for Quick Track, never an Efx Rack bay.
            check(!Rack.isSeries500(au) && Rack.zone(for: au) == .quick,
                  "R 500 SERIES: an AUv3 must not be a 500-series plug-in")
            // PRISM EQ: a regular stock Audio FX, never an Efx Rack bay.
            let prism = PluginSource.internalModule(typeID: PrismEQStock.descriptor.typeID)
            check(!Rack.isSeries500(prism) && Rack.zone(for: prism) == .quick,
                  "R 500 SERIES: PRISM EQ must not be a 500-series plug-in")
            var pz = Rack()
            let pAdded = try? pz.add(prism)
            check(pAdded != nil && pz.slots[Rack.slotCount]?.instanceID == pAdded?.instanceID && pz.loadedCount == 0,
                  "R 500 SERIES: PRISM EQ must land in Quick Track Audio FX, not the Efx Rack")
            var prismRefused = false
            do { try pz.load(prism, into: 0) } catch Rack.RackError.wrongZone { prismRefused = true } catch {}
            check(prismRefused, "R 500 SERIES: an Efx Rack bay must refuse PRISM EQ")
            check(EffectCatalog.loadable.allSatisfy { Rack.isSeries500(.internalModule(typeID: $0.typeID)) }
                  && Rack.isSeries500(.internalModule(typeID: RedClipStock.descriptor.typeID)),
                  "R 500 SERIES: every 500-series module and Red Clip must stay in the Efx Rack")
            // Console E is on every channel strip, never a rack bay or a plug-in (2026-11-17).
            check(!Rack.isSeries500(.internalModule(typeID: ConsoleEStock.typeID)) && StockCatalog.descriptor(for: ConsoleEStock.typeID) == nil
                  && !Series500Entry.all.contains { $0.typeID == ConsoleEStock.typeID },
                  "R 500 SERIES: Console E is gone from the 500 RACK and is no plug-in")
            // The independent 500 RACK and its child faces are separate concepts.
            // Ordinary stock Audio FX, including the container, open their own window.
            let nativeRack = PluginSource.internalModule(typeID: Series500Stock.typeID)
            check(!Rack.isSeries500(nativeRack) && Rack.zone(for: nativeRack) == .quick
                  && Session.opensWindowOnLoad(nativeRack), "R 500 SERIES: the optional 500 RACK is an ordinary Audio FX insert")
            check(StockCatalog.stock(of: .audioEffect).allSatisfy { d in
                      Session.opensWindowOnLoad(.internalModule(typeID: d.typeID)) },
                  "R 500 SERIES: stock audio effects open their own window")
            // A project saved with a non-500-series plug-in in a bay: it moves to Quick Track
            // with its state; the 500-series module keeps its bay.
            var saved: [RackSlot?] = Array(repeating: nil, count: Rack.totalSlots)
            var stray = RackSlot(source: au, parameters: ParameterValues())
            stray.auState = Data([1, 2, 3])
            saved[1] = stray; saved[0] = z.slots[0]
            let fixed = Rack.rehomed(saved)
            check(fixed[1] == nil && fixed[Rack.slotCount]?.instanceID == stray.instanceID && fixed[Rack.slotCount]?.auState == Data([1, 2, 3])
                  && fixed[0]?.instanceID == m?.instanceID,
                  "R 500 SERIES: older projects must move a non-500-series plug-in out of the Efx Rack, keeping its settings")
            var oldRack = Rack(); oldRack.slots = saved
            check(ChainPreset(name: "X", rack: oldRack).makeRack().efxLoaded.allSatisfy { Rack.isSeries500($0.source) },
                  "R 500 SERIES: an Efx Rack chain preset must only recall 500-series modules")
        }

        // Green slots are separate from blue ones and never count toward AUDIO FX n/8.
        var track = Track(name: "T", kind: .midi)
        let fakeMidi = PluginSource.auv3(AUv3Component(type: 0x61756D69, subType: 0x54657374, manufacturer: 0x44616E67, name: "Test MIDI", manufacturerName: "Danger Audio"))
        _ = try? track.midiRack.add(fakeMidi)
        check(track.midiRack.loadedCount == 1 && track.rack.loadedCount == 0, "MIDI FX must not occupy audio slots")
        var midiRefused = false
        do { try track.rack.add(fakeMidi) } catch Rack.RackError.unknownEffect { midiRefused = true } catch {}
        check(midiRefused, "a MIDI processor must be refused by the audio rack")
        let fakeInst = PluginSource.auv3(AUv3Component(type: 0x61756D75, subType: 0x53796E74, manufacturer: 0x44616E67, name: "Test Synth", manufacturerName: "Danger Audio"))
        track.instrument = InstrumentSlot(source: fakeInst)
        check(track.instrument?.displayName == "Test Synth", "instrument slot must hold the plug-in")
        check(Track(name: "B", kind: .bus).supportsInstrument == false, "buses must not take instruments")
        check(AUv3Component.fourCC(0x61756D75) == "aumu", "four-char codes must print")
        if let data = try? JSONEncoder().encode(track), let back = try? JSONDecoder().decode(Track.self, from: data) {
            check(back == track, "a track with AUv3 slots must round-trip")
        } else {
            check(false, "track with AUv3 slots failed to encode/decode")
        }

        // Chain recall makes new instances
        let chain = ChainPreset(name: "T", rack: dupeRack)
        let recalled = chain.makeRack()
        check(recalled.loadedCount == 2, "chain recall must restore the modules")
        check(Set(recalled.loaded.map(\.instanceID)).isDisjoint(with: Set(dupeRack.loaded.map(\.instanceID))), "chain recall must mint new instance IDs")
        check(recalled.slots[0]?.parameters[TrimProcessor.P.input] == -6, "chain recall must keep parameter values")

        // Project save / restore round-trip
        // A new project starts with no tracks, so the test makes its own two.
        var project = Project.new(name: "SelfTest")
        project.tracks = [Track(name: "AUDIO 1", kind: .audio), Track(name: "MIDI 1", kind: .midi)]
        project.tracks[0].rack = dupeRack
        project.tracks[0].rack.promoteLegacy500()
        project.tracks[0].faderDecibels = -3.5
        project.tracks[1].testSignal = TestSignal(frequencyHz: 440, levelDecibels: -12)
        do {
            let data = try JSONEncoder().encode(project)
            let decoded = try JSONDecoder().decode(Project.self, from: data)
            let back = try ProjectStore.migrate(decoded)
            var trace = ""
            if back != project {
                let stage = decoded == project ? "migration" : "decode"
                do {
                    let before = try JSONSerialization.jsonObject(with: data)
                    let after = try JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded == project ? back : decoded))
                    let paths = differingJSONPaths(before, after)
                    trace = " | first divergent stage: " + stage + " | differing JSON paths: " + (paths.isEmpty ? "none (inspect nonserialized state)" : paths.joined(separator: ", "))
                } catch {
                    trace = " | first divergent stage: " + stage + " | comparison failed: " + String(describing: error)
                }
            }
            check(back == project, "project must survive a JSON round-trip unchanged" + trace)
            let native = back.tracks[0].rack.quickLoaded.first { $0.source.internalTypeID == Series500Stock.typeID }
            let nested = Series500InsertState.decoded(native?.auState)
            check(native != nil && nested.bays[0]?.parameters[TrimProcessor.P.input] == -6
                  && nested.bays[1]?.parameters[TrimProcessor.P.input] == 0,
                  "R 500 SERIES: nested parameter values and independent bays survive save and restore")
            check(back.tracks[0].rack.efxLoaded.isEmpty, "R 500 SERIES: restored projects contain no permanent rack bays")
        } catch {
            check(false, "project encode/decode threw: \(error)")
        }

        // A malformed/legacy session must never let two channels reuse one DSP identity.
        // This is the exact failure mode that can make a Gain insert on one track affect another.
        var sharedIdentityProject = Project.new(name: "SharedDSPIdentity")
        sharedIdentityProject.tracks = [Track(name: "GAIN SOURCE", kind: .audio), Track(name: "OTHER TRACK", kind: .audio)]
        let sharedGain = RackSlot(source: .internalModule(typeID: TrimProcessor.descriptor.typeID),
                                  parameters: TrimProcessor.descriptor.defaults)
        sharedIdentityProject.tracks[0].rack.slots[Rack.slotCount] = sharedGain
        sharedIdentityProject.tracks[1].rack.slots[Rack.slotCount] = sharedGain
        sharedIdentityProject.tracks[1].automation = [
            AutomationLane(target: .parameter(instance: sharedGain.instanceID, id: TrimProcessor.P.input))
        ]
        // Gain is a 500-series module: migration moves it into each track's 500 RACK insert, so
        // its identity is read wherever it lives (its own slot, or its bay inside the insert).
        func gainID(_ track: Track) -> UUID? {
            for slot in track.rack.loaded {
                if slot.source.internalTypeID == TrimProcessor.descriptor.typeID { return slot.instanceID }
                guard slot.source.internalTypeID == Series500Stock.typeID else { continue }
                if let bay = Series500InsertState.decoded(slot.auState).bays.compactMap({ $0 })
                    .first(where: { $0.source.internalTypeID == TrimProcessor.descriptor.typeID }) { return bay.instanceID }
            }
            return nil
        }
        if let isolated = try? ProjectStore.migrate(sharedIdentityProject),
           let firstID = gainID(isolated.tracks[0]),
           let secondID = gainID(isolated.tracks[1]) {
            check(firstID != secondID, "R DSP ISOLATION: identical plug-in IDs on separate tracks must be repaired to independent instances")
            check(firstID == sharedGain.instanceID,
                  "R DSP ISOLATION: the first owner must retain its original plug-in identity")
            check(isolated.tracks[1].automation.first?.target == .parameter(instance: secondID, id: TrimProcessor.P.input),
                  "R DSP ISOLATION: automation must follow the repaired plug-in identity on its own track")
            check((try? ProjectStore.migrate(isolated)) == isolated,
                  "R DSP ISOLATION: opening a repaired project again must not change any identity")
        } else {
            check(false, "R DSP ISOLATION: a project with duplicate plug-in IDs must still open")
        }

        // The old Step Sequencer MIDI FX was removed (2026-11-06): an old project that used it
        // opens with its MIDI regions kept and the MIDI FX slot left empty. BreaKing
        // ("danger.breakboss") is built in: its instrument opens as BreaKing.
        var oldBB = Project.new(name: "OldBreakBoss")
        oldBB.tracks = [Track(name: "BREAKBOSS", kind: .midi)]
        oldBB.tracks[0].instrument = InstrumentSlot(source: .internalModule(typeID: "danger.breakboss"))
        while oldBB.tracks[0].midiRack.slots.isEmpty { oldBB.tracks[0].midiRack.slots.append(nil) }
        oldBB.tracks[0].midiRack.slots[0] = MidiSlot(source: .internalModule(typeID: "danger.stepseq"))
        oldBB.tracks[0].regions = [Region(kind: .midi, name: "Pattern", startBeats: 0, lengthBeats: 4, looped: true)]
        oldBB.tracks[0].regions[0].notes = [MidiNote(pitch: 48, startBeats: 0, lengthBeats: 0.25, velocity: 100)]
        if let back = try? ProjectStore.migrate(oldBB) {
            check(back.tracks[test: 0].map { $0.instrument?.source == PluginSource.internalModule(typeID: BreaKingStock.typeID) } == true,
                  "R BREAKING BUILT IN: a project's BreaKing instrument opens as the built-in BreaKing")
            check(back.tracks[test: 0].map { $0.midiRack.slots[0] == nil } == true, "R BREAKING BUILT IN: an old project's STEP SEQUENCER MIDI FX must be dropped on open")
            check(back.tracks[test: 0]?.regions.count == 1 && back.tracks[test: 0]?.regions[test: 0]?.notes.count == 1, "R BREAKING BUILT IN: the track's MIDI regions and notes must stay")
        } else { check(false, "R BREAKING BUILT IN: a BreaKing project must open") }
        BreaKingSelfTest.run(check)

        // A song that used a plug-in since removed from the app (one this build has no type for)
        // opens with that slot empty, its automation lanes gone, and the rest of the chain intact.
        var oldFX = Project.new(name: "RemovedPlugin")
        oldFX.tracks = [Track(name: "VOX", kind: .audio)]
        let gone = RackSlot(source: .internalModule(typeID: "danger.removed.selftest"), parameters: [:])
        let kept = RackSlot(source: .internalModule(typeID: "danger.halo"), parameters: [:])
        let fxAt = Rack.slotCount
        while oldFX.tracks[0].rack.slots.count < fxAt + 2 { oldFX.tracks[0].rack.slots.append(nil) }
        oldFX.tracks[0].rack.slots[fxAt] = gone
        oldFX.tracks[0].rack.slots[fxAt + 1] = kept
        oldFX.tracks[0].automation = [AutomationLane(target: .parameter(instance: gone.instanceID, id: "x.mix")), AutomationLane(target: .volume)]
        if let back = try? ProjectStore.migrate(oldFX), let rack = back.tracks[test: 0]?.rack {
            check(!rack.slots.contains { $0?.instanceID == gone.instanceID } && rack.slots.contains { $0?.instanceID == kept.instanceID },
                  "R REMOVED PLUG-IN: its slot opens empty and the next plug-in in the chain stays")
            check(back.tracks[test: 0]?.automation.map(\.target) == [.volume], "R REMOVED PLUG-IN: its automation lanes are dropped, the rest stay")
        } else { check(false, "R REMOVED PLUG-IN: a song that used a removed plug-in must open") }

        // Parameter map
        let spec = ParameterSpec(id: "t.hz", label: "HZ", minimum: 20, maximum: 20000, defaultValue: 1000, unit: .hertz, taper: .logarithmic)
        check(abs(spec.denormalized(spec.normalized(632)) - 632) < 0.01, "log taper must round-trip")
        check(abs(spec.denormalized(0.5) - 632.46) < 0.5, "log taper midpoint must be the geometric middle")
        check(spec.clamped(.nan) == 1000, "NaN must clamp to the default")
        let toggle = ParameterSpec.toggle("t.on", label: "ON")
        check(toggle.clamped(0.7) == 1 && toggle.formatted(1) == "ON", "toggle must round and format")
        check(abs(LongFader.decibels(forPosition: LongFader.position(forDecibels: -7.3)) - -7.3) < 0.01, "fader curve must round-trip")
        check(LongFader.decibels(forPosition: 0) == -120, "fader bottom is -inf")

        // Engine: render a known tone through TRIM at -6 dB and measure the peak.
        let liveClock = ModuleClock.host
        let engine = AudioEngine()
        check(ModuleClock.host === liveClock && !engine.ownsAudioDevice, "R DIAGNOSTICS: an offline engine leaves the production clock installed")
        engine.start()
        check(!engine.health.running && engine.midiClock.destinationNames.isEmpty && engine.outputPortTypes.isEmpty,
              "R DIAGNOSTICS: an offline engine cannot start hardware or publish MIDI ports")
        var p = Project.new(name: "Render")
        p.tracks = [Track(name: "T", kind: .audio)]
        p.tracks[0].testSignal = TestSignal(frequencyHz: 1000, levelDecibels: 0)
        // Test the real optional insert, not the retired permanent rack route.
        var trimState = Series500InsertState()
        trimState.load(.internalModule(typeID: trim), at: 0)
        trimState.bays[0]?.parameters[TrimProcessor.P.output] = -6
        let insert = trimState.insertSlot()
        let trimIndex = Rack.slotCount
        while p.tracks[0].rack.slots.count <= trimIndex { p.tracks[0].rack.slots.append(nil) }
        p.tracks[0].rack.slots[trimIndex] = insert
        p.monitorLevel = 1
        check(insert.bypassed && trimState.bays[0]?.bypassed == true,
              "R 500 SERIES: a new rack and its module must both default OFF")
        engine.apply(p)
        let defaultPeak = engine.offlinePeak(frames: 48000)
        check(abs(Double(defaultPeak) - 1) < 0.02, "R 500 SERIES: default OFF passes unity")
        p.tracks[0].rack.slots[trimIndex]?.bypassed = false
        trimState.bays[0]?.bypassed = false
        p.tracks[0].rack.slots[trimIndex]?.auState = trimState.encoded()
        engine.apply(p)
        // The host crossfades a newly enabled insert. Measure after that transition so
        // this assertion tests TRIM's settled -6 dB gain rather than the bypass ramp.
        let peak = engine.offlinePeak(frames: 48000, measureFrom: 24000)
        let expected = Gain.linear(fromDecibels: -6.0)
        check(abs(Double(peak) - expected) < 0.02, String(format: "TRIM at -6 dB must give a %.3f peak (got %.3f)", expected, peak))

        // Bypass must pass the dry signal at unity.
        trimState.bays[0]?.bypassed = true
        p.tracks[0].rack.slots[trimIndex]?.auState = trimState.encoded()
        engine.apply(p)
        let bypassPeak = engine.offlinePeak(frames: 48000)
        check(abs(Double(bypassPeak) - 1.0) < 0.02, String(format: "bypassed TRIM must pass unity (got %.3f)", bypassPeak))

        // Dry/Wet uses the host's control law; compare the settled correlated blend.
        trimState.bays[0]?.bypassed = false
        trimState.bays[0]?.dryWet = 0.5
        p.tracks[0].rack.slots[trimIndex]?.auState = trimState.encoded()
        engine.apply(p)
        let halfPeak = engine.offlinePeak(frames: 48000, measureFrom: 24000)
        let wetShare: Double = MixLaw.wet(0.5)
        let halfExpected = 1 - wetShare + wetShare * expected
        check(abs(Double(halfPeak) - halfExpected) < 0.02,
              String(format: "50 %% dry/wet must follow the host mix law (expected %.3f, got %.3f)", halfExpected, halfPeak))

        // Mute must silence after the fade.
        p.tracks[0].mute = true
        engine.apply(p)
        let mutedPeak = engine.offlinePeak(frames: 48000, measureFrom: 24000)
        check(mutedPeak < 0.001, String(format: "muted track must be silent (got %.4f)", mutedPeak))

        // Colour palettes (Settings › Appearance): spec tokens, fallback, contrast, stacking.
        let paletteFailures = PaletteSelfTest.failures()
        check(paletteFailures.isEmpty, paletteFailures.joined(separator: "; "))
        // App-drawn menus: pages, back, close, innermost context area under the finger.
        let menuFailures = DAWMenuSelfTest.failures()
        check(menuFailures.isEmpty, menuFailures.joined(separator: "; "))
        // Shell theme (Settings › App › Appearance): Spatial / Precision Dark, saved, independent of the palette.
        let themeFailures = ShellThemeSelfTest.failures()
        check(themeFailures.isEmpty, themeFailures.joined(separator: "; "))
        // R PRECISION DARK: its charcoal palette and neon, the master tap, the vector scope and
        // correlation maths (UI/PrecisionShell.swift).
        let precisionFailures = PrecisionSelfTest.failures()
        check(precisionFailures.isEmpty, "R PRECISION DARK: " + precisionFailures.joined(separator: "; "))
        // R MOTION: open / close motion (UI/Motion.swift): timings, curves, Reduce Motion.
        let motionFailures = MotionSelfTest.failures()
        check(motionFailures.isEmpty, "R MOTION: " + motionFailures.joined(separator: "; "))
        // R MENU SECTIONS: the audio clip menu's folding, movable sections (Model/MenuSectionOrder.swift).
        let menuSectionFailures = MenuSectionOrderSelfTest.failures()
        check(menuSectionFailures.isEmpty, "R MENU SECTIONS: " + menuSectionFailures.joined(separator: "; "))
        // R STACK FOLD: a track stack's subtracks drop from behind the main as one block
        // (Model/StackFold.swift).
        let foldFailures = StackFoldSelfTest.failures()
        check(foldFailures.isEmpty, "R STACK FOLD: " + foldFailures.joined(separator: "; "))
        // R NOTICE: the notice pill at the top (UI/NoticePill.swift): hold time, place under the
        // export chip, width limits, the arrival spring, Reduce Motion.
        let noticeFailures = NoticePillSelfTest.failures()
        check(noticeFailures.isEmpty, "R NOTICE: " + noticeFailures.joined(separator: "; "))
        // R SWIPE: Quick Track's swipe-down (Model/SwipeDismiss.swift): 1:1 follow, distance or
        // flick, the finger's speed.
        let swipeFailures = SwipeDismissSelfTest.failures()
        check(swipeFailures.isEmpty, "R SWIPE: " + swipeFailures.joined(separator: "; "))
        do {
            // The mixer's ladder (drawn in one Canvas now): same lit / hold rules as the 40 views it replaced.
            let full = AltMeterScale.fraction(0)
            check(AltSegmentMeter.segmentLit(0, of: 40, litFraction: 0.01) && !AltSegmentMeter.segmentLit(0, of: 40, litFraction: 0)
                  && AltSegmentMeter.segmentLit(39, of: 40, litFraction: 1) && !AltSegmentMeter.segmentLit(39, of: 40, litFraction: 0.97)
                  && (0..<40).filter { AltSegmentMeter.segmentLit($0, of: 40, litFraction: full) }.count == Int((full * 40).rounded(.up)),
                  "R ALT METER: a ladder lights every segment the level reaches into, and none at rest")
            check(AltSegmentMeter.segmentHolds(20, of: 40, holdFraction: 0.52) && !AltSegmentMeter.segmentHolds(21, of: 40, holdFraction: 0.52)
                  && (0..<40).allSatisfy { !AltSegmentMeter.segmentHolds($0, of: 40, holdFraction: 0) }
                  && (0..<40).filter { AltSegmentMeter.segmentHolds($0, of: 40, holdFraction: 0.3) }.count == 1,
                  "R ALT METER: the peak hold lights exactly one segment, none at rest")
        }

    }
}

// MARK: - Regression checks (one per bug fixed; they stay forever)

@MainActor extension SelfTest {
    /// Every regression stage in run order (one per bug fixed; they stay forever).
    static var regressionStages: [Stage] {
        [
            Stage("midiPlayer") { check in midiPlayerRegressions(check) },
            Stage("export") { check in exportRegressions(check) },
            Stage("scaleLock") { check in scaleLockRegressions(check) },
            Stage("scaleSnap") { check in scaleSnapRegressions(check) },
            Stage("scaleFit") { check in scaleFitRegressions(check) },
            Stage("Flashback") { check in FlashbackSelfTest.run(check) },
            Stage("MIDITake") { check in MIDITakeSelfTest.run(check) },
            Stage("InternalMIDI") { check in InternalMIDISelfTest.run(check) },
            Stage("MIDIKeyboard") { check in MIDIKeyboardSelfTest.run(check) },
            Stage("MIDIRecordTarget") { check in midiRecordTargetRegressions(check) },
            Stage("TrackPlayback") { check in TrackPlaybackSelfTest.run(check) },
            Stage("MasterPitch") { check in MasterPitchModelSelfTest.run(check) },
            Stage("RegionQuantize") { check in RegionQuantizeSelfTest.run(check) },
            Stage("ClipTrim") { check in ClipTrimSelfTest.run(check); midiGroupTrimRegressions(check) },
            Stage("VelocityParity") { check in VelocityParitySelfTest.run(check) },
            Stage("VelocityColours") { check in VelocityColoursSelfTest.run(check) },
            Stage("PluginControls") { check in PluginControlsSelfTest.run(check) },
            Stage("pluginControlsDSP") { check in pluginControlsDSPRegressions(check) },
            Stage("stockFactoryPreset") { check in stockFactoryPresetRegressions(check) },
            Stage("moduleFactoryPreset") { check in moduleFactoryPresetRegressions(check) },
            Stage("DeviceRoute") { check in DeviceRouteSelfTest.run(check) },
            Stage("Spaces") { check in SpacesSelfTest.run(check) },
            Stage("MixerFolder") { check in MixerFolderSelfTest.run(check) },
            Stage("GhostNotes") { check in GhostNotesSelfTest.run(check) },
            Stage("RollJoin") { check in RollJoinSelfTest.run(check) },
            Stage("ChordTheory") { check in ChordTheorySelfTest.run(check) },
            Stage("ChordTools") { check in chordToolsSessionRegressions(check) },
            Stage("rollJoinSession") { check in rollJoinSessionRegressions(check) },
            Stage("midiLearn") { check in midiLearnRegressions(check) },
            Stage("transportButton") { check in transportButtonRegressions(check) },
            Stage("clockSync") { check in clockSyncRegressions(check) },
            Stage("controlSurface") { check in controlSurfaceRegressions(check) },
            Stage("libraryPages") { check in libraryPagesRegressions(check) },
            Stage("auv3Preset") { check in auv3PresetRegressions(check) },
            Stage("punch") { check in punchRegressions(check) },
            Stage("pluginWindow") { check in pluginWindowRegressions(check) },
            Stage("projectRecall") { check in projectRecallRegressions(check) },
            Stage("projectInterchange") { check in ProjectInterchangeSelfTest.run(check) },
            Stage("monitor") { check in monitorRegressions(check) },
            Stage("audioTrack") { check in audioTrackRegressions(check) },
            Stage("mixer") { check in mixerRegressions(check) },
            Stage("trackFocus") { check in trackFocusRegressions(check) },
            Stage("newTrack") { check in newTrackRegressions(check) },
            Stage("keyFocus") { check in keyFocusRegressions(check) },
            Stage("getStarted") { check in getStartedRegressions(check) },
            Stage("immersive") { check in immersiveRegressions(check) },
            Stage("heldKeys") { check in heldKeysRegressions(check) },
            Stage("panelZoom") { check in panelZoomRegressions(check) },
            Stage("redClipPanel") { check in redClipPanelRegressions(check) },
            Stage("session") { check in sessionRegressions(check) },
            Stage("analysis") { check in analysisRegressions(check) },
            Stage("MidiKey") { check in MidiKeySelfTest.run(check) },
            Stage("flex") { check in flexRegressions(check) },
            Stage("noteTune") { check in noteTuneRegressions(check) },
            Stage("prismEQ") { check in prismEQRegressions(check) },
            Stage("prismLinear") { check in prismLinearRegressions(check) },
            Stage("prismRange") { check in prismRangeRegressions(check) },
            Stage("prismPro") { check in prismProRegressions(check) },
            Stage("prismTools") { check in prismToolsRegressions(check) },
            Stage("delayCompensation") { check in delayCompensationRegressions(check) },
            Stage("effectHardware") { check in effectHardwareRegressions(check) },
            Stage("audioEditor") { check in audioEditorRegressions(check) },
            Stage("channelStrip") { check in channelStripRegressions(check) },
            Stage("trackStack") { check in trackStackRegressions(check) },
            Stage("stackPatch") { check in stackPatchRegressions(check) },
            Stage("stepSequencer") { check in stepSequencerRegressions(check) },
            Stage("trackRouting") { check in trackRoutingRegressions(check) },
            Stage("signalFlow") { check in signalFlowRegressions(check) },
            Stage("quickSampler") { check in quickSamplerRegressions(check) },
            Stage("audioTakesChords") { check in audioTakesChordsRegressions(check) },
            Stage("prismEQSession") { check in prismEQSessionRegressions(check) },
            Stage("prismSidechainSession") { check in prismSidechainSessionRegressions(check) },
            Stage("libraryDragAndTempo") { check in libraryDragAndTempoRegressions(check) },
            Stage("midiFileDrop") { check in midiFileDropRegressions(check) },
            Stage("MIDIPattern") { check in MIDIPatternSelfTest.run(check) },
            Stage("settings") { check in settingsRegressions(check) },
            Stage("projectsDeck") { check in projectsDeckRegressions(check) },
            Stage("ProjectRename") { check in ProjectRenameSelfTest.run(check) },
            Stage("UndoHistory") { check in UndoHistorySelfTest.run(check) },
            Stage("projectRename") { check in projectRenameRegressions(check) },
            Stage("ProjectTemplate") { check in ProjectTemplateSelfTest.run(check) },
            Stage("projectTemplate") { check in projectTemplateRegressions(check) },
            Stage("NewTape") { check in NewTapeSelfTest.run(check) },
            Stage("newTape") { check in newTapeRegressions(check) },
            Stage("Downshift") { check in DownshiftSelfTest.run(check) },
            Stage("Kit") { check in KitSelfTest.run(check) },
            Stage("ClipMenu") { check in ClipMenuSelfTest.run(check) },
            Stage("StemCycle") { check in StemCycleSelfTest.run(check) },
            Stage("kitRegistry") { check in kitRegistryRegressions(check) },
            Stage("Timeline") { check in TimelineSelfTest.run(check) },
            Stage("SongEnd") { check in SongEndSelfTest.run(check) },
            Stage("ArrangementMarkers") { check in ArrangementMarkerSelfTest.run(check) },
            Stage("ChordTrack") { check in chordTrackRegressions(check) },
            Stage("ArrangementSections") { check in arrangementSectionRegressions(check) },
            Stage("Cycle") { check in CycleSelfTest.run(check) },
            Stage("LibrarySearch") { check in LibrarySearchSelfTest.run(check) },
            Stage("PluginFolders") { check in PluginFoldersSelfTest.run(check) },
            Stage("PluginBlurbs") { check in PluginBlurbsSelfTest.run(check) },
            Stage("HelpTips") { check in HelpTipsSelfTest.run(check) },
            Stage("LibraryAccordion") { check in LibraryAccordionSelfTest.run(check) },
            Stage("ToolbarOrder") { check in ToolbarOrderSelfTest.run(check) },
            Stage("SoundNameTags") { check in SoundNameTagsSelfTest.run(check) },
            Stage("AutoAnalysis") { check in AutoAnalysisSelfTest.run(check) },
            Stage("MS26BuiltIn") { check in MS26BuiltInSelfTest.run(check) },
            Stage("BuiltInApps") { check in BuiltInAppsSelfTest.run(check) },
            Stage("RetiredModules") { check in RetiredModulesSelfTest.run(check) },
            Stage("downshiftZone") { check in
                let src = PluginSource.internalModule(typeID: DownshiftStock.descriptor.typeID)
                check(!Rack.isSeries500(src) && Rack.zone(for: src) == .quick && Session.opensWindowOnLoad(src)
                      && StockCatalog.stock(of: .audioEffect).contains { $0.typeID == DownshiftStock.descriptor.typeID },
                      "R DOWNSHIFT: a stock Audio FX (Audio FX slots, its own window), never 500-series")
            },
            Stage("glow") { check in glowRegressions(check) },
            Stage("module500") { check in module500Regressions(check) },
            Stage("faderDockScope") { check in faderDockScopeRegressions(check) },
            Stage("performance") { check in performanceRegressions(check) },
            Stage("latency") { check in latencyRegressions(check) },
            Stage("sendMode") { check in sendModeRegressions(check) },
            Stage("sendBlend") { check in sendBlendRegressions(check) },
            Stage("pluginSlot") { check in pluginSlotRegressions(check) },
            Stage("rackBay") { check in rackBayRegressions(check) },
            Stage("pluginSlotDrop") { check in pluginSlotDropRegressions(check) },
            Stage("midiRecordPoint") { check in midiRecordPointRegressions(check) },
            Stage("waveform") { check in waveformRegressions(check) },
            Stage("memory") { check in memoryRegressions(check) },
            Stage("fileLoading") { check in fileLoadingRegressions(check) },
            Stage("sampleReference") { check in sampleReferenceRegressions(check) },
            Stage("copyDrag") { check in copyDragRegressions(check) },
            Stage("clipPaste") { check in clipPasteRegressions(check) },
            Stage("paint") { check in paintRegressions(check) },
            Stage("meterAccuracy") { check in meterAccuracyRegressions(check) },
        ]
    }

    /// The Fader window's moving waveform and peak / clip light (2026-11-04).
    static func faderDockScopeRegressions(_ check: (Bool, String) -> Void) {
        // Which clips the box draws: the selected one, else every clip on the selected track.
        var p = Project.new()
        var a = Track(name: "A", kind: .audio), b = Track(name: "B", kind: .audio)
        let r1 = Region(kind: .audio, name: "R1", startBeats: 0, lengthBeats: 4)
        let r2 = Region(kind: .audio, name: "R2", startBeats: 8, lengthBeats: 4)
        let r3 = Region(kind: .midi, name: "R3", startBeats: 0, lengthBeats: 4)
        a.regions = [r1, r2]; b.regions = [r3]
        p.tracks = [a, b]
        check(DockScope.sources(in: p, selectedRegionID: nil, channelID: a.id).map(\.region.id) == [r1.id, r2.id],
              "R FADER SCOPE: with no clip selected the box must draw every clip on the selected track")
        check(DockScope.sources(in: p, selectedRegionID: r3.id, channelID: a.id).map(\.region.id) == [r3.id],
              "R FADER SCOPE: a selected clip must be the one the box draws")
        check(DockScope.sources(in: p, selectedRegionID: nil, channelID: UUID()).isEmpty,
              "R FADER SCOPE: a bus or the master has no clips to draw")

        // Where the playhead falls in the clip: trimmed and looped like the region.
        var trimmed = Region(kind: .audio, name: "T", startBeats: 4, lengthBeats: 4)
        trimmed.offsetBeats = 1
        check(abs((DockScope.contentFraction(region: trimmed, beat: 4, contentBeats: 8) ?? -1) - 0.125) < 1e-9,
              "R FADER SCOPE: a trimmed clip must start drawing at its trim point")
        check(DockScope.contentFraction(region: trimmed, beat: 3.9, contentBeats: 8) == nil
              && DockScope.contentFraction(region: trimmed, beat: 8, contentBeats: 8) == nil,
              "R FADER SCOPE: nothing is drawn outside the region")
        var looped = Region(kind: .audio, name: "L", startBeats: 0, lengthBeats: 16)
        looped.looped = true
        check(abs((DockScope.contentFraction(region: looped, beat: 9, contentBeats: 4) ?? -1) - 0.25) < 1e-9,
              "R FADER SCOPE: a looped clip must repeat its waveform")

        // The peak indicator latches the loudest peak and the clip light until tapped.
        let m = ChannelMeter()
        var t = ChannelTelemetry()
        t.peakLeft = 0.5; t.prePeakLeft = 0.5
        t.peakRight = 0.125; t.prePeakRight = 0.125
        m.apply(t, dt: 1.0 / 60, fresh: true)
        check(m.leftDecibels > m.rightDecibels + 10 && m.holdLeft > m.holdRight + 10,
              "R STEREO METER: left and right retain separate signal and peak-hold levels in one channel")
        check(abs(m.peakHoldDecibels - Gain.decibels(fromLinear: 0.5)) < 0.01 && !m.clipped,
              "R FADER PEAK: the peak indicator must show the loudest peak")
        t.peakLeft = 0.1; t.prePeakLeft = 0.1
        for _ in 0..<200 { m.apply(t, dt: 1.0 / 60, fresh: true) }
        check(abs(m.peakHoldDecibels - Gain.decibels(fromLinear: 0.5)) < 0.01,
              "R FADER PEAK: the held peak must not fall back on its own")
        t.peakRight = 1.2; t.prePeakRight = 1.2; t.clipped = true; t.preClipped = true
        m.apply(t, dt: 1.0 / 60, fresh: true)
        check(m.clipped && DockScope.isOver(clipped: m.clipped, peakDecibels: m.peakHoldDecibels) && m.peakHoldDecibels > 0,
              "R FADER PEAK: a clip must light the clip light")
        check(DockScope.peakText(m.peakHoldDecibels).hasPrefix("+"), "R FADER PEAK: a peak over 0 dBFS reads with a +")
        m.resetClip()
        check(!m.clipped && m.peakHoldDecibels <= -90 && DockScope.peakText(m.peakHoldDecibels) == "-∞",
              "R FADER PEAK: tapping the clip light must clear it and the held peak")
    }

    /// Library drag and drop and the top bar's tempo slider (2026-11-03).
    static func libraryDragAndTempoRegressions(_ check: (Bool, String) -> Void) {
        // Payloads survive the trip through the drag pasteboard, folder bookmark included.
        let bookmark = Data([1, 2, 3, 4])
        let folder = DragPayload(kind: .folder, fileURL: URL(fileURLWithPath: "/tmp/Kicks"), scopeBookmark: bookmark)
        let back = DragPayload.decode(folder.encoded)
        check(back?.kind == .folder && back?.fileURL?.lastPathComponent == "Kicks" && back?.scopeBookmark == bookmark,
              "DRAG: a sample folder payload must decode with its folder and bookmark")
        let plugin = DragPayload(kind: .plugin, source: .internalModule(typeID: "danger.ms26"), pluginKind: .instrument)
        check(DragPayload.decode(plugin.encoded)?.pluginKind == .instrument, "DRAG: an instrument payload must decode as an instrument")
        check(DragPayload.decode("hello") == nil, "DRAG: text that is not ours must be ignored")
        // A drag starting closes an open app-drawn menu (its catcher would block the drop).
        let menu = DAWMenuPresenter()
        menu.open(anchor: .zero, content: AnyView(Text("menu")))
        _ = plugin.itemProvider
        check(!menu.isOpen, "DRAG: starting a Library drag must close the open menu")
        // A dropped folder lays its sounds end to end.
        let a = UUID(), b = UUID()
        let laid = Session.endToEnd([(a, "A", 4), (b, "B", 2.5)], from: 8)
        check(laid.count == 2 && laid[0].startBeats == 8 && laid[1].startBeats == 12 && laid[1].endBeats == 14.5 && laid[1].audioClipID == b,
              "DRAG: folder sounds must be placed end to end from the drop beat")
        // Tempo slider: 2 pt per BPM, whole steps, clamped to the range.
        check(TempoSlider.tempo(start: 120, dx: 20) == 130, "TEMPO: dragging right 20 pt must add 10 BPM")
        check(TempoSlider.tempo(start: 120, dx: -8) == 116, "TEMPO: dragging left must slow down in whole BPM")
        check(TempoSlider.tempo(start: 30, dx: -1000) == Session.tempoRange.lowerBound, "TEMPO: the slider must stop at 20 BPM")
        check(TempoSlider.tempo(start: 390, dx: 1000) == Session.tempoRange.upperBound, "TEMPO: the slider must stop at 400 BPM")
        // Top-bar display: the full BAR:BEAT:TICK, zero-padded, so its width never changes.
        check(ShellTopBarLCD.position(beats: 0, beatsPerBar: 4) == "001:01:000", "LCD: the start must read 001:01:000")
        check(ShellTopBarLCD.position(beats: 33.5, beatsPerBar: 4) == "009:02:480", "LCD: bar 9 beat 2 half must read 009:02:480")
        check(ShellTopBarLCD.position(beats: 3995.25, beatsPerBar: 4).count == 10, "LCD: a long song must keep the full 10-character position")
        check(ShellTopBarLCD.time(seconds: 2.7) == "00:02" && ShellTopBarLCD.time(seconds: 754) == "12:34", "LCD: song time must read MM:SS")
        check(ShellTopBarLCD.time(seconds: 3735) == "1:02:15" && ShellTopBarLCD.time(seconds: -1) == "00:00", "LCD: song time past an hour reads H:MM:SS, never negative")
    }

    /// MIDI player: a rebuilt plan mid-play must not replay notes behind the playhead
    /// (recorded notes re-fired and cut the held note); notes a hair before the record start
    /// are kept on the start beat; count-in noodling is not recorded.
    static func midiPlayerRegressions(_ check: (Bool, String) -> Void) {
        let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 64)
        let inbox = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 4)
        defer { out.deallocate(); inbox.deallocate() }
        func noteOns(_ n: Int) -> Int { (0..<n).filter { out[$0].b0 & 0xF0 == 0x90 && out[$0].b2 > 0 }.count }
        var host = HostTiming(tempo: 120, beat: 0, playing: true, recording: false, sampleRate: 48000, valid: true, recordFromBeat: 0)
        let frames = 480    // 0.02 beat at 120 BPM / 48 kHz

        let planA = MidiPlan(events: [.init(beat: 0, pitch: 60, velocity: 100), .init(beat: 0.5, pitch: 60, velocity: 0),
                                      .init(beat: 2, pitch: 62, velocity: 100), .init(beat: 2.5, pitch: 62, velocity: 0)])
        let player = MidiTrackPlayer()
        let first = player.process(frames: frames, host: host, plan: planA, incoming: inbox, incomingCount: 0, out: out, capacity: 64)
        check(noteOns(first) == 1, "R MIDI: the note on beat 1 must play once")
        // A note is recorded behind the playhead (beat 0.01) and the plan is rebuilt.
        let planB = MidiPlan(events: planA.events + [.init(beat: 0.01, pitch: 64, velocity: 100), .init(beat: 0.3, pitch: 64, velocity: 0)])
        host.beat = 0.02; host.frame = 480
        let second = player.process(frames: frames, host: host, plan: planB, incoming: inbox, incomingCount: 0, out: out, capacity: 64)
        check(noteOns(second) == 0, "R MIDI: a rebuilt plan must not replay notes behind the playhead (got \(noteOns(second)) note-ons)")
        check((0..<second).allSatisfy { out[$0].b0 & 0xF0 != 0x80 }, "R MIDI: a rebuilt plan must not cut sounding notes")
        // The sounding note is deleted (a step cleared in the sequencer): it must stop at once (Nov 6).
        let planC = MidiPlan(events: [.init(beat: 2, pitch: 62, velocity: 100), .init(beat: 2.5, pitch: 62, velocity: 0)])
        host.beat = 0.04; host.frame = 960
        let third = player.process(frames: frames, host: host, plan: planC, incoming: inbox, incomingCount: 0, out: out, capacity: 64)
        check(third == 1 && out[0].b0 & 0xF0 == 0x80 && out[0].b1 == 60 && out[0].sampleOffset == 0,
              "R MIDI: a note deleted from the clip while it sounds must stop at once (got \(third) events)")
        host.beat = 0.06; host.frame = 1440
        let fourth = player.process(frames: frames, host: host, plan: planC, incoming: inbox, incomingCount: 0, out: out, capacity: 64)
        check(fourth == 0, "R MIDI: the deleted note must not be turned off twice")

        // A long recorded note must sound to its end. The engine works the block's beat out from
        // its frame; that rounds differently from adding the block length, and the player took
        // every mismatch (about 1 block in 3) for a jump and turned the note off.
        let held = MidiPlan(events: [.init(beat: 0, pitch: 60, velocity: 100), .init(beat: 8, pitch: 60, velocity: 0)])
        let longPlayer = MidiTrackPlayer()
        var offsBeforeEnd = 0, ons = 0
        var frameAt: Int64 = 0
        let sr = 48000.0, bpm = 97.0, block = 256
        while Double(frameAt) / sr * bpm / 60 < 7.9 {
            let h = HostTiming(tempo: bpm, beat: Double(frameAt) / sr * bpm / 60, playing: true, recording: false,
                               sampleRate: sr, valid: true, recordFromBeat: 0, frame: frameAt)
            let n = longPlayer.process(frames: block, host: h, plan: held, incoming: inbox, incomingCount: 0, out: out, capacity: 64)
            for i in 0..<n {
                if out[i].b0 & 0xF0 == 0x90 && out[i].b2 > 0 { ons += 1 }
                if out[i].b0 & 0xF0 == 0x80 || (out[i].b0 & 0xF0 == 0x90 && out[i].b2 == 0) { offsBeforeEnd += 1 }
            }
            frameAt += Int64(block)
        }
        check(ons == 1 && offsBeforeEnd == 0, "R MIDI: a recorded note must play once and hold to its end (\(ons) note-ons, \(offsBeforeEnd) early note-offs)")

        // Cycle: the buffer is cut at the cycle end, so the wrap lands exactly on the cycle start
        // (it used to render past the end and come back at start + overshoot, skipping the first notes).
        check(AudioEngine.framesToCycleEnd(256, position: 95_900, playing: true, cycleOn: true, cycleStart: 0, cycleEnd: 96_000) == 100
              && AudioEngine.framesToCycleEnd(256, position: 95_744, playing: true, cycleOn: true, cycleStart: 0, cycleEnd: 96_000) == 256
              && AudioEngine.framesToCycleEnd(256, position: 95_900, playing: true, cycleOn: false, cycleStart: 0, cycleEnd: 96_000) == 256
              && AudioEngine.framesToCycleEnd(256, position: 96_100, playing: true, cycleOn: true, cycleStart: 0, cycleEnd: 96_000) == 256,
              "R CYCLE: the render must split the buffer exactly at the cycle end")
        // Count-in: a full, even count that ends exactly on the take's first frame. The take used to
        // locate to (start − count) with the frame truncated toward zero, so before bar 1 at tempos
        // like 93 BPM the start fell a frame after the "1" and the first click was lost.
        for (sr, bpm, startBeat, beats, block) in [(44100.0, 93.0, 0.0, 4, 256), (48000.0, 97.0, 0.0, 4, 237),
                                                   (48000.0, 120.0, 6.37, 4, 512), (44100.0, 71.3, 8.0, 6, 128),
                                                   (48000.0, 133.0, 0.0, 8, 64)] {
            let fpb = sr * 60 / bpm
            let rf = AudioEngine.frame(atBeat: startBeat, framesPerBeat: fpb)
            let preRoll = Int64(AudioEngine.countInPreRollSeconds * sr)
            var pos = AudioEngine.takeStartFrame(recordFrom: rf, countInBeats: beats, framesPerBeat: fpb, preRollFrames: preRoll)
            let playedFrom = pos
            var clicks: [(Int64, Int)] = []
            while pos < rf + Int64(fpb * 2) {
                let p0 = pos
                AudioEngine.forEachCountInClick(position: pos, frames: block, recordFrom: rf, beats: beats, framesPerBeat: fpb) { at, k in
                    clicks.append((p0 + Int64(at), k))
                }
                pos += Int64(block)
            }
            let even = clicks.count == beats && zip(clicks, clicks.dropFirst()).allSatisfy { abs(Double($1.0 - $0.0) - fpb) <= 1 }
            let order = clicks.enumerated().allSatisfy { $0.offset == $0.element.1 }
            let lands = clicks.last.map { abs(Double(rf - $0.0) - fpb) <= 1 } ?? false
            let whole = clicks.first.map { $0.0 - playedFrom == preRoll } ?? false
            check(even && order && lands && whole,
                  "R COUNT IN: \(beats) beats at \(bpm) BPM / \(Int(sr)) Hz from beat \(startBeat) must click a full even count into the take (\(clicks.map { $0.0 - rf }))")
        }
        check(AudioEngine.takeStartFrame(recordFrom: 96_000, countInBeats: 0, framesPerBeat: 24_000, preRollFrames: 1_920) == 96_000,
              "R COUNT IN: with Count-in None the take starts right on its first frame")
        do {
            // The metronome clicks every step exactly once, whatever the block size and tempo (the
            // old rounding could drop a beat that fell a fraction of a frame before a block).
            let fps = 44100.0 * 60 / 93 / 4
            var pos: Int64 = -50_000, steps: [Int64] = []
            while pos < 400_000 {
                AudioEngine.forEachMetronomeStep(position: pos, frames: 199, framesPerStep: fps) { _, s in steps.append(s) }
                pos += 199
            }
            let first = steps.first ?? 0
            check(!steps.isEmpty && steps.enumerated().allSatisfy { $0.element == first + Int64($0.offset) },
                  "R COUNT IN: metronome steps must each click once, none missing")
        }
        do {
            // A cycle 4…8 at 120 BPM / 48 kHz played in 256-frame buffers split at the end, as the engine does.
            let sr = 48000.0, bpm = 120.0, fpb = sr * 60 / bpm
            let cs = Int64(4 * fpb), ce = Int64(8 * fpb)
            let plan = MidiPlan(events: [.init(beat: 3.98, pitch: 55, velocity: 90), .init(beat: 4.5, pitch: 55, velocity: 0),   // a hair early
                                         .init(beat: 3.9, pitch: 57, velocity: 90), .init(beat: 4.0, pitch: 57, velocity: 0),    // ends on the start
                                         .init(beat: 4, pitch: 60, velocity: 100), .init(beat: 4.25, pitch: 60, velocity: 0),
                                         .init(beat: 7.5, pitch: 60, velocity: 100), .init(beat: 8, pitch: 60, velocity: 0)])
            let cyc = MidiTrackPlayer()
            var pos = cs
            var passStartOK = 0, passes = 0, offBeforeOn = true, earlyOK = 0, blips = 0
            var rendered: Int64 = 0
            while rendered < Int64(fpb * 4 * 3) {          // three passes
                let n = AudioEngine.framesToCycleEnd(256, position: pos, playing: true, cycleOn: true, cycleStart: cs, cycleEnd: ce)
                let h = HostTiming(tempo: bpm, beat: Double(pos) / fpb, playing: true, recording: false, sampleRate: sr, valid: true,
                                   recordFromBeat: 0, frame: pos)
                let count = cyc.process(frames: n, host: h, plan: plan, incoming: inbox, incomingCount: 0, out: out, capacity: 64)
                if pos == cs {
                    passes += 1
                    var sawOn = false
                    for i in 0..<count {
                        let on = out[i].b0 & 0xF0 == 0x90 && out[i].b2 > 0
                        if on { sawOn = true; if out[i].b1 == 57 { blips += 1 } }
                        else if sawOn { offBeforeOn = false }
                        if on && out[i].b1 == 60 && out[i].sampleOffset == 0 { passStartOK += 1 }
                        if on && out[i].b1 == 55 && out[i].sampleOffset == 0 { earlyOK += 1 }
                    }
                }
                pos += Int64(n); rendered += Int64(n)
                if pos >= ce { pos = cs + (pos - ce) % (ce - cs) }
            }
            check(passes == 3 && passStartOK == 3, "R CYCLE: the note on the cycle start must play on its first frame every pass (\(passStartOK) of \(passes))")
            check(offBeforeOn, "R CYCLE: at the wrap the note-offs of the end must go out before the new note-ons")
            check(earlyOK == 3, "R CYCLE: a note starting a hair before the cycle start must play on the cycle start (\(earlyOK) of 3)")
            check(blips == 0, "R CYCLE: a note that ends exactly on the cycle start must not blip at the wrap")
        }

        // Piano roll: a touch anywhere inside a note's row finds that note's pitch (it used to
        // land one row low, so notes could not be grabbed to move them).
        var rowsOK = true
        for scroll in [72.0, 60.37, 36.5] {
            for p in [24, 48, 59, 60] {
                let top = RollGeometry.rowTop(p, scrollRows: scroll, rowHeight: 14)
                for d in [0.5, 1, 7, 13.5] where RollGeometry.pitch(forY: top + d, scrollRows: scroll, rowHeight: 14) != p { rowsOK = false }
            }
        }
        check(rowsOK, "R PIANO ROLL: a touch inside a note's row must find that row's pitch (grab / move / draw)")

        // Piano roll auditions (Nov 6: moved notes / chords weren't heard): they play on the
        // track's own player at the note's own pitch, even with Scale Lock mapping or rejecting keys,
        // a pitch played again retriggers, they are never recorded, and a panic stops them.
        do {
            let aud = MidiTrackPlayer()
            aud.scaleMask = MusicalKey(root: 2, minor: true).mask; aud.scaleRoot = 2; aud.mapToWhites = true; aud.rejectOut = true
            let recHost = HostTiming(tempo: 120, beat: 0, playing: true, recording: true, sampleRate: 48000, valid: true, recordFromBeat: 0)
            aud.audition.push(pitch: 61, velocity: 90); aud.audition.push(pitch: 64, velocity: 80)    // C# (out of D minor) and E
            let on = aud.process(frames: frames, host: recHost, plan: .empty, incoming: inbox, incomingCount: 0, out: out, capacity: 64)
            let ons = (0..<on).filter { out[$0].b0 & 0xF0 == 0x90 }.map { (Int(out[$0].b1), Int(out[$0].b2)) }
            check(ons.map(\.0) == [61, 64] && ons.map(\.1) == [90, 80],
                  "R ROLL AUDITION: a moved chord must sound at its own pitches and velocities on its track, Scale Lock or not (got \(ons))")
            var recorded = 0
            aud.recordRing.drain { _ in recorded += 1 }
            check(recorded == 0, "R ROLL AUDITION: auditions must never be recorded")
            aud.audition.push(pitch: 61, velocity: 0); aud.audition.push(pitch: 62, velocity: 90); aud.audition.push(pitch: 64, velocity: 90)
            let next = aud.process(frames: frames, host: recHost, plan: .empty, incoming: inbox, incomingCount: 0, out: out, capacity: 64)
            let events = (0..<next).map { (Int(out[$0].b0 & 0xF0), Int(out[$0].b1)) }
            // Same-frame releases go before new notes (MidiTrackPlayer's event order): 61 and 64 stop,
            // then 62 and the retriggered 64 sound.
            check(events.map(\.0) == [0x80, 0x80, 0x90, 0x90] && events.map(\.1) == [61, 64, 62, 64],
                  "R ROLL AUDITION: the old pitch must stop and a pitch played again must retrigger (got \(events))")
            let off = aud.panic(out: out, capacity: 64)
            check(Set((0..<off).filter { out[$0].b0 & 0xF0 == 0x80 }.map { Int(out[$0].b1) }) == [62, 64],
                  "R ROLL AUDITION: a panic must stop every audition still sounding")
        }

        // Record: a note 0.1 beat before the record start is kept on the start beat.
        let rec = MidiTrackPlayer()
        inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 60, b2: 100)
        host = HostTiming(tempo: 120, beat: 3.9, playing: true, recording: true, sampleRate: 48000, valid: true, recordFromBeat: 4)
        _ = rec.process(frames: frames, host: host, plan: .empty, incoming: inbox, incomingCount: 1, out: out, capacity: 64)
        var beats: [Double] = []
        rec.recordRing.drain { beats.append($0.beat) }
        check(beats == [4], "R RECORD: a note just before the downbeat must be kept on the first beat (got \(beats))")
        // …but playing two beats early in the count-in is not recorded.
        let early = MidiTrackPlayer()
        host.beat = 2
        _ = early.process(frames: frames, host: host, plan: .empty, incoming: inbox, incomingCount: 1, out: out, capacity: 64)
        var earlyBeats: [Double] = []
        early.recordRing.drain { earlyBeats.append($0.beat) }
        check(earlyBeats.isEmpty, "R RECORD: count-in playing must not be recorded")
    }

    /// Play Surface › Scale Lock (2026-11-05): the key / scale menu, Map to Whites and
    /// Reject Out, on the one path every live note takes (MIDI keyboards, typing keyboard, Play
    /// Surface): MidiTrackPlayer.
    /// Fit to Scale (ported from CPTP's SelfTest.scaleFit, 2026-11-06). Pure; also run on Linux.
    static func scaleFitRegressions(_ check: (Bool, String) -> Void) {
        let dMin = MusicScale.named("minor").mask(root: 2)       // D E F G A Bb C
        func n(_ p: Int, _ beat: Double, vel: Int = 100, len: Double = 0.5) -> MidiNote { MidiNote(pitch: p, startBeats: beat, lengthBeats: len, velocity: vel) }
        func all(_ ns: [MidiNote]) -> Set<UUID> { Set(ns.map(\.id)) }
        // A chord C C# F: C# can't go down (C is sounding) so it goes up to D.
        let chord = [n(60, 0), n(61, 0), n(65, 0)]
        let c = ScaleFit.fit(chord, targets: all(chord), mask: dMin)
        check(c.notes.map(\.pitch).sorted() == [60, 62, 65] && c.merged == 0, "R FIT TO SCALE: C# in a chord with C must go up to D (got \(c.notes.map(\.pitch)))")
        // Melody direction: A → C# rises to D; E → C# falls to C.
        let rising = [n(57, 0), n(61, 0.5)]
        check(ScaleFit.fit(rising, targets: all(rising), mask: dMin).notes[test: 1]?.pitch == 62, "R FIT TO SCALE: a rising C# must go up to D")
        let falling = [n(64, 0), n(61, 0.5)]
        check(ScaleFit.fit(falling, targets: all(falling), mask: dMin).notes[test: 1]?.pitch == 60, "R FIT TO SCALE: a falling C# must go down to C")
        // No neighbour, no direction: down.
        let alone = [n(61, 0)]
        check(ScaleFit.fit(alone, targets: all(alone), mask: dMin).notes[test: 0]?.pitch == 60, "R FIT TO SCALE: a lone tie must go down")
        let inKey = [n(62, 0), n(65, 0)]
        let k = ScaleFit.fit(inKey, targets: all(inKey), mask: dMin)
        check(k.moved == 0 && k.notes == inKey && ScaleFit.notice(k) == "Everything is already in key", "R FIT TO SCALE: in-key notes must not move, notice says so")
        // D D# E at one start: D# lands on a taken pitch and merges (higher velocity, later end kept).
        let doubled = [n(62, 0), n(63, 0, vel: 120, len: 2), n(64, 0, vel: 80)]
        let d = ScaleFit.fit(doubled, targets: all(doubled), mask: dMin)
        check(d.notes.count == 2 && d.merged == 1 && d.moved == 1, "R FIT TO SCALE: a note pushed onto an occupied pitch must merge (got \(d.notes.map(\.pitch)))")
        let e = d.notes.first { $0.pitch == 64 }
        check(e?.velocity == 120 && e?.lengthBeats == 2, "R FIT TO SCALE: the merged note must keep the higher velocity and the later end")
        check(ScaleFit.notice(d) == "Moved 1 note into key, merged 1 doubled", "R FIT TO SCALE: notice (got \(ScaleFit.notice(d)))")
        // Only the targets move; timing and length never change.
        let mixed = [n(61, 0), n(66, 1, len: 0.75)]
        let only = ScaleFit.fit(mixed, targets: [mixed[1].id], mask: dMin)
        check(only.notes[test: 0]?.pitch == 61 && only.notes[test: 1].map { $0.pitch != 66 && $0.startBeats == 1 && $0.lengthBeats == 0.75 } == true,
              "R FIT TO SCALE: only selected notes move, and only their pitch")
        // CPTP's extra scales are in the list with distinct LCD names.
        let shorts = MusicScale.all.map(\.shortName)
        check(Set(shorts).count == shorts.count && MusicScale.named("diminished").degrees.count == 8,
              "R FIT TO SCALE: every scale must have its own three-letter name (got \(shorts))")
    }

    /// Scale Lock on the piano roll (2026-11-06): region notes snap to the scale, and
    /// re-snap when the scale changes. Pure; also run on Linux.
    static func scaleSnapRegressions(_ check: (Bool, String) -> Void) {
        let cMaj = MusicScale.named("major").mask(root: 0)
        let cMin = MusicScale.named("minor").mask(root: 0)
        func fitAll(_ ns: [MidiNote], _ mask: UInt16) -> [MidiNote] { ScaleFit.fit(ns, targets: Set(ns.map(\.id)), mask: mask).notes }
        // Scale Lock fits region notes with Fit to Scale's rules ("work as one", 2026-11-06).
        let notes = [MidiNote(pitch: 61, startBeats: 0, lengthBeats: 1),     // C# alone → C (down)
                     MidiNote(pitch: 64, startBeats: 1, lengthBeats: 1),     // E stays
                     MidiNote(pitch: 66, startBeats: 2, lengthBeats: 1)]     // F# after E rises → G
        let inC = fitAll(notes, cMaj)
        check(inC.map(\.pitch) == [60, 64, 67], "R SCALE SNAP: C# E F# in C major must become C E G (got \(inC.map(\.pitch)))")
        check(inC.map(\.id) == notes.map(\.id), "R SCALE SNAP: fitted notes must keep their ids (selection survives)")
        let toMinor = fitAll(inC, cMin)
        check(toMinor.allSatisfy { MusicScale.inScale($0.pitch, mask: cMin) } && toMinor[test: 1].map { $0.pitch != 64 } == true,
              "R SCALE SNAP: changing to C minor must re-fit E into the new scale (got \(toMinor.map(\.pitch)))")
        check(fitAll(notes, 0) == notes, "R SCALE SNAP: Scale Lock off must change nothing")
        // A chord C + C#: C# goes up to D (C is sounding), so the chord never doubles.
        let pair = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1), MidiNote(pitch: 61, startBeats: 0, lengthBeats: 2)]
        check(fitAll(pair, cMaj).map(\.pitch) == [60, 62], "R SCALE SNAP: C# on top of a sounding C must go up to D")
        // Live notes (MIDI keyboards, typing, Play Surface) follow the same rule.
        check(MusicScale.liveNote(61, mask: cMaj, root: 0, mapToWhites: false, rejectOut: false, previous: 57) == 62,
              "R SCALE SNAP: a live C# played after A (rising) must sound D")
        check(MusicScale.liveNote(61, mask: cMaj, root: 0, mapToWhites: false, rejectOut: false, previous: 64) == 60,
              "R SCALE SNAP: a live C# played after E (falling) must sound C")
        check(MusicScale.liveNote(61, mask: cMaj, root: 0, mapToWhites: false, rejectOut: false, previous: 64, sounding: { $0 == 60 }) == 62,
              "R SCALE SNAP: a live C# while C is held must sound D, not double the C")
        check(MusicScale.liveNote(66, mask: cMaj, root: 0, mapToWhites: false, rejectOut: false) == 65,
              "R SCALE SNAP: a lone live tie must still go down")
        // Moving with Scale Lock: the next scale note the way the finger goes, never stuck.
        check(MusicScale.movedPitches([60, 64], by: 1, mask: cMaj) == [62, 65], "R SCALE SNAP: a move up one row in C major must land C→D (C# goes on up) and E→F")
        check(MusicScale.movedPitches([60, 64], by: 2, mask: cMaj) == [62, 67], "R SCALE SNAP: a move up two rows must land on D and G (F# goes on up)")
        check(MusicScale.movedPitches([62, 65], by: -1, mask: cMaj) == [60, 64], "R SCALE SNAP: a move down one row must land D→C (C# goes on down) and F→E")
        check(MusicScale.movedPitches([61], by: 0, mask: cMaj) == [60], "R SCALE SNAP: an off-scale note moved only sideways goes to the nearest scale note")
        check(MusicScale.movedPitches([60], by: 1, mask: 0) == [61], "R SCALE SNAP: with Scale Lock off a move goes row by row")
        check(MusicScale.movedPitches([127], by: 5, mask: cMaj) == [127], "R SCALE SNAP: moves stay in MIDI range")
    }

    static func scaleLockRegressions(_ check: (Bool, String) -> Void) {
        let cMaj = MusicScale.named("major").mask(root: 0)
        let dMin = MusicScale.named("minor").mask(root: 2)
        let cBlues = MusicScale.named("blues").mask(root: 0)
        // Snap (no options): unchanged behaviour.
        check(MusicScale.liveNote(61, mask: cMaj, root: 0, mapToWhites: false, rejectOut: false) == 60,
              "R SCALE LOCK: without options a C# in C major must still snap to C")
        check(MusicScale.liveNote(61, mask: 0, root: 0, mapToWhites: true, rejectOut: true) == 61,
              "R SCALE LOCK: with Scale Lock off every note must pass")
        // Reject Out.
        check(MusicScale.liveNote(61, mask: cMaj, root: 0, mapToWhites: false, rejectOut: true) == nil,
              "R REJECT OUT: a C# in C major must be rejected")
        check(MusicScale.liveNote(64, mask: cMaj, root: 0, mapToWhites: false, rejectOut: true) == 64,
              "R REJECT OUT: an E in C major must play as it is")
        // Map to Whites: the white keys walk the scale from C4 = the root nearest middle C.
        let dMinWhites = [60, 62, 64, 65, 67, 69, 71, 72].map { MusicScale.liveNote($0, mask: dMin, root: 2, mapToWhites: true, rejectOut: false) }
        check(dMinWhites == [62, 64, 65, 67, 69, 70, 72, 74], "R MAP TO WHITES: C4…C5 in D minor must play D4 E F G A Bb C D5 (got \(dMinWhites))")
        check(MusicScale.liveNote(61, mask: dMin, root: 2, mapToWhites: true, rejectOut: false) == nil,
              "R MAP TO WHITES: black keys must be silent")
        let bluesWhites = [60, 62, 64, 65, 67, 69, 71, 72, 59].map { MusicScale.liveNote($0, mask: cBlues, root: 0, mapToWhites: true, rejectOut: false) }
        check(bluesWhites == [60, 63, 65, 66, 67, 70, 72, 75, 58],
              "R MAP TO WHITES: C blues (6 notes) must step C Eb F F# G Bb then wrap up an octave, and B3 must play Bb3 (got \(bluesWhites))")
        let bMaj = MusicScale.named("major").mask(root: 11)
        check(MusicScale.liveNote(60, mask: bMaj, root: 11, mapToWhites: true, rejectOut: false) == 59,
              "R MAP TO WHITES: C4 must play the root nearest middle C (B3 in B major)")
        var everyWhiteInKey = true
        for p in 0...127 { if let n = MusicScale.liveNote(p, mask: dMin, root: 2, mapToWhites: true, rejectOut: false), !MusicScale.inScale(n, mask: dMin) || !(0...127).contains(n) { everyWhiteInKey = false } }
        check(everyWhiteInKey, "R MAP TO WHITES: every note a white key plays must be in the key and in MIDI range")

        // The player: rejected notes are not played, not recorded, and their note-offs vanish too.
        let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 64)
        let inbox = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 4)
        defer { out.deallocate(); inbox.deallocate() }
        let host = HostTiming(tempo: 120, beat: 4, playing: true, recording: true, sampleRate: 48000, valid: true, recordFromBeat: 4, frame: 96000)
        let reject = MidiTrackPlayer()
        reject.scaleMask = cMaj; reject.scaleRoot = 0; reject.rejectOut = true
        inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 61, b2: 100)   // C#: out
        inbox[1] = AUv3Unit.MIDIEventBytes(sampleOffset: 1, length: 3, b0: 0x90, b1: 64, b2: 100)   // E: in
        inbox[2] = AUv3Unit.MIDIEventBytes(sampleOffset: 2, length: 3, b0: 0x80, b1: 61, b2: 0)
        let n = reject.process(frames: 480, host: host, plan: .empty, incoming: inbox, incomingCount: 3, out: out, capacity: 64)
        let sent = (0..<n).map { (out[$0].b0 & 0xF0, out[$0].b1) }
        check(sent.count == 1 && sent[0].0 == 0x90 && sent[0].1 == 64,
              "R REJECT OUT: only the in-key note may reach the instrument (got \(sent))")
        var recorded: [UInt8] = []
        reject.recordRing.drain { recorded.append($0.data1) }
        check(recorded == [64], "R REJECT OUT: a rejected note must not be recorded (got \(recorded))")

        let whites = MidiTrackPlayer()
        whites.scaleMask = dMin; whites.scaleRoot = 2; whites.mapToWhites = true
        inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 60, b2: 100)   // C4 → D4
        inbox[1] = AUv3Unit.MIDIEventBytes(sampleOffset: 1, length: 3, b0: 0x90, b1: 63, b2: 100)   // black: silent
        inbox[2] = AUv3Unit.MIDIEventBytes(sampleOffset: 2, length: 3, b0: 0x80, b1: 60, b2: 0)
        inbox[3] = AUv3Unit.MIDIEventBytes(sampleOffset: 3, length: 3, b0: 0x80, b1: 63, b2: 0)
        let m = whites.process(frames: 480, host: host, plan: .empty, incoming: inbox, incomingCount: 4, out: out, capacity: 64)
        let played = (0..<m).map { (out[$0].b0 & 0xF0, out[$0].b1) }
        check(played.count == 2 && played[0] == (0x90, 62) && played[1] == (0x80, 62),
              "R MAP TO WHITES: C4 must play and release D4 in D minor, the black key nothing (got \(played))")
        var whiteRec: [UInt8] = []
        whites.recordRing.drain { whiteRec.append($0.data1) }
        check(whiteRec == [62, 62], "R MAP TO WHITES: the recorded note must be the mapped one (got \(whiteRec))")
    }

    /// The Play Surface lights keys held on the typing keyboard and MIDI keyboards
    /// (2026-11-05): every live note passes `MIDIInput.push`, which keeps `HeldKeys`.
    private final class NotificationCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func increment() { lock.lock(); defer { lock.unlock() }; count += 1 }
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    }

    static func heldKeysRegressions(_ check: (Bool, String) -> Void) {
        let keys = HeldKeys()
        let posts = NotificationCounter()
        keys.deliver = { $0() }
        let keysID = ObjectIdentifier(keys)
        let token = NotificationCenter.default.addObserver(forName: HeldKeys.changed, object: nil, queue: nil) { note in
            if let object = note.object as AnyObject?, ObjectIdentifier(object) == keysID { posts.increment() }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        keys.note(status: 0x90, data1: 60, data2: 100)
        keys.note(status: 0x91, data1: 64, data2: 90)          // another channel counts too
        check(keys.held() == [60, 64] && posts.value == 2, "R HELD KEYS: keys pressed must show as held (got \(keys.held()), \(posts.value) posts)")
        keys.note(status: 0x90, data1: 60, data2: 100)          // the same key from a second source
        keys.note(status: 0x80, data1: 60, data2: 0)
        check(keys.isHeld(60), "R HELD KEYS: a key held from two sources must stay lit until both let go")
        keys.note(status: 0x90, data1: 60, data2: 0)            // note-on velocity 0 = note-off
        check(!keys.isHeld(60) && keys.isHeld(64), "R HELD KEYS: a key must go dark when its last press ends")
        keys.note(status: 0x80, data1: 70, data2: 0)            // stray note-off: no underflow
        keys.note(status: 0x90, data1: 70, data2: 100)
        check(keys.isHeld(70), "R HELD KEYS: a stray note-off must not stop the next press from lighting")
        keys.note(status: 0xB0, data1: 123, data2: 0)
        check(keys.held().isEmpty, "R HELD KEYS: All Notes Off must clear every key")
        let before = posts.value
        keys.note(status: 0xB0, data1: 7, data2: 100)           // volume CC: nothing to redraw
        check(posts.value == before, "R HELD KEYS: a CC that is not All Notes Off must not redraw the keys")
    }

    /// Tall stock panels: 2.2× the fitted size in a 600-tall bay, never wider than the space.
    static func panelZoomRegressions(_ check: (Bool, String) -> Void) {
        let size = RedClipPanelFace.size
        let fit = 600 / size.height
        check(abs(PanelZoom.scale(panel: size, in: CGSize(width: 2000, height: 600), zoom: 2.2) - fit * 2.2) < 1e-6
              && PanelZoom.scale(panel: size, in: CGSize(width: 300, height: 600), zoom: 2.2) <= 300 / size.width + 1e-6,
              "R PANEL ZOOM: the Red Clip panel must draw 2.2× bigger, within the width it's given")
    }

    /// Red Clip panel: knob scales, CEILING's full −36 … 0 range, every key wired, the linked
    /// Wet / Dry pair, and Red Clip holding its ceiling in a rack.
    static func redClipPanelRegressions(_ check: (Bool, String) -> Void) {
        for k in RCPanelLayout.knobs {
            for v in [k.lo, k.hi, (k.lo + k.hi) / 2] {
                let back = RCPanelLayout.value(RCPanelLayout.angle(v, k), k)
                check(abs(back - v) < 0.01, "R RED CLIP: \(k.name) \(v) must survive knob angle round-trip (got \(back))")
            }
        }
        if let ceiling = RCPanelLayout.knobs.first(where: { $0.name == "Ceiling" }) {
            check(RCPanelLayout.angle(-36, ceiling) == -135 && RCPanelLayout.angle(0, ceiling) == 135,
                  "R RED CLIP: CEILING must sweep the full −36 … 0 dB")
        }
        check(RCPanelLayout.knobs.count == 8 && RCPanelLayout.buttons.count == 17, "R RED CLIP: every printed knob (8) and key (17) must be wired")
        check(abs(RCPanelLayout.ladderDB(at: 0) - 0) < 0.01 && abs(RCPanelLayout.ladderDB(at: 0.4) - -12) < 0.01
              && abs(RCPanelLayout.ladderDB(at: 1) - -60) < 0.01,
              "R RED CLIP: meter LEDs must follow the printed scale")

        let face = FaceModel(isPlugin: true)
        let store = face.params
        for b in RCPanelLayout.buttons where !b.toggle {
            store[b.param] = b.value
            check(abs(store[b.param] - b.value) < 0.5, "R RED CLIP: \(b.label) must select its setting")
        }
        store[.mixUnlink] = 0
        store.mixerBinding(wet: true).wrappedValue = 70
        check(abs(store.mixerBinding(wet: false).wrappedValue - 30) < 0.01, "R RED CLIP: linked WET 70 % must show DRY 30 %")

        // In a rack, a 0 dBFS tone comes out at or under the −0.3 dBFS ceiling.
        let engine = AudioEngine()
        var p = Project.new(name: "RedClip")
        p.tracks = [Track(name: "T", kind: .audio)]
        p.tracks[0].testSignal = TestSignal(frequencyHz: 1000, levelDecibels: 0)
        _ = try? p.tracks[0].rack.add(typeID: RedClipStock.descriptor.typeID)
        p.monitorLevel = 1
        engine.apply(p)
        let peak = engine.offlinePeak(frames: 48000, measureFrom: 24000)
        check(peak > 0.5 && peak <= 0.975, String(format: "R RED CLIP: a 0 dBFS tone must come out under the −0.3 dBFS ceiling (got %.3f)", peak))
    }

    /// Session: drags reach the engine; an AUv3 added does not re-enter the engine forever;
    /// a plug-in window opens in the Plug-ins dock.
    static func sessionRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-SelfTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = AudioEngine()
        let s = Session(engine: engine, store: ProjectStore(root: folder))

        // Switching the colour palette is not an edit: no undo step, no project change, the
        // saved choice is the stable ID, and the user's own choice is put back afterwards.
        do {
            let store = PaletteStore.shared
            let before = store.paletteID
            let trackCount = s.project.tracks.count
            for id in PaletteID.allCases {
                store.select(id)
                check(ColorPalette.current.id == id && UserDefaults.standard.string(forKey: PaletteStore.storageKey) == id.rawValue,
                      "PALETTE: selecting \(id.name) must recolour at once and save the stable ID")
            }
            check(!s.history.canUndo && s.project.tracks.count == trackCount, "PALETTE: a palette switch must not write into the project's undo history")
            store.select(before)
        }

        // Clip moved by a drag plays where it was dropped.
        var t = Track(name: "M", kind: .midi)
        var r = Region(kind: .midi, name: "R", startBeats: 0, lengthBeats: 4)
        r.notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1, velocity: 100)]
        t.regions = [r]
        s.edit("Self-test track") { $0.tracks.append(t) }
        s.moveRegion(r.id, trackID: t.id, toBeat: 8, commit: false)     // finger moving
        s.moveRegion(r.id, trackID: t.id, toBeat: 8, commit: true)      // finger lifted
        let plan = engine.uiSnapshot?.tracks.first { $0.node.id == t.id }?.plan
        check(plan?.events.first?.beat == 8, "R CLIPS: a dragged clip must play where it was dropped (plays at \(plan?.events.first?.beat ?? -1))")
        s.undo()
        check(s.project.track(t.id)?.region(r.id)?.startBeats == 0, "R CLIPS: undo must put a dragged clip back")

        // Cycle range drawn by a drag reaches the engine.
        let gen = engine.uiSnapshot?.generation ?? 0
        s.setLoopRange(start: 8, end: 16, commit: false)
        s.setLoopRange(start: 8, end: 16, commit: true)
        check((engine.uiSnapshot?.generation ?? 0) > gen && s.project.transport.loopStartBeats == 8,
              "R CYCLE: a dragged cycle range must reach the engine")
        // The ruler's drags (Model/CycleRuler.swift): a move keeps the length, one undo step;
        // a press that was a scroll puts the cycle back with no undo step.
        do {
            let before = s.project.transport
            s.setLoopRange(start: 12, end: 20, commit: false, snapped: true)
            s.setLoopRange(start: 13, end: 21, commit: false, snapped: true)
            s.setLoopRange(start: 13, end: 21, commit: true, snapped: true)
            check(s.project.transport.loopStartBeats == 13 && s.project.transport.loopEndBeats == 21 && s.project.transport.loopEnabled,
                  "R CYCLE RULER: a dragged cycle must land where it was let go, Cycle on")
            s.undo()
            check(s.project.transport.loopStartBeats == before.loopStartBeats && s.project.transport.loopEndBeats == before.loopEndBeats,
                  "R CYCLE RULER: one undo must put the whole cycle drag back")
            let label = s.history.undoLabel
            s.setLoopRange(start: 40, end: 48, commit: false, snapped: true)
            s.restoreLoop(before)
            s.restoreLoop(before, commit: true)
            check(s.project.transport == before && s.history.undoLabel == label,
                  "R CYCLE RULER: a press that was a scroll must leave the cycle as it was, with no undo step")
            s.setLoopRange(start: 8, end: 8.01, commit: true, snapped: true)
            check(s.project.transport.loopEndBeats - s.project.transport.loopStartBeats >= s.cycleMinimumBeats - 1e-9,
                  "R CYCLE RULER: a cycle is never shorter than one snap step")
            s.edit("Cycle back") { $0.transport = before }
        }

        // Adding an AUv3 must not loop (the unit is registered once and reused).
        var audio = Track(name: "A", kind: .audio)
        let fx = PluginSource.auv3(AUv3Component(type: 0x61756678, subType: 0x54535431, manufacturer: 0x54535431, name: "Self-test FX", manufacturerName: "Nobody"))
        let slot = try? audio.rack.add(fx)
        s.edit("Self-test AUv3") { $0.tracks.append(audio) }
        let u1 = slot.flatMap { engine.unit(for: $0.instanceID) }
        engine.apply(s.project)
        let u2 = slot.flatMap { engine.unit(for: $0.instanceID) }
        check(u1 != nil && u1 === u2, "R AUV3: adding an AUv3 must register one unit and keep it")

        // Reordering the rack (hold-and-drag or ◀ ▶) moves the module itself, settings and all.
        var chain = Track(name: "C", kind: .audio)
        _ = try? chain.rack.add(typeID: TrimProcessor.descriptor.typeID)
        _ = try? chain.rack.add(typeID: TrimProcessor.descriptor.typeID)
        chain.rack.slots[0]?.parameters[TrimProcessor.P.output] = -9
        let firstID = chain.rack.slots[0]?.instanceID
        s.edit("Self-test chain") { $0.tracks.append(chain) }
        s.moveEffect(channelID: chain.id, from: 0, to: 1)
        let moved = s.project.track(chain.id)?.rack.slots[1]
        check(moved?.instanceID == firstID && moved?.parameters[TrimProcessor.P.output] == -9,
              "R RACK: reordering must move the module with its settings")

        // Left side: Library and Inspector share one spot (opening one replaces the other); the
        // Fader / VU strip opens beside it; together they never pass 45 % of the width.
        s.browserOpen = true; s.faderDockOpen = true
        s.inspectorOpen = true
        check(s.inspectorOpen && !s.browserOpen && s.faderDockOpen, "R LAYOUT: opening the Inspector must replace the Library (Fader stays)")
        s.browserOpen = true
        check(s.browserOpen && !s.inspectorOpen, "R LAYOUT: opening the Library must replace the Inspector")
        s.browserWidth = 2000
        for width in [1024.0, 1180, 1366] as [CGFloat] {
            let w = s.leftWidths(total: width)
            let used = w.browser + w.fader + 12
            check(used <= width * CGFloat(Session.leftSideMaxFraction) + 0.5,
                  "R LAYOUT: the left side must stay within 45 % of a \(Int(width)) pt screen (uses \(Int(used)))")
        }
        check(Session.clampSide(2000, minimum: 220, others: 64, total: 1366) <= 1366 * Session.leftSideMaxFraction - 64,
              "R LAYOUT: dragging the Library wider must stop at the 45 % limit")
        // Library and Inspector are two pages of one slot with one width, so switching pages
        // never moves the Tracks area; dragging its border sets both.
        s.browserWidth = 320
        s.browserOpen = true
        let lib = s.leftWidths(total: 1366)
        s.inspectorOpen = true
        let ins = s.leftWidths(total: 1366)
        check(lib.browser == 320 && ins.browser == lib.browser,
              "R LIBRARY SLOT: Library and Inspector must share one slot width (got \(lib.browser) / \(ins.browser))")
        s.dragLibraryBorder(dx: 40, total: 1366)
        check(s.browserWidth == 360, "R LIBRARY SLOT: dragging the slot border must widen the one shared slot")
        s.dragLibraryBorder(dx: -1000, total: 1366)
        check(s.browserWidth == Double(Session.leftSlotMinimum), "R LIBRARY SLOT: the slot must stop at its minimum width")
        s.browserOpen = false; s.inspectorOpen = false
        check(s.leftWidths(total: 1366).browser == 0, "R LIBRARY SLOT: a closed slot takes no width")
        s.browserWidth = 300
        s.browserOpen = false; s.inspectorOpen = false; s.faderDockOpen = false

        // Lower docks: the border between two docks trades height; nothing goes under its minimum.
        s.editorOpen = true; s.pluginAreaOpen = true; s.mixerPaneOpen = true
        s.editorHeight = 300; s.mixerHeight = 400
        // Quick Track is one size: the Mixer's border trades with the Editor above it instead.
        s.dragDockBorder(above: .mixer, dy: 50)          // border down: Editor grows, Mixer shrinks
        check(s.editorHeight == 350 && s.mixerHeight == 350 && s.dockHeight(.plugins) == Session.quickTrackHeight,
              "R LAYOUT: a dock border must trade height between its neighbours and leave Quick Track its one size")
        s.dragDockBorder(above: .mixer, dy: 1000)        // border far down: the Mixer stops at its minimum
        check(s.mixerHeight == Session.dockMinimum && s.editorHeight == 350 + (350 - Session.dockMinimum),
              "R LAYOUT: a dock border must stop at the neighbour's minimum and conserve the total")
        check(!s.hasDragBar(.plugins) && s.hasDragBar(.mixer), "R QUICK TRACK: Quick Track must have no drag bar (swipe its header down to hide it)")
        s.editorOpen = false; s.pluginAreaOpen = false; s.mixerPaneOpen = false

        // A dock's bar follows the pointer 1:1 (trackpad click-drag, mouse, finger): measured from
        // the press, so a layout scaled to fit the column or a limit passed on the way never
        // leaves the bar behind the pointer.
        s.mixerPaneOpen = true; s.mixerHeight = 900          // taller than the column: shown scaled
        let col: CGFloat = 830
        let shownAtPress = s.dockLayout(column: col)[.mixer] ?? 0
        let press = s.beginDockDrag(.mixer, column: col)
        check(abs((s.dockLayout(column: col)[.mixer] ?? 0) - shownAtPress) < 0.5,
              "R BORDER DRAG: pressing a dock's bar must not move it")
        s.dragDockBorder(press, dy: -40)                      // up past the room: stops at the room
        s.dragDockBorder(press, dy: 60)
        check(abs((s.dockLayout(column: col)[.mixer] ?? 0) - (shownAtPress - 60)) < 0.5,
              "R BORDER DRAG: 60 pt down must make the Mixer exactly 60 pt shorter (the bar stays under the pointer)")
        s.dragDockBorder(press, dy: 2000)                     // far past the minimum…
        s.dragDockBorder(press, dy: 30)                       // …and back: under the pointer at once
        check(abs((s.dockLayout(column: col)[.mixer] ?? 0) - (shownAtPress - 30)) < 0.5,
              "R BORDER DRAG: after passing a limit the bar must come straight back under the pointer")
        s.mixerPaneOpen = false

        // The sizes (13-inch iPad, centre column ≈ 830 pt).
        s.editorHeight = 564; s.pluginHeight = 216; s.mixerHeight = 564; s.playHeight = 364
        s.mixerPaneOpen = true
        check(s.dockLayout(column: 830)[.mixer] == 564, "R DOCK SIZES: the Mixer alone must open at 564 pt")
        check(s.playSurfaceHeight(screen: 1024) <= 318, "R DOCK SIZES: Play Surfaces must drop to ~316 pt while the Mixer is open")
        s.editorOpen = true
        let em = s.dockLayout(column: 830)
        let emRoom = 830 - Session.tracksMinimum - 2 * Session.dockBarHeight
        check(abs((em[.editor] ?? 0) - (em[.mixer] ?? 0)) < 0.5 && abs((em[.editor] ?? 0) + (em[.mixer] ?? 0) - emRoom) < 0.5,
              "R DOCK SIZES: Editor + Mixer must share the room equally once the Tracks area is down to one row")
        s.editorOpen = false; s.pluginAreaOpen = true
        let bm = s.dockLayout(column: 830)
        check(bm[.plugins] == 216 && (bm[.mixer] ?? 0) < 564, "R DOCK SIZES: Quick Track must stay one size (216 pt) and the Mixer give way")
        s.pluginAreaOpen = false; s.mixerPaneOpen = false
        check(s.playSurfaceHeight(screen: 1024) == 364, "R DOCK SIZES: Play Surfaces alone must open at 364 pt")

        // Floating controls (2026-11-23): the workspace takes the entire height.
        // Individual glass circles remain touch-sized and clear the home indicator
        // or the Play Surfaces keybed without a full-width navigation background.
        check(AltViewBar.height == 60 && AltViewBar.buttonDiameter >= 44
              && AltViewBar.compactDiameter >= 44
              && FloatingControlClearance.edgeGap == 4
              && FloatingControlClearance.bottom(homeInset: 20) == 24
              && FloatingControlClearance.bottom(homeInset: -4) == 4
              && FloatingControlClearance.bottom(homeInset: 20, playSurfaceHeight: 364, dockBarHeight: 24) == 392
              && FloatingControlClearance.bottom(homeInset: 20, quickTrackHeight: 216) == 220
              && FloatingControlClearance.bottom(homeInset: 20, playSurfaceHeight: 364, dockBarHeight: 24, quickTrackHeight: 216) == 608,
              "R FLOATING CONTROLS: lower circles stay clear of home gestures, Quick Track and Play Surfaces")
        // The left keys slide right of the side panels; the centre keys keep their place until
        // the left keys would reach them, and never pass the right key.
        let rest = FloatingKeyLayout.place(width: 1376, groupWidth: 180, keyWidth: 54, inset: 18, leftPanels: 0)
        let aside = FloatingKeyLayout.place(width: 1376, groupWidth: 180, keyWidth: 54, inset: 18, leftPanels: 320)
        let wide = FloatingKeyLayout.place(width: 1376, groupWidth: 180, keyWidth: 54, inset: 18, leftPanels: 900)
        check(rest.left == 18 && aside.left == 338 && aside.center == rest.center && rest.right == 1304
              && wide.center > rest.center && wide.center + 180 <= wide.right - 2 * FloatingKeyLayout.minGap,
              "R FLOATING CONTROLS: the left keys slide aside alone; the centre keys move only when reached")
        check(FloatingNavVisibility.keyLinger == 0.5, "R FLOATING CONTROLS: a key shown by its letter stays 0.5 s after the letter comes up")
        // Compact geometry: visible controls never overlap, even with both side panels
        // and a dual strip. When they cannot fit, the shell mounts an unscaled scroll lane.
        for width in [568, 667, 736, 812, 844, 1024, 1194, 1366].map({ CGFloat($0) }) {
            for panels in [0, 110, 250, 378, 520, 900].map({ CGFloat($0) }) {
                for diameter in [48, 54].map({ CGFloat($0) }) {
                    let group = diameter * 3 + (diameter == 48 ? 10 : 18)
                    let inset: CGFloat = diameter == 48 ? 12 : 18
                    let fit = FloatingKeyLayout.fits(width: width, groupWidth: group, keyWidth: diameter,
                                                     inset: inset, leftPanels: panels)
                    let placement = FloatingKeyLayout.place(width: width, groupWidth: group, keyWidth: diameter,
                                                            inset: inset, leftPanels: fit ? panels : 0)
                    check(placement.left + group + FloatingKeyLayout.minGap <= placement.center &&
                          placement.center + group + FloatingKeyLayout.minGap <= placement.right &&
                          placement.right + diameter <= width - inset + 0.01 &&
                          (!fit || placement.left >= panels + inset),
                          "R FLOATING FIT: all three groups stay separated and on screen")
                }
            }
        }

        s.editorHeight = 564; s.mixerHeight = 564
        for column in [280, 330, 375, 500, 680, 750, 950].map({ CGFloat($0) }) {
            for combination in 1...7 {
                s.editorOpen = (combination & 1) != 0
                s.pluginAreaOpen = (combination & 2) != 0
                s.mixerPaneOpen = (combination & 4) != 0
                let open = s.openDocks
                if s.usesCompactDockTabs(column: column) {
                    for selected in open {
                        s.selectCompactDock(selected)
                        let layout = s.dockLayout(column: column)
                        let bar = s.hasDragBar(selected) ? Session.dockBarHeight : 0
                        check(layout.count == 1 && abs((layout[selected] ?? 0) + bar + Session.compactDockTabHeight - column) < 0.01
                              && s.openDocks == open,
                              "R COMPACT DOCK: full content, all tabs stay open")
                    }
                    s.selectCompactDock(nil)
                    check(s.dockLayout(column: column).isEmpty && s.openDocks == open,
                          "R COMPACT DOCK: Arrangement tab preserves all dock state")
                } else {
                    let layout = s.dockLayout(column: column)
                    let bars = CGFloat(open.filter { s.hasDragBar($0) }.count) * Session.dockBarHeight
                    check(layout.count == open.count &&
                          open.allSatisfy { (layout[$0] ?? 0) >= s.minimumContentHeight($0) - 0.01 } &&
                          layout.values.reduce(0, +) + bars + Session.tracksMinimum <= column + 0.01,
                          "R COMPACT DOCK: stacked docks retain minimum content and arrangement strip")
                }
                s.editorOpen = false; s.pluginAreaOpen = false; s.mixerPaneOpen = false
            }
        }

        // Tools (2026-11-04 / 2026-11-05): the Pointer is the main tool (select, trim,
        // drag-select). ⌥ opens the pie and picks the ⌘ tool; ⌘ no longer opens it. While ⌘ is
        // held the pointer is that tool; let go and the Pointer is back. The two-finger touch pie
        // (no keyboard on a touch screen) makes its pick the pointer.
        check(s.activeTool(.tracks) == .pointer && s.activeTool(.pianoRoll) == .pointer && s.activeTool(.audioEditor) == .pointer,
              "R TOOLS: the Pointer must be the default tool")
        s.setCmdHeld(true)
        check(s.activeTool(.tracks) == .marquee && s.activeTool(.pianoRoll) == .pencil, "R TOOLS: ⌘ held with the Pointer on must give each window its ⌘ alternate")
        s.toolBubble = Session.ToolBubble(window: .tracks, point: .zero, touch: false)
        check(s.toolBubble?.tools.first == .marquee && s.toolBubble?.tools.contains(.pointer) == false,
              "R MARQUEE: secondary arrangement pie replaces Pointer, primary tool stays unchanged")
        s.pickTool(.marquee)
        check(s.tracksTool == .pointer && s.activeTool(.tracks) == .marquee, "R MARQUEE: secondary selection preserves primary Pointer")
        s.toolBubble = Session.ToolBubble(window: .tracks, point: .zero, touch: false)
        s.pickTool(.scissors)
        check(s.tracksTool == .pointer && s.tracksCmdTool == .scissors && s.rollCmdTool == .pencil && s.toolBubble == nil,
              "R TOOLS: a ⌘-pie pick must make that window's ⌘ tool the pick (and only that window's)")
        check(s.activeTool(.tracks) == .scissors, "R TOOLS: with ⌘ still held after the pick, the pointer must be the picked tool")
        check(MomentaryCursorRule.shown(
                  contextual: CursorClaim(kind: .razor, level: CursorLevel.object),   // the clip's claim, re-resolved for ⌘
                  main: nil, secondary: s.activeTool(.tracks), command: s.cmdHeld) == .razor,
              "R TOOLS: the real pointer visually switches to Scissors over an auto-trimmable clip on Command")

        s.setCmdHeld(false)
        check(s.activeTool(.tracks) == .pointer && s.tracksCmdTool == .scissors,
              "R TOOLS: releasing ⌘ restores Pointer but retains Scissors as secondary")
        check(MomentaryCursorRule.shown(
                  contextual: CursorClaim(kind: .trimLeft, level: CursorLevel.object),
                  main: nil, secondary: s.tracksCmdTool, command: s.cmdHeld) == .trimLeft,
              "R TOOLS: releasing Command immediately restores the intelligent clip trim cursor")

        s.setCmdHeld(true)
        check(s.activeTool(.tracks) == .scissors, "R TOOLS: holding ⌘ again must give the picked tool straight away")
        s.setCmdHeld(false)
        check(Session.pieWaits(from: .zero, to: CGPoint(x: 3, y: 3)) && !Session.pieWaits(from: .zero, to: CGPoint(x: 20, y: 0)),
              "R TOOLS: the ⌥ pie opens only while the pointer stays put (a moving pointer is an ⌥-drag)")
        // ⌥ opens the pie, ⌘ doesn't (2026-11-05).
        let pwBefore = s.pointerWindow
        s.pointerWindow = .tracks; s.pointerPoint = CGPoint(x: 200, y: 200)
        s.setCmdHeld(true); s.setCmdHeld(false)
        check(s.toolBubble == nil, "R OPTION PIE: ⌘ must no longer open the tool pie")
        s.setOptionHeld(true); s.setOptionHeld(false)
        check(s.toolBubble?.window == .tracks && s.toolBubble?.touch == false,
              "R OPTION PIE: a quick ⌥ tap over the Tracks area must open the pie and leave it open")
        s.setOptionHeld(true)
        check(s.toolBubble != nil, "R OPTION PIE: pressing ⌥ again must not close the open pie before it picks")
        s.toolPieHover = .fade
        s.setOptionHeld(false)
        check(s.toolBubble == nil && s.tracksCmdTool == .fade && s.tracksTool == .pointer,
              "R OPTION PIE: letting go of ⌥ must pick the slice pointed at as the ⌘ tool")
        s.setCmdHeld(true)
        check(s.activeTool(.tracks) == .fade, "R OPTION PIE: holding ⌘ must use the tool picked with ⌥")
        s.setCmdHeld(false)
        check(s.activeTool(.tracks) == .pointer, "R OPTION PIE: letting go of ⌘ must put the Pointer back")
        s.setOptionHeld(true); s.pointerPressed(); s.setOptionHeld(false)
        check(s.toolBubble == nil, "R OPTION PIE: ⌥ with a click or touch (⌥-drag copy) must not open the pie")
        s.setOptionHeld(true); s.optionDownAt -= 1; s.setOptionHeld(false)
        check(s.toolBubble == nil, "R OPTION PIE: holding ⌥ (the copy key) must never open the pie")
        s.setOptionHeld(true); s.optionScrolled(); s.setOptionHeld(false)
        check(s.toolBubble == nil, "R OPTION PIE: ⌥ with a trackpad scroll (⌥-scroll zoom) must not open the pie")
        s.setOptionHeld(true); s.keyPressedWithModifier(); s.setOptionHeld(false)
        check(s.toolBubble == nil, "R OPTION PIE: ⌥ with another key (an ⌥ shortcut) must not open the pie")
        s.setOptionHeld(true); s.pointerPoint = CGPoint(x: 260, y: 200); s.setOptionHeld(false)
        check(s.toolBubble == nil, "R OPTION PIE: ⌥ while the pointer moves must not open the pie")
        s.setOptionHeld(true); s.setOptionHeld(false)
        s.keyPressedWithModifier()
        check(s.toolBubble == nil, "R OPTION PIE: another key must close a tapped-open pie")
        s.pointerWindow = nil
        s.setOptionHeld(true); s.setOptionHeld(false)
        check(s.toolBubble == nil, "R OPTION PIE: ⌥ away from the editing windows must not open the pie")
        s.pointerWindow = pwBefore; s.tracksCmdTool = .pencil
        s.setTool(.scissors, window: .tracks)
        check(s.activeTool(.tracks) == .scissors, "R TOOLS: a tool set as the pointer must be what a click does")
        s.setCmdHeld(true)
        check(s.activeTool(.tracks) == .scissors, "R TOOLS: ⌘ held activates the assigned secondary even after a direct tool pick")
        s.setCmdHeld(false)
        check(s.activeTool(.tracks) == .pointer && s.tracksCmdTool == .scissors,
              "R TOOLS: even a latched primary tool resets on Command release")
        s.setCmdTool(.stamp, window: .pianoRoll)
        s.setTool(.stamp, window: .pianoRoll)
        s.setCmdHeld(true); s.setCmdHeld(false)
        check(s.rollTool == .pointer && s.rollCmdTool == .stamp && s.activeTool(.pianoRoll) == .pointer,
              "R STAMP: no permanent Stamp after Command release")
        s.setTool(.pointer, window: .tracks)
        check(ToolCursorShape.path(.scissors) != nil && ToolCursorShape.path(.pointer) == nil,
              "R TOOLS: the pointer must take the Scissors' shape (and keep the system pointer for Pointer)")
        check(EditTool.allCases.filter { $0 != .pointer }.allSatisfy { t in
                  ToolCursorShape.polygons(t).allSatisfy { ToolCursorShape.signedArea(ToolCursorShape.clockwise($0)) > 0 } },
              "R TOOLS: every tool's pointer shape must be wound one way so its pieces fill as one")
        check(TrackTool.allCases.map(\.rawValue) == ["POINTER", "LOOP", "SPLIT", "STRETCH"],
              "R TOOLS: the Tracks edit bar has no Text (Aa) tool; clips and tracks are renamed from their right-click menu")
        s.trackTool = .loop
        check(s.tracksTool == .pointer, "R TOOLS: a Tracks toolbar mode must hand the pointer back from a pie tool")
        s.trackTool = .pointer
        s.showTouchToolBubble(.pianoRoll, at: .zero)
        s.pickTool(.marquee)
        check(s.activeTool(.pianoRoll) == .pointer && s.toolBubble != nil, "R TOOLS: the pie must not offer the Marquee (the Pointer drag-selects)")
        s.pickTool(.scissors)
        check(s.activeTool(.pianoRoll) == .scissors && s.toolBubble == nil, "R TOOLS: a touch-pie pick must stay on")
        s.showTouchToolBubble(.pianoRoll, at: .zero)
        s.pickTool(.pointer)
        check(s.activeTool(.pianoRoll) == .pointer && s.rollCmdTool == .scissors,
              "R TOOLS: picking Pointer must go back to normal and keep the last tool as the ⌘ alternate")
        // The audio editor's pie: Pointer = Trim, Scissors = Split, Fade (Select mode is its own key).
        s.showTouchToolBubble(.audioEditor, at: .zero)
        s.pickTool(.scissors)
        check(s.audioEditor.tool == .split && !s.audioEditor.selectMode && s.activeTool(.audioEditor) == .scissors,
              "R TOOLS: Scissors from the pie must be the audio editor's Split tool")
        s.toolBubble = Session.ToolBubble(window: .audioEditor, point: .zero, touch: false)
        s.pickTool(.marquee)
        check(!s.audioEditor.selectMode && s.toolBubble != nil, "R TOOLS: the audio editor's pie must not offer the Marquee")
        s.toolBubble = Session.ToolBubble(window: .audioEditor, point: .zero, touch: false)
        s.pickTool(.fade)
        check(s.audioEditor.tool == .trim && !s.audioEditor.selectMode && s.audioEditorCmdTool == .fade
              && s.activeTool(.audioEditor) == .pointer,
              "R TOOLS: the audio editor's ⌥ pie must store Fade as secondary without activating it")
        s.setCmdHeld(true)
        check(s.activeTool(.audioEditor) == .fade, "R TOOLS: ⌘ must temporarily activate audio editor Fade")
        s.setCmdHeld(false)
        check(s.activeTool(.audioEditor) == .pointer && s.audioEditorCmdTool == .fade,
              "R TOOLS: audio editor returns to Pointer while Fade remains assigned")
        s.setCmdHeld(true)
        check(s.activeTool(.audioEditor) == .fade, "R TOOLS: audio editor secondary must survive repeated ⌘ holds")
        s.setCmdHeld(false)
        s.toolBubble = Session.ToolBubble(window: .audioEditor, point: .zero, touch: false)
        s.pickTool(.pencil)
        check(s.audioEditor.tool == .trim && s.toolBubble != nil, "R TOOLS: the audio editor has no Pencil to pick")
        s.pickTool(.pointer)
        check(s.audioEditor.tool == .trim && s.activeTool(.audioEditor) == .pointer
              && s.audioEditorCmdTool == .fade, "R TOOLS: picking Pointer in the ⌥ pie must keep the audio editor's ⌘ tool")
        s.toolBubble = Session.ToolBubble(window: .tracks, point: .zero, touch: false)
        s.tracksCmdTool = .scissors
        s.pickTool(.marquee)
        s.setCmdHeld(true)
        check(s.tracksCmdTool == .marquee && s.activeTool(.tracks) == .marquee && s.toolBubble == nil,
              "R MARQUEE: picking the new top secondary slice assigns Marquee and closes the pie")
        s.setCmdHeld(false)
        check(AudioEditorTool.allCases.allSatisfy { AudioEditorTool($0.editTool) == $0 }, "R TOOLS: every audio editor tool must have its pie slice")
        // ⌘ always gives the secondary tool, whatever the main tool (2026-11-24): slicing with ⌘
        // works with any tool-row key or Select mode on; the Tracks toolbar's modes stand aside.
        s.audioEditorCmdTool = .scissors; s.tracksCmdTool = .pencil; s.rollCmdTool = .pencil
        s.audioEditor.tool = .fade
        s.setCmdHeld(true)
        check(s.activeTool(.audioEditor) == .scissors, "R TOOLS: ⌘ with the audio editor's Fade key on must slice")
        s.setCmdHeld(false)
        s.audioEditor.selectMode = true
        s.setCmdHeld(true)
        check(s.activeTool(.audioEditor) == .scissors, "R TOOLS: ⌘ in the audio editor's Select mode must slice")
        s.setCmdHeld(false)
        s.audioEditor.setPieTool(.scissors)
        s.setCmdHeld(true)
        check(s.activeTool(.audioEditor) == .scissors, "R TOOLS: ⌘ always preserves the selected secondary, even if Split was already on")
        s.setCmdHeld(false)
        s.audioEditor.setPieTool(.pointer)
        s.trackTool = .split
        s.setCmdHeld(true)
        check(s.activeTrackTool == .pointer && s.activeTool(.tracks) == .pencil,
              "R TOOLS: ⌘ with the Tracks toolbar's Scissors on must give the secondary tool")
        s.setCmdHeld(false)
        check(s.activeTrackTool == .split, "R TOOLS: letting go of ⌘ must put the toolbar mode back")
        s.trackTool = .pointer
        // The audio editor's tool keys remember the ⌘ tool like the piano roll's: Clip Gain
        // picked once, back to Trim, ⌘ held = Clip Gain.
        s.setTool(.gain, window: .audioEditor)
        s.setTool(.pointer, window: .audioEditor)
        s.setCmdHeld(true)
        check(s.audioEditor.tool == .trim && s.activeTool(.audioEditor) == .gain,
              "R TOOLS: Clip Gain picked in the audio editor must be what ⌘ gives there")
        s.setCmdHeld(false)
        s.syncCmd(keyboard: nil, eventFlags: .command)
        check(s.cmdHeld && s.activeTool(.pianoRoll) == .pencil, "R TOOLS: a press carrying ⌘ must turn the secondary tool on")
        s.syncCmd(keyboard: nil, eventFlags: [])
        check(!s.cmdHeld, "R TOOLS: a hold seen only in a click's flags must end on the next event without ⌘ (no stuck tool)")
        s.setCmdHeld(true)
        s.syncCmd(keyboard: false, eventFlags: [])
        check(s.cmdHeld, "R TOOLS: a pointer move must never release a ⌘ hold from a real key-down (only its key-up does)")
        s.setCmdHeld(false)

        // The tool pie: slices clockwise from the top; moving toward one and letting go of ⌥ picks it.
        check(ToolPieGeometry.slice(dx: 0, dy: -60, count: 4) == 0 && ToolPieGeometry.slice(dx: 60, dy: 0, count: 4) == 1
              && ToolPieGeometry.slice(dx: 0, dy: 60, count: 4) == 2 && ToolPieGeometry.slice(dx: -60, dy: 0, count: 4) == 3,
              "R TOOLS: the pie's slices must run clockwise from the top")
        check(ToolPieGeometry.slice(dx: 5, dy: -5, count: 4) == nil && ToolPieGeometry.slice(dx: 0, dy: -400, count: 4, reach: 120) == nil
              && ToolPieGeometry.slice(dx: 0, dy: -400, count: 4) == 0,
              "R TOOLS: the pie's centre picks nothing; a reach limit applies only to touch")
        check(ToolPieGeometry.slice(dx: 50, dy: 40, count: 3) == 1 && ToolPieGeometry.slice(dx: -50, dy: 40, count: 3) == 2,
              "R TOOLS: a three-slice pie must split the circle in thirds")
        let pc = ToolPieGeometry.centre(for: CGPoint(x: 3, y: 2000), in: CGSize(width: 1000, height: 700))
        check(pc.x == ToolPieGeometry.outerRadius + 6 && pc.y == 700 - ToolPieGeometry.outerRadius - 6, "R TOOLS: the pie must stay on screen")
        check(Session.ToolBubble(window: .tracks, point: .zero, touch: false).tools == [.marquee, .pencil, .gain, .scissors, .fade, .eraser]
              && Session.ToolBubble(window: .tracks, point: .zero, touch: true).tools == [.pointer, .marquee, .pencil, .gain, .scissors, .fade, .eraser]
              && Session.ToolBubble(window: .pianoRoll, point: .zero, touch: true).tools == [.pointer, .pencil, .paint, .scissors, .eraser, .stamp]
              && Session.ToolBubble(window: .pianoRoll, point: .zero, touch: false).tools == [.pointer, .pencil, .paint, .scissors, .eraser, .stamp]
              && Session.ToolBubble(window: .audioEditor, point: .zero, touch: false).tools == [.pointer, .scissors, .fade, .gain, .loop, .stretch, .copy, .eraser],
              "R TOOLS: Tracks secondary pie begins Marquee; primary keeps Pointer; each editor retains its own tools (Stamp Chord in piano roll only)")
        // Stamp Chord (2026-11-04): CPTP's chord list, rooted on the tapped row.
        let stampNames = StampChord.groups.flatMap { $0.chords.map(\.name) }
        check(StampChord.groups.count == 7 && stampNames.count == 41 && Set(stampNames).count == 41
              && ["Major", "Minor", "Dominant 7th", "Minor 7♭5", "13th", "7♯9", "sus2", "9sus4", "6/9", "Minor 7th interval"].allSatisfy { stampNames.contains($0) },
              "R STAMP: the chord menu must hold CPTP's 41 stamp chords in its 7 groups")
        var cMaj = MusicalKey(); cMaj.root = 0; cMaj.minor = false; cMaj.scaleID = "major"
        check(StampChord(name: "Major 7th", intervals: [0, 4, 7, 11]).pitches(root: 62, key: cMaj, voicing: .close) == [62, 66, 69, 73],
              "R STAMP: a fixed chord must sit on the tapped row whatever the key")
        check(StampChord.fromKey(.triad).pitches(root: 62, key: cMaj, voicing: .close) == [62, 65, 69]
              && StampChord.fromKey(.seventh).pitches(root: 67, key: cMaj, voicing: .close) == [67, 71, 74, 77],
              "R STAMP: From the Key must stack thirds through the scale (D → Dm, G → G7 in C major)")
        check(StampVoicing.open.voiced([60, 64, 67]) == [60, 67, 76] && StampVoicing.drop2.voiced([60, 64, 67, 71]) == [55, 60, 64, 71],
              "R STAMP: Open and Drop 2 must voice like CPTP")
        var cLock = cMaj; cLock.scaleLock = true
        check(StampChord.major.pitches(root: 61, key: cLock, voicing: .close).first.map { MusicScale.inScale($0, mask: cLock.mask) } == true,
              "R STAMP: Scale Lock must move the stamp's root into the key")
        check(StampChord(name: "Two octaves", intervals: [0, 12, 24]).pitches(root: 110, key: cMaj, voicing: .close) == [110, 122],
              "R STAMP: notes past 127 must be left out")
        let stamped = StampChord.major.notes(root: 60, start: 2, length: StampChord.length(snap: 0.25, beatsPerBar: 4), velocity: 90, key: cMaj, voicing: .close)
        check(stamped.count == 3 && stamped.allSatisfy { $0.startBeats == 2 && $0.lengthBeats == 4 && $0.velocity == 90 },
              "R STAMP: a stamp's notes must start together on the snap, at least a bar long, at the roll's velocity")
        check(StampChord.length(snap: 0.25, beatsPerBar: 3) == 3 && StampChord.length(snap: 8, beatsPerBar: 4) == 8,
              "R STAMP: a stamp must last at least one bar of the time signature (3/4 → 3 beats); a longer snap keeps its length")
        let toolBefore = s.rollTool, cmdBefore = s.rollCmdTool
        s.pickStampChord(StampChord.groups[1].chords[2])
        check(s.stampChord.name == "Dominant 7th" && s.rollTool == .stamp && s.activeTool(.pianoRoll) == .stamp,
              "R STAMP: picking a chord in the roll's menu must turn the Stamp tool on")
        s.rollTool = toolBefore; s.rollCmdTool = cmdBefore; s.stampChord = .major
        s.setOptionHeld(true)
        s.toolBubble = Session.ToolBubble(window: .pianoRoll, point: .zero, touch: false)
        s.toolPieHover = .scissors
        s.setOptionHeld(false)
        check(s.rollTool == .pointer && s.rollCmdTool == .scissors && s.toolBubble == nil && s.toolPieHover == nil,
              "R TOOLS: letting go of ⌥ must pick the slice pointed at as the ⌘ tool and close the pie")
        s.setOptionHeld(true)
        s.toolBubble = Session.ToolBubble(window: .pianoRoll, point: .zero, touch: false)
        s.setOptionHeld(false)
        check(s.rollCmdTool == .scissors && s.toolBubble == nil, "R TOOLS: letting go of ⌥ with the pointer in the centre must keep the ⌘ tool")
        s.setCmdHeld(true)
        s.toolBubble = Session.ToolBubble(window: .pianoRoll, point: .zero, touch: false)
        s.pickTool(.fade)
        check(s.rollCmdTool == .scissors && s.toolBubble != nil, "R TOOLS: a tool the window doesn't offer must not be picked")
        s.pickTool(.pencil)
        check(s.rollCmdTool == .pencil && s.rollTool == .pointer && s.toolBubble == nil && s.activeTool(.pianoRoll) == .pencil,
              "R TOOLS: a click on a slice must pick it as the ⌘ tool, close the pie and be in use while ⌘ is held")
        s.setCmdHeld(false)
        // Put every window back on the Pointer for the tests below.
        s.setTool(.pointer, window: .tracks); s.setTool(.pointer, window: .pianoRoll); s.setTool(.pointer, window: .audioEditor)
        s.tracksCmdTool = .pencil; s.rollCmdTool = .pencil

        // Marquee separation, Option-drag copy, Pencil region, Fade, Scissors on notes.
        var tt = Track(name: "TT", kind: .audio)
        var tr = Region(kind: .audio, name: "A", startBeats: 0, lengthBeats: 8)
        tr.fadeInBeats = 1; tr.fadeOutBeats = 1
        tt.regions = [tr]
        s.edit("Self-test tools") { $0.tracks.append(tt) }
        s.isolateMarquee(MarqueeRange(tracks: [tt.id], start: 2, end: 4))
        let pieces = (s.project.track(tt.id)?.regions ?? []).sorted { $0.startBeats < $1.startBeats }
        check(pieces.map(\.startBeats) == [0, 2, 4] && pieces.map(\.lengthBeats) == [2, 2, 4],
              "R MARQUEE: separating a range must cut the region at both edges (got \(pieces.map(\.startBeats)))")
        check(pieces.first?.fadeInBeats == 1 && pieces.first?.fadeOutBeats == 0 && pieces.last?.fadeOutBeats == 1 && pieces.last?.fadeInBeats == 0,
              "R TOOLS: cutting must keep the fade-in on the first piece and the fade-out on the last")
        // Delete and gain commands run against the actual Session edit/undo funnel, not
        // just mock geometry. Neither command may shift a following clip or touch another track.
        let selectedBeforeMarquee = s.project.track(tt.id)?.regions ?? []
        let following = Region(kind: .audio, name: "Next", startBeats: 24, lengthBeats: 2)
        var other = Track(name: "Other Marquee track", kind: .audio)
        let untouched = Region(kind: .audio, name: "Untouched", startBeats: 1, lengthBeats: 5)
        other.regions = [untouched]
        s.edit("Self-test Marquee range") { p in
            p.update(tt.id) { $0.regions.append(following) }
            p.tracks.append(other)
        }
        s.setKeyFocus(.tracks)
        s.tracksMarquee = MarqueeRange(tracks: [tt.id], start: 0.5, end: 1.5)
        s.deleteSelection(atBeat: 0)
        check(s.project.track(tt.id)?.regions.contains(where: { $0.startBeats == 0 && $0.endBeats == 0.5 }) == true &&
              s.project.track(tt.id)?.regions.contains(where: { $0.startBeats == 1.5 && $0.endBeats == 2 }) == true &&
              s.project.track(tt.id)?.region(following.id) == following && s.project.track(other.id)?.region(untouched.id) == untouched,
              "R MARQUEE: Delete clears only the chosen interval, no ripple")
        s.undo()
        check(s.project.track(tt.id)?.regions == selectedBeforeMarquee + [following], "R MARQUEE: Delete is one undo step")
        s.tracksMarquee = MarqueeRange(tracks: [tt.id], start: 2.25, end: 2.75)
        s.stepTracksClipGain(by: 1)
        check(s.project.track(tt.id)?.regions.contains(where: { $0.startBeats == 2.25 && $0.endBeats == 2.75 && $0.gainDecibels == 1 }) == true &&
              s.project.track(tt.id)?.regions.contains(where: { $0.startBeats == 2 && $0.endBeats == 2.25 && $0.gainDecibels == 0 }) == true &&
              s.project.track(other.id)?.region(untouched.id) == untouched, "R MARQUEE: gain isolates and raises only the range")
        s.undo()
        check(s.project.track(tt.id)?.regions == selectedBeforeMarquee + [following], "R MARQUEE: split plus gain is one undo")
        s.tracksMarquee = MarqueeRange(tracks: [tt.id], start: 10, end: 11)
        s.deleteSelection(atBeat: 0)
        check(s.project.track(tt.id)?.regions == selectedBeforeMarquee + [following], "R MARQUEE: empty selection cannot delete a track or clip")
        s.tracksMarquee = nil
        s.tapTracksMarquee(atBeat: 2.137)
        check(s.marqueeInsertionBeat == 2.137 && s.keyFocus == .tracks && s.selectedRegionID == nil, "R MARQUEE: single click retains the exact insertion beat")
        s.tracksMarquee = nil
        s.undo()       // remove setup track and following clip, leave original split fixture
        let countBefore = s.project.track(tt.id)?.regions.count ?? 0
        if let first = pieces.first { s.copyRegion(first.id, fromTrack: tt.id, rows: 0, toBeat: 12) }
        check((s.project.track(tt.id)?.regions.count ?? 0) == countBefore + 1 && pieces.first.flatMap { s.project.track(tt.id)?.region($0.id) }?.startBeats == 0,
              "R TOOLS: ⌥-drag must add a copy and leave the original where it was")
        s.addEmptyRegion(trackID: tt.id, startBeat: 20, lengthBeats: 4)
        check(s.project.track(tt.id)?.regions.contains { $0.startBeats == 20 && $0.kind == .audio && $0.audioClipID == nil } == true,
              "R TOOLS: the Pencil must make an empty region on the track")
        if let last = pieces.last {
            s.setFade(last.id, trackID: tt.id, fadeIn: 10, commit: true)
            let f = s.project.track(tt.id)?.region(last.id)
            check(f?.fadeInBeats == 3 && f?.fadeOutBeats == 1, "R TOOLS: fades must never overlap (fade-in clamped to 3, got \(f?.fadeInBeats ?? -1))")
        }
        let play = RegionPlay(startFrames: 0, endFrames: 1000, offsetFrames: 0, looped: false, gain: 1, buffer: nil, contentFrames: 0,
                              startBeats: 0, offsetBeats: 0, lengthBeats: 1, fadeInFrames: 100, fadeOutFrames: 100)
        check(play.fadeGain(at: 0) < 0.01 && abs(play.fadeGain(at: 500) - 1) < 1e-6 && play.fadeGain(at: 999) < 0.02 && abs(play.fadeGain(at: 50) - 0.7071) < 0.01,
              "R TOOLS: fades must rise from silence and fall to silence (equal-power)")

        var mt = Track(name: "MT", kind: .midi)
        var mr = Region(kind: .midi, name: "M", startBeats: 0, lengthBeats: 4)
        let longNote = MidiNote(pitch: 60, startBeats: 0, lengthBeats: 2, velocity: 100)
        mr.notes = [longNote]
        mt.regions = [mr]
        s.edit("Self-test notes") { $0.tracks.append(mt) }
        s.splitNotes([longNote.id], regionID: mr.id, trackID: mt.id, atContentBeat: 1)
        let cutNotes = (s.project.track(mt.id)?.region(mr.id)?.notes ?? []).sorted { $0.startBeats < $1.startBeats }
        check(cutNotes.map(\.startBeats) == [0, 1] && cutNotes.map(\.lengthBeats) == [1, 1], "R TOOLS: Scissors must cut a note in two")
        // Every cut is a new note that retriggers (2026-11-04): one note cut twice at awkward
        // beats plays three note-ons, same pitch and velocity, and no note-off lands after the next
        // piece's note-on (which would silence it).
        do {
            var cn = MidiNote(pitch: 64, startBeats: 0.1, lengthBeats: 0.9); cn.velocity = 77
            var cr = Region(kind: .midi, name: "Cut", startBeats: 0, lengthBeats: 4); cr.notes = [cn]
            var ct = Track(name: "Cut", kind: .midi); ct.regions = [cr]
            s.edit("Self-test cut") { $0.tracks.append(ct) }
            s.splitNotes([cn.id], regionID: cr.id, trackID: ct.id, atContentBeat: 0.3)
            let mid = s.project.track(ct.id)?.region(cr.id)?.notes.first { abs($0.startBeats - 0.3) < 1e-9 }
            if let mid { s.splitNotes([mid.id], regionID: cr.id, trackID: ct.id, atContentBeat: 0.7) }
            let parts = (s.project.track(ct.id)?.region(cr.id)?.notes ?? []).sorted { $0.startBeats < $1.startBeats }
            check(parts.count == 3 && parts.allSatisfy { $0.pitch == 64 && $0.velocity == 77 } && Set(parts.map(\.id)).count == 3,
                  "R TOOLS: two Scissors cuts must leave three separate notes with the same pitch and velocity")
            let plan = MidiPlan.build(regions: s.project.track(ct.id)?.regions ?? [])
            var sounding = 0, ons = 0, worst = 0
            for e in plan.events { if e.velocity > 0 { sounding += 1; ons += 1 } else { sounding -= 1 }; worst = max(worst, sounding) }
            check(ons == 3 && worst == 1, "R TOOLS: each cut piece must play its own note-on, with the note-off before the next piece's note-on")
            // A cut on a selection cuts every selected note crossing that beat, in one undo step.
            let a = MidiNote(pitch: 60, startBeats: 0, lengthBeats: 2), b = MidiNote(pitch: 67, startBeats: 0.5, lengthBeats: 2),
                c = MidiNote(pitch: 72, startBeats: 3, lengthBeats: 0.5)
            s.updateNotes(regionID: cr.id, trackID: ct.id, commit: true) { $0 = [a, b, c] }
            s.splitNotes([a.id, b.id, c.id], regionID: cr.id, trackID: ct.id, atContentBeat: 1)
            let after = s.project.track(ct.id)?.region(cr.id)?.notes ?? []
            check(after.count == 5 && after.filter { $0.pitch == 60 }.count == 2 && after.filter { $0.pitch == 67 }.count == 2
                  && after.filter { $0.pitch == 72 }.count == 1,
                  "R TOOLS: one Scissors cut on selected notes must cut every one it crosses, and leave the rest")
            s.undo()
            check((s.project.track(ct.id)?.region(cr.id)?.notes.count ?? 0) == 3, "R TOOLS: a cut on several notes must undo in one step")
            s.edit("Self-test cut done") { $0.tracks.removeAll { $0.id == ct.id } }
        }
        // Velocity lane: Draw sets the note under the finger; Ramp slopes the notes in its span.
        s.selectedNoteIDs = []
        s.setVelocities(regionID: mr.id, trackID: mt.id, nearContentBeat: 1.02, tolerance: 0.05, value: 40, commit: true)
        let vNotes = (s.project.track(mt.id)?.region(mr.id)?.notes ?? []).sorted { $0.startBeats < $1.startBeats }
        check(vNotes.map(\.velocity) == [100, 40], "R VELOCITY: Draw must set only the note under the finger (got \(vNotes.map(\.velocity)))")
        s.rampVelocities(regionID: mr.id, trackID: mt.id, from: 0, 20, to: 1, 120)
        let rNotes = (s.project.track(mt.id)?.region(mr.id)?.notes ?? []).sorted { $0.startBeats < $1.startBeats }
        check(rNotes.map(\.velocity) == [20, 120], "R VELOCITY: Ramp must slope the notes from the start value to the end value (got \(rNotes.map(\.velocity)))")
        // Group edits: several selected notes move velocity together, keeping their differences.
        s.offsetVelocities(regionID: mr.id, trackID: mt.id, from: Dictionary(uniqueKeysWithValues: rNotes.map { ($0.id, $0.velocity) }), by: 20, commit: true)
        let gNotes = (s.project.track(mt.id)?.region(mr.id)?.notes ?? []).sorted { $0.startBeats < $1.startBeats }
        check(gNotes.map(\.velocity) == [40, 127], "R VELOCITY: a group velocity edit must move every selected note by the same amount, held in 1…127 (got \(gNotes.map(\.velocity)))")
        check(RollGeometry.groupLength(1, delta: -0.5, minLength: 0.25) == 0.5 && RollGeometry.groupLength(0.1, delta: -0.5, minLength: 0.25) == 0.1
              && RollGeometry.groupLength(2, delta: 1, minLength: 0.25) == 3,
              "R ROLL: resizing one selected note must lengthen / shorten every selected note by the same amount, never below one step")
        let gs = RollGeometry.groupStart(start: 1, length: 2, delta: 0.5, minLength: 0.25)
        let gs2 = RollGeometry.groupStart(start: 1, length: 0.5, delta: 1, minLength: 0.25)
        check(gs.start == 1.5 && gs.length == 1.5 && gs2.start == 1.25 && gs2.length == 0.25 && NoteTrim.start(wanted: 1.13, end: 2, grid: 0.25, original: 1) == 1.25,
              "R ROLL: trimming one selected note's start must move every selected note's start by the same amount with its end kept")
        // Every note has a trim area inside each end (2026-11-12: 16 pt, drawn as a faint band): Pointer and Pencil trim there.
        check(RollGeometry.trimZone(width: 60) == 16 && RollGeometry.trimZone(width: 12) == 4 && RollGeometry.trimZone(width: -5) == 0,
              "R ROLL TRIM: every note must trim from both ends, a fingertip (16 pt) wide, never more than a third of the note")
        check(RollGeometry.noteGrab(x: 105, headX: 100, tailX: 200) == .head && RollGeometry.noteGrab(x: 195, headX: 100, tailX: 200) == .tail
              && RollGeometry.noteGrab(x: 150, headX: 100, tailX: 200) == .body && RollGeometry.noteGrab(x: 105, headX: 100, tailX: 106) == .tail && RollGeometry.noteGrab(x: 101, headX: 100, tailX: 106) == .head,
              "R ROLL TRIM: a press inside a note's start / end trim area trims that end, the middle moves it, a tiny note trims from both ends")
        check(RollGeometry.edgeGrab(x: 203, headX: 100, tailX: 200) == .tail && RollGeometry.edgeGrab(x: 97, headX: 100, tailX: 200) == .head
              && RollGeometry.edgeGrab(x: 207, headX: 100, tailX: 200) == nil && RollGeometry.edgeGrab(x: 150, headX: 100, tailX: 200) == nil,
              "R ROLL TRIM: a pointer just outside a note's end or start still grabs that end")
        check(RollGeometry.showsTrimBands(width: 40) && !RollGeometry.showsTrimBands(width: 12),
              "R ROLL TRIM: notes wide enough show their trim areas as bands inside the note")
        check(RollGeometry.noteTap(tool: .pencil) == .delete && RollGeometry.noteTap(tool: .pointer) == .select(audition: true),
              "R ROLL TAP: a Pencil tap on a note must remove it; a Pointer tap must select and play it, never delete")
        check(VelocityLane.value(forY: 8, height: 160, pad: 8) == 127 && VelocityLane.value(forY: 152, height: 160, pad: 8) == 0,
              "R VELOCITY: the lane's top is 127 and its bottom 0")
        s.isolateRollMarquee(MarqueeRange(tracks: [], start: 0.5, end: 1.5), regionID: mr.id, trackID: mt.id, contentOffset: 0)
        let roll = s.project.track(mt.id)?.region(mr.id)?.notes ?? []
        check(roll.count == 4 && s.selectedNoteIDs.count == 2, "R TOOLS: double-tapping a piano-roll Marquee must cut the notes at its edges and select the section")

        // Context menus: Copy / Paste, Duplicate, Duplicate Track (fresh plug-in instances), Delete Unused.
        var ct = Track(name: "CT", kind: .midi)
        var cr = Region(kind: .midi, name: "C", startBeats: 0, lengthBeats: 4)
        cr.notes = [MidiNote(pitch: 62, startBeats: 0, lengthBeats: 1, velocity: 90)]
        ct.regions = [cr]
        _ = try? ct.rack.add(typeID: TrimProcessor.descriptor.typeID)
        s.edit("Self-test menus") { $0.tracks.append(ct) }
        s.copyRegionToClipboard(cr.id, trackID: ct.id)
        s.pasteRegion(onTrack: ct.id, atBeat: 8)
        let pasted = s.project.track(ct.id)?.regions.first { $0.startBeats == 8 }
        check(pasted != nil && pasted?.id != cr.id && pasted?.notes.first?.id != cr.notes.first?.id && pasted?.notes.first?.pitch == 62,
              "R MENUS: Paste must put a copy (new IDs, same notes) at the playhead")
        s.duplicateRegion(cr.id, trackID: ct.id)
        check(s.project.track(ct.id)?.regions.contains { $0.startBeats == 4 } == true, "R MENUS: Duplicate must place a copy right after the region")
        s.duplicateTracks([ct.id], withContent: true)
        if let i = s.project.tracks.firstIndex(where: { $0.id == ct.id }), s.project.tracks.indices.contains(i + 1) {
            let dup = s.project.tracks[i + 1]
            let srcIDs = Set(s.project.tracks[i].rack.loaded.map(\.instanceID)), dupIDs = Set(dup.rack.loaded.map(\.instanceID))
            check(dup.id != ct.id && dup.regions.count == s.project.tracks[i].regions.count && srcIDs.isDisjoint(with: dupIDs) && !dupIDs.isEmpty,
                  "R MENUS: Duplicate with Content must copy regions and give every plug-in its own new instance")
        } else { check(false, "R MENUS: Duplicate with Content must add the copy below the track") }
        s.duplicateTracks([ct.id], withContent: false)
        let emptyCopies = s.project.tracks.filter { $0.regions.isEmpty }.count
        s.deleteUnusedTracks()
        check(emptyCopies > 0 && !s.project.tracks.contains { $0.regions.isEmpty }, "R MENUS: Delete Unused Tracks must remove every track with no regions")

        // Global Solo Clear / Recall snapshots the exact channels and alternates clear / restore.
        if let a = s.project.tracks.first?.id, let b = s.project.buses.first?.id ?? s.project.tracks.last?.id {
            s.setSolo(a, true); s.setSolo(b, true)
            let expected = Set([a, b])
            let lit = s.anySolo
            s.clearAllSolos()
            let cleared = !s.anySolo && !s.project.allChannels.contains { $0.solo } && s.canRecallSolo
            s.clearAllSolos()
            let restored = Set(s.project.allChannels.filter(\.solo).map(\.id)) == expected
            s.clearAllSolos()
            let clearedAgain = !s.anySolo && s.canRecallSolo
            s.clearAllSolos()
            let restoredAgain = Set(s.project.allChannels.filter(\.solo).map(\.id)) == expected
            check(lit && cleared && restored && clearedAgain && restoredAgain,
                  "R SOLO RECALL: global Solo must alternate exact clear and recall without losing its snapshot")
            s.clearAllSolos()
        }

        // Mute All key: unlit mutes every track (buses and master stay open); lit unmutes every
        // channel; each press is one undo step.
        if let a = s.project.tracks.first?.id {
            s.project.allChannels.filter(\.mute).forEach { s.setMute($0.id, false) }
            s.toggleMuteAll()
            let allTracks = s.anyMute && s.project.tracks.allSatisfy(\.mute) && !s.project.master.mute
            s.undo()
            let undone = !s.anyMute
            s.setMute(a, true)
            s.toggleMuteAll()
            check(allTracks && undone && !s.anyMute, "R MUTE ALL: the Mute All key must mute every track in one undo step, and unmute every channel while any is muted")
        }

        // Drag-select: the box picks every region it touches; the group moves, copies, trims,
        // copies to the clipboard and deletes together.
        var ga = Track(name: "GA", kind: .midi), gb = Track(name: "GB", kind: .midi)
        let r1 = Region(kind: .midi, name: "G1", startBeats: 0, lengthBeats: 4)
        let r2 = Region(kind: .midi, name: "G2", startBeats: 8, lengthBeats: 4)
        let r3 = Region(kind: .midi, name: "G3", startBeats: 2, lengthBeats: 4)
        ga.regions = [r1, r2]; gb.regions = [r3]
        ga.laneHeight = 60; gb.laneHeight = 60
        let gLanes = Session.laneLayout(tracks: [ga, gb], automation: nil)
        check(gLanes.map { $0.top } == [0, 62], "R DRAG-SELECT: lanes must stack 2 pt apart from the top")
        let hit = Set(Session.regionsTouched(by: RubberBand(startBeat: 3, endBeat: 1, startY: 10, endY: 100), lanes: gLanes))
        check(hit == [r1.id, r3.id], "R DRAG-SELECT: a box across two lanes must select what it touches there and nothing outside its time span (got \(hit.count))")
        check(Session.regionsTouched(by: RubberBand(startBeat: 6.25, endBeat: 7.75, startY: 0, endY: 200), lanes: gLanes).isEmpty,
              "R DRAG-SELECT: a box in the gap between regions must select nothing")
        s.edit("Self-test drag-select") { $0.tracks.append(ga); $0.tracks.append(gb) }
        // The box never moves the focused track while it is out (that scrolled the rows and
        // opened windows under it); the lift does, to the track of the top-left clip it touched.
        s.select(s.project.master.id)
        let focusBefore = s.selectedChannelID
        s.scrollBeats = 8; s.scrollY = 56
        let scrollBefore = (s.scrollBeats, s.scrollY)
        s.updateRubberBand(RubberBand(startBeat: 1, endBeat: 3, startY: 0, endY: 1_000_000), keeping: [])
        let lead = s.rubberBandLead
        let heldDuringDrag = s.selectedChannelID == focusBefore && lead != nil
        let leadTrack = lead.flatMap { l in s.project.tracks.first { $0.region(l) != nil }?.id }
        s.endRubberBand()
        check(heldDuringDrag && s.rubberBandLead == nil
              && (!AppSettings.shared.selectTrackOnRegionSelection || s.selectedChannelID == leadTrack),
              "R DRAG-SELECT: the box must leave the focused track alone until the finger lifts, then focus the first clip's track")
        check(s.arrangeScroll.preservesSelectionViewport && s.scrollBeats == scrollBefore.0 && s.scrollY == scrollBefore.1,
              "R DRAG-SELECT: picking a group does not reveal the new focus or scroll either axis")
        s.selectRegionForTap(r1.id)
        s.toggleRegionInSelection(r3.id)
        check(s.selectedRegionIDs == [r1.id, r3.id] && s.selectedRegionID == r3.id &&
              s.arrangeScroll.preservesSelectionViewport && s.scrollBeats == scrollBefore.0 && s.scrollY == scrollBefore.1,
              "R DRAG-SELECT: additive picks across tracks preserve both scroll axes")
        s.selectRegionForTap(r2.id)
        s.cancelRubberBand(restoring: [r1.id, r3.id], primary: r3.id)
        check(s.selectedRegionIDs == [r1.id, r3.id] && s.selectedRegionID == r3.id,
              "R DRAG-SELECT: interrupting a box restores the exact group and its primary clip")
        s.selectedRegionIDs = [r1.id, r3.id]; s.selectedRegionID = r1.id
        check(s.groupSelection(containing: r1.id) == [r1.id, r3.id] && s.groupSelection(containing: r2.id) == nil,
              "R DRAG-SELECT: only a region inside the selection drags the group")
        var gOrigins = s.regionOrigins([r1.id, r3.id])
        s.moveRegionGroup(gOrigins, anchor: r1.id, toBeat: 4, rows: 0, commit: false)
        s.moveRegionGroup(gOrigins, anchor: r1.id, toBeat: 4, rows: 0, commit: true)
        check(s.project.track(ga.id)?.region(r1.id)?.startBeats == 4 && s.project.track(gb.id)?.region(r3.id)?.startBeats == 6,
              "R DRAG-SELECT: dragging one selected region must move every selected region by the same amount")
        s.undo()
        check(s.project.track(ga.id)?.region(r1.id)?.startBeats == 0 && s.project.track(gb.id)?.region(r3.id)?.startBeats == 2,
              "R DRAG-SELECT: one undo must put the whole group back")
        gOrigins = s.regionOrigins([r1.id, r3.id])
        s.moveRegionGroup(gOrigins, anchor: r3.id, toBeat: -10, rows: 0, commit: true)
        check(s.project.track(ga.id)?.region(r1.id)?.startBeats == 0, "R DRAG-SELECT: a group must stop at bar 1, keeping its spacing")
        s.selectedRegionIDs = [r1.id, r3.id]; s.selectedRegionID = r1.id
        gOrigins = s.regionOrigins([r1.id, r3.id])
        s.trimRegionGroup(gOrigins, anchor: r1.id, rightEdgeTo: 8, commit: true)
        check(s.project.track(ga.id)?.region(r1.id)?.lengthBeats == 8 && s.project.track(gb.id)?.region(r3.id)?.lengthBeats == 8,
              "R DRAG-SELECT: trimming one selected region's end must trim every selected region's end as much")
        s.selectedRegionIDs = [r1.id, r3.id]; s.selectedRegionID = r1.id
        gOrigins = s.regionOrigins([r1.id, r3.id])
        let beforeCopy = s.project.tracks.flatMap(\.regions).count
        s.copyRegionGroup(gOrigins, anchor: r1.id, toBeat: 16, rows: 0)
        check(s.project.tracks.flatMap(\.regions).count == beforeCopy + 2 && s.selectedRegionIDs.count == 2
              && !s.selectedRegionIDs.contains(r1.id) && s.project.track(gb.id)?.regions.contains { $0.startBeats == 18 } == true,
              "R DRAG-SELECT: ⌥-dragging a selected region must copy the whole group, the same distance away")
        s.selectedRegionIDs = [r1.id, r3.id]; s.selectedRegionID = r1.id
        s.copyRegionToClipboard(r1.id, trackID: ga.id)
        check(s.regionClipboard?.others.count == 1 && s.regionClipboard?.others.first?.rows == 1,
              "R DRAG-SELECT: Copy on a selected region must copy the whole selection with its track spacing")
        s.pasteRegion(onTrack: ga.id, atBeat: 32)
        check(s.project.track(ga.id)?.regions.contains { $0.startBeats == 32 } == true && s.project.track(gb.id)?.regions.contains { $0.startBeats == 34 } == true,
              "R DRAG-SELECT: Paste must put the group back with the same spacing in time and across tracks")
        s.selectedRegionIDs = [r1.id, r3.id]; s.selectedRegionID = r1.id
        s.deleteSelectedRegions()
        check(s.project.track(ga.id)?.region(r1.id) == nil && s.project.track(gb.id)?.region(r3.id) == nil && s.project.track(ga.id)?.region(r2.id) != nil,
              "R DRAG-SELECT: Delete must remove every selected region and nothing else")
        s.edit("Self-test drag-select cleanup") { p in p.tracks.removeAll { $0.id == ga.id || $0.id == gb.id } }

        // X (and every window key): one press is one toggle, however many paths it arrives by and
        // however long the main thread was busy opening the mixer in between.
        do {
            var g = KeyPressGate()
            // First press ever: the key command wins, the GameController copy 0.4 s later (mixer
            // still building) is the same press… but the GameController is the truth from now on.
            let first = g.allow("Mixer", source: .keyCommand, now: 10, gameControllerCanSee: true, repeats: false)
            let lateCopy = g.allow("Mixer", source: .gameController, now: 10.4, gameControllerCanSee: true, repeats: false)
            // From then on: the GameController fires, a key command for the same press (even 0.6 s
            // late) and UIKit's key repeat while X is held do nothing.
            let second = g.allow("Mixer", source: .gameController, now: 12, gameControllerCanSee: true, repeats: false)
            let dup = g.allow("Mixer", source: .keyCommand, now: 12.6, gameControllerCanSee: true, repeats: false)
            let held = g.allow("Mixer", source: .keyCommand, now: 13.1, gameControllerCanSee: true, repeats: false)
            // Arrows still repeat through UIKit while held, but not as a copy of the press itself.
            let arrow = g.allow("Forward 1 bar", source: .gameController, now: 20, gameControllerCanSee: true, repeats: true)
            let arrowCopy = g.allow("Forward 1 bar", source: .keyCommand, now: 20.05, gameControllerCanSee: true, repeats: true)
            let arrowRepeat = g.allow("Forward 1 bar", source: .keyCommand, now: 20.5, gameControllerCanSee: true, repeats: true)
            check(first && !lateCopy && second && !dup && !held && arrow && !arrowCopy && arrowRepeat,
                  "R KEYS: X must toggle the mixer once per press, never open-then-close")
            var u = KeyPressGate()      // no GameController keyboard: the time rule
            check(u.allow("Mixer", source: .keyCommand, now: 1, gameControllerCanSee: true, repeats: false)
                  && !u.allow("Mixer", source: .press, now: 1.3, gameControllerCanSee: true, repeats: false)
                  && !u.allow("Mixer", source: .keyCommand, now: 1.2, gameControllerCanSee: true, repeats: false)
                  && u.allow("Mixer", source: .keyCommand, now: 2, gameControllerCanSee: true, repeats: false),
                  "R KEYS: without the GameController keyboard, one press must still toggle once")
        }

        // Zoom keeps every clip on its bar: a pinch only anchors at the fingers (nothing slides the
        // view after), the zoom keys anchor at a visible playhead or else the middle; a hand
        // scroll only pauses Follow.
        do {
            // Playhead at beat 10 in 0…16 (16 pt/beat, 256 pt wide): the keys zoom around it.
            let at = ZoomKeyAnchor.x(scroll: 0, pointsPerBeat: 16, width: 256, playhead: 10)
            let after = ZoomKeyAnchor.scroll(0, old: 16, new: 32, width: 256, playhead: 10)
            // Playhead off screen: around the middle (beat 8 stays at 128 pt).
            let mid = ZoomKeyAnchor.scroll(0, old: 16, new: 32, width: 256, playhead: 40)
            // A pinch at beat 2 (32 pt) zoomed 4×: beat 2 stays at 32 pt even though the playhead
            // at beat 10 leaves the screen (it used to slide the view and move the clips).
            let pinch = ZoomAnchor.scroll(scroll: 0, anchor: 32, oldScale: 16, newScale: 64)
            check(at == 160 && abs(after + 160.0 / 32 - 10) < 1e-9 && abs(mid + 128.0 / 32 - 8) < 1e-9
                  && abs(pinch + 32.0 / 64 - 2) < 1e-9,
                  "R ZOOM ANCHOR: zoom must keep the beat under the fingers / playhead / middle where it is")
            let pause = FollowPause()
            pause.scrolled(now: 100)
            check(!pause.following(now: 100.5) && pause.following(now: 100 + FollowPause.hold),
                  "R PLAYHEAD: a hand scroll must only pause Follow, then the view catches the playhead again")
        }

        // Catch Playhead (→| key): follows while playing; stopped, only when the playhead is moved.
        do {
            check(PlayheadCatch.shouldFollow(on: true, playing: true, moved: false, paused: false)
                  && PlayheadCatch.shouldFollow(on: true, playing: false, moved: true, paused: false),
                  "R CATCH: Catch must follow while playing, and when the playhead is moved while stopped")
            check(!PlayheadCatch.shouldFollow(on: true, playing: false, moved: false, paused: false)
                  && !PlayheadCatch.shouldFollow(on: false, playing: true, moved: true, paused: false)
                  && !PlayheadCatch.shouldFollow(on: true, playing: true, moved: true, paused: true),
                  "R CATCH: Catch must leave a hand scroll alone while stopped, when off, and while a hand scroll pauses it")
            let c = PlayheadCatch()
            var t = TransportTelemetry(); t.sampleRate = 48000; t.tempo = 120; t.playing = false
            t.positionFrames = 0
            let first = c.scroll(for: t, on: true, paused: false, scroll: 20, visible: 16)
            t.positionFrames = 48000            // Go to bar 1 beat 3 while stopped, view at beats 20…36
            let located = c.scroll(for: t, on: true, paused: false, scroll: 20, visible: 16)
            let again = c.scroll(for: t, on: true, paused: false, scroll: 20, visible: 16)
            check(first == nil && located != nil && abs((located ?? -1) - 1.2) < 1e-9 && again == nil,
                  "R CATCH: moving the playhead while stopped must bring it into view, once")
        }

        // Hold and drag a track to a new place (Tracks area / mixer).
        do {
            let a = UUID(), b = UUID(), c = UUID(), d = UUID(), s1 = UUID(), s2 = UUID()
            // Rows on screen: A, B, Stack S (with S1, S2 under it), D; each 50 tall.
            let rows: [TrackReorderPlan.Row] = [
                .init(id: a, parent: nil, length: 50), .init(id: b, parent: nil, length: 50),
                .init(id: c, parent: nil, length: 50), .init(id: s1, parent: c, length: 50), .init(id: s2, parent: c, length: 50),
                .init(id: d, parent: nil, length: 50)]
            guard let pa = TrackReorderPlan(rows: rows, moving: a) else { check(false, "R TRACK MOVE: a plan must exist for a row on screen"); return }
            // A dragged down past B: B slides up by A's size, A lands in front of the stack.
            check(pa.before(60) == c && pa.offsets(60)[b] == -50 && pa.offsets(60)[a] == 60 && pa.offsets(60)[c] == nil
                  && pa.before(10) == b && pa.isNoMove(10),
                  "R TRACK MOVE: dragging a track past another must make room and land after it")
            // A dragged past the whole stack: the stack (main and subtracks) slides up as one.
            let past = pa.offsets(200)
            check(pa.before(200) == d && past[c] == -50 && past[s1] == -50 && past[s2] == -50,
                  "R TRACK MOVE: a stack must make room as one block")
            // The stack moved up takes its subtracks; a subtrack stays inside its stack.
            guard let pc = TrackReorderPlan(rows: rows, moving: c) else { check(false, "R TRACK MOVE: a plan must exist for a row on screen"); return }
            guard let ps = TrackReorderPlan(rows: rows, moving: s2) else { check(false, "R TRACK MOVE: a plan must exist for a row on screen"); return }
            check(pc.before(-100) == b && Set(pc.offsets(-100).filter { $0.value == -100 }.keys) == [c, s1, s2] && pc.offsets(-100)[b] == 150
                  && ps.before(-300) == s1 && ps.clamped(-300) == -50 && ps.before(300) == nil && ps.clamped(300) == 0,
                  "R TRACK MOVE: a stack moves with its subtracks; a subtrack never leaves its stack")
            // The project: A after B, one undo step; a stack keeps its subtracks right under it.
            var p = Project.new()
            p.tracks = [Track(name: "A", kind: .midi), Track(name: "B", kind: .audio), Track(name: "C", kind: .midi)]
            let ids = p.tracks.map(\.id)
            check(p.moveTrack(ids[0], before: ids[2]) && p.tracks.map(\.id) == [ids[1], ids[0], ids[2]]
                  && p.moveTrack(ids[2], before: nil) == false && p.moveTrack(ids[2], before: ids[1]) && p.tracks.map(\.id) == [ids[2], ids[1], ids[0]],
                  "R TRACK MOVE: the project's track order must follow the drop")
            var q = Project.new()
            var main = Track(name: "S", kind: .bus); main.stackKind = .summing
            var sub = Track(name: "S1", kind: .midi); sub.stackParentID = main.id
            let top = Track(name: "T", kind: .midi)
            q.tracks = [main, sub, top]
            q.normalizeStacks()
            check(q.moveTrack(top.id, before: main.id) && q.tracks.map(\.id) == [top.id, main.id, sub.id]
                  && !q.moveTrack(top.id, before: sub.id),
                  "R TRACK MOVE: a stack must move with its subtracks, and a track can't be dropped between them")
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-MOVE-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let ss = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
            ss.addTrack(kind: .midi); ss.addTrack(kind: .midi)
            let before = ss.project.tracks.map(\.id)
            if before.count >= 2 {
                ss.moveTrack(before[0], before: nil)
                let moved = ss.project.tracks.map(\.id)
                ss.undo()
                check(moved.last == before[0] && ss.project.tracks.map(\.id) == before,
                      "R TRACK MOVE: a move must be one undo step")
            }
        }

        // Holding a mixer strip's name plate or foot switches the mixer's scroll off before the
        // finger moves, so the drag moves the strip, not the mixer (UI/TrackReorderGesture.swift).
        check(!KnobScrollGuard.panEnabled(knobTurning: false, trackHeld: true)
              && KnobScrollGuard.panEnabled(knobTurning: false, trackHeld: false),
              "R TRACK MOVE: the mixer must keep still while a strip is held to be moved, and scroll again after")

        // Edge auto-scroll while a track is dragged (UI/TrackReorderGesture.swift).
        do {
            let z = ReorderAutoScroll.zone, top = ReorderAutoScroll.maxSpeed
            check(ReorderAutoScroll.speed(finger: 400, lo: 0, hi: 800) == 0,
                  "R TRACK MOVE: no auto-scroll away from the edges")
            let nearTop = ReorderAutoScroll.speed(finger: z / 2, lo: 0, hi: 800)
            check(nearTop < 0 && nearTop > -top,
                  "R TRACK MOVE: near the top edge the list must scroll up, slower than full speed")
            check(ReorderAutoScroll.speed(finger: 800 - z / 2, lo: 0, hi: 800) == -nearTop,
                  "R TRACK MOVE: near the bottom edge the list must scroll down as fast as the top does")
            check(ReorderAutoScroll.speed(finger: -50, lo: 0, hi: 800) == -top
                  && ReorderAutoScroll.speed(finger: 900, lo: 0, hi: 800) == top,
                  "R TRACK MOVE: past an edge the list must scroll at full speed, no faster")
            check(ReorderAutoScroll.speed(finger: 5, lo: 0, hi: z * 2) == 0,
                  "R TRACK MOVE: a view too small for two edge zones must not auto-scroll")
        }

        // Mixer clip drag (UI/MixerClipDrag.swift, Model/MixerClipCopy.swift): hold a strip's clip,
        // drop it on another strip's tile, a copy lands on that track; kinds never cross.
        do {
            check(MixerClipDrop.accepts(source: .audio, target: .audio) && MixerClipDrop.accepts(source: .midi, target: .midi)
                  && !MixerClipDrop.accepts(source: .audio, target: .midi) && !MixerClipDrop.accepts(source: .midi, target: .audio)
                  && !MixerClipDrop.accepts(source: .midi, target: .bus),
                  "R MIXER CLIP COPY: audio clips go only on audio tracks, MIDI clips only on MIDI tracks")
            let a = UUID(), b = UUID()
            check(MixerClipTileState.of(track: a, kind: .midi, source: a, sourceKind: .midi, target: nil) == .lifted
                  && MixerClipTileState.of(track: b, kind: .midi, source: a, sourceKind: .midi, target: b) == .accepts
                  && MixerClipTileState.of(track: b, kind: .audio, source: a, sourceKind: .midi, target: b) == .refuses("MIDI ONLY")
                  && MixerClipTileState.of(track: b, kind: .audio, source: nil, sourceKind: .audio, target: nil) == .idle,
                  "R MIXER CLIP COPY: the held tile lifts; the tile under the finger shows if the clip can go there")
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-CLIPCOPY-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let cs = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
            cs.addTrack(kind: .midi); cs.addTrack(kind: .midi); cs.addTrack(kind: .audio)
            let ids = cs.project.tracks.suffix(3).map(\.id)
            if ids.count == 3 {
                var r = Region(kind: .midi, name: "Clip", startBeats: 8, lengthBeats: 4)
                r.notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1, velocity: 100)]
                cs.edit("Seed") { $0.update(ids[0]) { $0.regions.append(r) } }
                let refused = cs.copyClip(r.id, fromTrack: ids[0], toTrack: ids[2])
                let copied = cs.copyClip(r.id, fromTrack: ids[0], toTrack: ids[1])
                let c = cs.project.track(ids[1])?.regions.first
                check(!refused && copied && cs.project.track(ids[0])?.regions.count == 1
                      && cs.project.track(ids[2])?.regions.isEmpty == true
                      && c?.startBeats == 8 && c?.lengthBeats == 4 && c?.id != r.id && c?.notes.count == 1
                      && c?.notes.first?.id != r.notes.first?.id && c?.notes.first?.pitch == 60,
                      "R MIXER CLIP COPY: the copy lands on the target at the same place with new IDs; the original stays; MIDI never lands on audio")
                cs.undo()
                check(cs.project.track(ids[1])?.regions.isEmpty == true && cs.project.track(ids[0])?.regions.count == 1,
                      "R MIXER CLIP COPY: the copy must be one undo step")
            }
        }

        // The piano roll's velocity lane folds to its top row with its › key (R VELOCITY LANE
        // checks that it starts folded each time the editor opens).
        check(VelocityLane.height(folded: true) == VelocityLane.foldedHeight && VelocityLane.height(folded: false) == VelocityLane.openHeight
              && VelocityLane.foldedHeight == 38 && VelocityLane.openHeight > VelocityLane.foldedHeight,
              "R VELOCITY FOLD: folded shows only the 38 pt top row, open the full lane")

        // Space: a quick second press pauses (decided from what was just sent, not the display clock).
        s.play()
        s.togglePlay()
        check(!s.isTransportPlaying, "R KEYS: Space pressed right after Play must pause")
        s.togglePlay()
        check(s.isTransportPlaying, "R KEYS: Space when paused must play")
        s.stop()
        // Return: Cycle on = the cycle's first beat (wherever the cycle sits), Cycle off = the song start.
        var rt = TransportState()
        rt.loopEnabled = true; rt.loopStartBeats = 32; rt.loopEndBeats = 48
        check(Session.returnTarget(rt) == 32, "R KEYS: Return with Cycle on must go to the cycle start (got \(Session.returnTarget(rt)))")
        rt.loopEnabled = false
        check(Session.returnTarget(rt) == 0, "R KEYS: Return with Cycle off must go to the song start")
        rt.loopEnabled = true; rt.loopStartBeats = 16; rt.loopEndBeats = 16
        check(Session.returnTarget(rt) == 0, "R KEYS: Return with an empty cycle must go to the song start")
        let re = AudioEngine()
        var rp = Project.new(name: "Return")
        rp.transport.loopEnabled = true; rp.transport.loopStartBeats = 8; rp.transport.loopEndBeats = 16
        re.apply(rp)
        re.post(.locate(beats: 12))
        re.post(.locate(beats: Session.returnTarget(rp.transport)))
        let scratch = SampleBuffer(capacity: 64)
        re.renderOffline(frames: 64, outL: scratch.pointer, outR: scratch.pointer)
        let cycleStartFrames = Int64(8 * 60 / rp.tempo * re.sampleRate)
        check(abs(re.offlinePositionFrames - cycleStartFrames) <= 64,
              "R KEYS: Return with Cycle on must put the playhead at the cycle start (at frame \(re.offlinePositionFrames), want \(cycleStartFrames))")

        // B strip: content taller than its space scales down to fit (no 40 % floor), and
        // is never squeezed into an unmeasured zero box.
        check(FitToHeight<EmptyView>.scale(natural: 900, available: 200) < 0.25 && FitToHeight<EmptyView>.scale(natural: 0, available: 200) == 1
              && FitToHeight<EmptyView>.scale(natural: 300, available: 600) == 1,
              "R LAYOUT: B cards must shrink to fit any height and never grow")

        // Pan readouts (L64 … C … R63) and count-in lengths; R records with the Play Surface open.
        check(PanReadout.text(0) == "C" && PanReadout.text(-1) == "L64" && PanReadout.text(1) == "R63" && PanReadout.text(0.5) == "R32" && PanReadout.text(-0.25) == "L16",
              "R PAN: pan knobs must read L / C / R values")
        s.setCountIn(CountIn(bars: 4, beats: 0))
        s.countInOn = false
        let offCount = s.countIn
        s.countInOn = true
        check(offCount.isNone && s.countIn == CountIn(bars: 4, beats: 0) && CountIn.barChoices.map(\.bars) == [1, 2, 3, 4],
              "R COUNT IN: None, 1–4 bars or 1/4 … 16/4; tapping off and on keeps the length")
        s.setCountIn(.none)
        // While the typing keyboard plays notes (Play Surface, TYPING) only its own keys stand aside.
        func live(_ name: String) -> Bool { ShortcutTable.all.contains { $0.name == name && !$0.isTypingKey } }
        check(live("Record") && live("Cycle Mode") && live("Play / Stop") && live("Go to Beginning") && live("Delete selection"),
              "R KEYS: Space, Return, R, C and Delete work while the Play Surface or typing keyboard is on")
        check(live("Pop-up Windows (hide; again brings them back)") && live("Inspector (selected track)") && live("Plug-in area (track quick access)")
              && live("Mute (selected track)") && live("Undo") && live("Next key focus window (Tracks, Editor, Mixer)"),
              "R KEYS: Shift-V, I, B, M, ⌘Z and Tab work while the Play Surface or typing keyboard is on")
        check(ShortcutTable.all.filter(\.isTypingKey).allSatisfy { s in s.modifiers.isEmpty && Shortcut.typingKeys.contains(Character(s.key.character.lowercased())) }
              && Shortcut.typingKeys == Set("asdfghjkl;'wetyuozx"),
              "R KEYS: only the typing keyboard's own keys (notes and Z / X octave) stand aside while it plays")
        check(Shortcut(.editing, "Test Up", .upArrow, .shift, label: "").chord == KeyChord(key: "up", modifiers: KeyChord.shift)
              && Shortcut(.editing, "Test Space", .space, label: "").chord == KeyChord(key: "space", modifiers: 0)
              && Shortcut(.editing, "Test Quantize", "q", .command, label: "").chord == KeyChord(key: "q", modifiers: KeyChord.command),
              "R KEYS: special and Command keys serialize on iOS 16 without KeyEquivalent equality")

        // Fader dock pan ring: centred = no arc; hard left / right = the knob's full ±135°.
        check(PanArc.sweepDegrees(pan: 0) == 0 && PanArc.sweepDegrees(pan: -1) == -135 && PanArc.sweepDegrees(pan: 0.5) == 67.5 && PanArc.sweepDegrees(pan: 3) == 135,
              "R PAN: the green pan ring must run from the centre to the pan position")

        // Virtual knobs (UI/KnobTurn.swift, UI/VirtualKnob.swift): every knob's values sit on the
        // same 270° arc and turn with one engine.
        do {
            let t0 = Date(timeIntervalSinceReferenceDate: 0)
            func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
            check(KnobTurn.angle(0) == -135 && KnobTurn.angle(0.5) == 0 && KnobTurn.angle(1) == 135 && KnobTurn.angle(2) == 135,
                  "R KNOB: values must sit on the 270° arc, -135° … +135° from the top")
            var tap = KnobTurn(value: 0.3, at: .zero, center: .zero, mode: .vertical, time: t0)
            check(tap.move(to: CGPoint(x: 1, y: -2), time: at(0.05)) == nil && !tap.turning && tap.value == 0.3,
                  "R KNOB: a touch inside the 3 pt dead zone is a tap and never moves the knob")
            var fast = KnobTurn(value: 0, at: .zero, center: .zero, travel: 200, mode: .vertical, time: t0)
            _ = fast.move(to: CGPoint(x: 0, y: -7), time: at(0.01))
            for i in 1...10 { _ = fast.move(to: CGPoint(x: 0, y: -7 - 10 * CGFloat(i)), time: at(0.01 + 0.02 * Double(i))) }
            check(fast.turning && abs(fast.value - 0.5) < 1e-6 && !fast.fine,
                  "R KNOB: a normal vertical drag of half the travel must turn the knob half way")
            var slow = KnobTurn(value: 0, at: .zero, center: .zero, travel: 200, mode: .vertical, time: t0)
            _ = slow.move(to: CGPoint(x: 0, y: -7), time: at(0.01))
            for i in 1...100 { _ = slow.move(to: CGPoint(x: 0, y: -7 - CGFloat(i)), time: at(0.01 + 0.1 * Double(i))) }
            check(!slow.fine && abs(slow.value - 0.5) < 1e-6,
                  "R KNOB: a slow drag turns at the same steady rate as a fast one (fine is Shift)")
            KnobTurn.fineKeyDown = true
            var shifted = KnobTurn(value: 0, at: .zero, center: .zero, travel: 200, mode: .vertical, time: t0)
            _ = shifted.move(to: CGPoint(x: 0, y: -7), time: at(0.01))
            for i in 1...10 { _ = shifted.move(to: CGPoint(x: 0, y: -7 - 10 * CGFloat(i)), time: at(0.01 + 0.02 * Double(i))) }
            KnobTurn.fineKeyDown = false
            check(shifted.fine && abs(shifted.value - 0.1) < 1e-6,
                  "R KNOB: Shift held turns a knob at a fifth of the rate (fine)")
            check(KnobTurn.mode == .vertical, "R KNOB: every knob in the app turns by sliding up / down (no circular setting)")
            var right = KnobTurn(value: 0.5, at: .zero, center: .zero, travel: 200, mode: .vertical, time: t0)
            _ = right.move(to: CGPoint(x: 7, y: 0), time: at(0.01))
            _ = right.move(to: CGPoint(x: 57, y: 0), time: at(0.06))
            check(right.value == 0.5, "R KNOB: sliding sideways never turns a knob (up / down only)")
            func circle(_ deg: Double) -> CGPoint { CGPoint(x: 50 * sin(deg * .pi / 180), y: -50 * cos(deg * .pi / 180)) }
            var turnRound = KnobTurn(value: 0.5, at: circle(0), center: .zero, mode: .circular, time: t0)
            for i in 1...18 { _ = turnRound.move(to: circle(Double(i) * 5), time: at(0.01 * Double(i))) }
            check(abs(turnRound.value - (0.5 + 80.0 / 270)) < 1e-6,
                  "R KNOB: a circular drag must follow the finger's angle round the knob")
            var clamp = KnobTurn(value: 0.9, at: circle(0), center: .zero, mode: .circular, time: t0)
            for i in 1...36 { _ = clamp.move(to: circle(Double(i) * 5), time: at(0.01 * Double(i))) }
            let atTop = clamp.value
            for i in stride(from: 35, through: 0, by: -1) { _ = clamp.move(to: circle(Double(i) * 5), time: at(1 + 0.01 * Double(36 - i))) }
            check(atTop == 1 && abs(clamp.value - (1 - 180.0 / 270)) < 1e-6,
                  "R KNOB: a circular drag stops at the end of the arc and turns back at once")
            check(KnobTurn.angleDelta(from: 170, to: -170) == 20 && KnobTurn.angleDelta(from: -170, to: 170) == -20,
                  "R KNOB: crossing the bottom of the circle must not jump the knob")
            var printed = KnobTurn(value: 0, at: circle(0), center: .zero, sweep: 180, mode: .circular, time: t0)
            for i in 1...10 { _ = printed.move(to: circle(Double(i) * 9), time: at(0.01 * Double(i))) }
            check(abs(printed.value - 81.0 / 180) < 1e-6, "R KNOB: a knob printed on a shorter arc follows the finger on that arc")
            check(KnobTurn.step(0.5, count: 5) == 2 && KnobTurn.step(1, count: 5) == 4 && KnobTurn.step(0.1, count: 1) == 0,
                  "R KNOB: a stepped knob must land on its steps")
            // Direction never flips (2026-11-05): the finger is read on the screen and mapped
            // into the knob's units by its on-screen scale, with no rotation or scroll in between.
            let zoomed = KnobScreenMap(localSize: CGSize(width: 100, height: 100), screenFrame: CGRect(x: 300, y: 200, width: 50, height: 50))
            check(zoomed.scale == 0.5 && zoomed.local(CGPoint(x: 325, y: 225)) == CGPoint(x: 50, y: 50)
                  && KnobScreenMap().scale == 1 && KnobScreenMap(localSize: .zero, screenFrame: CGRect(x: 0, y: 0, width: 40, height: 40)).scale == 1,
                  "R KNOB: a zoomed face keeps its knobs' feel (screen points map into the face's own units)")
            var steady = KnobTurn(value: 0.2, at: zoomed.local(CGPoint(x: 325, y: 225)), center: CGPoint(x: 50, y: 50), travel: 200, mode: .vertical, time: t0)
            var ups: [Double] = []
            for i in 1...40 {
                // Straight up the screen, the same way every step: every step must turn the knob up.
                if let v = steady.move(to: zoomed.local(CGPoint(x: 325, y: 225 - 2 * CGFloat(i))), time: at(0.01 * Double(i))) { ups.append(v) }
            }
            check(ups.count > 30 && zip(ups, ups.dropFirst()).allSatisfy { $1 >= $0 } && steady.value > 0.2,
                  "R KNOB: dragging up must only ever turn the knob up")
            var downs: [Double] = []
            for i in 1...40 {
                if let v = steady.move(to: zoomed.local(CGPoint(x: 325, y: 145 + 2 * CGFloat(i))), time: at(1 + 0.01 * Double(i))) { downs.append(v) }
            }
            check(zip(downs, downs.dropFirst()).allSatisfy { $1 <= $0 } && (downs.last ?? 1) < (ups.last ?? 0),
                  "R KNOB: dragging down must only ever turn the knob down")
            var carried = KnobTurn(value: 0.5, at: .zero, center: .zero, travel: 200, mode: .vertical, time: t0)
            _ = carried.move(to: CGPoint(x: 0, y: -7), time: at(0.01))
            let before = carried.value
            // The view is measured again mid-touch at a new place: the touch is carried over, no jump.
            carried.rebase(origin: CGPoint(x: 500, y: 500), last: CGPoint(x: 500, y: 493), center: CGPoint(x: 500, y: 500))
            check(carried.turning && carried.move(to: CGPoint(x: 500, y: 493), time: at(0.02)) == before,
                  "R KNOB: measuring the knob again mid-turn must not move it")
            // Trackpad / mouse click-drag: the pointer arrives in uneven, coalesced jumps with sideways
            // wobble (pointer acceleration). Up must still only ever turn up, down only down.
            var pad = KnobTurn(value: 0.5, at: .zero, center: .zero, travel: 200, mode: .vertical, time: t0)
            var y: CGFloat = 0, padUps: [Double] = [], clock = 0.0
            let jumps: [CGFloat] = [1, 6, 0.5, 14, 2, 9, 0.2, 22, 3, 1, 11, 0.8]
            let wobble: [CGFloat] = [0.4, -1.2, 0.8, -2.5, 1.0, -0.6]
            for (i, j) in jumps.enumerated() {
                y -= j; clock += i % 3 == 0 ? 0.004 : 0.03
                if let v = pad.move(to: CGPoint(x: wobble[i % wobble.count], y: y), time: at(clock)) { padUps.append(v) }
            }
            var padDowns: [Double] = []
            for (i, j) in jumps.enumerated() {
                y += j; clock += i % 2 == 0 ? 0.003 : 0.05
                if let v = pad.move(to: CGPoint(x: -wobble[i % wobble.count], y: y), time: at(clock)) { padDowns.append(v) }
            }
            check(padUps.count > 8 && zip(padUps, padUps.dropFirst()).allSatisfy { $1 >= $0 } && (padUps.last ?? 0) > 0.5
                  && zip(padDowns, padDowns.dropFirst()).allSatisfy { $1 <= $0 } && (padDowns.last ?? 1) < (padUps.last ?? 0),
                  "R KNOB: a trackpad click-drag (uneven jumps, sideways wobble) must never reverse")
            let faceKnobs = (Array(ApprovedFaces.all.values) + Array(ApprovedFaces.series500.values)).flatMap { $0.knobs }
            check(faceKnobs.allSatisfy { FaceTagPlacement.top[$0.id.rawValue] != nil },
                  "R KNOB: every face knob's value tag has a measured place below its printed name (run tools/face_tags.py)")
            check(KnobTurn.weighted(200) == 450 && KnobTurn.weighted(220) == 450 && KnobTurn.weighted(400) == 600
                  && KnobTurn.weighted(900) == 900 && KnobTurn.weighted(96) == 216 && KnobTurn.slack == 6,
                  "R KNOB: every knob turns with Console E's / Red Clip's weight (450 pt sweep at least, 1.5x more drag, 6 pt break-away)")
            // Vintage hardware faces (KnobWeight): a greased pot, 10 pt break-away, 700 pt sweep,
            // fast flicks damped.
            var greased = KnobTurn(value: 0, at: .zero, center: .zero, travel: KnobWeight.travel, mode: .vertical, feel: .vintage, time: t0)
            let nudged = greased.move(to: CGPoint(x: 0, y: -9), time: at(0.05)) == nil
            _ = greased.move(to: CGPoint(x: 0, y: -11), time: at(0.06))
            for i in 1...35 { _ = greased.move(to: CGPoint(x: 0, y: -11 - 10 * CGFloat(i)), time: at(0.06 + 0.04 * Double(i))) }
            var flung = KnobTurn(value: 0, at: .zero, center: .zero, travel: KnobWeight.travel, mode: .vertical, feel: .vintage, time: t0)
            _ = flung.move(to: CGPoint(x: 0, y: -11), time: at(0.01))
            for i in 1...35 { _ = flung.move(to: CGPoint(x: 0, y: -11 - 10 * CGFloat(i)), time: at(0.01 + 0.003 * Double(i))) }
            check(nudged && abs(greased.value - 0.5) < 1e-6 && flung.value < 0.45,
                  "R KNOB: vintage faces turn like a greased pot (10 pt break-away, 350 pt steady = half, a flick gets less)")
            var tiny = KnobTurn(value: 0.4, at: .zero, center: .zero, mode: .vertical, time: t0)
            check(tiny.move(to: CGPoint(x: 0, y: -5), time: at(0.05)) == nil && tiny.value == 0.4,
                  "R KNOB: a 5 pt nudge stays inside the break-away and never moves the knob")
            // Trackpad (2026-11-06).
            var slant = KnobTurn(value: 0.5, at: .zero, center: .zero, travel: 200, mode: .vertical, time: t0)
            for i in 1...12 { _ = slant.move(to: CGPoint(x: -5 * CGFloat(i), y: -4 * CGFloat(i)), time: at(0.016 * Double(i))) }
            check(slant.value > 0.5,
                  "R KNOB: a slanted up-and-left trackpad stroke is an up turn (only up / down counts)")
            var flick = KnobTurn(value: 0.5, at: .zero, center: .zero, travel: 200, mode: .vertical, time: t0)
            _ = flick.move(to: CGPoint(x: 0, y: -7), time: at(0.010))
            var flickSteps: [Double] = [], fy: CGFloat = -7, ft = 0.010
            for (i, j) in [CGFloat(3), 3, 3, 3, 3, 3, 3, 3].enumerated() {
                fy -= j; ft += i % 2 == 0 ? 0.001 : 0.031      // coalesced pairs: one event nearly on top of the next
                let before = flick.value
                _ = flick.move(to: CGPoint(x: 0, y: fy), time: at(ft))
                flickSteps.append(flick.value - before)
            }
            check(flickSteps.dropFirst(2).allSatisfy { abs($0 - flickSteps[2]) < flickSteps[2] * 0.5 + 1e-9 },
                  "R KNOB: uneven trackpad event timing must not flick the rate between fine and full")
            check(KnobScrollGuard.panEnabled(knobTurning: false) && !KnobScrollGuard.panEnabled(knobTurning: true),
                  "R KNOB: a scroll view holding knobs keeps still while a knob turns")
            check(VirtualKnobStyle.origin(minimum: -1, maximum: 1, defaultNormalized: 0.5) == 0.5
                  && VirtualKnobStyle.origin(minimum: 0, maximum: 1, defaultNormalized: 0) == 0
                  && VirtualKnobStyle.origin(minimum: -60, maximum: 6, defaultNormalized: 0.9) == 0,
                  "R KNOB: pan and trim fill from the centre, other knobs from the minimum")
            check(VirtualKnobStyle.tickCount(steps: nil) == 11 && VirtualKnobStyle.tickCount(steps: 5) == 5 && VirtualKnobStyle.tickCount(steps: 99) == 25,
                  "R KNOB: a stepped knob gets one scale mark per step")
            check(VirtualKnobDial.frame(34) == 42, "R KNOB: the virtual knob keeps the old knob's footprint, so no layout moves")
        }

        // Quick Track sends: Send slots feed auxes; Create New Bus makes one and shows it; Remove Send.
        do {
            let src = s.project.tracks.first?.id
            if let src {
                let busesBefore = s.project.buses.count
                s.sendToNewBus(src, slot: nil)
                let t1 = s.project.track(src)
                let lvl1 = t1.flatMap { $0.sendLevels.indices.contains(busesBefore) ? $0.sendLevels[busesBefore] : nil } ?? 0
                check(s.project.buses.count == busesBefore + 1 && t1?.sendSlots.last == busesBefore && lvl1 > 0
                      && s.quickAuxID == s.project.buses.last?.id,
                      "R SENDS: Create New Bus must add an aux, feed it from this send and show it")
                // The Fader window: a tapped send puts only the source's selected send level beside the track.
                let wasSelected = s.selectedChannelID, wasOpen = s.pluginAreaOpen, wasFader = s.faderDockOpen
                let newAux = s.project.buses.last?.id
                s.select(src); s.quickAuxID = newAux; s.pluginAreaOpen = true; s.faderDockOpen = true
                let paired = newAux != nil && s.faderDockAuxID == newAux
                if let newAux {
                    let sourceVolume = s.project.track(src)?.faderDecibels
                    let returnVolume = s.project.track(newAux)?.faderDecibels
                    let oldGain = s.project.track(src)?.sendLevels[busesBefore] ?? 0
                    s.beginGesture()
                    s.setFaderDockSend(source: src, aux: newAux, decibels: Gain.decibels(fromLinear: 0.5))
                    s.endGesture(label: "Send")
                    check(abs((s.project.track(src)?.sendLevels[busesBefore] ?? 0) - 0.5) < 1e-9
                          && s.project.track(src)?.faderDecibels == sourceVolume
                          && s.project.track(newAux)?.faderDecibels == returnVolume,
                          "R FADER SEND: selected send fader moves the source send, not either channel volume")
                    s.undo()
                    check(abs((s.project.track(src)?.sendLevels[busesBefore] ?? 0) - oldGain) < 1e-9,
                          "R FADER SEND: one undo restores the source send")
                    s.quickAuxID = nil
                    s.setFaderDockSend(source: src, aux: newAux, decibels: 0)
                    check(abs((s.project.track(src)?.sendLevels[busesBefore] ?? 0) - oldGain) < 1e-9,
                          "R FADER SEND: a stale selection cannot move a send")
                    s.quickAuxID = newAux
                    s.faderDockOpen = false
                    s.setFaderDockSend(source: src, aux: newAux, decibels: 0)
                    check(abs((s.project.track(src)?.sendLevels[busesBefore] ?? 0) - oldGain) < 1e-9,
                          "R FADER SEND: closing the Fader window ends its edit authority")
                    s.faderDockOpen = true
                }
                let wide = s.leftWidths(total: 1366).fader == FaderDockStrips.width(withAux: true)
                s.quickAuxID = nil
                let backOne = s.faderDockAuxID == nil && s.leftWidths(total: 1366).fader == FaderDockStrips.stripWidth
                s.quickAuxID = newAux; s.pluginAreaOpen = false
                let hidden = s.faderDockAuxID == nil && s.leftWidths(total: 1366).fader == FaderDockStrips.stripWidth
                check(paired && wide && backOne && hidden,
                      "R FADER SEND: only the tapped send joins the track in the Fader window (‹ back or closing Quick Track leaves one strip)")
                check(SendLevel.text(0) == "-∞ dB" && SendLevel.text(1) == "0.0 dB" && SendLevel.text(0.5) == "-6.0 dB"
                      && SendsView.sendSpec.formatted(0.5) == "-6.0 dB",
                      "R SEND DB: send knobs read in dB (-∞ at zero, 0 dB at unity)")
                s.pluginAreaOpen = wasOpen; s.faderDockOpen = wasFader; s.select(wasSelected)
                s.removeSend(src, slot: (t1?.sendSlots.count ?? 1) - 1)
                let t2 = s.project.track(src)
                let lvl = t2.flatMap { $0.sendLevels.indices.contains(busesBefore) ? $0.sendLevels[busesBefore] : nil } ?? 1
                check(t2?.sendSlots.contains(busesBefore) == false && lvl == 0 && s.quickAuxID == nil,
                      "R SENDS: Remove Send must drop the slot and its level")
                if let b = s.project.buses.last?.id { s.removeSendBus(b) }
            }
        }
        // Quick Track menus: MIDI FX use the names; recents are newest first.
        check(QuickPluginMenu.standardName(.velocityProcessor) == "Velocity Processor" && QuickPluginMenu.standardName(.arpeggiator) == "Arpeggiator",
              "R QUICK TRACK: MIDI FX must be listed by their full names")
        check(MidiEffectCatalog.all.count >= 7, "R MIDI FX: the stock Arpeggiator, Chord Trigger, Modulator, Note Repeater, Randomizer, Transposer and Velocity Processor must be there")
        check(MidiEffectCatalog.all.allSatisfy { ApprovedFaces.layout(for: $0.typeID) == nil }
              && MidiEffectCatalog.descriptor(for: "danger.arp")?.typeID == ArpModule.descriptor.typeID,
              "R MIDI FX: every MIDI FX is a stock plug-in with its own face (no 500-series faceplate); the old 500-series ARP opens as the ARPEGGIATOR")

        // Follow Playhead: turn the page only when the playhead runs off the view.
        check(Session.followScroll(scroll: 0, visible: 16, playhead: 8) == nil
              && abs((Session.followScroll(scroll: 0, visible: 16, playhead: 15) ?? -1) - 14.2) < 1e-9
              && abs((Session.followScroll(scroll: 20, visible: 16, playhead: 4) ?? -1) - 3.2) < 1e-9,
              "R FOLLOW: the view must page with the playhead (and back after Return)")
        // Piano roll vertical scroll: the whole MIDI range, 0 to 127, nothing past it.
        check(RollGeometry.clampedScrollRows(200, visibleRows: 30) == 127 && RollGeometry.clampedScrollRows(-5, visibleRows: 30) == 29
              && RollGeometry.clampedScrollRows(60, visibleRows: 30) == 60,
              "R ROLL SCROLL: the roll must scroll from the lowest MIDI note to the highest")
        // Piano roll two-finger touch: a scroll never zooms and a zoom never scrolls; an up / down
        // scroll stays on the pitches (no drift in time), and a diagonal one moves both ways.
        check(TwoFingerIntent.decide(travel: CGPoint(x: 1, y: 4), spreadChange: 2) == .undecided
              && TwoFingerIntent.decide(travel: CGPoint(x: 2, y: 30), spreadChange: 6) == .scroll(.vertical)
              && TwoFingerIntent.decide(travel: CGPoint(x: -30, y: 4), spreadChange: 3) == .scroll(.horizontal)
              && TwoFingerIntent.decide(travel: CGPoint(x: 20, y: 18), spreadChange: 0) == .scroll(.horizontal)
              && TwoFingerIntent.decide(travel: CGPoint(x: 14, y: 16), spreadChange: 0) == .scroll(.vertical)
              && TwoFingerIntent.axis(for: CGPoint(x: 9, y: 9)) == .vertical
              && TwoFingerIntent.decide(travel: CGPoint(x: 3, y: 6), spreadChange: -40) == .zoom
              && TwoFingerIntent.decide(travel: CGPoint(x: 0, y: 40), spreadChange: 25) == .scroll(.vertical)
              && TwoFingerIntent.filtered(CGPoint(x: 3, y: -12), .vertical) == CGPoint(x: 0, y: -12)
              && TwoFingerIntent.filtered(CGPoint(x: 3, y: -12), .horizontal) == CGPoint(x: 3, y: 0),
              "R ROLL TWO-FINGER: two fingers must scroll up / down through the pitches without zooming, and pinch must zoom without scrolling")
        // Piano roll two-finger recognizers live on the window and only take touches on the
        // roll where it is actually on screen (not where its dock clips it away).
        do {
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
            let dock = UIView(frame: CGRect(x: 0, y: 400, width: 1000, height: 300)); dock.clipsToBounds = true
            let roll = UIView(frame: CGRect(x: 0, y: 0, width: 1000, height: 500))
            window.addSubview(dock); dock.addSubview(roll)
            // The app's own shields and fences are in its window's coordinates (the Settings
            // window this run is started from registers one): this stand-alone window has none.
            let keptShields = GestureShields.frames, keptFences = LaneFences.frames
            GestureShields.frames = [:]; LaneFences.frames = [:]
            defer { GestureShields.frames = keptShields; LaneFences.frames = keptFences }
            check(RollGestures.covers(roll, CGPoint(x: 200, y: 100)) && !RollGestures.covers(roll, CGPoint(x: 200, y: 350))
                  && !RollGestures.covers(roll, CGPoint(x: 1200, y: 100)),
                  "R ROLL TWO-FINGER: the roll's window-level recognizers must take touches on the visible roll only")
            // A window over the lanes (the floating FX rack, Settings, an open menu) keeps its
            // scrolls: the lanes behind it take nothing there, and everything again once it goes.
            // Presses, holds and right-clicks in a window stay with it; Shift-V (Tests/WindowIsolationSelfTest.swift).
            WindowIsolationSelfTest.run(check)
            // Menus open on a two-finger tap or right-click only; header controls never lift the track.
            ContextMenuTouchSelfTest.run(check)
            // Header keys stay inside their row; a pinch on the headers never presses a key.
            HeaderHitSelfTest.run(check)
            let liveShields = GestureShields.frames          // a rack restored at launch must not count here
            GestureShields.frames = [:]
            let rack = UUID()
            GestureShields.set(rack, CGRect(x: 100, y: 420, width: 300, height: 200))
            let shielded = !RollGestures.covers(roll, CGPoint(x: 200, y: 100)) && RollGestures.covers(roll, CGPoint(x: 600, y: 100))
            GestureShields.set(rack, nil)
            let clearAgain = RollGestures.covers(roll, CGPoint(x: 200, y: 100))
            GestureShields.frames = liveShields
            check(shielded && clearAgain
                  && GestureShieldRule.blocks(CGPoint(x: 150, y: 450), shields: [CGRect(x: 100, y: 420, width: 300, height: 200)])
                  && !GestureShieldRule.blocks(CGPoint(x: 450, y: 450), shields: [CGRect(x: 100, y: 420, width: 300, height: 200)])
                  && !GestureShieldRule.blocks(CGPoint(x: 150, y: 450), shields: []),
                  "R WINDOW SCROLL: a two-finger / trackpad scroll in a floating window must never scroll the arrangement or piano roll behind it")
        }
        // Piano roll two-finger touch as the recognizers report it: one scroll per finger move even
        // when several recognizers see the same fingers, locked to one axis, a pinch zooms, the pan
        // alone is enough, and lifting every finger ends it.
        do {
            func pts(_ y: CGFloat, _ x: CGFloat = 0, spread: CGFloat = 100) -> [CGPoint] { [CGPoint(x: 100 + x, y: 100 + y), CGPoint(x: 100 + spread + x, y: 100 + y)] }
            func pans(_ e: [TwoFingerSession.Event]) -> [CGPoint] { e.compactMap { if case .pan(let d) = $0 { return d }; return nil } }
            var s = TwoFingerSession(); var moved: [CGPoint] = []
            var first = s.report(.tracker, count: 2, points: pts(0))
            for y in stride(from: CGFloat(6), through: 30, by: 6) {
                moved += pans(s.report(.tracker, count: 2, points: pts(y, y * 0.6)))
                moved += pans(s.report(.pan, count: 2, points: pts(y, y * 0.6), travelSoFar: CGPoint(x: y * 0.6, y: y)))
            }
            let lift = s.report(.pan, count: 0, points: []) + s.report(.tracker, count: 1, points: []) + s.report(.tracker, count: 0, points: [])
            check(first == [.fingers(true)] && moved.allSatisfy { $0.x == 0 } && moved.reduce(0) { $0 + $1.y } == 30
                  && lift == [.fingers(false)] && !s.twoDown,
                  "R ROLL TWO-FINGER: three recognizers on the same fingers must scroll once, up / down only, and end on lift")
            var p = TwoFingerSession(); moved = []
            first = p.report(.pan, count: 2, points: pts(0, 20), travelSoFar: CGPoint(x: 20, y: 0))
            moved += pans(p.report(.pan, count: 2, points: pts(3, 40)))
            check(first.first == .fingers(true) && pans(first) == [CGPoint(x: 20, y: 0)] && moved == [CGPoint(x: 20, y: 0)],
                  "R ROLL TWO-FINGER: the two-finger pan alone must scroll sideways from where the fingers came down")
            var z = TwoFingerSession()
            _ = z.report(.tracker, count: 2, points: pts(0))
            let zoomed = z.report(.tracker, count: 2, points: [CGPoint(x: 80, y: 100), CGPoint(x: 220, y: 100)])
            check(zoomed.contains { if case .zoom(_, true, _) = $0 { return true }; return false } && pans(zoomed).isEmpty
                  && z.report(.tracker, count: 0, points: []) == [.zoomEnded, .fingers(false)],
                  "R ROLL TWO-FINGER: spreading two fingers side by side must zoom time and never scroll")
            // A time pinch with the fingers not level and one finger still: the beat under each
            // finger stays under that finger (the scale is the sideways span, not the slant).
            var slant = TwoFingerSession()
            var lock = ZoomLock()
            var m = BeatMap(startBeat: 3, pointsPerBeat: 40)
            let still = CGPoint(x: 200, y: 300), beatStill = m.beat(at: still.x)
            var moving = CGPoint(x: 400, y: 180)
            let beatMoving = m.beat(at: moving.x)
            _ = slant.report(.tracker, count: 2, points: [still, moving])
            for _ in 0..<12 {
                moving.x += 12; moving.y -= 9
                for e in slant.report(.tracker, count: 2, points: [still, moving]) {
                    if case .zoom(let scale, true, let at) = e { m = lock.step(m, scale: scale, at: Double(at.x), width: 1200) }
                }
            }
            check(abs(Double(m.x(beatStill) - still.x)) < 0.01 && abs(Double(m.x(beatMoving) - moving.x)) < 0.01,
                  "R TRACKS PINCH: a pinch with the fingers at a slant must keep the clip under each finger (off by \(m.x(beatStill) - still.x), \(m.x(beatMoving) - moving.x))")
        }
        // A trackpad / mouse two-finger scroll reaches SwiftUI drags with nothing pressed: such a
        // drag must never edit (clips, notes, audio regions, drag-select, automation).
        check(!PressDown.dragIsEdit(pressed: false) && PressDown.dragIsEdit(pressed: true),
              "R PRESS DOWN: a drag with nothing pressed (a trackpad scroll) must never move or trim anything")
        // Knobs, sliders and faders: a scroll passing over them never grabs one; a grab under way
        // carries on; once every touch is up no knob may still hold the mixer's scroll off.
        var released = true
        if !KnobTurnActivity.isTurning {
            KnobTurnActivity.begin(); KnobTurnActivity.begin()
            KnobTurnActivity.releaseAll()
            released = !KnobTurnActivity.isTurning
        }
        check(!PressDown.grabMayStart(started: false, pressed: false) && PressDown.grabMayStart(started: false, pressed: true)
              && PressDown.grabMayStart(started: true, pressed: false) && released,
              "R PRESS GRAB: a two-finger trackpad scroll must never turn a knob, move a fader or switch the mixer's scroll off")
        // Every other drag (step keys, keyboards, pads, sliders on faces, window edges, rulers'
        // playhead, lanes): a scroll passing over is never taken, from its first step to its end;
        // a real press seen a step late still counts; a tap seen only as it lifted still counts.
        do {
            let a = CGPoint(x: 10, y: 10), b = CGPoint(x: 40, y: 12)
            let gate = PressGate()
            let scroll = !gate.admit(a, pressed: false) && !gate.admit(a, pressed: false) && !gate.end(a, pressedLately: false)
            let late = !gate.admit(b, pressed: false) && gate.admit(b, pressed: true) && gate.admit(b, pressed: false) && gate.end(b, pressedLately: false)
            let tap = gate.end(a, pressedLately: true)
            let fresh = gate.admit(a, pressed: true) && !gate.admit(b, pressed: false)
            check(scroll && late && tap && fresh,
                  "R PRESS GATE: a two-finger trackpad scroll must never paint a step, play a key or move a slider, fader or window edge")
        }
        // Region grabbers read the lane's space: a clip moved by a zoom / scroll is still trimmed
        // from its edges, not dragged (the grab point is the lane x less the clip's x).
        do {
            let zoomed = BeatMap(startBeat: 1.5, pointsPerBeat: 300)
            let clipX = Double(zoomed.x(4)), clipW = Double(zoomed.width(4))      // a 1-bar clip at beat 4
            let rightEdgeLaneX = clipX + clipW - 4, leftEdgeLaneX = clipX + 3, middleLaneX = clipX + clipW / 2
            check(RegionEdge.hit(x: rightEdgeLaneX - clipX, width: clipW) == .end
                  && RegionEdge.hit(x: leftEdgeLaneX - clipX, width: clipW) == .start
                  && RegionEdge.hit(x: middleLaneX - clipX, width: clipW) == .middle
                  && abs(zoomed.beat(at: CGFloat(rightEdgeLaneX)) - (8 - 4.0 / 300)) < 1e-9,
                  "R TRACKS TRIM: zoomed in, a grab on a clip's edge must trim it and land on the beat under the finger")
            // Two clips side by side (the right one listed first, as captures can be): the lane
            // draws the later clip on top, so its left grabber is the one under the pointer.
            let right = Region(kind: .midi, name: "B", startBeats: 4, lengthBeats: 4)
            let left = Region(kind: .midi, name: "A", startBeats: 0, lengthBeats: 4.1)
            check(RegionEdge.layered([right, left]).map(\.name) == ["A", "B"],
                  "R TRACKS TRIM: a lane must draw the later clip over the earlier one (its grabbers on top)")
        }
        // A trim moves only the grabbed clip's own edge, even with the clip next to it selected.
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-TRIM-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
            s.addTrack(kind: .midi)
            let tid = s.project.tracks.last { $0.kind == .midi }?.id ?? UUID()
            let a = Region(kind: .midi, name: "A", startBeats: 0, lengthBeats: 4), b = Region(kind: .midi, name: "B", startBeats: 4, lengthBeats: 4)
            s.project.update(tid) { $0.regions = [a, b] }
            s.selectedRegionIDs = [a.id, b.id]
            s.arrangeSnap = .none
            s.trimRegion(b.id, trackID: tid, leftEdgeTo: 5, commit: true)
            s.trimRegion(b.id, trackID: tid, rightEdgeTo: 7, commit: true)
            let t = s.project.track(tid)
            let ra = t?.region(a.id), rb = t?.region(b.id)
            check(ra?.startBeats == 0 && ra?.lengthBeats == 4 && abs((rb?.startBeats ?? 0) - 5) < 0.01 && abs((rb?.endBeats ?? 0) - 7) < 0.01,
                  "R TRACKS TRIM: the right clip's grabbers must trim only the right clip (A \(String(describing: ra?.startBeats))…, B \(String(describing: rb?.startBeats)) to \(String(describing: rb?.endBeats)))")
        }
        // Mixer: a two-way scroll keeps to one axis (no diagonal scrolling).
        check(ScrollAxisLock.axis(for: CGPoint(x: 1, y: 1)) == nil
              && ScrollAxisLock.axis(for: CGPoint(x: 30, y: 25)) == .horizontal
              && ScrollAxisLock.axis(for: CGPoint(x: -12, y: 40)) == .vertical
              && ScrollAxisLock.axis(for: CGPoint(x: 10, y: -10)) == .vertical
              && ScrollAxisLock.locked(CGPoint(x: 80, y: 33), start: CGPoint(x: 20, y: 10), axis: .horizontal) == CGPoint(x: 80, y: 10)
              && ScrollAxisLock.locked(CGPoint(x: 80, y: 33), start: CGPoint(x: 20, y: 10), axis: .vertical) == CGPoint(x: 20, y: 33)
              && ScrollAxisLock.locked(CGPoint(x: 80, y: 33), start: CGPoint(x: 20, y: 10), axis: nil) == CGPoint(x: 20, y: 10),
              "R MIXER SCROLL: the mixer must scroll up / down or left / right, never diagonally")
        check(ScrollAxisLock.axis(for: CGPoint(x: 0.5, y: 0.2), velocity: CGPoint(x: 300, y: 40)) == .horizontal
              && ScrollAxisLock.axis(for: CGPoint(x: 0.1, y: 0.6), velocity: CGPoint(x: -30, y: 250)) == .vertical
              && ScrollAxisLock.axis(for: .zero, velocity: CGPoint(x: 5, y: 5)) == nil
              && ScrollAxisLock.axis(for: CGPoint(x: 30, y: 2), velocity: CGPoint(x: 0, y: 900)) == .horizontal,
              "R MIXER SCROLL: a trackpad scroll's first small step decides its axis from its speed (the content never waits); travel past 3 pt decides by travel")
        // Piano roll: notes dragged to a new pitch play again there, a chord as a chord.
        do {
            var log: [String] = []
            let a = NoteAudition()
            a.play([(pitch: 60, velocity: 90), (pitch: 64, velocity: 80), (pitch: 67, velocity: 200)],
                   on: { log.append("on \($0) \($1)") }, off: { log.append("off \($0)") })
            a.play([(pitch: 61, velocity: 90), (pitch: 65, velocity: 80), (pitch: 65, velocity: 70), (pitch: 128, velocity: 9)],
                   on: { log.append("on \($0) \($1)") }, off: { log.append("off \($0)") })
            a.stop { log.append("off \($0)") }
            check(log == ["on 60 90", "on 64 80", "on 67 127", "off 60", "off 64", "off 67", "on 61 90", "on 65 80", "off 61", "off 65"] && a.held.isEmpty,
                  "R ROLL RETRIGGER: a moved chord must stop at its old pitch and play again at the new one, then stop on release")
            let big = NoteAudition()
            big.play((0..<40).map { (pitch: 40 + $0, velocity: 100) }, on: { _, _ in }, off: { _ in })
            check(big.held.count == NoteAudition.limit, "R ROLL RETRIGGER: a huge selection must sound at most \(NoteAudition.limit) notes")
        }
        // Drag-select: each note plays when the box reaches it, never again while inside, again after leaving.
        do {
            var log: [String] = []
            let a = SelectAudition(), c = UUID(), e = UUID()
            a.begin()
            a.step([(id: c, pitch: 60, velocity: 90)], on: { p, _ in log.append("on \(p)") }, off: { log.append("off \($0)") })
            a.step([(id: c, pitch: 60, velocity: 90), (id: e, pitch: 64, velocity: 90)], on: { p, _ in log.append("on \(p)") }, off: { log.append("off \($0)") })
            a.step([(id: c, pitch: 60, velocity: 90), (id: e, pitch: 64, velocity: 90)], on: { p, _ in log.append("on \(p)") }, off: { log.append("off \($0)") })
            a.step([(id: e, pitch: 64, velocity: 90)], on: { p, _ in log.append("on \(p)") }, off: { log.append("off \($0)") })
            a.step([(id: c, pitch: 60, velocity: 90), (id: e, pitch: 64, velocity: 90)], on: { p, _ in log.append("on \(p)") }, off: { log.append("off \($0)") })
            a.stop { log.append("off \($0)") }
            check(log == ["on 60", "on 64", "off 60", "on 60", "off 60", "off 64"] && a.ringing.isEmpty,
                  "R ROLL SELECT: a drag-select box must play each note as it reaches it, once while inside, again after it comes back (\(log))")
        }
        // A one-finger edit taken back by a two-finger scroll leaves the project and undo as they were.
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-ROLL-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
            s.addTrack(kind: .midi)
            if let t = s.project.tracks.last {
                s.addMidiRegion(trackID: t.id, atBeat: 0)
                if let r = s.project.track(t.id)?.regions.last {
                    let before = s.project
                    s.beginGesture()
                    s.updateNotes(regionID: r.id, trackID: t.id, commit: false) { $0.append(MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1)) }
                    s.cancelGesture()
                    s.endGesture(label: "Edit notes")
                    check(s.project == before && s.project.track(t.id)?.regions.last?.notes.isEmpty == true,
                          "R ROLL TWO-FINGER: a note the first finger started must be taken back when two fingers scroll")
                }
            }
        }

        // Join (MIDI): one region with every note as it played, loops unrolled.
        do {
            var a = Region(kind: .midi, name: "A", startBeats: 0, lengthBeats: 4)
            a.notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1)]
            a.looped = true; a.loopLengthBeats = 2           // plays at 0 and 2
            var b = Region(kind: .midi, name: "B", startBeats: 8, lengthBeats: 4)
            b.notes = [MidiNote(pitch: 64, startBeats: 1, lengthBeats: 1)]
            let j = Session.joinedMidiRegion([b, a])
            check(j.startBeats == 0 && j.lengthBeats == 12 && j.notes.map(\.startBeats) == [0, 2, 9] && j.notes.map(\.pitch) == [60, 60, 64] && !j.looped,
                  "R JOIN: joined MIDI must hold every note exactly where it played")
        }
        // Two overlapping MIDI takes stay independent until the user explicitly selects
        // several clips; Join still merges the deliberately specified regions.
        do {
            var c1 = Region(kind: .midi, name: "CAP 1", startBeats: 0, lengthBeats: 8)
            c1.notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 2, velocity: 80), MidiNote(pitch: 64, startBeats: 4, lengthBeats: 1)]
            var c2 = Region(kind: .midi, name: "CAP 2", startBeats: 4, lengthBeats: 8)
            c2.notes = [MidiNote(pitch: 64, startBeats: 0.5, lengthBeats: 1, velocity: 120), MidiNote(pitch: 67, startBeats: 2, lengthBeats: 1)]
            let far = Region(kind: .midi, name: "FAR", startBeats: 20, lengthBeats: 4)
            check(Session.overlapStack(c1.id, in: [c1, c2, far]) == [c1.id, c2.id], "R CAPTURE STACK: the overlapping take list is discoverable without selecting it")
            check(Session.overlapStack(far.id, in: [c1, c2, far]) == [far.id], "R CAPTURE STACK: a clip on its own selects alone")
            // Direct clicks/drags choose only the touched clip. Group selection is
            // opt-in and a marquee selection can still drag both as one undo step.
            let storeRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("DAWBREAKER-TAKE-SELECT-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: storeRoot) }
            let single = Session(engine: AudioEngine(), store: ProjectStore(root: storeRoot))
            var takeTrack = Track(name: "MIDI TAKE TEST", kind: .midi)
            takeTrack.regions = [c1, c2, far]
            let testTrackID = takeTrack.id
            single.edit("Test takes") { $0.tracks.append(takeTrack) }
            single.selectRegionForDirectHit(c1.id)
            check(single.selectedRegionID == c1.id && single.selectedRegionIDs.isEmpty
                  && single.groupSelection(containing: c1.id) == nil,
                  "R CAPTURE STACK: click on lower take selects that take only")
            single.selectRegionForDirectHit(c2.id)
            check(single.selectedRegionID == c2.id && single.selectedRegionIDs.isEmpty
                  && single.groupSelection(containing: c2.id) == nil,
                  "R CAPTURE STACK: click on upper take selects that take only")
            single.moveRegion(c2.id, trackID: testTrackID, toBeat: 6, commit: true)
            check(single.project.track(testTrackID)?.region(c1.id)?.startBeats == 0
                  && single.project.track(testTrackID)?.region(c2.id)?.startBeats == 6,
                  "R CAPTURE STACK: moving one take never shifts its overlapping neighbor")
            single.selectedRegionIDs = [c1.id, c2.id]
            single.selectedRegionID = c1.id
            single.selectRegionForDirectHit(c2.id)
            check(single.groupSelection(containing: c2.id) == [c1.id, c2.id],
                  "R CAPTURE STACK: an explicit two-clip selection stays grouped for dragging")
            let originals = single.regionOrigins([c1.id, c2.id])
            single.moveRegionGroup(originals, anchor: c2.id, toBeat: 8, rows: 0, commit: true)
            check(single.project.track(testTrackID)?.region(c1.id)?.startBeats == 2
                  && single.project.track(testTrackID)?.region(c2.id)?.startBeats == 8,
                  "R CAPTURE STACK: the two selected takes move together by the same beat delta")
            single.selectRegionForDirectHit(far.id)
            check(single.selectedRegionID == far.id && single.selectedRegionIDs.isEmpty,
                  "R CAPTURE STACK: clicking outside an explicit selection ends its group")

            let j = Session.joinedMidiRegion([c2, c1])
            check(j.startBeats == 0 && j.lengthBeats == 12, "R CAPTURE STACK: the joined clip runs from the first start to the last end")
            check(j.notes.count == 3 && j.notes.map(\.pitch) == [60, 64, 67], "R CAPTURE STACK: overlapping notes of one pitch become one note")
            check(j.notes[test: 1]?.startBeats == 4 && j.notes[test: 1]?.lengthBeats == 1.5 && j.notes[test: 1]?.velocity == 120,
                  "R CAPTURE STACK: the merged note spans both, at the louder velocity")
            let touching = Session.mergedOverlaps([MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1), MidiNote(pitch: 60, startBeats: 1, lengthBeats: 1)])
            check(touching.count == 2, "R CAPTURE STACK: notes that only touch stay two notes")
            let same = Session.mergedOverlaps([MidiNote(pitch: 62, startBeats: 2, lengthBeats: 1), MidiNote(pitch: 62, startBeats: 2, lengthBeats: 1)])
            check(same.count == 1, "R CAPTURE STACK: the same note captured twice is kept once")
        }
        // Insert Silence / Delete Section: later regions and automation move; crossing regions are cut.
        do {
            var t = Track(name: "SEC", kind: .midi)
            t.regions = [Region(kind: .midi, name: "x", startBeats: 0, lengthBeats: 8), Region(kind: .midi, name: "y", startBeats: 12, lengthBeats: 4)]
            t.automation = [AutomationLane(target: .volume, points: [AutomationPoint(beat: 2, value: 0), AutomationPoint(beat: 13, value: 1)])]
            var ins = t
            Session.insertSilence(&ins, at: 4, length: 4)
            let starts = ins.sortedRegions.map(\.startBeats)
            check(starts == [0, 8, 16] && ins.automation[test: 0]?.points.map(\.beat) == [2, 17],
                  "R SECTION: Insert Silence must cut at the start and push everything after it later")
            var del = t
            Session.deleteSection(&del, from: 4, to: 12)
            check(del.sortedRegions.map(\.startBeats) == [0, 4] && del.sortedRegions.first?.lengthBeats == 4 && del.automation[test: 0]?.points.map(\.beat) == [2, 5],
                  "R SECTION: Delete Section must remove what is inside and pull everything after it back")
        }
        // Region color: its own color, saved and loaded; nil = the track's.
        do {
            var r = Region(kind: .midi, name: "c", startBeats: 0, lengthBeats: 4)
            r.color = .violet
            let back = try? JSONDecoder().decode(Region.self, from: JSONEncoder().encode(r))
            check(back?.color == .violet, "R REGION COLOR: a region's color must save and load")
        }
        // Track icon and freeze fields save and load; header buttons toggle.
        do {
            var t = Track(name: "ICON", kind: .midi)
            t.icon = "guitars"; t.frozenClipID = UUID()
            let back = try? JSONDecoder().decode(Track.self, from: JSONEncoder().encode(t))
            check(back?.icon == "guitars" && back?.frozenClipID == t.frozenClipID, "R TRACK MENU: a track's icon and freeze must save and load")
            let had = s.headerButtons
            s.toggleHeaderButton(.freeze)
            check(s.headerButtons.contains(.freeze) != had.contains(.freeze), "R TRACK MENU: Configure Track Header must toggle a header button")
            s.headerButtons = had
            check(s.freezeFrames(for: Track(name: "E", kind: .midi)) == 0, "R FREEZE: an empty track must have nothing to freeze")
        }
        // Freeze (Model/TrackFreeze.swift): mode saves, the lock refuses edits a render holds and
        // lets the mix controls through, Source Only keeps Audio FX editable, Unfreeze gives it back.
        do {
            var t = Track(name: "FZ", kind: .midi)
            t.freezeMode = .sourceOnly
            let back = try? JSONDecoder().decode(Track.self, from: JSONEncoder().encode(t))
            check(back?.freezeMode == .sourceOnly, "R FREEZE: Freeze Mode must save and load")
            check(Session.defaultHeaderButtons.contains(.freeze), "R FREEZE: every track header must show ❄ by default")
            s.addTrack(kind: .midi)
            if let tid = s.project.tracks.last?.id {
                s.addMidiRegion(trackID: tid, atBeat: 0)
                _ = s.loadEffect(typeID: "danger.tune", channelID: tid, into: 0)
                let clipID = UUID()
                s.edit("test freeze") { $0.update(tid) { $0.frozenClipID = clipID } }
                let regions = s.project.track(tid)?.regions
                s.addMidiRegion(trackID: tid, atBeat: 8)
                check(s.project.track(tid)?.regions == regions, "R FREEZE: a frozen track's regions must not change")
                s.setFader(tid, decibels: -6)
                check(s.project.track(tid)?.faderDecibels == -6, "R FREEZE: a frozen track's fader must stay free")
                s.setTrim(tid, decibels: 4)
                check(s.project.track(tid)?.inputTrimDecibels == 0, "R FREEZE: Pre Fader locks the trim")
                s.setFreezeMode(tid, .sourceOnly)
                check(s.project.track(tid)?.freezeMode == .preFader, "R FREEZE: Freeze Mode is locked while frozen")
                if let fx = s.project.track(tid)?.rack.loaded.first {
                    s.setDryWet(instance: fx.instanceID, 0.5)
                    check(s.project.track(tid)?.rack.loaded.first?.dryWet == 1, "R FREEZE: Pre Fader locks the Audio FX")
                    s.edit("test mode") { $0.update(tid) { $0.frozenClipID = nil; $0.freezeMode = .sourceOnly } }
                    s.edit("test refreeze") { $0.update(tid) { $0.frozenClipID = clipID } }
                    s.setDryWet(instance: fx.instanceID, 0.5)
                    check(s.project.track(tid)?.rack.loaded.first?.dryWet == 0.5, "R FREEZE: Source Only keeps the Audio FX editable")
                }
                // Commit Through This Effect: TUNE (first) is in the render, a second plug-in after it stays live.
                _ = s.loadEffect(typeID: "danger.tune", channelID: tid, into: 1)
                if let t = s.project.track(tid), let first = t.rack.loaded.first, let second = t.rack.loaded.dropFirst().first {
                    s.edit("test unfreeze") { $0.update(tid) { $0.frozenClipID = nil } }
                    s.setFreezeThrough(tid, instance: first.instanceID)
                    check(s.project.track(tid)?.freezeModeTitle == "Through \(first.displayName)", "R FREEZE: Commit Through names its plug-in")
                    s.edit("test commit") { $0.update(tid) { $0.frozenClipID = clipID } }
                    s.setDryWet(instance: second.instanceID, 0.25)
                    check(s.project.track(tid)?.rack.slot(withInstance: second.instanceID)?.slot.dryWet == 0.25, "R FREEZE: Commit Through keeps the later Audio FX live")
                    s.setDryWet(instance: first.instanceID, 0.25)
                    check(s.project.track(tid)?.rack.slot(withInstance: first.instanceID)?.slot.dryWet != 0.25, "R FREEZE: Commit Through locks the committed Audio FX")
                    s.setTrim(tid, decibels: 4)
                    check(s.project.track(tid)?.inputTrimDecibels == 0, "R FREEZE: Commit Through locks the trim (it is in the render)")
                    check(s.frozenUnloadedTracks(s.project).contains(tid) == false, "R FREEZE: Commit Through keeps the later plug-ins loaded")
                }
                s.duplicateTracks([tid], withContent: true)
                check(s.project.tracks.last?.frozenClipID == nil, "R FREEZE: a duplicate plays live (no freeze)")
                s.unfreeze([tid])
                check(s.project.track(tid)?.frozenClipID == nil, "R FREEZE: Unfreeze must give the track back")
                s.addMidiRegion(trackID: tid, atBeat: 8)
                check((s.project.track(tid)?.regions.count ?? 0) > (regions?.count ?? 0), "R FREEZE: an unfrozen track is editable again")
            }
        }
        // R BOUNCE SOURCE OFF: after a successful Bounce in Place to New Track,
        // the entire original track is powered off (not merely its selected regions),
        // and the bounce stays ON. Preserve the source's plug-in settings for re-enable.
        do {
            let a = Region(kind: .midi, name: "A", startBeats: 0, lengthBeats: 4)
            let b = Region(kind: .midi, name: "B", startBeats: 8, lengthBeats: 4)
            var source = Track(name: "Source", kind: .midi)
            source.regions = [a, b]
            source.recordArmed = true
            source.solo = true
            let original = source
            let render = Region(kind: .audio, name: "A_bip", startBeats: 0, lengthBeats: 4)
            let audio = Session.bouncedTrack(from: source, name: "A_bip", regions: [render], settings: .defaults)
            check(!audio.trackOff && !audio.recordArmed && audio.solo
                  && audio.regions.map(\.id) == [render.id],
                  "R BOUNCE SOURCE OFF: bounced audio stays on and carries a soloed source's solo state")
            Session.powerDownBouncedSource(&source, bounced: [a.id], action: .mute)
            check(source.trackOff && !source.recordArmed && !source.solo,
                  "R BOUNCE SOURCE OFF: the whole original track stops, releases record arm and solo")
            check(source.regions.count == 2 && source.regions[0].muted && !source.regions[1].muted
                  && source.rack == original.rack && source.midiRack == original.midiRack
                  && source.console == original.console && source.automation == original.automation,
                  "R BOUNCE SOURCE OFF: source audio regions and plug-in state remain recoverable")
            var left = original
            Session.powerDownBouncedSource(&left, bounced: [a.id], action: .leave)
            check(left.trackOff && left.regions.count == 2 && !left.regions[0].muted,
                  "R BOUNCE SOURCE OFF: Leave keeps clips intact but still powers down the whole source")
            var deleted = original
            Session.powerDownBouncedSource(&deleted, bounced: [a.id], action: .delete)
            check(deleted.trackOff && deleted.regions.map(\.id) == [b.id],
                  "R BOUNCE SOURCE OFF: Delete still powers down the source while removing only bounced clips")
            var stack = original
            stack.stackKind = .summing
            let fromMain = Session.bouncedTrack(from: stack, name: "Stack render", regions: [render], settings: .defaults)
            check(fromMain.stackParentID == stack.stackParentID && fromMain.stackParentID != stack.id,
                  "R BOUNCE SOURCE OFF: the bounced audio must not be a child of a powered-down stack source")
            check(TrackPowerDim.of(source.trackOff) == TrackPowerDim.opacity,
                  "R BOUNCE SOURCE OFF: original's header, clips and mixer controls use disabled tint")
        }
        // Track On/Off (Model/TrackPower.swift): the switch saves, takes the track out of the
        // engine (no plug-ins, no source, silent), a press in a selection acts on all of it, a
        // switched-off stack switches off what is inside, and the header shows the light by default.
        do {
            check(Session.defaultHeaderButtons.contains(.power), "R TRACK POWER: every track header must show the power light by default")
            var t = Track(name: "PW", kind: .midi)
            t.trackOff = true
            let back = try? JSONDecoder().decode(Track.self, from: JSONEncoder().encode(t))
            check(back?.trackOff == true, "R TRACK POWER: Track On/Off must save and load")
            s.addTrack(kind: .midi)
            if let tid = s.project.tracks.last?.id {
                s.addMidiRegion(trackID: tid, atBeat: 0)
                _ = s.loadEffect(typeID: "danger.tune", channelID: tid, into: 0)
                s.select(tid)
                s.toggleTrackPower(tid)
                check(s.project.track(tid)?.trackOff == true && s.project.trackIsOff(tid), "R TRACK POWER: the light must switch the track off")
                let entry = s.engine.uiSnapshot?.tracks.first { $0.node.id == tid }
                check(entry?.off == true && entry?.slots.allSatisfy { $0 == nil } == true && entry?.regions.isEmpty == true && entry?.player == nil,
                      "R TRACK POWER: a track switched off must run nothing (no plug-ins, regions or player)")
                check(entry?.node.applied.mute == true, "R TRACK POWER: a track switched off must be silent")
                s.toggleRecord()
                check(!s.recordArmed, "R TRACK POWER: a track switched off must not arm")
                s.undo()
                check(s.project.track(tid)?.trackOff == false, "R TRACK POWER: switching off must be one undo step")
                let live = s.engine.uiSnapshot?.tracks.first { $0.node.id == tid }
                check(live?.off == false && live?.slots.contains { $0 != nil } == true, "R TRACK POWER: back on, the plug-ins must load again")
                s.toggleTrackPower(tid); s.toggleTrackPower(tid)
                check(s.project.track(tid)?.trackOff == false, "R TRACK POWER: a second press must switch it back on")
            }
            let a = UUID(), b = UUID(), c = UUID()
            let plan = TrackPowerPlan.targets(pressed: a, group: [.init(id: a, off: false), .init(id: b, off: true), .init(id: c, off: false)])
            check(plan.off && plan.ids == [a, c], "R TRACK POWER: a press in a selection must switch every selected track the pressed track's way")
        }
        // Piano roll menu: Quantize, Nudge, Velocity on the notes (all when none is selected).
        do {
            s.addTrack(kind: .midi)
            if let tid = s.project.tracks.last?.id {
                s.addMidiRegion(trackID: tid, atBeat: 0)
                if let rid = s.project.track(tid)?.regions.first?.id {
                    s.addNote(MidiNote(pitch: 60, startBeats: 1.1, lengthBeats: 0.5), regionID: rid, trackID: tid)
                    s.selectedNoteIDs = []
                    s.quantizeNotes(regionID: rid, trackID: tid, step: 0.5)
                    let q = s.project.track(tid)?.region(rid)?.notes.first?.startBeats ?? -1
                    s.nudgeNotes(regionID: rid, trackID: tid, by: 0.25)
                    let n = s.project.track(tid)?.region(rid)?.notes.first?.startBeats ?? -1
                    s.setNoteVelocity(regionID: rid, trackID: tid, value: 33, commit: true)
                    let v = s.project.track(tid)?.region(rid)?.notes.first?.velocity ?? -1
                    check(abs(q - 1.0) < 1e-9 && abs(n - 1.25) < 1e-9 && v == 33,
                          "R ROLL MENU: Quantize, Nudge and Velocity must change the notes (got \(q), \(n), \(v))")
                    // Quick Quantize: the roll's Snap (1/4 = one beat here), all notes when none is selected.
                    let snap0 = s.editorSnap
                    s.editorSnap = .beat
                    s.addNote(MidiNote(pitch: 64, startBeats: 2.3, lengthBeats: 0.5), regionID: rid, trackID: tid)
                    s.selectedNoteIDs = []
                    let beforeQ = s.project.track(tid)?.region(rid)?.notes ?? []
                    s.openQuickQuantize(regionID: rid, trackID: tid)
                    let qs = (s.project.track(tid)?.region(rid)?.notes ?? []).map(\.startBeats).sorted()
                    check(s.quickQuantizeOpen && s.quickQuantizeSettings.quantize == .note4
                          && abs(s.rollSnapBeats - 1) < 1e-9 && qs.count == 2 && abs(qs[0] - 1) < 1e-9 && abs(qs[1] - 2) < 1e-9,
                          "R QUANTIZE KEY: Quick Quantize must quantize every note to the roll's Snap when none is selected and open Quick Quantize (got \(qs))")
                    var half = s.quickQuantizeSettings
                    half.qStrength = 50
                    s.setQuickQuantize(half)
                    let halfway = (s.project.track(tid)?.region(rid)?.notes ?? []).map(\.startBeats).sorted()
                    s.cancelQuickQuantize()
                    check(!s.quickQuantizeOpen && abs(halfway[1] - 2.15) < 1e-9 && (s.project.track(tid)?.region(rid)?.notes ?? []) == beforeQ,
                          "R QUICK QUANTIZE: Strength must preview halfway and ✕ must put the notes back (got \(halfway))")
                    half.qStrength = 100
                    s.quickQuantizeSettings = half
                    s.openQuickQuantize(regionID: rid, trackID: tid)
                    s.openQuickQuantize(regionID: rid, trackID: tid)     // Quick Quantize… again keeps them
                    let qLabel = s.history.undoLabel
                    check(!s.quickQuantizeOpen && qLabel == "Quantize"
                          && (s.project.track(tid)?.region(rid)?.notes ?? []).map(\.startBeats).sorted() == [1, 2],
                          "R QUICK QUANTIZE: Quick Quantize… twice must keep the quantized notes as one undo step (got \(qLabel))")
                    s.editorSnap = snap0
                    // ⌘S: preview while the controls move, Accept = one undo step, ✕ puts the notes back.
                    s.addNote(MidiNote(pitch: 67, startBeats: 2, lengthBeats: 0.5), regionID: rid, trackID: tid)
                    s.selectedNoteIDs = []
                    let beforeStrum = s.project.track(tid)?.region(rid)?.notes ?? []
                    s.openExpression(regionID: rid, trackID: tid)
                    var strum = NoteExpressionSettings.neutral
                    strum.startTimeStrength = 0.5
                    s.setExpression(strum)
                    let previewed = s.project.track(tid)?.region(rid)?.notes ?? []
                    s.cancelExpression()
                    let restored = s.project.track(tid)?.region(rid)?.notes ?? []
                    check(s.expressionOpen == false && previewed != beforeStrum && restored == beforeStrum,
                          "R EXPRESSION WINDOW: the controls must preview on the notes and ✕ must put them back")
                    s.openExpression(regionID: rid, trackID: tid)
                    var flamOnly = NoteExpressionSettings.neutral
                    flamOnly.flamMs = 30
                    s.setExpression(flamOnly)
                    let flamPreview = s.project.track(tid)?.region(rid)?.notes ?? []
                    s.cancelExpression()
                    check(flamPreview.count == beforeStrum.count && Set(flamPreview.map(\.id)) == Set(beforeStrum.map(\.id))
                          && (s.project.track(tid)?.region(rid)?.notes ?? []) == beforeStrum,
                          "R EXPRESSION WINDOW: Flam must never add a note, and ✕ must put the notes back")
                    // Every move of the controls, again and again, keeps the same notes.
                    s.openExpression(regionID: rid, trackID: tid)
                    for ms in [10.0, 30, 50, 20, 50] {
                        var k = NoteExpressionSettings.neutral
                        k.flamMs = ms; k.humanizeMs = ms; k.strumMs = ms; k.flamVelocity = ms / 50
                        s.setExpression(k)
                    }
                    let moved = s.project.track(tid)?.region(rid)?.notes ?? []
                    s.cancelExpression()
                    check(moved.count == beforeStrum.count && Set(moved.map(\.id)) == Set(beforeStrum.map(\.id)),
                          "R EXPRESSION WINDOW: repeated Humanize / Strum / Flam / Flam Velocity moves must never add or stack notes (got \(moved.count))")
                    s.openExpression(regionID: rid, trackID: tid)
                    s.setExpression(strum)
                    s.setExpression(strum)            // more moves, still one step
                    s.acceptExpression()
                    let accepted = s.project.track(tid)?.region(rid)?.notes ?? []
                    let label = s.history.undoLabel
                    s.undo()
                    let undone = s.project.track(tid)?.region(rid)?.notes ?? []
                    check(accepted != beforeStrum && label == "Strum / Expression" && undone == beforeStrum,
                          "R EXPRESSION WINDOW: Accept must keep the notes as one undo step (got \(label))")
                    NoteExpressionSelfTest.run(check)
                    QuickQuantizeSelfTest.run(check)
                    StripSilenceSelfTest.run(check)
                    // Step Input (Model/Session+StepInput.swift): a key, transport stopped, puts one note
                    // into the open roll's track as one undo step; Delete takes it back.
                    StepInputSelfTest.run(check)
                    let editorWas = s.editorOpen
                    s.select(tid); s.editorOpen = true
                    s.setStepInput(true)
                    let stepNotes = { (s.project.track(tid)?.regions ?? []).reduce(0) { $0 + $1.notes.count } }
                    let beforeStep = stepNotes()
                    s.stepEvent(status: 0x90, data1: 60, data2: 100)
                    s.stepEvent(status: 0x80, data1: 60, data2: 0)
                    let stepLabel = s.history.undoLabel
                    check(stepNotes() == beforeStep + 1 && stepLabel == "Step Input",
                          "R STEP INPUT: a key must enter one note into the open roll as one undo step (got \(stepLabel))")
                    check(s.stepInputDeleteLast() && stepNotes() == beforeStep, "R STEP INPUT: Delete must take the entered note back")
                    s.undo(); s.undo()
                    check(stepNotes() == beforeStep, "R STEP INPUT: undo leaves the notes as they were")
                    s.setStepInput(false)
                    s.editorOpen = editorWas
                    // Control bar readout: pan shows the track, Pan and the value.
                    s.setPan(tid, 0.5)
                    check((s.readout.title ?? "").contains("Pan") && s.readout.value == "+32", "R READOUT: the control bar must show the value being changed (pan +32)")
                    check(PanReadout.signed(-0.84375) == "-54" && PanReadout.signed(0) == "0" && PanReadout.signed(1) == "+63"
                          && PanReadout.decibels(-1) == "-1.0 dB" && PanReadout.decibels(0.4) == "+0.4 dB" && PanReadout.decibels(0) == "0.0 dB" && PanReadout.decibels(-120) == "-∞ dB",
                          "R READOUT: values must read as pan -54 / 0 / +63 and -1.0 dB")
                    s.setPan(tid, 0)
                    // Everything else the user moves shows too: fader volume, mute, sends' master MONITOR.
                    let fader0 = s.project.track(tid)?.faderDecibels ?? 0
                    s.setFader(tid, decibels: -6)
                    check((s.readout.title ?? "").contains("Volume") && s.readout.value == "-6.0 dB", "R READOUT: the fader must show its volume")
                    s.setFader(tid, decibels: fader0)
                    s.setMute(tid, true)
                    check((s.readout.title ?? "").contains("Mute") && s.readout.value == "ON", "R READOUT: Mute must show")
                    s.setMute(tid, false)
                    // Legacy mixer Console E controls must no longer be live parameters.
                    let oldConsoleValues = s.project.track(tid)?.console ?? [:]
                    s.setParameter(instance: tid, "consolee.0", value: 0.7)
                    check((s.project.track(tid)?.console ?? [:]) == oldConsoleValues, "R MIXER: removed Console E controls cannot change track processing")
                    // The Efx Rack docks in the Plug-ins window (no overlay): ≡ fills the screen, again = back.
                    // (Docked mode for these checks; the floating window is checked after them.)
                    let hadFloat = s.rackFloating
                    // This group exercises the retained dock/float presentation for legacy racks.
                    // Empty new tracks open Quick Track, and native inserts open their own face.
                    s.project.update(tid) { $0.rack.series500Installed = true }
                    s.rackFloating = false
                    let hadMixer = s.mixerPaneOpen
                    s.mixerPaneOpen = true
                    let hadArea = s.pluginAreaOpen, hadWindows = s.openPluginWindows
                    s.pluginAreaOpen = false
                    s.openPluginWindows = []
                    s.openRack(tid)
                    check(s.pluginAreaOpen && s.pluginDockContent == .rack(tid) && s.hasDragBar(.plugins) && !s.isSlim(.plugins),
                          "R RACK DOCK: RACK must dock the track's rack in the Plug-ins window, resizable like any window")
                    check(s.dockHeight(.plugins) == s.rackDockHeight, "R RACK DOCK: the docked rack must use its own height")
                    s.toggleRackFullScreen()
                    let full = s.rackFullScreen && s.fullScreenDock == .plugins
                    s.toggleRackFullScreen()
                    check(full && !s.rackFullScreen && s.maximizedDock == nil, "R GRABBER: the docked Efx Rack's ≡ must fill the screen and come back")
                    // A plug-in window opened from the rack floats over it; the rack stays docked.
                    let fakeWin = UUID()
                    s.openPluginWindow(fakeWin)
                    check(s.pluginDockContent == .rack(tid) && s.openPluginWindows.last == fakeWin,
                          "R RACK DOCK: a plug-in window opened from the rack must float, leaving the rack docked")
                    s.closePluginWindow(fakeWin)
                    check(s.pluginDockContent == .rack(tid), "R RACK DOCK: closing that plug-in window must leave the rack")
                    // The mixer holds tracks and faders only; the rack never adds to its height.
                    check(s.preferredHeight(.mixer) == CGFloat(s.mixerHeight), "R RACK DOCK: an open rack must not add height to the Mixer")
                    // ✕: opened with the Plug-ins window closed, the window closes again.
                    s.closeRack()
                    check(s.openRackChannelID == nil && !s.pluginAreaOpen, "R RACK DOCK: ✕ must close the rack and the Plug-ins window it opened")
                    // Opened over Quick Track, ✕ brings Quick Track back; hiding the window hides the rack.
                    s.pluginAreaOpen = true
                    s.openRack(tid)
                    s.closeRack()
                    check(s.pluginAreaOpen && s.pluginDockContent == .quickTrack, "R RACK DOCK: ✕ over Quick Track must bring Quick Track back")
                    s.openRack(tid)
                    s.pluginAreaOpen = false
                    check(s.openRackChannelID == nil, "R RACK DOCK: hiding the Plug-ins window must close the rack in it")
                    // The floating rack window (2026-11-04): opens over the workspace and leaves
                    // the docks alone; Dock puts it in the Plug-ins window, Float lifts it out again.
                    s.pluginAreaOpen = false
                    s.rackFloating = true
                    s.openRack(tid)
                    check(s.floatingRackID == tid && !s.pluginAreaOpen && s.pluginDockContent == .quickTrack,
                          "R RACK FLOAT: RACK must open the floating window without opening the Plug-ins window")
                    s.closeRack()
                    check(s.floatingRackID == nil && s.openRackChannelID == nil && !s.pluginAreaOpen, "R RACK FLOAT: ✕ must close the floating rack")
                    s.openRack(tid)
                    s.setRackFloating(false)
                    check(!s.rackFloating && s.floatingRackID == nil && s.pluginAreaOpen && s.pluginDockContent == .rack(tid),
                          "R RACK FLOAT: Dock must put the open rack in the Plug-ins window")
                    s.setRackFloating(true)
                    check(s.rackFloating && s.floatingRackID == tid && !s.pluginAreaOpen,
                          "R RACK FLOAT: Float must lift the rack out and close the Plug-ins window it opened")
                    s.closeRack()
                    // The FX rack is for Audio FX only (2026-11-06): MIDI FX show in Quick
                    // Track, and opening them never opens the FX rack.
                    s.rackFloating = false
                    s.pluginAreaOpen = false
                    s.openRack(tid)
                    s.showMidiFX(tid)
                    check(s.openRackChannelID == nil && s.pluginAreaOpen && s.pluginDockContent == .quickTrack
                          && s.pluginTab == 0 && s.midiFXShowing(tid),
                          "R RACK AUDIO ONLY: the MIDI FX key must show Quick Track's MIDI FX, never the FX rack")
                    s.toggleMidiFX(tid)
                    check(!s.pluginAreaOpen && s.openRackChannelID == nil, "R RACK AUDIO ONLY: MIDI FX again must close the Plug-ins window")
                    s.rackFloating = true
                    let ws = CGSize(width: 1180, height: 700)
                    let df = FloatingRackGeometry.defaultFrame(in: ws)
                    check(CGRect(origin: .zero, size: ws).contains(df) && df.width >= FloatingRackGeometry.minimumSize.width,
                          "R RACK FLOAT: the window must open inside the workspace, at least its minimum size")
                    let tiny = FloatingRackGeometry.dragged(df, handle: .corner, by: CGSize(width: -2000, height: -2000), in: ws)
                    check(tiny.size == FloatingRackGeometry.minimumSize && tiny.origin == df.origin,
                          "R RACK FLOAT: resizing must stop at the minimum size with the top-left kept")
                    let flung = FloatingRackGeometry.dragged(df, handle: .move, by: CGSize(width: 5000, height: 5000), in: ws)
                    check(flung.maxX == ws.width && flung.maxY == ws.height && flung.size == df.size,
                          "R RACK FLOAT: moving must keep the whole window inside the workspace")
                    let leftDragged = FloatingRackGeometry.dragged(df, handle: .left, by: CGSize(width: -60, height: 0), in: ws)
                    check(leftDragged.maxX == df.maxX && (leftDragged.minX == max(0, df.minX - 60)),
                          "R RACK FLOAT: the left edge must follow the finger with the right edge kept")
                    let squeezed = FloatingRackGeometry.clamp(CGRect(x: 900, y: 600, width: 800, height: 500), in: CGSize(width: 1000, height: 700))
                    check(squeezed == CGRect(x: 200, y: 200, width: 800, height: 500), "R RACK FLOAT: a smaller workspace must pull the window back on screen")
                    // FX rack units: one size for every unit, the whole face and Dry / Wet bar fit the rack's height.
                    for rackH in [300.0, 520.0, 760.0, 1000.0] as [CGFloat] {
                        let u = RackDrawerView.unitSize(forRackHeight: rackH)
                        check(u.unit.height + RackDrawerView.scrollBarRoom <= rackH || u.face.height == RackDrawerView.minFaceHeight,
                              "R RACK UNITS: a unit must fit inside the rack's height (rack \(rackH), unit \(u.unit.height))")
                        check(u.unit.width == u.face.width && u.unit.width >= RackDrawerView.minUnitWidth,
                              "R RACK UNITS: every unit must be one width")
                        for panel in [RedClipPanelFace.size, CGSize(width: 308, height: 915), CGSize(width: 353, height: 915)] {
                            let fh = RackDrawerView.fittedHeight(panel: panel, in: u.face)
                            check(fh <= u.face.height + 0.01 && panel.width * fh / panel.height <= u.face.width + 0.01,
                                  "R RACK UNITS: a face must be scaled to fit its bay, never cut off")
                        }
                    }
                    let bayIDs = (0..<Rack.slotCount).map { RackUnitReorder.emptyID($0) }
                    check(Set(bayIDs).count == Rack.slotCount && RackUnitReorder.emptyID(3) == RackUnitReorder.emptyID(3),
                          "R RACK UNITS: every empty bay must keep its own fixed id")
                    let widths: [Double] = [700, 120, 500, 120, 120, 120, 120, 120]
                    if let plan = RackUnitReorder.plan(ids: bayIDs, widths: widths, moving: 0) {
                        check(RackUnitReorder.landing(plan, delta: 0) == 0 && plan.isNoMove(0), "R RACK UNITS: a hold without a drag must leave the unit where it is")
                        check(RackUnitReorder.landing(plan, delta: 500) == 2, "R RACK UNITS: dragging past two units must land it third")
                        check(RackUnitReorder.landing(plan, delta: 100_000) == Rack.slotCount - 1, "R RACK UNITS: a wide face dragged to the end must land last")
                        let o = plan.offsets(500)
                        check(o[bayIDs[1]] == -700 && o[bayIDs[2]] == -700 && (o[bayIDs[3]] ?? 0) == 0,
                              "R RACK UNITS: the units it passes must slide over by its width to make room")
                    } else { check(false, "R RACK UNITS: a bay must have a drag plan") }
                    check(RackUnitReorder.plan(ids: bayIDs, widths: [1, 2], moving: 0) == nil, "R RACK UNITS: a plan needs one width per bay")
                    s.rackFloating = hadFloat
                    s.pluginAreaOpen = hadArea
                    s.openPluginWindows = hadWindows
                    // Background renders: the transport belongs to the render while it runs.
                    check(AudioEngine.EngineMessage.play.isTransport && AudioEngine.EngineMessage.locate(beats: 4).isTransport
                          && !AudioEngine.EngineMessage.monitorLevel(0.5).isTransport && !AudioEngine.EngineMessage.monitorMono(true).isTransport,
                          "R RENDER: only transport moves may be held back while Freeze / Bounce / Join render")
                    check(!s.engine.offlineRenderActive && s.renderJob == nil, "R RENDER: no background render may be left running")
                    // Track header divider: two fixed sizes, tap or flick.
                    let hadWidth = s.headerWidth
                    s.setHeaderExpanded(true); let wide = s.headerWidth
                    s.toggleHeaderWidth(); let narrow = s.headerWidth
                    check(wide == Session.headerExpandedWidth && narrow == Session.headerCompactWidth,
                          "R HEADER WIDTH: the track headers must switch between exactly two sizes")
                    check(Session.headerExpandedAfterDrag(40, wasExpanded: false) && !Session.headerExpandedAfterDrag(-40, wasExpanded: true)
                          && Session.headerExpandedAfterDrag(2, wasExpanded: false) && !Session.headerExpandedAfterDrag(0, wasExpanded: true),
                          "R HEADER WIDTH: flick right opens, flick left closes, a tap toggles")
                    s.headerWidth = hadWidth
                    // Arrangement right-click: Session Player parts stay inside their bars and in key.
                    var dMin = MusicalKey(); dMin.root = 2; dMin.minor = true
                    for style in Session.SessionPlayerStyle.allCases {
                        let notes = Session.sessionPlayerNotes(style, key: dMin, bars: 4, beatsPerBar: 4)
                        check(!notes.isEmpty && notes.allSatisfy { $0.startBeats >= 0 && $0.endBeats <= 16.001 && (0...127).contains($0.pitch) },
                              "R SESSION PLAYER: the \(style.rawValue) part must fill four bars and stay inside them")
                        if style != .drummer {
                            let mask = dMin.mask
                            check(notes.allSatisfy { mask & (1 << UInt16($0.pitch % 12)) != 0 },
                                  "R SESSION PLAYER: the \(style.rawValue) part must stay in the project key")
                        }
                    }
                    s.closeRack()
                    s.mixerPaneOpen = hadMixer
                }
                s.removeTrack(tid)
            }
        }

        // SCOPE: VIEW turns to LISSAJOUS (printed left of WAVE); pairs stay matched; mono is vertical.
        do {
            if let knob = ApprovedFaces.layout(for: "danger.scope")?.knobs.first(where: { $0.id == "scope.mode" }) {
                check(FaceKnob.printedOrder(knob, steps: 3) == [2, 0, 1], "R SCOPE: VIEW must turn LISSAJOUS · WAVE · SPECTRUM in printed order")
            }
            let buf = ScopeBuffer()
            buf.push(0.9)                                   // leaves the ring on an odd position
            for k in 0..<1500 { buf.pushPair(Float(k), -Float(k)) }
            var out = [Float](repeating: 0, count: ScopeBuffer.size)
            buf.copy(into: &out)
            var matched = true
            for k in stride(from: 0, to: ScopeBuffer.size, by: 2) where out[k] != -out[k + 1] { matched = false }
            let mono = ScopeLissajous.point(l: 0.5, r: 0.5)
            check(matched && abs(mono.x) < 1e-6 && mono.y > 0.7, "R SCOPE: Lissajous pairs must stay L/R matched and mono must draw vertical")
        }

        // Low latency (user: "ultra low latency at 128", "like 2% at 128").
        check(AudioEngine.defaultBufferFrames == 128 && AudioEngine.bufferFrameChoices.contains(128),
              "R LATENCY: the audio buffer must default to 128 frames")
        do {
            // Balance (stereo balancer): 0 dB on both sides at the centre, the near side
            // stays at 0 dB as it turns, the far side fades; never a boost.
            let c = ChannelNode.balanceGains(0), r = ChannelNode.balanceGains(0.5), hard = ChannelNode.balanceGains(-1)
            check(c.0 == 1 && c.1 == 1 && r.1 == 1 && r.0 < 1 && r.0 > 0.3 && hard.0 == 1 && abs(hard.1) < 1e-6,
                  "R PAN: Balance must keep 0 dB at the centre and on the near side, and fade the far side")
        }

        // VU needles: each side reads its own signal (a left-only tone moves L, not R).
        do {
            var t = ChannelTelemetry()
            for i in 0..<480 { t.accumulate(sinf(Float(i) * 0.1) * 0.5, 0) }
            check(t.rmsLeft > 0.3 && t.rmsLeft < 0.4 && t.rmsRight == 0, "R VU: the L and R needles must read their own side (L \(t.rmsLeft), R \(t.rmsRight))")
            let batch = AUv3ParameterChanges(writable: [7, 9, 10], serial: ManagedAtomic<UInt64>(0))
            batch.recordMove(7); batch.recordMove(7); batch.recordMove(8)
            check(batch.drain()?.moved == Set([7]) && (batch.drain().map { _ in false } ?? true),
                  "R READOUT: duplicate AUv3 changes must coalesce and read-only values must not wake UI")
            batch.recordMove(9); batch.recordMove(10)
            check(batch.drain()?.moved == Set([9, 10]),
                  "R READOUT: a many-control AUv3 change refreshes every address")
            batch.recordTouch(9); batch.recordTouch(10)
            let touches = batch.drain()?.touches.sorted { $0.order < $1.order }
            check(touches?.map(\.address) == [9, 10],
                  "R READOUT: AUv3 gesture learning follows the last touched control")
        }

        // Control bar readout: plug-in faces' value text (Red Clip, Console E) and the tempo.
        check(RedClipStock.text(.inputDB, 3) == "+3.0 dB" && RedClipStock.text(.clipMode, 0) == "HARD" && RedClipStock.text(.mix, 75) == "75%"
              && ConsoleEStock.text(.hfGain, -4.5) == "-4.5 dB" && ConsoleEStock.text(.pad, 1) == "ON"
              && ConsoleEStock.text(.hfFrequency, 8000) == "8.00 kHz" && ConsoleEStock.text(.hpf, 0) == "OUT"
              && Session.tempoText(120) == "120 BPM" && Session.tempoText(97.3) == "97.3 BPM",
              "R READOUT: plug-in and tempo values must read as the panel shows them")

        // Scissors: cut on the nearest snap line, or exactly where touched with the snap off;
        // pieces as short as 1/128 beat are allowed.
        check(RollGeometry.scissorsBeat(2.4, step: 1) == 2 && RollGeometry.scissorsBeat(2.6, step: 1) == 3
              && abs(RollGeometry.scissorsBeat(2.4, step: SnapValue.tick) - 2.4) <= SnapValue.tick,
              "R SCISSORS: piano-roll cuts must land on the nearest snap line (or exactly, snap off)")
        do {
            var t = Track(name: "cut", kind: .midi)
            t.regions = [Region(kind: .midi, name: "r", startBeats: 0, lengthBeats: 8)]
            t.split(at: 1.0 / 64)
            check(t.regions.count == 2 && t.regions.contains { abs($0.lengthBeats - 1.0 / 64) < 1e-9 },
                  "R SCISSORS: a cut 1/64 beat from the edge must still cut (fine snap)")
        }
        let snapBefore = s.arrangeSnap
        s.arrangeSnap = .beat
        check(s.scissorsBeat(2.4) == 2 && s.scissorsBeat(2.6) == 3, "R SCISSORS: clip cuts must land on the nearest snap line")
        s.arrangeSnap = .none
        check(abs(s.scissorsBeat(2.4) - 2.4) <= SnapValue.tick, "R SCISSORS: with the snap off a clip cut must land exactly where touched")
        s.arrangeSnap = snapBefore

        // Clip edges: every clip has a start and an end grabber; ⌥ stretches the notes.
        check(RegionEdge.hit(x: 4, width: 200) == .start && RegionEdge.hit(x: 196, width: 200) == .end && RegionEdge.hit(x: 100, width: 200) == .middle
              && RegionEdge.hit(x: 10, width: 24) == .middle,
              "R CLIP EDGES: the start / end grabbers must sit on each edge (and leave short clips movable)")
        do {
            var r = Region(kind: .midi, name: "s", startBeats: 4, lengthBeats: 4)
            r.notes = [MidiNote(pitch: 60, startBeats: 1, lengthBeats: 1), MidiNote(pitch: 62, startBeats: 3, lengthBeats: 0.5)]
            let st = r.stretched(toStart: 4, end: 12)
            check(st.lengthBeats == 8 && st.notes[test: 0]?.startBeats == 2 && st.notes[test: 0]?.lengthBeats == 2 && st.notes[test: 1]?.startBeats == 6 && st.notes[test: 1]?.lengthBeats == 1,
                  "R CLIP EDGES: ⌥-stretching a clip to twice its length must double its notes' places and lengths")
        }

        // Window grabbers: full screen and back; the other windows keep their state.
        s.editorOpen = true; s.mixerPaneOpen = true
        s.toggleMaximize(.editor)
        check(s.fullScreenDock == .editor && s.mixerPaneOpen && s.editorOpen, "R GRABBER: the editor's grabber must make it full screen and keep the mixer open behind it")
        s.toggleMaximize(.editor)
        check(s.fullScreenDock == nil && s.editorOpen && s.mixerPaneOpen, "R GRABBER: tapping the grabber again must put every window back")
        s.toggleMaximize(.mixer)
        s.pluginAreaOpen = false; s.pluginAreaOpen = true
        check(s.fullScreenDock == nil, "R GRABBER: opening another window must leave full screen")
        s.toggleMaximize(.mixer); s.mixerPaneOpen = false
        check(s.fullScreenDock == nil, "R GRABBER: closing the full-screen window must bring the layout back")
        s.maximizedDock = nil; s.editorOpen = false; s.pluginAreaOpen = false

        // Tempo: TAP averages the taps (a 2 s pause restarts); limits 20–400.
        let tempoBefore = s.project.tempo
        _ = s.tapTempo(at: 100); _ = s.tapTempo(at: 100.5); _ = s.tapTempo(at: 101.0); let tapped = s.tapTempo(at: 101.5)
        check(tapped == 120, "R TEMPO: taps every 0.5 s must give 120 BPM (got \(tapped ?? -1))")
        _ = s.tapTempo(at: 110); let restarted = s.tapTempo(at: 110.75)
        check(restarted == 80, "R TEMPO: a pause must start a new tap count (0.75 s taps → 80 BPM, got \(restarted ?? -1))")
        // Tap to Tempo pop-up: the count it shows, typed values, quiet taps.
        s.resetTapTempo()
        _ = s.tapTempo(at: 200, announce: false); _ = s.tapTempo(at: 200.6, announce: false)
        check(s.tapCount(at: 200.7) == 2, "R TAP TO TEMPO: the pop-up must count the taps")
        check(s.tapCount(at: 203) == 0, "R TAP TO TEMPO: a 2 s pause must show a fresh count")
        check(s.project.tempo == 100, "R TAP TO TEMPO: 0.6 s taps must give 100 BPM (got \(s.project.tempo))")
        s.resetTapTempo()
        check(s.tapCount(at: 200.7) == 0, "R TAP TO TEMPO: closing the pop-up must forget the taps")
        check(Session.parseTempo("128") == 128 && Session.parseTempo(" 97,3 ") == 97.3 && Session.parseTempo("90 bpm") == 90,
              "R TAP TO TEMPO: typed tempos must read as numbers (comma decimals, BPM suffix)")
        check(TapTempoPanel.numericEntry("1a3.1.5b") == "13.15" && TapTempoPanel.numericEntry("97,3") == "97.3", "R TAP TEMPO: LCD accepts digits and one decimal separator")
        check(Session.parseTempo("abc") == nil && Session.parseTempo("") == nil, "R TAP TO TEMPO: a typed non-number must be refused")
        check(Session.parseTempo("5") == 20 && Session.parseTempo("999") == 400, "R TAP TO TEMPO: typed tempos must clamp to 20…400")
        check(TapTempoPanel.arrowEdge == .top, "R TAP TEMPO: the Tap to Tempo pop-up drops down below the BPM display (arrow on its top edge), never off the top of the screen")
        check(TapTempoPanel.sliderTempo(127.6) == 128 && TapTempoPanel.sliderTempo(5) == 20 && TapTempoPanel.sliderTempo(900) == 400,
              "R TAP TO TEMPO: the pop-up's slider must move in whole BPM inside 20…400")
        s.setTempo(125, announce: false)
        s.setTempoLive(131, commit: false, announce: false); s.setTempoLive(132, commit: false, announce: false)
        s.setTempoLive(s.project.tempo, commit: true, announce: false)
        check(s.project.tempo == 132, "R TAP TO TEMPO: the slider must set the tempo it is let go at")
        s.undo()
        check(s.project.tempo == 125, "R TAP TO TEMPO: one slider move must be one undo step (got \(s.project.tempo))")
        s.setTempo(1000)
        check(s.project.tempo == 400, "R TEMPO: tempo must stop at 400 BPM")
        s.setTempoLive(97.3, commit: false); s.setTempoLive(97.3, commit: true)
        check(s.project.tempo == 97.3, "R TEMPO: the slider must set the tempo when it lets go")
        s.setTempo(tempoBefore)

        // P always opens / closes the Play Surface, even while musical typing owns the letters.
        check(ShortcutTable.all.contains { $0.name == "Play Surfaces (Keyboard)" && !$0.isTypingKey },
              "R KEYS: P must stay the Play Surface key while the Play Surface / typing is on")

        // Zoom grid: finer lines as you zoom in, down to 1/128 note; trims land on the grid.
        check(ZoomGrid.lineBeats(pointsPerBeat: 20, beatsPerBar: 4) == 1 && ZoomGrid.lineBeats(pointsPerBeat: 60, beatsPerBar: 4) == 0.25
              && ZoomGrid.lineBeats(pointsPerBeat: 900, beatsPerBar: 4) == 1.0 / 64 && ZoomGrid.lineBeats(pointsPerBeat: 2000, beatsPerBar: 4) == 1.0 / 128
              && ZoomGrid.label(1.0 / 32, beatsPerBar: 4) == "1/128" && ZoomGrid.label(ZoomGrid.finest, beatsPerBar: 4) == "1/128 beat",
              "R GRID: the grid must get finer with zoom, down to 1/128 of a beat")
        // Snap follows zoom (Smart snap): pinch / trackpad-spread walks the Line snap
        // and its readout Bar → 1/2 → 1/4 → 1/8 → 1/16 → 1/32 → 1/64 → 1/128 → 1/128 beat,
        // never coarser than a bar; the ruler numbers bars 1, 2, 4, 8, 16… apart.
        do {
            let snapWas = s.arrangeSnap, ppbWas = s.pointsPerBeat
            s.arrangeSnap = .line
            var readouts: [String] = []
            for ppb in [2.0, 5, 8, 16, 30, 60, 120, 240, 480, 2000] { s.pointsPerBeat = ppb; readouts.append(s.arrangementSnapReadout) }
            let bpb = s.beatsPerBar
            if bpb == 4 {
                check(readouts == ["Smart Bar", "Smart Bar", "Smart 1/2", "Smart 1/4", "Smart 1/8", "Smart 1/16", "Smart 1/32", "Smart 1/64", "Smart 1/128", "Smart 1/128 beat"],
                      "R SNAP ZOOM: the Snap readout must follow the zoom (got \(readouts))")
            }
            s.pointsPerBeat = 2
            check(s.arrangementSnapBeats == bpb && s.snapBeat(bpb * 1.4) == bpb, "R SNAP ZOOM: zoomed right out, Line snap must stop at one bar")
            s.pointsPerBeat = 60
            check(abs(s.snapBeat(2.3) - 2.25) < 1e-9, "R SNAP ZOOM: zoomed in, a move must land on the finer snap")
            s.arrangeSnap = .smartFine
            check(s.arrangementSnapBeats == 0.125 && s.arrangementSnapReadout == "Fine 1/32"
                  && abs(s.snapBeat(2.35) - 2.375) < 1e-9,
                  "R SNAP ZOOM: Smart Fine halves Smart's zoom step and snaps to the nearest fine line")
            s.pointsPerBeat = 120
            check(s.arrangementSnapBeats == 0.0625 && s.arrangementSnapReadout == "Fine 1/64",
                  "R SNAP ZOOM: Fine follows live zoom, not a fixed subdivision")
            s.pointsPerBeat = 60
            s.arrangeSnap = .cell
            check(s.arrangementSnapReadout == "Cell 1/16", "R SNAP ZOOM: Cell and Line identify their distinct mode while following the same grid")
            s.arrangeSnap = .beat
            check(s.arrangementSnapReadout == "Beat" && s.arrangementSnapBeats == 1, "R SNAP ZOOM: a fixed snap must keep its value whatever the zoom")
            s.arrangeSnap = snapWas; s.pointsPerBeat = ppbWas
            check(RulerBars.step(pointsPerBar: 64) == 1 && RulerBars.step(pointsPerBar: 8) == 8 && RulerBars.step(pointsPerBar: 3) == 16,
                  "R SNAP ZOOM: ruler bar numbers must step 1, 2, 4, 8, 16… with zoom")
        }
        // Pinch zoom in the piano roll and audio editor: around the fingers, snap follows the zoom.
        do {
            // The beat under the anchor stays put: beat 10 at 200 pt with 50 pt/beat (scroll 6),
            // zoomed to 100 pt/beat, is still at 200 pt (scroll 8).
            let sc = ZoomAnchor.scroll(scroll: 6, anchor: 200, oldScale: 50, newScale: 100)
            check(abs(sc - 8) < 1e-9 && abs(sc + 200 / 100 - 10) < 1e-9, "R EDITOR PINCH: zoom must keep the beat under the fingers")
            check(ZoomAnchor.scroll(scroll: 0, anchor: 10, oldScale: 50, newScale: 10) == 0, "R EDITOR PINCH: zooming out at the start must not scroll before bar 1")
            let ae = AudioEditorModel()
            ae.snap = .line; ae.pointsPerBeat = 120; ae.scrollBeats = 4
            let atAnchor = ae.scrollBeats + 300 / ae.pointsPerBeat
            ae.zoom(by: 2, anchorX: 300)
            check(abs(ae.scrollBeats + 300 / ae.pointsPerBeat - atAnchor) < 1e-9, "R EDITOR PINCH: the audio editor must zoom around the fingers")
            var aeSnaps: [String] = []
            for ppb in [3.0, 8, 16, 30, 60, 120, 240, 480] {
                ae.pointsPerBeat = ppb
                aeSnaps.append(ZoomGrid.label(ae.snapBeats(beatsPerBar: 4), beatsPerBar: 4))
            }
            check(aeSnaps == ["Bar", "1/2", "1/4", "1/8", "1/16", "1/32", "1/64", "1/128"],
                  "R EDITOR PINCH: the audio editor's Line snap must follow the zoom like the arrangement (got \(aeSnaps))")
            ae.pointsPerBeat = 5
            check(ae.lineBeats(beatsPerBar: 3) == 3, "R EDITOR PINCH: the audio editor's grid must use the song's bar length")
            ae.snap = .beat; ae.pointsPerBeat = 480
            check(ae.snapBeats(beatsPerBar: 4) == 1, "R EDITOR PINCH: a fixed snap must keep its value at any zoom")
            // The piano roll's grid uses the same rule over its own zoom range.
            check(ZoomGrid.lineBeats(pointsPerBeat: PianoRollView.minPointsPerBeat, beatsPerBar: 4) >= 4
                  && ZoomGrid.lineBeats(pointsPerBeat: PianoRollView.maxPointsPerBeat, beatsPerBar: 4) == ZoomGrid.finest,
                  "R EDITOR PINCH: the piano roll's pinch must walk the snap from Bar down to the finest line")
            // One pinch zooms once: a trackpad pinch claimed by one path is refused to the other.
            let owner = PinchOwner()
            check(owner.claim(.swiftUI, now: 1) && !owner.claim(.uikit, now: 1.05) && owner.claim(.swiftUI, now: 1.1),
                  "R EDITOR PINCH: a pinch must never zoom twice")
            owner.release(.swiftUI)
            check(owner.claim(.uikit, now: 1.12), "R EDITOR PINCH: a new pinch must be free to start once the last one ends")
        }
        check(abs(NoteTrim.length(start: 0, end: 1.13, grid: 0.25, original: 1) - 1.25) < 1e-9 && NoteTrim.length(start: 1, end: 1.01, grid: 0.25, original: 1) == 0.25,
              "R GRID: a trimmed note's end must land on the grid, never shorter than one step")

        // Plug-in windows float over the workspace (R PLUG-IN WINDOWS has the rest).
        s.pluginAreaOpen = false
        let win = UUID()
        s.openPluginWindow(win)
        check(!s.pluginAreaOpen && s.openPluginWindows.last == win, "R DOCKS: a plug-in window must float, leaving the docks as they were")
        s.closePluginWindow(win)

        // Trackpad and mouse (UI/Trackpad.swift).
        do {
            check(Trackpad.scrollDelta(CGPoint(x: 0, y: 30), command: true) == CGPoint(x: 30, y: 0)
                  && Trackpad.scrollDelta(CGPoint(x: 12, y: 0), command: true) == CGPoint(x: 0, y: 12)
                  && Trackpad.scrollDelta(CGPoint(x: 5, y: 0), command: false) == CGPoint(x: 5, y: 0),
                  "R TRACKPAD: Command-swipe must swap the scroll axes, a plain scroll must not")
            var lock = TrackpadScrollLock()
            lock.begin()
            let tiny = lock.step(translation: CGPoint(x: 1, y: 2), command: false)
            let first = lock.step(translation: CGPoint(x: 3, y: 20), command: false)
            let next = lock.step(translation: CGPoint(x: 9, y: 30), command: false)
            check(tiny == .zero && first == CGPoint(x: 0, y: 20) && next == CGPoint(x: 0, y: 10),
                  "R TRACKPAD: a two-finger scroll must lock to the axis it starts along (never diagonal)")
            lock.begin()
            _ = lock.step(translation: CGPoint(x: 0, y: 10), command: true)
            let swapped = lock.step(translation: CGPoint(x: 0, y: 25), command: true)
            check(swapped == CGPoint(x: 15, y: 0), "R TRACKPAD: ⌘ + an up / down swipe must scroll sideways")
            lock.begin()
            let quick = lock.step(translation: CGPoint(x: 0.5, y: 1.5), velocity: CGPoint(x: 30, y: 400), command: false)
            let still = lock.step(translation: CGPoint(x: 2, y: 3), velocity: CGPoint(x: 0, y: 5), command: false)
            check(quick == CGPoint(x: 0, y: 1.5) && still == CGPoint(x: 0, y: 1.5),
                  "R TRACKPAD: a trackpad scroll's first step must move the content at once (its speed decides the axis)")
            let plain = Trackpad.pinchAxes(shift: false), shifted = Trackpad.pinchAxes(shift: true)
            check(plain.horizontal && !plain.vertical && shifted.horizontal && shifted.vertical,
                  "R TRACKPAD: pinch must zoom time only; Shift + pinch time and height")
            check(Trackpad.scrollZooms(.alternate) && !Trackpad.scrollZooms(.command) && !Trackpad.scrollZooms([]),
                  "R TRACKPAD: ⌥-scroll zooms; ⌘-scroll is the axis swap, not a zoom")
            check(Trackpad.opensMenu(buttons: .secondary, modifiers: []) && Trackpad.opensMenu(buttons: .primary, modifiers: .control)
                  && !Trackpad.opensMenu(buttons: .primary, modifiers: []) && !Trackpad.opensMenu(buttons: .primary, modifiers: .shift),
                  "R TRACKPAD: secondary click and Control-click must open menus, a plain click must not")
            let sw = ScrollAxisLock.swapped(start: CGPoint(x: 100, y: 50), travel: CGPoint(x: 0, y: -40), axis: .vertical,
                                            minOffset: .zero, maxOffset: CGPoint(x: 1000, y: 200))
            let edge = ScrollAxisLock.swapped(start: CGPoint(x: 10, y: 50), travel: CGPoint(x: 0, y: 40), axis: .vertical,
                                              minOffset: .zero, maxOffset: CGPoint(x: 1000, y: 200))
            check(sw == CGPoint(x: 140, y: 50) && edge == CGPoint(x: 0, y: 50),
                  "R TRACKPAD: the mixer's Command-swipe must move the strips sideways, inside the content")
            check(HorizontalMouseWheel.offset(100, travel: -24, minimum: 0, maximum: 300) == 124
                  && HorizontalMouseWheel.offset(5, travel: 30, minimum: 0, maximum: 300) == 0
                  && HorizontalMouseWheel.offset(295, travel: -30, minimum: 0, maximum: 300) == 300,
                  "R CAROUSEL: each mouse-wheel notch scrolls horizontally and stays inside the row")
            // Automation points: group move keeps its shape inside the range, draw replaces what it crosses.
            let p1 = AutomationPoint(beat: 1, value: 0.2), p2 = AutomationPoint(beat: 3, value: 0.9)
            let mv = AutomationEdit.moved([p1, p2], dBeat: -5, dValue: 0.5, range: 0...1)
            check(mv.count == 2 && abs(mv[0].beat - 0) < 1e-9 && abs(mv[1].beat - 2) < 1e-9 && abs(mv[1].value - 1) < 1e-9 && abs(mv[0].value - 0.3) < 1e-9
                  && mv[0].id == p1.id, "R TRACKPAD: a group of automation points must move as one, kept in range")
            let drawn = AutomationEdit.draw([p1, p2, AutomationPoint(beat: 6, value: 0.5)], from: 0.5, to: 4, value: 0.4)
            check(drawn.count == 2 && drawn.contains { $0.beat == 6 } && drawn.contains { abs($0.beat - 4) < 1e-9 && abs($0.value - 0.4) < 1e-9 },
                  "R TRACKPAD: drawing automation must replace the points it crosses")
            // R AUTOMATION CURVE: bendable bezier segments, drawn and played the same way.
            for c in AutomationCurveSelfTest.failures() { check(false, "R AUTOMATION CURVE: " + c) }
            // R AUTOMATION SELECT: Pointer selects and drag-selects, only the Pencil adds, draws and removes.
            for c in AutomationSelectSelfTest.failures() { check(false, "R AUTOMATION SELECT: " + c) }
            // Click / Shift-click / ⌥-drag copy / Delete on a real lane.
            s.addTrack(kind: .midi)
            let at = s.project.tracks[s.project.tracks.count - 1].id
            s.addAutomationPoint(trackID: at, target: .volume, beat: 1, value: -6)
            s.addAutomationPoint(trackID: at, target: .volume, beat: 2, value: -3)
            let lanePts = s.project.track(at)?.lane(for: .volume)?.sorted ?? []
            if lanePts.count == 2 {
                s.selectAutomationPoint(lanePts[0].id, extend: false)
                s.selectAutomationPoint(lanePts[1].id, extend: true)
                check(s.selectedAutomationPoints == Set(lanePts.map(\.id)), "R TRACKPAD: Shift-click must add an automation point to the selection")
                s.selectAutomationPoint(lanePts[1].id, extend: true)
                check(s.selectedAutomationPoints == [lanePts[0].id], "R TRACKPAD: Shift-click on a selected point must take it out")
                s.copyAutomationPoints(trackID: at, target: .volume, originals: lanePts, dBeat: 4, dValue: 0)
                let after = s.project.track(at)?.lane(for: .volume)?.points ?? []
                check(after.count == 4 && s.selectedAutomationPoints.count == 2 && !s.selectedAutomationPoints.contains(lanePts[0].id),
                      "R TRACKPAD: ⌥-drag must copy automation points (originals stay) and select the copies")
                s.selectedNoteIDs = []
                s.deleteSelection(atBeat: 0)
                check((s.project.track(at)?.lane(for: .volume)?.points.count ?? 0) == 2 && s.selectedAutomationPoints.isEmpty,
                      "R TRACKPAD: Delete must remove the selected automation points")
                s.selectedRegionID = UUID()
                s.selectAutomationPoint(lanePts[0].id, extend: false)
                check(s.selectedRegionID == nil, "R TRACKPAD: picking an automation point must end the region selection")
                s.selectedAutomationPoints = []
                // A handle drag bends the segment on the real lane, one undo step takes it back.
                s.setAutomationCurve(trackID: at, target: .volume, pointID: lanePts[0].id, curve: 0.7, commit: true)
                let bentLane = s.project.track(at)?.lane(for: .volume)
                check(bentLane?.points.first(where: { $0.id == lanePts[0].id })?.curve == 0.7
                      && abs((bentLane?.value(atBeat: 1.5) ?? 0) - AutomationCurve.value(from: -6, to: -3, at: 0.5, curve: 0.7)) < 1e-9,
                      "R AUTOMATION CURVE: bending a segment must change what the lane plays")
                s.undo()
                check(s.project.track(at)?.lane(for: .volume)?.points.first(where: { $0.id == lanePts[0].id })?.curve == 0,
                      "R AUTOMATION CURVE: Undo straightens the segment again")
            } else {
                check(false, "R TRACKPAD: two automation points must be added")
            }
            // Shift-click mixer strips: a range of tracks.
            s.addTrack(kind: .audio)
            let ids = s.project.tracks.suffix(2).map(\.id)
            s.shiftHeld = false
            s.clickStrip(ids[0])
            s.shiftHeld = true
            s.clickStrip(ids[1])
            s.shiftHeld = false
            check(s.isTrackSelected(ids[0]) && s.isTrackSelected(ids[1]), "R TRACKPAD: Shift-click on mixer strips must select several tracks")
            s.clickStrip(ids[0])
            check(s.selectedTrackIDs.isEmpty && s.selectedChannelID == ids[0], "R TRACKPAD: a plain strip click must select that track alone")
            // ⌥-drag in the rack: a copy with its settings on another slot, the original kept.
            s.loadEffect(typeID: "danger.trim", channelID: at, into: 0)
            if let orig = s.project.track(at)?.rack.slots[0] {
                s.setParameter(instance: orig.instanceID, TrimProcessor.P.input, value: 4)
                s.copyEffectSlot(channelID: at, from: 0, to: 2, midi: false)
                let c = s.project.track(at)?.rack.slots[2], o = s.project.track(at)?.rack.slots[0]
                check(c != nil && o?.instanceID == orig.instanceID && c?.instanceID != orig.instanceID
                      && c?.parameters[TrimProcessor.P.input] == 4, "R TRACKPAD: ⌥-drag in the rack must copy the plug-in with its settings")
            } else {
                check(false, "R TRACKPAD: TRIM must load for the rack copy check")
            }
        }

        // Copy / Paste a plug-in or a send onto another track (Quick Track Copy · Paste).
        do {
            s.addTrack(kind: .midi); s.addTrack(kind: .midi)
            let a = s.project.tracks[s.project.tracks.count - 2].id, b = s.project.tracks[s.project.tracks.count - 1].id
            s.loadEffect(typeID: "danger.trim", channelID: a, into: 0)
            s.loadMidiEffect(.internalModule(typeID: ArpModule.descriptor.typeID), channelID: a, into: nil)
            let fxA = s.project.track(a)?.rack.slots[0]
            if let fxA { s.setParameter(instance: fxA.instanceID, TrimProcessor.P.input, value: 6) }
            s.setBypass(channelID: a, at: 0, true)
            s.copyAudioEffect(channelID: a, at: 0)
            check(s.canPaste(.audioEffect) && !s.canPaste(.midiEffect), "R FX PASTE: a copied Audio FX must paste only into Audio FX")
            check(!s.pasteMidiEffect(channelID: b, at: nil) && s.project.track(b)?.midiRack.loadedCount == 0, "R FX PASTE: an Audio FX must never paste into MIDI FX")
            s.pasteAudioEffect(channelID: b, at: 3)
            let pasted = s.project.track(b)?.rack.slots[3]
            check(pasted?.source == fxA?.source && pasted?.parameters[TrimProcessor.P.input] == 6 && pasted?.bypassed == true && pasted?.instanceID != fxA?.instanceID,
                  "R FX PASTE: a pasted Audio FX must keep the plug-in and its settings as a new instance")
            if let pasted { s.setParameter(instance: pasted.instanceID, TrimProcessor.P.input, value: -3) }
            check(s.project.track(a)?.rack.slots[0]?.parameters[TrimProcessor.P.input] == 6, "R FX PASTE: the copy and the original must not share settings")
            s.copyMidiEffect(channelID: a, at: 0)
            check(!s.pasteAudioEffect(channelID: b, at: nil) && s.project.track(b)?.rack.loadedCount == 1, "R FX PASTE: a MIDI FX must never paste into Audio FX")
            s.pasteMidiEffect(channelID: b, at: nil)
            check(s.project.track(b)?.midiRack.slots[0]?.source == s.project.track(a)?.midiRack.slots[0]?.source
                  && s.project.track(b)?.midiRack.slots[0]?.instanceID != s.project.track(a)?.midiRack.slots[0]?.instanceID,
                  "R FX PASTE: a copied MIDI FX must paste into the other track's MIDI FX as a new instance")
            // Sends: the aux, level and mode travel together.
            while s.project.buses.count < 2 { s.addSendBus(name: "AUX") }
            s.assignSend(a, slot: nil, toBus: 1)
            s.setSend(a, index: 1, level: 0.4)
            s.setSendMode(a, index: 1, .postFader)
            s.copySend(channelID: a, slot: 0)
            check(s.canPasteSend && !s.canPaste(.audioEffect), "R FX PASTE: a copied send must paste only onto a send")
            s.pasteSend(channelID: b, slot: nil)
            let tb = s.project.track(b)
            check(tb?.sendSlots == [1] && tb?.sendLevels[1] == 0.4 && tb?.sendMode(1) == .postFader, "R FX PASTE: a pasted send must keep its aux, level and mode")
            s.pasteSend(channelID: b, slot: nil)
            check(s.project.track(b)?.sendSlots == [1], "R FX PASTE: pasting a send twice must not make two sends to one aux")
        }
    }
}

extension AudioEngine {
    /// Self-test: where the transport is (read after an offline render; main thread).
    var offlinePositionFrames: Int64 { transportPositionForTests }
    /// Offline helper for the self-test: render `frames` through the current pending
    /// snapshot without an audio device and return the peak after `measureFrom`.
    func offlinePeak(frames: Int, measureFrom: Int = 4096) -> Float {
        let l = SampleBuffer(capacity: frames)
        let r = SampleBuffer(capacity: frames)
        renderOffline(frames: frames, outL: l.pointer, outR: r.pointer)
        var peak: Float = 0
        for i in min(measureFrom, frames - 1)..<frames {
            peak = max(peak, abs(l.pointer[i]), abs(r.pointer[i]))
        }
        return peak
    }
}

// MARK: - Kit plug-ins in the catalog

extension SelfTest {
    /// Every kit plug-in is listed once, opens, saves and restores, and the effects are regular
    /// Audio FX (Quick Track slots, own window), never 500-series.
    @MainActor static func kitRegistryRegressions(_ check: (Bool, String) -> Void) {
        let defs = KitEffects.all + KitInstruments.all
        let ids = defs.map(\.typeID)
        check(Set(ids).count == ids.count && ids.allSatisfy { id in StockCatalog.all.filter { $0.typeID == id }.count == 1 },
              "R KIT: every kit plug-in is listed once")
        check(KitInstruments.all.count == 3 && KitInstruments.all.allSatisfy { $0.kind == .instrument && $0.makeSynth != nil },
              "R KIT: three active kit instruments and their definitions are instruments")
        check(defs.allSatisfy { d in KitParamCatalog.index(for: d.typeID)?.params.map(\.spec.id) == d.params.map(\.spec.id) }
              && KitParamCatalog.allCount == defs.count,
              "R KIT: the host's controls know every kit plug-in's parameters (Engine/StockStateWriter.swift)")
        if let spread = StudioFXSuite.all.first(where: { $0.stereoField }),
           let processor = KitInstance(spread).processor, let field = processor.stereoField {
            let scope = StereoFieldScopeView(ring: field)
            scope.frame = CGRect(x: 0, y: 0, width: 480, height: 300)
            scope.layoutIfNeeded()
            let rebuilds = scope.layoutRebuildCount
            scope.setNeedsLayout()
            scope.layoutIfNeeded()
            check(rebuilds > 0 && scope.layoutRebuildCount == rebuilds,
                  "R STEREO FIELD: an unchanged layout must not clear the live vectorscope picture")
            let frames = 64
            processor.prepare(sampleRate: 48_000, maximumFrames: frames)
            let slot = SlotNode(instanceID: UUID(), processor: processor, correlated: true, maximumFrames: frames)
            slot.configureSmoothing(sampleRate: 48_000)
            slot.setBypassed(true)
            slot.inCircuit.snap()
            var left = [Float](repeating: 0.4, count: frames)
            var right = [Float](repeating: -0.2, count: frames)
            var captured = [Float](repeating: 0, count: 2 * frames)
            var mark = field.written
            field.startWatching()
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in
                    slot.process(StereoBlock(left: l.baseAddress!, right: r.baseAddress!, frames: frames))
                }
            }
            let count = captured.withUnsafeMutableBufferPointer {
                field.copyNew(since: &mark, into: $0.baseAddress!, maxPairs: frames)
            }
            field.stopWatching()
            check(count == frames && captured[0] == left[0] && captured[1] == right[0] && captured[0] != 0,
                  "R STEREO FIELD: all modes receive the actual slot output, even during bypass")
        } else {
            check(false, "R STEREO FIELD: Stereo Spread must provide a slot output feed")
        }
        let studio = StudioFXSuite.all + VintageEQStock.all
        check(studio.count == 31
              && Set(studio.map(\.typeID)).count == 31
              && [KitEffects.levelMeter, KitEffects.exciter, KitEffects.chorus].allSatisfy { !Rack.isSeries500(.internalModule(typeID: $0.typeID)) },
              "R STOCK: 31 additional screenshot stock effects plus the original three are independent of Efx Rack")
        for d in studio {
            let src = PluginSource.internalModule(typeID: d.typeID)
            check(StockCatalog.descriptor(for: d.typeID) != nil
                  && !Rack.isSeries500(src) && d.kind == .audioEffect && d.makeEffect != nil
                  && Session.opensWindowOnLoad(src),
                  "R STOCK: \(d.name) opens a dedicated stock Audio FX window")
        }
        for d in KitEffects.all {
            let src = PluginSource.internalModule(typeID: d.typeID)
            check(d.kind == .audioEffect && !Rack.isSeries500(src) && Rack.zone(for: src) == .quick && Session.opensWindowOnLoad(src),
                  "R KIT: \(d.name) is a regular Audio FX, never 500-series")
        }
        for d in defs {
            // Every control on the face names a real parameter.
            for section in d.sections {
                for c in section.controls {
                    let id: String
                    switch c {
                    case .knob(let x), .big(let x), .keys(let x), .stepKnob(let x), .toggle(let x): id = x
                    }
                    check(d.lookup(id) != nil, "R KIT: \(d.name) control \(id) is a parameter")
                }
            }
            // Save → restore keeps every value.
            let a = KitInstance(d)
            var moved = d.defaults
            for i in moved.indices where d.params[i].automatable {
                let s = d.params[i].spec
                moved[i] = s.clamped(s.minimum + (s.maximum - s.minimum) * 0.37)
            }
            a.model.setMany("test") { v, _ in v = moved }
            let b = KitInstance(d)
            if let data = a.stateData() { b.restore(data) }
            check(b.model.values == a.model.values, "R KIT: \(d.name) restores what it saved")
            check(d.descriptor.automation?.specs(nil).isEmpty == false, "R KIT: \(d.name) has automatable parameters")
        }
    }
}
