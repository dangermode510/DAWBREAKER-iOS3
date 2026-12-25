// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Immersive window (Mix › Immersive Panner…, a strip's 3D puck)
//
// Left: the room from above. The front wall is at the top, the listener in the middle, the
// 7.1.4 speakers on the walls (tops drawn inset, as rings). Every channel that plays into the
// master is a dot in its track colour; the selected one shows its left and right sides (an
// Object channel's two objects, a Bed channel's spread), its size as a halo and its height as
// the dot's ring. Drag a dot to move that channel; drag empty floor to move the selected one.
// Right: the selected channel: Bed / Object, the six placement knobs (one undo step and LATCH
// automation per turn, like every knob), Reset. Below: monitoring (binaural with head tracking,
// stereo downmix, speakers), the 12 output meters and the loudness meter (−18 LUFS integrated
// and −1 dBTP are the streaming targets).

struct ImmersiveWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var app = AppSettings.shared

    private var channelID: UUID? { session.immersiveChannelID }
    private var placed: [Track] {
        let all = session.project.tracks + session.project.buses
        let feeds = session.project.immersiveMasterFeeds()
        return all.enumerated().compactMap { $0.offset < feeds.count && feeds[$0.offset] ? $0.element : nil }
    }

    var body: some View {
        PaletteModalCard(preferredWidth: 738) { bounds in
            let compact = bounds.contentWidth < 688
            VStack(alignment: .leading, spacing: bounds.short ? 6 : 14) {
                header(compact: compact)
                    .layoutPriority(1)
                ModalScrollBody {
                    VStack(alignment: .leading, spacing: 14) {
                        let roomSide = min(340, bounds.contentWidth,
                                           max(110, bounds.contentHeight - 70))
                        let axesWidth = min(330, bounds.contentWidth)
                        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 18)) :
                                               AnyLayout(HStackLayout(alignment: .top, spacing: 18))
                        layout {
                            ImmersiveRoomView(channels: placed, selected: channelID) { session.immersiveChannelID = $0 }
                                .frame(width: roomSide, height: roomSide)
                            channelControls(width: axesWidth).frame(width: axesWidth)
                        }
                        monitoring
                        ImmersiveMetersView(compact: compact)
                    }
                }
            }
        }
    }

    // MARK: Header

    private func header(compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 12) {
            Text("IMMERSIVE").font(Hardware.label(13)).kerning(2).foregroundStyle(Hardware.textPrimary)
            if !compact {
                Text("7.1.2 BED + OBJECTS").font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Hardware.textSecondary)
            }
            Spacer()
            let objects = session.project.immersiveObjectCount
            Text("OBJECTS \(objects) / \(ImmersiveChannels.maxObjects)")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(objects >= ImmersiveChannels.maxObjects ? Analog.recordRed : Hardware.textSecondary)
                .lineLimit(1)
                .accessibilityLabel("Objects \(objects) of \(ImmersiveChannels.maxObjects)")
            Menu {
                Button("Reset All 3D Positions") { session.resetAllImmersive() }
                Button("Turn Off Immersive Mix") { session.setImmersive(false) }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 18)).foregroundStyle(Hardware.textPrimary)
                    .frame(width: 40, height: 40).contentShape(Rectangle())
            }
            .accessibilityLabel("Immersive options")
            Button { session.immersiveWindowOpen = false } label: {
                Text("DONE").font(Hardware.label(12)).kerning(1.5).foregroundStyle(Hardware.accentInk)
                    .frame(width: 84, height: 36)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Hardware.accent))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
        }
    }

    // MARK: The selected channel

    @ViewBuilder private func channelControls(width: CGFloat) -> some View {
        if let id = channelID, let track = session.project.track(id), session.project.isImmersivePlaced(id) {
            let p = track.immersive
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Circle().fill(track.color.color).frame(width: 12, height: 12)
                    SettingsChoice(options: placed.map(\.id), selected: id,
                                   label: { session.project.track($0)?.name ?? "Channel" }) { session.immersiveChannelID = $0 }
                    Spacer()
                }
                SettingsSegments(options: ImmersiveRole.allCases.map(\.label), selected: p.role.label, width: width) { label in
                    if let r = ImmersiveRole.allCases.first(where: { $0.label == label }) { session.setImmersiveRole(id, r) }
                }
                Text(p.role == .object
                     ? "Two objects (its left and right sides) that keep their own position in the master."
                     : "Mixed into the 7.1.2 bed channels at this position.")
                    .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 110), spacing: 10)], spacing: 10) {
                    ForEach(ImmersiveAxis.allCases) { axis in knob(id, axis, p) }
                }
                Button { session.resetImmersivePlacement(id) } label: {
                    Text("RESET 3D POSITION").font(Hardware.label(11)).kerning(1).foregroundStyle(Hardware.textPrimary)
                        .frame(maxWidth: .infinity).frame(height: 34)
                        .neuRaised(Hardware.control, corner: 7, depth: 2)
                }
                .buttonStyle(.plain)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("No channel selected").font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                Text("Tap a dot in the room. Channels that feed a bus or a Summing Stack are placed with it.")
                    .font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func knob(_ id: UUID, _ axis: ImmersiveAxis, _ p: ImmersivePlacement) -> some View {
        VStack(spacing: 4) {
            ColorKnob(value: Binding(get: { ImmersiveKnobScale.normalized(axis, p.value(axis)) },
                                     set: { session.setImmersive(id, axis, ImmersiveKnobScale.value(axis, $0)) }),
                      color: paletteWatch.control, size: 46,
                      bipolar: axis == .x || axis == .y,
                      onBegin: { session.beginGesture() },
                      onEnd: { session.endGesture(label: axis.label.capitalized) },
                      defaultValue: ImmersiveKnobScale.normalized(axis, ImmersivePlacement().value(axis)),
                      name: axis.label.capitalized,
                      format: { axis.text(ImmersiveKnobScale.value(axis, $0)) })
            Text(ImmersiveKnobScale.title(axis)).font(.system(size: 11, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            Text(axis.text(p.value(axis))).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
        }
        .frame(width: 100)
    }

    // MARK: Monitoring

    private var monitoring: some View {
        let choice = app.immersiveMonitor
        let open = session.engine.openOutputChannels
        return VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    monitorChoice
                    Spacer(minLength: 0)
                    headControls
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) { monitorChoice }
                    HStack(spacing: 10) { headControls }
                }
            }
            if choice.outputCount > 2 && open < choice.outputCount {
                Text("This interface has \(open) outputs open; \(choice.rawValue) needs \(choice.outputCount). Speakers past output \(open) are silent.")
                    .font(.system(size: 11)).foregroundStyle(Analog.recordRed)
            } else if choice.outputCount > 2 {
                Text("Outputs 1-\(choice.outputCount): " + (choice.layout?.names.joined(separator: " ") ?? ""))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
            }
        }
    }

    @ViewBuilder private var monitorChoice: some View {
        Text("MONITOR").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
        SettingsChoice(options: ImmersiveMonitor.allCases, selected: app.immersiveMonitor, label: { $0.label }) { session.setImmersiveMonitor($0) }
    }

    @ViewBuilder private var headControls: some View {
        if app.immersiveMonitor == .binaural {
            Text("Head Tracking").font(.system(size: 14)).foregroundStyle(Hardware.textPrimary)
            SettingsSwitch(isOn: Binding(get: { app.immersiveHeadTracking }, set: { session.setHeadTracking($0) }))
            Button { session.recenterHead() } label: {
                Text("RECENTER").font(Hardware.label(11)).kerning(1).foregroundStyle(Hardware.textPrimary)
                    .frame(width: 92, height: 32)
                    .neuRaised(Hardware.control, corner: 7, depth: 2)
            }
            .buttonStyle(.plain)
            .disabled(!app.immersiveHeadTracking)
            .opacity(app.immersiveHeadTracking ? 1 : 0.45)
        }
    }

}

