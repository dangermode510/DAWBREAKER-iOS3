// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import SwiftUI

// MARK: - Keyboard shortcuts (Tyrone, Oct 28) — FL Studio's piano roll keys
//
// Invisible buttons that carry the key commands; they work in the app and in the plug-in
// window (when the host passes keys in). All off while a panel is open so typing a preset name
// never fires them.
//
//   Delete / ⌫        delete selection          ⇧A  select all        ⇧M  select random
//   ⌘D  duplicate     ⌘C ⌘V ⌘X (or ⌃)  copy / paste / cut            ⌃⇧I  invert selection
//   ⇧↑ ⇧↓  semitone   ⌃⇧↑ ⌃⇧↓  octave     ⇧← ⇧→  move by one snap step
//   ⌥A arpeggiate    ⌥R randomize   ⌥S strum   ⌥U chop   ⌥X / ⌥⇧X velocity ×1.15 / ÷1.15   ⌥Y flip
//   ⌃Q quantize      ⌘− ⌘=  zoom     space  play / stop

struct RollShortcuts: View {
    @ObservedObject var c: RollController

    private func key(_ k: KeyEquivalent, _ m: EventModifiers = []) -> KeyboardShortcut? {
        c.panel == nil ? KeyboardShortcut(k, modifiers: m) : nil
    }

    var body: some View {
        Group {
            Group {
                Button("") { c.disarmStamp() }.keyboardShortcut(key(.escape))
                Button("") { c.deleteSelection() }.keyboardShortcut(key(.delete))
                Button("") { c.deleteSelection() }.keyboardShortcut(key(.deleteForward))
                Button("") { c.quantize() }.keyboardShortcut(key("q", .control))
                Button("") { c.selectAll() }.keyboardShortcut(key("a", .shift))
                Button("") { c.selectRandom() }.keyboardShortcut(key("m", .shift))
                Button("") { c.invertSelection() }.keyboardShortcut(key("i", [.control, .shift]))
                Button("") { c.duplicateSelection() }.keyboardShortcut(key("d", .command))
            }
            Group {
                Button("") { c.copySelection() }.keyboardShortcut(key("c", .command))
                Button("") { c.copySelection() }.keyboardShortcut(key("c", .control))
                Button("") { c.paste() }.keyboardShortcut(key("v", .command))
                Button("") { c.paste() }.keyboardShortcut(key("v", .control))
                Button("") { c.cutSelection() }.keyboardShortcut(key("x", .command))
                Button("") { c.cutSelection() }.keyboardShortcut(key("x", .control))
            }
            Group {
                Button("") { c.transpose(1, scaleSteps: true) }.keyboardShortcut(key(.upArrow, .shift))
                Button("") { c.transpose(-1, scaleSteps: true) }.keyboardShortcut(key(.downArrow, .shift))
                Button("") { c.transpose(12, scaleSteps: false) }.keyboardShortcut(key(.upArrow, [.control, .shift]))
                Button("") { c.transpose(-12, scaleSteps: false) }.keyboardShortcut(key(.downArrow, [.control, .shift]))
                Button("") { c.nudge(steps: -1) }.keyboardShortcut(key(.leftArrow, .shift))
                Button("") { c.nudge(steps: 1) }.keyboardShortcut(key(.rightArrow, .shift))
            }
            Group {
                Button("") { c.toggleChordMode() }.keyboardShortcut(key("c", .option))
                Button("") { c.arpeggiateSelection() }.keyboardShortcut(key("a", .option))
                Button("") { c.randomizeSelection() }.keyboardShortcut(key("r", .option))
                Button("") { c.strumSelection() }.keyboardShortcut(key("s", .option))
                Button("") { c.chopSelection() }.keyboardShortcut(key("u", .option))
                Button("") { c.scaleVelocity(1.15) }.keyboardShortcut(key("x", .option))
                Button("") { c.scaleVelocity(1 / 1.15) }.keyboardShortcut(key("x", [.option, .shift]))
                Button("") { c.flipSelection() }.keyboardShortcut(key("y", .option))
            }
        }
        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
    }
}
