func check(_ value: Bool, _ message: String) {
    if !value { fatalError(message) }
    print("PASS: " + message)
}
typealias Row = SurfaceChordTyping.Row
let major = MusicScale(degrees: [0, 2, 4, 5, 7, 9, 11])
let minor = MusicScale(degrees: [0, 2, 3, 5, 7, 8, 10])
check(SurfaceChordTyping.keys.map { $0.joined() } == ["1234567890-=", "qwertyuio\\[]", "asdfghjkl;'", "zxcvbnm,./"],
      "number row = triads, QWERTY = sevenths, home row = row 3, Z to / = row 4")
check(SurfaceChordTyping.rows(picks: [], fourRows: false) == [.triad, .seventh], "no optional row until Sus, Dim or Alt is picked")
let c = SurfaceChordTyping.grid(tonic: 0, rows: [.triad, .seventh, .sus, .dim], custom: [], scale: major)
check(c[0].prefix(7).map(\.shapeID) == ["maj", "min", "min", "maj", "maj", "min", "dim"], "triads follow C major")
check(c[1].prefix(7).map(\.shapeID) == ["maj7", "m7", "m7", "maj7", "7", "m7", "m7b5"], "sevenths follow C major")
check(c[0][0].pitches(octave: 3, bass: 0) == [48, 52, 55] && c[1][0].pitches(octave: 3, bass: -12) == [36, 48, 52, 55, 59],
      "exact voicings with optional bass")
check(c[0][7].root == 12 && c[0][7].shapeID == "maj", "column 8 is the tonic an octave up")
let a = SurfaceChordTyping.grid(tonic: 9, rows: [.triad, .seventh], custom: [], scale: minor)
check(a[0].prefix(7).map(\.shapeID) == ["min", "dim", "maj", "min", "min", "maj", "maj"], "triads follow A minor")
let allScales = [MusicScale(degrees: [0, 2, 4, 5, 7, 9, 11]), MusicScale(degrees: [0, 2, 3, 5, 7, 8, 10]), MusicScale(degrees: [0, 2, 3, 5, 7, 8, 11]), MusicScale(degrees: [0, 2, 3, 5, 7, 9, 11]), MusicScale(degrees: [0, 2, 3, 5, 7, 9, 10]), MusicScale(degrees: [0, 1, 3, 5, 7, 8, 10]), MusicScale(degrees: [0, 2, 4, 6, 7, 9, 11]), MusicScale(degrees: [0, 2, 4, 5, 7, 9, 10]), MusicScale(degrees: [0, 1, 3, 5, 6, 8, 10]), MusicScale(degrees: [0, 2, 4, 7, 9]), MusicScale(degrees: [0, 3, 5, 7, 10]), MusicScale(degrees: [0, 3, 5, 6, 7, 10]), MusicScale(degrees: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]), MusicScale(degrees: [0, 2, 4, 6, 8, 10]), MusicScale(degrees: [0, 2, 3, 5, 6, 8, 9, 11]), MusicScale(degrees: [0, 1, 4, 5, 7, 8, 10]), MusicScale(degrees: [0, 2, 3, 6, 7, 8, 11]), MusicScale(degrees: [0, 1, 5, 7, 10])]  // every scale in Model/Scales.swift
// Never the same chord twice in a column, in every key, scale and optional pair.
for scale in allScales {
    for tonic in 0..<12 {
        for first in Row.optional {
            for second in Row.optional where second != first {
                let g = SurfaceChordTyping.grid(tonic: tonic, rows: [.triad, .seventh, first, second], custom: [], scale: scale)
                for col in 0..<12 {
                    let sets = g.map { Set($0[col].pitches(octave: 3, bass: 0).map { $0 % 12 }) }
                    check(Set(sets.dropFirst(2)).count == 2 && !sets[2...].contains(sets[0]) && !sets[2...].contains(sets[1]),
                          "optional rows differ from triad and seventh (tonic \(tonic) \(first) \(second) col \(col))")
                }
            }
        }
    }
}
// Picking rows.
var picks = SurfaceChordTyping.toggle(.sus, picks: [], oldest: 0, fourRows: false)
check(picks.picks == [.sus], "Sus fills row 3")
picks = SurfaceChordTyping.toggle(.dim, picks: picks.picks, oldest: picks.oldest, fourRows: false)
check(picks.picks == [.dim], "Dim replaces it with three rows")
picks = SurfaceChordTyping.toggle(.dim, picks: picks.picks, oldest: picks.oldest, fourRows: false)
check(picks.picks.isEmpty, "tapping the lit type turns row 3 off")
let four = SurfaceChordTyping.setFourRows(true, picks: [.dim])
check(four == [.dim, .sus], "4 Rows keeps row 3 and fills row 4 with another type")
check(SurfaceChordTyping.setFourRows(true, picks: []) == [.sus, .dim], "4 Rows from nothing shows two different types")
var p = SurfaceChordTyping.toggle(.alt, picks: four, oldest: 0, fourRows: true)
check(p.picks == [.alt, .sus] && p.oldest == 1, "a third type takes the older row; the other stays put")
p = SurfaceChordTyping.toggle(.dim, picks: p.picks, oldest: p.oldest, fourRows: true)
check(p.picks == [.alt, .dim], "the next pick takes the other row")
check(SurfaceChordTyping.picks("sus,sus,dim,alt") == [.sus, .dim], "saved picks never repeat a type")
check(SurfaceChordTyping.setFourRows(false, picks: [.alt, .dim]) == [.alt], "4 Rows off keeps row 3")
// Keyboard mapping.
let suite = "ChordTypingTest." + UUID().uuidString
let prefs = UserDefaults(suiteName: suite)!
defer { prefs.removePersistentDomain(forName: suite) }
check(SurfaceChordTyping.chord(input: "1", bank: 0, projectRoot: 0, defaults: prefs, scale: major)?.shapeID == "maj"
      && SurfaceChordTyping.chord(input: "q", bank: 0, projectRoot: 0, defaults: prefs, scale: major)?.shapeID == "maj7"
      && SurfaceChordTyping.chord(input: "a", bank: 0, projectRoot: 0, defaults: prefs, scale: major) == nil,
      "1 = C, Q = Cmaj7, A silent with no optional row")
