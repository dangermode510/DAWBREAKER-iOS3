// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Projects deck's J37 row
//
// Inside the deck box under the transport, in the deck's own keys and colours: the knobs WOW,
// FLUTTER, NOISE, SAT, DELAY L, DELAY R, FDBK, LEVEL and MIX, then the keys J37 (ON / OFF), SPEED,
// FORMULA, MODELED TRACKS, the delay MODE, SYNC and LINK. Every control acts at once on what is
// playing (Model/DeckTape.swift has the rules, Engine/TapeMachine.swift plays them). With J37 OFF
// the controls stay settable, dimmed, and the tape plays plain.

struct DeckJ37Row: View {
    @ObservedObject var deck: TapeDeck
    /// Recolours with the palette (the deck follows it, UI/AltTapeDeck.swift `DeckLook`).
    @PaletteWatch() private var deckPalette: ColorPalette

    private var s: DeckTapeSettings { deck.j37 }
    private static let knobGroups: [[DeckKnob]] = [[.wow, .flutter, .noise, .sat], [.delayL, .delayR, .feedback, .level], [.mix]]

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(Self.knobGroups.enumerated()), id: \.offset) { g, group in
                    if g > 0 { Rectangle().fill(DeckLook.separator).frame(width: 1, height: 50).padding(.horizontal, 10) }
                    ForEach(group) { knob($0) }
                }
            }
            .opacity(s.on ? 1 : 0.55)
            // Two rows of keys, so the row fits the deck on every iPad, either way up.
            HStack(spacing: 6) {
                onKey
                divider
                choice("SPEED", DeckSwitch.speeds, J37P.tapeSpeed)
                divider
                choice("FORMULA", DeckSwitch.formulas, J37P.formula)
            }
            HStack(spacing: 6) {
                caption("TRACKS")
                key("2", lit: DeckSwitch.trackLit(2, s), name: "Modeled track 2") { deck.setJ37(DeckSwitch.pressTrack(2, s)) }
                key("3", lit: DeckSwitch.trackLit(3, s), name: "Modeled track 3") { deck.setJ37(DeckSwitch.pressTrack(3, s)) }
                divider
                choice("MODE", DeckSwitch.modes, J37P.delayMode)
                divider
                key("SYNC", lit: s.value(J37P.delaySync) >= 0.5, name: "Delay sync") { deck.setJ37(DeckSwitch.toggled(J37P.delaySync, s)) }
                key("LINK", lit: s.value(J37P.delayLink) >= 0.5, name: "Delay link") { deck.setJ37(DeckSwitch.toggled(J37P.delayLink, s)) }
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
    }

    private var divider: some View { Rectangle().fill(DeckLook.separator).frame(width: 1, height: 26).padding(.horizontal, 2) }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 10, weight: .semibold)).kerning(0.6).foregroundStyle(DeckLook.textDim)
    }

    private var onKey: some View {
        Button {
            var next = s
            next.on.toggle()
            deck.setJ37(next)
        } label: {
            DeckKeyFace(lit: s.on, tint: Analog.recordRed, width: 64, height: 30) {
                HStack(spacing: 5) {
                    Circle().fill(s.on ? Color.white : DeckLook.textDim.opacity(0.5)).frame(width: 7, height: 7)
                    Text("J37").font(.system(size: 13, weight: .bold)).kerning(0.5)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(s.on ? "J37 tape, on" : "J37 tape, off")
        .accessibilityAddTraits(s.on ? [.isButton, .isSelected] : .isButton)
    }

    private func key(_ title: String, lit: Bool, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            DeckKeyFace(lit: lit, width: max(32, CGFloat(title.count) * 8 + 14), height: 30) {
                Text(title).font(.system(size: 11, weight: .semibold))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(lit ? [.isButton, .isSelected] : .isButton)
    }

    /// A caption and one key per value of a switch; the lit key is the value playing.
    private func choice(_ title: String, _ names: [String], _ address: Int) -> some View {
        HStack(spacing: 4) {
            caption(title)
            ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                key(name, lit: Int(s.value(address)) == i, name: "\(title.capitalized) \(name)") {
                    var next = s
                    next.set(address, Float(i))
                    deck.setJ37(next)
                }
            }
        }
    }

    private func knob(_ k: DeckKnob) -> some View {
        VirtualKnob(normalized: k.position(s),
                    onChange: { deck.setJ37(k.setting($0, in: deck.j37)) },
                    label: k.label,
                    valueText: k.text(s),
                    cap: DeckLook.controlTop,
                    fill: DeckLook.accent,
                    diameter: 32,
                    ticks: min(k.steps(s) + 1, 13),
                    defaultNormalized: k.defaultPosition(s))
            .frame(maxWidth: .infinity)
    }
}
