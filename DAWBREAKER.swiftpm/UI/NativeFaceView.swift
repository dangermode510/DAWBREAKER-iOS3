// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import SwiftUI
import UIKit

// MARK: - A native plug-in face in its plug-in window
//
// The face's engine (Model/NativeFace.swift) builds the scene; this view draws its shapes on the
// Metal renderer (Graphics/MetalCanvas.swift), its text above them, and passes touches back. It
// drives the same `PluginFaceSource` as the web faces (UI/PluginFaceSources.swift): parameters,
// one undo step per touch, the slot's input and output for the display. Choice chips, foot-row
// menus, the preset name and the options key open the system's menus (frosted glass) from real
// buttons laid over them. A face nobody can see does no work; one behind another window works
// less often (`PluginFacePace`).

enum NativeFaces {
    /// The faces built natively so far; the rest still open on their web faces.
    static func design(_ name: String, sampleRate: Double) -> FaceDesign? {
        let n = name.uppercased()
        if n == "FINISHER" { return FinisherFace() }
        if n == "SUPER SAMPLER" { return nativeSuperSamplerDesign(sampleRate: sampleRate) }
        if n == "PHANTOM" { return PhantomFace() }
        if n == "SHAPESHIFT" || n == "PITCHLINE" { return VoicePitchFace(shape: n == "SHAPESHIFT") }
        if let f = UtilityFaces.make(n) { return f }
        if let f = StereoFaces.make(n) { return f }
        if let f = DynamicsFaces.make(n) { return f }
        if let f = BandFaces.make(n) { return f }
        if let f = DriveFaces.make(n, maths: driveMaths) { return f }
        if let f = DelayFaces.make(n, maths: delayMaths) { return f }
        if let f = SpectrumFaces.make(n, maths: maths(sampleRate: sampleRate)) { return f }
        if let f = MeterFaces.make(n) { return f }
        if let f = LaneFaces.make(n) { return f }
        return ModulationFaces.make(n, maths: ModulationHost.maths(sampleRate: sampleRate))
    }
    static func has(_ name: String) -> Bool {
        let n = name.uppercased()
        return UtilityFaces.names.contains(n) || DynamicsFaces.names.contains(n) || SpectrumFaces.names.contains(n) || BandFaces.names.contains(n)
            || DriveFaces.names.contains(n) || StereoFaces.names.contains(n) || MeterFaces.names.contains(n)
            || LaneFaces.names.contains(n) || DelayFaces.names.contains(n) || ModulationFaces.names.contains(n) || ["FINISHER", "PHANTOM", "SHAPESHIFT", "PITCHLINE", "SUPER SAMPLER"].contains(n)
    }

    /// The suite faces, which draw their own header in place of the window's title bar.
    static let suiteNames = ["FINISHER", "STEREO SPREAD"]

    /// A plug-in window's title ("FINISHER · MASTER") belongs to a suite face.
    static func ownsHeader(_ windowTitle: String) -> Bool {
        let name = windowTitle.components(separatedBy: " · ").first ?? windowTitle
        return suiteNames.contains(name.uppercased())
    }

    /// The plug-ins' own curves for the spectrum faces to draw.
    private static func maths(sampleRate: Double) -> SpectrumMaths {
        let rate = sampleRate > 0 ? sampleRate : 48_000
        return SpectrumMaths(
            eqBand: { b, f, g, q, hz in TruePhaseEQ.bandDB(b, f: f, g: g, q: q, hz: hz, sampleRate: rate) },
            resonators: { p in Resonance.pitches { i in p.value(Resonance.params[i].spec.id.rawValue) }.map(Resonance.hz) },
            formantTilt: { tilt, hz in VocalFormant.tiltDB(tilt, hz: hz) })
    }

    /// The delays' own timing for their faces: ECHO's TIME or SYNC note at the song's tempo,
    /// STEREO DELAY's two sides as the module plays them, the dry / wet law.
    private static let delayMaths = DelayMaths(
        echoSeconds: { p in
            let sync = min(max(Int(p.value("echo.sync").rounded()), 0), syncDivisions.count - 1)
            let ms: Double = sync == 0 ? p.value("echo.time") : syncDivisions[sync].1 * 60_000 / ModuleClock.tempo
            return min(2, ms / 1000)
        },
        stereoSeconds: { p in
            DigitalDelayModule.seconds(timeL: Float(p.value("dd.timel")), timeR: Float(p.value("dd.timer")),
                                       sync: p.on("dd.sync"), link: p.on("dd.link"), tempo: ModuleClock.tempo)
        },
        wet: { x in MixLaw.wet(x) })

    /// The transfer curves' input span, where each clipper's knee shows: DISTORTION's stage gains
    /// up to ≈ 67 dB, so its curve spans inputs to −26 dBFS; OVERDRIVE's to −20 dBFS.
    private static func driveSpan(_ face: String) -> Float { face == "DISTORTION" ? 0.05 : 0.1 }

