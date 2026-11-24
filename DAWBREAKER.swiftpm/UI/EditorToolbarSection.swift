// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™.
import SwiftUI
import UIKit

// MARK: - Folding toolbar sections, reordered by holding their header
//
// A tap on a section's header folds or unfolds its controls. Holding the header (0.3 s, finger
// or pointer) lifts the section; dragging sideways then moves it along the row 1:1 with the
// finger while the sections it passes slide over to make room. Let go and it glides into its
// new place; the order is kept per row (Model/ToolbarSectionOrder.swift). A quick swipe on the
// header, or a two-finger trackpad scroll, never lifts anything: the row still scrolls.

/// Independently collapsible toolbar group. The left arrow folds its controls;
/// the right arrow unfolds them, without changing any selected editing tool.
struct EditorToolbarSection<Content: View>: View {
    /// Outside a `ToolbarSectionStrip` only; in one, the fold is kept by `ToolbarSectionOrderStore`
    /// (so the row's wide, compact and scrolling layouts agree, and it outlives the app).
    @State private var localExpanded = true
    @ObservedObject private var store = ToolbarSectionOrderStore.shared
    /// Set by `ToolbarSectionStrip`: the header can be held and dragged (nil: a plain fold key).
    @Environment(\.toolbarSectionDrag) private var drag
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 4) {
            header
            if expanded { content }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var expanded: Bool { drag.map { store.isOpen($0.row, title) } ?? localExpanded }

    private func toggle() {
        withAnimation(.easeInOut(duration: 0.16)) {
            if let drag { store.toggleOpen(drag.row, title) } else { localExpanded.toggle() }
        }
    }

    private var face: some View {
        HStack(spacing: 4) {
            Image(systemName: expanded ? "chevron.left" : "chevron.right")
                .font(.system(size: 12, weight: .bold))
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(Hardware.textPrimary)
        .padding(.horizontal, 7)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.control))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var header: some View {
        if let drag {
            ToolbarSectionHeader(box: drag, id: title, onTap: toggle) { face }
                .accessibilityLabel((expanded ? "Fold " : "Expand ") + title + " tools")
                .accessibilityHint("Touch and hold, then drag sideways to move this section")
        } else {
            Button(action: toggle) { face }
                .buttonStyle(.plain)
                .accessibilityLabel((expanded ? "Fold " : "Expand ") + title + " tools")
        }
    }
}

// MARK: - The row

/// Lays out a row's sections in their kept order. `section` builds the section named `id`
/// (an `EditorToolbarSection` whose title is `id`).
struct ToolbarSectionStrip<Section: View>: View {
    let row: ToolbarRow
    let spacing: CGFloat
    let section: (String) -> Section
    @ObservedObject private var store = ToolbarSectionOrderStore.shared
    @StateObject private var box: ToolbarSectionDragBox

    init(_ row: ToolbarRow, spacing: CGFloat, @ViewBuilder section: @escaping (String) -> Section) {
        self.row = row
        self.spacing = spacing
        self.section = section
        _box = StateObject(wrappedValue: ToolbarSectionDragBox(row: row))
    }

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(store.order(row), id: \.self) { id in
                section(id)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: ToolbarSectionWidths.self, value: [id: Double(g.size.width)])
                    })
                    .modifier(ToolbarSectionSlide(box: box, id: id))
            }
        }
        .environment(\.toolbarSectionDrag, box)
        .onPreferenceChange(ToolbarSectionWidths.self) { w in box.widths = w }
        .onAppear { box.spacing = Double(spacing) }
        .onChange(of: spacing) { s in box.spacing = Double(s) }
    }
}

private struct ToolbarSectionWidths: PreferenceKey {
    static var defaultValue: [String: Double] = [:]
    static func reduce(value: inout [String: Double], nextValue: () -> [String: Double]) {
        value.merge(nextValue()) { _, new in new }
    }
}

// MARK: - The drag

