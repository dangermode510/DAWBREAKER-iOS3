#!/bin/sh
# Aurora is no longer part of clip rendering; protect the normal MIDI note view.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
region="$app/UI/TracksRegionView.swift"
settings="$app/UI/SettingsAppPanes.swift"
grep -Fq 'else if region.kind == .midi {' "$region"
if grep -Eq 'ClipAuroraView\(|ClipAuroraRevealMask\(|auroraHidesMidiNotes|updateAuroraSweep\(' "$region"; then
    echo 'FAIL: retired Aurora still covers MIDI notes'; exit 1
fi
if grep -Fq 'SettingsRow(title: "Clip Aurora"' "$settings"; then
    echo 'FAIL: Aurora setting should be hidden'; exit 1
fi
echo 'Aurora retired; original MIDI clips and audio waveforms shown'
