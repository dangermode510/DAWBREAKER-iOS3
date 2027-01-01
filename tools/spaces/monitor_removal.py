"""Verify retired device controls and the unchanged project-owned insert wiring."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[2] / 'DAWBREAKER.swiftpm'
read = lambda path: (root / path).read_text()
settings = read('UI/SettingsAppPanes.swift')
mixer = read('UI/AltMixer.swift')
app = read('Model/Settings.swift')
engine = read('Engine/AudioEngine.swift')
panel = read('UI/SpacesPanel.swift')
stock = read('Stock/Kit/KitEffects.swift')
state = read('Stock/Kit/SpacesStock.swift')
monitor = read('Engine/SpacesMonitor.swift')

checks = {
    'app settings does not expose SPACES': all(x not in settings for x in ['showSpaces', 'OPEN SPACES', 'Monitor Translation', 'SettingsSection(header: "Spaces"', 'SpacesPanel(']),
    'mixer monitor does not expose SPACES': all(x not in mixer for x in ['showSpaces', 'spacesSettings', 'Open Spaces monitoring', 'Text("SPACES")', 'SpacesPanel(']),
    'mixer master/monitor controls remain': all(x in mixer for x in ['MixerPluginSlots(state: state, rows: slotRows)', 'Text("MASTER")', 'Text("MON")', 'Text("MONO")', 'Text("DIM")', 'name: "Master volume"', 'name: "Monitor level"', 'pointKey("PRE"', 'pointKey("POST"']),
    'app settings keeps other monitoring and engine controls': all(x in settings for x in ['inputMonitoringRows', 'immersiveRows', 'delayCompensationRows', 'recordingLatencyRows', 'SettingsRow(title: "Use All CPU Cores")', 'SettingsRow(title: "Software Monitoring"']),
    'device settings cannot be reenabled by retired UI': 'let spaces: SpacesSettings' in app and 'spaces = loadedSpaces.retiredDeviceMonitorState' in app and 'var spaces: SpacesSettings' not in app,
    'legacy measurement keys still decode': 'AppSettings.prefix + "spaces"' in app and 'AppSettings.prefix + "spacesMeasurements"' in app and '?? loadedSpaces.measurements' in app,
    'obsolete global mutator removed': all(x not in read('Model/Session+Settings.swift') for x in ['func spacesChanged(', 'var masterSpacesInstanceID']),
    'legacy device engine route now stays bypassed': 'setSpaces(AppSettings.shared.spaces)' in engine and 'guard settings.enabled else { return .silent }' in monitor and 'engine.setSpaces(AppSettings.shared.spaces)' in read('Model/Session.swift'),
    'SPACES face requires an actual plugin instance': 'init(instance: KitInstance)' in panel and 'private let pluginInstance: KitInstance\n' in panel and 'AppSettings.shared' not in panel and 'pluginInstance == nil' not in panel and 'pluginInstance != nil' not in panel,
    'normal insert face and catalog remain available': 'AnyView(SpacesPanel(instance: instance))' in stock and 'KitEffects.spaces' in read('Tests/SpacesSelfTest.swift') and 'static let spaces: [StockFactoryPreset]' in read('Model/StockFactoryPresets.swift'),
    'insert control bindings and state retained': all(x in panel for x in ['pluginModel.set("spaces.enabled"', 'pluginModel.set("spaces.room"', 'pluginModel.set("spaces.brightness"', 'pluginModel.set("spaces.autoBypass"', 'SpacesPluginState.update(settings, model: pluginModel)', 'Import measurement…']) and 'settings.enabled = values[SpacesFX.enabled] >= 0.5' in state,
    'saved insert state never uses device retirement helper': 'retiredDeviceMonitorState' not in state and 'retiredDeviceMonitorState' not in stock,
    'only explicit stock insert creates SpacesPanel': [(p.relative_to(root).as_posix(), len(re.findall(r'\bSpacesPanel\(', p.read_text()))) for p in root.rglob('*.swift') if re.search(r'\bSpacesPanel\(', p.read_text())] == [('Stock/Kit/KitEffects.swift', 1)],
}
for label, ok in checks.items():
    if not ok:
        raise SystemExit('FAIL: ' + label)
print(f'SPACES control-room source wiring: {len(checks)}/{len(checks)} passed')