    /// The drive plug-ins' own shapers for their faces. Level, filters and output gain are left
    /// out: the display shows the shape, not the loudness.
    private static let driveMaths = DriveMaths(
        transfer: { face, p, x in
            let f = { (id: String) in Float(p.value(id)) }
            let v = x * driveSpan(face)
            switch face {
            case "DISTORTION":
                let hard: Int32 = p.value("dist.mode") >= 0.5 ? 1 : 0
                let bias = DistortionModule.biasShift(f("dist.bias"))
                let full = daw_distortion_shape(9, 0, hard)            // the clipper's flat top
                return daw_distortion_shape(v * DistortionModule.driveGain(tenths(f("dist.drive"))), bias, hard) / full
            case "OVERDRIVE":
                let d = Float(DialLaw.overDrive(p.value("over.drive")))
                return p.value("over.circuit") >= 0.5 ? Shaper.fuzz(v * d) : Shaper.tube(v * d, bias: 0.15)
            default:
                return x
            }
        },
        process: { face, p, wave, rate in
            let f = { (id: String) in Float(p.value(id)) }
            switch face {
            case "PHASE DISTORTION":
                let drive = KitMath.dbGain(f("studiophase.drive")), k = f("studiophase.warp") / 100 * 1.5, w = f("studiophase.mix") / 100
                return wave.map { x in x * (1 - w) + StudioPhaseDistortionDSP.warp(x * drive, k) * w }
            case "DISTORTION PLUS":
                let d = DigitalDistortionModule.driveGain(f("dd.drive")), c = DigitalDistortionModule.ceiling(f("dd.clip"))
                let q = powf(2, f("dd.bits") - 1), step = min(1, f("dd.rate") / Float(rate)), hard = p.value("dd.mode") >= 0.5
                var phase: Float = 0, hold: Float = 0
                return wave.map { x in
                    let v = (DigitalDistortionModule.clip(x * d, c, hard: hard) / c * q).rounded() / q
                    phase += step
                    if phase >= 1 || step >= 1 { phase -= floor(phase); hold = v }
                    return hold
                }
            case "BITCRUSHER":
                let d = Float(DialLaw.crushDrive(p.value("crush.drive"))), steps = powf(2, f("crush.bits") - 1)
                let inc = p.value("crush.rate") / rate, dirty = p.value("crush.mode") >= 0.5, mix = MixLaw.wet(f("crush.mix") / 100)
                var phase = 0.0, hold: Float = 0
                return wave.map { x in
                    phase += inc
                    if phase >= 1 { phase -= 1; hold = CrushModule.crush(x * d, steps: steps, dirty: dirty) }
                    return x + (hold / d - x) * mix
                }
            default:
                return wave
            }
        })
}

/// A stock Audio FX on its native face, with the same sample import (the options menu's Import
/// Audio…, MIRROR EQ's and FINISHER's reference) and Library drop as its web face.
struct NativeKitFace: View {
    @EnvironmentObject private var session: Session
    @Environment(\.windowMover) private var mover
    let instance: KitInstance
    @State private var importing = false

    var body: some View {
        NativeFaceRepresentable(make: { [instance] in
            let s = KitFaceSource(instance)
            s.onImport = { importing = true }
            return s
        }, session: session, mover: mover)
            .modifier(SampleImport(instance: instance, importing: $importing))
            .modifier(SampleDrop(instance: instance))
            .background(Color(.sRGB, red: FaceTone.base.r, green: FaceTone.base.g, blue: FaceTone.base.b))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(instance.definition.name)
    }
}

/// RED CLIP's native graph; its separate 500-series and standalone faces stay as they are.
struct NativeRedClipFace: View {
    @EnvironmentObject private var session: Session
    @Environment(\.windowMover) private var mover
    let instance: RedClipInstance

    var body: some View {
        NativeFaceRepresentable(make: { [instance] in RedClipFaceSource(instance) }, session: session, mover: mover)
            .background(Color(.sRGB, red: FaceTone.base.r, green: FaceTone.base.g, blue: FaceTone.base.b))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(RedClipStock.descriptor.displayName)
    }
}

/// DOWNSHIFT on its native face (Model/NativeFaceLanes.swift).
struct NativeDownshiftFace: View {
    @EnvironmentObject private var session: Session
    @Environment(\.windowMover) private var mover
    let instance: DownshiftInstance

    var body: some View {
        NativeFaceRepresentable(make: { [instance] in DownshiftFaceSource(instance) }, session: session, mover: mover)
            .background(Color(.sRGB, red: FaceTone.base.r, green: FaceTone.base.g, blue: FaceTone.base.b))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(DownshiftStock.descriptor.displayName)
    }
}

struct NativeFaceRepresentable: UIViewRepresentable {
    let make: @MainActor () -> PluginFaceSource
    let session: Session
    /// The floating window's move (nil: the face is not in a floating window).
    let mover: WindowMover?
    // PRISM's footer observes only logical band selection, never spectrum movement.
    var onHUDChange: ((Int?) -> Void)? = nil
    var suspended = false
    @PaletteWatch() private var facePalette: ColorPalette
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func makeUIView(context: Context) -> NativeFaceHostView {
        let source = make()
        let design = source.nativeDesign() ?? NativeFaces.design(source.faceName, sampleRate: source.faceRate) ?? DynamicsFaces.make("COMPRESSOR")!
        let view = NativeFaceHostView(source: source, design: design, session: session)
        view.mover = mover
        view.onHUDChange = onHUDChange
        view.setHUDSolid(reduceTransparency || contrast == .increased)
        view.setHUDClear(ShellTheme.isSpatial)
        view.setCrayon(facePalette.crayon && source.faceName.uppercased() != "MS26")
        view.setSpatialSpectrum(ShellTheme.isSpatial)
        view.setFaceSuspended(suspended)
        return view
    }
    func updateUIView(_ view: NativeFaceHostView, context: Context) {
        view.mover = mover
        view.onHUDChange = onHUDChange
        view.setFaceSuspended(suspended)
        view.setHUDSolid(reduceTransparency || contrast == .increased)
        view.setHUDClear(ShellTheme.isSpatial)
        view.setCrayon(facePalette.crayon)
        view.setSpatialSpectrum(ShellTheme.isSpatial)
    }
    static func dismantleUIView(_ view: NativeFaceHostView, coordinator: Void) { view.stop() }
}

/// The plug-in's parameters as the face reads them: the specs, and the values as they stood when
/// the host last read them (`refresh`, main thread, before every scene).
final class NativeFaceParams: FaceParams {
    private var specs: [String: ParameterSpec] = [:]
    private var values: [String: Double] = [:]
    /// The plug-in's own readout for a value, where it has one (`PluginFaceSource.faceText`).
    var textFor: ((String, Double) -> String?)?

    init(_ specs: [ParameterSpec]) {
        for s in specs { self.specs[s.id.rawValue] = s }
    }

    @MainActor func refresh(_ source: PluginFaceSource) {
        for (id, s) in specs { values[id] = source.faceValue(s) }
    }

