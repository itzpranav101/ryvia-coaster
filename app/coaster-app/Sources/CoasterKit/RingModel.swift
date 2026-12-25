import Foundation

public enum RingModel {
    public struct LED: Equatable, Sendable {
        public var hue: Double
        public var saturation: Double
        public var level: Double
        public static let off = LED(hue: 0, saturation: 0, level: 0)
    }

    public enum Scene: Equatable, Sendable { case off, reminder, celebration, gauge }

    public static let ledPositions: [(x: Double, y: Double)] = [
        (-8.91, -42.34), (-26.20, -38.56), (-38.56, -26.20), (-42.34, -8.91),
        (-42.34, 8.91), (-40.30, 18.00), (-18.00, 40.30), (-8.91, 42.34),
        (8.91, 42.34), (26.20, 38.56), (38.56, 26.20), (42.34, 8.91),
        (42.34, -8.91), (38.56, -26.20), (26.20, -38.56), (8.91, -42.34),
    ]
    public static let ledAngles: [Double] = ledPositions.map { p in
        let a = atan2(-p.x, -p.y) * 180 / .pi
        return a < 0 ? a + 360 : a
    }
    static let sectorEdges: [Double] = [0] + zip(ledAngles, ledAngles.dropFirst()).map { ($0 + $1) / 2 } + [360]
    static func share(_ i: Int, turns: Double) -> Double {
        let s = (turns * 360 - sectorEdges[i]) / (sectorEdges[i + 1] - sectorEdges[i])
        return s < 1e-6 ? 0 : min(s, 1)
    }

    struct Levels { var dark: Double, bright: Double }
    static let reminder = Levels(dark: 24, bright: 255)
    static let gauge = Levels(dark: 20, bright: 32), gaugeRest = Levels(dark: 4, bright: 5), party = Levels(dark: 16, bright: 160)

    static func room(lux: Double) -> Double { min(max(log(max(lux, 3) / 3) / log(100), 0), 1) }
    static func level(_ l: Levels, lux: Double) -> Double { l.dark * pow(l.bright / l.dark, room(lux: lux)) / 255 }
    private static func breathe(lux: Double, _ phase: Double, _ dimmed: Double) -> Double {
        let (peak, left) = strong(reminder, lux: lux, dimmed)
        let low = max(peak * 0.12, LightEngine.breatheMin * left / 255)
        return kept(low + (peak - low) * phase, 1 / left, dimmed)
    }
    private static func kept(_ level: Double, _ up: Double, _ dimmed: Double) -> Double { dimmed < 100 ? level * LightEngine.kept(level * 255, up) : level }
    private static func strong(_ l: Levels, lux: Double, _ dimmed: Double) -> (peak: Double, left: Double) {
        let full = level(l, lux: lux), left = LightEngine.dimmed(main: full * 255, dimmed)
        return (full * left, left)
    }
    private static func arc(lux: Double, _ dimmed: Double) -> (on: Double, rest: Double, least: Double, up: Double) {
        let on = level(gauge, lux: lux), rest = level(gaugeRest, lux: lux)
        guard dimmed < 100 else { return (on, rest, 0.15, 1) }
        let new = LightEngine.dimmed(100, dimmed), k = LightEngine.levelTone(new, low: LightEngine.arcMin / gauge.bright), least = LightEngine.minMain / 255
        let (hi, lo) = (on * k * k * k, least + (rest - least) * new / 100)
        return (hi, lo, max(0.15, lo / hi), rest / lo)
    }

    public static func brightness(lux: Double) -> Double { level(reminder, lux: lux) }

    public static func scene(status: CoasterStatus, settings: CoasterSettings, celebrating: Bool) -> Scene {
        if status.reminding && settings.escalate.contains(.glow) { return .reminder }
        guard status.mode == .atDesk else { return .off }
        return celebrating && status.drinksToday >= settings.goalSips ? .celebration : .gauge
    }

    public static func litCount(drinks: Int, goal: Int) -> Int {
        guard goal > 0 else { return 0 }
        let turns = min(1, Double(drinks) / Double(goal))
        return (0..<CoasterProtocol.ledCount).filter { share($0, turns: turns) > 0 }.count
    }

    private static func arc(_ leds: inout [LED], turns: Double, hue: UInt8, saturation: Double, level: Double, least: Double) {
        for i in leds.indices {
            let s = share(i, turns: turns)
            if s > 0 { leds[i] = LED(hue: Double(hue) / 256, saturation: saturation, level: level * max(least, s)) }
        }
    }

    public static func frame(status: CoasterStatus, settings: CoasterSettings, celebrating: Bool, time: TimeInterval, brightness: Double = 100) -> [LED] {
        let n = CoasterProtocol.ledCount
        let lux = Double(status.lux)
        let hue = Double(settings.hue) / 256
        let slow = 0.5 - 0.5 * cos(time * 2)
        var leds = Array(repeating: LED.off, count: n)
        func fill(_ led: LED) { leds = Array(repeating: led, count: n) }

        switch scene(status: status, settings: settings, celebrating: celebrating) {
        case .off:
            break
        case .reminder:
            fill(LED(hue: hue, saturation: 230.0 / 255, level: breathe(lux: lux, slow, brightness)))
        case .celebration:
            let level = strong(party, lux: lux, brightness).peak
            for i in 0..<n {
                let h = (Double(i) / Double(n) + time / 1.536).truncatingRemainder(dividingBy: 1)
                leds[i] = LED(hue: h, saturation: 1, level: level)
            }
        case .gauge:
            let (on, rest, least, _) = arc(lux: lux, brightness)
            fill(LED(hue: hue, saturation: 230.0 / 255, level: rest))
            let goal = Double(max(1, settings.goalSips))
            arc(&leds, turns: min(1, Double(status.drinksToday) / goal), hue: settings.hue, saturation: 230.0 / 255, level: on, least: least)
        }
        return leds
    }

    public static func frame(status: CoasterStatus, settings: CoasterSettings, celebrating: Bool, time: TimeInterval,
                             timer: CoasterTimer?, timerRemaining: TimeInterval? = nil, brightness: Double = 100) -> [LED] {
        guard let timer, timer.phase != .idle else {
            return frame(status: status, settings: settings, celebrating: celebrating, time: time, brightness: brightness)
        }
        let lux = Double(status.lux), saturation = 230.0 / 255
        func ring(_ level: Double) -> [LED] {
            Array(repeating: LED(hue: Double(timer.hue) / 256, saturation: saturation, level: level), count: CoasterProtocol.ledCount)
        }
        if timer.phase == .ringing { return ring(breathe(lux: lux, 0.5 - 0.5 * cos(time * 2), brightness)) }
        if scene(status: status, settings: settings, celebrating: false) == .reminder {
            return frame(status: status, settings: settings, celebrating: false, time: time, brightness: brightness)
        }
        let left = max(0, timerRemaining ?? timer.remaining)
        var dim = 0.0
        if timer.phase == .paused { dim = 0.5 - 0.5 * cos(time * .pi / 2) } else if left <= 10 { dim = 0.5 - 0.5 * cos(left * 2 * .pi) }
        let glow = pow(1 - 0.38 * dim, 3), levels = arc(lux: lux, brightness), rest = levels.rest * glow
        var leds = ring(rest)
        let turns = timer.total > 0 ? min(1, left / timer.total) : 0
        arc(&leds, turns: max(turns, sectorEdges[1] / 360), hue: timer.hue, saturation: saturation, level: levels.on * glow, least: levels.least)
        for i in leds.indices { leds[i].level = kept(max(leds[i].level, rest), levels.up, brightness) }
        return leds
    }
}
