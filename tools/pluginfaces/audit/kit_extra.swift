// The stock Audio FX that StudioFXSuite.swift builds itself, and DOWNSHIFT (audit.sh adds the rest).
dump("DOWNSHIFT", DownshiftParam.specs)
dump("BPM COUNTER", StudioAnalyzers.bpmParams.map(\.spec))
dump("CORRELATION METER", StudioAnalyzers.correlationParams.map(\.spec))
dump("I/O", Outpost.params.map(\.spec))
dump("PHASE DISTORTION", StudioPhaseDistortion.params.map(\.spec))
dump("MULTI-TAP DESIGNER", TapGrid.params.map(\.spec))
dump("SAMPLE DELAY", Offset.params.map(\.spec))
