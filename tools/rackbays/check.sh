#!/bin/sh
# 500 RACK bays on Linux (no Xcode):
#  1. compiles the real Rack.add (cut from Model/Project.swift), Model/PluginReplace.swift and
#     Model/PluginFolders.swift against small stand-ins and checks adding never moves a unit,
#     the header menu's swap keeps the bay, IN and Dry / Wet, and the menu's folder order;
#  2. checks the sources: the unit header's module menu (tap, never a hold), Search All
#     Modules…, the swap through the Session in one undo step, and no scroll that slides the rack.
# The Session, undo and the real modules are R RACK BAYS (Tests/RackBaySelfTest.swift) on the iPad.
# Usage: tools/rackbays/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
# Rack.add as it is in the app, from its doc comment's @discardableResult to its closing brace.
awk '/^    mutating func add\(_ source: PluginSource\) throws -> RackSlot \{/{on=1} on{print} on&&/^    \}$/{exit}' "$app/Model/Project.swift" > "$work/add.swift"
grep -q 'func add' "$work/add.swift" || { echo "  FAIL Model/Project.swift: Rack.add not found"; exit 1; }
{ echo "import Foundation"; cat "$here/standins.swift" | grep -v '^import Foundation'
  echo "extension Rack {"; echo "    @discardableResult"; cat "$work/add.swift"; echo "}"
  cat "$app/Model/PluginReplace.swift" "$app/Model/PluginFolders.swift" "$here/main.swift" | grep -v '^import Foundation'; } > "$work/all.swift"
"$swiftc" -O -module-name RackBays "$work/all.swift" -o "$work/rackbays"
"$work/rackbays"

fail=0
rule() {   # file, fixed text, what it means
  if ! grep -qF -- "$2" "$app/$1"; then echo "  FAIL $1: $3"; fail=1; fi
}
rule UI/RackDrawerView.swift 'Label("Search All Modules…", systemImage: "magnifyingglass")' "the unit header's menu must start with Search All Modules…"
rule UI/RackDrawerView.swift 'ForEach(Series500Entry.menuFolders, id: \.key)' "the header menu must list the module folders"
rule UI/RackDrawerView.swift 'onPickModule: { session.replaceModule(channelID: channelID, at: slotIndex, with: $0) }' "a header-menu pick must swap the unit in place"
rule UI/RackDrawerView.swift 'session.replaceModule(channelID: channelID, at: i, with: source)' "a Search All Modules… pick must swap the unit in place"
rule UI/RackDrawerView.swift 'if let s { withAnimation { proxy.scrollTo(s) } }' "the rack only scrolls a unit that is off screen into view"
rule Model/Session+Rack.swift 'guard let slot = try? t.rack.swapModule(at: index, with: source) else { return }' "the swap must keep the bay, IN and Dry / Wet"
rule Model/Session+Rack.swift 'if let old, t.freezeThrough == old { t.freezeThrough = slot.instanceID }' "Commit Through must follow the swap"
rule Stock/StockPlugins.swift 'static let menuFolders: [PluginFolder<Series500Entry>]' "the header menu's folders are built once"
# Anchoring the scroll at the leading edge slid every unit over when one was added or tapped.
if grep -n 'scrollTo(s, anchor: .leading)' "$app/UI/RackDrawerView.swift"; then echo "  FAIL UI/RackDrawerView.swift: never scroll the tapped unit to the leading edge"; fail=1; fi
# Menus open on a tap (Menu) or a two-finger tap / right-click (.dawContextMenu), never a one-finger hold.
if grep -n '\.contextMenu' "$app/UI/RackDrawerView.swift"; then echo "  FAIL UI/RackDrawerView.swift: use Menu or .dawContextMenu, never .contextMenu"; fail=1; fi
[ "$fail" = 0 ] && echo "rack bays sources: ok"
exit $fail
