#!/bin/sh
# R NATIVE on Linux (no Xcode): every kernel in DAWBREAKER.swiftpm/Native against the Swift code
# that defines it, sample for sample (impulse, silence, sine, sweep, noise, transients at uneven
# block sizes), with timings, plus the build and real-time source rules. The app sources are
# compiled through tools/native/swiftc, which links the C++ core as the Xcode build does.
# Usage: SWIFTC=path/to/swiftc tools/native/check.sh   (CXX=clang++ by default)
set -e
here=$(cd "$(dirname "$0")" && pwd)
A="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${SWIFTC:-swiftc}
case "$SWIFTC" in */native/swiftc) ;; *) export DAW_SWIFTC="$SWIFTC"; SWIFTC="$here/swiftc" ;; esac
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
fail=0
# PrismSection (the PRISM EQ / Vintage EQ filter section) is lifted out of Engine/PrismEQDSP.swift
# as it stands, so the check runs the app's own code without the rest of PRISM EQ.
{ echo 'import Foundation'; awk '/^\/\/ MARK: - One filter section/{on=1} /^struct PrismDesignOptions/{on=0} on' "$A/Engine/PrismEQDSP.swift"; } > "$W/section.swift"
grep -q 'struct PrismSection' "$W/section.swift" || { echo "FAIL R NATIVE: PrismSection not found in Engine/PrismEQDSP.swift (update this check)"; exit 1; }
"$SWIFTC" -O -wmo -swift-version 5 -module-name NativeCheck -o "$W/check" "$here/main.swift" "$here/common.swift" "$here/filters.swift" "$W/section.swift" "$here/mixer.swift" "$here/kittime.swift" "$A/Engine/DSPKit.swift" \
  "$A/Engine/AudioProcessor.swift" "$A/Engine/Telemetry.swift" "$A/Engine/NativeMixer.swift"
"$W/check" || fail=1
# The amps, the amp room, the reverb rooms and the delays (Native/Amps.cpp, AmpRoom.cpp, Reverb.cpp,
# Delays.cpp) need the module sources:
# built the way the 500-series audit builds them, with this check's shared lines and their checks
# as its main.
mkdir -p "$W/modules"
{ cat "$here/common.swift" "$here/amps.swift" "$here/amproom.swift" "$here/reverb.swift" "$here/delays.swift"; printf '\nampChecks()\nampRoomChecks()\nreverbChecks()\ndelayChecks()\nexit(failures == 0 ? 0 : 1)\n'; } > "$W/modules_main.swift"
SWIFTC="$SWIFTC" KT_MAIN="$W/modules_main.swift" sh "$here/../knobtaper/build_modules.sh" "$W/modules"
"$W/modules/modules" || fail=1
# SUPER SAMPLER (Native/SuperSampler.cpp) needs the kit sources: built as tools/supersampler builds
# them, with the frozen Swift engine (supersampler.swift) beside the app's.
mkdir -p "$W/ss"
sh "$here/../paramdisplay/lift.sh" "$A" > "$W/ss/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' > "$W/ss/stubs.swift"
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$A/Model/Scales.swift" > "$W/ss/Scales.swift"
printf 'import Foundation\nsuperSamplerChecks()\nexit(failures == 0 ? 0 : 1)\n' > "$W/ss/main.swift"
"$SWIFTC" -O -wmo -swift-version 5 -module-name NativeSSCheck -o "$W/ss/check" "$W/ss/stubs.swift" "$W/ss/main.swift" "$here/common.swift" "$here/supersampler.swift" \
  "$A/Catalog/ParameterMap.swift" "$A/Model/MIDI2Voice.swift" "$A/Engine/MIDI2Event.swift" "$A/Catalog/Modules/ParameterDisplay.swift" "$W/ss/paramdisplay.swift" "$A/Engine/AudioProcessor.swift" "$A/Engine/DSPKit.swift" \
  "$A/Engine/KitCore.swift" "$A/Engine/KitDSP.swift" "$A/Engine/PitchCorrection.swift" "$W/ss/Scales.swift" "$A/Engine/VectorOps.swift" "$A"/Engine/Kit/*.swift "$A/Engine/NoteName.swift" "$A/Engine/ImmersiveLoudnessMeter.swift"
"$W/ss/check" || fail=1
# Build rules: SwiftPM has the C++ target, the Xcode build copies and bridges it.
grep -q 'name: "DAWNative"' "$A/Package.swift" || { echo "FAIL R NATIVE: Package.swift needs the DAWNative C++ target"; fail=1; }
grep -q 'SWIFT_OBJC_BRIDGING_HEADER: build/app/Sources/Native/DAWNative.h' "$here/../../xcode/project.yml" || { echo "FAIL R NATIVE: xcode/project.yml must bridge Native/DAWNative.h"; fail=1; }
grep -q '"Native"' "$here/../../xcode/generate.py" || { echo "FAIL R NATIVE: xcode/generate.py must copy Native"; fail=1; }
# Every check that compiles an app file calling the native core links it (tools/native/swiftc).
callers=$(cd "$A" && grep -rl --include='*.swift' 'daw_[a-z0-9_]*(' . | sed 's|^\./||')
for f in "$here"/../*/*.sh; do
  case "$f" in */native/*) continue ;; esac
  for c in $callers; do
    if grep -q "$(basename "$c")" "$f" && ! grep -q 'native/swiftc' "$f"; then echo "FAIL R NATIVE: $f compiles $c without tools/native/swiftc"; fail=1; fi
  done
done
# Real-time rules in the native core: no allocation, locks, exceptions, I/O or threads.
if grep -nE '\b(new|delete|malloc|calloc|realloc|free|throw|try|catch|printf|std::cout|fopen|mutex|lock_guard|condition_variable|std::thread|std::vector|std::string|std::function)\b' "$A"/Native/*.cpp "$A"/Native/*.h; then
  echo "FAIL R NATIVE: a native kernel uses something the audio thread must never do"; fail=1
else echo "ok   R NATIVE: no allocation, lock, exception, I/O or thread in Native/"; fi
exit $fail
