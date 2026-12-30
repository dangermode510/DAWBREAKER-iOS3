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
