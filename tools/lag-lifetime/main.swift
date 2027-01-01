// DAWBREAKER: portable regression for live telemetry identity churn and serial file reads.
import Foundation

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    guard condition() else { print("FAIL: \(label)"); exit(1) }
    passed += 1
}

final class ProbeMeter {
    var reading = 0
}

// Identical current channel identities must retain their values across graph rebuilds.
// Deleted tracks/FX never contribute a stale sample to the next screen tick.
let master = UUID()
var channels: [UUID: ChannelTelemetry] = [master: ChannelTelemetry()]
var modules: [UUID: ModuleTelemetry] = [:]
var channelCache = MeterObjectCache<ProbeMeter>()
var moduleCache = MeterObjectCache<ProbeMeter>()
let masterMeter = channelCache.value(master, retaining: true) { ProbeMeter() }
masterMeter.reading = 7
var liveModule: ProbeMeter? = nil
let savedModule = UUID()
for generation in 1...2_000 {
    let track = UUID(), plugin = UUID()
    let identities = TelemetryIdentity(generation: generation, channels: [master, track], modules: [savedModule, plugin])
    channels[track] = ChannelTelemetry(peakLeft: 1, active: true)
    modules[plugin] = ModuleTelemetry(peakLeft: 1)
    TelemetryIdentity.retain(&channels, ids: identities.channels)
    TelemetryIdentity.retain(&modules, ids: identities.modules)
    channelCache.prune(retaining: identities.channels)
    moduleCache.prune(retaining: [])
    _ = channelCache.value(track, retaining: true) { ProbeMeter() }
    if generation == 1 { liveModule = moduleCache.value(savedModule, retaining: false) { ProbeMeter() }; liveModule?.reading = 9 }
    _ = moduleCache.value(plugin, retaining: false) { ProbeMeter() } // a face was opened then closed
    check(channels.count == 2 && channels[master] != nil, "only current channel samples")
    check(modules.count == 1 && modules[plugin] != nil, "only current module samples")
    check(channelCache.retainedCount == 2 && channelCache.identityCount <= 2, "bounded live channel histories")
    check(channelCache.value(master, retaining: true) { ProbeMeter() } === masterMeter, "retained master meter identity")
    check(masterMeter.reading == 7, "channel peak history survives rebuilds")
    var count = 0
    moduleCache.forEachLive { id, meter in count += 1; check(id == savedModule && meter.reading == 9, "only view-owned module meter") }
    check(count == 1 && moduleCache.retainedCount == 0 && moduleCache.identityCount <= 2, "hidden module cache does not grow")
}
liveModule = nil
moduleCache.prune(retaining: [])
var hiddenWork = 0
moduleCache.forEachLive { _, _ in hiddenWork += 1 }
check(hiddenWork == 0 && moduleCache.identityCount == 0, "closing last face leaves no visual module work")
let restoredID = UUID()
let stillWatching = channelCache.value(restoredID, retaining: true) { ProbeMeter() }
channelCache.prune(retaining: [master])
check(channelCache.value(restoredID, retaining: true) { ProbeMeter() } === stillWatching, "view's meter identity survives graph undo")

// Single-flight actual scheduler: deduplicate, preserve queue order, reject closed
// folders and stale refreshes, retry after a provider error.
var plan = LibraryListingPlan<String, [String]>()
let one = plan.submit([("a", "A"), ("a", "A"), ("b", "B")], generation: 1)!
check(one.key == "a" && one.request == "A", "first open folder")
check(plan.submit([("a", "A"), ("b", "B")], generation: 1) == nil, "no duplicate in-flight job")
check(plan.next() == nil, "at most one read")
check(plan.submit([("b", "B")], generation: 1) == nil, "closing active folder does not start concurrent job")
check(!plan.finish(one, value: ["stale"]), "closed folder cannot publish")
let two = plan.next()!
check(two.key == "b", "latest wanted folder is next")
check(plan.submit([("b", "new B"), ("c", "C")], generation: 2) == nil, "refresh waits for current provider read")
check(!plan.finish(two, value: ["old B"]), "stale generation rejected")
let three = plan.next()!
check(three.key == "b" && three.request == "new B" && three.generation == 2, "new generation gets new request")
check(!plan.finish(two, value: ["duplicate response"]), "an old callback cannot clear current flight")
check(plan.next() == nil, "current job still protected")
check(plan.finish(three, value: ["new B contents"]), "matching result accepted")
check(plan.value("b", generation: 1) == nil && plan.value("b", generation: 2) == ["new B contents"], "generation-scoped cache")
let four = plan.next()!
check(four.key == "c", "pending order maintained")
check(plan.finish(four, value: []), "empty result is cacheable")
check(plan.next() == nil, "completed jobs never repeat")
plan.invalidate("c")
let retry = plan.submit([("c", "C")], generation: 2)!
check(retry.key == "c" && retry.serial != four.serial, "retry reads exactly once")
check(plan.finish(retry, value: ["reloaded"]), "new result replaces old")
check(plan.next() == nil, "retry settles")

// A real directory listing: one sorted read yields folders and supported direct
// audio files; hidden/non-audio files ignored, empty distinct from missing.
let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: root) }
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
for name in ["Zulu", "alpha", "folder.wav"] {
    try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: false)
}
for name in ["Zebra.wav", "alpine.MP3", "bass.wav", ".hidden.wav", "notes.txt"] {
    try Data([0]).write(to: root.appendingPathComponent(name))
}
let supported: Set<String> = ["wav", "mp3"]
let entries = try LibraryFolderEntries.read(root, audioExtensions: supported)
check(entries.folders.map(\.lastPathComponent) == ["alpha", "folder.wav", "Zulu"], "sorted folders, directory with audio suffix still a folder")
check(entries.files.map(\.lastPathComponent) == ["alpine.MP3", "bass.wav", "Zebra.wav"], "case insensitive audio extension and sorted names")
let empty = try LibraryFolderEntries.read(root.appendingPathComponent("alpha"), audioExtensions: supported)
check(empty.files.isEmpty && empty.folders.isEmpty, "truly empty listing")
do {
    _ = try LibraryFolderEntries.read(root.appendingPathComponent("removed"), audioExtensions: supported)
    check(false, "missing file provider path cannot look like an empty folder")
} catch { check(true, "missing path reports failure") }

print("R LAG LIFETIME: \(passed) checks passed; 2,000 graph changes, serial folder reads, real directory fixture")
