"""Music theory for the factory MIDI patterns: note spelling, scales, chord symbols and voicings.

Everything here is pure and deterministic. Chord symbols are written the way a player reads them
(Cm9, Abmaj7#11, G7alt, F/G, Em(maj7)); `parse_chord` turns one into a root, a bass and the chord's
intervals above the root, and `voice` places the upper notes with smooth voice leading.
"""

NOTE_PC = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
SHARP_NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
FLAT_NAMES = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]

SCALES = {
    "major": [0, 2, 4, 5, 7, 9, 11],
    "minor": [0, 2, 3, 5, 7, 8, 10],
    "dorian": [0, 2, 3, 5, 7, 9, 10],
    "phrygian": [0, 1, 3, 5, 7, 8, 10],
    "lydian": [0, 2, 4, 6, 7, 9, 11],
    "mixolydian": [0, 2, 4, 5, 7, 9, 10],
    "harmonic minor": [0, 2, 3, 5, 7, 8, 11],
    "melodic minor": [0, 2, 3, 5, 7, 9, 11],
    "minor pentatonic": [0, 3, 5, 7, 10],
    "major pentatonic": [0, 2, 4, 7, 9],
    "blues": [0, 3, 5, 6, 7, 10],
    "phrygian dominant": [0, 1, 4, 5, 7, 8, 10],
    "major blues": [0, 2, 3, 4, 5, 7, 9, 10],
}

# Modes that read as minor (key signature of the tonic minor) or major.
MINOR_MODES = {"minor", "dorian", "phrygian", "harmonic minor", "melodic minor", "minor pentatonic", "blues"}

# Chord qualities: intervals above the root. Extensions are written above the octave (9 = 14,
# 11 = 17, 13 = 21) so voicings keep them on top.
QUALITIES = {
    "": [0, 4, 7], "m": [0, 3, 7], "5": [0, 7], "dim": [0, 3, 6], "aug": [0, 4, 8], "+": [0, 4, 8],
    "sus2": [0, 2, 7], "sus4": [0, 5, 7], "add9": [0, 4, 7, 14], "m(add9)": [0, 3, 7, 14],
    "add4": [0, 4, 5, 7], "6": [0, 4, 7, 9], "m6": [0, 3, 7, 9], "69": [0, 4, 7, 9, 14], "m69": [0, 3, 7, 9, 14],
    "maj7": [0, 4, 7, 11], "maj9": [0, 4, 7, 11, 14], "maj13": [0, 4, 7, 11, 14, 21],
    "maj7#11": [0, 4, 7, 11, 18], "maj9#11": [0, 4, 7, 11, 14, 18], "maj7#5": [0, 4, 8, 11],
    "7": [0, 4, 7, 10], "9": [0, 4, 7, 10, 14], "11": [0, 7, 10, 14, 17], "13": [0, 4, 7, 10, 14, 21],
    "7b9": [0, 4, 7, 10, 13], "7#9": [0, 4, 7, 10, 15], "7#5": [0, 4, 8, 10], "7b13": [0, 4, 7, 10, 20],
    "7#11": [0, 4, 7, 10, 18], "9#11": [0, 4, 7, 10, 14, 18], "13#11": [0, 4, 10, 14, 18, 21],
    "7alt": [0, 4, 10, 15, 20], "7b9b13": [0, 4, 10, 13, 20], "13b9": [0, 4, 10, 13, 21],
    "7sus4": [0, 5, 7, 10], "9sus4": [0, 5, 7, 10, 14], "13sus4": [0, 5, 10, 14, 21],
    "m7": [0, 3, 7, 10], "m9": [0, 3, 7, 10, 14], "m11": [0, 3, 7, 10, 14, 17], "m13": [0, 3, 7, 10, 14, 21],
    "m7add11": [0, 3, 7, 10, 17], "m7b5": [0, 3, 6, 10], "m9b5": [0, 3, 6, 10, 14], "dim7": [0, 3, 6, 9],
    "m(maj7)": [0, 3, 7, 11], "m(maj9)": [0, 3, 7, 11, 14],
}


def family(quality):
    """The colour a chord adds over a triad, for the pattern list's chord-variety count."""
    if quality in ("", "m", "dim", "aug", "+", "5"):
        return "triad"
    if quality.startswith("sus") or "sus" in quality:
        return "sus"
    if quality.startswith("add") or "add" in quality or quality in ("6", "m6", "69", "m69"):
        return "add/6"
    if any(a in quality for a in ("alt", "b9", "#9", "#5", "b13", "#11", "b5", "dim7")):
        return "altered"
    if "13" in quality:
        return "13th"
    if "11" in quality:
        return "11th"
    if "9" in quality:
        return "9th"
    return "7th"


def pc_of(name):
    pc = NOTE_PC[name[0]]
    for ch in name[1:]:
        pc += 1 if ch == "#" else -1 if ch == "b" else 0
    return pc % 12


def split_root(text):
    i = 1
    while i < len(text) and text[i] in "#b":
        i += 1
    return text[:i], text[i:]


class Chord:
    def __init__(self, symbol, root, quality, bass):
        self.symbol, self.root, self.quality, self.bass = symbol, root, quality, bass
        self.intervals = QUALITIES[quality]

    @property
    def pcs(self):
        return sorted({(self.root + i) % 12 for i in self.intervals} | {self.bass})

    def has(self, interval):
        return any(i % 12 == interval % 12 for i in self.intervals)

    def third(self):
        for i in (4, 3, 5, 2):
            if self.has(i):
                return i
        return 7

    def fifth(self):
        for i in (7, 6, 8):
            if self.has(i):
                return i
        return 7

    def seventh(self):
        for i in (10, 11, 9):
            if self.has(i) and i in [x % 12 for x in self.intervals if x < 12]:
                return i
        return 12


