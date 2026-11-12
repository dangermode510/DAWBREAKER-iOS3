#!/usr/bin/env python3
"""Synthesizes the DRUM MACHINE ERA kits' sounds (no samples: every sound is made from oscillators and noise).

Each kit gets its era's machine character: an 808-style boom and SP-style 12-bit grit for new jack swing,
80s-machine punch and gated snare for the 80s pop kits, a clean digital machine for Y2K R&B, a cheap
8-bit home keyboard for digital dancehall and a deep house-machine kick for kwaito. Pitched sounds
(kicks, toms) are tuned to C. Files are 48 kHz 16-bit stereo, peak -1 dBFS, named dm_<kit>_<kind>.wav.

Used by build_kits.py (`kits(out_dir)`); run on its own to (re)write the files:
  tools/drumkits/machine_era.py            (from the repo root)
Pure standard library, and the same output every run (fixed noise seeds).
"""
import math, os, random, struct, wave

RATE = 48000
C = {1: 32.70, 2: 65.41, 3: 130.81, 4: 261.63, 5: 523.25}

# The pads (DrumPad raw values) and the lane names the app shows.
PAD = {"kick": 0, "snare": 1, "clap": 2, "rim": 3, "hat": 4, "openhat": 5, "tomlow": 9, "tomhigh": 10, "cymbal": 11}
KIND = {"kick": "KICK", "snare": "SNARE", "clap": "CLAP", "rim": "RIM", "hat": "HIHAT", "openhat": "OPEN HAT",
        "tomlow": "TOM", "tomhigh": "TOM", "cymbal": "CYMBAL"}

# Machine character a kit: bits / hold (sample-rate reduction) / drive, and its voices' settings.
MACHINES = {
    # New jack swing: 808 boom kick, SP-style 12-bit 26 kHz grit, tight snappy snare.
    "sp808": {"bits": 12, "hold": 2, "drive": 1.6,
              "kick": dict(f=C[1] * 1.5, sweep=3.2, decay=0.55, click=0.25),
              "snare": dict(tone=(180, 330), noise=0.75, decay=0.16, hp=900),
              "clap": dict(decay=0.18, bp=1100), "rim": dict(f=(1700, 820), decay=0.03),
              "hat": dict(decay=0.045), "openhat": dict(decay=0.32), "cymbal": dict(decay=1.3)},
    # Y2K R&B: clean digital machine, round short kick, crisp snare and rim.
    "digital": {"bits": 16, "hold": 1, "drive": 1.2,
                "kick": dict(f=C[2], sweep=2.6, decay=0.32, click=0.4),
                "snare": dict(tone=(200, 360), noise=0.6, decay=0.13, hp=1500),
                "clap": dict(decay=0.15, bp=1400), "rim": dict(f=(1900, 900), decay=0.025),
                "hat": dict(decay=0.035), "openhat": dict(decay=0.25), "cymbal": dict(decay=1.1)},
    # 80s pop: 80s-machine punch, big gated snare, tuned toms, long crash.
    "eighties": {"bits": 12, "hold": 1, "drive": 1.8,
             "kick": dict(f=C[2], sweep=3.6, decay=0.24, click=0.5),
             "snare": dict(tone=(190, 290), noise=0.85, decay=0.42, hp=700, gate=0.30),
             "clap": dict(decay=0.22, bp=1000), "rim": dict(f=(1600, 760), decay=0.03),
             "hat": dict(decay=0.05), "openhat": dict(decay=0.38),
             "tomlow": dict(f=C[3], sweep=1.5, decay=0.45), "tomhigh": dict(f=C[4], sweep=1.5, decay=0.38),
             "cymbal": dict(decay=1.6)},
    # Digital dancehall: cheap home-keyboard machine, 8-bit, square tones.
    "toybox": {"bits": 8, "hold": 2, "drive": 2.2, "square": True,
              "kick": dict(f=C[2], sweep=2.0, decay=0.2, click=0.2),
              "snare": dict(tone=(220, 440), noise=0.5, decay=0.12, hp=1200),
              "clap": dict(decay=0.12, bp=1300), "rim": dict(f=(1500, 750), decay=0.04),
              "hat": dict(decay=0.03), "openhat": dict(decay=0.2), "cymbal": dict(decay=0.8)},
    # Kwaito: deep house-machine kick, soft snare, airy hats.
    "house": {"bits": 16, "hold": 1, "drive": 1.4,
              "kick": dict(f=C[1] * 1.5, sweep=4.0, decay=0.45, click=0.35),
              "snare": dict(tone=(170, 310), noise=0.55, decay=0.18, hp=800),
              "clap": dict(decay=0.2, bp=1150), "rim": dict(f=(1650, 800), decay=0.03),
              "hat": dict(decay=0.05), "openhat": dict(decay=0.35), "cymbal": dict(decay=1.2)},
}

