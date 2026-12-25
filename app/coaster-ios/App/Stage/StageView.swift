import Metal
import QuartzCore
import SwiftUI
import Synchronization
import UIKit

struct StageView: UIViewRepresentable {
    let director: StageDirector
    func makeUIView(context: Context) -> StageCanvas { StageCanvas(director: director) }
    func updateUIView(_ view: StageCanvas, context: Context) {}
}

final class StageCanvas: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    private var metal: CAMetalLayer { layer as! CAMetalLayer }
    private let director: StageDirector
    private let plate: StagePlate?, queue: MTLCommandQueue?, face: DiscFace?
    private var link: CADisplayLink?
    private var idleSince: CFTimeInterval = 0
    private var unseen = false
    private let free = DispatchSemaphore(value: 2)
    private nonisolated final class Watch: Sendable { let time = Mutex(0.0) }
    private let watch = Watch()
    #if targetEnvironment(simulator)
    private static let colour = MTLPixelFormat.bgra8Unorm, space = CGColorSpace.sRGB
    #else
    private static let colour = MTLPixelFormat.bgr10_xr, space = CGColorSpace.extendedSRGB
    #endif

    init(director: StageDirector) {
        self.director = director
        let device = MTLCreateSystemDefaultDevice(), q = device?.makeCommandQueue()
        queue = q
        if let device, let q, let text = Bundle.main.url(forResource: "Stage", withExtension: "shader").flatMap({ try? String(contentsOf: $0, encoding: .utf8) }), let library = try? device.makeLibrary(source: text, options: nil), let url = Bundle.main.url(forResource: "coaster", withExtension: "mesh"), let mesh = try? Data(contentsOf: url) {
            plate = try? StagePlate(device: device, library: library, mesh: mesh, colour: Self.colour)
            face = DiscFace(device: device, queue: q, count: 8)
        } else { plate = nil; face = nil }
        super.init(frame: .zero)
        metal.device = device; metal.pixelFormat = Self.colour; metal.framebufferOnly = true; metal.isOpaque = true; metal.maximumDrawableCount = 3
        metal.colorspace = CGColorSpace(name: Self.space)
        backgroundColor = .black; isUserInteractionEnabled = false; isAccessibilityElement = false; accessibilityElementsHidden = true
        NotificationCenter.default.addObserver(self, selector: #selector(sleep), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(wake), name: UIApplication.willEnterForegroundNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func sleep() { link?.isPaused = true; plate?.isAway = true; director.rest(true) }
    @objc private func wake() { plate?.isAway = false; plate?.forget(); link?.isPaused = false; director.rest(false) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        link?.invalidate(); link = nil; plate?.forget()
        guard window != nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick)); l.add(to: .main, forMode: .common); link = l
        pace(fast: true)
    }
    private func pace(fast: Bool, glowing: Bool = false) {
        let top = Float(window?.screen.maximumFramesPerSecond ?? 60)
        link?.preferredFrameRateRange = fast ? CAFrameRateRange(minimum: 60, maximum: top, preferred: min(top, 120)) : glowing ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60) : CAFrameRateRange(minimum: 24, maximum: 40, preferred: 30)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, metal.device != nil else { return }
        let k = min(window?.screen.nativeScale ?? 3, 3), size = CGSize(width: (bounds.width * k).rounded(), height: (bounds.height * k).rounded())
        if size != metal.drawableSize { metal.contentsScale = k; metal.drawableSize = size }
        plate?.resize(width: Int(size.width), height: Int(size.height))
        director.resize(aspect: Float(size.height / size.width))
    }

    @objc private func tick(_ l: CADisplayLink) {
        guard let plate, let queue, let face, free.wait(timeout: .now()) == .success else { return }
        let now = l.targetTimestamp, p = director.picture(at: now)
        for (n, t) in p.texts.enumerated() { face.set(t, on: n, at: now) }
        let rolling = face.update(at: now) { p.seen.contains($0) }
        if p.lively || rolling { idleSince = now }
        pace(fast: now - idleSince < 0.4, glowing: p.glowing)
        plate.took(watch.time.withLock { let t = $0; $0 = 0; return t }, of: l.targetTimestamp - l.timestamp)
        unseen = unseen || face.isWritten
        guard plate.isWanted(p.scene, coasters: p.coasters, written: unseen), let drawable = metal.nextDrawable(), let commands = queue.makeCommandBuffer() else { free.signal(); return }
        unseen = false
        plate.draw(p.scene, coasters: p.coasters, faces: face.texture, changing: face.changing, on: drawable.texture, in: commands)
        let free = self.free, watch = self.watch
        commands.addCompletedHandler { @Sendable c in let t = c.gpuEndTime - c.gpuStartTime; watch.time.withLock { $0 = t }; free.signal() }
        commands.present(drawable); commands.commit()
    }
}
