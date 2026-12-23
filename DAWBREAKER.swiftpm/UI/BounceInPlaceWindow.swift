// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - A region's menu › Bounce in Place…: the Bounce In Place window
//
// A floating window like Strip Silence (same glass, move and resize, remembered place:
// Session.bounceInPlaceFrame), never a sheet over the song. Its title bar holds Cancel, the
// title and Bounce, as one row. Below, in grouped rows: Name (the region's name + "_bip", picked
// so typing replaces it); Destination, Destination File, Source; the four Include switches;
// Normalize; Restore Defaults. Every choice is kept on this iPad for the next bounce. Nothing
// renders until Bounce (or Return); Cancel or ⌘W closes and changes nothing.
// Rules: Model/BounceInPlace.swift; the work: Model/Session+BounceInPlace.swift. Shorter than
// its rows, it scrolls them; nothing is cut off.

/// Draws the window while it is open; takes no touches outside the window itself.
struct BounceInPlaceLayer: View {
    @EnvironmentObject var session: Session

    var body: some View {
        GeometryReader { geo in
            if session.bounceInPlaceOpen && !session.popUpsHidden {
                BounceInPlaceWindow(session: session, bounds: geo.size)
                    .transition(.popUpWindow(edge: .trailing))
            }
        }
        .motion(.window, open: session.bounceInPlaceOpen)
        .motion(.window, open: !session.popUpsHidden)
    }
}

