// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import SwiftUI
import UIKit
import WebKit

// MARK: - An approved plug-in face in its plug-in window
//
// The face is drawn by its approved code, unchanged, in a web view (Model/PluginFaceBridge.swift,
// Resources/PluginFaces). This side feeds it the slot's input at 32 kHz once a frame, ties its
// controls to the plug-in's parameters (one undo step per touch), shows preset, automation and
// undo changes on it, and runs its power key and Dry / wet slider on the slot itself. What it
// drives is a `PluginFaceSource` (UI/PluginFaceSources.swift): a kit effect, PRISM EQ, DOWNSHIFT,
// RED CLIP or a MIDI FX.

extension PluginFaceDesigns {
    /// The faces open at 5 : 3 and then take any shape the window is dragged to: the face lays
    /// itself out again for the new width and height (dbface_host.js `size`).
    static let plate = WindowPlate(size: CGSize(width: 1000, height: 600), openWidth: 1000, anyShape: true)

    /// A stock Audio FX with an approved face.
    static func has(_ d: KitDefinition) -> Bool { d.kind == .audioEffect && has(name: d.name) }

    /// A built-in Audio FX or MIDI FX with an approved face (CONSOLE E keeps its hardware plate).
    static func has(_ d: StockDescriptor) -> Bool { d.kind == .audioEffect && has(name: d.displayName) }
    static func has(_ d: MidiProcessorDescriptor) -> Bool { has(name: d.displayName) }

    /// The page, read from the bundle once.
    static let bundledPage: String? = page { name in
        let b = Bundle.main
        guard let url = b.url(forResource: name, withExtension: "js")
                ?? b.url(forResource: name, withExtension: "js", subdirectory: "PluginFaces") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

struct PluginWebFace: View {
    @PaletteWatch() private var facePalette: ColorPalette
    @EnvironmentObject private var session: Session
    let name: String
    /// Makes what the face drives, once, when the face first shows.
    let make: @MainActor () -> PluginFaceSource

    init(_ name: String, make: @escaping @MainActor () -> PluginFaceSource) {
        self.name = name
        self.make = make
    }

    var body: some View {
        PluginWebFaceView(make: make, session: session, crayon: facePalette.crayon && name.uppercased() != "MS26", clearFrost: ShellTheme.isSpatial)
            .background(facePalette.crayon && name.uppercased() != "MS26" ? Color(red: 0.98, green: 0.93, blue: 0.84) : Color(red: 0.05, green: 0.07, blue: 0.10))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(name)
    }
}

/// A stock Audio FX on its approved face. A face with IMPORT AUDIO (MIRROR EQ, DUST, FINISHER)
/// opens the file picker from it and takes sounds dropped from the Library, as the plug-in's
/// own import does (UI/SampleImport.swift).
struct KitWebFace: View {
    let instance: KitInstance
    @State private var importing = false

    var body: some View {
        PluginWebFace(instance.definition.name) { [instance] in
            let s = KitFaceSource(instance)
            s.onImport = { importing = true }
            return s
        }
        .modifier(SampleImport(instance: instance, importing: $importing))
        .modifier(SampleDrop(instance: instance))
    }
}

private struct PluginWebFaceView: UIViewRepresentable {
    let make: @MainActor () -> PluginFaceSource
    let session: Session
    let crayon: Bool
    let clearFrost: Bool

    func makeCoordinator() -> PluginWebFaceLink { PluginWebFaceLink(source: make(), session: session) }
    func makeUIView(context: Context) -> PluginFaceHostView {
        context.coordinator.setCrayon(crayon)
        context.coordinator.setClearFrost(clearFrost)
        return PluginFaceHostView(context.coordinator.makeView())
    }
    func updateUIView(_ view: PluginFaceHostView, context: Context) { context.coordinator.setCrayon(crayon); context.coordinator.setClearFrost(clearFrost) }
    static func dismantleUIView(_ view: PluginFaceHostView, coordinator: PluginWebFaceLink) {
        view.stop()
        coordinator.stop()
    }
}

/// Holds a face's web view. A window moving into place (opening, the grid re-tiling, a drag)
/// changes size on every frame of the move; WebKit laying the page out again and the face
/// making a new canvas for each of those frames, in every open window at once, is far more work
/// than drawing. So the web view keeps the size it was last laid out at and is stretched over the
/// window until the size holds still (`PluginFaceResize`, Model/PluginWindowLayout.swift).
final class PluginFaceHostView: UIView {
    private let web: WKWebView
    private var gate = PluginFaceResize()
    private var wake: DispatchWorkItem?

    init(_ web: WKWebView) {
        self.web = web
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(web)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        take(gate.sized(bounds.size, now: CACurrentMediaTime()))
    }

    func stop() {
        wake?.cancel()
        wake = nil
    }

    private func take(_ step: PluginFaceResize.Step) {
        switch step {
        case .apply(let size):
            stop()
            web.transform = .identity
            web.frame = CGRect(origin: .zero, size: size)
            // The window may have moved on while this frame was laid out.
            if bounds.size != size { stretch() }
        case .stretch(let after):
            stretch()
            stop()
            let w = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.take(self.gate.step(now: CACurrentMediaTime()))
            }
            wake = w
            DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: w)
        case .none:
            // Back at the laid-out size (a move that returned): no stretch left over.
            stretch()
        }
    }

