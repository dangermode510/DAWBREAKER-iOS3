#!/bin/sh
# Source-level checks for the original standalone stock Audio FX.
# STUDIOFX_FULL=1 additionally runs the actual kit DSP and tour suites.
set -eu
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP="$ROOT/DAWBREAKER.swiftpm"
SWIFTC="$(command -v swiftc)"
pass=0
fail=0
ok() { pass=$((pass+1)); }
bad() { fail=$((fail+1)); printf 'FAIL: %s\n' "$1"; }
rule() { if eval "$1"; then ok; else bad "$2"; fi; }

suite="$APP/Stock/Kit/StudioFXSuite.swift"
kit="$APP/Stock/Kit/KitEffects.swift"
faces="$APP/UI/StudioFXFaces.swift"
stock="$APP/Engine/StockStateWriter.swift"
tests="$APP/Tests/SelfTest.swift"
dsp="$APP/Engine/Kit/StudioExtrasDSP.swift"

bridges=$(grep -Ec '^[[:space:]]*\.init\(slug:' "$suite" || true)
custom=$(grep -Ec '^[[:space:]]*static let [a-zA-Z]+ = built\(' "$suite" || true)
rule '[ "$bridges" -eq 22 ]' '22 bridged stock effects'
rule '[ "$custom" -eq 6 ]' '6 custom specialty effects'
rule 'grep -qF "StudioFXSuite.all" "$kit"' 'stock catalog includes full suite'
rule 'grep -qF "KitParamCatalog.register(typeID:" "$kit"' 'register stock parameter maps'
rule 'grep -qF "KitParamCatalog.index(for:" "$stock"' 'new stock knobs save and restore'
rule 'grep -qF "StudioFXBridge: KitEffectDSP, KitSidechainDSP" "$suite"' 'standalone stock DSP preserves sidechains'
rule 'grep -qF "d.face = { StudioFXFace.present" "$suite"' 'each bridge gets a full-size stock face'
rule 'grep -qF "d.face = { InstrumentFaces.levelMeter" "$kit"' 'Level Meter has its own face'
rule 'grep -qF "d.face = { InstrumentFaces.stockExciter" "$kit"' 'Exciter has its own face'
rule 'grep -qF "d.face = { InstrumentFaces.stockChorus" "$kit"' 'Chorus has its own face'
rule 'grep -qF "params.filter { names.contains(\$0.spec.id.rawValue) }" "$faces"' 'multi-tap designer only renders active tap controls'
rule 'grep -qF "TapGrid.maxTaps" "$faces"' '26-tap selector matches the DSP'
rule 'grep -qF "VintageEQStock.all" "$kit"' 'stock catalog includes the Vintage EQ family'
rule 'grep -qF "danger.studiographiceq" "$APP/Stock/Kit/VintageEQStock.swift"' 'Vintage EQs keep the saved type IDs'
rule 'grep -qF "StudioCorrelationDSP" "$dsp"' 'correlation reads transparent audio'
rule 'grep -qF "StudioBPMDSP" "$dsp"' 'BPM counts transients'
rule 'grep -qF "VintageGraphicEQDSP" "$APP/Engine/VintageEQDSP.swift"' 'graphic EQ has actual ten-band DSP'
rule 'grep -qF "var sleepsWhenSilent: Bool" "$APP/Engine/KitCore.swift"' 'test tone / I/O are not skipped on silence'
rule 'grep -qF "R STOCK: 31 additional screenshot stock effects" "$tests"' 'self-tests verify standalone insert identities'
rule 'grep -qF "studioEffects(check)" "$APP/Tests/KitSelfTest.swift"' 'new DSP regressions included'
rule '! grep -E "CADisplayLink|Timer.scheduledTimer|TimelineView" "$faces" >/dev/null' 'no new animated polling loop'
rule '! grep -E "DispatchQueue|NSLock|malloc|\\.allocate\\(" "$dsp" >/dev/null' 'DSP analyzers add no locks or render-time allocations'

for f in \
  "$APP/Stock/Kit/StudioFXSuite.swift" \
  "$APP/Stock/Kit/KitEffects.swift" \
  "$APP/Stock/Kit/VintageEQStock.swift" \
  "$APP/UI/StudioFXFaces.swift" \
  "$APP/UI/VintageEQFaces.swift" \
  "$APP/UI/VintageEQArt.swift" \
  "$APP/UI/VintageEQControls.swift" \
  "$APP/Engine/VintageEQDSP.swift" \
  "$APP/UI/EffectFacesEveryday.swift" \
  "$APP/Engine/Kit/EverydayFXDSP.swift" \
  "$APP/Engine/Kit/StudioExtrasDSP.swift" \
  "$APP/Engine/KitCore.swift" \
  "$APP/Engine/StockStateWriter.swift" \
  "$APP/Tests/KitSelfTest.swift" \
  "$APP/Tests/SelfTest.swift"; do
  if "$SWIFTC" -parse "$f" >/dev/null 2>&1; then ok
  else bad "Swift syntax $f"; "$SWIFTC" -parse "$f" 2>&1 | head -15 || true; fi
done

if [ "$(printenv STUDIOFX_FULL || true)" = 1 ]; then
  "$ROOT/tools/kit/check.sh" "$SWIFTC" || bad 'kit DSP regression'
  "$ROOT/tools/getstarted/check.sh" "$SWIFTC" || bad 'Get Started stock browser'
fi
printf 'studiofx: %s checks passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
