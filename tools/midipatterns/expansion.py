"""The second set of factory patterns: 100 more per genre (40 chord progressions, 25 melodies,
25 basslines, 10 full loops), made from each genre's progression templates.

A template is written in scale degrees so it can sit in any key: 'i:m9 | bVI:maj7 | iv:m9 | V:alt'.
Each chord is <degree>:<quality>[/<bass degree>]; degrees count from the major scale of the tonic
(bIII, bVI, bVII are the minor-key chords), lower case is only for reading. Qualities on a colour
ladder (m7 → m9 → m11, 7 → 9 → 13, maj7 → maj9 → maj7#11 …) are coloured per pattern; 'alt' is a
resolving dominant (7b9, 7#9, 7alt, 7b13, 13b9) and 'sus' a suspended dominant (7sus4, 9sus4, 13sus4).

Variations, all seeded so the build is repeatable: the colour of each chord, which chord the loop
starts on, a turnaround (the dominant of the first chord in the last half bar), two chords to a
bar, and 8-bar forms whose second half re-colours the first and ends on its own cadence. Every
progression is used once in a genre: duplicates (in any key) are skipped.
"""

import random
import zlib

import theory

DEGREE = {"I": 0, "II": 2, "III": 4, "IV": 5, "V": 7, "VI": 9, "VII": 11}

LADDER = {
    "m7": ["m7", "m9", "m11"], "m9": ["m9", "m11", "m7"], "m11": ["m11", "m9"],
    "m": ["m", "m(add9)", "m7"], "maj7": ["maj7", "maj9", "maj7#11"], "maj9": ["maj9", "maj7", "maj9#11"],
    "": ["", "add9", "6"], "add9": ["add9", "", "6"], "6": ["6", "69"], "7": ["7", "9", "13"],
    "9": ["9", "13", "7"], "13": ["13", "9"], "m7b5": ["m7b5", "m9b5"], "m6": ["m6", "m69"],
    "alt": ["7b9", "7#9", "7alt", "7b13", "13b9"], "sus": ["7sus4", "9sus4", "13sus4"],
}

