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
preview = (ui / "ProjectArrangementPreviewView.swift").read_text()
preview_model = (ui.parent / "Model" / "ProjectArrangementPreview.swift").read_text()
deck = (ui.parent / "Model" / "ProjectsDeck.swift").read_text()
pick = deck.split("func select(_ url: URL)", 1)[1].split("func openSong", 1)[0]
clear = deck.split("func clearSelection()", 1)[1].split("func whenIdle", 1)[0]
panel = view.split("private func altDeckPanel", 1)[1].split("private func projectFacts", 1)[0]
checks = {
    "picked disk tape owns preview, not studio": "ProjectArrangementPreview(preview.project)" in pick and "load(projectAt:" not in pick,
    "reselect refreshes the saved snapshot": "deck.select(url)" in view and "arrangementPreview = ProjectArrangementPreview(preview.project)" in pick and ".onAppear" in view,
    "selection and deletion clear preview": "arrangementPreview = nil" in clear and "clearSelection()" in deck.split("func forget(projectAt url:", 1)[1].split("// MARK:", 1)[0],
    "preview between facts and anchored actions": panel.index("projectFacts(deckSong, compact: compact)") < panel.index("ProjectArrangementPreviewView(preview: preview)") < panel.index("altDeckActions(compact: compact)") and "preview.projectID == deckSong.id" in panel,
    "static bounded draw only": "Canvas {" in preview and not any(t in preview + preview_model for t in ("TimelineView", "AVAudio", "ImageRenderer", "session.", "TrackHeader", "TracksAreaView")),
    "no track names": "track.name" not in preview + preview_model and "row.name" not in preview and "region.name" not in preview + preview_model,
    "clip geometry and true colors": "region.startBeats" in preview_model and "region.endBeats" in preview_model and "region.color ?? track.color" in preview_model and "x(clip.start)" in preview and "x(clip.end)" in preview,
    "actual meter and compact layout": "project.timeSignature.beatsPerBar" in preview_model and "ProjectArrangementPreviewLayout.height(in: viewport.size.height" in panel,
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
for f in ProjectsView ProjectsLook NewTapeWindow ProjectArrangementPreviewView; do
    "$swiftc" -parse "$app/UI/$f.swift"
done
"$swiftc" -parse "$app/Model/ProjectArrangementPreview.swift" "$app/Model/ProjectsDeck.swift" "$app/Tests/ProjectsDeckSelfTest.swift"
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

# Compile and execute the actual preview model and layout. Stand in only for the
# large unrelated Project/Track/Region storage types; TrackColor and RegionKind
# are the real persisted enums, timing values mirror the app's limits.
{
    echo 'import Foundation'
    awk '/^enum TrackColor: Hashable/,/^}/' "$app/Model/Project.swift"
    awk '/^enum RegionKind: String/' "$app/Model/Regions.swift"
    awk '/^struct TimeSignature: Codable/,/^}/' "$app/Model/Project.swift"
    cat <<'SWIFT'
struct Project {
    var id = UUID()
    var tracks: [Track] = []
    var timeSignature = TimeSignature()
}
struct Track {
    var color: TrackColor = .amber
    var mute = false
    var regions: [Region] = []
}
struct Region {
    var kind: RegionKind
    var startBeats: Double
    var lengthBeats: Double
    var color: TrackColor? = nil
    var muted = false
    var endBeats: Double { startBeats + lengthBeats }
}
enum ProjectIntegrity { static let sourceLimit = Double(9999 * 16 * 16) }
SWIFT
} > "$work/previewFixture.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
func require(_ condition: @autoclosure () -> Bool) { precondition(condition()) }
let blank = ProjectArrangementPreview(Project())
require(blank.rows.isEmpty && blank.regionCount == 0 && blank.bars == 4 && !blank.isLimited)
var project = Project()
let r1 = Region(kind: .midi, startBeats: 3, lengthBeats: 2)
let r2 = Region(kind: .audio, startBeats: 9, lengthBeats: 6, color: .orange, muted: true)
project.tracks = [Track(color: .green, regions: [r1]), Track(color: .blue, regions: [r2])]
project.timeSignature.beatsPerBar = 3
let saved = ProjectArrangementPreview(project)
require(saved.projectID == project.id && saved.rows.map(\.color) == [.green, .blue])
require(saved.rows[0].clips.first == .init(start: 3, end: 5, kind: .midi, color: .green, muted: false))
require(saved.rows[1].clips.first == .init(start: 9, end: 15, kind: .audio, color: .orange, muted: true))
require(saved.bars == 5 && saved.endBeats == 15 && saved.regionCount == 2 && saved.shownRegionCount == 2)
require(abs(saved.fraction(at: 3) - 0.2) < 1e-9 && abs(saved.fraction(at: 9) - 0.6) < 1e-9)
require(saved.fraction(at: -8) == 0 && saved.fraction(at: 99) == 1 && saved.fraction(at: .nan) == 0)
project.tracks[1].regions[0].startBeats = 18
require(saved.rows[1].clips.first?.start == 9)
let refreshed = ProjectArrangementPreview(project)
require(refreshed.rows[1].clips.first?.start == 18 && refreshed.bars == 8)
project.tracks[0].regions += [
    Region(kind: .audio, startBeats: -1, lengthBeats: 4),
    Region(kind: .midi, startBeats: .nan, lengthBeats: 4),
    Region(kind: .audio, startBeats: 1, lengthBeats: .infinity),
    Region(kind: .midi, startBeats: 1, lengthBeats: 0)
]
let finite = ProjectArrangementPreview(project)
require(finite.regionCount == 3 && finite.rows[0].clips[1].start == 0 && finite.rows[0].clips[1].end == 3)
var cases = 0
for meter in 1...16 {
    for length in [1.0, 15, 128, 300, 9999, 159984, 2559744] {
        var p = Project()
        p.timeSignature.beatsPerBar = meter
        p.tracks = [Track(color: .violet, regions: [Region(kind: .midi, startBeats: 0, lengthBeats: length)])]
        let preview = ProjectArrangementPreview(p)
        require(preview.endBeats >= length && preview.fraction(at: length) <= 1)
        for limit in [0, 1, 2, 7, 16, 32, 64] {
            let grid = preview.gridBars(maximum: limit)
            require(grid.first == 0 && grid.count <= max(1, min(32, limit)))
            require(grid.allSatisfy { $0 >= 0 && $0 < preview.bars })
            require(zip(grid, grid.dropFirst()).allSatisfy { $0.0 < $0.1 })
            cases += 1
        }
    }
}
let many = Track(color: .spectrum(35), regions: Array(repeating: r1, count: 600))
project.tracks = Array(repeating: many, count: 160)
project.tracks[159].regions = [Region(kind: .midi, startBeats: 5000, lengthBeats: 2)]
let capped = ProjectArrangementPreview(project)
require(capped.rows.count == ProjectArrangementPreview.maximumRows && capped.trackCount == 160)
require(capped.shownRegionCount == ProjectArrangementPreview.maximumClips && capped.isLimited)
require(capped.rows.allSatisfy { $0.clips.count <= ProjectArrangementPreview.maximumClipsPerRow })
require(capped.regionCount == 159 * 600 + 1 && capped.endBeats >= 5002)
let viewports: [CGFloat] = [43, 80, 160, 260, 375, 550, 680, 950, 1200]
let previewWidths: [CGFloat] = [100, 150, 267, 375, 480, 680, 950, 1366]
for viewport in viewports {
    for compact in [true, false] {
        let height = ProjectArrangementPreviewLayout.height(in: viewport, compact: compact)
        require(height >= 160)
        if viewport >= 420 { require(height < viewport) }
        for width in previewWidths {
            let header = ProjectArrangementPreviewLayout.headerWidth(for: width)
            require(header >= 12 && header <= 24 && header < width)
            for rows in [0, 1, 17, 128] {
                let h = ProjectArrangementPreviewLayout.rowHeight(bodyHeight: height - 21, rows: rows)
                require(h > 0 && h <= 38 && h * CGFloat(rows) <= height - 21 + 0.001)
                cases += 1
            }
        }
    }
}
print("Project arrangement preview: persisted geometry, clip types/colours, invalid values, bounded model and \(cases) grid/layout cases passed")
SWIFT
"$swiftc" "$app/Model/ProjectArrangementPreview.swift" "$work/previewFixture.swift" "$work/main.swift" -o "$work/preview"
"$work/preview"
