// Runs AutoAnalysisSelfTest (Tests/AutoAnalysisSelfTest.swift) outside the app: the rules of
// automatic analysis (content hash, cache index, job order, when splits may run, what a new clip
// does to the song) and scale detection, exactly as the app has them.
import Foundation

var passed = 0, failed = 0
func check(_ ok: Bool, _ message: String) { if ok { passed += 1 } else { failed += 1; print("FAIL: \(message)") } }
AutoAnalysisSelfTest.run(check)
print("autoanalysis: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
