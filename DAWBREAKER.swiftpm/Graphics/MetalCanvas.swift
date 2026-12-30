// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Metal
import QuartzCore
import SwiftUI
import UIKit

// MARK: - The shared Metal renderer for drawings that change while you work
//
// `MetalDrawing` takes the place of a SwiftUI `Canvas` for drawings that are redrawn on every
// scroll, zoom or recording frame (clip waveforms and notes, the audio editor, the take being
// recorded, Q-Sampler's waves). The view builds a `DrawList` (Graphics/DrawList.swift); the GPU
// draws it in one render pass (Graphics/DrawShaders.metal), so the CPU no longer rasterises
// paths. One device, one queue and three pipeline states for the whole app, made once. Each
// view keeps its instance buffers (three, reused) and its memoryless coverage and mask targets
// (made again only when the view's size changes). A drawing is presented with the Core Animation
// transaction that moves the view, so the waveform never lags its clip while scrolling.

/// The app's one Metal device, queue and pipelines.
@MainActor
final class MetalCore {
    static let shared: MetalCore? = MetalCore()

    let device: MTLDevice
    let queue: MTLCommandQueue
    /// Fills: area coverage added. Strokes: sample masks joined. Composite: colours laid on.
    let fills: MTLRenderPipelineState
    let strokes: MTLRenderPipelineState
    let composite: MTLRenderPipelineState
    static let drawableFormat = MTLPixelFormat.bgra8Unorm
    static let coverageFormat = MTLPixelFormat.rgba16Float
    static let maskFormat = MTLPixelFormat.rgba32Uint
    /// The largest drawable side (pixels) a view gets; bigger views draw at a lower scale.
    let maxSide: CGFloat = 8192
    /// Resolved paints: a handful of colours, looked up every frame.
    private var colors: [Color: SIMD4<Float>] = [:]

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = MetalCore.library(device) else { return nil }
        self.device = device
        self.queue = queue
        queue.label = "DAWBREAKER drawing"
        enum Stage { case fills, strokes, composite }
        func pipeline(_ vertex: String, _ fragment: String, _ stage: Stage) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            guard d.vertexFunction != nil, d.fragmentFunction != nil else { return nil }
            let out = d.colorAttachments[0]!, cov = d.colorAttachments[1]!, mask = d.colorAttachments[2]!
            out.pixelFormat = MetalCore.drawableFormat
            cov.pixelFormat = MetalCore.coverageFormat
            mask.pixelFormat = MetalCore.maskFormat
            switch stage {
            case .fills:
                // Fills add their area to the coverage; nothing else is touched.
                out.writeMask = []
                mask.writeMask = []
                cov.isBlendingEnabled = true
                cov.rgbBlendOperation = .add
                cov.alphaBlendOperation = .add
                cov.sourceRGBBlendFactor = .one
                cov.sourceAlphaBlendFactor = .one
                cov.destinationRGBBlendFactor = .one
                cov.destinationAlphaBlendFactor = .one
            case .strokes:
                // Strokes join their sample masks in place (the shader reads and ORs them).
                out.writeMask = []
                cov.writeMask = []
            case .composite:
                // Premultiplied colour laid over what is there; coverage and masks reset to zero.
                out.isBlendingEnabled = true
                out.sourceRGBBlendFactor = .one
                out.sourceAlphaBlendFactor = .one
                out.destinationRGBBlendFactor = .oneMinusSourceAlpha
                out.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        guard let fills = pipeline("dbShapeVertex", "dbShape", .fills),
              let strokes = pipeline("dbShapeVertex", "dbStroke", .strokes),
              let composite = pipeline("dbCompositeVertex", "dbComposite", .composite) else { return nil }
        self.fills = fills
        self.strokes = strokes
        self.composite = composite
    }

    /// The compiled shaders: the app's default library (Xcode build), or the one Swift Package
    /// Manager puts in the package's resource bundle.
    private static func library(_ device: MTLDevice) -> MTLLibrary? {
        for bundle in [Bundle.main] + Bundle.allBundles {
            if let l = try? device.makeDefaultLibrary(bundle: bundle), l.functionNames.contains("dbShape") { return l }
        }
        return nil
    }

    /// Straight sRGB components of a SwiftUI colour.
    func rgba(_ color: Color) -> SIMD4<Float> {
        if let c = colors[color] { return c }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        _ = UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        let v = SIMD4<Float>(Float(r), Float(g), Float(b), Float(a))
        if colors.count > 512 { colors.removeAll(keepingCapacity: true) }
        colors[color] = v
        return v
    }
}

/// A view whose drawing is a `DrawList` drawn by the GPU. Takes no touches.
struct MetalDrawing: UIViewRepresentable {
    let build: (CGSize) -> DrawList<Color>
    var crayonPaper = false

    init(crayonPaper: Bool = false, _ build: @escaping (CGSize) -> DrawList<Color>) { self.build = build; self.crayonPaper = crayonPaper }

    func makeUIView(context: Context) -> MetalDrawView { MetalDrawView() }

    func updateUIView(_ view: MetalDrawView, context: Context) {
        view.build = build
        view.crayonPaper = crayonPaper
        view.setNeedsLayout()
    }
}

