// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Independent Swift reader of public Logic ProjectData format facts in Evilander/logic2ableton (MIT).
import Foundation

/// Reads the current structured object graph in recent Logic saves, never scans for notes
/// without their actual event sequence / arrangement relationship. An unknown project-start
/// field or missing sequence is not treated as an invitation to invent timeline positions.
enum LogicInterchange {
    private static let ppq = 960.0
    private static let sequenceOrigin = 38_400
    private static let arrangementOrigin = 34_560
    private static let tags: Set<UInt32> = Set(["qSvE","karT","qeSM","qSxT","gRuA","lFuA","ivnE","OCuA","UCuA","nCuA","lytS","tSxT","rpyH","OgnS","MroC","vEuA","gnoS","tSnI","snrT","ryaL","tScS","ediV"].map {
        $0.utf8.enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << ($1.offset*8) }
    })
    private struct Object {
        var tag: String
        var base: Int
        var end: Int
        var id: UInt32
        var second: UInt32
        var version: Int
    }
    private struct Event {
        var status: UInt8
        var tick: Int
        var base: Int
        var length: Int
    }
    private struct Sequence {
        var name: String
        var offset: Double
        var length: Double
        var notes: [InterchangeProject.Note]
    }
    private struct AudioKey: Hashable { var id: UInt32; var index: UInt32 }
    private struct AudioRegion { var name: String; var offset: UInt64; var length: UInt64 }
    private struct StripKey: Hashable { var kind: Int; var number: Int }
    private struct Strip {
        var name: String
        var kind: Int
        var level: Double
        var pan: Double
        var mute: Bool
        var solo: Bool
        var output: Int
        var input: Int
        var stereoInput: Bool
    }
    private struct Mixer {
        var trackMap: [UInt32:Int] = [:]
        var strips: [Int:Strip] = [:]
        var stripNames: [Int:String] = [:]
        var sizes: [Int:Int] = [:]
        func target(_ strip: Strip) -> Int? {
            let outputs = sizes[0x4c] ?? 0, buses = sizes[0x45] ?? 0
            guard outputs > 0, strip.output >= outputs, strip.output < outputs+buses else { return nil }
            let bus = strip.output - outputs
            let matches = strips.filter { index,s in
                let inputs = sizes[s.stereoInput ? 0x49 : 0x41] ?? 0
                return s.kind == 0x42 && stripNames[index] != nil && s.input == inputs+bus
            }
            return matches.count == 1 ? matches.first?.key : nil
        }
    }

    private struct Reader {
        var bytes: [UInt8]
        func u16(_ p:Int)->Int { Int(bytes[p]) | Int(bytes[p+1])<<8 }
        func u32(_ p:Int)->UInt32 { UInt32(bytes[p]) | UInt32(bytes[p+1])<<8 | UInt32(bytes[p+2])<<16 | UInt32(bytes[p+3])<<24 }
        func u64(_ p:Int)->UInt64 { UInt64(u32(p)) | UInt64(u32(p+4))<<32 }
        func text(_ at:Int, until end:Int, utf16:Bool = false, limit:Int = 255) -> (String,Int)? {
            guard at >= 0, at+2 <= end else { return nil }
            let n=u16(at), size=n*(utf16 ? 2:1)
            guard n <= limit, size <= end-at-2 else { return nil }
            let s = String(bytes:bytes[at+2..<at+2+size],encoding:utf16 ? .utf16LittleEndian : .utf8)
            guard let s else { return nil }
            return (s,at+2+size+(utf16 ? 0 : n&1))
        }
        func objects(_ cancelled:()->Bool) throws -> [Object] {
            guard bytes.count >= 32, bytes.count <= InterchangeArchive.xmlLimit else { throw InterchangeFailure.invalid("Invalid Logic ProjectData size.") }
            var result:[Object]=[], foundSong=false, p=0
            while p+32 <= bytes.count {
                if p & 0x3fff == 0, cancelled() { throw InterchangeFailure.cancelled }
                defer { p += 1 }
                guard LogicInterchange.tags.contains(u32(p)) else { continue }
                let stamp=u32(p+18), version=u16(p+26), size=Int(u32(p+28))
                guard stamp==0xffff_ffff || stamp==0x7fff_ffff, u32(p+22)==2,
                      version==1 || version==2, size <= bytes.count-p-32 else { continue }
                let tag=String(decoding:bytes[p..<p+4].reversed(),as:UTF8.self)
                if tag=="Song" {
                    if foundSong { break } // later Song objects are undo history, not current arrangement
                    foundSong=true
                }
                result.append(Object(tag:tag,base:p,end:p+32+size,id:u32(p+10),second:u32(p+14),version:version))
                guard result.count <= 100_000 else { throw InterchangeFailure.limit("Too many Logic project objects.") }
            }
            guard foundSong else { throw InterchangeFailure.invalid("No recognized Logic Song object.") }
            return result
        }
        func records(_ obj:Object, budget:inout Int) throws -> [Event] {
            var p=obj.base+36, result:[Event]=[]
            while p+16<=obj.end {
                let status=u32(p),tick=Int(u32(p+4))
                if status==0xf1 || (status==0 && tick==0x3fff_ffff) { break }
                var count=16
                while p+count+16<=obj.end && bytes[p+count+7]&0x80 != 0 { count += 16 }
                budget -= count/16
                guard budget>=0 else { throw InterchangeFailure.limit("Too many Logic event records.") }
                if bytes[p+7]&0x80==0 { result.append(Event(status:UInt8(status&255),tick:tick,base:p,length:count)) }
                p += count
            }
            return result
        }
    }

    /// Metadata is a bounded Apple property list, not an unrestricted NSKeyedUnarchiver.
    /// Reject non-plist roots, malformed metadata and external XML entity declarations.
    static func plist(_ data:Data) throws -> [String:Any] {
        guard data.count <= 2*1_048_576 else { throw InterchangeFailure.limit("Logic metadata is too large.") }
        // Standard Apple XML plists include a fixed, standard DTD. PropertyListSerialization
        // does not resolve NSKeyedArchiver classes. Block non-standard entities/internal subsets.
        var safeData=data
        if !data.starts(with:Data("bplist00".utf8)) {
            guard let xml=String(data:data,encoding:.utf8), !xml.contains("<!ENTITY"),
                  !xml.contains("<![INCLUDE"), !xml.contains("<![IGNORE") else {
                throw InterchangeFailure.invalid("Invalid Logic metadata plist.")
            }
            if let start=xml.range(of:"<!DOCTYPE"), let end=xml[start.lowerBound...].firstIndex(of:">") {
                let decl=xml[start.lowerBound...end]
                guard decl == "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">" else {
                    throw InterchangeFailure.invalid("Unsupported Logic metadata DTD.")
                }
                let stripped=xml.replacingOccurrences(of:String(decl),with:"")
                guard !stripped.contains("<!DOCTYPE") else { throw InterchangeFailure.invalid("Duplicate Logic metadata DTD.") }
                safeData=Data(stripped.utf8)
            }
        }
        guard let dict=try PropertyListSerialization.propertyList(from:safeData,options:[],format:nil) as? [String:Any] else {
            throw InterchangeFailure.invalid("Logic project metadata is not a dictionary.")
        }
        return dict
    }

    static func activeAlternative(_ paths: [String], prefix: String, info: [String:Any]) throws -> (selected:String, count:Int, fallback:Bool) {
        let base=prefix+"Alternatives/"
        let available=Set(paths)
        let choices=paths.compactMap { path -> String? in
            guard path.hasPrefix(base),path.hasSuffix("/ProjectData") else { return nil }
            let id=String(path.dropFirst(base.count).dropLast("/ProjectData".count))
            guard !id.isEmpty,id.utf8.count<=8,id.utf8.allSatisfy({(48...57).contains($0)}),
                  available.contains(base+id+"/MetaData.plist") else { return nil }
            return id
        }.sorted()
        guard !choices.isEmpty else { throw InterchangeFailure.unsupported("No complete Logic project alternative (ProjectData and MetaData.plist).") }
        let active=(info["ActiveVariant"] as? NSNumber)?.intValue ?? (info["ActiveVariant"] as? String).flatMap(Int.init)
        let matches=choices.filter{ Int($0)==active }
        if matches.count==1 { return (matches[0],choices.count,false) }
        guard choices.count==1 else { throw InterchangeFailure.unsupported("The active Logic alternative is ambiguous or missing. Save the chosen alternative in Logic before importing.") }
        return (choices[0],choices.count,true)
    }

    static func parse(_ data:Data, metadata:[String:Any], name:String, cancelled:()->Bool = { false }) throws -> InterchangeProject {
        let r=Reader(bytes:Array(data))
        let objs=try r.objects(cancelled)
        guard let arrangement=objs.first(where: { $0.tag=="EvSq" && $0.id==4 }) else {
            throw InterchangeFailure.unsupported("No recognized Logic arrangement event sequence.")
        }
        var song=InterchangeProject(format:"Logic Pro (partial, object format \(arrangement.version))",name:name)
        let rate=(metadata["SampleRate"] as? NSNumber)?.doubleValue ?? 44_100
        guard rate.isFinite,(8_000...384_000).contains(rate) else { throw InterchangeFailure.invalid("Invalid Logic project sample rate.") }
        song.bpm=(metadata["BeatsPerMinute"] as? NSNumber)?.doubleValue ?? 120
        song.meter=(metadata["SongSignatureNumerator"] as? NSNumber)?.intValue ?? 4
        song.denominator=(metadata["SongSignatureDenominator"] as? NSNumber)?.intValue ?? 4
        var budget=750_000, eventMap:[Int:[Event]]=[:]
        for obj in objs where obj.tag=="EvSq" {
            if cancelled() { throw InterchangeFailure.cancelled }
            eventMap[obj.base]=try r.records(obj,budget:&budget)
        }
        let arrEvents=eventMap[arrangement.base] ?? []
        guard arrEvents.contains(where: { $0.status==0x20 || $0.status==0x24 }) else {
            throw InterchangeFailure.unsupported("Logic arrangement has no supported placed regions.")
        }
        let chain=objs.filter { ["MSeq","Trak","EvSq"].contains($0.tag) }
        guard let arrIndex=chain.firstIndex(where:{$0.base==arrangement.base}),
              let owner=chain[..<arrIndex].last(where:{$0.tag=="MSeq"}),
              let ownerText=r.text(owner.base+52,until:owner.end), ownerText.1+228<=owner.end else {
            throw InterchangeFailure.unsupported("Logic arrangement origin could not be validated; no regions were guessed.")
        }
        let projectStart=Int(Int32(bitPattern:r.u32(ownerText.1+224)))
        guard (-sequenceOrigin...3_840_000).contains(projectStart) else {
            throw InterchangeFailure.invalid("Logic arrangement origin is outside supported limits.")
        }

        // Opening tempo and metre come from their own sequences; metadata alone is a fallback.
        for obj in objs where obj.tag=="EvSq" {
            let tempo=(eventMap[obj.base] ?? []).filter { $0.status==0x60 && $0.length>=32 && r.bytes[$0.base+23]==0x88 }.map {
                ($0.tick,Double(r.u32($0.base+16))/10_000)
            }.filter { (20...400).contains($0.1) }.sorted{$0.0<$1.0}
            if !tempo.isEmpty {
                song.bpm=(tempo.last(where:{$0.0<=sequenceOrigin}) ?? tempo[0]).1
                song.warn("later Logic tempo changes not restored; compare alignment after changes",count:tempo.filter{$0.0>sequenceOrigin}.count)
                break
            }
        }
        for obj in objs where obj.tag=="EvSq" {
            let sig=(eventMap[obj.base] ?? []).filter { $0.status==0x30 && $0.length>=48 && r.bytes[$0.base+23]==0x88 && r.bytes[$0.base+11]<=6 }.map {
                ($0.tick,Int(r.bytes[$0.base+12]),1<<Int(r.bytes[$0.base+11]))
            }.filter { (1...16).contains($0.1) }.sorted{$0.0<$1.0}
            if !sig.isEmpty {
                let initial=sig.last(where:{$0.0<=sequenceOrigin}) ?? sig[0]
                song.meter=initial.1;song.denominator=initial.2
                song.warn("later Logic meter changes not restored",count:sig.filter{$0.0>sequenceOrigin}.count); break
            }
        }
        guard song.bpm.isFinite,(20...400).contains(song.bpm),(1...16).contains(song.meter) else {
            throw InterchangeFailure.invalid("Logic tempo or metre exceeds native project limits.")
        }

        var sequences:[UInt32:Sequence]=[:], rawNotes=0
        for (i,obj) in chain.enumerated() where obj.tag=="MSeq" {
            guard let (title,end)=r.text(obj.base+52,until:obj.end), end+64<=obj.end else { continue }
            let offset=Double(r.u32(end+4))/ppq,length=Double(r.u32(end+60))/ppq
            var notes:[InterchangeProject.Note]=[]
            for follower in chain.dropFirst(i+1).prefix(2) {
                if follower.tag=="MSeq" { break }
                if follower.tag != "EvSq" { continue }
                for e in eventMap[follower.base] ?? [] where e.status==0x90 && e.length>=32 && r.bytes[e.base+23]==0x89 {
                    let vel=Int(r.bytes[e.base+11]),key=Int(r.bytes[e.base+12]),len=Double(r.u32(e.base+28))/ppq
                    let beat=Double(e.tick-sequenceOrigin)/ppq
                    guard (1...127).contains(vel),key<=127,len>0,beat>=0 else { continue }
                    if r.u16(e.base+20) != 0 { song.warn("Logic MIDI sub-tick nudge not restored") }
                    notes.append(.init(pitch:key,beat:beat,duration:len,velocity:vel))
                    rawNotes += 1
                    guard rawNotes <= 250_000 else { throw InterchangeFailure.limit("Too many Logic MIDI notes.") }
                }
                break
            }
            if sequences[obj.id] == nil { sequences[obj.id]=Sequence(name:title,offset:offset,length:length,notes:notes) }
        }
        var tracks:[UInt32:String]=[:], files:[UInt32:String]=[:], audioRegions:[AudioKey:AudioRegion]=[:]
        for obj in objs {
            switch obj.tag {
            case "Envi":
                if let v=r.text(obj.base+194,until:obj.end,limit:63),tracks[obj.id]==nil { tracks[obj.id]=v.0 }
            case "AuFl":
                if let v=r.text(obj.base+44,until:obj.end,utf16:true,limit:1024),files[obj.id]==nil { files[obj.id]=v.0 }
            case "AuRg":
                guard obj.base+112<=obj.end else { continue }
                let key=AudioKey(id:obj.id,index:obj.second)
                if audioRegions[key]==nil {
                    audioRegions[key]=AudioRegion(name:r.text(obj.base+110,until:obj.end)?.0 ?? "",offset:r.u64(obj.base+42),length:r.u64(obj.base+58))
                }
            default: break
            }
        }
        let mixer=readMixer(r,objects:objs,tracks:tracks)
        var laneMap:[String:Int]=[:], sortKeys:[String:Int]=[:], expanded=0, placementCount=0
        func append(_ clip:InterchangeProject.Clip, track:UInt32, laneIndex:Int, kind:InterchangeProject.Kind) {
            let id="track-\(track)-\(kind == .midi ? "midi" : "audio")"
            if let index=laneMap[id] { song.lanes[index].clips.append(clip);return }
            var lane=InterchangeProject.Lane(id:id,name:InterchangeProject.label(tracks[track],fallback:"Logic Track \(track)"),kind:kind)
            if let stripID=mixer.trackMap[track],let strip=mixer.strips[stripID] {
                lane.volumeDB=strip.level;lane.pan=strip.pan;lane.mute=strip.mute;lane.solo=strip.solo
                if let target=mixer.target(strip) { lane.target="aux-\(target)" }
                else if strip.output == 0xffff { lane.mute=true; song.warn("unassigned Logic outputs muted to preserve silence") }
                else if strip.output != 0 { song.warn("nonstandard or unresolved Logic output routing reset") }
            } else { song.warn("Logic mixer strip unavailable") }
            lane.clips.append(clip);laneMap[id]=song.lanes.count;sortKeys[id]=laneIndex;song.lanes.append(lane)
        }
        let nonArrangement = objs.filter{$0.tag=="EvSq" && $0.base != arrangement.base}.compactMap{ obj -> UInt32? in
            (eventMap[obj.base] ?? []).contains { event in
                (event.status==0x20 || event.status==0x24) && event.length>=80 &&
                r.bytes[event.base+23]==0x89 && r.bytes[event.base+39]==(event.status==0x20 ? 0x88:0xbc)
            } ? obj.id : nil
        }
        let takeContainers=Set(nonArrangement)
        for e in arrEvents where e.status==0x20 || e.status==0x24 {
            if cancelled() { throw InterchangeFailure.cancelled }
            guard e.length>=80,r.bytes[e.base+23]==0x89,r.bytes[e.base+39] == (e.status==0x20 ? 0x88:0xbc) else {
                song.warn("unrecognized Logic region record");continue
            }
            placementCount += 1
            guard placementCount<=30_000 else { throw InterchangeFailure.limit("Too many Logic arrangement regions.") }
            let p=e.base,track=r.u32(p+16),laneIndex=Int(r.bytes[p+20]),flags=r.u32(p+12),loop=Double(r.u32(p+28))/ppq
            let looped=(flags&0x200 != 0) && r.u32(p+28) != 0x3fff_ffff && loop>0
            let beat=Double(e.tick-arrangementOrigin+projectStart)/ppq
            guard beat>=0 else { song.warn("Logic region begins before bar 1 and was not imported");continue }
            if flags&0x10 != 0 { song.warn("inactive take skipped");continue }
            if e.status==0x20 {
                let id=r.u32(p+32)
                if takeContainers.contains(id) { song.warn("Logic take folder not yet reconstructed; flatten active comp in Logic");continue }
                guard let seq=sequences[id],!seq.name.hasPrefix("*"),seq.length>0 else {
                    song.warn("Logic automation or unresolved sequence omitted");continue
                }
                let notes=seq.notes.filter{ $0.beat>=seq.offset && $0.beat<seq.offset+seq.length }
                expanded += notes.count
                guard expanded<=250_000 else { throw InterchangeFailure.limit("Expanded Logic arrangement exceeds note limits.") }
                var clip=InterchangeProject.Clip(name:InterchangeProject.label(seq.name,fallback:"MIDI"),beat:beat,duration:looped ? loop:seq.length,offset:seq.offset)
                clip.notes=notes;clip.muted=flags&1 != 0
                if looped { clip.loopStart=seq.offset;clip.loopLength=seq.length }
                append(clip,track:track,laneIndex:laneIndex,kind:.midi)
            } else {
                let id=r.u32(p+44),index=r.u32(p+40)
                guard let file=files[id],let src=audioRegions[AudioKey(id:id,index:index)],src.length>0,
                      src.offset <= 1_000_000_000_000,src.length <= 1_000_000_000_000 else {
                    song.warn("Logic audio region definition unavailable; no trim guessed");continue
                }
                let sourceLength=Double(src.length)/rate*song.bpm/60
                var clip=InterchangeProject.Clip(name:InterchangeProject.label(src.name,fallback:file),beat:beat,
                    duration:looped ? loop:sourceLength,offset:Double(src.offset)/rate)
                clip.media=file;clip.fileRate=rate;clip.muted=flags&1 != 0
                clip.sourceFrameOffset=src.offset;clip.sourceFrameLength=src.length
                if looped { clip.loopStart=clip.offset*song.bpm/60;clip.loopLength=sourceLength }
                append(clip,track:track,laneIndex:laneIndex,kind:.audio)
                if e.length>80 { song.warn("attached Logic fade/Flex state not restored") }
            }
            guard song.lanes.count<=256 else { throw InterchangeFailure.limit("Too many Logic tracks.") }
        }
        // Add only the aux destinations actually reached from imported tracks; no unused
        // channel strip pool entries become phantom tracks.
        var pending=Array(Set(song.lanes.compactMap{$0.target})),visited=Set<String>()
        while let id=pending.popLast() {
            guard visited.insert(id).inserted, let index=Int(id.dropFirst(4)),let strip=mixer.strips[index] else { continue }
            var lane=InterchangeProject.Lane(id:id,name:InterchangeProject.label(mixer.stripNames[index] ?? strip.name,fallback:"Aux"),kind:.bus)
            lane.volumeDB=strip.level;lane.pan=strip.pan;lane.mute=strip.mute;lane.solo=strip.solo
            if let dest=mixer.target(strip) { lane.target="aux-\(dest)";pending.append(lane.target!) }
            else if strip.output == 0xffff { lane.mute=true; song.warn("unassigned Logic aux output muted") }
            else if strip.output != 0 { song.warn("nonstandard or unresolved Logic aux output routing reset") }
            song.lanes.append(lane)
            guard song.lanes.count<=256 else { throw InterchangeFailure.limit("Too many Logic routing channels.") }
        }
        song.lanes.sort { (sortKeys[$0.id] ?? Int.max,$0.id)<(sortKeys[$1.id] ?? Int.max,$1.id) }
        song.warn("Logic plugins, sends, controller automation, markers, take/Flex state and complex routing not restored")
        if expanded>0 { song.warn("original instruments unavailable; editable MIDI retained") }
        try song.validate()
        return song
    }

    private static func readMixer(_ r:Reader,objects:[Object],tracks:[UInt32:String])->Mixer {
        var mixer=Mixer()
        let candidates=objects.filter{$0.tag=="AuCO" && $0.base+156<=$0.end}
        let owners=Dictionary(grouping:candidates,by:{$0.id})
        guard let pool=owners.keys.sorted().max(by:{owners[$0]!.count<owners[$1]!.count}),let strips=owners[pool] else{return mixer}
        var found:[StripKey:Strip]=[:]
        for o in strips {
            let p=o.base,kind=r.u16(p+40),n=r.u16(p+42)
            guard (0x40...0x4f).contains(kind),n<4096 else{continue}
            let key=StripKey(kind:kind,number:n)
            guard found[key]==nil else{continue}
            let level=Double(r.u32(p+152))/16_777_216
            let pan=Double(Int(r.bytes[p+125])-64)
            let label=String(bytes:r.bytes[p+96..<p+112].prefix(while:{$0 != 0}),encoding:.macOSRoman) ?? "Aux"
            found[key]=Strip(name:label,kind:kind,level:level<=0 ? -120 : min(6,max(-120,40*log10(level/90))),
                 pan:min(1,max(-1,pan/(pan<0 ? 64:63))),mute:r.bytes[p+126]&1 != 0,
                 solo:r.bytes[p+124]&1 != 0,output:r.u16(p+128),input:r.u16(p+130),stereoInput:r.bytes[p+122]&1 != 0)
            mixer.sizes[kind]=max(mixer.sizes[kind] ?? 0,n+1)
        }
        if let o=objects.first(where:{$0.tag=="AuCn" && $0.id==pool && $0.base+96<=$0.end}) {
            let sizes=(0..<16).map{r.u16(o.base+64+2*$0)}
            if sizes.reduce(0,+)==r.u16(o.base+62),sizes.allSatisfy({$0<=4096}) {
                for i in 0..<16 { mixer.sizes[0x40+i]=max(mixer.sizes[0x40+i] ?? 0,sizes[i]) }
            }
        }
        var first:[Int:Int]=[:],sum=0
        for kind in mixer.sizes.keys.sorted(){first[kind]=sum;sum+=mixer.sizes[kind] ?? 0}
        for (key,strip) in found { if let base=first[key.kind]{mixer.strips[base+key.number]=strip} }
        for o in objects where o.tag=="Envi" && o.base+196<=o.end && r.bytes[o.base+117]==0x11 {
            guard let name=tracks[o.id],let t=r.text(o.base+194,until:o.end,limit:63),t.1+2<=o.end else{continue}
            let number=r.u16(t.1)-1
            guard mixer.strips[number] != nil else{continue}
            if mixer.trackMap[o.id]==nil{mixer.trackMap[o.id]=number}
            if mixer.stripNames[number]==nil{mixer.stripNames[number]=name}
        }
        return mixer
    }
}
