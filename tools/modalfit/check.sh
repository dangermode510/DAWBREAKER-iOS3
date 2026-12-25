#!/bin/sh
# Modal geometry (no Xcode needed for the pure layout test), plus source wiring.
# On Apple platforms repeat with keyboard, VoiceOver and compact landscape hardware.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

python3 - "$app" <<'PY'
import pathlib, sys
ui = pathlib.Path(sys.argv[1]) / 'UI'
def source(name):
    return (ui / name).read_text()
palette = source('Palette.swift')
checks = [
    ('safe-area proposal', 'geometry.modalSafeRect' in palette and 'size.width - inset.leading - inset.trailing' in palette and 'size.height - inset.top - inset.bottom' in palette),
    ('card bounds', '.frame(width: bounds.contentWidth)' in palette and '.frame(maxHeight: bounds.contentHeight)' in palette and '.position(bounds.center)' in palette),
    ('body fallback', 'struct ModalScrollBody' in palette and 'ViewThatFits(in: .vertical)' in palette and 'ScrollView(.vertical)' in palette),
    ('painted frost fallback', 'frosted && !palette.solidGlass && !reduceTransparency && contrast != .increased' in palette),
]
for name in ['ExportMixWindow.swift', 'InstaMasterWindow.swift', 'ImmersiveWindow.swift']:
    text = source(name)
    checks.append((name + ' uses bounded card and scroll body', 'PaletteModalCard(' in text and 'ModalScrollBody {' in text and '.layoutPriority(1)' in text))
for name in ['NewTapeWindow.swift', 'SettingsWindow.swift']:
    text = source(name)
    checks.append((name + ' uses presenting safe rectangle', 'modalSafeRect' in text and '.position(bounds.center)' in text and 'bounds.cardWidth' in text and 'bounds.cardHeight' in text))
for name in ['ProjectVersionsWindow.swift','SaveTemplateWindow.swift','CommandPaletteView.swift','RootView.swift']:
    checks.append((name + ' uses bounded card', 'PaletteModalCard(preferredWidth:' in source(name)))
checks.extend([
    ('Settings page navigation at compact width', 'if !compact {' in source('SettingsWindow.swift') and 'compactPageMenu(narrow:' in source('SettingsWindow.swift')),
    ('Settings row overflow fallback', 'compactSettingsRows' in source('SettingsControls.swift') and 'ScrollView(.horizontal)' in source('SettingsControls.swift')),
    ('New Tape fields and pinned actions', 'ScrollView(.vertical' in source('NewTapeWindow.swift') and 'footer\n' in source('NewTapeWindow.swift') and '.layoutPriority(1)' in source('NewTapeWindow.swift')),
    ('mastering short card no fixed chain or recap width', 'chainRowFitting(tile: .card)' in source('InstaMasterWindow.swift') and 'fixedSize(horizontal: false, vertical: true)' in source('InstaMasterWindow.swift')),
    ('no old fixed modal widths', all(f'.frame(width: {w})' not in source(name) for name,w in [('InstaMasterWindow.swift',760),('InstaMasterWindow.swift',780),('NewTapeWindow.swift',680),('ExportMixWindow.swift',560),('ImmersiveWindow.swift',690),('SaveTemplateWindow.swift',560)]))
])
failed = [name for name, ok in checks if not ok]
print(f'modal wiring: {len(checks)-len(failed)}/{len(checks)} passed')
if failed:
    for name in failed: print(' FAIL', name)
    sys.exit(1)
PY

if ! command -v "$swiftc" >/dev/null; then
    echo "Swift unavailable; Swift parse and executable geometry checks not run."
    exit 0
fi
for f in Palette SettingsWindow SettingsControls InstaMasterWindow ExportMixWindow NewTapeWindow ImmersiveWindow ProjectVersionsWindow SaveTemplateWindow CommandPaletteView; do
    "$swiftc" -parse "$app/UI/$f.swift"
done
{
    echo 'import Foundation'
    awk '/^struct ModalCardBounds \{/,/^}/' "$app/UI/Palette.swift"
} > "$work/bounds.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var count = 0
let eps: CGFloat = 1e-6
let widths: [CGFloat] = [280, 375, 568, 667, 736, 812, 844, 1024, 1194, 1366]
let heights: [CGFloat] = [100, 160, 280, 320, 375, 500, 680, 750, 950]
let safeInsets: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(0,0,0,0), (44,0,44,21), (0,24,0,20)]
let preferredWidths: [CGFloat] = [308, 528, 568, 608, 680, 738, 780, 808, 1030]
for w in widths {
    for h in heights {
        for insets in safeInsets {
            let r = CGRect(x: insets.0, y: insets.1, width: w-insets.0-insets.2, height: h-insets.1-insets.3)
            for ideal in preferredWidths {
                let b = ModalCardBounds(available: r, preferredWidth: ideal)
                let card = CGRect(x: b.center.x-b.cardWidth/2, y: b.center.y-b.cardHeight/2,
                                  width: b.cardWidth, height: b.cardHeight)
                precondition(card.minX >= r.minX-eps && card.maxX <= r.maxX+eps)
                precondition(card.minY >= r.minY-eps && card.maxY <= r.maxY+eps)
                precondition(b.cardWidth <= ideal+eps)
                precondition(b.contentWidth >= 0 && b.contentHeight >= 0)
                precondition(abs(b.contentWidth + b.horizontalPadding*2 - b.cardWidth) < eps)
                precondition(abs(b.contentHeight + b.verticalPadding*2 - b.cardHeight) < eps)
                if r.height >= 100 { precondition(b.contentHeight > 44, "room for pinned action") }
                if r.width >= ideal + 32 { precondition(abs(b.cardWidth-ideal) < eps) }
                count += 1
            }
        }
    }
}
print("modal geometry: \(count) safe-rectangle cases passed")
SWIFT
"$swiftc" "$work/bounds.swift" "$work/main.swift" -o "$work/check"
"$work/check"
