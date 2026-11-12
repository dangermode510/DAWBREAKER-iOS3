// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - 500-series factory presets: DELAY, REVERB, IMAGING (Catalog/ModuleFactoryPresets.swift has the rules)
//
// The delays and reverbs without a MIX knob add their wet signal on top of the dry one, so
// their "mix" is the rack slot's Dry/Wet (inserts sit around 15 … 45 %). Only modules with their
// own MIX (TAPE ECHO, SPACE, PLATE, SPRING) can go fully wet, so only they have "Send" presets
// for an aux track fed by sends.

extension ModuleFactoryPresets {
    static let space: [StockFactoryPreset] = digitalDelay + reverse + tapeEcho + ambience + converoom + direct + gatedReverb
        + hallReverb + inverse + roomReverb + studioSpace + plate + spring + imager

    // DIGITAL DELAY: times in ms (500 ms = a quarter note at 120 BPM), FEEDBACK 0 … 10.
    static let digitalDelay = module("danger.digidelay", "dd", [
        p("Vocals", "Vocal Slapback", ["timel": 110, "timer": 125, "feedback": 0.5, "width": 40, "lowcut": 150, "highcut": 6000, "mix": 30]),
        p("Vocals", "Quarter Echo (120 BPM)", ["timel": 500, "timer": 500, "feedback": 3, "width": 30, "lowcut": 200, "highcut": 5000, "mix": 22]),
        p("Vocals", "Ping Pong Dotted (120 BPM)", ["timel": 375, "timer": 750, "feedback": 3.5, "width": 100, "lowcut": 250, "highcut": 6000, "mix": 25]),
        p("Guitar", "Wide Doubler", ["timel": 20, "timer": 29, "feedback": 0, "width": 100, "lowcut": 100, "highcut": 12000, "mix": 45]),
        p("Guitar", "Dark Repeats", ["timel": 450, "timer": 600, "feedback": 5, "width": 60, "lowcut": 150, "highcut": 2500, "mix": 30]),
        p("Keys & Synths", "Ambient Wash", ["timel": 700, "timer": 1050, "feedback": 7, "width": 100, "lowcut": 300, "highcut": 4000, "mix": 30]),
    ])

    // REVERSE: TIME 1/32 … 1/2 at the song's tempo, FREEZE holds the window.
    static let reverse = module("danger.reverse", "rv", [
        p("Vocals", "Reverse Vocal Swell", ["time": 3, "feedback": 25, "window": 90, "crossfade": 30, "tone": -2]),
        p("Guitar", "Backwards Guitar", ["time": 2, "feedback": 40, "window": 95, "crossfade": 25, "tone": 0]),
        p("Keys & Synths", "Half-Note Bloom", ["time": 4, "feedback": 50, "window": 90, "crossfade": 40, "tone": -3]),
        p("Drums", "Reverse Snare Tail", ["time": 2, "feedback": 10, "window": 70, "crossfade": 20, "tone": 2]),
        p("Creative", "Stutter Rewind", ["time": 0, "feedback": 60, "window": 60, "crossfade": 10, "tone": 0]),
    ])

    // TAPE ECHO: own MIX. SYNC picks a note value (FREE uses TIME).
    static let tapeEcho = module("danger.tapeecho", "tape", ownMix: true, [
        p("Vocals", "Tape Slap", ["sync": 0, "time": 120, "feedback": 10, "wow": 20, "drive": 3, "mix": 25]),
        p("Vocals", "Eighth Note Echo", ["sync": 5, "feedback": 35, "wow": 20, "drive": 3, "mix": 22]),
        p("Guitar", "Dotted Eighth Rhythm", ["sync": 6, "feedback": 40, "wow": 15, "drive": 4, "mix": 30]),
        p("Keys & Synths", "Quarter Warm Repeats", ["sync": 8, "feedback": 50, "wow": 30, "drive": 4, "mix": 25]),
        p("Creative", "Dub Runaway", ["sync": 8, "feedback": 95, "wow": 45, "drive": 7, "mix": 40]),
        p("Creative", "Warped Space Echo", ["sync": 0, "time": 600, "feedback": 70, "wow": 80, "drive": 5, "mix": 35]),
        p("Sends", "Send · Tape Echo", ["sync": 8, "feedback": 45, "wow": 25, "drive": 3, "mix": 100]),
    ])

