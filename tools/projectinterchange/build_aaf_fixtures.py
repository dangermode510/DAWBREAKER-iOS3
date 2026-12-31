"""Produce actual AAF-CFB fixtures with independently implemented pyaaf2 1.7.1.
No real sessions/media; only deterministic synthetic integer PCM used for sample comparison.
Developer-only dependency: python -m pip install pyaaf2==1.7.1.
The checked-in gzip fixtures are read directly by regression tests; no dependency in CI/app.
"""
import gzip
import pathlib
import struct
import tempfile
import wave
import aaf2

HERE = pathlib.Path(__file__).resolve().parent


def write_fixture(directory, name, rate, channels, width, sector, embed):
    nframes = rate // 10
    wave_path = directory / "tone.wav"
    pcm = bytearray()
    for frame in range(nframes):
        for ch in range(channels):
            value = (frame % 257 - 128) * (17 + ch)
            if width == 2:
                pcm.extend(struct.pack("<h", value))
            else:
                pcm.extend((value & 0xFFFFFF).to_bytes(3, "little"))
    with wave.open(str(wave_path), "wb") as out:
        out.setparams((channels, width, rate, nframes, "NONE", "not compressed"))
        out.writeframes(pcm)
    path = directory / (name + ".aaf")
    with aaf2.open(str(path), "w", sector_size=sector, extensions=False) as f:
        master = f.create.MasterMob("Synthetic Tone")
        f.content.mobs.append(master)
        source_slot = master.import_audio_essence(str(wave_path), offline=not embed)
        if not embed:
            source_mob = source_slot.segment.mob
            locator = f.create.NetworkLocator()
            locator["URLString"].value = "file:///Volumes/Foreign/Synthetic/tone.wav"
            source_mob.descriptor["Locator"].append(locator)
        comp = f.create.CompositionMob("Synthetic Arrangement")
        f.content.mobs.append(comp)
        slot = comp.create_sound_slot(rate)
        slot.name = "PCM edits"
        # 10 ms gap, 20 ms taken from 5 ms, then 15 ms gap and 10 ms taken from 30 ms.
        # 44.1 kHz uses integer sample units with exact 10/20 ms and an odd trim position.
        spans = (rate // 100, rate // 50, rate * 15 // 1000, rate // 100)
        start_a, start_b = rate * 5 // 1000, rate * 30 // 1000
        slot.segment.components.append(f.create.Filler("sound", spans[0]))
        slot.segment.components.append(master.create_source_clip(source_slot.slot_id, start=start_a, length=spans[1]))
        slot.segment.components.append(f.create.Filler("sound", spans[2]))
        slot.segment.components.append(master.create_source_clip(source_slot.slot_id, start=start_b, length=spans[3]))
        slot.segment.length = sum(spans)
        if embed:
            # An unsupported Selector lane must be skipped, not flattened into fake timing.
            other = comp.create_sound_slot(rate)
            other.name = "Unsupported selector"
            selected = master.create_source_clip(source_slot.slot_id, start=0, length=rate // 100)
            selector = f.create.Selector("sound", rate // 100)
            selector["Selected"].value = selected
            other.segment.components.append(selector)
            other.segment.length = rate // 100
    if sector == 512:
        # pyaaf2 1.7.1 emits version 4 even for 512-byte sectors, which MS-CFB
        # specifies as version 3. Normalize the header only; FAT/objects unchanged.
        raw = bytearray(path.read_bytes())
        struct.pack_into("<H", raw, 26, 3)
        struct.pack_into("<I", raw, 40, 0)
        path.write_bytes(raw)
    with aaf2.open(str(path), "r") as f:
        comp = list(f.content.compositionmobs())[0]
        slot = comp.slots[0]
        clips = [c for c in slot.segment.components if isinstance(c, aaf2.components.SourceClip)]
        assert [(c.start, c.length) for c in clips] == [(start_a, spans[1]), (start_b, spans[3])]
        assert len(slot.segment.components) == 4
        if embed:
            assert next(iter(f.content.essencedata)).open().read() == pcm
    (HERE / (name + ".aaf.gz")).write_bytes(gzip.compress(path.read_bytes(), compresslevel=9, mtime=0))


with tempfile.TemporaryDirectory() as path:
    directory = pathlib.Path(path)
    write_fixture(directory, "aaf-linked", 48000, 1, 2, 512, False)
    write_fixture(directory, "aaf-embedded", 44100, 2, 3, 4096, True)
