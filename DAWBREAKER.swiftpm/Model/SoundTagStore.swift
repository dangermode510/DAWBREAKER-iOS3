// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Your own tags on sounds (Model/SoundFilters.swift has the rules)
//
// A sound's menu in the Library (Tags ›) gives it a type, genres and tags of your own. They are
// kept on this iPad by the sound's Library id (the same id Favorites use), so they follow the
// sound wherever it is listed: Sample Folders, Samples, Loops, search results. Main thread.

final class SoundTagStore: ObservableObject {
    static let shared = SoundTagStore()
    static let key = "DAWBREAKER.Library.SoundTags"

    @Published private(set) var tags: [String: SoundUserTags]

    private init() {
        tags = UserDefaults.standard.data(forKey: SoundTagStore.key)
            .flatMap { try? JSONDecoder().decode([String: SoundUserTags].self, from: $0) } ?? [:]
    }

    func of(_ id: String) -> SoundUserTags { tags[id] ?? SoundUserTags() }

    /// Every tag of your own in use, A to Z (the Tag filter's menu).
    var allTags: [String] { Array(Set(tags.values.flatMap(\.tags))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending } }

    func setType(_ type: SampleType?, for id: String) { change(id) { $0.type = type } }

    func toggleGenre(_ genre: String, for id: String) {
        change(id) { t in if t.genres.contains(genre) { t.genres.remove(genre) } else { t.genres.insert(genre) } }
    }

    func toggleTag(_ tag: String, for id: String) {
        change(id) { t in if t.tags.contains(tag) { t.tags.remove(tag) } else { t.tags.insert(tag) } }
    }

    /// A typed tag (tidied; nothing when empty).
    func addTag(_ typed: String, for id: String) {
        guard let tag = SoundUserTags.clean(typed) else { return }
        // The same tag as one already in use, whatever its case.
        let existing = allTags.first { $0.caseInsensitiveCompare(tag) == .orderedSame } ?? tag
        change(id) { $0.tags.insert(existing) }
    }

    private func change(_ id: String, _ edit: (inout SoundUserTags) -> Void) {
        var t = of(id)
        edit(&t)
        tags[id] = t.isEmpty ? nil : t
        if let data = try? JSONEncoder().encode(tags) { UserDefaults.standard.set(data, forKey: SoundTagStore.key) }
        LibraryIndex.shared.soundTagsChanged()
    }
}