prefs.set("sus,dim", forKey: SurfaceChordTyping.picksKey)
check(SurfaceChordTyping.chord(input: "a", bank: 0, projectRoot: 0, defaults: prefs, scale: major)?.shapeID == "sus4",
      "home row plays the optional row")
for tonic in 0..<12 {
    let g = SurfaceChordTyping.grid(tonic: tonic, rows: [.triad, .seventh, .sus], custom: [], scale: minor)
    let mapped = SurfaceChordTyping.keys.prefix(3).enumerated().allSatisfy { row, keys in
        keys.enumerated().allSatisfy { col, input in
            SurfaceChordTyping.chord(input: input, bank: 0, projectRoot: tonic, defaults: prefs, scale: minor) == g[row][col]
        }
    }
    check(mapped, "every typing key plays the strip it is printed on (tonic \(tonic))")
}
check(!SurfaceChordTyping.takes("z", defaults: prefs) && !SurfaceChordTyping.takes("m", defaults: prefs)
      && SurfaceChordTyping.chord(input: "z", bank: 0, projectRoot: 0, defaults: prefs, scale: major) == nil,
      "Z to / keep their own jobs while row 4 is hidden")
prefs.set(true, forKey: SurfaceChordTyping.fourRowsKey)
check(["z", "x", "c", "v", "b", "n", "m", ",", ".", "/"].allSatisfy { SurfaceChordTyping.takes($0, defaults: prefs) },
      "4 Rows puts row 4 on Z to /")
let row4 = SurfaceChordTyping.grid(tonic: 0, rows: [.triad, .seventh, .sus, .dim], custom: [], scale: major)[3]
check(SurfaceChordTyping.keys[3].enumerated().allSatisfy { col, input in
          SurfaceChordTyping.chord(input: input, bank: 0, projectRoot: 0, defaults: prefs, scale: major) == row4[col] },
      "Z to / play the fourth row's strips")
check(SurfaceChordTyping.key(row: 2, column: 11) == "" && SurfaceChordTyping.key(row: 3, column: 10) == ""
      && SurfaceChordTyping.key(row: 3, column: 9) == "/", "strips past the short rows show no key")
prefs.set(false, forKey: SurfaceChordTyping.fourRowsKey)
prefs.set(SurfaceChordLayout.circleOfFifths.rawValue, forKey: "DAWBREAKER.ChordSurface.layout")
prefs.set(8, forKey: "DAWBREAKER.ChordSurface.root")
check(SurfaceChordTyping.chord(input: "7", bank: 0, projectRoot: 2, defaults: prefs, scale: major).map { $0.root % 12 } == 8,
      "fifths layout keeps its fixed centre root")
