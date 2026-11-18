"""Checks the plan for the Swift side: STFT / iSTFT / segmenting written the way Swift will do
them (numpy, packed real FFT maths), around Core, must equal Demucs' own apply_model."""
import sys, math, numpy as np, torch
from fractions import Fraction
sys.path.insert(0, sys.argv[1])
from core import Core
from demucs.htdemucs import HTDemucs
from demucs.apply import apply_model

torch.manual_seed(0)
if len(sys.argv) > 2:
    from weights import load_trusted      # hash-checked before the pickle is opened
    model = load_trusted(sys.argv[2])
else:
    model = HTDemucs(sources=["drums", "bass", "other", "vocals", "guitar", "piano"], channels=16, segment=Fraction(39, 5))
model.eval()
torch.backends.mha.set_fastpath_enabled(False)
core = Core(model).eval()
N, HL = model.nfft, model.hop_length
L = int(model.segment * model.samplerate)
le = math.ceil(L / HL)
PAD = HL // 2 * 3
win = 0.5 - 0.5 * np.cos(2 * np.pi * np.arange(N) / N)  # periodic Hann

def reflect(x, a, b):
    return np.pad(x, (a, b), mode="reflect")

def stft(ch):  # ch: [L] -> complex [N/2, le]
    p = reflect(reflect(ch, PAD, PAD + le * HL - L), N // 2, N // 2)
    out = np.zeros((N // 2, le), np.complex128)
    for j in range(le):
        s = (j + 2) * HL
        out[:, j] = np.fft.rfft(p[s:s + N] * win)[: N // 2] / math.sqrt(N)
    return out

def istft(Z):  # complex [N/2, le] -> [L]
    frames = le + 4
    total = N + HL * (frames - 1)
    ola = np.zeros(total); env = np.zeros(total)
    for f in range(frames):
        env[f * HL: f * HL + N] += win ** 2
    for j in range(le):
        f = j + 2
        full = np.concatenate([Z[:, j], [0]])
        y = np.fft.irfft(full, N) * math.sqrt(N)
        ola[f * HL: f * HL + N] += y * win
    start = N // 2 + PAD
    return ola[start: start + L] / env[start: start + L]

def segment(chunk):  # [2, L] -> [S, 2, L]
    spec = np.stack([stft(chunk[0]), stft(chunk[1])])
    mag = np.stack([spec[0].real, spec[0].imag, spec[1].real, spec[1].imag])[None].astype(np.float32)
    with torch.no_grad():
        zs, wave = core(torch.from_numpy(mag), torch.from_numpy(chunk[None].astype(np.float32)))
    zs = zs.numpy()[0]; wave = wave.numpy()[0]
    S = len(model.sources)
    out = np.zeros((S, 2, L))
    for s in range(S):
        for c in range(2):
            Z = zs[s * 4 + c * 2] + 1j * zs[s * 4 + c * 2 + 1]
            out[s, c] = istft(Z) + wave[s * 2 + c]
    return out

def separate(mix):  # [2, n] -> [S, 2, n], as Swift will
    n = mix.shape[1]
    ref = mix.mean(0); mean, std = ref.mean(), ref.std(ddof=1)
    x = (mix - mean) / std
    stride = int(0.75 * L)
    w = np.concatenate([np.arange(1, L // 2 + 1), np.arange(L - L // 2, 0, -1)]).astype(np.float64); w /= w.max()
    S = len(model.sources)
    out = np.zeros((S, 2, n)); sw = np.zeros(n)
    for off in range(0, n, stride):
        length = min(n - off, L)
        delta = L - length
        start = off - delta // 2
        chunk = np.zeros((2, L))
        a, b = max(0, start), min(n, start + L)
        chunk[:, a - start: b - start] = x[:, a:b]
        y = segment(chunk)[..., delta // 2: delta // 2 + length]
        out[..., off: off + length] += w[:length] * y
        sw[off: off + length] += w[:length]
    out /= sw
    return out * std + mean

rng = np.random.default_rng(1)
n = int(L * 1.6)
t = np.arange(n) / 44100
mix = np.stack([0.3 * np.sin(2 * np.pi * 220 * t) + 0.05 * rng.standard_normal(n),
                0.3 * np.sin(2 * np.pi * 330 * t) + 0.05 * rng.standard_normal(n)])
mine = separate(mix)
wav = torch.from_numpy(mix.astype(np.float32))
ref = wav.mean(0); w2 = (wav - ref.mean()) / ref.std()
with torch.no_grad():
    theirs = apply_model(model, w2[None], shifts=0, split=True, overlap=0.25, progress=False)[0]
theirs = (theirs * ref.std() + ref.mean()).numpy()
err = np.abs(mine - theirs).max(); scale = np.abs(theirs).max()
print("sources", model.sources, "segment", L, "frames", le)
print("max abs err", err, "peak", scale, "rel", err / scale)
