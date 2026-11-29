// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import YouTubeKit

/// Serial import jobs keep extractor caches and WAV conversion work off the render thread.
/// Each request resolves fresh stream URLs on this device.
actor ChopVideoSource {
    static let shared = ChopVideoSource()
    private var active: Task<ChopMediaImport.Sound, Error>?
    private var activeID: UUID?

    func download(_ id: String) async throws -> ChopMediaImport.Sound {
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

    private static func convert(_ id: String) async throws -> ChopMediaImport.Sound {
        let video = YouTube(videoID: id, methods: [.local])
        let streams: [YouTubeKit.Stream]
        do {
            streams = try await video.streams
        } catch is SignatureSolverError {
            try Task.checkCancellation()
            throw ChopMediaImport.Failure("YouTube's player response could not be resolved. Try again later, or import your original file from Files or Photos.")
        } catch let error as YouTubeKitError {
            try Task.checkCancellation()
            switch error {
            case .videoPrivate, .videoUnavailable, .videoAgeRestricted, .membersOnly, .videoRegionBlocked, .liveStreamError, .recordingUnavailable:
                throw ChopMediaImport.Failure("This video is unavailable or restricted. Import your authorized original file instead.")
            default:
                throw ChopMediaImport.Failure("YouTube did not return a usable stream. Try again or import your original file.")
            }
        }
        try Task.checkCancellation()
        let audio = streams.filterAudioOnly().filter { $0.fileExtension == .m4a }
        let progressive = streams.filterVideoAndAudio().filter { $0.fileExtension == .mp4 && $0.isNativelyPlayable }
        guard let stream = audio.highestAudioBitrateStream() ?? progressive.lowestResolutionStream() else {
            throw ChopMediaImport.Failure("This video has no downloadable audio in a supported format.")
        }
        let title = (try? await video.metadata)?.title.trimmingCharacters(in: .whitespacesAndNewlines)
        try Task.checkCancellation()
        let name = title.flatMap { $0.isEmpty ? nil : $0 } ?? "Video \(id)"
        return try await ChopMediaImport.download(stream.url, forceWAV: true, name: name, fileExtension: stream.fileExtension.rawValue)
    }
}