def parse_chord(symbol):
    body, _, bass = symbol.partition("/")
    root_name, quality = split_root(body)
    if quality not in QUALITIES:
        raise ValueError("unknown chord quality %r in %s" % (quality, symbol))
    root = pc_of(root_name)
    return Chord(symbol, root, quality, pc_of(bass) if bass else root)


def uses_flats(tonic, mode):
    """Spell a key's chords with flats or sharps, the way its key signature does."""
    if "b" in tonic[1:]:
        return True
    if "#" in tonic[1:]:
        return False
    return key_signature(tonic, mode)[0] < 0


def name_pc(pc, flats):
    return (FLAT_NAMES if flats else SHARP_NAMES)[pc % 12]


def transpose_symbol(symbol, semis, flats):
    body, slash, bass = symbol.partition("/")
    root_name, quality = split_root(body)
    out = name_pc(pc_of(root_name) + semis, flats) + quality
    if slash:
        out += "/" + name_pc(pc_of(bass) + semis, flats)
    return out


def key_signature(tonic, mode):
    """(sharps/flats count, minor flag) for the SMF key signature meta event."""
    pc = pc_of(tonic)
    minor = mode in MINOR_MODES or mode in ("phrygian dominant",)
    major_pc = (pc + 3) % 12 if minor else pc
    if mode == "phrygian":
        major_pc, minor = (pc + 8) % 12, True
    elif mode == "dorian":
        major_pc = (pc + 10) % 12
    elif mode == "mixolydian":
        major_pc, minor = (pc + 5) % 12, False
    elif mode == "lydian":
        major_pc, minor = (pc + 7) % 12, False
    circle = {0: 0, 7: 1, 2: 2, 9: 3, 4: 4, 11: 5, 5: -1, 10: -2, 3: -3, 8: -4, 1: -5, 6: -6}
    sf = circle[major_pc]
    if sf == -6 and "#" in tonic[1:]:
        sf = 6
    if sf == -5 and "#" in tonic[1:]:
        sf = 7
    return sf, 1 if minor else 0


# ---------------------------------------------------------------------------------- voicings

def upper_intervals(chord, style):
    """The chord's notes above the bass for a voicing style, root position, lowest first."""
    iv = list(chord.intervals)
    if style == "power":
        return [0, 7, 12]
    if style == "triad":
        return [i for i in iv if i < 12] or [0, 7]
    if style in ("rootless", "shell"):
        out = [i for i in iv if i != 0]
        if len(out) > 4 and chord.fifth() == 7:
            out = [i for i in out if i != 7]
        if style == "shell":
            third, seventh = chord.third(), chord.seventh()
            ext = [i for i in out if i >= 12][:1]
            out = [third, seventh % 12] + ext
        return out[:5]
    # close / spread / open: keep root on top of the bass only for triads and sus chords.
    out = [i for i in iv if i != 0] if len(iv) >= 4 else list(iv)
    if len(out) > 4 and chord.fifth() == 7:
        out = [i for i in out if i != 7]
    return out[:5]


def _candidates(chord, ivs, lo, hi, spread):
    pcs = [(chord.root + i) % 12 for i in ivs]
    n = len(pcs)
    out = []
    for rot in range(n):
        order = pcs[rot:] + pcs[:rot]
        for base in range(lo, lo + 12):
            if base % 12 != order[0]:
                continue
            notes = [base]
            for pc in order[1:]:
                nxt = notes[-1] + 1
                while nxt % 12 != pc:
                    nxt += 1
                notes.append(nxt)
            variants = [notes]
            if spread and len(notes) >= 4:
                drop2 = sorted(notes[:-2] + [notes[-2] - 12] + notes[-1:])
                variants.append(drop2)
            for v in variants:
                if v[0] >= lo and v[-1] <= hi:
                    out.append(v)
    return out


def _rough(notes, chord):
    """Penalty for voicings that sound muddy or harsh: minor 9ths between upper voices (except
    on altered dominants), seconds at the top, thirds packed low."""
    p = 0
    for i, a in enumerate(notes):
        for b in notes[i + 1:]:
            if b - a == 13 and family(chord.quality) != "altered":
                p += 6
    if len(notes) >= 2 and notes[-1] - notes[-2] == 1:
        p += 5
    for a, b in zip(notes, notes[1:]):
        if a < 52 and b - a <= 4:
            p += 3
    return p


def voice(chord, prev, lo=52, hi=79, style="close", top_target=None):
    """Upper notes for `chord`, closest to `prev` (the last voicing) so voices move by step."""
    ivs = upper_intervals(chord, style)
    cands = _candidates(chord, ivs, lo, hi, style in ("spread", "open", "rootless"))
    if not cands:
        cands = _candidates(chord, ivs, lo - 6, hi + 6, False)
    best, best_cost = None, None
    for c in cands:
        cost = _rough(c, chord) * 2
        if prev:
            # Pair voices from the top down; every semitone moved costs.
            a, b = sorted(prev, reverse=True), sorted(c, reverse=True)
            for i in range(min(len(a), len(b))):
                cost += abs(a[i] - b[i])
            cost += abs(len(a) - len(b)) * 2
        else:
            centre = (lo + hi) / 2
            cost += abs((c[0] + c[-1]) / 2 - centre)
        if top_target is not None:
            cost += abs(c[-1] - top_target) * 0.8
        if best_cost is None or cost < best_cost:
            best, best_cost = c, cost
    return best


def bass_note(pc, lo=36, hi=47):
    n = lo
    while n % 12 != pc % 12:
        n += 1
    return n if n <= hi else n - 12