    func spec(_ id: String) -> ParameterSpec? { specs[id] }
    func has(_ id: String) -> Bool { specs[id] != nil }
    func norm(_ id: String) -> Double { specs[id].map { $0.normalized(value(id)) } ?? 0 }
    func value(_ id: String) -> Double { values[id] ?? specs[id]?.defaultValue ?? 0 }
    func range(_ id: String) -> ClosedRange<Double> { specs[id].map { $0.minimum...$0.maximum } ?? 0...1 }
    func text(_ id: String) -> String {
        guard let s = specs[id] else { return "" }
        return (textFor?(id, value(id)) ?? s.formatted(value(id))).replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: " %", with: "%")
    }
    func choices(_ id: String) -> [String]? {
        guard let s = specs[id], s.unit == .steps || (!s.stepNames.isEmpty && s.unit != .toggle) else { return nil }
        return PluginFaceBinding.choiceNames(s)
    }
    func isSwitch(_ id: String) -> Bool { specs[id]?.isSwitch ?? false }
    func label(_ id: String) -> String { specs[id]?.label ?? id }

    /// The value a travel (0…1) or a value lands on, kept here at once so the next scene shows it.
    func take(_ id: String, norm t: Double? = nil, value v: Double? = nil) -> (ParameterSpec, Double)? {
        guard let s = specs[id] else { return nil }
        let x = t.map { s.denormalized($0) } ?? s.clamped(v ?? s.defaultValue)
        values[id] = x
        return (s, x)
    }
}

/// VoiceOver/Switch Control see the controls the Metal scene actually draws, without
/// inserting invisible hit-testing views over a graph. Keep each element's identity while
/// its real value and frame change so accessibility focus isn't lost on every meter frame.
private final class NativeFaceAccessElement: UIAccessibilityElement {
    weak var host: NativeFaceHostView?
    var target: NativeFaceEngine.AccessTarget

    init(host: NativeFaceHostView, target: NativeFaceEngine.AccessTarget) {
        self.host = host
        self.target = target
        super.init(accessibilityContainer: host)
        isAccessibilityElement = true
        update(target)
    }

    func update(_ target: NativeFaceEngine.AccessTarget) {
        self.target = target
        accessibilityLabel = target.label
        accessibilityValue = target.value
        accessibilityFrameInContainerSpace = target.rect
        accessibilityTraits = target.adjustable ? .adjustable : .button
        if target.adjustable, case .parameter(let id) = target.action {
            accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Reset to default") { [weak self] _ in
                guard let host = self?.host else { return false }
                host.accessReset(id)
                return true
            }]
        } else { accessibilityCustomActions = nil }
    }

    override func accessibilityActivate() -> Bool {
        guard let host else { return false }
        if target.adjustable { return false }
        host.accessActivate(target.action)
        return true
    }

    override func accessibilityIncrement() { adjust(1) }
    override func accessibilityDecrement() { adjust(-1) }

    private func adjust(_ by: Double) {
        guard case .parameter(let id) = target.action else { return }
        accessibilityValue = host?.accessAdjust(id, by: by)
    }
}

