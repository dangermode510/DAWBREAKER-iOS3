#!/bin/sh
# Centered New Track and the four requested dock bodies. Pure fit/transition rules
# use their production Swift definitions; verify all UI wiring with the actual source.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
  echo 'import Foundation'
  awk '/^enum NewTrackPresentationFit /,/^}/' "$app/UI/NewTrackPanel.swift"
  awk '/^enum MotionSpec /,/^}/' "$app/UI/Motion.swift"
} > "$work/fit.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var checks = 0
func check(_ value: @autoclosure () -> Bool, _ label: String) {
    checks += 1
    if !value() { fatalError(label) }
}
let widths: [CGFloat] = [200, 320, 375, 500, 660, 768, 1024, 1194, 1366, 1800, 1920]
let heights: [CGFloat] = [180, 250, 320, 400, 600, 768, 1024, 1440]
for w in widths { for h in heights {
    for top in [CGFloat(0), 24, 44] { for bottom in [CGFloat(0), 21, 34, 80] {
        let viewport = CGRect(x: 0, y: 0, width: w, height: h)
        let safe = NewTrackPresentationFit.usable(in: viewport.size, top: top, bottom: bottom)
        let center = CGPoint(x: safe.midX, y: safe.midY)
        let width = NewTrackPresentationFit.width(safe)
        check(width <= 660 && width > 0, "bounded width")
        check(viewport.contains(safe), "safe viewport")
        check(safe.minY >= min(h / 2, top + 16), "top safe")
        check(abs(center.x - w / 2) < 0.001, "centered horizontally")
        for preferredHeight in [CGFloat(250), 690, 1200] {
            let height = min(preferredHeight, safe.height)
            let final = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
            check(safe.contains(final), "final card inside safe rectangle")
            for x in [CGFloat(-30), 14, w / 2, w - 14, w + 30] { for y in [CGFloat(-30), 70, h / 2, h - 14, h + 30] {
                let anchor = CGRect(x: x - 14, y: y - 14, width: 28, height: 28)
                let source = NewTrackPresentationFit.origin(anchor, in: viewport, fallback: center)
                let delta = NewTrackPresentationFit.offset(from: center, to: source)
                for closing in [false, true] {
                    let curve = MotionSpec.curve(.modal, reduced: false, closing: closing)
                    var last = closing ? CGFloat(1) : CGFloat(0)
                    for step in 0...10 {
                        let ease = CGFloat(MotionSpec.progress(curve, at: Double(step) / 10))
                        let t = NewTrackPresentationFit.transform(progress: closing ? 1 - ease : ease, displacement: delta)
                        let c = CGPoint(x: center.x + t.offset.width, y: center.y + t.offset.height)
                        let rect = CGRect(x: c.x - width * t.scale / 2, y: c.y - height * t.scale / 2,
                                          width: width * t.scale, height: height * t.scale)
                        check(rect.minX >= -0.001 && rect.maxX <= w + 0.001 && rect.minY >= -0.001 && rect.maxY <= h + 0.001,
                              "entire motion inside viewport")
                        check(closing ? t.scale <= last + 0.0001 : (step == 0 || t.scale >= last - 0.0001), "monotonic motion")
                        check(t.alpha >= 0 && t.alpha <= 1, "bounded alpha")
                        last = t.scale
                        if step == (closing ? 10 : 0) { check(abs(c.x - source.x) < 0.001 && abs(c.y - source.y) < 0.001, "actual + origin") }
                        if step == (closing ? 0 : 10) { check(abs(c.x - center.x) < 0.001 && abs(c.y - center.y) < 0.001, "actual center") }
                    }
                }
            }}
        }
    }}
}}
print("New Track presentation: \(checks) fit, anchor and forward/reverse transition checks passed")
SWIFT
"$swiftc" "$work/fit.swift" "$work/main.swift" -O -o "$work/check"
"$work/check"
python3 - "$app" <<'PYTEST'
from pathlib import Path
import sys
app=Path(sys.argv[1])/'UI'
root=(app/'RootView.swift').read_text()
new=(app/'NewTrackPanel.swift').read_text()
assert root.count('.background(MenuGlass(blursBackdrop: false))') == 1, 'one mixer-wide fixed body'
for name, begin, end in [('EffectBrowserView.swift', 'struct BrowserPanel:', 'private func sectionKey('),
                         ('FaderDock.swift', 'struct FaderDock:', 'private struct DockBody:'),
                         ('QuickTrackView.swift', 'struct QuickTrackArea:', 'final class QuickTrackSwipe:')]:
    part=(app/name).read_text().split(begin,1)[1].split(end,1)[0]
    assert part.count('.background(MenuGlass(blursBackdrop: false))') == 1, name
    assert '.background(Hardware.workspace)' not in part and '.background(Hardware.arrangementChrome)' not in part
mixer=(app/'AltMixer.swift').read_text().split('struct AltMixerView:',1)[1].split('private func masterSection',1)[0]
assert '.background(Hardware.workspace)' not in mixer
assert 'MixerStripScroller(' in mixer and '.equatable()' in mixer
assert new.count('.background(MenuGlass())') == 1
assert '.popover(isPresented: $open, arrowEdge: .leading)' not in new
assert '.anchorPreference(key: NewTrackAnchorKey.self' in new
assert '.overlayPreferenceValue(NewTrackAnchorKey.self)' in root
assert 'if reduceMotion { return .opacity }' in new
assert 'active: NewTrackAnchorMotion(progress: 0' in new and 'identity: NewTrackAnchorMotion(progress: 1' in new
assert '.accessibilityHidden(newTrackTrigger != nil)' in root
assert 'covered: showSettings || showOpen || newTrackTrigger != nil' in root
assert '.onChange(of: session.renderJob?.background == false)' in root
assert 'Button(action: close) { Color.clear.contentShape(Rectangle()) }' in new
assert '.keyboardShortcut(.escape, modifiers: [])' in new and '.allowsHitTesting(trigger != nil)' in new
assert 'modalInputBlocked: newTrackTrigger != nil' in (app/'Shortcuts.swift').read_text()
assert 'session.projectsPageShowing || modalInputBlocked' in (app/'KeyHost.swift').read_text()
assert 'ScrollView(width < 300 ? [.horizontal, .vertical] : .vertical)' in new
assert new.count('panelPage.fixedSize(horizontal: false, vertical: true)') == 1
assert '.frame(width: width, height: min(maxHeight, measuredHeight))' in new
assert 'Motion.run(.modal, closing: true)' in new
glass=(app/'SpatialShell.swift').read_text().split('struct MenuGlass:',1)[1].split('\nextension View',1)[0]
assert 'SmokedGlassSurface(shape: Rectangle()' in glass and 'SpatialLook.menuOpacity(p)' in glass
assert 'blursBackdrop: blursBackdrop' in glass
shared=(app/'SpatialShell.swift').read_text().split('struct SmokedGlassSurface',1)[1].split('private struct WindowBodyFill',1)[0]
assert 'palette.spatial && !palette.solidGlass' in shared and 'if blursBackdrop { shape.fill(.thinMaterial) }' in shared
assert 'shape.fill(palette.popover.opacity(cover))' in shared
assert 'shape.fill(palette.popover)' in shared
assert 'MenuGlass(blursBackdrop: false)' in (app/'TrackInspectorPanel.swift').read_text()
for file in [new, root, mixer, glass]:
    assert 'UIVisualEffectView' not in file and '.ultraThinMaterial' not in file
print("New Track presentation: source ownership, shared glass, focus/accessibility and static mixer pane passed")
PYTEST
