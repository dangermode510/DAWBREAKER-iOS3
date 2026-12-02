// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Sound filters and tags in the Library (Model/SoundFilters.swift)
//
// The filter button beside the Library's search field opens a row of menus: Type, Genre, Key,
// Tempo, Length and Tag (your own tags). Any choice lists the sounds that pass, with or without
// text typed; Clear puts them all back. Find Similar Sounds (a sound's menu) shows "Sounds like …"
// here with its ✕. A sound's menu also has Tags ›: a type, genres and tags of your own.

/// The filter key at the end of the search field: lit while a filter is on.
struct SoundFilterKey: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject private var index = LibraryIndex.shared
    @Binding var open: Bool

    var body: some View {
        let on = index.soundFilter.isActive || index.similarTo != nil
        Button { Motion.run(.folder) { open.toggle() } } label: {
            Image(systemName: on ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(.system(size: 19)).foregroundStyle(on || open ? Hardware.accent : Hardware.textSecondary)
                .frame(width: 34, height: 34).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(open ? "Hide sound filters" : "Show sound filters")
    }
}

/// The filter menus under the search field.
struct SoundFilterBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var index = LibraryIndex.shared
    @ObservedObject private var tags = SoundTagStore.shared

    var body: some View {
        let f = index.soundFilter
        VStack(alignment: .leading, spacing: 8) {
            if let target = index.similarTo {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.badge.magnifyingglass").foregroundStyle(Hardware.accent)
                    Text("Sounds like \(target.title)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                    Spacer(minLength: 4)
                    Button { index.endSimilar() } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                            .frame(width: 32, height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Stop finding similar sounds")
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    menu("Type", f.type?.rawValue) {
                        pick("Any") { $0.type = nil }
                        ForEach(SampleType.allCases) { t in pick(t.rawValue, on: f.type == t) { $0.type = t } }
                    }
                    menu("Genre", f.genre) {
                        pick("Any") { $0.genre = nil }
                        ForEach(SoundGenre.names, id: \.self) { g in pick(g, on: f.genre == g) { $0.genre = g } }
                    }
                    menu("Key", f.key.map(SoundFilter.keyLabel)) {
                        pick("Any") { $0.key = nil }
                        pick("Song Key (\(MusicalKey.noteNames[session.project.key.root])\(session.project.key.minor ? "m" : ""))", on: f.key == .fitsSong) { $0.key = .fitsSong }
                        Menu("Major") {
                            ForEach(0..<12, id: \.self) { r in
                                pick(MusicalKey.noteNames[r], on: f.key == .exactly(root: r, minor: false)) { $0.key = .exactly(root: r, minor: false) }
                            }
                        }
                        Menu("Minor") {
                            ForEach(0..<12, id: \.self) { r in
                                pick(MusicalKey.noteNames[r] + "m", on: f.key == .exactly(root: r, minor: true)) { $0.key = .exactly(root: r, minor: true) }
                            }
                        }
                    }
                    menu("Tempo", f.tempo.map(SoundFilter.tempoLabel)) {
                        pick("Any") { $0.tempo = nil }
                        pick("Song Tempo (\(Int(session.project.tempo.rounded())) BPM)", on: f.tempo == .nearSong) { $0.tempo = .nearSong }
                        ForEach(SoundFilter.tempoRanges.indices, id: \.self) { i in
                            let r = SoundFilter.tempoRanges[i]
                            let t = SoundFilter.Tempo.range(r.0, r.1)
                            pick(SoundFilter.tempoLabel(t), on: f.tempo == t) { $0.tempo = t }
                        }
                    }
                    menu("Length", f.length?.rawValue) {
                        pick("Any") { $0.length = nil }
                        ForEach(SoundLength.allCases) { l in pick(l.rawValue, on: f.length == l) { $0.length = l } }
                    }
                    if !tags.allTags.isEmpty || f.tag != nil {
                        menu("Tag", f.tag) {
                            pick("Any") { $0.tag = nil }
                            ForEach(tags.allTags, id: \.self) { t in pick(t, on: f.tag == t) { $0.tag = t } }
                        }
                    }
                    if f.isActive {
                        Button("Clear") { index.soundFilter = SoundFilter() }
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.accent)
                            .padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
                            .buttonStyle(.plain)
                    }
                }
            }
            if f.tempo != nil || f.key != nil {
                Text("Tempo and key come from each sound's analysis or its name. Sounds not analysed yet are measured in the background and join the list as they are.")
                    .font(.system(size: 10)).foregroundStyle(Hardware.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { index.setSong(tempo: session.project.tempo, key: session.project.key) }
        .onChange(of: session.project.tempo) { t in index.setSong(tempo: t, key: session.project.key) }
        .onChange(of: session.project.key) { k in index.setSong(tempo: session.project.tempo, key: k) }
    }

    /// One filter's menu: its name, or the choice when one is made (lit).
    private func menu<Content: View>(_ title: String, _ choice: String?, @ViewBuilder _ items: () -> Content) -> some View {
        Menu { items() } label: {
            HStack(spacing: 4) {
                Text(choice ?? title).font(.system(size: 13, weight: choice == nil ? .regular : .semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(choice == nil ? Hardware.textPrimary : Hardware.accentInk)
            .padding(.horizontal, 10).frame(height: 32)
            .background(Capsule().fill(choice == nil ? Hardware.control : Hardware.accent))
            .contentShape(Capsule())
        }
        .accessibilityLabel(choice.map { "\(title): \($0)" } ?? "\(title): any")
    }

    private func pick(_ title: String, on: Bool = false, _ set: @escaping (inout SoundFilter) -> Void) -> some View {
        Button {
            var f = index.soundFilter
            set(&f)
            index.soundFilter = f
        } label: {
            if on { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }
}

/// Tags › in a sound's menu: a type, genres and tags of your own (Model/SoundTagStore.swift).
struct SoundTagMenu: View {
    @ObservedObject private var store = SoundTagStore.shared
    let id: String
    /// New Tag…: the row asks for the name.
    let newTag: () -> Void

    var body: some View {
        let mine = store.of(id)
        Menu {
            Menu("Type") {
                Button { store.setType(nil, for: id) } label: { if mine.type == nil { Label("From Its Name", systemImage: "checkmark") } else { Text("From Its Name") } }
                ForEach(SampleType.allCases) { t in
                    Button { store.setType(t, for: id) } label: { if mine.type == t { Label(t.rawValue, systemImage: "checkmark") } else { Text(t.rawValue) } }
                }
            }
            Menu("Genre") {
                ForEach(SoundGenre.names, id: \.self) { g in
                    Button { store.toggleGenre(g, for: id) } label: { if mine.genres.contains(g) { Label(g, systemImage: "checkmark") } else { Text(g) } }
                }
            }
            ForEach(store.allTags, id: \.self) { t in
                Button { store.toggleTag(t, for: id) } label: { if mine.tags.contains(t) { Label(t, systemImage: "checkmark") } else { Text(t) } }
            }
            Button { newTag() } label: { Label("New Tag…", systemImage: "plus") }
        } label: {
            Label("Tags", systemImage: "tag")
        }
    }
}

/// New Tag…'s name box, for any row that has a sound's menu.
struct SoundNewTagAlert: ViewModifier {
    @Binding var soundID: String?
    @State private var text = ""

    func body(content: Content) -> some View {
        content.alert("New Tag", isPresented: Binding(get: { soundID != nil }, set: { if !$0 { soundID = nil } })) {
            TextField("Tag", text: $text).autocorrectionDisabled()
            Button("Add") {
                if let id = soundID { SoundTagStore.shared.addTag(text, for: id) }
                text = ""; soundID = nil
            }
            Button("Cancel", role: .cancel) { text = ""; soundID = nil }
        } message: {
            Text("A word of your own for this sound (\"dark\", \"intro\", \"vintage\"). Pick it in the Tag filter to find every sound you gave it.")
        }
    }
}

/// The filter menus under the Library's search field, while open or while a filter or Find
/// Similar is on (so a choice made is always in sight).
struct SoundFilterSlot: View {
    @ObservedObject private var index = LibraryIndex.shared
    let open: Bool

    var body: some View {
        if open || index.showsSounds {
            SoundFilterBar()
                .padding(.horizontal, LibraryLook.inset).padding(.bottom, 10)
                .transition(.opacity)
        }
    }
}

/// The Library's search results while text is typed or a sound filter / Find Similar is on,
/// else the page (only this switch watches the index, not the whole panel).
struct LibrarySearchSwitch<Page: View, Results: View>: View {
    @ObservedObject private var index = LibraryIndex.shared
    let typed: Bool
    @ViewBuilder let page: () -> Page
    @ViewBuilder let results: () -> Results

    var body: some View {
        if typed || index.showsSounds { results() } else { page() }
    }
}
