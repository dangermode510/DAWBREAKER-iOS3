#!/usr/bin/env python3
"""Optional independent, 48 kHz floating-point reference for the adaptive *denoise* math.

Reads the shipped Swift model coefficients, then compares two STFT reconstructions
on identical generated fixtures. This is not a substitute for executing the real
Swift stereo DSP (`sh tools/hush/check.sh`), device profiling, or listening tests.
"""
from pathlib import Path
import re
import numpy as np
from scipy import signal
import train_noise_prior as t

SOURCE = Path(__file__).resolve().parents[2] / 'DAWBREAKER.swiftpm/Engine/Kit/HushDSP.swift'
WEIGHTS = {k: np.array([float(x) for x in a.split(',') if x.strip()])
           for k,a in re.findall(r'static let ([s]?[wb][123]): \[Float\] = \[(.*?)\]', SOURCE.read_text(), re.S)}


def network(features, prefix):
    for i,(n,m) in enumerate([(42,24),(24,16),(16,15)], 1):
        weights = WEIGHTS[f'{prefix}w{i}'].reshape(m,n)
        bias = WEIGHTS[f'{prefix}b{i}']; assert len(bias) == m
        features = features @ weights.T + bias
        features = np.maximum(features, 0) if i < 3 else np.clip(features, 0, 1)
    return features


def process(x, amount=24, adaptive_ai=True):
    n,h=t.N,t.H
    pad=np.pad(x,(n-h,n)); frames=np.lib.stride_tricks.sliding_window_view(pad,n)[::h]
    ft=np.fft.rfft(frames*t.WIN); p=np.abs(ft)**2+1e-20
    f=t.features(p); a=network(f,''); b=network(f,'s')
    pred=np.minimum(a,b); consensus=np.maximum(a,b)
    prev=0; tracked=np.zeros(p.shape[1]); presence=0; sm=0; minima=[]; running=0
    floor=10**(-amount/20); ln=np.log(floor); out=np.zeros(len(pad)); held=0.
    age=np.zeros(t.BANDS); voice_power=np.zeros(p.shape[1])
    for i,(pw,pp) in enumerate(zip(p,pred)):
        prior=pp[t.FFT_BIN]; held=max(pp[-1],held*.91)
        conf=np.maximum(np.clip((.30-prior)/.25,0,1)*(1-.45*held),.9*np.clip((.38-held)/.28,0,1)) if adaptive_ai else np.zeros_like(pw)
        pk=np.pad(pw,(4,4),mode='edge')
        far=np.maximum(np.minimum(pk[1:-7],pk[2:-6]),np.minimum(pk[6:-2],pk[7:-1]))
        near=np.maximum(np.maximum(pk[3:-5],pw),pk[5:-3])
        protection=np.where((prior>.72)&(held>.62)&(near>3*np.maximum(far,1e-20))&(pw>.06*near),np.maximum(prior,held),0) if adaptive_ai else np.zeros_like(pw)
        conf *= 1-.85*protection
        joint=np.clip((pp[-1]-.68)/.25,0,1)*np.clip((pp[:-1]-.55)/.36,0,1) if adaptive_ai and amount>0 else np.zeros(t.BANDS)
        partial=np.clip((consensus[i,-1]-.61)/.19,0,1)*np.clip((consensus[i,:-1]-.50)/.30,0,1) if adaptive_ai and amount>0 else np.zeros(t.BANDS)
        support=(near>3*np.maximum(far,1e-20))&(pw>.06*near)
        guard=np.maximum(joint[t.FFT_BIN],partial[t.FFT_BIN]*support*np.clip((near/np.maximum(far,1e-20)-3)/3,0,1))
        conf *= 1-.8*guard
        protection=np.maximum(protection,guard)
        sm=pw if i==0 else .7*sm+.3*pw
        if adaptive_ai and amount>0:
            old_voice=voice_power
            remember=joint[t.FFT_BIN]>.8
            threshold=max(1e-14,np.max(old_voice)*.0015)
            voice_power=np.where(remember,np.where(old_voice>1e-14,.92*old_voice+.08*sm,sm),
                                 np.where(sm<old_voice*.22,0,old_voice*.995))
            held_guard=np.where((voice_power>threshold)&(prior>.20)&(sm>old_voice*.22),
                                np.sqrt(np.minimum(voice_power/np.maximum(sm,1e-20),1)),0)
            conf *= np.where(held_guard>guard,1-.8*held_guard,1)
            guard=np.maximum(guard,held_guard)
            protection=np.maximum(protection,held_guard)
        if i==0:
            tracked=pw*(1-.985*np.maximum(prior,protection)**2) if adaptive_ai else pw.copy()
            presence=np.zeros_like(pw)
        else:
            n0=np.maximum(tracked,1e-20); sp=1/(1+32.6*np.exp(-np.minimum(80,pw/n0)*.9693))
            presence=.9*presence+.1*sp; sp=np.where(presence>.99,np.minimum(sp,.95),sp)
            if adaptive_ai: sp=np.maximum(sp*(1-.95*conf),.999*protection)
            rate=.2+.45*conf; tracked=(1-rate)*n0+rate*((1-sp)*pw+sp*n0)
        running=sm.copy() if i%56==0 else np.minimum(running,sm)
        quietest=running if not minima else np.min(np.stack([running]+minima),axis=0)
        vote=np.clip((.45-consensus[i,:-1])/.35,0,1)
        active=(f[i,:t.BANDS]>-4)&(vote>.60)
        age=np.where(active,np.minimum(1,age+(h/t.RATE)/.22),np.maximum(0,age-(h/t.RATE)/.04)) if adaptive_ai and amount>0 else np.zeros(t.BANDS)
        dwell=np.clip((age-.65)/.35,0,1)
        ceiling=np.maximum(quietest*8,sm*.6*vote[t.FFT_BIN]*dwell[t.FFT_BIN]*(1-protection))
        tracked=np.minimum(tracked,ceiling)
        if i%56==55: minima=(minima+[running.copy()])[-8:]
        gamma=pw/np.maximum(tracked,1e-20); posterior=np.maximum(gamma-1,0)
        xi=posterior if i==0 and adaptive_ai else .955*prev/np.maximum(tracked,1e-20)+.045*posterior
        q=np.ones_like(pw) if i==0 else 1/(1+32.6*np.exp(-np.minimum(gamma,80)*.9693))
        gH=np.maximum(xi/(1+xi),floor)
        if adaptive_ai:
            q*=1-.92*conf
            gH=np.maximum(gH,np.where(protection>.65,.92+.075*protection,0))
            q=np.maximum(q,np.where(protection>.65,.98+.02*protection,0))
        g=np.maximum(np.exp(q*np.log(gH)+(1-q)*ln),floor+(1-floor)*guard); prev=g*g*pw
        spread=g.copy(); spread[1:-1]=.5*g[1:-1]+.5*(g[:-2]+g[1:-1]+g[2:])/3
        spread=np.where(protection>.65,np.maximum(spread,g),spread)
        rec=np.fft.irfft(ft[i]*spread)*t.WIN/1.5; out[i*h:i*h+n]+=rec
    return out[n-h:n-h+len(x)]