struct BounceInPlaceWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let session: Session
    let bounds: CGSize
    @FocusState private var naming: Bool
    /// Its own copies (the session publishes far more often than these change).
    @State private var s = BounceInPlaceSettings.defaults
    @State private var name = ""

    private typealias G = BounceInPlaceGeometry

    private var saved: CGRect {
        G.clamp(session.bounceInPlaceFrame ?? G.defaultFrame(in: bounds), in: bounds)
    }

    var body: some View {
        FloatingWindowFrame(frame: saved,
                            handles: WindowHandles(titleHeight: G.titleHeight, edge: G.edge, bottom: G.edge,
                                                   grip: .soft, name: "Bounce In Place"),
                            dragged: { G.dragged($0, handle: $1, by: $2, in: bounds) },
                            ended: { session.bounceInPlaceFrame = $0 }) { f, mover in
            window(f, mover)
        }
        .onAppear { s = session.bounceInPlaceSettings; name = session.bounceInPlaceName }
        .onChange(of: s) { session.setBounceInPlace($0) }
        .onChange(of: name) { if $0 != session.bounceInPlaceName { session.bounceInPlaceName = $0 } }
        .onChange(of: bounds) { _ in
            if let r = session.bounceInPlaceFrame {
                let c = G.clamp(r, in: bounds)
                if c != r { session.bounceInPlaceFrame = c }
            }
        }
    }

    private func window(_ f: CGRect, _ mover: WindowMover) -> some View {
        let corner: CGFloat = 14
        return VStack(spacing: 0) {
            titleBar(mover)
            ScrollView(.vertical) { rows }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipped().dawMenuClip().contentShape(Rectangle())
        }
        .frame(width: f.width, height: f.height)
        .windowBody(corner: corner)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Neu.rim(paletteWatch), lineWidth: 1).allowsHitTesting(false))
        .shieldsGestures()
        .floatingWindow(.window(.bounceInPlace))
        .windowShade(corner: corner, opacity: 0.5, radius: 18, y: 8)
    }

    // MARK: Title bar: Cancel · Bounce In Place · Bounce

    private func titleBar(_ mover: WindowMover) -> some View {
        ZStack {
            HStack(spacing: 8) {
                Text("Bounce In Place").font(.system(size: 16, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                HelpButton(window: "Bounce In Place")
            }
            .padding(.horizontal, 96)
            HStack(spacing: 0) {
                Button { session.cancelBounceInPlace() } label: {
                    Text("Cancel").font(.system(size: 16)).foregroundStyle(Hardware.accent)
                        .frame(minWidth: 72, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Close and change nothing")
                Spacer(minLength: 8)
                Button { bounce() } label: {
                    Text("Bounce").font(.system(size: 16, weight: .semibold)).foregroundStyle(Hardware.accent)
                        .frame(minWidth: 72, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                .accessibilityHint("Render the regions to audio with these settings, as one undo step")
            }
        }
        .padding(.horizontal, G.edge + 2)
        .frame(height: G.titleHeight)
        .background(NeuBar(fill: paletteWatch.panel))
        .contentShape(Rectangle())
        .gesture(mover.gesture(.move))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Bounce In Place window. Drag to move")
    }

    // MARK: The rows

    private var rows: some View {
        VStack(alignment: .leading, spacing: G.gap) {
            SettingsSection {
                SettingsRow(title: "Name", last: true) {
                    TextField("Name", text: $name)
                        .font(.system(size: 15)).foregroundStyle(Hardware.textPrimary)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.done)
                        .focused($naming)
                        .onSubmit { bounce() }
                        .frame(maxWidth: 280)
                        .accessibilityLabel("Name of the bounced audio")
                }
            }
            SettingsSection(footer: session.bounceInPlaceSummary(s)) {
                SettingsRow(title: "Destination") {
                    choice(BounceDestination.allCases, s.destination, \.label) { set(\.destination, $0) }
                }
                SettingsRow(title: "Destination File") {
                    choice(BounceFileMode.allCases, s.fileMode, \.label) { set(\.fileMode, $0) }
                }
                SettingsRow(title: "Source", last: true) {
                    choice(BounceSourceAction.allCases, s.source, \.label) { set(\.source, $0) }
                        .disabled(!s.sourceApplies)
                }
                .opacity(s.sourceApplies ? 1 : 0.45)
            }
            SettingsSection {
                toggle("Include Effect Plug-ins", \.includeEffects)
                toggle("Include Audio Tail in File", \.tailInFile)
                toggle("Include Audio Tail in Region", \.tailInRegion, enabled: s.tailInRegionApplies)
                toggle("Include Volume/Pan Automation", \.includeVolumePan, last: true)
            }
            SettingsSection {
                SettingsRow(title: "Normalize", last: true) {
                    choice(BounceNormalize.allCases, s.normalize, \.label) { set(\.normalize, $0) }
                }
            }
            SettingsSection {
                Button { s = .defaults } label: {
                    Text("Restore Defaults").font(.system(size: 15)).foregroundStyle(Hardware.ledRed)
                        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                        .padding(.horizontal, 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(s == .defaults)
                .opacity(s == .defaults ? 0.45 : 1)
                .accessibilityHint("Every choice back to its default; the name stays")
            }
        }
        .padding(.horizontal, G.edge)
        .padding(.vertical, G.gap)
        .onAppear { naming = true }
        // The prefilled name is picked, so typing replaces it.
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            guard naming, let field = note.object as? UITextField else { return }
            DispatchQueue.main.async { field.selectAll(nil) }
        }
    }

    /// The window's copies go to the session first, then the bounce runs.
    private func bounce() {
        session.bounceInPlaceName = name
        session.setBounceInPlace(s)
        session.confirmBounceInPlace()
    }

    private func choice<T: Hashable>(_ options: [T], _ selected: T, _ label: KeyPath<T, String>, pick: @escaping (T) -> Void) -> some View {
        SettingsChoice(options: options, selected: selected, label: { $0[keyPath: label] }, pick: pick)
    }

    private func toggle(_ title: String, _ key: WritableKeyPath<BounceInPlaceSettings, Bool>, enabled: Bool = true, last: Bool = false) -> some View {
        SettingsRow(title: title, last: last) {
            SettingsSwitch(isOn: $s[dynamicMember: key])
                .disabled(!enabled)
        }
        .opacity(enabled ? 1 : 0.45)
    }

    private func set<T>(_ key: WritableKeyPath<BounceInPlaceSettings, T>, _ value: T) {
        s[keyPath: key] = value
    }
}
