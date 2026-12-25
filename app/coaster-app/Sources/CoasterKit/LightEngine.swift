import Foundation

public enum LightEngine {
    public static func frame(_ now: LightNow, at coasterMs: Double) -> [RingModel.LED] {
        let heat = Double(now.heat) / 255
        return picture(now, at: coasterMs).map { led($0, heat: heat) }
    }

    public static func frame(look: LightLook, at seconds: Double, share: Double, brightness: Double = 100) -> [RingModel.LED] {
        frame(still(LightNow(source: .plan, look: look, share: share, dimmer: LightDimmer(percent: brightness))), at: clock(seconds))
    }

    public static func frame(alert pattern: AlertPattern, hue: UInt8, saturation: UInt8, at seconds: Double, brightness: Double = 100) -> [RingModel.LED] {
        let look = LightLook(effect: .breathe, hue: hue, saturation: saturation)
        return frame(still(LightNow(source: .drinkReminder, look: look, patternByte: pattern.rawValue, dimmer: LightDimmer(percent: brightness))), at: clock(seconds))
    }

    private static func clock(_ seconds: Double) -> Double { (seconds * 1000).truncatingRemainder(dividingBy: 1_000_000_000) }
    private static func still(_ now: LightNow) -> LightNow { var n = now; n.changedAtMs = 0xC000_0000; return n }


    struct Light: Equatable { var r = 0.0, g = 0.0, b = 0.0 }

    struct Tone { var l = 0.0, a = 0.0, b = 0.0 }

    static func mix(hue: UInt8, saturation: UInt8) -> Light {
        let h = Double(Int(hue) * 6) / 256, i = Int(h), f = h - Double(i), s = Double(saturation) / 255
        let lo = 1 - s, up = 1 - s * (1 - f), dn = 1 - s * f
        let c: (Double, Double, Double)
        switch i {
        case 0: c = (1, up, lo)
        case 1: c = (dn, 1, lo)
        case 2: c = (lo, 1, up)
        case 3: c = (lo, dn, 1)
        case 4: c = (up, lo, 1)
        default: c = (1, lo, dn)
        }
        return Light(r: pow(c.0, 2.6), g: pow(c.1, 2.6), b: pow(c.2, 2.6))
    }
    static func light(_ m: Light, _ level: Double) -> Light { level <= 0 ? Light() : Light(r: m.r * level, g: m.g * level, b: m.b * level) }