# Per genre: templates (mode, bars[, sub-genre]), comping / bass / melody styles, tempo range,
# voicing, how much colour (0 = keep the written chord mostly, 1 = colour freely) and the words
# the pattern names are made from.
GENRE_RULES = {
    "Trap": dict(
        templates=[("minor", "i:m9 | bVI:maj7 | iv:m9 | V:alt"), ("minor", "i:m(add9) | bVII: | bVI:maj7 | V:sus V:alt"),
                   ("minor", "i:m7 | iv:m9 | bVII:6 | bIII:maj7"), ("minor", "i:m9 | bIII:maj7 | bVII:6 | iv:m11"),
                   ("harmonic minor", "i:m(maj7) | i:m7 | bVI:maj7#11 | V:alt"), ("minor", "i:m11 | v:m7 | bVI:maj9 | bVII:"),
                   ("minor", "bVI:maj7 | bVII:6 | i:m9 | i:m9"), ("phrygian", "i:m9 | bII:maj7 | i:m9 | bII:maj7#11"),
                   ("minor", "i:m7 | bVI:maj7 | bIII:maj7 | bVII:6"), ("minor", "iv:m9 | i:m9 | bVI:maj7 | V:alt")],
        comp=["pad", "pad_roll", "arp_trip", "arp_updown8", "arp_up16"], bass=["trap808", "dark808"],
        melody=[("bell", "harmonic minor"), ("bell", "minor pentatonic"), ("vocal", "minor"), ("arp_trip", "minor"), ("pluck", "minor")],
        bpm=(130, 160), voicing="spread", colour=0.5,
        words=(["Frost", "Velvet", "Midnight", "Marble", "Diamond", "Hollow", "Neon", "Silent", "Golden", "Crystal", "Smoke", "Ice"],
               ["Halo", "Drip", "Skyline", "Avenue", "Mirror", "Comet", "Garden", "Ladder", "Window", "Flight", "Ritual", "Crown"])),
    "R&B": dict(
        templates=[("major", "I:maj9 | iii:m7 VI:alt | ii:m9 | V:sus V:13"), ("major", "I:maj7 | vi:m9 | ii:m11 | V:sus"),
                   ("major", "IV:maj9 | iii:m7 | ii:m9 | I:maj7/V"), ("major", "I:maj9 | I:9 | IV:maj7 | iv:m6"),
                   ("major", "vi:m9 | V:sus | IV:maj7 | iii:m7 VI:alt"), ("major", "ii:m9 | V:13 | iii:m7 | VI:alt"),
                   ("major", "IV:maj7 | V:/IV | iii:m7 | vi:m9"), ("major", "I:maj9 | vi:m9 | ii:m9 | iv:m9 bVII:13"),
                   ("minor", "i:m9 | iv:m9 | bVII:13 | bIII:maj9 V:alt"), ("minor", "i:m11 | bVI:maj9 | ii:m7b5 | V:alt")],
        comp=["keys_ballad", "pad_roll", "gospel", "arp_ballad8", "neo_lazy"], bass=["rnb", "neo"],
        melody=[("vocal", "major"), ("vocal", "major pentatonic"), ("neo", "major"), ("vocal", "minor")],
        bpm=(64, 96), voicing="spread", colour=0.6,
        words=(["Slow", "Silk", "Late", "Soft", "Velvet", "Candle", "Honey", "Satin", "Rose", "Quiet", "Warm", "Faded"],
               ["Lullaby", "Promise", "Letter", "Pillow", "Hours", "Whisper", "Evening", "Glow", "Ride", "Rain", "Sheets", "Message"])),
    "Neo Soul": dict(
        templates=[("dorian", "i:m9 | IV:13 | i:m9 | IV:13 bVII:maj7"), ("dorian", "i:m11 | IV:13 | bIII:maj7#11 | ii:m7 V:alt"),
                   ("major", "ii:m9 | V:13 | I:maj9 | VI:alt"), ("major", "I:maj9 | vii:m7b5 III:alt | vi:m9 | bVI:maj7#11 V:sus"),
                   ("major", "IV:maj9 | iv:m9 | iii:m7 | VI:alt"), ("major", "I:maj7 | bVII:9 | IV:maj7 | bVI:maj7#11"),
                   ("major", "vi:m11 | ii:m9 | V:sus | I:maj7/III"), ("major", "iii:m7 | VI:alt | ii:m9 | bII:7#11"),
                   ("minor", "i:m9 | v:m9 | bVI:maj9 | bII:maj7#11"), ("minor", "i:m11 | iv:m9 | v:m7 | bVI:maj7 bVII:13")],
        comp=["neo_lazy", "pad_roll", "keys_ballad", "arp_ballad8"], bass=["neo", "rnb"],
        melody=[("neo", "dorian"), ("neo", "major pentatonic"), ("jazzhead", "major"), ("vocal", "dorian")],
        bpm=(70, 94), voicing="spread", colour=0.8,
        words=(["Brown", "Sunday", "Incense", "Copper", "Sugar", "Clay", "Amber", "Cotton", "Porch", "Linen", "Cocoa", "Hazel"],
               ["Steam", "Groove", "Kitchen", "Garden", "Stoop", "Records", "Quilt", "Vinyl", "Breeze", "Lamp", "Tea", "Porchlight"])),
    "Pop": dict(
        templates=[("major", "I: | V:/VII | vi:m7 | IV:maj7"), ("major", "vi:m7 | IV:maj7 | I: | V:sus"),
                   ("major", "I:add9 | vi:m7 | IV:maj7 | V:sus V:"), ("major", "IV:maj7 | I:/III | ii:m7 | V:sus"),
                   ("major", "I: | III:7 | vi:m7 | IV: iv:m6"), ("major", "I:add9 | iii:m7 | IV:maj7 | iv:m6"),
                   ("major", "vi:m7 | V: | IV:add9 | I:/III"), ("major", "ii:m7 | IV:maj7 | I:/V | V:sus"),
                   ("minor", "i:m7 | bVI:maj7 | bIII: | bVII:"), ("minor", "i:m(add9) | bVII: | bVI:maj7 | V:sus")],
        comp=["pop_pulse", "pop_sync", "pad_roll", "arp_ballad8"], bass=["pop", "pop_half"],
        melody=[("pop", "major"), ("pop", "major pentatonic"), ("anthem", "major"), ("vocal", "major")],
        bpm=(94, 126), voicing="close", colour=0.3,
        words=(["Bright", "Summer", "Paper", "Golden", "Electric", "Sunday", "Open", "First", "Wild", "Lucky", "Blue", "Simple"],
               ["Daylight", "Hearts", "Postcard", "Highway", "Parade", "Balloon", "Kite", "Snapshot", "Rooftop", "Fireworks", "Carousel", "Horizon"])),
    "Reggaeton": dict(
        templates=[("minor", "i:m7 | bVI:maj7 | bIII: | bVII:"), ("minor", "i:m9 | bVII: | bVI:maj7 | bVII:sus2"),
                   ("minor", "bVI:maj7 | bVII: | i:m7 | i:m7"), ("minor", "i:m7 | iv:m7 | bVII: | bIII:maj7"),
                   ("harmonic minor", "i:m9 | bIII:maj7 | bVII: | V:7"), ("harmonic minor", "i:m | v:m7 | bVI:maj7 | V:alt"),
                   ("minor", "iv:m9 | bVII:6 | bIII:maj9 | bVI:maj7"), ("harmonic minor", "i:m(add9) | bVI:maj7 | iv:m7 | V:sus V:7"),
                   ("minor", "i:m7 | bVI:maj9 | bVII:6 | i:m7"), ("minor", "bIII:maj7 | bVII: | i:m9 | bVI:maj7")],
        comp=["dembow", "pad_roll", "arp_updown8", "pop_sync"], bass=["dembow", "trap808"],
        melody=[("dembow", "minor"), ("dembow", "harmonic minor"), ("latin", "minor pentatonic"), ("vocal", "minor")],
        bpm=(86, 100), voicing="close", colour=0.35,
        words=(["Noche", "Calle", "Luna", "Playa", "Brisa", "Vida", "Ola", "Tarde", "Ciudad", "Llama", "Marea", "Nube"],
               ["Oscura", "Caliente", "Roja", "Dorada", "Azul", "Larga", "Suave", "Loca", "Lenta", "Bonita", "Fina", "Clara"])),
    "Latin": dict(
        templates=[("minor", "i:m7 | iv:m7 | V:7b9 | i:m7", "Salsa"), ("harmonic minor", "ii:m7b5 | V:alt | i:m6 | i:m6", "Salsa"),
                   ("major", "I:6 | V:7 | V:9 | I:6", "Son"), ("major", "IV:maj7 | V:7 | iii:m7 | vi:m7", "Son"),
                   ("major", "I:maj9 | II:9 | ii:m9 | V:13", "Bossa"), ("major", "ii:m9 | V:alt | I:maj9 | VI:alt", "Bossa"),
                   ("major", "iv:m9 | bVII:13 | I:maj7 | I:6", "Bossa"), ("harmonic minor", "i:m9 | ii:m7b5 V:7b9 | i:m6 | IV:9", "Bolero"),
                   ("harmonic minor", "i:m | iv:m | V:7 | i:m", "Bachata"), ("major", "I:6 | IV: | V:7 | I:6", "Cumbia")],
        comp={"Salsa": "montuno", "Son": "montuno", "Bossa": "bossa", "Bolero": "bolero", "Bachata": "arp_bachata", "Cumbia": "cumbia"},
        bass={"Salsa": "tumbao", "Son": "tumbao", "Bossa": "bossa", "Bolero": "bolero", "Bachata": "pop_half", "Cumbia": "cumbia"},
        bpm={"Salsa": (170, 200), "Son": (96, 120), "Bossa": (120, 140), "Bolero": (72, 86), "Bachata": (124, 134), "Cumbia": (88, 100)},
        melody=[("latin", "major"), ("latin", "harmonic minor"), ("vocal", "harmonic minor"), ("pluck", "major")],
        voicing={"Bossa": "rootless"}, colour=0.45,
        words=(["Rio", "Coro", "Mango", "Malecon", "Son", "Barrio", "Ritmo", "Cielo", "Mar", "Puerto", "Camino", "Paseo"],
               ["Azul", "Dorado", "Verde", "Nocturno", "del Sur", "de Oro", "Tranquilo", "Caliente", "Viejo", "Nuevo", "Lindo", "Sereno"])),
    "Amapiano": dict(
        templates=[("minor", "i:m9 | iv:m9 | bVII:13 | bIII:maj9"), ("minor", "i:m11 | bVI:maj9 | bVII:sus | i:m11"),
                   ("minor", "iv:m9 | v:m7 | i:m11 | i:m11"), ("harmonic minor", "i:m9 | ii:m7b5 | V:alt | i:m9"),
                   ("harmonic minor", "bVI:maj9 | V:alt | i:m9 | iv:m11"), ("dorian", "i:m11 | IV:13 | bVII:maj9 | bIII:maj7#11"),
                   ("minor", "i:m9 | bIII:maj9 | iv:m9 | v:m9"), ("major", "ii:m9 | V:13 | I:maj9 | vi:m11"),
                   ("major", "I:maj9 | iii:m7 | vi:m9 | V:sus"), ("harmonic minor", "i:m9 | bVI:maj7#11 | iv:m9 | V:7#9")],
        comp=["amapiano", "pad_roll", "deep_stab"], bass=["log"],
        melody=[("pluck", "minor"), ("pluck", "dorian"), ("vocal", "minor pentatonic"), ("deep", "minor")],
        bpm=(110, 116), voicing="spread", colour=0.7,
        words=(["Kasi", "Taxi", "Shebeen", "Velvet", "Sunset", "Private", "Soft", "Midnight", "Jozi", "Gold", "Quiet", "Sunday"],
               ["Keys", "Log", "Groove", "Lights", "Piano", "Stroll", "Weekend", "Vibe", "Rank", "Corner", "Tale", "Dance"])),
    "South African": dict(
        templates=[("minor", "i:m9 | iv:m11 | bVI:maj9 | v:m7", "Afro house"), ("minor", "i:m7 | bVII:6 | bVI:maj7 | bVII:6", "Afro house"),
                   ("phrygian", "i:m7 | bII:maj7 | i:m7 | bvii:m7", "Gqom"), ("phrygian", "i:m(add9) | i:m(add9) | bII:maj7#11 | i:m7", "Gqom"),
                   ("major", "I:6 | vi:m7 | ii:m9 | V:sus", "Kwaito"), ("major", "I:maj7 | IV:6 | I:maj7 | V:sus", "Kwaito"),
                   ("major", "I:6 | IV:add9 | I:/V | V:7", "Mbaqanga"), ("major", "I: | IV: | I: | V:7", "Mbaqanga"),
                   ("minor", "i:m9 | i:m9 | bVI:maj7#11 | bVII:6", "Afro tech"), ("minor", "i:m11 | bIII:maj9 | bVII:6 | iv:m9", "Afro tech")],
        comp={"Afro house": "afro_stab", "Gqom": "gqom_stab", "Kwaito": "kwaito", "Mbaqanga": "pop_pulse", "Afro tech": "techno_stab"},
        bass={"Afro house": "afro", "Gqom": "gqom", "Kwaito": "kwaito", "Mbaqanga": "pop", "Afro tech": "afro"},
        bpm={"Afro house": (118, 124), "Gqom": (120, 128), "Kwaito": (100, 110), "Mbaqanga": (122, 134), "Afro tech": (120, 126)},
        melody=[("pluck", "minor pentatonic"), ("pluck", "major"), ("anthem", "minor"), ("deep", "minor")],
        voicing={}, colour=0.4,
        words=(["Durban", "Cape", "Township", "Mountain", "River", "Red", "Ancestral", "Sunrise", "Copper", "Dust", "Highveld", "Ocean"],
               ["Steel", "Path", "Drum", "Night", "Dawn", "Crossing", "Fire", "Soil", "Chant", "Road", "Market", "Train"])),
    "Rock": dict(
        templates=[("mixolydian", "I:5 | bVII:5 | IV:5 | I:5"), ("dorian", "i:5 | bIII:5 | bVII:5 | IV:5"),
                   ("major", "I:add9 | V:/VII | vi:m7 | IV:add9"), ("major", "vi:m7 | IV:add9 | I:sus2 | V:sus V:"),
                   ("major", "I: | bIII: | IV: | I:"), ("dorian", "i:m7 | IV:9 | i:m7 | IV:9"),
                   ("blues", "I:7#9 | IV:9 | I:7#9 | V:7#9 IV:9"), ("major", "I:sus2 | IV:/I | vi:m7 | IV:maj7#11"),
                   ("minor", "i:5 | bVII:5 | bVI:5 | V:5"), ("major", "IV:add9 | I:/III | ii:m7 | V:sus")],
        comp=["rock8", "rock_drive", "arp_ballad8"], bass=["rock", "rock_gallop", "pop_half"],
        melody=[("riff", "blues"), ("anthem", "major"), ("riff", "minor pentatonic")],
        bpm=(92, 160), voicing="spread", colour=0.25,
        words=(["Gravel", "Garage", "Iron", "Heartland", "Static", "Broken", "Highway", "Thunder", "Rust", "Neon", "Wild", "Burning"],
               ["Door", "Plains", "Engine", "Anthem", "Avenue", "Radio", "Storm", "Fever", "Wire", "Canyon", "Riot", "Skyline"])),
    "Dark Trap": dict(
        templates=[("harmonic minor", "i:m(maj7) | bVI:maj7 | iv:m6 | V:7b9"), ("phrygian dominant", "i:m | bII:maj7 | i:m | V:7b9"),
                   ("harmonic minor", "i:m9 | bVI:maj7#11 | vii:dim7 | V:alt"), ("minor", "i:m(add9) | i:m(maj7) | i:m7 | i:m6"),
                   ("harmonic minor", "iv:m9 | bII:maj7 | V:7b9 | i:m"), ("harmonic minor", "i:m | bVI:aug | iv:m6 | V:7#5"),
                   ("harmonic minor", "i:m7 | ii:m7b5 | bVI:maj7 | V:7b9"), ("harmonic minor", "bVI:maj7#11 | V:7b9 | i:m9 | i:m(maj7)"),
                   ("harmonic minor", "i:m9 | bIII:maj7#5 | iv:m9 | V:alt"), ("phrygian", "i:m | bII:maj7/I | i:m | vii:dim7")],
        comp=["pad", "pad_roll", "arp_trip", "arp_updown8"], bass=["dark808", "trap808"],
        melody=[("bell", "harmonic minor"), ("vocal", "phrygian"), ("arp_trip", "harmonic minor"), ("bell", "minor")],
        bpm=(130, 155), voicing="spread", colour=0.5,
        words=(["Black", "Grave", "Ashen", "Hollow", "Cold", "Phantom", "Crimson", "Bone", "Shadow", "Iron", "Raven", "Silent"],
               ["Ward", "Gate", "Candle", "Choir", "Vault", "Mask", "Thorn", "Throne", "Moon", "Crypt", "Fog", "Hour"])),
    "West Coast": dict(
        templates=[("minor", "i:m9 | iv:m9 | i:m9 | V:7#9 iv:m9"), ("dorian", "i:m9 | IV:13 | i:m9 | IV:13"),
                   ("major", "ii:m9 | V:13 | I:maj9 | I:maj9"), ("minor", "i:m7 | bVII:9 | bVI:maj7 | V:7#9"),
                   ("minor", "iv:m9 | bVII:13 | bIII:maj9 | bVI:maj7#11 V:alt"), ("minor", "i:m9 | i:m9 | iv:m9 | bVI:maj7 V:7#9"),
                   ("major", "I:maj9 | iii:m7 | ii:m9 | V:sus"), ("minor", "i:m11 | v:m9 | iv:m9 | bVII:13"),
                   ("minor", "i:m9 | bIII:maj7 | iv:m11 | v:m7"), ("major", "vi:m9 | ii:m9 | V:13 | I:maj7")],
        comp=["pad", "funk16", "pad_roll"], bass=["gfunk"],
        melody=[("whine", "minor pentatonic"), ("whine", "dorian"), ("vocal", "major"), ("neo", "dorian")],
        bpm=(86, 100), voicing="spread", colour=0.55,
        words=(["Lowrider", "Palm", "Sunset", "Bay", "Cruise", "Hydraulic", "Boulevard", "Candy", "Chrome", "Coastal", "Smog", "Sixty"],
               ["Haze", "Glide", "Bounce", "Fog", "Drive", "Swang", "Strip", "Breeze", "Hop", "Slide", "Lane", "Session"])),
    "Jazz": dict(
        templates=[("major", "ii:m9 | V:13 | I:maj9 | VI:alt"), ("harmonic minor", "ii:m7b5 | V:alt | i:m(maj9) | i:m6"),
                   ("major", "I:maj7 vi:m7 | ii:m7 V:7 | iii:m7 VI:7b9 | ii:m7 V:alt"), ("major", "iii:m7 | VI:alt | ii:m9 | V:13"),
                   ("major", "I:maj9 | IV:9 | iii:m7 VI:alt | ii:m9 V:alt"), ("major", "ii:m9 | bII:7#11 | I:maj9 | I:6"),
                   ("major", "I:maj7 | #iv:m7b5 VII:alt | iii:m7 VI:alt | ii:m7 V:alt"),
                   ("minor", "i:m9 | iv:m9 bVII:13 | bIII:maj7 bVI:maj7 | ii:m7b5 V:alt"),
                   ("major", "I:maj9 | bIII:maj9 | bVI:maj9 | bII:maj9"), ("major", "IV:maj7 | iv:m6 bVII:9 | iii:m7 VI:alt | ii:m9 V:13")],
        comp=["charleston", "pad_roll"], bass=["walking"],
        melody=[("jazzhead", "major"), ("bebop", "major"), ("jazzhead", "harmonic minor"), ("bebop", "melodic minor")],
        bpm=(100, 200), voicing="rootless", colour=0.85,
        words=(["Blue", "Late", "Smoke", "Lantern", "Midnight", "Rainy", "Velvet", "Quiet", "Corner", "Basement", "Silver", "Autumn"],
               ["Lounge", "Set", "Street", "Changes", "Stroll", "Line", "Club", "Theme", "Walk", "Standard", "Bridge", "Turnaround"])),
    "Electronic": dict(
        templates=[("minor", "i:m | bVI: | bIII: | bVII:", "Trance"), ("minor", "i:m9 | bVI:maj7 | bVII:6 | v:m7", "Progressive"),
                   ("major", "IV:maj9 | V:sus | iii:m7 | vi:m9", "Future bass"), ("major", "vi:m9 | IV:maj7 | I:add9 | V:/VII", "Future bass"),
                   ("minor", "i:m11 | i:m11 | bVI:maj7 | bVII:sus2", "Techno"), ("minor", "i:m7 | bIII:maj7 | bVII:6 | iv:m9", "Synthwave"),
                   ("major", "I:maj7#11 | vi:m11 | IV:maj9 | V:sus", "Downtempo"), ("minor", "i:m(add9) | bVII: | bVI:maj7 | iv:m7", "Synthwave"),
                   ("minor", "iv:m9 | bVII:6 | i:m9 | i:m9", "Drum and bass"), ("minor", "bVI:maj9 | bVII:6 | i:m9 | v:m7", "Drum and bass")],
        comp={"Trance": "trance_gate", "Progressive": "trance_gate", "Future bass": "future_chop", "Techno": "techno_stab",
              "Synthwave": "synth_pulse8", "Downtempo": "pad_roll", "Drum and bass": "pad"},
        bass={"Trance": "trance_off", "Progressive": "trance_off", "Future bass": "dnb", "Techno": "techno",
              "Synthwave": "synthwave", "Downtempo": "downtempo", "Drum and bass": "dnb"},
        bpm={"Trance": (134, 140), "Progressive": (122, 128), "Future bass": (140, 160), "Techno": (126, 134),
             "Synthwave": (90, 110), "Downtempo": (80, 96), "Drum and bass": (170, 176)},
        melody=[("arp16", "minor"), ("anthem", "minor"), ("pluck", "major pentatonic"), ("arp16", "major")],
        voicing={"Future bass": "spread", "Downtempo": "spread", "Drum and bass": "spread"}, colour=0.5,
        words=(["Laser", "Mercury", "Vapor", "Neon", "Liquid", "Concrete", "Digital", "Solar", "Prism", "Night", "Orbit", "Static"],
               ["Horizon", "Drive", "Rain", "Pulse", "Rail", "Relay", "Lattice", "Bloom", "Beacon", "Arcade", "Fold", "Tunnel"])),
    "House": dict(
        templates=[("minor", "i:m7 | bVI:maj7 | bVII:6 | v:m7"),
                   ("minor", "i:m9 | bVI:maj7 | bVII:6 | iv:m7"), ("major", "ii:m9 | V:13 | I:maj9 | vi:m9"),
                   ("major", "IV:maj9 | III:7#9 | vi:m9 | I:/V V:sus"), ("minor", "i:m9 | i:m9 | bVII:/I | bVI:maj7/I"),
                   ("major", "I:maj7 | iii:m7 | IV:maj7 | V:sus"), ("major", "vi:m9 | ii:m9 | V:13 | I:maj9"),
                   ("minor", "i:m7 | iv:m9 | bVII:9 | bIII:maj9"), ("major", "IV:maj7 | V:6 | iii:m7 | vi:m7"),
                   ("major", "I:add9 | bVII:9 | IV:maj9 | iv:m6")],
        comp=["house_piano", "house_off", "gospel"], bass=["house", "house_disco"],
        melody=[("house", "minor"), ("house", "major"), ("vocal", "major"), ("house", "minor pentatonic")],
        bpm=(120, 128), voicing="close", colour=0.45,
        words=(["Warehouse", "Club", "Gospel", "Disco", "Jack", "Soulful", "Sunrise", "Organ", "Basement", "Friday", "Velvet", "Strobe"],
               ["Piano", "Lights", "Lift", "Steps", "Sun", "Shift", "Street", "Floor", "Hands", "Party", "Feeling", "Groove"])),
    "Deep House": dict(
        templates=[("minor", "i:m9 | i:m9 | bVI:maj9 | bVII:6"), ("minor", "i:m11 | iv:m9 | bVI:maj7#11 | V:sus"),
                   ("major", "ii:m9 | I:maj9/III | IV:maj7#11 | V:sus"), ("major", "vi:m9 | vi:m9 | IV:maj9 | V:6"),
                   ("minor", "i:m9 | v:m9 | iv:m11 | bVII:13"), ("major", "I:maj9 | vi:m11 | IV:maj7#11 | V:sus"),
                   ("minor", "i:m11 | bIII:maj9 | bVII:6 | iv:m9"), ("harmonic minor", "iv:m9 | i:m9 | bVI:maj9 | V:7#9"),
                   ("dorian", "i:m9 | IV:9 | i:m9 | bVII:6"), ("minor", "bVI:maj9 | bVII:6 | i:m11 | i:m11")],
        comp=["deep_stab", "pad_roll", "pad", "techno_stab"], bass=["deep"],
        melody=[("deep", "minor"), ("deep", "minor pentatonic"), ("pluck", "minor"), ("deep", "dorian")],
        bpm=(116, 124), voicing="spread", colour=0.6,
        words=(["Basement", "Late", "Velvet", "Pool", "Long", "Dub", "Midnight", "Slow", "Blue", "Glass", "Ocean", "Lunar"],
               ["Glow", "Platform", "Shadows", "Swim", "Motion", "Lights", "Hours", "Drift", "Tide", "Haze", "Room", "Current"])),
}

