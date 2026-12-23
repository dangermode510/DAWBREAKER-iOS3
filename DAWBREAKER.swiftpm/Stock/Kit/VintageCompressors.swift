// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The vintage compressors: OPTO, FET, VCA, RED COMP, BUS COMP, OPTICAL
//
// Five stock Audio FX in Library › INTERNAL › Audio FX › Dynamics, each a measured emulation of a
// classic analog compressor's circuit and meter (DSP in Engine/Kit/VintageCompDSP.swift, parts and
// meter movements in VintageCompParts.swift, printed dials in VintageCompDials.swift). Each draws
// its own hardware face from the supplied art (UI/VintageCompFaces.swift); its window opens at
// the plate's own shape and keeps it when resized (WindowPlate). The sections below are
// what the host's generic controls and automation lists show; the face is what you play.
// tools/vintagecomp/check.sh measures every unit against the published hardware figures.
// OPTICAL (the blue tube optical compressor) has its own DSP, bus link and face (Engine/Kit/OpticalDSP.swift,
// OpticalLink.swift, UI/OpticalFace.swift) and its own check, tools/optical/check.sh.

enum VintageCompressors {
    static let all: [KitDefinition] = [opto, fet, vca, redComp, busComp, optical]

    static let opto: KitDefinition = {
        let d = KitDefinition(typeID: "danger.opto", name: "OPTO",
                              subtitle: "Optical leveling amplifier · slow, smooth, program-dependent release", kind: .audioEffect,
                              category: .dynamics,
                              tags: ["compressor", "opto", "optical", "leveler", "leveling amplifier", "tube", "vintage", "vocal", "bass", "smooth", "analog"],
                              params: CompOpto.params,
                              sections: [KitSection("LEVELING", [.big("opto.peak"), .big("opto.gain"), .knob("opto.emphasis")]),
                                         KitSection("MODE", [.keys("opto.mode"), .keys("opto.meter")]),
                                         KitSection("UNIT", [.toggle("opto.in"), .toggle("opto.power")])],
                              effect: { CompOptoDSP() })
        d.accent = Color(red: 0.86, green: 0.78, blue: 0.62)
        d.face = { CompFaces.face($0, CompFaces.opto) }
        d.plate = WindowPlate(size: CompFaces.opto.size, openWidth: 879)
        return d
    }()

    static let fet: KitDefinition = {
        let d = KitDefinition(typeID: "danger.fet", name: "FET",
                              subtitle: "FET limiting amplifier · microsecond attack, ratio buttons, all-buttons mode", kind: .audioEffect,
                              category: .dynamics,
                              tags: ["compressor", "limiter", "fet", "all buttons", "vintage", "drums", "vocal", "fast", "aggressive", "analog"],
                              params: CompFet.params,
                              sections: [KitSection("GAIN", [.big("fet.input"), .big("fet.output")]),
                                         KitSection("TIME", [.knob("fet.attack"), .knob("fet.release")]),
                                         KitSection("RATIO · METER", [.stepKnob("fet.ratio"), .keys("fet.meter")])],
                              effect: { CompFetDSP() })
        d.accent = Color(red: 0.62, green: 0.66, blue: 0.72)
        d.face = { CompFaces.face($0, CompFaces.fet) }
        d.plate = WindowPlate(size: CompFaces.fet.size, openWidth: 900)
        return d
    }()

    static let vca: KitDefinition = {
        let d = KitDefinition(typeID: "danger.vca", name: "VCA",
                              subtitle: "VCA compressor / limiter · true-RMS, hard knee, external side chain", kind: .audioEffect,
                              category: .dynamics,
                              tags: ["compressor", "limiter", "vca", "rms", "hard knee", "punch", "drums", "bass", "kick", "vintage", "analog"],
                              params: CompVca.params,
                              sections: [KitSection("COMPRESSION", [.big("vca.threshold"), .big("vca.ratio"), .knob("vca.output")]),
                                         KitSection("METER", [.keys("vca.meter"), .toggle("vca.sc"), .toggle("vca.power")])],
                              effect: { CompVcaDSP() })
        d.accent = Color(red: 0.42, green: 0.62, blue: 0.86)
        d.face = { CompFaces.face($0, CompFaces.vca) }
        d.plate = WindowPlate(size: CompFaces.vca.size, openWidth: 772)
        return d
    }()

