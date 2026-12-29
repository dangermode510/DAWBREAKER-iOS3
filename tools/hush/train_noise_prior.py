#!/usr/bin/env python3
"""Train DAWBREAKER's tiny foreground/noise spectral prior entirely from generated audio.

Requirements: Python 3, NumPy, SciPy, scikit-learn, FFmpeg built with libflite.
No recordings, music, network, or third-party pretrained weights are used. The
five system speech synthesis voices generate the phrases below; randomized
non-musical voiced/formant tones and filtered/changing noise augment the speech.
A holdout uses different phrases, voices, noise seeds, and spectra. This is a
small synthetic-data model, not a claim of speaker separation or parity with any existing noise suppressor.
Run: python tools/hush/train_noise_prior.py --variant spectral [--write weights.txt]
     python tools/hush/train_noise_prior.py --variant static [--write weights2.txt]
The native algorithm consumes the 3 × 14 band features specified in features().
"""
import argparse
import subprocess
import tempfile
from pathlib import Path
import numpy as np
from scipy import signal
from sklearn.neural_network import MLPRegressor
from sklearn.metrics import mean_absolute_error

RATE, N, H = 48000, 1024, 256
EDGES = [0, 140, 260, 400, 630, 1000, 1500, 2200, 3200, 4600, 6500, 9000, 12000, 16000, 1e9]
BANDS = len(EDGES) - 1
FFT_BIN = np.digitize(np.fft.rfftfreq(N, 1/RATE), EDGES[1:-1])
FIRST = np.flatnonzero(np.diff(FFT_BIN, prepend=-1))
COUNTS = np.bincount(FFT_BIN, minlength=BANDS)
WIN = np.hanning(N + 1)[:-1].astype(np.float32)
PHRASES = [
    "She saw the fox across the snowy street and called for help.",
    "Please close the door before the quiet morning breeze comes in.",
    "The package was delivered to the empty blue building upstairs.",
    "Just listen to the clear sound of the voice in the room.",
    "I have two green apples and several yellow peaches on the table.",
    "Fast footsteps faded when the garden gate was closed behind them.",
    "We can check every part and then repeat the test tomorrow.",
    "She said stop now but the little machine started again.",
    "Where would you go if the bridge were closed after sunset?",
    "Try three times and remember to breathe slowly when you speak.",
    "Six bright stars shine through the thin clouds tonight.",
    "Can you pass the small silver spoon from the kitchen?",
    "There's a soft thump outside while we wait for the bus.",
    "Turn left when the long road meets the quiet little lane.",
    "Paul put the book by the lamp and the hat on the shelf.",
    "Before we leave please bring the big black bag over here.",
    "A boy opened the window because he wanted fresh air.",
    "They planned to visit the park when the weather got warmer.",
    "Our new plan is different from the one we discussed before.",
    "Listen closely to these sounds as they change one by one.",
]


def tts(phrase, name):
    # Use a text file rather than putting arbitrary text in the filter syntax.
    with tempfile.TemporaryDirectory() as d:
        f = Path(d) / "sentence.txt"
        f.write_text(phrase)
        raw = subprocess.check_output(["ffmpeg", "-nostdin", "-loglevel", "error", "-f", "lavfi",
             "-i", f"flite=textfile={f}:voice={name}", "-ar", str(RATE), "-ac", "1", "-f", "f32le", "-"])
    return np.frombuffer(raw, dtype=np.float32).copy()


def unit(x):
    return x / max(1e-7, np.sqrt(np.mean(x*x)))


def spectra(x, rate=RATE):
    frames = np.lib.stride_tricks.sliding_window_view(np.pad(x, (N-H, 0)), N)[::H]
    return np.square(np.abs(np.fft.rfft(frames * WIN, axis=-1))).astype(np.float32)


def bands(p):
    s = np.add.reduceat(p, FIRST, axis=1)
    return s, s / COUNTS


def features(p):
    s, avg = bands(p)
    sq, _ = bands(p*p)
    avg = np.maximum(avg, 1e-20)
    density = np.clip(np.log10(avg / np.max(avg, axis=1, keepdims=True)), -6, 0)
    concentration = np.clip(np.log10(np.maximum(sq*COUNTS/np.maximum(s*s, 1e-38), 1)), 0, 3)
    # One-pole density history. The model sees the change *before* its update.
    history = signal.lfilter([.18], [1., -.82], avg, axis=0, zi=(.82 * avg[0])[None, :])[0]
    prev = np.vstack([avg[0], history[:-1]])
    motion = np.clip(np.log10(avg / np.maximum(prev, 1e-20)), -3, 3)
    return np.column_stack((density, concentration, motion)).astype(np.float32)


