"""Writes the notes of a pattern: chord comping, basslines and melodies over a chord timeline.

Times are in beats (floats) until the very end, where they become ticks at 480 PPQ with the
pattern's swing and a small, seeded human feel. Every part is deterministic for a given seed.
"""

import math

import theory
from smf import PPQ


# ------------------------------------------------------------------------------- timeline

def timeline(prog, beats_per_bar):
    """'Cm9 | Abmaj7 . G7 | ...' → [(chord, start, end)]. Chords inside a bar share it equally;
    '.' holds the chord before it for one more share (so 'Dm9 . . G7' is 3 beats + 1)."""
    out = []
    bars = [b.split() for b in prog.split("|")]
    for i, bar in enumerate(bars):
        share = beats_per_bar / len(bar)
        for j, tok in enumerate(bar):
            start = i * beats_per_bar + j * share
            if tok == ".":
                c, s, _ = out[-1]
                out[-1] = (c, s, start + share)
            else:
                out.append((theory.parse_chord(tok), start, start + share))
    return out, len(bars)


def chord_at(tl, beat):
    for c, s, e in tl:
        if s - 1e-6 <= beat < e - 1e-6:
            return c, s, e
    return tl[-1]


def next_chord(tl, beat):
    for i, (c, s, e) in enumerate(tl):
        if s - 1e-6 <= beat < e - 1e-6:
            return tl[(i + 1) % len(tl)]
    return tl[0]


def local_scale(scale_pcs, chord):
    """The key's scale bent to the chord: a chord tone outside the scale replaces its neighbour."""
    pcs = set(scale_pcs)
    for ct in chord.pcs:
        if ct not in pcs:
            for n in ((ct + 1) % 12, (ct - 1) % 12):
                if n in pcs and n not in chord.pcs:
                    pcs.discard(n)
            pcs.add(ct)
    return sorted(pcs)


# -------------------------------------------------------------------------------- chords


def fit(v, chord, n):
    """At most n notes of a voicing for a figure that only reaches n: the third and seventh stay,
    then the top notes."""
    if len(v) <= n:
        return v
    guide = [x for x in v if (x - chord.root) % 12 in (chord.third() % 12, chord.seventh() % 12)]
    rest = [x for x in sorted(v, reverse=True) if x not in guide]
    return sorted((guide + rest)[:n])

# Comp rhythms: per bar (or two bars) a list of (beat, length, velocity). 'held' styles play each
# chord once, held to its end. Arp styles break the voicing into single notes.
COMP = {
    "keys_ballad": [[(0, 1.4, 92), (1.5, 0.45, 70), (2, 1.4, 86), (3.5, 0.45, 72)]],
    "neo_lazy": [[(0, 1.2, 90), (1.75, 0.5, 58), (2.5, 1.1, 82), (3.75, 0.2, 60)],
                 [(0, 0.7, 86), (0.75, 1.0, 72), (2.5, 1.3, 84)]],
    "pop_pulse": [[(b * 0.5, 0.45, 96 if b % 2 == 0 else 78) for b in range(8)]],
    "pop_sync": [[(0, 0.7, 98), (0.75, 0.7, 84), (1.5, 0.95, 90), (2.5, 0.45, 82), (3, 0.95, 92)]],
    "dembow": [[(0, 0.7, 100), (0.75, 0.7, 84), (1.5, 0.45, 90), (2, 0.7, 98), (2.75, 0.7, 84), (3.5, 0.45, 90)]],
    "bossa": [[(0, 0.45, 82), (1.5, 0.9, 76), (3, 0.45, 80)], [(0.5, 0.9, 74), (2, 0.45, 80), (3.5, 0.45, 76)]],
    "cumbia": [[(0, 0.4, 92), (0.5, 0.3, 70), (1.5, 0.3, 74), (2, 0.4, 88), (2.5, 0.3, 70), (3.5, 0.3, 74)]],
    "bolero": [[(0, 1.0, 84), (1, 0.45, 66), (1.5, 0.45, 70), (2, 1.0, 80), (3, 0.9, 72)]],
    "amapiano": [[(0, 0.6, 94), (0.75, 0.6, 80), (1.5, 1.0, 88), (2.75, 0.5, 78), (3.5, 0.45, 82)],
                 [(0.5, 0.5, 80), (1.25, 0.6, 86), (2, 1.0, 92), (3, 0.5, 78), (3.75, 0.2, 70)]],
    "afro_stab": [[(0.75, 0.4, 92), (1.5, 0.4, 84), (2.75, 0.4, 90), (3.5, 0.4, 84)]],
    "gqom_stab": [[(0, 0.3, 104), (0.75, 0.3, 88), (1.5, 0.3, 96), (3, 0.3, 90)],
                  [(0.5, 0.3, 90), (1.5, 0.3, 98), (2.25, 0.3, 86), (3.25, 0.5, 92)]],
    "kwaito": [[(0.5, 0.4, 88), (1.5, 0.4, 84), (2.5, 0.4, 88), (3.5, 0.4, 82)]],
    "rock8": [[(b * 0.5, 0.45, 108 if b in (0, 4) else 90 if b % 2 == 0 else 80) for b in range(8)]],
    "rock_drive": [[(0, 1.4, 110), (1.5, 0.45, 92), (2, 0.9, 104), (3, 0.45, 90), (3.5, 0.45, 96)]],
    "funk16": [[(0, 0.2, 100), (0.75, 0.2, 80), (1.5, 0.45, 92), (2.25, 0.2, 76), (2.5, 0.2, 84), (3.5, 0.45, 90)],
               [(0.25, 0.2, 76), (0.75, 0.2, 86), (1.5, 0.2, 90), (2, 0.45, 96), (3, 0.2, 80), (3.75, 0.2, 84)]],
    "charleston": [[(0, 0.6, 84), (1.5, 0.5, 78)], [(1, 0.4, 72), (2.5, 1.2, 80)]],
    "waltz": [[(0, 0.9, 80), (2, 0.6, 70)], [(1, 0.45, 70), (1.5, 1.4, 76)]],
    "house_off": [[(0.5, 0.3, 96), (1.5, 0.3, 92), (2.5, 0.3, 96), (3.5, 0.3, 90)]],
    "house_piano": [[(0, 0.45, 104), (0.75, 0.45, 90), (1.5, 0.7, 98), (2.5, 0.45, 92), (3, 0.7, 96)]],
    "deep_stab": [[(0, 0.9, 92), (1.75, 0.45, 76), (2.5, 0.25, 70), (3.25, 0.7, 84)]],
    "trance_gate": [[(b * 0.25, 0.18, 100 if b % 4 == 0 else 72 if b % 2 else 86) for b in range(16)]],
    "synth_pulse8": [[(b * 0.5, 0.42, 92 if b % 2 == 0 else 80) for b in range(8)]],
    "future_chop": [[(0, 0.5, 104), (0.75, 0.5, 92), (1.5, 0.25, 84), (2, 0.5, 100), (2.75, 0.5, 90), (3.5, 0.45, 94)]],
    "techno_stab": [[(0.5, 0.2, 98), (1.75, 0.2, 86), (3, 0.2, 94)], [(0.25, 0.2, 90), (1.5, 0.2, 96), (2.75, 0.2, 84), (3.5, 0.2, 92)]],
    "gospel": [[(0, 1.4, 96), (1.5, 0.45, 74), (2, 0.45, 82), (2.75, 1.2, 90)]],
}

