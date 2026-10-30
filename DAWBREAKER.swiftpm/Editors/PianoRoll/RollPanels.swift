// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import SwiftUI

// MARK: - CLIPS, PRESETS and SETTINGS
//
// Cards that open over the roll (they work the same inside a host window, where sheets can't).

struct PanelCard<Content: View>: View {
    var title: String
    var close: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea().onTapGesture(perform: close)
            VStack(spacing: 0) {
                HStack {
                    Text(title).font(Face.font(20, .bold)).tracking(1).foregroundColor(Face.text)
                    Spacer()
                    FaceButton(title: "", icon: "xmark", size: 15, action: close).frame(width: 44, height: 40)
                }
                .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 12)
                Rule()
                content().padding(22)
            }
            .frame(width: 640)
            .background(RoundedRectangle(cornerRadius: 14).fill(Face.background))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Face.buttonEdge, lineWidth: 1))
            .shadow(color: .black.opacity(0.6), radius: 30, y: 10)
        }
    }
}

struct ClipsPanel: View {
    @ObservedObject var c: RollController

    var body: some View {
        PanelCard(title: "CLIPS", close: { c.panel = nil }) {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(c.state.clips.indices, id: \.self) { i in
                    let clip = c.state.clips[i]
                    HStack(spacing: 14) {
                        FaceButton(title: clip.name, active: c.state.activeClip == i) { c.setActiveClip(i) }.frame(width: 130, height: 44)
                        Text("\(clip.notes.count) notes").font(Face.font(14)).foregroundColor(Face.textDim).frame(width: 90, alignment: .leading)
                        Text("MIDI ch").font(Face.font(14)).foregroundColor(Face.textDim)
                        DropMenu(value: "\(clip.channel + 1)") {
                            ForEach(0..<16, id: \.self) { ch in Button("Channel \(ch + 1)") { c.setClipChannel(i, channel: ch) } }
                        }.frame(width: 90, height: 40)
                        Spacer()
                        FaceButton(title: "Clear", icon: "trash", size: 14) {
                            c.setActiveClip(i); c.clearClip()
                        }.frame(width: 100, height: 40)
                    }
                }
                Rule().padding(.vertical, 6)
                HStack(spacing: 14) {
                    Text("Length").font(Face.font(15)).foregroundColor(Face.text)
                    FaceStepper(text: "\(c.state.clip.bars) bars", width: 120, up: { c.setBars(c.state.clip.bars + 1) }, down: { c.setBars(c.state.clip.bars - 1) }).frame(height: 40)
                    Text("Loop").font(Face.font(15)).foregroundColor(Face.text).padding(.leading, 10)
                    FaceStepper(text: "\(c.loopBars) bars", width: 120,
                                up: { c.setLoop(start: c.state.loopStart, end: c.state.loopStart + (c.loopBars + 1) * c.barTicks) },
                                down: { c.setLoop(start: c.state.loopStart, end: c.state.loopStart + max(1, c.loopBars - 1) * c.barTicks) }).frame(height: 40)
                    Spacer()
                }
                HStack(spacing: 14) {
                    Text("Play").font(Face.font(15)).foregroundColor(Face.text)
                    FaceButton(title: "All clips", active: c.state.playAllClips) { c.setPlayAllClips(true) }.frame(width: 120, height: 40)
                    FaceButton(title: "Active clip", active: !c.state.playAllClips) { c.setPlayAllClips(false) }.frame(width: 120, height: 40)
                    Spacer()
                }
                Text(c.isPlugin ? "In a DAW, one CPTP per track: set each track's instance to a different clip and it plays only that clip."
                                : "Melody, Chords and Bass play together in the app; DRAG MIDI hands every clip with notes to the DAW as its own track.")
                    .font(Face.font(13)).foregroundColor(Face.textDim)
            }
        }
    }
}

struct PresetsPanel: View {
    @ObservedObject var c: RollController
    @State private var name = ""
    @State private var files: [PresetFile] = []

