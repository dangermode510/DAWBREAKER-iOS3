"""HTDemucs → Core ML (network only; STFT / iSTFT stay in Swift). Usage:
   convert.py <conv dir> <out dir> [weights.th]    (no weights: a stand-in model to test the path)"""
import sys, math, numpy as np, torch
from fractions import Fraction
sys.path.insert(0, sys.argv[1])
from core import Core
from demucs.htdemucs import HTDemucs
import coremltools as ct

out_dir = sys.argv[2]
if len(sys.argv) > 3:
    from weights import load_trusted      # hash-checked before the pickle is opened
    model = load_trusted(sys.argv[3])
else:
    torch.manual_seed(0)
    model = HTDemucs(sources=["drums", "bass", "other", "vocals", "guitar", "piano"], channels=48, segment=Fraction(39, 5))
model.eval()
torch.backends.mha.set_fastpath_enabled(False)
core = Core(model).eval()
L = int(model.segment * model.samplerate)
le = math.ceil(L / model.hop_length)
spec = torch.randn(1, 4, model.nfft // 2, le)
mix = torch.randn(1, 2, L)
with torch.no_grad():
    traced = torch.jit.trace(core, (spec, mix), check_trace=False)
    ref = core(spec, mix)
mlm = ct.convert(traced,
                 inputs=[ct.TensorType(name="spec", shape=spec.shape, dtype=np.float32),
                         ct.TensorType(name="mix", shape=mix.shape, dtype=np.float32)],
                 outputs=[ct.TensorType(name="zspec", dtype=np.float32), ct.TensorType(name="wave", dtype=np.float32)],
                 minimum_deployment_target=ct.target.iOS16,
                 compute_precision=ct.precision.FLOAT16 if "--fp32" not in sys.argv else ct.precision.FLOAT32,
                 convert_to="mlprogram")
mlm.short_description = "HTDemucs 6-stem (Meta, MIT) network without STFT/iSTFT, for DAWBREAKER"
mlm.author = "HTDemucs, MIT licence, Copyright (c) Meta Platforms, Inc.; converted for DAWBREAKER"
mlm.license = "MIT"
mlm.user_defined_metadata["sources"] = ",".join(model.sources)
mlm.user_defined_metadata["segment"] = str(L)
mlm.user_defined_metadata["samplerate"] = str(model.samplerate)
mlm.save(out_dir + "/HTDemucs6.mlpackage")
print("saved; sources", model.sources, "segment", L, "params", sum(p.numel() for p in model.parameters()))
