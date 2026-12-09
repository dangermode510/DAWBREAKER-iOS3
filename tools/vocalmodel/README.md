# Vocal model → Core ML (Stem Separation's VOCALS and INSTRUMENTAL)

Converts Mel-Band RoFormer with the FV4 vocal weights (`voc_fv4.ckpt`, SHA-256 pinned in
`weights.py`; where they come from: `DAWBREAKER.swiftpm/Resources/AIModels/VocalFV4-LICENSE.txt`)
to the Core ML files the app loads (`Engine/VocalSeparatorAI.swift`). Only the network is
converted (`core.py`); chunking at overlap 8, STFT, band picking, mask averaging and iSTFT run in
Swift (`Engine/VocalSeparation.swift`).

```
uv venv -p 3.12 venv && . venv/bin/activate
uv pip install torch==2.5.1 --index-url https://download.pytorch.org/whl/cpu
uv pip install coremltools==8.3.0 numpy==1.26.4 einops beartype rotary_embedding_torch librosa pyyaml soundfile
# the MIT training code's network files, laid out as models/bs_roformer/{mel_band_roformer,attend}.py
# (plus empty __init__.py files) in <code dir>, and the checkpoint:
#   huggingface.co/GaboxR67/MelBandRoformers  melbandroformers/vocals/voc_fv4.ckpt

# 1. the Swift plan (numpy) around the converted network form must equal the training code's
#    own separation at overlap 8 (needs a 44.1 kHz mix longer than 14 s):
python mirror.py <code dir> voc_fv4.ckpt mix.wav 16          # prints the max error (expect ~1e-5 of peak)
# 2. convert (FP16 ML program, iOS 16); writes the app's files into <out>:
python convert.py <code dir> out voc_fv4.ckpt
cp out/VocalFV4.dmmodel out/VocalFV4-*.dmweights ../../DAWBREAKER.swiftpm/Resources/AIModels/
```
`freq_indices.txt` is the model's band list (also stored in the model's metadata), used by
`check.sh`. Bump `VocalStemsAI.loader`'s `version` whenever the files change: stems split with
another version are split again.