    /// The last layout drawn over the window's whole frame until the face is laid out again.
    private func stretch() {
        guard let laid = gate.laid, laid.width > 0, laid.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        let sx = bounds.width / laid.width, sy = bounds.height / laid.height
        web.bounds = CGRect(origin: .zero, size: laid)
        web.transform = sx == 1 && sy == 1 ? .identity : CGAffineTransform(scaleX: sx, y: sy)
        web.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }
}

/// The script handler holds its target weakly (the web view's controller keeps its handlers).
private final class PluginWebFaceRelay: NSObject, WKScriptMessageHandler {
    weak var target: PluginWebFaceLink?
    init(_ target: PluginWebFaceLink) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let web = message.webView else { return }
        target?.received(message.body, sender: web)
    }
}

@MainActor
final class PluginWebFaceLink: NSObject, WKNavigationDelegate {
    private var initialNavigation = true
    private var crayon = false
    private var clearFrost = false
    private var pageReady = false
    private let source: PluginFaceSource
    private weak var session: Session?
    private var web: WKWebView?
    private var link: CADisplayLink?
    private var input: StereoFieldRing?
    private var output: StereoFieldRing?
    private var mark = -1
    private var outputMark = -1
    private var resampler: PluginFaceResampler
    private var outputResampler: PluginFaceResampler
    private let scratch: UnsafeMutablePointer<Float>
    private var out: [Float] = []
    private var outputSamples: [Float] = []
    private var binding: PluginFaceBinding?
    private var lastSent: [String: Double] = [:]
    private var valuesDirty = true
    private var slotSent: (off: Bool, wet: Double)?
    private var compareSent: Bool?
    private var tempoSent = 0.0
    private var changes: AnyCancellable?
    /// Insta-Master's hand on a control (Model/Session+InstaMaster.swift): the face shows it.
    private var hand: AnyCancellable?
    private var feeding = false
    private var touching = false
    private var lastFrame: CFTimeInterval = 0
    private var idleCarry = 0.0
    private var tick = 0
    /// Display frames counted, and how many of them pass between two pieces of work
    /// (`PluginFacePace`: 1 front window, 2 next, 3 the rest, 0 covered).
    private var beat = 0
    private var pace = 1
    /// The face's sidechain menu (PULSE's and WIRETAP's SIDECHAIN, LOCKSTEP's KEY): its label, the
    /// channels it lists (nil = None) and what it last showed.
    private var keyLabel: String?
    private var keyChannels: [UUID?] = []
    private var keySent = ""
    /// What the face was last given from the song's extras, and its note line.
    private var extrasSent: [String: [Double]] = [:]
    private var noteSent: String?

    init(source: PluginFaceSource, session: Session) {
        self.source = source
        self.session = session
        resampler = PluginFaceResampler(from: source.faceRate)
        outputResampler = PluginFaceResampler(from: source.faceRate)
        scratch = .allocate(capacity: 2 * StereoFieldRing.capacity)
        scratch.initialize(repeating: 0, count: 2 * StereoFieldRing.capacity)
        super.init()
    }

    deinit { scratch.deallocate() }

