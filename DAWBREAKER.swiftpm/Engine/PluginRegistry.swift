// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import AudioToolbox
import Combine
import Foundation
import UIKit

// MARK: - What is installed on this iPad
//
// Scans the system's Audio Unit registry for v3 instruments, MIDI processors and audio
// effects, groups them by company name, and rescans when an app is installed or removed.
// Main thread only; the engine never touches this.

struct InstalledPlugin: Identifiable, Hashable {
    var id: String { component.fourCharCodes }
    let component: AUv3Component
    let kind: PluginKind
    let isSandboxSafe: Bool
}

struct PluginCompany: Identifiable {
    var id: String { name }
    let name: String
    let plugins: [InstalledPlugin]
}

final class PluginRegistry: ObservableObject {
    @Published private(set) var instruments: [PluginCompany] = []
    @Published private(set) var midiEffects: [PluginCompany] = []
    @Published private(set) var audioEffects: [PluginCompany] = []
    @Published private(set) var totalCount = 0
    @Published private(set) var lastScan: Date? = nil
    /// Each Audio Unit's own app icon (as the system reports it), keyed by `InstalledPlugin.id`.
    /// Kept across rescans so icons are only fetched once per plug-in.
    @Published private(set) var icons: [String: UIImage] = [:]

    func icon(for plugin: InstalledPlugin) -> UIImage? { icons[plugin.id] }

    /// A developer folder shows its app's icon: the first plug-in in it that has one.
    func icon(for company: PluginCompany) -> UIImage? {
        for p in company.plugins { if let i = icons[p.id] { return i } }
        return nil
    }

    private var observers: [NSObjectProtocol] = []

