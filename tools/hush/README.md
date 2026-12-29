# HUSH Adaptive AI spectral noise prior

HUSH's existing STFT (linked stereo, four Hann overlaps, one frame of latency) still performs the actual noise reduction. ADAPTIVE mode augments it with **two locally trained 42→24→16→15 ReLU networks**, totaling 3,374 coefficients (13.2 KiB of Float weights). The 42 inputs describe 14 bands: relative power density, spectral concentration, and motion from a running per-band energy estimate. Outputs estimate amplitude foreground masks per band and across the frame. The complementary priors agree on voice and disagree on certain noise spectra; taking their lower estimates gives stronger evidence for changing noise. Their soft confidence adjusts per-bin noise tracking and gain, while spectral harmonic protection and a short foreground hangover preserve voiced partials and transitions. The latest foreground-continuity refinement keeps both model votes: joint foreground evidence supplies a local band gain floor where neighbouring low-pitch Hann lobes overlap, a stronger single vote can protect an independently isolated spectral peak, and only jointly confirmed partials seed a bounded, decaying per-bin foreground footprint. A power drop clears that footprint; a weaker current foreground vote must still support its use. The old minimum-statistics noise ceiling may lift only when both models support sustained, significant background energy for approximately 0.14–0.22 s, avoiding newly aggressive removal of brief unvoiced bursts. No weights, parameters, latency, external model, or UI changed. It is not a hard voice gate.

- The per-bin estimate remains decision-directed and limited by the DENOISE floor. The **default for a new insert is 24 dB**; existing saved explicit values, range (0–30 dB), stable parameter IDs, choices, presets, LEARN/FIXED prints, CLEAN/REMOVED routing, and stereo image are preserved. SENSITIVITY also adjusts the prior confidence. With DENOISE and DEREVERB at zero the output remains the latency-compensated input.
- The model arrays and all fixed-size inference buffers are prepared before processing; inference is ordinary fixed-width Float arithmetic. No Core ML load, network, cloud, allocation, worker scheduling, or lock is introduced on the render callback. Latency is unchanged (1024 samples at 48 kHz). CPU measurements must come from the native regression and physical device, not this reference script.
- No speech recording leaves the device. The model is a lightweight, synthetic-data-trained detector and cannot separate arbitrary overlapping voices, music, or a signal whose time-frequency content is indistinguishable from the foreground. Moderate DENOISE and audition LISTEN REMOVED are appropriate when the voice is affected.

## Training and reproducibility

`train_noise_prior.py` produces all weights from generated, non-musical speech/vowel signals mixed with generated noise: hiss, fan, hum, moving traffic/AC-like bands, keyboard-like impacts, fluctuating bursts, narrow hum, rumble, and broadband static. It uses FFmpeg's system Flite synthesizer for original phrases, independent synthetic varying formants, varied pitch/rate and level, and fixed random seeds. A held-out Flite voice, phrases, and noise seeds are never used in training. The two variants use slightly different noise distributions; the second adds emphasized electronic static examples. No third-party noise-reduction model, utterance corpus, Flite code/voices or licensed music/audio is shipped with HUSH. There is no Python dependency at runtime.

Training environment: Python 3, NumPy 2.3.5, scikit-learn 1.8.0, SciPy, FFmpeg built with libflite. Other implementations or versions can produce slightly different learned weights.

```sh
OPENBLAS_NUM_THREADS=2 OMP_NUM_THREADS=2 python tools/hush/train_noise_prior.py --variant spectral --write /tmp/hush-spectral.txt
OPENBLAS_NUM_THREADS=2 OMP_NUM_THREADS=2 python tools/hush/train_noise_prior.py --variant static --write /tmp/hush-static.txt
```

| Learned prior | Training frames | Held-out frames | Held-out per-output mask MAE | Noise-only global foreground median | Clean-foreground global median |
| --- | ---: | ---: | ---: | ---: | ---: |
| Spectral | 71,889 | 12,960 | 0.156 | 0.084 | 0.970 |
| Static | 84,397 | 12,585 | 0.155 | 0.058 | 0.954 |

The solver reached its 100-iteration limit. These quality measures are synthetic holdout performance, not real-world speech-separation benchmarks.

