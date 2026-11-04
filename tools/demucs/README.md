# Demucs → Core ML (DAWBREAKER's AI stems)

Converts Meta's HTDemucs 6-stem model (`htdemucs_6s`, signature 5c90dfd2, MIT licence) to the
Core ML files the app loads (`Engine/StemSeparatorAI.swift`). Core ML has no complex STFT, so
only the network is converted (`core.py`); the STFT / iSTFT / segmenting run in Swift.

```
uv venv -p 3.12 venv && . venv/bin/activate
uv pip install torch==2.5.1 coremltools==8.3.0 numpy==1.26.4 demucs==4.0.1 einops
curl -LO https://dl.fbaipublicfiles.com/demucs/hybrid_transformer/5c90dfd2-34c22ccb.th

# 1. the Swift algorithm (written in numpy) must equal Demucs' own apply_model:
python mirror.py . 5c90dfd2-34c22ccb.th          # prints the max error (expect ~1e-7 relative)
# 2. convert (FP16 ML program, iOS 16):
python convert.py . out 5c90dfd2-34c22ccb.th
# 3. install into the app under neutral names:
cp out/HTDemucs6.mlpackage/Data/com.apple.CoreML/model.mlmodel          ../../DAWBREAKER.swiftpm/Resources/AIModels/HTDemucs6.dmmodel
cp out/HTDemucs6.mlpackage/Data/com.apple.CoreML/weights/weight.bin     ../../DAWBREAKER.swiftpm/Resources/AIModels/HTDemucs6.dmweights
```
Bump `DemucsStems.loader`'s `version` whenever the files change. Without the files the app uses
its signal-processing splitter (`Engine/StemSeparator.swift`).