    init() {
        rescan()
        observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioUnitComponentManager.registrationsChangedNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.rescan() })
        // iPadOS can hand back an empty list on the very first query, before the audio session
        // is up and the extension registry has woken. Look again once the engine is running,
        // and every time the app comes back to the front (e.g. after installing a plug-in).
        observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.rescan() })
        for delay in [1.0, 4.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.totalCount == 0 else { return }
                self.rescan()
            }
        }
    }

    /// Danger Audio's own apps installed as AUv3s (MS26, Red Clip, Console E, CPTP).
    /// They are shown as stock, ahead of other companies, until each is compiled into the DAW.
    /// BreakBoss is removed from DAWBREAKER entirely (2026-11-06): its AUv3, if the BreakBoss app is installed on the iPad, is never listed.
    /// MS26 is compiled in (Stock/MS26): the MS26 app's AUv3 is never listed either (MS26Stock.isAppAUv3).
    static func isBreakBoss(_ c: AUv3Component) -> Bool {
        let n = (c.name + " " + c.manufacturerName).lowercased().replacingOccurrences(of: " ", with: "")
        return n.contains("breakboss")
    }

    static func isDangerAudio(_ c: AUv3Component) -> Bool {
        c.manufacturerName.lowercased().contains("danger") || AUv3Component.fourCC(c.manufacturer) == "Tdgr"
    }

    func stock(for kind: PluginKind) -> [InstalledPlugin] {
        companies(for: kind).flatMap { $0.plugins }.filter { PluginRegistry.isDangerAudio($0.component) }
    }

    func companies(for kind: PluginKind) -> [PluginCompany] {
        switch kind {
        case .instrument: return instruments
        case .midiEffect: return midiEffects
        case .audioEffect: return audioEffects
        }
    }

    func isInstalled(_ c: AUv3Component) -> Bool {
        let all = instruments + midiEffects + audioEffects
        return all.contains { company in
            company.plugins.contains { $0.component.type == c.type && $0.component.subType == c.subType && $0.component.manufacturer == c.manufacturer }
        }
    }

    func rescan() {
        let manager = AVAudioUnitComponentManager.shared()
        var byKind: [PluginKind: [InstalledPlugin]] = [:]
        var foundIcons = icons
        for kind in PluginKind.allCases {
            for type in kind.audioUnitTypes {
                let wanted = AudioComponentDescription(componentType: type, componentSubType: 0, componentManufacturer: 0,
                                                      componentFlags: 0, componentFlagsMask: 0)
                for c in manager.components(matching: wanted) {
                    // Every app-extension Audio Unit on the iPad (FabFilter, AudioKit, Moog…).
                    // The scan's descriptions do not reliably carry the v3 flag on iOS, so filter
                    // out Apple's own built-in units by manufacturer instead of by that flag.
                    let d = c.audioComponentDescription
                    guard d.componentManufacturer != kAudioUnitManufacturer_Apple else { continue }
                    let comp = AUv3Component(type: d.componentType, subType: d.componentSubType, manufacturer: d.componentManufacturer,
                                             name: c.name, manufacturerName: c.manufacturerName, version: UInt32(truncatingIfNeeded: c.version))
                    if foundIcons[comp.fourCharCodes] == nil, let img = c.icon { foundIcons[comp.fourCharCodes] = img }
                    byKind[kind, default: []].append(InstalledPlugin(component: comp, kind: kind, isSandboxSafe: c.isSandboxSafe))
                }
            }
        }
        // Fallback: the raw AudioComponent registry, in case the manager's list comes back empty
        // (seen on some iPadOS versions until the first query wakes the extension registry).
        if byKind.values.allSatisfy({ $0.isEmpty }) {
            for kind in PluginKind.allCases {
                for type in kind.audioUnitTypes {
                    var desc = AudioComponentDescription(componentType: type, componentSubType: 0, componentManufacturer: 0, componentFlags: 0, componentFlagsMask: 0)
                    var comp = AudioComponentFindNext(nil, &desc)
                    while let c = comp {
                        var d = AudioComponentDescription()
                        AudioComponentGetDescription(c, &d)
                        var cfName: Unmanaged<CFString>?
                        AudioComponentCopyName(c, &cfName)
                        let full = (cfName?.takeRetainedValue() as String?) ?? "Audio Unit"
                        // Names come as "Manufacturer: Plug-in".
                        let parts = full.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                        let maker = parts.count == 2 ? parts[0] : AUv3Component.fourCC(d.componentManufacturer)
                        let name = parts.count == 2 ? parts[1] : full
                        var version: UInt32 = 0
                        AudioComponentGetVersion(c, &version)
                        if d.componentManufacturer != kAudioUnitManufacturer_Apple {
                            let ac = AUv3Component(type: d.componentType, subType: d.componentSubType, manufacturer: d.componentManufacturer,
                                                   name: name, manufacturerName: maker, version: version)
                            byKind[kind, default: []].append(InstalledPlugin(component: ac, kind: kind, isSandboxSafe: true))
                            if foundIcons[ac.fourCharCodes] == nil, let img = AudioComponentGetIcon(c, 64) { foundIcons[ac.fourCharCodes] = img }
                        }
                        comp = AudioComponentFindNext(c, &desc)
                    }
                }
            }
        }
        func grouped(_ list: [InstalledPlugin]) -> [PluginCompany] {
            var map: [String: [InstalledPlugin]] = [:]
            for p in list where !PluginRegistry.isBreakBoss(p.component) && !MS26Stock.isAppAUv3(p.component) { map[p.component.manufacturerName, default: []].append(p) }
            return map.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.map { name in
                PluginCompany(name: name, plugins: map[name]!.sorted { $0.component.name.localizedCaseInsensitiveCompare($1.component.name) == .orderedAscending })
            }
        }
        instruments = grouped(byKind[.instrument] ?? [])
        midiEffects = grouped(byKind[.midiEffect] ?? [])
        audioEffects = grouped(byKind[.audioEffect] ?? [])
        if foundIcons.count != icons.count { icons = foundIcons }
        totalCount = (byKind[.instrument]?.count ?? 0) + (byKind[.midiEffect]?.count ?? 0) + (byKind[.audioEffect]?.count ?? 0)
        lastScan = Date()
    }
}
