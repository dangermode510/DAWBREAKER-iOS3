"""Checks a training folder: python3 validate.py data/   (standard library only)."""
import os, sys, wave, struct, array

STEMS = ["drums", "bass", "melody", "vocals"]
NEEDED = ["drums", "bass", "melody"]


def read(path):
    with wave.open(path, "rb") as w:
        ch, width, rate, n = w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()
        raw = w.readframes(n)
    if width == 2:
        a = array.array("h", raw); scale = 32768.0
    elif width == 3:
        a = [int.from_bytes(raw[i:i + 3], "little", signed=True) for i in range(0, len(raw), 3)]; scale = 8388608.0
    elif width == 4:
        a = array.array("i", raw); scale = 2147483648.0
    else:
        raise ValueError("unsupported sample width")
    peak = max((abs(x) for x in a), default=0) / scale
    return dict(channels=ch, rate=rate, frames=n, peak=peak)


def check_song(folder):
    problems, found = [], {}
    for s in STEMS:
        p = os.path.join(folder, s + ".wav")
        if os.path.exists(p):
            try:
                found[s] = read(p)
            except Exception as e:
                problems.append(f"{s}.wav unreadable ({e})")
    for s in NEEDED:
        if s not in found:
            problems.append(f"{s}.wav missing")
    rates = {v["rate"] for v in found.values()}
    lengths = {v["frames"] for v in found.values()}
    if len(rates) > 1:
        problems.append("stems at different sample rates")
    if rates and min(rates) not in (44100, 48000):
        problems.append(f"sample rate {min(rates)} (use 44.1 or 48 kHz)")
    if len(lengths) > 1 and max(lengths) - min(lengths) > 4800:
        problems.append("stems of different lengths (bounce all from the same start to the same end)")
    for s, v in found.items():
        if v["peak"] == 0:
            problems.append(f"{s}.wav is silent")
        elif v["peak"] >= 0.9999:
            problems.append(f"{s}.wav clips")
    return problems, found


def main(root):
    songs = sorted(d for d in os.listdir(root) if os.path.isdir(os.path.join(root, d)))
    ok, vocals, bad = 0, 0, 0
    for d in songs:
        problems, found = check_song(os.path.join(root, d))
        if problems:
            bad += 1
            print(f"  {d}: " + "; ".join(problems))
        else:
            ok += 1
            vocals += "vocals" in found
    print(f"{ok} songs ready ({vocals} with vocals), {bad} need fixing")
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else "data"))
