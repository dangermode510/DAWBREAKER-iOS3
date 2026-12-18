// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Create New Track: the instrument carousel (rules in Model/NewTrackCarousel.swift)
//
// A sideways row of cards on page one of Create New Track (UI/NewTrackPanel.swift): one card per
// developer showing its app icon, Danger Audio first. A developer with several instruments is a
// folder card (its first four icons, "N APPS"); tapping it splits it into one card per app,
// fanned out from where the folder stood while the rest of the row slides along. The open
// developer's name and ✕ sit above its first card; ✕ (or the name) folds it back. Tapping an app
// picks it for new MIDI tracks (the ring shows the pick; a folded developer holding the pick
// wears the ring too). The A to Z row jumps along the carousel. An always-shown scroll bar
// sits under the row.
//
// Search: a field at the end of the A to Z row. Typing narrows the row to every app whose name
// or developer's name matches (folders opened, best match first; rules in
// NewTrackCarousel.search) and the field takes the whole row while it is in use. Tapping a
// result picks it like tapping its card; Return picks the first. Clearing it brings the row
// back, with the picked app's developer open so the ring stays in view.
//
// Icons: each AUv3's own app icon as iPadOS reports it (PluginRegistry.icons, read from
// AVAudioUnitComponent.icon when the registry scans); a plug-in without one gets a lettered
// tile. Danger Audio's built-in instruments get a tile in their own colour with their
// category's picture.
//
// Create New Track and the MIDI FX, instrument and Audio FX menus (UI/QuickTrackView.swift,
// PluginCarouselPicker) share this carousel and its glass surfaces.

/// One instrument the carousel offers.
struct CarouselApp: Identifiable {
    enum Art {
        /// An AUv3: its app icon from the registry, else a lettered tile.
        case auv3(id: String)
        /// A built-in Danger Audio instrument: its colour and its category's picture.
        case stock(symbol: String, accent: Color)
    }

    let id: String
    let name: String
    let source: PluginSource
    let art: Art
    let searchKeywords: String
    /// What it does, in plain words (Catalog/PluginBlurbs.swift); nil = the developer's name shows.
    let blurb: String?

    init(entry: StockEntry) {
        id = entry.id
        name = entry.displayName
        source = entry.source
        blurb = PluginBlurb.text(entry.source.internalTypeID) ?? entry.subtitle
        searchKeywords = ([blurb ?? "", entry.subtitle, entry.folderTitle] + entry.searchTags).joined(separator: " ")
        switch entry {
        case .builtIn(let d):
            if let category = d.category {
                art = .stock(symbol: Self.effectIcon(category), accent: Self.effectColor(category))
            } else {
                art = .stock(symbol: LibraryInternalFolders.icon(d.instrumentCategory ?? .synthesizer), accent: Self.accent(d.typeID))
            }
        case .app(let c, _):
            art = .auv3(id: c.fourCharCodes)
        }
    }

    /// A built-in MIDI FX: its name on the face, what it does, its category's picture and colour.
    init(midi d: MidiProcessorDescriptor) {
        id = d.typeID
        name = d.displayName
        source = .internalModule(typeID: d.typeID)
        blurb = PluginBlurb.text(d.typeID) ?? d.subtitle
        searchKeywords = ([blurb ?? "", d.subtitle, QuickPluginMenu.standardName(d.category)] + d.searchTags).joined(separator: " ")
        art = .stock(symbol: Self.midiIcon(d.category), accent: Self.midiColor(d.category))
    }

    init(plugin: InstalledPlugin) {
        id = plugin.id
        name = plugin.component.name
        blurb = PluginBlurb.tags(plugin.tags)
        searchKeywords = blurb ?? ""
        source = .auv3(plugin.component)
        art = .auv3(id: plugin.id)
    }

