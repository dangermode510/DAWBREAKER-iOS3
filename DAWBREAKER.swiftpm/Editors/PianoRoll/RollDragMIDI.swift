// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - DRAG MIDI
//
// A UIKit drag source laid over the DRAG MIDI button. Lifting it writes the clip to a fresh
// .mid file and hands the DAW a file item (public.midi-audio); Logic Pro, AUM, Cubasis and
// Drambo make a MIDI region wherever it's dropped. Works the same inside the AUv3 window.

struct DragSource: UIViewRepresentable {
    var title: String
    var file: () -> URL?
    var tapped: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let drag = UIDragInteraction(delegate: context.coordinator)
        drag.isEnabled = true
        view.addInteraction(drag)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
        view.addGestureRecognizer(tap)
        context.coordinator.view = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIDragInteractionDelegate {
        var parent: DragSource
        weak var view: UIView?
        init(_ parent: DragSource) { self.parent = parent }

        @objc func tap() { parent.tapped() }

        func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: UIDragSession) -> [UIDragItem] {
            guard let url = parent.file() else { return [] }
            let provider = NSItemProvider()
            provider.suggestedName = url.lastPathComponent
            // The file itself, as a Standard MIDI File (what Logic's tracks accept).
            provider.registerFileRepresentation(forTypeIdentifier: UTType.midi.identifier, fileOptions: [], visibility: .all) { completion in
                completion(url, false, nil)
                return nil
            }
            // Plus the plain file URL for apps that take anything droppable.
            provider.registerItem(forTypeIdentifier: UTType.fileURL.identifier) { completion, _, _ in
                completion?(url as NSURL, nil)
            }
            let item = UIDragItem(itemProvider: provider)
            item.localObject = url
            return [item]
        }

        func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: UIDragSession) -> UITargetedDragPreview? {
            guard let view else { return nil }
            let label = UILabel()
            label.text = "  " + parent.title + "  "
            label.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
            label.textColor = .white
            label.backgroundColor = UIColor(red: 0.99, green: 0.2, blue: 0.24, alpha: 1)
            label.layer.cornerRadius = 8
            label.layer.masksToBounds = true
            label.sizeToFit()
            label.frame.size.height = 36
            let parameters = UIDragPreviewParameters()
            parameters.backgroundColor = .clear
            let target = UIDragPreviewTarget(container: view, center: CGPoint(x: view.bounds.midX, y: view.bounds.midY))
            return UITargetedDragPreview(view: label, parameters: parameters, target: target)
        }

        func dragInteraction(_ interaction: UIDragInteraction, sessionIsRestrictedToDraggingApplication session: UIDragSession) -> Bool { false }

        func dragInteraction(_ interaction: UIDragInteraction, prefersFullSizePreviewsFor session: UIDragSession) -> Bool { true }
    }
}
