import Foundation

var passed = 0, failed = 0
func check(_ ok: Bool, _ label: String) {
    print((ok ? "PASS " : "FAIL ") + label)
    if ok { passed += 1 } else { failed += 1 }
}
let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("registry-race-" + UUID().uuidString, isDirectory: true)
try fm.createDirectory(at: root, withIntermediateDirectories: false)
defer { try? fm.removeItem(at: root) }
let id = UUID(), name = SampleReferenceRules.referenceFileName(id: id, pathExtension: "wav")
let storeURL = root.appendingPathComponent("references.json")
let missing = ClipSource(path: root.appendingPathComponent("missing.wav").path)
let staleURL = root.appendingPathComponent("stale-open.wav"), newURL = root.appendingPathComponent("newer.wav")
try Data([1]).write(to: staleURL); try Data([2]).write(to: newURL)
let stale = ClipSource(path: staleURL.path), newer = ClipSource(path: newURL.path)
try JSONEncoder().encode([id.uuidString: missing]).write(to: storeURL)
let registry = SampleReferences(storeURL: storeURL)
let initialDone = DispatchSemaphore(value: 0)
DispatchQueue.global().async { _ = registry.url(forFileName: name); initialDone.signal() }
check(initialDone.wait(timeout: .now() + 2) == .success && registry.isOffline(name), "actual registry marks unreachable source offline")
check(registry.relink([(id, staleURL, stale)], expected: [id: stale]) == 0 && registry.isOffline(name), "actual registry rejects a different expected source")

// This old resolution starts while the source is offline. Block only the external resolver,
// install a newer relink in the actual registry, then return the stale refreshed bookmark.
let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), finished = DispatchSemaphore(value: 0)
ClipLocator.openHook = { source in
    started.signal()
    guard release.wait(timeout: .now() + 2) == .success else { return nil }
    return ClipLocator.Opened(url: staleURL, source: stale, close: {})
}
let workerResult = NSLock()
var oldCallerURL: URL?
DispatchQueue.global().async {
    let url = registry.url(forFileName: name)
    workerResult.lock(); oldCallerURL = url; workerResult.unlock()
    finished.signal()
}
let resolverStarted = started.wait(timeout: .now() + 2) == .success
check(resolverStarted, "old bookmark resolution actually entered blocked worker")
check(registry.relink([(id, newURL, newer)], expected: [id: missing]) == 1, "matching offline source commits the newer relink")
release.signal()
check(finished.wait(timeout: .now() + 2) == .success, "old resolver actually finished after the newer commit")
workerResult.lock(); let observed = oldCallerURL; workerResult.unlock()
check(observed == newURL && registry.url(forFileName: name) == newURL && registry.source(forFileName: name) == newer && !registry.isOffline(name),
      "late old resolver cannot publish stale bookmark, held URL or offline state")
check(registry.relink([(id, staleURL, stale)], expected: [id: missing]) == 0 && registry.source(forFileName: name) == newer,
      "old folder scan cannot overwrite newer online relink")
FileLoading.queue.sync(flags: .barrier) {}
let recalled = SampleReferences(storeURL: storeURL)
check(recalled.source(forFileName: name) == newer, "serialized registry file retains newest source after old worker finishes")
check((try? Data(contentsOf: newURL)) == Data([2]) && (try? Data(contentsOf: staleURL)) == Data([1]), "neither actual source file altered")
ClipLocator.openHook = nil
print("sample registry race: \(passed) passed, \(failed) failed")
if failed != 0 { exit(1) }