ARPS = {
    # name: (step in beats, index pattern over voicing notes low→high, gate)
    "arp_up16": (0.25, [0, 1, 2, 3], 0.9),
    "arp_updown8": (0.5, [0, 1, 2, 3, 2, 1], 0.95),
    "arp_trip": (1 / 3, [0, 2, 1, 3, 2, 1], 0.85),
    "arp_trance": (0.25, [0, 2, 1, 3, 2, 4, 3, 2], 0.6),
    "arp_ballad8": (0.5, [-1, 0, 1, 2, 3, 2, 1, 0], 1.0),
    "arp_bachata": (0.5, [-1, 2, 1, 2, 0, 2, 1, 2], 0.8),
}

HELD = {"pad", "pad_roll"}
KEYS_FEEL = {"pad_roll", "keys_ballad", "neo_lazy", "bolero", "gospel", "waltz", "charleston", "bossa", "amapiano"}


def chords_part(tl, bars, bpb, style, voicing="close", lo=52, hi=79, left_hand=True):
    """Chord comping: [(start_beat, length, pitch, velocity, roll_index)]."""
    notes = []
    prev = None
    voicings = []
    for c, s, e in tl:
        v = theory.voice(c, prev, lo, hi, voicing)
        voicings.append(v)
        prev = v
    def voicing_for(beat):
        for (c, s, e), v in zip(tl, voicings):
            if s - 1e-6 <= beat < e - 1e-6:
                return c, s, e, v
        c, s, e = tl[-1]
        return c, s, e, voicings[-1]
    total = bars * bpb
    lh_lo, lh_hi = (36, 47) if left_hand == "low" else (40, 51)

    def add_chord(start, length, vel, c, v, roll):
        for k, p in enumerate(v):
            top = k == len(v) - 1
            nv = vel + (4 if top else -6 if 0 < k < len(v) - 1 else 0)
            notes.append((start, length, p, nv, k if roll else 0))
        if left_hand:
            notes.append((start, length, theory.bass_note(c.bass, lh_lo, lh_hi), vel - 4, 0))

    if style in HELD:
        for (c, s, e), v in zip(tl, voicings):
            add_chord(s, e - s - 0.02, 84, c, v, style == "pad_roll")
        return notes
    if style in ARPS:
        step, order, gate = ARPS[style]
        reach = max(order) + 1
        for (c, s, e), v in zip(tl, voicings):
            t, i = s, 0
            v = fit(v, c, reach)
            ext = v + [v[1] + 12] if len(v) > 2 else v + [v[0] + 12]
            steps = int(round((e - s) / step))
            # A chord too short for the whole figure plays its notes straight up, so none is lost.
            chord_order = order if steps >= len(order) else list(range(len(v)))
            if steps > len(v) and -1 in order and chord_order is not order:
                chord_order = [-1] + chord_order
            while t < e - 1e-6:
                idx = chord_order[i % len(chord_order)]
                pitch = theory.bass_note(c.bass, 40, 51) if idx == -1 else ext[idx % len(ext)]
                vel = 92 if abs(t - round(t)) < 1e-6 else 74
                notes.append((t, min(step * gate, e - t), pitch, vel, 0))
                t += step
                i += 1
            if left_hand and not style.startswith("arp_bachata") and not style.startswith("arp_ballad"):
                notes.append((s, e - s - 0.02, theory.bass_note(c.bass, 36, 47), 80, 0))
        return notes
    if style == "montuno":
        # Piano montuno: single voicing notes doubled an octave down, syncopated against the clave.
        pattern = [[0.5, 1, 1.5, 2.5, 3, 3.5], [0, 0.5, 1.5, 2, 3, 3.5]]
        order = [0, 2, 1, 2, 0, 2, 1, 3]
        i = 0
        hits_in = {}
        for bar in range(bars):
            for b in pattern[bar % 2]:
                t = bar * bpb + b
                c, s, e, v = voicing_for(t + 0.5 if b == 3.5 else t)  # last 8th pushes into the next chord
                # Each chord's first two hits are its third and seventh, so a quick change still names it.
                k = hits_in.get(s, 0)
                hits_in[s] = k + 1
                guides = [n for n in v if (n - c.root) % 12 in (c.third() % 12, c.seventh() % 12)]
                seq = guides + [v[o % len(v)] for o in order]
                top = seq[k] if k < len(guides) else v[order[i % len(order)] % len(v)]
                vel = 96 if b in (0.5, 2.5) else 80
                length = 0.65 if b == 3.5 else 0.4      # the pushed note rings into its chord
                notes.append((t, length, top, vel, 0))
                notes.append((t, length, top - 12, vel - 10, 0))
                i += 1
        return notes
    pattern = COMP[style]
    struck = []
    for bar in range(bars):
        hits = pattern[bar % len(pattern)]
        for hi_, (b, length, vel) in enumerate(hits):
            t = bar * bpb + b
            if t >= total:
                continue
            c, s, e, v = voicing_for(t)
            # A hit an eighth or less before a chord change pushes the next chord in early.
            if e - t <= 0.5 + 1e-6 and abs(t - round(t)) > 1e-6 and e < total + 1e-6:
                nc, ns, ne, nv = voicing_for(e % total)
                c, v = nc, nv
                length = max(length, e - t + 0.45)   # a pushed chord rings on into its bar
            nxt = hits[hi_ + 1][0] + bar * bpb if hi_ + 1 < len(hits) else (bar + 1) * bpb + pattern[(bar + 1) % len(pattern)][0][0]
            length = min(length, nxt - t - 0.02, total - t - 0.02)
            add_chord(t, length, vel, c, v, style in KEYS_FEEL)
            struck.append((t, c))
    # A chord the rhythm never lands on (a quick change between hits) is struck where it starts.
    for (c, s, e), v in zip(tl, voicings):
        if any(sc is c for _, sc in struck):
            continue
        later = [t for t, _ in struck if t > s + 1e-6]
        length = min(e - s, (min(later) if later else total) - s) - 0.02
        add_chord(s, length, 82, c, v, style in KEYS_FEEL)
    return notes


