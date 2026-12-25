#!/bin/sh
# Native RED CLIP / SUPER SAMPLER graph, touches, HUDs and the actual clipped peak telemetry.
# Existing Super Sampler DSP audit also covers the preview (tools/supersampler/check.sh).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${SWIFTC:-swiftc}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
  echo "import Foundation"
  awk '/^final class TestParams/,/^}/; /^func json\(/,/^}/' "$here/../nativefaces/main.swift"
  cat "$here/faces.swift"
} > "$work/main.swift"
"$swiftc" -O -o "$work/faces" "$app/Graphics/DrawList.swift" "$app/Engine/StereoFieldTap.swift" "$app"/Model/NativeFace*.swift "$work/main.swift"
"$work/faces" "$work"
if [ -n "${CLIP_SAMPLER_PICTURES:-}" ]; then
  mkdir -p "$CLIP_SAMPLER_PICTURES"
  for f in "$work"/*.json; do python3 "$here/../nativefaces/render.py" "$f" "$CLIP_SAMPLER_PICTURES/$(basename "$f" .json).png" 1; done
fi
# Actual RED CLIP audio engine, using the same Linux bridge as the existing knob taper check.
mkdir "$work/rcce"
{
  echo "import Foundation"
  awk '/^struct RedClipFaceColumn/,/^}/' "$app/Model/NativeFaceClipSampler.swift"
  cat "$app/UI/NativeRedClipHistory.swift" "$here/clip.swift"
} > "$work/clip.swift"
KT_MAIN="$work/clip.swift" SWIFTC="$swiftc" sh "$here/../knobtaper/build_rcce.sh" "$work/rcce"
"$work/rcce/rcce"
# Native registration, model IDs, and actual preview wiring (not a faux quantizer).
grep -q 'NativeRedClipFace(instance: self)' "$app/Stock/RedClipStock.swift"
grep -q 'n == "SUPER SAMPLER" { return nativeSuperSamplerDesign' "$app/UI/NativeFaceView.swift"
grep -q 'preview.wave(values: values' "$app/UI/NativeSuperSamplerPreview.swift"
grep -q 'shared.waveClipped\[slot\]' "$app/UI/NativeRedClipHistory.swift"
python3 - "$app" <<'PY'
from pathlib import Path
import re, sys
app = Path(sys.argv[1])
model = (app/'Model/NativeFaceClipSampler.swift').read_text()
params = (app/'Engine/Kit/SuperSamplerDSP.swift').read_text().split('static let ix')[0]
ids=set(re.findall(r'"(ss\.[\w.]+)"', params))
used=set(re.findall(r'"(ss\.[\w.]+)"', model))
assert ids==used, (ids-used, used-ids)
print(f"all {len(ids)} Super Sampler parameters are exposed")
PY
