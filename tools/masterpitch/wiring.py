from pathlib import Path
a=Path(__file__).resolve().parents[2]/"DAWBREAKER.swiftpm"
entries=[
("Model/Project.swift","var masterPitchSemitones: Int = 0"),
("Model/Project.swift","decodeIfPresent(Int.self, forKey: .masterPitchSemitones)"),
("Model/Session+TrackPlayback.swift",'edit("Master Pitch") { $0.masterPitchSemitones = v }'),
("UI/TracksAreaView.swift","masterPitchKey.padding(.trailing, 10)"),
("UI/TrackInspectorPanel.swift","session.toggleMasterPitchExemption(track.id)"),
("Engine/AudioEngine.swift","project.masterPitchDelta(track, clip: clip)"),
("Engine/AudioEngine.swift","masterPitch.buffer(source: original, semitones: shift"),
("Engine/AudioEngine.swift","entry.masterPitchSemitones = sampler == nil"),
("Engine/AudioEngine.swift","project.masterPitchSamplerDelta(track, patch: sampler.patch)"),
("Engine/AudioEngine.swift","MasterPitchRules.shiftedMask(project.key.mask, by: heardShift)"),
("Engine/AudioEngine.swift","regionTranspose.isRendering || flex.isRendering || noteTune.isRendering || masterPitchPreparing"),
("Engine/AudioEngine.swift","if clipRenderFailed || offlineCancel.isSet"),
("Engine/FlexCache.swift","var regionTranspose: Int = 0"),
("Stock/QuickSamplerStock.swift","runtime = QSRuntime(buffer: pitchSource"),
("Stock/QuickSamplerStock.swift","syncRegionStretch(source: pitchSource"),
("Model/Session+Tracks.swift","withStates.stampMasterPitch"),
("Model/Session+BounceInPlace.swift","solo.stampMasterPitch"),
("Model/Session+Arrangement.swift","only.stampMasterPitch"),
("Model/Session+JoinRegions.swift","only.stampMasterPitch"),
("Model/Session+AudioClipMenu.swift","engine.whenClipRenderReady"),
("Model/Session+AudioClipMenu.swift","MasterPitchRender.render(source: b, semitones: exportShift"),
("Model/Session+BeatSequencer.swift","masterPitchBaked: source?.baked"),
("Model/Session+BeatSequencer.swift","MasterPitchRules.importedDrumClassification(url"),
("Stock/QuickSamplerStock.swift","sampleUnavailable"),
("Stock/QuickSamplerStock.swift","failedStretch != nil"),
("Model/Project+MasterPitch.swift","if let pad = lane.pad, pad != .bass808"),
("Model/Project+MasterPitch.swift","instrumentCategory == .drums"),
("Model/Project+MasterPitch.swift","patch.masterPitchDrum ??"),
("Model/HeaderDrop.swift","patch.masterPitchBakedSemitones = masterPitchBaked"),
]
for name,needle in entries:
    assert needle in (a/name).read_text(),(name,needle)
g=(a/"Engine/AudioGraph.swift").read_text()
assert g.index("midiOutCount = count") < g.index("transposer.events(midi") < g.index("synth.render(block, midi:")
assert "rollEventCapacity + MasterPitchMIDI.transitionCapacity" in g and "3 * (keys + MIDIActiveTable.liveCapacity) + 8 * MIDIActiveTable.liveCapacity + 64" in (a/"Engine/MasterPitchMIDI.swift").read_text()
print(f"Master Pitch wiring: {len(entries)+2} checks passed")
