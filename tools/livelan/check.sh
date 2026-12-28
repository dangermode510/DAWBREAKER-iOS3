#!/bin/sh
# Foundation-only protocol, exact stored MIDI model fields and target-specific overlay.
# UIKit/MultipeerConnectivity, native graph scheduling and physical Wi-Fi need Xcode/iPad validation.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
  echo "import Foundation"
  # Stand-ins only for Region's unrelated fields; their actual defaults/types are copied below.
  for name in MidiControl AudioTake MidiRegionTake ChordMark WarpMarker; do
    echo "struct $name: Codable, Equatable {}"
  done
  echo "enum TrackColor: String, Codable { case amber, blue }"
  echo "enum StretchMode: String, Codable { case auto }"
  echo "struct RegionParameters: Codable, Equatable {}"
  grep '^enum RegionKind:' "$app/Model/Regions.swift"
  awk '/^struct Region:/{copy=1} copy && /    var endBeats:/{print "}"; exit} copy{print}' "$app/Model/Regions.swift"
  awk '/^struct MidiNote:/,/^}/' "$app/Model/Regions.swift"
} > "$work/model.swift"
# Type-check and execute the actual coordinator with small stand-ins for the Apple UI/engine
# boundaries. Private fixture access is generated only in the temporary Linux compilation.
{
  sed '/^import Combine$/d' "$app/Model/Session+LiveLAN.swift"
  awk '/^final class UndoHistory: ObservableObject \{/,/^}/' "$app/Model/ProjectStore.swift"
  cat "$here/controller-fixture.swift"
} > "$work/controller.swift"
"$swiftc" -O "$app/Model/LiveLANProtocol.swift" "$app/Model/MIDI2Voice.swift" "$work/model.swift" "$work/controller.swift" "$here/main.swift" -o "$work/live"
"$work/live"
for f in Model/LiveLANProtocol.swift Model/LiveLANLink.swift Model/LiveInternetCrypto.swift Model/LiveInternetLink.swift Model/Session+LiveLAN.swift \
    Model/Session.swift Model/Session+Controls.swift Model/Session+PluginControls.swift Model/Session+Transport.swift \
    Model/Session+Files.swift Model/GlobalFXBypass.swift Model/Session+Record.swift Model/Session+Export.swift \
    Model/Session+Settings.swift Model/Session+Sends.swift Stock/MS26/MSAudioEngineHost.swift UI/LiveLANWindow.swift UI/RootView.swift UI/ShellBars.swift; do
    "$swiftc" -frontend -parse "$app/$f"
done
python3 - "$app" <<'PY'
import pathlib, plistlib, sys
root = pathlib.Path(sys.argv[1])
def has(path, text):
    assert text in (root/path).read_text(), (path, text)
has("Model/Session.swift", "liveLAN?.projectCommitted()")
has("Model/Session+Controls.swift", "liveLAN?.parameterChanged(instance: instance, id: id, value: stored)")
has("Model/Session+Controls.swift", "liveLAN?.gestureEnded()")
has("Model/Session+Transport.swift", "liveLAN?.routeTransport(playing: true")
has("Model/Session+Transport.swift", "liveLAN?.routeTransport(playing: false")
has("Model/Session+Files.swift", "liveLAN?.beforeStartingAnotherProject()")
has("UI/ShellBars.swift", 'Button("DAWBREAKER LIVE…")')
has("UI/RootView.swift", "LiveLANWindow(controller: live")
has("Model/Session+LiveLAN.swift", "session.commit(visualProject)")
has("Model/Session+LiveLAN.swift", "session.setParameter(instance: manifest.trim")
has("Model/Session+LiveLAN.swift", "session.history.patchAll(change)")
has("Model/Session+LiveLAN.swift", "session.saveBeforeLeaving()")
has("Model/LiveLANLink.swift", "encryptionPreference: .required")
has("Model/LiveLANLink.swift", "with: .reliable")
has("Model/LiveLANLink.swift", "withContext: Data(room.uuidString.utf8)")
has("Model/LiveLANLink.swift", "HMAC<SHA256>.isValidAuthenticationCode")
has("Model/Session+LiveLAN.swift", "pending.filter { $0.key > guestWatermark }")
has("Model/Session+LiveLAN.swift", "fingerprint(p, manifest: manifest) == baseline")
has("Model/Session+LiveLAN.swift", "session.commit(engineProject)")
has("Model/GlobalFXBypass.swift", 'endForUnsupportedRuntime("Global FX bypass")')
has("Model/Session+Record.swift", 'endForUnsupportedRuntime("Recording")')
has("Model/Session+Export.swift", 'endForUnsupportedRuntime("Offline rendering")')
has("Model/Session+LiveLAN.swift", "announceGuestReady")
has("Model/Session+LiveLAN.swift", "polyphonic: true")
has("Stock/MS26/MSAudioEngineHost.swift", "setPolyphonic(state.polyphonic, persistPreference: false)")
p = plistlib.loads((root/"Info.plist").read_bytes())
assert "_daw-live._tcp" in p["NSBonjourServices"]
assert "_apple-midi._udp" in p["NSBonjourServices"]
assert "LIVE" in p["NSLocalNetworkUsageDescription"]
for path in (root/"Engine").rglob("*.swift"):
    assert "LiveLAN" not in path.read_text(), f"Unexpected network coupling: {path}"
print("LIVE LAN entry points, engine isolation, and local-network permission: OK")
PY