prefs.set(SurfaceChordLayout.chromatic.rawValue, forKey: "DAWBREAKER.ChordSurface.layout")
check(SurfaceChordTyping.chord(input: "1", bank: 0, projectRoot: 2, defaults: prefs, scale: major).map { $0.root % 12 } == 0,
      "chromatic layout keeps fixed C through B")
prefs.set(try? JSONEncoder().encode([SurfaceChord(root: 5, shapeID: ChordShape.minor7.id)]), forKey: "DAWBREAKER.ChordSurface.custom")
check(SurfaceChordTyping.chord(input: "1", bank: 2, projectRoot: 0, defaults: prefs)?.root == 5
      && SurfaceChordTyping.chord(input: "2", bank: 2, projectRoot: 0, defaults: prefs) == nil
      && SurfaceChordTyping.chord(input: "q", bank: 2, projectRoot: 0, defaults: prefs) == nil,
      "custom bank plays learned chords on the number row only")

// Nitrous mode: exact layout, scale mappings, extensions, inversion and per-source ownership.
precondition(NitrousHarmony.rootKeys == ["5","6","7","8","9","0","-","+"])
precondition(NitrousHarmony.typeKeys == ["q","w","e","r"] && NitrousHarmony.extensionKeys == ["a","s","d","f"])
precondition(NitrousHarmony.quality("q") == .dim && NitrousHarmony.quality("w") == .min && NitrousHarmony.quality("e") == .maj && NitrousHarmony.quality("r") == .sus)
precondition(NitrousHarmony.ext("a") == .sixth && NitrousHarmony.ext("s") == .minorSeventh && NitrousHarmony.ext("d") == .majorSeventh && NitrousHarmony.ext("f") == .ninth)
let nitrousMajor = [0,2,4,5,7,9,11]
let nitrousMinor = [0,2,3,5,7,8,10]
precondition(NitrousHarmony.tonicSlot == 1)
precondition(NitrousHarmony.defaultSplitAt == 4)
let rootSlots = NitrousHarmony.rootKeys.indices
func nitrousRoots(_ scale: [Int], root: Int = 0, locked: Bool = true, split: Bool = false, splitAt: Int = 4) -> [Int] {
    rootSlots.compactMap { NitrousHarmony.rootPitch(slot:$0,octave:4,tonic:root,degrees:scale,locked:locked,split:split,splitAt:splitAt) }
}
precondition(nitrousRoots(nitrousMajor) == [59,60,62,64,65,67,69,71])
precondition(nitrousRoots(nitrousMinor, root: 4) == [62,64,66,67,69,71,72,74])
precondition(nitrousRoots(nitrousMajor, root: 4, locked: false) == [59,60,61,62,63,64,65,66])
precondition(nitrousRoots(nitrousMajor, split: true) == [59,60,62,64,53,55,57,59])
precondition(NitrousHarmony.rootPitch(slot:-1,octave:4,tonic:0,degrees:nitrousMajor,locked:true) == nil)
precondition(NitrousHarmony.rootPitch(slot:8,octave:4,tonic:0,degrees:nitrousMajor,locked:true) == nil)
for (usage, input) in [(34,"5"),(35,"6"),(36,"7"),(37,"8"),(38,"9"),(39,"0"),(45,"-"),(46,"="),(87,"+")] {
    precondition(NitrousHarmony.hardwareInput(usage:usage,input:input) == NitrousHarmony.keyInput(input))
}
precondition(NitrousHarmony.hardwareInput(usage:87,input:nil) == "+")
precondition(NitrousHarmony.hardwareInput(usage:46,input:"+") == "+")
precondition(NitrousHarmony.takes("=") && NitrousHarmony.takes("+"))
for obsolete in ["g","y","h","u","j","k","o","l","p",";","[","'","1","2","3","4"] {
    precondition(!NitrousHarmony.takes(obsolete))
}
func nitrousChord(_ q: NitrousHarmony.Quality?, _ e: Set<NitrousHarmony.Extension>, _ inv: Int = 0, keyMode: Bool = false) -> [Int] {
    NitrousHarmony.chord(root: 60, quality: q, extensions: e, keyMode: keyMode, tonic: 0, degrees: nitrousMajor, inversion: inv)
}
precondition(nitrousChord(.maj,[.majorSeventh]) == [60,64,67,71])
precondition(nitrousChord(.min,[.minorSeventh]) == [60,63,67,70])
precondition(nitrousChord(.min,[.majorSeventh]) == [60,63,67,71])
precondition(nitrousChord(.sus,[.minorSeventh]) == [60,65,67,70])
precondition(nitrousChord(.dim,[.minorSeventh]) == [60,63,66,69])
precondition(nitrousChord(.maj,[.minorSeventh]) == [60,64,67,70])
precondition(nitrousChord(.maj,[.sixth,.minorSeventh,.majorSeventh,.ninth]) == [60,64,67,69,71,74])
precondition(nitrousChord(nil,[.ninth],keyMode:false) == [60])
precondition(nitrousChord(nil,[.majorSeventh],keyMode:true) == [60,64,67,71])
precondition(nitrousChord(.maj,[],1) == [64,67,72])
precondition(nitrousChord(.maj,[],-1) == [55,60,64])
precondition(NitrousHarmony.chord(root: 62, quality: nil, extensions: [], keyMode: true, tonic: 0, degrees: nitrousMajor, inversion: 0) == [62,65,69])
precondition(NitrousHarmony.chord(root: 60, quality: .sus, extensions: [], keyMode: true, tonic: 0, degrees: nitrousMajor, inversion: 0, sus2: true) == [60,62,67])
var nitrousChecks = 0
for scale in [nitrousMajor,nitrousMinor,[0,2,4,7,9],[0,3,5,6,7,10],Array(0..<12)] {
    for octave in -1...7 { for tonic in 0..<12 {
        let roots = rootSlots.compactMap { NitrousHarmony.rootPitch(slot:$0,octave:octave,tonic:tonic,degrees:scale,locked:true) }
        precondition(roots.count == 8 && Set(roots).count == 8 && roots == roots.sorted())
        precondition(roots.allSatisfy { (0...127).contains($0) && scale.contains((($0-tonic)%12+12)%12) })
        precondition(roots[NitrousHarmony.tonicSlot] % 12 == tonic)
        precondition(roots[0] == roots[1] + scale.last! - 12)
        for boundary in 1..<rootSlots.count {
            let split = rootSlots.compactMap { NitrousHarmony.rootPitch(slot:$0,octave:octave,tonic:tonic,degrees:scale,locked:true,split:true,splitAt:boundary) }
            precondition(split.count == 8 && split.allSatisfy { (0...127).contains($0) })
            precondition(split.map { $0 % 12 } == roots.map { $0 % 12 })
        }
        for root in roots { for q in NitrousHarmony.Quality.allCases { for inv in -12...12 {
            let notes = NitrousHarmony.chord(root:root,quality:q,extensions:Set(NitrousHarmony.Extension.allCases),keyMode:true,tonic:tonic,degrees:scale,inversion:inv)
            precondition(notes.allSatisfy { (0...127).contains($0) && scale.contains((($0-tonic)%12+12)%12) } && notes == Array(Set(notes)).sorted())
            nitrousChecks += 1
        }}}
    }}
}
var nitrousHeld = NitrousHeldState()
nitrousHeld.modifier(id:"hid:e",input:"e")
nitrousHeld.modifier(id:"touch:s",input:"s")
nitrousHeld.modifier(id:"hid:e",input:"e") // duplicate UIKit + GameController press
precondition(nitrousHeld.quality == .maj && nitrousHeld.extensions == [.minorSeventh])
nitrousHeld.modifier(id:"hid:w",input:"w")
precondition(nitrousHeld.quality == .min)
precondition(nitrousHeld.release("hid:w").isEmpty && nitrousHeld.quality == .maj)
nitrousHeld.hold(id:"hid:6",input:"6",notes:[60,64,67])
nitrousHeld.hold(id:"touch:9",input:"9",notes:[65,67,72])
precondition(nitrousHeld.newNotes([60,65,71]) == [71])
let moved = nitrousHeld.revoiced(["hid:6":[60,64,67],"touch:9":[65,67,72]], inversion:1)
precondition(moved.pitchCounts[67] == 2 && moved.pitchCounts[60] == nil)
precondition(nitrousHeld.release("hid:6") == [60,64])
precondition(nitrousHeld.release("hid:6").isEmpty)
precondition(nitrousHeld.release("touch:9") == [65,67,72])
precondition(nitrousHeld.clear().isEmpty && nitrousHeld.activeInputs.isEmpty)
print("PASS Nitrous \(nitrousChecks) bounded chord cases, modifier and held-note ownership")
