import Foundation
var fails = 0; var passed = 0
func check(_ ok: Bool, _ label: String) { print((ok ? "PASS " : "FAIL ") + label); if ok { passed += 1 } else { fails += 1 } }
func refuses(_ body: () throws -> Void) -> Bool { do { try body(); return false } catch { return true } }
let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("project-integrity-" + UUID().uuidString, isDirectory: true)
defer { try? fm.removeItem(at: root) }
let store = ProjectStore(root: root)
// Save through a trusted ancestor alias (not a direct symlink to the selected root).
// Exercise the actual lifted ProjectStore first-write and replacement, not just a path predicate.
let pathParent = root.appendingPathComponent("ActualParent", isDirectory: true)
let pathChild = pathParent.appendingPathComponent("Child", isDirectory: true)
try fm.createDirectory(at: pathChild, withIntermediateDirectories: true)
let alias = root.appendingPathComponent("AncestorAlias", isDirectory: true)
try fm.createSymbolicLink(at: alias, withDestinationURL: pathParent)
let aliasRoot = alias.appendingPathComponent("Child", isDirectory: true)
let aliasStore = ProjectStore(root: aliasRoot)
var aliasTape = Project(name:"Alias First Write",note:"first")
try aliasStore.save(aliasTape)
check((try? aliasStore.load(aliasStore.url(for:aliasTape)))?.note == "first", "first save through trusted ancestor alias")
aliasTape.note = "replaced"; try aliasStore.save(aliasTape)
check((try? Data(contentsOf:pathChild.appendingPathComponent("Alias First Write.dawbreaker"))) == (try? Data(contentsOf:aliasStore.url(for:aliasTape))) && (try? aliasStore.load(aliasStore.url(for:aliasTape)))?.note == "replaced", "replacement through alias stays on same real file")
// Force different URL spellings rather than relying on Foundation's Linux listing.
let realAliasTape = pathChild.appendingPathComponent("Alias First Write.dawbreaker")
check(ProjectStore.sameTapeLocation(aliasStore.url(for: aliasTape), realAliasTape), "same tape across trusted ancestor spelling")
let aliasOpened = try aliasStore.loadLatest(realAliasTape)
check(aliasOpened.id == aliasTape.id && aliasOpened.name == aliasTape.name, "alias-open keeps original name and ID")
let crossAliasLegacy = aliasRoot.appendingPathComponent("Legacy Alias.dawbreaker")
let physicalLegacy = pathChild.appendingPathComponent("Legacy Alias.dawbreaker")
try Data(#"{"name":"Legacy Alias","note":"old"}"#.utf8).write(to: crossAliasLegacy)
var legacyAliasSong = try aliasStore.loadLatest(physicalLegacy)
let legacyAliasID = legacyAliasSong.id
check(legacyAliasID == (try aliasStore.load(crossAliasLegacy)).id, "legacy identity uses one managed spelling")
legacyAliasSong.note = "new edit"
try aliasStore.save(legacyAliasSong)
check((try aliasStore.load(physicalLegacy)).id == legacyAliasID, "legacy alias saves back without false ID conflict")
let hardLink = aliasRoot.appendingPathComponent("Different Name.dawbreaker")
try fm.linkItem(at: realAliasTape, to: hardLink)
check(!ProjectStore.sameTapeLocation(realAliasTape, hardLink), "different leaf hard link not a same tape")
check(refuses { _ = try aliasStore.loadLatest(hardLink) }, "different leaf hard link cannot claim original project ID")
try fm.removeItem(at: hardLink)
// Case-insensitive file systems already resolve this name; only case-sensitive
// systems can actually have two distinct directory entries for the same inode.
let caseHardLink = aliasRoot.appendingPathComponent("ALIAS FIRST WRITE.dawbreaker")
if !fm.fileExists(atPath: caseHardLink.path) {
    try fm.linkItem(at: realAliasTape, to: caseHardLink)
    check(refuses { _ = try aliasStore.loadLatest(caseHardLink) }, "case-only hard link with two entries cannot claim original")
    try fm.removeItem(at: caseHardLink)
}
let outside = root.appendingPathComponent("OtherLocation", isDirectory: true)
try fm.createDirectory(at: outside, withIntermediateDirectories: true)
let outsideHardLink = outside.appendingPathComponent(realAliasTape.lastPathComponent)
try fm.linkItem(at: realAliasTape, to: outsideHardLink)
check(!ProjectStore.sameTapeLocation(realAliasTape, outsideHardLink), "same leaf outside parent hard link not same tape")
check(refuses { _ = try aliasStore.loadLatest(outsideHardLink) }, "outside hard link cannot claim original project ID")
let symlinkFolder = root.appendingPathComponent("Symlinks", isDirectory: true)
try fm.createDirectory(at: symlinkFolder, withIntermediateDirectories: true)
let linked = symlinkFolder.appendingPathComponent(realAliasTape.lastPathComponent)
try fm.createSymbolicLink(at: linked, withDestinationURL: realAliasTape)
check(!ProjectStore.sameTapeLocation(realAliasTape, linked), "final symlink never identifies same tape")
check(ImportLimits.Refused(reason: "ANOTHER PROJECT HAS THAT NAME").localizedDescription == "ANOTHER PROJECT HAS THAT NAME", "real refusal surfaces human-readable reason")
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
var safeCopy = collision
safeCopy.id = UUID()
safeCopy.name = "Recovery 1230"
try store.save(safeCopy)
safeCopy.note = "continued work"
try store.save(safeCopy)
let recoveredNote = try store.loadLatest(store.url(for: safeCopy)).note
let unchangedB = try Data(contentsOf: bu), unchangedA = try Data(contentsOf: au)
check(recoveredNote == "continued work" && unchangedB == oldB && unchangedA == oldA,
      "Save As recovery allows repeated saves, preserves original and unrelated tape")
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
try fm.removeItem(at: store.autosaveFolder)
try fm.createDirectory(at: store.autosaveFolder, withIntermediateDirectories: true)
check(ProjectIntegrity.validTiming(tempo:120,metre:TimeSignature(beatsPerBar:16,beatUnit:8)), "long valid meter supported")
check(!ProjectIntegrity.validTiming(tempo:120,metre:TimeSignature(beatsPerBar:Int.max,beatUnit:4)), "malicious huge meter rejected")
check(!ProjectIntegrity.validTiming(tempo:1e30,metre:TimeSignature()), "malicious tempo rejected")
check(SongEnd.beats(bars:9999,beatsPerBar:Int.max).isFinite && SongEnd.grown(bars:128,toCover:1e30,beatsPerBar:4) == 9999, "song end overflow and conversion safe")
let external = store.url(forName:"External Copy")
try fm.copyItem(at:au,to:external)
check(refuses { _ = try store.loadLatest(external) }, "external duplicate with original UUID is refused before opening")
try fm.removeItem(at:external)
try fm.moveItem(at:au,to:external)
check((try? store.loadLatest(external))?.name == "External Copy", "external rename retains actual filename rather than original destination")
try fm.moveItem(at:external,to:au)
let legacy = store.url(forName: "Legacy")
let legacyBytes = Data(#"{"name":"Legacy","note":"old tape"}"#.utf8)
try legacyBytes.write(to: legacy)
var oldLegacy = try store.load(legacy)
let otherLegacy = store.url(forName: "Legacy Copy")
try legacyBytes.write(to: otherLegacy)
check(oldLegacy.id == (try? store.load(legacy))?.id && oldLegacy.id != (try? store.load(otherLegacy))?.id,
      "legacy missing-ID identity stable for exact file and distinct for copied path")
let originalLegacyID = oldLegacy.id
oldLegacy.note = "saved without replacing an unrelated tape"
try store.save(oldLegacy)
check((try? store.load(legacy))?.id == originalLegacyID, "legacy first save persists derived identity")
try legacyBytes.write(to: legacy)
let old = try store.load(legacy)
try Data(#"{"name":"Legacy","note":"foreign edit"}"#.utf8).write(to: legacy)
check(refuses { try store.save(old) }, "different bytes at same legacy path cannot claim loaded identity")
let damaged = store.url(forName: "Damaged")
var restored = Project(name:"Damaged",note:"recovered")
try Data("bad old file".utf8).write(to: damaged)
store.allowRecoveredSave(restored,at:damaged)
try Data("foreign change".utf8).write(to: damaged)
check(refuses { try store.save(restored) }, "backup recovery permit cannot overwrite changed bytes")
store.allowRecoveredSave(restored,at:damaged)
try store.save(restored)
check((try? store.load(damaged))?.id == restored.id, "verified damaged-file backup recovery is saved")
let interrupted = root.appendingPathComponent(".interrupted.rename-backup")
let original = Project(name:"Interrupted",note:"intact old tape")
try JSONEncoder().encode(original).write(to: interrupted)
let reopenedStore = ProjectStore(root:root)
check((try? reopenedStore.load(reopenedStore.url(for:original)))?.id == original.id && !fm.fileExists(atPath:interrupted.path),
      "interrupted case-only rename restores intact source at startup")
let completedRename = Project(name:"Already Published",note:"new tape")
try reopenedStore.save(completedRename)
var beforeRename = completedRename; beforeRename.name = "Before Rename"
let recoveredOriginal = root.appendingPathComponent(".already-published.rename-backup")
try JSONEncoder().encode(beforeRename).write(to:recoveredOriginal)
let restoredStore = ProjectStore(root:root)
check(!fm.fileExists(atPath:restoredStore.url(for:beforeRename).path) && fm.fileExists(atPath:recoveredOriginal.path),
      "startup never restores duplicate visible tape after successful rename")
let track = Track(regions:[Region(startBeats:159980,lengthBeats:4)])
let clip = AudioClip()
func invalid(_ tracks:[Track], _ clips:[AudioClip], _ transport:TransportState = TransportState()) -> Bool { ProjectIntegrity.problem(tempo:120,metre:TimeSignature(beatsPerBar:16),channels:tracks,transport:transport,audioClips:clips) != nil }
check(!invalid([track],[clip]),"legitimate maximum-length song accepted")
let nativeOn = UMPVoice(word0: 0x41933c01, word1: 0xFEDC1234)!
let nativeOff = nativeOn.noteOff(velocity: 0x4321)
let nativeBend = UMPVoice(word0: 0x41633c00, word1: 0xFEDCBA98)!
let nativeAssignable = UMPVoice(word0: 0x41133cff, word1: UInt32.max)!
var nativeNote = MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1, velocity: Int(nativeOn.projection.2))
nativeNote.setRecordedVoice(on: nativeOn, off: nativeOff)
let nativeControls = [MidiControl.from(voice: nativeBend, beat: 0.25)!, MidiControl.from(voice: nativeAssignable, beat: 0.5)!]
let nativeRegion = Region(notes:[nativeNote], controls:nativeControls, midiTakes:[MidiRegionTake(notes:[nativeNote],controls:nativeControls)])
check(!invalid([Track(regions:[nativeRegion])], [clip]), "real project validator accepts 16-bit native notes and 32-bit per-note controls in region and take")
let shortOpen = MIDIRecordOpen(pitch: 60, beat: 15.999, velocity: Int(nativeOn.projection.2), channel: nativeOn.channel, voice: nativeOn)
let shortBounds = shortOpen.completedBounds(quantizedStart: shortOpen.beat, rawEnd: 16, cycleEnd: 16, forcedBoundary: true)
var short = MidiNote(pitch: shortOpen.pitch, startBeats: shortBounds.start, lengthBeats: shortBounds.end - shortBounds.start, velocity: shortOpen.velocity)
short.setRecordedVoice(on: nativeOn, off: nativeOff)
let edgeRegion = Region(startBeats:0,lengthBeats:16,notes:[short])
check(!invalid([Track(regions:[edgeRegion])],[]), "validator accepts exact sub-minimum recorded note at cycle end")
let edgePath = root.appendingPathComponent("cycle-edge-note.json")
try JSONEncoder().encode(short).write(to: edgePath)
let edgeOpened = try JSONDecoder().decode(MidiNote.self, from: Data(contentsOf:edgePath))
check(edgeOpened == short, "cycle edge short note survives JSON disk roundtrip with exact onset, duration and native words")

var malformedControl = nativeControls[0]; malformedControl.umpWord1 = nil
check(invalid([Track(regions:[Region(controls:[malformedControl])])],[clip]), "incomplete native control payload cannot bypass legacy value range")
malformedControl = nativeControls[1]; malformedControl.controller = Int.max
check(invalid([Track(regions:[Region(controls:[malformedControl])])],[clip]), "native mismatched controller identity rejected")
var malformedNote = nativeNote; malformedNote.midi2OffWord0 = nativeOff.withGroup(2).word0
check(invalid([Track(regions:[Region(notes:[malformedNote])])],[clip]), "native mismatched note release rejected before rendering")
let legacyControl = MidiControl(beat:0,controller:130,value:127)
check(invalid([Track(regions:[Region(controls:[legacyControl])])],[clip]), "legacy controller range remains unchanged")

check(invalid([track],[clip,clip]),"duplicate audio identity refused")
check(invalid([track,track],[clip]),"duplicate track identity refused")
let duplicateRegion = Region()
check(invalid([Track(regions:[duplicateRegion]), Track(regions:[duplicateRegion])],[clip]),"duplicate region identity across distinct tracks refused")
check(invalid([Track(regions:[duplicateRegion, duplicateRegion])],[clip]),"duplicate region identity within one track refused")
check(!invalid([Track(regions:[Region()]), Track(regions:[Region()])],[clip]),"distinct regions on distinct tracks accepted")
check(invalid([Track(regions:[Region(audioLoopAnchorBeats:1e300)])],[clip]),"giant finite explicit audio loop anchor rejected")
check(invalid([Track(regions:[Region(audioLoopAnchorBeats:-1e300)])],[clip]),"giant finite negative explicit audio loop anchor rejected")
check(invalid([Track(regions:[Region(audioLoopAnchorBeats:Double.nan)])],[clip]),"nonfinite explicit audio loop anchor rejected")
check(!invalid([Track(regions:[Region(audioLoopAnchorBeats:-2)])],[clip]),"valid negative reverse-loop anchor accepted")
check(!invalid([Track(regions:[Region(audioLoopAnchorBeats:512)])],[clip]),"valid explicit trimmed-loop anchor accepted")
check(invalid([Track(regions:[Region(startBeats:1e30)])],[clip]),"giant finite region rejected")
check(invalid([Track(regions:[Region(offsetBeats:1e30)])],[clip]),"giant finite offset rejected")
check(invalid([track],[clip],TransportState(loopEndBeats:1e30)),"giant finite cycle rejected")
check(invalid([track],[AudioClip(sampleRate:0)]),"zero media sample rate rejected")
check(invalid([Track(faderDecibels:1e30)],[clip]),"unbounded fader gain rejected")
check(invalid([Track(automation:[Lane(target:.send(Int.max))])],[clip]),"unsafe send index rejected")
check(invalid([Track(automation:[Lane(points:[AutomationPoint(value:1e30)])])],[clip]),"unsafe automation gain rejected")
check(invalid([track],[AudioClip(noteTune:NoteTuneDoc(hop:1e-30))]), "unsafe NoteTune hop rejected")
check(invalid([track],[AudioClip(noteTune:NoteTuneDoc(notes:[TunedNote(stretch:1e30)]))]), "unsafe NoteTune stretch rejected")
check(!invalid([track],[AudioClip(noteTune:NoteTuneDoc(notes:[TunedNote()]))]), "valid NoteTune metadata accepted")
check(!ProjectIntegrity.validView(ProjectViewState(playheadBeats:1e30)),"unsafe recalled playhead rejected")
print("project integrity: \(passed) passed, \(fails) failed")
if fails > 0 { exit(1) }
