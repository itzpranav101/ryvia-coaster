import Foundation
import simd

enum StageMove: CaseIterable { case sip, lampOn, lampOff, powerOn, powerOff, goal, press, silent, alert }

struct StagePose {
    var all: SIMD8<Float>
    init(turn: Float = 0, dip: Float = 0, push: Float = 0, writing: Float = 0, round: Float = 0, up: Float = 0, away: Float = 0) { all = [turn, dip, push, writing, round, up, away, 0] }
    var turn: Float { all[0] }
    var dip: Float { all[1] }
    var push: Float { all[2] }
    var writing: Float { all[3] }
    var lean: SIMD3<Float> { [all[4], all[5], all[6]] }
}

enum Moves {
    typealias Ring = [SIMD3<Float>]

    static func length(_ m: StageMove) -> Double {
        switch m { case .sip: 1.6; case .lampOn: 1.8; case .lampOff: 1.5; case .powerOn: 1.3; case .powerOff: 0.9; case .goal: 3.2; case .press: 0.7; case .silent: 0.6; case .alert: 1.9 }
    }
    static let turnTime = 3.0
    static func turn(at t: Double) -> Float { 2 * .pi * Float(ease(0.04, turnTime, t)) }


    static func ease(_ a: Double, _ b: Double, _ t: Double) -> Double { OpeningFilm.ease(a, b, t) }
    static func run(_ a: Double, _ b: Double, _ t: Double) -> Double { let x = min(max((t - a) / (b - a), 0), 1); return x * x * (3 - 2 * x) }
    static func swell(_ a: Double, _ top: Double, _ b: Double, _ t: Double) -> Double { t < top ? ease(a, top, t) : 1 - ease(top, b, t) }


    static func pose(_ m: StageMove, at t: Double) -> StagePose {
        func s(_ size: Double, _ a: Double, _ top: Double, _ b: Double) -> Float { Float(size * swell(a, top, b, t)) }
        switch m {
        case .sip: return StagePose(dip: s(0.45, 0, 0.17, 0.70), writing: s(-0.30, 0, 0.28, 1.0) + s(0.14, 0.75, 1.0, 1.6), up: s(-0.022, 0, 0.90, 1.6), away: s(-0.024, 0, 0.95, 1.6))
        case .goal: return StagePose(writing: s(-0.45, 0, 0.75, 2.3) + s(0.16, 2.0, 2.45, 3.2), round: s(0.11, 0, 1.45, 3.2), up: s(-0.10, 0, 1.35, 3.2), away: s(-0.055, 0, 1.70, 3.2))
        case .lampOn: return StagePose(round: s(-0.10, 0, 0.80, 1.8), up: s(-0.055, 0, 0.88, 1.8), away: s(-0.060, 0, 0.95, 1.8))
        case .lampOff: return StagePose(up: s(0.030, 0, 0.55, 1.5), away: s(0.036, 0, 0.60, 1.5))
        case .powerOff: return StagePose(writing: s(-0.55, 0, 0.42, 0.9), away: s(0.020, 0, 0.48, 0.9))
        case .powerOn: return StagePose(writing: s(-0.25, 0, 0.25, 0.8) + s(0.12, 0.5, 0.8, 1.3), away: s(-0.022, 0, 0.70, 1.3))
        case .press: return StagePose(away: s(-0.006, 0, 0.20, 0.7))
        case .silent:
            func shiver(_ a: Double, _ b: Double) -> Double { let x = (t - a) / (b - a); return x <= 0 || x >= 1 ? 0 : sin(x * 4 * .pi) * pow(sin(x * .pi), 2) }
            let x = Float(1.15 * shiver(0, 0.29) + 0.75 * shiver(0.31, 0.60))
            return StagePose(turn: x * 0.005, push: x)
        case .alert: return StagePose(round: s(0.035, 0, 0.75, 1.9), up: s(-0.035, 0, 0.75, 1.9), away: s(-0.036, 0, 0.80, 1.9))
        }
    }


    static let place: [Double] = [11.89, 34.2, 55.8, 78.11, 101.89, 114.07, 155.93, 168.11, 191.89, 214.2, 235.8, 258.11, 281.89, 304.2, 325.8, 348.11].map { $0 / 360 }
    static let from: [Double] = place.map { min($0, 1 - $0) * 2 }
    private static let white = SIMD3<Float>(0.86, 0.93, 1.0)

