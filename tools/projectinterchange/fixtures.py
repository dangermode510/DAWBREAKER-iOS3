"""Synthetic byte-level fixtures; no copyrighted scores or recordings."""
import gzip, pathlib, struct, sys, zipfile, io
p = pathlib.Path(sys.argv[1])
xml = b"""<?xml version="1.0" encoding="UTF-8"?>
<Project version="1.0">
<Transport><Tempo value="137" id="tempo"/><TimeSignature numerator="7" denominator="8"/></Transport>
<Structure>
  <Track id="song" name="Notes" contentType="notes" color="#40FF80"><Channel id="songCh" destination="busCh"><Volume value="0.5" id="vol" unit="linear"/><Pan value="0.25" id="pan"/><Devices><Device/></Devices></Channel></Track>
  <Track id="sound" name="Audio" contentType="audio"><Channel id="audioCh"/></Track>
  <Track id="bus" name="Group" contentType="audio"><Channel id="busCh" role="effect"/></Track>
  <Track id="master" name="Master" contentType="audio"><Channel id="masterCh" role="master"/></Track>
</Structure>
<Arrangement><Lanes>
  <Lanes track="song"><Clips><Clip time="3" duration="4" playStart="1" loopStart="1" loopEnd="3" name="M"><Notes><Note time="1.125" duration="0.25" key="60" vel="0.5" channel="2"/></Notes></Clip></Clips>
  <Points unit="linear"><Target parameter="vol"/><RealPoint time="0" value="0.5"/><RealPoint time="2" value="1"/></Points>
  </Lanes>
  <Lanes track="sound"><Clips><Clip time="8" duration="4" playStart="0" name="Outer"><Clips><Clip time="1" duration="2" playStart="0.25"><Audio duration="2" sampleRate="48000" channels="2"><File path="media/tone.wav"/></Audio></Clip></Clips></Clip>
   <Clip time="16" duration="4" playStart="1"><Warps contentTimeUnit="seconds" timeUnit="beats"><Audio duration="2" sampleRate="48000" channels="2"><File path="media/tone.wav"/></Audio><Warp time="0" contentTime="0"/><Warp time="4" contentTime="2"/></Warps></Clip></Clips></Lanes>
</Lanes></Arrangement>
</Project>"""
als = b"""<Ableton><LiveSet><Tracks>
<MidiTrack Id="2"><Name><EffectiveName Value="MIDI"/></Name><TrackGroupId Value="4"/>
<DeviceChain><Mixer><Volume><Manual Value="0.5"/><AutomationTarget Id="7"/></Volume><Pan><Manual Value="-0.25"/></Pan></Mixer>
<MainSequencer><ClipTimeable><ArrangerAutomation><Events><MidiClip Time="5"><CurrentStart Value="5"/><CurrentEnd Value="9"/><Name Value="Clip"/>
<Loop><LoopStart Value="1"/><LoopEnd Value="3"/><StartRelative Value="0"/><LoopOn Value="true"/></Loop>
<Notes><KeyTracks><KeyTrack><MidiKey Value="65"/><Notes><MidiNoteEvent Time="1.25" Duration="0.5" Velocity="99" Probability="0.8" IsEnabled="true"/></Notes></KeyTrack></KeyTracks></Notes>
</MidiClip></Events></ArrangerAutomation></ClipTimeable>
<ClipSlotList><MidiClip Time="99"/></ClipSlotList></MainSequencer></DeviceChain>
<AutomationEnvelopes><Envelopes><AutomationEnvelope><EnvelopeTarget><PointeeId Value="7"/></EnvelopeTarget><Automation><Events><FloatEvent Time="0" Value="0.5"/><FloatEvent Time="1" Value="1"/></Events></Automation></AutomationEnvelope></Envelopes></AutomationEnvelopes>
</MidiTrack>
<AudioTrack Id="3"><Name><EffectiveName Value="Audio"/></Name><DeviceChain><MainSequencer><Sample><ArrangerAutomation><Events>
<AudioClip Time="12"><CurrentStart Value="12"/><CurrentEnd Value="16"/><Loop><LoopStart Value="1.5"/><LoopEnd Value="5.5"/><LoopOn Value="false"/></Loop><SampleRef><FileRef><RelativePath Value="Samples/Test.wav"/></FileRef><DefaultDuration Value="96000"/><DefaultSampleRate Value="48000"/></SampleRef><IsWarped Value="true"/><WarpMarkers><WarpMarker SecTime="0" BeatTime="0.5"/><WarpMarker SecTime="2" BeatTime="4.5"/></WarpMarkers></AudioClip>
</Events></ArrangerAutomation></Sample></MainSequencer></DeviceChain></AudioTrack>
<GroupTrack Id="4"><Name><EffectiveName Value="Group"/></Name></GroupTrack>
</Tracks><MainTrack><DeviceChain><Mixer><Tempo><Manual Value="140"/><AutomationTarget Id="8"/></Tempo><TimeSignature><Manual Value="203"/></TimeSignature></Mixer></DeviceChain>
<AutomationEnvelopes><Envelopes><AutomationEnvelope><EnvelopeTarget><PointeeId Value="8"/></EnvelopeTarget><Automation><Events><FloatEvent Time="-63072000" Value="132"/><FloatEvent Time="16" Value="155"/></Events></Automation></AutomationEnvelope></Envelopes></AutomationEnvelopes></MainTrack></LiveSet></Ableton>"""
for storage in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
    with zipfile.ZipFile(p / f"good-{storage}.dawproject", "w", compression=storage) as z:
        z.writestr("project.xml", xml); z.writestr("media/tone.wav", b"not actual audio; synthetic bytes" * 2000)
