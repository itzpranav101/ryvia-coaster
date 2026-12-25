import Foundation
import Metal
import simd

struct StageCamera: Equatable {
    var target: SIMD3<Float> = [0, 0, 8]
    var azimuth: Float = 0
    var elevation: Float = 0.86
    var distance: Float = 790
    var lens: Float = 0.105
    var shift: SIMD2<Float> = .zero

    func basis() -> (eye: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>, ahead: SIMD3<Float>) {
        let ce = cos(elevation), se = sin(elevation), ca = cos(azimuth), sa = sin(azimuth)
        let ahead = SIMD3<Float>(-sa * ce, ca * ce, -se), right = SIMD3<Float>(ca, sa, 0)
        return (target - ahead * distance, right, cross(right, ahead), ahead)
    }

    func project(_ p: SIMD3<Float>, aspect: Float) -> SIMD2<Float> {
        let b = basis(), d = p - b.eye, w = max(dot(d, b.ahead), 1)
        return SIMD2(dot(d, b.right) / (w * lens), dot(d, b.up) / (w * lens * aspect)) + shift
    }
}

struct StageCoaster: Equatable {
    var x: Float = 0, y: Float = 0
    var twist: Float = 0
    var presence: Float = 1
    var writing: Float = 1, face: Int = 0
    var dip: Float = 0
    var lights = [SIMD3<Float>](repeating: .zero, count: 16)
}

struct StageLiquid: Equatable {
    var isLiquid = false
    var form: Float = 1, ring: Float = 50, bead: Float = 0
    var rise: Float = 1, sway: Float = 0, phase: Float = 0
    var drop = SIMD4<Float>.zero, stretch: Float = 1
    var water: Float = 0, age: Float = 0, satin: Float = 1
    var sea: Float = 0
    var pulse: Float = 0, pulseLight = SIMD3<Float>.zero
    var haze: Float = 0, flags: Float = 0, glass: Float = 0, milk: Float = 0
}

struct StageScene: Equatable {
    var camera = StageCamera()
    var night: Float = 0
    var studio: Float = 1
    var sweep: Float = -9
    var dial: Float = 0, dialShare: Float = 0, dialMarks: Float = 60, dialLongEvery: Float = 5, dialGrow: Float = 1
    var dialTop = false
    var dialOn = 0
    var dialColour: SIMD3<Float> = [1, 0.4, 0.1]
    var seconds: Float = 0
    var liquid = StageLiquid()
    var cut: Float?
}

enum StagePaper {
    static let dayTop = SIMD3<Float>(1.80, 1.815, 1.86), dayLow = SIMD3<Float>(1.62, 1.635, 1.68), dayDesk = SIMD3<Float>(1.70, 1.715, 1.76)
    static let nightTop = SIMD3<Float>(0.0030, 0.0032, 0.0039), nightLow = SIMD3<Float>(0.0040, 0.0043, 0.0051), nightDesk = SIMD3<Float>(0.155, 0.158, 0.168)
}

final class StageRenderer {
    private struct Frame {
        var viewProj = simd_float4x4()
        var eye = SIMD4<Float>(), right = SIMD4<Float>(), up = SIMD4<Float>(), ahead = SIMD4<Float>(), shift = SIMD4<Float>()
        var room = SIMD4<Float>(), dial = SIMD4<Float>(), dialColour = SIMD4<Float>()
        var skyTop = SIMD4<Float>(), skyLow = SIMD4<Float>(), paper = SIMD4<Float>()
        var shape = SIMD4<Float>(), wave = SIMD4<Float>(), drop = SIMD4<Float>(), water = SIMD4<Float>(), pulse = SIMD4<Float>(), day = SIMD4<Float>()
    }
    static let mostCoasters = 4
    private static let coasterVectors = 18

