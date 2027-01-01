import re
import sys
from pathlib import Path

app = Path(sys.argv[1])
def read(p):
    return (app / p).read_text()
help_source = read("UI/HelpTip.swift")
bar = read("UI/AltShell.swift")
fit = read("UI/AltLCDModel.swift")
settings = read("Model/Settings.swift") + read("UI/SettingsAppPanes.swift")
all_swift = {p.relative_to(app).as_posix(): p.read_text() for p in app.rglob("*.swift")}

checks = [
    ("single global key is on the actual top bar", bar.count("GlobalHelpKey(") == 1 and "mode.toggle()" in help_source),
    ("mode is opt-in and non-persisted", "private(set) var enabled = false" in help_source and "UserDefaults" not in help_source),
    ("old settings switch and its default are gone", "helpTags" not in settings and '"Help Tags"' not in settings),
    ("no old per-window buttons or hover-tag modifier calls", not any(re.search(r"HelpButton\(|\.helpTag\(", s) for s in all_swift.values())),
    ("only one ordinary DAW help question-mark glyph", sum(s.count('Image(systemName: "questionmark")') for s in all_swift.values()) == 1 and
      not any('"questionmark.circle"' in s for name, s in all_swift.items() if not name.startswith("Tests/"))),
    ("mode off retires every scene's pending and pinned state", "mode.$enabled.removeDuplicates().sink" in help_source and "if !on { self?.reset() }" in help_source and
      "withTransaction(t) { shown = nil }" in help_source and "cancelPending()" in help_source),
    ("delayed hover checks global enabled and request identity", "guard let self, self.mode.enabled, self.requestSerial == serial" in help_source),
    ("touch/hover inspection overlay exists only with help enabled", "if mode.enabled && available, let center" in help_source and
      ".onContinuousHover" in help_source and "center.pin(owner:" in help_source and ".onTapGesture" in help_source),
    ("no simultaneous tap handler with Help off", ".simultaneousGesture" not in help_source),
    ("unique target identity and retire callback", "@State private var owner = UUID()" in help_source and
      ".onDisappear { center.retire(owner: owner) }" in help_source),
    ("tip bubble is passive, not a full-screen catch layer", ".allowsHitTesting(false)" in help_source and "Color.black.opacity(0.001)" not in help_source),
    ("global key reserved in width model, including narrow controls", "2 * edge + gap" in fit and "compactPosition ? 32 : edgeKey" in fit and
      bar.count("AltBarFit.edgeWidth(compactPosition: plan.compactPosition)") == 3),
    ("plugin titles retain actual catalog help", ".helpPlugin(" in read("UI/FloatingPluginWindows.swift") and
      ".helpPlugin(" in read("UI/QuickSamplerFace.swift") and "PluginHelp.tip(" in read("UI/FloatingPluginWindows.swift")),
    ("all former window help targets remain contextual", set(re.findall(r'\.helpWindow\("([^"]+)"\)', "\n".join(all_swift.values()))) >=
      {"Strum & Expression","Quick Quantize","Step Sequencer","Bounce In Place","Library","Efx Rack","Mixer","Modulation","Quick Track","Strip Silence","Inspector"}),
    ("MS26 locked instrument face retains its own specialized tutorial", 'RailButtonFace(title: "?", lit: help.isOn' in read("Stock/MS26/MSHardwareSynthScreen.swift")),
    ("non-help question mark meanings preserved", "folder.badge.questionmark" in read("UI/ClipRelinkPicker.swift") and
      "doc.questionmark" in read("UI/UserManualReader.swift") and "questionmark.diamond" in read("Model/StepSequencerRows.swift")),
    ("compact Quick Track has no independent Help menu", "showCompactHelp" not in read("UI/QuickTrackView.swift")),
    ("Settings reuse existing footer and subtitle descriptions", ".helpInfo(header, text: footer)" in read("UI/SettingsControls.swift") and
      ".helpInfo(title, text: subtitle)" in read("UI/SettingsControls.swift")),
]
failures = 0
for title, ok in checks:
    failures += not ok
    print(("PASS " if ok else "FAIL ") + title)
print(f"Global Help source rules: {len(checks)-failures}/{len(checks)} passed")
sys.exit(bool(failures))
