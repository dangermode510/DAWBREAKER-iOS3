// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// The Tracks toolbar's scale keys: Snap to Scale (the project's Scale Lock) with its key and
/// scale menu, Map to White and Reject Out. They are the same switches as the Play Surface's
/// Scale Lock row (`MusicalKey.scaleLock / mapToWhites / rejectOut`, changed only through
/// `Session.setKey`), so live notes from any MIDI keyboard are fitted, mapped or dropped in the
/// engine before they reach the armed track or the recording (`MusicScale.liveNote` in
/// MidiTrackPlayer), and notes drawn or moved in the piano roll land on the scale.
/// The key menu starts on the project's key (the LCD's, e.g. D MIN).
struct ScaleSnapControls: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    /// Short labels for a narrow window.
    var compact = false

    var body: some View {
        let key = session.project.key
        HStack(spacing: 4) {
            toggle(icon: "tuningfork", label: compact ? "Scale" : "Snap to Scale", on: key.scaleLock,
                   name: "Snap to Scale", width: compact ? 74 : 122) {
                session.setKey(scaleLock: !key.scaleLock)
            }
            keyMenu(key)
            toggle(icon: "pianokeys", label: compact ? "White" : "Map to White", on: key.scaleLock && key.mapToWhites,
                   name: "Map to White", width: compact ? 72 : 116) {
                session.setKey(mapToWhites: !(key.scaleLock && key.mapToWhites))
            }
            toggle(icon: "nosign", label: compact ? "Reject" : "Reject Out", on: key.scaleLock && key.rejectOut,
                   name: "Reject Out", width: compact ? 74 : 104) {
                session.setKey(rejectOut: !(key.scaleLock && key.rejectOut))
            }
        }
    }

    /// One switch: icon and label, lit while on.
    private func toggle(icon: String, label: String, on: Bool, name: String, width: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            AltKeyFace(lit: on, width: width, height: 40) {
                HStack(spacing: 4) {
                    Image(systemName: icon).font(.system(size: 15, weight: on ? .semibold : .regular))
                    Text(label).font(.system(size: 14, weight: .medium)).lineLimit(1).fixedSize()
                }
            }
        }
        .shellKeyPress()
        .accessibilityLabel(name)
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    /// The key and scale: every root, each with every scale (the project's key, as the LCD shows).
    private func keyMenu(_ key: MusicalKey) -> some View {
        Menu {
            DAWMenuChecklist(watching: session) {
                Toggle("Snap to Scale", isOn: Binding(get: { session.project.key.scaleLock }, set: { session.setKey(scaleLock: $0) }))
                Toggle("Map to White", isOn: Binding(get: { session.project.key.scaleLock && session.project.key.mapToWhites },
                                                     set: { session.setKey(mapToWhites: $0) }))
                Toggle("Reject Out", isOn: Binding(get: { session.project.key.scaleLock && session.project.key.rejectOut },
                                                   set: { session.setKey(rejectOut: $0) }))
            }
            Divider()
            KeyRootMenuItems(key: key)
        } label: {
            AltDropdownFace(text: AltShell.keyName(key), width: compact ? 110 : 140)
        }
        .accessibilityLabel("Key and scale")
        .accessibilityValue(AltShell.keyName(key))
    }
}

/// Every key: one submenu per root note listing every scale, ticked at `key` (the key menus of
/// the top bar and the function buttons).
struct KeyRootMenuItems: View {
    @EnvironmentObject var session: Session
    let key: MusicalKey

    var body: some View {
        ForEach(0..<12, id: \.self) { root in
            Menu(MusicalKey.noteNames[root]) {
                ForEach(MusicScale.all) { sc in
                    Button { session.setKey(root: root, scaleID: sc.id) } label: {
                        if key.root == root && key.scale.id == sc.id { MenuCheckedLabel(sc.name) } else { Text(sc.name) }
                    }
                }
            }
        }
    }
}
