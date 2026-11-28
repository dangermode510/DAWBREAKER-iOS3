#!/bin/sh
# Mixer MIDI clip previews use the shared transport Core Animation playhead,
# with no SwiftUI redraw of every strip on each display frame.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
parts="$app/UI/MixerStripParts.swift"
model="$app/Model/MixerModel.swift"
session="$app/Model/Session+Mixer.swift"
layer="$app/UI/LayerPlayhead.swift"

has() { grep -Fq "$2" "$1" || { echo "FAIL $3"; exit 1; }; }
absent() { if grep -Fq "$2" "$1"; then echo "FAIL $3"; exit 1; fi; }

has "$parts" 'LayerPlayhead(position: clock.position' "Mixer MIDI tile must use transport position"
has "$parts" 'if c.isMIDI {' "Playhead must belong to MIDI clip previews"
has "$parts" 'scrollBeats: c.startBeats' "Playhead left edge must align with region start"
has "$parts" 'clipLengthBeats: max(c.lengthBeats, 0.25)' "Playhead scale must use full region length"
has "$parts" '.allowsHitTesting(false)' "Playhead must not block tile tap or long-press drag"
has "$parts" '@EnvironmentObject private var clock: DisplayClock' "Tile needs non-publishing display clock"
has "$model" 'var startBeats: Double' "Clip preview must preserve its project beat offset"
has "$session" 'startBeats: r.startBeats' "Session must supply the region's actual start beat"
has "$layer" 'var clipLengthBeats: Double? = nil' "Reusable playhead needs optional normalized clip scale"
has "$layer" 'Double(bounds.width) / $0' "Playhead must follow dynamic tile width"
has "$layer" 'CATransaction.setDisableActions(true)' "The line should not apply implicit animations"
has "$layer" 'box.playheads.register(self, preview:' "Transport must use one shared layer renderer"
has "$layer" 'viewportWatch = newViewport?.$on.sink' "Mixer playheads must share the strip viewport gate"
has "$layer" 'static let mainHz = 60.0' "Main playhead cadence must be 60 Hz"
has "$layer" 'static let mixerHz = 30.0' "Mixer playhead cadence must be 30 Hz"
absent "$layer" 'box.$value.sink' "No per-layer position subscriptions"
# Mixer parts must not subscribe a strip or its view to every transport frame.
absent "$parts" '@ObservedObject var position: TransportPositionBox' "No per-frame SwiftUI mixer updates"
if awk '/^struct ClipTile/,/^}/' "$parts" | grep -Fq 'GeometryReader'; then
  echo 'FAIL A clip tile must not use a new GeometryReader per mixer strip'; exit 1
fi
if command -v swiftc >/dev/null; then
  for f in "$parts" "$model" "$session" "$layer" "$app/UI/TracksRuler.swift" "$app/UI/DisplayClock.swift"; do swiftc -frontend -parse "$f"; done
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  {
    cat <<'SWIFT'
import Foundation
struct TransportTelemetry {
    var positionFrames: Int64 = 0
    var playing = false
    var tempo = 120.0
    var sampleRate = 48000.0
    var beatsPerBar = 4
    var recordingAudio = false
}
SWIFT
    awk '/^struct PlayheadVisualPace /,/^}/' "$layer"
    cat <<'SWIFT'
func check(_ ok: Bool, _ message: String) {
    if !ok { print("FAIL \(message)"); exit(1) }
}
for hz in [60, 120] {
    var pace = PlayheadVisualPace()
    var t = TransportTelemetry(); t.playing = true
    _ = pace.advance(t, now: 0)
    var main = 0, mixer = 0
    for frame in 1...hz {
        t.positionFrames = Int64(frame * 48000 / hz)
        let due = pace.advance(t, now: Double(frame) / Double(hz))
        if due.main { main += 1 }; if due.mixer { mixer += 1 }
    }
    check(main == 60 && mixer == 30, "\(hz) Hz must deliver 60/30, got \(main)/\(mixer)")
    t.positionFrames = 0
    let loop = pace.advance(t, now: 1.001)
    check(loop.main && loop.mixer, "loop must update immediately")
    t.positionFrames = 480000
    let seek = pace.advance(t, now: 1.002)
    check(seek.main && seek.mixer, "forward seek must update immediately")
    t.playing = false
    let stop = pace.advance(t, now: 1.003)
    check(stop.main && stop.mixer, "stop must update immediately")
    let idle = pace.advance(t, now: 1.004)
    check(!idle.main && !idle.mixer, "stationary playhead must not update")
    t.positionFrames += 1
    let locate = pace.advance(t, now: 1.005)
    check(locate.main && locate.mixer, "stopped locate must update immediately")
}
print("Playhead cadence: 60/30, loop, seek, stop and idle passed")
SWIFT
  } > "$tmp/main.swift"
  swiftc "$tmp/main.swift" -o "$tmp/check"
  "$tmp/check"
fi
echo 'Mixer MIDI playhead: source and parse checks passed'
