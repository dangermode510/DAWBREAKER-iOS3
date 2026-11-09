#!/bin/sh
# Type-name clashes on Linux (no Xcode): every Swift file in the app is one module, so two
# top-level types with the same name (even when one is private) fail the iPad build with
# "invalid redeclaration". This lists any name declared at top level in more than one place
# where at least one of them is not private (two private types in different files are fine).
# Usage: tools/typenames/check.sh
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
pat='^(public |internal |private |fileprivate |final |@MainActor |indirect )*(class|struct|enum|protocol|actor|typealias) [A-Za-z_][A-Za-z0-9_]*'
dups=$(grep -rhoE "$pat" --include=*.swift "$app" | awk '{n=$NF; c[n]++; if ($1 != "private" && $1 != "fileprivate") pub[n]=1} END {for (n in c) if (c[n] > 1 && pub[n]) print n}' | sort)
if [ -n "$dups" ]; then
    for d in $dups; do
        echo "CLASH $d:"; grep -rnE "^(public |internal |private |fileprivate |final |@MainActor |indirect )*(class|struct|enum|protocol|actor|typealias) $d\b" --include=*.swift "$app" | sed "s|$app/|  |"
    done
    echo "typenames: FAILED"; exit 1
fi
n=$(grep -rhoE "$pat" --include=*.swift "$app" | wc -l | tr -d ' ')
echo "typenames: $n top-level types, no clashes"