    static func tint(_ r: Ring, night: Float) -> SIMD3<Float> { let c = r.reduce(white * 0.4, +) + white * (1.9 * strongest(r) * night); return c / max(c.max(), 1e-4) }
    static func strongest(_ r: Ring) -> Float { r.reduce(0) { max($0, $1.max()) } }
    private static func full(_ r: Ring) -> Ring {
        let top = strongest(r), level = min(max(top, 0.35), 1.25), mean = r.reduce(.zero, +), common = simd_mix(white, mean / max(mean.max(), 1e-4), SIMD3(repeating: Float(ease(0.005, 0.10, Double(top)))))
        return r.map { let m = $0.max(); return simd_mix(common, $0 / max(m, 1e-4), SIMD3(repeating: Float(ease(0.02, 0.10, Double(m / max(top, 0.35)))))) * level }
    }

    static func apart(_ a: Ring, _ b: Ring) -> Float {
        zip(a, b).reduce(0) { let p = $1.0.max(), q = $1.1.max(); return max($0, p < 0.02 && q < 0.02 ? 0 : p < 0.02 || q < 0.02 ? 1 : simd_abs($1.0 / p - $1.1 / q).max()) }
    }
    static let patience = 0.85
    static func opening(_ m: StageMove) -> Double? { m == .lampOn ? 1.40 : m == .lampOff ? 1.15 : nil }

    static func lights(_ m: StageMove, at t: Double, since: Double = -1, rest: Ring, held: Ring, lit: Ring, night: Float = 1) -> Ring {
        let own = full(rest), much = 1 / max(1, strongest(rest))
        let white = Self.white * (0.12 + 0.88 * night)
        func each(_ f: (Int, Double) -> SIMD3<Float>) -> Ring { (0..<16).map { f($0, from[$0]) } }
        func up(_ a: Double, _ b: Double) -> Float { Float(ease(a, b, t)) }
        func wave(_ a: Double, _ top: Double, _ b: Double) -> Float { Float(swell(a, top, b, t)) }
        func bump(_ d: Double, _ wide: Double) -> Float { Float(exp(-(d / wide) * (d / wide))) }
        func add(_ base: SIMD3<Float>, _ colour: SIMD3<Float>, _ k: Float, _ pale: Float) -> SIMD3<Float> { base + (colour * k + white * pale) * much }
        switch m {
        case .sip:
            let draw = ease(0, 0.24, t), front = -0.12 + 1.42 * run(0.10, 1.04, t), calmed = SIMD3(repeating: up(0.98, 1.6)), bloom = wave(0.80, 1.06, 1.6), runs = up(0.06, 0.30) * (1 - up(0.92, 1.12)), here = Float(draw) * (1 - up(0.30, 0.90))
            return each { i, f in
                let water = Float(ease(0, 1, (front - f) / 0.24)), stays = Float(1 - draw * 0.94 * ease(-0.05, 0.34, f)), near = here * Float(1 - ease(0.05, 0.40, f)), crest = (bump(front - f - 0.10, 0.115) + 0.75 * bump(front + f - 2.10, 0.115)) * runs
                let filled = simd_mix(own[i], rest[i], calmed), base = simd_mix(rest[i] * stays, filled, SIMD3(repeating: water))
                return add(base, own[i], 0.90 * crest + 0.70 * near + 0.70 * bloom, 0.17 * crest + 0.07 * bloom)
            }
        case .goal:
            let head = -0.20 + 2.26 * run(0, 2.45, t), duck = 0.90 * up(0, 0.40) * (1 - up(1.75, 2.45)), runs = up(0, 0.25) * (1 - up(1.90, 2.50)), bloom = wave(1.75, 2.42, 3.2) * much, mine = full(lit)
            return each { i, _ in
                var tail: Float = 0, tip: Float = 0
                for k in 0...2 {
                    let d = head - place[i] - Double(k)
                    tail = max(tail, Float(d < 0 ? ease(-0.20, 0.01, d) : exp(-d / 0.40))); tip = max(tip, bump(d - 0.02, 0.075))
                }
                let open = SIMD3(repeating: Float(ease(-0.14, 0.15, head - place[i] - 1))), colour = simd_mix(mine[i], own[i], open)
                return add(simd_mix(lit[i], rest[i], open) * (1 - duck), colour, (1.60 * tail + 0.58 * tip) * runs + 0.70 * bloom, 0.26 * tip * runs + 0.08 * bloom)
            }
        case .lampOn, .lampOff:
            let on = m == .lampOn, dark = min(max(1 - strongest(held) / max(strongest(rest), 1e-3), 0), 1), drawn = Float(on ? 0.88 : 0.93) * max(up(0, 0.32), dark), over = Float(on ? 0.60 : 0.24) * much
            return each { i, f in
                let open = Float(ease(0.04 + 0.42 * f, 0.50 + 0.42 * f, since)), past = Float(swell(0.12 + 0.40 * f, 0.60 + 0.32 * f, on ? 1.40 : 1.15, since))
                return rest[i] * (1 - drawn * (1 - open) + over * past)
            }
        case .powerOff:
            let own = full(held), top = min(strongest(held), 1.25), seen = min(top / 0.35, 1), glint = wave(0.27, 0.50, 0.9) * seen, dims = 1 - 0.40 * up(0, 0.24)
            return each { i, f in
                let s = 0.03 + 0.38 * pow(1 - f, 1.2), stays = (1 - up(s - 0.04, s + 0.17)) * dims, edge = wave(s - 0.05, s + 0.06, s + 0.20) * seen, last = glint * Float(1 - ease(0.05, 0.26, f))
                return held[i] * stays + own[i] * (0.42 * edge + 0.90 * last) + white * (top * (0.05 * edge + 0.15 * last))
            }
        case .powerOn:
            let top = max(strongest(lit), 0.3), bloom = wave(0.62, 0.86, 1.3)
            return each { i, f in
                let s = 0.02 + 0.56 * f, on = up(s, s + 0.26), edge = wave(s, s + 0.15, s + 0.46)
                return held[i] * (1 - on) + lit[i] * (on + 0.40 * edge + 0.24 * bloom) + white * (top * 0.30 * edge)
            }
        case .press: let k = wave(0.04, 0.19, 0.7); return each { i, _ in add(rest[i], own[i], 0.42 * k, 0.08 * k) }
        case .silent: return rest
        case .alert: return each { i, f in rest[i] * (1 + 0.55 * much * wave(0.10 * f, 0.72 + 0.10 * f, 1.9)) }
        }
    }

