// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// The version of the owner's manual shipped in the app, never a project file or remote URL.
/// Bundle.module covers Swift Package resources; Xcode's app target copies Resources itself.
enum UserManualResource {
    static let name = "DAWBREAKER-User-Manual"
    static let fileExtension = "pdf"

    static func url() -> URL? {
        #if SWIFT_PACKAGE
        return url(in: [Bundle.module, Bundle.main])
        #else
        return url(in: [Bundle.main])
        #endif
    }

    static func url(in bundles: [Bundle]) -> URL? {
        for bundle in bundles {
            if let url = bundle.url(forResource: name, withExtension: fileExtension) { return url }
            if let url = bundle.url(forResource: name, withExtension: fileExtension, subdirectory: "Resources") { return url }
        }
        return nil
    }
}
