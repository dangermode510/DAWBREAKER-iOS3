import Foundation
var checks = 0
func check(_ value: @autoclosure () -> Bool, _ label: String) {
    checks += 1
    if !value() { fatalError("security regression: " + label) }
}
let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
defer { try? fm.removeItem(at: root) }
try fm.createDirectory(at: root, withIntermediateDirectories: true)
let store = try ProjectStore(root.appendingPathComponent("Local", isDirectory: true))
let secret = root.appendingPathComponent("private.wav")
let sentinel = Data("SYNTHETIC PRIVATE SENTINEL".utf8)
try sentinel.write(to: secret)
let literal = "quote';-- Ω.wav"
try Data([1,2,3]).write(to: store.audioFolder.appendingPathComponent(literal))
try fm.createSymbolicLink(at: store.audioFolder.appendingPathComponent("link.wav"), withDestinationURL: secret)
try fm.createSymbolicLink(at: store.audioFolder.appendingPathComponent("dangling.wav"), withDestinationURL: root.appendingPathComponent("does-not-exist"))
try fm.createSymbolicLink(at: store.audioFolder.appendingPathComponent("outside"), withDestinationURL: root)
for bad in ["../private.wav","/private.wav","a/../private.wav","a\\private.wav","a\u{0}.wav","","..",".","link.wav","dangling.wav","outside/private.wav"] {
    check(InputPath.inside(store.audioFolder,bad,nested:true,media:true) == nil,bad)
}
check(InputPath.inside(store.audioFolder,"dangling.wav",media:true,existing:false) == nil,"dangling write")
check(InputPath.inside(store.audioFolder,"new.wav",media:true,existing:false) != nil,"new destination")
// The trusted root may live beneath a system/ancestor alias (Apple's /private/var).
// Its own path must not be a symlink and untrusted component links stay forbidden.
let realParent = root.appendingPathComponent("ActualParent", isDirectory: true)
let realChild = realParent.appendingPathComponent("Child", isDirectory: true)
try fm.createDirectory(at: realChild, withIntermediateDirectories: true)
let parentAlias = root.appendingPathComponent("ParentAlias", isDirectory: true)
try fm.createSymbolicLink(at: parentAlias, withDestinationURL: realParent)
let childViaAlias = parentAlias.appendingPathComponent("Child", isDirectory: true)
let newViaAlias = InputPath.inside(childViaAlias, "new.wav", media: true, existing: false)
check(newViaAlias != nil, "new leaf under a trusted ancestor alias")
// Deterministically model Foundation's documented spelling discrepancy: assume every
// existing path resolves normally, while any absent path would gain a /private prefix.
// A missing leaf must never reach that resolver; the existing parent is the authority.
var missingCanonicalCalls = 0
let simulated = InputPath.resolveInside(childViaAlias, "simulated.wav", media: true, existing: false, canonicalPath: { url in
    if !fm.fileExists(atPath: url.path) {
        missingCanonicalCalls += 1
        return "/private" + url.standardizedFileURL.path
    }
    return url.resolvingSymlinksInPath().standardizedFileURL.path
})
check(simulated != nil && missingCanonicalCalls == 0, "Apple absent-leaf /private alias mismatch cannot reject a valid first write")
if let newViaAlias {
    try Data([3]).write(to: newViaAlias)
    check(InputPath.inside(childViaAlias, "new.wav", media: true) != nil, "same existing leaf under trusted ancestor alias")
}
check(InputPath.inside(parentAlias, "Child/new.wav", nested: true, media: true) == nil, "direct symbolic root rejected")
try fm.createSymbolicLink(at: childViaAlias.appendingPathComponent("escape.wav"), withDestinationURL: secret)
try fm.createSymbolicLink(at: childViaAlias.appendingPathComponent("dangling.wav"), withDestinationURL: root.appendingPathComponent("never.wav"))
check(InputPath.inside(childViaAlias, "escape.wav", media: true, existing: false) == nil, "ancestor alias cannot permit a final escaping link")
check(InputPath.inside(childViaAlias, "dangling.wav", media: true, existing: false) == nil, "ancestor alias cannot permit a dangling link")
check(InputPath.inside(store.audioFolder,literal,media:true) != nil,"literal Unicode punctuation")
for ext in ["ogg","opus","alac","bwf","m4r"] { check(InputPath.mediaLeaf("sound." + ext),"supported media format " + ext) }
let package = root.appendingPathComponent("Package",isDirectory:true)
let packAudio = package.appendingPathComponent("Audio",isDirectory:true)
try fm.createDirectory(at:packAudio,withIntermediateDirectories:true)
try Data([4,5,6]).write(to:packAudio.appendingPathComponent(literal))
try sentinel.write(to:packAudio.appendingPathComponent("not-referenced.wav"))
try fm.createSymbolicLink(at:packAudio.appendingPathComponent("link.wav"),withDestinationURL:secret)
let original = store.documents.appendingPathComponent("Song.dawbreaker")
try sentinel.write(to:original)
let sampler = Data(#"{"sampleFile":"quote';-- Ω.wav","sampleName":"not-referenced.wav"}"#.utf8)
let imported = Project(name:"Song",audioClips:[AudioClip(fileName:literal),AudioClip(fileName:"../private.wav"),AudioClip(fileName:"link.wav"),AudioClip(fileName:literal,source:ClipSource(path:secret.path,bookmark:sentinel))],tracks:[Track(instrument:InstrumentSlot(source:PluginSource(internalTypeID:"danger.quicksampler"),auState:sampler))])
try JSONEncoder().encode(imported).write(to:package.appendingPathComponent("foreign.dawbreaker"))
let target = try store.importProject(from:package)
let local = try store.load(target)
check(target.lastPathComponent == "Song 2.dawbreaker","same-name project collision")
check((try! Data(contentsOf:original)) == sentinel,"existing project untouched")
check(local.id != imported.id,"fresh imported project identity")
check(local.audioClips[0].source == nil && local.audioClips[0].fileName != literal,"fresh audio name")
check((try! Data(contentsOf:store.audioFolder.appendingPathComponent(local.audioClips[0].fileName))) == Data([4,5,6]),"only packaged audio copied")
check((try! Data(contentsOf:store.audioFolder.appendingPathComponent(literal))) == Data([1,2,3]),"existing audio untouched")
for c in local.audioClips.dropFirst() { check(c.source != nil && c.source?.bookmark == nil && !c.source!.path.contains("/"),"foreign bookmark/path offline") }
check(!fm.fileExists(atPath:store.audioFolder.appendingPathComponent("not-referenced.wav").path),"untyped filename not copied")
check(ProjectPackage.mediaNames(typeID:"danger.quicksampler",state:local.tracks[0].instrument!.auState) == [local.audioClips[0].fileName],"typed sampler remap")
let strictPackage = root.appendingPathComponent("Strict", isDirectory: true)
let strictAudio = strictPackage.appendingPathComponent("Audio", isDirectory: true)
try fm.createDirectory(at: strictAudio, withIntermediateDirectories: true)
try Data([10,11]).write(to: strictAudio.appendingPathComponent("exists.wav"))
let strictProject = Project(name: "Strict New", audioClips: [AudioClip(fileName:"exists.wav"), AudioClip(fileName:"absent.wav")])
try JSONEncoder().encode(strictProject).write(to: strictPackage.appendingPathComponent("Strict.dawbreaker"))
let strictBefore = try fm.contentsOfDirectory(atPath: store.audioFolder.path).sorted()
do { _ = try store.importProject(from: strictPackage, requireAllPackageMedia: true); check(false,"strict imports reject missing staged audio") }
catch { check(true,"strict imports reject missing staged audio") }
check((try? fm.contentsOfDirectory(atPath: store.audioFolder.path).sorted()) == strictBefore, "strict import rolls back copied assets")
check(!fm.fileExists(atPath: store.url(for: strictProject).path), "strict import never publishes a partial tape")
let qsource = PluginSource(internalTypeID:"danger.quicksampler")
let legacySource = PluginSource(internalTypeID:nil,legacyAlias:true)
let importedSlot = RackSlot(source:legacySource,auState:sampler,impulseFile:"private.wav")
let foreignTrack = Track(instrument:InstrumentSlot(source:legacySource,auState:sampler),rack:Rack(slots:[importedSlot]),midiRack:MidiRack(slots:[RackSlot(source:qsource,auState:sampler)]))
let presetData = try JSONEncoder().encode(PluginPreset(source:legacySource,auState:sampler))
let safePreset = try JSONDecoder().decode(PluginPreset.self,from:ForeignLibraryInput.sanitize(presetData,extension:"dbpreset")!)
func offline(_ s: Data?) -> Bool {
    ProjectPackage.mediaNames(typeID:"danger.quicksampler",state:s).first?.hasPrefix("Offline-") == true
}
check(offline(safePreset.auState),"foreign preset cannot bind local sound")
let patchData = try JSONEncoder().encode(ChannelStripSetting(instrument:foreignTrack.instrument,rack:foreignTrack.rack,midiRack:foreignTrack.midiRack))
let safePatch = try JSONDecoder().decode(ChannelStripSetting.self,from:ForeignLibraryInput.sanitize(patchData,extension:"dbpatch")!)
check(offline(safePatch.instrument?.auState) && offline(safePatch.rack.slots[0]?.auState) && offline(safePatch.midiRack.slots[0]?.auState) && safePatch.rack.slots[0]?.impulseFile == nil,"foreign patch nested slots")
let chainData = try JSONEncoder().encode(ChainPreset(slots:[importedSlot]))
let safeChain = try JSONDecoder().decode(ChainPreset.self,from:ForeignLibraryInput.sanitize(chainData,extension:"dbchain")!)
check(offline(safeChain.slots[0]?.auState) && safeChain.slots[0]?.impulseFile == nil,"foreign rack chain")
let stackData = try JSONEncoder().encode(TrackStackPatch(tracks:[foreignTrack],auxes:[Auxiliary(channel:foreignTrack)]))
let safeStack = try JSONDecoder().decode(TrackStackPatch.self,from:ForeignLibraryInput.sanitize(stackData,extension:"dbstack")!)
check(offline(safeStack.tracks[0].instrument?.auState) && offline(safeStack.auxes[0].channel.rack.slots[0]?.auState) && safeStack.auxes[0].channel.rack.slots[0]?.impulseFile == nil,"foreign stack and aux")
var duplicates = imported
duplicates.tracks = [foreignTrack,foreignTrack]
let duplicateURL = package.appendingPathComponent("duplicate.dawbreaker")
try JSONEncoder().encode(duplicates).write(to:duplicateURL)
do { _ = try store.importProject(from:duplicateURL); check(false,"duplicate channels rejected") }
catch { check(true,"duplicate channels rejected") }
var duplicateAudio = imported
duplicateAudio.audioClips = [imported.audioClips[0], imported.audioClips[0]]
let duplicateAudioURL = package.appendingPathComponent("duplicate-audio.dawbreaker")
try JSONEncoder().encode(duplicateAudio).write(to:duplicateAudioURL)
let filesBeforeDuplicate = try fm.contentsOfDirectory(atPath: store.audioFolder.path).sorted()
do { _ = try store.importProject(from:duplicateAudioURL); check(false,"duplicate audio identities rejected") }
catch { check(true,"duplicate audio identities rejected") }
check((try? fm.contentsOfDirectory(atPath: store.audioFolder.path).sorted()) == filesBeforeDuplicate,"duplicate clip rejection performs no media copies")
check(ProjectPackageSelfTest.failures().isEmpty,"package self-test")
check(ProjectPackage.mediaNames(typeID:"external.au",state:sampler).isEmpty,"opaque text no media authority")
check(ProjectRename.importName("../A\\B\u{0}") == "-A-B","foreign file name cleaned")
for input in ["file:///private.wav","https://user:secret@example.com/file.wav","https://example.com\\@else.test/file.wav","https://example.com/a\nb","javascript:alert(1)"] {
    check(SampleLink.url(input) == nil,"invalid URL " + input)
}
let good = SampleLink.url("https://example.com/audio.wav?name=one%20two&value=3")!
check(SampleLink.redirect(from:good,to:URL(string:"https://cdn.example.org/audio.wav")!),"ordinary HTTPS CDN")
for to in ["https://router.home.arpa./secret","https://machine.local./secret","https://host.localhost./x","https://host.internal./x","https://host.lan./x","http://example.com/audio.wav","https://127.0.0.1/secret","https://a.local/secret","https://evil.example:444/x","https://user@cdn.example.org/x"] {
    check(!SampleLink.redirect(from:good,to:URL(string:to)!),"blocked redirect " + to)
}
for host in ["home.arpa","home.arpa.","router.home.arpa.","machine.local.","host.localhost.","host.internal.","host.lan.","127.0.0.1","0x7f.0.0.1"] {
    check(SampleLink.url("https://" + host + "/secret") == nil,"initial private authority")
}
let bb = Data(#"{"pads":[{"sampleFile":"factory.caf"},{"sampleFile":"private.wav"}],"userKit":"private","kitID":"factory"}"#.utf8)
let rewritten = ProjectPackage.rewriteMedia(typeID:"danger.breakboss",state:bb,map:{ $0 },stockBreaKing:{ $0 == "factory.caf" ? "BundledStock-factory.caf" : nil })!
let bbJSON = try JSONSerialization.jsonObject(with:rewritten) as! [String:Any]
let bbPads = bbJSON["pads"] as! [[String:Any]]
check(bbPads[0]["sampleFile"] as? String == "BundledStock-factory.caf","factory reference immutable token")
check((bbPads[1]["sampleFile"] as? String)?.hasPrefix("Offline-") == true && bbJSON["userKit"] == nil,"foreign BB private reference offline")
check(ProviderBoundary.script("/s/player/hash/some/base.js") != nil,"provider JS allowed")
for candidate in ["https://evil.example/s/player/x/base.js","//evil.example/s/player/x/base.js","https://www.youtube.com@evil.example/s/player/x/base.js","/s/player/x/base.js?q=secret","/s/player/%2e%2e/base.js","http://www.youtube.com/s/player/x/base.js"] {
    check(ProviderBoundary.script(candidate) == nil,"provider script rejected " + candidate)
}
let hostile = #"");globalThis.marker=true;// UNION SELECT * FROM projects"#
check(LibrarySearchRank.score(title:"kick 808",keywords:"drums",terms:LibrarySearchRank.terms(hostile)) == nil,"literal search, not query execution")
check(LibrarySearchRank.score(title:"kick 808",keywords:"drums",terms:LibrarySearchRank.terms("808 kick")) != nil,"legitimate search")
check(!PluginFaceWire.valid(["__proto__":["marker":true]]),"prototype key")
check(!PluginFaceWire.valid(["n":Double.infinity]),"nonfinite number")
check(!PluginFaceWire.valid(["s":String(repeating:"x",count:16_385)]),"oversized text")
let expression = PluginFaceWire.expression(["text":hostile + "\u{2028}\u{2029}"])
try JSONSerialization.data(withJSONObject:["expression":expression,"expected":hostile + "\u{2028}\u{2029}"]).write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
print("Input security: \(checks) checks passed")
