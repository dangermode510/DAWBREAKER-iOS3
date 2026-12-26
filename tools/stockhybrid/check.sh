#!/bin/sh
# Verify that the approved hybrid Spatial materials cover DAWBREAKER's STOCK
# plug-in faces, without touching the analog/500-series faces or audio engines.
# iPadOS visual + performance validation still requires a device build.
set -eu
app="$(cd "$(dirname "$0")/../../DAWBREAKER.swiftpm" && pwd)"
count=0
check() {
  if eval "$1"; then count=$((count + 1)); else echo "FAIL: $2"; exit 1; fi
}
has() { grep -Fq "$2" "$app/$1"; }
absent() { ! grep -Eq "$2" "$app/$1"; }

check 'has UI/StockFaceHybrid.swift "struct StockHybridSurface"' "hybrid stock surface missing"
check 'has UI/StockFaceHybrid.swift "struct StockHybridDialCap"' "flat stock caps missing"
check 'has UI/StockFaceHybrid.swift "struct StockHybridScreenSurface"' "glass telemetry material missing"
check 'has UI/StockFaceHybrid.swift "struct StockHybridBackdrop"' "hybrid stock root missing"

check 'has UI/InstrumentFaceKit.swift ".stockHybridPlate(palette.panel"' "stock plates must be glass"
check 'has UI/InstrumentFaceKit.swift "StockHybridDialCap(active:"' "stock dials must use the shared flat cap"
check 'has UI/InstrumentFaceScreens.swift "StockHybridScreenSurface(accent:"' "real waveform screens must keep a dark glass surface"
check 'has UI/KitFace.swift "StockHybridBackdrop(accent:"' "generic stock effects must be hybrid"
check 'has UI/KitFace.swift "FaceDial(normalized:"' "generic stock knob must use the shared dial"

check 'has UI/PlatinumFace.swift ".stockHybridWell("' "PLATINUM SYNTH screens must use glass telemetry wells"
check 'has UI/PlatinumFace.swift ".stockHybridPlate(palette.panel"' "PLATINUM SYNTH sections must be glass plates"

# The stock Audio FX and MIDI FX are drawn by their approved faces (tools/pluginfaces); these
# rules cover the instruments and the shared parts they still use.
check 'has Stock/RedClipStock.swift "NativeRedClipFace(instance: self)" && has UI/NativeFaceView.swift "RedClipFaceSource(instance)"' "the stock Red Clip window must open on its native graph with its own parameters"
check 'has UI/RackDrawerView.swift "RedClipPanelFace("' "500-series Red Clip art must be preserved"
check 'has Stock/RedClipPanelFace.swift "ApprovedFaces.image("' "the printed Red Clip rack face must be unchanged"

check '! grep -rEq "StockHybrid|stockHybrid" "$app/Stock/MS26" "$app/Stock/BreakBoss"' "MS26 and BreaKing must not be restyled"
check '! grep -rEq "StockHybrid|stockHybrid" "$app/UI/ModuleFace500.swift" "$app/UI/ApprovedFacesPack.swift"' "approved 500-series faces must not be restyled"
check 'absent UI/InstrumentFaceKit.swift "\\.neuRaised\\(|\\.neuInset\\(|NeuCircle\\(|NeuSurface\\("' "shared stock components must not fall back to neoprene soft shells"
check 'absent UI/KitFace.swift "\\.neuRaised\\(|\\.neuInset\\(|\\.neuKey\\("' "generic stock effects must not use neumorphic controls"
check 'absent UI/PlatinumFace.swift "\\.neuRaised\\(|\\.neuInset\\("' "PLATINUM SYNTH must not use neumorphic plates"
check '! grep -Eq "CADisplayLink|Timer\\.publish|TimelineView|UIVisualEffectView|\\.ultraThinMaterial|\\.blur\\(" "$app/UI/StockFaceHybrid.swift"' "new materials must not add update loops or live backdrop blur"

# Modern fallback faces remain flat; equal-color LinearGradients are uniform rims only.
check 'absent UI/StockFaceHybrid.swift "AngularGradient|RadialGradient|\\.shadow\\("' "stock face surfaces must not regain directional light or shadows"
check 'absent UI/SpatialFX.swift "AngularGradient|RadialGradient|\\.shadow\\("' "Spatial FX caps and wells must stay flat"

# Parsing does not require a device SDK: Linux swiftc -frontend -parse
# verifies Swift syntax, but does not typecheck SwiftUI or build the iPad target.
if command -v swiftc >/dev/null 2>&1; then
  for f in \
    UI/StockFaceHybrid.swift UI/InstrumentFaceKit.swift UI/InstrumentFaceScreens.swift \
    UI/KitFace.swift UI/PlatinumFace.swift UI/PlatinumFacePages.swift UI/SampleImport.swift \
    UI/InstrumentFacesModelled.swift UI/InstrumentHUD.swift \
    UI/StockFXAccents.swift Stock/RedClipStock.swift; do
    swiftc -frontend -parse "$app/$f" >/dev/null
    count=$((count + 1))
  done
fi
echo "stock hybrid: $count source/parse checks passed; iPad visual + performance test pending"