# ---------------------------------------------------------------------------------- bass

# (beat, length, degree, velocity, glide) per bar; degree: R root, O octave, 5 fifth, 7 seventh,
# 3 third, A approach to the next chord, N next chord's root (anticipation), S scale step up.
BASS = {
    "trap808": [[(0, 1.4, "R", 112, False), (1.75, 0.25, "R", 96, False), (2.5, 0.9, "O", 104, True), (3.5, 0.45, "R", 98, False)],
                [(0, 0.7, "R", 110, False), (0.75, 1.1, "R", 100, True), (2, 0.25, "5", 92, False), (2.25, 1.2, "R", 102, False), (3.75, 0.25, "A", 90, False)]],
    "dark808": [[(0, 2.4, "R", 115, True), (2.5, 0.4, "R", 98, False), (3.25, 0.7, "S", 100, False)],
                [(0, 0.45, "R", 112, False), (0.5, 1.4, "O", 104, True), (2, 1.0, "R", 106, False), (3, 0.25, "R", 94, False), (3.5, 0.45, "A", 96, False)]],
    "rnb": [[(0, 1.4, "R", 104, False), (1.75, 0.25, "R", 80, False), (2, 0.9, "5", 96, False), (3, 0.45, "7", 88, False), (3.5, 0.45, "A", 90, False)]],
    "neo": [[(0, 0.9, "R", 104, False), (1.25, 0.2, "R", 60, False), (1.5, 0.45, "5", 90, False), (2.5, 0.7, "O", 96, True), (3.25, 0.2, "7", 70, False), (3.5, 0.45, "A", 88, False)],
            [(0, 1.4, "R", 102, False), (1.75, 0.25, "3", 70, False), (2.25, 0.7, "5", 92, False), (3, 0.45, "S", 84, False), (3.75, 0.2, "A", 80, False)]],
    "pop": [[(b * 0.5, 0.42, "R", 100 if b % 2 == 0 else 86, False) for b in range(7)] + [(3.5, 0.42, "A", 90, False)]],
    "pop_half": [[(0, 1.4, "R", 104, False), (1.5, 0.45, "R", 88, False), (2, 1.0, "5", 96, False), (3, 0.45, "O", 90, False), (3.5, 0.45, "A", 92, False)]],
    "dembow": [[(0, 0.7, "R", 110, False), (0.75, 0.7, "R", 96, False), (1.5, 0.45, "5", 100, False), (2, 0.7, "R", 108, False), (2.75, 0.7, "O", 96, False), (3.5, 0.45, "5", 98, False)]],
    "tumbao": [[(1.5, 1.45, "5", 100, False), (3, 0.95, "N", 106, False)]],
    "bossa": [[(0, 1.4, "R", 96, False), (1.5, 0.45, "5", 84, False), (2, 1.4, "5", 90, False), (3.5, 0.45, "R", 84, False)]],
    "cumbia": [[(0, 0.9, "R", 104, False), (1, 0.45, "5", 92, False), (2, 0.9, "R", 102, False), (3, 0.45, "5", 92, False), (3.5, 0.45, "3", 88, False)]],
    "bolero": [[(0, 1.4, "R", 92, False), (2, 0.9, "5", 84, False), (3, 0.9, "A", 82, False)]],
    "log": [[(0, 0.2, "R", 110, False), (0.75, 0.45, "O", 100, True), (1.5, 0.2, "R", 104, False), (2.25, 0.45, "5", 96, False), (3, 0.7, "R", 108, True), (3.75, 0.2, "7", 92, False)],
            [(0.5, 0.2, "R", 104, False), (0.75, 0.45, "R", 98, False), (1.5, 0.7, "O", 106, True), (2.5, 0.2, "5", 94, False), (2.75, 0.45, "R", 102, False), (3.5, 0.45, "S", 96, False)]],
    "afro": [[(0.5, 0.2, "R", 100, False), (1, 0.2, "R", 92, False), (1.75, 0.45, "O", 104, False), (2.5, 0.2, "R", 96, False), (3.25, 0.45, "5", 100, False)]],
    "gqom": [[(0, 0.45, "R", 112, False), (0.75, 0.2, "R", 96, False), (2, 0.45, "R", 108, False), (2.75, 0.7, "3", 100, True), (3.5, 0.45, "R", 98, False)],
             [(0, 0.2, "R", 110, False), (0.5, 0.45, "O", 98, False), (1.5, 0.45, "R", 104, False), (3, 0.9, "S", 100, False)]],
    "kwaito": [[(0.5, 0.4, "R", 100, False), (1.5, 0.4, "R", 96, False), (2.5, 0.4, "5", 98, False), (3.25, 0.2, "O", 88, False), (3.5, 0.4, "R", 96, False)]],
    "rock": [[(b * 0.5, 0.45, "R", 108 if b % 2 == 0 else 94, False) for b in range(6)] + [(3, 0.45, "5", 100, False), (3.5, 0.45, "O", 98, False)]],
    "rock_gallop": [[(0, 0.45, "R", 110, False), (0.5, 0.2, "R", 92, False), (0.75, 0.2, "R", 92, False), (1, 0.45, "R", 104, False), (1.5, 0.2, "R", 90, False), (1.75, 0.2, "R", 90, False),
                     (2, 0.45, "5", 106, False), (2.5, 0.2, "5", 92, False), (2.75, 0.2, "5", 92, False), (3, 0.45, "O", 104, False), (3.5, 0.45, "A", 96, False)]],
    "gfunk": [[(0, 0.7, "R", 108, False), (0.75, 0.2, "O", 92, False), (1.5, 0.45, "R", 100, False), (2.25, 0.2, "7", 86, False), (2.5, 0.7, "5", 98, True), (3.5, 0.2, "R", 90, False), (3.75, 0.2, "A", 88, False)],
              [(0, 1.1, "R", 106, True), (1.25, 0.2, "O", 90, False), (1.75, 0.45, "R", 98, False), (2.5, 0.45, "3", 92, False), (3, 0.45, "5", 96, False), (3.5, 0.45, "A", 92, False)]],
    "house": [[(0.5, 0.35, "R", 104, False), (1.5, 0.35, "R", 100, False), (2.5, 0.35, "O", 104, False), (3.5, 0.35, "R", 98, False)]],
    "house_disco": [[(0, 0.2, "R", 96, False), (0.5, 0.35, "O", 104, False), (1, 0.2, "R", 92, False), (1.5, 0.35, "O", 102, False), (2, 0.2, "R", 96, False), (2.5, 0.35, "O", 104, False), (3, 0.2, "5", 92, False), (3.5, 0.35, "O", 100, False)]],
    "deep": [[(0, 0.4, "R", 104, False), (0.75, 0.2, "R", 86, False), (1.5, 0.45, "O", 98, False), (2.5, 0.2, "5", 90, False), (2.75, 0.45, "7", 94, False), (3.5, 0.45, "R", 96, False)]],
    "trance_off": [[(b * 0.5 + 0.25, 0.2, "R", 100, False) for b in range(8)] + [(b * 0.5 + 0.5, 0.2, "R", 88, False) for b in range(7)]],
    "synthwave": [[(b * 0.5, 0.42, "R" if b % 2 == 0 else "O", 100 if b % 2 == 0 else 88, False) for b in range(8)]],
    "dnb": [[(0, 1.4, "R", 110, False), (1.75, 0.2, "R", 92, False), (2.5, 1.4, "5", 100, True)],
            [(0, 0.7, "R", 108, False), (0.75, 1.0, "O", 98, True), (2.25, 0.25, "R", 90, False), (2.5, 1.4, "R", 104, False)]],
    "techno": [[(0.25, 0.2, "R", 100, False), (0.75, 0.2, "R", 92, False), (1.25, 0.2, "R", 100, False), (1.75, 0.2, "R", 92, False),
                (2.25, 0.2, "R", 100, False), (2.75, 0.2, "O", 92, False), (3.25, 0.2, "R", 100, False), (3.75, 0.2, "5", 92, False)]],
    "downtempo": [[(0, 2.4, "R", 98, False), (2.5, 0.45, "5", 84, False), (3, 0.9, "O", 90, True)]],
    "waltz": [[(0, 0.9, "R", 96, False), (1, 0.9, "5", 86, False), (2, 0.9, "A", 84, False)]],
}