    let device: MTLDevice
    private struct Tools { let desk, shell, disc, foot, drop: MTLRenderPipelineState }
    private let screen: Tools, deep: Tools?
    private let deskDepth: MTLDepthStencilState, solidDepth: MTLDepthStencilState
    private let glow: MTLRenderPipelineState, glowMap: MTLTexture
    private var glowOf = [[SIMD3<Float>]?](repeating: nil, count: StageRenderer.mostCoasters)
    private static let glowPixels = 320
    private let vertices: MTLBuffer, indices: MTLBuffer, indexCount: Int

    enum Trouble: Error { case mesh, state }

    static let deepColour = MTLPixelFormat.rgba16Float
    init(device: MTLDevice, library: MTLLibrary, mesh: Data, colour: MTLPixelFormat, samples: Int, deep: Bool = false) throws {
        self.device = device
        guard mesh.count > 8 else { throw Trouble.mesh }
        let head = mesh.withUnsafeBytes { ($0.loadUnaligned(fromByteOffset: 0, as: UInt32.self), $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self)) }
        let vertexBytes = Int(head.0) * 24, indexBytes = Int(head.1) * 4
        guard mesh.count == 8 + vertexBytes + indexBytes,
              let v = mesh.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress! + 8, length: vertexBytes, options: .storageModeShared) }),
              let i = mesh.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress! + 8 + vertexBytes, length: indexBytes, options: .storageModeShared) })
        else { throw Trouble.mesh }
        vertices = v; indices = i; indexCount = Int(head.1)

        func tools(_ colour: MTLPixelFormat) throws -> Tools {
            func pipeline(_ name: String) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = library.makeFunction(name: name + "Vertex"); d.fragmentFunction = library.makeFunction(name: name + "Fragment")
                d.colorAttachments[0].pixelFormat = colour; d.depthAttachmentPixelFormat = .depth32Float; d.rasterSampleCount = samples
                return try device.makeRenderPipelineState(descriptor: d)
            }
            return Tools(desk: try pipeline("desk"), shell: try pipeline("shell"), disc: try pipeline("disc"), foot: try pipeline("foot"), drop: try pipeline("drop"))
        }
        let g = MTLRenderPipelineDescriptor()
        g.vertexFunction = library.makeFunction(name: "glowVertex"); g.fragmentFunction = library.makeFunction(name: "glowFragment"); g.colorAttachments[0].pixelFormat = .rgba16Float
        glow = try device.makeRenderPipelineState(descriptor: g)
        let m = MTLTextureDescriptor()
        m.textureType = .type2DArray; m.pixelFormat = .rgba16Float; m.width = Self.glowPixels; m.height = Self.glowPixels; m.arrayLength = Self.mostCoasters; m.usage = [.renderTarget, .shaderRead]; m.storageMode = .private
        guard let map = device.makeTexture(descriptor: m) else { throw Trouble.state }
        glowMap = map
        screen = try tools(colour); self.deep = deep ? try tools(Self.deepColour) : nil
        func depth(_ compare: MTLCompareFunction, write: Bool) throws -> MTLDepthStencilState {
            let d = MTLDepthStencilDescriptor(); d.depthCompareFunction = compare; d.isDepthWriteEnabled = write
            guard let s = device.makeDepthStencilState(descriptor: d) else { throw Trouble.state }
            return s
        }
        deskDepth = try depth(.always, write: false); solidDepth = try depth(.less, write: true)
    }

    static func view(_ camera: StageCamera, aspect: Float) -> simd_float4x4 {
        let b = camera.basis(), near: Float = 60, far: Float = 4000, k = far / (far - near)
        func row(_ v: SIMD3<Float>, _ s: Float) -> SIMD4<Float> { SIMD4(v * s, -dot(v, b.eye) * s) }
        let w = row(b.ahead, 1), x = row(b.right, 1 / camera.lens) + w * camera.shift.x, y = row(b.up, 1 / (camera.lens * aspect)) + w * camera.shift.y
        var z = w * k; z.w -= near * k
        return simd_float4x4(rows: [x, y, z, w])
    }

    private func addUpLights(_ coasters: [StageCoaster], in commands: MTLCommandBuffer) {
        for (n, c) in coasters.enumerated() where glowOf[n] != c.lights {
            glowOf[n] = c.lights
            let p = MTLRenderPassDescriptor()
            p.colorAttachments[0].texture = glowMap; p.colorAttachments[0].slice = n; p.colorAttachments[0].loadAction = .dontCare; p.colorAttachments[0].storeAction = .store
            guard let e = commands.makeRenderCommandEncoder(descriptor: p) else { continue }
            let led = (0..<16).map { SIMD4($0 < c.lights.count ? c.lights[$0] : .zero, 0) }
            e.setRenderPipelineState(glow); e.setFragmentBytes(led, length: 16 * MemoryLayout<SIMD4<Float>>.stride, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
        }
    }

    struct Layer { var moved = SIMD2<Float>.zero; var changing: Set<Int> = [] }

    func draw(_ scene: StageScene, coasters all: [StageCoaster], faces: MTLTexture?, size: SIMD2<Float>, layer: Layer? = nil, pass: MTLRenderPassDescriptor, in commands: MTLCommandBuffer) {
        var scene = scene; let tools = layer == nil ? screen : deep ?? screen
        if let layer { scene.camera.shift += layer.moved * SIMD2(2, -2) / size }
        let coasters = Array(all.prefix(Self.mostCoasters)), camera = scene.camera, b = camera.basis(), aspect = size.y / size.x
        let tx = camera.lens, ty = camera.lens * aspect
        func frame(_ night: Float) -> Frame {
        var f = Frame()
        f.viewProj = Self.view(camera, aspect: aspect)
        f.eye = SIMD4(b.eye, Float(coasters.count)); f.right = SIMD4(b.right, tx); f.up = SIMD4(b.up, ty); f.ahead = SIMD4(b.ahead, scene.dialTop ? 0.5 : 0)
        f.shift = SIMD4(camera.shift.x, camera.shift.y, scene.seconds, Float(scene.dialOn))
        f.room = SIMD4(night, scene.studio, scene.sweep, simd_mix(0.95, 2.0, night))
        f.dial = SIMD4(scene.dial, scene.dialShare, scene.dialMarks, scene.dialLongEvery)
        f.dialColour = SIMD4(scene.dialColour, scene.dialGrow)
        let lit = scene.studio, t = SIMD3<Float>(repeating: night)
        f.skyTop = SIMD4(simd_mix(StagePaper.dayTop, StagePaper.nightTop, t) * lit, 1)
        f.skyLow = SIMD4(simd_mix(StagePaper.dayLow, StagePaper.nightLow, t) * lit, 1)
        if let layer { f.skyLow.w = 2 + layer.moved.x; f.skyTop.w = 2 + layer.moved.y }
        f.paper = SIMD4(simd_mix(StagePaper.dayDesk, StagePaper.nightDesk, t), 1)

        let q = scene.liquid
        f.shape = SIMD4(q.form, q.ring, q.bead, q.rise); f.wave = SIMD4(q.sway, q.phase, q.stretch, q.isLiquid ? 1 : 0); f.drop = q.drop
        f.water = SIMD4(q.water, q.age, q.satin, q.sea); f.pulse = SIMD4(q.pulseLight, q.pulse); f.day = SIMD4(q.haze, q.flags, q.glass, q.milk)
        return f
        }

        var packed = [SIMD4<Float>](repeating: .zero, count: Self.coasterVectors * Self.mostCoasters)
        for (n, c) in coasters.enumerated() {
            let o = n * Self.coasterVectors
            packed[o] = SIMD4(c.x, c.y, cos(-c.twist), sin(-c.twist))
            packed[o + 1] = SIMD4(c.presence, c.writing, Float(c.face) + (layer?.changing.contains(c.face) == true ? 0.5 : 0), c.dip)
            for i in 0..<min(16, c.lights.count) { packed[o + 2 + i] = SIMD4(c.lights[i], 0) }
        }
        addUpLights(coasters, in: commands)
        guard let e = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        e.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(size.x), height: Double(size.y), znear: 0, zfar: 1))
        e.setFragmentTexture(glowMap, index: 1)
        let bytes = packed.count * MemoryLayout<SIMD4<Float>>.stride
        e.setVertexBytes(packed, length: bytes, index: 1); e.setFragmentBytes(packed, length: bytes, index: 1)
        e.setFrontFacing(.counterClockwise); e.setCullMode(.none)
        func paint(_ night: Float) {
            var f = frame(night)
            e.setVertexBytes(&f, length: MemoryLayout<Frame>.stride, index: 0); e.setFragmentBytes(&f, length: MemoryLayout<Frame>.stride, index: 0)
            e.setDepthStencilState(deskDepth); e.setRenderPipelineState(tools.desk)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            if !coasters.isEmpty {
                e.setDepthStencilState(solidDepth)
                e.setRenderPipelineState(tools.shell); e.setVertexBuffer(vertices, offset: 0, index: 2)
                e.drawIndexedPrimitives(type: .triangle, indexCount: indexCount, indexType: .uint32, indexBuffer: indices, indexBufferOffset: 0, instanceCount: coasters.count)
                if scene.liquid.isLiquid, scene.liquid.drop.w > 0.01 { e.setRenderPipelineState(tools.drop); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 64 * 32 * 6) }
                if scene.liquid.sea < 0.5 { e.setRenderPipelineState(tools.foot); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 96 * 6, instanceCount: coasters.count) }
                if let faces { e.setRenderPipelineState(tools.disc); e.setFragmentTexture(faces, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 96 * 3, instanceCount: coasters.count) }
            }
        }
        if let cut = scene.cut {
            let w = Int(size.x), h = Int(size.y), x = min(max(Int((cut * size.x).rounded()), 0), w)
            if x > 0 { e.setScissorRect(MTLScissorRect(x: 0, y: 0, width: x, height: h)); paint(0) }
            if x < w { e.setScissorRect(MTLScissorRect(x: x, y: 0, width: w - x, height: h)); paint(1) }
        } else { paint(scene.night) }
        e.endEncoding()
    }
}

