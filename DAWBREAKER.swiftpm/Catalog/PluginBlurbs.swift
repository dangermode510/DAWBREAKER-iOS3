// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - What each plug-in does, in plain words
//
// The line under a plug-in's name wherever an Audio FX or MIDI FX is added (the Audio FX
// carousel, the MIDI FX menu, the plug-in lists): what it does to the sound or the notes,
// not how it is built. The catalog subtitles stay for search and for the faces.
//
// Every Danger Audio Audio FX that goes in a track's Audio FX, and every MIDI FX, has one
// (self-test R PLUGIN BLURBS, tools/pluginblurbs/check.sh). Each fits three short lines on a
// carousel tile: at most `maxLength` characters.
//
// Other developers' Audio Units carry no description; their line is the tags the maker gave
// the Audio Unit ("Delay · Reverb"), or the developer's name when it has none.

enum PluginBlurb {
    /// The longest line: three lines of 10 pt in a 112 pt tile.
    static let maxLength = 54

    /// The plain description of a Danger Audio plug-in, nil when it has none.
    static func text(_ typeID: String?) -> String? {
        guard let typeID else { return nil }
        return table[typeID]
    }

    /// The line for an Audio Unit from another developer: the maker's own tags, minus the
    /// ones every effect has, or nil when it has none.
    static func tags(_ names: [String]) -> String? {
        let generic: Set<String> = ["effect", "effects", "audio effect", "audio effects", "midi", "midi effect",
                                    "midi effects", "midi processor", "music effect", "instrument", "instruments", "audio unit"]
        var seen = Set<String>()
        let kept = names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { tag in
            let key = tag.lowercased()
            guard !tag.isEmpty, !generic.contains(key), !seen.contains(key) else { return false }
            seen.insert(key)
            return true
        }
        return kept.isEmpty ? nil : kept.prefix(3).joined(separator: " · ")
    }

