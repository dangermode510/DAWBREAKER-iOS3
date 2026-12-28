#!/bin/sh
# The seven actual click regressions: same real host, signal and unrelaxed Taper.response
# thresholds as the full kit audit. The larger audit remains a separate strict diagnostic.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
awk '/^var failed:/{exit}{print}' "$here/kits_main.swift" > "$work/automation.swift"
cat "$here/automation_cases.swift" >> "$work/automation.swift"
KT_MAIN="$work/automation.swift" sh "$here/build_kits.sh" "$work"
test -x "$work/kits"
"$work/kits" > "$work/results.txt"
cat "$work/results.txt"
python3 - "$work/results.txt" <<'PY'
import pathlib,sys
expected={'shape.leadpan','shape.h1.pan','shape.dbl.delay','mem.wow','mem.drift','mem.mix','mem.output'}
rows={}
for line in pathlib.Path(sys.argv[1]).read_text().splitlines():
    if line.startswith('AUTOMATION\t'):
        p=line.split('\t'); assert len(p)==7 and p[1] not in rows,line; rows[p[1]]=p[2:]
assert rows.keys()==expected,rows.keys()
assert all(v[0]=='0' for v in rows.values()),rows
print('Stock automation: seven strict click regressions passed')
PY
