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
// undo changes on it, and runs its power key and Dry / wet slider on the slot itself.

extension PluginFaceDesigns {
    /// The faces' fixed canvas: the window keeps its 5 : 3 shape and the face fills it.
    static let plate = WindowPlate(size: CGSize(width: 1000, height: 600), openWidth: 1000)

    /// A stock Audio FX with an approved face.
    static func has(_ d: KitDefinition) -> Bool { d.kind == .audioEffect && has(name: d.name) }

    /// The page, read from the bundle once.
    static let bundledPage: String? = page { name in
        let b = Bundle.main
        guard let url = b.url(forResource: name, withExtension: "js")
                ?? b.url(forResource: name, withExtension: "js", subdirectory: "PluginFaces") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

struct PluginWebFace: View {
    @EnvironmentObject private var session: Session
    let instance: KitInstance

    var body: some View {
        PluginWebFaceView(instance: instance, session: session)
            .background(Color(red: 0.05, green: 0.07, blue: 0.10))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(instance.definition.name)
    }
}

private struct PluginWebFaceView: UIViewRepresentable {
    let instance: KitInstance
    let session: Session

    func makeCoordinator() -> PluginWebFaceLink { PluginWebFaceLink(instance: instance, session: session) }
    func makeUIView(context: Context) -> WKWebView { context.coordinator.makeView() }
    func updateUIView(_ view: WKWebView, context: Context) {}
    static func dismantleUIView(_ view: WKWebView, coordinator: PluginWebFaceLink) { coordinator.stop() }
}

/// The script handler holds its target weakly (the web view's controller keeps its handlers).
private final class PluginWebFaceRelay: NSObject, WKScriptMessageHandler {
    weak var target: PluginWebFaceLink?
    init(_ target: PluginWebFaceLink) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.received(message.body)
    }
}

@MainActor
final class PluginWebFaceLink: NSObject {
    private let instance: KitInstance
    private weak var session: Session?
    private var web: WKWebView?
    private var link: CADisplayLink?
    private var rings: KitFaceTap.Rings?
    private var mark = -1
    private var resampler: PluginFaceResampler
    private let scratch: UnsafeMutablePointer<Float>
    private var out: [Float] = []
    private var binding: PluginFaceBinding?
    private var lastSent: [String: Double] = [:]
    private var valuesDirty = true
    private var slotSent: (off: Bool, wet: Double)?
    private var changes: AnyCancellable?
    private var feeding = false
    private var tick = 0

    init(instance: KitInstance, session: Session) {
        self.instance = instance
        self.session = session
        resampler = PluginFaceResampler(from: instance.sampleRate)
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
        if let page = PluginFaceDesigns.bundledPage { v.loadHTMLString(page, baseURL: nil) }
        web = v
        return v
    }

    func stop() {
        link?.invalidate()
        link = nil
        changes = nil
        if rings != nil { instance.mailbox.faceTap.close() }
        rings = nil
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "dbface")
        web = nil
    }

    // MARK: Messages from the face

    func received(_ body: Any) {
        guard let m = body as? [String: Any], let t = m["t"] as? String else { return }
        switch t {
        case "ready":
            run("__dbf.open(\(PluginFaceWire.json([instance.definition.name]).dropFirst().dropLast()))")
        case "params":
            bind(PluginFaceControl.list(m["p"]))
        case "begin":
            instance.model.beginGesture()
        case "end":
            instance.model.endGesture()
            // A touch on the page can leave the web view holding the keyboard: hand it back.
            web?.endEditing(true)
            PluginKeyboard.mayHaveTaken()
        case "set":
            guard let l = m["l"] as? String, let v = (m["v"] as? NSNumber)?.doubleValue,
                  let b = binding, let s = b.specs[l] else { return }
            let x = b.fromFace(s, v)
            lastSent[l] = b.toFace(s, x)
            instance.model.set(s.id.rawValue, x)
        case "wet":
            guard let v = (m["v"] as? NSNumber)?.doubleValue, let id = slotID else { return }
            slotSent?.wet = v
            session?.setDryWet(instance: id, v)
        case "off":
            guard let v = m["v"] as? Bool, let id = slotID, let session,
                  let c = session.project.allChannels.first(where: { $0.rack.slot(withInstance: id) != nil }),
                  let f = c.rack.slot(withInstance: id), f.slot.bypassed != v else { return }
            slotSent?.off = v
            session.setBypass(channelID: c.id, at: f.index, v)
        default:
            break
        }
    }

    private func bind(_ controls: [PluginFaceControl]) {
        let specs = instance.definition.params.map(\.spec)
        let b = PluginFaceBinding(controls, specs)
        binding = b
        let ranges = b.ranges { [instance] s in Self.value(instance, s) }
        for (l, s) in b.specs { lastSent[l] = b.toFace(s, Self.value(instance, s)) }
        run("__dbf.bind(\(PluginFaceWire.json(ranges)))")
        changes = instance.model.objectWillChange.sink { [weak self] _ in self?.valuesDirty = true }
        if rings == nil { rings = instance.mailbox.faceTap.open() }
        pushSlot()
        let l = CADisplayLink(target: self, selector: #selector(frame))
        l.add(to: .main, forMode: .common)
        link = l
    }

    // MARK: Each frame

    @objc private func frame() {
        tick += 1
        feed()
        if valuesDirty || instance.mailbox.anyAutomated { pushValues() }
        if tick % 6 == 0 { pushSlot() }
    }

    /// The slot's new input, at 32 kHz, into the face's sound buffer.
    private func feed() {
        guard let input = rings?.input, !feeding else { return }
        let n = input.copyNew(since: &mark, into: scratch, maxPairs: StereoFieldRing.capacity)
        guard n > 0 else { return }
        out.removeAll(keepingCapacity: true)
        resampler.push(scratch, count: n, into: &out)
        guard !out.isEmpty else { return }
        feeding = true
        web?.evaluateJavaScript("__dbf.feed('\(PluginFaceWire.base64(out))')") { [weak self] _, _ in
            self?.feeding = false
        }
    }

    /// Values that changed outside the face (presets, automation, undo, another control).
    private func pushValues() {
        valuesDirty = false
        guard let b = binding else { return }
        var changed: [String: Double] = [:]
        for (l, s) in b.specs {
            let v = b.toFace(s, Self.value(instance, s))
            if lastSent[l] != v { lastSent[l] = v; changed[l] = v }
        }
        if !changed.isEmpty { run("__dbf.values(\(PluginFaceWire.json(changed)))") }
    }

    /// The slot's power and Dry / wet, on the face's own power key and slider.
    private func pushSlot() {
        guard let id = slotID, let session,
              let f = session.project.allChannels.lazy.compactMap({ $0.rack.slot(withInstance: id) }).first else { return }
        let now = (off: f.slot.bypassed, wet: f.slot.dryWet)
        if let s = slotSent, s.off == now.off, s.wet == now.wet { return }
        slotSent = now
        run("__dbf.slot(\(now.off),\(now.wet))")
    }

    private var slotID: UUID? { session?.engine.stockInstanceID(of: instance) }

    private func run(_ js: String) { web?.evaluateJavaScript(js, completionHandler: nil) }

    /// The value the plug-in plays now: automated where a lane drives it, else its own.
    private nonisolated static func value(_ instance: KitInstance, _ s: ParameterSpec) -> Double {
        let i = instance.definition.i(s.id.rawValue)
        if instance.mailbox.anyAutomated {
            let a = instance.mailbox.automatedNow()
            if i < a.count, !a[i].isNaN { return a[i] }
        }
        return instance.model.values[i]
    }
}