    /// A built-in instrument's tile colour: its face's accent.
    static func accent(_ typeID: String) -> Color {
        if let k = KitInstruments.all.first(where: { $0.typeID == typeID }) { return k.accent }
        if let k = KitEffects.all.first(where: { $0.typeID == typeID }) { return k.accent }
        if typeID == MS26Stock.descriptor.typeID { return Color(red: 0.91, green: 0.45, blue: 0.16) }
        if typeID == QuickSamplerStock.typeID { return Color(red: 0.18, green: 0.38, blue: 0.84) }
        return Hardware.amber
    }

    static func effectColor(_ category: EffectCategory) -> Color {
        let rgb: UInt32
        switch category {
        case .eq: rgb = 0x1264CF
        case .distortion: rgb = 0xB92531
        case .pitch: rgb = 0x853EC4
        case .dynamics: rgb = 0xB45A06
        case .filter: rgb = 0x107654
        case .reverb: rgb = 0x344FAD
        case .delay: rgb = 0x007989
        case .imaging: rgb = 0x086D9D
        case .metering: rgb = 0x39752D
        case .modulation: rgb = 0xA02B83
        case .saturation: rgb = 0xA94216
        case .amps: rgb = 0x79502B
        case .ampsAndPedals: rgb = 0x786313
        case .channelStrip: rgb = 0x526A77
        case .utility: rgb = 0x565669
        }
        return Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    /// A MIDI FX category's tile colour (one each).
    static func midiColor(_ category: MidiEffectCategory) -> Color {
        let rgb: UInt32
        switch category {
        case .arpeggiator: rgb = 0x2C6FD6
        case .chordTrigger: rgb = 0x8A3FC8
        case .modifier: rgb = 0x4E6577
        case .modulator: rgb = 0xA02B83
        case .noteRepeater: rgb = 0x00808F
        case .randomizer: rgb = 0xB45A06
        case .scripter: rgb = 0x3F7A2E
        case .transposer: rgb = 0x1F8A64
        case .velocityProcessor: rgb = 0xB92531
        }
        return Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    static func midiIcon(_ category: MidiEffectCategory) -> String {
        switch category {
        case .arpeggiator: return "arrow.up.forward"
        case .chordTrigger: return "music.note.list"
        case .modifier: return "slider.horizontal.3"
        case .modulator: return "waveform"
        case .noteRepeater: return "repeat"
        case .randomizer: return "dice"
        case .scripter: return "chevron.left.forwardslash.chevron.right"
        case .transposer: return "arrow.up.arrow.down"
        case .velocityProcessor: return "speedometer"
        }
    }

    static func effectIcon(_ category: EffectCategory) -> String {
        switch category {
        case .eq, .filter: return "waveform.path"
        case .dynamics: return "waveform.path.ecg"
        case .delay, .reverb: return "waveform.circle"
        case .pitch: return "music.note"
        case .imaging: return "circle.lefthalf.filled"
        case .metering: return "gauge"
        case .modulation: return "waveform"
        case .distortion, .saturation, .amps, .ampsAndPedals: return "bolt.fill"
        case .channelStrip, .utility: return "slider.vertical.3"
        }
    }
}

struct NewTrackInstrumentCarousel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var registry: PluginRegistry
    let developers: [NewTrackCarousel.Developer<CarouselApp>]
    /// The instrument new MIDI tracks get (nil = a patch decides).
    let selected: PluginSource?
    var kind: PluginKind = .instrument
    let pick: (PluginSource) -> Void

    private var itemName: String { kind == .audioEffect ? "effect" : kind == .midiEffect ? "MIDI effect" : "instrument" }
    private var itemPlural: String { kind == .audioEffect ? "audio effects" : kind == .midiEffect ? "MIDI effects" : "instruments" }
    /// Effect tiles also say what the effect does (instruments show only the developer).
    private var showsBlurb: Bool { kind != .instrument }

    /// The developer split into its apps (one at a time).
    @State private var open: Int? = nil
    @State private var bar = ScrollSpanBox()
    @State private var query = ""
    @State private var searchCache = NewTrackCarousel.SearchCache()
    @FocusState private var typing: Bool

    static let cardWidth: CGFloat = 112
    static let cardHeight: CGFloat = 150
    /// Effect tiles (Audio FX, MIDI FX) also say what the effect does: three short lines under the name.
    static let blurbHeight: CGFloat = 40
    static let blurbLines = 3

    /// The plate's height: an effect tile is taller by its description's fixed slot.
    private var plateHeight: CGFloat { showsBlurb ? Self.cardHeight + Self.blurbHeight : Self.cardHeight }
    static let gap: CGFloat = 12
    static let iconSize: CGFloat = 72
    static let headerHeight: CGFloat = 18

    var body: some View {
        let counts = developers.map(\.apps.count)
        let found = query.isEmpty ? nil
            : NewTrackCarousel.search(query, in: searchCache.names(developers: developers.map(\.name), apps: developers.map { $0.apps.map(\.name) }, keywords: showsBlurb ? developers.map { $0.apps.map(\.searchKeywords) } : []))
        let cards = found ?? NewTrackCarousel.cards(appCounts: counts, open: open)
        let picked = pickedApp
        ScrollViewReader { proxy in
            VStack(spacing: 8) {
                VStack(spacing: 4) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: Self.gap) {
                            ForEach(cards, id: \.self) { card in
                                cardView(card, picked: picked, searching: found != nil)
                                    .id(card)
                                    .zIndex(found == nil ? zOrder(card) : 0)
                                    .transition(found == nil ? transition(card) : .opacity)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .feedsScrollBars(x: bar, y: nil)
                        .horizontalMouseWheel()
                    }
                    .frame(height: Self.headerHeight + 4 + plateHeight + 16)
                    .overlay { if found?.isEmpty == true { noMatch } }
                    ShownScrollBar(box: bar, axis: .horizontal)
                        .frame(height: ShownScrollBar.thickness)
                        .padding(.horizontal, 14)
                }
                .padding(.bottom, 8)
                .background(NewTrackCarouselStyle.well())
                HStack(spacing: 8) {
                    if !searching { jumpRow(proxy, counts: counts).transition(.opacity) }
                    searchField(first: found?.first)
                }
                .motion(.folder, open: searching)
            }
            .onChange(of: query) { _ in
                if let first = found?.first { proxy.scrollTo(first, anchor: .leading) }
            }
        }
    }

