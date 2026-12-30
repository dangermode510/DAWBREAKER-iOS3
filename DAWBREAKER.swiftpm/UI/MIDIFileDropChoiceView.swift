// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Import Tempo / Match Project Tempo after a MIDI file lands on the Tracks area
//
// A popover at the drop point (Model/Session+MIDIFileDrop.swift), the same plain look as the
// header drop's "Create new track with…": the file's name, then two choices. Nothing is placed
// until one is picked; tapping outside drops nothing. It is the one intentional pop-up of a MIDI
// file drop (listed in docs/STATUS.md).
//   Import Tempo          the song becomes the file's tempo (and n/4 time signature)
//   Match Project Tempo   the song keeps its tempo; the notes land on its grid
// The accent sits on Import Tempo while the song holds no clips yet, else on Match Project Tempo.

extension View {
    /// Shows the MIDI file tempo choice from this view when the drop landed on it (`place`, and
    /// for a lane its `track`).
    func midiFileDropChoice(_ place: MIDIFileDropChoice.Place, track: UUID? = nil) -> some View {
        modifier(MIDIFileDropChoiceHost(place: place, track: track))
    }
}

private struct MIDIFileDropChoiceHost: ViewModifier {
    let place: MIDIFileDropChoice.Place
    let track: UUID?
    @EnvironmentObject var session: Session

    func body(content: Content) -> some View {
        let mine = session.midiFileDropChoice.flatMap { $0.shows(on: place, track: track) ? $0 : nil }
        return content.popover(item: Binding(get: { mine }, set: { if $0 == nil { session.midiFileDropChoice = nil } }),
                        attachmentAnchor: .rect(.rect(CGRect(origin: mine?.point ?? .zero, size: CGSize(width: 1, height: 1)))),
                        arrowEdge: place == .headers ? .leading : .top) { choice in
            MIDIFileDropChoiceView(choice: choice, session: session)
                .shellPopoverScene()
        }
    }
}

struct MIDIFileDropChoiceView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let choice: MIDIFileDropChoice
    @ObservedObject var session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(choice.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Text(summary).font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            }
            VStack(spacing: 8) {
                let empty = !session.project.tracks.contains { !$0.regions.isEmpty }
                row(.importTempo, detail: importDetail, icon: "metronome", accent: empty)
                row(.matchProject, detail: "Song stays \(MIDIFileImport.bpmText(session.project.tempo)) BPM · notes on its grid",
                    icon: "arrow.left.and.right", accent: !empty)
            }
        }
        .padding(16)
        .frame(width: 340)
        .background { if !paletteWatch.spatial { Hardware.popover } }
        .smokedPopover(paletteWatch)
    }

    /// "File 128 BPM · 4/4 · 3 tracks".
    private var summary: String {
        var parts: [String] = []
        if let t = choice.file.openingTempo { parts.append("File \(MIDIFileImport.bpmText((t * 10).rounded() / 10)) BPM") } else { parts.append("File has no tempo") }
        if let m = choice.file.openingMeter { parts.append("\(m.numerator)/\(m.denominator)") }
        let n = choice.file.parts.count
        parts.append(n == 1 ? "1 track" : "\(n) tracks")
        return parts.joined(separator: " · ")
    }

    private var importDetail: String {
        guard let t = choice.file.openingTempo else { return "No tempo in the file · song stays as it is" }
        let clamped = min(max(t, Session.tempoRange.lowerBound), Session.tempoRange.upperBound)
        return "Song becomes \(MIDIFileImport.bpmText((clamped * 10).rounded() / 10)) BPM" + (choice.file.laterTempoChanges > 0 ? " (opening tempo)" : "")
    }

    private func row(_ pick: MIDIFileTempoChoice, detail: String, icon: String, accent: Bool) -> some View {
        DropChoiceRow(title: pick.rawValue, detail: detail, icon: icon, accent: accent) {
            let c = choice
            session.placeMIDIFile(c, pick)
        }
    }
}