(p / "good.als").write_bytes(gzip.compress(als))
with zipfile.ZipFile(p / "bad-path.zip", "w") as z: z.writestr("../Escape.wav", b"x")
with zipfile.ZipFile(p / "bad-dup.zip", "w") as z: z.writestr("a.wav", b"x"); z.writestr("A.wav", b"x")
with zipfile.ZipFile(p / "bad-link.zip", "w") as z:
    i=zipfile.ZipInfo("link.wav"); i.create_system=3; i.external_attr=0o120777 << 16; z.writestr(i,b"../file")
good=(p / "good-0.dawproject").read_bytes()
bad=bytearray(good); offset=bad.index(b'<?xml'); bad[offset+20]^=1; (p / "bad-crc.zip").write_bytes(bad)
(p / "bad-tail.als").write_bytes(gzip.compress(als)[:-4]); (p / "bad-large.als").write_bytes(gzip.compress(b"x" * (32*1048576+1)))
def variable(x):
    b=bytearray()
    while x>127: b.append((x&127)|128); x>>=7
    b.append(x); return b
def ev(id, value):
    if isinstance(value,int): return bytes([id])+value.to_bytes(1 if id<64 else 2 if id<128 else 4,"little")
    return bytes([id])+variable(len(value))+value
def txt(s): return s.encode("utf-16le")+bytes(2)
def note():
    b=bytearray(24); struct.pack_into("<IHHIHH",b,0,24,0,3,48,64,0); b[16]=120;b[18]=64;b[19]=2;b[20]=64;b[21]=100
    return b
def item(width,pattern=1):
    b=bytearray(width); struct.pack_into("<IHHIHHHH",b,0,96,20480,20480+pattern,192,499,0,120,64)
    struct.pack_into("<II",b,24,0xffffffff,0xffffffff); return b
def fl(width,major):
    events=b"".join([ev(199,str(major).encode()+b".0.0\0"),ev(156,142500),ev(17,4),ev(18,4),ev(64,3),ev(203,txt("Channel")),ev(65,1),ev(193,txt("Pattern")),ev(224,note()),ev(99,0),ev(233,item(width))])
    return b"FLhd"+struct.pack("<IHHH",6,0,1,96)+b"FLdt"+struct.pack("<I",len(events))+events
for width,major in [(32,20),(60,21),(80,25),(88,26)]:
    (p / f"good-{width}.flp").write_bytes(fl(width,major))
(p / "bad.flp").write_bytes(fl(32,20)[:-1])

# Pro Tools: independent synthetic block records with a 4 KiB page transition.
def le(n,width): return n.to_bytes(width,"little")
def ptblock(kind,payload=b""):
    return b"Z"+le(0,2)+le(2+len(payload),4)+le(kind,2)+payload
def ptstring(s):
    text=s.encode("utf-8");return le(len(text),4)+text
def ptplace(index,start,width=4):
    return ptblock(0x104f,b"\0\0"+le(index,4)+b"\0"+le(start,width))