/// The project menu's Mix › Immersive: the project's switch and the panner window.
struct ImmersiveMenuItems: View {
    @EnvironmentObject var session: Session
    var body: some View {
        Menu("Mix") {
            Toggle("Immersive Mix (7.1.2 Bed + Objects)", isOn: Binding(get: { session.project.immersive.enabled },
                                                                         set: { session.setImmersive($0) }))
            Button("Immersive Panner…") { session.openImmersive() }
                .disabled(!session.project.immersive.enabled)
        }
    }
}

/// The placement knobs' 0…1 scale: linear for position, size and spread, and an audio taper for
/// the LFE send (0 = off, half-way −12 dB, full 0 dB). Pure, checked by the self-test.
enum ImmersiveKnobScale {
    static func normalized(_ axis: ImmersiveAxis, _ v: Double) -> Double {
        if axis == .lfe { return v <= -119.5 ? 0 : min(1, pow(10, v / 40)) }
        let r = axis.range
        return (v - r.lowerBound) / (r.upperBound - r.lowerBound)
    }
    static func value(_ axis: ImmersiveAxis, _ n: Double) -> Double {
        let n = min(max(n, 0), 1)
        if axis == .lfe { return n < 0.001 ? -120 : max(-120, 40 * log10(n)) }
        let r = axis.range
        return r.lowerBound + n * (r.upperBound - r.lowerBound)
    }
    static func title(_ axis: ImmersiveAxis) -> String {
        switch axis {
        case .x: return "LEFT / RIGHT"
        case .y: return "FRONT / BACK"
        case .z: return "HEIGHT"
        case .size: return "SIZE"
        case .spread: return "SPREAD"
        case .lfe: return "LFE"
        }
    }
}