# The eight kits: machine and the pads they play (a clap added to each: every machine of the era had one).
KITS = {
    "new-jack-89":       ("sp808",   ["kick", "snare", "clap", "hat", "openhat"]),
    "swingbeat-91":      ("sp808",   ["kick", "snare", "clap", "hat", "openhat"]),
    "y2k-rnb":           ("digital", ["kick", "snare", "clap", "rim", "hat", "openhat"]),
    "gated-85":          ("eighties",    ["kick", "snare", "clap", "hat", "openhat", "tomlow", "tomhigh", "cymbal"]),
    "synth-anthem-84":   ("eighties",    ["kick", "snare", "clap", "hat", "openhat", "tomlow", "tomhigh", "cymbal"]),
    "mall-music-86":     ("eighties",    ["kick", "snare", "clap", "hat", "openhat", "tomlow", "tomhigh", "cymbal"]),
    "digital-riddim-85": ("toybox",   ["kick", "snare", "clap", "hat"]),
    "kwaito-99":         ("house",   ["kick", "snare", "clap", "hat", "openhat"]),
}
# Small per-kit differences so two kits on one machine don't sound alike.
VARIATION = {"swingbeat-91": 0.9, "synth-anthem-84": 1.12, "mall-music-86": 0.86}


# MARK: Building blocks

def env(n, decay, attack=0.001):
    a = max(1, int(attack * RATE))
    k = math.exp(-1.0 / max(1.0, decay * RATE / 5.0))  # ~ -43 dB at `decay`
    out, g = [], 1.0
    for i in range(n):
        out.append((i / a if i < a else 1.0) * g)
        if i >= a:
            g *= k
    return out

def osc(f_start, f_end, n, square=False, sweep_time=0.04):
    out, ph = [], 0.0
    for i in range(n):
        t = i / RATE
        f = f_end + (f_start - f_end) * math.exp(-t / sweep_time)
        ph += 2 * math.pi * f / RATE
        s = math.sin(ph)
        out.append((1.0 if s >= 0 else -1.0) * 0.6 if square else s)
    return out

def noise(n, seed):
    r = random.Random(seed)
    return [r.uniform(-1, 1) for _ in range(n)]

def biquad(x, kind, f, q=0.707):
    w = 2 * math.pi * f / RATE
    cw, sw = math.cos(w), math.sin(w)
    al = sw / (2 * q)
    if kind == "hp":
        b = [(1 + cw) / 2, -(1 + cw), (1 + cw) / 2]
    elif kind == "lp":
        b = [(1 - cw) / 2, 1 - cw, (1 - cw) / 2]
    else:  # band pass, 0 dB peak
        b = [al, 0.0, -al]
    a = [1 + al, -2 * cw, 1 - al]
    b = [v / a[0] for v in b]; a1, a2 = a[1] / a[0], a[2] / a[0]
    y, x1, x2, y1, y2 = [], 0.0, 0.0, 0.0, 0.0
    for v in x:
        o = b[0] * v + b[1] * x1 + b[2] * x2 - a1 * y1 - a2 * y2
        x2, x1, y2, y1 = x1, v, y1, o
        y.append(o)
    return y

def metal(n, square_freqs=(205.3, 304.4, 369.6, 522.7, 540.0, 800.0)):
    """The six detuned square waves of an analog machine's hats and cymbals."""
    out = [0.0] * n
    for f in square_freqs:
        ph, inc = 0.0, f / RATE
        for i in range(n):
            ph = (ph + inc) % 1.0
            out[i] += 1.0 if ph < 0.5 else -1.0
    return [v / len(square_freqs) for v in out]

def mix(*parts):
    n = max(len(p) for _, p in parts)
    out = [0.0] * n
    for g, p in parts:
        for i, v in enumerate(p):
            out[i] += g * v
    return out

def mul(a, b): return [x * y for x, y in zip(a, b)]


# MARK: Voices

