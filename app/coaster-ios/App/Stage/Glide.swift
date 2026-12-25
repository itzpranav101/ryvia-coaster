import simd

struct Glide {
    private(set) var value: Float
    private(set) var velocity: Float = 0
    var goal: Float
    var time: Float
    var firm: Float

    init(_ value: Float, time: Float = 0.9, firm: Float = 1) { self.value = value; goal = value; self.time = time; self.firm = firm }

    mutating func step(_ dt: Float) {
        guard !isStill else { value = goal; velocity = 0; return }
        let w = 6.2 / max(time, 0.01), x = value - goal
        if firm < 1 {
            let q = w * (1 - firm * firm).squareRoot(), k = firm * w, a = (velocity + k * x) / q, e = exp(-k * dt), co = cos(q * dt), si = sin(q * dt)
            value = goal + (x * co + a * si) * e; velocity = ((a * q - k * x) * co - (x * q + k * a) * si) * e
            return
        }
        let c = velocity + w * x, e = exp(-w * dt)
        value = goal + (x + c * dt) * e
        velocity = (velocity - w * c * dt) * e
    }
    mutating func jump(to v: Float) { value = v; goal = v; velocity = 0 }
    mutating func push(_ v: Float) { velocity += v }
    mutating func nudge(by d: Float, speed v: Float) { value += d; velocity += v }
    mutating func rebase(by d: Float) { value += d; goal += d }
    var isStill: Bool { let e = max(abs(goal), 1) * 2e-5; return abs(value - goal) < e && abs(velocity) < 5 * e }
}

struct CameraGlide {
    private var g: [Glide]
    private var swing = Glide(0, time: 0.55), back = Glide(0, time: 0.65), arcs = true
    private static let share: [Float] = [0.94, 1, 1, 1.14, 1, 1.20, 0.96, 0.90, 0.90]
    init(_ c: StageCamera) { g = Self.list(c).map { Glide($0) } }

    private static func list(_ c: StageCamera) -> [Float] { [c.target.x, c.target.y, c.target.z, c.azimuth, c.elevation, log(c.distance), log(c.lens * c.distance), c.shift.x, c.shift.y] }
    mutating func go(_ c: StageCamera, time: Float, arc: Bool = true) {
        arcs = arc
        for (i, v) in Self.list(c).enumerated() { g[i].goal = i == 3 ? g[3].value + (v - g[3].value).remainder(dividingBy: 2 * .pi) : v; g[i].time = time * (arc ? Self.share[i] : 1) }
    }
    mutating func jump(to c: StageCamera) { for (i, v) in Self.list(c).enumerated() { g[i].jump(to: v) }; swing.jump(to: 0); back.jump(to: 0) }
    mutating func take(azimuth a: Glide, elevation e: Glide) { g[3].nudge(by: a.value, speed: a.velocity); g[4].nudge(by: e.value, speed: e.velocity) }
    mutating func step(_ dt: Float) {
        for i in g.indices { g[i].step(dt) }
        let side = g[0].velocity, rise = g[4].velocity, wide = g[6].velocity
        swing.goal = arcs ? simd_clamp(0.045 * rise + 0.030 * wide - 0.00010 * side, -0.12, 0.12) : 0
        back.goal = arcs ? min(0.00007 * abs(side) + 0.022 * abs(g[3].velocity), 0.07) : 0
        swing.step(dt); back.step(dt)
    }
    var isStill: Bool { g.allSatisfy(\.isStill) && swing.isStill && back.isStill }
    var speed: Float { g[0].velocity }
    var now: StageCamera {
        StageCamera(target: [g[0].value, g[1].value, g[2].value], azimuth: g[3].value + swing.value, elevation: g[4].value, distance: exp(g[5].value + back.value), lens: exp(g[6].value - g[5].value), shift: [g[7].value, g[8].value])
    }
}