    // AMBIENCE: short room ambience, EARLY or TAIL weighted.
    static let ambience = module("danger.ambience", "am", [
        p("Vocals", "Vocal Ambience", ["size": 30, "decay": 0.6, "predelay": 10, "diffusion": 70, "damping": 50, "width": 80, "mode": 1, "mix": 25]),
        p("Drums", "Drum Air", ["size": 40, "decay": 0.5, "predelay": 0, "diffusion": 80, "damping": 40, "width": 100, "mode": 0, "mix": 30]),
        p("Guitar", "Guitar Room Air", ["size": 45, "decay": 0.8, "predelay": 5, "diffusion": 70, "damping": 45, "width": 90, "mode": 1, "mix": 25]),
        p("Keys & Synths", "Small Wood Room", ["size": 25, "decay": 0.4, "predelay": 2, "diffusion": 60, "damping": 60, "width": 70, "mode": 0, "mix": 30]),
        p("Podcast & Voice", "Studio Voice Air", ["size": 20, "decay": 0.3, "predelay": 0, "diffusion": 70, "damping": 70, "width": 60, "mode": 0, "mix": 15]),
    ])

    // CONVEROOM: ROOM small room / large hall / chamber / plate / church / studio A / arena / vocal booth.
    static let converoom = module("danger.converoom", "cr", [
        p("Vocals", "Vocal Chamber", ["room": 2, "size": 1, "predelay": 25, "decay": 2, "lowcut": 150, "highcut": 12000, "mix": 25]),
        p("Vocals", "Vocal Booth Tight", ["room": 7, "size": 1, "predelay": 0, "decay": 0.4, "lowcut": 100, "highcut": 14000, "mix": 20]),
        p("Drums", "Studio Live Room", ["room": 5, "size": 1, "predelay": 5, "decay": 1, "lowcut": 60, "highcut": 13000, "mix": 30]),
        p("Keys & Synths", "Concert Hall Piano", ["room": 1, "size": 1.2, "predelay": 20, "decay": 2.5, "lowcut": 80, "highcut": 11000, "mix": 30]),
        p("Keys & Synths", "Church Pad", ["room": 4, "size": 2, "predelay": 30, "decay": 6, "lowcut": 120, "highcut": 9000, "mix": 35]),
        p("Guitar", "Small Room Guitar", ["room": 0, "size": 1, "predelay": 8, "decay": 0.8, "lowcut": 100, "highcut": 12000, "mix": 25]),
    ])

    // DIRECT: early reflections from two walls, no tail.
    static let direct = module("danger.direct", "di", [
        p("Vocals", "Vocal Depth", ["delayl": 9, "delayr": 14, "levell": -10, "levelr": -10, "diffusion": 50, "width": 70]),
        p("Guitar", "Wide Mono Guitar", ["delayl": 0, "delayr": 22, "levell": -60, "levelr": -3, "diffusion": 20, "width": 100]),
        p("Drums", "Close Walls", ["delayl": 6, "delayr": 9, "levell": -8, "levelr": -8, "diffusion": 60, "width": 80]),
        p("Keys & Synths", "Stereo Spread", ["delayl": 15, "delayr": 23, "levell": -6, "levelr": -6, "diffusion": 30, "width": 100]),
        p("Creative", "Hollow Polarity", ["delayl": 3, "delayr": 5, "levell": -4, "levelr": -4, "diffusion": 10, "width": 80, "polarity": 1]),
    ])

    // GATED REVERB: a room cut off by a gate on the dry signal.
    static let gatedReverb = module("danger.gatedreverb", "gr", [
        p("Drums", "Eighties Snare", ["size": 1.5, "gatetime": 30, "predelay": 5, "threshold": -30, "hold": 180, "release": 60, "mix": 55]),
        p("Drums", "Short Gated Room", ["size": 0.8, "gatetime": 20, "predelay": 0, "threshold": -32, "hold": 90, "release": 40, "mix": 40]),
        p("Drums", "Huge Tom Gate", ["size": 3, "gatetime": 40, "predelay": 10, "threshold": -28, "hold": 300, "release": 100, "mix": 50]),
        p("Drums", "Kick Thud Room", ["size": 1, "gatetime": 25, "predelay": 0, "threshold": -26, "hold": 70, "release": 40, "mix": 30]),
        p("Creative", "Reverse Gate", ["size": 2, "gatetime": 50, "predelay": 0, "threshold": -30, "hold": 250, "release": 80, "reverse": 1, "mix": 45]),
    ])

