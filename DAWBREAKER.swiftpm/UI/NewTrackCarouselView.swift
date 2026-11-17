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
// Themes: every card, well and key here is drawn by `NewTrackCarouselStyle`, the one place
// the carousel picks its look per theme (Classic flat plates, Spatial's glass surfaces through
// the Neu kit, Precision Dark's vector recipe through the same kit).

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

    init(entry: StockEntry) {
        id = entry.id
        name = entry.displayName
        source = entry.source
        switch entry {
        case .builtIn(let d):
            art = .stock(symbol: LibraryInternalFolders.icon(d.instrumentCategory ?? .synthesizer), accent: Self.accent(d.typeID))
        case .app(let c, _):
            art = .auv3(id: c.fourCharCodes)
        }
    }

    init(plugin: InstalledPlugin) {
        id = plugin.id
        name = plugin.component.name
        source = .auv3(plugin.component)
        art = .auv3(id: plugin.id)
    }

    /// A built-in instrument's tile colour: its face's accent.
    static func accent(_ typeID: String) -> Color {
        if let k = KitInstruments.all.first(where: { $0.typeID == typeID }) { return k.accent }
        if typeID == MS26Stock.descriptor.typeID { return Color(red: 0.91, green: 0.45, blue: 0.16) }
        if typeID == QuickSamplerStock.typeID { return Color(red: 0.18, green: 0.38, blue: 0.84) }
        return Hardware.amber
    }
}

