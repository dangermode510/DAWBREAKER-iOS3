// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// Self-tests read what the app made (a session's tracks, a clip's notes, a lane's points).
// When a change makes one of those come out shorter than the check expects, `a[2]` would stop
// the whole app; `a[test: 2]` is nil instead, so the check fails and the report names it.
// Use it for every index into something the code under test produced.
extension Array {
    subscript(test i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