    /// The field is in use: it is focused or holds text (the A to Z row steps aside).
    private var searching: Bool { typing || !query.isEmpty }

    // MARK: Cards

    /// Where the pick is: developer and app index (nil when a patch decides or it is not listed).
    private var pickedApp: (d: Int, a: Int)? {
        guard let selected else { return nil }
        for (d, dev) in developers.enumerated() {
            if let a = dev.apps.firstIndex(where: { $0.source == selected }) { return (d, a) }
        }
        return nil
    }

    @ViewBuilder private func cardView(_ card: NewTrackCarousel.Card, picked: (d: Int, a: Int)?, searching: Bool) -> some View {
        switch card {
        case .folder(let d):
            let dev = developers[d]
            plate(selected: picked?.d == d, header: AnyView(Color.clear)) {
                FolderIconTile(apps: Array(dev.apps.prefix(4)), registry: registry, size: Self.iconSize)
                caption(dev.name, sub: "\(dev.apps.count) \(showsBlurb ? "FX" : "APPS")", subIsTag: true)
                if showsBlurb { blurbSlot(nil) }
            } tap: {
                Motion.run(.folder) { open = NewTrackCarousel.toggled(open: open, tapped: d) }
            }
            .accessibilityLabel("\(dev.name), \(dev.apps.count) \(itemPlural)")
            .accessibilityHint("Shows each of its \(itemPlural)")
        case .app(let d, let a):
            let dev = developers[d], app = dev.apps[a]
            let on = picked.map { $0.d == d && $0.a == a } ?? false
            plate(selected: on, header: searching ? AnyView(Color.clear) : header(d, a)) {
                PluginIconTile(art: app.art, name: app.name, registry: registry, size: Self.iconSize)
                caption(app.name, sub: dev.name, subIsTag: false)
                if showsBlurb { blurbSlot(app.blurb) }
            } tap: {
                pick(app.source)
            }
            .accessibilityLabel("\(app.name), \(dev.name)")
            .accessibilityHint(showsBlurb ? (app.blurb ?? "") : "")
            .accessibilityAddTraits(on ? .isSelected : [])
        }
    }

