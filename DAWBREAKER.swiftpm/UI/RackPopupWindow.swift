// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Efx Rack as its own floating window
//
// User: "remove the rack efx section and make the mixer window only have tracks and faders" /
// "make it a resizable popup window that you can drag, its own pop up window separate from the
// other windows". RACK / EFX RACK / MIDI FX on any strip opens it; it floats over everything,
// moves by its title bar, resizes from its bottom-right corner, ≡ fills the screen (tap again
// to bring it back), ✕ closes it. Where it sits and its size are remembered for the session.

struct RackPopupWindow: View {
    @EnvironmentObject var session: Session
    @State private var moveStart: CGPoint? = nil
    @State private var sizeStart: CGSize? = nil

    static let titleHeight: CGFloat = 34
    static let minimumSize = CGSize(width: 420, height: 300)

    var body: some View {
        GeometryReader { geo in
            if let open = session.openRackChannelID, let track = session.project.track(open) {
                let bounds = geo.size
                let full = session.rackFullScreen
                let size = full ? bounds : RackPopupWindow.clampedSize(session.rackWindowSize, in: bounds)
                let origin = full ? .zero : RackPopupWindow.clampedOrigin(session.rackWindowOrigin, size: size, in: bounds)
                VStack(spacing: 0) {
                    titleBar(track: track, bounds: bounds, size: size, origin: origin)
                    RackDrawerView(channelID: open)
                        .id(open)        // fresh drawer state per track; each track's chain is its own
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                }
                .frame(width: size.width, height: size.height)
                .background(Hardware.surround)
                .clipShape(RoundedRectangle(cornerRadius: full ? 0 : 8))
                .overlay(RoundedRectangle(cornerRadius: full ? 0 : 8).strokeBorder(Color.black, lineWidth: 1.5))
                .overlay(alignment: .bottomTrailing) {
                    if !full { resizeHandle(bounds: bounds, size: size, origin: origin) }
                }
                .shadow(color: .black.opacity(0.6), radius: 18, y: 8)
                .offset(x: origin.x, y: origin.y)
                .transition(.scale(scale: 0.96, anchor: .center).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.9), value: session.openRackChannelID)
        .animation(.easeInOut(duration: 0.2), value: session.rackFullScreen)
    }

    // MARK: Title bar: drag to move · ≡ full screen · ✕ close

    private func titleBar(track: Track, bounds: CGSize, size: CGSize, origin: CGPoint) -> some View {
        let full = session.rackFullScreen
        let count = session.rackSection == .midiEffect ? "MIDI FX \(track.midiRack.loadedCount)/\(MidiRack.slotCount)"
                                                         : "EFX RACK \(track.rack.loadedCount)/\(Rack.slotCount)"
        return HStack(spacing: 6) {
            Image(systemName: "rectangle.3.group").font(.system(size: 12, weight: .bold)).foregroundStyle(Hardware.amber)
                .padding(.leading, 12)
            Text("\(track.name) — \(count)").font(.system(size: 11, weight: .bold)).kerning(1).foregroundStyle(Color.white.opacity(0.85))
                .lineLimit(1)
            Spacer()
            Capsule().fill(Color.white.opacity(0.4)).frame(width: 60, height: 5)
            Spacer()
            Button { session.toggleRackFullScreen() } label: {
                VStack(spacing: 3) { Capsule().frame(width: 20, height: 2); Capsule().frame(width: 20, height: 2) }
                    .foregroundStyle(full ? Color.black.opacity(0.85) : Color.white.opacity(0.85))
                    .frame(width: 44, height: 24)
                    .background(RoundedRectangle(cornerRadius: 5).fill(full ? Hardware.capAmber : Color(red: 0.30, green: 0.31, blue: 0.34)))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(full ? Hardware.amber : Color.black.opacity(0.6), lineWidth: 1))
                    .contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(full ? "Exit full screen Efx Rack" : "Full screen Efx Rack")
            Button { session.closeRack() } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .heavy)).foregroundStyle(Color.white.opacity(0.9))
                    .frame(width: 52, height: 26)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color(red: 0.30, green: 0.31, blue: 0.34)))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.black.opacity(0.6), lineWidth: 1))
                    .contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .padding(.trailing, 6)
            .accessibilityLabel("Close Efx Rack")
        }
        .frame(height: RackPopupWindow.titleHeight)
        .background(LinearGradient(colors: [Color(red: 0.22, green: 0.23, blue: 0.25), Color(red: 0.12, green: 0.125, blue: 0.14)], startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .bottom) { Rectangle().fill(Color.black).frame(height: 1) }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { g in
                guard !full else { return }
                if moveStart == nil { moveStart = origin }
                let s = moveStart ?? origin
                session.rackWindowOrigin = RackPopupWindow.clampedOrigin(CGPoint(x: s.x + g.translation.width, y: s.y + g.translation.height), size: size, in: bounds)
            }
            .onEnded { _ in moveStart = nil })
        .onTapGesture(count: 2) { session.toggleRackFullScreen() }
    }

    // MARK: Corner grip: drag to resize

    private func resizeHandle(bounds: CGSize, size: CGSize, origin: CGPoint) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Color.black.opacity(0.001)
            Path { p in
                for k in 0..<3 {
                    let d = CGFloat(6 + k * 6)
                    p.move(to: CGPoint(x: 26 - d, y: 26)); p.addLine(to: CGPoint(x: 26, y: 26 - d))
                }
            }
            .stroke(Hardware.amber.opacity(0.85), lineWidth: 1.5)
            .frame(width: 26, height: 26)
            .padding(4)
        }
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { g in
                if sizeStart == nil { sizeStart = size }
                let s = sizeStart ?? size
                let room = CGSize(width: bounds.width - origin.x, height: bounds.height - origin.y)
                session.rackWindowSize = CGSize(width: min(room.width, max(RackPopupWindow.minimumSize.width, s.width + g.translation.width)),
                                                height: min(room.height, max(RackPopupWindow.minimumSize.height, s.height + g.translation.height)))
            }
            .onEnded { _ in sizeStart = nil })
        .accessibilityLabel("Resize Efx Rack")
    }

    // MARK: Keep it on screen

    static func clampedSize(_ s: CGSize, in bounds: CGSize) -> CGSize {
        CGSize(width: min(bounds.width, max(minimumSize.width, s.width)), height: min(bounds.height, max(minimumSize.height, s.height)))
    }

    /// The whole title bar stays reachable: the window never leaves the screen.
    static func clampedOrigin(_ o: CGPoint, size: CGSize, in bounds: CGSize) -> CGPoint {
        CGPoint(x: min(max(0, o.x), max(0, bounds.width - size.width)), y: min(max(0, o.y), max(0, bounds.height - size.height)))
    }
}
