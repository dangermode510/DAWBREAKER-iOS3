func check(_ value: Bool, _ message: String) {
    if !value { fatalError(message) }
    print("PASS: " + message)
}
let grid = SurfaceChordTyping.grid(tonic: 0, fifths: false, quality: "7", rows: 3, custom: [])
check(grid[0][0].pitches(octave: 3, bass: 0) == [48,52,55,58], "dominant seventh")
check(grid[1][0].pitches(octave: 3, bass: 0) == [48,51,55,58], "minor seventh")
check(grid[2][0].pitches(octave: 3, bass: -12) == [36,48,52,55,59], "major seventh with bass")
let suite = "ChordTypingTest." + UUID().uuidString
let prefs = UserDefaults(suiteName: suite)!
defer { prefs.removePersistentDomain(forName: suite) }
prefs.set("Sus", forKey: "DAWBREAKER.ChordSurface.quality")
prefs.set(6, forKey: "DAWBREAKER.ChordSurface.rows")
for (key, shape) in zip(["q", "a", "1"], [ChordShape.sevenSus4, .sus4, .sus2]) {
    check(SurfaceChordTyping.chord(input: key, bank: 0, projectRoot: 0, defaults: prefs)?.shapeID == shape.id,
          "keyboard row follows active suspended mode")
}
for tonic in 0..<12 {
    for quality in ["Triad", "7", "Sus", "Dim", "Alt"] {
        let rows = SurfaceChordTyping.grid(tonic: tonic, quality: quality, rows: 6, custom: [])
        check(rows.count == 6 && rows.allSatisfy { $0.map(\.root) == (0..<12).map { (tonic + $0) % 12 } }, "all rows retain tonic-relative roots")
    }
}
