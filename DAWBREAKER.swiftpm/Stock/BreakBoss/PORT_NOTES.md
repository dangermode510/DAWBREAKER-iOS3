# BreakBoss port notes

BreaKing (the BreakBoss app, tabdanger/BreakBoss at fc8060d), first brought in with tools/port_app.py on 2026-11-12. DAWBREAKER owns this code now: edit it here, never re-port over it. Glue: Stock/BreaKingStock.swift (instance, MIDI + clock driver, automation, Learn MIDI); its AUv3 is replaced through Stock/BuiltInApps.swift.

Removed from DAWBREAKER 2026-11-13 and brought back 2026-11-17 as the stock drum-pad instrument (Face 1 only). Its data (PatternBank.json, KnockLayout.json, StockSamples/*.json, BBFactoryKits.swift) is a snapshot of the app at 5307642; there is no re-sync tool for it any more (tools/drumkits/sync_breakboss.py rebuilds only the Step Sequencer's kits). Bring later app changes by hand.

Changed here after the import (DAWBREAKER only):
- BBStockSampleLibrary.swift: m4a and flac stock sounds are accepted too; `sharedFolders` is a static the loader and SampleLoader.stockFile share. A "<name>.wav" in the manifest is found by its Apple Lossless "<name>.caf" in either folder.
- BBAudioFiles.swift: `SampleLoader.stockFile` (from BreakBoss 1014474) reads the .caf for a stock .wav name in the StockSamples folder AND in the shared drum kit samples (`stockFolderPaths`).
- BBKnockSelfTestSounds.swift: DAWBREAKER's own one-shots (bke_*) stay WAV, so the Apple Lossless / stock_pcm checks skip them.
- Synced code from BreakBoss 5307642 (2026-11-12): AudioFiles, StockSampleLibrary, PatternBank (Vol 5-8 cases, Vol 8 Vintage-only), PortablePreset, KnockSelfTestPresets, KnockSelfTestSounds.
- BBKnockParams.swift: `Comparable.clamped` removed (Red Clip's in RCClipDSP.swift is the module's one).
- BBPersistence.swift: `KnockFolders.documents` is Documents/BreaKing, so BreaKing's Samples / Kits / Presets / Exports never mix with the DAW's folders of the same names.
- BBPadRecorder.swift: recording a pad switches the DAW's audio session to record only if it isn't already, keeping its options, and puts it back after; the buffer size is never touched.
- BBStockSampleLibrary.swift / BBSampleNames.swift: the 600 stock sounds BreaKing shares with DAWBREAKER's drum kits are bundled once, in Resources/DrumKits/Samples; the manifest finds them there. Resources/BreakBoss/StockSamples holds the other 396 plus the manifest and name tables.
- BBGrooveGenerator.swift: GrooveEvent's `feel` is marked `// not decoded:` for tools/projectrecall (it is the engine's played copy only and was never saved).
- BBModeProcessor.swift / BBDSPBasics.swift (CPU, same samples out, checked by tools/breaking's checksums): BusProcessor and MasterBus run each block from locals and store back after it; WARP's state is a struct (Warp) run from a local; the plate's delay lines and diffusers use raw buffers instead of arrays; interpolated reads skip the integer divide; HalfBandOversampler runs both channels at once (SIMD2) from mirrored raw-pointer rings, split into up / down so the nonlinearity inlines. Every mode averages well under 2 % of one core with every FX on.
- BK one-shot kits (2026-11-12, DAWBREAKER only): 1277 one-shots `bke_<kind>_<nnn>` (named "BK NO n KIND", 808s with their key) and 28 kits `bk-<style>-a` / `-b` (BBFactoryKits.swift after san-mateo, seeds 2001-2028) in manifest.json and sample_names.json. The sounds are stored once, as Apple Lossless, with the Step Sequencer's samples (Resources/DrumKits/Samples; source of truth tools/drumkits/own_kits.json). Checked by tools/breaking/check.sh (R BREAKING SOUNDS) and the in-app self-tests.
- 2026-11-17 (DAWBREAKER only): no Face 2. BBFaceplateView opens nothing from the slider, the piano-keys button or a held pad in LOOP mode (a held pad opens its sound panel); the tutorial's Face 2 steps are gone. The sequencer files (BBSequencer*.swift, BBSeq*.swift) are still compiled because Face 1 shares controls with them (SeqPress, MetalTone, KnobHUD…) but nothing opens SequencerView.
- 2026-11-17: pads on C3 up (`Pad.firstNote` 48, `Pad.notes` 48-59), the 808 on C4-C7 (`Pad.bassRootNote` 72, `Pad.bassNoteRange` 60...96); the default pad map, MIDI out notes, MIDI file import / export and every self-test follow. Pads take drops from DAWBREAKER's Library (`DragPayload`, BBScopeAndPads.swift `handleDrop` / `PadDrop`).


Source: /home/user/tabdanger/breakboss/BreakBoss.swiftpm
Excluded: BreakBossApp.swift, AppAudioHost.swift

## Renamed top-level names (collided with the DAW or another stock plug-in)

- `Biquad` → `BBBiquad`
- `FaceSlider` → `BBFaceSlider`
- `FaceplateView` → `BBFaceplateView`
- `HostTiming` → `BBHostTiming`
- `KitDefinition` → `BBKitDefinition`
- `KnobControl` → `BBKnobControl`
- `MusicScale` → `BBMusicScale`
- `PowerButton` → `BBPowerButton`
- `SampleBuffer` → `BBSampleBuffer`
- `TwoFingerTap` → `BBTwoFingerTap`

## Extensions in this app (check for duplicate members across the module)

- `extension Color` in BKHardware.swift
- `extension Comparable` in KnockParams.swift
- `extension EnvironmentValues` in BBMenu.swift, HardwareMenu.swift, SeqControls.swift
- `extension FaceLight` in SamplerPlayhead.swift
- `extension GrooveEvent` in GrooveGenerator.swift
- `extension KitLibrary` in FactoryKits.swift
- `extension KnobControl` in FaceplateView.swift
- `extension KnockController` in FaceplateView.swift, ScaleSnap.swift
- `extension KnockFolders` in SampleNames.swift
- `extension KnockSelfTest` in KnockSelfTestPresets.swift, KnockSelfTestSampler.swift, KnockSelfTestSounds.swift, KnockSelfTestTiming.swift, KnockSelfTestTransport.swift, KnockSelfTestWorkspace.swift
- `extension Pad` in SequencerView.swift
- `extension PadSettings` in PadSettings.swift
- `extension SamplerEnvelope` in Sampler.swift
- `extension SamplerSettings` in Sampler.swift
- `extension SeqButton` in SeqControls.swift
- `extension SequencerView` in SequencerFooter.swift, SequencerGrid.swift, SequencerGridGestures.swift, SequencerLeftPanel.swift, SequencerRack.swift, SequencerRollTools.swift, SequencerTopBar.swift
- `extension SoundType` in SoundLibrary.swift
- `extension StockSampleLibrary` in SoundLibrary.swift
- `extension View` in BBMenu.swift, FaceplateView.swift, PadSoundPanel.swift, SamplerView.swift
