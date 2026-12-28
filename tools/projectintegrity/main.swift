import Foundation
var fails = 0; var passed = 0
func check(_ ok: Bool, _ label: String) { print((ok ? "PASS " : "FAIL ") + label); if ok { passed += 1 } else { fails += 1 } }
func refuses(_ body: () throws -> Void) -> Bool { do { try body(); return false } catch { return true } }
let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("project-integrity-" + UUID().uuidString, isDirectory: true)
defer { try? fm.removeItem(at: root) }
let store = ProjectStore(root: root)
var a = Project(name:"A",note:"first"); var b = Project(name:"B",note:"other")
try store.save(a); try store.save(b)
let au = store.url(for:a), bu = store.url(for:b)
let oldA = try Data(contentsOf:au), oldB = try Data(contentsOf:bu)
for bad in ["bad\\name","bad\u{1}name",String(repeating:"😀",count:80),"B","b"] {
    check(refuses { _ = try store.rename(au,to:bad) }, "unsafe or conflicting rename refused")
    check((try? Data(contentsOf:au)) == oldA && (try? Data(contentsOf:bu)) == oldB, "original and other tape unchanged")
}
var collision = a; collision.name = "B"
check(refuses { try store.save(collision) } && (try? Data(contentsOf:bu)) == oldB, "direct save cannot clobber another ID")
let new = try store.rename(au,to:"New")
check(!fm.fileExists(atPath:au.path) && (try? store.load(new))?.name == "New", "rename publishes complete file")
let cap = try store.rename(new,to:"NEW")
check(!fm.fileExists(atPath:new.path) && (try? store.load(cap))?.id == a.id, "case-only rename survives")
let undo = try store.rename(cap,to:"A")
check((try? store.load(undo))?.id == a.id, "reverse rename preserves identity")
a.note = "queued old"
store.writeAutosave(a)
a.note = "new explicit"
try store.save(a)
check((try? store.loadLatest(au))?.note == "new explicit" && !fm.fileExists(atPath:store.autosaveURL(for:a.id).path), "queued older autosave cannot win after explicit save")
a.note = "newer recovery"
var wrote = false
store.writeAutosave(a,wait:true) { result in if case .success = result { wrote = true } }
check(wrote && (try? store.loadLatest(au))?.note == "newer recovery", "newer successful autosave remains recoverable")
try fm.removeItem(at:store.autosaveFolder)
try Data("blocked".utf8).write(to:store.autosaveFolder)
var failed = false
store.writeAutosave(a,wait:true) { result in if case .failure = result { failed = true } }
check(failed, "autosave forced disk failure reaches caller")
check(ProjectIntegrity.validTiming(tempo:120,metre:TimeSignature(beatsPerBar:16,beatUnit:8)), "long valid meter supported")
check(!ProjectIntegrity.validTiming(tempo:120,metre:TimeSignature(beatsPerBar:Int.max,beatUnit:4)), "malicious huge meter rejected")
check(!ProjectIntegrity.validTiming(tempo:1e30,metre:TimeSignature()), "malicious tempo rejected")
check(SongEnd.beats(bars:9999,beatsPerBar:Int.max).isFinite && SongEnd.grown(bars:128,toCover:1e30,beatsPerBar:4) == 9999, "song end overflow and conversion safe")
let track = Track(regions:[Region(startBeats:159980,lengthBeats:4)])
let clip = AudioClip()
func invalid(_ tracks:[Track], _ clips:[AudioClip], _ transport:TransportState = TransportState()) -> Bool { ProjectIntegrity.problem(tempo:120,metre:TimeSignature(beatsPerBar:16),channels:tracks,transport:transport,audioClips:clips) != nil }
check(!invalid([track],[clip]),"legitimate maximum-length song accepted")
check(invalid([track],[clip,clip]),"duplicate audio identity refused")
check(invalid([track,track],[clip]),"duplicate track identity refused")
check(invalid([Track(regions:[Region(startBeats:1e30)])],[clip]),"giant finite region rejected")
check(invalid([Track(regions:[Region(offsetBeats:1e30)])],[clip]),"giant finite offset rejected")
check(invalid([track],[clip],TransportState(loopEndBeats:1e30)),"giant finite cycle rejected")
check(invalid([track],[AudioClip(sampleRate:0)]),"zero media sample rate rejected")
check(!ProjectIntegrity.validView(ProjectViewState(playheadBeats:1e30)),"unsafe recalled playhead rejected")
print("project integrity: \(passed) passed, \(fails) failed")
if fails > 0 { exit(1) }
