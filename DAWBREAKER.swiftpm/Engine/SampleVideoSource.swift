// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// A playback page does not grant a downloadable media URL. Never attempt player extraction,
/// access-control circumvention, credential forwarding or arbitrary third-party conversion.
/// Previously imported local samples can still be recalled through the face; new authorized
/// originals enter through the direct file or Files / Photos import paths.
actor SampleVideoSource {
    static let shared = SampleVideoSource()

    func download(_ id: String) async throws -> SampleLinkImport.Sound {
        try Task.checkCancellation()
        throw SampleLinkImport.Failure(SampleLink.originalFileMessage)
    }
}
