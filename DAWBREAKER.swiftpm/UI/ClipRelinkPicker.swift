// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Referenced clips on screen: OFFLINE on the region, the clip menu's items, the picker
//
// Model/SampleReference.swift says what referencing is; these are its three faces:
//   OfflineClipBadge     OFFLINE (· the drive's name) on a region whose file can't be reached
//   SampleFileMenuItems  in every audio clip's menu, for a referenced clip: where it lives,
//                        Relink…, Find Offline Sounds in Folder…, Copy into Project
//   ClipRelinkPicker     the Files picker those two items open (in the root view's dialogs)
// Each watches only ClipLocator (it publishes when a clip goes offline or comes back).

/// OFFLINE on a region whose referenced file can't be reached (the region plays silence).
struct OfflineClipBadge: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let clipID: UUID?
    @ObservedObject private var locator = ClipLocator.shared

    var body: some View {
        if let clipID, locator.offline.contains(clipID) {
            Text(SampleReferenceRules.offlineLabel(volume: locator.offlineVolumes[clipID]))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.ledRed))
                .padding(4)
                .allowsHitTesting(false)
        }
    }
}

/// The clip menu's items for a referenced clip (nothing for a clip the project holds a copy of).
struct SampleFileMenuItems: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let regionID: UUID
    let trackID: UUID
    @EnvironmentObject var session: Session
    @ObservedObject private var locator = ClipLocator.shared

    var body: some View {
        if let clip = session.referencedClip(regionID: regionID, trackID: trackID) {
            let offline = locator.offline.contains(clip.id)
            Menu {
                // Where it lives (shown, not pickable).
                Text(clip.source?.path ?? clip.fileName)
                Divider()
                Button { locator.relinkRequest = .file(clip.id) } label: { Label("Relink…", systemImage: "link") }
                Button { locator.relinkRequest = .folder } label: { Label("Find Offline Sounds in Folder…", systemImage: "folder.badge.questionmark") }
                    .disabled(locator.offline.isEmpty)
                Button { session.copyClipsIntoProject(regionID: regionID, trackID: trackID) } label: {
                    Label(session.audioMenuTitle("Copy into Project", regionID: regionID, trackID: trackID), systemImage: "square.and.arrow.down")
                }
                .disabled(offline)
            } label: {
                Label(offline ? SampleReferenceRules.offlineLabel(volume: locator.offlineVolumes[clip.id]) : "Sample File (Referenced)",
                      systemImage: offline ? "exclamationmark.triangle" : "externaldrive")
            }
        }
    }
}

/// Relink… (one sound) / Find Offline Sounds in Folder… (a folder): the Files picker.
struct ClipRelinkPicker: View {
    @EnvironmentObject var session: Session
    @ObservedObject private var locator = ClipLocator.shared
    /// The request the picker was opened for (the picker may close before its answer comes).
    @State private var asked: ClipRelinkRequest? = nil

    private var types: [UTType] { (locator.relinkRequest ?? asked) == .folder ? [.folder] : [.audio] }

    private var shown: Binding<Bool> {
        Binding<Bool>(get: { locator.relinkRequest != nil }, set: { (on: Bool) in if !on { locator.relinkRequest = nil } })
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: locator.relinkRequest) { r in if let r { asked = r } }
            .fileImporter(isPresented: shown, allowedContentTypes: types, allowsMultipleSelection: false) { result in
                let request = asked
                asked = nil
                locator.relinkRequest = nil
                guard case .success(let urls) = result, let url = urls.first, let request else { return }
                switch request {
                case .file(let clipID): session.relinkClip(clipID, to: url)
                case .folder: session.relinkOfflineClips(inFolder: url)
                }
            }
    }
}

/// Settings › General › Sample Files › Offline Sounds: how many referenced sounds (song clips and
/// samplers' sounds) can't be reached, and FIND IN FOLDER… to relink them (samplers have no clip
/// menu, so this is their way).
struct OfflineSoundsRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var locator = ClipLocator.shared
    @State private var samplerOffline = SampleReferences.shared.offline.count
    @State private var picking = false

    var body: some View {
        let count = locator.offline.count + samplerOffline
        SettingsRow(title: "Offline Sounds", subtitle: count == 0 ? "Every referenced sound is reachable" : "\(count) can't be reached (drive unplugged, file moved)", last: true) {
            HardwareKey(title: "FIND IN FOLDER…", icon: "folder.badge.questionmark", height: 30) { picking = true }
                .disabled(count == 0)
                .opacity(count == 0 ? 0.4 : 1)
        }
        .onReceive(NotificationCenter.default.publisher(for: SampleReferences.offlineChanged)) { _ in
            samplerOffline = SampleReferences.shared.offline.count
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            session.relinkOfflineClips(inFolder: url)
        }
    }
}
