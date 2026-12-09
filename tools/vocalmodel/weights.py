"""Builds the vocal network and loads the FV4 checkpoint only when it is the exact file the app's
model was made from. The file is hashed against the pinned SHA-256 first, and opened with
torch.load(weights_only=True), which refuses anything but tensors."""
import hashlib, sys

EXPECTED = "1a9657de5fd3ed87ad4fd1a9d2069743ecb33424836973ad0f3288e2a64e90bc"   # voc_fv4.ckpt


def build(msst_dir):
    """The architecture, from the MIT-licensed training code checked out at `msst_dir`."""
    sys.path.insert(0, msst_dir)
    from models.bs_roformer.mel_band_roformer import MelBandRoformer
    from config import MODEL
    return MelBandRoformer(**MODEL)


def load_trusted(msst_dir, path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    if h.hexdigest() != EXPECTED:
        sys.exit(f"refused {path}: SHA-256 {h.hexdigest()[:16]}… is not the pinned {EXPECTED[:16]}…")
    import torch
    model = build(msst_dir)
    state = torch.load(path, map_location="cpu", weights_only=True)
    model.load_state_dict(state.get("state_dict", state), strict=True)
    return model.eval()
