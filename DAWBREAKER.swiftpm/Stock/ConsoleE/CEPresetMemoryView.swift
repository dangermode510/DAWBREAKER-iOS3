// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from ConsoleE. Renamed types: see Stock/ConsoleE/PORT_NOTES.md.
import SwiftUI
import UIKit

/// The Preset Memory screen: the same layout as MS26's Patch Memory (banks on
/// the left, search and category filters over a grid of preset cards, the
/// current preset on the right), in the faceplate's steel-blue console colors.
/// It only calls StripModel's preset functions, so presets keep restoring the
/// exact same parameter values as before.
struct PresetMemoryView: View {
    @ObservedObject var model: StripModel
    /// The standalone app's audio controls; nil inside an AUv3 host.
    var audioPanel: (() -> AnyView)?
    /// The faceplate choice: classic or Platinum.
    var platinumFace: Binding<Bool>?
    let close: () -> Void
    let saveAsNew: () -> Void
    let importPreset: () -> Void
    let exportPreset: () -> Void

    /// Opens on the audio import page (standalone app); an AUv3 host has no audio page, so it shows presets.
    @State private var tab = Tab.audio
    @State private var bank = Bank.all
    @State private var category = "ALL"
    @State private var search = ""

    enum Tab { case presets, audio, settings }
    enum Bank: Hashable { case all, favorites, factory, user }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 860
            let narrow = geometry.size.width < 600
            VStack(spacing: 0) {
                header(narrow: narrow)
                MemoryStyle.rule
                if tab == .settings, let platinumFace {
                    CESettingsPanel(platinum: platinumFace).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if tab == .audio, let audioPanel {
                    audioPanel().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 0) {
                        if wide { sidebar.frame(width: 214); MemoryStyle.verticalRule }
                        VStack(spacing: 0) {
                            if !wide { compactBanks }
                            browser
                        }
                        if wide { MemoryStyle.verticalRule; detail.frame(width: 262) }
                    }
                    if !wide { MemoryStyle.rule; compactDetail(narrow: narrow) }
                }
            }
            .background(MemoryStyle.background)
            .overlay(Rectangle().stroke(MemoryStyle.edge, lineWidth: 1))
        }
        .preferredColorScheme(.dark)
    }

    // MARK: Header

    @ViewBuilder private func header(narrow: Bool) -> some View {
        if narrow {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("PRESET MEMORY").font(.system(size: 18, weight: .heavy, design: .monospaced))
                            .foregroundColor(MemoryStyle.accent).lineLimit(1).minimumScaleFactor(0.7)
                        Text(model.isModified ? "MODIFIED" : "READY")
                            .font(MemoryStyle.small).foregroundColor(model.isModified ? MemoryStyle.amber : MemoryStyle.muted)
                    }
                    Spacer(minLength: 4)
                    MemoryButton(title: "CLOSE", symbol: "xmark", action: close).frame(width: 104)
                }
                // The tabs get a row of their own on iPhone, so SETTINGS (the
                // classic or Platinum faceplate) is never squeezed off screen.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { tabChips }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        } else {
            HStack(spacing: 14) {
                Text("PRESET MEMORY").font(MemoryStyle.title).foregroundColor(MemoryStyle.accent)
                Text(model.isModified ? "MODIFIED" : "READY")
                    .font(MemoryStyle.label).foregroundColor(model.isModified ? MemoryStyle.amber : MemoryStyle.muted)
                Spacer(minLength: 8)
                HStack(spacing: 6) { tabChips }
                MemoryButton(title: "CLOSE", symbol: "xmark", action: close).frame(width: 130)
            }
            .padding(.horizontal, 18).frame(height: 64)
        }
    }

    /// AUDIO (standalone app only), PRESETS and SETTINGS.
    @ViewBuilder private var tabChips: some View {
        let onPresets = tab == .presets || (tab == .audio && audioPanel == nil)
        if audioPanel != nil {
            MemoryChip(title: "AUDIO", selected: tab == .audio) { tab = .audio }
        }
        if audioPanel != nil || platinumFace != nil {
            MemoryChip(title: "PRESETS", selected: onPresets) { tab = .presets }
        }
        if platinumFace != nil {
            MemoryChip(title: "SETTINGS", selected: tab == .settings) { tab = .settings }
        }
    }

    // MARK: Banks

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("FACTORY").font(MemoryStyle.small).foregroundColor(MemoryStyle.muted).padding(.top, 14)
            bankRow(.all, "ALL", symbol: "square.grid.2x2", count: StripPreset.factory.count + model.userPresets.count)
            bankRow(.favorites, "FAVORITES", symbol: "star.fill", count: favoritePresets.count)
            bankRow(.factory, "CONSOLE E", symbol: "lock.fill", count: StripPreset.factory.count)
            Text("YOUR BANKS").font(MemoryStyle.small).foregroundColor(MemoryStyle.muted).padding(.top, 12)
            bankRow(.user, "USER", symbol: "folder.fill", count: model.userPresets.count)
            Spacer(minLength: 12)
            MemoryButton(title: "INIT PRESET", symbol: "circle.dashed") { model.reset() }
            MemoryButton(title: "IMPORT", symbol: "square.and.arrow.down", action: importPreset)
                .padding(.bottom, 14)
        }
        .padding(.horizontal, 14)
    }

    private var compactBanks: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                MemoryChip(title: "ALL", selected: bank == .all) { bank = .all }
                MemoryChip(title: "★ FAVORITES", selected: bank == .favorites) { bank = .favorites }
                MemoryChip(title: "CONSOLE E", selected: bank == .factory) { bank = .factory }
                MemoryChip(title: "USER", selected: bank == .user) { bank = .user }
                MemoryChip(title: "INIT", selected: false) { model.reset() }
                MemoryChip(title: "IMPORT", selected: false, action: importPreset)
            }
            .padding(.horizontal, 14).padding(.top, 12)
        }
    }

    private func bankRow(_ value: Bank, _ title: String, symbol: String, count: Int) -> some View {
        let selected = bank == value
        return Button { bank = value } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 14, weight: .bold))
                Text(title).font(MemoryStyle.button)
                Spacer()
                Text("\(count)").font(MemoryStyle.label).foregroundColor(selected ? MemoryStyle.text : MemoryStyle.muted)
            }
            .foregroundColor(selected ? .white : MemoryStyle.text)
            .padding(.horizontal, 14).frame(height: 52)
            .background(RoundedRectangle(cornerRadius: 2).fill(selected ? MemoryStyle.selected : MemoryStyle.card))
            .overlay(RoundedRectangle(cornerRadius: 2).stroke(selected ? MemoryStyle.accent.opacity(0.7) : MemoryStyle.edge, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: Browser

    private var browser: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .semibold))
                    .foregroundColor(MemoryStyle.muted)
                TextField("", text: $search, prompt: Text("SEARCH ALL PRESETS").foregroundColor(MemoryStyle.muted))
                    .font(MemoryStyle.field).foregroundColor(MemoryStyle.text)
                    .textInputAutocapitalization(.characters).disableAutocorrection(true)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundColor(MemoryStyle.muted)
                }
            }
            .padding(.horizontal, 14).frame(height: 52)
            .background(RoundedRectangle(cornerRadius: 2).fill(MemoryStyle.well))
            .overlay(RoundedRectangle(cornerRadius: 2).stroke(MemoryStyle.edge, lineWidth: 1))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(categories, id: \.self) { name in
                        MemoryChip(title: name, selected: category == name) { category = name }
                    }
                }
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 10)], spacing: 10) {
                    ForEach(visible, id: \.preset.name) { entry in
                        PresetCard(model: model, entry: entry)
                    }
                }
                .padding(.bottom, 16)
                if visible.isEmpty {
                    Text(bank == .favorites ? "Tap a star to add favorites." :
                         bank == .user ? "No saved presets yet. Press SAVE AS NEW to keep one." : "No presets match.")
                        .font(MemoryStyle.body).foregroundColor(MemoryStyle.muted).padding(.top, 40)
                }
            }
        }
        .padding(.horizontal, 14).padding(.top, 14)
    }

    private var categories: [String] {
        var names = ["ALL"]
        for preset in StripPreset.factory {
            let name = PresetInfo.category(preset.name, user: false)
            if !names.contains(name) { names.append(name) }
        }
        if !model.userPresets.isEmpty { names.append("USER") }
        return names
    }

    private var favoritePresets: [StripPreset] { model.allPresets.filter { model.favorites.contains($0.name) } }

    private var visible: [PresetEntry] {
        let factory = StripPreset.factory.enumerated().map {
            PresetEntry(number: String(format: "%03d", $0.offset + 1), preset: $0.element, user: false)
        }
        let user = model.userPresets.enumerated().map {
            PresetEntry(number: String(format: "U%02d", $0.offset + 1), preset: $0.element, user: true)
        }
        var entries: [PresetEntry]
        switch bank {
        case .all: entries = factory + user
        case .favorites: entries = (factory + user).filter { model.favorites.contains($0.preset.name) }
        case .factory: entries = factory
        case .user: entries = user
        }
        if category != "ALL" { entries = entries.filter { $0.category == category } }
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        if !query.isEmpty {
            entries = entries.filter {
                $0.preset.name.lowercased().contains(query) || $0.category.lowercased().contains(query)
                    || $0.sections.joined(separator: " ").lowercased().contains(query)
            }
        }
        return entries
    }

    // MARK: Current preset

    private var detail: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.presetName.uppercased())
                .font(.custom("DBLCDTempBlack", size: 30))
                .foregroundColor(MemoryStyle.lcd)
                .shadow(color: MemoryStyle.lcd.opacity(0.55), radius: 4)
                .lineLimit(2).minimumScaleFactor(0.5)
                .padding(.top, 18)
            Text(detailText).font(MemoryStyle.body).foregroundColor(MemoryStyle.text)
                .fixedSize(horizontal: false, vertical: true)
            if !PresetInfo.sections(model.values).isEmpty {
                Text(PresetInfo.sections(model.values).joined(separator: " · "))
                    .font(MemoryStyle.small).foregroundColor(MemoryStyle.accent)
            }
            Text("A/B  SLOT \(model.isB ? "B" : "A")").font(MemoryStyle.small).foregroundColor(MemoryStyle.muted)
            Spacer()
            MemoryButton(title: "EXPORT", symbol: "square.and.arrow.up", action: exportPreset)
            HStack(spacing: 8) {
                MemoryButton(title: "SAVE", symbol: "square.and.arrow.down.fill", enabled: model.isUserPreset && model.isModified) {
                    model.savePreset(name: model.presetName)
                }
                MemoryButton(title: "SAVE AS NEW", symbol: "plus", action: saveAsNew)
            }
            .padding(.bottom, 16)
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder private func compactDetail(narrow: Bool) -> some View {
        let name = Text(model.presetName.uppercased())
            .font(.custom("DBLCDTempBlack", size: 22)).foregroundColor(MemoryStyle.lcd)
            .lineLimit(1).minimumScaleFactor(0.5)
        let save = MemoryButton(title: "SAVE", symbol: "square.and.arrow.down.fill",
                                enabled: model.isUserPreset && model.isModified) { model.savePreset(name: model.presetName) }
        if narrow {
            VStack(spacing: 8) {
                HStack { name; Spacer() }
                HStack(spacing: 6) {
                    MemoryButton(title: "EXPORT", symbol: "square.and.arrow.up", action: exportPreset)
                    save
                    MemoryButton(title: "SAVE NEW", symbol: "plus", action: saveAsNew)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        } else {
            HStack(spacing: 10) {
                name
                Spacer()
                MemoryButton(title: "EXPORT", symbol: "square.and.arrow.up", action: exportPreset).frame(width: 120)
                save.frame(width: 110)
                MemoryButton(title: "SAVE AS NEW", symbol: "plus", action: saveAsNew).frame(width: 160)
            }
            .padding(.horizontal, 14).frame(height: 64)
        }
    }

    private var detailText: String {
        if model.isModified {
            return model.isUserPreset
                ? "Changed since it was saved. Press SAVE to update it or SAVE AS NEW to keep both."
                : "Unsaved changes. Press SAVE AS NEW to keep them."
        }
        return PresetInfo.description(model.presetName, user: model.isUserPreset)
    }
}

// MARK: - Cards

struct PresetEntry {
    let number: String
    let preset: StripPreset
    let user: Bool
    var category: String { PresetInfo.category(preset.name, user: user) }
    var sections: [String] { PresetInfo.sections(preset.values) }
}

private struct PresetCard: View {
    @ObservedObject var model: StripModel
    let entry: PresetEntry

    var body: some View {
        let current = model.presetName == entry.preset.name
        let favorite = model.favorites.contains(entry.preset.name)
        ZStack(alignment: .topTrailing) {
            Button { model.load(entry.preset) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(entry.number).font(MemoryStyle.label).foregroundColor(MemoryStyle.accent)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 2).fill(MemoryStyle.well))
                        Text(entry.category).font(MemoryStyle.small).foregroundColor(MemoryStyle.muted)
                    }
                    Text(entry.preset.name.uppercased()).font(MemoryStyle.button)
                        .foregroundColor(MemoryStyle.text).lineLimit(1).minimumScaleFactor(0.7)
                    Text(entry.sections.isEmpty ? "FLAT" : entry.sections.joined(separator: " · "))
                        .font(MemoryStyle.small).foregroundColor(MemoryStyle.subtle).lineLimit(1)
                }
                .padding(14).frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 2).fill(current ? MemoryStyle.selected.opacity(0.55) : MemoryStyle.card))
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(current ? MemoryStyle.accent : MemoryStyle.edge,
                                                                  lineWidth: current ? 2 : 1))
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button { model.toggleFavorite(entry.preset.name) } label: {
                    Label(favorite ? "Remove from favorites" : "Add to favorites", systemImage: favorite ? "star.slash" : "star")
                }
                if entry.user {
                    Button(role: .destructive) { model.deleteUserPreset(entry.preset.name) } label: {
                        Label("Delete preset", systemImage: "trash")
                    }
                }
            }
            Button { model.toggleFavorite(entry.preset.name) } label: {
                Image(systemName: favorite ? "star.fill" : "star")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(favorite ? MemoryStyle.amber : MemoryStyle.muted)
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(favorite ? "Remove \(entry.preset.name) from favorites" : "Add \(entry.preset.name) to favorites")
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Preset descriptions

enum PresetInfo {
    private static let factory: [String: (category: String, text: String)] = {
        var d: [String: (category: String, text: String)] = [:]
        d["Default"] = ("INIT", "Every control at its starting point: a clean, flat channel to build from.")
        d["Vocal Focus"] = ("VOCALS", "Rumble filtered at 80 Hz, gentle 3:1 compression, a little air on top and less mud in the low mids.")
        d["Drum Punch"] = ("DRUMS", "Black EQ with punchy 4:1 compression and a fast release, plus extra low end and snap.")
        d["Bass Control"] = ("BASS", "Sub rumble cleared, steady 4:1 compression, more weight and a touch of bite at 1.2 kHz.")
        d["De-Esser"] = ("VOCALS", "The EQ feeds the compressor's sidechain to catch harsh S sounds around 6.5 kHz.")
        d["Mix Polish"] = ("MIX", "Light 2:1 glue compression with a gentle lift at both ends.")
        d["Lead Vocal Modern"] = ("VOCALS", "Bright, upfront lead: 100 Hz high-pass, 4:1 with a quick release, mud cut at 300 Hz and a shelf of air at 12 kHz.")
        d["Lead Vocal Warm"] = ("VOCALS", "Smooth and full: Analog on, gentle 2.5:1, a little chest at 180 Hz and softened 3 kHz edge.")
        d["Rap Vocal Upfront"] = ("VOCALS", "Dense and in your face: 6:1 with a fast attack, boxiness out at 450 Hz, presence at 4 kHz.")
        d["Rap Ad-Libs"] = ("VOCALS", "Thinner and brighter so ad-libs sit behind the lead: 200 Hz high-pass, heavy compression, lots of top.")
        d["Background Vocals"] = ("VOCALS", "Tucked and wide: low end trimmed, 4:1, a soft 2.5 kHz dip so they never fight the lead.")
        d["Breathy Pop Vocal"] = ("VOCALS", "Airy and intimate: 3:1, a gentle bell at 5 kHz and a big 16 kHz air shelf.")
        d["Soul Vocal"] = ("VOCALS", "Rich and round with Analog on: 3:1, warmth at 200 Hz, a soft top that never gets harsh.")
        d["Gospel Lead"] = ("VOCALS", "Built for big dynamic leads: 4:1 with a slower release, clarity at 2.8 kHz, controlled lows.")
        d["Choir Bus"] = ("VOCALS", "Glues a whole choir: 2:1, gentle low-mid cleanup and a lift in the air band.")
        d["Telephone Vocal"] = ("VOCALS", "The classic lo-fi effect: filtered between 350 Hz and 3.5 kHz with a nasal bump at 1.5 kHz.")
        d["Spoken Word"] = ("VOCALS", "Clear, even speech: 3:1, low rumble gone, intelligibility at 3 kHz and a light expander for room noise.")
        d["Podcast Voice"] = ("VOCALS", "Broadcast-style voice: 4:1, a touch of proximity warmth at 120 Hz, harshness tamed at 6 kHz.")
        d["Vocal Doubler Thin"] = ("VOCALS", "Thinned-out double that sits behind the main take: 250 Hz high-pass, darker top.")
        d["Harsh Vocal Tamer"] = ("VOCALS", "For bright or sibilant takes: dynamic de-essing at 7 kHz plus a gentle 3.2 kHz dip.")
        d["Kick Deep"] = ("DRUMS", "Big, round kick: sub at 60 Hz, cardboard scooped at 350 Hz, click at 4 kHz.")
        d["Kick Punchy"] = ("DRUMS", "Tight and forward: 4:1 with a fast release, thump at 80 Hz and beater at 3 kHz.")
        d["Kick Gated"] = ("DRUMS", "Gate shuts the bleed between hits, with a short release for a dry, tight kick.")
        d["808 Kick Click"] = ("DRUMS", "Adds attack to a long 808: high-pass off, 2.5 kHz bite, sub kept intact.")
        d["Snare Crack"] = ("DRUMS", "Snappy snare: body at 200 Hz, ring dipped at 900 Hz, crack at 5 kHz, 4:1 for punch.")
        d["Snare Fat"] = ("DRUMS", "Thick, heavy snare with Analog on: lots of 180 Hz body and a softer top.")
        d["Snare Gated"] = ("DRUMS", "Gate cleans hi-hat bleed off the snare mic, plus crack and body.")
        d["Rimshot Bright"] = ("DRUMS", "Thin and cutting: 150 Hz high-pass, a big lift at 6 kHz.")
        d["Toms Full"] = ("DRUMS", "Rich toms that ring: gate with a long release, weight at 100 Hz, boxiness out at 500 Hz.")
        d["Floor Tom Boom"] = ("DRUMS", "Deep floor tom: 80 Hz boom, attack at 3.5 kHz and a gate for the bleed.")
        d["Hi-Hat Crisp"] = ("DRUMS", "Clean, sparkly hats: 300 Hz high-pass, clang dipped at 1 kHz, air at 12 kHz.")
        d["Hi-Hat Soft"] = ("DRUMS", "Takes the edge off harsh hats: 250 Hz high-pass and a darker top.")
        d["Overheads Clear"] = ("DRUMS", "Cymbal-focused overheads: 120 Hz high-pass, light 2:1 and an air shelf.")
        d["Overheads Full Kit"] = ("DRUMS", "Whole-kit overheads with body: low end kept, gentle 3:1, a touch of presence.")
        d["Room Smash"] = ("DRUMS", "Crushed room mics for size: 20:1 with a fast attack and release, lots of top.")
        d["Room Natural"] = ("DRUMS", "Open room sound: light 2:1, low mids cleaned up.")
        d["Drum Bus Glue"] = ("DRUMS", "Holds the kit together: 4:1 with a 0.3 s release, small lift at both ends.")
        d["Drum Bus Crush"] = ("DRUMS", "Aggressive parallel-style bus: heavy compression, Analog on, punch at 100 Hz.")
        d["Trap Hats & Perc"] = ("DRUMS", "Sharp, bright hats and percs: high-pass at 350 Hz and a strong top boost.")
        d["Clap Snap"] = ("DRUMS", "Claps that cut: body at 1 kHz, snap at 3 kHz, 200 Hz high-pass.")
        d["Bass DI Solid"] = ("BASS", "Even, solid DI bass: 4:1, 80 Hz weight, string definition at 800 Hz.")
        d["Bass Amp Grit"] = ("BASS", "Mic'd amp with Analog drive: low mids for growl, top rolled off.")
        d["808 Sub Control"] = ("BASS", "Keeps an 808 steady and clean: 6:1 with a slow release, sub kept, mud trimmed at 250 Hz.")
        d["808 Distorted"] = ("BASS", "Gritty 808 that reads on small speakers: Analog on, mic gain up, 1 kHz bite.")
        d["Synth Bass Tight"] = ("BASS", "Punchy synth bass: 30 Hz high-pass, 4:1, a little click at 2 kHz.")
        d["Upright Bass"] = ("BASS", "Natural acoustic bass: boom tamed at 120 Hz, finger noise and wood at 1.5 kHz.")
        d["Bass Mono Anchor"] = ("BASS", "Makes the bass fully mono and centered with steady compression.")
        d["Acoustic Strum"] = ("GUITAR", "Clear strummed acoustic: 90 Hz high-pass, boom cut at 200 Hz, sparkle at 10 kHz.")
        d["Acoustic Fingerpick"] = ("GUITAR", "Warm, detailed fingerpicking: gentle 2:1, wood at 150 Hz, string detail at 5 kHz.")
        d["Electric Clean"] = ("GUITAR", "Glassy clean guitar: 100 Hz high-pass, 3 kHz chime, light compression.")
        d["Electric Crunch"] = ("GUITAR", "Crunchy rhythm guitar: low end tightened, mud out at 400 Hz, bite at 2 kHz.")
        d["Heavy Guitar Wall"] = ("GUITAR", "Big distorted guitars: high-pass at 80 Hz, fizz trimmed above 9 kHz, mids scooped a little.")
        d["Funk Guitar"] = ("GUITAR", "Snappy funk rhythm: 4:1 with a fast attack, thin low end, bright 4 kHz.")
        d["Lead Guitar Sing"] = ("GUITAR", "Lead guitar that sings over the mix: 2.5 kHz presence, a touch of compression.")
        d["Guitar Out of the Way"] = ("GUITAR", "Carves guitars around a vocal: 2–3 kHz dip, 120 Hz high-pass.")
        d["Grand Piano"] = ("KEYS", "Full, clear piano: low end kept, boxiness cut at 400 Hz, a touch of air.")
        d["Pop Piano Bright"] = ("KEYS", "Piano that cuts through a busy mix: 120 Hz high-pass, 3 kHz presence, 3:1.")
        d["Rhodes Warm"] = ("KEYS", "Soft, bell-like electric piano: Analog on, warmth at 200 Hz, top smoothed.")
        d["Organ Drive"] = ("KEYS", "Gritty organ with Analog drive, 800 Hz growl and tamed lows.")
        d["Wurli Bite"] = ("KEYS", "Barky electric piano: 1.5 kHz bite and controlled low mids.")
        d["Keys Background"] = ("KEYS", "Keeps chords behind the vocal: 2.5 kHz dip, 200 Hz high-pass, wide.")
        d["Upright Piano Lo-fi"] = ("KEYS", "Dusty, boxy upright: filtered top and bottom, low-mid bump, Analog on.")
        d["Synth Pad Wide"] = ("SYNTH", "Big, wide pads: 150 Hz high-pass, gentle top, Extra Wide on.")
        d["Synth Lead Cut"] = ("SYNTH", "Lead synth that cuts: 2 kHz bite, thin low end, 4:1.")
        d["Synth Pluck Snap"] = ("SYNTH", "Plucks with attack: fast compression and a 5 kHz lift.")
        d["Arp Sparkle"] = ("SYNTH", "Arps that shimmer: 200 Hz high-pass and a big 14 kHz shelf.")
        d["Supersaw Tamer"] = ("SYNTH", "Bright supersaws without the harshness: dip at 3.5 kHz, low mids cleaned.")
        d["Analog Synth Warm"] = ("SYNTH", "Rounder, warmer synths: Analog on, LPF at 10 kHz, warmth at 250 Hz.")
        d["Strings Lush"] = ("ORCHESTRAL", "Silky strings: 80 Hz high-pass, harshness smoothed at 3 kHz, air on top.")
        d["Brass Bold"] = ("ORCHESTRAL", "Horns with punch: 3:1, body at 400 Hz, brassy edge at 2.5 kHz.")
        d["Sax Smooth"] = ("ORCHESTRAL", "Smooth sax: honk dipped at 1 kHz, warmth at 200 Hz, gentle 3:1.")
        d["Flute Air"] = ("ORCHESTRAL", "Breathy flute: 200 Hz high-pass, air at 10 kHz.")
        d["Cello Body"] = ("ORCHESTRAL", "Full cello: warmth at 150 Hz, bow detail at 2 kHz.")
        d["Shaker & Tamb"] = ("PERC", "Clean shakers and tambourine: 400 Hz high-pass, bright top, light compression.")
        d["Congas & Bongos"] = ("PERC", "Hand drums with tone and slap: 120 Hz body, 4 kHz slap.")
        d["Percussion Loop"] = ("PERC", "Brings a perc loop forward: 4:1, low end trimmed, 5 kHz presence.")
        d["Mix Bus Gentle"] = ("MIX", "Barely-there glue: 2:1, 1 s release, 1 dB of air.")
        d["Mix Bus Punch"] = ("MIX", "More energy on the mix: 4:1 with a 0.3 s release, low end firmed up.")
        d["Master Warmth"] = ("MIX", "Analog warmth across the mix with a small low-mid lift.")
        d["Beat Bus"] = ("MIX", "For a whole instrumental: 3:1 glue, 30 Hz high-pass, punch and sparkle.")
        d["Mono Check"] = ("MIX", "Folds the stereo image to mono to check how a mix translates.")
        d["Wide Stereo Bus"] = ("MIX", "Opens up a stereo bus while keeping the lows centered.")
        d["Instrumental Under Vocal"] = ("MIX", "Dips the beat around the vocal range so the voice sits on top.")
        d["Trap Vocal Lead"] = ("TRAP PACK", "Modern trap lead: tight 6:1, 120 Hz high-pass, 4 kHz presence and bright air.")
        d["Trap 808"] = ("TRAP PACK", "808 that hits and holds: steady compression, sub bell at 50 Hz, 900 Hz grit for phones.")
        d["Trap Snare/Clap"] = ("TRAP PACK", "Hard, bright snare or clap: 180 Hz high-pass, 3.5 kHz crack, fast 5:1.")
        d["Trap Hi-Hats"] = ("TRAP PACK", "Crisp rolling hats: 400 Hz high-pass and lots of 14 kHz shine.")
        d["Trap Melody"] = ("TRAP PACK", "Keeps melodies dark and out of the vocal's way: 200 Hz high-pass, 3 kHz dip, wide.")
        d["R&B Silky Vocal"] = ("R&B PACK", "Smooth R&B lead: 3:1, warm low mids, silky 12 kHz air with harshness tucked at 3 kHz.")
        d["R&B Stack Vocals"] = ("R&B PACK", "Lush, wide stacks: 180 Hz high-pass, 5:1, airy and spread.")
        d["R&B Kick Soft"] = ("R&B PACK", "Rounded kick that sits under the groove: 60 Hz warmth, softened click.")
        d["R&B Bass Warm"] = ("R&B PACK", "Warm, round bass: Analog on, 100 Hz fullness, top rolled at 5 kHz.")
        d["R&B Keys Glow"] = ("R&B PACK", "Glowing keys: warmth at 250 Hz, smooth top, wide.")
        d["Boom Bap Drums"] = ("HIP-HOP PACK", "Dusty, knocking drum bus: Analog on, 10:1 crush, 100 Hz punch and darker top.")
        d["Hip-Hop Vocal"] = ("HIP-HOP PACK", "Clear, confident rap vocal: 5:1, mud out at 400 Hz, presence at 3.5 kHz.")
        d["Sample Chop Grit"] = ("HIP-HOP PACK", "Gives samples that record-player feel: filtered top and bottom, Analog drive.")
        d["Hip-Hop Bass"] = ("HIP-HOP PACK", "Big, controlled low end: 4:1, sub at 60 Hz, a little growl at 700 Hz.")
        d["Hip-Hop Snare"] = ("HIP-HOP PACK", "Fat, cracking snare: 200 Hz body, 5 kHz crack, 4:1.")
        d["Pop Lead Vocal"] = ("POP PACK", "Polished pop lead: 4:1, 300 Hz cleanup, bright 15 kHz air.")
        d["Pop Drums Tight"] = ("POP PACK", "Clean, tight drum bus: 4:1 with a quick release, punch and shine.")
        d["Pop Synth Bright"] = ("POP PACK", "Shiny synth layer: 150 Hz high-pass, bright top, wide.")
        d["Pop Acoustic"] = ("POP PACK", "Crisp pop acoustic: 120 Hz high-pass, boom cut, sparkle at 12 kHz.")
        d["Pop Bass Clean"] = ("POP PACK", "Defined bass that works on any speaker: 4:1, 80 Hz weight, 1 kHz definition.")
        d["Rock Vocal"] = ("ROCK PACK", "Gritty rock vocal: Analog on, 5:1, 2.5 kHz edge.")
        d["Rock Kick"] = ("ROCK PACK", "Rock kick with beater: 70 Hz thump, 400 Hz scooped, 3.5 kHz click.")
        d["Rock Snare"] = ("ROCK PACK", "Big rock snare: body, crack and a gate to clean the hats.")
        d["Rock Guitars"] = ("ROCK PACK", "Wide rhythm guitars: 90 Hz high-pass, fizz trimmed, 1.5 kHz push.")
        d["Rock Bass Pick"] = ("ROCK PACK", "Picked bass that cuts: Analog on, 800 Hz growl, 2.5 kHz pick attack.")
        d["Gospel Choir"] = ("GOSPEL PACK", "Big choir that stays clear: 2.5:1, low mids cleaned, wide and airy.")
        d["Gospel Organ"] = ("GOSPEL PACK", "Classic church organ grit: Analog on, 700 Hz growl, controlled lows.")
        d["Gospel Drums"] = ("GOSPEL PACK", "Fast, punchy chops drums: 4:1 quick release, attack at 4 kHz.")
        d["Gospel Keys"] = ("GOSPEL PACK", "Bright, articulate piano for runs: 100 Hz high-pass, 3 kHz clarity.")
        d["Gospel Bass"] = ("GOSPEL PACK", "Busy bass lines that stay even: 5:1, 1 kHz definition.")
        d["Neo Soul Vocal"] = ("NEO SOUL PACK", "Warm and present: Analog on, 3:1, chest at 180 Hz, silky top.")
        d["Neo Soul Rhodes"] = ("NEO SOUL PACK", "Velvet electric piano: Analog on, soft top, 200 Hz warmth.")
        d["Neo Soul Drums"] = ("NEO SOUL PACK", "Loose, warm kit: Analog on, gentle 3:1, top rolled off.")
        d["Neo Soul Bass"] = ("NEO SOUL PACK", "Round, thumby bass: Analog on, 90 Hz weight, top rolled at 3 kHz.")
        d["Neo Soul Guitar"] = ("NEO SOUL PACK", "Soft, jazzy guitar: 120 Hz high-pass, smooth top, a little 800 Hz warmth.")
        d["Lo-fi Drums"] = ("LO-FI PACK", "Dusty drums: filtered between 120 Hz and 7 kHz, Analog on, squashed.")
        d["Lo-fi Keys"] = ("LO-FI PACK", "Muffled tape-style keys: low-pass at 5 kHz, low-mid bump, Analog on.")
        d["Lo-fi Vocal"] = ("LO-FI PACK", "Radio-style vocal chop: 300 Hz to 5 kHz, mid push, heavy compression.")
        d["Lo-fi Bass"] = ("LO-FI PACK", "Soft, warm bass: low-pass at 3 kHz, Analog on, gentle compression.")
        d["Lo-fi Master"] = ("LO-FI PACK", "Puts a whole beat through a warm, narrow, filtered chain.")
        d["EDM Kick"] = ("EDM PACK", "Club kick: 50 Hz sub, 300 Hz scooped, 5 kHz click, 4:1.")
        d["EDM Lead"] = ("EDM PACK", "Bright lead synth: 2.5 kHz bite, 14 kHz shine, tight compression.")
        d["EDM Bass"] = ("EDM PACK", "Punchy bass for drops: 35 Hz high-pass, 6:1, 1.5 kHz growl.")
        d["EDM Vocal"] = ("EDM PACK", "Vocal that sits on top of a loud drop: heavy compression, 200 Hz high-pass, big air.")
        d["EDM Pad Pump"] = ("EDM PACK", "Pads that pump with the beat: slow release, high-pass at 200 Hz, wide.")
        d["Live Vocal Mic"] = ("LIVE BAND PACK", "Live lead vocal: 120 Hz high-pass, 4:1, a gate for stage noise.")
        d["Live Kick"] = ("LIVE BAND PACK", "Live kick with bleed control: gate, 70 Hz thump, 3 kHz beater.")
        d["Live Snare"] = ("LIVE BAND PACK", "Live snare: gated for the hats, body and crack.")
        d["Live Bass DI"] = ("LIVE BAND PACK", "Live bass DI: 4:1, 80 Hz weight, string clarity.")
        d["Live Guitar Amp"] = ("LIVE BAND PACK", "Live guitar amp mic: 100 Hz high-pass, 400 Hz mud out, 2 kHz bite.")
        d["Clean Vocal"] = ("CLEAN PACK", "Transparent vocal control: 2:1, 80 Hz high-pass, no color.")
        d["Clean Instrument"] = ("CLEAN PACK", "Gentle, transparent leveling for any instrument.")
        d["Clean Bus"] = ("CLEAN PACK", "Light, transparent bus glue.")
        d["Clean Low Cut"] = ("CLEAN PACK", "Just tidies the low end at 60 Hz. Nothing else.")
        d["Punchy Drums"] = ("PUNCHY PACK", "More attack and impact: 4:1, 0.15 s release, punch at 100 Hz.")
        d["Punchy Bass"] = ("PUNCHY PACK", "Bass that thumps: 6:1 fast, 80 Hz punch.")
        d["Punchy Vocal"] = ("PUNCHY PACK", "Vocal that jumps out: 6:1, fast attack, 3 kHz push.")
        d["Punchy Mix"] = ("PUNCHY PACK", "Adds punch to a full mix: 4:1 with a 0.2 s release.")
        d["Warm Vocal"] = ("WARM PACK", "Analog warmth on a vocal: low-mid lift, softened top.")
        d["Warm Instrument"] = ("WARM PACK", "Rounds off bright instruments with Analog on and a gentle low-pass.")
        d["Warm Drums"] = ("WARM PACK", "Warmer, rounder drums: Analog on, top rolled at 10 kHz.")
        d["Warm Bus"] = ("WARM PACK", "Analog color for a bus: low-mid warmth, gentle 2:1.")
        d["Aggressive Vocal"] = ("AGGRESSIVE PACK", "Screamed or shouted vocals: crushed 10:1, Analog drive, hard 2.5 kHz edge.")
        d["Aggressive Drums"] = ("AGGRESSIVE PACK", "Slammed drums: 20:1 with Analog drive and bright top.")
        d["Aggressive Bass"] = ("AGGRESSIVE PACK", "Distorted, in-your-face bass: Analog drive, 1 kHz growl, heavy compression.")
        d["Aggressive Synth"] = ("AGGRESSIVE PACK", "Snarling synth: Analog drive, 2 kHz push, 8:1.")
        d["Vintage Vocal"] = ("VINTAGE PACK", "Old-record vocal: filtered 150 Hz to 9 kHz, Analog on, mid push.")
        d["Vintage Drums"] = ("VINTAGE PACK", "Sixties-style drums: narrow, dark, squashed.")
        d["Vintage Keys"] = ("VINTAGE PACK", "Old upright or organ tone: low-pass at 7 kHz, low-mid bump.")
        d["Vintage Bus"] = ("VINTAGE PACK", "Warm, slightly narrow old-school color on a bus.")
        d["Modern Vocal"] = ("MODERN PACK", "Bright, controlled, upfront: 5:1, mud out, big air at 16 kHz.")
        d["Modern Drums"] = ("MODERN PACK", "Clean, hard-hitting drums: 4:1 quick, tight low end, crisp top.")
        d["Modern Instrument"] = ("MODERN PACK", "Tight, bright and out of the way: 150 Hz high-pass, 12 kHz shine.")
        d["Modern Mix"] = ("MODERN PACK", "Loud, modern master color: 4:1, sub firmed, air on top.")
        d["Glue Drums"] = ("GLUE PACK", "Holds a drum kit together: 2:1, 0.3 s release.")
        d["Glue Vocals"] = ("GLUE PACK", "Blends a vocal stack into one: 3:1 with a slower release.")
        d["Glue Music"] = ("GLUE PACK", "Ties an instrument group together: 2:1, 0.6 s release.")
        d["Glue Master"] = ("GLUE PACK", "The classic mix-bus move: 4:1 with a 0.6 s release, for a couple of dB of gain reduction.")
        d["Air Vocal"] = ("AIR PACK", "Adds breath and shine: a 16 kHz shelf over light 2:1 compression.")
        d["Air Acoustic"] = ("AIR PACK", "Opens up acoustic instruments: 12 kHz shelf, boom trimmed.")
        d["Air Cymbals"] = ("AIR PACK", "Shimmering cymbals: 250 Hz high-pass, 14 kHz lift.")
        d["Air Master"] = ("AIR PACK", "Subtle sheen on a whole mix: 1.5 dB at 16 kHz.")
        return d
    }()

    static func category(_ name: String, user: Bool) -> String {
        user ? "USER" : (factory[name]?.category ?? "FACTORY")
    }

    static func description(_ name: String, user: Bool) -> String {
        if user { return "Your preset, saved on this device." }
        return factory[name]?.text ?? "Factory preset."
    }

    /// Which sections a preset actually uses, for the card's subtitle.
    static func sections(_ values: [Float]) -> [String] {
        guard values.count == StripParameter.allCases.count else { return [] }
        func v(_ p: StripParameter) -> Float { values[p.rawValue] }
        var out: [String] = []
        if v(.hpf) > 0 || v(.lpf) > 0 { out.append("FILTERS") }
        if v(.dynBypass) < 0.5 && v(.compRatio) > 1.01 { out.append("COMP") }
        if v(.dynBypass) < 0.5 && v(.gateRange) > 0 { out.append(v(.gateMode) > 0.5 ? "GATE" : "EXPAND") }
        let eq = [StripParameter.hfGain, .hmfGain, .lmfGain, .lfGain].contains { abs(v($0)) > 0.05 }
        if eq && v(.eqBypass) < 0.5 { out.append(v(.eqSidechain) > 0.5 ? "SC EQ" : (v(.eqType) > 0.5 ? "BLACK EQ" : "EQ")) }
        if v(.analog) > 0.5 { out.append("ANALOG") }
        if abs(v(.width) - 1) > 0.01 || v(.extraWide) > 0.5 { out.append("WIDTH") }
        return out
    }
}

// MARK: - Style

/// The faceplate's console colors: deep steel blue, pale blue-grey legends,
/// with amber kept for the lamps' warmth (favorites).
/// Settings: the faceplate finish. Classic and Platinum share the same layout,
/// controls, presets and sound; switching only changes the picture.
private struct CESettingsPanel: View {
    @Binding var platinum: Bool
    private let phone = UIDevice.current.userInterfaceIdiom == .phone

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("FACEPLATE").font(MemoryStyle.label).foregroundColor(MemoryStyle.accent)
                Text("Same controls, presets and sound. Only the look changes.")
                    .font(MemoryStyle.small).foregroundColor(MemoryStyle.muted)
                HStack(spacing: 16) {
                    option("CLASSIC", art: phone ? .phone : .pad, selected: !platinum) { platinum = false }
                    option("PLATINUM", art: phone ? .phonePlatinum : .platinum, selected: platinum) { platinum = true }
                }
                Toggle(isOn: $platinum) {
                    Text("Platinum faceplate").font(MemoryStyle.label).foregroundColor(MemoryStyle.text)
                }
                .tint(MemoryStyle.accent)
                .frame(maxWidth: 520)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func option(_ title: String, art: FaceplateArt, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Group {
                    if let image = FaceplateImages.base(art) {
                        image.resizable().aspectRatio(art.size, contentMode: .fit)
                    } else {
                        Rectangle().fill(MemoryStyle.well).aspectRatio(art.size, contentMode: .fit)
                    }
                }
                .frame(maxWidth: phone ? 150 : 300, maxHeight: phone ? 300 : nil)
                .overlay(Rectangle().stroke(selected ? MemoryStyle.accent : MemoryStyle.edge, lineWidth: selected ? 3 : 1))
                Text(title).font(MemoryStyle.label)
                    .foregroundColor(selected ? MemoryStyle.accent : MemoryStyle.text)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 3).fill(selected ? MemoryStyle.selected.opacity(0.35) : MemoryStyle.card))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) faceplate")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