// MARK: - The room

struct ImmersiveRoomView: View {
    /// A two-finger trackpad / mouse scroll passing over never moves a dot (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    let channels: [Track]
    let selected: UUID?
    let select: (UUID) -> Void
    @State private var dragging: UUID?

    private struct Speaker: Hashable { let name: String; let x: Double; let y: Double }
    /// Floor speakers (x, y) and tops; the LFE has no place.
    private static let floor = [Speaker(name: "L", x: -1, y: 1), Speaker(name: "C", x: 0, y: 1), Speaker(name: "R", x: 1, y: 1),
                                Speaker(name: "Ls", x: -1, y: 0), Speaker(name: "Rs", x: 1, y: 0),
                                Speaker(name: "Lrs", x: -1, y: -1), Speaker(name: "Rrs", x: 1, y: -1)]
    private static let tops = [Speaker(name: "Ltf", x: -1, y: 1), Speaker(name: "Rtf", x: 1, y: 1),
                               Speaker(name: "Ltr", x: -1, y: -1), Speaker(name: "Rtr", x: 1, y: -1)]
    private static let inset: CGFloat = 18

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let room = max(1, side - ImmersiveRoomView.inset * 2)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6).fill(paletteWatch.well)
                Rectangle().strokeBorder(paletteWatch.divider, lineWidth: 1)
                    .frame(width: room, height: room)
                    .offset(x: ImmersiveRoomView.inset, y: ImmersiveRoomView.inset)
                // The centre lines.
                Path { p in
                    p.move(to: point(0, 1, room)); p.addLine(to: point(0, -1, room))
                    p.move(to: point(-1, 0, room)); p.addLine(to: point(1, 0, room))
                }
                .stroke(paletteWatch.divider.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                ForEach(ImmersiveRoomView.floor, id: \.self) { s in
                    speaker(s.name, filled: true).position(point(s.x, s.y, room))
                }
                ForEach(ImmersiveRoomView.tops, id: \.self) { s in
                    speaker(s.name, filled: false).position(point(s.x * 0.62, s.y * 0.62, room))
                }
                Image(systemName: "person.fill").font(.system(size: 16)).foregroundStyle(Hardware.textSecondary)
                    .position(point(0, 0, room))
                Text("FRONT").font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                    .position(x: side / 2, y: 8)
                ForEach(channels.filter { $0.id != selected }, id: \.id) { t in
                    dot(t, room: room, selected: false)
                }
                if let id = selected, let t = channels.first(where: { $0.id == id }) {
                    dot(t, room: room, selected: true)
                }
            }
            .frame(width: side, height: side)
            .contentShape(Rectangle())
            // A room drag edits a channel, not the containing scroll view. The remainder
            // of the modal remains scrollable, and closing the modal ends its undo gesture.
            .highPriorityGesture(DragGesture(minimumDistance: 0)
                .onChanged { g in guard pressGate.admit(g.startLocation) else { return }; drag(g, room: room) }
                .onEnded { g in guard pressGate.end(g.startLocation) else { return }; endDrag() })
            .onDisappear { endDrag() }
            .clipped()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Room: drag a channel's dot to place it")
    }

    private func point(_ x: Double, _ y: Double, _ room: CGFloat) -> CGPoint {
        CGPoint(x: ImmersiveRoomView.inset + CGFloat((x + 1) / 2) * room,
                y: ImmersiveRoomView.inset + CGFloat((1 - y) / 2) * room)
    }

    private func roomValue(_ p: CGPoint, _ room: CGFloat) -> (Double, Double) {
        let x = Double((p.x - ImmersiveRoomView.inset) / room) * 2 - 1
        let y = 1 - Double((p.y - ImmersiveRoomView.inset) / room) * 2
        return (min(max(x, -1), 1), min(max(y, -1), 1))
    }

    private func speaker(_ name: String, filled: Bool) -> some View {
        VStack(spacing: 1) {
            Group {
                if filled { RoundedRectangle(cornerRadius: 2).fill(Hardware.textSecondary.opacity(0.6)) }
                else { Circle().strokeBorder(Hardware.textSecondary.opacity(0.7), lineWidth: 1.5) }
            }
            .frame(width: 10, height: 10)
            Text(name).font(.system(size: 8, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
        }
    }

    @ViewBuilder private func dot(_ t: Track, room: CGFloat, selected: Bool) -> some View {
        let p = t.immersive
        let color = t.color.color
        let diameter: CGFloat = selected ? 22 : 16
        // Height: the ring around the dot opens out from the dot (ear height) to twice its size (ceiling).
        let ring = diameter * CGFloat(1 + p.z)
        if selected {
            // Size: a halo over the room; spread: the two sides' line.
            if p.size > 0.01 {
                Circle().fill(color.opacity(0.14))
                    .frame(width: CGFloat(p.size) * room, height: CGFloat(p.size) * room)
                    .position(point(p.x, p.y, room))
            }
            if p.spread > 0.01 {
                Path { path in
                    path.move(to: point(p.leftX, p.y, room)); path.addLine(to: point(p.rightX, p.y, room))
                }
                .stroke(color.opacity(0.6), lineWidth: 2)
                side("L", color).position(point(p.leftX, p.y, room))
                side("R", color).position(point(p.rightX, p.y, room))
            }
        }
        ZStack {
            if p.z > 0.01 { Circle().strokeBorder(color.opacity(0.8), lineWidth: 1.5).frame(width: ring, height: ring) }
            if p.role == .object {
                RoundedRectangle(cornerRadius: 3).fill(color).frame(width: diameter, height: diameter)
            } else {
                Circle().fill(color).frame(width: diameter, height: diameter)
            }
            if selected { Circle().strokeBorder(Hardware.textPrimary, lineWidth: 2).frame(width: diameter + 6, height: diameter + 6) }
        }
        .position(point(p.x, p.y, room))
        if selected {
            Text(t.name).font(.system(size: 10, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                .frame(maxWidth: 120)
                .position(x: point(p.x, p.y, room).x, y: min(point(p.x, p.y, room).y + ring / 2 + 10, room + ImmersiveRoomView.inset * 2 - 8))
        }
    }

    private func side(_ label: String, _ color: Color) -> some View {
        Text(label).font(.system(size: 8, weight: .bold)).foregroundStyle(Hardware.accentInk)
            .frame(width: 14, height: 14)
            .background(Circle().fill(color.opacity(0.85)))
    }

    private func drag(_ g: DragGesture.Value, room: CGFloat) {
        if dragging == nil {
            // The nearest dot under the finger takes the drag; empty floor moves the selected channel.
            let hit = channels.map { t -> (UUID, CGFloat) in
                let c = point(t.immersive.x, t.immersive.y, room)
                return (t.id, hypot(c.x - g.startLocation.x, c.y - g.startLocation.y))
            }
            .filter { $0.1 < 22 }.min { $0.1 < $1.1 }?.0
            guard let id = hit ?? selected else { return }
            if id != selected { select(id) }
            dragging = id
            session.beginGesture()
            // A touch on a dot picks it up where it is; a touch on the floor sends the channel there.
            if hit != nil { return }
        }
        guard let id = dragging else { return }
        let (x, y) = roomValue(g.location, room)
        session.setImmersivePosition(id, x: x, y: y)
    }

    private func endDrag() {
        guard dragging != nil else { return }
        dragging = nil
        session.endGesture(label: "Move in 3D")
    }
}

// MARK: - Meters

/// The immersive master's 12 output meters (7.1.4 order) and its loudness, with RESET.
struct ImmersiveMetersView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    var compact = false

    var body: some View {
        ImmersiveMetersBody(box: clock.immersiveMeter, compact: compact)
            .onAppear { clock.immersiveMeter.watchers += 1; clock.wake() }
            .onDisappear { clock.immersiveMeter.watchers = max(0, clock.immersiveMeter.watchers - 1) }
    }
}

private struct ImmersiveMetersBody: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject var box: ImmersiveMeterBox
    let compact: Bool

    var body: some View {
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) :
                               AnyLayout(HStackLayout(alignment: .bottom, spacing: 18))
        layout {
            ScrollView(.horizontal) {
                HStack(alignment: .bottom, spacing: 5) {
                ForEach(0..<ImmersiveChannels.monitorCount, id: \.self) { c in
                    VStack(spacing: 3) {
                        LEDBar(decibels: box.decibels[c], segments: 16, width: 10)
                            .frame(height: 96)
                        Text(ImmersiveChannels.monitorNames[c]).font(.system(size: 9, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                    }
                    .frame(width: 22)
                }
                }
            }
            .frame(maxWidth: 320)
            .frame(height: 114)
            VStack(alignment: .leading, spacing: 6) {
                Text("LOUDNESS").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                HStack(spacing: 10) {
                    reading("M", box.momentary, unit: "LUFS")
                    reading("S", box.shortTerm, unit: "LUFS")
                }
                HStack(spacing: 10) {
                    reading("I", box.integrated, unit: "LUFS", target: ImmersiveLoudnessMeter.targetIntegrated, over: box.integrated > ImmersiveLoudnessMeter.targetIntegrated + 1)
                    reading("TP", box.truePeak, unit: "dBTP", target: ImmersiveLoudnessMeter.targetTruePeak, over: box.truePeak > ImmersiveLoudnessMeter.targetTruePeak)
                }
                HStack {
                    Text("Targets −18 LUFS · −1 dBTP").font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
                    Spacer()
                    Button { session.resetLoudness() } label: {
                        Text("RESET").font(Hardware.label(10)).kerning(1).foregroundStyle(Hardware.textPrimary)
                            .frame(width: 64, height: 28)
                            .neuRaised(Hardware.control, corner: 6, depth: 2)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func reading(_ name: String, _ v: Float, unit: String, target: Float? = nil, over: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(name).font(.system(size: 11, weight: .bold)).foregroundStyle(Hardware.textSecondary).frame(width: 20, alignment: .leading)
            ValueWindow(text: v <= -69.5 ? "—" : String(format: "%.1f", v), width: 54, color: over ? Analog.recordRed : Analog.cream)
            Text(unit).font(.system(size: 9, weight: .semibold)).foregroundStyle(Hardware.textSecondary).frame(width: 30, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name) \(v <= -69.5 ? "no reading" : String(format: "%.1f", v)) \(unit)" + (target.map { String(format: ", target %.0f", $0) } ?? ""))
    }
}

// MARK: - The strips' puck

/// A placed channel's pan control in an immersive project: the room from above at the pan knob's
/// size, the channel's dot in it (a square for an Object), and a tap opens the Immersive window on it.
struct ImmersivePuck: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @SessionRef private var session: Session
    let channelID: UUID
    @ObservedObject var live: ChannelLive
    var size: CGFloat = 34

    var body: some View {
        let p = live.immersive
        let dot = max(4, size * 0.2)
        let inner = size - dot - 4
        Button { session.openImmersive(channelID) } label: {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.18).fill(paletteWatch.well)
                RoundedRectangle(cornerRadius: size * 0.18).strokeBorder(paletteWatch.divider, lineWidth: 1)
                Group {
                    if p.role == .object { RoundedRectangle(cornerRadius: 1.5).fill(paletteWatch.accent) }
                    else { Circle().fill(paletteWatch.accent) }
                }
                .frame(width: dot * CGFloat(1 + 0.5 * p.z), height: dot * CGFloat(1 + 0.5 * p.z))
                .offset(x: CGFloat(p.x) * inner / 2, y: -CGFloat(p.y) * inner / 2)
            }
            .frame(width: size, height: size)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("3D position, \(p.role.label.lowercased()), \(ImmersiveAxis.x.text(p.x)) \(ImmersiveAxis.y.text(p.y)). Opens the Immersive panner")
    }
}
