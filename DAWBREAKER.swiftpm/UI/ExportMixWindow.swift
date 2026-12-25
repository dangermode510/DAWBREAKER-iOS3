// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Export Mix window (project menu › Export Mix…, the top bar's share key)
//
// WAV first and selected by default, MP3 next to it, every other format under More Formats.
// Below: the settings the chosen format takes (bit depth, sample rate, 16-bit dither, MP3 bit
// rate); a choice a format can't hold isn't shown. The choices are kept on this iPad
// (AppSettings.exportOptions) and the Projects deck's DUB uses them too. EXPORT renders the
// whole song, writes the file into Documents/Bounces and opens the share sheet.

struct ExportMixWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var app = AppSettings.shared
    @Binding var isPresented: Bool
    /// An immersive project offers both: the immersive master (ADM BWF, binaural, speakers) or a stereo mix.
    @State private var stereoInstead = false
    private var immersive: Bool { session.project.immersive.enabled && !stereoInstead }

    private var options: ExportOptions { app.exportOptions }
    private var format: DubFormat { options.format }
    private var projectRate: Double { session.engine.sampleRate }

    var body: some View {
        PaletteModalCard(preferredWidth: 608) { bounds in
            let compact = bounds.contentWidth < 560
            VStack(alignment: .leading, spacing: bounds.short ? 6 : 16) {
                if !bounds.short {
                    HStack {
                        Text("EXPORT MIX").font(Hardware.label(13)).kerning(2).foregroundStyle(Hardware.textPrimary)
                        Spacer()
                        Text(session.project.name).font(.system(size: 13)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
                            .accessibilityLabel(session.project.name)
                    }
                    .layoutPriority(1)
                }

                ModalScrollBody {
                    VStack(alignment: .leading, spacing: 16) {
                        if bounds.short {
                            Text("EXPORT MIX").font(Hardware.label(13)).kerning(2).foregroundStyle(Hardware.textPrimary)
                        }
                        if session.project.immersive.enabled {
                            SettingsSection(header: "Mix") {
                                SettingsRow(title: "Mix", last: true) {
                                    SettingsSegments(options: ["Immersive", "Stereo"], selected: stereoInstead ? "Stereo" : "Immersive", width: 240) {
                                        stereoInstead = $0 == "Stereo"
                                    }
                                }
                            }
                        }
                        if immersive {
                            ImmersiveExportSections()
                        } else {
                            stereoSections
                            alsoExportSection
                        }
                        if compact || bounds.short { summary }
                    }
                    .environment(\.compactSettingsRows, compact)
                }

                HStack(spacing: 10) {
                    if !compact && !bounds.short { summary }
                    Spacer(minLength: 0)
                    Button("Cancel") { isPresented = false }
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                        .frame(width: min(96, max(0, (bounds.contentWidth - 10) * 0.45)), height: 40)
                        .neuRaised(Hardware.control, corner: 8, depth: 2)
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                    Button {
                        isPresented = false
                        if immersive {
                            session.exportImmersive(app.immersiveExport)
                        } else if app.exportSet.isSet {
                            session.exportSet(options, app.exportSet)
                        } else {
                            session.exportMix(options)
                        }
                    } label: {
                        Text("EXPORT").font(Hardware.label(13)).kerning(1.5).foregroundStyle(Hardware.accentInk)
                            .frame(width: min(120, max(0, (bounds.contentWidth - 10) * 0.55)), height: 40)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Hardware.accent))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)
                }
                .layoutPriority(1)
            }
        }
    }

    private var summary: some View {
        Text(immersive ? app.immersiveExport.summary(projectRate: projectRate) : options.summary(projectRate: projectRate))
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(Hardware.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The stereo mix's format and settings.
    @ViewBuilder private var stereoSections: some View {
        SettingsSection(header: "Format") {
            SettingsRow(title: "Format", last: true) {
                HStack(spacing: 8) {
                    SettingsSegments(options: DubFormat.main.map(\.label),
                                     selected: DubFormat.main.contains(format) ? format.label : "",
                                     width: 170) { label in
                        if let f = DubFormat.main.first(where: { $0.label == label }) { set(\.format, f) }
                    }
                    SettingsChoice(options: DubFormat.more, selected: format,
                                   label: { DubFormat.more.contains($0) ? $0.label : "More Formats" }) { set(\.format, $0) }
                }
            }
        }

        SettingsSection(header: "Settings", footer: footer) {
            if format.hasBitDepth {
                SettingsRow(title: "Bit Depth") {
                    SettingsSegments(options: format.bitDepths.map(\.label), selected: options.bitDepth(for: format).label,
                                     width: CGFloat(format.bitDepths.count * 110)) { label in
                        if let d = ExportBitDepth.allCases.first(where: { $0.label == label }) { set(\.bitDepth, d) }
                    }
                }
            }
            if format == .mp3 {
                SettingsRow(title: "Bit Rate") {
                    SettingsSegments(options: MP3Encoder.bitrates.map { "\($0) kbps" }, selected: "\(options.mp3Bitrate) kbps",
                                     width: 360) { label in
                        if let b = Int(label.split(separator: " ").first ?? "") { set(\.mp3Bitrate, b) }
                    }
                }
            }
            SettingsRow(title: "Sample Rate", last: !showsDither) {
                SettingsChoice(options: format.sampleRates, selected: options.sampleRate,
                               label: { rateLabel($0) }) { set(\.sampleRate, $0) }
            }
            if showsDither {
                SettingsRow(title: "Dither", subtitle: "Triangular noise at 16-bit level, so quiet tails fade out smoothly", last: true) {
                    SettingsSwitch(isOn: Binding(get: { options.dither }, set: { set(\.dither, $0) }))
                }
            }
        }
    }

    /// Stems, mix versions and more formats, all in one folder (Model/ExportSet.swift).
    @ViewBuilder private var alsoExportSection: some View {
        let set = app.exportSet
        let stems = ExportSet.stemTracks(session.project).count
        let versions = session.project.mixSnapshots.count
        let total = ExportSet.renders(session.project, set).count * set.formats(main: format).count
        SettingsSection(header: "Also Export",
                        footer: set.isSet ? "\(total) files into one folder in Bounces. Each stem is its track alone through its plug-ins, fader, sends and the master; each mix version is the song with that snapshot recalled."
                                          : "Only the mix, as one file.") {
            SettingsRow(title: "Stems", subtitle: stems == 1 ? "1 track plays" : "\(stems) tracks play") {
                SettingsSwitch(isOn: Binding(get: { set.stems }, set: { v in setExtra { $0.stems = v } }))
            }
            SettingsRow(title: "Mix Versions", subtitle: versions == 0 ? "Save mix snapshots in the mixer first" : (versions == 1 ? "1 snapshot" : "\(versions) snapshots")) {
                SettingsSwitch(isOn: Binding(get: { set.mixVersions && versions > 0 }, set: { v in setExtra { $0.mixVersions = v } }))
                    .disabled(versions == 0)
            }
            SettingsRow(title: "More Formats", last: true) {
                Menu {
                    ForEach(DubFormat.allCases.filter { $0 != format }) { f in
                        Button {
                            setExtra { o in
                                if let i = o.extraFormats.firstIndex(of: f) { o.extraFormats.remove(at: i) } else { o.extraFormats.append(f) }
                            }
                        } label: {
                            if set.extraFormats.contains(f) { Label(f.label, systemImage: "checkmark") } else { Text(f.label) }
                        }
                    }
                } label: {
                    Text(extraFormatsText(set))
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                        .lineLimit(1).frame(maxWidth: 240, alignment: .trailing)
                }
                .accessibilityLabel("More formats")
            }
        }
    }

    private func extraFormatsText(_ set: ExportSetOptions) -> String {
        let extras = set.extraFormats.filter { $0 != format }
        return extras.isEmpty ? "None" : extras.map(\.label).joined(separator: ", ")
    }

    private func setExtra(_ change: (inout ExportSetOptions) -> Void) {
        var o = app.exportSet
        change(&o)
        app.exportSet = o
    }

    private var footer: String {
        switch format {
        case .wav, .aiff, .caf:
            return "Uncompressed, the master copy. The mix renders at 32-bit float, so 32-bit float keeps every level, even above 0 dBFS."
        case .mp3:
            return "DAWBREAKER's own MP3 encoder: constant bit rate, joint stereo. MP3 holds 44.1 or 48 kHz; higher rates are halved."
        case .flac, .alac:
            return "Lossless and about half the size of WAV."
        case .m4r:
            return "AAC ringtone: the first 40 seconds. AAC holds 44.1 or 48 kHz."
        case .aac, .m4a, .mp4a, .m4b:
            return "AAC at 256 kbps. AAC holds 44.1 or 48 kHz; higher rates are halved."
        }
    }

    /// The Dither switch shows for 16-bit PCM / lossless.
    private var showsDither: Bool { format.hasBitDepth && options.bitDepth(for: format) == .b16 }

    /// "48 kHz", "Project (96 kHz) → 48 kHz" when the format folds the rate.
    private func rateLabel(_ r: ExportSampleRate) -> String {
        var o = options
        o.sampleRate = r
        let nominal = r == .project ? projectRate : Double(r.rawValue)
        let real = o.outputRate(for: format, projectRate: projectRate)
        let base = r.label(projectRate: projectRate)
        return real == nominal ? base : "\(base) → \(SampleRateChoice.label(hz: real))"
    }

    private func set<T>(_ key: WritableKeyPath<ExportOptions, T>, _ value: T) {
        var o = app.exportOptions
        o[keyPath: key] = value
        app.exportOptions = o
    }
}

/// The immersive master's choices (kept on this iPad: AppSettings.immersiveExport).
struct ImmersiveExportSections: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var app = AppSettings.shared

    private var o: ImmersiveExportOptions { app.immersiveExport }

    var body: some View {
        SettingsSection(header: "Format") {
            SettingsRow(title: "Format", last: true) {
                SettingsSegments(options: ImmersiveExportOptions.Kind.allCases.map(\.label), selected: o.kind.label, width: 360) { label in
                    if let k = ImmersiveExportOptions.Kind.allCases.first(where: { $0.label == label }) { set(\.kind, k) }
                }
            }
        }
        SettingsSection(header: "Settings", footer: footer) {
            if o.kind == .multichannel {
                SettingsRow(title: "Speakers") {
                    SettingsSegments(options: SpeakerLayout.allCases.map(\.rawValue), selected: o.layout.rawValue, width: 300) { label in
                        if let l = SpeakerLayout(rawValue: label) { set(\.layout, l) }
                    }
                }
            }
            if o.kind != .adm {
                SettingsRow(title: "Bit Depth") {
                    SettingsSegments(options: ExportBitDepth.allCases.map(\.label), selected: o.bitDepth.label, width: 330) { label in
                        if let d = ExportBitDepth.allCases.first(where: { $0.label == label }) { set(\.bitDepth, d) }
                    }
                }
            }
            SettingsRow(title: "Sample Rate", last: true) {
                SettingsChoice(options: o.kind == .adm ? ImmersiveExportOptions.admRates : ImmersiveExportOptions.otherRates,
                               selected: o.kind == .adm ? o.outputRate(projectRate: session.engine.sampleRate) : o.sampleRate,
                               label: { rateLabel($0) }) { set(\.sampleRate, $0) }
            }
        }
    }

    private var footer: String {
        switch o.kind {
        case .adm:
            return "The Atmos-compatible master for mastering and distribution: 24-bit, the 7.1.2 bed on tracks 1-10, then two tracks per Object channel with their movement in the ADM metadata (\(session.project.immersiveObjectCount) objects)."
        case .binaural:
            return "The headphone render as a stereo WAV, for listening anywhere (head tracking is not in the file)."
        case .multichannel:
            return "The speaker render in one WAV, channels in the order " + o.layout.names.joined(separator: " ") + "."
        }
    }

    private func rateLabel(_ r: Int) -> String {
        if r == 0 { return "Project (\(SampleRateChoice.label(hz: session.engine.sampleRate)))" }
        return SampleRateChoice.label(hz: Double(r))
    }

    private func set<T>(_ key: WritableKeyPath<ImmersiveExportOptions, T>, _ value: T) {
        var v = app.immersiveExport
        v[keyPath: key] = value
        app.immersiveExport = v
    }
}