BASS_RANGE = {"trap808": (28, 39), "dark808": (28, 39), "log": (30, 41), "dnb": (28, 39), "gqom": (29, 40),
              "techno": (31, 42), "downtempo": (28, 39)}


def _deg(c, deg, root, scale_pcs):
    if deg == "R":
        return root
    if deg == "O":
        return root + 12
    if deg == "5":
        return root + c.fifth()
    if deg == "7":
        s = c.seventh()
        return root + (s if s < 12 else 12)
    if deg == "3":
        return root + c.third()
    if deg == "S":
        loc = local_scale(scale_pcs, c)
        for k in range(1, 4):
            if (root + k) % 12 in loc:
                return root + k
        return root + 2
    return root


def bass_part(tl, bars, bpb, style, scale_pcs, rng):
    lo, hi = BASS_RANGE.get(style, (33, 44))
    total = bars * bpb
    out = []
    if style == "walking":
        return walking(tl, bars, bpb, scale_pcs, rng)
    pattern = BASS[style]
    for bar in range(bars):
        for b, length, deg, vel, glide in pattern[bar % len(pattern)]:
            t = bar * bpb + b
            if t >= total:
                continue
            c, s, e = chord_at(tl, t)
            nc, ns, ne = next_chord(tl, t)
            # An off-beat note an eighth or less before a chord change lands on the new root.
            if deg in ("R", "O", "5") and e - t <= 0.5 + 1e-6 and abs(t - round(t)) > 1e-6:
                c = nc
            if deg == "N":
                c = nc if e - t <= bpb / 2 + 1e-6 else c
                deg = "R"
            root = theory.bass_note(c.bass, lo, hi)
            if deg == "A":
                target = theory.bass_note(nc.bass, lo, hi)
                if (t + length) < e - 1e-6:   # change not coming: walk to the fifth instead
                    out.append((t, length, root + c.fifth() if root + c.fifth() <= hi + 7 else root, vel, glide))
                    continue
                step = -1 if target - 1 >= lo else 1
                out.append((t, length, target + step * (1 if rng.random() < 0.6 else 2), vel, glide))
                continue
            p = _deg(c, deg, root, scale_pcs)
            if c.bass != c.root and deg in ("5", "7", "3"):
                p = theory.bass_note(c.bass, lo, hi) + {"5": 7, "7": 12, "3": 12}[deg]
            out.append((t, length, p, vel, glide))
    # Clip each note at the next one; a glide note overlaps the next by a 32nd for legato slides.
    out.sort()
    notes = []
    for i, (t, length, p, vel, glide) in enumerate(out):
        nxt = out[i + 1][0] if i + 1 < len(out) else total
        if glide and i + 1 < len(out) and out[i + 1][2] != p and nxt - t <= length + 0.6:
            length = nxt - t + 0.125
        else:
            length = min(length, nxt - t - 0.02)
        length = min(length, total - t - 0.01)
        notes.append((t, length, p, vel, 0))
    return notes