    static let redComp: KitDefinition = {
        let d = KitDefinition(typeID: "danger.redcomp", name: "RED COMP",
                              subtitle: "Stereo bus compressor / limiter · soft knee, auto release, dry/wet", kind: .audioEffect,
                              category: .dynamics,
                              tags: ["compressor", "bus", "stereo", "mix bus", "soft knee", "parallel", "glue", "mastering", "vintage", "analog"],
                              params: CompRed.params,
                              sections: [KitSection("COMPRESSION", [.toggle("redcomp.comp"), .knob("redcomp.input"), .stepKnob("redcomp.ratio"), .big("redcomp.threshold")]),
                                         KitSection("TIME", [.knob("redcomp.attack"), .knob("redcomp.release"), .toggle("redcomp.auto")]),
                                         KitSection("OUTPUT", [.knob("redcomp.makeup"), .knob("redcomp.mix"), .keys("redcomp.meter")]),
                                         KitSection("LIMITER", [.toggle("redcomp.limit"), .stepKnob("redcomp.limthresh")])],
                              effect: { CompRedDSP() })
        d.accent = Color(red: 0.86, green: 0.20, blue: 0.18)
        d.face = { CompFaces.face($0, CompFaces.redComp) }
        d.plate = WindowPlate(size: CompFaces.redComp.size, openWidth: 768)
        return d
    }()

    static let busComp: KitDefinition = {
        let d = KitDefinition(typeID: "danger.buscomp", name: "BUS COMP",
                              subtitle: "Console bus compressor · mix glue, sidechain filter, auto fade", kind: .audioEffect,
                              category: .dynamics,
                              tags: ["compressor", "bus", "mix bus", "glue", "console", "master", "stereo", "auto release", "sidechain", "vintage", "analog"],
                              params: CompBus.params,
                              sections: [KitSection("COMPRESSION", [.big("buscomp.threshold"), .keys("buscomp.ratio"), .knob("buscomp.makeup")]),
                                         KitSection("TIME", [.keys("buscomp.attack"), .keys("buscomp.release")]),
                                         KitSection("SIDECHAIN · MIX", [.knob("buscomp.hpf"), .knob("buscomp.mix"), .toggle("buscomp.in")]),
                                         KitSection("AUTO FADE", [.toggle("buscomp.fade"), .knob("buscomp.rate")])],
                              effect: { CompBusDSP() })
        d.accent = Color(red: 0.36, green: 0.36, blue: 0.40)
        d.face = { CompFaces.face($0, CompFaces.busComp) }
        d.plate = WindowPlate(size: CompFaces.busComp.size, openWidth: 265)
        return d
    }()

    static let optical: KitDefinition = {
        let d = KitDefinition(typeID: "danger.optical", name: "OPTICAL",
                              subtitle: "Tube optical compressor · threshold, ratio, fixed / fix-man / manual timing, linkable bus", kind: .audioEffect,
                              category: .dynamics,
                              tags: ["compressor", "optical", "opto", "tube", "valve", "transformer", "vintage", "vocal", "rap", "bass", "drums", "bus link", "analog"],
                              params: Optical.params,
                              sections: [KitSection("COMPRESSION", [.big("optical.threshold"), .big("optical.ratio"), .big("optical.gain")]),
                                         KitSection("TIMING", [.keys("optical.timing"), .knob("optical.attack"), .knob("optical.release")]),
                                         KitSection("UNIT", [.keys("optical.meter"), .keys("optical.bus"), .toggle("optical.in"), .toggle("optical.power")])],
                              effect: { OpticalDSP() })
        d.accent = Color(red: 0.16, green: 0.36, blue: 0.86)
        d.face = { OpticalFace.face($0) }
        d.plate = WindowPlate(size: OpticalPartArt.plateSize, openWidth: 960)
        return d
    }()
}
