#!/bin/sh
# Exporting in the background on Linux (no Xcode): compiles the real Engine/RenderHold.swift and
# checks what waits while a render owns the graph (the newest song only, messages in order with
# the oldest dropped past the cap, the last playhead move, play / record dropped, everything
# handed over once). Then the wiring: the engine holds `apply` and screen messages during a render
# and lets its own applies through, puts back the held song and playhead at the end; the session
# marks exports as background renders, refuses play / record / plug-in controls / another song
# meanwhile, and the screen shows the small card and veils open plug-in faces.
# Usage: tools/renderhold/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append(msg) } }

enum Msg: Equatable { case fader(Int, Double), tempo(Double), locate(Double), play, record }
struct Song: Equatable { var n: Int }
func kind(_ m: Msg) -> RenderHold<Song, Msg>.Kind {
    switch m {
    case .locate(let b): return .position(beats: b)
    case .play, .record: return .drop
    default: return .hold
    }
}
var h = RenderHold<Song, Msg>()
check(h.isEmpty, "a new hold is empty")
h.hold(project: Song(n: 1)); h.hold(project: Song(n: 2)); h.hold(project: Song(n: 3))
for m in [Msg.fader(0, -3), .play, .tempo(96), .locate(16), .record, .fader(0, -6), .locate(32)] { h.hold(m, kind(m)) }
check(!h.isEmpty, "a hold with something in it says so")
let out = h.release()
check(out.project == Song(n: 3), "only the newest song is applied at the end (each edit replaces the last)")
check(out.messages == [.fader(0, -3), .tempo(96), .fader(0, -6)], "mixer and tempo messages wait in the order they were made")
check(out.position == 32, "the last playhead move is where the transport goes back to")
check(!out.messages.contains(.play) && !out.messages.contains(.record), "play and record made during a render are dropped")
check(h.isEmpty && h.release().project == nil, "the hold is handed over once and is empty after")
var neg = RenderHold<Song, Msg>()
neg.hold(.locate(-4), .position(beats: -4))
check(neg.release().position == 0, "a playhead move never goes before the song's start")
var cap = RenderHold<Song, Msg>()
let total = RenderHold<Song, Msg>.capacity + 500
let t0 = DispatchTime.now().uptimeNanoseconds
for i in 0..<total { cap.hold(.fader(i, Double(i)), .hold) }
let us = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e3 / Double(total)
let capped = cap.release().messages
check(capped.count == RenderHold<Song, Msg>.capacity, "past the cap the oldest messages go")
check(capped.first == .fader(500, 500) && capped.last == .fader(total - 1, Double(total - 1)), "the newest messages are the ones kept")
print(String(format: "renderhold CPU: holding one message: %.2f µs (main thread)", us))
check(us < 50, "holding a message stays cheap on the main thread")
var none = RenderHold<Song, Msg>()
let empty = none.release()
check(empty.project == nil && empty.messages.isEmpty && empty.position == nil, "nothing held: the render's own end values are used")
print("renderhold: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Engine/RenderHold.swift" "$work/main.swift" -o "$work/rh" > "$work/build.log" 2>&1 || { cat "$work/build.log"; exit 1; }
"$work/rh"
fail=0
rule() { if ! grep -qF -- "$2" "$app/$1"; then echo "  FAIL $1: $3"; fail=1; fi; }
rule Engine/AudioEngine.swift 'if offlineRenderActive { renderHold.hold(project: project); return }' "an apply during a render waits for its end"
rule Engine/AudioEngine.swift 'if let renderProject { applyNow(renderProject) } else if let p = lastAppliedProject { applyNow(p) }' "the render's own song goes straight to the graph"
rule Engine/AudioEngine.swift 'if offlineRenderActive, !renderOwnPost {' "screen messages wait during a render"
rule Engine/AudioEngine.swift 'if let p = held.project ?? liveProject ?? self.lastAppliedProject { self.applyNow(p) }' "the render's end applies the song as edited meanwhile"
rule Engine/AudioEngine.swift 'self.enqueue(.locate(beats: held.position ?? resumeBeats))' "the transport goes back to a playhead moved meanwhile"
# The render now awaits all clip prints, including downstream Master Pitch. Verify the
# settled-project reapply still precedes the recursive wait, rather than matching an obsolete
# single-Flex condition or accepting a direct body call while the dependency chain is pending.
waitBody=$(sed -n '/private func waitForFlex(_ body:/,/^    }/p' "$app/Engine/AudioEngine.swift")
if ! printf '%s\n' "$waitBody" | grep -qF 'guard clipRenderPreparing else { body(); return }' ||
   ! printf '%s\n' "$waitBody" | grep -qF 'if !self.clipRenderPreparing, let p = self.lastAppliedProject { self.applyNow(p) }' ||
   ! printf '%s\n' "$waitBody" | awk '/self.applyNow\(p\)/ {applied=NR} /self.waitForFlex\(body\)/ {waited=NR} END {exit !(applied && waited>applied)}'; then
    echo "  FAIL Engine/AudioEngine.swift: settled clip-render chain must reapply through the render's own path before retry"; fail=1
fi
rule Model/Session+Export.swift 'beginRender("EXPORTING \(format.label) — RENDERING", background: true)' "Export Mix renders in the background"
rule Model/Session+ExportSet.swift 'cancellable: true, background: true)' "stems and mix versions render in the background"
rule Model/Session+Immersive.swift 'RENDERING", background: true)' "immersive exports render in the background"
rule Model/Session+Export.swift 'engine.midiInput.setNotesBlocked(true)' "live notes never reach a render"
rule Model/Session+Export.swift 'engine.midiInput.setNotesBlocked(projectsPageShowing)' "live notes come back after it"
rule Model/Session+Transport.swift 'if waitsForExport("PLAYBACK") { return }' "play waits for the export"
rule Model/Session+Record.swift 'if waitsForExport("RECORDING") { return }' "record waits for the export"
rule Model/Session+Controls.swift 'if waitsForExport("PLUG-IN CONTROL") { return }' "plug-in controls wait for the export"
# Bool-returning project entry points must reject a background export before ANY stop/save or
# project switch. Keep the direct-open guard as well as the load-wrapper ordering assertion.
openBody=$(sed -n '/func open(_ url: URL) -> Bool {/,/^    }/p' "$app/Model/Session+Files.swift")
loadBody=$(sed -n '/func load(projectAt url: URL) -> Bool {/,/^    }/p' "$app/Model/Session+Files.swift")
if ! printf '%s\n' "$openBody" | awk '/if waitsForExport\("OPENING A SONG"\) \{ return false \}/ {guarded=NR} /guard saveBeforeLeaving\(\)/ {saved=NR} /startSong\(/ && !started {started=NR} END {exit !(guarded && saved>guarded && started>saved)}' ||
   ! printf '%s\n' "$loadBody" | awk '/if waitsForExport\("OPENING A SONG"\) \{ return false \}/ {guarded=NR} /stop\(\)/ {stopped=NR} /return open\(url\)/ {opened=NR} END {exit !(guarded && stopped>guarded && opened>stopped)}'; then
    echo "  FAIL Model/Session+Files.swift: another song must be blocked before stop/save during an export"; fail=1
fi
rule Model/Session+Templates.swift 'if waitsForExport("A NEW SONG") { return }' "a new song can't start under an export"
rule Model/Session+ProjectVersions.swift 'if waitsForExport("OPENING A VERSION") { return }' "a version can't open under an export"
rule Model/Session+Files.swift 'playing: isTransportPlaying || engine.offlineRenderActive' "autosave waits while a render runs"
rule UI/RootView.swift 'ExportProgressChip(job: job, cancel: { session.cancelRender() })' "an export shows the small card at the top"
rule UI/RootView.swift 'if let job = session.renderJob, !job.background, !session.instaMasterOpen { RenderProgressCard(' "only renders that change the song cover the screen"
rule UI/PluginWindowView.swift 'ExportWaitVeil(text:' "open plug-in faces wait under a veil"
rule UI/Shortcuts.swift 'if session.renderJob?.background == false { return }' "keys keep working during an export"
[ "$fail" = 0 ] && echo "renderhold sources: ok"
exit $fail
