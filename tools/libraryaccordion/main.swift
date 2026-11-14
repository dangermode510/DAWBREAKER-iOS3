import Foundation
var failures: [String] = []
var count = 0
LibraryAccordionSelfTest.run { ok, message in
    count += 1
    if !ok { failures.append(message) }
}
print("R LIBRARY ACCORDION: \(count - failures.count) of \(count) passed")
for f in failures { print("  FAIL " + f) }
if !failures.isEmpty { exit(1) }