def db(x): return 10*np.log10(max(1e-20,np.mean(x*x)))
def emph(x): return np.r_[0,0,np.diff(x,n=2)]


def tests():
    r=t.RATE;n=6*r;ts=np.arange(n)/r;rng=np.random.default_rng(321)
    phase=ts%.7; env=np.minimum(1,np.minimum(phase/.01,(.4-phase)/.01)).clip(0,1)
    harmonic=sum(.7**(i-1)*np.sin(2*np.pi*200*i*ts) for i in range(1,9))/2.5
    voice=.2*env*harmonic; held=.15*harmonic; raw=rng.uniform(-1,1,n)
    modulation=.05*(.04+.96*np.maximum(np.sin(2*np.pi*1.31*ts),0))
    fan=signal.sosfilt(signal.butter(2,12000,fs=r,output='sos'),signal.sosfilt(signal.butter(2,5000,'highpass',fs=r,output='sos'),raw))*modulation
    static=np.diff(raw,prepend=0)*modulation; mixed=voice+fan
    vocal=(ts>1)&(phase>.03)&(phase<.37)
    assert sum(len(a) for a in WEIGHTS.values()) == 3374
    assert all(np.all(np.isfinite(a)) for a in WEIGHTS.values())
    for ai in (False,True):
        clean=process(mixed,adaptive_ai=ai); cv=process(held,adaptive_ai=ai)
        cf=process(fan,adaptive_ai=ai); cs=process(static,adaptive_ai=ai)
        cut=db(emph(mixed)[vocal])-db(emph(clean)[vocal]); tone=db(clean[vocal])-db(mixed[vocal]);
        onset=db(cv[:2400])-db(held[:2400]); tail=db(cv[-r:])-db(held[-r:]);
        fc=db(fan[:r])-db(cf[:r]); sc=db(static[:r])-db(cs[:r]);
        print(('Adaptive AI' if ai else 'Previous adaptive')+f': simultaneous cut {cut:.2f} dB; vocal change {tone:.2f} dB; clean onset {onset:.2f} dB; held end {tail:.2f} dB; first-second moving noise {fc:.2f} dB, static {sc:.2f} dB')
        if ai:
            assert cut>=8 and abs(tone)<=1 and abs(onset)<=1.5 and abs(tail)<=1 and fc>=10 and sc>=12
    # A separate generated spoken phrase from the held-out TTS speaker and held-out text.
    v=t.unit(t.tts('A boy opened the window because he wanted fresh air.','awb'))*.08
    bg=t.noise(len(v),rng,True)*.04; raw=v+bg
    old=process(raw,adaptive_ai=False); new=process(raw,adaptive_ai=True)
    print(f'Generated held-out phrase: input error SNR {db(v)-db(bg):.2f} dB; previous {db(v)-db(old-v):.2f} dB; adaptive AI {db(v)-db(new-v):.2f} dB')

if __name__=='__main__': tests()