    /// The open developer's run: its name and ✕ over the first card, a line over every one.
    private func header(_ d: Int, _ a: Int) -> AnyView {
        guard open == d else { return AnyView(Color.clear) }
        let dev = developers[d]
        return AnyView(
            HStack(spacing: 6) {
                if a == 0 {
                    Button { Motion.run(.folder) { open = nil } } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "xmark").font(.system(size: 9, weight: .heavy))
                                .frame(width: 18, height: 18)
                                .background(NewTrackCarouselStyle.key())
                            Text(dev.name.uppercased()).font(Hardware.label(10)).kerning(1).lineLimit(1).fixedSize()
                        }
                        .foregroundStyle(Hardware.accent)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fold \(dev.name)")
                }
                Capsule().fill(Hardware.accent.opacity(0.55)).frame(height: 2)
            }
        )
    }

    /// A card: its header slot, then the plate (icon, name, line under it).
    private func plate<C: View>(selected: Bool, header: AnyView, @ViewBuilder content: () -> C, tap: @escaping () -> Void) -> some View {
        VStack(spacing: 4) {
            header.frame(width: Self.cardWidth, height: Self.headerHeight)
            VStack(spacing: 7) { content() }
                .padding(.top, 12)
                .frame(width: Self.cardWidth, height: plateHeight, alignment: .top)
                .background(NewTrackCarouselStyle.card(selected: selected))
                .contentShape(RoundedRectangle(cornerRadius: NewTrackCarouselStyle.cardCorner, style: .continuous))
                .onTapGesture(perform: tap)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
        }
    }

    /// What the effect does, in its own fixed slot under the name and developer, so every tile
    /// lines up whether the text takes one line or three. Empty for a developer's folder and for
    /// an Audio Unit whose maker gave it no tags.
    private func blurbSlot(_ text: String?) -> some View {
        Text(text ?? "")
            .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
            .multilineTextAlignment(.center).lineLimit(Self.blurbLines).truncationMode(.tail)
            .lineSpacing(0)
            .frame(width: Self.cardWidth - 14, height: Self.blurbHeight, alignment: .top)
            .accessibilityHidden(true)
    }

    private func caption(_ name: String, sub: String, subIsTag: Bool) -> some View {
        VStack(spacing: 3) {
            Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1).truncationMode(.tail)
            if subIsTag {
                Text(sub).font(Hardware.label(9)).kerning(0.6).foregroundStyle(Hardware.accent)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(NewTrackCarouselStyle.tag())
            } else {
                Text(sub).font(.system(size: 10)).foregroundStyle(Hardware.textSecondary).lineLimit(1).truncationMode(.tail)
            }
        }
        .padding(.horizontal, 6)
    }

    // MARK: The split

    /// An open developer's apps lie under one another, first on top, so they fan out from (and
    /// fold back into) the folder's spot.
    private func zOrder(_ card: NewTrackCarousel.Card) -> Double {
        if case .app(let d, let a) = card, d == open { return Double(-a) }
        return 0
    }

    /// App k of a split developer starts k cards to the left (where the folder stood), a little
    /// turned and smaller, and slides into its place; the folder and the first app cross-fade.
    private func transition(_ card: NewTrackCarousel.Card) -> AnyTransition {
        if Motion.reduced { return .opacity }
        switch card {
        case .folder: return .opacity
        case .app(let d, let a):
            guard developers[d].apps.count > 1 else { return .identity }
            if a == 0 { return .opacity }
            let step = Self.cardWidth + Self.gap
            let lean = Double(min(a, 4)) * 2.5
            return .modifier(active: SplitFan(x: -CGFloat(a) * step, turn: lean, scale: 0.92),
                             identity: SplitFan(x: 0, turn: 0, scale: 1))
        }
    }

    // MARK: Search

    private func searchField(first: NewTrackCarousel.Card?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            TextField(showsBlurb ? "Search effects or developers" : "Search", text: $query)
                .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Hardware.textPrimary)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .submitLabel(.done)
                .focused($typing)
                .onSubmit { if case .app(let d, let a)? = first { pick(developers[d].apps[a].source) } }
            if !query.isEmpty {
                Button { clear() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                        .frame(minWidth: 26, minHeight: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 9).padding(.trailing, query.isEmpty ? 9 : 0)
        .frame(minHeight: 26)
        .frame(minWidth: 120, maxWidth: searching ? .infinity : 180)
        .background(NewTrackCarouselStyle.field())
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search \(itemPlural)")
    }

    /// Empties the field and shows the row again, the pick's developer open so its ring shows.
    private func clear() {
        query = ""
        typing = false
        open = NewTrackCarousel.developerShowing(app: pickedApp, appCounts: developers.map(\.apps.count)) ?? open
    }

    private var noMatch: some View {
        Text("No \(itemName) matches \u{201C}\(query.trimmingCharacters(in: .whitespaces))\u{201D}")
            .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
            .lineLimit(1).truncationMode(.middle)
            .padding(.horizontal, 16)
            .allowsHitTesting(false)
    }

    // MARK: A to Z

    private func jumpRow(_ proxy: ScrollViewProxy, counts: [Int]) -> some View {
        let jumps = NewTrackCarousel.jumps(developers.map(\.name))
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(jumps, id: \.key) { j in
                    Button {
                        let first = NewTrackCarousel.cards(appCounts: counts, open: open).first { $0.developer == j.developer }
                        if let first { Motion.run(.page) { proxy.scrollTo(first, anchor: .leading) } }
                    } label: {
                        Text(j.key).font(.system(size: 12, weight: .bold)).foregroundStyle(j.key == "★" ? Hardware.accent : Hardware.textSecondary)
                            .frame(minWidth: 26, minHeight: 26)
                            .background(NewTrackCarouselStyle.key())
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(j.key == "★" ? "Danger Audio" : "Developers starting with \(j.key)")
                }
            }
            .padding(.horizontal, 4).padding(.vertical, 4)
            .horizontalMouseWheel()
        }
    }
}

