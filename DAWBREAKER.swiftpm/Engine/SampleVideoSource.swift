// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import YouTubeKit

/// Q-Sampler IMPORT LINK for a video page link (the vendored library under Vendor/). Serial import jobs keep extractor caches and WAV conversion work off the render thread.
/// Each request resolves fresh stream URLs on this device.
actor SampleVideoSource {
    static let shared = SampleVideoSource()
    private var active: Task<SampleLinkImport.Sound, Error>?
    private var activeID: UUID?

    func download(_ id: String) async throws -> SampleLinkImport.Sound {
        try Task.checkCancellation()
        let previous = active
        let requestID = UUID()
        let task = Task {
            if let previous { _ = try? await previous.value }
            try Task.checkCancellation()
            return try await Self.convert(id)
        }
        active = task
        activeID = requestID
        defer {
            if activeID == requestID { active = nil; activeID = nil }
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private static func convert(_ id: String) async throws -> SampleLinkImport.Sound {
        guard id.utf8.count == 11, id.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
            (48...57).contains($0) || $0 == 45 || $0 == 95 }) else { throw SampleLinkImport.Failure("Invalid video ID.") }
        let video = YouTube(videoID: id, methods: [.local])
        let streams: [YouTubeKit.Stream]
        do {
            streams = try await video.streams
        } catch is SignatureSolverError {
            try Task.checkCancellation()
            throw SampleLinkImport.Failure("The video site's player could not be read. Try again later, or import your original file from Files or Photos.")
        } catch let error as YouTubeKitError {
            try Task.checkCancellation()
            switch error {
            case .videoPrivate, .videoUnavailable, .videoAgeRestricted, .membersOnly, .videoRegionBlocked, .liveStreamError, .recordingUnavailable:
                throw SampleLinkImport.Failure("This video is unavailable or restricted. Import your authorized original file instead.")
            default:
                throw SampleLinkImport.Failure("The video site did not return a usable stream. Try again or import your original file.")
            }
        }
        try Task.checkCancellation()
        let audio = streams.filterAudioOnly().filter { $0.fileExtension == .m4a }
        let progressive = streams.filterVideoAndAudio().filter { $0.fileExtension == .mp4 && $0.isNativelyPlayable }
        guard let stream = audio.highestAudioBitrateStream() ?? progressive.lowestResolutionStream() else {
            throw SampleLinkImport.Failure("This video has no downloadable audio in a supported format.")
        }
        let title = (try? await video.metadata)?.title.trimmingCharacters(in: .whitespacesAndNewlines)
        try Task.checkCancellation()
        let name = title.flatMap { $0.isEmpty ? nil : $0 } ?? "Video \(id)"
        return try await SampleLinkImport.download(stream.url, forceWAV: true, name: name, fileExtension: stream.fileExtension.rawValue, providerMedia: true)
    }
}
