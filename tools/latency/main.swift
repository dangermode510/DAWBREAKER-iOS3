import Foundation
var fails = 0
SelfTest.latencyRegressions { ok, msg in if !ok { fails += 1 }; print(ok ? "PASS" : "FAIL", msg) }
print(fails == 0 ? "R LATENCY: all passed" : "R LATENCY: \(fails) failed")
exit(fails == 0 ? 0 : 1)