/// The split's move: offset, a slight turn and scale (paint only, the layout never moves).
private struct SplitFan: ViewModifier {
    let x: CGFloat
    let turn: Double
    let scale: CGFloat
    func body(content: Content) -> some View {
        content.scaleEffect(scale).rotationEffect(.degrees(turn)).offset(x: x)
    }
}

// MARK: - Icons

/// An app icon: the AUv3's own icon, a built-in instrument's tile, or a lettered tile.
struct PluginIconTile: View {
    let art: CarouselApp.Art
    let name: String
    @ObservedObject var registry: PluginRegistry
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        Group {
            switch art {
            case .auv3(let id):
                if let img = registry.icons[id] {
                    Image(uiImage: img).resizable().interpolation(.high).scaledToFill()
                } else {
                    LetterTile(name: name, size: size)
                }
            case .stock(let symbol, let accent):
                ZStack {
                    LinearGradient(colors: [accent, accent.opacity(0.62)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .background(Color.black)
                    VStack(spacing: size * 0.06) {
                        Image(systemName: symbol).font(.system(size: size * 0.38, weight: .semibold))
                        Text(name).font(.system(size: size * 0.12, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.6)
                            .padding(.horizontal, size * 0.08)
                    }
                    .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .accessibilityHidden(true)
    }
}

/// A plug-in without an icon: its first letter on a colour picked from its name.
struct LetterTile: View {
    let name: String
    let size: CGFloat
    var body: some View {
        let h = NewTrackCarousel.hue(name)
        ZStack {
            LinearGradient(colors: [Color(hue: h, saturation: 0.52, brightness: 0.78), Color(hue: h, saturation: 0.62, brightness: 0.50)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(NewTrackCarousel.initial(name)).font(.system(size: size * 0.48, weight: .bold, design: .rounded)).foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

/// A folded developer: up to four of its icons in a well, two by two.
struct FolderIconTile: View {
    let apps: [CarouselApp]
    @ObservedObject var registry: PluginRegistry
    let size: CGFloat

    var body: some View {
        let pad = size * 0.12, gap = size * 0.08
        let mini = (size - pad * 2 - gap) / 2
        VStack(spacing: gap) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<2, id: \.self) { col in
                        let i = row * 2 + col
                        if i < apps.count {
                            PluginIconTile(art: apps[i].art, name: apps[i].name, registry: registry, size: mini)
                        } else {
                            Color.clear.frame(width: mini, height: mini)
                        }
                    }
                }
            }
        }
        .padding(pad)
        .frame(width: size, height: size)
        .background(NewTrackCarouselStyle.well(corner: size * 0.225))
        .accessibilityHidden(true)
    }
}

// MARK: - The look per theme

/// Shared Spatial glass for both carousels. Static gradients and a thin optical rim,
/// no raised pillows, live blur or per-frame work.
enum NewTrackCarouselStyle {
    static var cardCorner: CGFloat { 14 }
    static var wellCorner: CGFloat { 14 }

    /// How much of a surface's colour covers what is behind it. Spatial (2026-12-09): the menus
    /// themselves are see-through (`MenuGlass`), so the well is a faint recess and the cards and
    /// keys are glass plates like the Library rows, clearly showing the work behind; the accent
    /// Create key stays strong. Reduce Transparency: solid. Precision Dark: as before.
    private static func cover(inset: Bool, strong: Bool) -> Double {
        let p = ColorPalette.current
        if p.solidGlass { return 1 }
        if strong { return 0.76 }
        if p.spatial { return inset ? 0.20 : SpatialLook.plateOpacity(p) }
        return inset ? 0.56 : 0.76
    }

    private static func glass(_ fill: Color, corner: CGFloat, inset: Bool = false, selected: Bool = false, strong: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        return shape.fill(fill.opacity(cover(inset: inset, strong: strong)))
            .overlay {
                shape.fill(LinearGradient(colors: [Color.white.opacity(inset ? 0.025 : 0.12), .clear, Color.black.opacity(0.08)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(inset ? 0.14 : 0.42),
                                                           Color.white.opacity(0.05), Color.white.opacity(0.18)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
            }
            .overlay {
                if selected { shape.strokeBorder(Hardware.accent, lineWidth: 1.8) }
            }
    }

    static func card(selected: Bool) -> some View {
        glass(Hardware.popover, corner: cardCorner, selected: selected)
    }

    /// Oval parameter cards share the Add FX material and accessibility opacity policy.
    static func parameterHUD() -> some View {
        glass(Hardware.popover, corner: 1000)
    }

    static func well(corner: CGFloat? = nil) -> some View {
        glass(Hardware.panel, corner: corner ?? wellCorner, inset: true)
    }

    static func key() -> some View { glass(Hardware.popover, corner: 7) }
    static func field() -> some View { glass(Hardware.panel, corner: 8, inset: true) }
    static func tag() -> some View { glass(Hardware.panel, corner: 8, inset: true) }
    static func createKey() -> some View { glass(Hardware.accent, corner: 12, selected: true, strong: true) }
}
