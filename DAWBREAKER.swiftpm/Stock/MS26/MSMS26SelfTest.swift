// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import CoreGraphics
import Foundation
#if canImport(DAWNative)
import DAWNative
#endif

// MARK: - Self-test (runs in Swift Playgrounds / debug builds only)
//
// A quick check of the rules the rest of the code depends on. It runs once, a moment after
// launch, on a background thread, and takes a few milliseconds. TestFlight and App Store builds
// skip it.
//
// If you (or an AI) change presets, the layout file, the file format or patch rules and break
// one of these rules, the Swift Playgrounds console says exactly which rule broke:
//
//     MS26 SELF-TEST FAILED: <what is wrong>
//
// When everything is fine it prints one line: "MS26 self-test passed (N checks)".

enum MS26SelfTest {
    static func runInBackground() {
        #if DEBUG
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
            run()
        }
        #endif
    }

    static func run() {
        var checks = 0
        var failures: [String] = []
        func expect(_ condition: Bool, _ message: @autoclosure () -> String) {
            checks += 1
            if !condition { failures.append(message()) }
        }

        let count = MS26ParamID.totalParameterCount
        let layout = PanelLayout.shared

        // 1. The faceplate layout matches the parameter list and the jack list.
        for spec in layout.knobs {
            expect(MS26ParamID(rawValue: spec.parameter) != nil, "knob \(spec.id) points at unknown parameter \(spec.parameter)")
            if let positions = spec.values {
                expect(positions.count >= 2, "selector \(spec.id) has fewer than two positions")
                expect(positions.contains(spec.defaultValue), "selector \(spec.id) default is not one of its positions")
            } else {
                expect(spec.minimum < spec.maximum, "knob \(spec.id) has an empty range")
                expect(spec.defaultValue >= spec.minimum && spec.defaultValue <= spec.maximum,
                       "knob \(spec.id) default is outside its range")
            }
        }
        for id in ["oscAOct", "oscBOct"] {
            expect(layout.knobs.first { $0.id == id }?.values == [-3, -2, -1, 0, 1, 2, 3],
                   "\(id) does not run -3 to +3 octaves")
        }
        for spec in layout.jacks {
            expect(MS26Jack(key: spec.id) != nil, "layout jack \(spec.id) has no MS26Jack case")
        }
        expect(MS26Jack.allCases.count <= 64, "more than 64 jacks: the voice's 64-bit jack masks would overflow")
        // The native control code (Native/MS26Control.cpp) reads cords by these jack numbers.
        let nativeJacks: [(MS26Jack, Int)] = [
            (.hpf, Int(DAW_MS26_HPF)), (.lpf, Int(DAW_MS26_LPF)), (.initialGain, Int(DAW_MS26_INITIAL_GAIN)),
            (.mgTriangle, Int(DAW_MS26_MG_TRIANGLE)), (.eg1Out, Int(DAW_MS26_EG1_OUT)), (.eg1Trigger, Int(DAW_MS26_EG1_TRIGGER)),
            (.keyboardCV, Int(DAW_MS26_KEYBOARD_CV)), (.trigger, Int(DAW_MS26_TRIGGER)), (.keyboardTrigger, Int(DAW_MS26_KEYBOARD_TRIGGER)),
            (.whiteNoise, Int(DAW_MS26_WHITE_NOISE)), (.wheel, Int(DAW_MS26_WHEEL)), (.espAmp, Int(DAW_MS26_ESP_AMP)),
            (.espEnvelope, Int(DAW_MS26_ESP_ENVELOPE)), (.pwmA, Int(DAW_MS26_PWM_A)), (.pwmB, Int(DAW_MS26_PWM_B)),
            (.oscAOut, Int(DAW_MS26_OSC_A_OUT)), (.oscBOut, Int(DAW_MS26_OSC_B_OUT)), (.eg2Out, Int(DAW_MS26_EG2_OUT)),
            (.seqCV, Int(DAW_MS26_SEQ_CV)), (.velocityOut, Int(DAW_MS26_VELOCITY_OUT)), (.aftertouchOut, Int(DAW_MS26_AFTERTOUCH_OUT)),
            (.randomOut, Int(DAW_MS26_RANDOM_OUT)), (.pitchA, Int(DAW_MS26_PITCH_A)), (.pitchB, Int(DAW_MS26_PITCH_B)),
            (.hpRes, Int(DAW_MS26_HP_RES)), (.lpRes, Int(DAW_MS26_LP_RES)), (.driveIn, Int(DAW_MS26_DRIVE_IN)), (.panIn, Int(DAW_MS26_PAN_IN))
        ]
        expect(MS26Jack.allCases.count == Int(DAW_MS26_JACKS) && nativeJacks.allSatisfy { $0.0.rawValue == $0.1 },
               "the native MS26 control code's jack numbers (Native/DAWNative.h) don't match MS26Jack")

        // 2. Factory presets: 700 of them (ANALOG, WEST COAST, TRAP, R&B, PATCH LAB), unique fixed
        //    IDs, complete and sane values, legal cords, every one patched.
        let factory = MS26FactoryBank.makeAll()
        expect(factory.count == 700, "expected 700 factory presets, found \(factory.count)")
        for bank in MS26Banks.factory {
            let inBank = factory.filter { $0.bank == bank }
            let expected = bank == MS26Banks.analog || bank == MS26Banks.westCoast ? 200 : 100
            expect(inBank.count == expected, "bank \(bank) has \(inBank.count) presets")
            // 20 of every kind of sound (PATCH LAB: 10 per category, 10 categories).
            let perCategory = bank == MS26Banks.patchLab ? 10 : 20
            for category in Set(inBank.map(\.category)) {
                let count = inBank.filter { $0.category == category }.count
                expect(count == perCategory, "\(bank) \(category) has \(count) presets, expected \(perCategory)")
            }
        }
        expect(factory.allSatisfy { !($0.cables ?? []).isEmpty }, "a factory preset has no Patch Router cords")
        // The first 300 keep their places, so AUv3 factory preset numbers saved by hosts still match.
        expect(Dictionary(grouping: factory.prefix(300), by: { "\($0.bankName)|\($0.category)" }).values.allSatisfy { $0.count == 10 },
               "the first 300 factory presets moved")
        // PATCH LAB is built on the MULTI CORD setups, each used twice.
        let lab = factory.filter { $0.bank == MS26Banks.patchLab }
        for setup in MS26RouterPreset.allCases where setup.group == .multi {
            let uses = lab.filter { MS26RouterPreset.matching($0.cables ?? []) == setup }.count
            expect(uses == 2, "PATCH LAB uses \(setup.title) \(uses) times, expected 2")
        }
        // The TRAP and R&B sounds use PW on every wave; every older factory sound keeps exactly
        // the sound it had (PW on every wave only where that changes nothing).
        let everyWave = MS26ParamID.pwShapesAllWaves.rawValue
        expect(factory.filter { $0.bank == MS26Banks.trap || $0.bank == MS26Banks.rnb || $0.bank == MS26Banks.patchLab }
                   .allSatisfy { $0.values[everyWave] == 1 },
               "a TRAP, R&B or PATCH LAB preset doesn't have PW on every wave")
        for preset in factory where preset.bank == MS26Banks.analog || preset.bank == MS26Banks.westCoast {
            if preset.values[everyWave] == 1 {
                expect(PanelPresetMigration.pwShapesEveryWaveIsSafe(preset.values, cables: preset.cables ?? []),
                       "\(preset.name): PW on every wave would change its sound")
            }
        }
        expect(Set(factory.map(\.id)).count == factory.count, "two factory presets share an ID")
        expect(factory.map(\.id) == MS26FactoryBank.makeAll().map(\.id), "factory preset IDs change between launches")
        for preset in factory {
            expect(preset.values.count == count, "\(preset.name): \(preset.values.count) values, expected \(count)")
            expect(preset.values.allSatisfy(\.isFinite), "\(preset.name) has a non-finite value")
            let cables = preset.cables ?? []
            expect(PanelCable.sanitized(cables) == cables, "\(preset.name) has a cord that is not allowed on the faceplate")
            let safe = PanelPresetMigration.clampedToSafeRanges(preset.values)
            expect(PanelPresetMigration.clampedToSafeRanges(safe) == safe, "\(preset.name): safe-range clamping is not stable")
        }

        // 3. Preset files survive a save and a load unchanged.
        if let sample = factory.first {
            do {
                let file = MS26PresetFile(bankName: "TEST", author: "SELF TEST", presets: [sample])
                let data = try MS26PresetFile.encoder().encode(file)
                let back = try MS26PresetFile.decoder().decode(MS26PresetFile.self, from: data)
                expect(back.presets.first?.values == sample.values, "preset file round trip changed the values")
                expect(back.presets.first?.cables == sample.cables, "preset file round trip changed the cords")
                expect(back.bankName == "TEST", "preset file round trip lost the bank name")
            } catch {
                expect(false, "preset file round trip threw: \(error)")
            }
            // A minimal hand-written file (only name + values) must load too.
            let minimal = "{\"presets\":[{\"name\":\"HAND MADE\",\"values\":[0.5]}]}".data(using: .utf8) ?? Data()
            let decoded = try? MS26PresetFile.decoder().decode(MS26PresetFile.self, from: minimal)
            expect(decoded?.presets.first?.name == "HAND MADE", "a minimal preset file no longer loads")
        }

        // 4. Older presets (fewer values) are filled up to the current length.
        for oldCount in PresetStore.acceptedValueCounts {
            let migrated = PanelPresetMigration.values(Array(repeating: 0.25, count: oldCount), cables: [])
            expect(migrated.count == count, "migrating a \(oldCount)-value preset gives \(migrated.count) values")
        }
        // A 0.5.17...0.7.6 preset (75 values) keeps every one of its own values, except EXT IN:
        // that only mixed in the microphone (off unless switched on), so it goes to 0 and the
        // preset sounds the same now that EXT IN feeds the synth's own sound back (0.7.9).
        var saved076 = Array(AudioEngineHost.initValues().prefix(75))
        saved076[MS26ParamID.extLevel.rawValue] = 0.33
        saved076[MS26ParamID.eg1Attack.rawValue] = 0.77
        saved076[MS26ParamID.eg2Attack.rawValue] = 0.12
        saved076[MS26ParamID.eg1SustainTime.rawValue] = 4
        saved076[MS26ParamID.followGateOn.rawValue] = 1
        let loaded076 = PanelPresetMigration.values(saved076, cables: [])
        expect(loaded076[MS26ParamID.eg1Attack.rawValue] == 0.77
               && loaded076[MS26ParamID.eg1SustainTime.rawValue] == 4 && loaded076[MS26ParamID.followGateOn.rawValue] == 1,
               "loading a 0.7.6 preset reset some of its knobs")
        expect(loaded076[MS26ParamID.extLevel.rawValue] == 0, "a preset saved before 0.7.9 kept EXT IN up, so it now feeds back")
        // A 0.7.7 / 0.7.8 preset (76 values, engine rules 1) only has EXT IN reset.
        var saved078 = AudioEngineHost.initValues()
        saved078[MS26ParamID.soundEngineRevision.rawValue] = 1
        saved078[MS26ParamID.extLevel.rawValue] = 0.8
        saved078[MS26ParamID.lpfCutoff.rawValue] = 777
        saved078[MS26ParamID.lpfEG.rawValue] = 0.5
        let loaded078 = PanelPresetMigration.values(saved078, cables: [])
        expect(loaded078[MS26ParamID.extLevel.rawValue] == 0 && loaded078[MS26ParamID.lpfCutoff.rawValue] == 777
               && loaded078[MS26ParamID.lpfEG.rawValue] == 0.5,
               "a 0.7.8 preset was converted wrongly (only EXT IN should change)")
        // A preset saved now keeps its EXT IN.
        var savedNow = AudioEngineHost.initValues()
        savedNow[MS26ParamID.extLevel.rawValue] = 0.45
        expect(PanelPresetMigration.values(savedNow, cables: [])[MS26ParamID.extLevel.rawValue] == 0.45,
               "a preset saved with EXT IN up lost its EXT IN when loaded")
        expect(AudioEngineHost.initValues()[MS26ParamID.extLevel.rawValue] == 0, "INIT has EXT IN up (it would feed back)")
        expect(AudioEngineHost.initValues()[MS26ParamID.masterVolume.rawValue] == 1 && MS26MIDILearn.output.defaultValue == 1,
               "INIT / a new MS26 doesn't start with OUTPUT at 10")
        expect(factory.allSatisfy { $0.values[MS26ParamID.masterVolume.rawValue] == 1 },
               "a factory patch doesn't have OUTPUT at 10")
        expect(AudioEngineHost.softKnee(0.5) == 0.5 && AudioEngineHost.softKnee(0.9) == 0.9
               && AudioEngineHost.softKnee(1.1) > 0.95 && AudioEngineHost.softKnee(1.1) < 1
               && AudioEngineHost.softKnee(-4) > -1 && AudioEngineHost.softKnee(1.0) < AudioEngineHost.softKnee(1.05),
               "the output ceiling doesn't round peaks off under 1")
        // 0.8.2: PW on every wave. INIT has it; an older preset gets it only where it changes
        // nothing (a saw with PW off-centre, PWM, or a cord in PWM A keeps the old rule).
        expect(AudioEngineHost.initValues()[MS26ParamID.pwShapesAllWaves.rawValue] == 1, "INIT doesn't have PW on every wave")
        var plainSaw = Array(AudioEngineHost.initValues().prefix(76))
        plainSaw[MS26ParamID.vco1Wave.rawValue] = 0
        plainSaw[MS26ParamID.vco1PulseWidth.rawValue] = 0.5
        plainSaw[MS26ParamID.vco1PWMAmount.rawValue] = 0
        expect(PanelPresetMigration.values(plainSaw, cables: [])[MS26ParamID.pwShapesAllWaves.rawValue] == 1,
               "an older plain-saw preset didn't get PW on every wave")
        var narrowSaw = plainSaw
        narrowSaw[MS26ParamID.vco1PulseWidth.rawValue] = 0.3
        expect(PanelPresetMigration.values(narrowSaw, cables: [])[MS26ParamID.pwShapesAllWaves.rawValue] == 0,
               "an older saw preset with PW off-centre would change sound")
        let pwmCord = [PanelCable(output: .mgTriangle, input: .pwmA, colorIndex: 0, amount: 0.3)]
        expect(PanelPresetMigration.values(plainSaw, cables: pwmCord)[MS26ParamID.pwShapesAllWaves.rawValue] == 0,
               "an older saw preset with a cord in PWM A would change sound")
        var squareOnly = narrowSaw
        squareOnly[MS26ParamID.vco1Wave.rawValue] = 1
        expect(PanelPresetMigration.values(squareOnly, cables: pwmCord)[MS26ParamID.pwShapesAllWaves.rawValue] == 1,
               "an older square preset should get PW on every wave (its sound can't change)")
        // PW at 50% with nothing moving it is exactly the plain wave, so those presets are safe.
        for wave in [OscWave.saw, .arcTable, .edgeTable] {
            var plain = Oscillator(), everyWave = Oscillator()
            plain.sampleRate = 48_000; everyWave.sampleRate = 48_000; everyWave.shapesEveryWave = true
            var same = true, moved = false
            var shaped = Oscillator(); shaped.sampleRate = 48_000; shaped.shapesEveryWave = true
            plain.tune(220); everyWave.tune(220); shaped.tune(220)
            for _ in 0..<2000 {
                let a = plain.render(wave: wave, pulseWidth: 0.5)
                if a != everyWave.render(wave: wave, pulseWidth: 0.5) { same = false }
                if abs(a - shaped.render(wave: wave, pulseWidth: 0.25)) > 0.05 { moved = true }
            }
            expect(same, "PW 50% changes the \(wave) wave")
            expect(moved, "PW does nothing to the \(wave) wave")
        }
        expect(PanelLayout.shared.knob(for: .extLevel)?.defaultValue == 0, "the EXT IN knob resets to a value above 0")

        // 4b. Presets made before 0.7.7 are converted to the new ENV 2 -> filter rule and sound the
        //     same: the cutoff moves down by SUSTAIN x ENV AMT x 4 octaves and ENV AMT scales by 4/6.
        //     With a cord in LP CUTOFF the old ENV AMT did nothing, so it becomes 0.
        let lpf = MS26ParamID.lpfCutoff.rawValue
        let envAmt = MS26ParamID.lpfEG.rawValue
        let revision = MS26ParamID.soundEngineRevision.rawValue
        let current = MS26ParamDefaults.currentSoundEngineRevision
        var old = Array(AudioEngineHost.initValues().prefix(75))
        old[lpf] = 2000
        old[envAmt] = 0.5
        old[MS26ParamID.eg2Sustain.rawValue] = 0.6
        old[MS26ParamID.mgShape.rawValue] = 0          // what INIT saved before 0.7.7
        let upgraded = PanelPresetMigration.values(old, cables: [])
        let expectedCutoff = 2000 * pow(2, -0.6 * 0.5 * MS26Voice.maxFilterModOctaves)
        expect(abs(Double(upgraded[lpf]) - expectedCutoff) < 0.5, "old preset cutoff converted to \(upgraded[lpf]), expected \(expectedCutoff)")
        expect(abs(Double(upgraded[envAmt]) - 0.5 * MS26Voice.maxFilterModOctaves / MS26Voice.envelopeFilterOctaves) < 0.0001,
               "old preset ENV AMT converted to \(upgraded[envAmt])")
        expect(upgraded[revision] == current, "a converted preset is not marked with the current engine rules")
        expect(PanelPresetMigration.values(upgraded, cables: []) == upgraded, "converting a preset twice changes it again")
        let corded = PanelPresetMigration.values(old, cables: [PanelCable(output: .eg2Out, input: .lpf, colorIndex: 0, amount: 0.4)])
        expect(corded[envAmt] == 0 && corded[lpf] == 2000, "old preset with a cord in LP CUTOFF was converted wrongly")
        // MOD AMOUNT: an older preset's cords put their depth on their knobs, the rest start at
        // half depth, and the knobs set the cords' depth on the audio side.
        let lpfKnob = MS26ParamID.modAmountLPF.rawValue
        expect(MS26ModAmount.parameter(for: .lpf) == lpfKnob && MS26ModAmount.destination(ofParameter: lpfKnob) == .lpf
               && MS26ModAmount.count == 13 && MS26ModAmount.firstParameter + MS26ModAmount.count == count,
               "MOD AMOUNT knobs don't line up with the 13 destinations")
        expect(corded[lpfKnob] == 0.4 && corded[MS26ParamID.modAmountPitchA.rawValue] == MS26ModAmount.defaultAmount,
               "an older preset's cord depth didn't land on its MOD AMOUNT knob")
        for spec in layout.knobs where spec.isModAmount {
            expect(spec.minimum == -1 && spec.maximum == 1 && spec.exactInPresets == true && spec.x < 0,
                   "MOD AMOUNT knob \(spec.id) must run -1 ... +1, keep preset depths exactly, and stay off the faceplate art")
        }
        expect(layout.knobs.filter(\.isModAmount).count == MS26ModAmount.count, "a MOD AMOUNT knob is missing from the layout file")
        var knobbed = PanelRouting([PanelCable(output: .mgTriangle, input: .lpf, colorIndex: 0, amount: 0.4)])
        var turned = corded
        turned[lpfKnob] = -0.25
        let lpfFirst = PanelRouting.slotIndex(input: .lpf, slot: 0)
        expect(knobbed.applyModAmounts(turned) && knobbed.amounts[lpfFirst] == -0.25 && !knobbed.applyModAmounts(turned),
               "the MOD AMOUNT knob didn't set its cord's depth for the audio side")
        // Many to many: one output feeds several inputs, and one input mixes several cords. The
        // knob turns only the first cord in its jack; the others keep their own depth.
        let stacked = [PanelCable(output: .mgTriangle, input: .lpf, colorIndex: 0, amount: 0.4),
                       PanelCable(output: .eg2Out, input: .lpf, colorIndex: 1, amount: 0.3),
                       PanelCable(output: .mgTriangle, input: .pitchA, colorIndex: 2, amount: 0.1)]
        expect(PanelCable.sanitized(stacked) == stacked, "two cords in one jack, or one output in two jacks, were not kept")
        var mixed = PanelRouting(stacked)
        let lpfSecond = PanelRouting.slotIndex(input: .lpf, slot: 1)
        expect(mixed.sources[lpfFirst] == MS26Jack.mgTriangle.rawValue && mixed.sources[lpfSecond] == MS26Jack.eg2Out.rawValue
               && mixed.sources[PanelRouting.slotIndex(input: .lpf, slot: 2)] == -1
               && mixed.sources[PanelRouting.slotIndex(input: .pitchA, slot: 0)] == MS26Jack.mgTriangle.rawValue,
               "the routing table didn't stack the cords in LP CUTOFF")
        _ = mixed.applyModAmounts(turned)
        expect(mixed.amounts[lpfFirst] == -0.25 && mixed.amounts[lpfSecond] == Double(Float(0.3)),
               "the MOD AMOUNT knob changed a stacked cord it doesn't own")
        var knobValues = corded
        MS26ModAmount.copyCableAmounts(stacked, into: &knobValues)
        expect(knobValues[lpfKnob] == 0.4, "a stacked cord took over its jack's MOD AMOUNT knob")
        let again = stacked + [PanelCable(output: .eg2Out, input: .lpf, colorIndex: 3, amount: -0.5)]
        expect(PanelCable.sanitized(again).filter { $0.input == .lpf }.map(\.amount) == [0.4, -0.5],
               "joining the same two jacks again didn't replace the old cord")
        let crowded = [MS26Jack.mgTriangle, .eg1Out, .eg2Out, .velocityOut, .keyboardCV].map {
            PanelCable(output: $0, input: .lpf, colorIndex: 0, amount: 0.2)
        }
        let kept = PanelCable.sanitized(crowded)
        expect(kept.count == PanelRouting.cordsPerInput && kept.first?.output == .eg1Out,
               "a full jack didn't let go of its oldest cord")
        // Old hidden jacks still replace what's in their faceplate jack, so those presets sound the same.
        let legacy = PanelCable.sanitized([PanelCable(output: .mgTriangle, input: .pitchA, colorIndex: 0, amount: 0.4),
                                           PanelCable(output: .eg2Out, input: .frequency, colorIndex: 0, amount: 0.4)])
        expect(legacy.count == 1 && legacy.first?.output == .eg2Out, "an old hidden-jack cord no longer replaces the cord in its jack")
        expect(upgraded[MS26ParamID.mgShape.rawValue] == 0.5, "an INIT-based old preset still has a ramp for LFO TRIANGLE")
        expect(AudioEngineHost.initValues()[revision] == current, "INIT is not on the current engine rules")
        expect(AudioEngineHost.initValues()[MS26ParamID.mgShape.rawValue] == 0.5, "INIT's LFO TRIANGLE is not a triangle")
        expect(factory.allSatisfy { $0.values[revision] == current }, "a factory preset is not on the current engine rules")
        expect(factory.allSatisfy { $0.values[MS26ParamID.extLevel.rawValue] == 0 }, "a factory preset has EXT IN up (it would feed back)")

        // 5. Routing: copying never changes the cords; flags agree with the table.
        if let cables = factory.first?.cables {
            let routing = PanelRouting(cables)
            var copy = PanelRouting()
            copy.copyValues(from: routing)
            expect(copy.sources == routing.sources && copy.amounts == routing.amounts, "PanelRouting.copyValues lost data")
            expect(PanelRoutingFlags(routing).hasPatches == !cables.isEmpty, "routing flags disagree with the cords")
        }

        // 6. Each of the 70 router setups is unique, legal, and recognised by its own cords. The
        //    50 MULTI CORD ones each stack cords in one jack or split one source to several.
        expect(MS26RouterPreset.allCases.count == 70, "expected 70 router setups, found \(MS26RouterPreset.allCases.count)")
        expect(Set(MS26RouterPreset.allCases.map(\.title)).count == 70, "two router setups share a title")
        for setup in MS26RouterPreset.allCases where setup.group == .multi {
            let cords = setup.cordList
            let stacked = Dictionary(grouping: cords, by: { $0.to }).values.contains { $0.count > 1 }
            let mult = Dictionary(grouping: cords, by: { $0.from }).values.contains { $0.count > 1 }
            expect(stacked || mult, "MULTI CORD setup \(setup.title) has no stacked or split cords")
            expect(!cords.contains { $0.to == .eg1Trigger }, "MULTI CORD setup \(setup.title) takes over ENV 1 TRIG")
        }
        for setup in MS26RouterPreset.allCases {
            let cables = setup.cables(depth: 1, colorShift: 0)
            expect(cables.count == setup.cordList.count, "router setup \(setup.title) lost a cord to the patch rules")
            expect(MS26RouterPreset.matching(cables) == setup, "router setup \(setup.title) is not recognised (duplicate of another?)")
        }

        // 7. The touch keybed: 37 straight keys from C to C. A finger sliding across the front
        //    of the keys plays every white key once, in order; the back of each black key plays
        //    that black key; harder (nearer the front) is never softer; the black keys are the
        //    same in every octave and symmetric within their groups; OCTAVE stops at C1 and C6.
        let keybed = MS26KeybedGeometry(baseNote: 48)
        expect(keybed.whiteNotes.count == MS26KeybedGeometry.whiteCount, "keybed has \(keybed.whiteNotes.count) white keys")
        expect(keybed.whiteNotes.first == 48 && keybed.whiteNotes.last == 84, "keybed should run C3 to C6, runs \(keybed.whiteNotes.first ?? -1) to \(keybed.whiteNotes.last ?? -1)")
        expect(keybed.whiteNotes.count + keybed.blackKeys.count == 37, "keybed should have 37 keys")
        expect(keybed.rangeText == "C3-C6", "keybed range reads \(keybed.rangeText)")
        var slide: [Int] = []
        for step in 0..<440 {
            let x = (CGFloat(step) + 0.5) / 440
            if let note = keybed.hit(CGPoint(x: x, y: 0.85))?.note, slide.last != note { slide.append(note) }
        }
        expect(slide == keybed.whiteNotes, "sliding along the keybed does not play every white key in order")
        var played: [Int] = []
        for step in 0..<2000 {
            let x = (CGFloat(step) + 0.5) / 2000
            if let note = keybed.hit(CGPoint(x: x, y: 0.3))?.note, played.last != note { played.append(note) }
        }
        expect(played == Array(48...84), "sliding along the back of the keys does not play all 37 keys in order")
        for key in keybed.blackKeys {
            let x = key.center / CGFloat(MS26KeybedGeometry.whiteCount)
            expect(keybed.hit(CGPoint(x: x, y: 0.3))?.note == key.note, "black key \(key.note) can't be played")
            let edges = (key.center - MS26KeybedGeometry.blackWidth / 2, key.center + MS26KeybedGeometry.blackWidth / 2)
            let line = key.center.rounded()
            expect(edges.0 < line && edges.1 > line && edges.0 > line - 1 && edges.1 < line + 1,
                   "black key \(key.note) does not sit across the line between its two white keys")
        }
        for key in keybed.blackKeys where key.note + 12 <= keybed.blackKeys.last?.note ?? 0 {
            let next = keybed.blackKeys.first { $0.note == key.note + 12 }
            expect(next.map { abs($0.center - key.center - 7) < 0.0001 } == true, "black key \(key.note) is not in the same place one octave up")
        }
        // C♯/D♯ mirror around D, F♯/A♯ around G♯.
        let centers = Dictionary(uniqueKeysWithValues: keybed.blackKeys.prefix(5).map { ($0.note % 12, $0.center) })
        expect(abs((centers[1] ?? 0) + (centers[3] ?? 0) - 3) < 0.0001 && abs((centers[6] ?? 0) + (centers[10] ?? 0) - 10) < 0.0001,
               "black keys are not symmetric in their groups")
        let soft = keybed.hit(CGPoint(x: 0.5, y: 0.2))?.velocity ?? 0
        let loud = keybed.hit(CGPoint(x: 0.5, y: 0.95))?.velocity ?? 0
        expect(soft >= 1 && loud <= 127 && loud >= soft, "keybed velocity runs the wrong way (\(soft) → \(loud))")
        expect(keybed.hit(CGPoint(x: 1.2, y: 0.8)) == nil && keybed.hit(CGPoint(x: -0.01, y: 0.8)) == nil, "a touch outside the keys still plays a note")
        expect(MS26KeybedGeometry(baseNote: 0).baseNote == 24 && MS26KeybedGeometry(baseNote: 127).baseNote == 84
               && MS26KeybedGeometry(baseNote: 53).baseNote == 48,
               "OCTAVE does not stop at C1 and C6, or a saved octave is not snapped to a C")
        expect(MS26KeybedGeometry(baseNote: 84).topNote <= 127 && MS26KeybedGeometry(baseNote: 24).rangeText == "C1-C4",
               "the octave range is wrong at the ends")

        // 7c. The typing keyboard (Musical Typing layout). A W S E D F T G Y H U J K O L P ; '
        //     play C up to F a semitone at a time from the lowest on-screen C, read by key
        //     position; Z / X move OCTAVE within C1–C6; C / V step the velocity; a key always
        //     stops the note it started, even after an octave move; ⌘ ⌃ ⌥ shortcuts and other
        //     keys pass through to the app; nothing is left stuck.
        let typingCodes = MS26TypingKeys.noteKeys.map { $0.code }
        let controlCodes = MS26TypingKeys.controlKeys.map { $0.code }
        expect(MS26TypingKeys.noteKeys.map { $0.semitone } == Array(0...17), "typing keys don't run C to F a semitone at a time")
        expect(Set(typingCodes + controlCodes).count == 22, "two typing keys share a key")
        expect(typingCodes.first == 4 && typingCodes.last == 52 && typingCodes[16] == 51 && controlCodes.first == 29,
               "typing keys are not read by keyboard position (A 4, ; 51, ' 52, Z 29)")
        let keyA = typingCodes[0], keyD = typingCodes[4], keyK = typingCodes[12], keyQuote = typingCodes[17]
        let keyZ = controlCodes[0], keyX = controlCodes[1], keyC = controlCodes[2], keyV = controlCodes[3]
        let keyQ = 20
        var typing = MS26TypingKeys()
        expect(typing.keyDown(keyA, shortcut: false, base: 48, velocity: 100) == .noteOn(48, velocity: 100), "A does not play the lowest C")
        expect(typing.keyDown(keyA, shortcut: false, base: 48, velocity: 100) == .nothing, "a held typing key plays twice")
        expect(typing.keyUp(keyA) == .noteOff(48), "letting go of A does not stop its note")
        expect(typing.keyUp(keyA) == nil, "a typing key stops its note twice")
        expect(typing.keyDown(keyQuote, shortcut: false, base: 84, velocity: 100) == .noteOn(101, velocity: 100)
               && typing.keyUp(keyQuote) == .noteOff(101), "' is wrong at the top octave")
        expect(typing.keyDown(keyA, shortcut: true, base: 48, velocity: 100) == nil && typing.keyUp(keyA) == nil,
               "a ⌘ / ⌃ / ⌥ shortcut plays a note")
        expect(typing.keyDown(keyQ, shortcut: false, base: 48, velocity: 100) == nil && typing.keyUp(keyQ) == nil,
               "Q is taken by the typing keyboard")
        // Hold K (C4), octave up, then A is the same C4: it keeps sounding until both are up.
        expect(typing.keyDown(keyK, shortcut: false, base: 48, velocity: 100) == .noteOn(60, velocity: 100), "K does not play C one octave up")
        expect(typing.keyDown(keyX, shortcut: false, base: 48, velocity: 100) == .octave(base: 60) && typing.keyUp(keyX) == .nothing,
               "X does not move OCTAVE up")
        expect(typing.keyDown(keyA, shortcut: false, base: 60, velocity: 100) == .nothing, "a note held by another key is struck twice")
        expect(typing.keyUp(keyK) == .nothing, "letting go of one of two keys on the same note stops it")
        expect(typing.keyUp(keyA) == .noteOff(60), "the last key up does not stop the shared note")
        // Hold D (E3), octave down: letting go still stops E3, not E2.
        expect(typing.keyDown(keyD, shortcut: false, base: 48, velocity: 100) == .noteOn(52, velocity: 100), "D does not play E")
        expect(typing.keyDown(keyZ, shortcut: false, base: 48, velocity: 100) == .octave(base: 36) && typing.keyUp(keyZ) == .nothing,
               "Z does not move OCTAVE down")
        expect(typing.keyUp(keyD) == .noteOff(52), "an octave move changes the note a held key stops")
        expect(typing.keyDown(keyZ, shortcut: false, base: 24, velocity: 100) == .octave(base: 24) && typing.keyUp(keyZ) == .nothing
               && typing.keyDown(keyX, shortcut: false, base: 84, velocity: 100) == .octave(base: 84) && typing.keyUp(keyX) == .nothing,
               "typing OCTAVE goes past C1 or C6")
        expect(MS26TypingKeys.stepped(100, by: -1) == 85 && MS26TypingKeys.stepped(100, by: 1) == 115
               && MS26TypingKeys.stepped(127, by: 1) == 127 && MS26TypingKeys.stepped(40, by: -1) == 40
               && MS26TypingKeys.stepped(0, by: 1) == 55, "typing velocity steps are wrong")
        expect(typing.keyDown(keyC, shortcut: false, base: 48, velocity: 100) == .velocity(85) && typing.keyUp(keyC) == .nothing
               && typing.keyDown(keyV, shortcut: false, base: 48, velocity: 85) == .velocity(100) && typing.keyUp(keyV) == .nothing,
               "C / V do not step the typing velocity")
        _ = typing.keyDown(keyA, shortcut: false, base: 48, velocity: 100)
        _ = typing.keyDown(keyD, shortcut: false, base: 48, velocity: 100)
        _ = typing.keyDown(keyK, shortcut: false, base: 48, velocity: 100)
        expect(typing.releaseAll() == [48, 52, 60] && typing.soundingNotes.isEmpty && typing.keyUp(keyA) == nil,
               "releasing every typing key leaves a note, or stops one twice")
        // 5,000 random presses, releases and octave moves, then every key up: every note that
        // started stops exactly once, and nothing stops that wasn't sounding.
        var fuzz = MS26TypingKeys()
        var fuzzBase = 48
        var fuzzSounding = Set<UInt8>()
        var fuzzOK = true
        var seed: UInt64 = 0x5EED_2026
        func play(_ action: MS26TypingKeys.Action?) {
            switch action {
            case let .noteOn(note, _)?:
                if fuzzSounding.contains(note) { fuzzOK = false }
                fuzzSounding.insert(note)
            case let .noteOff(note)?:
                if fuzzSounding.remove(note) == nil { fuzzOK = false }
            case let .octave(base)?:
                fuzzBase = base
            default:
                break
            }
        }
        let fuzzCodes = typingCodes + controlCodes + [keyQ]
        for _ in 0..<5000 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let code = fuzzCodes[Int((seed >> 33) % UInt64(fuzzCodes.count))]
            if (seed >> 21) & 1 == 0 {
                play(fuzz.keyDown(code, shortcut: (seed >> 27) % 16 == 0, base: fuzzBase, velocity: 100))
            } else {
                play(fuzz.keyUp(code))
            }
            if fuzz.soundingNotes != fuzzSounding { fuzzOK = false }
        }
        for code in fuzzCodes { play(fuzz.keyUp(code)) }
        expect(fuzzOK && fuzzSounding.isEmpty && fuzz.soundingNotes.isEmpty, "typing keys left a note stuck or stopped one twice")

        // 7e. MIDI LEARN: every faceplate knob and switch and OUTPUT can be learned, each has a
        //     name that fits the red display, a learned MIDI control turns exactly one control,
        //     learning again moves it, double-tap forgets it, and the sustain pedal / mode
        //     messages are never taken. (A test copy that saves nothing.)
        let learnable = MS26MIDILearn.controls
        let faceplateControls = PanelLayout.shared.knobs.filter { $0.x >= 0 && $0.y >= 0 }
        expect(learnable.count == faceplateControls.count + 1 + MS26ModAmount.count && learnable["masterVolume"] != nil,
               "MIDI LEARN covers \(learnable.count) controls, expected every faceplate knob and switch, OUTPUT and the MOD AMOUNT knobs")
        let learnNames = learnable.keys.map { MS26MIDILearn.name($0) }
        expect(learnNames.allSatisfy { $0.count <= 12 } && Set(learnNames).count == learnNames.count,
               "a MIDI LEARN name is too long for the display or two controls share one")
        for spec in learnable.values {
            let low = Double(spec.actual(0)), high = Double(spec.actual(1))
            let fits = spec.values.map { $0.contains(low) && $0.contains(high) } ?? (low >= spec.minimum - 1e-6 && high <= spec.maximum + 1e-6)
            expect(fits, "MIDI LEARN: \(spec.id) can be sent outside its range")
        }
        expect(!MS26MIDILearn.isLearnable(controller: 64) && !MS26MIDILearn.isLearnable(controller: 123)
               && !MS26MIDILearn.isLearnable(controller: 0) && MS26MIDILearn.isLearnable(controller: 74),
               "MIDI LEARN would take the sustain pedal, bank select or a channel-mode message")
        let learnTest = MS26MIDILearn(engine: nil, storageKey: nil)
        expect(!learnTest.receive(channel: 0, controller: 74, value: 10), "a CC is used by MIDI LEARN before anything was learned")
        learnTest.pick("lpfCutoff")
        expect(learnTest.target == nil, "MIDI LEARN picks a control while it is off")
        learnTest.toggle()
        learnTest.pick("lpfCutoff")
        expect(learnTest.receive(channel: 0, controller: 74, value: 64) && learnTest.control(channel: 0, controller: 74) == "lpfCutoff"
               && learnTest.target == nil && learnTest.mapped == ["lpfCutoff"], "MIDI LEARN did not learn CC 74 for LP CUTOFF")
        expect(learnTest.control(channel: 1, controller: 74) == nil, "a learned CC answers on another MIDI channel")
        learnTest.pick("lpfPeak")
        _ = learnTest.receive(channel: 0, controller: 74, value: 64)
        expect(learnTest.control(channel: 0, controller: 74) == "lpfPeak" && learnTest.mapped == ["lpfPeak"],
               "learning a used CC for another control left it on both")
        learnTest.pick("lpfPeak")
        _ = learnTest.receive(channel: 0, controller: 71, value: 64)
        expect(learnTest.control(channel: 0, controller: 71) == "lpfPeak" && learnTest.control(channel: 0, controller: 74) == nil,
               "learning a control again kept its old CC too")
        learnTest.pick("followGateSwitch")
        expect(!learnTest.receive(channel: 0, controller: 64, value: 127) && learnTest.target == "followGateSwitch",
               "MIDI LEARN learned the sustain pedal")
        learnTest.forget("lpfPeak")
        expect(learnTest.control(channel: 0, controller: 71) == nil && learnTest.mapped.isEmpty, "double-tap did not forget a learned control")
        learnTest.toggle()
        expect(!learnTest.isActive && learnTest.target == nil, "MIDI LEARN does not switch off")

        // 7f. The sequencer's RESET key clears to the INIT pattern: 12 steps per channel, every
        //     knob in the middle, every gate on, 120 BPM, BASE NOTE C3.
        let blankPattern = MS26SequencerSnapshot.initPattern
        expect([blankPattern.channelA, blankPattern.channelB, blankPattern.channelC].allSatisfy { $0.count == 12 && $0.allSatisfy { $0 == 0 } }
               && blankPattern.gates.count == 12 && blankPattern.gates.allSatisfy { $0 }
               && blankPattern.tempo == 120 && blankPattern.baseNote == 48,
               "the sequencer's blank pattern (what RESET clears to) is not blank")

        // 7g. GLIDE and DRONE (0.9.1) are on the faceplate in MODULATION and turn glide time and
        //     the amp's open level; they reach both ends of their printed scales (0-10), and every
        //     factory preset loads with exactly the GLIDE and DRONE it always had.
        let glideKnob = PanelLayout.shared.knobs.first { $0.id == "glide" }
        let droneKnob = PanelLayout.shared.knobs.first { $0.id == "drone" }
        expect(glideKnob?.parameterID == .portamento && droneKnob?.parameterID == .initialGain
               && glideKnob?.exactInPresets == true && droneKnob?.exactInPresets == true,
               "GLIDE or DRONE is missing from the faceplate, or turns the wrong thing")
        if let glideKnob, let droneKnob {
            expect(glideKnob.actual(0) == 0 && abs(glideKnob.actual(1) - 10) < 1e-4
                   && droneKnob.actual(0) == 0 && droneKnob.actual(1) == 1,
                   "GLIDE doesn't run from 0 to 10 s, or DRONE from 0 to 10")
            expect(MS26ValueText.text(for: glideKnob, value: 0.05) == "50 ms" && MS26ValueText.text(for: droneKnob, value: 1) == "100 %",
                   "the GLIDE or DRONE readout doesn't match its scale")
        }
        let glideIndex = MS26ParamID.portamento.rawValue, droneIndex = MS26ParamID.initialGain.rawValue
        let presetsKeepGlide = factory.allSatisfy { preset in
            let loaded = PanelPresetMigration.clampedToSafeRanges(preset.values)
            return loaded[glideIndex] == preset.values[glideIndex] && loaded[droneIndex] == preset.values[droneIndex]
        }
        expect(presetsKeepGlide, "a factory preset's GLIDE or DRONE changes when it loads")

        // 7h. LFO SYNC (0.9.2): the SYNC switch in MODULATION locks LFO RATE to the tempo in note
        //     lengths (4/1 to 1/32T, dotted and triplet); every preset keeps a free LFO.
        let syncSwitch = PanelLayout.shared.knobs.first { $0.id == "lfoSync" }
        let rateKnob = PanelLayout.shared.knobs.first { $0.id == "modRate" }
        expect(syncSwitch?.parameterID == .lfoSync && syncSwitch?.isSwitch == true && syncSwitch?.defaultValue == 0,
               "the LFO SYNC switch is missing from the faceplate, or isn't off by default")
        expect(rateKnob?.minimum == MS26LFOSync.knobMinimumHz && rateKnob?.maximum == MS26LFOSync.knobMaximumHz,
               "MS26LFOSync's LFO RATE range doesn't match the knob in MS26Layout.json")
        expect(MS26LFOSync.names.count == MS26LFOSync.count
               && (1..<MS26LFOSync.count).allSatisfy { MS26LFOSync.beats($0) < MS26LFOSync.beats($0 - 1) }
               && (0..<MS26LFOSync.count).allSatisfy { MS26LFOSync.index(knobHz: MS26LFOSync.knobHz(index: $0)) == $0 }
               && MS26LFOSync.index(knobHz: 0) == 0 && MS26LFOSync.index(knobHz: 1000) == MS26LFOSync.count - 1,
               "the LFO SYNC note lengths don't run slowest to fastest across the LFO RATE knob")
        expect(factory.allSatisfy { $0.values[MS26ParamID.lfoSync.rawValue] == 0 }
               && PanelPresetMigration.values(Array(AudioEngineHost.initValues().prefix(77)), cables: [])[MS26ParamID.lfoSync.rawValue] == 0,
               "a factory or older preset loads with LFO SYNC on")
        var synced = MS26Voice()
        synced.setSampleRate(48_000)
        var syncValues = AudioEngineHost.initValues()
        syncValues[MS26ParamID.lfoRate.rawValue] = Float(MS26LFOSync.knobHz(index: 8))   // 1/4
        synced.apply(parameters: syncValues)
        synced.setLFOClock(tempo: 120, beat: .nan)
        let freeHz = synced.lfoRateHz
        syncValues[MS26ParamID.lfoSync.rawValue] = 1
        synced.apply(parameters: syncValues)
        let quarterHz = synced.lfoRateHz
        synced.setLFOClock(tempo: 90, beat: 6.5)
        expect(abs(freeHz - MS26LFOSync.knobHz(index: 8)) < 1e-6 && abs(quarterHz - 2) < 1e-9
               && abs(synced.lfoRateHz - 1.5) < 1e-9 && abs(synced.lfoPhase - 0.5) < 1e-9,
               "LFO SYNC at 1/4 doesn't run at the tempo (2 Hz at 120 BPM) or start its cycle on the DAW's beat")
        if let rateKnob {
            expect(MS26ValueText.text(for: rateKnob, value: MS26LFOSync.knobHz(index: 8), lfoSynced: true) == "1/4",
                   "LFO RATE doesn't read as a note length with SYNC on")
        }

        // 7d. The triangle (0.8.4): at any PW it is centred and at full level (up to 0.8.3 it
        //     stuck at its limit, silent, whenever PW left 50%), and it never overshoots.
        for pw in [0.05, 0.3, 0.5, 0.8, 0.95] {
            var osc = Oscillator()
            osc.sampleRate = 44_100
            let hz = 261.625565
            osc.tune(hz)
            let count = Int((44_100 / hz * 20).rounded())   // 20 whole cycles from a new note
            var sum = 0.0, squares = 0.0, peak = 0.0
            for _ in 0..<count {
                let v = osc.render(wave: .triangle, pulseWidth: pw)
                sum += v
                squares += v * v
                peak = max(peak, abs(v))
            }
            let level = (squares / Double(count)).squareRoot()
            expect(abs(sum / Double(count)) < 0.01 && level > 0.55 && level < 0.58 && peak <= 1.001,
                   "the triangle at PW \(Int(pw * 100))% is off-centre or the wrong level (level \(level), peak \(peak))")
        }

        // 7b. The synth fills every iPad screen in landscape, edge to edge, with a keyboard that
        //     is still playable; portrait and narrow windows are centred.
        let pads: [(String, CGSize)] = [("iPad 11-inch", CGSize(width: 1180, height: 820)), ("iPad Pro 11-inch", CGSize(width: 1210, height: 834)),
                                        ("iPad Pro 13-inch", CGSize(width: 1376, height: 1032)), ("iPad Air 13-inch", CGSize(width: 1366, height: 1024)),
                                        ("iPad mini", CGSize(width: 1133, height: 744)), ("iPad 9th gen", CGSize(width: 1080, height: 810))]
        for (name, size) in pads {
            let layout = MS26ScreenLayout(size: size, showKeyboard: true)
            expect(layout.fills(size), "\(name): the synth does not fill the screen (\(Int(MS26ScreenLayout.width * layout.scale)) x \(Int(layout.designHeight * layout.scale)))")
            expect(layout.keyboardHeight >= MS26ScreenLayout.keyboardMinimum, "\(name): keyboard too short")
        }
        let portrait = MS26ScreenLayout(size: CGSize(width: 820, height: 1180), showKeyboard: true)
        expect(portrait.designHeight * portrait.scale <= 1180.5 && abs(MS26ScreenLayout.width * portrait.scale - 820) < 0.5,
               "portrait: the synth does not fit the width")
        let narrow = MS26ScreenLayout(size: CGSize(width: 1180, height: 500), showKeyboard: true)
        expect(narrow.designHeight * narrow.scale <= 500.5 && MS26ScreenLayout.width * narrow.scale <= 1180.5, "a short window cuts the synth off")

        // 7g. HELP (the ? key): every control it covers has a tip, no two touch spots on the top
        //     bar or bottom rail overlap, none covers the ? key, and it shows nothing while off.
        let helpSpots = MS26HelpSpots.topBar + MS26HelpSpots.faceplate
            + MS26HelpSpots.rail(y: 720, plugin: false) + MS26HelpSpots.rail(y: 720, plugin: true)
        for spot in helpSpots {
            expect(MS26HelpText.tips[spot.id] != nil, "HELP has no tip for \(spot.id)")
            expect(!spot.frame.contains(MS26HelpSpots.helpKey), "HELP spot \(spot.id) covers the ? key")
        }
        for plugin in [false, true] {
            let barSpots = MS26HelpSpots.topBar + MS26HelpSpots.rail(y: 720, plugin: plugin)
            for (i, a) in barSpots.enumerated() {
                for b in barSpots[(i + 1)...] {
                    expect(!a.frame.insetBy(dx: 1, dy: 1).intersects(b.frame), "HELP spots \(a.id) and \(b.id) overlap")
                }
            }
        }
        let helpTest = MS26Help()
        helpTest.show("lpfCutoff", frame: .zero)
        expect(helpTest.shown == nil, "HELP shows a tip while ? is off")
        helpTest.toggle()
        helpTest.show("lpfCutoff", frame: .zero)
        expect(helpTest.shown?.id == "lpfCutoff", "HELP did not show the LP CUTOFF tip")
        if let cutoff = MS26HelpSpots.faceplate.first(where: { $0.id == "lpfCutoff" }) {
            let found = MS26HelpSpots.spot(at: CGPoint(x: cutoff.frame.midX, y: cutoff.frame.midY), in: MS26HelpSpots.faceplate)
            expect(found?.id == "lpfCutoff", "a touch on LP CUTOFF finds \(found?.id ?? "nothing") for HELP")
            helpTest.point(at: cutoff)
            let first = helpTest.shown?.serial
            helpTest.point(at: cutoff)
            expect(first != nil && helpTest.shown?.serial == first, "moving the pointer over the same control restarts its bubble")
        }
        expect(MS26Help.defaultSeconds == 3.5 && MS26Help.secondsRange.contains(MS26Help.seconds),
               "HELP bubbles don't default to 3.5 seconds or the saved time is out of range")
        helpTest.toggle()
        expect(!helpTest.isOn && helpTest.shown == nil, "turning ? off left a tip on screen")

        // 8. Sound check (build machine only): every faceplate control changes the sound, and
        //    ENV 1 / ENV 2 follow their labels. See MS26SoundCheck.swift.
        var output: [String] = []
        if MS26SoundCheck.isRequested {
            let outcome = MS26SoundCheck.run()
            checks += outcome.checks
            failures += outcome.failures
            output += outcome.report.map { "MS26 SOUND CHECK: \($0)" }
        }

        if failures.isEmpty {
            output.append("MS26 self-test passed (\(checks) checks)")
        } else {
            output += failures.map { "MS26 SELF-TEST FAILED: \($0)" }
        }
        for line in output { print(line) }
        writeLogForBuildMachine(output)
    }

    /// The build machine reads the result from a file as well as the console (newer simulators
    /// don't always pass the console through). Only when it asks: the file is in Caches, which
    /// the Files app never shows.
    private static func writeLogForBuildMachine(_ lines: [String]) {
        guard ProcessInfo.processInfo.environment["MS26_SELFTEST_LOG"] == "1",
              let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let text = lines.joined(separator: "\n") + "\n"
        try? text.write(to: caches.appendingPathComponent("MS26-selftest.log"), atomically: true, encoding: .utf8)
    }
}
