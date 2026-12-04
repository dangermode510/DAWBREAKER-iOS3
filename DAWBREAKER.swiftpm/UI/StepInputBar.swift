// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Step Input's bar, its menu items and the Step Sequencer's cursor column
//
// The bar sits in its own row under the piano roll's header, or under the Step Sequencer's
// toolbar, only while Step Input is on and entering into that editor (Model/Session+StepInput.swift).
// Left to right, every readout in a fixed slot so nothing shifts as it counts: the lamp, where the
// notes go, the cursor, STEP size, BACK, REST, DELETE, then the keys' hint and OFF. Only the bar
// and the cursor column watch `StepInputBox`.

struct StepInputBar: View {
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @ObservedObject var box: StepInputBox
    @PaletteWatch() private var paletteWatch: ColorPalette

    static let height: CGFloat = 40

    var body: some View {
        PlayStateReader(clock.state) { st in
            let paused = !StepInput.entryOpen(playing: st.playing, recording: session.takeInProgress)
            HStack(spacing: 8) {
                lamp(paused: paused)
                Text(targetText).font(.system(size: 11, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                    .lineLimit(1).truncationMode(.tail).frame(width: 150, alignment: .leading)
                Text(positionText).font(.system(size: 13, weight: .semibold, design: .monospaced).monospacedDigit())
                    .foregroundStyle(paused ? Hardware.textSecondary : Hardware.textPrimary)
                    .lineLimit(1).frame(width: 96, alignment: .leading)
                    .accessibilityLabel("Entry cursor \(positionText)")
                Menu {
                    StepSizeMenuItems(box: box)
                } label: {
                    AltKeyFace(width: 78, height: 28) {
                        Text("STEP \(box.size.label)").font(.system(size: ShellType.floor, weight: .bold)).kerning(0.4).lineLimit(1).fixedSize()
                    }
                }
                .accessibilityLabel("Step size, \(box.size.label)")
                key("BACK", icon: "chevron.left", name: "Back one step") { session.stepInputMove(-1) }
                key("REST", icon: "chevron.right", name: "Skip a step") { session.stepInputMove(1) }
                key("DELETE", icon: "delete.left", name: "Take the last step back") {
                    if !session.stepInputDeleteLast() { session.flash("STEP INPUT · NOTHING TO TAKE BACK") }
                }
                Text(paused ? "STOP PLAYBACK TO ENTER STEPS" : "KEYS ENTER · → REST · ← BACK · DELETE TAKES BACK · PEDAL = REST")
                    .font(.system(size: ShellType.floor, weight: .medium)).kerning(0.3).foregroundStyle(Hardware.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                key("OFF", icon: "xmark", name: "Turn Step Input off") { session.setStepInput(false) }
            }
            .padding(.horizontal, 10)
        }
        .frame(height: Self.height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Hardware.surround)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
    }

    private func lamp(paused: Bool) -> some View {
        HStack(spacing: 6) {
            Circle().fill(Analog.recordRed.opacity(paused ? 0.3 : 1)).frame(width: 8, height: 8)
            Text("STEP INPUT").font(.system(size: ShellType.floor, weight: .heavy)).kerning(0.6).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1).fixedSize()
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(paused ? "Paused while playing" : "On")
    }

    private func key(_ title: String, icon: String, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            AltKeyFace(width: 62, height: 28) {
                HStack(spacing: 3) {
                    Image(systemName: icon).font(.system(size: 10, weight: .bold))
                    Text(title).font(.system(size: ShellType.floor, weight: .bold)).kerning(0.3).lineLimit(1).fixedSize()
                }
            }
        }
        .shellKeyPress()
        .accessibilityLabel(name)
    }

    private var targetText: String {
        switch box.target ?? session.currentStepTarget() {
        case .roll(let id)?:
            return "PIANO ROLL · " + (session.project.track(id)?.name ?? "—")
        case .sequencer(let main, let row)?:
            return (session.project.track(main)?.name ?? "SEQ") + " · " + (session.project.track(row)?.name ?? "—")
        case nil:
            return "—"
        }
    }

    private var positionText: String {
        switch box.target ?? session.currentStepTarget() {
        case .roll?:
            return StepInput.positionText(box.cursor.position, beatsPerBar: session.beatsPerBar)
        case .sequencer(let main, _)?:
            return StepInput.stepText(box.cursor.position, steps: session.project.track(main)?.sequencer?.steps ?? 16)
        case nil:
            return "—"
        }
    }
}

/// The step sizes, ticked on the one in use.
struct StepSizeMenuItems: View {
    @EnvironmentObject var session: Session
    @ObservedObject var box: StepInputBox

    var body: some View {
        ForEach(StepSize.allCases, id: \.self) { size in
            Button { session.setStepSize(size) } label: {
                if box.size == size { MenuCheckedLabel(size.label) } else { Text(size.label) }
            }
        }
    }
}

/// The Capture key's menu (two-finger tap, right-click, Ctrl-click): Step Recording on / off, its
/// step size, and Capture as Recording.
struct StepRecordingMenuItems: View {
    @EnvironmentObject var session: Session

    var body: some View {
        Button { session.toggleStepInput() } label: {
            if session.stepInputOn { MenuCheckedLabel("Step Recording") } else { Text("Step Recording") }
        }
        Menu("Step Size (\(session.stepInput.size.label))") { StepSizeMenuItems(box: session.stepInput) }
        Button("Overdub Capture into Selected Clip") { session.captureOverdub() }
            .disabled(session.takeInProgress || session.overdubDestination == nil)
        Button("Capture as Recording (Shift-R)") { session.captureRecording() }
    }
}

/// The Step Sequencer's entry cursor on a lane's keys: an outlined column on the step the next
/// key goes into. Watches the box and the grid's scroll only.
struct StepCursorColumn: View {
    @ObservedObject var box: StepInputBox
    @ObservedObject var scroll: BeatScroll
    let mainID: UUID
    let available: CGFloat

    var body: some View {
        let view = BeatViewport(available: available, scroll: scroll.x)
        if case .sequencer(let main, _)? = box.target, main == mainID {
            let i = Int((box.cursor.position + StepInput.eps).rounded(.down))
            let x = view.x(ofStep: i)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(Analog.recordRed, lineWidth: 2)
                .frame(width: max(4, view.keyWidth - 2))
                .offset(x: x + 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
