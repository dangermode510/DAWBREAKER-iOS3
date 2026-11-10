#!/bin/sh
# What Catalog/Modules/ParameterDisplay.swift reads from the 500-series modules, lifted for checks
# that compile Catalog/ParameterMap.swift without the modules: the SYNC note tables (ModuleClock,
# FXSync, NoteValues) and the reverbs' voice tables. Keeps the app's files as they are.
# Usage: tools/paramdisplay/lift.sh <app dir> [clock] > lifted.swift   (compile it with ParameterDisplay.swift;
# "clock" adds a 120 BPM ModuleClock for checks that do not stub one)
app=$1
echo "import Foundation"
[ "$2" = clock ] && echo "enum ModuleClock { static var tempo: Double { 120 } }"
grep -E '^let sync(Divisions|Names)' -A1 "$app/Catalog/Modules/ModuleClock.swift" | grep -v '^--$'
awk '/^enum FXSync/,/^}/' "$app/Catalog/Modules/FXModulation.swift"
awk '/^enum NoteValues/,/^}/' "$app/Catalog/Modules/FXKit2.swift"
for m in ConveroomModule RoomReverbModule StudioReverbModule; do
    echo "enum $m {"
    awk -v cls="class $m" 'index($0, cls) {p=1} p && /static let voice/ {v=1} v {print} v && /\][ \t]*(\/\/.*)?$/ {exit}' "$app/Catalog/Modules/FXReverb.swift"
    echo "}"
done
