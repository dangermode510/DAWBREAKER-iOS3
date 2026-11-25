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
check 'has UI/StockFaceHybrid.swift "struct StockHybridDialCap"' "tactile metal caps missing"
check 'has UI/StockFaceHybrid.swift "struct StockHybridScreenSurface"' "glass telemetry material missing"
check 'has UI/StockFaceHybrid.swift "struct StockHybridBackdrop"' "hybrid stock root missing"

check 'has UI/InstrumentFaceKit.swift ".stockHybridPlate(palette.panel"' "stock plates must be glass"
check 'has UI/InstrumentFaceKit.swift "StockHybridDialCap(active:"' "stock dials must be metallic"
check 'has UI/InstrumentFaceKit.swift "StockHybridSurface(fill:"' "stock buttons must be hybrid"
check 'has UI/InstrumentFaceScreens.swift "StockHybridScreenSurface(accent:"' "real waveform screens must keep a dark glass surface"
check 'has UI/MidiStockFaces.swift "StockHybridBackdrop(accent:"' "stock MIDI FX must use hybrid face root"
check 'has UI/KitFace.swift "StockHybridBackdrop(accent:"' "generic stock effects must be hybrid"
check 'has UI/KitFace.swift "FaceDial(normalized:"' "generic stock knob must use the same metal dial"
check 'has UI/StudioFXFaces.swift "InstrumentFaceRoot(instance:"' "new 31 stock FX inherit the hybrid surface"
check 'has UI/EffectFacesEveryday.swift "InstrumentFaceRoot(instance:"' "Level Meter, Exciter and Chorus inherit hybrid UI"

check 'has UI/ChopFace.swift ".stockHybridPlate("' "sampler custom controls must use hybrid"
check 'has UI/InstrumentFacesSamplers.swift ".stockHybridWell("' "granular sampler must use glass telemetry well"
check 'has UI/EffectFacesPitch.swift "StockHybridSurface(fill:"' "pitch keyboard must use glass keys"
check 'has UI/InstrumentFacesSynths.swift ".stockHybridWell("' "synth custom wells must be glass"
check 'has UI/EffectFacesTimebomb.swift ".stockHybridPlate("' "pattern controls must be hybrid"
check 'has UI/EffectFacesMore.swift ".stockHybridWell("' "effect custom wells must be glass"

check 'has UI/PrismEQFace.swift "StockHybridBackdrop(accent:"' "PRISM EQ must use the hybrid stock shell"
check 'has UI/DownshiftFace.swift "StockHybridBackdrop(accent:"' "DOWNSHIFT must use the hybrid stock shell"
check 'has Stock/RedClipStock.swift "RedClipStockHybridFace(face:"' "stock Red Clip window must use hybrid face"
check 'has UI/RedClipStockHybridFace.swift "PlateWaveScreen(shared:"' "Red Clip must retain real waveform"
check 'has UI/RedClipStockHybridFace.swift "parameter: .alchemy"' "Red Clip color engine remains editable"
check 'has UI/RedClipStockHybridFace.swift "segments(.goldMode"' "Red Clip Modern/Classic gold modes remain editable"
check 'has UI/RedClipStockHybridFace.swift "segments(.boxTone"' "Red Clip box-tone modes remain editable"
check 'has UI/RedClipStockHybridFace.swift "toggle(\"UNITY\", .unity)"' "Red Clip Unity option remains editable"
check 'has UI/RedClipStockHybridFace.swift "if params.mixUnlinked {"' "Red Clip independent mixer respects link mode"
check 'has UI/RedClipStockHybridFace.swift "parameter: .dry"' "Red Clip independent dry level remains editable"
check 'has UI/RedClipStockHybridFace.swift "parameter: .wet"' "Red Clip independent wet level remains editable"
check 'has UI/RackDrawerView.swift "RedClipPanelFace("' "500-series Red Clip art must be preserved"
check 'has Stock/RedClipPanelFace.swift "ApprovedFaces.image("' "the printed Red Clip rack face must be unchanged"

check '! grep -rEq "StockHybrid|stockHybrid" "$app/Stock/MS26" "$app/Stock/BreakBoss"' "MS26 and BreaKing must not be restyled"
check '! grep -rEq "StockHybrid|stockHybrid" "$app/UI/ModuleFace500.swift" "$app/UI/ApprovedFacesPack.swift"' "approved 500-series faces must not be restyled"
check 'absent UI/InstrumentFaceKit.swift "\\.neuRaised\\(|\\.neuInset\\(|NeuCircle\\(|NeuSurface\\("' "shared stock components must not fall back to neoprene soft shells"
check 'absent UI/KitFace.swift "\\.neuRaised\\(|\\.neuInset\\(|\\.neuKey\\("' "generic stock effects must not use neumorphic controls"
check 'absent UI/ChopFace.swift "\\.neuRaised\\(|\\.neuInset\\(|NeuSurface\\("' "sampler must not use neumorphic controls"
check 'absent UI/InstrumentFacesSamplers.swift "\\.neuInset\\("' "granular sampler must not use soft inset wells"
check 'absent UI/InstrumentFacesSynths.swift "\\.neuRaised\\(|\\.neuInset\\("' "synth must not use neumorphic plates"
check '! grep -Eq "CADisplayLink|Timer\\.publish|TimelineView|UIVisualEffectView|\\.ultraThinMaterial|\\.blur\\(" "$app/UI/StockFaceHybrid.swift"' "new materials must not add update loops or live backdrop blur"

# Parsing does not require a device SDK: Linux swiftc -frontend -parse
# verifies Swift syntax, but does not typecheck SwiftUI or build the iPad target.
if command -v swiftc >/dev/null 2>&1; then
  for f in \
    UI/StockFaceHybrid.swift UI/InstrumentFaceKit.swift UI/InstrumentFaceScreens.swift \
    UI/MidiStockFaces.swift UI/KitFace.swift UI/EffectFaces.swift UI/EffectFacesVoice.swift \
    UI/EffectFacesTimebomb.swift UI/InstrumentFacesSynths.swift UI/InstrumentFacesSamplers.swift UI/ChopFace.swift \
    UI/EffectFacesPitch.swift UI/EffectFacesMore.swift UI/RedClipStockHybridFace.swift \
    UI/PrismEQFace.swift UI/DownshiftFace.swift Stock/RedClipStock.swift; do
    swiftc -frontend -parse "$app/$f" >/dev/null
    count=$((count + 1))
  done
fi
echo "stock hybrid: $count source/parse checks passed; iPad visual + performance test pending"
