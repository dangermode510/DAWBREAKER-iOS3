// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Audio tracks: the Input, auto-detect, default patches
//
// An audio track holds Audio FX only (no MIDI FX, no instrument: `Track.supportsInstrument`).
// Its Input (Quick Track's Input card, the mixer strip's Input slot, Track Inspector › Input,
// UI/AudioTrackInputMenu.swift) picks two things:
//   the device      iPad Microphone, a class-compliant USB mic or interface, a wired headset or
//                   a Bluetooth headset mic. iPad uses one input at a time for the whole app, so
//                   this is the same choice as Settings › Audio › Devices › Input.
//   the channels    Input 1-2 (stereo), Input 1 or Input 2 of that device (`InputChannels`):
//                   what this track hears while monitoring and what its takes record.
// Autoselect Audio Devices (auto-detect) picks the device by `InputAutoPick` every time one is
// plugged in or pulled out (Model/Session+Settings.swift, Engine/AudioDevices.swift).
//
// Library › Audio Patches (UI/LibraryPages.swift): factory patches (`FactoryAudioPatches`) and
// yours. Hold one › Set as Default for New › Audio Track: every new audio track starts with it
// (`PatchDefaults`), Input Monitoring and Input included. The same for Software Instrument tracks.

/// Which side(s) of the device input a track hears and records, or a sidechain keys from
/// (Input 1-2 / Input 1 / Input 2). A mono mic arrives on both sides.
enum InputChannels: Int, Codable, CaseIterable {
    case stereo = 0, left, right

    var title: String { ["Input 1-2", "Input 1", "Input 2"][rawValue] }

    /// The device's left and right as this choice hears them (Input 1 or 2 alone is heard in both).
    /// `raw` is a `rawValue`; the audio thread passes it as a plain Int.
    @inline(__always) static func sides<T>(_ raw: Int, left: T, right: T) -> (left: T, right: T) {
        (raw == 2 ? right : left, raw == 1 ? left : right)
    }

    /// The choices a device offers: all three on a two-channel (or bigger) device, Input 1 alone
    /// on a mono mic. 0 channels = not known yet (the input is off): all three.
    static func offered(deviceChannels: Int) -> [InputChannels] {
        deviceChannels == 1 ? [.left] : allCases
    }

    /// What the menu shows checked: on a mono mic every choice is Input 1.
    func shown(deviceChannels: Int) -> InputChannels {
        deviceChannels == 1 ? .left : self
    }
}

// MARK: Auto-detect

/// What kind of input port iOS lists.
enum InputPortKind: Equatable {
    /// The iPad's own microphone.
    case builtIn
    /// USB (class-compliant mics and interfaces), line in, a wired headset, Thunderbolt / AVB.
    case wired
    /// A Bluetooth headset or earbuds' mic (call quality: it takes the output down with it).
    case bluetooth
}

struct InputPortInfo: Equatable {
    let uid: String
    let name: String
    let kind: InputPortKind
}

enum InputAutoPick {
    /// Autoselect's input: a wired input plugged in just now (the last one listed when several
    /// arrive together); else the wired input already in use; else any wired input; else the
    /// iPad's microphone. A Bluetooth mic is taken only when nothing else is there, so earbuds
    /// connected for listening never drop the playback to call quality. nil = no input at all.
    static func choose(_ ports: [InputPortInfo], arrived: Set<String>, current: String?) -> String? {
        let wired = ports.filter { $0.kind == .wired }
        if let new = wired.last(where: { arrived.contains($0.uid) }) { return new.uid }
        if let current, wired.contains(where: { $0.uid == current }) { return current }
        if let first = wired.first { return first.uid }
        if let mic = ports.first(where: { $0.kind == .builtIn }) { return mic.uid }
        return ports.first?.uid
    }
}

// MARK: Default patches for new tracks

/// Set as Default for New › Audio Track / Software Instrument Track. Kept in App Settings as a
/// reference: "factory:<id>" (Library › Audio Patches › Factory) or "user:<name>" (a saved patch).
/// "" = none (a new track starts empty).
enum PatchDefaults {
    static func factory(_ id: String) -> String { "factory:" + id }
    static func user(_ name: String) -> String { "user:" + name }

    /// The factory id or the saved patch's name a reference points at.
    static func factoryID(_ ref: String) -> String? { ref.hasPrefix("factory:") ? String(ref.dropFirst(8)) : nil }
    static func userName(_ ref: String) -> String? { ref.hasPrefix("user:") ? String(ref.dropFirst(5)) : nil }

    /// The reference after a saved patch is renamed (others are left as they are).
    static func renamed(_ ref: String, from old: String, to new: String) -> String {
        userName(ref) == old ? user(new) : ref
    }

    /// The reference after a saved patch is deleted: a default that pointed at it is cleared.
    static func deleted(_ ref: String, name: String) -> String {
        userName(ref) == name ? "" : ref
    }
}

/// A Library patch's identity is its validated leaf within the Patches folder,
/// not Foundation's absolute URL spelling (iOS can add or remove /private
/// during directory enumeration). Keep existing slash/colon filename mapping.
enum PatchDiskName {
    static func leaf(_ name: String, ext: String = "dbpatch") -> String {
        name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") + "." + ext
    }

    static func displayName(_ savedName: String, fileLeaf: String, ext: String = "dbpatch") -> String {
        leaf(savedName, ext: ext) == fileLeaf ? savedName : (fileLeaf as NSString).deletingPathExtension
    }
}