    func makeView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(PluginWebFaceRelay(self), name: "dbface")
        let v = WKWebView(frame: .zero, configuration: config)
        v.isOpaque = false
        v.backgroundColor = .clear
        v.scrollView.backgroundColor = .clear
        v.scrollView.isScrollEnabled = false
        v.scrollView.bounces = false
        v.scrollView.contentInsetAdjustmentBehavior = .never
        v.allowsLinkPreview = false
        v.navigationDelegate = self
        web = v; initialNavigation = true
        if let page = PluginFaceDesigns.bundledPage { v.loadHTMLString(page, baseURL: nil) }
        return v
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Only this view's initial app-bundled load; subsequent navigations/iframes are blocked.
        let allow = webView === web && initialNavigation && navigationAction.targetFrame?.isMainFrame == true &&
            (navigationAction.request.url == nil || navigationAction.request.url?.absoluteString == "about:blank")
        if allow { initialNavigation = false }
        decisionHandler(allow ? .allow : .cancel)
    }

    func stop() {
        web?.navigationDelegate = nil
        link?.invalidate()
        link = nil
        changes = nil
        hand = nil
        if input != nil { source.faceTap?.close() }
        source.faceClosed()
        input = nil
        output = nil
        if touching { source.faceEnd(); touching = false }
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "dbface")
        web = nil
    }

    // MARK: Messages from the face

    func received(_ body: Any, sender: WKWebView) {
        guard sender === web, PluginFaceWire.valid(body), let m = body as? [String: Any], let t = m["t"] as? String else { return }
        switch t {
        case "ready":
            pageReady = true
            if crayon { run("__dbf.theme(true)") }
            if clearFrost { run("__dbf.clearFrost(true)") }
            run("__dbf.open(\(PluginFaceWire.expression(source.faceName)))")
        case "params":
            bind(PluginFaceControl.list(m["p"]))
        case "begin":
            touching = true
            source.faceBegin()
        case "end":
            touching = false
            source.faceEnd()
            valuesDirty = true
            // A touch on the page can leave the web view holding the keyboard: hand it back.
            web?.endEditing(true)
            PluginKeyboard.mayHaveTaken()
        case "set":
            guard let l = m["l"] as? String, let v = (m["v"] as? NSNumber)?.doubleValue,
                  let b = binding, let s = b.specs[l] else { return }
            let x = b.fromFace(s, v)
            lastSent[l] = b.toFace(s, x)
            source.faceSet(s, x)
        case "act":
            // A key on the face that does something once (RESET, PING, ANALYZE).
            guard let a = m["a"] as? String else { return }
            if let fields = m["v"] as? [String: Any] { source.faceAct(a, fields: fields) }
            else { source.faceAct(a, (m["v"] as? NSNumber)?.doubleValue ?? 0) }
        case "compare":
            guard let id = slotID, let session else { return }
            session.toggleCompareAB(instance: id)
            valuesDirty = true
            pushCompare(id, session)
        case "extras":
            // A line drawn or a pattern painted: saved inside the touch (one undo step).
            guard let x = m["x"] as? [String: Any] else { return }
            var keys: [String: [Double]] = [:]
            for (k, v) in x { if let a = v as? [NSNumber] { keys[k] = a.map(\.doubleValue) } }
            guard !keys.isEmpty else { return }
            for (k, v) in keys { extrasSent[k] = v }
            source.faceApplyExtras(keys)
        case "key":
            guard let i = (m["i"] as? NSNumber)?.intValue, keyChannels.indices.contains(i), let id = slotID, let session else { return }
            session.setSidechainSource(instance: id, keyChannels[i])
            keySent = ""
        case "state":
            // Only a touch changes a whole-state face; anything else is the face settling.
            guard touching, let e = m["e"] as? [String: Any] else { return }
            source.faceApply(e)
        case "wet":
            guard let v = (m["v"] as? NSNumber)?.doubleValue, let id = slotID else { return }
            slotSent?.wet = v
            session?.setDryWet(instance: id, v)
        case "off":
            guard let v = m["v"] as? Bool, let id = slotID, let session else { return }
            slotSent?.off = v
            for c in session.project.allChannels {
                if let f = c.rack.slot(withInstance: id) {
                    if f.slot.bypassed != v { session.setBypass(channelID: c.id, at: f.index, v) }
                    return
                }
                if let f = c.midiRack.slot(withInstance: id) {
                    if f.slot.bypassed != v { session.setMidiBypass(channelID: c.id, at: f.index, v) }
                    return
                }
            }
        default:
            break
        }
    }

    private func bind(_ controls: [PluginFaceControl]) {
        let b = PluginFaceBinding(controls, source.faceSpecs, pins: PluginFaceDesigns.pins(source.faceName))
        binding = b
        keyLabel = PluginFaceDesigns.sidechainMenu(source.faceName).flatMap { l in controls.contains { $0.label == l && $0.kind == "s" } ? l : nil }
        let ranges = b.ranges { [source] s in source.faceValue(s) }
        for (l, s) in b.specs { lastSent[l] = b.toFace(s, source.faceValue(s)) }
        run("__dbf.bind(\(PluginFaceWire.expression(ranges)))")
        if let state = source.faceState { run("__dbf.state(\(PluginFaceWire.expression(state)))") }
        pushExtras()
        changes = source.faceChanges.sink { [weak self] _ in self?.valuesDirty = true }
        hand = source.faceHand?.removeDuplicates().sink { [weak self] id in self?.pushHand(id) }
        if input == nil, let rings = source.faceTap?.open() {
            input = rings.input
            // SUPER SAMPLER compares the slot's actual input and output; both rings belong to
            // this one open, so stop() closes the tap only once.
            if source.faceName == "SUPER SAMPLER" { output = rings.output }
        }
        pushSlot()
        pushTempo()
        let l = CADisplayLink(target: self, selector: #selector(frame))
        // 60 a second at most: on a 120 Hz screen every face would otherwise feed its page and
        // redraw twice as often, CPU taken from the plug-ins playing.
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        l.add(to: .main, forMode: .common)
        link = l
    }

    // MARK: Each frame

    @objc private func frame(_ l: CADisplayLink) {
        // A face nobody can see (its window hidden, moved off screen or closed) does no work; the
        // sound it missed is skipped on its return (the feed takes only the newest).
        guard let web, web.window != nil, !web.isHidden, web.alpha > 0.01 else { lastFrame = 0; return }
        // Several open windows: the front face works every frame, the ones behind it less often,
        // and one wholly under another window not at all (Model/PluginWindowLayout.swift).
        if beat % 6 == 0 { pace = facePace() }
        beat += 1
        guard pace > 0 else { lastFrame = 0; return }
        guard beat % pace == 0 else { return }
        tick += 1
        if input != nil { feed() } else { idle(l.timestamp) }
        if !touching, valuesDirty || source.faceAutomated { pushValues() }
        if tick % 2 == 0, let js = source.faceLive(in: session) { run(js) }
        if tick % 6 == 0 {
            source.faceTick()
            pushSlot()
            pushTempo()
        }
    }

    /// The slot's new input, at 32 kHz, into the face's sound buffer.
    private func feed() {
        guard let input, !feeding else { return }
        let n = input.copyNew(since: &mark, into: scratch, maxPairs: StereoFieldRing.capacity)
        guard n > 0 else { return }
        out.removeAll(keepingCapacity: true)
        resampler.push(scratch, count: n, into: &out)
        guard !out.isEmpty else { return }
        var script = ""
        if let output {
            let count = output.copyNew(since: &outputMark, into: scratch, maxPairs: StereoFieldRing.capacity)
            if count > 0 {
                outputSamples.removeAll(keepingCapacity: true)
                outputResampler.push(scratch, count: count, into: &outputSamples)
                if !outputSamples.isEmpty {
                    script = "__dbf.output('\(PluginFaceWire.base64(outputSamples))');"
                }
            }
        }
        script += "__dbf.feed('\(PluginFaceWire.base64(out))')"
        feeding = true
        web?.evaluateJavaScript(script) { [weak self] _, _ in
            self?.feeding = false
        }
    }

    /// A MIDI FX has no sound: its face's clock moves on with real time.
    private func idle(_ now: CFTimeInterval) {
        defer { lastFrame = now }
        guard lastFrame > 0 else { return }
        idleCarry += min(max(now - lastFrame, 0), 0.1) * PluginFaceResampler.rate
        let n = Int(idleCarry)
        guard n > 0 else { return }
        idleCarry -= Double(n)
        run("__dbf.idle(\(n))")
    }

    /// Values that changed outside the face (presets, automation, undo, another control).
    private func pushValues() {
        valuesDirty = false
        if let state = source.faceState { run("__dbf.state(\(PluginFaceWire.expression(state)))") }
        pushExtras()
        guard let b = binding else { return }
        var changed: [String: Double] = [:]
        for (l, s) in b.specs {
            let v = b.toFace(s, source.faceValue(s))
            if lastSent[l] != v { lastSent[l] = v; changed[l] = v }
        }
        if !changed.isEmpty { run("__dbf.values(\(PluginFaceWire.expression(changed)))") }
    }

    /// The song's side of what the face draws (TIMEBOMB's lines, FRACTURE's patterns, PULSE's
    /// curves): only the keys that changed. And the face's note line.
    private func pushExtras() {
        if let x = source.faceExtras {
            let changed = x.filter { extrasSent[$0.key] != $0.value }
            if !changed.isEmpty {
                for (k, v) in changed { extrasSent[k] = v }
                run("__dbf.extras(\(PluginFaceWire.expression(changed)))")
            }
        }
        if let note = source.faceNote, note != noteSent {
            noteSent = note
            run("__dbf.note(\(PluginFaceWire.expression(note)))")
        }
    }

    /// The slot's power and Dry / wet, on the face's own power key and slider.
    private func pushSlot() {
        guard let id = slotID, let session else { return }
        pushCompare(id, session)
        var now: (off: Bool, wet: Double)?
        for c in session.project.allChannels {
            if let f = c.rack.slot(withInstance: id) { now = (f.slot.bypassed, f.slot.dryWet); break }
            if let f = c.midiRack.slot(withInstance: id) { now = (f.slot.bypassed, 1); break }
        }
        if let keyLabel { pushKeys(keyLabel, id, session) }
        guard let now else { return }
        if let s = slotSent, s.off == now.off, s.wet == now.wet { return }
        slotSent = now
        run("__dbf.slot(\(now.off),\(now.wet))")
    }

    /// The face's A/B lamp reflects the same bank as the plug-in window bar.
    private func pushCompare(_ id: UUID, _ session: Session) {
        let onB = session.pluginCompare[id]?.onB == true
        guard compareSent != onB else { return }
        compareSent = onB
        run("__dbf.compare(\(onB))")
    }

    /// The face's sidechain menu lists the song's tracks and auxes (None first) and shows the
    /// slot's key; picking one keys the slot from it (Session+Rack, one undo step).
    private func pushKeys(_ label: String, _ id: UUID, _ session: Session) {
        let choices = session.sidechainChoices(instance: id)
        let now = session.sidechainSource(instance: id)
        let names = ["None"] + choices.map(\.name)
        let index = now.flatMap { s in choices.firstIndex { $0.id == s } }.map { $0 + 1 } ?? 0
        let sent = names.joined(separator: "\n") + "|\(index)"
        guard sent != keySent else { return }
        keySent = sent
        keyChannels = [nil] + choices.map(\.id)
        run("__dbf.keys(\(PluginFaceWire.expression(label)),\(PluginFaceWire.expression(names)),\(index))")
    }

    /// The song's tempo, so the faces' beat-timed drawing keeps the song's time.
    private func pushTempo() {
        let t = ModuleClock.tempo
        guard t.isFinite, t > 0, t != tempoSent else { return }
        tempoSent = t
        run("__dbf.tempo(\(t))")
    }

    private var slotID: UUID? { session.flatMap { source.faceSlot(in: $0) } }

    private func facePace() -> Int {
        guard let session, let id = slotID else { return 1 }
        let order = session.shownPluginWindows
        guard order.count > 1 else { return 1 }
        var frames: [UUID: CGRect] = [:]
        for u in order { frames[u] = FloatingWindowFrames.frames[.plugin(u)] }
        return PluginFacePace.every(id, order: order, frames: frames)
    }

    /// The control Insta-Master's hand is on: the face turns to its page and section and marks it
    /// (`__dbf.hand`, Resources/PluginFaces/dbface_host.js); nil lets go.
    private func pushHand(_ id: String?) {
        guard let binding else { return }
        // Pushed first, so the face never shows the control turned before its value moves.
        pushValues()
        let label = id.flatMap { id in binding.specs.filter { $0.value.id.rawValue == id }.map(\.key).min() }
        let arg = label.map { PluginFaceWire.expression($0) } ?? "null"
        run("__dbf.hand(\(arg))")
    }

    func setCrayon(_ enabled: Bool) {
        let next = enabled && source.faceName.uppercased() != "MS26"
        guard crayon != next else { return }
        crayon = next
        if pageReady { run("__dbf.theme(\(next ? "true" : "false"))") }
    }

    func setClearFrost(_ enabled: Bool) {
        guard clearFrost != enabled else { return }
        clearFrost = enabled
        if pageReady { run("__dbf.clearFrost(\(enabled ? "true" : "false"))") }
    }

    private func run(_ js: String) { web?.evaluateJavaScript(js, completionHandler: nil) }
}