/// Every row's order, read once and kept in UserDefaults (main thread only).
final class ToolbarSectionOrderStore: ObservableObject {
    static let shared = ToolbarSectionOrderStore()
    @Published private(set) var orders: [ToolbarRow: [String]] = [:]

    private init() {
        for row in ToolbarRow.allCases {
            let saved = UserDefaults.standard.stringArray(forKey: row.storageKey) ?? []
            orders[row] = ToolbarSectionOrder.merged(saved: saved, defaults: row.defaultSections)
        }
    }

    func order(_ row: ToolbarRow) -> [String] { orders[row] ?? row.defaultSections }

    /// Folded sections, "<row>/<section>"; every section starts open.
    @Published private(set) var folded: Set<String> = Set(UserDefaults.standard.stringArray(forKey: ToolbarSectionOrderStore.foldedKey) ?? [])
    private static let foldedKey = "DAWBREAKER.ToolbarSectionFolded"

    func isOpen(_ row: ToolbarRow, _ id: String) -> Bool { !folded.contains(row.rawValue + "/" + id) }

    func toggleOpen(_ row: ToolbarRow, _ id: String) {
        let k = row.rawValue + "/" + id
        if folded.contains(k) { folded.remove(k) } else { folded.insert(k) }
        UserDefaults.standard.set(folded.sorted(), forKey: Self.foldedKey)
    }

    func set(_ order: [String], for row: ToolbarRow) {
        let clean = ToolbarSectionOrder.merged(saved: order, defaults: row.defaultSections)
        guard clean != self.order(row) else { return }
        orders[row] = clean
        UserDefaults.standard.set(clean, forKey: row.storageKey)
    }
}

/// One row's drag in progress. Only the sections' slide modifiers watch it, so a finger move
/// redraws their offsets, never the controls inside the sections.
final class ToolbarSectionDragBox: ObservableObject {
    /// The section that is lifted or still gliding into place.
    @Published private(set) var lifted: String? = nil
    /// It is held up (bigger, shaded): from the hold landing until it is let go.
    @Published private(set) var raised = false
    /// The lifted section's offset: the finger's travel while held, then what is left of its glide.
    @Published private(set) var liftedOffset: Double = 0
    /// How far the sections it passed have slid over to make room.
    @Published private(set) var shifts: [String: Double] = [:]
    let row: ToolbarRow
    var spacing: Double = 0
    var widths: [String: Double] = [:]
    private var plan: TrackReorderPlan? = nil
    private var order: [String] = []
    private var travel: Double = 0

    init(row: ToolbarRow) { self.row = row }

    var isDragging: Bool { plan != nil }

    /// The hold has landed on `id`'s header. False when the row can't be measured yet.
    func begin(_ id: String) -> Bool {
        let order = ToolbarSectionOrderStore.shared.order(row)
        let lengths = widths.mapValues { $0 + spacing }
        guard let plan = ToolbarSectionOrder.plan(order: order, lengths: lengths, moving: id) else { return false }
        self.plan = plan
        self.order = order
        travel = 0
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { lifted = id; liftedOffset = 0; shifts = [:] }
        withAnimation(Self.lift) { raised = true }
        return true
    }

    /// The finger has travelled `dx` points sideways since the hold landed.
    func move(_ dx: Double) {
        guard let plan else { return }
        travel = dx
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { liftedOffset = ToolbarSectionOrder.rubberBand(plan, delta: dx) }
        var next = ToolbarSectionOrder.offsets(plan, order: order, delta: dx)
        if let id = lifted { next[id] = nil }
        if next != shifts { withAnimation(Self.makeRoom) { shifts = next } }
    }