def voice(kind, m, var, seed):
    p = m[kind]
    if kind == "kick":
        decay = p["decay"] * var  # the kick stays on its C; the variation changes its length and punch
        n = int((decay + 0.05) * RATE)
        body = mul(osc(p["f"] * p["sweep"] / var, p["f"], n, m.get("square", False)), env(n, decay))
        click = mul(biquad(noise(int(0.006 * RATE), seed), "hp", 2500), env(int(0.006 * RATE), 0.005))
        return mix((1.0, body), (p["click"] / var, click))
    if kind == "snare":
        n = int((p["decay"] + 0.05) * RATE)
        t1 = mul(osc(p["tone"][0] * var * 1.4, p["tone"][0] * var, n, m.get("square", False), 0.01), env(n, 0.08))
        t2 = mul(osc(p["tone"][1] * var * 1.4, p["tone"][1] * var, n, m.get("square", False), 0.01), env(n, 0.06))
        nz = mul(biquad(noise(n, seed), "hp", p["hp"]), env(n, p["decay"]))
        out = mix((0.5, t1), (0.35, t2), (p["noise"], nz))
        if p.get("gate"):  # the 80s gated snare: loud tail, then shut
            g = int(p["gate"] * RATE)
            out = [v * (1.0 if i < g else max(0.0, 1 - (i - g) / (0.01 * RATE))) for i, v in enumerate(out)]
        return out
    if kind == "clap":
        n = int((p["decay"] + 0.06) * RATE)
        nz = biquad(noise(n, seed), "bp", p["bp"] * var, 1.2)
        e = [0.0] * n
        for burst in range(4):  # three quick slaps, then the room
            start = int(burst * 0.011 * RATE)
            d = p["decay"] if burst == 3 else 0.008
            for i, v in enumerate(env(n - start, d)):
                e[start + i] = max(e[start + i], v)
        return mul(nz, e)
    if kind == "rim":
        n = int((p["decay"] + 0.02) * RATE)
        a = mul(osc(p["f"][0] * var, p["f"][0] * var, n), env(n, p["decay"]))
        b = mul(osc(p["f"][1] * var, p["f"][1] * var, n), env(n, p["decay"] * 1.4))
        return biquad(mix((0.6, a), (0.6, b)), "hp", 400)
    if kind in ("hat", "openhat", "cymbal"):
        n = int((p["decay"] + 0.05) * RATE)
        freqs = tuple(f * var for f in (205.3, 304.4, 369.6, 522.7, 540.0, 800.0))
        top = RATE / 2 / m["hold"]  # a sample-rate-reduced machine has no air above its Nyquist
        band = min(9000 if kind != "cymbal" else 7000, top * 0.6)
        tone = biquad(biquad(metal(n, freqs), "bp", band, 0.8), "hp", min(6500 if kind != "cymbal" else 3500, band * 0.7))
        nz = biquad(biquad(noise(n, seed), "hp", min(8000, band * 0.8)), "lp", top * 0.9)
        mixg = 0.35 if kind != "cymbal" else 0.6
        return mul(mix((1.0, tone), (mixg, nz)), env(n, p["decay"]))
    if kind in ("tomlow", "tomhigh"):
        decay = p["decay"] * var
        n = int((decay + 0.05) * RATE)
        body = mul(osc(p["f"] * p["sweep"], p["f"], n, m.get("square", False), 0.06), env(n, decay))
        skin = mul(biquad(noise(n, seed), "bp", p["f"] * 4, 2.0), env(n, 0.05))
        return mix((1.0, body), (0.15, skin))
    raise ValueError(kind)

def finish(x, m):
    if m["hold"] > 1:
        x = biquad(biquad(x, "lp", RATE / 2 / m["hold"] * 0.9), "lp", RATE / 2 / m["hold"] * 0.9)
    drive = m["drive"]
    y = [math.tanh(v * drive) / math.tanh(drive) for v in x]
    hold, levels = m["hold"], 2 ** (m["bits"] - 1)
    if hold > 1 or m["bits"] < 16:
        held = 0.0
        for i in range(len(y)):
            if i % hold == 0:
                held = round(y[i] * levels) / levels
            y[i] = held
    # Fade the last 5 ms, normalize to -1 dBFS.
    f = int(0.005 * RATE)
    for i in range(1, f + 1):
        y[-i] *= (i - 1) / f
    peak = max(1e-9, max(abs(v) for v in y))
    g = 10 ** (-1 / 20) / peak
    return [v * g for v in y]

def write(path, x):
    with wave.open(path, "wb") as w:
        w.setnchannels(2); w.setsampwidth(2); w.setframerate(RATE)
        frames = bytearray()
        for v in x:
            s = struct.pack("<h", max(-32767, min(32767, int(round(v * 32767)))))
            frames += s + s
        w.writeframes(bytes(frames))


def kits(out_dir):
    """Writes every kit's sounds into `out_dir` (only when missing or changed) and returns
    {kit id: [{"pad", "file", "name"}]}."""
    result, number = {}, 101
    for kit, (machine, pads) in KITS.items():
        m, var = MACHINES[machine], VARIATION.get(kit, 1.0)
        sounds = []
        for j, kind in enumerate(pads):
            seed = hash_seed(kit, kind)
            data = finish(voice(kind, m, var, seed), m)
            name = f"dm_{kit.replace('-', '_')}_{kind}.wav"
            path = os.path.join(out_dir, name)
            tmp = path + ".tmp"
            write(tmp, data)
            if os.path.exists(path) and open(path, "rb").read() == open(tmp, "rb").read():
                os.remove(tmp)
            else:
                os.replace(tmp, path)
            sounds.append({"pad": PAD[kind], "file": name, "name": f"NO {number} {KIND[kind]}"})
            number += 1
        result[kit] = sorted(sounds, key=lambda s: s["pad"])
    return result

def hash_seed(*parts):
    h = 2166136261
    for ch in "|".join(parts).encode():
        h = ((h ^ ch) * 16777619) & 0xFFFFFFFF
    return h


if __name__ == "__main__":
    here = os.path.dirname(os.path.abspath(__file__))
    out = os.path.join(here, "..", "..", "DAWBREAKER.swiftpm", "Resources", "DrumKits", "Samples")
    made = kits(out)
    print(f"{sum(len(v) for v in made.values())} synthesized sounds for {len(made)} kits → {os.path.normpath(out)}")
