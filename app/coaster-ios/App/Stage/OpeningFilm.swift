import Foundation
import simd

enum OpeningFilm {
    static let length = 8.0
    static let touch = 1.95, edge = 2.80, light = 3.02

    struct Picture {
        var camera: StageCamera
        var studio: Float, night: Float
        var sweep: Float
        var twist: Float
        var writing: Float
        var lights: [SIMD3<Float>]
        var liquid: StageLiquid
    }


    private struct Key { var t: Double, wide: Float, far: Float, az: Float, el: Float, z: Float, up: Float, near: Float = 0 }
    private static let walk: [Key] = [
        Key(t: 0.00, wide: 11, far: 170, az: -1.15, el: 0.11, z: 33, up: 0),
        Key(t: 1.00, wide: 11.5, far: 170, az: -0.86, el: 0.15, z: 33, up: 0),
        Key(t: 1.55, wide: 12.8, far: 172, az: -0.63, el: 0.19, z: 25.2, up: 0),
        Key(t: 1.78, wide: 14.8, far: 173.5, az: -0.53, el: 0.217, z: 20, up: 0),
        Key(t: 1.95, wide: 18, far: 175, az: -0.45, el: 0.24, z: 14, up: 0),
        Key(t: 3.05, wide: 66, far: 400, az: 0.45, el: 0.40, z: 11, up: 0.02),
        Key(t: 4.45, wide: 40, far: 310, az: 2.20, el: 0.17, z: 12, up: 0.06, near: 22),
        Key(t: 5.60, wide: 60, far: 460, az: 4.10, el: 0.42, z: 10, up: 0.10, near: 6),
        Key(t: 6.80, wide: 74, far: 690, az: 5.80, el: 0.84, z: 9, up: 0.20),
    ]
    private static func through(_ t: [Double], _ v: [Double], at x: Double) -> Double {
        let n = t.count; var m = [Double](repeating: 0, count: n), c = m, d = m
        c[0] = 0; d[0] = 0
        for i in 1..<n {
            let h = t[i] - t[i - 1]
            if i < n - 1 {
                let k = t[i + 1] - t[i], a = h / 6, b = (h + k) / 3, e = k / 6, r = (v[i + 1] - v[i]) / k - (v[i] - v[i - 1]) / h
                let q = b - a * c[i - 1]; c[i] = e / q; d[i] = (r - a * d[i - 1]) / q
            } else { let a = h / 6, b = h / 3, r = -(v[i] - v[i - 1]) / h, q = b - a * c[i - 1]; d[i] = (r - a * d[i - 1]) / q }
        }
        m[n - 1] = d[n - 1]; for i in stride(from: n - 2, through: 0, by: -1) { m[i] = d[i] - c[i] * m[i + 1] }
        let x = min(max(x, t[0]), t[n - 1]), i = max(1, t.firstIndex { $0 >= x } ?? n - 1), h = t[i] - t[i - 1], a = (t[i] - x) / h, b = (x - t[i - 1]) / h
        return a * v[i - 1] + b * v[i] + ((a * a * a - a) * m[i - 1] + (b * b * b - b) * m[i]) * h * h / 6
    }
    private static func camera(_ t: Double, to end: StageCamera) -> StageCamera {
        let round = 2 * Float.pi, last = end.azimuth + round, times = walk.map(\.t) + [length]
        func track(_ f: (Key) -> Float, _ e: Float) -> Float { Float(through(times, walk.map { Double(f($0)) } + [Double(e)], at: t)) }
        let far = exp(track({ log($0.far) }, log(end.distance))), wide = exp(track({ log($0.wide) }, log(end.lens * end.distance)))
        var az = track({ $0.az }, last); if t >= length { az = end.azimuth }
        let near = track({ $0.near }, 0), side = SIMD2<Float>(sin(az), -cos(az)) * near
        return StageCamera(target: [end.target.x + side.x, end.target.y + side.y, track({ $0.z }, end.target.z)], azimuth: az, elevation: track({ $0.el }, end.elevation), distance: far, lens: wide / far, shift: [end.shift.x * Float(ease(6, length, t)), track({ $0.up }, end.shift.y)])
    }


    static func ease(_ a: Double, _ b: Double, _ t: Double) -> Double { let x = min(max((t - a) / (b - a), 0), 1); return x * x * x * (x * (x * 6 - 15) + 10) }

