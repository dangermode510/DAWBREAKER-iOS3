import SwiftUI

/// The Inspector (I): Logic's left-panel track inspector, General and More sections.
/// Rows that are wired edit the project; rows that are not yet built say so in amber rather
/// than pretending — the brief's honesty rule.
struct TrackInspectorPanel: View {
    @EnvironmentObject var session: Session
    @State private var generalOpen = true
    @State private var moreOpen = false
    @State private var channelOpen = false
    @State private var nameDraft = ""
    @State private var editingName = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Hardware.seam).frame(height: 1)
            if let id = session.selectedChannelID, let track = session.project.track(id) {
                ScrollView {
                    VStack(spacing: 0) {
                        section("General", open: $generalOpen) { general(track) }
                        section("More", open: $moreOpen) { more(track) }
                        section("Channel (Danger console)", open: $channelOpen) {
                            TrackInspectorView(channelID: id).frame(height: 420)
                        }
                    }
                    .padding(.horizontal, 10).padding(.top, 6)
                }
            } else {
                Text("Select a track.").font(.system(size: 13)).foregroundStyle(Hardware.dim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Hardware.rail)
    }

    private var header: some View {
        let name = session.selectedChannelID.flatMap { session.project.track($0)?.name } ?? "—"
        return HStack(spacing: 10) {
            Button { session.leftPanel = nil } label: {
                Image(systemName: "arrow.up.left").font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.cream)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text("Track").font(.system(size: 16, weight: .semibold)).foregroundStyle(Hardware.cream)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(Hardware.dim)
                }
                Text(name).font(.system(size: 12)).foregroundStyle(Hardware.dim).lineLimit(1)
            }
            Spacer()
            Image(systemName: "pin").font(.system(size: 14)).foregroundStyle(Hardware.dim)
        }
        .padding(.horizontal, 12).frame(height: 56)
    }

    // MARK: General

    @ViewBuilder
    private func general(_ track: Track) -> some View {
        row("Name") {
            if editingName {
                TextField("Name", text: $nameDraft, onCommit: { session.rename(track.id, nameDraft); editingName = false })
                    .textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    .font(.system(size: 15)).foregroundStyle(Hardware.cream).frame(width: 150)
            } else {
                Button { nameDraft = track.name; editingName = true } label: {
                    Text(track.name).font(.system(size: 15)).foregroundStyle(Hardware.cream)
                }.buttonStyle(.plain)
            }
        }
        row("Color") {
            Menu {
                ForEach(TrackColor.allCases, id: \.self) { c in
                    Button(c.rawValue.capitalized) { session.setColor(track.id, c) }
                }
            } label: {
                RoundedRectangle(cornerRadius: 6).fill(track.color.color).frame(width: 110, height: 30)
            }
        }
        row("Icon") {
            Image(systemName: track.kind == .midi ? "pianokeys" : "waveform")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.black.opacity(0.85))
                .frame(width: 30, height: 26)
                .background(RoundedRectangle(cornerRadius: 5).fill(track.kind == .midi ? Hardware.capGreen : track.color.color))
        }
        row("Default Region Type") { value(track.kind == .midi ? (session.breakBoss(on: track.id) != nil ? "Pattern" : "MIDI") : "Audio") }
        row("MIDI Input") { value(track.kind == .midi ? "All" : "—") }
        row("Internal MIDI In") { notBuilt("Milestone 3") }
        row("MIDI In Channel") { value(track.kind == .midi ? "All" : "—") }
        row("MIDI Out Channel") { notBuilt("Milestone 3") }
        row("Delay") { notBuilt("Milestone 4") }
    }

    // MARK: More

    @ViewBuilder
    private func more(_ track: Track) -> some View {
        row("Transpose") { notBuilt("Milestone 3") }
        row("Velocity Offset") { notBuilt("Milestone 3") }
        row("Key Limit") { notBuilt("Milestone 3") }
        row("Velocity Limit") { notBuilt("Milestone 3") }
        row("Freeze Mode") { notBuilt("Milestone 5 — Freeze") }
        row("No Transpose") { notBuilt("Milestone 3") }
        row("No Reset") { notBuilt("Milestone 3") }
    }

    // MARK: Pieces

    private func section<Content: View>(_ title: String, open: Binding<Bool>, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.15)) { open.wrappedValue.toggle() } } label: {
                HStack {
                    Text(title).font(.system(size: 18, weight: .semibold)).foregroundStyle(Hardware.cream)
                    Spacer()
                    Image(systemName: open.wrappedValue ? "chevron.down" : "chevron.right")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.dim)
                }
                .padding(.horizontal, 4).frame(height: 48)
            }
            .buttonStyle(.plain)
            if open.wrappedValue {
                VStack(spacing: 0) { content() }
                    .background(RoundedRectangle(cornerRadius: 8).fill(Hardware.panel))
            }
            Rectangle().fill(Hardware.seam).frame(height: 1).padding(.top, 8)
        }
    }

    private func row<Content: View>(_ label: String, @ViewBuilder trailing: () -> Content) -> some View {
        HStack {
            Text(label).font(.system(size: 15)).foregroundStyle(Hardware.dim)
            Spacer()
            trailing()
        }
        .padding(.horizontal, 12).frame(minHeight: 46)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1).padding(.leading, 12) }
    }

    private func value(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text).font(.system(size: 15)).foregroundStyle(Hardware.cream)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(Hardware.dim)
        }
    }

    private func notBuilt(_ when: String) -> some View {
        Text("NOT BUILT · \(when.uppercased())").font(.system(size: 9, weight: .bold, design: .monospaced)).kerning(1)
            .foregroundStyle(Hardware.amber)
    }
}