final class NativeFaceHostView: UIView, UIGestureRecognizerDelegate {
    private let source: PluginFaceSource
    private let engine: NativeFaceEngine
    private weak var session: Session?
    private let params: NativeFaceParams
    private let metal = MetalDrawView()
    private let words = NativeFaceText()
    private var link: CADisplayLink?
    private let feed = FaceFeed()
    private var history: FaceHistory { feed.history }
    /// The face draws the spectrum and the plug-in's own numbers (FaceFed).
    private let fed: Bool
    private var input: StereoFieldRing?
    private var output: StereoFieldRing?
    private var inMark = -1, outMark = -1
    private let inBuf: UnsafeMutablePointer<Float>
    private let outBuf: UnsafeMutablePointer<Float>
    private var changes: AnyCancellable?
    private var dirty = true
    private var touching = 0
    private var lastTime: CFTimeInterval = 0
    /// A face with nothing to show for two seconds (no sound, no touch, no animation) asks the
    /// screen for 10 frames a second instead of 60, so the display can drop its refresh and the
    /// main thread wakes less; the first change takes it straight back.
    private static let liveRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
    private static let restRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 10)
    private static let restAfter: CFTimeInterval = 2
    private var lastChange: CFTimeInterval = 0
    private var resting = false
    private var beat = 0, pace = 1
    private var menuKeys: [UIButton] = []
    var onHUDChange: ((Int?) -> Void)?
    private var notifiedHUD: Int?
    private var faceSuspended = false

    /// Keep the selected node and HUD when an overview covers the face, but suspend
    /// the graph's display link and rendering until the overview closes.
    func setFaceSuspended(_ suspended: Bool) {
        guard faceSuspended != suspended else { return }
        faceSuspended = suspended
        source.faceSetSuspended(suspended)
        link?.isPaused = suspended
        lastTime = 0
        if suspended { apply(engine.cancel()) }
        else { dirty = true; wake(); redraw() }
    }
    /// Accessibility changes only paint, never geometry or the chosen HUD.
    func setHUDSolid(_ solid: Bool) {
        guard engine.solidHUDGlass != solid else { return }
        engine.solidHUDGlass = solid
        dirty = true
        wake()
        redraw()
    }

    func setHUDClear(_ enabled: Bool) {
        guard engine.clearHUDGlass != enabled else { return }
        engine.clearHUDGlass = enabled
        dirty = true
        wake()
        redraw()
    }

    /// Repaint in place, retaining the selected HUD, gesture, and DSP bindings.
    func setCrayon(_ enabled: Bool) {
        let on = enabled && source.faceName.uppercased() != "MS26"
        guard engine.crayon != on else { return }
        engine.crayon = on
        metal.crayonPaper = on
        words.crayon = on
        words.setNeedsDisplay()
        dirty = true
        wake()
        redraw()
    }

    func setSpatialSpectrum(_ enabled: Bool) {
        guard engine.spatialSpectrum != enabled else { return }
        engine.spatialSpectrum = enabled
        dirty = true
        wake()
        redraw()
    }

    private var accessElements: [String: NativeFaceAccessElement] = [:]

    /// Queried by UIKit, not by the display link. Reuse element identity and expose real menu
    /// buttons alongside virtual controls; audio and idle redraw costs remain unchanged.
    override var accessibilityElements: [Any]? {
        get {
            let targets = engine.accessTargets(bounds.size, params, texts: words.texts)
            let active = Set(targets.map(\.key))
            accessElements = accessElements.filter { active.contains($0.key) }
            let virtual = targets.map { target -> NativeFaceAccessElement in
                let element = accessElements[target.key] ?? NativeFaceAccessElement(host: self, target: target)
                element.update(target)
                accessElements[target.key] = element
                return element
            }
            var items: [(CGRect, Any)] = virtual.map { ($0.accessibilityFrameInContainerSpace, $0) }
            items += menuKeys.map { ($0.frame, $0) }
            if let scope, !scope.isHidden, scope.isUserInteractionEnabled { items.append((scope.frame, scope)) }
            return items.sorted {
                let a = Int($0.0.midY / 10), b = Int($1.0.midY / 10)
                return a == b ? $0.0.midX < $1.0.midX : a < b
            }.map { $0.1 }
        }
        set { /* This container owns its dynamic elements. */ }
    }

    fileprivate func accessActivate(_ action: NativeFaceEngine.AccessTarget.Action) {
        guard touching == 0 else { return }
        params.refresh(source)
        apply(engine.accessActivate(action, size: bounds.size, p: params))
        // Open/close the real card immediately for a non-spatial action, then expose its
        // controls. Don’t move focus on every parameter adjustment or analyzer frame.
        engine.step(1)
        dirty = true
        redraw()
        metal.layoutIfNeeded()
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    fileprivate func accessAdjust(_ id: String, by direction: Double) -> String {
        guard touching == 0 else { return params.text(id) }
        params.refresh(source)
        if let spec = params.spec(id), spec.taper == .offThenLog,
           direction > 0 && params.value(id) < spec.logFloor {
            apply([.begin(id), .setValue(id, spec.logFloor), .end(id)])
        } else {
            apply(engine.accessAdjust(id, by: direction, p: params))
        }
        return params.text(id)
    }

    fileprivate func accessReset(_ id: String) {
        guard touching == 0 else { return }
        apply([.begin(id), .reset(id), .end(id)])
    }
    private var menuKeyState: [NativeFaceEngine.MenuKey] = []
    private var menuChoiceValues: [Double] = []
    /// The live vectorscope, laid where the face asks (`FaceScene.scope`); kept while hidden, so
    /// its mode survives a section switch.
    private var scope: StereoFieldScopeView?
    private var backgroundWatch: [NSObjectProtocol] = []
    /// Moves the floating window (set by the window; nil elsewhere). A drag that starts on the
    /// face's top bar moves the window, as a drag on the window's own title bar does.
    var mover: WindowMover?
    private var barPressAt: CGPoint = .zero
    private weak var barPan: UIPanGestureRecognizer?
    /// A suite face's OUTPUT column and stereo readings, measured from the slot's output.
    private let outputMeter: FaceOutputMeter?

    init(source: PluginFaceSource, design: FaceDesign, session: Session) {
        self.source = source
        self.engine = NativeFaceEngine(design: design)
        self.session = session
        self.params = NativeFaceParams(source.faceSpecs)
        params.textFor = { [weak source] id, v in MainActor.assumeIsolated { source?.faceText(id, v) } }
        fed = design is FaceFed
        outputMeter = (design.suite || (design as? UtilityFace)?.kind == .direction) ? FaceOutputMeter(sampleRate: source.faceRate, capacity: StereoFieldRing.capacity) : nil
        inBuf = .allocate(capacity: 2 * StereoFieldRing.capacity)
        outBuf = .allocate(capacity: 2 * StereoFieldRing.capacity)
        super.init(frame: .zero)
        isMultipleTouchEnabled = false
        isAccessibilityElement = false
        metal.accessibilityElementsHidden = true
        words.accessibilityElementsHidden = true
        clipsToBounds = true
        addSubview(metal)
        words.isUserInteractionEnabled = false
        words.backgroundColor = .clear
        words.isOpaque = false
        words.contentMode = .redraw
        addSubview(words)
        engine.reduceMotion = UIAccessibility.isReduceMotionEnabled
        if let d = design as? ModulationFace, let kit = source as? KitFaceSource {
            d.maths = ModulationHost.maths(sampleRate: source.faceRate, instance: kit.instance)
        }
        if let d = design as? DynamicsFace { d.history = feed.history }
        if let d = design as? FaceFed {
            d.feed = feed
            feed.spectrumOfInput = SpectrumFaces.readsInput(design.name) || design.name == "PHANTOM"
        }
        feed.spectrum.setRate(source.faceRate)
        history.setRate(source.faceRate)
        (design as? UtilityFace)?.samples.rate = source.faceRate > 0 ? source.faceRate : 48_000
        if let rings = source.faceTap?.open() {
            input = rings.input
            output = rings.output
        }
        changes = source.faceChanges.sink { [weak self] _ in self?.dirty = true; self?.wake() }
        let pan = UIPanGestureRecognizer(target: self, action: #selector(barDragged(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        addGestureRecognizer(pan)
        barPan = pan
        metal.build = { [weak self] size in self?.drawList(size) ?? DrawList<Color>() }
        let l = CADisplayLink(target: self, selector: #selector(frame(_:)))
        l.preferredFrameRateRange = Self.liveRange
        l.add(to: .main, forMode: .common)
        link = l
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        inBuf.deallocate()
        outBuf.deallocate()
    }

    func stop() {
        link?.invalidate()
        link = nil
        scope?.removeFromSuperview()
        scope = nil
        for o in backgroundWatch { NotificationCenter.default.removeObserver(o) }
        backgroundWatch = []
        changes = nil
        if input != nil { source.faceTap?.close() }
        input = nil
        output = nil
        while touching > 0 { touching -= 1; source.faceEnd() }
        source.faceClosed()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        metal.frame = bounds
        words.frame = bounds
        dirty = true
        redraw()
    }

    // MARK: Each frame

    @objc private func frame(_ l: CADisplayLink) {
        guard window != nil, !isHidden, alpha > 0.01 else { lastTime = 0; return }
        if beat % 6 == 0 { pace = facePace() }
        beat += 1
        guard pace > 0, beat % pace == 0 else { return }
        let dt = lastTime > 0 ? min(max(l.timestamp - lastTime, 0), 0.1) : 0
        lastTime = l.timestamp
        if engine.animating { engine.step(dt); dirty = true }
        if let midi = engine.design as? NativeMidiFace,
           midi.refresh(at: l.timestamp, enabled: engine.slotOn) { dirty = true }
        let before = history.version
        if let input {
            let a = input.copyNew(since: &inMark, into: inBuf, maxPairs: StereoFieldRing.capacity)
            var b = 0
            if let output { b = output.copyNew(since: &outMark, into: outBuf, maxPairs: StereoFieldRing.capacity) }
            history.push(input: inBuf, inputPairs: a, output: outBuf, outputPairs: b)
            if let phantom = engine.design as? PhantomFace,
               phantom.updateInputActivity(received: a > 0, seconds: dt) { dirty = true }
            if let pitch = engine.design as? VoicePitchFace,
               pitch.updateInputActivity(received: a > 0, seconds: dt) { dirty = true }
            if let utility = engine.design as? UtilityFace, utility.kind == .gain || utility.kind == .offset || utility.kind == .oscillator || utility.kind == .direction {
                if utility.samples.push(input: inBuf, inputPairs: a, output: outBuf, outputPairs: b) { dirty = true }
            }
            if let outputMeter {
                let measured = output == nil ? outputMeter.take(inBuf, count: a, seconds: dt, into: &feed.output)
                    : outputMeter.take(outBuf, count: b, seconds: dt, into: &feed.output)
                if measured { dirty = true }
                if beat % 6 == 0, let utility = engine.design as? UtilityFace, utility.kind == .direction { utility.samples.recordCorrelation(feed.output.correlation) }
            }
            // The pitch-roll faces use their real DSP pitch meters, not a second FFT.
            if fed && !(engine.design is UtilityFace) && !(engine.design is VoicePitchFace) {
                let seen = feed.spectrum.version
                if feed.spectrumOfInput || output == nil { feed.spectrum.push(inBuf, count: a) } else { feed.spectrum.push(outBuf, count: b) }
                if feed.spectrum.version != seen { dirty = true }
            }
        }
        if fed {
            let m = source.faceMeters ?? []
            let r = source.faceReduction
            if m != feed.meters || r != feed.reduction { feed.meters = m; feed.reduction = r; dirty = true }
            if beat % 6 == 0, let c = source.faceCurve, c != feed.curve { feed.curve = c; dirty = true }
            if beat % 6 == 0, source.faceNote != feed.note { feed.note = source.faceNote; dirty = true }
        }
        if history.version != before || source.faceAutomated { dirty = true }
        if dirty || touching > 0 { lastChange = l.timestamp; wake() }
        else if !resting, l.timestamp - lastChange > Self.restAfter {
            resting = true
            l.preferredFrameRateRange = Self.restRange
        }
        if beat % 6 == 0 {
            source.faceTick()
            if let utility = engine.design as? UtilityFace, utility.kind == .lockstep, let kit = source as? KitFaceSource {
                if kit.refreshUtilityAlignment(utility.samples, session: session) { dirty = true }
            }
            if let s = session, let id = source.faceSlot(in: s) {
                let on = !(s.project.allChannels.lazy.compactMap { channel -> Bool? in
                    guard let slot = channel.rack.slot(withInstance: id) else { return nil }
                    return slot.slot.bypassed || (self.engine.design is PrismFace && channel.rack.bypassesSlot(at: slot.index))
                }.first ?? false)
                if on != engine.slotOn { engine.slotOn = on; dirty = true }
            }
        }
        redraw()
    }

    /// Back to the full frame rate (a change, a touch, sound arriving).
    private func wake() {
        guard resting else { return }
        resting = false
        link?.preferredFrameRateRange = Self.liveRange
    }

    private func redraw() {
        guard !faceSuspended, dirty, bounds.width > 1, bounds.height > 1 else { return }
        dirty = false
        metal.setNeedsLayout()
    }

    private func drawList(_ size: CGSize) -> DrawList<Color> {
        if touching == 0 { params.refresh(source) }
        let s = engine.scene(size, params)
        if onHUDChange != nil, notifiedHUD != engine.hudIndex {
            let selection = engine.hudIndex
            notifiedHUD = selection
            // Avoid changing SwiftUI state during UIView layout, and reject stale queued picks.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.notifiedHUD == selection else { return }
                self.onHUDChange?(selection)
            }
        }
        if words.texts != s.texts {
            words.texts = s.texts
            words.setNeedsDisplay()
        }
        syncMenuKeys(size)
        syncScope(s)
        var out = DrawList<Color>()
        for l in s.shapes.layers {
            // `Mode` is nested in the generic layer, so each paint type has its own: copy it across.
            let mode: DrawLayer<Color>.Mode
            switch l.mode {
            case .fill: mode = .fill
            case .stroke(let width, let round): mode = .stroke(width: width, round: round)
            }
            let outlined: Bool
            switch l.mode { case .fill: outlined = false; case .stroke: outlined = true }
            let ink = engine.crayon ? CrayonFaceInk.paint(l.paint, stroke: outlined) : l.paint
            let paint = Color(.sRGB, red: ink.r, green: ink.g, blue: ink.b, opacity: ink.a)
            var m = DrawLayer<Color>(paint, mode, clip: l.clip)
            m.rects = l.rects
            m.ellipses = l.ellipses
            m.strips = l.strips
            m.lines = l.lines
            out.add(m)
        }
        return out
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wake()
        guard let t = touches.first else { return }
        apply(engine.press(t.location(in: self), size: bounds.size, p: params, time: t.timestamp))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        apply(engine.move(t.location(in: self), size: bounds.size, p: params))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        apply(engine.release(t.location(in: self), size: bounds.size, p: params))
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        // A gesture around the window (its bring-to-front tap) can take the touch as the finger
        // lifts: that is still a tap on the face. Only the top bar's window move ends edits with
        // no key acting.
        guard let t = touches.first else { apply(engine.cancel()); return }
        apply(engine.taken(t.location(in: self), size: bounds.size, p: params, windowMoving: windowMoving))
    }

    /// The top bar's drag is moving the window (or a window move has only just ended).
    private var windowMoving: Bool {
        barPan?.state == .began || barPan?.state == .changed || WindowMoveLatch.justMoved
    }

    // MARK: The top bar moves the window

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Only a press that lands on the bar, and only in a floating window.
        mover != nil && touch.location(in: self).y <= engine.layout(bounds.size).bar.maxY
    }

    @objc private func barDragged(_ g: UIPanGestureRecognizer) {
        guard let mover else { return }
        let t = g.translation(in: nil)
        switch g.state {
        case .began:
            let at = g.location(in: nil)
            barPressAt = CGPoint(x: at.x - t.x, y: at.y - t.y)
            WindowMoveLatch.moving()
            mover.changed(.move, CGSize(width: t.x, height: t.y), barPressAt)
        case .changed:
            mover.changed(.move, CGSize(width: t.x, height: t.y), barPressAt)
        case .ended, .cancelled, .failed:
            mover.ended()
            WindowMoveLatch.stopped()
        default:
            break
        }
    }

    // MARK: The vectorscope

    private func syncScope(_ s: FaceScene) {
        guard let rect = s.scope, rect.width > 120, rect.height > 80, let ring = output ?? input else {
            scope?.isHidden = true
            return
        }
        let view: StereoFieldScopeView
        if let scope { view = scope } else {
            view = StereoFieldScopeView(ring: ring)
            insertSubview(view, aboveSubview: words)
            scope = view
            view.setSceneActive(UIApplication.shared.applicationState != .background)
            let nc = NotificationCenter.default
            backgroundWatch = [
                nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak view] _ in
                    view?.setSceneActive(false)
                },
                nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak view] _ in
                    view?.setSceneActive(true)
                },
            ]
        }
        let r = rect.integral
        if view.frame != r { view.frame = r }
        if engine.design.suite || s.scopeTint != nil {
            // The face draws the field's keys, grid, words, correlation and balance; the view only
            // the sound (in the face's colour where it names one), kept off the HUD card that
            // floats over it.
            view.chromeless = true
            view.tint = s.scopeTint.map { SIMD3<Float>(Float($0.r), Float($0.g), Float($0.b)) }
            view.isUserInteractionEnabled = false
            view.setMode(StereoScopeMode(rawValue: s.scopeMode) ?? .sample)
            view.cover(s.cover.map { $0.offsetBy(dx: -r.minX, dy: -r.minY) })
        }
        view.isHidden = false
    }

    override var canBecomeFirstResponder: Bool { true }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.key?.keyCode == .keyboardEscape }), engine.hudIndex != nil {
            engine.dismiss()
            dirty = true
            return
        }
        // Delete: the picked point goes, where its card has a bin (an EQ band).
        if presses.contains(where: { $0.key?.keyCode == .keyboardDeleteOrBackspace || $0.key?.keyCode == .keyboardDeleteForward }) {
            let events = engine.removePicked()
            if !events.isEmpty { apply(events); return }
        }
        super.pressesBegan(presses, with: event)
    }

    private func apply(_ events: [FaceEvent]) {
        var userParameters = Set<String>()
        for e in events {
            switch e {
            case .begin:
                touching += 1
                source.faceBegin()
            case .end:
                if touching > 0 { touching -= 1; source.faceEnd() }
                PluginKeyboard.mayHaveTaken()
            case .set(let id, let t):
                userParameters.insert(id)
                if let (spec, v) = params.take(id, norm: t) { source.faceSet(spec, v) }
            case .setValue(let id, let v):
                userParameters.insert(id)
                if let (spec, x) = params.take(id, value: v) { source.faceSet(spec, x) }
            case .setPair(let first, let a, let second, let b):
                userParameters.insert(first)
                userParameters.insert(second)
                if let (sa, va) = params.take(first, value: a), let (sb, vb) = params.take(second, value: b) {
                    source.faceSetPair(sa, va, sb, vb)
                }
            case .reset(let id):
                userParameters.insert(id)
                if let (spec, x) = params.take(id) { source.faceSet(spec, x) }
            case .undo:
                session?.undo()
            case .redo:
                session?.redo()
            case .presetPrevious:
                stepPreset(-1)
            case .presetNext:
                stepPreset(1)
            case .power:
                togglePower()
            case .compare:
                if let s = session, let id = source.faceSlot(in: s) { s.toggleCompareAB(instance: id) }
            case .closeWindow:
                if let s = session, let id = source.faceSlot(in: s) { s.closePluginWindow(id) }
            case .resetMeters:
                outputMeter?.reset(&feed.output)
            case .act(let name, let fields):
                if name == "MODULATION CURVE", let d = engine.design as? ModulationFace, let kit = source as? KitFaceSource {
                    ModulationHost.applyCurve(d.name, fields: fields, instance: kit.instance)
                } else if name == "JOG", let value = fields["value"] {
                    source.faceAct(name, value)
                } else if fields.isEmpty && engine.design is UtilityFaceActions {
                    source.faceAct(name, 0)
                } else {
                    source.faceAct(name, fields: fields)
                }
            case .menu, .presetMenu, .options:
                // Opened by the real menu buttons laid over these keys (syncMenuKeys).
                break
            }
        }
        engine.userMovedNode(parameters: userParameters)
        dirty = true
        redraw()
    }

    private func togglePower() {
        guard let s = session, let id = source.faceSlot(in: s) else { return }
        for c in s.project.allChannels {
            if let f = c.rack.slot(withInstance: id) { s.setBypass(channelID: c.id, at: f.index, !f.slot.bypassed); return }
        }
    }

    // MARK: Presets

    private var presetIndex = -1

    private func presets() -> [StockFactoryPreset] {
        guard let s = session, let id = source.faceSlot(in: s) else { return [] }
        return s.stockFactoryPresets(for: id)
    }

    private func stepPreset(_ by: Int) {
        let list = presets()
        guard !list.isEmpty, let s = session, let id = source.faceSlot(in: s) else { return }
        presetIndex = ((presetIndex + by) % list.count + list.count) % list.count
        s.loadStockFactoryPreset(list[presetIndex], instance: id)
        engine.presetName = list[presetIndex].name
        dirty = true
    }

    // MARK: Menus: real buttons over the menu keys, so the system's own menu opens

    private func syncMenuKeys(_ size: CGSize) {
        let keys = engine.menuKeys(size, params)
        let values = keys.compactMap { key -> Double? in
            if case .choice(let id) = key.kind { return params.value(id) }
            return nil
        }
        guard keys != menuKeyState || values != menuChoiceValues else { return }
        menuKeyState = keys
        menuChoiceValues = values
        menuKeys.forEach { $0.removeFromSuperview() }
        menuKeys = keys.map { key in
            let b = UIButton(type: .custom)
            b.frame = key.rect
            b.showsMenuAsPrimaryAction = true
            b.accessibilityLabel = key.label
            if case .choice(let id) = key.kind { b.accessibilityValue = params.text(id) }
            b.menu = menu(for: key.kind)
            addSubview(b)
            return b
        }
    }

    private func shapeMenuImage(_ id: String, index: Int) -> UIImage? {
        guard engine.design is PrismFace, id.hasSuffix(".shape") else { return nil }
        let size = CGSize(width: 28, height: 18)
        let points = PrismFace.shapeGlyph(index, in: CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2))
        guard let first = points.first else { return nil }
        return UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            cg.setStrokeColor(UIColor.black.cgColor)
            cg.setLineWidth(1.6)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            cg.move(to: first)
            for point in points.dropFirst() { cg.addLine(to: point) }
            cg.strokePath()
        }.withRenderingMode(.alwaysTemplate)
    }

    private func menu(for kind: NativeFaceEngine.MenuKind) -> UIMenu {
        switch kind {
        case .choice(let id):
            if id == "utility:key" {
                return UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in
                    guard let self, let s = self.session, let instance = self.source.faceSlot(in: s) else { done([]); return }
                    let selected = s.sidechainSource(instance: instance)
                    let options: [(UUID?, String)] = [(nil, "None")] + s.sidechainChoices(instance: instance).map { (Optional($0.id), $0.name) }
                    done(options.map { key, title in UIAction(title: title, state: key == selected ? .on : .off) { [weak self, weak s] _ in
                        s?.setSidechainSource(instance: instance, key)
                        self?.dirty = true
                        self?.redraw()
                    } })
                }])
            }
            let names = params.choices(id) ?? []
            let now = Int(params.value(id).rounded()) - Int(params.range(id).lowerBound)
            return UIMenu(children: names.enumerated().map { i, n in
                UIAction(title: n, image: shapeMenuImage(id, index: i), state: i == now ? .on : .off) { [weak self] _ in
                    guard let self else { return }
                    self.source.faceBegin()
                    if let (spec, x) = self.params.take(id, value: self.params.range(id).lowerBound + Double(i)) {
                        self.source.faceSet(spec, x)
                    }
                    self.source.faceEnd()
                    self.dirty = true
                    self.redraw()
                }
            })
        case .presets:
            return UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in
                guard let self else { done([]); return }
                let list = self.presets()
                var items: [UIMenuElement] = []
                if self.engine.design.suite, let s = self.session, let id = self.source.faceSlot(in: s) {
                    // Save Preset… and the presets saved for this plug-in, then the factory's.
                    items.append(UIAction(title: "Save Preset…", image: UIImage(systemName: "square.and.arrow.down")) { [weak s] _ in
                        s?.presetNamingFor = id
                    })
                    let saved = s.pluginPresets(for: id)
                    if !saved.isEmpty {
                        items.append(UIMenu(title: "Saved", options: .displayInline, children: saved.map { p in
                            UIAction(title: p.name) { [weak self] _ in
                                guard let self, let s = self.session else { return }
                                s.loadPluginPreset(p, instance: id)
                                self.engine.presetName = p.name
                                self.dirty = true
                            }
                        }))
                    }
                }
                let factory: [UIMenuElement] = list.enumerated().map { i, p in
                    UIAction(title: p.name, state: i == self.presetIndex ? .on : .off) { [weak self] _ in
                        guard let self, let s = self.session, let id = self.source.faceSlot(in: s) else { return }
                        self.presetIndex = i
                        s.loadStockFactoryPreset(p, instance: id)
                        self.engine.presetName = p.name
                        self.dirty = true
                    }
                }
                done(items.isEmpty ? factory : items + [UIMenu(title: "Factory", options: .displayInline, children: factory)])
            }])
        case .options:
            var items: [UIMenuElement] = []
            if (source as? KitFaceSource)?.instance.definition.takesAudio == true {
                items.append(UIAction(title: "Import Audio…", image: UIImage(systemName: "square.and.arrow.down")) { [weak self] _ in
                    self?.source.faceAct("IMPORT AUDIO", 1)
                })
            }
            if engine.design.suite, let s = session, let id = source.faceSlot(in: s) {
                // The window's own keys, which the suite's header replaces.
                items += [
                    UIAction(title: "Tile Windows", image: UIImage(systemName: "square.grid.2x2")) { [weak s] _ in s?.tilePluginWindows() },
                    UIAction(title: "Hide Windows", image: UIImage(systemName: "arrow.left.and.right")) { [weak s] _ in s?.tuckPluginWindows() },
                    UIAction(title: "Full Screen", image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")) { [weak s] _ in
                        s?.togglePluginWindowFullScreen(id)
                    },
                ]
            }
            if let d = engine.design as? ModulationFace {
                if (d.name == "PULSE" || d.name == "WIRETAP"), let s = session, let slot = source.faceSlot(in: s) {
                    items.append(PrismFaceLive.sideChainMenu(slot: slot, session: s))
                }
                if (d.name == "TIMEBOMB" && d.tab < 2) || d.name == "PULSE" {
                    items.append(UIAction(title: "Remove Selected Point", image: UIImage(systemName: "minus.circle")) { [weak self, weak d] _ in
                        guard let self, let d else { return }
                        self.apply(d.removeCurvePoint(p: self.params))
                    })
                    items.append(UIAction(title: "Clear Current Curve", image: UIImage(systemName: "xmark.circle")) { [weak self, weak d] _ in
                        guard let self, let d else { return }
                        self.apply(d.clearCurve(p: self.params))
                    })
                }
                if d.name == "TIMEBOMB" && d.tab < 2 {
                    items.append(UIMenu(title: "Segment shape", children: ["Line","Curve","S-curve","Stairs","Hold"].enumerated().map { i, shape in
                        UIAction(title: shape) { [weak self, weak d] _ in
                            guard let self, let d else { return }
                            self.apply(d.changeSegmentShape(i, p: self.params))
                        }
                    }))
                }
                let cards = d.advancedCards(engine.hudIndex ?? engine.lastHUD, params)
                if !cards.isEmpty {
                    items.append(UIMenu(title: "Additional controls", children: cards.map { card in
                        UIAction(title: card.1) { [weak self] _ in
                            guard let self else { return }
                            self.engine.pick(card.0)
                            self.dirty = true
                            self.redraw()
                        }
                    }))
                }
            }
            // PRISM's settings, side chain and instances now have direct face controls.
            // Keep the other faces' options untouched, and retain the existing generic actions.
            if !(engine.design is PrismFace) {
                items.append(UIDeferredMenuElement.uncached { [weak self] done in
                    guard let self else { done([]); return }
                    done(self.settingsMenu() + self.source.faceMenu(in: self.session))
                })
            }
            return UIMenu(children: items + [
                UIAction(title: "Show Every Control", image: UIImage(systemName: "slider.horizontal.3")) { [weak self] _ in
                    guard let self else { return }
                    self.engine.showAll()
                    self.dirty = true
                    self.redraw()
                },
                UIAction(title: "Reset to Default", image: UIImage(systemName: "arrow.counterclockwise")) { [weak self] _ in
                    guard let self else { return }
                    if !self.source.faceResetAll() {
                        self.source.faceBegin()
                        for s in self.source.faceSpecs { self.source.faceSet(s, s.defaultValue) }
                        self.source.faceEnd()
                    }
                    self.dirty = true
                    self.redraw()
                },
            ])
        }
    }

    /// The design's settings as menu items: a choice as a submenu of its names, a switch ticked
    /// when on; each change one undo step.
    private func settingsMenu() -> [UIMenuElement] {
        let ids = engine.design.settings(engine.hudIndex, params).filter { params.has($0) }
        guard !ids.isEmpty else { return [] }
        params.refresh(source)
        func set(_ id: String, _ v: Double) {
            source.faceBegin()
            if let (spec, x) = params.take(id, value: v) { source.faceSet(spec, x) }
            source.faceEnd()
            dirty = true
            redraw()
        }
        let items: [UIMenuElement] = ids.map { id in
            let title = params.label(id)
            if let names = params.choices(id) {
                let now = Int(params.value(id).rounded()) - Int(params.range(id).lowerBound)
                return UIMenu(title: title, subtitle: names.indices.contains(now) ? names[now] : nil, children: names.enumerated().map { i, n in
                    UIAction(title: n, state: i == now ? .on : .off) { [weak self] _ in
                        guard let self else { return }
                        set(id, self.params.range(id).lowerBound + Double(i))
                    }
                })
            }
            let on = params.on(id)
            return UIAction(title: title, state: on ? .on : .off) { _ in set(id, on ? 0 : 1) }
        }
        return [UIMenu(title: "Settings", options: .displayInline, children: items)]
    }

    private func facePace() -> Int {
        guard let session, let id = source.faceSlot(in: session) else { return 1 }
        let order = session.shownPluginWindows
        guard order.count > 1 else { return 1 }
        var frames: [UUID: CGRect] = [:]
        for u in order { frames[u] = FloatingWindowFrames.frames[.plugin(u)] }
        return PluginFacePace.every(id, order: order, frames: frames)
    }
}

