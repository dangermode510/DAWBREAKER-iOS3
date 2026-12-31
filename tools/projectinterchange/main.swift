import Foundation
let root = URL(fileURLWithPath: CommandLine.arguments[1])
func bytes(_ name: String) throws -> Data { try Data(contentsOf: root.appendingPathComponent(name)) }
func near(_ a: Double, _ b: Double) -> Bool { abs(a-b) < 1e-8 }
var checks = 0, failures: [String] = []
func check(_ test: Bool, _ msg: String) { checks += 1; if !test { failures.append(msg) } }
func rejects(_ msg: String, _ run: () throws -> Void) { do { try run(); check(false,msg) } catch { check(true,msg) } }
do {
    for method in [0, 8] {
        let archive = try InterchangeArchive.Zip(bytes("good-\(method).dawproject"))
        let xml = try archive.member("project.xml")
        let audio = try archive.member("media/tone.wav")
        check(audio == Data(String(repeating: "not actual audio; synthetic bytes", count: 2000).utf8), "stored/deflate media exact")
        let project = try DAWProjectInterchange.parse(xml, name: "Synthetic")
        check(project.lanes.count == 4, "DAWproject four channels")
        check(project.bpm == 137 && project.meter == 7 && project.denominator == 8, "DAWproject tempo/meter")
        let lane = project.lanes[0], clip = lane.clips[0], note = clip.notes[0]
        check(near(lane.volumeDB,-6.020599913279624) && near(lane.pan,-0.5) && lane.target=="bus", "DAWproject mixer/routing")
        check(near(clip.beat,3) && near(clip.duration,4) && near(clip.offset,1) && clip.loopStart==1 && clip.loopLength==2, "DAWproject placement/trim/loop")
        check(note.pitch==60 && note.channel==3 && near(note.beat,1.125) && near(note.duration,0.25) && note.velocity==64, "DAWproject editable note")
        check(lane.automation.count==1 && lane.automation[0].points.count==2 && near(lane.automation[0].points[1].value,0), "DAWproject linear gain automation")
        let a = project.lanes[1].clips
        check(a.count==2 && near(a[0].beat,9) && near(a[0].duration,2) && near(a[0].offset,0.25*60/137), "nested audio placement")
        check(a[1].sourceTempo==120 && a[1].warp.count==1 && near(a[1].offset,1), "warped clip")
        check(project.warnings["foreign devices not restored"]==1, "device caveat")
        rejects("ZIP extraction limit") { _ = try archive.member("project.xml", limit: 4) }
        rejects("ZIP cancellation") { _ = try archive.member("project.xml", cancelled: { true }) }
    }
    let als = try AbletonInterchange.parse(bytes("good.als"), name: "Synthetic")
    check(als.bpm==132 && als.meter==6 && als.denominator==4, "Ableton opening tempo and meter")
    check(als.lanes[0].clips.count==1 && als.lanes[0].target=="4", "Ableton group and only arrangement (not Session View)")
    let midi=als.lanes[0].clips[0]
    check(midi.beat==5 && midi.duration==4 && midi.offset==1 && midi.loopStart==1 && midi.loopLength==2, "Ableton MIDI clip timing")
    check(midi.notes[0].pitch==65 && midi.notes[0].velocity==99 && midi.notes[0].chance==0.8, "Ableton note fields")
    let audio=als.lanes[1].clips[0]
    check(audio.media=="Samples/Test.wav" && audio.fileSeconds==2 && audio.sourceTempo==120 && audio.offset==1 && audio.warp[0].beat==4, "Ableton offset warp origin normalized")
    check(als.warnings["tempo changes approximated by opening tempo"]==1, "Ableton tempo loss reported")
    for width in [32,60,80,88] {
        let fl = try FLStudioInterchange.parse(bytes("good-\(width).flp"),name:"Synthetic")
        let c=fl.lanes[0].clips[0], n=c.notes[0]
        check(fl.bpm==142.5 && c.beat==1 && c.duration==2 && c.offset==0, "FL \(width) playlist timing")
        check(n.pitch==64 && near(n.beat,0.25) && near(n.duration,0.5) && n.velocity==100 && n.channel==3, "FL \(width) note record")
    }
    let aaf = try AAFInterchange.parse(bytes("aaf-linked.aaf"), name:"Linked")
    check(aaf.lanes.count==1 && aaf.bpm==120 && aaf.embeddedMedia.isEmpty, "AAF v3 linked audio arrangement")
    let ac = aaf.lanes[0].clips
    check(ac.count==2 && ac[0].media=="tone.wav" && ac[1].media=="tone.wav", "AAF explicit UMID/slot/locator chain")
    check(near(ac[0].beat,0.02) && near(ac[1].beat,0.09), "AAF filler gaps and timeline placement")
    check(ac[0].sourceFrameOffset==240 && ac[0].sourceFrameLength==960 && ac[1].sourceFrameOffset==1440 && ac[1].sourceFrameLength==480, "AAF exact source sample offsets and lengths")
    check(ac[0].fileRate==48000 && ac[0].fileChannels==1 && near(ac[0].duration,0.04), "AAF source PCM metadata")
    let embedded = try AAFInterchange.parse(bytes("aaf-embedded.aaf"),name:"Embedded")
    check(embedded.lanes.count==1 && embedded.embeddedMedia.count==1 &&
        embedded.warnings.keys.contains(where: {$0.contains("entire track skipped")}), "AAF v4 embedded audio and unsupported slot disclosure")
    let ec=embedded.lanes[0].clips
    check(ec.count==2 && ec[0].fileRate==44100 && ec[0].fileChannels==2 && ec[0].sourceFrameOffset==220 &&
        ec[1].sourceFrameOffset==1323 && ec[0].sourceFrameLength==882 && ec[1].sourceFrameLength==441, "AAF stereo 24-bit sample trims")
    check(near(ec[0].beat,0.02) && near(ec[1].beat,Double(1984)/44100*2), "AAF fractional beat timing from sample positions")
    if let ref=ec[0].media, let audio=embedded.embeddedMedia[ref] {
        var expected=Data()
        for frame in 0..<4410 { for ch in 0..<2 {
            let v=(frame%257-128)*(17+ch)
            expected.append(UInt8(truncatingIfNeeded:v)); expected.append(UInt8(truncatingIfNeeded:v>>8)); expected.append(UInt8(truncatingIfNeeded:v>>16))
        } }
        check(audio.count==44+expected.count && audio.prefix(4)==Data("RIFF".utf8) &&
            audio.dropFirst(8).prefix(4)==Data("WAVE".utf8) && audio.dropFirst(44)==expected, "AAF embedded PCM exact copy")
    } else { check(false,"AAF embedded media reference must resolve") }
    for malformed in ["aaf-truncated.aaf","aaf-fat-cycle.aaf","aaf-fat-overflow.aaf"] {
        rejects("reject "+malformed) { _=try AAFInterchange.parse(bytes(malformed),name:"malformed") }
    }
    rejects("AAF cancellation") { _=try AAFInterchange.parse(bytes("aaf-linked.aaf"),name:"cancelled",cancelled:{true}) }
    check(AAFInterchange.localLeaf("file:///External/Folder/My%20Audio.wav")=="My Audio.wav" &&
          AAFInterchange.localLeaf("C:\\Collection\\tone.wav")=="tone.wav", "AAF filename-only locator handling")
    for locator in ["https://example.com/private.wav","file://example.com/private.wav",
                    "file:///folder/../private.wav","file:///folder/%2e%2e/private.wav","file:///folder/a.wav?x=1",
                    "ftp:file.wav","file:///folder/.secret.wav","file:///folder/not-audio.png"] {
        check(AAFInterchange.localLeaf(locator)==nil,"AAF reject locator "+locator)
    }
    let pt = try ProToolsInterchange.parse(bytes("good.ptx"),name:"PT")
    check(pt.lanes.count==2 && pt.bpm==120 && pt.lanes[0].clips.count==1, "PT sample positions and interleaved stereo deduplicated")
    let pta=pt.lanes[0].clips[0]
    check(pta.media=="Tone.wav" && pta.name=="Clip" && near(pta.beat,2) && near(pta.offset,0.25) && near(pta.duration,1), "PT 96k source placement and trim")
    let ptm=pt.lanes[1].clips[0]
    check(ptm.beat==2 && ptm.notes.count==2 && near(ptm.notes[1].beat,0.25) && ptm.notes[1].pitch==67 && ptm.notes[1].velocity==96, "PT explicit MIDI region and PPQ")
    rejects("PT malformed placement") { _ = try ProToolsInterchange.parse(bytes("bad.ptx"),name:"bad") }
    rejects("PT unknown scheme") { _ = try ProToolsInterchange.parse(bytes("bad-pt-version.ptx"),name:"bad") }
    rejects("PT cancellation") { _ = try ProToolsInterchange.parse(bytes("good.ptx"),name:"bad",cancelled:{true}) }
    let alternatives=["Song.logicx/Alternatives/004/ProjectData","Song.logicx/Alternatives/004/MetaData.plist",
                      "Song.logicx/Alternatives/009/ProjectData","Song.logicx/Alternatives/009/MetaData.plist"]
    let choice=try LogicInterchange.activeAlternative(alternatives,prefix:"Song.logicx/",info:["ActiveVariant":9])
    check(choice.selected=="009" && choice.count==2 && !choice.fallback, "Logic active alternative is not hardcoded 000")
    rejects("Logic ambiguous active alternative") { _=try LogicInterchange.activeAlternative(alternatives,prefix:"Song.logicx/",info:[:]) }
    let fallback=try LogicInterchange.activeAlternative(Array(alternatives.prefix(2)),prefix:"Song.logicx/",info:["ActiveVariant":0])
    check(fallback.selected=="004" && fallback.fallback, "Logic single complete alternative with missing active metadata")
    let metadata=try LogicInterchange.plist(bytes("meta.plist"))
    let logic=try LogicInterchange.parse(bytes("good.logicdata"),metadata:metadata,name:"Synthetic")
    check(logic.lanes.count==3 && logic.bpm==132 && logic.meter==7 && logic.denominator==8, "Logic initial tempo/meter and active arrangement")
    let lm=logic.lanes[0], lc=lm.clips[0]
    check(lm.name=="MIDI Keys" && lm.pan==1 && lc.beat==3 && lc.duration==8 && lc.offset==1 && lc.loopLength==4 && lc.loopStart==1, "Logic exact placement, loop and mixer pan")
    check(lc.notes.count==1 && lc.notes[0].pitch==64 && lc.notes[0].velocity==80 && near(lc.notes[0].beat,1.125), "Logic note window and undo history exclusion")
    let la=logic.lanes[1], lclip=la.clips[0]
    check(la.name=="Audio" && la.target=="aux-1" && near(la.volumeDB,40*log10(64.0/90)), "Logic channel mapping, fader and aux destination")
    check(lclip.beat==6 && lclip.media=="Take.wav" && lclip.muted && lclip.sourceFrameOffset==22050 && lclip.sourceFrameLength==88200 && near(lclip.offset,0.5) && near(lclip.duration,4.4), "Logic actual source frame trim and muted clip")
    check(logic.warnings["later Logic tempo changes not restored; compare alignment after changes"]==1 && logic.warnings["later Logic meter changes not restored"]==1, "Logic tempo and meter changes disclosed")
    rejects("Logic unknown origin") { _=try LogicInterchange.parse(bytes("bad.logicdata"),metadata:metadata,name:"bad") }
    rejects("Logic external entity metadata") { _=try LogicInterchange.plist(bytes("bad.plist")) }
    rejects("Logic cancellation") { _=try LogicInterchange.parse(bytes("good.logicdata"),metadata:metadata,name:"bad",cancelled:{true}) }
    for name in ["bad-path.zip","bad-dup.zip","bad-link.zip"] {
        rejects("reject " + name) { _ = try InterchangeArchive.Zip(bytes(name)) }
    }
    rejects("CRC corruption") { let a=try InterchangeArchive.Zip(bytes("bad-crc.zip")); _=try a.member("project.xml") }
    rejects("truncated gzip") { _=try InterchangeArchive.gzip(bytes("bad-tail.als")) }
    rejects("bounded decompression") { _=try InterchangeArchive.gzip(bytes("bad-large.als")) }
    rejects("truncated FL") { _=try FLStudioInterchange.parse(bytes("bad.flp"),name:"bad") }
    rejects("DTD entity") { _=try InterchangeXML.parse(Data("<!DOCTYPE a [<!ENTITY x SYSTEM 'file:///etc/passwd'>]><a>&x;</a>".utf8)) }
    rejects("unbounded XML depth") { _=try InterchangeXML.parse(Data((String(repeating:"<a>",count:97)+String(repeating:"</a>",count:97)).utf8)) }
    rejects("XML cancellation") { _=try InterchangeXML.parse(Data("<a/>".utf8),cancelled:{true}) }
    rejects("FL cancellation") { _=try FLStudioInterchange.parse(bytes("good-32.flp"),name:"x",cancelled:{true}) }
    var malformed=als
    malformed.lanes[0].clips[0].duration = .infinity
    rejects("nonfinite native length") { try malformed.validate() }
    malformed=als; malformed.lanes[0].automation[0].points[0].value = .nan
    rejects("nonfinite automation") { try malformed.validate() }
    malformed=als; malformed.lanes[1].clips[0].warp[0].beat = .nan
    rejects("nonfinite warp marker") { try malformed.validate() }
} catch { failures.append("Unexpected error: \(error)") }
for f in failures { print("FAIL \(f)") }
print("project interchange: \(checks-failures.count)/\(checks) checks passed")
exit(failures.isEmpty ? 0 : 1)