TONICS = ["C", "Db", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
# A minor-ish mode in a sharp key reads better with sharps (C# minor, not Db minor).
MINOR_TONIC = {"Db": "C#", "Gb": "F#", "Ab": "G#"}
COUNTS = {"chords": 40, "melody": 25, "bass": 25, "full": 10}


def degree_pc(token):
    acc = 0
    while token and token[0] in "b#":
        acc += -1 if token[0] == "b" else 1
        token = token[1:]
    return (DEGREE[token.upper()] + acc) % 12


def realise(template, tonic, flats, rng, colour):
    """Template → chord symbols in the key, each colourable chord moved up its ladder by chance."""
    tonic_pc = theory.pc_of(tonic)
    bars = []
    for bar in template.split("|"):
        out = []
        for tok in bar.split():
            if tok == ".":
                out.append(tok)
                continue
            deg, _, rest = tok.partition(":")
            quality, _, bass = rest.partition("/")
            if quality in ("alt", "sus"):
                quality = rng.choice(LADDER[quality])
            elif quality in LADDER and rng.random() < colour:
                quality = rng.choice(LADDER[quality])
            root = (tonic_pc + degree_pc(deg)) % 12
            sym = theory.name_pc(root, flats) + quality
            if bass:
                sym += "/" + theory.name_pc(tonic_pc + degree_pc(bass), flats)
            theory.parse_chord(sym)
            out.append(sym)
        bars.append(out)
    return bars


def turnaround(bars, flats):
    """Last bar: its chord, then the dominant of the loop's first chord (a secondary dominant)."""
    first = theory.parse_chord(bars[0][0])
    last = bars[-1]
    if len(last) != 1:
        return bars
    dom = theory.name_pc(first.root + 7, flats) + "7b9"
    return bars[:-1] + [[last[0], dom]]


def pack(bars, doubled):
    """Two chords to a bar: a four-bar loop becomes two bars (then repeated to keep its length)."""
    if not doubled or any(len(b) != 1 for b in bars) or len(bars) % 2:
        return bars
    two = [[bars[i][0], bars[i + 1][0]] for i in range(0, len(bars), 2)]
    return two + two


def text(bars):
    return " | ".join(" ".join(b) for b in bars)


def shape(prog):
    """A progression with its key taken out: the same loop in two keys counts as one."""
    first = None
    out = []
    for tok in prog.replace("|", " | ").split():
        if tok in ("|", "."):
            out.append(tok)
            continue
        c = theory.parse_chord(tok)
        if first is None:
            first = c.root
        out.append("%d%s/%d" % ((c.root - first) % 12, c.quality, (c.bass - first) % 12))
    return " ".join(out)


FITS = {"major": ["major", "major pentatonic"], "minor": ["minor", "minor pentatonic"],
        "harmonic minor": ["harmonic minor", "minor pentatonic"], "dorian": ["dorian", "minor pentatonic"],
        "phrygian": ["phrygian", "minor pentatonic"], "mixolydian": ["mixolydian", "major pentatonic"],
        "blues": ["blues", "minor pentatonic"]}


def melody_scale(mode, rng):
    """A melody scale that belongs to the key's mode (the chords bend it further, parts.py)."""
    return rng.choice(FITS[mode])


def seeded(*parts):
    return random.Random(zlib.crc32("|".join(str(p) for p in parts).encode("utf-8")))


class Maker:
    """Makes a genre's new progressions one by one, never the same shape twice."""

    def __init__(self, genre, rules, taken_shapes):
        self.genre, self.rules = genre, rules
        self.seen = set(taken_shapes)
        self.n = 0

    def pick(self, table, sub, rng, fallback):
        if isinstance(table, dict):
            return table.get(sub, fallback)
        return rng.choice(table) if isinstance(table, list) else table

    def next(self):
        r = self.rules
        templates = r["templates"]
        for _ in range(2000):
            i = self.n
            self.n += 1
            t = templates[i % len(templates)]
            mode, tpl = t[0], t[1]
            sub = t[2] if len(t) > 2 else None
            rng = seeded(self.genre, i)
            minorish = mode in theory.MINOR_MODES or mode.startswith("phrygian")
            tonic = TONICS[(i * 5 + len(self.genre)) % 12]
            if minorish:
                tonic = MINOR_TONIC.get(tonic, tonic)
            flats = theory.uses_flats(tonic, mode)
            bars = realise(tpl, tonic, flats, rng, r["colour"])
            # Start somewhere else in the loop (not on a held tonic vamp).
            rot = (i // len(templates)) % len(bars)
            if rot:
                bars = bars[rot:] + bars[:rot]
            variant = (i // (len(templates) * len(bars))) % 4
            if variant == 1:
                bars = turnaround(bars, flats)
            elif variant == 2:
                second = realise(tpl, tonic, flats, seeded(self.genre, i, "b"), min(1.0, r["colour"] + 0.3))
                if rot:
                    second = second[rot:] + second[:rot]
                bars = bars + turnaround(second, flats)
            elif variant == 3:
                bars = pack(bars, True)
            prog = text(bars)
            sh = shape(prog)
            if sh in self.seen:
                continue
            self.seen.add(sh)
            if mode in ("phrygian dominant",):
                mode = "harmonic minor"
            key = "%s %s" % (tonic, mode)
            bpm_range = r["bpm"][sub] if isinstance(r["bpm"], dict) else r["bpm"]
            bpm = rng.randint(bpm_range[0], bpm_range[1])
            comp = self.pick(r["comp"], sub, rng, "pad")
            bass = self.pick(r["bass"], sub, rng, "pop")
            voicing = r["voicing"].get(sub, "close") if isinstance(r["voicing"], dict) else r["voicing"]
            return dict(prog=prog, key=key, bpm=bpm, comp=comp, bass=bass, voicing=voicing, sub=sub, rng=rng)
        raise RuntimeError("%s ran out of new progressions" % self.genre)


class Namer:
    """Two-word names from a genre's word lists, never repeated in the whole library."""

    def __init__(self, used):
        self.used = {u.lower() for u in used}

    def name(self, genre, words, rng, suffix=""):
        a, b = words
        for _ in range(500):
            title = "%s %s%s" % (rng.choice(a), rng.choice(b), suffix)
            if title.lower() not in self.used:
                self.used.add(title.lower())
                return title
        raise RuntimeError("out of names for " + genre)


def expand(genre, taken_shapes, used_titles):
    """The genre's new patterns: [(part, title, key, bpm, prog, sub, tracks_spec)]."""
    rules = GENRE_RULES[genre]
    maker, namer = Maker(genre, rules, taken_shapes), Namer(used_titles)
    out = []
    for part in ("chords", "melody", "bass", "full"):
        for k in range(COUNTS[part]):
            p = maker.next()
            rng = p["rng"]
            title = namer.name(genre, rules["words"], rng, {"chords": "", "melody": " Melody", "bass": " Bass", "full": " Loop"}[part])
            style = rng.choice(rules["melody"])[0]
            scale = melody_scale(p["key"].split(" ", 1)[1], rng)
            if part == "chords":
                spec = [(title + " Chords", "chords", p["comp"], p["voicing"])]
            elif part == "melody":
                spec = [(title, "melody", style, scale)]
            elif part == "bass":
                spec = [(title, "bass", p["bass"], None)]
            else:
                spec = [("Chords", "chords", p["comp"], p["voicing"]), ("Bass", "bass", p["bass"], None), ("Melody", "melody", style, scale)]
            out.append((part, title, p["key"], p["bpm"], p["prog"], p["sub"], spec))
    return out
