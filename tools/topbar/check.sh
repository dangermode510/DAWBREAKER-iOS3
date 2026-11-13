#!/bin/sh
# Alternate top bar keys (Low Latency, Count-in 1234, Metronome and its menu), Create MIDI
# Region from any lane, Normalize Audio. On Linux (no Xcode):
#   1. the Swift files this touches parse;
#   2. the metronome modes (Engine/Metronome.swift + MetronomeSettings lifted from
#      Model/Settings.swift) and Normalize Audio's gain rule run their checks;
#   3. the layout and menu rules hold in the sources.
# Usage: tools/topbar/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
pass=0; fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "  FAIL $1"; }

for f in UI/AltShell.swift UI/SettingsWindow.swift UI/TracksMenus.swift Model/Settings.swift Model/Session.swift \
         Model/Session+Transport.swift Model/Session+Regions.swift Model/AudioEditing.swift Engine/Metronome.swift Engine/AudioEngine.swift; do
  if "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then ok; else bad "$f does not parse"; head -20 "$work/parse.log"; fi
done

{
  echo "import Foundation"
  awk '/^struct MetronomeEvent/,/^}/' "$app/Model/Settings.swift"
  awk '/^struct MetronomeSettings/,/^}/' "$app/Model/Settings.swift"
  awk '/^enum NormalizeAudio/,/^}/' "$app/Model/AudioEditing.swift"
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ c: Bool, _ m: String) { if c { passed += 1 } else { failed.append(m) } }
// Defaults keep the old behaviour: the metronome key clicks while playing and recording.
var s = MetronomeSettings()
var c = MetronomeConfig.make(s, beatsPerBar: 4)
check(c.clicks(recording: false) && c.clicks(recording: true), "defaults click while playing and recording")
s.clickWhilePlaying = false
c = MetronomeConfig.make(s, beatsPerBar: 4)
check(!c.clicks(recording: false) && c.clicks(recording: true), "Click While Playing off: silent while only playing")
s.onlyDuringCountIn = true
c = MetronomeConfig.make(s, beatsPerBar: 4)
check(!c.clicks(recording: true), "…only During Count-in: no clicks after the count-in while recording")
s = MetronomeSettings(); s.clickWhileRecording = false
c = MetronomeConfig.make(s, beatsPerBar: 4)
check(!c.clicks(recording: true) && c.clicks(recording: false), "Click While Recording off: silent while recording")
// Simple Mode: one sound per beat, downbeat accented, no group or division clicks.
s = MetronomeSettings(); s.simpleMode = true; s.division.on = true
c = MetronomeConfig.make(s, beatsPerBar: 4)
check(c.event(atStep: 0, beatsPerBar: 4) == .bar, "Simple Mode accents the downbeat")
check(c.event(atStep: 8, beatsPerBar: 4) == .beat, "Simple Mode: beat 3 of 4/4 is a plain beat (no group)")
check(c.event(atStep: 1, beatsPerBar: 4) == nil, "Simple Mode: no division clicks")
// Old projects (no mode keys) decode with the defaults and keep their sounds.
let old = #"{"bar":{"on":true,"note":80,"velocity":100},"group":{"on":true,"note":75,"velocity":119},"beat":{"on":true,"note":72,"velocity":112},"division":{"on":false,"note":36,"velocity":60},"tone":40,"volume":70,"outputPair":0}"#
if let d = try? JSONDecoder().decode(MetronomeSettings.self, from: Data(old.utf8)) {
    check(d.bar.note == 80 && d.tone == 40 && d.clickWhilePlaying && d.clickWhileRecording && !d.onlyDuringCountIn && !d.simpleMode, "old metronome settings keep their values")
} else { check(false, "old metronome settings must decode") }
var m = MetronomeSettings(); m.simpleMode = true; m.onlyDuringCountIn = true
if let data = try? JSONEncoder().encode(m), let back = try? JSONDecoder().decode(MetronomeSettings.self, from: data) {
    check(back == m, "modes round-trip")
} else { check(false, "modes must encode") }
// Normalize Audio.
check(abs((NormalizeAudio.gain(peak: 0.5, targetDecibels: 0) ?? 0) - 6.0206) < 0.001, "peak 0.5 → +6.0 dB")
check(abs((NormalizeAudio.gain(peak: 1, targetDecibels: 0) ?? 9)) < 1e-9, "full-scale clip → 0 dB")
check(abs((NormalizeAudio.gain(peak: 2, targetDecibels: 0) ?? 0) + 6.0206) < 0.001, "a clip over full scale is turned down")
check(NormalizeAudio.gain(peak: 0, targetDecibels: 0) == nil && NormalizeAudio.gain(peak: .nan, targetDecibels: 0) == nil, "silence is left alone")
check(NormalizeAudio.gain(peak: 1e-5, targetDecibels: 0) == 48, "gain capped at +48 dB")
// CPU: the per-block mode test the audio thread adds.
let t0 = Date(); var n = 0
for i in 0..<10_000_000 { if c.clicks(recording: i & 1 == 0) { n += 1 } }
let ns = Date().timeIntervalSince(t0) * 1e9 / 1e7
print(String(format: "cpu: metronome mode test %.2f ns per block (a 256-frame block at 48 kHz is 5.3 ms)", ns))
print("topbar rules: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Engine/Metronome.swift" "$work/lifted.swift" "$work/main.swift" -o "$work/t" 2> "$work/build.log" || { cat "$work/build.log"; exit 1; }
if "$work/t"; then ok; else bad "topbar rules"; fi

cd "$app"
# The bar reads like the console: project, undo / redo, transport, the LCD, then Low Latency,
# 1234, Metronome, TYPING and DSP right of the display, in that order (2026-11-13).
awk '/    private func bar\(_ plan: AltBarPlan\)/,/    \/\/ MARK: Project/' UI/AltShell.swift > "$work/bar.txt"
order=$(grep -n "projectBlock(\|historyKeys(plan)\|transport(plan)\|lcd(plan)\|rightKeys(plan)\|name: \"Settings\"" "$work/bar.txt" | cut -d: -f1 | tr '\n' ' ')
set -- $order
[ "$#" -eq 6 ] && [ "$1" -lt "$2" ] && [ "$2" -lt "$3" ] && [ "$3" -lt "$4" ] && [ "$4" -lt "$5" ] && [ "$5" -lt "$6" ] && ok || bad "project, undo, transport, LCD, right-hand keys, Settings in that order ($order)"
awk '/    private func rightKeys/,/^    }$/' UI/AltShell.swift > "$work/right.txt"
order=$(grep -n "lowLatencyKey\|countInKey\|{ metronome }\|typingKey\|DSPLoadLamp" "$work/right.txt" | cut -d: -f1 | tr '\n' ' ')
set -- $order
[ "$#" -eq 5 ] && [ "$1" -lt "$2" ] && [ "$2" -lt "$3" ] && [ "$3" -lt "$4" ] && [ "$4" -lt "$5" ] && ok || bad "Low Latency, 1234, Metronome, TYPING, DSP right of the display, in that order ($order)"
grep -q "curvepath" "$work/bar.txt" && bad "the top bar's Automation key is gone (the Tracks bar has it)" || ok
for item in "Simple Mode" "Click While Recording" "…only During Count-in" "Click While Playing" "Metronome Settings…"; do
  grep -q "\"$item\"" UI/AltShell.swift && ok || bad "metronome menu has $item"
done
grep -q "disabled(onAudioTrack)" UI/TracksMenus.swift && bad "Create MIDI Region must not be greyed out on audio tracks" || ok
grep -q "Normalize Audio" UI/AudioClipMenu.swift && ok || bad "audio clip menu has Normalize Audio"
grep -q "config.clicks(recording: recording)" Engine/AudioEngine.swift && ok || bad "the engine follows the metronome modes"

echo "topbar: $pass passed, $fail failed"
rm -rf "$work"
[ "$fail" -eq 0 ]
