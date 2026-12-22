#!/bin/sh
# How far each control moves the sound, on Linux (no Xcode): every 500-series module, stock kit
# plug-in (with PRISM EQ, DOWNSHIFT, Q-Sampler) and MS26 knob rendered at min / mid / max and
# measured (tools/knobdepth/measure.swift); controls under a score of 3 (dB, or cents / 4) are listed
# as WEAK / LOW. A report, not a pass / fail check: about an hour for everything, so it is named
# report.sh and is not part of the tools/*/check.sh regression pass. The Mix / Dry-Wet knobs have
# their own pass / fail sweep next to it (check.sh, about 4 minutes), which is.
# Usage: SWIFTC=path/to/swiftc tools/knobdepth/report.sh   (KD_PART=modules|stock|ms26 for one part, KD_ONLY=NAME for one plug-in)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${SWIFTC:-swiftc}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
# The cpu check's stubs and lifted engine pieces.
sed -n "/cat > \"\$work\/stubs.swift\" <<'SWIFT'/,/^SWIFT\$/p" "$here/../cpu/check.sh" | sed '1d;$d' > "$work/stubs.swift"
sed 's/^import Accelerate$//' "$app/Engine/FFTConvolver.swift" > "$work/FFTConvolver.swift"
sed 's/^import Accelerate$//' "$app/Catalog/Modules/SpectralModules.swift" > "$work/SpectralModules.swift"
{ echo "import Foundation"; awk '/^final class SampleBuffer/,/^}/; /^final class SampleDelay/,/^}/' "$app/Engine/RealtimeLock.swift"; } > "$work/slot.swift"
cp "$here/modules_main.swift" "$work/main.swift"
{ echo "import Foundation"; awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"; } > "$work/key.swift"
if [ -z "$KD_PART" ] || [ "$KD_PART" = modules ]; then
"$swiftc" -O -wmo -swift-version 5 -module-name KnobDepth -o "$work/check" "$work/stubs.swift" "$work/main.swift" "$here/measure.swift" \
    "$here/../cpu/vdsp_shim.swift" "$work/FFTConvolver.swift" "$work/SpectralModules.swift" "$work/key.swift" "$work/slot.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" "$app/Engine/VectorOps.swift" \
    "$app/Engine/Telemetry.swift" "$app/Model/Scales.swift" "$app/Catalog/Modules/ModuleBase.swift" \
    "$app/Catalog/Modules/ApprovedModules.swift" "$app/Catalog/Modules/DynamicsModules.swift" "$app/Catalog/Modules/PitchModules.swift" "$app/Engine/PitchCorrection.swift" \
    "$app/Catalog/Modules/TimeModules.swift" "$app/Catalog/Modules/ToneModules.swift" "$app/Catalog/Modules/VisualModules.swift" "$app"/Catalog/Modules/FX*.swift \
    "$app/Catalog/Modules/ModuleClock.swift" "$app/Catalog/Modules/ParameterDisplay.swift" \
    "$app/Catalog/EffectCatalog.swift" "$app/Engine/Sidechain.swift" "$app/Model/AudioTrackInput.swift" 2>&1 | grep -v warning || true
"$work/check"
fi

# Stock plug-ins (PRISM EQ, DOWNSHIFT, Q-Sampler, kit effects and instruments): the plug-in
# DSP check's build, with this program as its main.
if [ -z "$KD_PART" ] || [ "$KD_PART" = stock ]; then
sed -e "/^cat > \"\$work\/main.swift\" <<'SWIFT'\$/,/^SWIFT\$/d" -e 's#^"\$work/check"$##' \
    -e 's#"\$app/Tests/PluginDSPSelfTest.swift"#"$app/Tests/PluginDSPSelfTest.swift" "$work/measure.swift"#' \
    "$here/../plugindsp/check.sh" > "$work/plugindsp.sh"
mkdir -p "$work/stock"
cp "$here/stock_main.swift" "$work/stock/main.swift"; cp "$here/measure.swift" "$work/stock/measure.swift"
sed -i 's#^work=\$(mktemp -d)$#work='"$work/stock"'#' "$work/plugindsp.sh"
sed -i -e "s#^here=.*#here=$here/../plugindsp#" -e 's#\$(dirname "\$0")#$here#g' "$work/plugindsp.sh"
SWIFTC="$swiftc" sh "$work/plugindsp.sh" 2>&1 | grep -v warning || true
"$work/stock/check"
fi

# MS26: the voice bank as tools/cpu/check.sh builds it.
if [ -z "$KD_PART" ] || [ "$KD_PART" = ms26 ]; then
M="$app/Stock/MS26"
mkdir -p "$work/ms26"
sed 's/guard let url = MS26Resources.layoutURL,/guard let url = Optional(URL(fileURLWithPath: "MS26Layout.json")),/' "$M/MSPanelModel.swift" > "$work/ms26/panel.swift"
{ echo "import Foundation"; awk '/^struct MS26SequencerSnapshot/{p=1} /^final class PresetStore/{exit} p{print}' "$M/MSPresetSystem.swift" | grep -v "UTType"; } > "$work/ms26/presets.swift"
sed 's/^import os$/import Foundation/' "$M/MSMS26VoiceBank.swift" > "$work/ms26/MSMS26VoiceBank.swift"
echo 'import Foundation
final class MS26UnfairLock { private let l = NSLock(); func lock() { l.lock() }; func unlock() { l.unlock() }; func tryLock() -> Bool { l.try() } }' > "$work/ms26/lock.swift"
cp "$here/ms26_main.swift" "$work/ms26/main.swift"; cp "$app/Resources/MS26/MS26Layout.json" "$work/ms26/"
"$swiftc" -O -wmo -swift-version 5 -module-name MS26Depth -o "$work/ms26depth" "$work/ms26/main.swift" "$here/measure.swift" "$work/ms26/panel.swift" \
    "$work/ms26/presets.swift" "$work/ms26/lock.swift" "$work/ms26/MSMS26VoiceBank.swift" "$M/MSMS26DSP.swift" "$M/MSMS26VoiceLanes.swift" \
    "$M"/MSFactoryPresets*.swift "$M/MSRouterSetupsMultiCord.swift" 2>&1 | grep -v warning || true
(cd "$work/ms26" && "$work/ms26depth")
fi
