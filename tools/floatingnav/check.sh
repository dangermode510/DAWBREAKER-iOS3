#!/bin/sh
# Floating DAWBREAKER navigation: no solid bottom bar or reserved layout height.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
root="$app/UI/RootView.swift"
projects="$app/UI/ProjectsView.swift"
controls="$app/UI/AltShell.swift"
metrics="$app/UI/ShellBars.swift"

has() { grep -Fq "$2" "$1" || { echo "FAIL $3"; exit 1; }; }
absent() { if grep -Fq "$2" "$1"; then echo "FAIL $3"; exit 1; fi; }

has "$root" '.overlay(alignment: .bottom) {' "window navigation must overlay the full-height workspace"
has "$root" 'AltViewBar(leftPanels:' "floating window controls missing from workstation"
has "$root" '.ignoresSafeArea(.container, edges: .bottom)' "workspace must reach the bottom"
has "$root" 'floatingControlsClearance' "navigation must clear the home indicator and keyboard"
has "$root" 'session.openDocks.reduce' "open docks (Quick Track, editors, Mixer) should lift floating controls above them"
has "$root" 'session.dockLayout(column: centerColumnHeight)' "Quick Track clearance must follow actual dock height"
has "$root" 'value: session.openDocks' "floating buttons should animate when Quick Track opens or closes"
has "$metrics" 'quickTrackHeight: CGFloat = 0' "safe-area clearance must include Quick Track height"
has "$metrics" 'static let edgeGap: CGFloat = 4' "floating keys should sit 8 pt closer to the dock/home safe area"
has "$controls" 'static let height: CGFloat = 60' "floating row should not add extra empty vertical space"
has "$controls" 'static let buttonDiameter: CGFloat = 54' "large circular hit targets must stay the original size"
has "$controls" 'static let compactDiameter: CGFloat = 48' "small circular hit targets must remain usable"
absent "$root" 'AltViewBar(homeInset:' "old bottom bar still reserves height"
absent "$root" '.defersSystemGestures(on: .bottom)' "don't block the home gesture for a removed bar"
absent "$projects" 'AltViewBar(' "Projects must have no floating controls"
has "$projects" '.ignoresSafeArea(.container, edges: .bottom)' "Projects page should extend to bottom"
has "$metrics" 'enum FloatingControlClearance' "safe-area / keyboard placement helper missing"
has "$controls" 'NeuCircle(style: lit ? .inset : .raised' "separate glass circles must be the theme's own soft surface"
absent "$controls" 'Material)' "floating circles must not blur the workspace live (Spatial paints its glass)"
absent "$controls" '.shadow(color' "floating circles use the shape-style shadow, not the .shadow view modifier"
has "$controls" '.contentShape(Circle())' "only the circular buttons should catch taps"
has "$controls" 'Self.compactDiameter' "keep 48 pt touch targets on narrower windows"
absent "$controls" 'NeuBar(fill: barFill)' "old full-width bottom bar reappeared"
for action in 'session.toggleBrowser()' 'session.toggleInspector()' 'session.faderDockOpen.toggle()' 'session.toggleEditor()' 'session.togglePluginArea()' 'session.toggleMixerPane()' 'session.togglePlaySurface()'; do
    has "$controls" "$action" "a window toggle was lost"
done
for spot in libraryKey inspectorKey faderKey editorsKey pluginsKey mixerKey playSurfaceKey; do
    has "$controls" ".$spot" "Get Started tour anchor is missing"
done
if command -v swiftc >/dev/null; then
    for file in "$root" "$projects" "$controls" "$metrics"; do
        swiftc -frontend -parse "$file"
    done
fi
has "$controls" 'visibility.held.contains(shortcut)' "each key shows its icon while held"
has "$controls" 'visibility.hovered.contains(group)' "hover reveals the corresponding group"
has "$controls" '.allowsHitTesting(visible)' "hidden icons must not intercept touches"
has "$app/UI/KeyHost.swift" 'FloatingNavVisibility.shared.keyUp(input)' "key-up must hide its icon"
has "$app/UI/ToolCursor.swift" 'FloatingNavVisibility.shared.moved(p)' "existing pointer motion must drive group reveal"
has "$controls" 'FloatingKeyLayout.fits(width: geometry.size.width' "responsive navigation must measure clear workspace, not just device width"
has "$controls" 'if !fitsClearWorkspace' "compact workspace must use the unscaled scroll lane"
has "$controls" 'func dismissTouchOutside(_ point: CGPoint)' "touch-open group must support outside dismissal"
has "$app/UI/KeyFocusViews.swift" 'FloatingNavVisibility.shared.dismissTouchOutside(p)' "reuse the existing nonintercepting touch probe"
absent "$controls" 'touchRevealNanoseconds' "touch-open navigation must not expire before selection"
has "$root" 'if compact { compactDockTabs() }' "tight columns must expose all open docks as tabs"
has "$root" 'session.visibleCompactDock == nil' "Arrangement must stay reachable"
has "$app/Model/Session+Layout.swift" 'out[dock] = max(0, column - Self.compactDockTabHeight' "one active dock gets its full compact content height"
has "$app/Model/Session+KeyFocus.swift" 'selectCompactDock(tabs[next])' "Tab and Shift-Tab must cycle open compact surfaces"
echo "Floating navigation: source, touch and layout checks passed"