def walking(tl, bars, bpb, scale_pcs, rng):
    lo, hi = 31, 50
    notes = []
    prev = None
    total = bars * bpb
    for beat in range(int(total)):
        c, s, e = chord_at(tl, beat)
        nc, ns, ne = next_chord(tl, beat)
        if abs(beat - s) < 1e-6:
            target = theory.bass_note(c.bass, 36, 47)
            if prev is not None and abs(target - prev) > 7:
                target += -12 if target > prev and target - 12 >= lo else 12 if target + 12 <= hi and target < prev else 0
            p = target
        elif beat + 1 >= e - 1e-6:
            nxt = theory.bass_note(nc.bass, 36, 47)
            if prev is not None and abs(nxt - prev) > 7:
                nxt += -12 if nxt > prev and nxt - 12 >= lo else 12 if nxt < prev and nxt + 12 <= hi else 0
            p = nxt + (1 if (prev or nxt) > nxt else -1)
        else:
            loc = local_scale(scale_pcs, c)
            tones = [(c.root + i) % 12 for i in c.intervals if i < 12]
            up = rng.random() < 0.5 if prev is None else (prev < 40)
            cand = [n for n in range(lo, hi + 1) if n % 12 in tones and n != prev and abs(n - (prev or 40)) <= 7]
            if rng.random() < 0.4:
                cand = [n for n in range(lo, hi + 1) if n % 12 in loc and 0 < abs(n - (prev or 40)) <= 2]
            cand.sort(key=lambda n: (abs(n - (prev or 40)) if (n > (prev or 40)) == up else 20 + abs(n - (prev or 40))))
            p = cand[0] if cand else (prev or 40)
        p = max(lo, min(hi, p))
        notes.append((float(beat), 0.92, p, 96 if beat % 2 == 0 else 86, 0))
        prev = p
    return notes


