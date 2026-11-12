# BreakBoss port notes

BreaKing (the BreakBoss app, tabdanger/BreakBoss at fc8060d), first brought in with tools/port_app.py on 2026-11-12. DAWBREAKER owns this code now: edit it here, never re-port over it. Glue: Stock/BreaKingStock.swift (instance, MIDI + clock driver, automation, Learn MIDI); its AUv3 is replaced through Stock/BuiltInApps.swift.

Changed here after the import (DAWBREAKER only):
- BBKnockParams.swift: `Comparable.clamped` removed (Red Clip's in RCClipDSP.swift is the module's one).
- BBPersistence.swift: `KnockFolders.documents` is Documents/BreaKing, so BreaKing's Samples / Kits / Presets / Exports never mix with the DAW's folders of the same names.
- BBPadRecorder.swift: recording a pad switches the DAW's audio session to record only if it isn't already, keeping its options, and puts it back after; the buffer size is never touched.
- BBStockSampleLibrary.swift / BBSampleNames.swift: the 600 stock sounds BreaKing shares with DAWBREAKER's drum kits are bundled once, in Resources/DrumKits/Samples; the manifest finds them there. Resources/BreakBoss/StockSamples holds the other 396 plus the manifest and name tables.
- BBGrooveGenerator.swift: GrooveEvent's `feel` is marked `// not decoded:` for tools/projectrecall (it is the engine's played copy only and was never saved).
- BBModeProcessor.swift / BBDSPBasics.swift (CPU, same samples out, checked by tools/breaking's checksums): BusProcessor and MasterBus run each block from locals and store back after it; WARP's state is a struct (Warp) run from a local; the plate's delay lines and diffusers use raw buffers instead of arrays; interpolated reads skip the integer divide; HalfBandOversampler runs both channels at once (SIMD2) from mirrored raw-pointer rings, split into up / down so the nonlinearity inlines. Every mode averages well under 2 % of one core with every FX on.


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
