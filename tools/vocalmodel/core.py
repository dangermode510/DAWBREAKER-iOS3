"""The vocal network without its STFT / iSTFT, gather or mask averaging: the part that becomes the
Core ML model. Those steps run in Swift (Engine/VocalSeparatorAI.swift).

Input   bands [1, T, I*2]  the mix's spectrogram picked out band by band (model.freq_indices order,
                           stereo bins interleaved L, R), real and imaginary side by side.
Output  mask  [1, T, I*2]  the complex mask for every picked bin, same layout. Swift adds each
                           bin's masks up, divides by the bands that share it, multiplies the mix's
                           spectrogram and runs the iSTFT.

Attention over time is split into groups of bands so no group's score matrix is large (60 bands
× 8 heads × 801² would be 600 MB at once); the maths is unchanged."""
import torch
import torch.nn.functional as F
from torch import nn
from einops import rearrange, pack, unpack

GROUP = 15      # bands per attention call over time


def _attend_grouped(q, k, v, scale):
    outs = []
    for s in range(0, q.shape[0], GROUP):
        qs, ks, vs = q[s:s + GROUP], k[s:s + GROUP], v[s:s + GROUP]
        w = torch.softmax(torch.matmul(qs, ks.transpose(-1, -2)) * scale, dim=-1)
        outs.append(torch.matmul(w, vs))
    return torch.cat(outs, dim=0)


_ROTARY = {}


def _rotary(rot, n, d):
    """The rotary angles' cos / sin for n positions (as rotate_queries_or_keys makes them), and the
    matrix that does rotate_half on interleaved pairs: (x1, x2) -> (-x2, x1). Made once, outside
    the trace, so the converted model holds them as constants."""
    key = (id(rot), int(n))
    assert not torch.jit.is_tracing() or key in _ROTARY, "rotary constants must be made before the trace"
    if key not in _ROTARY:
        with torch.no_grad():
            pos = torch.arange(n, dtype=torch.float32)
            freqs = torch.outer(pos, rot.freqs.float()).repeat_interleave(2, dim=-1)      # [n, d]
            half = torch.zeros(d, d)
            for i in range(0, d, 2):
                half[i + 1, i] = -1.0          # out[i]   = -x[i+1]
                half[i, i + 1] = 1.0           # out[i+1] =  x[i]
        _ROTARY[key] = (freqs.cos(), freqs.sin(), half)
    return _ROTARY[key]


def _rotate(rot, t):
    cos, sin, half = _rotary(rot, int(t.shape[-2]), int(t.shape[-1]))
    return t * cos + torch.matmul(t, half) * sin


def attention_forward(self, x):
    """Attention.forward with plain matmul / softmax attention (same maths as the fused kernel)
    and the rotary embedding from constants."""
    x = self.norm(x)
    q, k, v = rearrange(self.to_qkv(x), "b n (qkv h d) -> qkv b h n d", qkv=3, h=self.heads)
    q = _rotate(self.rotary_embed, q)
    k = _rotate(self.rotary_embed, k)
    out = _attend_grouped(q, k, v, self.scale)
    gates = self.to_gates(x)
    out = out * rearrange(gates, "b n h -> b h n 1").sigmoid()
    return self.to_out(rearrange(out, "b h n d -> b n (h d)"))


class Core(nn.Module):
    def __init__(self, m):
        super().__init__()
        self.m = m
        from models.bs_roformer.mel_band_roformer import Attention
        from config import CHUNK, HOP
        for mod in m.modules():
            if isinstance(mod, Attention):
                mod.forward = attention_forward.__get__(mod)      # this model only, not the class
                # Rotary constants for both sequence lengths (frames over time, bands over
                # frequency), made here so the trace never records how they were computed.
                for n in (CHUNK // HOP + 1, len(m.band_split.dim_inputs)):
                    _rotary(mod.rotary_embed, n, mod.to_qkv.out_features // 3 // mod.heads)

    def forward(self, bands):
        m = self.m
        x = m.band_split(bands)
        for time_t, freq_t in m.layers:
            x = rearrange(x, "b t f d -> b f t d")
            x, ps = pack([x], "* t d")
            x = time_t(x)
            x, = unpack(x, ps, "* t d")
            x = rearrange(x, "b f t d -> b t f d")
            x, ps = pack([x], "* f d")
            x = freq_t(x)
            x, = unpack(x, ps, "* f d")
        return m.mask_estimators[0](x)