# -------------------------------------------------------------------------------- melody

# Two-bar motifs (call, answer): (beat, length). Beats run 0 … 2 × bar length.
MOTIFS = {
    "bell": ([(0, 0.5), (0.5, 0.25), (0.75, 0.25), (1.5, 0.5), (2, 1 / 3), (2 + 1 / 3, 1 / 3), (2 + 2 / 3, 1 / 3), (3, 1.0), (4.5, 0.5), (5, 0.5), (5.75, 0.25), (6, 1.5)],
             [(0, 0.25), (0.25, 0.25), (0.5, 0.5), (1.5, 0.5), (2, 0.5), (2.75, 0.25), (3, 1.0), (4.5, 1 / 6), (4 + 2 / 3, 1 / 6), (4 + 5 / 6, 1 / 6), (5, 0.5), (6, 2.0)]),
    "vocal": ([(0.5, 0.5), (1, 0.25), (1.25, 0.75), (2, 1.0), (3.5, 0.5), (4, 0.75), (4.75, 0.25), (5, 0.5), (5.5, 1.5)],
              [(0.5, 0.25), (0.75, 0.25), (1, 0.5), (1.5, 1.0), (3, 0.5), (3.5, 0.5), (4, 1.5), (6, 1.5)]),
    "neo": ([(0.25, 0.5), (0.75, 0.25), (1, 1 / 3), (1 + 1 / 3, 1 / 3), (1 + 2 / 3, 1 / 3), (2, 1.25), (3.75, 0.5), (4.5, 0.5), (5, 0.25), (5.25, 1.75)],
            [(0.5, 0.75), (1.5, 0.25), (1.75, 0.75), (2.75, 0.25), (3, 1.0), (4.25, 0.5), (4.75, 0.5), (5.5, 2.0)]),
    "pop": ([(0, 0.5), (0.5, 0.5), (1, 1.0), (2.5, 0.5), (3, 1.0), (4, 0.5), (4.5, 0.5), (5, 0.5), (5.5, 1.5)],
            [(0, 0.5), (0.5, 0.5), (1, 0.5), (1.5, 1.0), (3, 0.5), (3.5, 0.5), (4, 1.0), (5.5, 0.5), (6, 1.5)]),
    "dembow": ([(0, 0.75), (0.75, 0.75), (1.5, 0.5), (2, 0.75), (2.75, 0.75), (3.5, 0.5), (4, 0.5), (4.5, 0.5), (5, 1.0), (6, 0.75), (6.75, 1.0)],
               [(0.5, 0.25), (0.75, 0.75), (1.5, 0.5), (2.5, 0.5), (3, 1.0), (4, 0.75), (4.75, 0.75), (5.5, 2.0)]),
    "latin": ([(0, 0.5), (0.5, 0.5), (1.5, 0.5), (2, 0.5), (3, 0.5), (3.5, 1.0), (4.5, 0.5), (5, 0.5), (5.5, 0.5), (6, 1.5)],
              [(0.5, 0.5), (1, 0.5), (1.5, 1.0), (2.5, 0.5), (3, 1.5), (4.5, 0.5), (5, 0.5), (6, 1.5)]),
    "pluck": ([(0, 0.25), (0.75, 0.25), (1.5, 0.5), (2.25, 0.25), (2.75, 0.5), (3.5, 0.25), (4, 0.25), (4.75, 0.25), (5.5, 0.5), (6.25, 0.25), (6.75, 0.75)],
              [(0.5, 0.25), (0.75, 0.25), (1.5, 0.25), (2, 0.5), (3, 0.25), (3.25, 0.5), (4.5, 0.25), (5, 0.5), (5.75, 0.25), (6, 1.0)]),
    "riff": ([(0, 0.45), (0.5, 0.45), (1, 0.2), (1.25, 0.2), (1.5, 0.45), (2, 0.45), (2.5, 0.2), (2.75, 0.2), (3, 0.9),
              (4, 0.45), (4.5, 0.45), (5, 0.2), (5.25, 0.2), (5.5, 0.45), (6, 0.9), (7, 0.45), (7.5, 0.45)],
             [(0, 0.45), (0.5, 0.45), (1, 0.45), (1.5, 0.2), (1.75, 0.2), (2, 0.9), (3, 0.45), (3.5, 0.45),
              (4, 0.45), (4.5, 0.2), (4.75, 0.2), (5, 0.45), (5.5, 0.45), (6, 1.9)]),
    "whine": ([(0, 1.75), (2, 0.5), (2.5, 1.5), (4.5, 1.0), (5.5, 2.0)],
              [(0.5, 1.5), (2, 1.0), (3, 1.0), (4, 2.5), (6.5, 1.0)]),
    "house": ([(0, 0.45), (0.75, 0.45), (1.5, 0.95), (2.5, 0.45), (3, 0.45), (4, 0.45), (4.75, 0.45), (5.5, 1.5)],
              [(0.5, 0.45), (1, 0.45), (1.5, 0.45), (2.5, 0.95), (4, 0.45), (4.75, 0.45), (5.5, 0.45), (6, 1.5)]),
    "deep": ([(0.5, 1.0), (1.75, 0.25), (2, 1.5), (4.75, 0.75), (5.5, 2.0)],
             [(0, 0.75), (0.75, 0.75), (1.5, 2.0), (4, 0.5), (4.5, 0.5), (5, 2.5)]),
    "jazzhead": ([(0, 0.5), (0.5, 0.5), (1, 0.5), (1.5, 1.5), (3.5, 0.5), (4, 1.0), (5, 0.5), (5.5, 2.0)],
                 [(0.5, 0.5), (1, 0.5), (1.5, 0.5), (2, 1.0), (3.5, 0.5), (4, 0.5), (4.5, 0.5), (5, 2.5)]),
    "anthem": ([(0, 1.0), (1, 0.5), (1.5, 1.5), (3, 1.0), (4, 1.0), (5, 1.0), (6, 2.0)],
               [(0, 0.5), (0.5, 0.5), (1, 1.0), (2, 1.0), (3, 1.0), (4, 2.0), (6, 1.5)]),
    "waltz": ([(0, 1.0), (1, 0.5), (1.5, 0.5), (2, 1.0), (3, 2.0), (5, 1.0)],
              [(0, 0.5), (0.5, 0.5), (1, 1.0), (2, 1.0), (3, 3.0)]),
}

