#!/bin/sh
# Vocal separation around the FV4 network (Engine/VocalSeparation.swift), on Linux (no Xcode):
#   1. the files it adds or touches parse;
#   2. its settings (overlap 8 by default) and its chunked separation, run against a plain
#      full-length version of the same steps (main.swift), with tools/cpu/vdsp_shim.swift
#      standing in for Accelerate;
#   3. source rules: the model loads only inside the split and is let go after it; the weights
#      parts and licence file are in the app; Stem Separation runs the vocal pass.
# The network itself is checked by mirror.py (needs the training code and the checkpoint).
# Usage: tools/vocalmodel/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
pass=0; fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "  FAIL $1"; }

for f in Engine/VocalSeparation.swift Engine/VocalSeparatorAI.swift Engine/AIModels.swift Model/AudioAnalysisCenter.swift \
         Model/AutoAnalysis.swift UI/SettingsAppPanes.swift; do
  if "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then ok; else bad "$f does not parse"; head -20 "$work/parse.log"; fi
done

sed 's/^import Accelerate$//' "$app/Engine/VocalSeparation.swift" > "$work/VocalSeparation.swift"
sed 's/^import Accelerate$//' "$app/Engine/FFTConvolver.swift" > "$work/FFTConvolver.swift"
if "$swiftc" -O "$work/VocalSeparation.swift" "$work/FFTConvolver.swift" "$here/../cpu/vdsp_shim.swift" "$here/main.swift" \
     -o "$work/vocal" > "$work/build.log" 2>&1; then
  if "$work/vocal" "$here/freq_indices.txt"; then ok; else bad "self-test lines failed"; fi
else
  bad "self-test does not build"; head -30 "$work/build.log"
fi

has() { grep -q -- "$2" "$app/$1"; }
if has Engine/VocalSeparatorAI.swift 'defer { loader.unload(); cpuLoader.unload() }'; then ok; else bad "the vocal model must be let go after each split"; fi
if has Model/AudioAnalysisCenter.swift 'VocalStemsAI.separate('; then ok; else bad "Stem Separation must run the vocal pass"; fi
if has Engine/VocalSeparatorAI.swift 'overlap: Int = VocalSplit.overlap()'; then ok; else bad "the split must use the Vocal Overlap setting"; fi
for i in 1 2 3 4 5; do
  f="$app/Resources/AIModels/VocalFV4-$i.dmweights"
  if [ -f "$f" ] && [ "$(wc -c < "$f")" -lt 100000000 ]; then ok; else bad "VocalFV4-$i.dmweights must be in the app, under 100 MB"; fi
done
if [ -f "$app/Resources/AIModels/VocalFV4.dmmodel" ] && [ -f "$app/Resources/AIModels/VocalFV4-LICENSE.txt" ]; then ok; else bad "the vocal model spec and its notice must be in the app"; fi

echo "vocalmodel: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