    /// Let go (`commit`) or taken away: the section settles in its new place, or back where it was.
    func end(commit: Bool) {
        guard let plan else { return }
        self.plan = nil
        let drop = ToolbarSectionOrder.drop(plan, order: order, delta: travel)
        let moved = commit && drop.order != order
        if moved {
            // The new order and what is left of the glide land in the same frame: nothing jumps.
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) {
                ToolbarSectionOrderStore.shared.set(drop.order, for: row)
                shifts = [:]
                liftedOffset = drop.remainder
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } else {
            // Back where it was: the sections it passed slide home with it.
            withAnimation(Self.settle) { shifts = [:] }
        }
        // Next frame: the glide home starts from where it was let go.
        DispatchQueue.main.async {
            withAnimation(Self.settle) { self.liftedOffset = 0; self.raised = false }
        }
    }

    /// Sections making room: quick, no overshoot. The let-go glide: a spring with a touch of
    /// bounce (a drag applied force). Reduce Motion: plain short moves.
    static var makeRoom: Animation { Motion.reduced ? .easeOut(duration: 0.12) : .easeOut(duration: 0.2) }
    static var settle: Animation { Motion.reduced ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.82) }
    static var lift: Animation { Motion.reduced ? .easeOut(duration: 0.1) : .spring(response: 0.22, dampingFraction: 0.9) }
}

private struct ToolbarSectionDragKey: EnvironmentKey {
    static let defaultValue: ToolbarSectionDragBox? = nil
}

extension EnvironmentValues {
    var toolbarSectionDrag: ToolbarSectionDragBox? {
        get { self[ToolbarSectionDragKey.self] }
        set { self[ToolbarSectionDragKey.self] = newValue }
    }
}

/// A section sliding with a drag: the lifted one with the finger, the others making room.
private struct ToolbarSectionSlide: ViewModifier {
    @ObservedObject var box: ToolbarSectionDragBox
    let id: String

    func body(content: Content) -> some View {
        let isLifted = box.lifted == id
        let raised = isLifted && box.raised
        content
            .background {
                if raised {
                    RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)).blur(radius: 8).offset(y: 3)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(raised ? 1.04 : 1)
            .offset(x: CGFloat(isLifted ? box.liftedOffset : box.shifts[id] ?? 0))
            .zIndex(isLifted ? 30 : 0)
    }
}

/// The header: tap to fold (a plain button, as before); hold, then drag sideways to move the
/// section. The hold runs alongside the button; a press that lifted the section never folds it.
private struct ToolbarSectionHeader<Face: View>: View {
    @ObservedObject var box: ToolbarSectionDragBox
    let id: String
    let onTap: () -> Void
    @ViewBuilder let face: () -> Face
    @GestureState private var pressing = false
    @State private var held = false
    /// This press lifted the section: its release is not a tap.
    @State private var liftedThisPress = false

    var body: some View {
        Button {
            if liftedThisPress { liftedThisPress = false; return }
            onTap()
        } label: {
            face()
                // Pressed: a small give under the finger before the hold lands.
                .scaleEffect(pressing && !held ? 0.97 : 1)
                .animation(.easeOut(duration: 0.12), value: pressing)
        }
        .buttonStyle(.plain)
        .cursorZone(.grab)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.3, maximumDistance: 10)
                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
                .updating($pressing) { _, state, _ in state = true }
                .onChanged { value in
                    guard case .second(true, let drag) = value else { return }
                    if !held {
                        guard box.begin(id) else { return }
                        held = true
                        liftedThisPress = true
                        TrackReorderHold.begin()          // a scrolling row lets go of the finger
                        DAWMenuHold.suppressed = true      // no hold menu behind it opens mid-drag
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    }
                    if let drag { box.move(Double(drag.translation.width)) }
                }
                .onEnded { _ in finish(commit: true) }
        )
        .onChange(of: pressing) { on in
            // A new press starts clean; a touch taken away (a sheet, a second finger) never sends its end.
            if on { liftedThisPress = false } else if held { finish(commit: false) }
        }
        .onDisappear { if held { finish(commit: false) } }
    }

    private func finish(commit: Bool) {
        guard held else { return }
        held = false
        TrackReorderHold.end()
        DAWMenuHold.suppressed = false
        box.end(commit: commit)
    }
}
