from pathlib import Path
root = Path(__file__).resolve().parents[2] / "DAWBREAKER.swiftpm"
host = (root / "Engine/AUv3Host.swift").read_text()
engine = (root / "Engine/AudioEngine.swift").read_text()
session = (root / "Model/Session.swift").read_text()
controls = (root / "Model/Session+PluginControls.swift").read_text()
midi = (root / "Model/Session+MIDILearn.swift").read_text()
mailbox = (root / "Engine/AUv3ParameterChanges.swift").read_text()
callback = host[host.index("parameterToken = tree.token(byAddingParameterObserver:"):host.index("/// Main thread: ownership ends")]
assert "batch.recordMove(address)" in callback and "batch.recordTouch(event.address)" in callback
assert not any(x in callback for x in ["DispatchQueue", "NSLock", "Set<", "weak self", "tree.parameter", "Timer("])
for producer in [mailbox[mailbox.index("func recordMove"):mailbox.index("func recordTouch")], mailbox[mailbox.index("func recordTouch"):mailbox.index("func drain")]]:
    assert not any(x in producer for x in ["NSLock", "DispatchQueue", "new ", "Set<", ".append(", "Timer("])
assert "unit.observe(\\.parameterTree" in host
assert "observedParameterTree?.removeParameterObserver(token)" in host
assert "RunLoop.main.add(timer, forMode: .common)" in host
assert host.count("Timer(timeInterval:") == 1
assert "guard work.take() else { return }" in host
assert "cleanupTicks >= 60" in host
assert "if unit.component" not in callback
assert engine.count(".stopParameterObservation()") == 4
assert engine.count("self.units[instanceID] === u") == 4
assert "self.auv3ControlCache[instance] = nil" in session and "c.revision == u.parameterTreeRevision" in controls
assert "AUv3ObserverPump.shared.drain()" in midi
print("AUv3 observer host integration source checks passed")
