// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - CONSOLE E's Library entry: the stock plug-in (parameters and DSP in ConsoleEChannelDSP.swift)

extension ConsoleEChannel {
    static let definition: KitDefinition = {
        let d = KitDefinition(typeID: typeID, name: "CONSOLE E",
                              subtitle: "Console channel strip · input, filters, compressor, gate / expander, four-band EQ, fader",
                              kind: .audioEffect, category: .channelStrip,
                              tags: ["channel strip", "console", "console e", "strip", "eq", "compressor", "gate", "expander",
                                     "preamp", "filter", "black", "brown", "analog", "mixing"],
                              params: params,
                              sections: [
                                KitSection("INPUT", [.knob("cee.line"), .toggle("cee.flip"), .knob("cee.mic"), .toggle("cee.xfmr"),
                                                     .toggle("cee.phase"), .toggle("cee.pad")]),
                                KitSection("DYNAMICS", [.toggle("cee.dynin"), .toggle("cee.cmpin"), .knob("cee.ratio"), .knob("cee.threshold"),
                                                        .knob("cee.release"), .toggle("cee.fastattack"), .toggle("cee.link")]),
                                KitSection("GATE / EXPAND", [.toggle("cee.gate"), .keys("cee.gatemode"), .knob("cee.gaterange"), .knob("cee.gatethresh"),
                                                             .toggle("cee.gatefast"), .knob("cee.gateattack"), .knob("cee.gaterelease"), .toggle("cee.extsc")]),
                                KitSection("FILTERS", [.toggle("cee.hpfin"), .knob("cee.hpf"), .keys("cee.hpfslope"), .knob("cee.lpf"),
                                                       .keys("cee.lpfslope"), .toggle("cee.predyn")]),
                                KitSection("EQ", [.toggle("cee.eqin"), .toggle("cee.black"), .knob("cee.hf"), .knob("cee.hffreq"), .toggle("cee.hfbell"),
                                                  .knob("cee.hmf"), .knob("cee.hmffreq"), .knob("cee.hmfq"),
                                                  .knob("cee.lmf"), .knob("cee.lmffreq"), .knob("cee.lmfq"),
                                                  .knob("cee.lf"), .knob("cee.lffreq"), .toggle("cee.lfbell"),
                                                  .toggle("cee.dynsc"), .keys("cee.posteq"), .toggle("cee.solo"), .keys("cee.soloband")]),
                                KitSection("OUTPUT", [.knob("cee.width"), .toggle("cee.extrawide"), .toggle("cee.widthfilter"),
                                                      .knob("cee.fader"), .knob("cee.output"), .toggle("cee.power")])
                              ],
                              effect: { ConsoleEChannelDSP() })
        d.accent = Color(red: 0.86, green: 0.78, blue: 0.55)
        d.face = { i in
            AnyView(InstrumentFaceRoot(instance: i, accent: .consoleEChannel, design: CGSize(width: 1020, height: 760)) {
                SpatialFXConsoleFace(instance: i)
            })
        }
        return d
    }()
}