    // HALL REVERB: OUTPUT 70 % is unity level.
    static let hallReverb = module("danger.hallreverb", "hr", [
        p("Vocals", "Vocal Hall", ["size": 60, "decay": 45, "predelay": 30, "diffusion": 80, "lowdecay": 40, "highdamp": 50, "width": 90, "mix": 25]),
        p("Vocals", "Ballad Hall", ["size": 75, "decay": 65, "predelay": 40, "diffusion": 85, "lowdecay": 45, "highdamp": 40, "width": 100, "mix": 30]),
        p("Keys & Synths", "Concert Hall", ["size": 80, "decay": 60, "predelay": 20, "diffusion": 85, "lowdecay": 55, "highdamp": 45, "width": 100, "mix": 30]),
        p("Keys & Synths", "Infinite Pad", ["size": 95, "decay": 95, "predelay": 10, "diffusion": 90, "lowdecay": 50, "highdamp": 55, "width": 100, "mix": 45]),
        p("Guitar", "Ambient Guitar Hall", ["size": 85, "decay": 75, "predelay": 25, "diffusion": 85, "lowdecay": 40, "highdamp": 45, "width": 100, "mix": 35]),
        p("Drums", "Dark Drum Hall", ["size": 55, "decay": 35, "predelay": 10, "diffusion": 75, "lowdecay": 30, "highdamp": 70, "width": 90, "mix": 18]),
    ])

    // INVERSE: reverse reverb, the swell comes in before the note.
    static let inverse = module("danger.inverse", "iv", [
        p("Vocals", "Vocal Pre-Swell", ["rise": 400, "tail": 1.5, "size": 100, "highcut": 8000, "width": 100, "mix": 30]),
        p("Drums", "Reverse Snare", ["rise": 250, "tail": 1, "size": 80, "highcut": 10000, "width": 100, "mix": 40]),
        p("Keys & Synths", "Backward Bloom", ["rise": 800, "tail": 3, "size": 150, "highcut": 7000, "width": 150, "modon": 1, "mod": 30, "mix": 40]),
        p("Guitar", "Swell Guitar", ["rise": 600, "tail": 2, "size": 120, "highcut": 9000, "width": 120, "mix": 35]),
        p("Creative", "Ghost Rise", ["rise": 1500, "tail": 6, "size": 200, "highcut": 5000, "width": 200, "dampon": 1, "damp": 60, "mix": 50]),
    ])

    // ROOM REVERB: ROOM A (small) / B (medium) / C (large).
    static let roomReverb = module("danger.roomreverb", "rr", [
        p("Drums", "Drum Room", ["room": 1, "size": 45, "decay": 35, "predelay": 5, "diffusion": 75, "early": 2, "highdamp": 40, "width": 100, "mix": 30]),
        p("Drums", "Tight Snare Room", ["room": 0, "size": 25, "decay": 20, "predelay": 0, "diffusion": 70, "early": 3, "highdamp": 35, "width": 90, "mix": 28]),
        p("Vocals", "Vocal Room", ["room": 1, "size": 35, "decay": 30, "predelay": 15, "diffusion": 70, "early": 0, "highdamp": 50, "width": 80, "mix": 22]),
        p("Guitar", "Live Amp Room", ["room": 1, "size": 50, "decay": 40, "predelay": 8, "diffusion": 70, "early": 2, "highdamp": 45, "width": 100, "mix": 25]),
        p("Keys & Synths", "Large Wood Room", ["room": 2, "size": 70, "decay": 55, "predelay": 12, "diffusion": 80, "early": 0, "highdamp": 40, "width": 100, "mix": 28]),
    ])