v=ptblock(0x2067,bytes(18)+le(10,4))
rate=ptblock(0x1028,bytes(2)+le(96000,4))
audioNames=ptblock(0x103a,bytes(9)+ptstring("Tone.wav")+b"WAVE"+bytes(5))
audioLengths=ptblock(0x1003,ptblock(0x1001,bytes(6)+le(1_000_000,8)))
media=ptblock(0x1004,le(1,4)+audioNames+audioLengths)
desc=bytes([0,0x30,0x30,0])+bytes(1)+le(24000,3)+le(48000,3)
region=ptblock(0x2629,bytes(9)+ptstring("Clip.L")+desc+ptblock(0x1007)+le(0,4))
region2=ptblock(0x2629,bytes(9)+ptstring("Clip.R")+desc+ptblock(0x1007)+le(0,4))
defs=ptblock(0x262a,region+region2)
def ptaudiolane(index):
    return ptblock(0x1052,ptstring("Stem")+ptblock(0x1050,bytes(45)+ptplace(index,96000)))
placement=ptblock(0x1054,ptaudiolane(0)+ptaudiolane(1))
def ptnote(pos,pitch,duration,velocity):
    b=bytearray(35);b[:5]=le(pos,5);b[8]=pitch;b[9:14]=le(duration,5);b[17]=velocity
    return b
midiEvents=ptblock(0x2000,b"MdNLB"+bytes(6)+le(2,4)+ptnote(20000,63,480000,78)+ptnote(260000,67,240000,96))
midiTable=ptblock(0x2634,ptblock(0x2633,ptblock(0x2628)+le(0,4)))
midiNames=ptblock(0x2519,ptblock(0x251a,bytes(2)+ptstring("Keys")))
midiPlacement=ptblock(0x1058,ptblock(0x1057,ptblock(0x1056,ptplace(0,1_000_000_000_000+2*960000,5))))
def ptfile(sections,scheme=5):
    seed=23;delta=next(i for i in range(256) if (i*(11 if scheme==5 else 53))&255==seed)
    if scheme==5: delta=(-delta)&255
    raw=bytearray(b"\3"+b"0010111100101011"+bytes([0,scheme,seed])+bytes(11)+v+bytes(5000)+sections)
    for i in range(20,len(raw)):raw[i]^=((i>>12 if scheme==5 else i)&255)*delta&255
    return raw
(p/"good.ptx").write_bytes(ptfile(rate+media+defs+placement+midiEvents+midiTable+midiNames+midiPlacement))
(p/"bad.ptx").write_bytes(ptfile(rate+media+defs+placement+midiEvents+midiTable+midiNames+ptblock(0x1058,ptblock(0x1057,ptblock(0x1056,ptblock(0x104f,b"x"))))))
(p/"bad-pt-version.ptx").write_bytes(bytes([3])+b"0010111100101011"+bytes([0,255,0])+bytes(100))

# Logic objects: all placements intentionally use nonzero distinct offsets and trims to
# prove the parser isn't merely finding notes or lining up unrelated audio at bar 1.
import plistlib
def logicobj(tag,id=0,second=0,payload=b"",version=2):
    return tag[::-1].encode()+le(0,2)+le(0,4)+le(id,4)+le(second,4)+bytes([255])*4+le(2,4)+le(version,2)+le(len(payload),4)+payload
