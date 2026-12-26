#!/bin/sh
# Flat Projects page + New Tape. Source gates run without Apple frameworks;
# the geometry test extracts the same pure layout calculation used in ProjectsView.
set -eu
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 - "$app" <<'PY'
import pathlib, sys
ui = pathlib.Path(sys.argv[1]) / "UI"
view = (ui / "ProjectsView.swift").read_text()
look = (ui / "ProjectsLook.swift").read_text()
tape = (ui / "NewTapeWindow.swift").read_text()
checks = {
    "same app backdrop": "ShellBackdrop().ignoresSafeArea()" in view,
    "same app palette": "ColorPalette.current" in look and "p.accent" in look,
    "accessible solid-glass override": "p.spatial && !p.solidGlass" in look,
    "translucent popover and scrim": "SpatialLook.contextMenuOpacity(p)" in look and "DeckLook.modalScrim" in tape,
    "no raised/shadow effect": all(x not in view + tape + look for x in ("LinearGradient(", ".shadow(", "DeckLook.controlTop", "DeckLook.openTop")),
    "measured page": "ProjectDeckLayout(width: geometry.size.width, height: geometry.size.height)" in view,
    "responsive toolbar and narrow columns": "if layout.stacked" in view and "layout.compactToolbar" in view and "layout.compactDetail" in view,
    "readable card metadata": 'Text(altDate(s.modified))' in view and 'Text(s.name)' in view and 'fixedSize(horizontal: false, vertical: true)' in view,
    "explicit list width prevents recursive shrink": "var cardWidth: CGFloat { max(0, listWidth - 2 * Self.listInset) }" in view and "@State private var cardWidth" not in view,
    "both pane arrangements use layout": "tapeList(layout).frame(height: layout.listHeight)" in view and view.count("tapeList(layout)") == 2,
    "first layout proposes every row width": "swipeRow(s, width: layout.cardWidth)" in view and ".frame(width: layout.cardWidth, alignment: .leading)" in view,
    "each swipe card receives width before clipping": "tapeCard(s).frame(width: width)" in view and ".frame(width: width, alignment: .leading)" in view and ".offset(x: -reveal)" in view,
    "project names wrap and grow": "Text(s.name)" in view and ".frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)" in view and ".lineLimit(2)" not in view,
    "clipped delete is not a hidden target": ".accessibilityHidden(reveal < 44)" in view and ".allowsHitTesting(reveal >= 44)" in view,
    "scrolling details, anchored actions": "ScrollView(.vertical)" in view and "altDeckActions(compact: compact)" in view and ".layoutPriority(1)" in view,
    "selected tape remains accent outlined": "selected ? DeckLook.accent : DeckLook.divider" in view,
    "safe-area modal": "ModalCardBounds(available: geometry.modalSafeRect" in tape and ".position(bounds.center)" in tape,
    "measured modal + pinned actions": "ViewThatFits(in: .vertical)" in tape and "ScrollView(.vertical" in tape and ".layoutPriority(1)" in tape,
    "dynamic tempo/key selectors": "width: nil, height: 44" in tape and 'row("Tempo", compact: compact)' in tape and 'row("Key", compact: compact)' in tape,
    "no horizontal form scrolling": "ScrollView(.horizontal)" not in tape,
    "actual project creation": "create(plan)" in tape and "session.createProject(plan)" in view,
    "track add and instrument selection": 'Text("Add Audio Track")' in tape and 'Text("Add MIDI Track")' in tape and "instrumentMenu(for: t.id)" in tape,
    "project actions preserved": "open(s.url)" in view and "dawContextMenu { tapeMenu(s) }" in view and "deleteTarget = s" in view and "dubMenu(for: nil)" in view and ".fileImporter(" in view,
}
failed = [n for n, v in checks.items() if not v]
print(f"flat project page and creation source: {len(checks)-len(failed)}/{len(checks)} passed")
if failed:
    for n in failed: print("FAIL", n)
    sys.exit(1)
PY
if ! command -v "$swiftc" >/dev/null; then
    echo "Swift unavailable; Swift parse and executable geometry checks not run."
    exit 0
fi
for f in ProjectsView ProjectsLook NewTapeWindow; do
    "$swiftc" -parse "$app/UI/$f.swift"
done
{
    echo 'import Foundation'
    awk '/^struct ProjectDeckLayout \{/,/^}/' "$app/UI/ProjectsView.swift"
    awk '/^struct ModalCardBounds \{/,/^}/' "$app/UI/Palette.swift"
} > "$work/layout.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let widths: [CGFloat] = [280, 320, 375, 459, 460, 568, 667, 736, 812, 844, 1024, 1194, 1366]
let heights: [CGFloat] = [260, 280, 320, 375, 500, 680, 750, 950]
var cases = 0
for w in widths {
    for h in heights {
        let d = ProjectDeckLayout(width: w, height: h)
        let card = ModalCardBounds(available: CGRect(x: 0, y: 0, width: w, height: h),
                                   preferredWidth: 680, preferredHeight: 700)
        // A row consumes the full pane after its two insets, on first layout
        // and after a width change. Even the smallest split pane has text room.
        precondition(abs(d.cardWidth + 2 * ProjectDeckLayout.listInset - d.listWidth) < 0.001)
        precondition(d.cardTextWidth >= 80)
        precondition(d.cardTextWidth == d.cardWidth - 2 * ProjectDeckLayout.cardInset - ProjectDeckLayout.reelWidth - ProjectDeckLayout.cardGap)
        if d.stacked {
            precondition(d.listWidth == w)
            // Toolbar (42 header + 60 row), separator 1 and 70 bottom CTA.
            precondition(h - 42 - 60 - 1 - 70 - d.listHeight >= 43)
        } else {
            let detail = w - d.listWidth - 1
            precondition(d.listWidth >= 192 && detail >= 267)
            if d.compactDetail {
                // Two icon-only keys, two gaps and horizontal padding leave Open usable.
                precondition(detail - 2*12 - 2*44 - 2*8 >= 100)
            } else {
                precondition(detail >= 480)
            }
        }
        precondition(card.cardWidth <= w && card.cardHeight <= h)
        precondition(card.cardWidth - 2 * min(16, card.horizontalPadding) >= 210)
        cases += 1
    }
}
// Reproduce the screenshot's 420-point pane: a 396-point cell, 334 points for text.
let reported = ProjectDeckLayout(width: 1366, height: 1024)
precondition(reported.listWidth == 420 && reported.cardWidth == 396 && reported.cardTextWidth == 334)
print("flat Projects geometry: \(cases) proposed window and project row cases passed")
SWIFT
"$swiftc" "$work/layout.swift" "$work/main.swift" -o "$work/check"
"$work/check"