    static let table: [String: String] = [
        // EQ
        "danger.prismeq": "Shape the tone: boost or cut any frequency",
        "danger.truephase": "Clean tone shaping that keeps the timing exact",
        "danger.mirror": "Makes your track sound like a reference song",
        "danger.defuse": "Tames harsh ringing frequencies as they happen",
        "danger.studiotubeeq": "Warm tube tone: big lows and silky highs",
        "danger.studiographiceq": "Ten sliders to boost or cut set bands",
        "danger.studioconsoleeq": "Thick, punchy mixing-desk tone",
        // Dynamics
        "danger.quadpress": "Evens out lows, mids and highs on their own",
        "danger.finisher": "Makes a whole song loud, clear and wide",
        "danger.impact": "More or less punch and tail on hits",
        "danger.spectralpress": "Smooths a sound by taming whatever pokes out",
        "danger.opto": "Smooth, gentle leveling for vocals and bass",
        "danger.optical": "Tube optical compression with a linkable bus",
        "danger.fet": "Fast, aggressive squash for punch and grit",
        "danger.vca": "Tight, clean control of loud peaks",
        "danger.redcomp": "Glues a mix or a bus together",
        "danger.buscomp": "Glues drums or a whole mix together",
        "danger.studioadaptivelimiter": "Makes it louder without going over the top",
        "danger.studiocompressor": "Evens out loud and quiet parts",
        "danger.studiodeesser": "Softens sharp S and T sounds on vocals",
        "danger.studioenveloper": "More or less attack and tail on each hit",
        "danger.studioexpander": "Makes quiet parts quieter for more contrast",
        "danger.studiolimiter": "Stops peaks going over a set level",
        "danger.studiomultipressor": "Evens out lows, mids and highs on their own",
        "danger.studionoisegate": "Mutes the track between notes to cut noise",
        // Distortion and saturation
        "danger.redclip": "Shaves off peaks for a louder, harder sound",
        "danger.mangle": "Dirt, filter, squash and thump in one go",
        "danger.supersampler": "Lo-fi grit: crunchy bits, filters, drive",
        "danger.stockexciter": "Adds sparkle and presence to dull sounds",
        "danger.scorch": "Warmth or fuzz on lows, mids and highs apart",
        "danger.studiobitcrusher": "Crunchy, lo-fi digital grit",
        "danger.studiocolorglow": "Gentle warmth and color",
        "danger.studioclipdistortion": "Clipped, edgy distortion",
        "danger.studiodistortion": "Classic dirty, driven sound",
        "danger.studiodistortionplus": "Heavy, modern digital distortion",
        "danger.studiooverdrive": "Warm, crunchy drive",
        "danger.studiophasedistortion": "Metallic, buzzy harmonics",
        // Reverb and delay
        "danger.halo": "Puts the sound in a room, hall or space",
        "danger.afterlife": "Dreamy reverbs: shimmer, reverse, freeze",
        "danger.tapgrid": "Echoes in patterns, each with its own tone",
        "danger.studioecho": "Repeats the sound in time with the song",
        "danger.studiostereodelay": "Separate echoes on the left and right",
        "danger.studiotapedelay": "Warm, wobbly echoes like old tape",
        "danger.studiodelaydesigner": "Build your own echo patterns, up to 26",
        "danger.studiosampledelay": "Nudges left or right by a few samples",
        // Modulation
        "danger.dust": "Turns the sound into clouds of tiny grains",
        "danger.fracture": "Glitches: stutters, reverse, tape stops",
        "danger.memory": "Old tape or radio wear: wobble, crackle",
        "danger.pulsecurve": "Draw rhythmic movement in volume, pan, filter",
        "danger.motionpad": "Hold the pad to play filter, echo or stutter",
        "danger.timebomb": "Repeat, reverse, slow down and chop in time",
        "danger.stockchorus": "Thickens and widens with a soft shimmer",
        "danger.stockflanger": "Swooshing, jet-plane sweep",
        "danger.stockphaser": "Swirling, watery sweep",
        "danger.stockensemble": "Lush, wide doubling of many voices",
        "danger.scanner": "Organ-style wobble and chorus",
        "danger.detonator": "Filter, drive, pan and gate steps to the beat",
        // Pitch
        "danger.downshift": "Plays the audio at half or quarter speed",
        "danger.pitchline": "Puts singing in tune, live or note by note",
        "danger.vocalformant": "Reshapes a voice bigger, smaller, darker or brighter",
        "danger.phantom": "Freezes a moment into a held, ghostly pad",
        "danger.shapeshift": "Changes a voice: pitch, character, harmonies",
        "danger.bunker": "Adds an octave below for deeper bass",
        "danger.swingshift": "Adds swing to straight audio",
        // Filter
        "danger.resonance": "Makes any sound ring out in musical notes",
        "danger.shrapnel": "Cuts the quiet parts of every frequency",
        "danger.wiretap": "Makes a synth talk with your voice",
        // Imaging
        "danger.blastradius": "Widens or narrows lows, mids and highs",
        "danger.studiodirectionmixer": "Moves or narrows the stereo image",
        "danger.studiostereospread": "Makes the sound wider",
        // Metering
        "danger.levelmeter": "Shows how loud it is and if it clips",
        "danger.lufsmeter": "Shows loudness the way streaming services do",
        "danger.studiotuner": "Shows if the note is in tune",
        "danger.studiobpmcounter": "Listens and tells you the tempo",
        "danger.studiocorrelation": "Shows if the mix will hold up in mono",
        // Channel strip and utility
        "danger.consoleechannel": "A whole mixing-desk channel: EQ, comp, gate",
        "danger.series500": "Eight slots for 500-series effects modules",
        "danger.offset": "Fixes timing or phase between left and right",
        "danger.spaces": "Checks how your mix translates to rooms and speakers",
        "danger.lockstep": "Lines a track up in time with another",
        "danger.hush": "Removes background noise and room sound",
        "danger.miccheck": "Makes a take sound like 74 other microphones",
        "danger.outpost": "Sends the track out to outboard gear and back",
        "danger.studiogain": "Volume, pan, phase and mono switches",
        "danger.studiotestoscillator": "Makes a test tone for checking levels",
        "danger.studioio": "Sends the track out to outboard gear and back",
        // MIDI FX
        "danger.arpstock": "Plays held notes one after another, in time",
        "danger.chord": "One key plays a whole chord",
        "danger.control": "Moves a synth setting up and down on its own",
        "danger.repeat": "Repeats notes for rolls and stutters",
        "danger.groove": "Loosens timing and velocity to feel played",
        "danger.keymap": "Shifts notes up or down and keeps them in key",
        "danger.velocity": "Makes notes play softer, harder or more even",
        "danger.remap": "Turns one knob or pedal into another",
    ]
}
