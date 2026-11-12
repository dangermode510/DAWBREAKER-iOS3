import Foundation
var passed = 0, failed = 0
RetiredModulesSelfTest.run { ok, label in
    if ok { passed += 1 } else { failed += 1; print("FAIL \(label)") }
}
print("retiredmodules: \(passed) passed, \(failed) failed")
if failed > 0 { exit(1) }
