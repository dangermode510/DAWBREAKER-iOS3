"""Loads the HTDemucs checkpoint only when it is the exact file the app's model was made from.

The checkpoint is a pickle: loading it runs code, so a swapped or tampered file must never reach
`load_model`. The file is hashed and refused unless its whole SHA-256 is the pinned one (the
download's name carries its first 8 hex digits: 5c90dfd2-34c22ccb.th)."""
import hashlib, os, sys

EXPECTED = {"5c90dfd2": "34c22ccb381c6f9fdbf324f04e1e2fe21aaaf293f5ded163a162697ff9a02ddd"}      # signature -> SHA-256


def load_trusted(path):
    sig = os.path.basename(path).split("-")[0]
    want = EXPECTED.get(sig)
    if want is None:
        sys.exit(f"refused {path}: unknown checkpoint (expected one of {sorted(EXPECTED)})")
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    if h.hexdigest() != want:
        sys.exit(f"refused {path}: SHA-256 {h.hexdigest()[:16]}… is not the pinned {want[:16]}… (re-download it)")
    from demucs.states import load_model
    return load_model(path)
