// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Folding, reorderable sections inside a menu panel
//
// A long context menu (the audio clip menu, UI/AudioClipMenu.swift) is drawn as sections. A tap
// on a section's header folds or opens it; a hold on the header (a finger, or a held click) then
// a drag lifts the whole section and moves it up or down, the others sliding aside under it.
// The order and the folds are kept on this iPad, per menu, so the menu opens the way it was left.
// The rules (merge, target, shift, drop) are pure: Model/MenuSectionOrder.swift.
//
// The hold is only for moving a section: no menu ever opens on a one-finger hold
// (Model/ContextMenuTouch.swift), and the hold-then-drag needs a real press, so a two-finger
// trackpad scroll over the panel scrolls it.

/// One section: its id (kept in the saved order), its header, its rows.
struct DAWMenuSection {
    let id: String
    let title: String
    var foldedByDefault = false
    let rows: AnyView

    init<Rows: View>(_ id: String, _ title: String, folded: Bool = false, @ViewBuilder rows: () -> Rows) {
        self.id = id
        self.title = title
        self.foldedByDefault = folded
        self.rows = AnyView(rows())
    }
}

/// Every menu's section order and folds, saved on this iPad (UserDefaults).
final class MenuSectionLayout: ObservableObject {
    static let shared = MenuSectionLayout()
    private let defaults = UserDefaults.standard

    @Published private(set) var orders: [String: [String]] = [:]
    @Published private(set) var folds: [String: [String: Bool]] = [:]

    private init() {
        orders = defaults.dictionary(forKey: "menuSections.order") as? [String: [String]] ?? [:]
        folds = defaults.dictionary(forKey: "menuSections.folded") as? [String: [String: Bool]] ?? [:]
    }

    func order(_ menu: String) -> [String] { orders[menu] ?? [] }

    func setOrder(_ order: [String], for menu: String) {
        orders[menu] = order
        defaults.set(orders, forKey: "menuSections.order")
    }

    func folded(_ menu: String, _ section: DAWMenuSection) -> Bool {
        folds[menu]?[section.id] ?? section.foldedByDefault
    }

    func setFolded(_ folded: Bool, menu: String, section: String) {
        folds[menu, default: [:]][section] = folded
        defaults.set(folds, forKey: "menuSections.folded")
    }
}

struct DAWMenuSections: View {
    /// The key the order and folds are saved under.
    let menu: String
    let sections: [DAWMenuSection]

    @ObservedObject private var layout = MenuSectionLayout.shared
    @PaletteWatch() private var palette: ColorPalette
    @State private var heights: [String: CGFloat] = [:]
    @State private var held: String? = nil
    @State private var heldDY: CGFloat = 0

    init(menu: String, sections: [DAWMenuSection]) {
        self.menu = menu
        self.sections = sections
    }

    private static let space = "DAWMenuSections"

    private var order: [String] {
        MenuSectionOrder.merged(saved: layout.order(menu), known: sections.map(\.id))
    }

    var body: some View {
        let order = self.order
        let byID = Dictionary(sections.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let shown = order.compactMap { byID[$0] }
        let from = held.flatMap { order.firstIndex(of: $0) }
        let heightList = shown.map { Double(heights[$0.id] ?? 0) }
        let to = from.map { MenuSectionOrder.target(from: $0, heights: heightList, dy: Double(heldDY)) }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, section in
                let isHeld = held == section.id
                let slide: CGFloat = {
                    guard let from, let to else { return 0 }
                    return CGFloat(MenuSectionOrder.shift(index: index, from: from, to: to, draggedHeight: heightList[from]))
                }()
                sectionView(section, order: order)
                    .background(GeometryReader { g in
                        Color.clear
                            .onAppear { heights[section.id] = g.size.height }
                            .onChange(of: g.size.height) { heights[section.id] = $0 }
                    })
                    .background(
                        RoundedRectangle(cornerRadius: DAWMenuLook.rowCorner, style: .continuous)
                            .fill(palette.control.opacity(isHeld ? 0.9 : 0))
                    )
                    // The held section follows the pointer 1:1; the ones it passes slide aside.
                    .offset(y: isHeld ? heldDY : slide)
                    .animation(isHeld ? nil : Motion.stackFold, value: slide)
                    .zIndex(isHeld ? 1 : 0)
            }
        }
        .coordinateSpace(name: Self.space)
    }

    @ViewBuilder private func sectionView(_ section: DAWMenuSection, order: [String]) -> some View {
        let folded = layout.folded(menu, section)
        VStack(alignment: .leading, spacing: 0) {
            header(section, folded: folded, order: order)
            if !folded {
                section.rows
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .clipped()
    }

    private func header(_ section: DAWMenuSection, folded: Bool, order: [String]) -> some View {
        HStack(spacing: 8) {
            Text(section.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.textSecondary)
            Spacer(minLength: 8)
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.textSecondary)
                .rotationEffect(.degrees(folded ? -90 : 0))
        }
        .padding(.horizontal, DAWMenuLook.rowInset)
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(Motion.animation(.folder, closing: !folded)) {
                layout.setFolded(!folded, menu: menu, section: section.id)
            }
        }
        .gesture(reorder(section, order: order))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(section.title)
        .accessibilityValue(folded ? "Folded" : "Open")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Folds or opens this section. Hold and drag to move it.")
        .accessibilityAction(named: "Move Up") { layout.setOrder(MenuSectionOrder.nudged(order, id: section.id, by: -1), for: menu) }
        .accessibilityAction(named: "Move Down") { layout.setOrder(MenuSectionOrder.nudged(order, id: section.id, by: 1), for: menu) }
    }

    /// Hold, then drag: the section lifts and follows; dropped where it was drawn.
    private func reorder(_ section: DAWMenuSection, order: [String]) -> some Gesture {
        LongPressGesture(minimumDuration: 0.25).sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space)))
            .onChanged { value in
                guard case .second(true, let drag) = value else { return }
                if held != section.id { held = section.id }
                heldDY = drag?.translation.height ?? 0
            }
            .onEnded { _ in
                guard held == section.id, let from = order.firstIndex(of: section.id) else { held = nil; heldDY = 0; return }
                let heightList = order.map { Double(heights[$0] ?? 0) }
                let to = MenuSectionOrder.target(from: from, heights: heightList, dy: Double(heldDY))
                // One change: the order lands and the held section settles into its place; the
                // others are already drawn where the new order puts them.
                withAnimation(Motion.stackFold) {
                    layout.setOrder(MenuSectionOrder.moved(order, from: from, to: to), for: menu)
                    held = nil
                    heldDY = 0
                }
            }
    }
}
