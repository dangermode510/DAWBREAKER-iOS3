#!/bin/sh
# DANGER STEMS training kit (tools/stemtrain): every script parses, and validate.py reads a
# made-up song folder right (a good song, one with a stem missing). Standard library only.
set -e
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for f in validate.py model.py train.py export.py; do python3 -m py_compile "$here/$f"; done
python3 - "$work" <<'PY'
import os, sys, wave, struct, math
root = sys.argv[1]
def write(path, hz, n=44100):
    with wave.open(path, "wb") as w:
        w.setnchannels(2); w.setsampwidth(2); w.setframerate(44100)
        w.writeframes(b"".join(struct.pack("<hh", v, v) for v in (int(8000 * math.sin(2 * math.pi * hz * i / 44100)) for i in range(n))))
for song, stems in [("Good", ["drums", "bass", "melody", "vocals"]), ("NoBass", ["drums", "melody"])]:
    os.makedirs(os.path.join(root, song))
    for i, s in enumerate(stems): write(os.path.join(root, song, s + ".wav"), 110 * (i + 1))
PY
out=$(python3 "$here/validate.py" "$work" || true)
echo "$out" | grep -q "NoBass: bass.wav missing" || { echo "stemtrain: FAIL validate.py missed a missing stem"; echo "$out"; exit 1; }
echo "$out" | grep -q "1 songs ready (1 with vocals), 1 need fixing" || { echo "stemtrain: FAIL validate.py count"; echo "$out"; exit 1; }
echo "stemtrain: 6 passed, 0 failed"