struct NewTrackInstrumentCarousel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var registry: PluginRegistry
    let developers: [NewTrackCarousel.Developer<CarouselApp>]
    /// The instrument new MIDI tracks get (nil = a patch decides).
    let selected: PluginSource?
    let pick: (PluginSource) -> Void

    /// The developer split into its apps (one at a time).
    @State private var open: Int? = nil
    @State private var bar = ScrollSpanBox()
    @State private var query = ""
    @State private var searchCache = NewTrackCarousel.SearchCache()
    @FocusState private var typing: Bool

    static let cardWidth: CGFloat = 112
    static let cardHeight: CGFloat = 150
    static let gap: CGFloat = 12
    static let iconSize: CGFloat = 72
    static let headerHeight: CGFloat = 18

    var body: some View {
        let counts = developers.map(\.apps.count)
        let found = query.isEmpty ? nil
            : NewTrackCarousel.search(query, in: searchCache.names(developers: developers.map(\.name), apps: developers.map { $0.apps.map(\.name) }))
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
                    }
                    .frame(height: Self.headerHeight + 4 + Self.cardHeight + 16)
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
                caption(dev.name, sub: "\(dev.apps.count) APPS", subIsTag: true)
            } tap: {
                Motion.run(.folder) { open = NewTrackCarousel.toggled(open: open, tapped: d) }
            }
            .accessibilityLabel("\(dev.name), \(dev.apps.count) instruments")
            .accessibilityHint("Shows each of its instruments")
        case .app(let d, let a):
            let dev = developers[d], app = dev.apps[a]
            let on = picked.map { $0.d == d && $0.a == a } ?? false
            plate(selected: on, header: searching ? AnyView(Color.clear) : header(d, a)) {
                PluginIconTile(art: app.art, name: app.name, registry: registry, size: Self.iconSize)
                caption(app.name, sub: dev.name, subIsTag: false)
            } tap: {
                pick(app.source)
            }
            .accessibilityLabel("\(app.name), \(dev.name)")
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
                .frame(width: Self.cardWidth, height: Self.cardHeight, alignment: .top)
                .background(NewTrackCarouselStyle.card(selected: selected))
                .contentShape(RoundedRectangle(cornerRadius: NewTrackCarouselStyle.cardCorner, style: .continuous))
                .onTapGesture(perform: tap)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
        }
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
            TextField("Search", text: $query)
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
        .accessibilityLabel("Search instruments")
    }

    /// Empties the field and shows the row again, the pick's developer open so its ring shows.
    private func clear() {
        query = ""
        typing = false
        open = NewTrackCarousel.developerShowing(app: pickedApp, appCounts: developers.map(\.apps.count)) ?? open
    }

    private var noMatch: some View {
        Text("No instrument matches \u{201C}\(query.trimmingCharacters(in: .whitespaces))\u{201D}")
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

/// The carousel's one theme switch. Classic: flat plates with a hairline, as Classic's panels.
/// Spatial and Precision Dark (the Alternate layout) draw through the Neu kit, which gives
/// Spatial its layered glass and Precision Dark its vector hardware, so a change to
/// that kit restyles the carousel with the rest of the shell.
enum NewTrackCarouselStyle {
    static var cardCorner: CGFloat { ShellTheme.isPrecision ? 8 : (ShellTheme.isAlternate ? 16 : 12) }
    static var wellCorner: CGFloat { ShellTheme.isPrecision ? 8 : 14 }

    /// An app or folder card; `selected` adds the accent ring (Precision Dark: a glowing line).
    @ViewBuilder static func card(selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
        ZStack {
            if ShellTheme.isAlternate {
                NeuSurface(style: .raised, fill: Hardware.popover, corner: cardCorner, depth: Neu.depth)
            } else {
                shape.fill(Hardware.popover)
                shape.strokeBorder(Hardware.hairline, lineWidth: 1)
            }
            if selected {
                if ShellTheme.isPrecision {
                    shape.strokeBorder(Hardware.accent.shadow(.drop(color: Hardware.accent.opacity(0.7), radius: 4)), lineWidth: 1.5)
                } else {
                    shape.strokeBorder(Hardware.accent, lineWidth: 2.5)
                }
            }
        }
    }

    /// The carousel's well (and a folder's icon well).
    @ViewBuilder static func well(corner: CGFloat? = nil) -> some View {
        let c = corner ?? wellCorner
        if ShellTheme.isAlternate {
            NeuSurface(style: .inset, fill: Hardware.panel, corner: c, depth: Neu.panelDepth)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: c, style: .continuous).fill(Hardware.panel)
                RoundedRectangle(cornerRadius: c, style: .continuous).strokeBorder(Hardware.hairline, lineWidth: 1)
            }
        }
    }

    /// A small key (A to Z, ✕).
    @ViewBuilder static func key() -> some View {
        let c: CGFloat = ShellTheme.isPrecision ? 4 : 7
        if ShellTheme.isAlternate {
            NeuSurface(style: .raised, fill: Hardware.popover, corner: c, depth: 1.5)
        } else {
            RoundedRectangle(cornerRadius: c, style: .continuous).fill(Hardware.panel)
        }
    }

    /// The search field at the end of the A to Z row: sunk, where the keys stand up.
    @ViewBuilder static func field() -> some View {
        let c: CGFloat = ShellTheme.isPrecision ? 4 : 7
        if ShellTheme.isAlternate {
            NeuSurface(style: .inset, fill: Hardware.panel, corner: c, depth: 1.5)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: c, style: .continuous).fill(Hardware.panel)
                RoundedRectangle(cornerRadius: c, style: .continuous).strokeBorder(Hardware.hairline, lineWidth: 1)
            }
        }
    }

    /// The "N APPS" tag.
    @ViewBuilder static func tag() -> some View {
        if ShellTheme.isAlternate {
            NeuSurface(style: .inset, fill: Hardware.panel, corner: 8, depth: 1.2)
        } else {
            Capsule().fill(Hardware.accent.opacity(0.12))
        }
    }

    /// The Create key under the carousel.
    @ViewBuilder static func createKey() -> some View {
        let shape = RoundedRectangle(cornerRadius: ShellTheme.isPrecision ? 6 : 12, style: .continuous)
        if ShellTheme.isPrecision {
            shape.fill(Hardware.accent.shadow(.drop(color: Hardware.accent.opacity(0.55), radius: 6)))
        } else if ShellTheme.isAlternate {
            NeuSurface(style: .raised, fill: Hardware.accent, corner: 12, depth: Neu.depth)
        } else {
            shape.fill(Hardware.accent)
        }
    }
}