    static func quiet(_ m: StageMove, at t: Double, rest: Ring, held: Ring, lit: Ring) -> Ring {
        let long = length(m), much = 1 / max(1, strongest(rest)), once = Float(swell(0, long * 0.42, long, t))
        switch m {
        case .sip, .lampOn, .alert, .press: return rest.map { $0 * (1 + 0.30 * much * once) }
        case .goal: return rest.map { $0 * (1 + 0.32 * much * Float(swell(0, 0.8, 1.6, t) + swell(1.6, 2.3, 3.2, t))) }
        case .lampOff: return rest.map { $0 * (1 - 0.35 * once) }
        case .silent: return rest.map { $0 * (1 - 0.16 * once) }
        case .powerOff: return held.map { $0 * Float(1 - ease(0, 0.75, t)) }
        case .powerOn: let on = Float(ease(0, 1.0, t)); return (0..<16).map { simd_mix(held[$0], lit[$0], SIMD3(repeating: on)) }
        }
    }

    private static func ripple(_ m: StageMove) -> (start: Double, long: Double, reach: Double, light: Double)? {
        switch m { case .press: (0.05, 0.65, 135, 0.32); case .sip: (0.86, 0.74, 130, 0.17); case .goal: (2.05, 1.15, 230, 0.28); default: nil }
    }
    static func rippleStart(_ m: StageMove) -> Double? { ripple(m)?.start }
    static func ripple(_ m: StageMove, at t: Double) -> (far: Float, light: Float)? {
        guard let r = ripple(m), t < r.long else { return nil }
        let x = t / r.long; return (Float(44 + r.reach * (1 - pow(1 - x, 1.35))), Float(r.light * ease(0, 0.16, x) * pow(1 - x, 1.6)))
    }
}

