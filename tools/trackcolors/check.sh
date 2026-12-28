#!/bin/sh
# Track Color › Static / Auto Assign 24 / Auto Assign 96 and Clip Color as Track Color
# (Settings › App › View › Tracks) on Linux, no Xcode. Compiles the app's TrackColor
# (Model/Project.swift), Project.colorNewTracks, TrackColorMode (Model/Settings.swift) and
# Model/TrackSpectrum.swift, then checks: saved colours round-trip (named and spectrum, old songs
# still open), Auto Assign 24 / 96 runs (order, wrap, every 4th shade for 24), only new tracks
# take colours and the counter is saved, the 96 shades are one smooth rainbow at one perceived
# lightness (evenly spaced, distinct, inside sRGB, as light as the named colours), and the
# cost of colouring 100 new tracks in one edit. Source rules: the edit funnel colours new tracks,
# the settings rows exist, every clip view follows Clip Color as Track Color.
# Usage: tools/trackcolors/check.sh [path/to/swiftc]   (Swift 6.0.3 works)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
{
  echo 'import Foundation'
  awk '/^enum TrackColor/,/^}/' "$app/Model/Project.swift"
  awk '/^enum TrackColorMode/,/^}/' "$app/Model/Settings.swift"
  cat <<'SWIFT'
struct Track: Codable, Equatable {
    var id = UUID(); var name: String; var color: TrackColor = .amber
    init(name: String) { self.name = name }
}
struct Project: Codable, Equatable {
    var tracks: [Track] = []
    var colorStep: Int = 0
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tracks = try c.decodeIfPresent([Track].self, forKey: .tracks) ?? []
SWIFT
  grep -E '^[[:space:]]*colorStep = .*c.decodeIfPresent\(Int.self, forKey: \.colorStep\)' "$app/Model/Project.swift"
  echo '    }'
  awk '/^    mutating func colorNewTracks/,/^    }/' "$app/Model/Project.swift"
  echo '}'
  sed '1,2d' "$app/Model/TrackSpectrum.swift"
} > "$work/model.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append(msg) } }

// Saving: one string per colour; old songs' named colours still read; junk refuses.
let all = TrackColor.allCases + (0..<96).map { TrackColor.spectrum($0) }
for c in all {
    let data = try! JSONEncoder().encode([c])
    check((try? JSONDecoder().decode([TrackColor].self, from: data)) == [c], "colour \(c.rawValue) must round-trip")
}
check(String(data: try! JSONEncoder().encode([TrackColor.spectrum(7)]), encoding: .utf8) == "[\"spectrum-7\"]", "a spectrum shade saves as \"spectrum-7\"")
check((try? JSONDecoder().decode([TrackColor].self, from: Data("[\"amber\",\"grey\"]".utf8))) == [.amber, .grey], "old songs' named colours must open")
for bad in ["[\"spectrum-96\"]", "[\"spectrum--1\"]", "[\"spectrum-x\"]", "[\"pink\"]"] {
    check((try? JSONDecoder().decode([TrackColor].self, from: Data(bad.utf8))) == nil, "\(bad) must not decode")
}
check(TrackColor.allCases.count == 8, "the menus list the 8 named colours only")

// Modes.
check(TrackColorMode.allCases.map(\.rawValue) == ["Static", "Auto Assign 24", "Auto Assign 96"], "Track Color menu: Static, Auto Assign 24, Auto Assign 96")
check(TrackColorMode.allCases.map(\.steps) == [nil, 24, 96], "steps: Static none, 24, 96")

// Runs.
let run24 = (0..<26).map { TrackColor.autoAssigned(step: $0, of: 24) }
check(run24.prefix(24) == (0..<24).map { TrackColor.spectrum($0 * 4) }[...], "Auto Assign 24 takes every 4th shade from red")
check(run24[24] == .spectrum(0) && run24[25] == .spectrum(4), "Auto Assign 24 wraps to red after 24 tracks")
check((0..<97).map { TrackColor.autoAssigned(step: $0, of: 96) } == (0..<96).map { TrackColor.spectrum($0) } + [.spectrum(0)], "Auto Assign 96 steps through every shade and wraps")
check(Set(run24.prefix(24)).count == 24, "24 distinct colours in a run of 24")

// Only new tracks take colours, in track order; the counter carries on and is saved.
var before = Project()
before.tracks = [Track(name: "A"), Track(name: "B")]
before.tracks[0].color = .blue
var p = before
p.colorNewTracks(since: before, steps: nil)
check(p == before, "Static changes nothing")
var add = before
add.tracks.insert(Track(name: "N1"), at: 1); add.tracks.append(Track(name: "N2"))
var colored = add
colored.colorNewTracks(since: before, steps: 24)
check(colored.tracks.map(\.color) == [.blue, .spectrum(0), .amber, .spectrum(4)], "new tracks take shades 0 and 4 in order; old tracks keep theirs: \(colored.tracks.map(\.color))")
check(colored.colorStep == 2, "counter moves by the tracks coloured")
var again = colored; again.tracks.append(Track(name: "N3"))
let base2 = colored
again.colorNewTracks(since: base2, steps: 24)
check(again.tracks.last?.color == .spectrum(8), "the next track takes the next shade")
let saved = try! JSONEncoder().encode(again)
check((try? JSONDecoder().decode(Project.self, from: saved))?.colorStep == 3, "the counter is saved with the song")
check((try? JSONDecoder().decode(Project.self, from: Data("{\"tracks\":[]}".utf8)))?.colorStep == 0, "older songs start the run at red")
check((try? JSONDecoder().decode(Project.self, from: Data("{\"colorStep\":-1}".utf8)))?.colorStep == 0, "negative legacy color counter is clamped")
check((try? JSONDecoder().decode(Project.self, from: Data("{\"colorStep\":9999999999}".utf8)))?.colorStep == 1_000_000_000, "damaged color counter is bounded")
var removed = again; removed.tracks.removeFirst()
let r0 = removed; removed.colorNewTracks(since: again, steps: 96)
check(removed == r0, "deleting tracks colours nothing")

// The spectrum: OKLab of each shade.
func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
func oklab(_ r: Double, _ g: Double, _ b: Double) -> (L: Double, a: Double, b: Double) {
    let (r, g, b) = (lin(r), lin(g), lin(b))
    let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
    let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
    let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
    return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
}
let labs = (0..<96).map { n -> (L: Double, a: Double, b: Double) in let c = TrackSpectrum.rgb(n); return oklab(c.red, c.green, c.blue) }
let rgbs = (0..<96).map { TrackSpectrum.rgb($0) }
check(rgbs.allSatisfy { [$0.red, $0.green, $0.blue].allSatisfy { (0...1).contains($0) } }, "every shade inside sRGB")
let Ls = labs.map(\.L)
check(Ls.allSatisfy { abs($0 - TrackSpectrum.lightness) < 0.01 }, "every shade at one lightness (\(Ls.min()!)…\(Ls.max()!))")
// The named colours (UI/AnalogKit.swift) run L 0.55 … 0.75: the spectrum sits inside that range.
check((0.55...0.75).contains(TrackSpectrum.lightness), "spectrum as light as the named colours")
let chromas = labs.map { hypot($0.a, $0.b) }
check(chromas.min()! > 0.09, "every shade clearly coloured (weakest chroma \(chromas.min()!))")
let hues = labs.map { (atan2($0.b, $0.a) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360) }
var hueSteps: [Double] = []
for i in 0..<96 { var d = hues[(i + 1) % 96] - hues[i]; if d < 0 { d += 360 }; hueSteps.append(d) }
check(hueSteps.allSatisfy { abs($0 - 3.75) < 0.6 }, "hue climbs evenly round the wheel, 3.75° a shade (\(hueSteps.min()!)…\(hueSteps.max()!))")
check(abs(hues[0] - 27) < 1, "shade 0 is red (hue \(hues[0]))")
let dE = (0..<96).map { i -> Double in let x = labs[i], y = labs[(i + 1) % 96]; return sqrt(pow(x.L - y.L, 2) + pow(x.a - y.a, 2) + pow(x.b - y.b, 2)) }
check(dE.allSatisfy { $0 > 0.003 }, "neighbouring shades distinct (smallest step \(dE.min()!))")
check(dE.max()! < 0.03, "no jump in the richer gamut-limited gradient (largest step \(dE.max()!))")
check(TrackSpectrum.maxChroma == 0.28 && chromas.max()! > 0.25, "rich chroma is retained where sRGB allows it")
let dE24 = (0..<24).map { i -> Double in let x = labs[i * 4], y = labs[((i + 1) * 4) % 96]; return sqrt(pow(x.L - y.L, 2) + pow(x.a - y.a, 2) + pow(x.b - y.b, 2)) }
check(dE24.min()! > 0.02, "Auto Assign 24 neighbours tell apart (smallest step \(dE24.min()!))")
// White clip names / black notes over the clip fill (darkened 12 %): contrast for both inks.
func lum(_ c: (red: Double, green: Double, blue: Double)) -> Double { 0.2126 * lin(c.red * 0.88) + 0.7152 * lin(c.green * 0.88) + 0.0722 * lin(c.blue * 0.88) }
let lums = rgbs.map(lum)
check(lums.max()! / lums.min()! < 2.2, "shades read alike under the same ink (luminance \(lums.min()!)…\(lums.max()!))")

// CPU: an edit that adds 100 tracks to a 100-track song, Auto Assign 96, 1,000 times.
var big = Project(); big.tracks = (0..<100).map { Track(name: "T\($0)") }
var bigger = big; bigger.tracks += (0..<100).map { Track(name: "N\($0)") }
let t0 = DispatchTime.now().uptimeNanoseconds
var sink = 0
for _ in 0..<1000 { var q = bigger; q.colorNewTracks(since: big, steps: 96); sink &+= q.colorStep }
let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6 / 1000
if sink == 0 { print("?") }
print(String(format: "trackcolors CPU: colouring 100 new tracks in one edit: %.4f ms (main thread, once per edit; never on the audio thread)", ms))
check(ms < 2, "colouring 100 new tracks must take under 2 ms")

print("trackcolors: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
src_fail=0
fail() { echo "  FAIL $1"; src_fail=1; }
grep -A4 'guard copy != base else { return }' "$app/Model/Session.swift" | grep -q 'copy.colorNewTracks(since: base, steps: AppSettings.shared.trackColorMode.steps)' \
  || fail "Session.edit must colour new tracks (every way of adding one goes through it)"
grep -q 'SettingsRow(title: "Track Color")' "$app/UI/SettingsAppPanes.swift" || fail "Settings › View needs the Track Color row"
grep -q 'SettingsRow(title: "Clip Color as Track Color"' "$app/UI/SettingsAppPanes.swift" || fail "Settings › View needs the Clip Color as Track Color row"
grep -q 'trackColorMode = TrackColorMode(rawValue: string("trackColorMode", "")) ?? .fixed' "$app/Model/Settings.swift" || fail "Track Color must be saved and default to Static"
grep -q 'case .spectrum(let n):' "$app/UI/AnalogKit.swift" || fail "UI/AnalogKit.swift must draw spectrum shades"
for f in UI/TracksRegionView.swift UI/LiveTakeViews.swift UI/FaderDockScope.swift; do
  grep -q 'regionColor == .asTrackColor' "$app/$f" || fail "$f must follow Clip Color as Track Color"
done
grep -Fq '.fill(tint.opacity(region.muted || heldQuiet ? 0.16 : 1))' "$app/UI/TracksRegionView.swift" || fail "active audio and MIDI clip fills must both be opaque, with quiet clips translucent"
[ $src_fail = 0 ] && echo "trackcolors source rules: edit funnel, settings rows, clip views, opacity: pass"
"$swiftc" -O "$work/model.swift" "$work/main.swift" -o "$work/trackcolors" > "$work/build.log" 2>&1 || { cat "$work/build.log"; exit 1; }
"$work/trackcolors"
exit $src_fail
