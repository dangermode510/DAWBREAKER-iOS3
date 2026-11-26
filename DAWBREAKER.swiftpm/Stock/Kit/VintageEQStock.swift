// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Vintage EQ family: three stock EQs modelled on classic analog circuits
//
// DSP in Engine/VintageEQDSP.swift, faces in UI/VintageEQFaces.swift (art in
// Resources/VintageEQ, placement in UI/VintageEQArt.swift). Library › INTERNAL › Audio FX › EQ.
// The type IDs are the ones the earlier placeholder entries used, so saved songs open the new
// units in the same slots.

enum VintageEQStock {
    static let all: [KitDefinition] = [tube, graphic, console]

    static let tube: KitDefinition = {
        let d = KitDefinition(typeID: "danger.studiotubeeq", name: "VINTAGE TUBE EQ",
                              subtitle: "Passive tube program EQ with its midrange partner · boost and cut together",
                              kind: .audioEffect, category: .eq,
                              tags: ["eq", "tube", "vintage", "program", "passive", "shelf", "low end", "air", "midrange", "analog", "valve"],
                              params: VintageTubeEQ.params,
                              sections: [KitSection("PROGRAM LOW", [.toggle("vtube.in"), .keys("vtube.lowfreq"), .knob("vtube.lowboost"), .knob("vtube.lowatten")]),
                                         KitSection("PROGRAM HIGH", [.keys("vtube.highfreq"), .knob("vtube.highboost"), .knob("vtube.bandwidth"),
                                                                     .keys("vtube.attensel"), .knob("vtube.highatten")]),
                                         KitSection("PROGRAM OUT", [.keys("vtube.mains"), .knob("vtube.gain")]),
                                         KitSection("MIDRANGE", [.toggle("vtube.midin"), .keys("vtube.peaklowfreq"), .knob("vtube.peaklow"),
                                                                 .keys("vtube.dipfreq"), .knob("vtube.dip"),
                                                                 .keys("vtube.peakhighfreq"), .knob("vtube.peakhigh"), .knob("vtube.midgain"),
                                                                 .keys("vtube.midmains")])],
                              effect: { VintageTubeEQDSP() })
        d.accent = Color(red: 0.95, green: 0.70, blue: 0.38)
        d.face = { InstrumentFaces.vintageTube($0) }
        d.plate = WindowPlate(size: VintageArtwork.tube.size, openWidth: 968)
        return d
    }()

    static let graphic: KitDefinition = {
        let bands: [KitControl] = (0..<VintageGraphicEQ.centers.count).map { .knob("vgraphic.band\($0)") }
        let d = KitDefinition(typeID: "danger.studiographiceq", name: "VINTAGE GRAPHIC EQ",
                              subtitle: "Ten octave bands · proportional Q · discrete op-amp and output transformer",
                              kind: .audioEffect, category: .eq,
                              tags: ["eq", "graphic", "equalizer", "10 band", "octave", "vintage", "proportional q", "analog", "console"],
                              params: VintageGraphicEQ.params,
                              sections: [KitSection("LOW", Array(bands[0..<4])),
                                         KitSection("MID", Array(bands[4..<7])),
                                         KitSection("HIGH", Array(bands[7..<10])),
                                         KitSection("OUTPUT", [.toggle("vgraphic.in"), .toggle("vgraphic.polarity"), .toggle("vgraphic.analog"),
                                                               .knob("vgraphic.output")])],
                              effect: { VintageGraphicEQDSP() })
        d.accent = Color(red: 0.42, green: 0.60, blue: 0.98)
        d.face = { InstrumentFaces.vintageGraphic($0) }
        d.plate = WindowPlate(size: VintageArtwork.graphic.size, openWidth: 335)
        return d
    }()

    static let console: KitDefinition = {
        let d = KitDefinition(typeID: "danger.studioconsoleeq", name: "VINTAGE CONSOLE EQ",
                              subtitle: "Class-A preamp and inductor EQ channel · transformer in and out",
                              kind: .audioEffect, category: .eq,
                              tags: ["eq", "console", "channel strip", "preamp", "vintage", "inductor", "class a", "transformer", "analog", "shelf"],
                              params: VintageConsoleEQ.params,
                              sections: [KitSection("INPUT", [.toggle("vconsole.power"), .toggle("vconsole.mic"), .toggle("vconsole.pad"),
                                                              .keys("vconsole.linegain"), .keys("vconsole.micgain")]),
                                         KitSection("EQ", [.toggle("vconsole.eq"), .knob("vconsole.hf"), .keys("vconsole.midfreq"), .knob("vconsole.mid"),
                                                           .keys("vconsole.lowfreq"), .knob("vconsole.low"), .keys("vconsole.hpf")]),
                                         KitSection("OUTPUT", [.toggle("vconsole.phase"), .knob("vconsole.fader"), .knob("vconsole.output")])],
                              effect: { VintageConsoleEQDSP() })
        d.accent = Color(red: 0.90, green: 0.42, blue: 0.36)
        d.face = { InstrumentFaces.vintageConsole($0) }
        d.plate = WindowPlate(size: VintageArtwork.console.size, openWidth: 295)
        return d
    }()
}
