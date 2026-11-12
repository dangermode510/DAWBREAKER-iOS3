// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: audio tracks (Model/AudioTrackInput.swift), R AUDIO TRACK
//
// Pure (no Session, no engine): the Input's sides, what a device offers, Autoselect's pick when
// devices come and go, and the default-patch references. Also run on Linux by
// tools/audiotrack/check.sh. The session checks (Audio FX only, the Input on a track, default
// patches on new tracks, Input Monitoring in patches) are in SelfTest.audioTrackRegressions.

enum AudioTrackSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // Input 1-2 / Input 1 / Input 2.
        check(InputChannels.sides(0, left: "L", right: "R") == ("L", "R"), "R AUDIO TRACK: Input 1-2 hears left and right")
        check(InputChannels.sides(1, left: "L", right: "R") == ("L", "L"), "R AUDIO TRACK: Input 1 is heard in both sides")
        check(InputChannels.sides(2, left: "L", right: "R") == ("R", "R"), "R AUDIO TRACK: Input 2 is heard in both sides")
        check(InputChannels.sides(-1, left: "L", right: "R") == ("L", "R"), "R AUDIO TRACK: a channel's sidechain key (−1) keeps both sides")
        check(InputChannels.allCases.map(\.title) == ["Input 1-2", "Input 1", "Input 2"], "R AUDIO TRACK: the Input choices must read Input 1-2 / Input 1 / Input 2")
        check(InputChannels.offered(deviceChannels: 1) == [.left] && InputChannels.offered(deviceChannels: 2) == InputChannels.allCases
              && InputChannels.offered(deviceChannels: 0) == InputChannels.allCases,
              "R AUDIO TRACK: a mono mic offers Input 1 only; a stereo device (or one not known yet) all three")
        check(InputChannels.stereo.shown(deviceChannels: 1) == .left && InputChannels.right.shown(deviceChannels: 2) == .right,
              "R AUDIO TRACK: on a mono mic every choice shows as Input 1")
        check(InputChannels(rawValue: 1) == .left, "R AUDIO TRACK: sidechain keys saved as Input 1 still open as Input 1")

        // Autoselect (auto-detect).
        let mic = InputPortInfo(uid: "mic", name: "iPad Microphone", kind: .builtIn)
        let usb = InputPortInfo(uid: "usb", name: "USB Mic", kind: .wired)
        let iface = InputPortInfo(uid: "iface", name: "Interface", kind: .wired)
        let bt = InputPortInfo(uid: "bt", name: "Earbuds", kind: .bluetooth)
        check(InputAutoPick.choose([mic], arrived: ["mic"], current: nil) == "mic", "R AUDIO TRACK: alone, the iPad Microphone is the input")
        check(InputAutoPick.choose([mic, usb], arrived: ["usb"], current: "mic") == "usb", "R AUDIO TRACK: a USB mic plugged in is taken at once")
        check(InputAutoPick.choose([mic, usb, iface], arrived: ["iface"], current: "usb") == "iface", "R AUDIO TRACK: the device plugged in last wins")
        check(InputAutoPick.choose([mic, usb, iface], arrived: [], current: "usb") == "usb", "R AUDIO TRACK: with nothing new the wired input in use stays")
        check(InputAutoPick.choose([mic, iface], arrived: [], current: "usb") == "iface", "R AUDIO TRACK: a wired input pulled out falls to another wired one")
        check(InputAutoPick.choose([mic], arrived: [], current: "usb") == "mic", "R AUDIO TRACK: the last USB mic pulled out falls back to the iPad Microphone")
        check(InputAutoPick.choose([mic, bt], arrived: ["bt"], current: "mic") == "mic", "R AUDIO TRACK: earbuds connected never take over the iPad Microphone")
        check(InputAutoPick.choose([bt], arrived: [], current: nil) == "bt", "R AUDIO TRACK: a Bluetooth mic is used when it is the only input")
        check(InputAutoPick.choose([], arrived: [], current: nil) == nil, "R AUDIO TRACK: no inputs, no pick")
        check(InputAutoPick.choose([mic, bt, usb], arrived: ["bt", "usb"], current: "mic") == "usb", "R AUDIO TRACK: wired beats Bluetooth when both arrive")

        // Set as Default for New.
        let f = PatchDefaults.factory("vox.rock"), u = PatchDefaults.user("Lead Vox")
        check(PatchDefaults.factoryID(f) == "vox.rock" && PatchDefaults.userName(f) == nil
              && PatchDefaults.userName(u) == "Lead Vox" && PatchDefaults.factoryID(u) == nil && PatchDefaults.userName("") == nil,
              "R AUDIO TRACK: a default points at a factory patch or a saved one")
        check(PatchDefaults.renamed(u, from: "Lead Vox", to: "Lead") == PatchDefaults.user("Lead") && PatchDefaults.renamed(f, from: "vox.rock", to: "x") == f,
              "R AUDIO TRACK: renaming a saved patch carries its default; a factory default is untouched")
        check(PatchDefaults.deleted(u, name: "Lead Vox") == "" && PatchDefaults.deleted(u, name: "Other") == u,
              "R AUDIO TRACK: deleting the default patch clears the default, another patch leaves it")
    }
}
