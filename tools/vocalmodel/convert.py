"""Vocal network → Core ML (network only; STFT, band picking, mask averaging, iSTFT stay in Swift).
Usage: convert.py <training-code dir> <out dir> <voc_fv4.ckpt> [--fp32]
Writes <out>/VocalFV4.mlpackage and the app's files: VocalFV4.dmmodel and VocalFV4-1…5.dmweights."""
import sys, os, numpy as np, torch
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from config import CHUNK, HOP
from weights import load_trusted
from core import Core
import coremltools as ct

msst, out_dir, ckpt = sys.argv[1], sys.argv[2], sys.argv[3]
PARTS = 5
model = load_trusted(msst, ckpt)
core = Core(model).eval()
T = CHUNK // HOP + 1
picks = model.freq_indices.numel()
bands = torch.randn(1, T, picks * 2)
with torch.no_grad():
    traced = torch.jit.trace(core, (bands,), check_trace=False)
mlm = ct.convert(traced,
                 inputs=[ct.TensorType(name="bands", shape=bands.shape, dtype=np.float32)],
                 outputs=[ct.TensorType(name="mask", dtype=np.float32)],
                 minimum_deployment_target=ct.target.iOS16,
                 compute_precision=ct.precision.FLOAT32 if "--fp32" in sys.argv else ct.precision.FLOAT16,
                 convert_to="mlprogram")
mono = model.freq_indices[0::2] // 2
mlm.short_description = "Mel-Band RoFormer vocal network (FV4 weights) without STFT/iSTFT, for DAWBREAKER"
mlm.author = "Mel-Band RoFormer architecture (MIT training code); FV4 vocal weights (see VocalFV4-LICENSE.txt); converted for DAWBREAKER"
mlm.user_defined_metadata["freq_indices"] = ",".join(str(int(k)) for k in mono)
mlm.user_defined_metadata["chunk"] = str(CHUNK)
mlm.user_defined_metadata["samplerate"] = "44100"
pkg = os.path.join(out_dir, "VocalFV4.mlpackage")
mlm.save(pkg)

# The app's files: the spec, and the weights cut into parts under 100 MB.
data = os.path.join(pkg, "Data", "com.apple.CoreML")
import shutil
shutil.copy(os.path.join(data, "model.mlmodel"), os.path.join(out_dir, "VocalFV4.dmmodel"))
blob = os.path.join(data, "weights", "weight.bin")
size = os.path.getsize(blob)
each = -(-size // PARTS)
assert each < 100 * 1000 * 1000, f"parts of {each} bytes are over the 100 MB limit: raise PARTS"
with open(blob, "rb") as f:
    for i in range(1, PARTS + 1):
        with open(os.path.join(out_dir, f"VocalFV4-{i}.dmweights"), "wb") as o:
            o.write(f.read(each))
print("saved; picks", picks, "frames", T, "weights", size, "bytes in", PARTS, "parts")
