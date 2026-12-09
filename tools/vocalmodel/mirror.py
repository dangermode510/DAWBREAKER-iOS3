"""Checks the plan for the Swift side (Engine/VocalSeparatorAI.swift): the STFT, band gather, mask
averaging, iSTFT and the overlap-8 chunking, written in numpy the way Swift does them around Core,
must equal the training code's own model + demix (its separate script, num_overlap 8).
Usage: mirror.py <training-code dir> <voc_fv4.ckpt> <mix.wav> [seconds]"""
import sys, os, math, numpy as np, torch
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from config import CHUNK, OVERLAP, NFFT, HOP
from weights import load_trusted
from core import Core

msst, ckpt, wav = sys.argv[1], sys.argv[2], sys.argv[3]
seconds = float(sys.argv[4]) if len(sys.argv) > 4 else 20.0
import soundfile as sf
mix, sr = sf.read(wav, dtype="float32", always_2d=True)
assert sr == 44100, "mix must be 44.1 kHz"
mix = mix[: int(seconds * sr)].T.copy()
if mix.shape[0] == 1: mix = np.repeat(mix, 2, 0)
torch.set_num_threads(4)
model = load_trusted(msst, ckpt)

# --- the reference: the training code's generic demix with the model's own forward ---
sys.path.insert(0, msst)
def reference(x):
    C, step = CHUNK, CHUNK // OVERLAP
    fade = C // 10; border = C - step; n0 = x.shape[-1]
    win = torch.ones(C); win[-fade:] = torch.linspace(1, 0, fade); win[:fade] = torch.linspace(0, 1, fade)
    m = torch.tensor(x)
    if n0 > 2 * border and border > 0: m = torch.nn.functional.pad(m, (border, border), mode="reflect")
    res = torch.zeros_like(m); cnt = torch.zeros(m.shape[-1]); i = 0
    with torch.no_grad():
        while i < m.shape[1]:
            part = m[:, i:i + C]; n = part.shape[-1]
            part = torch.nn.functional.pad(part, (0, C - n), mode="reflect" if n > C // 2 else "constant")
            out = model(part[None])[0]
            first, last = i == 0, i + step >= m.shape[1]
            w = win.clone()
            if first: w[:fade] = 1
            if last: w[-fade:] = 1
            res[:, i:i + n] += out[:, :n] * w[:n]; cnt[i:i + n] += w[:n]; i += step
    est = res / cnt
    if n0 > 2 * border and border > 0: est = est[:, border:-border]
    return est.numpy()

# --- the Swift plan ---
idx = model.freq_indices.numpy()                    # picked (f s) rows, I of them
per = model.num_bands_per_freq.numpy()              # bands sharing each frequency
window = 0.5 - 0.5 * np.cos(2 * np.pi * np.arange(NFFT) / NFFT)
T = CHUNK // HOP + 1

def stft(ch):                                       # center=True, reflect, not normalised
    p = np.pad(ch, (NFFT // 2, NFFT // 2), mode="reflect")
    return np.stack([np.fft.rfft(p[t * HOP: t * HOP + NFFT] * window) for t in range(T)], 1)   # [1025, T]

def istft(Z):                                       # [1025, T] -> [CHUNK]
    total = NFFT + HOP * (T - 1); ola = np.zeros(total); env = np.zeros(total)
    for t in range(T):
        ola[t * HOP: t * HOP + NFFT] += np.fft.irfft(Z[:, t], NFFT) * window
        env[t * HOP: t * HOP + NFFT] += window ** 2
    return (ola / np.where(env > 1e-11, env, 1))[NFFT // 2: NFFT // 2 + CHUNK]

def run_chunk(part):                                # [2, CHUNK] -> [2, CHUNK] vocals
    S = np.stack([stft(part[0]), stft(part[1])], 1).reshape(1025 * 2, T)     # rows (f s)
    picked = S[idx]                                                           # [I, T]
    bands = np.stack([picked.real, picked.imag], -1).transpose(1, 0, 2).reshape(1, T, -1)
    with torch.no_grad():
        mask = core(torch.tensor(bands, dtype=torch.float32)).numpy().reshape(T, -1, 2)
    mc = (mask[..., 0] + 1j * mask[..., 1]).T                                 # [I, T]
    summed = np.zeros_like(S); np.add.at(summed, idx, mc)
    avg = summed / np.repeat(per, 2)[:, None]
    Y = (S * avg).reshape(1025, 2, T); Y[0] = 0                               # DC zeroed
    return np.stack([istft(Y[:, 0]), istft(Y[:, 1])])

def plan(x):
    C, step = CHUNK, CHUNK // OVERLAP
    fade = C // 10; border = C - step; n0 = x.shape[-1]
    win = np.ones(C); win[-fade:] = np.linspace(1, 0, fade); win[:fade] = np.linspace(0, 1, fade)
    padded = n0 > 2 * border
    m = np.pad(x, ((0, 0), (border, border)), mode="reflect") if padded else x
    res = np.zeros_like(m, dtype=np.float64); cnt = np.zeros(m.shape[-1]); i = 0
    while i < m.shape[1]:
        part = m[:, i:i + C]; n = part.shape[-1]
        part = np.pad(part, ((0, 0), (0, C - n)), mode="reflect" if n > C // 2 else "constant")
        out = run_chunk(part.astype(np.float64))
        w = win.copy()
        if i == 0: w[:fade] = 1
        if i + step >= m.shape[1]: w[-fade:] = 1
        res[:, i:i + n] += out[:, :n] * w[:n]; cnt[i:i + n] += w[:n]; i += step
    est = res / cnt
    return est[:, border:-border] if padded else est

ref = reference(mix)          # the untouched model first
core = Core(model).eval()     # then its attention as converted (matmul softmax, rotary constants)
got = plan(mix)
err = np.abs(ref - got).max(); peak = np.abs(ref).max()
print(f"frames {mix.shape[1]}  max error {err:.3e}  ({err / peak:.2e} of the vocal's peak)")
np.save("/tmp/fv4/ref_vocals.npy", ref)
sys.exit(0 if err / peak < 1e-4 else 1)
