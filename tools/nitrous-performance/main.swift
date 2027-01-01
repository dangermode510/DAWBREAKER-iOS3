var checks = 0
func check(_ value: @autoclosure () -> Bool, _ label: String) {
    checks += 1
    precondition(value(), label)
}
let session = Session(), performance = NitrousPerformance()
func down(_ input: String, _ id: String) { performance.down(input, id: id, session: session) }
func up(_ id: String) { check(performance.up(id, session: session), "known release") }
func clean() {
    performance.releaseAll(session: session)
    check(session.sounds.isEmpty && performance.activeInputs.isEmpty, "release all")
}
func set(_ values: [Int]) -> Set<Int> { Set(values) }
check(NitrousHarmony.rootKeys.indices.compactMap { performance.pitch($0, session: session) } == [50,52,54,55,57,59,60,62], "E minor number row: 5 lower VII, 6 tonic, + VII")
for (slot, key) in NitrousHarmony.rootKeys.enumerated() {
    let root = performance.pitch(slot, session: session)!
    down(key, "root:" + key)
    check(session.sounds.contains(root) && performance.activeInputs == [key], "printed key plays and highlights exact root")
    up("root:" + key)
    check(session.sounds.isEmpty, "each number-row root has exact release")
}
down("g","old")
check(session.sounds.isEmpty && performance.activeInputs.isEmpty, "former root letters no longer play")
down("=","hid:46")
let upper = session.sounds
check(!upper.isEmpty && performance.activeInputs == ["+"], "equals aliases printed plus")
down("+","hid:46")
down("+","hid:87")
check(session.sounds == upper && performance.activeInputs == ["+"], "duplicate path and separate keypad plus owners")
up("hid:46")
check(session.sounds == upper, "keypad plus survives equals release")
up("hid:87")
check(session.sounds.isEmpty && performance.activeInputs.isEmpty, "plus aliases release without stuck notes")
down("6","root")
check(session.sounds == set([40,52,55,59]), "E minor with independent bass")
down("e","major")
check(session.sounds == set([40,52,55,59]), "manual major stays in E minor")
down("r","sus")
check(session.sounds == set([40,52,57,59]), "sustained root responds immediately to quality")
up("sus")
check(session.sounds == set([40,52,55,59]), "latest held quality restores on release")
down("s","7")
check(session.sounds == set([40,52,55,59,62]), "extension pad modifies held root")
up("7")
check(session.sounds == set([40,52,55,59]), "extension release")
performance.inversion = 1
check(session.sounds == set([40,55,59,64]), "chord inversion independent of bass")
performance.bassVoicing = 1
check(session.sounds == set([43,55,59,64]), "bass voice moves without upper chord")
performance.bassEnabled = false
check(session.sounds == set([55,59,64]), "bass toggle")
up("major"); up("root")
check(session.sounds.isEmpty, "no stuck notes")
performance.inversion = 0
performance.bassVoicing = 0
performance.keyMode = false
check(performance.pitch(1, session: session) == 48, "literal note mode")
down("6","one")
check(session.sounds == set([48]), "note plays monophonic")
down("s","seventh")
check(session.sounds == set([48]), "extension alone doesn't create chord")
down("w","minor")
check(session.sounds == set([48,51,55,58]), "note mode explicit borrowed chord")
up("minor")
check(session.sounds == set([48]), "manual chord falls back to single note")
up("seventh"); up("one")
performance.keyMode = true
performance.melodyUpper = true
performance.splitAt = 6
down("6","lower")
down("+","melody")
down("s","extension")
check(session.sounds == set([52,55,59,62]), "melody and chord share pitch")
up("extension")
check(session.sounds.contains(62), "held melody survives chord release")
down("r","sus2")
check(session.sounds == set([52,57,59,62]), "melody remains through quality")
up("melody")
check(!session.sounds.contains(62), "melody releases independently")
up("sus2"); up("lower")
performance.melodyUpper = false
down("6","same"); down("6","same"); down("6","other")
check(session.sounds == set([52,55,59]), "duplicate keyboard event and two physical owners")
up("same")
check(session.sounds == set([52,55,59]), "two physical owners share exact notes")
up("other")
performance.bassEnabled = true
down("6","first"); down("7","second")
check(session.sounds.contains(42) && !session.sounds.contains(40), "newest chord owns mono bass")
up("second")
check(session.sounds == set([40,52,55,59]), "previous bass restores when newest root releases")
session.reject = true
down("r","reject")
check(session.sounds == set([40,52,59]), "rejected onset cannot claim new pitch; obsolete sound still releases")
up("reject")
check(session.sounds == set([40,52,59]), "rejected restoration still leaves correct ownership")
session.reject = false
down("s","retry")
check(session.sounds == set([40,52,55,59,62]), "next interaction retries missing notes")
up("retry"); up("first")
check(session.sounds.isEmpty, "rejected and recovered voices release")
performance.bassEnabled = false
for mode in NitrousHarmony.Articulation.allCases {
    performance.articulation = mode
    down("6","mode")
    let initial = session.sounds
    performance.advance()
    let second = session.sounds
    performance.advance()
    let third = session.sounds
    switch mode {
    case .chord: check(initial == second && second == third && third.count == 3, "block chord")
    case .strum, .slop: check(initial.count == 1 && second.count == 2 && third.count == 3, "staggered real notes")
    case .harp: check(initial.count == 1 && second.count == 2 && third.count == 2 && second != third, "overlapping harp")
    case .arp: check(initial.count == 1 && second.count == 1 && third.count == 1 && initial != second && second != third, "arp rotates")
    case .pattern: check(initial.count == 3 && second.isEmpty && third.isEmpty, "pattern gates")
    }
    up("mode")
    let count = session.events.count
    RunLoop.main.run(until: Date().addingTimeInterval(0.16))
    check(session.sounds.isEmpty && session.events.count == count, "no delayed notes after release")
}
performance.articulation = .strum
down("6","clock")
RunLoop.main.run(until: Date().addingTimeInterval(0.09))
check(session.sounds.count == 3, "real timer advances while held")
session.popUpsHidden = true
performance.advance()
check(session.sounds.isEmpty && performance.activeInputs.isEmpty, "popup blocks and cancels")
session.popUpsHidden = false
performance.articulation = .arp
down("6","hide")
clean()
let count = session.events.count
RunLoop.main.run(until: Date().addingTimeInterval(0.16))
check(session.events.count == count, "releaseAll cancels pending timer")
for blocked in 0..<5 {
    down("6","blocked")
    switch blocked {
    case 0: session.playSurfaceOpen = false
    case 1: session.playSurfaceNitrous = false
    case 2: session.projectsPageShowing = true
    case 3: session.renderJob = RenderJob(background: false)
    default: session.project.kind = .audio
    }
    performance.advance()
    check(session.sounds.isEmpty && performance.activeInputs.isEmpty, "blocked context clears timer and pitches")
    session.playSurfaceOpen = true; session.playSurfaceNitrous = true; session.projectsPageShowing = false
    session.renderJob = nil; session.project.kind = .midi
}
performance.articulation = .arp
down("6","stopped"); down("e","stoppedPad")
performance.cancelForStop(session: session)
let stopCount = session.events.count
down("6","stopped"); down("e","stoppedPad")
RunLoop.main.run(until: Date().addingTimeInterval(0.16))
check(session.events.count == stopCount && session.sounds.isEmpty, "Stop suppresses repeats and timers")
up("stopped"); up("stoppedPad")
down("6","stopped")
check(!session.sounds.isEmpty, "new physical press after Stop plays")
up("stopped")
let ring = MIDIInputProbe()
check(ring.pushChord(Array(0...127), velocity: 100, on: true), "all possible chord pitches")
for _ in 0..<1200 { ring.ordinary() }
check(ring.ringCount == 1024, "ordinary ring capacity unchanged")
check(!ring.pushChord([60], velocity: 100, on: true), "release capacity not consumed by onset")
ring.notesBlocked = true
check(ring.pushChord(Array(0...127), velocity: 0, on: false), "all chord releases accepted at saturation even when blocked")
check(ring.ringCount == 1152, "fixed reserve capacity")
for (pitch, entry) in ring.ring.suffix(128).enumerated() {
    check(entry.port == MIDIPortIDs.chordSurface && entry.b0 == 0x80 && entry.b1 == pitch && entry.ump != nil, "exact chord release with UMP")
}
// Three overlapping sources create 384 accepted onsets before their releases.
let crowded = MIDIInputProbe()
for _ in 0..<3 { check(crowded.pushChord(Array(0...127), velocity: 100, on: true), "overlapping source note batches") }
check(crowded.releaseCreditCount == 384, "all accepted notes have independent release credits")
for _ in 0..<1200 { crowded.ordinary() }
check(crowded.ringCount == 768, "ordinary traffic respects outstanding release capacity")
check(!crowded.pushChord([60], velocity: 100, on: true), "onsets can't consume reserved debt")
crowded.notesBlocked = true
for _ in 0..<3 {
    check(crowded.pushChord(Array(0...127), velocity: 0, on: false), "every overlapping batch releases at saturation")
}
check(crowded.ringCount == 1152 && crowded.releaseCreditCount == 0, "all overlapping debt cleared")
for entry in crowded.ring.suffix(384) {
    check(entry.port == MIDIPortIDs.chordSurface && entry.b0 == 0x80 && entry.ump != nil, "overlap release exact port")
}
print("PASS \(checks) actual Nitrous performance ownership, clock and MIDI ring tests")