    static func tone(_ c: Light) -> Tone {
        let l = cbrt(0.4122214708 * c.r + 0.5363325363 * c.g + 0.0514459929 * c.b)
        let m = cbrt(0.2119034982 * c.r + 0.6806995451 * c.g + 0.1073969566 * c.b)
        let s = cbrt(0.0883024619 * c.r + 0.2817188376 * c.g + 0.6299787005 * c.b)
        return Tone(l: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                    a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                    b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    static func light(_ t: Tone) -> Light {
        if t.l <= 0 { return Light() }
        var l = t.l + 0.3963377774 * t.a + 0.2158037573 * t.b
        var m = t.l - 0.1055613458 * t.a - 0.0638541728 * t.b
        var s = t.l - 0.0894841775 * t.a - 1.2914855480 * t.b
        l *= l * l; m *= m * m; s *= s * s
        return Light(r: max(0, 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                     g: max(0, -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                     b: max(0, -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
    }

    private static func chroma(_ t: Tone) -> Double { (t.a * t.a + t.b * t.b).squareRoot() }
    static func mix(_ x: Tone, _ y: Tone, _ p: Double) -> Tone {
        if p <= 0 { return x }
        if p >= 1 { return y }
        var t = Tone(l: x.l + (y.l - x.l) * p, a: x.a + (y.a - x.a) * p, b: x.b + (y.b - x.b) * p)
        let cx = chroma(x), cy = chroma(y)
        t.l += 0.12 * (cx + (cy - cx) * p - chroma(t))
        return t
    }
    static func dim(_ t: Tone, _ k: Double) -> Tone { Tone(l: t.l * k, a: t.a * k, b: t.b * k) }

    static func led(_ c: Light, heat: Double = 1) -> RingModel.LED {
        let v = max(c.r, c.g, c.b)
        guard v > 0, heat > 0 else { return .off }
        let r = pow(c.r / v, 1 / 2.6), g = pow(c.g / v, 1 / 2.6), b = pow(c.b / v, 1 / 2.6), d = 1 - min(r, g, b)
        var h = 0.0
        if d > 1e-6 { h = v == c.r ? (g - b) / d : v == c.g ? 2 + (b - r) / d : 4 + (r - g) / d }
        return RingModel.LED(hue: (h / 6 + 1).truncatingRemainder(dividingBy: 1), saturation: d, level: min(v / 255, 1) * heat)
    }


    private static func turns(perMs period: Double) -> UInt32 { UInt32(4294967296 / period + 0.5) }
    private static let round = 4294967296.0

    struct Clock {
        let ms: UInt32, fraction: Double
        init(_ coasterMs: Double) {
            let whole = coasterMs.rounded(.down)
            ms = UInt32(truncatingIfNeeded: Int64(whole)); fraction = coasterMs - whole
        }
        func phase(_ perMs: UInt32) -> UInt32 { ms &* perMs &+ UInt32(fraction * Double(perMs)) }
        private init(ms: UInt32, fraction: Double) { self.ms = ms; self.fraction = fraction }
        func times(_ n: UInt32) -> Clock {
            let more = fraction * Double(n), whole = more.rounded(.down)
            return Clock(ms: ms &* n &+ UInt32(whole), fraction: more - whole)
        }
        func later(_ by: UInt32) -> Clock { Clock(ms: ms &+ by, fraction: fraction) }
        func into(_ shift: UInt32) -> Double { Double(ms & ((1 << shift) - 1)) + fraction }
        func since(_ then: UInt32) -> Double { Double(Int32(bitPattern: ms &- then)) + fraction }
    }

    private static let slow = turns(perMs: 3141.592653589793), flash = turns(perMs: 1000), orbit = turns(perMs: 2000)
    private static let ripple = turns(perMs: 2600), party = turns(perMs: 2400), pairing = turns(perMs: 960), paused = turns(perMs: 4000)
    private static let breathing = [9000.0, 6000, 4000].map(turns(perMs:)), drifting = [90000.0, 40000, 16000].map(turns(perMs:))
    private static let rolling = [14000.0, 8000, 5000].map(turns(perMs:)), flying = [12000.0, 7000, 4000].map(turns(perMs:))
    private static let calibrationFlash = 1000.0

    private static let humps: [Double] = (0...256).map { 0.5 - 0.5 * cos(Double($0) * 2 * .pi / 256) }
    private static let rainbow: [Tone] = (0...32).map { tone(light(mix(hue: UInt8(truncatingIfNeeded: $0 * 8), saturation: 255), 1)) }

    private static func smooth(_ x: Double) -> Double { x <= 0 ? 0 : x >= 1 ? 1 : x * x * (3 - 2 * x) }
    private static func hump(_ phase: UInt32) -> Double {
        let i = Int(phase >> 24), f = Double(phase & 0xFF_FFFF) / 16777216
        return humps[i] + (humps[i + 1] - humps[i]) * f
    }
    private static func breath(_ phase: UInt32) -> Double {
        let `in`: UInt32 = 1_803_886_265
        return hump(phase < `in` ? UInt32(Double(phase) * (0.5 / 0.42)) : 0x8000_0000 &+ UInt32(min(Double(phase - `in`) * (0.5 / 0.58), 2147483647)))
    }
    private static func noise(_ i: UInt32, _ k: UInt32) -> Double {
        var h = i &* 0x9E37_79B1 ^ k &* 0x85EB_CA77
        h ^= h >> 15; h = h &* 0x2C1B_3C6D; h ^= h >> 12; h = h &* 0x297A_2D39; h ^= h >> 15
        return Double(h >> 8) / 16777216
    }
    private static func wander(_ t: Clock, _ shift: UInt32, _ k: UInt32) -> Double {
        let i = t.ms >> shift, length = Double(UInt32(1) << shift)
        let f = smooth((Double(t.ms & ((1 << shift) - 1)) + t.fraction) / length), a = noise(i, k)
        return a + (noise((i + 1) & (0xFFFF_FFFF >> shift), k) - a) * f
    }
    private static func comet(_ d: Double, tail: Double, edge: Double = 0.1) -> Double {
        if d > 1 - edge { return smooth((d - (1 - edge)) / edge) }
        let q = 1 - d / tail
        return q <= 0 ? 0 : q * (0.5 + 0.5 * q)
    }

    private static func star(_ t: Clock, _ shift: UInt32, often: Double, _ k: UInt32) -> Double {
        let at = t.ms &+ (k &* 0x9E37_79B9) >> (32 - shift), i = at >> shift, n = noise(i, 128 + k)
        if n >= often { return 0 }
        let length = Double(UInt32(1) << shift) * (0.6 + 0.4 * noise(i, 192 + k)), u = (Double(at & ((1 << shift) - 1)) + t.fraction) / length
        return u >= 1 ? 0 : (0.6 + 0.4 * n / often) * breath(UInt32(u * round))
    }


    private static let angles: [Double] = RingModel.ledAngles.map { ($0 * 100).rounded() / 100 }
    private static let places: [UInt32] = angles.map { UInt32($0 / 360 * 4294967296) }
    private static let back: [Double] = angles.map { ($0 < 180 ? $0 : 360 - $0) / 180 }
    private static let edges: [Double] = [0] + zip(angles, angles.dropFirst()).map { ($0 + $1) / 2 } + [360]
    private static let trimTop = 100 / 61.5
    private static let count = CoasterProtocol.ledCount

    private static func covered(_ k: Int, _ look: LightLook, _ turns: Double) -> Double {
        if k == 0, look.effect == .countdown, turns > 0 { return 1 }
        return min(max((turns * 360 - edges[k]) / (edges[k + 1] - edges[k]), 0), 1)
    }


    static let minMain = 3.0, arcMin = 8.0, alertRest = 0.28, breatheMin = 8.0, alertMin = 8.0, staysLit = 0.9 * minMain
    private static let starOften = [0.3125, 0.375, 0.5], starPale = 0.6
    private struct Levels { var dark: Double, bright: Double }
    private static let gauge = Levels(dark: 20, bright: 32), gaugeRest = Levels(dark: 4, bright: 5)
    private static let reminder = Levels(dark: 24, bright: 255), strong = Levels(dark: 16, bright: 160)
    private static func level(_ l: Levels, _ room: Double) -> Double { l.dark * pow(l.bright / l.dark, room) }
    private static func glowMain(_ m: Light) -> Double { 0.93 * (44 - 16) * 255 / (12 * 16) / (m.r + m.g + m.b) }
    static func levelTone(_ level: Double, low: Double) -> Double { let c = cbrt(low); return c + (1 - c) * (level - 1) / 99 }
    static func dimmed(_ level: UInt8, _ percent: Double) -> Double { percent >= 100 ? Double(level) : 1 + (Double(level) - 1) * percent / 100 }
    static func dimmed(main: Double, _ percent: Double) -> Double {
        if percent >= 100 { return 1 }
        let k = levelTone(1 + 99 * percent / 100, low: alertMin / main)
        return k * k * k
    }
    private static func glow(_ hue: UInt8, _ saturation: UInt8, _ level: Double) -> Tone {
        let m = mix(hue: hue, saturation: saturation), top = glowMain(m)
        return dim(tone(light(m, top)), levelTone(level, low: minMain / top))
    }
    private static func deeper(_ hue: UInt8) -> UInt8 {
        let d = UInt8(min(hue < 128 ? Int(hue) : 256 - Int(hue), 10))
        return hue < 128 ? hue - d : hue &+ d
    }


    private static func isSpecial(_ s: LightSource) -> Bool { s.isAlert || s == .goalParty || s == .pairing || s == .calibration }
    private static func sourceBefore(_ now: LightNow) -> LightSource? {
        if isSpecial(now.source) { return nil }
        switch now.arrival {
        case .afterAlert: return .drinkReminder
        case let .after(source): return source
        case .flow, .quick: return nil
        }
    }
    private static func isArc(_ l: LightLook) -> Bool { l.effect == .progress || l.effect == .countdown }
    private static func glides(_ now: LightNow) -> Bool {
        now.look == now.before && isArc(now.look) && now.patternByte == 255 && now.shareUnits > 0 && now.beforeShareUnits > 0 && !isSpecial(now.source)
    }
    static func arrivalMs(_ now: LightNow) -> Double {
        if isSpecial(now.source) { return 300 }
        if sourceBefore(now) != nil { return now.look.isDark ? 300 : 1200 }
        return now.arrival == .quick ? 250 : glides(now) ? 900 : 1200
    }

    public static func share(_ now: LightNow, at coasterMs: Double) -> Double { share(now, Clock(coasterMs)) }
    private static func share(_ now: LightNow, _ t: Clock) -> Double {
        var s = now.share
        let counts = now.source == .timer ? now.nextKind == .timer : now.nextKind == .drinkReminder || now.nextKind == .alarm
        if now.look.effect == .countdown, now.nextSpanMs > 0, counts {
            let left = s - t.since(now.coasterMs) / Double(now.nextSpanMs)
            if s > 0 { s = min(max(left, 1 / 65535), 1) }
        }
        let age = max(0, t.since(now.changedAtMs))
        if age < 900, glides(now) { s = now.beforeShare + (s - now.beforeShare) * smooth(age / 900) }
        return s
    }


    static func picture(_ now: LightNow, at coasterMs: Double) -> [Light] {
        let t = Clock(coasterMs), age = max(0, t.since(now.changedAtMs)), room = Double(now.room) / 255, dimmer = now.dimmer.percent(at: coasterMs)
        if now.source == .test { return testPicture(age) }
        let length = arrivalMs(now), moving = age < length && !glides(now), from = sourceBefore(now)
        var (out, up): Drawn, upWas = 0.0, q: [Double]?
        if isSpecial(now.source) {
            (out, up) = special(now.source, now.patternByte, now.look, t, age, room, dimmer)
            if moving {
                let was = resting(now.before, now.beforeShare, t, room, dimmer), all = Array(repeating: smooth(age / 300), count: count)
                (upWas, q) = (was.up, all)
                out = (0..<count).map { mix(was.lights[$0], out[$0], all[$0]) }
            }
        } else {
            (out, up) = resting(now.look, share(now, t), t, room, dimmer)
            if moving {
                var was = Array(repeating: Tone(), count: count)
                if let from {
                    if age < 300 {
                        let g = 1 - smooth(age / 300), (lights, most) = special(from, now.patternByte, now.before, t, calibrationFlash, room, dimmer), to = up > 0 ? up : 1
                        was = lights.map { dim($0, g) }; upWas = to + (most - to) * g
                    }
                } else {
                    (was, upWas) = resting(now.before, now.beforeShare, t, room, dimmer)
                }
                let x = age / length, edge = smooth(x) * 1.8
                let far = now.arrival == .quick ? Array(repeating: x * (2 - x), count: count) : back.map { smooth((edge - $0) / 0.8) }
                out = (0..<count).map { mix(was[$0], out[$0], far[$0]) }
                q = far
            }
        }
        if dimmer >= 100 { return out.map { light($0) } }
        if up == 0 { up = upWas }
        if upWas == 0 { upWas = up }
        return (0..<count).map { kept(light(out[$0]), upWas + (up - upWas) * (q?[$0] ?? 1)) }
    }

    private typealias Drawn = (lights: [Tone], up: Double)
    private static func kept(_ c: Light, _ up: Double) -> Light {
        let k = kept(max(c.r, c.g, c.b), up)
        return k > 1 ? Light(r: c.r * k, g: c.g * k, b: c.b * k) : c
    }
    static func kept(_ main: Double, _ up: Double) -> Double { main > 0 && main < staysLit ? max(1, min(staysLit / main, up)) : 1 }

    private static func resting(_ l: LightLook, _ share: Double, _ t: Clock, _ room: Double, _ dimmer: Double) -> Drawn {
        if l.isDark { return (Array(repeating: Tone(), count: count), 0) }
        let level = dimmed(l.level, dimmer)
        if isArc(l) {
            var hi = Self.level(gauge, room), lo = Self.level(gaugeRest, room), least = 0.15, up = 1.0
            if level < 100 {
                let k = levelTone(level, low: arcMin / gauge.bright)
                let most = minMain + (lo - minMain) * Double(l.level) / 100
                hi *= k * k * k; lo = minMain + (lo - minMain) * level / 100
                up = most / lo
            }
            if level < 100 || l.effect == .countdown { least = max(least, lo / hi) }
            var g = 1.0
            if l.effect == .countdown, l.speed == .calm { g = 1 - 0.38 * hump(t.phase(paused)) }
            if l.effect == .countdown, l.speed == .lively { g = 1 - 0.38 * hump(t.phase(flash)) }
            let full = tone(light(mix(hue: l.hue, saturation: l.saturation), hi)), rest = dim(full, cbrt(lo / hi) * g)
            return ((0..<count).map { k in
                let s = covered(k, l, share)
                return s <= 0 ? rest : dim(full, g * cbrt(max(s, least)))
            }, up)
        }
        switch l.effect {
        case .aurora: return (aurora(l, level, t, room), 1)
        case .ocean: return (ocean(l, level, t, room), 1)
        case .rain: return (rain(l, level, t, room), 1)
        case .storm: return (storm(l, level, t, room), 1)
        default: break
        }
        func toMain(_ t: Tone) -> Double { let c = light(t); return max(c.r, c.g, c.b) }
        let wheel = l.effect == .rainbow ? (0..<24).map { glow(UInt8(($0 * 256 + 12) / 24), l.saturation, level) } : l.effect == .fire ? fireWay(l, level) : l.effect == .lava ? lavaWay(l, level) : []
        let a = wheel.min { toMain($0) < toMain($1) } ?? glow(l.hue, l.saturation, level)
        var main = toMain(a), up = 1.0
        let dark = gauge.dark / gauge.bright
        func nightAt(_ m: Double) -> Double { max(dark + (1 - dark) * room, min(1, minMain / m)) }
        let night = nightAt(main), rest = cbrt(night)
        if level < Double(l.level) {
            let c = cbrt(minMain), full = c + (cbrt(main) - c) * 100 / dimmer, most = full * full * full
            up = most * nightAt(most) / (main * night)
        }
        main *= night
        return (glowing(l, level, t, a, wheel, main, rest), up)
    }

    private static func glowing(_ l: LightLook, _ level: Double, _ t: Clock, _ a: Tone, _ wheel: [Tone], _ main: Double, _ rest: Double) -> [Tone] {
        let speed = Int(l.speed.rawValue)
        func least(_ share: Double) -> Double { min(1, cbrt(max(share, minMain / main))) }
        switch l.effect {
        case .breathe:
            let low = least(max(0.2, min(7 / main, 0.5)))
            return Array(repeating: dim(a, rest * (low + (1 - low) * breath(t.phase(breathing[speed])))), count: count)
        case .drift:
            let b = glow(l.hue2, l.saturation, level), phase = t.phase(drifting[speed])
            return places.map { dim(mix(a, b, hump($0 &- phase)), rest) }
        case .ember:
            let deep = dim(glow(deeper(l.hue), l.saturation, level), 0.62), shift = UInt32(12 - speed)
            let all = 0.25 * wander(t, shift + 1, 99), patch = (0..<count / 2).map { wander(t, shift, UInt32($0)) }
            return (0..<count).map { k in
                let n = k % 2 == 1 ? 0.5 * (patch[k / 2] + patch[(k / 2 + 1) % (count / 2)]) : patch[k / 2]
                return dim(mix(deep, a, smooth(all + 0.45 * n + 0.3 * wander(t, shift - 1, UInt32(32 + k)))), rest)
            }
        case .wave:
            let low = least(max(0.25, min(4 / main, 0.5))), phase = t.phase(rolling[speed])
            return places.map { dim(a, rest * (low + (1 - low) * breath(phase &- $0))) }
        case .comet:
            let low = least(0.15), phase = t.phase(flying[speed])
            return places.map { dim(a, rest * (low + (1 - low) * comet(Double(phase &- $0) / round, tail: 0.75, edge: 0.18))) }
        case .stars:
            let low = least(0.15)
            return (0..<count).map { k in
                let up = (1 - low) * star(t, UInt32(13 - speed), often: starOften[speed], UInt32(k)), pale = 1 - starPale * up
                let c = dim(a, rest * (low + up))
                return Tone(l: c.l, a: c.a * pale, b: c.b * pale)
            }
        case .rainbow:
            let start = UInt32(l.hue) << 24 &- t.phase(drifting[speed])
            return places.map { place in
                let h = Double(place &+ start) * Double(wheel.count) / round, i = Int(h)
                return dim(mix(wheel[i], wheel[(i + 1) % wheel.count], h - Double(i)), rest)
            }
        case .fire:
            let low = least(0.05)
            return heats(t, speed).map { heat in
                let x = 1.12 * (heat < 0.6 ? heat : 1 - 0.16 / (heat - 0.2))
                return lit(dim(along(wheel, x), rest * (low + (1 - low) * min(x / 0.95, 1))))
            }
        case .lava:
            let low = least(0.26)
            return bodies(t, speed).map { body in
                let skin = smooth((body - 0.06) / 0.8), core = smooth((body - 0.6) / 0.8)
                return lit(dim(along(wheel, 0.8 * skin + 0.2 * core), rest * (low + (1 - low) * (0.85 * skin + 0.15 * core))))
            }
        default:
            return Array(repeating: dim(a, rest), count: count)
        }
    }


    private static let steps = 24
    private static let meltMin = 1.1 * minMain, golden: UInt32 = 0x9E37_79B9

    private static func mainOf(_ t: Tone) -> Double { let c = light(t); return max(c.r, c.g, c.b) }
    private static func seen(_ t: Tone) -> Double { let c = light(t); return cbrt(0.164 * c.r + 0.713 * c.g + 0.123 * c.b) }
    private static func between(_ a: Tone, _ b: Tone, _ q: Double) -> Tone { Tone(l: a.l + (b.l - a.l) * q, a: a.a + (b.a - a.a) * q, b: a.b + (b.b - a.b) * q) }
    private static func part(_ saturation: UInt8, _ share: Float) -> UInt8 { UInt8(Float(saturation) * share) }
    private static func shade(_ way: [Tone], _ x: Double) -> Tone {
        let at = min(max(x, 0), 1) * Double(way.count - 1), i = min(Int(at), way.count - 2)
        return between(way[i], way[i + 1], at - Double(i))
    }
    private static func along(_ way: [Tone], _ x: Double) -> Tone {
        let at = x * Double(way.count - 1), i = Int(at)
        return i >= way.count - 1 ? way[way.count - 1] : mix(way[i], way[i + 1], at - Double(i))
    }
    private static func lit(_ t: Tone) -> Tone { let m = mainOf(t); return m < minMain ? dim(t, cbrt(minMain / m)) : t }

    private static func rising(_ way: [Tone], _ level: Double) -> [Tone] {
        var out = way, need = 0.0, later = Double.infinity
        let own = way.map(seen), most = Array(own.reversed().map { v -> Double in later = min(later, v); return later }.reversed())
        let mid = [.infinity] + zip(way, way.dropFirst()).map { mainOf(between($0, $1, 0.5)) } + [.infinity]
        for (i, t) in way.enumerated() {
            let m = mainOf(t), alone = own[i] * cbrt(1.04 * minMain / min(m, mid[i], mid[i + 1])) * (1 + 0.001 * (level - 1))
            need = max(need, alone)
            let want = max(need, most[i])
            let k = want <= own[i] ? want / own[i] : max(1, min(want, alone) / own[i]), has = own[i] * k
            out[i] = dim(t, k)
            if want > has {
                let white = cbrt(m) * k, paler = mix(out[i], Tone(l: white), (want - has) / (white - has))
                out[i] = dim(paler, want / seen(paler))
            }
        }
        return out
    }

    private struct Melt {
        var wheel: [Tone], top: [Double], least: [Double]
        func callAsFunction(_ q: Double, _ up: Double) -> Tone {
            let at = q * Double(steps), i = min(Int(at), steps - 1), f = at - Double(i)
            let lo = least[i] + (least[i + 1] - least[i]) * f, hi = top[i] + (top[i + 1] - top[i]) * f
            return dim(between(wheel[i], wheel[i + 1], f), lo + (hi - lo) * up)
        }
    }
    private static func melt(_ l: LightLook, _ level: Double, _ room: Double) -> Melt {
        let storm = l.effect == .storm, way = Int(Int8(bitPattern: l.hue2 &- l.hue)), near = storm ? 0 : smooth(Double(124 - abs(way)) / 32)
        let a = glow(l.hue, l.saturation, 100), b = glow(l.hue2, l.saturation, 100), c = glow(l.hue2, l.saturation / 4, 100), heart = 0.42
        func glowing(_ t: Tone) -> Tone {
            let c = light(t), k = glowMain(Light(r: 1)) / (c.r + c.g + c.b), low = cbrt(meltMin / (k * max(c.r, c.g, c.b)))
            return dim(t, cbrt(k) * (low + (1 - low) * (level - 1) / 99))
        }
        var wheel = (0...steps).map { i -> Tone in
            let q = Double(i) / Double(steps)
            var t = !storm ? mix(a, b, q) : q < heart ? mix(a, b, q / heart) : mix(b, c, smooth((q - heart) / heart))
            if near > 0, i % steps != 0 { t = mix(t, glow(UInt8(truncatingIfNeeded: Int(Double(l.hue) + Double(way) * q + 256.5)), l.saturation, 100), near) }
            return glowing(t)
        }
        let dark = gauge.dark / gauge.bright
        func night(_ t: Tone) -> Double { cbrt(max(dark + (1 - dark) * room, min(1, meltMin / mainOf(t)))) }
        if !storm {
            let top = wheel.map(night)
            return Melt(wheel: wheel, top: top, least: zip(wheel, top).map { $1 * min(1, cbrt(max(0.13, meltMin / (mainOf($0) * $1 * $1 * $1)))) })
        }
        let low = rising(wheel.map { dim($0, cbrt(meltMin / mainOf($0))) }, 1), whole = cbrt(dark + (1 - dark) * room)
        wheel = rising(wheel, level)
        let faint = zip(low, wheel).map { seen($0) / seen($1) }, top = faint.map { max(whole, min(1, $0)) }
        return Melt(wheel: wheel, top: top, least: zip(top, faint).map { min($0, max(0.5066 * $0, $1)) })
    }

    private static let curtains: [Int] = [2, -1, 3, -2, 1]
    private static let curtain = [180000.0, 90000, 60000].map(turns(perMs:)), shimmer = [3000.0, 2400, 2000].map(turns(perMs:))
    private static func aurora(_ l: LightLook, _ level: Double, _ t: Clock, _ room: Double) -> [Tone] {
        let speed = Int(l.speed.rawValue), sh = UInt32(15 - speed), turn = [wander(t, sh, 232), wander(t, sh, 233)], melt = melt(l, level, room)
        let quick = t.phase(shimmer[speed]), slow = t.phase(shimmer[speed] / 3)
        let all = curtains.enumerated().map { i, pace -> (edge: UInt32, up: Double, ray: Double) in
            let gone = t.phase(curtain[speed] &* UInt32(abs(pace))), k = UInt32(i)
            let edge = (pace > 0 ? gone : 0 &- gone) &+ k &* golden &+ UInt32(wander(t, sh, 224 + k) * Double(0x4800_0000))
            let up = i < 4 ? smooth(1.9 * (i < 2 ? turn[i] : 1 - turn[i - 2]) - 0.4) : smooth(1.9 * wander(t, sh, 234) - 0.8)
            return (edge, up, 0.5 * smooth(3 * wander(t, sh - 2, 240 + k) - 1.5))
        }
        return places.map { place in
            var dark = 1.0, w = (0.0, 0.0)
            for (i, c) in all.enumerated() {
                let d = curtains[i] > 0 ? c.edge &- place : place &- c.edge
                var x = c.up * comet(Double(d) / round, tail: 0.36, edge: 0.13)
                if x <= 0 { continue }
                if c.ray > 0 { x *= 1 - c.ray * x * hump(5 &* d &+ quick) * hump(3 &* d &- slow) }
                dark *= 1 - x
                if i % 2 == 0 { w.0 += x } else { w.1 += x }
            }
            return melt((w.1 + 0.06) / (w.0 + w.1 + 0.08), 1 - dark)
        }
    }

    private static func cloud(_ v: [Double], _ at: UInt32) -> Double {
        let x = Double(at) / round * Double(v.count), i = min(Int(x), v.count - 1)
        return v[i] + (v[(i + 1) % v.count] - v[i]) * smooth(x - Double(i))
    }
    private static func bolt(_ s: Double, _ ms: Double, twice: Bool) -> Double {
        let far = s > 0 ? 2 * s : -4 * s
        if far >= 1 || ms <= 0 { return 0 }
        let near = smooth(1.15 * (1 - far))
        var a = 0.0, t = ms
        if twice { a = t < 260 ? smooth(t / 260) : 1 - (t - 260) / 900; a = a <= 0 ? 0 : 0.6 * a * a * near * near; t -= 600 }
        t -= far * 600
        if t <= 0 { return a }
        let rise = 390 + 420 * far
        var b = t < rise ? smooth(t / rise) : 1 - (t - rise) / 3000
        if b <= 0 { return a }
        b *= b * b * near
        return a + b - a * b
    }
    private static let rollingClouds = [100000.0, 50000, 30000].map(turns(perMs:)), stormPace = [0.75, 1, 1], stormWait = [0.4, 0.4, 0.25]
    private static func storm(_ l: LightLook, _ level: Double, _ t: Clock, _ room: Double) -> [Tone] {
        let speed = Int(l.speed.rawValue), sh = UInt32(14 - speed), length = Double(UInt32(1) << sh), roll = t.phase(rollingClouds[speed]), melt = melt(l, level, room)
        let big = (0..<3).map { wander(t, sh, 224 + $0) }, small = (0..<5).map { wander(t, sh - 1, 232 + $0) }
        let mean = big.reduce(0, +) * 0.55 / 3 + small.reduce(0, +) * 0.45 / 5
        let bolts = (UInt32(0)..<2).map { j -> (ms: Double, power: Double, at: UInt32, left: Bool, twice: Bool, answer: Bool) in
            let i = ((t.ms >> sh) &- j) & (0xFFFF_FFFF >> sh)
            func dice(_ k: UInt32) -> Double { noise(i, k) }
            return ((t.into(sh) + Double(j) * length - stormWait[speed] * length * dice(240)) * stormPace[speed], speed == 2 && dice(241) < 0.3 ? 0 : 0.75 + 0.25 * dice(242),
                    UInt32(dice(243) * 4294967040), dice(244) < 0.5, dice(245) < 0.6, dice(246) < 0.45 && (speed < 2 || dice(240) < 0.6))
        }
        return places.map { place in
            let c = smooth(0.5 + 3 * (0.55 * cloud(big, place &- roll) + 0.45 * cloud(small, place &- 2 &* roll) - mean))
            var f = 0.0
            for b in bolts {
                let side = Double(Int32(bitPattern: place &- b.at)) / round, s = b.left ? -side : side
                f = max(f, b.power * bolt(s, b.ms, twice: b.twice))
                if b.answer { f = max(f, 0.6 * b.power * bolt(s > -0.05 ? 0.45 - s : -0.55 - s, b.ms - 1900, twice: false)) }
            }
            f *= f + (1 - f) * (0.4 + 0.6 * c)
            let up = 0.45 * c, q = 0.05 * c
            return melt(q + (1 - q) * f, up + (1 - up) * f)
        }
    }

    private static func toward(_ hue: UInt8, pale: Bool, _ most: Int) -> UInt8 {
        let goal: [UInt8] = pale ? [43, 128, 213] : [0, 85, 170], stay: [UInt8] = pale ? [97, 170, 240] : [64, 106, 213]
        let d = Int(Int8(bitPattern: goal[hue < stay[0] || hue >= stay[2] ? 0 : hue < stay[1] ? 1 : 2] &- hue))
        let far = stay.reduce(most) { min($0, abs(Int(Int8(bitPattern: $1 &- hue)))) }
        return UInt8(truncatingIfNeeded: Int(hue) + min(max(d, -far), far))
    }
    private static func fireWay(_ l: LightLook, _ level: Double) -> [Tone] {
        [glow(toward(l.hue, pale: false, 12), l.saturation, level), glow(toward(l.hue, pale: false, 6), l.saturation, level), glow(l.hue, l.saturation, level),
         glow(toward(l.hue, pale: true, 6), part(l.saturation, 0.87), level), glow(toward(l.hue, pale: true, 12), part(l.saturation, 0.6), level)]
    }
    private static let firePace: [UInt32] = [8, 14, 19]
    private static func heats(_ clock: Clock, _ speed: Int) -> [Double] {
        let life: UInt32 = 16, t = clock.times(firePace[speed]), log = t.ms >> (life + 4), spot = UInt32(noise(log, 93) * 4294967040), back = noise(log, 94) < 0.5
        let since = t.into(life + 4) / Double(UInt32(1) << (life - 2)) - 4 - 24 * noise(log, 92), calm = smooth((since + 2) / 2) * (1 - smooth((since - 9) / 7))
        let draught = 0.1 * (wander(t, life - 1, 90) - 0.5), fierce = (0.7 + 0.6 * wander(t, life + 1, 91)) * (1 - 0.7 * calm)
        let coals = (0..<UInt32(count / 2)).map { 0.03 + 0.18 * wander(t, life - 1, $0) }
        var heat = (0..<count).map { coals[$0 / 2] + 0.07 * wander(clock, 8, 128 + UInt32($0)) }
        if since > 0, since < 13 {
            for k in 0..<count {
                let d = Double((back ? spot &- places[k] : places[k] &- spot) &+ 0x1400_0000) / round, v = since - 6 * d
                if v > 0, v < 10, d < 0.5 { heat[k] += 1.1 * smooth(d / 0.08) * smooth((0.5 - d) / 0.2) * (v < 1.5 ? smooth(v / 1.5) : (10 - v) * (10 - v) / 72.25) }
            }
        }
        for j in UInt32(0)..<9 {
            let tall = j < 5, s = tall ? life : life - 1, at = t.later(j * ((1 << s) / (tall ? 5 : 4))), i = at.ms >> s, u = at.into(s) / Double(UInt32(1) << s)
            var up = u < 0.4 ? smooth(u / 0.4) : 1 - smooth((u - 0.4) / 0.6), wide = 0.07, lean = draught
            if tall {
                up *= fierce * (0.35 + 0.65 * noise(i, 64 + j)) * (0.85 + 0.3 * wander(t, life - 2, 100 + j))
                wide = 0.09 + 0.07 * noise(i, 80 + j); lean += 0.12 * (noise(i, 96 + j) - 0.5) * u
            } else { up *= 0.12 + 0.2 * noise(i, 64 + j) }
            add(up, at: UInt32(noise(i, 72 + j) * 4294967040) &+ UInt32(bitPattern: Int32(lean * round)), wide: wide, to: &heat)
        }
        return heat
    }
    private static func add(_ height: Double, at place: UInt32, wide: Double, to all: inout [Double]) {
        for k in 0..<count {
            let q = Double(Int32(bitPattern: places[k] &- place)) / round / wide
            if abs(q) < 1 { all[k] += height * (1 - q * q) * (1 - q * q) }
        }
    }

    private static func lavaWay(_ l: LightLook, _ level: Double) -> [Tone] {
        let way = Int(Int8(bitPattern: l.hue &- l.hue2))
        return (0...8).map { glow(UInt8(truncatingIfNeeded: Int(l.hue2) + way * $0 / 8), l.saturation, level) }
            + [glow(toward(l.hue, pale: true, 3), part(l.saturation, 0.93), level), glow(toward(l.hue, pale: true, 6), part(l.saturation, 0.85), level)]
    }
    private static let lavaRound = [480000.0, 340000, 230000].map { turns(perMs: 16 * $0) }, lavaWander: [UInt32] = [47, 79, 65], lavaSwell: [UInt32] = [83, 109, 96]
    private static func bodies(_ t: Clock, _ speed: Int) -> [Double] {
        var body = Array(repeating: 0.0, count: count)
        for j in 0..<3 {
            let own = UInt32(j) &* golden, toAndFro = 24 / Double(lavaWander[j]) * (hump(t.phase(lavaRound[speed] * lavaWander[j]) &+ own) - 0.5)
            let size = 0.7 + 0.7 * hump(t.phase(lavaRound[speed] * lavaSwell[j]) &+ own &* 3)
            add(size, at: t.phase(16 * lavaRound[speed]) &+ UInt32(j) &* (0xFFFF_FFFF / 3 + 1) &+ UInt32(bitPattern: Int32(toAndFro * round)), wide: 0.07 + 0.10 * size, to: &body)
        }
        return body
    }

    private static func shades(_ l: LightLook, _ level: Double, _ room: Double, pale: Float, deep: Double) -> [Tone] {
        let lo = glow(l.hue, l.saturation, 100), middle = glow(l.hue2, l.saturation, 100), top = glow(l.hue2, part(l.saturation, pale), 100)
        let from = max(deep, lo.l / top.l * cbrt(minMain / mainOf(lo))), dark = gauge.dark / gauge.bright, night = cbrt(dark + (1 - dark) * room)
        func fit(_ t: Tone, _ x: Double) -> Tone { dim(t, min(1, top.l * (from + (1 - from) * x) / t.l)) }
        let s = [fit(lo, 0), fit(lo, 0.2), fit(middle, 0.55), top], least = 1.04 * minMain
        var way: [Tone] = [], full: [Double] = []
        for i in 0...steps {
            let x = Double(i) * 3 / Double(steps), j = min(Int(x), 2), t = mix(s[j], s[j + 1], x - Double(j)), c = cbrt(least / mainOf(t))
            way.append(dim(t, c)); full.append(1 / c)
        }
        for i in 0..<steps {
            let m = mainOf(between(way[i], way[i + 1], 0.5)), g = m < least ? cbrt(least / m) : 1
            for j in i...(i + 1) { way[j] = dim(way[j], g); full[j] /= g }
        }
        let low = rising(way, 1)
        var far = [0.0], later: [Double] = [], j = 0
        for (a, b) in zip(low, low.dropFirst()) { far.append(far.last! + 0.001 + ((b.l - a.l) * (b.l - a.l) + (b.a - a.a) * (b.a - a.a) + (b.b - a.b) * (b.b - a.b)).squareRoot()) }
        for i in 0..<steps {
            let at = far[steps] * Double(i) / Double(steps)
            while far[j + 1] < at { j += 1 }
            later.append(max(0, Double(i - j) - (at - far[j]) / (far[j + 1] - far[j])))
        }
        way = rising((0...steps).map { dim(way[$0], max(1, night * (1 + (full[$0] - 1) * (level - 1) / 99))) }, level)
        return (0..<steps).map { shade(way, (Double($0) - later[$0] * (100 - level) / 99) / Double(steps)) } + [way[steps]]
    }

    private static func swell(_ phase: UInt32) -> Double {
        let up: UInt32 = 1_632_087_572
        let h = hump(phase < up ? UInt32(Double(phase) * (0.5 / 0.38)) : 0x8000_0000 &+ UInt32(min(Double(phase - up) * (0.5 / 0.62), 2147483647)))
        return h * h
    }
    private static func foam(_ phase: UInt32, _ last: Double) -> Double {
        let x = Double(phase) / round
        return x < 0.42 ? smooth((x - 0.28) / 0.14) : 1 - smooth((x - 0.42) / last)
    }
    private static let swells = [[17000.0, 12300, 8900], [11000, 7900, 5700], [7300, 5300, 3900]].map { $0.map(turns(perMs:)) }
    private static let sides = [190000.0, 140000, 97000].map(turns(perMs:)), swellBig = [0.62, 0.45, 0.25]
    private static func ocean(_ l: LightLook, _ level: Double, _ t: Clock, _ room: Double) -> [Tone] {
        let speed = Int(l.speed.rawValue), sh = UInt32(14 - speed), way = shades(l, level, room, pale: 0.35, deep: 0.38), phase = swells[speed].map(t.phase)
        let big = (0..<3).map { swellBig[$0] * (0.55 + 0.65 * wander(t, sh, 40 + UInt32($0))) }
        let from = (0..<3).map { ($0 == 1 ? 0 &- t.phase(sides[$0]) : t.phase(sides[$0])) &+ UInt32($0) &* 0x5555_5555 }
        return (0..<count).map { k in
            let lace = wander(t, sh - 2, 64 + UInt32(k))
            var own = [0.0, 0, 0], at: [UInt32] = [0, 0, 0], h = 0.0, white = 0.0
            for j in 0..<3 {
                let far = hump(places[k] &- from[j])
                at[j] = phase[j] &- UInt32(far * 0.7 * round); own[j] = big[j] * (0.55 + 0.45 * far); h += own[j] * swell(at[j])
            }
            for j in 0..<2 { white += (1 - white) * foam(at[j], 0.24 + 0.3 * lace) * smooth((own[j] + 0.5 * h - 0.42) / 0.42) }
            let water = 0.42 * lace * (0.2 + 0.8 * hump(3 &* places[k] &+ phase[1])) + 0.74 * h * (0.6 + 0.4 * h)
            return shade(way, water + (1 - water) * white)
        }
    }

    private struct Shower { var shift: UInt32, lanes: UInt32, often: Double, late: Double, life: Double, ring: Double, wide: Double }
    private static let showers = [Shower(shift: 13, lanes: 4, often: 0.55, late: 2100, life: 6000, ring: 0.78, wide: 0.13),
                                  Shower(shift: 13, lanes: 5, often: 0.8, late: 1900, life: 4800, ring: 0.78, wide: 0.13),
                                  Shower(shift: 12, lanes: 5, often: 0.85, late: 400, life: 3680, ring: 0.58, wide: 0.18)]
    private static func rain(_ l: LightLook, _ level: Double, _ t: Clock, _ room: Double) -> [Tone] {
        let speed = UInt32(l.speed.rawValue), w = showers[Int(speed)], way = shades(l, level, room, pale: 0.45, deep: 0.34), sky = (0..<4).map { wander(t, 14 - speed, 64 + $0) }
        var x = places.map { 0.24 * cloud(sky, $0) }
        for j in 0..<w.lanes {
            let at = t.later(j * ((1 << w.shift) / w.lanes)), i = at.ms >> w.shift, luck = noise(i, 160 + j) / w.often
            if luck >= 1 { continue }
            let heavy = 0.5 + 0.5 * luck, ms = at.into(w.shift) - w.late * noise(i, 176 + j), u = ms / (w.life * (0.6 + 0.4 * heavy))
            if u <= 0 || u >= 1 { continue }
            let place = (i &* w.lanes &- j) &* golden &+ UInt32(noise(i, 192 + j) * 0.2 * round), r = (0.5 + 0.5 * heavy) * u * (1.5 - 0.5 * u), wide = w.wide + 0.2 * u
            let ring = heavy * w.ring * (1 - u * u) * smooth(ms / 500), drop = heavy * smooth(ms / 440) * (1 - smooth((ms - 380) / 900))
            for k in 0..<count {
                let d = abs(Double(Int32(bitPattern: places[k] &- place))) / round * 2
                x[k] += (1 - x[k]) * max(ring * smooth(1 - abs(d - r) / wide), drop * smooth(1 - d / 0.17))
            }
        }
        return x.map { shade(way, $0) }
    }

    private static func special(_ source: LightSource, _ pattern: UInt8, _ l: LightLook, _ t: Clock, _ age: Double, _ room: Double, _ dimmer: Double) -> Drawn {
        let all = 0..<count
        switch source {
        case .goalParty:
            let main = level(strong, room), left = dimmed(main: main, dimmer), k3 = cbrt(main * left), phase = t.phase(party)
            return (all.map { k in
                let h = Double(phase &+ UInt32(k) &* (0xFFFF_FFFF / UInt32(count) + 1)) * 32 / round, i = Int(h)
                return dim(mix(rainbow[i], rainbow[i + 1], h - Double(i)), k3)
            }, 1 / left)
        case .calibration:
            let c = mix(hue: l.hue, saturation: l.saturation)
            if l.effect == .steady {
                let g = age < calibrationFlash ? hump(UInt32(truncatingIfNeeded: UInt64(age * Double(turns(perMs: calibrationFlash / 2))))) : 0
                return (Array(repeating: dim(tone(light(c, Double(l.level))), g), count: count), 1)
            }
            let on = dim(tone(light(c, 40)), cbrt((10 + 30 * hump(t.phase(slow))) / 40))
            return (all.map { $0 % 2 == 0 ? on : Tone() }, 1)
        case .pairing:
            let a = tone(light(mix(hue: l.hue, saturation: l.saturation), level(strong, room))), phase = t.phase(pairing)
            return (places.map { dim(a, comet(Double(phase &- $0) / round, tail: 0.42)) }, 1)
        default:
            let most = level(reminder, room), left = dimmed(main: most, dimmer), main = most * left, up = 1 / left, a = tone(light(mix(hue: l.hue, saturation: l.saturation), main))
            switch AlertPattern(rawValue: pattern) ?? .breathe {
            case .breathe:
                let low = min(1, max(breatheMin * left / min(255, main * trimTop), 0.12))
                return (Array(repeating: dim(a, cbrt(low + (1 - low) * hump(t.phase(slow)))), count: count), up)
            case .flash:
                let u = Double(t.phase(flash)) / round
                return (Array(repeating: dim(a, onRest(u < 0.3 ? smooth(u / 0.16) : 1 - smooth((u - 0.3) / 0.42))), count: count), up)
            case .orbit:
                let phase = t.phase(orbit)
                return (places.map { dim(a, onRest(comet(Double(phase &- $0) / round, tail: 0.88))) }, up)
            case .ripple:
                let front = hump(t.phase(ripple))
                return (back.map { dim(a, onRest(smooth(1 - abs($0 - front) / 0.45))) }, up)
            }
        }
    }
    private static func onRest(_ s: Double) -> Double { alertRest + (1 - alertRest) * s }

    private static func testPicture(_ age: Double) -> [Light] {
        let ms = Int(age)
        if ms < 750 { return Array(repeating: Light(r: ms < 250 ? 60 : 0, g: ms / 250 == 1 ? 60 : 0, b: ms >= 500 ? 60 : 0), count: count) }
        let chain = (ms - 750) / 60
        return (0..<count).map { k in (k < 12 ? 11 - k : 27 - k) == chain ? Light(r: 60, g: 60, b: 60) : Light() }
    }
}
