#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 "$here/fixtures.py" "$work"
if [ "$(uname)" = Linux ]; then
    mkdir "$work/CZlib"
    cat > "$work/CZlib/module.modulemap" <<'MODULE'
module CZlib [system] {
  header "/usr/include/zlib.h"
  link "z"
  export *
}
MODULE
    set -- -I "$work/CZlib"
else
    set --
fi
"$swiftc" -swift-version 5 "$@" -o "$work/check" \
    "$app/Model/InputPath.swift" "$app/Model/InterchangeArchive.swift" "$app/Model/InterchangeProject.swift" \
    "$app/Model/AbletonInterchange.swift" "$app/Model/FLStudioInterchange.swift" \
    "$app/Model/LogicInterchange.swift" "$app/Model/ProToolsInterchange.swift" "$app/Model/AAFInterchange.swift" "$here/main.swift"
"$work/check" "$work"
"$swiftc" -frontend -parse "$app/Model/ProjectInterchangeImport.swift" "$app/UI/ProjectsView.swift" \
    "$app/Tests/ProjectInterchangeSelfTest.swift" "$app/Tests/AAFImportFixture.swift"
grep -q "store.importProject(from: prepared.directory, requireAllPackageMedia: true)" "$app/UI/ProjectsView.swift"
grep -q "showImportReport = true" "$app/UI/ProjectsView.swift"
grep -q "ProjectIntegrity.problem" "$app/Model/ProjectInterchangeImport.swift"
grep -q "AAFInterchange.parse(InterchangeArchive.read" "$app/Model/ProjectInterchangeImport.swift"
grep -q "AAFInterchange.parse(source.bytes" "$app/Model/ProjectInterchangeImport.swift"
grep -q "embedded.write(to: target" "$app/Model/ProjectInterchangeImport.swift"
echo "project interchange entry wiring: ok"
