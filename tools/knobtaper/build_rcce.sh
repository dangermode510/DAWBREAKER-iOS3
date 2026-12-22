#!/bin/sh
# Builds the RED CLIP and CONSOLE E audit (rcce_main.swift) into $1: their DSP files as
# tools/cpu/check.sh builds them (their types clash with the modules', so a program of their own),
# with the parameter map and the host's specs and readouts lifted from Stock/*Stock.swift.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
rc="$app/Stock/RedClip"
swiftc=${SWIFTC:-swiftc}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$1
sh "$here/../paramdisplay/lift.sh" "$app" clock > "$work/paramdisplay.swift"
awk '/^enum PanReadout/,/^}/' "$app/UI/AnalogKit.swift" > "$work/pan.swift"
for f in RCSharedMemory RCClipDSP RCSongOverview; do sed 's/^import Atomics$/import Foundation/' "$rc/$f.swift" > "$work/$f.swift"; done
{ echo "import Foundation"; awk '/^enum MixLaw/,/^}/' "$app/Engine/AudioProcessor.swift"; } > "$work/mixlaw.swift"
{ echo "import Foundation"; awk '/^final class ClipClockState/,/^}/' "$rc/RCClipClock.swift"
  awk '/^final class WaveFeed/,/^}/' "$rc/RCWaveScreen.swift"; awk '/^struct WaveTicks/,/^}/' "$rc/RCWaveScreen.swift"; } > "$work/rcextra.swift"
# The host's specs and readouts (Stock/RedClipStock.swift, Stock/ConsoleEStock.swift), as the app has them.
{ echo "import Foundation"; echo "enum RedClipStock {"
  awk '/static func name\(_ p: Param\)/,/^    }$/' "$app/Stock/RedClipStock.swift"
  awk '/static func text\(_ p: Param/,/^    }$/' "$app/Stock/RedClipStock.swift"
  awk '/static let parameters: \[ParameterSpec\]/,/^    }$/' "$app/Stock/RedClipStock.swift"
  echo "}"; echo "enum ConsoleEStock {"
  awk '/static func text\(_ p: StripParameter/,/^    }$/' "$app/Stock/ConsoleEStock.swift"
  awk '/static let parameters: \[ParameterSpec\]/,/^    }$/' "$app/Stock/ConsoleEStock.swift"
  echo "}"; } > "$work/hostspecs.swift"
cp "${KT_MAIN:-$here/rcce_main.swift}" "$work/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name KnobTaperRCCE -o "$work/rcce" "$work/main.swift" "$here/taper.swift" "$here/../knobdepth/measure.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$work/pan.swift" "$work/hostspecs.swift" \
    "$here/../cpu/atomics_shim.swift" "$work/RCSharedMemory.swift" "$work/RCClipDSP.swift" "$work/RCSongOverview.swift" "$work/rcextra.swift" "$work/mixlaw.swift" \
    "$app/Stock/ConsoleE/CEChannelStripDSP.swift" "$app/Stock/ConsoleE/CEConsoleParameters.swift" 2>&1 | grep -v warning || true
