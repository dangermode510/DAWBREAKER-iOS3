"""The 200 factory MIDI patterns: 15 genres × (6 chord progressions, 3–4 melodies, 3 basslines and
one full loop of chords + bass + melody).

Progressions are written in the key they are listed in. A melody, bassline or full loop names one
of its genre's progressions by number and the key it is played in; the progression is moved there.

Bars: '|' between bars; chords inside a bar share it equally; '.' holds the chord before it.
"""

# Fields per genre:
#   swing   16th swing (0.5 straight), swing8 8th swing, late = laid-back ticks, roll = ticks between
#   chord notes on keys styles, voicing = default chord voicing, lh = left-hand bass note in chord files.
# Six additional, original MIDI interpretations of the Roman-numeral progressions supplied by
# the owner. In a natural minor key, VII/VI/III in the reference mean bVII/bVI/bIII.
# (genre, title, key, bpm, chords, comping style, voicing)
CURATED_PROGRESSIONS = [
    ("Trap", "Minor Tide i-bVII-iv", "C minor", 140, "Cm | Bb | Fm", "pad_roll", "spread"),
    ("Trap", "Minor Refrain i-bVII-v", "A minor", 140, "Am | G | Am | G | Am | G | Em", "pad", "spread"),
    ("Pop", "Rising iii-IV", "C major", 104, "Em | F", "pop_pulse", "close"),
    ("Dark Trap", "Minor Descent i-bVII-v-bVI", "D minor", 142, "Dm | C | Am | Bb", "pad_roll", "spread"),
    ("Trap", "Minor Arc i-bIII-bVII-bVI", "F# minor", 145, "F#m | A | E | D", "arp_trip", "close"),
    ("R&B", "Descending i-bVII-bVI", "E minor", 84, "Em | D | C", "keys_ballad", "spread"),
]

