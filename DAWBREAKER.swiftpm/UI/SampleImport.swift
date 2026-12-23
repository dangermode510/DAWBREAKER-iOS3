// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Taking sounds into a kit plug-in's face
//
// IMPORT AUDIO (Files) and drops from the Library, for the faces that take sounds
// (KitInstance.importAudio): the approved web faces and PLATINUM SYNTH's source pages.

/// IMPORT AUDIO (Files) and drops from the Library, for the sample instruments.
struct SampleImport: ViewModifier {
    let instance: KitInstance
    @Binding var importing: Bool

    func body(content: Content) -> some View {
        let d = instance.definition
        content
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: d.importLimit > 1) { result in
                if case .success(let urls) = result {
                    FileLoading.whenLocal(Array(urls.prefix(d.importLimit)), bookmark: nil) { ready in
                        for url in ready { instance.importAudio(url) }
                    }
                }
            }
    }
}

/// A view that takes sounds dropped from the Library.
struct SampleDrop: ViewModifier {
    let instance: KitInstance
    @State private var targeted = false

    func body(content: Content) -> some View {
        let d = instance.definition
        content.onDrop(of: DragPayload.types, isTargeted: $targeted) { providers in
            guard d.takesAudio else { return false }
            return DragPayload.load(from: providers) { payload in
                guard payload.kind == .sample else { return }
                for url in payload.sounds.prefix(d.importLimit) { payload.withScope { instance.importAudio(url, scope: payload.scopeBookmark) } }
            }
        }
    }
}
