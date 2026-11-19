# DANGER STEMS: our own stem splitter (training kit)

DAWBREAKER's own stem model, trained only on music Danger Audio owns or holds commercial rights
to. It splits a sound into the four KARATE SAMPLER stems: VOCALS, MELODY (every instrument that
isn't drums or bass), BASS, DRUMS. Until it is trained and bundled, KARATE SAMPLER keeps using the
stem model already in the app, then the signal-processing splitter (no AI at all) as a fallback.

## What the training needs

Multitracks, not finished beats. A model learns to split by seeing a mix next to its own parts,
so every song is a folder of stems that add up to the song:

    data/
      Song Name 01/
        drums.wav    bass.wav    melody.wav    vocals.wav
      Song Name 02/
        drums.wav    bass.wav    melody.wav            (no vocals is fine: an instrumental)

- Bounce each stem from the original session, the whole song, same start, same length,
  44.1 or 48 kHz, 16 or 24 bit, stereo. MELODY = every instrument that isn't drums or bass.
- Effects printed as on the record (reverb and delay stay with their part).
- Vocals: beats alone teach DRUMS, BASS and MELODY. For VOCALS the model needs songs with
  vocals as their own stem (own sessions, or acapellas plus instrumentals cleared for
  commercial use).
- Amount: 150 songs is a start; 400 or more sounds good across styles; 1,000 is excellent.
  Variety beats count: different drum sounds, keys, tempos, mix styles.
- Never use the public research sets (they are non-commercial), sample-pack demo songs or
  anything without written rights.

`validate.py data/` checks every folder (names, lengths, rates, silence, clipping) before
training and prints what it found.

## Training

    python3 train.py data/ --out runs/first     # resumes when run again
    python3 export.py runs/first/best.pt        # → DangerStems.mlpackage for the iPad

- `model.py`: a compact mask network on the spectrogram (about 8 million weights), built to
  run on the iPad's Neural Engine well under real time.
- Every step mixes stems from different songs at random levels, pitch and tempo (remixing),
  so 400 songs give millions of different training mixes.
- Compute: one rented cloud GPU (24 GB) for about 2 to 4 days per run, roughly 50 to 150 dollars.
  Expect 2 or 3 runs before it is good enough to ship.
- Quality is measured on 10 % of the songs held back from training (signal-to-distortion
  per stem), printed every epoch.

## Into the app

`export.py` writes the network without its STFT (the app does the STFT and the mask, like it
does for the model it has now) with the stem names in its metadata. Bundled as
`Resources/AIModels/DangerStems.*`, it goes first in the order: DANGER STEMS, then the
current model, then the signal-processing splitter.

`check.sh` (in the regression run) proves the kit parses and that `validate.py` reads a made-up
song correctly; it needs no GPU.
