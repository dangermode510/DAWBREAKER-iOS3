// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano): the roll's right panel.
import SwiftUI

// MARK: - Right panel: SCALE, CHORD STAMPS, GENERATE, EXPRESSION

struct RightPanel: View {
    @ObservedObject var c: RollController
    private let x0: CGFloat = 1152, w: CGFloat = 280

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Face.background).at(1130, 152, 318, 858)
            Rectangle().fill(Face.divider).at(1128, 152, 2, 858)

            // SCALE
            Group {
                SectionTitle(text: "SCALE").at(x0, 168, w, 20)
                DropMenu(value: MusicScale.noteNames[c.state.scaleRoot], size: 15) {
                    ForEach(0..<12, id: \.self) { r in Button(MusicScale.noteNames[r]) { c.setParam(.scaleRoot, Float(r)) } }
                }.at(x0, 200, 93, 38)
                DropMenu(value: c.state.scaleName, size: 15) {
                    ForEach(Array(MusicScale.all.enumerated()), id: \.offset) { i, s in Button(s.name) { c.setParam(.scaleType, Float(i)) } }
                }.at(1257, 200, 175, 38)
                FaceToggle(isOn: Binding(get: { c.state.scaleLock }, set: { c.setParam(.scaleLock, $0 ? 1 : 0) })).at(x0, 257, 44, 26)
                Text("Scale Lock").font(Face.font(15)).foregroundColor(Face.text).at(1210, 250, 95, 40)
                FaceButton(title: "Fit to Scale", size: 14) { c.fitToScale() }.at(1310, 250, 122, 40)
                Rule().at(x0, 310, w, 2)
            }
            // CHORD STAMPS
            Group {
                SectionTitle(text: "CHORD STAMPS").at(x0, 324, w, 20)
                let cxs: [CGFloat] = [1152, 1224, 1296, 1368]
                ForEach(Array(ChordType.allCases.enumerated()), id: \.element.id) { i, t in
                    FaceButton(title: t.title, active: c.state.chordType == t, size: 15) { c.setChord(type: t) }.at(cxs[i], 355, 66, 45)
            }
            Text("Degree").font(Face.font(15)).foregroundColor(Face.text).at(x0, 412, 60, 40)
            DropMenu(value: ChordBuilder.numeral(scale: c.scale, degree: c.state.chordDegree), size: 15) {
                ForEach(1...7, id: \.self) { d in Button(ChordBuilder.numeral(scale: c.scale, degree: d)) { c.setChord(degree: d) } }
            }.at(1210, 412, 75, 40)
            Text("Voicing").font(Face.font(15)).foregroundColor(Face.text).at(1296, 412, 58, 40)
            DropMenu(value: c.state.voicing.title, size: 15) {
                ForEach(Voicing.allCases) { v in Button(v.title) { c.setChord(voicing: v) } }
            }.at(1350, 412, 82, 40)
            // Tap: arm the chips' chord and stamp it where you tap on the roll. Hold: the menu by chord type.
            Menu {
                ForEach(Array(StampMenu.categories.enumerated()), id: \.offset) { _, category in
                    Menu(category.title) {
                        ForEach(Array(category.shapes.enumerated()), id: \.offset) { _, shape in
                            Button(shape.name) { c.arm(shape) }
                        }
                    }
                }
                Button("From the key: \(c.state.chordType.title) · \(c.state.voicing.title)") { c.armKeyStamp() }
                if c.stampArmed { Button("Stop stamping") { c.disarmStamp() } }
            } label: {
                Text(c.stamp.map { "STAMP: \($0.name.uppercased())" } ?? "STAMP CHORD")
                    .font(Face.font(15, .bold)).lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundColor(Face.text)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 6).fill(c.stampArmed ? Face.redDeep : Face.button))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(c.stampArmed ? Face.red : Face.buttonEdge, lineWidth: c.stampArmed ? 2 : 1))
            } primaryAction: {
                c.toggleKeyStamp()
            }
            .menuStyle(.borderlessButton)
            .at(x0, 464, w, 44)
            Rule().at(x0, 530, w, 2)

            }
            // GENERATE
            Group {
                SectionTitle(text: "GENERATE").at(x0, 543, w, 20)
                let gxs: [CGFloat] = [1152, 1250, 1344], gws: [CGFloat] = [91, 87, 88]
                ForEach(Array(GenKind.allCases.enumerated()), id: \.element.id) { i, k in
                    FaceButton(title: k.title(forClip: c.state.activeClip), active: c.state.genKind == k, size: 15) {
                        c.set { $0.genKind = k }
                        c.generate()
                    }.at(gxs[i], 573, gws[i], 45)
            }
            // The Seed label opens the style list for the clip being edited (Tyrone, Oct 28).
            Menu {
                ForEach(GenStyle.allCases) { style in
                    Button {
                        c.setGenStyle(style)
                    } label: {
                        if c.genStyle == style { Label(style.title, systemImage: "checkmark") } else { Text(style.title) }
                    }
                }
            } label: {
                VStack(spacing: 0) {
                    Text("Seed").font(Face.font(15)).foregroundColor(Face.text)
                    Text(c.genStyle.title).font(Face.font(9, .semibold)).foregroundColor(Face.red).lineLimit(1).minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .menuStyle(.borderlessButton)
            .at(x0 - 6, 637, 54, 43)
            FaceStepper(text: String(format: "%03d", c.state.seed), width: 80, size: 15,
                        up: { c.setSeed(c.state.seed + 1); c.generate() }, down: { c.setSeed(c.state.seed - 1); c.generate() })
                .at(1195, 637, 80, 43)
            FaceButton(title: "", icon: "dice.fill", size: 18) { c.rollDice() }.at(1283, 637, 42, 43)
            FaceButton(title: "MUTATE", size: 14, weight: .bold) { c.mutate() }.at(1343, 637, 89, 43)
            Rule().at(x0, 700, w, 2)

            }
            // EXPRESSION
            Group {
                SectionTitle(text: "EXPRESSION").at(x0, 713, w, 20)
                slider("Humanize", .humanize).at(x0, 744, w, 38)
                slider("Strum", .strum).at(x0, 792, w, 38)
                slider("Flam", .flam).at(x0, 840, w, 38)
                slider("Swing", .swing).at(x0, 888, w, 38)
            }
        }
    }

    private func slider(_ title: String, _ p: PParam) -> some View {
        FaceSlider(title: title, value: Binding(get: { c.param(p) }, set: { c.setParam(p, $0) }), range: p.range, unit: p.unit,
                   onBegin: { c.beginStroke() })
    }
}