struct StageAct {
    private(set) var move: StageMove?
    private var t = 0.0, calm = false, leads = false, turns = false
    private var turning: Double?, turnLeft = Glide(0)
    private var ripple: (move: StageMove, t: Double, light: Float, ring: Moves.Ring)?, isRippling = false, rippleNext: StageMove?
    private var held = Moves.Ring(), lit = Moves.Ring(), last = Moves.Ring(), before = Moves.Ring(), calmFor: Float = 0, isFresh = false
    private var trust: Float = 0
    private var asked = Moves.Ring(), answered: Double?, wander: Float = 0, wandered: Float = 0
    private var next: (move: StageMove, colour: SIMD3<Float>, calm: Bool, leads: Bool, turns: Bool)?
    private static let breath = 0.55, switches: Set<StageMove> = [.lampOn, .lampOff, .powerOn, .powerOff]
    private var left = SIMD8<Float>.zero, leftSpeed = SIMD8<Float>.zero
    private var lightLeft = Moves.Ring(), lightAge = 0.0

    var isBusy: Bool { move != nil || turning != nil || ripple != nil || !turnLeft.isStill || left != .zero || leftSpeed != .zero || !lightLeft.isEmpty }

    mutating func begin(_ m: StageMove, shown: Moves.Ring, colour: SIMD3<Float>, calm: Bool, leads: Bool, turns: Bool) {
        if let now = move, now != .silent {
            if m == .press || m == .sip && (now == .sip || now == .goal) || m == .goal && now == .goal { return }
            if Self.switches.contains(m), now != .press, t < Self.breath { next = m == now ? nil : (m, colour, calm, leads, turns); return }
        }
        next = nil
        let p = raw, v = speed
        left = p; leftSpeed = v
        move = m; t = 0; self.calm = calm; self.leads = leads; self.turns = turns; held = shown; trust = 0; isFresh = true; asked = []; answered = nil; wandered = wander
        if lit.isEmpty { lit = Moves.Ring(repeating: colour * 0.9, count: 16) }
        if m == .goal, turns, !calm, turning == nil { turning = 0 }
        isRippling = false; rippleNext = calm || Moves.rippleStart(m) == nil ? nil : m
    }
    mutating func end() { let l = lit; self = StageAct(); lit = l }

    private static let turnOnly = SIMD8<Float>(1, 0, 0, 0, 0, 0, 0, 0), leanOnly = SIMD8<Float>(0, 0, 0, 0, 1, 1, 1, 0)
    private func own(at t: Double) -> SIMD8<Float> {
        guard let move, !calm else { return .zero }
        var p = Moves.pose(move, at: t).all
        if !leads { p -= p * Self.leanOnly }
        if !turns { p -= p * Self.turnOnly }
        return p
    }
    private var raw: SIMD8<Float> { own(at: t) + left }
    private var speed: SIMD8<Float> { let h = 1.0 / 240; return t < h ? leftSpeed : (own(at: t) - own(at: t - h)) / Float(h) + leftSpeed }
    var pose: StagePose { var p = StagePose(); p.all = raw + Self.turnOnly * ((turning.map { Moves.turn(at: $0) } ?? 0) + turnLeft.value); return p }
    var wave: (far: Float, light: Float) { ripple.flatMap { r in Moves.ripple(r.move, at: r.t).map { ($0.far, $0.light * r.light) } } ?? (0, 0) }
    var waveRing: Moves.Ring { ripple?.ring ?? [] }

    mutating func hurryTurn() {
        next?.turns = false
        guard let a = turning else { return }
        turning = nil
        let angle = Moves.turn(at: a), v = (angle - Moves.turn(at: a - 0.004)) / 0.004, way = angle + 0.25 * v > 3.6 ? angle - 2 * .pi : angle
        turnLeft = Glide(0, time: 0.95 + 1.05 * abs(way) / (2 * .pi)); turnLeft.nudge(by: way, speed: v)
    }
    private mutating func stepRipple(_ dt: Float) {
        if var r = ripple {
            r.t += Double(dt); if !isRippling { r.light -= dt / 0.14 }
            ripple = r.light > 0 && Moves.ripple(r.move, at: r.t) != nil ? r : nil
        } else if let m = rippleNext, let start = Moves.rippleStart(m), t >= start { ripple = (m, 0, 1, m == .goal ? lit : held); isRippling = true; rippleNext = nil }
    }