    private static func liquid(_ t: Double, _ own: SIMD3<Float>) -> StageLiquid {
        var l = StageLiquid(), size: Float = 3.5
        let since = t - touch
        l.isLiquid = true
        let fall = min(max(t / touch, 0), 1), high = 23 * (1 - pow(fall, 3.4))
        let gone = Float(ease(touch - 0.01, touch + 0.16, t)); size *= 1 - gone
        l.stretch = 1 + 0.12 * Float(pow(fall, 2)) + Float(sin(t * 8.5) * 0.085 * (1 - 0.6 * fall))
        l.drop = [0, 0, 10.75 + Float(high) + 3.5 * (1 + 0.12 * Float(fall)) * (1 - 1.6 * gone), size]
        let hop = (since - 0.20) / 0.62
        if hop > 0, hop < 1 { l.drop = [0, 0, 10.75 + Float(11 * 4 * hop * (1 - hop)) - 0.6, 1.25 * Float(ease(0, 0.18, hop) * (1 - ease(0.93, 1, hop)))]; l.stretch = 1 + 0.35 * Float(pow(1 - hop, 3)) + 0.06 * Float(sin(hop * 30)) }
        let run = min(max(since / (edge - touch), 0), 1.35)
        l.ring = since <= 0 ? 0 : Float(43.5 * (1 - pow(1 - min(run / 1.35, 1), 1.9)) / (1 - pow(1 - 1 / 1.35, 1.9)))
        l.bead = since <= 0 ? 0 : 0.7 + 2.0 * Float(ease(0, 0.95, since))
        l.form = Float(ease(edge - 0.06, edge + 0.50, t))
        let up = max(0, t - edge)
        l.rise = Float(1 - exp(-3.6 * up) * (cos(9.4 * up) + 0.38 * sin(9.4 * up)))
        l.sway = Float(2.6 * exp(-2.1 * up) * ease(0, 0.4, up)); l.phase = Float(7.5 * up)
        l.water = since <= 0 ? 0 : Float(exp(-1.05 * since)); l.age = Float(max(0, since)); l.sea = 1 - Float(ease(touch + 0.35, edge + 0.05, t))
        let p = t - light
        l.pulse = p <= 0 ? 0 : Float(46 + 330 * (1 - exp(-1.9 * p)) + 420 * p * p); l.pulseLight = p <= 0 ? own * Float(0.9 * ease(0, 0.06, since) * (1 - ease(0.75, 1.05, since))) : simd_mix(SIMD3(repeating: 1), own, SIMD3(repeating: 0.7)) * Float(0.36 * exp(-2.3 * p) * ease(0, 0.12, p) * (1 - ease(0.30, 0.70, p)))
        let still = Float(ease(5.0, 5.8, t)); l.rise += (1 - l.rise) * still; l.sway *= 1 - still; l.water *= 1 - still; l.satin = Float(ease(3.2, 5.6, t))
        if t >= 5.8 { l = StageLiquid() }
        return l
    }
    private static func byDay(_ night: StageLiquid, _ t: Double) -> StageLiquid {
        var l = night
        l.haze = Float(1 - ease(0.04, 1.05, t)); l.flags = Float(1 - ease(5.6, 7.3, t))
        guard l.isLiquid else { return l }
        l.milk = 1; l.sea = 1 - Float(ease(edge - 0.10, edge + 0.42, t)); l.glass = 43 * Float(ease(edge - 0.10, edge + 0.55, t))
        return l
    }

    private static func colour(_ h: Double, _ s: Float) -> SIMD3<Float> {
        let p = SIMD3<Double>(0, 2 / 3.0, 1 / 3.0).map3 { k in abs(((h + k).truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1) * 6 - 3) }
        return SIMD3<Double>(p).map3 { let c = min(max($0 - 1, 0), 1), m = 1 - Double(s) * (1 - c); return pow(m, 2.4) }.asFloat
    }
    private static func lights(_ t: Double, _ own: [SIMD3<Float>], _ night: Bool) -> [SIMD3<Float>] {
        guard t > light else { return Array(repeating: .zero, count: 16) }
        let run = (t - light) / 0.42 * 1.25, open = night ? Float(ease(light + 0.30, light + 1.05, t)) : 1, back = (t - 5.75) / 0.95 * 1.45, turn = (t - light) * 0.34
        let flash = Float(0.9 * exp(-5.5 * max(0, t - light - 0.30)))
        return (0..<16).map { i in
            let from = abs(Double(i < 8 ? i : 15 - i) + 0.5) / 8, on = Float(ease(0, 1, (run - from) / 0.24))
            let white = SIMD3<Float>(0.80, 0.90, 1.0) * (1.0 + flash), every = colour(Double(i) / 16 - turn, 0.95) * 1.15
            let close = Float(ease(0, 1, (back - from) / 0.42))
            if close >= 1, own.indices.contains(i) { return own[i] }
            let mine = simd_mix(simd_mix(white, every, SIMD3(repeating: open)), own.indices.contains(i) ? own[i] : .zero, SIMD3(repeating: close))
            return mine * on
        }
    }

    static let shortEnd = 0.85
    static func cutShort(at time: Double, since: Double, end: StageCamera, own: [SIMD3<Float>], night: Bool) -> Picture {
        let gone = since > 0.22, k = Float(gone ? ease(0.22, 0.80, since) : 1 - ease(0, 0.22, since))
        var p = picture(at: gone ? length : time, end: end, own: own, night: night)
        guard night else { p.liquid.haze = 1 - k * (1 - p.liquid.haze); p.lights = p.lights.map { $0 * k }; return p }
        p.studio *= k; p.lights = p.lights.map { $0 * k }; p.liquid.pulseLight *= k; p.writing *= k
        return p
    }

    static func picture(at time: Double, end: StageCamera, own: [SIMD3<Float>], night: Bool) -> Picture {
        let t = min(max(time, 0), length), l = liquid(t, own.first ?? .zero)
        return Picture(camera: camera(t, to: end), studio: night ? Float(ease(0.05, 1.2, t)) : 1, night: night ? 1 : 0, sweep: t < 3.1 ? Float(-1.62 + t * 1.15) : -9,
                       twist: Float(-1 + ease(5.0, 7.3, t)) * .pi, writing: Float(ease(7.35, 7.95, t)), lights: lights(t, own, night), liquid: night ? l : byDay(l, t))
    }
}

private extension SIMD3 where Scalar == Double {
    func map3(_ f: (Double) -> Double) -> SIMD3<Double> { SIMD3(f(x), f(y), f(z)) }
    var asFloat: SIMD3<Float> { SIMD3<Float>(Float(x), Float(y), Float(z)) }
}
