// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import PDFKit
import SwiftUI
import UIKit

/// A local document reader. Presented only by Project Settings › General; nothing is
/// loaded or rendered while the settings row is closed, and opening it changes no song state.
struct UserManualReader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.dismiss) private var dismiss
    @State private var document: PDFDocument?
    @State private var didLoad = false
    @StateObject private var controls = UserManualControls()

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Hardware.hairline).frame(height: 1)
            if let document {
                ManualPDFView(document: document, controls: controls, background: Hardware.rail)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if didLoad {
                VStack(spacing: 12) {
                    Image(systemName: "doc.questionmark").font(.system(size: 30))
                    Text("The user manual is unavailable in this build.")
                        .font(.headline)
                    Text("Close the reader and try the manual again after updating DAWBREAKER.")
                        .font(.subheadline).foregroundStyle(Hardware.textSecondary)
                }
                .padding(24)
                .foregroundStyle(Hardware.textPrimary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView("Opening manual…")
                    .foregroundStyle(Hardware.textPrimary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Hardware.rail.ignoresSafeArea())
        .onAppear {
            guard !didLoad else { return }
            if let url = UserManualResource.url(), let pdf = PDFDocument(url: url), pdf.pageCount > 0 {
                document = pdf
            }
            didLoad = true
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("User Manual")
                    .font(.headline)
                    .foregroundStyle(Hardware.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let document {
                    Text("\(document.pageCount) pages · Offline PDF")
                        .font(.caption)
                        .foregroundStyle(Hardware.textSecondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            AltIconKey(icon: "minus.magnifyingglass", width: 44, height: 44, name: "Zoom out") { controls.zoomOut() }
                .disabled(document == nil)
            AltIconKey(icon: "plus.magnifyingglass", width: 44, height: 44, name: "Zoom in") { controls.zoomIn() }
                .disabled(document == nil)
            HardwareKey(title: "DONE", height: 44) { dismiss() }
                .accessibilityLabel("Close User Manual")
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(Hardware.windowGlass)
    }
}

/// Explicit zoom buttons are an accessible alternative to PDFKit's native pinch gesture.
@MainActor private final class UserManualControls: ObservableObject {
    weak var view: PDFView?
    func zoomIn() { view?.zoomIn(nil) }
    func zoomOut() { view?.zoomOut(nil) }
}

/// PDFKit keeps the document text, internal table-of-contents links, native scroll and pinch zoom.
/// The document is assigned once per presentation; view updates must not reset page or zoom.
private struct ManualPDFView: UIViewRepresentable {
    let document: PDFDocument
    let controls: UserManualControls
    let background: Color

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = UIColor(background)
        view.document = document
        view.autoScales = true
        controls.view = view
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        // Palette updates leave the user's current page, scroll and zoom alone.
        view.backgroundColor = UIColor(background)
    }
}