## Tests

The native Swift DSP test is authoritative: `sh tools/hush/check.sh`. The quality matrix additionally uses the actual stock KitEffectProcessor and its parameter mailbox, not a numerical surrogate. It retains prior latency/null, attenuation floor, stationary hiss, LEARN/FIXED, dereverb, integrity, finite endpoints and CPU checks. New tests exercise a cold vocal onset, six-second sustained clean vowel, changing noise while the vocal remains active, quiet and nonstationary background, independent stereo antiphase preservation, and arbitrary input block lengths.

A separately runnable numerical reference on 48 kHz mono fixtures (`python tools/hush/reference_check.py`) loads the exact bundled weights from Swift and compares the previous noise-mask equations with the new adaptive prior. Historical measurements for the original Adaptive AI release in the independent numerical reference:

| Generated fixture | Previous adaptive | Adaptive AI |
| --- | ---: | ---: |
| Moving 5–12 kHz noise during voiced notes (attenuation) | 0.12 dB | 12.26 dB |
| Simultaneous foreground level change | −0.00 dB | −0.02 dB |
| Clean onset level change, first 50 ms | −2.22 dB | −0.53 dB |
| Clean 6-second vowel level change, final second | −23.71 dB | −0.34 dB |
| Moving isolated 5–12 kHz noise, first second | 0.03 dB | 19.24 dB |
| Moving broadband static, first second | 0.03 dB | 21.53 dB |
| Error-to-clean reference ratio on held-out generated phrase | 10.43 dB | 13.04 dB |

These historical figures verify the original independent numerical reference only, not native iOS sound quality, live input routing, real-world denoising or CPU. The reference equations now include the latest quality refinement. The following additional paired measurements used the original and revised native Swift **HushDSP and KitFFT**, with identical synthetic inputs at 44.1/48/96 kHz. The test also checks the stock host path produces the same audio as the direct DSP. Native iPad listening and profiling are not yet verified.

| New paired fixture | Prior Adaptive AI | Joint-evidence refinement |
| --- | ---: | ---: |
| 96 clean formant-vowel cases (70–440 Hz, two RMS levels, 24/30 dB reduction): worst sustained level loss | 20.83 dB | 0.44 dB |
| Same matrix: worst first 50 ms onset loss | 13.83 dB | 0.84 dB |
| 100 Hz voice with newly appearing fan: error-to-clean SNR, 3 rates | 0.91–1.36 dB | 6.95–11.51 dB |
| Same deep voice with newly appearing high hiss | 0.78–0.88 dB | 5.74–7.24 dB |
| Same deep voice with newly appearing pure/harmonic hum | 1.60–2.77 dB | 11.59–12.00 dB |
| Isolated changing fan: attenuation | 14.37–18.83 dB | 15.54–21.00 dB |
| Background after a confirmed note stops (48 kHz) | 21.86 dB | 23.94 dB |

The error-to-clean metric includes both residual noise and lost voice; loud new background and low-pitch vocals still cannot always be separated, especially from a single microphone, and the mixed fan/hiss results do not necessarily exceed unprocessed-input SNR. Short synthetic breath/plosive segments (which resemble noise) are no more attenuated than before, not perfect reconstructions. LEARN/FIXED and dereverb-only clean/removed output fingerprints were bit-identical between paired Linux native runs; the original latency, attenuation-floor and CLEAN + REMOVED complement tests remain unchanged. Additional data consists solely of generated non-musical signal fixtures. The last figure started with a 6.02 dB input error SNR. Real spoken/rapped/sung recordings and different real backgrounds should be evaluated on the iPad, using the REMOVED audition and dry reference.

Algorithm references: [Valin, hybrid DSP/deep learning real-time full-band speech enhancement (2018)](https://arxiv.org/abs/1709.08243) (band-mask hybrid approach), [Gerkmann and Hendriks, noise power estimation based on speech presence probability (2011)](https://sps.ewi.tudelft.nl/pubs/gerkmann2011waspaa.pdf) (soft speech-presence noise estimator). The code and trained priors above are DAWBREAKER's own implementation, not a port of any existing noise suppressor.
