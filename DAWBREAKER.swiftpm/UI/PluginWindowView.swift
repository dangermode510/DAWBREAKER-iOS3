// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - A plug-in's own user interface (AUv3, built-in face or 500-series module)
//
// Shown in a floating plug-in window (UI/FloatingPluginWindows.swift, whose bar moves it) or
// full screen with its own title row (⤡ back to the window). An AUv3 extension provides a
// UIViewController. Audio keeps running while it is open or closed; the window only ever talks
// to the unit's parameters.

struct PluginWindowView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let instanceID: UUID
    enum Chrome { case floating, fullScreen }
    /// .floating: no title row (the window's bar has it), built-in faces scaled to fit.
    /// .fullScreen: the title row with ⤡ (back to its window) and ✕ CLOSE.
    var chrome: Chrome = .floating
    private var fullScreen: Bool { chrome == .fullScreen }
    @EnvironmentObject var session: Session

    /// The title row (name · maker · ⤢ · ‹ PLUG-INS): slim, so the plug-in's face gets the
    /// height. Its keys are 28 pt tall with a touch area 6 pt larger all round.
    static let headerHeight: CGFloat = 34
    static let keyHeight: CGFloat = 28

    var body: some View {
        let unit = session.engine.unit(for: instanceID)
        let stock = session.engine.stockInstance(for: instanceID)
        let module = session.project.allChannels.lazy.compactMap { $0.rack.slot(withInstance: instanceID)?.slot.descriptor }.first
        let midiModule = session.project.allChannels.lazy.compactMap { $0.midiRack.slot(withInstance: instanceID)?.slot.midiDescriptor }.first
        let stockName = session.stockDescriptor(for: instanceID)?.displayName ?? module?.displayName ?? midiModule?.displayName
        VStack(spacing: 0) {
            if fullScreen {
                fullScreenHeader(unit: unit, stockName: stockName, builtIn: stock != nil || module != nil || midiModule != nil)
            } else if stock == nil && module == nil && midiModule == nil, unit?.state != .ready {
                // The floating window's bar has no room for the AUv3's state: it shows here.
                HStack { Spacer(); PluginStateBadge(unit: unit) }.padding(6)
            }
            if session.hasNotesBarKey(instanceID) && session.showsTuneNotes(instanceID) {
                // The NOTES page of TUNE (Editors/TuneNoteEditorView.swift); FACE on the bar goes back.
                TuneNoteEditorView(instanceID: instanceID)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let stock {
                let plate = session.pluginPlate(instanceID)
                let ownsHeader = NativeFaces.ownsHeader(session.pluginWindowTitle(instanceID))
                    || QuickSamplerFace.ownsHeader(session.pluginWindowTitle(instanceID))
                let reference = NativeFaces.ownsHeader(session.pluginWindowTitle(instanceID))
                    ? NativeFaceEngine.suiteSize : CGSize(width: NativeFaceEngine.designWidth, height: 520)
                // Preserve every stock face and the existing uniform fit when not magnified.
                // For printed plates zoom retains the physical aspect ratio and separate knobs.
                FittedPluginFace(fit: !fullScreen && plate == nil, zoomReference: reference,
                                 aspect: plate.flatMap { $0.anyShape ? nil : $0.aspect },
                                 close: ownsHeader && !fullScreen ? { session.closePluginWindow(instanceID) } : nil) {
                    StockFaceHost(stock: stock).equatable()
                }
                .background(plate == nil ? Color.black : Color.clear)
            } else if let module {
                FittedPluginFace(fit: false) {
                    GeometryReader { g in
                        ModuleFace500(instanceID: instanceID, descriptor: module, approvedHeight: max(200, g.size.height - 24))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Hardware.panel)
                }
            } else if let midiModule {
                FittedPluginFace(fit: false, zoomReference: CGSize(width: NativeFaceEngine.designWidth, height: 520)) {
                    if NativeMidiFace.names.contains(midiModule.displayName) {
                        NativeMidiFXView(instanceID: instanceID, descriptor: midiModule)
                    } else {
                        PluginWebFace(midiModule.displayName) { MidiFaceSource(session: session, instanceID: instanceID, descriptor: midiModule) }
                    }
                }
            } else if let unit, unit.state == .ready {
                if session.showsGenericControls(instanceID) {
                    // No view of its own (or View › Controls): the host's generic controls.
                    GenericPluginControlsView(instanceID: instanceID, tint: session.pluginWindowKind(instanceID)?.tint ?? Hardware.capBlue)
                } else {
                    AUViewControllerHost(unit: unit, noView: { session.auv3HasNoView(instanceID) }).equatable()
                        .background(Color.black)
                }
            } else {
                VStack(spacing: 8) {
                    Spacer()
                    Text(unit?.state.label ?? "NOT LOADED").font(Hardware.label(12)).foregroundStyle(Hardware.amberInk)
                    Text("The plug-in's window opens once it reports READY.").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }
        }
        // Spatial: nothing behind the face, so the window's frosted glass shows through.
        .background(paletteWatch.spatial ? Color.clear : paletteWatch.canvas)
        // An export plays this plug-in: its face waits under a veil (its title row still closes it).
        .overlay {
            if session.renderJob?.background == true {
                VStack(spacing: 0) {
                    Color.clear.frame(height: fullScreen ? Self.headerHeight : 0).allowsHitTesting(false)
                    ExportWaitVeil(text: "PLUG-IN CONTROLS COME BACK WHEN THE EXPORT IS DONE")
                }
                .transition(.opacity)
            }
        }
    }

    private func fullScreenHeader(unit: AUv3Unit?, stockName: String?, builtIn: Bool) -> some View {
        GeometryReader { g in
            let compact = g.size.width < 920
            HStack(spacing: 6) {
                if compact {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            headerName(unit: unit, stockName: stockName, builtIn: builtIn)
                            headerControls(unit: unit, builtIn: builtIn)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(height: Self.headerHeight)
                    }
                } else {
                    headerName(unit: unit, stockName: stockName, builtIn: builtIn)
                    Spacer(minLength: 0)
                    headerControls(unit: unit, builtIn: builtIn)
                }
                headerEnd(compact: compact)
            }
            .padding(.horizontal, 12)
            .frame(height: Self.headerHeight)
        }
        .frame(height: Self.headerHeight)
        .background(Hardware.panel)
    }

    @ViewBuilder private func headerName(unit: AUv3Unit?, stockName: String?, builtIn: Bool) -> some View {
        Text(stockName ?? unit?.component.name ?? "PLUG-IN").font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(Hardware.textPrimary).kerning(1)
        EngravedLabel(text: builtIn ? "DANGER AUDIO · BUILT IN" : (unit?.component.manufacturerName.uppercased() ?? ""), size: 9, color: Hardware.textSecondary)
    }

    @ViewBuilder private func headerControls(unit: AUv3Unit?, builtIn: Bool) -> some View {
        if !builtIn { PluginStateBadge(unit: unit) }
        if unit?.state == .ready && !session.auv3WithoutView.contains(instanceID) {
            // The View: the plug-in's own Editor or the host's generic Controls.
            let controls = session.pluginControlsView.contains(instanceID)
            Button { session.togglePluginControlsView(instanceID) } label: {
                HStack(spacing: 5) {
                    Image(systemName: controls ? "rectangle.on.rectangle" : "slider.vertical.3").font(.system(size: 11, weight: .heavy))
                    Text(controls ? "EDITOR" : "CONTROLS").font(Hardware.label(11))
                }
                .foregroundStyle(Hardware.textPrimary)
                .frame(width: 112, height: Self.keyHeight)
                .background(PaletteRaised(corner: 4))
                .contentShape(Rectangle().inset(by: -6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(controls ? "Show the plug-in's own view" : "Show every parameter as controls")
        }
        if let kind = session.pluginWindowKind(instanceID) {
            PluginPowerKey(instanceID: instanceID, tint: kind.tint, height: Self.keyHeight)
            PluginCompareKey(instanceID: instanceID, tint: kind.tint, height: Self.keyHeight)
        }
        if session.hasNotesBarKey(instanceID) {
            let notes = session.showsTuneNotes(instanceID)
            Button { session.toggleTuneNotes(instanceID) } label: {
                HStack(spacing: 5) {
                    Image(systemName: notes ? "slider.vertical.3" : "pianokeys").font(.system(size: 11, weight: .heavy))
                    Text(notes ? "FACE" : "NOTES").font(Hardware.label(11))
                }
                .foregroundStyle(Hardware.textPrimary)
                .frame(width: 92, height: Self.keyHeight)
                .background(PaletteRaised(corner: 4))
                .contentShape(Rectangle().inset(by: -6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(notes ? "Show the plug-in's face" : "Show the notes of this track's recordings")
            if session.isTune(instanceID) { TuneLatencyMenu(instanceID: instanceID) }
        }
    }

    @ViewBuilder private func headerEnd(compact: Bool) -> some View {
        Button { session.togglePluginWindowFullScreen() } label: {
            Image(systemName: fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(Hardware.textPrimary)
                .frame(width: 44, height: Self.keyHeight)
                .background(PaletteRaised(corner: 4))
                .contentShape(Rectangle().inset(by: -6))      // slim key, finger-sized touch
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fullScreen ? "Back to the plug-in window" : "Full screen")
        Button { session.closePluginWindow(instanceID) } label: {
            HStack(spacing: 6) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .heavy))
                if !compact { Text("CLOSE").font(Hardware.label(11)) }
            }
            .foregroundStyle(Hardware.accentInk)
            .frame(width: compact ? 44 : 100, height: Self.keyHeight)
            .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.accent))
            .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close this plug-in window")
    }

}

/// Over a plug-in's face while an export renders it: the face shows dimmed and takes no touches,
/// so nothing turned now lands part way through the file (Engine/RenderHold.swift).
struct ExportWaitVeil: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let text: String
    var body: some View {
        ZStack {
            paletteWatch.canvas.opacity(0.8)
            Text(text).font(Hardware.label(11)).kerning(1.2).multilineTextAlignment(.center)
                .foregroundStyle(Hardware.textPrimary).padding(16)
        }
        .contentShape(Rectangle())
        .onTapGesture {}
        .accessibilityElement(children: .combine)
    }
}

/// A stock plug-in's face, cut off from the window around it: the window watches the whole
/// session (its bar, its title), and every session change re-ran every open face's body with
/// it, one window or sixteen. The face watches its own controls and meters, so it still follows
/// every change of its own; only another instance (a swap in the slot) builds a new face.
private struct StockFaceHost: View, Equatable {
    let stock: StockInstance

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.stock === rhs.stock }

    /// Keyed by the instance: when the slot's plug-in is made again (a sample-rate change, its
    /// track's plug-ins unloaded and loaded), the face's own state (meter polls, scopes) is made
    /// for the new instance rather than kept on the old one, which no longer plays.
    var body: some View { stock.makeFace().pluginFace().id(ObjectIdentifier(stock)) }
}

/// A built-in face laid out at its design size, fitted without distortion by default.
/// When a tile is too small for accurate control, magnify to native-sized controls and
/// page the viewport using explicit keys. Unlike a nested ScrollView, this does not take a
/// knob drag or a graph gesture away from the plug-in.
struct FittedPluginFace<Face: View>: View {
    var fit = true
    var zoomReference = PluginWindowLayout.faceReference
    var aspect: CGFloat? = nil
    var close: (() -> Void)? = nil
    @ViewBuilder let face: () -> Face
    @State private var magnified = false
    @State private var x: CGFloat = 0
    @State private var y: CGFloat = 0

    var body: some View {
        GeometryReader { outer in
            let compact = PluginWindowLayout.needsFaceMagnifier(outer.size)
            let zoom = compact && magnified
            VStack(spacing: 0) {
                if compact {
                    // Fixed control rail: no header is lost while a large face is panned.
                    GeometryReader { rail in
                        let content = PluginWindowLayout.magnifiedFaceSize(reference: zoomReference, viewport: CGSize(width: outer.size.width, height: max(1, outer.size.height - 44)), aspect: aspect)
                        let v = CGSize(width: outer.size.width, height: max(1, outer.size.height - 44))
                        let directClose = close != nil && (!zoom || rail.size.width >= 264)
                        HStack(spacing: 0) {
                            if zoom && close != nil && !directClose {
                                // On the narrowest self-header plate, keep the five navigation
                                // keys at 44 points and put Close in the Fit menu.
                                Menu {
                                    Button("Fit entire face") { magnified = false }
                                    Button("Close plug-in", role: .cancel) { close?() }
                                } label: {
                                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                                        .frame(width: 44, height: 44).contentShape(Rectangle())
                                }
                                .accessibilityLabel("Face viewport options")
                            } else {
                                viewportKey(zoom ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                                            zoom ? "Fit entire face" : "Magnify plug-in controls",
                                            enabled: true) {
                                    if !zoom { x = 0; y = 0 }
                                    magnified.toggle()
                                }
                            }
                            if zoom {
                                viewportKey("chevron.left", "Pan face left", enabled: x > 0 && content.width > v.width) {
                                    x = PluginWindowLayout.facePage(x, direction: -1, viewport: v.width, content: content.width)
                                }
                                viewportKey("chevron.right", "Pan face right", enabled: x < 1 && content.width > v.width) {
                                    x = PluginWindowLayout.facePage(x, direction: 1, viewport: v.width, content: content.width)
                                }
                                viewportKey("chevron.up", "Pan face up", enabled: y > 0 && content.height > v.height) {
                                    y = PluginWindowLayout.facePage(y, direction: -1, viewport: v.height, content: content.height)
                                }
                                viewportKey("chevron.down", "Pan face down", enabled: y < 1 && content.height > v.height) {
                                    y = PluginWindowLayout.facePage(y, direction: 1, viewport: v.height, content: content.height)
                                }
                            } else {
                                Text("Actual-size controls").font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Hardware.textSecondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if directClose {
                                viewportKey("xmark", "Close plug-in window", enabled: true) { close?() }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(height: 44)
                    .background(Hardware.panel)
                }
                GeometryReader { g in
                    let v = g.size
                    let scale = zoom || !fit ? 1 : PluginWindowLayout.faceScale(for: v)
                    let natural = CGSize(width: v.width / scale, height: v.height / scale)
                    let plateWidth = aspect.map { min(natural.width, natural.height * $0) }
                    let fitted = plateWidth.flatMap { w in aspect.map { CGSize(width: w, height: w / $0) } } ?? natural
                    let size = zoom ? PluginWindowLayout.magnifiedFaceSize(reference: zoomReference, viewport: v, aspect: aspect) : fitted
                    face()
                        .frame(width: size.width, height: size.height)
                        .scaleEffect(scale, anchor: .topLeading)
                        .offset(x: zoom ? -max(0, size.width - v.width) * x : 0,
                                y: zoom ? -max(0, size.height - v.height) * y : 0)
                        .frame(width: v.width, height: v.height, alignment: !zoom && aspect != nil ? .center : .topLeading)
                        .clipped()
                }
            }
            .onChange(of: compact) { isCompact in
                if !isCompact { magnified = false; x = 0; y = 0 }
            }
        }
        .clipped()
    }

    private func viewportKey(_ icon: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Hardware.textPrimary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// Holds a plug-in's own view. A plug-in that animates its view (meters, scopes) can change its
/// preferred size or ask for layout every frame; passed up, that re-laid out the SwiftUI window
/// around it each frame, which can hold half a core of the main thread while it plays. Here it
/// stops: size changes from the plug-in are ignored, and its view simply fills the box.
/// It also watches touches on the plug-in's view: the view runs in the plug-in's own process,
/// and a press there (a preset menu) can take the hardware keyboard away from the app without
/// the app's key host ever losing first responder. When the press ends, the key host takes the
/// keyboard back (PluginKeyboard).
private final class AUViewContainer: UIViewController {
    private let touchWatch = PluginTouchWatch(target: nil, action: nil)
    weak var unit: AUv3Unit?

    /// The focus engine never searches inside the plug-in's view (AUFocusFence).
    override func loadView() { view = AUFocusFence() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addGestureRecognizer(touchWatch)
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        unit?.viewShowing = true
        PluginKeyboard.viewsShowing += 1
        PluginKeyboard.viewArrived()
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        unit?.viewShowing = false
        PluginKeyboard.viewsShowing = max(0, PluginKeyboard.viewsShowing - 1)
    }
    override func preferredContentSizeDidChange(forChildContentContainer container: UIContentContainer) {}
    override func systemLayoutFittingSizeDidChange(forChildContentContainer container: UIContentContainer) {}
}

/// The box a plug-in's own view sits in, closed to the keyboard focus engine. The view is a
/// window onto the plug-in's process; while it is still connecting (the first moments after a
/// plug-in is added or its window opens) the focus map UIKit builds on a focus update can reach a
/// half-made focus guide inside it, and UIKit then stops the app (build 101 crash report: abort
/// in _UIFocusContainerGuideFallbackItemsContainer under UIFocusSystem.updateFocusIfNeeded).
/// The app moves through its windows with its own keys, so nothing in here is ever focused.
private final class AUFocusFence: UIView {
    override var canBecomeFocused: Bool { false }
    override func focusItems(in rect: CGRect) -> [UIFocusItem] { [] }
}

/// Sees every touch on a plug-in's view without taking it: never recognizes, never delays or
/// cancels the plug-in's own touches. When a press ends, the keyboard is asked back.
private final class PluginTouchWatch: UIGestureRecognizer, UIGestureRecognizerDelegate {
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finish() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finish() }
    private func finish() {
        state = .failed
        PluginKeyboard.mayHaveTaken()
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

private struct AUViewControllerHost: UIViewControllerRepresentable, Equatable {
    let unit: AUv3Unit
    /// The plug-in has no view: the window shows the generic controls instead.
    let noView: () -> Void

    // The embedded third-party UIViewController animates itself. Ordinary DAW session
    // updates must not repeatedly update its SwiftUI wrapper or relayout its contents.
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.unit === rhs.unit }

    func makeUIViewController(context: Context) -> UIViewController {
        let container = AUViewContainer()
        container.unit = unit
        container.view.backgroundColor = .black
        // Third-party AUv3 content keeps its native presentation: stop the app's palette
        // accent (window tint) from reaching the extension's own controls.
        container.view.tintColor = .systemBlue
        let placeholder = UILabel()
        placeholder.text = "Loading plug-in view…"
        placeholder.textColor = .lightGray
        placeholder.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.centerXAnchor.constraint(equalTo: container.view.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: container.view.centerYAnchor)
        ])
        unit.requestViewController { vc in
            guard let vc else {
                placeholder.text = "This plug-in has no view of its own."
                noView()
                return
            }
            placeholder.removeFromSuperview()
            if vc.parent != nil {          // still in the window being closed: take it over
                vc.willMove(toParent: nil); vc.view.removeFromSuperview(); vc.removeFromParent()
            }
            container.addChild(vc)
            // Sized by frame, not constraints: the plug-in's own view (another process, often
            // animating) then never reaches the window's layout (see AUViewContainer).
            vc.view.translatesAutoresizingMaskIntoConstraints = true
            vc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            vc.view.frame = container.view.bounds
            container.view.addSubview(vc.view)
            vc.didMove(toParent: container)
            PluginKeyboard.viewArrived()
        }
        return container
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    /// The window decides the size; the plug-in's view is never asked for one.
    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: UIViewController, context: Context) -> CGSize? {
        guard let w = proposal.width, let h = proposal.height, w.isFinite, h.isFinite else { return nil }
        return CGSize(width: w, height: h)
    }

    /// Hand the plug-in's view back when this window goes (dock ⇄ full screen), so the next
    /// window can show it: an AUv3's view controller can only live in one place.
    static func dismantleUIViewController(_ container: UIViewController, coordinator: ()) {
        for child in container.children {
            child.willMove(toParent: nil)
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
    }
}
