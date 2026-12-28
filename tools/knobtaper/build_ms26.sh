#!/bin/sh
# Builds the MS26 audit (ms26_main.swift) into $1: the voice bank as tools/cpu/check.sh builds it,
# with the parameter map and readouts as tools/knobtaper/build_kits.sh builds them.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
M="$app/Stock/MS26"
swiftc=${SWIFTC:-swiftc}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$1
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n "/cat > \"\$work\/stubs.swift\" <<'SWIFT'/,/^SWIFT\$/p" "$here/../kit/check.sh" | sed '1d;$d' | grep -v '^enum PanReadout' > "$work/stubs.swift"
awk '/^enum PanReadout/,/^}/' "$app/UI/AnalogKit.swift" >> "$work/stubs.swift"   # the real pan readout
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
sed 's/guard let url = MS26Resources.layoutURL,/guard let url = Optional(URL(fileURLWithPath: "MS26Layout.json")),/' "$M/MSPanelModel.swift" > "$work/panel.swift"
{ echo "import Foundation"; awk '/^struct MS26SequencerSnapshot/{p=1} /^final class PresetStore/{exit} p{print}' "$M/MSPresetSystem.swift" | grep -v "UTType"; } > "$work/presets.swift"
sed 's/^import os$/import Foundation/' "$M/MSMS26VoiceBank.swift" > "$work/MSMS26VoiceBank.swift"
{ echo 'import Foundation'; echo 'final class MS26UnfairLock { private let l = NSLock(); func lock() { l.lock() }; func unlock() { l.unlock() }; func tryLock() -> Bool { l.try() } }'; } > "$work/lock.swift"
# The host's spec and readout for each panel control (Stock/MS26Stock.swift), as the app builds them.
{ echo "import Foundation"; echo "enum MS26Stock {"
  awk '/static func parameterID\(_ index: Int\)/,/^    }$/' "$app/Stock/MS26Stock.swift" | head -1
  awk '/static func parameterSpec\(_ k: PanelKnobSpec\)/,/^    }$/' "$app/Stock/MS26Stock.swift"
  awk '/static func text\(_ spec: PanelKnobSpec/,/^    }$/' "$app/Stock/MS26Stock.swift"
  echo "}"; } > "$work/ms26stock.swift"
cp "$app/Resources/MS26/MS26Layout.json" "$work/"
cp "${KT_MAIN:-$here/ms26_main.swift}" "$work/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name KnobTaperMS26 -o "$work/ms26" "$work/stubs.swift" "$work/main.swift" "$here/taper.swift" "$here/../knobdepth/measure.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app/Engine/VectorOps.swift" "$app"/Engine/Kit/*.swift \
    "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift" \
    "$work/panel.swift" "$work/presets.swift" "$work/lock.swift" "$work/ms26stock.swift" "$work/MSMS26VoiceBank.swift" "$M/MSMS26DSP.swift" "$M/MSMS26VoiceLanes.swift" \
    "$M"/MSFactoryPresets*.swift "$M/MSRouterSetupsMultiCord.swift" "$M/MSPointerRule.swift" 2>&1 | grep -v warning || true