    var body: some View {
        PanelCard(title: "PRESETS", close: { c.panel = nil }) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    TextField("Preset name", text: $name)
                        .font(Face.font(15)).foregroundColor(Face.text)
                        .padding(.horizontal, 12).frame(height: 42)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Face.well))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Face.buttonEdge, lineWidth: 1))
                    FaceButton(title: "SAVE", icon: "square.and.arrow.down", style: .redOutline, size: 14) {
                        let n = name.isEmpty ? c.presetName : name
                        c.savePreset(name: n)
                        files = c.presets()
                    }.frame(width: 120, height: 42)
                }
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(files) { f in
                            HStack(spacing: 10) {
                                FaceButton(title: f.name, icon: f.isFactory ? "sparkles" : "doc", active: f.name == c.presetName, size: 14) {
                                    c.load(f); name = f.name
                                }.frame(height: 40)
                                if !f.isFactory {
                                    FaceButton(title: "", icon: "trash", size: 13) {
                                        c.delete(f); files = c.presets()
                                    }.frame(width: 44, height: 40)
                                }
                            }
                        }
                    }
                }
                .frame(height: 360)
                Text("Presets live in Files › CPTP › Presets (.cptp). A preset brings back the three clips, every lane, the scale, chord, generator and expression settings.")
                    .font(Face.font(13)).foregroundColor(Face.textDim)
            }
        }
        .onAppear { files = c.presets(); name = c.presetName }
    }
}

struct SettingsPanel: View {
    @ObservedObject var c: RollController

    var body: some View {
        PanelCard(title: "SETTINGS", close: { c.panel = nil }) {
            VStack(alignment: .leading, spacing: 16) {
                row("Time signature") {
                    FaceStepper(text: "\(c.state.timeSigNum)", width: 70, up: { c.setTimeSignature(num: c.state.timeSigNum + 1, den: c.state.timeSigDen) },
                                down: { c.setTimeSignature(num: c.state.timeSigNum - 1, den: c.state.timeSigDen) }).frame(height: 40)
                    Text("/").foregroundColor(Face.textDim)
                    DropMenu(value: "\(c.state.timeSigDen)") {
                        ForEach([2, 4, 8, 16], id: \.self) { d in Button("\(d)") { c.setTimeSignature(num: c.state.timeSigNum, den: d) } }
                    }.frame(width: 70, height: 40)
                }
                if !c.isPlugin {
                    row("Count-in") {
                        DropMenu(value: c.state.countInBars == 0 ? "Off" : "\(c.state.countInBars) bar\(c.state.countInBars == 1 ? "" : "s")") {
                            ForEach(0..<3, id: \.self) { b in Button(b == 0 ? "Off" : "\(b) bar\(b == 1 ? "" : "s")") { c.setCountIn(bars: b) } }
                        }.frame(width: 120, height: 40)
                        Text("Metronome").font(Face.font(15)).foregroundColor(Face.text).padding(.leading, 16)
                        FaceToggle(isOn: Binding(get: { c.state.metronome }, set: { c.setMetronome($0) }))
                    }
                    row("Preview synth") {
                        FaceToggle(isOn: Binding(get: { c.state.previewSynth }, set: { v in c.set { $0.previewSynth = v } }))
                        Text("MIDI out").font(Face.font(15)).foregroundColor(Face.text).padding(.leading, 16)
                        FaceToggle(isOn: Binding(get: { c.state.midiOutEnabled }, set: { v in c.set { $0.midiOutEnabled = v } }))
                        Text("CPTP Out appears in other apps as a MIDI source").font(Face.font(12)).foregroundColor(Face.textDim)
                    }
                }
                row("Chord mode") {
                    FaceToggle(isOn: Binding(get: { c.state.chordMode }, set: { c.setChordMode($0) }))
                    Text("One key = one chord of the key: C3 = I, D3 = ii … on a MIDI keyboard and the typing keys (⌥C)").font(Face.font(12)).foregroundColor(Face.textDim)
                }
                row("MPE") {
                    FaceToggle(isOn: Binding(get: { c.state.mpeMode }, set: { c.setMPEMode($0) }))
                    Text("Each note on its own channel (2–16) with the MPE lane as CC74").font(Face.font(12)).foregroundColor(Face.textDim)
                }
                row("Mod lane CC") {
                    DropMenu(value: "CC \(c.state.laneController)") {
                        ForEach([1, 2, 7, 10, 11, 71, 74, 91, 93], id: \.self) { cc in Button("CC \(cc)") { c.setLaneController(cc) } }
                    }.frame(width: 110, height: 40)
                }
                row("Edit") {
                    FaceButton(title: "Select all", size: 14) { c.selectAll(); c.panel = nil }.frame(width: 110, height: 40)
                    FaceButton(title: "Delete selected", size: 14, enabled: !c.selection.isEmpty) { c.deleteSelection(); c.panel = nil }.frame(width: 150, height: 40)
                }
                Rule()
                Text("CPTP · Can't Play The Piano · Danger Audio. Support: tmdangerfield@yahoo.com")
                    .font(Face.font(12)).foregroundColor(Face.textDim)
            }
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(title).font(Face.font(15)).foregroundColor(Face.text).frame(width: 130, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }
}
