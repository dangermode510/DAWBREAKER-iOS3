from pathlib import Path
import re
root=Path(__file__).resolve().parents[2]/'DAWBREAKER.swiftpm'
engine=(root/'Engine/AudioEngine.swift').read_text()
assert len(re.findall(r'(?m)^\s*sampleRate\s*=', engine))==1
assert 'sampleRate = hz' in engine
assert 'var inputSampleRate: Double { sampleRate }' in engine
assert 'let format = input.outputFormat(forBus: 0)' in engine
assert 'projectRate: sampleRate' in engine
assert 'rateConverters[pair].convert' in engine
assert 'if tap.enabled { tap.ring.push(a, b, count: n) }' in engine
assert 'if samplerTap.enabled { samplerTap.ring.push(a, b, count: n) }' in engine
assert 'outboard.pushReturn(pair: pair, a, b, frames: n)' in engine
route=engine.split('private func restartAfterConfigurationChange(inPass: Bool)')[1].split('private func startDevice()')[0]
assert 'rebuildProcessorsOnNextApply' not in route and 'sampleRate =' not in route
assert 'inputRing.clear()' in route
assert 'AVAudioSourceNode(format: format)' in engine and 'hardware.sampleRate, channelLayout: layout' in engine
assert 'daw_live_input_process' in (root/'Engine/AudioInput.swift').read_text()
print('live route wiring: 13 project clock, input/capture/return, output SRC and reset invariants passed')
# Detect the full-block discontinuity at its origin, never modifying PCM used by recording.
assert 'let read = inputRing.popWithStatus' in engine
assert 'inputFramesDropped = read.dropped' in engine
assert 'inputFramesDropped > 0, want > 0' in engine
assert 'if want == 0 { monitorSplice.reset() }' in engine
assert 'monitorSplice.blend(left: inputL[i] * g, right: inputR[i] * g)' in engine
ring=(root/'Engine/AudioInput.swift').read_text()
assert 'dropped = trimLocked(keeping: keeping)' in ring
assert 'return (n, dropped)' in ring
assert 'snap.anyInputMonitor && !takeLive' in engine
print('monitor splice wiring: 8 trim, safety mute, recording and blend invariants passed')