final class StagePlate {
    static let steps: [Float] = [1, 0.87, 0.75]
    private static let samples = 4, enough = 32

    private struct Blend {
        var before = simd_float4x4()
        var eye = SIMD4<Float>(), right = SIMD4<Float>(), up = SIMD4<Float>(), ahead = SIMD4<Float>(), shift = SIMD4<Float>()
        var how = SIMD4<Float>(), size = SIMD4<Float>()
        var disc = (SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>())
    }
    private enum Way { case alone, gliding, still }
    private struct Plan { var way = Way.alone, fresh = true, lit = false, changing: Set<Int> = [] }

    private let device: MTLDevice, renderer: StageRenderer, blend: MTLRenderPipelineState, colour: MTLPixelFormat, grain: Float
    private var width = 0, height = 0
    private var quick: MTLTexture?, deep: MTLTexture?, depth: MTLTexture?, now: MTLTexture?, sums: [MTLTexture] = []
    private var last: (scene: StageScene, coasters: [StageCoaster])?, asked: [StageCoaster] = [], summed = false, count = 0, turn = 0
    private(set) var step = 0
    private var late = 0, early = 0, patience = 240

    init(device: MTLDevice, library: MTLLibrary, mesh: Data, colour: MTLPixelFormat) throws {
        self.device = device; self.colour = colour; grain = 1.6 / (colour == .bgra8Unorm ? 255 : 510)
        renderer = try StageRenderer(device: device, library: library, mesh: mesh, colour: colour, samples: Self.samples, deep: true)
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "deskVertex"); d.fragmentFunction = library.makeFunction(name: "blendFragment")
        d.colorAttachments[0].pixelFormat = StageRenderer.deepColour; d.colorAttachments[1].pixelFormat = colour
        blend = try device.makeRenderPipelineState(descriptor: d)
    }

    func resize(width w: Int, height h: Int) {
        guard w != width || h != height || now == nil else { return }
        width = w; height = h; forget()
        guard !isAway else { return }
        func attachment(_ f: MTLPixelFormat) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
            d.textureType = .type2DMultisample; d.sampleCount = Self.samples; d.usage = .renderTarget
            #if targetEnvironment(simulator)
            d.storageMode = .private
            #else
            d.storageMode = .memoryless
            #endif
            return device.makeTexture(descriptor: d)
        }
        func page() -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: StageRenderer.deepColour, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private; return device.makeTexture(descriptor: d)
        }
        quick = attachment(colour); deep = attachment(StageRenderer.deepColour); depth = attachment(.depth32Float); now = page(); sums = [page(), page()].compactMap(\.self)
    }

    var isAway = false {
        didSet {
            guard isAway != oldValue else { return }
            forget(); if isAway { now = nil; sums = [] } else if width > 0 { resize(width: width, height: height) }
        }
    }

    func forget() { last = nil; summed = false; count = 0 }

    func isWanted(_ scene: StageScene, coasters: [StageCoaster], written: Bool) -> Bool {
        let rests = asked.count == coasters.count && zip(asked, coasters).allSatisfy { $0.lights == $1.lights }; asked = coasters
        guard now != nil else { return false }
        guard !written, let last else { return true }
        let p = plan(scene, coasters, []); guard p.way != .alone, !p.fresh, p.changing.isEmpty else { return true }
        if p.way == .still, !p.lit { return count < Self.enough }
        guard count >= 9, last.scene.dialShare == scene.dialShare, last.scene.dialColour == scene.dialColour else { return true }
        if p.lit, rests { return true }
        for (o, n) in zip(last.coasters, coasters) { for (a, b) in zip(o.lights, n.lights) where simd_reduce_max(simd_abs(a - b)) > 0.0005 + 0.004 * max(simd_reduce_max(a), simd_reduce_max(b)) { return true } }
        return p.way == .gliding && way(from: last.scene.camera, to: scene.camera, coasters) > 0.1
    }

    private func plan(_ scene: StageScene, _ coasters: [StageCoaster], _ changing: Set<Int>) -> Plan {
        guard let last, last.coasters.count == coasters.count, !scene.liquid.isLiquid, !last.scene.liquid.isLiquid else { return Plan() }
        var a = last.scene, p = Plan(way: .still, fresh: !summed, lit: a.dialShare != scene.dialShare || a.dialColour != scene.dialColour, changing: changing)
        a.seconds = scene.seconds; a.camera = scene.camera; a.dialShare = scene.dialShare; a.dialColour = scene.dialColour
        guard a == scene else { return Plan() }
        for (o, n) in zip(last.coasters, coasters) {
            guard o.x == n.x, o.y == n.y, o.twist == n.twist, o.presence == n.presence, o.face == n.face else { return Plan() }
            if o.dip != n.dip || o.writing != n.writing { p.changing.insert(n.face) }
            if o.lights != n.lights { p.lit = true }
        }
        if last.scene.camera != scene.camera {
            guard way(from: last.scene.camera, to: scene.camera, coasters) < 1.5 else { return Plan() }
            p.way = .gliding
        }
        return p
    }
    private func way(from a: StageCamera, to b: StageCamera, _ coasters: [StageCoaster]) -> Float {
        let aspect = Float(height) / Float(max(width, 1)), half = SIMD2(Float(width), Float(height)) / 2
        var most: Float = 0
        for c in coasters { for p in [SIMD3<Float>(-50, -50, 0), [50, -50, 0], [-50, 50, 20], [50, 50, 20]] { let q = p + SIMD3(c.x, c.y, 0); most = max(most, simd_length((a.project(q, aspect: aspect) - b.project(q, aspect: aspect)) * half)) } }
        return most
    }

    func draw(_ scene: StageScene, coasters: [StageCoaster], faces: MTLTexture?, changing: Set<Int>, on screen: MTLTexture, in commands: MTLCommandBuffer) {
        guard let quick, let deep, let depth, let now, sums.count == 2 else { return }
        let p = plan(scene, coasters, changing), k = Self.steps[step], full = SIMD2(Float(width), Float(height)), size = step == 0 ? full : (full * k).rounded(.up)
        let before = last?.scene.camera; last = (scene, coasters)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].loadAction = .dontCare; pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth; pass.depthAttachment.loadAction = .clear; pass.depthAttachment.clearDepth = 1; pass.depthAttachment.storeAction = .dontCare
        if p.way == .alone, step == 0 {
            summed = false; count = 0
            pass.colorAttachments[0].texture = quick; pass.colorAttachments[0].resolveTexture = screen
            renderer.draw(scene, coasters: coasters, faces: faces, size: size, pass: pass, in: commands)
            return
        }

        var share: Float = 1, moved = SIMD2<Float>.zero
        if p.way == .alone || p.fresh { count = 0 } else {
            if p.way == .gliding { count = min(count, 9) } else if p.lit { count = min(count, 13) } else if before != scene.camera || !p.changing.isEmpty { count = min(count, 6) }
            share = 1 / Float(count + 1); turn = (turn + 1) % 1024
            let q = SIMD2<Float>(Float(turn), Float(turn)) * [0.7548777, 0.5698403]; moved = q - q.rounded(.down) - 0.5
        }
        pass.colorAttachments[0].texture = deep; pass.colorAttachments[0].resolveTexture = now
        renderer.draw(scene, coasters: coasters, faces: faces, size: size, layer: .init(moved: moved, changing: p.changing), pass: pass, in: commands)

        var b = Blend(); let c = scene.camera, v = c.basis(), aspect = full.y / full.x
        b.eye = SIMD4(v.eye, 0); b.right = SIMD4(v.right, c.lens); b.up = SIMD4(v.up, c.lens * aspect); b.ahead = SIMD4(v.ahead, 0); b.shift = SIMD4(c.shift.x, c.shift.y, 0, 0)
        if let before { b.before = StageRenderer.view(before, aspect: aspect) }
        b.how = SIMD4(share, p.way == .gliding ? 1 : 0, p.lit ? 1 : 0, grain); b.size = SIMD4(size.x, size.y, full.x, full.y)
        func mark(_ i: Int) -> SIMD4<Float> { coasters.indices.contains(i) && p.changing.contains(coasters[i].face) ? SIMD4(coasters[i].x, coasters[i].y, 1, 0) : .zero }
        b.disc = (mark(0), mark(1), mark(2), mark(3))
        let end = MTLRenderPassDescriptor()
        end.colorAttachments[0].texture = sums[1]; end.colorAttachments[0].loadAction = .dontCare; end.colorAttachments[0].storeAction = .store
        end.colorAttachments[1].texture = screen; end.colorAttachments[1].loadAction = .dontCare; end.colorAttachments[1].storeAction = .store
        guard let e = commands.makeRenderCommandEncoder(descriptor: end) else { return }
        e.setRenderPipelineState(blend); e.setFragmentBytes(&b, length: MemoryLayout<Blend>.stride, index: 0); e.setFragmentTexture(now, index: 0); e.setFragmentTexture(sums[0], index: 1)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
        sums.swapAt(0, 1); summed = true; count += 1
    }

    func took(_ time: Double, of room: Double) {
        guard time > 0, room > 0 else { return }
        late = time > room * 0.85 ? late + 1 : 0
        if late >= 12, step < Self.steps.count - 1 { step += 1; late = 0; early = 0; patience = min(patience * 2, 20_000) }
        guard step > 0 else { return }
        let more = Double(Self.steps[step - 1] / Self.steps[step])
        early = time * more * more < room * 0.6 ? early + 1 : 0
        if early >= patience { step -= 1; early = 0 }
    }
}
