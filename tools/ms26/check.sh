#!/bin/sh
# MS26 built in, on Linux (no Xcode): the Library's MS26 preset banks (Plug-in Presets › MS26) (banks, categories,
# Library / Favorites ids) built from the real factory banks, and the reading of an old MS26
# AUv3 fullState (MS26Stock.stateFromAUFullState). Usage: tools/ms26/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
M="$APP/Stock/MS26"
SWIFTC=${1:-swiftc}
OUT=$(mktemp -d)
# Presets, banks, factory recipes and the panel layout they read (DSP-side migration stubbed).
{ echo "import Foundation"; awk '/^struct MS26SequencerSnapshot/{p=1} /^final class PresetStore/{exit} p{print}' "$M/MSPresetSystem.swift" | grep -v "UTType"; } > "$OUT/presets.swift"
{ echo "import Foundation"; awk '/^enum MS26Resources/{p=1} /^enum PanelPresetMigration/{exit} p{print}' "$M/MSPanelModel.swift" \
  | sed 's/guard let url = MS26Resources.layoutURL,/guard let url = Optional(URL(fileURLWithPath: "MS26Layout.json")),/'; } > "$OUT/panel.swift"
{ echo "import Foundation"; awk '/^enum MS26ParamID/,/^}/' "$M/MSMS26DSP.swift"; awk '/^enum MS26ParamDefaults/,/^}/' "$M/MSMS26DSP.swift"; } > "$OUT/params.swift"
{ echo "import Foundation"; awk '/^enum MS26PatchList/,/^}/' "$APP/Model/MS26PatchList.swift"; } > "$OUT/list.swift"
cp "$M"/MSFactoryPresets*.swift "$M/MSRouterSetupsMultiCord.swift" "$M/MSPointerRule.swift" "$APP/Resources/MS26/MS26Layout.json" "$OUT/"
cp "$here/stubs.swift" "$OUT/stubs.swift"; cp "$here/patches_main.swift" "$OUT/main.swift"
(cd "$OUT" && "$SWIFTC" -swift-version 5 -O presets.swift panel.swift params.swift list.swift stubs.swift MSFactoryPresets*.swift MSRouterSetupsMultiCord.swift MSPointerRule.swift main.swift -o patches && ./patches)
# AUv3 fullState reading, with a stand-in state of the same JSON shape.
mkdir -p "$OUT/au"
{ echo "import Foundation"; echo "struct PluginState: Codable { var values: [Float]; var presetName: String }"; echo "let accepted: Set<Int> = [75]"; echo "enum MS26Stock {"
  awk '/static func stateFromAUFullState/,/^}$/' "$APP/Stock/MS26Stock.swift" | sed '$d' | sed 's/AudioEngineHost.PluginState/PluginState/; s/PresetStore.acceptedValueCounts/accepted/'; echo "}"; } > "$OUT/au/s.swift"
cp "$here/austate_main.swift" "$OUT/au/main.swift"
(cd "$OUT/au" && "$SWIFTC" -swift-version 5 s.swift main.swift -o au && ./au)