GENRES = [
    {
        "genre": "Trap", "feel": "Half-time, straight 16ths", "swing": 0.5,
        "progs": [
            ("Cold Glass", "C minor", 140, "Cm9 | Abmaj7 | Fm9 | G7b9", "pad", "spread"),
            ("Night Ride", "A minor", 145, "Am(add9) | Fmaj7#11 | Dm9 | E7sus4 E7b9", "arp_trip", "close"),
            ("Ice Chain", "F# minor", 150, "F#m11 | Dmaj9 | Bm9 | C#7#9", "pad_roll", "spread"),
            ("Heavy Halo", "G minor", 136, "Gm(maj7) | Ebmaj7/G | Cm9 | D7b13", "arp_updown8", "close"),
            ("Glass Stairs", "E minor", 142, "Em9 | Cmaj9 | Am11 | B7#9 | Em9 | Cmaj7#11 | Am9 D9 | Bsus4 B7b9", "pad", "spread"),
            ("Purple Smoke", "D minor", 132, "Dm9 | Bbmaj9 | Gm11 | A7alt", "arp_trip", "close"),
            ("Frozen Gold", "Bb minor", 150, "Bbm9 | Gbmaj7 | Ebm11 | F7b9", "pad", "spread"),
            ("Chrome Tears", "C# minor", 140, "C#m7 | Amaj9 | F#m9 | G#7#5", "pad", "spread"),
        ],
        "melodies": [
            ("Frozen Bells", 6, "Bb minor", 150, "bell", "harmonic minor"),
            ("Halo Lead", 0, "D minor", 140, "bell", "minor pentatonic"),
            ("Chain Hook", 2, "G minor", 145, "vocal", "minor"),
            ("Night Pluck", 1, "C minor", 138, "arp_trip", "minor"),
        ],
        "basses": [
            ("Slide 808", 0, "F minor", 140, "trap808"),
            ("Bounce 808", 7, "C# minor", 150, "trap808"),
            ("Stair 808", 4, "A minor", 142, "trap808"),
        ],
        "full": ("Cold Glass Full Loop", 0, "C minor", 140, "pad", "trap808", "bell", "harmonic minor"),
    },
    {
        "genre": "R&B", "feel": "Slow 16ths, light swing", "swing": 0.56, "roll": 10,
        "progs": [
            ("Late Text", "Db major", 72, "Dbmaj9 | Cm7 F7b9 | Bbm9 | Ebm9 Ab13", "keys_ballad", "spread"),
            ("Slow Wind", "Eb major", 68, "Ebmaj7 | Gm7 C7#9 | Fm9 | Abmaj7/Bb Bb13sus4", "pad_roll", "spread"),
            ("Satin", "C major", 80, "Fmaj9 | Em7 A7b13 | Dm11 | G13sus4 G13", "keys_ballad", "spread"),
            ("After Hours", "F minor", 90, "Fm9 | Bbm9 Eb13 | Abmaj9 Dbmaj7#11 | Gm7b5 C7#9", "gospel", "spread"),
            ("Silk Sheets", "B major", 66, "Bmaj9 | G#m9 | Emaj7 | F#/E | D#m7 | G#7b9 | C#m9 | F#13sus4 F#13", "pad_roll", "spread"),
            ("Velvet Rope", "G major", 84, "Gmaj7 | Bm7 E7#9 | Am9 | Cm9 F13", "arp_ballad8", "close"),
            ("Pillow Talk", "E minor", 76, "Em9 | Cmaj7 | Am9 | B7sus4 B7", "keys_ballad", "spread"),
            ("Rooftop", "Ab major", 92, "Abmaj9 | Fm11 | Dbmaj9 | Eb9sus4", "pad_roll", "spread"),
        ],
        "melodies": [
            ("Pillow Talk Hook", 6, "E minor", 76, "vocal", "minor"),
            ("Satin Lead", 2, "D major", 80, "vocal", "major pentatonic"),
            ("Rooftop Run", 7, "Ab major", 92, "neo", "major"),
        ],
        "basses": [
            ("Late Text Bass", 0, "Db major", 72, "rnb"),
            ("Rope Bass", 5, "A major", 84, "rnb"),
            ("Rooftop Bass", 7, "F major", 92, "neo"),
        ],
        "full": ("Late Text Full Loop", 0, "Eb major", 72, "keys_ballad", "rnb", "vocal", "major"),
    },
    {
        "genre": "Neo Soul", "feel": "Swung 16ths, laid back", "swing": 0.62, "late": 14, "roll": 14,
        "progs": [
            ("Sunday Steam", "Eb dorian", 82, "Ebm9 | Ab13 | Gbmaj7#11 | Fm7 Bb7#9", "neo_lazy", "spread"),
            ("Brown Paper", "D major", 78, "Dmaj9 | C#m7 F#7b13 | Bm9 | Bbmaj7#11 A13sus4", "pad_roll", "spread"),
            ("Rose Water", "C minor", 74, "Cm11 | Bbm9 Eb13 | Abmaj9 | Dm7b5 Db7#11", "neo_lazy", "spread"),
            ("Velour", "F major", 88, "Fmaj9 | Am7 D7#9 | Gm9 | Bbm6 C13sus4", "keys_ballad", "spread"),
            ("Window Seat", "A dorian", 86, "Am9 | D13 | Am9 | D13 | Fmaj7#11 | E7#9 | Dm11 | G13sus4 G13", "neo_lazy", "spread"),
            ("Clay Pot", "Bb major", 76, "Bbmaj9 | Ab/Bb | Gm9 | Eb/F F7b9", "arp_ballad8", "close"),
            ("Incense", "G# minor", 80, "G#m9 | C#9 | Emaj7#11 | D#7#9", "neo_lazy", "spread"),
            ("Dorian Porch", "E dorian", 90, "Em11 | A13 | Cmaj9 | B7alt", "pad_roll", "spread"),
        ],
        "melodies": [
            ("Steam Line", 0, "Eb dorian", 82, "neo", "dorian"),
            ("Paper Hum", 1, "E major", 78, "neo", "major pentatonic"),
            ("Porch Melody", 7, "E dorian", 90, "vocal", "dorian"),
            ("Window Head", 4, "A dorian", 86, "jazzhead", "dorian"),
        ],
        "basses": [
            ("Steam Bass", 0, "F dorian", 82, "neo"),
            ("Paper Bass", 1, "D major", 78, "neo"),
            ("Rose Bass", 2, "C minor", 74, "rnb"),
        ],
        "full": ("Sunday Steam Full Loop", 0, "Eb dorian", 82, "neo_lazy", "neo", "neo", "dorian"),
    },
    {
        "genre": "Pop", "feel": "Straight 8ths", "swing": 0.5,
        "progs": [
            ("Daylight", "G major", 104, "Gadd9 | D/F# | Em7 | Cmaj7 Dsus4", "pop_pulse", "close"),
            ("Highway Lights", "C major", 118, "Am7 | Fmaj9 | C/E | Gsus4 G", "pop_sync", "close"),
            ("Paper Hearts", "E major", 96, "E | B/D# | C#m7 | Aadd9 | E/G# | Amaj7 | F#m11 | Bsus4 B", "pad_roll", "spread"),
            ("Neon Bloom", "D major", 112, "Dmaj7 | Bm9 | Gmaj7 | Gm6", "pop_sync", "close"),
            ("Skyline", "F major", 122, "F | A7/E | Dm7 | Bbmaj7 C7sus4", "pop_pulse", "close"),
            ("Rewind", "Bb major", 100, "Bbadd9 | D7/F# | Gm7 | Ebmaj9 | Cm9 | F/Eb | Dm7 Gm7 | Ebmaj7 F9sus4", "arp_ballad8", "close"),
            ("Summer Static", "A major", 110, "A | E/G# | F#m9 | Dmaj7 E", "pop_pulse", "close"),
            ("Postcard", "Ab major", 98, "Fm7 | Dbadd9 | Ab/C | Eb7sus4 Eb", "pad_roll", "spread"),
        ],
        "melodies": [
            ("Daylight Hook", 0, "A major", 104, "pop", "major"),
            ("Skyline Topline", 4, "F major", 122, "pop", "major pentatonic"),
            ("Bloom Chant", 3, "C major", 112, "anthem", "major"),
            ("Postcard Whistle", 7, "Ab major", 98, "pop", "major"),
        ],
        "basses": [
            ("Daylight Bass", 0, "G major", 104, "pop"),
            ("Highway Bass", 1, "C major", 118, "pop_half"),
            ("Summer Bass", 6, "B major", 110, "pop_half"),
        ],
        "full": ("Highway Lights Full Loop", 1, "D major", 118, "pop_sync", "pop", "pop", "major"),
    },
    {
        "genre": "Reggaeton", "feel": "Dembow 3-3-2", "swing": 0.5,
        "progs": [
            ("Calle Mojada", "A minor", 92, "Am9 | Fmaj7 | Cadd9 | Gsus4 G", "dembow", "close"),
            ("Perreo Lento", "C# minor", 90, "C#m7 | Amaj7 | E | B/D# B", "dembow", "close"),
            ("Luna Roja", "F minor", 96, "Fm9 | Dbmaj7 | Bbm7 | C7b9", "arp_updown8", "close"),
            ("Brisa", "D minor", 94, "Dm(add9) | Bbmaj7 | Gm7 | A7sus4 A7", "pad_roll", "spread"),
            ("Noche Larga", "B minor", 88, "Bm9 | Gmaj7 | Dmaj9 | A6 | Bm9 | Gmaj7#11 | Em9 | F#7#9", "dembow", "close"),
            ("Va y Ven", "G minor", 98, "Gm11 | Ebmaj9 | Cm9 | D7#5 D7", "pop_sync", "close"),
            ("Playa Oscura", "E minor", 95, "Em7 | Cmaj9 | G | D/F#", "dembow", "close"),
            ("Fuego Lento", "F# minor", 90, "F#m9 | Dmaj7 | Bm7 | C#7", "pad", "spread"),
        ],
        "melodies": [
            ("Mojada Hook", 0, "A minor", 92, "dembow", "minor"),
            ("Luna Lead", 2, "E minor", 96, "dembow", "harmonic minor"),
            ("Brisa Flute", 3, "D minor", 94, "latin", "minor pentatonic"),
        ],
        "basses": [
            ("Dembow Bass", 0, "G minor", 92, "dembow"),
            ("Fuego Sub", 7, "F# minor", 90, "dembow"),
            ("Noche 808", 4, "B minor", 88, "trap808"),
        ],
        "full": ("Calle Mojada Full Loop", 0, "C minor", 92, "dembow", "dembow", "dembow", "minor"),
    },
    {
        "genre": "Latin", "feel": "Clave-based, straight 8ths", "swing": 0.5,
        "progs": [
            ("Montuno en Re", "D minor", 190, "Gm7 | C7 | Fmaj7 | Bbmaj7 | Em7b5 | A7b9 | Dm6 | A7b13", "montuno", "close", "Salsa"),
            ("Areia", "C major", 132, "Cmaj9 | D9 | Dm9 | G13 G7b9 | Em7 | A7b13 | Dm9 | Db7#11", "bossa", "rootless", "Bossa"),
            ("Corazon", "A minor", 128, "Am(add9) | Dm7 | E7 | Am E7b9", "arp_bachata", "close", "Bachata"),
            ("Rio", "G major", 96, "G6 | D9 | D7sus4 D7 | G6", "cumbia", "close", "Cumbia"),
            ("Vela", "E minor", 78, "Em9 | F#m7b5 B7b9 | Em(maj7) Em7 | A9 | Am9 | D13 | Gmaj7 | F#7#9 B7b13", "bolero", "spread", "Bolero"),
            ("Tumbao Azul", "F minor", 104, "Fm9 | Bb13 | Fm9 | Bb13 | Ebmaj7 | Db7#11 | C7sus4 | C7b9", "montuno", "close", "Son"),
            ("Brisa Bossa", "Bb major", 126, "Bbmaj9 | Cm9 F13 | Dm7 G7b13 | Cm9 F13", "bossa", "rootless", "Bossa"),
            ("Salsa Dura", "A minor", 180, "Am7 | Dm7 | E7b9 | Am7", "montuno", "close", "Salsa"),
        ],
        "melodies": [
            ("Areia Melody", 1, "C major", 132, "latin", "major"),
            ("Salsa Coro", 7, "A minor", 180, "latin", "harmonic minor"),
            ("Bolero Voice", 4, "E minor", 78, "vocal", "harmonic minor"),
        ],
        "basses": [
            ("Tumbao Bass", 7, "A minor", 180, "tumbao"),
            ("Bossa Bass", 6, "Bb major", 126, "bossa"),
            ("Cumbia Bass", 3, "G major", 96, "cumbia"),
        ],
        "full": ("Areia Full Loop", 1, "F major", 132, "bossa", "bossa", "latin", "major"),
    },
    {
        "genre": "Amapiano", "feel": "Swung 16ths, log drum", "swing": 0.56, "roll": 8,
        "progs": [
            ("Taxi Rank Lights", "F# minor", 113, "F#m9 | Bm9 | E13 | Amaj9 C#7#9", "amapiano", "spread"),
            ("Private Keys", "A minor", 112, "Am11 | Dm9 | Fmaj9 | E7#9", "amapiano", "spread"),
            ("Shisa Nyama", "D minor", 114, "Dm9 | Gm9 | C9sus4 | Bbmaj7#11 A7b13", "pad_roll", "spread"),
            ("Kasi Groove", "C minor", 113, "Cm11 | Fm9 | Bbm7 Eb9 | Abmaj7#11 G7#5", "amapiano", "spread"),
            ("Velvet Shebeen", "G# minor", 112, "G#m9 | C#m11 | F#13 | Bmaj9 | Emaj7#11 | D#7#9 | G#m9 | D#7sus4 D#7b9", "amapiano", "spread"),
            ("Sunset Log", "E minor", 115, "Em11 | Am9 | D13 | Gmaj9 B7b9", "deep_stab", "spread"),
            ("Quiet Storm Piano", "Bb minor", 113, "Bbm9 | Ebm9 | Gbmaj9 | F7#9", "amapiano", "spread"),
            ("Soft Life", "Db major", 112, "Dbmaj9 | Fm7 | Bbm9 | Gb/Ab", "pad_roll", "spread"),
        ],
        "melodies": [
            ("Kasi Flute", 3, "C minor", 113, "pluck", "minor"),
            ("Shebeen Keys", 4, "G# minor", 112, "pluck", "minor"),
            ("Storm Whistle", 6, "Bb minor", 113, "vocal", "minor pentatonic"),
        ],
        "basses": [
            ("Log Drum One", 0, "F# minor", 113, "log"),
            ("Log Drum Two", 6, "Bb minor", 113, "log"),
            ("Log Drum Slide", 7, "Db major", 112, "log"),
        ],
        "full": ("Private Keys Full Loop", 1, "A minor", 112, "amapiano", "log", "pluck", "minor"),
    },
    {
        "genre": "South African", "feel": "Afro house / gqom / kwaito", "swing": 0.54,
        "progs": [
            ("Ancestral Path", "A minor", 122, "Am9 | Dm11 | Fmaj9 | Em7", "afro_stab", "close", "Afro house"),
            ("Durban Steel", "B phrygian", 124, "Bm7 | Cmaj7 | Bm7 | Am7 Cmaj7#11", "gqom_stab", "close", "Gqom"),
            ("Township Glide", "E major", 106, "E6 | C#m7 | F#m9 | B9sus4", "kwaito", "close", "Kwaito"),
            ("Mountain Dawn", "G minor", 120, "Gm11 | Ebmaj9 | Bbmaj9 | Fsus4 F", "pad", "spread", "Afro house"),
            ("Jive Sunlight", "C major", 128, "C6 | Fadd9 | C/G | G7 | C6 | Fadd9 | C/G G7 | C6", "pop_pulse", "close", "Mbaqanga"),
            ("Cape Night", "F minor", 123, "Fm9 | Fm9 | Dbmaj7#11 | Eb6", "techno_stab", "close", "Afro tech"),
            ("River Crossing", "D minor", 122, "Dm9 | Bbmaj7 | C6 | Am7", "afro_stab", "close", "Afro house"),
            ("Red Soil", "C# minor", 124, "C#m11 | Amaj9 | E6 | B9sus4", "gqom_stab", "close", "Gqom"),
        ],
        "melodies": [
            ("Path Marimba", 0, "A minor", 122, "pluck", "minor pentatonic"),
            ("Jive Guitar", 4, "C major", 128, "pluck", "major"),
            ("Dawn Chant", 3, "G minor", 120, "anthem", "minor"),
        ],
        "basses": [
            ("Gqom Low", 1, "B phrygian", 124, "gqom"),
            ("Kwaito Bass", 2, "E major", 106, "kwaito"),
            ("Afro Bass", 6, "D minor", 122, "afro"),
        ],
        "full": ("Ancestral Path Full Loop", 0, "A minor", 122, "afro_stab", "afro", "pluck", "minor pentatonic"),
    },
    {
        "genre": "Rock", "feel": "Straight 8ths", "swing": 0.5,
        "progs": [
            ("Garage Door", "E minor", 132, "E5 | G5 | A5 | C5 D5", "rock8", "power"),
            ("Arena Sky", "D major", 120, "Dadd9 | A/C# | Bm7 | Gmaj7#11 Asus4", "rock_drive", "spread"),
            ("Black Leather", "A blues", 100, "A7#9 | A7#9 | D9 | A7#9 E7#9", "rock_drive", "close"),
            ("Slow Burn", "C major", 72, "C | G/B | Am7 | Am7/G | Fmaj7 | C/E | Dm7 | Gsus4 G", "arp_ballad8", "close"),
            ("Gravel", "G blues", 140, "G5 | Bb5 C5 | G5 | F5 Eb5", "rock8", "power"),
            ("Heartland", "B major", 116, "Badd9 | E/B | G#m7 | Esus2 F#sus4", "rock_drive", "spread"),
            ("Fast Lane", "A major", 150, "A5 | F#5 | D5 | E5", "rock8", "power"),
            ("Rain on Tin", "D minor", 92, "Dm7 | Bbmaj7 | Fadd9 | C/E", "arp_ballad8", "close"),
        ],
        "melodies": [
            ("Garage Riff", 0, "E minor", 132, "riff", "blues"),
            ("Leather Lick", 2, "A blues", 100, "riff", "blues"),
            ("Arena Lead", 1, "D major", 120, "anthem", "major"),
        ],
        "basses": [
            ("Garage Bass", 0, "E minor", 132, "rock"),
            ("Gallop Bass", 6, "A major", 150, "rock_gallop"),
            ("Ballad Bass", 3, "C major", 72, "pop_half"),
        ],
        "full": ("Heartland Full Loop", 5, "B major", 116, "rock_drive", "rock", "anthem", "major"),
    },
    {
        "genre": "Dark Trap", "feel": "Half-time, straight 16ths", "swing": 0.5,
        "progs": [
            ("Crypt", "C# harmonic minor", 140, "C#m(add9) | Amaj7 | F#m6 | G#7b9", "pad", "spread"),
            ("Hollow Saint", "G phrygian", 135, "Gm9 | Abmaj7#11 | Gm(maj7) | Ebmaj7 D7b9", "arp_trip", "close"),
            ("Ashen Gate", "F minor", 145, "Fm(maj7) | Fm7 | Dbmaj7 | Bdim7 C7b9", "pad_roll", "spread"),
            ("Grave Shift", "Bb minor", 150, "Bbm9 | Gbmaj7/Bb | Ebm9/Bb | F7b13/A F7b9", "pad", "spread"),
            ("Cold Ward", "E minor", 138, "Em | Em(maj7) | Em7 | Em6 | Cmaj7 | Am6 | F#m7b5 | B7b9", "arp_updown8", "close"),
            ("Phantom Choir", "A minor", 142, "Am(add9) | Bbmaj7#11 | Dm9 | E7#5 E7b9", "pad", "spread"),
            ("Black Candle", "D minor", 148, "Dm(maj7) | Bbaug | Gm6 | A7b9", "arp_trip", "close"),
            ("Night Shift", "G# minor", 136, "G#m9 | Emaj7#11 | C#m9 | D#7#9", "pad", "spread"),
        ],
        "melodies": [
            ("Crypt Bells", 0, "C# harmonic minor", 140, "bell", "harmonic minor"),
            ("Saint Choir", 1, "G phrygian", 135, "vocal", "phrygian"),
            ("Ward Arp", 4, "E minor", 138, "arp_trip", "harmonic minor"),
        ],
        "basses": [
            ("Crypt 808", 0, "C# harmonic minor", 140, "dark808"),
            ("Gate 808", 2, "F minor", 145, "dark808"),
            ("Candle 808", 6, "D minor", 148, "trap808"),
        ],
        "full": ("Ashen Gate Full Loop", 2, "F minor", 145, "pad_roll", "dark808", "bell", "harmonic minor"),
    },
    {
        "genre": "West Coast", "feel": "Swung 16ths, slides", "swing": 0.58,
        "progs": [
            ("Lowrider Haze", "G minor", 92, "Gm9 | Cm9 | Gm9 | D7#9 Cm9", "pad", "spread"),
            ("Six Four Glide", "D dorian", 94, "Dm9 | G13 | Dm9 | Bbmaj7 A7#9", "funk16", "close"),
            ("Palm Avenue", "Bb major", 90, "Ebmaj9 | Dm7 | Cm9 | F13sus4 F13", "pad_roll", "spread"),
            ("Hydraulics", "E minor", 96, "Em9 | Em9 | Am11 | Cmaj7 B7#9", "funk16", "close"),
            ("Sunset Bounce", "C minor", 88, "Cm9 | Fm9 Bb13 | Ebmaj9 | Abmaj7#11 G7b9", "pad", "spread"),
            ("Bay Fog", "A dorian", 98, "Am7 | D9 | Am7 | Fmaj9 E7#9", "funk16", "close"),
            ("Boulevard", "F minor", 94, "Fm9 | Bbm9 | Fm9 | C7#9", "pad", "spread"),
            ("Cruise Control", "B minor", 92, "Bm9 | Em9 A13 | Dmaj9 | F#7#9", "pad_roll", "spread"),
        ],
        "melodies": [
            ("Haze Whine", 0, "G minor", 92, "whine", "minor pentatonic"),
            ("Glide Whine", 1, "D dorian", 94, "whine", "dorian"),
            ("Palm Keys", 2, "Bb major", 90, "vocal", "major"),
            ("Fog Hook", 5, "A dorian", 98, "neo", "dorian"),
        ],
        "basses": [
            ("Haze Bass", 0, "G minor", 92, "gfunk"),
            ("Hydraulic Bass", 3, "E minor", 96, "gfunk"),
            ("Cruise Bass", 7, "B minor", 92, "gfunk"),
        ],
        "full": ("Lowrider Full Loop", 0, "F minor", 92, "pad", "gfunk", "whine", "minor pentatonic"),
    },
    {
        "genre": "Jazz", "feel": "Swing 8ths", "swing": 0.5, "swing8": 0.64, "roll": 6,
        "progs": [
            ("Blue Corner", "C minor", 120, "Dm7b5 | G7b9 | Cm9 | Cm6 | Fm9 | Bb13 | Ebmaj9 | Abmaj7#11 G7alt", "charleston", "rootless"),
            ("Late Set Blues", "F major blues", 132, "F7 | Bb7 | F7 | Cm7 F7b9 | Bb9 | Bdim7 | F7/C | D7#9 | Gm9 | C7alt | F7 D7b9 | Gm7 C13", "charleston", "rootless"),
            ("Rainy Rhythm", "Bb major", 180, "Bbmaj7 G7b9 | Cm9 F13 | Dm7 G7#9 | Cm9 F7b9 | Fm9 Bb13 | Ebmaj7 Edim7 | Bbmaj7/F G7alt | Cm9 F13", "charleston", "rootless"),
            ("Lantern Modal", "D dorian", 140, "Dm11 | Dm11 | Dm11 | Dm11 | Ebm11 | Ebm11 | Dm11 | Dm11", "charleston", "rootless"),
            ("Lantern Waltz", "G major", 150, "Gmaj9 | Em9 | Am9 | D13 | Bm7 | E7b9 | Am9 | D7alt", "waltz", "rootless", "Jazz waltz 3/4"),
            ("Bridge Street", "Bb major", 160, "Em9 A13 | Dm9 G13 | Cm9 F13 | Bbmaj9 B7alt", "charleston", "rootless"),
            ("Smoke Room", "Eb major", 140, "Fm9 | Bb13 | Ebmaj9 | C7alt", "charleston", "rootless"),
            ("Minor Hour", "A minor", 112, "Bm7b5 | E7alt | Am(maj9) | Am6", "pad_roll", "rootless"),
        ],
        "melodies": [
            ("Corner Head", 0, "C minor", 120, "jazzhead", "harmonic minor"),
            ("Bebop Blues Line", 1, "F major blues", 132, "bebop", "major blues"),
            ("Rainy Line", 2, "Bb major", 180, "bebop", "major"),
            ("Waltz Theme", 4, "G major", 150, "waltz", "major"),
        ],
        "basses": [
            ("Walking Blues", 1, "Bb major blues", 132, "walking"),
            ("Walking Changes", 2, "Bb major", 180, "walking"),
            ("Minor Walk", 7, "A minor", 112, "walking"),
        ],
        "full": ("Blue Corner Full Loop", 0, "C minor", 120, "charleston", "walking", "jazzhead", "harmonic minor"),
    },
    {
        "genre": "Electronic", "feel": "Straight 16ths", "swing": 0.5,
        "progs": [
            ("Chrome Drive", "A minor", 100, "Am9 | Fmaj7 | Cadd9 | Gsus4 G", "synth_pulse8", "close", "Synthwave"),
            ("Laser Horizon", "F minor", 138, "Fm(add9) | Dbmaj7 | Absus2 | Eb/G", "trance_gate", "close", "Trance"),
            ("Prism Drops", "D major", 150, "Gmaj9 | Asus4 A | F#m7 | Bm9", "future_chop", "spread", "Future bass"),
            ("Concrete Pulse", "E minor", 130, "Em11 | Em11 | Cmaj7 | Dsus2", "techno_stab", "close", "Techno"),
            ("Liquid Rail", "C# minor", 174, "C#m9 | Amaj9 | Emaj7 | B6 | C#m9 | Amaj9 | F#m11 | G#7#9", "pad", "spread", "Drum and bass"),
            ("Ambient Fold", "Eb major", 90, "Ebmaj7#11 | Cm11 | Abmaj9 | Bb9sus4", "pad_roll", "spread", "Downtempo"),
            ("Night Circuit", "G minor", 128, "Gm9 | Ebmaj7 | Bbadd9 | F/A", "trance_gate", "close", "Progressive"),
            ("Pixel Rain", "B minor", 140, "Bm(add9) | Gmaj7 | D6 | A/C#", "future_chop", "close", "Future bass"),
        ],
        "melodies": [
            ("Chrome Lead", 0, "A minor", 100, "anthem", "minor"),
            ("Horizon Arp", 1, "F minor", 138, "arp16", "minor"),
            ("Prism Chop Lead", 2, "D major", 150, "pluck", "major pentatonic"),
        ],
        "basses": [
            ("Chrome Pulse Bass", 0, "A minor", 100, "synthwave"),
            ("Rolling Off-Beat", 6, "G minor", 128, "trance_off"),
            ("Rail Sub", 4, "C# minor", 174, "dnb"),
        ],
        "full": ("Laser Horizon Full Loop", 1, "F minor", 138, "trance_gate", "trance_off", "anthem", "minor"),
    },
    {
        "genre": "House", "feel": "Four on the floor, light swing", "swing": 0.54,
        "progs": [
            ("Warehouse Piano", "A minor", 124, "Fmaj7 | G6 | Em7 | Am9", "house_piano", "close"),
            ("Organ Shift", "Bb minor", 125, "Bbm9 | Gbmaj7 | Ab6 | Fm7", "house_off", "close"),
            ("Disco Sun", "E major", 122, "Emaj9 | C#m9 | F#m9 | B13", "house_piano", "close"),
            ("Gospel Lift", "Ab major", 126, "Dbmaj9 | C7#9 | Fm9 | Eb/G | Dbmaj9 | Ebsus4 Eb | Cm7 F7b9 | Bbm9 Eb13", "gospel", "spread"),
            ("Jack Street", "G minor", 127, "Gm9 | F/G | Ebmaj7/G | F/G", "house_off", "close"),
            ("Soulful Steps", "D major", 123, "Gmaj9 | F#m7 Bm9 | Em9 | A13sus4 A13", "house_piano", "close"),
            ("Club Lights", "F minor", 124, "Fm9 | Bbm9 | Eb6 | Dbmaj7", "house_off", "close"),
            ("Sunrise Set", "C major", 126, "Am9 | Dm9 G13 | Cmaj9 | E7#9", "house_piano", "close"),
        ],
        "melodies": [
            ("Warehouse Riff", 0, "A minor", 124, "house", "minor"),
            ("Organ Hook", 1, "Bb minor", 125, "house", "minor pentatonic"),
            ("Lift Vocal", 3, "Ab major", 126, "vocal", "major"),
        ],
        "basses": [
            ("Off-Beat Bass", 0, "A minor", 124, "house"),
            ("Disco Octaves", 2, "E major", 122, "house_disco"),
            ("Jack Bass", 4, "G minor", 127, "house"),
        ],
        "full": ("Soulful Steps Full Loop", 5, "D major", 123, "house_piano", "house", "house", "major"),
    },
    {
        "genre": "Deep House", "feel": "Swung 16ths, dub chords", "swing": 0.56,
        "progs": [
            ("Basement Glow", "A minor", 120, "Am9 | Am9 | Fmaj9 | G6 Em7", "pad_roll", "spread"),
            ("Velvet Dub", "D minor", 118, "Dm11 | Dm11 | Bbmaj9 | C13sus4 A7#9", "deep_stab", "spread"),
            ("Late Train", "F# minor", 121, "F#m9 | Bm9 | Dmaj7#11 | C#7#9", "deep_stab", "spread"),
            ("Pool Lights", "C major", 122, "Cmaj9 | Am11 | Fmaj7#11 | G13sus4", "pad", "spread"),
            ("Long Shadows", "E minor", 119, "Em9 | Em9 | Cmaj9 | Am11 | Em9 | Gmaj9/D | Cmaj7#11 | B7sus4 B7b9", "deep_stab", "spread"),
            ("Dub Stab", "G minor", 120, "Gm9 | Gm9 | Gm11 | Ebmaj9 F6", "techno_stab", "close"),
            ("Midnight Swim", "Bb minor", 120, "Bbm9 | Ebm11 | Gbmaj9 | Ab13sus4", "pad", "spread"),
            ("Slow Motion", "C# minor", 122, "C#m9 | F#9 | Amaj9 | G#m7", "deep_stab", "spread"),
        ],
        "melodies": [
            ("Glow Keys", 0, "A minor", 120, "deep", "minor"),
            ("Train Voice", 2, "F# minor", 121, "deep", "minor pentatonic"),
            ("Shadow Pluck", 4, "E minor", 119, "pluck", "minor"),
        ],
        "basses": [
            ("Deep Sub", 0, "A minor", 120, "deep"),
            ("Dub Bass", 1, "D minor", 118, "deep"),
            ("Motion Bass", 7, "C# minor", 122, "deep"),
        ],
        "full": ("Late Train Full Loop", 2, "F# minor", 121, "deep_stab", "deep", "deep", "minor pentatonic"),
    },
]