STYLE_RANGE = {"bell": (72, 93), "riff": (52, 69), "whine": (67, 86), "deep": (62, 79), "jazzhead": (64, 84),
               "bebop": (60, 82), "arp16": (60, 86), "arp_trip": (67, 88)}


def _pick(cands, prev, target, rng, leap_ok=7):
    best = []
    for n in cands:
        iv = abs(n - prev) if prev is not None else 0
        cost = abs(n - target) * 0.35
        if prev is not None:
            cost += {0: 1.2, 1: 0.2, 2: 0.0, 3: 0.4, 4: 0.6, 5: 1.0}.get(iv, 1.6 + (iv - 5) * 0.6)
            if iv > leap_ok:
                cost += 4
        best.append((cost + rng.random() * 0.9, n))
    best.sort()
    return best[0][1]


def melody_scale(scale_pcs, chord, tonic_pc):
    """The bent scale for a melody note; a raised leading tone (harmonic minor) is only sung over
    a chord that holds it, the flat seventh otherwise."""
    loc = local_scale(scale_pcs, chord)
    lead = (tonic_pc + 11) % 12
    if lead in loc and lead not in chord.pcs and (tonic_pc + 3) % 12 in scale_pcs:
        loc = sorted((set(loc) - {lead}) | {(tonic_pc + 10) % 12})
    return loc


def melody_part(tl, bars, bpb, style, scale_pcs, tonic_pc, rng):
    lo, hi = STYLE_RANGE.get(style, (65, 84))
    if style == "arp16":
        return arp_melody(tl, bars, bpb, lo, hi, rng, 0.25, [0, 1, 2, 3, 4, 3, 2, 1])
    if style == "arp_trip":
        return arp_melody(tl, bars, bpb, lo, hi, rng, 1 / 3, [0, 1, 2, 3, 2, 1])
    if style == "bebop":
        return bebop(tl, bars, bpb, scale_pcs, rng)
    call, answer = MOTIFS[style]
    block = 2 * bpb
    centre = (lo + hi) // 2
    notes = []
    first_call = None
    blocks = bars // 2
    for k in range(blocks):
        rhythm = call if k % 2 == 0 else answer
        base = k * block
        last_block = k == blocks - 1
        if k >= 2 and k % 2 == 0 and first_call:
            # Repeat the call over the new chords: strong notes move to the nearest chord tone.
            for (t, length, p, vel, _) in first_call:
                c, s, e = chord_at(tl, base + t)
                loc = melody_scale(scale_pcs, c, tonic_pc)
                strong = abs((t % 1)) < 1e-6 or length >= 1
                pcs = c.pcs if strong else loc
                if p % 12 not in pcs:
                    p = min((n for n in range(p - 3, p + 4) if n % 12 in pcs), key=lambda n: abs(n - p))
                notes.append((base + t, length, p, vel, 0))
            continue
        prev = notes[-1][2] if notes else None
        made = []
        for i, (t, length) in enumerate(rhythm):
            at = base + t
            if at >= bars * bpb:
                continue
            c, s, e = chord_at(tl, at)
            loc = melody_scale(scale_pcs, c, tonic_pc)
            strong = abs(t % 1) < 1e-6 or length >= 1
            pos = i / max(1, len(rhythm) - 1)
            arch = math.sin(math.pi * pos)
            target = centre - 3 + arch * 6 + (2 if k % 2 else 0)
            final = last_block and i == len(rhythm) - 1
            if final:
                pcs = [p for p in c.pcs if p == tonic_pc] or [c.root]
            elif strong:
                pcs = c.pcs
            else:
                pcs = loc
            cands = [n for n in range(lo, hi + 1) if n % 12 in pcs]
            if style == "bell" and prev is not None and rng.random() < 0.3 and prev % 12 in loc:
                p = prev                              # bells repeat notes
            else:
                p = _pick(cands, prev, target, rng)
            vel = int(78 + 18 * arch + (8 if strong else 0))
            made.append((at - base, length, p, vel))
            notes.append((at, length * (0.92 if style != "whine" else 1.0), p, vel, 0))
            prev = p
        if k == 0:
            first_call = [(t, l, p, v, 0) for (t, l, p, v) in made]
    if style == "whine":
        notes = add_slides(notes, tl, scale_pcs)
    return notes


