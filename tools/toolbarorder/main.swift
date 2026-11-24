import Foundation
var failures: [String] = []
var count = 0
ToolbarOrderSelfTest.run { ok, message in
    count += 1
    if !ok { failures.append(message) }
}
print("R TOOLBAR ORDER: \(count - failures.count) of \(count) passed")
for f in failures { print("  FAIL " + f) }
if !failures.isEmpty { exit(1) }
