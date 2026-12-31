#!/bin/sh
# R SOUND LOCK on Linux (no Xcode): every stock effect's and instrument's output on fixed signals
# and settings must stay bit for bit what tools/soundlock/reference/ holds. Each plug-in is built
# from the app's sources the way its other checks build it, rendered at its defaults and every
# control at 27 % and 73 % of its travel (lock.swift), and its output hashed:
#   effects       impulse, sine, sweep, white noise, silence, stereo pair, transients;
#   instruments   a phrase (legato, mod wheel, bend), a range (velocities, low and high notes,
#                 fast repeats on uneven offsets, a chord, all notes off), drum kits every piece;
#   all of it     in uneven blocks (256, 31, 256, 128, 1, 200, 64, 256, 97 …), every noise source
#                 from AudioRandom.fixedSeed.
# Parts: modules (101 500-series modules, listed and retired), stock (kit effects and instruments,
# PRISM EQ, DOWNSHIFT, Q-Sampler, the plug-in DSP self-test's rigs), ms26 (INIT and all factory
# patches), rcce (RED CLIP at 1x/2x/4x, CONSOLE E), breaking (BreaKing's three sound modes), mixer
# (the channel strip and summing in the real mixer graph: trim, fader, pan laws, mute, solo, VCA,
# sends in every mode, aux returns, master; the strip's controls moving on a fixed schedule).
# A port of a kernel to the native core (or any change meant to keep the sound) must pass this
# unchanged. A change meant to change a sound updates the reference in the same push and says so.
# The hashes are of this Linux build (glibc maths, x86-64); the iPad's libm differs, so they are a
# Linux reference, not device output.
# Usage: SWIFTC=path/to/swiftc tools/soundlock/check.sh
#        SL_PART="modules stock …" for some parts, SL_ONLY=NAME for one plug-in (no reference
#        comparison then, the lines are printed), UPDATE=1 to rewrite the reference of the parts run
#        (each part rendered twice and refused unless both runs are identical).
set -e
here=$(cd "$(dirname "$0")" && pwd)
tools="$here/.."
export SWIFTC=${SWIFTC:-swiftc}
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
parts=${SL_PART:-modules stock ms26 rcce breaking mixer}
status=0

# The program's main: the shared harness, then the part's own main (one file, so the builders
# that take a main take it as is).
main() { cat "$here/lock.swift" "$@" > "$W/$part.swift"; }

build() {
  mkdir -p "$W/$part"
  case $part in
    modules) main "$here/lock_params.swift" "$here/modules_main.swift"
             KT_MAIN="$W/$part.swift" sh "$tools/knobtaper/build_modules.sh" "$W/$part"; prog="$W/$part/modules" ;;
    stock)   main "$here/lock_params.swift" "$here/lock_midi.swift" "$here/stock_main.swift"
             MAIN="$W/$part.swift" OUT="$W/$part" sh "$tools/plugindsp/check.sh" "$SWIFTC" 2>&1 | grep -v warning || true; prog="$W/$part/check" ;;
    ms26)    main "$here/ms26_main.swift"
             KT_MAIN="$W/$part.swift" sh "$tools/knobtaper/build_ms26.sh" "$W/$part"; prog="$W/$part/ms26" ;;
    rcce)    main "$here/lock_params.swift" "$here/rcce_main.swift"
             KT_MAIN="$W/$part.swift" sh "$tools/knobtaper/build_rcce.sh" "$W/$part"; prog="$W/$part/rcce" ;;
    mixer)   main "$here/mixer_main.swift"
             cp "$W/$part.swift" "$W/$part/main.swift"   # top-level code: the file must be main.swift
             MAIN="$W/$part/main.swift" DSP_OUT="$W/$part/mixer" sh "$tools/dspsession/check.sh" 2>&1 | grep -v warning || true; prog="$W/$part/mixer" ;;
    breaking) main "$here/breaking_main.swift"
             MAIN="$W/$part.swift" OUT_DIR="$W/$part" sh "$tools/breaking/check.sh" "$SWIFTC"; prog="$W/$part/breaking" ;;
    *) echo "FAIL R SOUND LOCK: no part named $part"; exit 1 ;;
  esac
  [ -x "$prog" ] || { echo "FAIL R SOUND LOCK $part: the program did not build"; exit 1; }
}

# Runs in the part's folder (MS26 reads its panel layout from there).
run() { (cd "$W/$part" && "$prog") > "$W/$part.out"; grep -v '^LOCK' "$W/$part.out" || true; grep '^LOCK' "$W/$part.out" > "$1"; }

for part in $parts; do
  build
  if [ -n "$SL_ONLY" ]; then (cd "$W/$part" && "$prog"); continue; fi
  ref="$here/reference/$part.txt"
  run "$W/$part.now"
  if [ -n "$UPDATE" ]; then
    run "$W/$part.again"
    if ! cmp -s "$W/$part.now" "$W/$part.again"; then
      echo "FAIL R SOUND LOCK $part: two renders differ, so there is nothing to lock (a source of chance outside AudioRandom.fixedSeed?):"
      diff "$W/$part.now" "$W/$part.again" | cut -c1-160 | head -10
      status=1; continue
    fi
    mkdir -p "$here/reference"; cp "$W/$part.now" "$ref"
    echo "R SOUND LOCK $part: reference written ($(wc -l < "$ref") settings, two identical renders)"
    continue
  fi
  [ -f "$ref" ] || { echo "FAIL R SOUND LOCK $part: no reference (run with UPDATE=1 to lock it)"; status=1; continue; }
  # Line by line: a changed sound names the signals that moved; a plug-in or setting added or
  # gone fails too (a new plug-in is locked with UPDATE=1 in the push that adds it).
  if awk -F'\t' -v part="$part" '
    BEGIN { split("impulse sine sweep noise silence stereo transient", fx, " ") }
    NR == FNR { ref[$2 "\t" $3] = $4; order[++n] = $2 "\t" $3; next }
    { key = $2 "\t" $3; seen[key] = 1
      if (!(key in ref)) { printf "FAIL R SOUND LOCK %s: %s (%s) is not locked yet\n", part, $2, $3; bad++; next }
      if (ref[key] == $4) { same++; next }
      split(ref[key], a, " "); m = split($4, b, " "); what = ""
      for (i = 1; i <= m; i++) if (a[i] != b[i]) {
        name = part == "mixer" ? (i == 1 ? "master output" : "meters") : (part == "ms26" || part == "breaking" || $2 ~ /^rig\//) ? "#" i : ($2 ~ /^kit\/|^stock\/Q-SAMPLER/ && m < 7 ? "script " i : fx[i])
        split(a[i], x, "@"); split(b[i], y, "@")
        what = what sprintf(" %s (peak %s -> %s dBFS)", name, x[2], y[2])
      }
      printf "FAIL R SOUND LOCK %s: %s (%s) sounds different:%s\n", part, $2, $3, what; print "CANDIDATE " $0; bad++ }
    END { for (i = 1; i <= n; i++) if (!(order[i] in seen)) { split(order[i], k, "\t"); printf "FAIL R SOUND LOCK %s: %s (%s) is locked but no longer rendered\n", part, k[1], k[2]; bad++ }
          printf "R SOUND LOCK %s: %d of %d settings bit-identical to the reference%s\n", part, same, n, bad ? "" : ": pass"
          exit bad ? 1 : 0 }' "$ref" "$W/$part.now"; then :; else status=1; fi
done
exit $status
