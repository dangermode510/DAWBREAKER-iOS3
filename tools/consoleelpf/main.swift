// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

var failures = 0, passes = 0
ConsoleEKnobTaperSelfTest.run { ok, message in
    if ok { passes += 1 } else { failures += 1; print("FAIL \(message)") }
}
print("Console E knob tapers: \(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