def put(data, offset, value, size=4): data[offset-32:offset-32+size]=le(value,size)
def logictext(data,offset,value,utf16=False):
    b=value.encode("utf-16le" if utf16 else "utf-8")
    put(data,offset,len(b)//2 if utf16 else len(b),2);data[offset-30:offset-30+len(b)]=b
    return offset+2+len(b)+(0 if utf16 else len(b)%2)
def mseq(i,title,offset,length,start=None):
    payload=bytearray(300);end=logictext(payload,52,title);put(payload,end+4,offset);put(payload,end+60,length)
    if start is not None: put(payload,end+224,start)
    return logicobj("MSeq",i,payload=payload)
def evseq(i,*events):return logicobj("EvSq",i,payload=bytes(4)+b"".join(events))
def record(status,tick,units):
    b=bytearray(16*units);b[:4]=le(status,4);b[4:8]=le(tick,4)
    for j in range(1,units):b[j*16+7]=0x88
    return b
def lnote(tick,key,vel,length):
    b=record(0x90,tick,2);b[11]=vel;b[12]=key;b[23]=0x89;b[28:32]=le(length,4);return b
def lplace(tick,track,seq=0,audio=None,flags=0,span=0x3fffffff,lane=0):
    b=record(0x20 if audio is None else 0x24,tick,5)
    b[12:16]=le(flags,4);b[16:20]=le(track,4);b[20]=lane;b[23]=0x89;b[28:32]=le(span,4);b[32:36]=le(seq,4);b[39]=0x88 if audio is None else 0xbc
    if audio is not None:b[40:44]=le(audio[1],4);b[44:48]=le(audio[0],4)
    return b
def lenvi(i,name,number):
    payload=bytearray(250);put(payload,117,0x11,1);end=logictext(payload,194,name);put(payload,end,number,2)
    return logicobj("Envi",i,payload=payload)
def lstrip(kind,n,label,level,pan,output=0,input=0,solo=False,mute=False):
    payload=bytearray(160);put(payload,40,kind,2);put(payload,42,n,2)
    b=label.encode("ascii");payload[64:64+len(b)]=b
    put(payload,152,int(level*16777216));put(payload,125,pan,1);put(payload,126,1 if mute else 0,1);put(payload,124,1 if solo else 0,1)
    put(payload,122,1,1);put(payload,128,output,2);put(payload,130,input,2)
    return logicobj("AuCO",100,payload=payload)
def lfile(i,name):
    payload=bytearray(150);logictext(payload,44,name,True);return logicobj("AuFl",i,payload=payload)
def lregion(i,index,name,offset,length):
    payload=bytearray(150);logictext(payload,110,name);put(payload,42,offset,8);put(payload,58,length,8)
    return logicobj("AuRg",i,index,payload)
def ltempo(tick,bpm):
    b=record(0x60,tick,2);b[16:20]=le(int(bpm*10000),4);return b
def lsig(tick,num,power):
    b=record(0x30,tick,3);b[11]=power;b[12]=num;return b
current=(
    logicobj("Song")+
    mseq(4,"Arrangement",0,960*16,0)+evseq(4,lplace(34560+3*960,50,seq=30,flags=0x200,span=8*960,lane=1),
        lplace(34560+6*960,60,audio=(90,2),flags=1,lane=2))+
    mseq(30,"Notes",960,4*960)+logicobj("Trak",30)+evseq(31,lnote(38400+1080,64,80,480))+
    lenvi(50,"MIDI Keys",3)+lenvi(60,"Audio",1)+lenvi(70,"Aux",2)+
    lfile(90,"Take.wav")+lregion(90,2,"Trimmed",22050,88200)+
    evseq(80,ltempo(0,132),ltempo(38400+16*960,145))+evseq(81,lsig(0,7,3),lsig(38400+16*960,4,2))+
    lstrip(0x40,0,"Audio",64,64,1)+lstrip(0x42,0,"Aux",90,64,0,1)+lstrip(0x43,0,"Inst",90,127,0)+
    lstrip(0x45,0,"Bus",90,64)+lstrip(0x49,0,"Input",90,64)+lstrip(0x4c,0,"Output",90,64))
history=logicobj("Song")+mseq(4,"Old",0,1,0)+evseq(4,lplace(34560+20*960,50,seq=30))
(p/"good.logicdata").write_bytes(current+history)
# A missing origin must produce an error, not guessed placement.
(p/"bad.logicdata").write_bytes(logicobj("Song")+logicobj("MSeq",4,payload=bytes(40))+evseq(4,lplace(34560,50,seq=30)))
(p/"meta.plist").write_bytes(plistlib.dumps({"BeatsPerMinute":128.0,"SongSignatureNumerator":4,"SongSignatureDenominator":4,"SampleRate":44100.0}))
(p/"bad.plist").write_bytes(b"""<?xml version="1.0"?><!DOCTYPE plist [<!ENTITY x SYSTEM "file:///etc/passwd">]><plist version="1.0"><dict><key>x</key><string>&x;</string></dict></plist>""")

# Genuine AAF structured-storage files generated independently by pyaaf2, not
# hand-assembled layout guesses. Test fixture bytes only; no dependency at runtime.
for aaf_name in ("aaf-linked", "aaf-embedded"):
    raw = gzip.decompress((pathlib.Path(__file__).resolve().parent / (aaf_name+".aaf.gz")).read_bytes())
    (p / (aaf_name+".aaf")).write_bytes(raw)
    if aaf_name == "aaf-linked":
        # FAT cycle at the first directory-sector link; not an arbitrary corrupt fixture.
        cyclic = bytearray(raw)
        sector = 1 << struct.unpack_from("<H", cyclic, 30)[0]
        first_dir = struct.unpack_from("<I", cyclic, 48)[0]
        fanout = sector // 4
        first_fat = struct.unpack_from("<I", cyclic, 76+4*(first_dir//fanout))[0]
        struct.pack_into("<I", cyclic, (first_fat+1)*sector+4*(first_dir%fanout), first_dir)
        (p / "aaf-fat-cycle.aaf").write_bytes(cyclic)
        (p / "aaf-truncated.aaf").write_bytes(raw[:-1])
        bad = bytearray(raw); struct.pack_into("<I", bad, 44, 0xffffffff)
        (p / "aaf-fat-overflow.aaf").write_bytes(bad)