/// The face's words, drawn over its Metal shapes (redrawn only when they change).
final class NativeFaceText: UIView {
    var texts: [FaceText] = []
    var crayon = false

    override func draw(_ rect: CGRect) {
        for t in texts {
            let weight: UIFont.Weight
            switch t.weight {
            case .regular: weight = .regular
            case .medium: weight = .medium
            case .semibold: weight = .semibold
            case .bold: weight = .bold
            }
            let font = crayon
                ? (UIFont(name: "ChalkboardSE-Bold", size: t.size) ?? UIFont.systemFont(ofSize: t.size, weight: weight))
                : UIFont.systemFont(ofSize: t.size, weight: weight)
            let ink = crayon ? CrayonFaceInk.paint(t.ink, text: true) : t.ink
            let color = UIColor(red: ink.r, green: ink.g, blue: ink.b, alpha: ink.a)
            let s = NSAttributedString(string: t.text, attributes: [.font: font, .foregroundColor: color])
            let w = s.size().width
            let original = UIFont.systemFont(ofSize: t.size, weight: weight)
            let originalWidth = (t.text as NSString).size(withAttributes: [.font: original]).width
            let fit = crayon ? min(1, originalWidth / max(w, 1)) : 1
            let x: CGFloat
            switch t.align {
            case .left: x = t.at.x
            case .center: x = t.at.x - w * fit / 2
            case .right: x = t.at.x - w * fit
            }
            if crayon, let context = UIGraphicsGetCurrentContext() {
                context.saveGState()
                context.translateBy(x: x, y: t.at.y)
                context.scaleBy(x: fit, y: 1)
                s.draw(at: CGPoint(x: 0, y: -font.ascender))
                context.restoreGState()
            } else {
                s.draw(at: CGPoint(x: x, y: t.at.y - font.ascender))
            }
        }
    }
}
