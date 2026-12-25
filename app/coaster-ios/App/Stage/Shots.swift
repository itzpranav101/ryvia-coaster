import simd

enum Shot: Equatable {
    case home, homeLamp, homeHigh, timer, alarms, days, overview(count: Int), settings, setup, setupLow, setupHigh, wifi, typing
    case light(Int, rows: Int)
    case lightAbove(Int)
    case bootStart, bootEnd
    case choice

    static let lightWalk = 5
    static let spacing: Float = 330

    static func together(_ i: Int, of n: Int) -> SIMD2<Float> {
        if n == 2 { return i == 0 ? [-60, 50] : [60, -50] }
        let rows = (n + 1) / 2, row = i / 2, alone = n % 2 == 1 && i == n - 1
        return [alone ? 0 : i % 2 == 0 ? -64 : 64, (Float(rows - 1) / 2 - Float(row)) * 128]
    }

    private func free(over rows: Int, _ aspect: Float) -> (up: Float, small: Float) {
        let high = 393 * aspect, notch: Float = aspect > 2 ? 34 : 0, n = Float(min(max(rows, 0), 4))
        let top = 128 + notch * 1.1, list = high - notch - 52 - 14 - 60 - 14 - (rows == 0 ? 280 : n * 72 + (n - 1) * 10), room = max(list - top, 90)
        return (1 - 2 * (top + room / 2) / high, max(1, 205 / room))
    }

    func camera(at x: Float, aspect: Float) -> StageCamera {
        let tall = (aspect - 1.78) / (2.17 - 1.78), lift = min(max(tall, 0), 1), short = 1 - lift
        func c(_ t: SIMD3<Float>, _ az: Float, _ el: Float, _ d: Float, _ lens: Float, _ sx: Float, _ sy: Float) -> StageCamera {
            StageCamera(target: [x + t.x, t.y, t.z], azimuth: az, elevation: el, distance: d, lens: lens, shift: [sx, sy])
        }
        func round(_ n: Int, middle m: (up: Float, small: Float), _ short: Float) -> StageCamera {
            switch ((n % Self.lightWalk) + Self.lightWalk) % Self.lightWalk {
            case 0: return c([0, 0, 8], 0.38, 0.32, 700, 0.103 * m.small, 0, m.up)
            case 1: return c([0, 0, 6], 1.25, 0.52, 720, 0.104 * m.small, 0, m.up)
            case 2: return c([0, 0, 8], 2.55, 0.36, 700, 0.103 * m.small, 0, m.up)
            case 3: return c([14, 0, 8], -1.75, 0.20, 560, 0.106 * m.small, 0, m.up)
            default: return c([0, 0, 8], -0.72, 0.24, 640, 0.108 * m.small, 0, m.up)
            }
        }
        switch self {
        case .home: return c([0, 0, 9], 0, 0.88, 800, 0.0905 + 0.019 * short, 0, 0.215 + 0.125 * short)
        case .homeLamp: return c([0, 0, 9], -0.40, 0.47, 640, 0.099 + 0.016 * short, 0, 0.115 + 0.075 * short)
        case .homeHigh: return c([0, 0, 8], 0, 0.98, 900, 0.142, 0, 0.36)
        case .timer: return c([0, 0, 8], 0, .pi / 2 - 0.0002, 820, 0.1035 + 0.003 * short, 0, 0.11 + 0.05 * short)
        case .alarms: return c([0, 0, 8], 0, .pi / 2 - 0.0002, 820, 0.1065, 0, 0.165 + 0.01 * lift)
        case .days: return c([0, 0, 8], 0, 1.05, 900, 0.152, 0, 0.56)
        case .overview(let count):
            let rows = Float((max(count, 1) + 1) / 2), far = count == 1 ? Float(1) : 1 + max(0, rows - 1) * 0.16
            return StageCamera(target: [x, 0, 6], azimuth: 0, elevation: 0.80, distance: 1200 * far, lens: count == 1 ? 0.10 : 0.112, shift: [0, count == 1 ? 0.14 : 0.24])
        case .settings: return c([0, 0, 8], -0.55, 0.42, 760, 0.120, 0, 0.62)
        case .setup: return c([0, 0, 9], 0.32, 0.66, 780, 0.094 + 0.026 * short, 0, 0.26 + 0.20 * short)
        case .setupLow: return c([0, 0, 9], -0.42, 0.36, 760, 0.100 + 0.020 * short, 0, 0.28 + 0.18 * short)
        case .setupHigh: return c([0, 0, 9], 0.05, 1.10, 900, 0.136 + 0.040 * short, 0, 0.58 + 0.11 * short)
        case .wifi: return c([0, 0, 9], 0.05, 1.12, 860, 0.118 + 0.024 * short, 0, 0.44 + 0.09 * short)
        case .typing: return c([0, 0, 9], 0.05, 1.12, 860, 0.180 + 0.030 * short, 0, 0.635 + 0.04 * short)
        case .light(let n, let rows): return round(n, middle: free(over: rows, aspect), short)
        case .lightAbove(let n): return round(n, middle: (0.60 + 0.20 * short, 1.20 + 0.30 * short), short)
        case .choice: return c([0, 0, 9], 0, 0.62, 800, 0.0905 + 0.012 * short, 0, 0.03)
        case .bootStart: return c([0, 0, 9], 0.85, 0.24, 560, 0.105, 0, 0.10)
        case .bootEnd: return c([0, 0, 9], 0.10, 0.80, 780, 0.0905, 0, 0.12)
        }
    }
}