def noise(n, rng, augmented=False):
    t = np.arange(n)/RATE
    q = rng.normal(0, 1, n)
    kind = rng.integers(0, 10 if augmented else 9)
    cutoff = min(18000, rng.uniform(300, 12000))
    if kind == 0: # hiss
        q = signal.sosfilt(signal.butter(2, rng.uniform(300, 6000), 'highpass', fs=RATE, output='sos'), q)
    elif kind in (1,2): # low-passed fan, motor with changing speed, brown room tone
        q = signal.sosfilt(signal.butter(2, rng.uniform(100, 2500), fs=RATE, output='sos'), q)
        if kind == 2:
            f = rng.uniform(45, 130); ph = 2*np.pi*(f*t + 0.3*np.sin(2*np.pi*0.8*t))
            q += rng.uniform(0.1,1.8)*sum(np.sin(k*ph+rng.uniform(0,6))/k for k in range(1, 5))
    elif kind == 3: # bands resembling windy traffic / AC
        lo = rng.uniform(100, 1000); hi = min(17000, lo*rng.uniform(1.8, 8))
        q = signal.sosfilt(signal.butter(2, [lo, hi], 'bandpass', fs=RATE, output='sos'), q)
    elif kind == 4: # key clicks / irregular impact bursts, short broadband decay
        impulses = np.zeros(n)
        at = rng.integers(0, n, size=max(2,int(n/RATE*rng.uniform(2, 18))))
        impulses[at] = rng.uniform(-1, 1, len(at))
        ir = rng.uniform(-1,1, int(.025*RATE))*np.exp(-np.arange(int(.025*RATE))/(RATE*.004))
        q = q*.04 + 30*signal.fftconvolve(impulses, ir, mode='full')[:n]
    elif kind == 5: # broadband noise with irregular bursts / movement
        env = 0.1+0.9*np.maximum(np.sin(2*np.pi*rng.uniform(.8,8)*t),0)
        q *= env
    elif kind == 6: # narrow hum plus light hiss
        f= rng.uniform(45,140)
        q *= .06
        for k in range(1, 9):q += np.sin(2*np.pi*f*k*t+rng.uniform(0,6))*rng.uniform(.2,1.2)/k
    elif kind == 7: # low-pass irregular rumble
        q = signal.sosfilt(signal.butter(2, rng.uniform(70, 300), fs=RATE, output='sos'), q)
    elif kind == 8: # wideband background
        q = signal.sosfilt(signal.butter(2, cutoff, fs=RATE, output='sos'), q)
    else: # emphasized high-frequency electronics/static and movement
        q = np.diff(q, prepend=0)
        q *= .04 + .96*np.clip(np.sin(2*np.pi*rng.uniform(.5,4)*t+rng.uniform(0,6)),0,1)
    if rng.random()<.8:
        env=0.2+0.8*(0.5+0.5*np.sin(2*np.pi*rng.uniform(.2,3)*t+rng.uniform(0,6)))
        q *= env
    return unit(q).astype(np.float32)


def voiced(n, rng):
    """Non-musical changing vowels (no melody, accompaniment, or copyrighted material)."""
    t = np.arange(n)/RATE
    f0 = rng.uniform(90, 380)
    f = f0*(1 + rng.uniform(.002,.06)*np.sin(2*np.pi*rng.uniform(2,7)*t) + rng.uniform(-.20,.20)*np.sin(2*np.pi*.6*t))
    ph = 2*np.pi*np.cumsum(f)/RATE
    vowel = np.array([rng.uniform(320,850),rng.uniform(950,2600), rng.uniform(2800,4200)])
    q = np.zeros(n)
    for h in range(1, min(65, int(14000/f0))):
        hf = h*f0
        a=(.25 + sum(np.exp(-.5*((hf-v)/w)**2) for v,w in zip(vowel,[160,280,400])))/h**rng.uniform(.5,1.5)
        q+=a*np.sin(h*ph+rng.uniform(0,6))
    if rng.random()<.75:
        env = np.clip(4 * np.sin(2*np.pi*rng.uniform(.8,3)*t)+.5,0,1)
        env = signal.sosfilt(signal.butter(1, 18, fs=RATE, output='sos'),env)
        q*=env
    return unit(q).astype(np.float32)


