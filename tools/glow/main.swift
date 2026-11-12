import Foundation
var passed = 0, failed: [String] = []
GlowAudioSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("glow: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
