// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

var failures = 0, passes = 0
func check(_ ok: Bool, _ message: String) {
    if ok { passes += 1 } else { failures += 1; print("FAIL \(message)") }
}

struct P { let name: String; let folder: String }

// The stock instruments as the catalog files them.
let instruments = [
    P(name: "SPECTRA", folder: "SYNTHESIZER"), P(name: "GRAIN", folder: "SAMPLER"), P(name: "VOLT", folder: "SYNTHESIZER"),
    P(name: "VECTOR", folder: "SYNTHESIZER"), P(name: "VAULT", folder: "SAMPLER"), P(name: "KITROOM", folder: "DRUMS"),
    P(name: "PULSE", folder: "DRUMS"), P(name: "SUBLINE", folder: "BASS"), P(name: "GRAND", folder: "KEYBOARDS"),
    P(name: "CHAMBER", folder: "ORCHESTRAL"), P(name: "HORNLINE", folder: "ORCHESTRAL"), P(name: "MS26", folder: "SYNTHESIZER"),
    P(name: "QUICK SAMPLER", folder: "SAMPLER")
]
let order = InstrumentCategory.allCases.map(\.rawValue)
let f = PluginFolders.group(instruments, order: order, folder: \.folder, name: \.name)
check(f.map(\.key) == ["SYNTHESIZER", "SAMPLER", "DRUMS", "KEYBOARDS", "BASS", "ORCHESTRAL"], "R PLUGIN FOLDERS: instrument folders in order")
check(f[0].items.map(\.name) == ["MS26", "SPECTRA", "VECTOR", "VOLT"], "R PLUGIN FOLDERS: A to Z inside Synthesizer")
check(f[1].items.map(\.name) == ["GRAIN", "QUICK SAMPLER", "VAULT"], "R PLUGIN FOLDERS: A to Z inside Sampler")
check(f.flatMap(\.items).count == instruments.count, "R PLUGIN FOLDERS: every instrument listed once")
check(f[0].title == "Synthesizer" && f[3].title == "Keyboards", "R PLUGIN FOLDERS: folder titles")

// Effects: empty folders dropped, an unknown category goes last.
let effects = [P(name: "PRISM EQ", folder: "EQ"), P(name: "HALO", folder: "REVERB"), P(name: "QUADPRESS", folder: "DYNAMICS"),
               P(name: "FINISHER", folder: "DYNAMICS"), P(name: "ODD", folder: "ZZZ"), P(name: "TAPGRID", folder: "DELAY")]
let fx = PluginFolders.group(effects, order: ["AMPS AND PEDALS", "DELAY", "DISTORTION", "DYNAMICS", "EQ", "REVERB"], folder: \.folder, name: \.name)
check(fx.map(\.key) == ["DELAY", "DYNAMICS", "EQ", "REVERB", "ZZZ"], "R PLUGIN FOLDERS: empty folders left out, unknown last")
check(fx[1].items.map(\.name) == ["FINISHER", "QUADPRESS"], "R PLUGIN FOLDERS: A to Z inside Dynamics")
check(PluginFolders.group([P](), order: order, folder: \.folder, name: \.name).isEmpty, "R PLUGIN FOLDERS: nothing in, no folders out")
let ties = PluginFolders.group([P(name: "A", folder: "X"), P(name: "a", folder: "X")], order: [], folder: \.folder, name: \.name)
check(ties.first?.items.map(\.name) == ["A", "a"], "R PLUGIN FOLDERS: equal names keep their order")

// Titles.
check(PluginFolders.title("AMPS AND PEDALS") == "Amps and Pedals", "R PLUGIN FOLDERS: Amps and Pedals")
check(PluginFolders.title("EQ") == "EQ" && PluginFolders.title("METERING") == "Metering", "R PLUGIN FOLDERS: EQ stays EQ")

// Danger Audio ids in search.
check(PluginFolders.isDangerAudioItemID("stock.danger.volt") && PluginFolders.isDangerAudioItemID("module.danger.press")
      && PluginFolders.isDangerAudioItemID("midi.danger.arp"), "R PLUGIN FOLDERS: stock, 500-series and MIDI FX ids are Danger Audio")
check(!PluginFolders.isDangerAudioItemID("au.Audio FX.abc"), "R PLUGIN FOLDERS: AUv3 ids are not Danger Audio")
// Every Danger Audio app is built in now (Stock/BuiltInApps.swift): no app AUv3 is listed as one.
check(DangerAudioApp.all.isEmpty && !PluginFolders.isDangerAudioItemID("au.INSTRUMENT.aumu/brbs/Tdgr"),
      "R PLUGIN FOLDERS: no Danger Audio app is still hosted as an AUv3")

// Developer folders for AUv3s (Add Track, Quick Track, Library): the name the component reports,
// blank names under Other, A to Z ignoring case, Other last. Made-up names only.
check(PluginFolders.developer("  Acme Sound ") == "Acme Sound", "R PLUGIN FOLDERS: developer name trimmed")
check(PluginFolders.developer("") == "Other" && PluginFolders.developer("  \n") == "Other", "R PLUGIN FOLDERS: no developer name goes under Other")
let devs = ["zeta labs", "Other", "Alpha Audio", "beta", "Gamma"].sorted(by: PluginFolders.developerOrder)
check(devs == ["Alpha Audio", "beta", "Gamma", "zeta labs", "Other"], "R PLUGIN FOLDERS: developers A to Z, Other last")
check(!PluginFolders.developerOrder("Other", "Other"), "R PLUGIN FOLDERS: developer order is strict")

print("pluginfolders: \(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