    // SPACE: studio reverb with its own MIX. TYPE room / hall / plate.
    static let studioSpace = module("danger.space", "space", ownMix: true, [
        p("Vocals", "Vocal Plate Space", ["type": 2, "size": 5, "decay": 4.5, "predelay": 25, "damp": 4, "width": 10, "mix": 22]),
        p("Vocals", "Vocal Hall Space", ["type": 1, "size": 7, "decay": 6, "predelay": 35, "damp": 5, "width": 10, "mix": 20]),
        p("Drums", "Drum Room Space", ["type": 0, "size": 4, "decay": 3, "predelay": 5, "damp": 4, "width": 10, "mix": 25]),
        p("Keys & Synths", "Lush Hall Space", ["type": 1, "size": 8, "decay": 7.5, "predelay": 20, "damp": 3, "width": 10, "mix": 30]),
        p("Guitar", "Guitar Plate Space", ["type": 2, "size": 5, "decay": 5, "predelay": 15, "damp": 3.5, "width": 9, "mix": 25]),
        p("Sends", "Send · Hall Space", ["type": 1, "size": 7, "decay": 6.5, "predelay": 25, "damp": 4, "width": 10, "mix": 100]),
    ])

    // PLATE: own MIX 0 … 10. PRE-DELAY 0 … 10.
    static let plate = module("danger.plate", "plate", ownMix: true, [
        p("Vocals", "Bright Vocal Plate", ["decay": 4, "predelay": 2, "damp": 2, "width": 10, "mix": 2.5]),
        p("Vocals", "Long Ballad Plate", ["decay": 7, "predelay": 3, "damp": 3, "width": 10, "mix": 3]),
        p("Drums", "Snare Plate", ["decay": 3.5, "predelay": 0.5, "damp": 2.5, "width": 10, "mix": 3]),
        p("Keys & Synths", "Dark Keys Plate", ["decay": 5, "predelay": 1, "damp": 6, "width": 9, "mix": 2.5]),
        p("Guitar", "Short Guitar Plate", ["decay": 2.5, "predelay": 1, "damp": 3, "width": 8, "mix": 2.5]),
        p("Sends", "Send · Vocal Plate", ["decay": 5, "predelay": 2, "damp": 3, "width": 10, "mix": 10, "output": -6]),
    ])

    // SPRING: own MIX 0 … 10. TANK switches to the longer tank.
    static let spring = module("danger.spring", "spring", ownMix: true, [
        p("Guitar", "Surf Drip", ["tension": 6, "decay": 6, "tone": 6, "mix": 5, "tank": 1]),
        p("Guitar", "Amp Spring", ["tension": 5, "decay": 4, "tone": 5, "mix": 3, "tank": 0]),
        p("Keys & Synths", "Organ Spring", ["tension": 4, "decay": 5, "tone": 4, "mix": 3, "tank": 0]),
        p("Vocals", "Vintage Vocal Spring", ["tension": 5, "decay": 4, "tone": 6, "mix": 2.5, "predelay": 20, "tank": 0]),
        p("Drums", "Dub Snare Spring", ["tension": 7, "decay": 7, "tone": 7, "mix": 4, "tank": 1]),
        p("Sends", "Send · Spring", ["tension": 5, "decay": 6, "tone": 5, "mix": 10, "tank": 1]),
    ])

    // STEREO IMAGER: WIDTH 100 % = as it is, BASS MONO under BASS FREQ.
    static let imager = module("danger.imager", "im", [
        p("Master", "Master Width & Mono Lows", ["width": 110, "bassmono": 1, "bassfreq": 120]),
        p("Master", "Mono Bass Only", ["width": 100, "bassmono": 1, "bassfreq": 100]),
        p("Mix Bus", "Wide Bus", ["width": 130, "bassmono": 1, "bassfreq": 150]),
        p("Keys & Synths", "Extra Wide Pad", ["width": 170, "bassmono": 1, "bassfreq": 200]),
        p("Guitar", "Mono Guitar Widen", ["width": 140, "delay": 10]),
        p("Vocals", "Narrow Backing", ["width": 60]),
        p("Bass", "Bass Center", ["width": 50, "bassmono": 1, "bassfreq": 250]),
    ])
}
