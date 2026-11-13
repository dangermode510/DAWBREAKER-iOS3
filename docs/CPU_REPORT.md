# DAWBREAKER — what costs CPU, heaviest first

How much of one processor core each part of the app needs, measured with the checks in `tools/`
(48 kHz, 256-sample blocks; instruments play an 8-note chord, drum machines play sixteenth
notes, effects process noise). The numbers come from a 2.1 GHz cloud server core, which is slower
than an iPad's: on the iPad every figure is lower, but the order is the same. Repeated runs on the
server vary by up to a third, so read small differences as equal. Everything is under the 2 % per
plug-in limit.

On the iPad itself: **Settings › General › Engine › DSP by Track** shows what each track costs
while a project plays, **Stress Test** times whole mixes, and **Smoothness** (new) shows how many
screen frames each part of the app drops while you scroll, zoom and open windows.

Last measured: 2026-11-09. Re-run with `tools/cpu/check.sh`, `tools/kit/check.sh --cpu`,
`tools/dspsession/check.sh` (BREAKDOWN=1 for per track) and `tools/qsplayhead/check.sh`.

## Instruments and effects

| Plug-in | Before | Now | Notes |
|---|---:|---:|---|
| MS26 (Choir Glow, 8-note chord) | 1.65 % | 1.65 % | Every patch runs its patch cords per sample. Unchanged on purpose: a lighter MS26 means a rebuilt voice whose sound is not sample-identical (waiting on a decision). |
| MS26 (Silk Chords) | 1.60 % | 1.60 % | as above |
| RED CLIP at 4× oversampling | 1.49 % | 1.49 % | The oversampling is the cost (1× 0.55 %, 2× 0.97 %). |
| QUADPRESS | 1.48 % | 0.73 % | Same sound, bit for bit. |
| KITROOM | 1.47 % | 1.47 % | Already block-based; the drum voices are the work. |
| TRUEPHASE EQ | 1.46 % | 0.30 % | Both channels now share one FFT. |
| MIRROR EQ | 1.46 % | 0.30 % | as above |
| SPECTRA | 1.44 % | 1.44 % | |
| MS26 (Clock Drift) | 1.38 % | 1.38 % | |
| IR ROOM | 1.35 % | 1.35 % | Upper bound: the server has no Accelerate; the iPad's FFTs are much faster. |
| CHAMBER | 1.25 % | 1.25 % | |
| HALO | 1.23 % | 0.88 % | Same sound, bit for bit. |
| FINISHER | 1.07 % | 1.07 % | |
| VOLT | 1.05 % | 1.05 % | |
| VECTOR | 1.05 % | 1.05 % | |
| HORNLINE | 1.01 % | 1.01 % | |
| GRAIN | 0.96 % | 0.96 % | |
| MS26 (INIT) | 0.93 % | 0.93 % | |
| CONSOLE E | 0.86 % | 0.86 % | A modelled console in double precision (curves per sample); faster maths would change its sound. |
| RESTORE | 0.81 % | 0.81 % | |
| TUNE | 0.80 % | 0.80 % | (LOW latency 0.56 %) |
| VAULT | 0.72 % | 0.72 % | |
| SUBLINE | 0.61 % | 0.61 % | |
| GRAND | 0.54 % | 0.54 % | Rebuilt 2026-11-13 as string waveguides (was 0.81 % as the old partial model). |
| Quick Sampler (8-note chord) | 0.58 % | 0.58 % | |
| MANGLE | 0.58 % | 0.58 % | |
| TAPGRID | 0.52 % | 0.52 % | |
| MASTER | 0.51 % | 0.51 % | |
| TUNER | 0.51 % | 0.51 % | |
| ENSEMBLE | 0.48 % | 0.48 % | |
| VOXFORM | 0.45 % | 0.45 % | |
| PULSE | 0.42 % | 0.42 % | |
| BANDPRESS, BRICK, DOWNSHIFT, SPRING, SWEEP | 0.31 – 0.41 % | same | |
| Everything else (34 effects) | under 0.30 % | same | ECHO, PRESS, SCULPT, DESK, TRIM, PRISM EQ and the rest. |

A plug-in on a silent track sleeps after 2 seconds (about 0.002 % of a core each): 1,000 plug-ins
on 1,000 tracks with 100 playing cost about 9 % of one core in all.

## The engine, per track

A test session of 17 tracks (an audio track with six plug-ins, two Quick Sampler MIDI tracks, a
step sequencer with eight lanes, a four-track Drum Buss, two sends and the Stereo Out) needs
about 6 % of one core in all, 3.5 % of each block's time when every core helps.

| Track | Share of one core |
|---|---:|
| Quick Sampler MIDI track (chords) | 1.3 % each |
| Audio track with six plug-ins | 0.9 % |
| Send with a reverb | 0.3 % |
| Step sequencer lane (one-shot sampler) | 0.1 – 0.3 % each |
| Drum Buss track | 0.1 – 0.15 % each |
| Stereo Out | 0.15 % |
| Stack mains, a send with no plug-in | under 0.03 % |

## The screen (what costs frames)

Drawing happens on the main thread; a frame that takes longer than 8 ms (120 Hz) or 16 ms (60 Hz)
is dropped and a scroll stutters. These can't be timed on the server, so this is the list of
everything that draws every frame, with what it costs and what changed. Settings › General ›
Smoothness measures the real result on the iPad.

| What draws every frame | Before | Now |
|---|---|---|
| Console E plug-in window | The whole 500-series panel (every knob, button, lamp, fader) was rebuilt 30 times a second while sound passed. | Only the lamps, ladders and peak readouts redraw. |
| Red Clip window | Three layers redrew at the screen's rate (or 20 – 30 a second) forever, even when silent. | They redraw while the meters move and rest one second after silence. |
| SCOPE screens (both faces) | Redrew 30 – 60 times a second forever. | Rest once the trace is flat. |
| Quick Sampler playheads | Redrew 60 times a second forever. | Rest when no voice plays. |
| Piano roll scroll / zoom | Drew every note of the region every frame, and built a small list for every keyboard row. | Draws only the notes on screen; no list per row. |
| Tracks area zoom: MIDI clips | One fill per note and two lists per clip, every frame of a pinch. | One fill per clip. |
| Tracks area ruler, grid and punch ruler | One draw per line or tick, every frame of a scroll. | One draw per kind of line. |
| Meters (mixer, headers, plug-in rack) | Paced at 60 a second, 30 while a scroll moves (unchanged). | |
| Waveforms | Drawn from stored peaks, only the part on screen (unchanged). | |
| Faces with moving parts (reels, rotors, vinyl) | Run only while the machine plays (unchanged). | |

The check `tools/frame/check.sh` fails the build if any of this comes back: a display-rate redraw
that never rests, a timer faster than 30 a second, a shadow on scrolling content, the piano roll
drawing off-screen notes, or a scroll that isn't counted in Smoothness.
