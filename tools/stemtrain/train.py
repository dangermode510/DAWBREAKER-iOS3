"""Trains DANGER STEMS: python3 train.py data/ --out runs/first [--epochs 300] (needs torch, soundfile, numpy)."""
import argparse, os, random
import numpy as np, soundfile as sf, torch
from model import DangerStems, STEMS, NFFT, HOP, RATE

SECONDS = 6.0


def load_songs(root):
    songs = []
    for d in sorted(os.listdir(root)):
        f = os.path.join(root, d)
        if os.path.isdir(f) and all(os.path.exists(os.path.join(f, s + ".wav")) for s in ["drums", "bass", "melody"]):
            songs.append(f)
    return songs


def excerpt(folder, stem, start, n):
    p = os.path.join(folder, stem + ".wav")
    if not os.path.exists(p):
        return np.zeros((n, 2), np.float32)
    x, rate = sf.read(p, start=start, frames=n, dtype="float32", always_2d=True)
    if x.shape[1] == 1:
        x = np.repeat(x, 2, 1)
    return np.pad(x, ((0, n - len(x)), (0, 0)))


def remix(songs, n):
    """One training mix: each stem from a random song, at a random place and level."""
    parts = []
    for s in STEMS:
        f = random.choice(songs)
        frames = sf.info(os.path.join(f, "drums.wav")).frames
        parts.append(excerpt(f, s, random.randint(0, max(frames - n, 0)), n) * random.uniform(0.5, 1.2))
    parts = np.stack(parts)                       # [4, n, 2]
    return parts.sum(0), parts


def spec(x):
    w = torch.hann_window(NFFT)
    return torch.stft(x, NFFT, HOP, window=w, return_complex=True)[..., :NFFT // 2, :]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("data"); ap.add_argument("--out", default="runs/first"); ap.add_argument("--epochs", type=int, default=300)
    ap.add_argument("--steps", type=int, default=500); ap.add_argument("--batch", type=int, default=8)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    songs = load_songs(a.data)
    random.seed(1); random.shuffle(songs)
    held = songs[: max(1, len(songs) // 10)]; train = songs[len(held):] or held
    dev = "cuda" if torch.cuda.is_available() else "mps" if torch.backends.mps.is_available() else "cpu"
    net = DangerStems().to(dev)
    opt = torch.optim.AdamW(net.parameters(), 3e-4)
    start, best = 0, -1e9
    ckpt = os.path.join(a.out, "last.pt")
    if os.path.exists(ckpt):
        st = torch.load(ckpt, map_location=dev); net.load_state_dict(st["net"]); opt.load_state_dict(st["opt"]); start, best = st["epoch"] + 1, st["best"]
    n = int(SECONDS * RATE)
    for epoch in range(start, a.epochs):
        net.train()
        for _ in range(a.steps):
            mixes, targets = zip(*[remix(train, n) for _ in range(a.batch)])
            m = torch.tensor(np.stack(mixes)).permute(0, 2, 1).reshape(-1, n)          # [B*2, n]
            t = torch.tensor(np.stack(targets)).permute(0, 1, 3, 2).reshape(-1, n)     # [B*4*2, n]
            M, T = spec(m).to(dev), spec(t).to(dev)
            B = a.batch
            mag = M.abs().view(B, 2, *M.shape[-2:])
            masks = net(mag).view(B, len(STEMS), 2, *M.shape[-2:])
            est = masks * M.view(B, 1, 2, *M.shape[-2:])
            loss = (est - T.view(B, len(STEMS), 2, *M.shape[-2:])).abs().mean()
            opt.zero_grad(); loss.backward(); opt.step()
        score = evaluate(net, held, n, dev)
        print(f"epoch {epoch}: loss {loss.item():.4f}, held-back SDR {score:.2f} dB", flush=True)
        if score > best:
            best = score; torch.save(net.state_dict(), os.path.join(a.out, "best.pt"))
        torch.save(dict(net=net.state_dict(), opt=opt.state_dict(), epoch=epoch, best=best), ckpt)


@torch.no_grad()
def evaluate(net, songs, n, dev):
    net.eval(); random.seed(7); total = 0.0
    for _ in range(16):
        mix, parts = remix(songs, n)
        m = torch.tensor(mix.T)
        M = spec(m).to(dev)
        masks = net(M.abs()[None]).view(len(STEMS), 2, *M.shape[-2:])
        for k in range(len(STEMS)):
            est = torch.istft(torch.nn.functional.pad(masks[k] * M, (0, 0, 0, 1)).cpu(), NFFT, HOP, window=torch.hann_window(NFFT), length=n)
            ref = torch.tensor(parts[k].T)
            total += float(10 * torch.log10((ref ** 2).sum() / ((ref - est) ** 2).sum().clamp_min(1e-9) + 1e-9))
    return total / (16 * len(STEMS))


if __name__ == "__main__":
    main()
