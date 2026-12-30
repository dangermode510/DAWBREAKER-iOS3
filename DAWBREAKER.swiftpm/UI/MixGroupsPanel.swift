// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Mixer › Groups and Snapshots (Model/MixGroups.swift, Model/Session+MixGroups.swift)
//
// GROUPS (a key in the mixer's header) opens a panel with one card per group: its colour and
// name, how many channels it holds, what it links (VOLUME, PAN, MUTE, SOLO, ARM, SENDS: lit when
// linked), and its VCA (the switch shows the fader; the fader scales the members after their
// own faders; M mutes the group). Channels join from a strip's menu › Group. SNAPSHOTS (a menu
// beside it) saves the mix, recalls one, updates or deletes it.

struct MixGroupsKey: View {
    @EnvironmentObject private var session: Session
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            AltKeyFace(lit: open, height: 40) {
                HStack(spacing: 8) {
                    Image(systemName: "square.stack.3d.up").font(.system(size: 16, weight: .medium))
                    Text("Groups").font(.system(size: 16, weight: .medium))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Mixer groups")
        .popover(isPresented: $open, arrowEdge: .top) {
            MixGroupsPanel()
                .sessionScene(session)
                .shellPopoverScene()
        }
    }
}

struct MixSnapshotsMenu: View {
    @EnvironmentObject private var session: Session

    var body: some View {
        let snaps = session.project.mixSnapshots
        Menu {
            Button { session.saveMixSnapshot() } label: { Label("Save Snapshot", systemImage: "camera") }
            if !snaps.isEmpty {
                Section("Recall") {
                    ForEach(snaps) { s in
                        Button(s.name) { session.recallMixSnapshot(s.id) }
                    }
                }
                Menu("Update with Current Mix") {
                    ForEach(snaps) { s in Button(s.name) { session.updateMixSnapshot(s.id) } }
                }
                Menu("Delete Snapshot") {
                    ForEach(snaps) { s in Button(s.name, role: .destructive) { session.deleteMixSnapshot(s.id) } }
                }
            }
        } label: {
            AltKeyFace(height: 40) {
                HStack(spacing: 8) {
                    Image(systemName: "camera").font(.system(size: 16, weight: .medium))
                    Text("Snapshots").font(.system(size: 16, weight: .medium))
                }
            }
        }
        .accessibilityLabel("Mix snapshots")
    }
}

private struct MixGroupsPanel: View {
    @EnvironmentObject private var session: Session
    @PaletteWatch() private var paletteWatch: ColorPalette

    var body: some View {
        let groups = session.project.mixGroups
        VStack(alignment: .leading, spacing: 12) {
            Text("Groups").font(.system(size: 17, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary)
            if groups.isEmpty {
                Text("No groups yet. Select tracks, then open a strip's menu › Group › New Group.")
                    .font(.system(size: 13)).foregroundStyle(paletteWatch.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(groups) { g in MixGroupCard(group: g) }
                    }
                }
                Text("Hold ⌥ while moving a control to move that channel alone.")
                    .font(.system(size: 11)).foregroundStyle(paletteWatch.textSecondary)
            }
        }
        .padding(16)
        .frame(width: 440)
        .frame(maxHeight: 560)
        .smokedPopover(paletteWatch)
    }
}

private struct MixGroupCard: View {
    let group: MixGroup
    @EnvironmentObject private var session: Session
    @PaletteWatch() private var paletteWatch: ColorPalette
    @State private var name = ""
    @FocusState private var naming: Bool

    var body: some View {
        let members = group.members.filter { session.project.track($0) != nil }.count
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(TrackColor.allCases, id: \.self) { c in
                        Button { session.setMixGroupColor(group.id, c) } label: {
                            Label(c.rawValue.capitalized, systemImage: c == group.color ? "checkmark.circle.fill" : "circle.fill")
                        }
                    }
                } label: {
                    Circle().fill(group.color.color).frame(width: 16, height: 16)
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .accessibilityLabel("Group colour")
                TextField("Name", text: $name)
                    .font(.system(size: 15, weight: .medium))
                    .focused($naming)
                    .onSubmit { session.renameMixGroup(group.id, name) }
                    .onChange(of: naming) { focused in if !focused { session.renameMixGroup(group.id, name) } }
                Text(members == 1 ? "1 channel" : "\(members) channels")
                    .font(.system(size: 12)).foregroundStyle(paletteWatch.textSecondary).monospacedDigit()
                Button(role: .destructive) { session.deleteMixGroup(group.id) } label: {
                    Image(systemName: "trash").font(.system(size: 14)).frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(paletteWatch.textSecondary)
                .accessibilityLabel("Delete \(group.name)")
            }
            // What it links: one key each, lit when linked.
            HStack(spacing: 4) {
                ForEach(MixGroup.Link.allCases, id: \.self) { link in
                    let on = group.links(link)
                    Button { session.setMixGroupLink(group.id, link, !on) } label: {
                        Text(link == .arm ? "ARM" : link.title.uppercased())
                            .font(.system(size: 10, weight: .semibold)).kerning(0.6).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(on ? Hardware.onAccent : paletteWatch.textSecondary)
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? Hardware.accent : paletteWatch.control))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Link \(link.title)")
                    .accessibilityValue(on ? "On" : "Off")
                }
            }
            // The VCA: its switch, then (when on) its fader, readout and mute.
            HStack(spacing: 8) {
                Toggle("VCA", isOn: Binding(get: { group.vca }, set: { session.setMixGroupVCA(group.id, $0) }))
                    .toggleStyle(.switch).labelsHidden()
                Text("VCA").font(.system(size: 12, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary)
                if group.vca {
                    Slider(value: Binding(get: { group.vcaDecibels }, set: { session.setVCALevel(group.id, decibels: $0) }),
                           in: MixGroups.vcaFloor...MixGroups.vcaCeiling,
                           onEditingChanged: { began in
                               if began { session.beginGesture() } else { session.endGesture(label: "VCA") }
                           })
                        .tint(group.color.color)
                        .accessibilityLabel("\(group.name) VCA")
                    Text(group.vcaDecibels <= MixGroups.vcaFloor ? "-∞" : String(format: "%+.1f", group.vcaDecibels))
                        .font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(paletteWatch.textPrimary)
                        .frame(width: 46, alignment: .trailing)
                        .onTapGesture(count: 2) { session.beginGesture(); session.setVCALevel(group.id, decibels: 0); session.endGesture(label: "VCA") }
                    Button { session.setVCAMute(group.id, !group.vcaMute) } label: {
                        Text("M").font(.system(size: 12, weight: .bold))
                            .foregroundStyle(group.vcaMute ? Hardware.onAccent : paletteWatch.textSecondary)
                            .frame(width: 30, height: 28)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(group.vcaMute ? Analog.audioBlue : paletteWatch.control))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Mute \(group.name) VCA")
                } else {
                    Text("Scales the group after each fader").font(.system(size: 11)).foregroundStyle(paletteWatch.textSecondary)
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 30)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(paletteWatch.panelRaised))
        .overlay(alignment: .leading) { Rectangle().fill(group.color.color).frame(width: 3).padding(.vertical, 8) }
        .onAppear { name = group.name }
        .onChange(of: group.name) { n in if !naming { name = n } }
    }
}
