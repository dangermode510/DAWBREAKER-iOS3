#!/bin/sh
# Sound tags, filters and Find Similar on Linux (no Xcode): sound types from names and folders,
# genres, tempo / key / length filters, your own tags, similarity ranking and the timbre measure
# (Model/SoundFilters.swift, with Model/SoundNameTags.swift), then the rules that wire them into
# the Library, its menus and the analysis worker.
# Usage: tools/soundfilters/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"$swiftc" -O "$app/Model/SoundFilters.swift" "$app/Model/SoundNameTags.swift" "$here/main.swift" -o "$work/soundfilters" 2>&1 | grep -v "warning:" | grep -B1 -A3 "error:" && exit 1
"$work/soundfilters"

fail=0
rule() { if grep -qF -- "$2" "$app/$1"; then echo "ok   $3"; else echo "FAIL $3 ($1)"; fail=1; fi; }
rule Model/AudioAnalysisCenter.swift 'a.timbre = SoundTimbre.features(' "analysis measures each sound's timbre"
rule Model/AudioAnalysisCenter.swift 'func analyseTimbre(' "Find Similar can ask for the timbre of sounds analysed before"
rule Model/LibrarySearch.swift 'SoundFilter' "the Library filters its sounds"
rule Model/LibrarySearch.swift 'SoundSimilarity.rank(' "Find Similar ranks every sound"
rule UI/LibrarySearchView.swift 'Find Similar Sounds' "every sound's menu has Find Similar Sounds"
rule UI/LibrarySearchView.swift 'SoundTagMenu(' "every sound's menu has its tags"
rule UI/EffectBrowserView.swift 'SoundFilterSlot(open: filtersOpen)' "the filter bar sits under the Library's search field"
rule UI/SoundFilterBar.swift 'if typed || index.showsSounds { results() }' "a filter or Find Similar shows the results with nothing typed"
[ $fail = 0 ] && echo "soundfilters: wiring passed" || exit 1
