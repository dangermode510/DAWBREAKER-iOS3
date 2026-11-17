"""DANGER STEMS network: a compact U-Net that predicts one soft mask per stem and channel on the
magnitude spectrogram (4096-point STFT, hop 1024, 44.1 kHz, the app's own STFT). In: [B, 2, 2048, T]
magnitudes; out: [B, 8, 2048, T] masks in 0 … 1 (stem-major: drums L/R, bass L/R, melody L/R, vocals L/R)."""
import torch
import torch.nn as nn

STEMS = ["drums", "bass", "melody", "vocals"]
NFFT, HOP, RATE = 4096, 1024, 44100


class Block(nn.Module):
    def __init__(self, a, b):
        super().__init__()
        self.net = nn.Sequential(nn.Conv2d(a, b, 3, padding=1), nn.BatchNorm2d(b), nn.GELU(),
                                 nn.Conv2d(b, b, 3, padding=1), nn.BatchNorm2d(b), nn.GELU())

    def forward(self, x):
        return self.net(x)


class DangerStems(nn.Module):
    def __init__(self, width=32, depth=5):
        super().__init__()
        chans = [width * 2 ** i for i in range(depth)]
        self.down = nn.ModuleList()
        prev = 2
        for c in chans:
            self.down.append(Block(prev, c)); prev = c
        self.pool = nn.MaxPool2d(2)
        self.mid = Block(prev, prev)
        self.up = nn.ModuleList(); self.merge = nn.ModuleList()
        for c in reversed(chans):
            self.up.append(nn.ConvTranspose2d(prev, c, 2, stride=2))
            self.merge.append(Block(c * 2, c)); prev = c
        self.head = nn.Conv2d(prev, 2 * len(STEMS), 1)

    def forward(self, mag):
        x = torch.log1p(mag)
        skips = []
        for i, b in enumerate(self.down):
            x = b(x); skips.append(x)
            if i < len(self.down) - 1:
                x = self.pool(x)
        x = self.mid(x)
        for i, (u, m) in enumerate(zip(self.up, self.merge)):
            s = skips[-1 - i]
            if i > 0:
                x = u(x)
            x = m(torch.cat([x[..., :s.shape[-2], :s.shape[-1]], s], 1))
        masks = torch.sigmoid(self.head(x)).view(mag.shape[0], len(STEMS), 2, *mag.shape[-2:])
        # The stems' masks share each bin: they add up to one, so the stems add up to the mix.
        masks = masks / masks.sum(1, keepdim=True).clamp_min(1e-6)
        return masks.reshape(mag.shape[0], 2 * len(STEMS), *mag.shape[-2:])
