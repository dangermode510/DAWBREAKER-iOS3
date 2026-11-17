"""Exports a trained DANGER STEMS to Core ML: python3 export.py runs/first/best.pt [out dir] (needs coremltools)."""
import sys, numpy as np, torch, coremltools as ct
from model import DangerStems, STEMS, NFFT, HOP, RATE

FRAMES = 256       # one segment: 256 STFT frames ≈ 5.9 s
net = DangerStems(); net.load_state_dict(torch.load(sys.argv[1], map_location="cpu")); net.eval()
mag = torch.rand(1, 2, NFFT // 2, FRAMES)
traced = torch.jit.trace(net, mag)
m = ct.convert(traced, inputs=[ct.TensorType(name="mag", shape=mag.shape, dtype=np.float32)],
               outputs=[ct.TensorType(name="masks", dtype=np.float32)],
               minimum_deployment_target=ct.target.iOS16, compute_precision=ct.precision.FLOAT16, convert_to="mlprogram")
m.short_description = "DANGER STEMS: Danger Audio's own four-stem splitter (masks on a 4096 / 1024 STFT)"
m.author = "Danger Audio"
m.user_defined_metadata.update(dict(sources=",".join(s.upper() for s in STEMS), nfft=str(NFFT), hop=str(HOP),
                                    samplerate=str(RATE), frames=str(FRAMES)))
m.save((sys.argv[2] if len(sys.argv) > 2 else ".") + "/DangerStems.mlpackage")
print("saved DangerStems.mlpackage")