enum MemoryStyle {
    static let background = Color(red: 0.043, green: 0.066, blue: 0.08)
    static let card = Color(red: 0.075, green: 0.105, blue: 0.125)
    static let well = Color(red: 0.03, green: 0.045, blue: 0.055)
    static let selected = Color(red: 0.17, green: 0.33, blue: 0.45)
    static let edge = Color(red: 0.2, green: 0.27, blue: 0.31)
    static let text = Color(red: 0.86, green: 0.91, blue: 0.94)
    static let muted = Color(red: 0.55, green: 0.64, blue: 0.69)
    static let subtle = Color(red: 0.6, green: 0.73, blue: 0.8)
    static let accent = Color(red: 0.47, green: 0.74, blue: 0.93)
    static let amber = Color(red: 1, green: 0.64, blue: 0.22)
    static let lcd = Color(red: 0.56, green: 0.86, blue: 1)

    static let title = Font.system(size: 24, weight: .heavy, design: .monospaced)
    static let button = Font.system(size: 16, weight: .bold, design: .monospaced)
    static let field = Font.system(size: 17, weight: .semibold, design: .monospaced)
    static let label = Font.system(size: 14, weight: .bold, design: .monospaced)
    static let small = Font.system(size: 12, weight: .bold, design: .monospaced)
    static let body = Font.system(size: 15, weight: .regular)

    static var rule: some View { Rectangle().fill(edge).frame(height: 1) }
    static var verticalRule: some View { Rectangle().fill(edge).frame(width: 1) }
}

struct MemoryButton: View {
    let title: String
    var symbol: String?
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol { Image(systemName: symbol).font(.system(size: 15, weight: .bold)) }
                Text(title).font(MemoryStyle.button).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundColor(enabled ? MemoryStyle.text : MemoryStyle.muted.opacity(0.5))
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(RoundedRectangle(cornerRadius: 2).fill(MemoryStyle.card))
            .overlay(RoundedRectangle(cornerRadius: 2).stroke(MemoryStyle.edge, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

struct MemoryChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(MemoryStyle.label)
                .foregroundColor(selected ? MemoryStyle.background : MemoryStyle.text)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 2).fill(selected ? MemoryStyle.text : MemoryStyle.card))
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(MemoryStyle.edge, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}
