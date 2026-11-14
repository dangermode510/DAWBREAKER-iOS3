// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Library folders that open in place (Model/LibraryFolderMemory.swift)
//
// Two ways a Library folder opens in place, both with the folder move (UI/Motion.swift: the
// contents drop down from under the header, the chevron turns) and both remembered:
//   LibraryAccordion        a folder of a few dozen rows (plug-in categories and companies,
//                           factory patch folders, preset folders): its own state, so a tap
//                           redraws only that folder; its rows are made only while it is open.
//   tree rows               folders of files that can nest and hold thousands of sounds (Sample
//                           Folders, Loops, Samples): the page flattens the open tree into one
//                           lazy list (LibraryFolderTree.rows) and each row carries its depth,
//                           so only the rows on screen are ever made.

/// How far each level of a folder tree steps in.
enum LibraryIndent {
    static let step: CGFloat = 16
    static func of(_ depth: Int) -> CGFloat { CGFloat(max(0, depth)) * step }
}

/// A folder header in the look of the shell theme, with the open / closed chevron: the rounded
/// plate in the Alternate layout, a flat row in Classic. `depth` steps it in under its parent.
struct LibraryFolderLabel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    var icon: String = "folder"
    var appIcon: UIImage? = nil
    var iconTint: Color = Hardware.accent
    var count: Int? = nil
    let open: Bool
    var depth: Int = 0
    /// The plate's height in the Alternate layout.
    var altHeight: CGFloat = 44

    var body: some View {
        if ShellTheme.isAlternate {
            // The Library's rounded folder header (UI/LibraryLook.swift).
            LibraryFolderHeader(title: title, icon: icon, appIcon: appIcon, iconTint: iconTint, count: count, open: open, height: altHeight)
                .padding(.leading, LibraryIndent.of(depth))
        } else {
            HStack(spacing: 10) {
                if let appIcon {
                    AppIconTile(image: appIcon, fallback: icon, tint: iconTint, size: 24)
                } else {
                    Image(systemName: open && icon == "folder" ? "folder.fill" : icon).foregroundStyle(iconTint).frame(width: 22)
                }
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Spacer()
                if let count {
                    Text("\(count)").font(.system(size: 11, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                }
                FolderChevron(open: open, size: 10)
            }
            .padding(.leading, LibraryIndent.of(depth))
            .libraryRow(height: 38)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(open ? "Expanded" : "Collapsed")
        }
    }
}

/// One Library folder that opens in place: a tap on the header drops `content` down under it,
/// another slides it back up. Its state is its own (`key`, remembered across launches), so a
/// tap redraws only this folder; `content` is made only while it is open. `forcedOpen` shows it
/// open without touching what is remembered (while a search filters the list).
struct LibraryAccordion<Header: View, Content: View>: View {
    let key: String
    var forcedOpen = false
    @ViewBuilder let header: (Bool) -> Header
    @ViewBuilder let content: () -> Content
    @State private var open: Bool

    init(key: String, defaultOpen: Bool = false, forcedOpen: Bool = false,
         @ViewBuilder header: @escaping (Bool) -> Header, @ViewBuilder content: @escaping () -> Content) {
        self.key = key
        self.forcedOpen = forcedOpen
        self.header = header
        self.content = content
        _open = State(initialValue: LibraryFolderMemory.shared.isOpen(key, default: defaultOpen))
    }

    var body: some View {
        let shown = open || forcedOpen
        // Header and contents in one spacing-free stack, so a closed folder adds no gap.
        VStack(alignment: .leading, spacing: 0) {
            Button {
                let next = !shown
                Motion.run(.folder) { open = next }
                LibraryFolderMemory.shared.set(key, open: next)
            } label: { header(shown) }
            .buttonStyle(.plain)
            .accessibilityHint(shown ? "Tap to close this folder." : "Tap to open this folder in place.")
            .zIndex(1)
            DropDown(open: shown, alignment: .leading) { content() }
        }
    }
}

/// A page's open folders for the tree rows: what was tapped here, over what is remembered.
/// Tapping writes through to `LibraryFolderMemory`. Toggle inside `Motion.run(.folder)`.
struct LibraryOpenFolders {
    private var tapped: [String: Bool] = [:]

    func isOpen(_ key: String, default fallback: Bool = false) -> Bool {
        tapped[key] ?? LibraryFolderMemory.shared.isOpen(key, default: fallback)
    }

    mutating func toggle(_ key: String, default fallback: Bool = false) {
        set(key, open: !isOpen(key, default: fallback))
    }

    mutating func set(_ key: String, open: Bool) {
        tapped[key] = open
        LibraryFolderMemory.shared.set(key, open: open)
    }

    /// A folder that is gone (deleted, removed from the Library): forgotten with everything in it.
    mutating func forget(_ key: String) {
        tapped = tapped.filter { $0.key != key && !$0.key.hasPrefix(key + "/") }
        LibraryFolderMemory.shared.forget(key)
    }
}

/// The note under an open folder that holds nothing to list.
struct LibraryEmptyFolderRow: View {
    var depth: Int = 0
    var text = "Empty folder"

    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
            .padding(.leading, LibraryIndent.of(depth) + 46).padding(.trailing, 14)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
    }
}