    mutating func step(_ dt: Float, rest: Moves.Ring, night: Float) -> Moves.Ring {
        if move == nil {
            let way = before.count == rest.count ? zip(rest, before).reduce(Float(0)) { $0 + simd_abs($1.0 - $1.1).max() } / 16 : 1
            calmFor = way < 0.45 * max(dt, 1e-3) && 0.06...1.4 ~= Moves.strongest(rest) ? calmFor + dt : 0
            if calmFor > 0.2 { lit = rest }
        } else { calmFor = 0 }
        if before.count == rest.count, dt > 0 { wander = max(Moves.apart(before, rest) / max(dt, 1e-3), wander * exp(-dt / 0.5)) }
        before = rest
        guard isBusy else { last = rest; return rest }
        if let n = next, t >= Self.breath { begin(n.move, shown: last, colour: n.colour, calm: n.calm, leads: n.leads, turns: n.turns) }
        turnLeft.step(dt); stepRipple(dt)
        if let a = turning { let b = a + Double(dt); turning = b < Moves.turnTime ? b : nil }
        let w: Float = 13, c = leftSpeed + w * left, e = exp(-w * dt)
        left = (left + c * dt) * e; leftSpeed = (leftSpeed - w * c * dt) * e
        if simd_length(left.lowHalf) + simd_length(left.highHalf) < 2e-5, simd_length(leftSpeed.lowHalf) + simd_length(leftSpeed.highHalf) < 4e-4 { left = .zero; leftSpeed = .zero }

        var out = rest
        if let m = move {
            let long = Moves.length(m), switching = m == .powerOn || m == .powerOff, opening = calm ? nil : Moves.opening(m)
            if switching { let there = Moves.strongest(rest) > 0.05; if there == (m == .powerOn) || t > long + 1.3 { trust = min(1, trust + dt / 0.35) } }
            t += Double(dt)
            if opening != nil {
                if asked.isEmpty { asked = rest }
                if answered == nil, t >= Moves.patience || Moves.apart(asked, rest) > 0.05 + 2 * wandered * Float(t) { answered = t }
            }
            let at = min(t, long), since = answered.map { t - $0 } ?? -1, s = trust * trust * (3 - 2 * trust)
            let aim = m == .powerOn ? zip(lit, rest).map { simd_mix($0, $1, SIMD3(repeating: s)) } : lit
            func lights(_ t: Double, _ since: Double) -> Moves.Ring { calm ? Moves.quiet(m, at: t, rest: rest, held: held, lit: aim) : Moves.lights(m, at: t, since: since, rest: rest, held: held, lit: aim, night: night) }
            if isFresh { isFresh = false; if !last.isEmpty { lightLeft = zip(last, lights(0, -1)).map { $0 - $1 }; lightAge = 0 } }
            out = lights(at, since)
            if t >= long, !switching || trust >= 1, opening.map({ since >= $0 }) ?? true {
                if (0..<16).contains(where: { simd_length_squared(out[$0] - rest[$0]) > 1e-7 }) { let old = lightLeft.isEmpty ? Moves.Ring(repeating: .zero, count: 16) : lightLeft, k = fade; lightLeft = (0..<16).map { out[$0] - rest[$0] + old[$0] * k }; lightAge = 0 }
                move = nil; out = rest
            }
        }
        if !lightLeft.isEmpty {
            let k = fade; lightAge += Double(dt)
            for i in 0..<16 { out[i] = simd_max(out[i] + lightLeft[i] * k, .zero) }
            if lightAge > 1 { lightLeft = [] }
        }
        last = out
        return out
    }
    private var fade: Float { let x = Float(lightAge) * 14; return (1 + x) * exp(-x) }
}

extension StageLiquid {
    static func wave(far: Float, light: SIMD3<Float>, night: Float) -> StageLiquid {
        var l = StageLiquid(); l.isLiquid = true; l.pulse = far; l.pulseLight = light
        if night < 0.5 { l.milk = 1; l.glass = 60; let m = max(light.max(), 1e-4), c = light / m; l.pulseLight = SIMD3(c.x.squareRoot(), c.y.squareRoot(), c.z.squareRoot()) * m }
        return l
    }
}