def build(holdout, augmented=False):
    rng = np.random.default_rng(83110 if holdout else 20261226)
    names = ['awb'] if holdout else ['kal','slt','rms','kal16']
    phrases = PHRASES[15:] if holdout else PHRASES[:15]
    sources = [tts(p, name) for name in names for p in phrases]
    X, Y = [], []
    for j in range(90 if holdout else (550 if augmented else 460)):
        if j%5 == 0:
            speech = voiced(int(RATE*rng.uniform(.8,2.4)),rng)
        else:
            speech = sources[j%len(sources)]
            # Change speaking speed/pitch and input timbre.
            step = rng.uniform(.82,1.18); speech = np.interp(np.arange(0,len(speech)-1,step), np.arange(len(speech)), speech)
            speech = np.pad(speech,(int(RATE*rng.uniform(.04,.22)),int(RATE*rng.uniform(.04,.25))))
        speech = unit(speech).astype(np.float32)
        if j%8==0:speech *= 0 # noise-alone examples
        if j%13==0: bg=np.zeros_like(speech) # clean voice examples
        else:bg=noise(len(speech),rng,augmented)*10**(-rng.uniform(-10,30)/20)
        # Flite is narrow-band; vary speech tilt and model clean unvoiced /s/ alongside ambience.
        if j%3 == 0 and np.any(speech):
            s=signal.sosfilt(signal.butter(2, rng.uniform(4500,14000), fs=RATE, output='sos'), speech)
            speech = unit(s).astype(np.float32)
        if j%5==3 and np.any(speech):
            env = np.maximum(0, np.sin(2*np.pi*np.arange(len(speech))/RATE*rng.uniform(1,4)))
            s=signal.sosfilt(signal.butter(1, 2800, 'highpass', fs=RATE, output='sos'), rng.normal(0,1,len(speech)))
            speech += .07*env*unit(s)
        sp=spectra(speech); npow=spectra(bg); mixed=spectra(speech+bg)
        bs,_=bands(sp); bn,_=bands(npow)
        # Amplitude masks plus global foreground activity. Empty bands are noise, not signal.
        target=np.sqrt(bs/np.maximum(bs+bn, 1e-15))
        global_target=np.sqrt(np.sum(bs,1)/np.maximum(np.sum(bs+bn,1),1e-15))[:,None]
        features_ = features(mixed)
        # No adjacent frames across train/holdout; sample every 4 hops to balance examples.
        idx=np.arange(rng.integers(0,4),len(target),4)
        X.append(features_[idx]);Y.append(np.column_stack((target,global_target))[idx])
    return np.concatenate(X).astype(np.float32), np.concatenate(Y).astype(np.float32)


def main():
    parser=argparse.ArgumentParser();parser.add_argument('--write', type=Path)
    parser.add_argument('--variant', choices=('spectral','static'), default='spectral');args=parser.parse_args()
    augmented=args.variant=='static'
    x,y=build(False, augmented);vx,vy=build(True, augmented)
    model=MLPRegressor(hidden_layer_sizes=(24,16), max_iter=100, early_stopping=True, batch_size=512,
                       random_state=13, activation='relu', alpha=.0001, learning_rate_init=.002,
                       n_iter_no_change=10, validation_fraction=.08)
    model.fit(x,y)
    pred=np.clip(model.predict(vx),0,1)
    print('examples train',len(x),'holdout',len(vx),'iterations',model.n_iter_)
    print('held-out MAE mask:',mean_absolute_error(vy,pred),'global MAE:',mean_absolute_error(vy[:,-1],pred[:,-1]))
    for label,sel in [('noise',vy[:,-1]<.05),('voice',vy[:,-1]>.95),('mixed', (vy[:,-1]>.3)&(vy[:,-1]<.9))]:
        print(label,'frames',sel.sum(),'foreground median',np.median(pred[sel,-1]),'quantiles',np.quantile(pred[sel,-1],[.1,.9]))
    if args.write:
        lines=[]
        for i,(a,b) in enumerate(zip(model.coefs_,model.intercepts_)):
            for name, vals in [(f'w{i+1}',a.T.flatten()),(f'b{i+1}',b)]:
                name=('s' if augmented else '')+name
                lines.append(f'    static let {name}: [Float] = [')
                for j in range(0,len(vals),10):lines.append('        '+', '.join(f'{v:.7g}' for v in vals[j:j+10])+',')
                lines.append('    ]')
        args.write.write_text('\n'.join(lines)+'\n')

if __name__=='__main__': main()