final class MetalDrawView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var build: ((CGSize) -> DrawList<Color>)?
    /// Opt-in, one-pass wax grain for crayon panels; off for all existing drawings.
    var crayonPaper = false

    private var metal: CAMetalLayer { layer as! CAMetalLayer }
    private var prims: [DrawPrim] = []
    private var packs: [DrawPack] = []
    /// Three instance buffers, used in turn; a frame takes one only when the GPU is done with it.
    private var buffers: [MTLBuffer?] = [nil, nil, nil]
    private var nextBuffer = 0
    private let inFlight = DispatchSemaphore(value: 3)
    /// The memoryless coverage and mask targets (tile memory only), made again only on a resize.
    private var coverage: MTLTexture?
    private var masks: MTLTexture?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        let m = layer as! CAMetalLayer
        m.isOpaque = false
        m.pixelFormat = MetalCore.drawableFormat
        m.framebufferOnly = true
        m.presentsWithTransaction = true
        m.maximumDrawableCount = 3
        m.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        m.device = MetalCore.shared?.device
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        draw()
    }

    private func draw() {
        guard let core = MetalCore.shared, let build, window != nil else { return }
        let size = bounds.size
        guard size.width >= 1, size.height >= 1 else { return }
        let lagStart = LagFinder.on ? CACurrentMediaTime() : 0
        defer { if LagFinder.on { LagFinder.add(.waveforms, seconds: CACurrentMediaTime() - lagStart) } }
        // Pixels per point: the screen's, lower only for a view wider than a texture can be.
        let screen = window?.screen.scale ?? traitCollection.displayScale
        let scale = min(max(screen, 1), core.maxSide / max(size.width, size.height))
        let pixels = CGSize(width: (size.width * scale).rounded(.up), height: (size.height * scale).rounded(.up))
        if metal.contentsScale != scale { metal.contentsScale = scale }
        if metal.drawableSize != pixels { metal.drawableSize = pixels }

        DrawBatch.build(build(size), size: size, scale: scale, color: { core.rgba($0) }, into: &prims, packs: &packs)

        // Never wait for the GPU: if all three buffers are still in use, draw on the next pass.
        guard inFlight.wait(timeout: .now()) == .success else {
            DispatchQueue.main.async { [weak self] in self?.setNeedsLayout() }
            return
        }
        var committed = false
        defer { if !committed { inFlight.signal() } }

        let bytes = max(1, prims.count) * MemoryLayout<DrawPrim>.stride
        if (buffers[nextBuffer]?.length ?? 0) < bytes {
            let grown = max(bytes, (buffers[nextBuffer]?.length ?? 0) * 2, 64 * MemoryLayout<DrawPrim>.stride)
            buffers[nextBuffer] = core.device.makeBuffer(length: grown, options: .storageModeShared)
        }
        guard let buffer = buffers[nextBuffer] else { return }
        nextBuffer = (nextBuffer + 1) % buffers.count
        if !prims.isEmpty {
            prims.withUnsafeBytes { buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        }
        if coverage?.width != Int(pixels.width) || coverage?.height != Int(pixels.height) {
            func target(_ format: MTLPixelFormat) -> MTLTexture? {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: Int(pixels.width),
                                                                 height: Int(pixels.height), mipmapped: false)
                d.usage = .renderTarget
                d.storageMode = .memoryless
                return core.device.makeTexture(descriptor: d)
            }
            coverage = target(MetalCore.coverageFormat)
            masks = target(MetalCore.maskFormat)
        }
        guard let coverage, let masks, let drawable = metal.nextDrawable(),
              let commands = core.queue.makeCommandBuffer() else { return }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[1].texture = coverage
        pass.colorAttachments[1].loadAction = .clear
        pass.colorAttachments[1].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[1].storeAction = .dontCare
        pass.colorAttachments[2].texture = masks
        pass.colorAttachments[2].loadAction = .clear
        pass.colorAttachments[2].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[2].storeAction = .dontCare
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        var frame = DBFrameData(sizePx: SIMD2(Float(pixels.width), Float(pixels.height)), scale: Float(scale), pad: crayonPaper ? 1 : 0)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.setFragmentBuffer(buffer, offset: 0, index: 0)
        encoder.setVertexBytes(&frame, length: MemoryLayout<DBFrameData>.stride, index: 1)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<DBFrameData>.stride, index: 1)
        for pack in packs {
            for run in pack.runs {
                var first = UInt32(run.first)
                encoder.setRenderPipelineState(run.stroke ? core.strokes : core.fills)
                encoder.setVertexBytes(&first, length: MemoryLayout<UInt32>.stride, index: 2)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: run.count)
            }
            var data = DBPackData(pack)
            encoder.setRenderPipelineState(core.composite)
            encoder.setVertexBytes(&data, length: MemoryLayout<DBPackData>.stride, index: 2)
            encoder.setFragmentBytes(&data, length: MemoryLayout<DBPackData>.stride, index: 2)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
        let done = inFlight
        commands.addCompletedHandler { _ in done.signal() }
        commands.commit()
        committed = true
        // Shown with the transaction that lays the view out (presentsWithTransaction).
        commands.waitUntilScheduled()
        drawable.present()
    }
}
