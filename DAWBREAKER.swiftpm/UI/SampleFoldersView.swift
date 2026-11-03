// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Sample Folders (Browser → YOUR SOUNDS)
//
// Folders the user picks from Files (iCloud Drive, On My iPad, a USB drive…) are kept as
// security-scoped bookmarks, so they come back after a relaunch. Their audio files list here;
// tap one to put it on the selected audio track at the playhead (or a new track), or drag it
// onto a lane. The file is copied into the project's Audio folder on use, so the project
// stays whole even if the drive goes away.

final class SampleFolders: ObservableObject {
    struct Folder: Identifiable { let id: String; let name: String; let url: URL }
    @Published private(set) var folders: [Folder] = []
    private let key = "DAWBREAKER.SampleFolders"

    init() { reload() }

    func add(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) else { return }
        var list = UserDefaults.standard.array(forKey: key) as? [Data] ?? []
        list.append(bookmark)
        UserDefaults.standard.set(list, forKey: key)
        reload()
    }

    func remove(_ folder: Folder) {
        var list = UserDefaults.standard.array(forKey: key) as? [Data] ?? []
        list.removeAll { ($0.base64EncodedString()) == folder.id }
        UserDefaults.standard.set(list, forKey: key)
        reload()
    }

    private func reload() {
        let list = UserDefaults.standard.array(forKey: key) as? [Data] ?? []
        folders = list.compactMap { data in
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
            return Folder(id: data.base64EncodedString(), name: url.lastPathComponent, url: url)
        }
    }

    static let audioExtensions: Set<String> = ["wav", "aif", "aiff", "caf", "m4a", "mp3", "flac", "aac"]

    func files(in folder: Folder) -> [URL] {
        let access = folder.url.startAccessingSecurityScopedResource()
        defer { if access { folder.url.stopAccessingSecurityScopedResource() } }
        let items = (try? FileManager.default.contentsOfDirectory(at: folder.url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return items.filter { SampleFolders.audioExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }

    func subfolders(in folder: Folder) -> [Folder] {
        let access = folder.url.startAccessingSecurityScopedResource()
        defer { if access { folder.url.stopAccessingSecurityScopedResource() } }
        let items = (try? FileManager.default.contentsOfDirectory(at: folder.url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map { Folder(id: folder.id + "/" + $0.lastPathComponent, name: $0.lastPathComponent, url: $0) }
    }
}

struct SampleFoldersView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @StateObject private var store = SampleFolders()
    @State private var open: SampleFolders.Folder? = nil
    @State private var showPicker = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if let open {
                    Button { withAnimation { self.open = nil } } label: {
                        HStack(spacing: 4) { Image(systemName: "chevron.left"); Text("Folders") }.font(.system(size: 13)).foregroundStyle(Hardware.accent)
                    }.buttonStyle(.plain)
                    Spacer()
                    Text(open.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                } else {
                    Text("Folders from Files").font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                }
                Spacer()
                Button { showPicker = true } label: {
                    HStack(spacing: 4) { Image(systemName: "plus"); Text("ADD FOLDER") }.font(Hardware.label(9)).kerning(1)
                        .foregroundStyle(Color.black.opacity(0.85)).padding(.horizontal, 8).frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.accent))
                }.buttonStyle(.plain)
            }
            .padding(10)
            Rectangle().fill(Hardware.seam).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let open {
                        ForEach(store.subfolders(in: open)) { sub in folderRow(sub) }
                        ForEach(store.files(in: open), id: \.self) { url in fileRow(url) }
                        if store.files(in: open).isEmpty && store.subfolders(in: open).isEmpty {
                            Text("No audio files here.").font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).padding(14)
                        }
                    } else if store.folders.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Add a folder from Files — iCloud Drive, On My iPad, a USB drive.").font(.system(size: 12)).foregroundStyle(Hardware.textPrimary)
                            Text("Its audio files list here. Tap one to put it on the selected audio track at the playhead, or drag it onto a lane.")
                                .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                        }.padding(14)
                    } else {
                        ForEach(store.folders) { f in
                            folderRow(f).dawContextMenu { Button("Remove from DAWBREAKER", role: .destructive) { store.remove(f) } }
                        }
                    }
                }
            }
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { store.add(url) }
        }
    }

    private func folderRow(_ f: SampleFolders.Folder) -> some View {
        Button { withAnimation { open = f } } label: {
            HStack(spacing: 10) {
                Image(systemName: "folder").foregroundStyle(Hardware.accent).frame(width: 22)
                Text(f.name).font(.system(size: 13)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            }
            .padding(.horizontal, 14).frame(height: 38).background(Hardware.panel)
            .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1).padding(.leading, 46) }
        }.buttonStyle(.plain)
    }

    private func fileRow(_ url: URL) -> some View {
        Button {
            let target = session.selectedChannelID.flatMap { id in session.project.track(id)?.kind == .audio ? id : nil }
            withFolderAccess(url) { session.importAudio(from: url, trackID: target, atBeat: clock.transport.positionBeats) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "waveform").foregroundStyle(Hardware.capBlue).frame(width: 22)
                Text(url.lastPathComponent).font(.system(size: 13)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 14).frame(height: 36).background(Hardware.panel)
            .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1).padding(.leading, 46) }
        }
        .buttonStyle(.plain)
        .onDrag { DragPayload(kind: .sample, fileURL: url).itemProvider }
    }

    private func withFolderAccess(_ url: URL, _ body: () -> Void) {
        guard let folder = open else { body(); return }
        let access = folder.url.startAccessingSecurityScopedResource()
        defer { if access { folder.url.stopAccessingSecurityScopedResource() } }
        body()
    }
}