def add_slides(notes, tl, scale_pcs):
    """A short grace note from the scale step below slides into each long note (the portamento
    lead's sound)."""
    out = []
    for t, length, p, vel, r in notes:
        if length >= 1 and t >= 0.125:
            loc = local_scale(scale_pcs, chord_at(tl, t)[0])
            below = next((p - k for k in (1, 2, 3) if (p - k) % 12 in loc), p - 2)
            out.append((t - 0.125, 0.125, below, vel - 20, 0))
        out.append((t, length, p, vel, r))
    out.sort()
    clean = []
    for i, n in enumerate(out):
        nxt = out[i + 1][0] if i + 1 < len(out) else None
        t, length, p, vel, r = n
        if nxt is not None and t + length > nxt - 0.01:
            length = max(0.06, nxt - t - 0.01)
        clean.append((t, length, p, vel, r))
    return clean


def arp_melody(tl, bars, bpb, lo, hi, rng, step, order):
    notes = []
    prev_v = None
    for c, s, e in tl:
        v = theory.voice(c, prev_v, lo + 7, lo + 26, "close")
        prev_v = v
        tones = v + [x + 12 for x in v]
        t, i = s, 0
        while t < e - 1e-6:
            p = tones[order[i % len(order)] % len(tones)]
            vel = 100 if abs(t - round(t)) < 1e-6 else 82 if abs((t * 2) - round(t * 2)) < 1e-6 else 70
            notes.append((t, min(step * 0.8, e - t - 0.01), p, vel, 0))
            t += step
            i += 1
    return notes


def bebop(tl, bars, bpb, scale_pcs, rng):
    """Eighth-note line: chord tones on the beat, scale or chromatic passing notes between, a
    rest to breathe every two bars."""
    lo, hi = 60, 82
    notes = []
    prev = 70
    total = bars * bpb
    t = 0.0
    while t < total - 1e-6:
        bar_pos = t % (2 * bpb)
        if bar_pos >= 2 * bpb - 1.5:          # breathe at the end of every two bars
            t += 0.5
            continue
        c, s, e = chord_at(tl, t)
        on_beat = abs(t - round(t)) < 1e-6
        if on_beat:
            cands = [n for n in range(lo, hi + 1) if n % 12 in c.pcs]
        else:
            nc, ns, ne = chord_at(tl, min(total - 0.01, t + 0.5))
            nxt_target = [n for n in range(lo, hi + 1) if n % 12 in nc.pcs]
            goal = min(nxt_target, key=lambda n: abs(n - prev))
            cands = [goal - 1, goal + 1] if rng.random() < 0.35 else [n for n in range(lo, hi + 1) if n % 12 in local_scale(scale_pcs, c)]
        direction = 1 if (t // 2) % 2 == 0 else -1
        target = prev + direction * 2
        p = _pick([n for n in cands if lo <= n <= hi], prev, target, rng, leap_ok=5)
        vel = 88 if on_beat else 76
        if not on_beat and rng.random() < 0.15:
            vel = 50                          # ghosted off-beat note
        notes.append((t, 0.45, p, vel, 0))
        prev = p
        t += 0.5
    return notes


# ------------------------------------------------------------------------------- to ticks

def to_ticks(notes, bpb, bars, swing=0.5, swing8=0.5, late=0, roll=0, rng=None, human=True, tight_low=48):
    """Beats → ticks with swing (16ths: `swing`, 8ths: `swing8`, 0.5 = straight), a laid-back
    offset, a roll between chord notes, and a small seeded human feel. Low notes on the beat stay
    tight. Same-pitch notes never overlap; everything ends inside the pattern."""
    total = bars * bpb * PPQ
    out = []
    for t, length, p, vel, roll_i in notes:
        start = t * PPQ
        frac = (t * 4) % 2
        if swing8 != 0.5 and abs(((t * 2) % 2) - 1) < 1e-6:
            start += (swing8 - 0.5) * 2 * (PPQ / 2) * 1.0
        elif swing != 0.5 and abs(frac - 1) < 1e-6:
            start += (swing - 0.5) * 2 * (PPQ / 4)
        start += late + roll * roll_i
        if human and rng is not None:
            if not (p < tight_low and abs(t - round(t)) < 1e-6):
                start += rng.randint(-4, 4)
            vel += rng.randint(-5, 5)
        start = int(round(max(0, start)))
        end = int(round(t * PPQ + length * PPQ + late + roll * roll_i * 0.5))
        dur = max(30, end - start)
        if start + dur > total:
            dur = total - start - 1
        if dur <= 0:
            continue
        out.append([start, dur, int(p), int(max(1, min(127, vel)))])
    out.sort()
    # Same pitch, same part: a note ends before the next one starts.
    last = {}
    for n in out:
        if n[2] in last:
            prev = last[n[2]]
            if prev[0] + prev[1] > n[0] - 1:
                prev[1] = max(10, n[0] - prev[0] - 1)
        last[n[2]] = n
    return [tuple(n) for n in out if n[1] > 0]
