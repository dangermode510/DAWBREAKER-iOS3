// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreTransferable
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A file representation keeps the movie on disk even when Photos retrieves it from iCloud.
private struct ChopPickedMovie: Transferable {
    let url: URL
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            if let message = ImportLimits.refusal(received.file, kind: .audio, checkExtension: false) {
                throw ChopMediaImport.Failure(message)
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: url)
            return Self(url: url, name: received.file.deletingPathExtension().lastPathComponent)
        }
    }
}

struct ChopLinkImport: View {
    let instance: KitInstance
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var videoID: String?
    @State private var photo: PhotosPickerItem?
    @State private var picking = false
    @State private var job: Job?
    @State private var error: String?

    private struct Job: Identifiable {
        enum Source { case link(URL), lookup(String), file(URL), photos(PhotosPickerItem) }
        let source: Source
        let id = UUID()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    urlField("YouTube or direct media link", text: $link)
                    Button("Import and chop") { submit() }
                        .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: {
                    Text("Import videos you own or have permission to sample. Audio is saved as WAV, analyzed for BPM and key, and mapped to 16 pads.")
                }
                if let error {
                    Text(error).accessibilityLabel("Import error. " + error)
                    Section("Import an original file") {
                        PhotosPicker(selection: $photo, matching: .videos, preferredItemEncoding: .current) {
                            Label("Choose video from Photos", systemImage: "photo")
                        }
                        Button("Choose audio or video from Files") { picking = true }
                    }
                }
                if let file = instance.model.extras.strings["file"], file.hasPrefix("QuickSampler-"), file.lowercased().hasSuffix(".wav") {
                    ShareLink(item: ChopAudio.audioFolder.appendingPathComponent(file)) {
                        Label("Share current WAV", systemImage: "square.and.arrow.up")
                    }
                }
                if job != nil { ProgressView("Preparing sample…") }
            }
            .disabled(job != nil)
            .navigationTitle("Import link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.movie, .audio]) { result in
                switch result {
                case .success(let url): start(.file(url))
                case .failure(let problem):
                    if (problem as NSError).code != NSUserCancelledError { error = problem.localizedDescription }
                }
            }
            .onChange(of: photo) { item in
                if let item { start(.photos(item)); photo = nil }
            }
            .task(id: job?.id) { if let job { await run(job) } }
        }
    }

    private func urlField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
    }

    private func submit() {
        videoID = nil
        guard let url = ChopLink.url(link) else { error = "Enter a web link."; return }
        videoID = ChopLink.videoID(url)
        if let videoID { start(.lookup(videoID)) } else { start(.link(url)) }
    }

    private func start(_ source: Job.Source) {
        error = nil
        job = Job(source: source)
    }

    @MainActor private func run(_ request: Job) async {
        let previousFile = instance.model.extras.strings["file"]
        let associatedID = videoID
        var created: ChopMediaImport.Sound?
        defer {
            if let created { try? FileManager.default.removeItem(at: created.url) }
            if job?.id == request.id { job = nil }
        }
        do {
            let sound: ChopMediaImport.Sound
            switch request.source {
            case .lookup(let id):
                if let cached = ChopMediaImport.remembered(id) {
                    sound = cached
                } else {
                    sound = try await ChopVideoSource.shared.download(id)
                    created = sound
                }
            case .link(let url):
                sound = try await ChopMediaImport.download(url, forceWAV: true)
                created = sound
            case .file(let url):
                sound = try await ChopMediaImport.wav(from: url, name: url.deletingPathExtension().lastPathComponent)
                created = sound
            case .photos(let item):
                guard let movie = try await item.loadTransferable(type: ChopPickedMovie.self) else {
                    throw ChopMediaImport.Failure("Photos could not open this video.")
                }
                defer { try? FileManager.default.removeItem(at: movie.url) }
                sound = try await ChopMediaImport.wav(from: movie.url, name: movie.name)
                created = sound
            }
            try Task.checkCancellation()
            guard job?.id == request.id, instance.model.extras.strings["file"] == previousFile else { return }
            if let associatedID { ChopMediaImport.remember(sound, for: associatedID) }
            ChopWork.of(instance).take(instance, file: sound.file, name: sound.name, asChopBank: true)
            created = nil
            dismiss()
        } catch let problem {
            if !Task.isCancelled, job?.id == request.id { error = problem.localizedDescription }
        }
    }

}
