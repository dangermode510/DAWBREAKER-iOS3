from pathlib import Path
a=Path(__file__).resolve().parents[2]/"DAWBREAKER.swiftpm"
engine=(a/"Engine/AudioEngine.swift").read_text()
assert "audioTransposeBuffers" not in engine
region=engine[engine.index("private func regionBuffer"):engine.index("var clipFile:")]
assert "regionTranspose.buffer(source: raw" in region and "pitchShifted(" not in region
assert "regionTranspose: renderedTranspose" in region
assert "regionTranspose.beginApply()" in engine and "regionTranspose.endApply()" in engine
assert "clips.beginProject(project.id)" in engine and "regionTranspose.removeAll()" in engine
assert "noteTune.removeAll()" in engine and "flex.removeAll()" in engine
assert "guard clipRenderPreparing else" in engine and "if clipRenderFailed || offlineCancel.isSet" in engine
assert "if !self.clipRenderPreparing" in engine and "self.applyNow(p)" in engine
clipmenu=(a/"Model/Session+AudioClipMenu.swift").read_text()
assert "engine.whenClipRenderReady" in clipmenu and "guard !engine.clipRenderFailed" in clipmenu
session=(a/"Model/Session.swift").read_text()
assert "engine.regionTranspose.onReady" in session and "self.engine.apply(self.project)" in session
assert "REGION TRANSPOSE FAILED" in session
print("Audio cache integration: 13 checks passed")
